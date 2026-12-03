package render

import "app:core"
import "core:math"
import "core:math/rand"
import "core:testing"

// The limb cull of #264: `sdf_eval_culled` and `ao_visibility_culled` must give exactly the unculled values, on real
// poses (tests/fixtures/tiny_db.txt), on the hand-built test player and on random poses around them.

@(private = "file")
CULL_DB :: #load("../../tests/fixtures/tiny_db.txt")

// CULL_SEED fixes the random poses, points and normals: each test seeds its own generator with it (`context` changes
// last only for the scope that makes them, so a helper cannot do it for its caller). CULL_JITTER (m) moves each joint of a random pose up to this much along
// each axis: limbs cross, overlap and stretch far beyond a real pose. CULL_POSES random poses, CULL_POINTS random
// points per player and pose, CULL_BOUNDARY_DIRS directions per limb sphere for the boundary points.
@(private = "file")
CULL_SEED :: 264
@(private = "file")
CULL_JITTER :: 0.35
@(private = "file")
CULL_POSES :: 24
@(private = "file")
CULL_POINTS :: 400
@(private = "file")
CULL_BOUNDARY_DIRS :: 16

// CULL_MARGIN (m) grows the sampling box past the proxy box, so some points lie outside every limb sphere. CULL_STEP
// (m) puts boundary points just inside and just outside a threshold (a limb sphere, SMOOTH_K, AO_MAX_DIST): 1 mm is far
// above f64 rounding and well inside each threshold's scale.
@(private = "file")
CULL_MARGIN :: 0.2
@(private = "file")
CULL_STEP :: 1e-3

// cull_poses returns the fixture's positions, then random poses: each one a fixture position (or the test player) with
// every joint jittered. Allocates in the temp allocator.
@(private = "file")
cull_poses :: proc(t: ^testing.T) -> []core.Position {
	seqs, err := core.parse_db(CULL_DB, context.temp_allocator)
	testing.expect(t, err == nil)
	poses := make([dynamic]core.Position, context.temp_allocator)
	for s in seqs {
		append(&poses, ..s.positions)
	}
	testing.expect(t, len(poses) > 0)
	standing: core.Position
	for &pl, p in standing {
		for j, joint in sdf_cull_standing() {
			pl[joint] = j + {f64(p), 0, 0}
		}
	}
	append(&poses, standing)
	bases := len(poses)
	for i in 0 ..< CULL_POSES {
		pos := poses[i % bases]
		for &pl in pos {
			for &j in pl {
				j += cull_rand_v3(CULL_JITTER)
			}
		}
		append(&poses, pos)
	}
	return poses[:]
}

// sdf_cull_standing is a standing player at the origin (arms out), so the cull also sees a pose with spread limbs.
@(private = "file")
sdf_cull_standing :: proc() -> (pl: core.Player) {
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
	return
}

// cull_rand_v3 is uniform in the cube [−h, h]³.
@(private = "file")
cull_rand_v3 :: proc(h: f64) -> core.V3 {
	return {rand.float64_range(-h, h), rand.float64_range(-h, h), rand.float64_range(-h, h)}
}

// CULL_MIN_LENGTH2: a sample this close to the centre is rejected, so normalising it is well conditioned.
@(private = "file")
CULL_MIN_LENGTH2 :: 1e-6

// cull_rand_dir is a random unit vector (rejection sampling in the unit ball).
@(private = "file")
cull_rand_dir :: proc() -> core.V3 {
	for {
		v := cull_rand_v3(1)
		l2 := v.x * v.x + v.y * v.y + v.z * v.z
		if l2 > CULL_MIN_LENGTH2 && l2 <= 1 {return v / math.sqrt(l2)}
	}
}

