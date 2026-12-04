package render

import "app:core"
import "core:math"

// The modern renderer's bodies as a signed distance field, on the CPU (ADR 0008 decisions 1-4; phase 4 spec,
// `sdf.odin`). `sdf_scene_build` turns a position into primitives, `sdf_pack` writes them for the GLSL (#235), and
// `sdf_eval` is the f64 mirror of the shader's distance, for tests. All f64, no allocations (fixed arrays).

// Sdf_Kind is a primitive's shape. Its value is part of the packed tag (`sdf_pack`): do not reorder.
Sdf_Kind :: enum u8 {
	Round_Cone, // p[0], p[1] with radii r[0], r[1]
	Slab, // triangle p[0..2] with per-corner radii r[0..2]
	Sphere, // p[0], r[0]: only the fallback of a degenerate round cone
}

// Sdf_Group is a primitive's blend class (ADR 0008 decision 2). Its value is part of the packed tag: do not reorder.
Sdf_Group :: enum u8 {
	Torso, // the pelvis and the two torso slabs
	Attached, // cones with an end at a torso slab corner: upper arms, hip half of the thighs, neck half of Neck–Head
	Other, // every other cone, and the foot slabs
}

// Sdf_Limb is a primitive's cull group (#264): a part of the body whose primitives share one bounding sphere, so the
// shader skips the whole limb when that sphere is far enough (`sdf_eval_culled`, `ao_visibility_culled`). Independent
// of Sdf_Group (the blend class): an arm holds Attached and Other cones. Six parts, because they are the body's
// natural clusters: each one is compact (a sphere fits it without much empty space), the limbs move independently of
// the torso, and in a grappling pose most of a ray's samples are near one or two of them. Finer cuts (forearm apart
// from upper arm) add a sphere test per evaluation for little: a limb of 5-6 primitives is already one cheap check.
// `sdf_scene_build` stores each limb's primitives contiguously, in this order (`Sdf_Scene.limbs`).
Sdf_Limb :: enum u8 {
	Torso, // the pelvis and the two torso slabs
	Head, // Neck–Head (both halves)
	Left_Arm, // shoulder to fingers
	Right_Arm,
	Left_Leg, // hip half of the thigh to the toe, foot slab included
	Right_Leg,
}

// SDF_LIMB_OF is each joint's limb. A primitive belongs to the limb of its first joint that is not Torso (a cone from
// the shoulder to the elbow is the arm's; Neck–Head is the head's), or to Torso if all its joints are.
@(rodata)
SDF_LIMB_OF := [core.Joint]Sdf_Limb {
	.LeftToe       = .Left_Leg,
	.RightToe      = .Right_Leg,
	.LeftHeel      = .Left_Leg,
	.RightHeel     = .Right_Leg,
	.LeftAnkle     = .Left_Leg,
	.RightAnkle    = .Right_Leg,
	.LeftKnee      = .Left_Leg,
	.RightKnee     = .Right_Leg,
	.LeftHip       = .Torso,
	.RightHip      = .Torso,
	.LeftShoulder  = .Torso,
	.RightShoulder = .Torso,
	.LeftElbow     = .Left_Arm,
	.RightElbow    = .Right_Arm,
	.LeftWrist     = .Left_Arm,
	.RightWrist    = .Right_Arm,
	.LeftHand      = .Left_Arm,
	.RightHand     = .Right_Arm,
	.LeftFingers   = .Left_Arm,
	.RightFingers  = .Right_Arm,
	.Core          = .Torso,
	.Neck          = .Torso,
	.Head          = .Head,
}

// Sdf_Range is a limb's slots, `[first, end)`, the same for both players.
Sdf_Range :: struct {
	first, end: int,
}

// Sdf_Sphere bounds a limb: every point of its primitives is within `r` of `centre`. An empty limb has `r = −SDF_FAR`.
Sdf_Sphere :: struct {
	centre: core.V3,
	r:      f64,
}

// SDF_LIMB_SLACK (m) grows each limb sphere so that rounding never puts a primitive outside it: the shader works in f32
// (an ulp is ≈ 2.4e-7 at 2-4 m, a few of them per `length`), so 10 µm is far above that error and still invisible as a
// cost (it only makes the cull a little less eager; never changes the result). It does not cover an ill-conditioned
// f32 round cone (`|b − a|` close to `|r1 − r2|`), whose distance can be off by more; real radii never get near that,
// and such a cone would render wrongly with or without the cull.
SDF_LIMB_SLACK :: 1e-5

