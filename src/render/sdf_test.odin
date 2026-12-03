package render

import "app:core"
import "core:math"
import "core:mem"
import "core:testing"

// SDF_EXACT_EPS: points built to lie exactly on a primitive's surface give 0 up to a few ulps of the sqrt and the
// barycentric weights (values about 1 m, so ~1e-16). 1e-12 is far above that rounding and far below a visible size.
SDF_EXACT_EPS :: 1e-12

// SDF_FLANK_EPS: a round cone is the convex hull of its end spheres, so next to an end with the smaller radius the
// flank lies outside that sphere by `r·(1 − cos α)`, `sin α = Δr / length`. For the foot (Toe 0.025, Heel 0.03,
// 0.23 m apart) that is ≈ 6 µm: a point on the toe's sphere is ≈ −6 µm inside. 1e-5 covers it, nothing more.
SDF_FLANK_EPS :: 1e-5

// sdf_test_player is a hand-built standing player (y up, facing +z, arms out to the sides, hands bent down), joints
// far enough apart that each test point has a known nearest set of primitives. `shift` moves the whole player.
@(private = "file")
sdf_test_player :: proc(shift: core.V3) -> (pl: core.Player) {
	pl[.Head] = {0, 1.7, 0}
	pl[.Neck] = {0, 1.5, 0}
	pl[.LeftShoulder] = {0.2, 1.4, 0}
	pl[.RightShoulder] = {-0.2, 1.4, 0}
	pl[.Core] = {0, 1.0, 0}
	pl[.LeftHip] = {0.12, 0.9, 0}
	pl[.RightHip] = {-0.12, 0.9, 0}
	pl[.LeftKnee] = {0.12, 0.5, 0}
	pl[.RightKnee] = {-0.12, 0.5, 0}
	pl[.LeftAnkle] = {0.12, 0.08, 0}
	pl[.RightAnkle] = {-0.12, 0.08, 0}
	pl[.LeftHeel] = {0.12, 0.03, -0.05}
	pl[.RightHeel] = {-0.12, 0.03, -0.05}
	pl[.LeftToe] = {0.12, 0.025, 0.18}
	pl[.RightToe] = {-0.12, 0.025, 0.18}
	pl[.LeftElbow] = {0.5, 1.4, 0}
	pl[.RightElbow] = {-0.5, 1.4, 0}
	pl[.LeftWrist] = {0.76, 1.4, 0}
	pl[.RightWrist] = {-0.77, 1.4, 0}
	pl[.LeftHand] = {0.76, 1.32, 0}
	pl[.RightHand] = {-0.77, 1.32, 0}
	pl[.LeftFingers] = {0.76, 1.24, 0}
	pl[.RightFingers] = {-0.77, 1.24, 0}
	for &j in pl {
		j += shift
	}
	return
}

// SDF_OUTSIDE_STEP (m) puts a sample point just outside a bounding box face: any positive step works, 1 mm is far
// above f64 rounding at 1 m.
SDF_OUTSIDE_STEP :: 1e-3

// SDF_TEST_SHIFT puts player 1 two metres to the side of player 0.
SDF_TEST_SHIFT :: core.V3{2, 0, 0}

@(private = "file")
sdf_test_position :: proc() -> core.Position {
	return {sdf_test_player({}), sdf_test_player(SDF_TEST_SHIFT)}
}

@(private = "file")
sdf_test_scene :: proc() -> (s: Sdf_Scene) {
	sdf_scene_build(sdf_test_position(), THEMES[.Night], &s)
	return
}

@(private = "file")
r_of :: proc(j: core.Joint) -> f64 {
	return core.JOINT_DEFS[j].radius
}

@(private = "file")
dot3 :: proc(a, b: core.V3) -> f64 {
	return a.x * b.x + a.y * b.y + a.z * b.z
}

@(private = "file")
len3 :: proc(v: core.V3) -> f64 {
	return math.sqrt(dot3(v, v))
}

// hard_min is the plain union of all of a player's primitives: what `sdf_eval` would be without `smin`.
@(private = "file")
hard_min :: proc(s: Sdf_Scene, player: int, p: core.V3) -> f64 {
	d := SDF_FAR
	for i in 0 ..< s.count[player] {
		d = min(d, sdf_prim_dist(s.prims[player][i], p))
	}
	return d
}

