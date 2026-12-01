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

// Sdf_Prim is one primitive; unused points and radii are zero.
Sdf_Prim :: struct {
	kind:  Sdf_Kind,
	group: Sdf_Group,
	p:     [3]core.V3,
	r:     [3]f64,
	color: core.V3,
}

// SDF_PRIMS_PER_PLAYER: 22 round cones (15 visible segments, the 7 with a mid radius split in two) + 5 slabs.
SDF_PRIMS_PER_PLAYER :: 27

// Sdf_Scene holds both players' primitives. `count` is always `SDF_PRIMS_PER_PLAYER` after `sdf_scene_build` (a
// degenerate cone becomes a sphere, it is never dropped); readers still honour it.
Sdf_Scene :: struct {
	prims: [core.PLAYER_COUNT][SDF_PRIMS_PER_PLAYER]Sdf_Prim,
	count: [core.PLAYER_COUNT]int,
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
SDF_PACK_FLOATS :: core.PLAYER_COUNT * SDF_PRIMS_PER_PLAYER * SDF_FLOATS_PER_PRIM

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

	for p in 0 ..< core.PLAYER_COUNT {
		pl := pos[p]
		color := theme.players[p]
		n := 0
		for seg in core.SEGMENTS {
			if !seg.visible {continue}
			ja, jb := seg.ends[0], seg.ends[1]
			ra, rb := core.JOINT_DEFS[ja].radius, core.JOINT_DEFS[jb].radius
			if mid_radius, has_mid := seg.mid_radius.?; has_mid {
				mid := (pl[ja] + pl[jb]) / 2
				out.prims[p][n] = sdf_cone(
					pl[ja],
					mid,
					ra,
					mid_radius,
					group_of(is_torso_corner[ja]),
					color,
				)
				out.prims[p][n + 1] = sdf_cone(
					mid,
					pl[jb],
					mid_radius,
					rb,
					group_of(is_torso_corner[jb]),
					color,
				)
				n += 2
			} else {
				at_torso := is_torso_corner[ja] || is_torso_corner[jb]
				out.prims[p][n] = sdf_cone(pl[ja], pl[jb], ra, rb, group_of(at_torso), color)
				n += 1
			}
		}
		for tri, i in FAT_TRIANGLES {
			out.prims[p][n] = {
				kind  = .Slab,
				group = i < TORSO_SLABS ? .Torso : .Other,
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
		out.count[p] = n
	}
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
		ends := 1
		switch prim.kind {
		case .Sphere:
			ends = 1
		case .Round_Cone:
			ends = 2
		case .Slab:
			ends = 3
		}
		for i in 0 ..< ends {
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
	return SDF_PACK_FLOATS
}