// cull_points returns the test points for player `p` of `scene`: random in its proxy box grown by CULL_MARGIN, then
// for each limb sphere points just inside and outside it and at its AO_MAX_DIST shell, and points within SMOOTH_K of
// each torso slab corner (where the `smin` blends). Temp allocator.
@(private = "file")
cull_points :: proc(scene: Sdf_Scene, p: int) -> []core.V3 {
	scene := scene
	out := make([dynamic]core.V3, context.temp_allocator)
	box := sdf_player_bounds(scene, p)
	lo := box.min - {CULL_MARGIN, CULL_MARGIN, CULL_MARGIN}
	hi := box.max + {CULL_MARGIN, CULL_MARGIN, CULL_MARGIN}
	for _ in 0 ..< CULL_POINTS {
		append(
			&out,
			core.V3 {
				rand.float64_range(lo.x, hi.x),
				rand.float64_range(lo.y, hi.y),
				rand.float64_range(lo.z, hi.z),
			},
		)
	}
	for limb in Sdf_Limb {
		b := scene.bounds[p][limb]
		for _ in 0 ..< CULL_BOUNDARY_DIRS {
			dir := cull_rand_dir()
			for shell in ([?]f64{b.r, b.r + SMOOTH_K, b.r + AO_MAX_DIST}) {
				append(
					&out,
					b.centre + dir * (shell - CULL_STEP),
					b.centre + dir * (shell + CULL_STEP),
				)
			}
		}
	}
	for prim in scene.prims[p][:scene.count[p]] {
		if prim.group != .Torso {continue}
		for i in 0 ..< SDF_TEXEL_POINTS {
			for _ in 0 ..< CULL_BOUNDARY_DIRS {
				dir := cull_rand_dir()
				for gap in ([?]f64{CULL_STEP, SMOOTH_K / 2, SMOOTH_K - CULL_STEP}) {
					append(&out, prim.p[i] + dir * (prim.r[i] + gap))
				}
			}
		}
	}
	return out[:]
}

@(test)
test_sdf_limbs_layout :: proc(t: ^testing.T) {
	// Each limb is a contiguous run of slots, in Sdf_Limb order, covering every slot; its primitives carry its tag.
	defer free_all(context.temp_allocator)
	state := rand.create(CULL_SEED)
	context.random_generator = rand.default_random_generator(&state)
	want := [Sdf_Limb]int {
		.Torso     = 3, // pelvis and the two torso slabs
		.Head      = 2, // Neck–Head, split
		.Left_Arm  = 5, // upper arm, forearm (split), wrist–hand, hand–fingers
		.Right_Arm = 5,
		.Left_Leg  = 6, // thigh and shin (split), toe–heel, foot slab
		.Right_Leg = 6,
	}
	for pos in cull_poses(t) {
		scene: Sdf_Scene
		sdf_scene_build(pos, THEMES[.Night], &scene)
		next := 0
		for limb in Sdf_Limb {
			r := scene.limbs[limb]
			testing.expect_value(t, r.first, next)
			testing.expect_value(t, r.end - r.first, want[limb])
			next = r.end
			for p in 0 ..< core.PLAYER_COUNT {
				for prim in scene.prims[p][r.first:r.end] {
					testing.expect_value(t, prim.limb, limb)
				}
			}
		}
		testing.expect_value(t, next, SDF_PRIMS_PER_PLAYER)
	}
}

@(test)
test_sdf_limb_spheres_bound :: proc(t: ^testing.T) {
	// Every end sphere of a limb's primitives is inside the limb sphere, and the gap to it is a lower bound of each
	// of its primitives' distances at every test point (the property the cull rests on).
	defer free_all(context.temp_allocator)
	state := rand.create(CULL_SEED)
	context.random_generator = rand.default_random_generator(&state)
	for pos in cull_poses(t) {
		scene: Sdf_Scene
		sdf_scene_build(pos, THEMES[.Night], &scene)
		for p in 0 ..< core.PLAYER_COUNT {
			for limb in Sdf_Limb {
				b := scene.bounds[p][limb]
				r := scene.limbs[limb]
				for prim in scene.prims[p][r.first:r.end] {
					for i in 0 ..< sdf_prim_ends(prim) {
						d := prim.p[i] - b.centre
						far := math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z) + prim.r[i]
						testing.expectf(
							t,
							far <= b.r - SDF_LIMB_SLACK / 2,
							"%v %v: %v > %v",
							limb,
							prim,
							far,
							b.r,
						)
					}
				}
			}
			for q in cull_points(scene, p) {
				for prim in scene.prims[p][:scene.count[p]] {
					gap := sdf_limb_gap(scene, p, prim.limb, q)
					d := sdf_prim_dist(prim, q)
					testing.expectf(
						t,
						gap <= d,
						"%v at %v: gap %v > distance %v",
						prim.limb,
						q,
						gap,
						d,
					)
				}
			}
		}
	}
}