// Sdf_Prim is one primitive; unused points and radii are zero.
Sdf_Prim :: struct {
	kind:  Sdf_Kind,
	group: Sdf_Group,
	limb:  Sdf_Limb,
	p:     [3]core.V3,
	r:     [3]f64,
	color: core.V3,
}

// SDF_PRIMS_PER_PLAYER: 22 round cones (15 visible segments, the 7 with a mid radius split in two) + 5 slabs.
SDF_PRIMS_PER_PLAYER :: 27

// Sdf_Scene holds both players' primitives. `count` is always `SDF_PRIMS_PER_PLAYER` after `sdf_scene_build` (a
// degenerate cone becomes a sphere, it is never dropped); readers still honour it. Each limb's primitives are the
// slots `limbs[l]` (contiguous, in Sdf_Limb order, covering `[0, SDF_PRIMS_PER_PLAYER)`); `bounds[p][l]` encloses
// player `p`'s limb `l` (`sdf_limb_sphere`).
Sdf_Scene :: struct {
	prims:  [core.PLAYER_COUNT][SDF_PRIMS_PER_PLAYER]Sdf_Prim,
	count:  [core.PLAYER_COUNT]int,
	limbs:  [Sdf_Limb]Sdf_Range,
	bounds: [core.PLAYER_COUNT][Sdf_Limb]Sdf_Sphere,
}

// Aabb is an axis-aligned box, world space.
Aabb :: struct {
	min, max: core.V3,
}

// SMOOTH_K is the `smin` radius (m) between the torso slabs and the attached cones: the surface grows by at most
// SMOOTH_K/4 = 1 cm, only near Neck, the shoulders and the hips. SLAB_STEP_SCALE (< 1) scales the march step, since a
// slab's `d` is not an exact distance (ADR 0008 decision 1). Both are starting values; #235 tunes them on screen.
SMOOTH_K :: 0.04
SLAB_STEP_SCALE :: 0.8

// SDF_FAR is "no primitive": the distance of an empty group, and minus the radius of a padding slot in `sdf_pack`.
// Finite, so `smin` never sees `inf − inf`, and representable in f32 for the shader.
SDF_FAR: f64 : 1e30

// TORSO_SLABS: `FAT_TRIANGLES[:TORSO_SLABS]` are the pelvis and the two torso slabs (group Torso); the rest are the
// feet (group Other).
TORSO_SLABS :: 3

// Packed sizes (`sdf_pack`): SDF_TEXELS_PER_PRIM RGBA32F texels per primitive, SDF_FLOATS_PER_TEXEL floats per texel
// (RGBA), SDF_FLOATS_PER_PRIM per primitive and SDF_PACK_FLOATS for the whole scene.
SDF_TEXELS_PER_PRIM :: 4
SDF_FLOATS_PER_TEXEL :: 4
SDF_FLOATS_PER_PRIM :: SDF_TEXELS_PER_PRIM * SDF_FLOATS_PER_TEXEL

// After the primitives, `sdf_pack` writes one row of SDF_TEXELS_PER_PRIM texels per limb and player (#264): row
// SDF_LIMB_ROW0 + p·SDF_LIMBS + l. SDF_ROWS is the total, SDF_PACK_FLOATS the floats written.
SDF_LIMBS :: len(Sdf_Limb)
SDF_LIMB_ROW0 :: core.PLAYER_COUNT * SDF_PRIMS_PER_PLAYER
SDF_ROWS :: SDF_LIMB_ROW0 + core.PLAYER_COUNT * SDF_LIMBS
SDF_PACK_FLOATS :: SDF_ROWS * SDF_FLOATS_PER_PRIM

// A limb row: texel SDF_LIMB_TEXEL_SPHERE = (centre, r), texel SDF_LIMB_TEXEL_RANGE = (first, end, 0, 0), the
// player's slots `[first, end)` as exact small integers; the other texels are 0.
SDF_LIMB_TEXEL_SPHERE :: 0
SDF_LIMB_TEXEL_RANGE :: 1

// SDF_TEXEL_POINTS texels hold `(p[i], r[i])`, one per point; the next one, SDF_TEXEL_COLOR_TAG, holds `(color, tag)`.
SDF_TEXEL_POINTS :: 3
SDF_TEXEL_COLOR_TAG :: SDF_TEXEL_POINTS
#assert(SDF_TEXEL_COLOR_TAG + 1 == SDF_TEXELS_PER_PRIM)