// slab_fwd is the slab's unit normal, computed from the same triangle as `fat_triangle_points`, not assumed.
@(private = "file")
slab_fwd :: proc(pl: core.Player, tri: [3]core.Joint) -> core.V3 {
	a, b, c := pl[tri[0]], pl[tri[1]], pl[tri[2]]
	return normalize(cross(b - a, c - a))
}

@(test)
test_sdf_inside_joint_and_limb :: proc(t: ^testing.T) {
	s := sdf_test_scene()
	pl := sdf_test_player({})
	for j in core.Joint {
		d := sdf_eval(s, 0, pl[j])
		testing.expectf(t, d < 0, "joint %v: %v, want < 0", j, d)
	}
	for seg in core.SEGMENTS {
		if !seg.visible {continue}
		mid := (pl[seg.ends[0]] + pl[seg.ends[1]]) / 2
		d := sdf_eval(s, 0, mid)
		testing.expectf(t, d < 0, "limb %v: %v, want < 0", seg.ends, d)
	}
}

@(test)
test_sdf_players_independent :: proc(t: ^testing.T) {
	s := sdf_test_scene()
	between := core.V3{1, 1, 0}
	for p in 0 ..< core.PLAYER_COUNT {
		d := sdf_eval(s, p, between)
		testing.expectf(t, d > 0, "player %d between the players: %v, want > 0", p, d)
	}
	// Player 1's Core is inside player 1 only.
	other := sdf_test_player(SDF_TEST_SHIFT)[.Core]
	testing.expect(t, sdf_eval(s, 1, other) < 0)
	testing.expect(t, sdf_eval(s, 0, other) > 0)
	// Moving player 1 onto player 0 changes nothing for player 0.
	moved: Sdf_Scene
	pos := sdf_test_position()
	pos[1] = sdf_test_player({0.05, 0, 0.02})
	sdf_scene_build(pos, THEMES[.Night], &moved)
	for j in core.Joint {
		q := pos[0][j] + {0.01, 0.02, 0.03}
		testing.expect_value(t, sdf_eval(moved, 0, q), sdf_eval(s, 0, q))
	}
}

@(test)
test_sdf_wrist_no_bulge :: proc(t: ^testing.T) {
	s := sdf_test_scene()
	pl := sdf_test_player({})
	// Away from the forearm (+x) and from the hand (+y): only the wrist's sphere is there.
	dir := normalize({1, 1, 0})
	p := pl[.LeftWrist] + dir * r_of(.LeftWrist)
	d := sdf_eval(s, 0, p)
	testing.expectf(t, abs(d) <= SDF_EXACT_EPS, "wrist surface: %v, want 0", d)
}

@(test)
test_sdf_torso_face_no_bulge :: proc(t: ^testing.T) {
	s := sdf_test_scene()
	pl := sdf_test_player({})
	tri := FAT_TRIANGLES[2] // (LeftShoulder, Core, RightShoulder)
	q := (pl[tri[0]] + pl[tri[1]] + pl[tri[2]]) / 3
	r := (r_of(tri[0]) + r_of(tri[1]) + r_of(tri[2])) / 3
	fwd := slab_fwd(pl, tri)
	for side in ([2]f64{1, -1}) {
		d := sdf_eval(s, 0, q + fwd * (side * r))
		testing.expectf(t, abs(d) <= SDF_EXACT_EPS, "torso face, side %v: %v, want 0", side, d)
	}
}

@(test)
test_sdf_foot_toe_corner :: proc(t: ^testing.T) {
	s := sdf_test_scene()
	pl := sdf_test_player({})
	for tri in FAT_TRIANGLES[3:] {
		// The toe corner, not the ankle's (which can fall inside the Ankle–Knee cone).
		toe := tri[2]
		p := pl[toe] + slab_fwd(pl, tri) * r_of(toe)
		d := sdf_eval(s, 0, p)
		testing.expectf(t, abs(d) <= SDF_FLANK_EPS, "toe corner %v: %v, want ≈ 0", toe, d)
	}
}