@(test)
test_sdf_eval_culled_exact :: proc(t: ^testing.T) {
	// The culled distance is the full one, bit for bit, and the colour the player's.
	defer free_all(context.temp_allocator)
	state := rand.create(CULL_SEED)
	context.random_generator = rand.default_random_generator(&state)
	checked, skipped := 0, 0
	for pos in cull_poses(t) {
		scene: Sdf_Scene
		sdf_scene_build(pos, THEMES[.Night], &scene)
		for p in 0 ..< core.PLAYER_COUNT {
			for q in cull_points(scene, p) {
				want := sdf_eval(scene, p, q)
				got, colour := sdf_eval_culled(scene, p, q)
				testing.expectf(
					t,
					got == want,
					"player %d at %v: culled %v, full %v",
					p,
					q,
					got,
					want,
				)
				testing.expect_value(t, colour, THEMES[.Night].players[p])
				checked += 1
				if cull_skips_some(scene, p, q) {skipped += 1}
			}
		}
	}
	// The test means something only if the cull does skip limbs on many of the points.
	testing.expectf(
		t,
		skipped > checked / 2,
		"the cull skipped limbs on %d of %d points",
		skipped,
		checked,
	)
}

// cull_skips_some reports whether `sdf_eval_culled` skips some limb at `q` (recomputed with its rule).
@(private = "file")
cull_skips_some :: proc(scene: Sdf_Scene, p: int, q: core.V3) -> bool {
	scene := scene
	nearest := SDF_FAR
	for prim in scene.prims[p][:scene.count[p]] {
		nearest = min(nearest, sdf_prim_dist(prim, q))
	}
	for limb in Sdf_Limb {
		if sdf_limb_gap(scene, p, limb, q) >= nearest + SMOOTH_K {return true}
	}
	return false
}

@(test)
test_ao_visibility_culled_exact :: proc(t: ^testing.T) {
	// The culled AO is the full one, bit for bit, for random normals at every test point of both players.
	defer free_all(context.temp_allocator)
	state := rand.create(CULL_SEED)
	context.random_generator = rand.default_random_generator(&state)
	checked, occluded := 0, 0
	for pos in cull_poses(t) {
		scene: Sdf_Scene
		sdf_scene_build(pos, THEMES[.Night], &scene)
		for p in 0 ..< core.PLAYER_COUNT {
			for q in cull_points(scene, p) {
				n := cull_rand_dir()
				want := ao_visibility(scene, q, n)
				got := ao_visibility_culled(scene, q, n)
				testing.expectf(t, got == want, "at %v n %v: culled %v, full %v", q, n, got, want)
				checked += 1
				if want < 1 {occluded += 1}
			}
		}
	}
	testing.expectf(t, occluded > checked / 4, "only %d of %d points occluded", occluded, checked)
}

@(test)
test_sdf_pack_limb_rows :: proc(t: ^testing.T) {
	// After the primitives, one row per limb and player: (centre, r) then (first, end).
	defer free_all(context.temp_allocator)
	state := rand.create(CULL_SEED)
	context.random_generator = rand.default_random_generator(&state)
	scene: Sdf_Scene
	sdf_scene_build(cull_poses(t)[0], THEMES[.Night], &scene)
	buf: [SDF_PACK_FLOATS]f32
	testing.expect_value(t, sdf_pack(scene, buf[:]), SDF_PACK_FLOATS)
	for p in 0 ..< core.PLAYER_COUNT {
		for limb in Sdf_Limb {
			row := buf[(SDF_LIMB_ROW0 + p * SDF_LIMBS + int(limb)) *
			SDF_FLOATS_PER_PRIM:][:SDF_FLOATS_PER_PRIM]
			b := scene.bounds[p][limb]
			sphere := row[SDF_LIMB_TEXEL_SPHERE * SDF_FLOATS_PER_TEXEL:]
			testing.expect_value(t, sphere[0], f32(b.centre.x))
			testing.expect_value(t, sphere[1], f32(b.centre.y))
			testing.expect_value(t, sphere[2], f32(b.centre.z))
			testing.expect_value(t, sphere[3], f32(b.r))
			slots := row[SDF_LIMB_TEXEL_RANGE * SDF_FLOATS_PER_TEXEL:]
			testing.expect_value(t, int(slots[0]), scene.limbs[limb].first)
			testing.expect_value(t, int(slots[1]), scene.limbs[limb].end)
			testing.expect_value(t, slots[2], 0)
			testing.expect_value(t, slots[3], 0)
			for f in row[(SDF_LIMB_TEXEL_RANGE + 1) * SDF_FLOATS_PER_TEXEL:] {
				testing.expect_value(t, f, 0)
			}
		}
	}
}

@(test)
test_sdf_limb_sphere_empty :: proc(t: ^testing.T) {
	// No primitives: a sphere no point is ever near, so the cull always skips it.
	b := sdf_limb_sphere({})
	testing.expect_value(t, b.r, -SDF_FAR)
}