// SDF_TAG_KINDS is the multiplier of the group in the packed tag: `tag = kind + SDF_TAG_KINDS·group`.
SDF_TAG_KINDS :: 4
#assert(len(Sdf_Kind) <= SDF_TAG_KINDS)

@(private = "file")
sdf_dot :: proc(a, b: core.V3) -> f64 {
	return a.x * b.x + a.y * b.y + a.z * b.z
}

@(private = "file")
sdf_length :: proc(v: core.V3) -> f64 {
	return math.sqrt(sdf_dot(v, v))
}

// sgn is GLSL's `sign`: −1, 0 or 1.
@(private = "file")
sgn :: proc(x: f64) -> f64 {
	return x > 0 ? 1 : x < 0 ? -1 : 0
}

// sdf_cone makes the round cone between the spheres `(a, ra)` and `(b, rb)`. When one sphere contains the other
// (`|a − b| ≤ |ra − rb|`, coincident ends included) the round cone is undefined and is that larger sphere: reachable
// input, no assert.
@(private)
sdf_cone :: proc(a, b: core.V3, ra, rb: f64, group: Sdf_Group, color: core.V3) -> Sdf_Prim {
	ba := b - a
	rr := ra - rb
	if sdf_dot(ba, ba) <= rr * rr {
		big, rbig := a, ra
		if rb > ra {big, rbig = b, rb}
		return {kind = .Sphere, group = group, p = {big, {}, {}}, r = {rbig, 0, 0}, color = color}
	}
	return {kind = .Round_Cone, group = group, p = {a, b, {}}, r = {ra, rb, 0}, color = color}
}

// sdf_scene_build fills `out` with both players' primitives: per player, each visible `core.SEGMENTS` entry as one
// round cone, or two through `(a + b) / 2` with its mid radius (the split of `build_body`), then the five
// `FAT_TRIANGLES` as slabs with the `JOINT_DEFS` corner radii. Colour = `theme.players[p]`.
sdf_scene_build :: proc(pos: core.Position, theme: Theme, out: ^Sdf_Scene) {
	// A joint is a torso corner if some torso/pelvis slab has it as a corner.
	is_torso_corner: [core.Joint]bool
	for tri in FAT_TRIANGLES[:TORSO_SLABS] {
		for j in tri {is_torso_corner[j] = true}
	}
	group_of :: proc(at_torso: bool) -> Sdf_Group {return at_torso ? .Attached : .Other}
	limb_of :: proc(joints: []core.Joint) -> Sdf_Limb {
		for j in joints {
			if SDF_LIMB_OF[j] != .Torso {return SDF_LIMB_OF[j]}
		}
		return .Torso
	}

	for p in 0 ..< core.PLAYER_COUNT {
		pl := pos[p]
		color := theme.players[p]
		built: [SDF_PRIMS_PER_PLAYER]Sdf_Prim // in SEGMENTS order; sorted into `out` by limb below
		n := 0
		for seg in core.SEGMENTS {
			if !seg.visible {continue}
			ends := seg.ends
			ja, jb := ends[0], ends[1]
			ra, rb := core.JOINT_DEFS[ja].radius, core.JOINT_DEFS[jb].radius
			if mid_radius, has_mid := seg.mid_radius.?; has_mid {
				mid := (pl[ja] + pl[jb]) / 2
				limb := limb_of(ends[:])
				built[n] = sdf_cone(
					pl[ja],
					mid,
					ra,
					mid_radius,
					group_of(is_torso_corner[ja]),
					color,
				)
				built[n + 1] = sdf_cone(
					mid,
					pl[jb],
					mid_radius,
					rb,
					group_of(is_torso_corner[jb]),
					color,
				)
				built[n].limb, built[n + 1].limb = limb, limb
				n += 2
			} else {
				at_torso := is_torso_corner[ja] || is_torso_corner[jb]
				built[n] = sdf_cone(pl[ja], pl[jb], ra, rb, group_of(at_torso), color)
				built[n].limb = limb_of(ends[:])
				n += 1
			}
		}
		for tri, i in FAT_TRIANGLES {
			corners := tri
			built[n] = {
				kind  = .Slab,
				group = i < TORSO_SLABS ? .Torso : .Other,
				limb  = limb_of(corners[:]),
				p     = {pl[tri[0]], pl[tri[1]], pl[tri[2]]},
				r     = {
					core.JOINT_DEFS[tri[0]].radius,
					core.JOINT_DEFS[tri[1]].radius,
					core.JOINT_DEFS[tri[2]].radius,
				},
				color = color,
			}
			n += 1
		}
		assert(n == SDF_PRIMS_PER_PLAYER) // fixed by SEGMENTS and FAT_TRIANGLES
		// Stable counting sort by limb: each limb's slots become contiguous. The order does not change the exact
		// result (the distance is a min per group, and every primitive of a player has the same colour); an f32 GPU
		// result may differ by rounding, since a driver can compile each unrolled slot differently.
		next := 0
		for limb in Sdf_Limb {
			first := next
			for prim in built {
				if prim.limb != limb {continue}
				out.prims[p][next] = prim
				next += 1
			}
			out.limbs[limb] = {first, next}
			out.bounds[p][limb] = sdf_limb_sphere(out.prims[p][first:next])
		}
		out.count[p] = n
	}
}