@(test)
test_sdf_fillet_at_torso_corners :: proc(t: ^testing.T) {
	s := sdf_test_scene()
	pl := sdf_test_player({})
	// Neck: the slab corner and the neck half of Neck–Head are both exactly 0 there, so the bulge is the full k/4.
	upper := FAT_TRIANGLES[1]
	neck := pl[.Neck] + slab_fwd(pl, upper) * r_of(.Neck)
	testing.expect(t, abs(hard_min(s, 0, neck)) <= SDF_EXACT_EPS)
	d := sdf_eval(s, 0, neck)
	testing.expectf(
		t,
		abs(d + SMOOTH_K / 4) <= SDF_EXACT_EPS,
		"neck: %v, want %v",
		d,
		-SMOOTH_K / 4,
	)
	// Shoulders and hips: the point is on both the slab corner and the attached cone's big end cap (the flank leaves
	// the bigger sphere past its centre), so both are 0 and the fillet is the full k/4, the spec's [−k/4, 0] bound.
	corners := [?]struct {
		tri: [3]core.Joint,
		j:   core.Joint,
	} {
		{upper, .LeftShoulder},
		{upper, .RightShoulder},
		{FAT_TRIANGLES[0], .LeftHip},
		{FAT_TRIANGLES[0], .RightHip},
	}
	for c in corners {
		p := pl[c.j] + slab_fwd(pl, c.tri) * r_of(c.j)
		h := hard_min(s, 0, p)
		testing.expectf(t, abs(h) <= SDF_EXACT_EPS, "%v: hard min %v, want 0", c.j, h)
		d = sdf_eval(s, 0, p)
		testing.expectf(
			t,
			abs(d + SMOOTH_K / 4) <= SDF_EXACT_EPS,
			"%v: %v, want %v",
			c.j,
			d,
			-SMOOTH_K / 4,
		)
	}
}

@(test)
test_sdf_slab_seams_hard :: proc(t: ^testing.T) {
	s := sdf_test_scene()
	pl := sdf_test_player({})
	// Shared shoulder edge of the two torso slabs, at its midpoint.
	edge := (pl[.LeftShoulder] + pl[.RightShoulder]) / 2
	r := (r_of(.LeftShoulder) + r_of(.RightShoulder)) / 2
	p := edge + slab_fwd(pl, FAT_TRIANGLES[2]) * r
	d := sdf_eval(s, 0, p)
	testing.expectf(t, abs(d) <= SDF_EXACT_EPS, "shoulder edge: %v, want 0", d)
	// Core, shared by the lower torso slab and the pelvis.
	p = pl[.Core] + slab_fwd(pl, FAT_TRIANGLES[0]) * r_of(.Core)
	d = sdf_eval(s, 0, p)
	testing.expectf(t, abs(d) <= SDF_EXACT_EPS, "core: %v, want 0", d)
}

@(test)
test_sdf_round_cone_values :: proc(t: ^testing.T) {
	// Big end at the origin (0.2), small end at x = 1 (0.1): sin α = 0.1, the flank's outward normal (0.1, √0.99).
	c := sdf_cone({0, 0, 0}, {1, 0, 0}, 0.2, 0.1, .Other, {})
	testing.expect_value(t, c.kind, Sdf_Kind.Round_Cone)
	cases := [?]struct {
		p:    core.V3,
		want: f64,
	} {
		{{-0.5, 0, 0}, 0.3}, // big cap
		{{1.5, 0, 0}, 0.4}, // small cap
		{{0, 0, 0}, -0.2}, // big end centre
		{{0.5, 1, 0}, math.sqrt(0.99) - 0.15}, // slanted side
		{{0.5, 0, -1}, math.sqrt(0.99) - 0.15}, // same, other direction around the axis
	}
	for tc in cases {
		d := sdf_prim_dist(c, tc.p)
		testing.expectf(t, abs(d - tc.want) <= SDF_EXACT_EPS, "%v: %v, want %v", tc.p, d, tc.want)
	}
}