// sdf_limb_sphere bounds `prims`: centred on the middle of the box of their end spheres (cone and sphere: ends ± r;
// slab: corners ± r), radius the farthest end sphere's far side plus SDF_LIMB_SLACK. It contains every primitive: a
// round cone is the convex hull of its end spheres and a slab's `|p − q| ≤ r(q)` (barycentric `r`) lies in the hull
// of its corner spheres, both inside the (convex) sphere that holds those end spheres. No primitives: radius −SDF_FAR.
@(private)
sdf_limb_sphere :: proc(prims: []Sdf_Prim) -> Sdf_Sphere {
	if len(prims) == 0 {return {r = -SDF_FAR}}
	lo := core.V3{SDF_FAR, SDF_FAR, SDF_FAR}
	hi := -lo
	for prim in prims {
		for i in 0 ..< sdf_prim_ends(prim) {
			for axis in 0 ..< 3 {
				lo[axis] = min(lo[axis], prim.p[i][axis] - prim.r[i])
				hi[axis] = max(hi[axis], prim.p[i][axis] + prim.r[i])
			}
		}
	}
	c := (lo + hi) / 2
	r := 0.0
	for prim in prims {
		for i in 0 ..< sdf_prim_ends(prim) {
			r = max(r, sdf_length(prim.p[i] - c) + prim.r[i])
		}
	}
	return {c, r + SDF_LIMB_SLACK}
}

// sdf_prim_ends is how many of `prim.p` are used: 1 for a sphere, 2 for a round cone, 3 for a slab.
@(private)
sdf_prim_ends :: proc(prim: Sdf_Prim) -> int {
	switch prim.kind {
	case .Sphere:
		return 1
	case .Round_Cone:
		return 2
	case .Slab:
		return 3
	}
	return 0
}

// sd_round_cone is the exact distance to the round cone between the spheres `(a, r1)` and `(b, r2)`, ported from
// Inigo Quilez, "Round cone - exact" (https://iquilezles.org/articles/distfunctions/, `sdRoundCone(p, a, b, r1, r2)`).
// Needs `|b − a| > |r1 − r2|` (`sdf_cone` guarantees it).
@(private = "file")
sd_round_cone :: proc(p, a, b: core.V3, r1, r2: f64) -> f64 {
	ba := b - a
	l2 := sdf_dot(ba, ba)
	rr := r1 - r2
	a2 := l2 - rr * rr
	il2 := 1 / l2

	pa := p - a
	y := sdf_dot(pa, ba)
	z := y - l2
	xv := pa * l2 - ba * y
	x2 := sdf_dot(xv, xv)
	y2 := y * y * l2
	z2 := z * z * l2

	k := sgn(rr) * rr * rr * x2
	if sgn(z) * a2 * z2 > k {return math.sqrt(x2 + z2) * il2 - r2}
	if sgn(y) * a2 * y2 < k {return math.sqrt(x2 + y2) * il2 - r1}
	return (math.sqrt(x2 * a2 * il2) + y * rr) * il2 - r1
}