@(test)
test_sdf_degenerate_cone :: proc(t: ^testing.T) {
	points := [?]core.V3{{0, 0, 0}, {0.3, -0.2, 0.1}, {0.01, 0.002, 0}}
	// Coincident ends.
	c := sdf_cone({0, 0, 0}, {0, 0, 0}, 0.03, 0.05, .Attached, {})
	testing.expect_value(t, c.kind, Sdf_Kind.Sphere)
	testing.expect_value(t, c.group, Sdf_Group.Attached)
	for p in points {
		testing.expect_value(t, sdf_prim_dist(c, p), len3(p) - 0.05)
	}
	// One sphere inside the other: |a − b| = 0.01 ≤ |0.05 − 0.03|; the larger is at b.
	b := core.V3{0.01, 0, 0}
	c = sdf_cone({0, 0, 0}, b, 0.03, 0.05, .Other, {})
	testing.expect_value(t, c.kind, Sdf_Kind.Sphere)
	for p in points {
		testing.expect_value(t, sdf_prim_dist(c, p), len3(p - b) - 0.05)
	}
	// Equality (|a − b| = |ra − rb| exactly: binary-exact values) is degenerate too.
	c = sdf_cone({0, 0, 0}, {0.5, 0, 0}, 0.75, 0.25, .Other, {})
	testing.expect_value(t, c.kind, Sdf_Kind.Sphere)
	testing.expect_value(t, c.p[0], core.V3{0, 0, 0})
	testing.expect_value(t, c.r[0], 0.75)
	// Just above equality it is a round cone.
	c = sdf_cone({0, 0, 0}, {0.5, 0, 0}, 0.75, 0.375, .Other, {})
	testing.expect_value(t, c.kind, Sdf_Kind.Round_Cone)
}

@(test)
test_sdf_degenerate_slab :: proc(t: ^testing.T) {
	// Three distinct collinear corners (cross product exactly 0): the slab is the union of its edges, radius
	// interpolated along each edge. Binary-exact values, so the expected distances are exact.
	slab := Sdf_Prim {
		kind = .Slab,
		p    = {{0, 0, 0}, {1, 0, 0}, {2, 0, 0}},
		r    = {0.25, 0.5, 0.125},
	}
	cases := [?]struct {
		p:    core.V3,
		want: f64,
	} {


		// On the line, inside edge 0–1 and edge 1–2: the edge's own interpolated radius is the largest there (the long
		// edge 2–0 interpolates 0.25 → 0.125 and gives less).
		{{0.5, 0, 0}, -0.375}, // r = (0.25 + 0.5) / 2
		{{1.5, 0, 0}, -0.3125}, // r = (0.5 + 0.125) / 2
		{{-1, 0, 0}, 1 - 0.25}, // beyond corner 0
		{{3, 0, 0}, 1 - 0.125}, // beyond corner 2
	}
	for tc in cases {
		d := sdf_prim_dist(slab, tc.p)
		testing.expectf(t, abs(d - tc.want) <= SDF_EXACT_EPS, "%v: %v, want %v", tc.p, d, tc.want)
	}
}

@(test)
test_sdf_degenerate_position :: proc(t: ^testing.T) {
	// A position with every joint at the origin: cones become spheres and slabs collapse to a point; nothing is NaN.
	pos: core.Position
	s: Sdf_Scene
	sdf_scene_build(pos, THEMES[.Night], &s)
	for p in 0 ..< core.PLAYER_COUNT {
		testing.expect_value(t, s.count[p], SDF_PRIMS_PER_PLAYER)
		for q in ([?]core.V3{{0, 0, 0}, {0.3, 0.1, 0}, {0, 0, 1}}) {
			d := sdf_eval(s, p, q)
			testing.expectf(t, !math.is_nan(d), "player %d at %v: NaN", p, q)
			testing.expectf(
				t,
				d <= len3(q) - core.JOINT_DEFS[.Head].radius + SDF_EXACT_EPS,
				"%v: %v",
				q,
				d,
			)
		}
	}
}