// closest_on_segment gives the weight `t` of `b` at the point of segment `ab` closest to `p` (0 if `a == b`).
@(private = "file")
closest_on_segment :: proc(p, a, b: core.V3) -> f64 {
	ab := b - a
	l2 := sdf_dot(ab, ab)
	if l2 == 0 {return 0}
	return clamp(sdf_dot(p - a, ab) / l2, 0, 1)
}

// sd_slab is `d_tri(p) − r(q)`: `q` the point of the (filled) triangle closest to `p`, `r(q)` the barycentric
// interpolation of the corner radii at `q` (ADR 0008 decision 1). Not an exact distance (Lipschitz > 1). The closest
// point is Ericson's `ClosestPtPointTriangle` (Real-Time Collision Detection, §5.1.5), which gives the barycentric
// weights directly. A degenerate triangle (cross product exactly 0) is the union of its three edges: the minimum over
// the edges of `|p − q| − r(q)`, so no division by zero. A nearly collinear one whose cross product rounds to a
// nonzero value goes through Ericson, which is still safe: its edge denominators are the squared edge lengths, and
// the interior case is only reached with `va, vb, vc > 0`.
@(private = "file")
sd_slab :: proc(p: core.V3, c: [3]core.V3, r: [3]f64) -> f64 {
	a, b, cc := c[0], c[1], c[2]
	ab, ac := b - a, cc - a
	if n := cross(ab, ac); sdf_dot(n, n) == 0 {
		d := SDF_FAR
		for i in 0 ..< 3 {
			j := (i + 1) % 3
			t := closest_on_segment(p, c[i], c[j])
			q := c[i] + (c[j] - c[i]) * t
			d = min(d, sdf_length(p - q) - (r[i] * (1 - t) + r[j] * t))
		}
		return d
	}
	w := [3]f64{}
	ap := p - a
	d1, d2 := sdf_dot(ab, ap), sdf_dot(ac, ap)
	bp := p - b
	d3, d4 := sdf_dot(ab, bp), sdf_dot(ac, bp)
	cp := p - cc
	d5, d6 := sdf_dot(ab, cp), sdf_dot(ac, cp)
	vc := d1 * d4 - d3 * d2
	vb := d5 * d2 - d1 * d6
	va := d3 * d6 - d5 * d4
	switch {
	case d1 <= 0 && d2 <= 0:
		w = {1, 0, 0}
	case d3 >= 0 && d4 <= d3:
		w = {0, 1, 0}
	case vc <= 0 && d1 >= 0 && d3 <= 0:
		v := d1 / (d1 - d3)
		w = {1 - v, v, 0}
	case d6 >= 0 && d5 <= d6:
		w = {0, 0, 1}
	case vb <= 0 && d2 >= 0 && d6 <= 0:
		v := d2 / (d2 - d6)
		w = {1 - v, 0, v}
	case va <= 0 && (d4 - d3) >= 0 && (d5 - d6) >= 0:
		v := (d4 - d3) / ((d4 - d3) + (d5 - d6))
		w = {0, 1 - v, v}
	case:
		denom := 1 / (va + vb + vc)
		v, u := vb * denom, vc * denom
		w = {1 - v - u, v, u}
	}
	q := a * w[0] + b * w[1] + cc * w[2]
	return sdf_length(p - q) - (r[0] * w[0] + r[1] * w[1] + r[2] * w[2])
}

// sdf_prim_dist is one primitive's distance at `p`.
@(private)
sdf_prim_dist :: proc(prim: Sdf_Prim, p: core.V3) -> f64 {
	switch prim.kind {
	case .Round_Cone:
		return sd_round_cone(p, prim.p[0], prim.p[1], prim.r[0], prim.r[1])
	case .Slab:
		return sd_slab(p, prim.p, prim.r)
	case .Sphere:
		return sdf_length(p - prim.p[0]) - prim.r[0]
	}
	return SDF_FAR
}

// smin_poly is the quadratic polynomial smooth minimum of ADR 0008 decision 2: `min(a, b) − h²·k/4`,
// `h = max(k − |a − b|, 0)/k`. `smin_poly(a, a, k) = a − k/4`; equals `min(a, b)` when `|a − b| ≥ k`.
smin_poly :: proc(a, b, k: f64) -> f64 {
	h := max(k - abs(a - b), 0) / k
	return min(a, b) - h * h * k / 4
}

// sdf_eval is player `player`'s distance at `p`, exactly ADR 0008's formula (the contract with the GLSL):
// `min(smin(min Torso, min Attached, SMOOTH_K), min Other)`. Only that player's primitives count: the players never
// blend.
sdf_eval :: proc(scene: Sdf_Scene, player: int, p: core.V3) -> f64 {
	groups := [Sdf_Group]f64 {
		.Torso    = SDF_FAR,
		.Attached = SDF_FAR,
		.Other    = SDF_FAR,
	}
	for i in 0 ..< scene.count[player] {
		prim := scene.prims[player][i]
		groups[prim.group] = min(groups[prim.group], sdf_prim_dist(prim, p))
	}
	return min(smin_poly(groups[.Torso], groups[.Attached], SMOOTH_K), groups[.Other])
}

// sdf_limb_gap is a lower bound of every distance in player `player`'s limb `limb` at `p`: the distance to the limb's
// sphere (`|p − centre| − r`). It holds inside the sphere too: each primitive is inside it, and an exact distance (or
// the slab's `|p − q| − r(q)`, with `|p − q| ≥ |p − centre| − |q − centre|`) never goes below its container's.
@(private)
sdf_limb_gap :: proc(scene: Sdf_Scene, player: int, limb: Sdf_Limb, p: core.V3) -> f64 {
	b := scene.bounds[player][limb]
	return sdf_length(p - b.centre) - b.r
}

// sdf_eval_culled is `sdf_eval` with the limb cull of #264, the CPU mirror of the shader's `sceneDist`: it evaluates
// the limb with the smallest gap first, then each other limb unless its gap is ≥ the nearest distance so far plus
// SMOOTH_K. The result equals `sdf_eval` (tests): a skipped primitive has `d ≥ m + SMOOTH_K`, `m` the final minimum
// over the evaluated ones (the running one only goes down), and such a `d` changes nothing:
//   - its group's minimum it lowers only if `m` is in another group; in Other, `min(S, O)` is already ≤ m < d;
//   - in Torso (Attached is symmetric) with `m` = Attached: `|d − A| ≥ SMOOTH_K`, so `smin(d, A) = A = smin(T, A)`;
//   - with `m` = Other: `smin` of two values ≥ m, one of them ≥ m + SMOOTH_K, is ≥ m (`x − x²/4k ≥ 0` for the
//     smaller's excess `x ≤ k`), before and after, so `min(S, O) = O` both times;
//   - it is never the nearest (the colour): `d > m`.
// `colour` is the nearest primitive's, as in the shader.
@(private)
sdf_eval_culled :: proc(scene: Sdf_Scene, player: int, p: core.V3) -> (d: f64, colour: core.V3) {
	groups := [Sdf_Group]f64 {
		.Torso    = SDF_FAR,
		.Attached = SDF_FAR,
		.Other    = SDF_FAR,
	}
	gaps: [Sdf_Limb]f64
	first := Sdf_Limb(0)
	for limb in Sdf_Limb {
		gaps[limb] = sdf_limb_gap(scene, player, limb, p)
		if gaps[limb] < gaps[first] {first = limb}
	}
	nearest := SDF_FAR
	for k in 0 ..< SDF_LIMBS {
		limb := sdf_limb_visit(first, k)
		if gaps[limb] >= nearest + SMOOTH_K {continue}
		r := scene.limbs[limb]
		for i in r.first ..< min(r.end, scene.count[player]) {
			prim := scene.prims[player][i]
			di := sdf_prim_dist(prim, p)
			groups[prim.group] = min(groups[prim.group], di)
			if di < nearest {
				nearest = di
				colour = prim.color
			}
		}
	}
	return min(smin_poly(groups[.Torso], groups[.Attached], SMOOTH_K), groups[.Other]), colour
}

// NORMAL_TETRAHEDRON are the directions of the tetrahedron gradient's four samples (`sceneNormal`: k.xyy, k.yyx,
// k.yxy, k.xxx with k = (1, −1)), each taken at p + NORMAL_EPS·dir.
@(private)
NORMAL_TETRAHEDRON :: [4]core.V3{{1, -1, -1}, {-1, -1, 1}, {-1, 1, -1}, {1, 1, 1}}

// NORMAL_REACH (m) bounds how far a normal sample lies from p: |NORMAL_EPS·(±1, ±1, ±1)| = √3·NORMAL_EPS ≈ 1.73·
// NORMAL_EPS, taken as 2·NORMAL_EPS so f32 rounding in the shader cannot push a sample's real gap below the bound.
@(private)
NORMAL_REACH :: 2 * NORMAL_EPS