@(test)
test_sdf_smin :: proc(t: ^testing.T) {
	for a in ([?]f64{-0.3, 0, 0.02, 1}) {
		testing.expect_value(t, smin_poly(a, a, SMOOTH_K), a - SMOOTH_K / 4)
		testing.expect_value(t, smin_poly(a, a + SMOOTH_K, SMOOTH_K), a)
		testing.expect_value(t, smin_poly(a + 2 * SMOOTH_K, a, SMOOTH_K), a)
		d := smin_poly(a, a + SMOOTH_K / 2, SMOOTH_K)
		testing.expectf(t, d < a && d > a - SMOOTH_K / 4, "%v: %v", a, d)
	}
}

@(test)
test_sdf_scene_build_counts :: proc(t: ^testing.T) {
	s := sdf_test_scene()
	for p in 0 ..< core.PLAYER_COUNT {
		testing.expect_value(t, s.count[p], SDF_PRIMS_PER_PLAYER)
		kinds: [Sdf_Kind]int
		groups: [Sdf_Group]int
		for prim in s.prims[p][:s.count[p]] {
			kinds[prim.kind] += 1
			groups[prim.group] += 1
			testing.expect_value(t, prim.color, THEMES[.Night].players[p])
		}
		testing.expect_value(t, kinds[.Round_Cone], 22)
		testing.expect_value(t, kinds[.Slab], 5)
		testing.expect_value(t, kinds[.Sphere], 0)
		testing.expect_value(t, groups[.Torso], 3)
		testing.expect_value(t, groups[.Attached], 5)
		testing.expect_value(t, groups[.Other], 19)
	}
	// The attached cones each have an end at a torso corner joint: both upper arms, the hip half of each thigh and
	// the neck half of Neck–Head.
	pl := sdf_test_player({})
	want := [?]core.V3 {
		pl[.LeftShoulder],
		pl[.RightShoulder],
		pl[.LeftHip],
		pl[.RightHip],
		pl[.Neck],
	}
	for w in want {
		found := false
		for prim in s.prims[0][:s.count[0]] {
			if prim.group == .Attached && (prim.p[0] == w || prim.p[1] == w) {found = true}
		}
		testing.expectf(t, found, "no attached cone at %v", w)
	}
	// No call under test allocates: any allocation panics. Scoped, so the expectations above keep their allocator.
	{
		context.allocator = mem.panic_allocator()
		context.temp_allocator = mem.panic_allocator()
		built: Sdf_Scene
		sdf_scene_build(sdf_test_position(), THEMES[.Night], &built)
		_ = sdf_eval(built, 0, {0, 1, 0})
		_, _ = sdf_eval_culled(built, 0, {0, 1, 0})
		_ = sdf_player_bounds(built, 0)
		buf: [SDF_PACK_FLOATS]f32
		_ = sdf_pack(built, buf[:])
	}
}

@(test)
test_sdf_player_bounds :: proc(t: ^testing.T) {
	s := sdf_test_scene()
	for p in 0 ..< core.PLAYER_COUNT {
		box := sdf_player_bounds(s, p)
		for prim in s.prims[p][:s.count[p]] {
			n := 1
			switch prim.kind {
			case .Sphere:
				n = 1
			case .Round_Cone:
				n = 2
			case .Slab:
				n = 3
			}
			for i in 0 ..< n {
				for axis in 0 ..< 3 {
					lo := prim.p[i][axis] - prim.r[i] - SMOOTH_K
					hi := prim.p[i][axis] + prim.r[i] + SMOOTH_K
					testing.expectf(
						t,
						box.min[axis] <= lo && box.max[axis] >= hi,
						"player %d: %v",
						p,
						prim,
					)
				}
			}
		}
		// Points just outside each face of the box are outside the body.
		c := (box.min + box.max) / 2
		for axis in 0 ..< 3 {
			lo, hi := c, c
			lo[axis] = box.min[axis] - SDF_OUTSIDE_STEP
			hi[axis] = box.max[axis] + SDF_OUTSIDE_STEP
			testing.expect(t, sdf_eval(s, p, lo) > 0)
			testing.expect(t, sdf_eval(s, p, hi) > 0)
		}
		corner := box.max + {SDF_OUTSIDE_STEP, SDF_OUTSIDE_STEP, SDF_OUTSIDE_STEP}
		testing.expect(t, sdf_eval(s, p, corner) > 0)
	}
}