// sdf_eval_normal_samples is `sdf_eval` at the four samples of the normal (p + NORMAL_EPS·NORMAL_TETRAHEDRON[i]) in
// one pass over the limbs, the CPU mirror of the shader's `sceneNormal` (#264, PR 3): each primitive's points are read
// once for the four. The cull is `sdf_eval_culled`'s, shared: limbs in the order of their gap at p, and a limb is
// skipped when `gap(p) − NORMAL_REACH` (≤ its gap at every sample, triangle inequality) is ≥ the largest of the four
// running nearest distances plus SMOOTH_K. Then, for every sample, each skipped primitive's distance is ≥ that
// sample's final nearest + SMOOTH_K, which is `sdf_eval_culled`'s condition: each of the four values equals
// `sdf_eval` (tests).
@(private)
sdf_eval_normal_samples :: proc(scene: Sdf_Scene, player: int, p: core.V3) -> (d: [4]f64) {
	samples: [4]core.V3
	for dir, i in NORMAL_TETRAHEDRON {
		samples[i] = p + dir * NORMAL_EPS
	}
	groups: [Sdf_Group][4]f64
	for &g in groups {
		g = SDF_FAR
	}
	gaps: [Sdf_Limb]f64
	first := Sdf_Limb(0)
	for limb in Sdf_Limb {
		gaps[limb] = sdf_limb_gap(scene, player, limb, p)
		if gaps[limb] < gaps[first] {first = limb}
	}
	nearest := [4]f64{SDF_FAR, SDF_FAR, SDF_FAR, SDF_FAR}
	for k in 0 ..< SDF_LIMBS {
		limb := sdf_limb_visit(first, k)
		farthest := max(nearest[0], nearest[1], nearest[2], nearest[3])
		if gaps[limb] - NORMAL_REACH >= farthest + SMOOTH_K {continue}
		r := scene.limbs[limb]
		for i in r.first ..< min(r.end, scene.count[player]) {
			prim := scene.prims[player][i]
			for q, s in samples {
				di := sdf_prim_dist(prim, q)
				groups[prim.group][s] = min(groups[prim.group][s], di)
				nearest[s] = min(nearest[s], di)
			}
		}
	}
	for s in 0 ..< 4 {
		d[s] = min(smin_poly(groups[.Torso][s], groups[.Attached][s], SMOOTH_K), groups[.Other][s])
	}
	return
}

// sdf_limb_visit is the `k`-th limb the cull visits: `first`, then the others in Sdf_Limb order (the shader's loop).
@(private)
sdf_limb_visit :: proc(first: Sdf_Limb, k: int) -> Sdf_Limb {
	if k == 0 {return first}
	return Sdf_Limb(k <= int(first) ? k - 1 : k)
}

// sdf_player_bounds is the box of every primitive of `player` (cone and sphere: ends ± r; slab: corners ± r, which
// contains `|p − q| ≤ r(q)` since `r(q)` is barycentric), grown by SMOOTH_K (≥ the SMOOTH_K/4 bulge). The proxy
// box that #235 rasterises.
sdf_player_bounds :: proc(scene: Sdf_Scene, player: int) -> Aabb {
	box := Aabb {
		min = {SDF_FAR, SDF_FAR, SDF_FAR},
		max = {-SDF_FAR, -SDF_FAR, -SDF_FAR},
	}
	for n in 0 ..< scene.count[player] {
		prim := scene.prims[player][n]
		for i in 0 ..< sdf_prim_ends(prim) {
			for axis in 0 ..< 3 {
				box.min[axis] = min(box.min[axis], prim.p[i][axis] - prim.r[i])
				box.max[axis] = max(box.max[axis], prim.p[i][axis] + prim.r[i])
			}
		}
	}
	grow := core.V3{SMOOTH_K, SMOOTH_K, SMOOTH_K}
	return {box.min - grow, box.max + grow}
}