@(test)
test_sdf_pack_layout :: proc(t: ^testing.T) {
	s := sdf_test_scene()
	buf: [SDF_PACK_FLOATS]f32
	testing.expect_value(t, sdf_pack(s, buf[:]), SDF_PACK_FLOATS)
	// The primitives' rows, then one row per limb and player (#264).
	testing.expect_value(
		t,
		SDF_PACK_FLOATS,
		(core.PLAYER_COUNT * SDF_PRIMS_PER_PLAYER + core.PLAYER_COUNT * SDF_LIMBS) *
		SDF_TEXELS_PER_PRIM *
		4,
	)
	first_cone, first_slab := -1, -1
	for prim, i in s.prims[0][:s.count[0]] {
		if prim.kind == .Round_Cone && first_cone < 0 {first_cone = i}
		if prim.kind == .Slab && first_slab < 0 {first_slab = i}
	}
	testing.expect(t, first_cone >= 0 && first_slab >= 0)
	for idx in ([2]int{first_cone, first_slab}) {
		prim := s.prims[0][idx]
		texels := buf[idx * SDF_TEXELS_PER_PRIM * 4:][:SDF_TEXELS_PER_PRIM * 4]
		for k in 0 ..< 3 {
			testing.expect_value(t, texels[4 * k + 0], f32(prim.p[k].x))
			testing.expect_value(t, texels[4 * k + 1], f32(prim.p[k].y))
			testing.expect_value(t, texels[4 * k + 2], f32(prim.p[k].z))
			testing.expect_value(t, texels[4 * k + 3], f32(prim.r[k]))
		}
		testing.expect_value(t, texels[12], f32(prim.color.r))
		testing.expect_value(t, texels[13], f32(prim.color.g))
		testing.expect_value(t, texels[14], f32(prim.color.b))
		tag := int(texels[15])
		testing.expect_value(t, Sdf_Kind(tag % 4), prim.kind)
		testing.expect_value(t, Sdf_Group(tag / 4), prim.group)
	}
	// Player 1 starts right after player 0's slots.
	p1 := buf[SDF_PRIMS_PER_PLAYER * SDF_TEXELS_PER_PRIM * 4:]
	testing.expect_value(t, p1[0], f32(s.prims[1][0].p[0].x))
	// Too small: nothing written.
	small: [SDF_PACK_FLOATS - 1]f32
	testing.expect_value(t, sdf_pack(s, small[:]), 0)
	for f in small {
		testing.expect_value(t, f, 0)
	}
}

@(test)
test_sdf_pack_pads_unused_slots :: proc(t: ^testing.T) {
	s := sdf_test_scene()
	s.count[1] = SDF_PRIMS_PER_PLAYER - 1
	buf: [SDF_PACK_FLOATS]f32
	testing.expect_value(t, sdf_pack(s, buf[:]), SDF_PACK_FLOATS)
	// Player 1's last slot, the row before the limb rows.
	last := buf[(SDF_LIMB_ROW0 - 1) * SDF_TEXELS_PER_PRIM * 4:][:SDF_TEXELS_PER_PRIM * 4]
	// An empty slot is a sphere at the origin with radius −SDF_FAR, group Other, colour 0: never the nearest primitive.
	for f, i in last[:15] {
		want := i == 3 ? f32(-SDF_FAR) : 0
		testing.expectf(t, f == want, "padding float %d: %v, want %v", i, f, want)
	}
	tag := int(last[15])
	testing.expect_value(t, Sdf_Kind(tag % 4), Sdf_Kind.Sphere)
	testing.expect_value(t, Sdf_Group(tag / 4), Sdf_Group.Other)
	// The limb ranges stop before the padding: the shader never visits it.
	for limb in Sdf_Limb {
		row := buf[(SDF_LIMB_ROW0 + SDF_LIMBS + int(limb)) * SDF_FLOATS_PER_PRIM:]
		slots := row[SDF_LIMB_TEXEL_RANGE * SDF_FLOATS_PER_TEXEL:]
		testing.expectf(
			t,
			slots[1] <= f32(s.count[1]) && slots[0] <= slots[1],
			"%v: %v",
			limb,
			slots[:2],
		)
	}
}