// sdf_pack writes the scene for the shader's `RGBA32F` data texture (ADR 0008 decision 3) and returns the floats
// written, `SDF_PACK_FLOATS`; an `out` shorter than that is the caller's error: nothing is written and it returns 0.
//
// Layout (the contract with #235's GLSL, read with `texelFetch`): `SDF_PRIMS_PER_PLAYER` slots for player 0, then as
// many for player 1; slot `i` of player `p` starts at texel `(p·SDF_PRIMS_PER_PLAYER + i)·SDF_TEXELS_PER_PRIM`.
//   texel 0: (p[0].xyz, r[0])
//   texel 1: (p[1].xyz, r[1])
//   texel 2: (p[2].xyz, r[2])
//   texel 3: (color.rgb, tag), tag = f32(kind) + SDF_TAG_KINDS·f32(group), an exact small integer; decode it as
//            integers: `int t = int(tag); kind = t % 4; group = t / 4` (a float `tag / 4.0` is not the group)
//            (kind 0 Round_Cone, 1 Slab, 2 Sphere; group 0 Torso, 1 Attached, 2 Other).
// Unused points and radii are 0. A slot past `count` is padding: a Sphere at the origin with radius −SDF_FAR, group
// Other, colour 0, so it is never the nearest primitive. Only the distance may read it as is: anything else built
// from the texture (analytic AO, shadow frustum, bounds) must skip slots with `r0 < 0`. `sdf_scene_build` always
// fills all 27 slots, so today there is no padding; the rule keeps the shader correct if that changes.
// Since the limb sort (#264), cutting `count` drops the last limb's tail, not spare slots: a change that drops
// primitives must also shrink the limb ranges (`Sdf_Scene.limbs`), which `sdf_pack` cuts to `count`.
// Then the limb rows (#264), player 0's limbs in Sdf_Limb order and then player 1's: row SDF_LIMB_ROW0 + p·SDF_LIMBS + l
//   texel SDF_LIMB_TEXEL_SPHERE: (centre.xyz, r) of `bounds[p][l]`
//   texel SDF_LIMB_TEXEL_RANGE:  (first, end, 0, 0) = `limbs[l]` cut to `count[p]` (padding is never visited)
//   other texels: 0.
sdf_pack :: proc(scene: Sdf_Scene, out: []f32) -> int {
	if len(out) < SDF_PACK_FLOATS {return 0}
	pad := Sdf_Prim {
		kind  = .Sphere,
		group = .Other,
		r     = {-SDF_FAR, 0, 0},
	}
	for p in 0 ..< core.PLAYER_COUNT {
		for i in 0 ..< SDF_PRIMS_PER_PLAYER {
			prim := i < scene.count[p] ? scene.prims[p][i] : pad
			o := out[(p * SDF_PRIMS_PER_PLAYER + i) * SDF_FLOATS_PER_PRIM:][:SDF_FLOATS_PER_PRIM]
			for k in 0 ..< SDF_TEXEL_POINTS {
				o[SDF_FLOATS_PER_TEXEL * k + 0] = f32(prim.p[k].x)
				o[SDF_FLOATS_PER_TEXEL * k + 1] = f32(prim.p[k].y)
				o[SDF_FLOATS_PER_TEXEL * k + 2] = f32(prim.p[k].z)
				o[SDF_FLOATS_PER_TEXEL * k + 3] = f32(prim.r[k])
			}
			tail := o[SDF_FLOATS_PER_TEXEL * SDF_TEXEL_COLOR_TAG:]
			tail[0] = f32(prim.color.r)
			tail[1] = f32(prim.color.g)
			tail[2] = f32(prim.color.b)
			tail[3] = f32(prim.kind) + SDF_TAG_KINDS * f32(prim.group)
		}
	}
	for p in 0 ..< core.PLAYER_COUNT {
		for limb in Sdf_Limb {
			row := SDF_LIMB_ROW0 + p * SDF_LIMBS + int(limb)
			o := out[row * SDF_FLOATS_PER_PRIM:][:SDF_FLOATS_PER_PRIM]
			for &f in o {f = 0}
			b := scene.bounds[p][limb]
			sphere := o[SDF_FLOATS_PER_TEXEL * SDF_LIMB_TEXEL_SPHERE:]
			sphere[0], sphere[1], sphere[2], sphere[3] =
				f32(b.centre.x), f32(b.centre.y), f32(b.centre.z), f32(b.r)
			r := scene.limbs[limb]
			end := min(r.end, scene.count[p])
			slots := o[SDF_FLOATS_PER_TEXEL * SDF_LIMB_TEXEL_RANGE:]
			slots[0], slots[1] = f32(min(r.first, end)), f32(end)
		}
	}
	return SDF_PACK_FLOATS
}
