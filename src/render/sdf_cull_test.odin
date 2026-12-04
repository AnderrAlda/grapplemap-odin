package render

import "app:core"
import "core:log"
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

@(test)
test_sdf_normal_samples_exact :: proc(t: ^testing.T) {
	// The four tetrahedron samples of the normal, in one pass over the limbs (#264, PR 3), are the full distances at
	// p + NORMAL_EPS·NORMAL_TETRAHEDRON[i], bit for bit; and the shared cull does skip limbs on many points.
	defer free_all(context.temp_allocator)
	state := rand.create(CULL_SEED)
	context.random_generator = rand.default_random_generator(&state)
	checked, skipped := 0, 0
	for pos in cull_poses(t) {
		scene: Sdf_Scene
		sdf_scene_build(pos, THEMES[.Night], &scene)
		for p in 0 ..< core.PLAYER_COUNT {
			for q in cull_points(scene, p) {
				got := sdf_eval_normal_samples(scene, p, q)
				for dir, i in NORMAL_TETRAHEDRON {
					want := sdf_eval(scene, p, q + dir * NORMAL_EPS)
					testing.expectf(
						t,
						got[i] == want,
						"player %d at %v sample %d: one pass %v, full %v",
						p,
						q,
						i,
						got[i],
						want,
					)
				}
				checked += 1
				if normal_cull_skips_some(scene, p, q) {skipped += 1}
			}
		}
	}
	testing.expectf(
		t,
		skipped > checked / 2,
		"the normal's cull skipped limbs on %d of %d points",
		skipped,
		checked,
	)
}

// normal_cull_skips_some reports whether `sdf_eval_normal_samples` skips some limb at `q`: its loop replayed (visit
// order, running nearest distances of the four samples), counting the skips instead of computing distances.
@(private = "file")
normal_cull_skips_some :: proc(scene: Sdf_Scene, p: int, q: core.V3) -> bool {
	scene := scene
	gaps: [Sdf_Limb]f64
	first := Sdf_Limb(0)
	for limb in Sdf_Limb {
		gaps[limb] = sdf_limb_gap(scene, p, limb, q)
		if gaps[limb] < gaps[first] {first = limb}
	}
	nearest := [4]f64{SDF_FAR, SDF_FAR, SDF_FAR, SDF_FAR}
	for k in 0 ..< SDF_LIMBS {
		limb := sdf_limb_visit(first, k)
		if gaps[limb] - NORMAL_REACH >=
		   max(nearest[0], nearest[1], nearest[2], nearest[3]) + SMOOTH_K {
			return true
		}
		r := scene.limbs[limb]
		for prim in scene.prims[p][r.first:min(r.end, scene.count[p])] {
			for dir, s in NORMAL_TETRAHEDRON {
				nearest[s] = min(nearest[s], sdf_prim_dist(prim, q + dir * NORMAL_EPS))
			}
		}
	}
	return false
}

@(test)
test_normal_reach_covers_tetrahedron :: proc(t: ^testing.T) {
	// Every sample is within NORMAL_REACH of p, so the gap at p minus NORMAL_REACH bounds the gap at each sample.
	for dir in NORMAL_TETRAHEDRON {
		o := dir * NORMAL_EPS
		testing.expect(t, math.sqrt(o.x * o.x + o.y * o.y + o.z * o.z) < NORMAL_REACH)
	}
}

// MARCH_RAYS rays per player and pose for the relaxed march test, from MARCH_EYE_DIST (m) beyond the proxy box's
// centre toward random points of the box. MARCH_MAX_MISMATCH: at most this fraction of rays may hit with one march and
// miss with the other (a grazing ray that only one converges on within MAX_STEPS; 4 of 3584 at MARCH_OMEGA 1.15);
// MARCH_T_TOLERANCE (m): when both hit, the hits are this close (one within HIT_EPS of the surface each, along a ray
// that is not grazing).
@(private = "file")
MARCH_RAYS :: 64
@(private = "file")
MARCH_EYE_DIST :: 3.0
@(private = "file")
MARCH_MAX_MISMATCH :: 0.002
@(private = "file")
MARCH_T_TOLERANCE :: 0.01

@(test)
test_march_relaxed_matches_plain :: proc(t: ^testing.T) {
	// The over-relaxed march (#264, PR 3, block B; the shaders' march) finds the same hits as the plain one, a little
	// apart, in fewer steps. With omega = 1 (the shaders' march after its first rejection) it is the plain march.
	defer free_all(context.temp_allocator)
	state := rand.create(CULL_SEED)
	context.random_generator = rand.default_random_generator(&state)
	rays, mismatched, far_apart := 0, 0, 0
	steps_plain, steps_relaxed := 0, 0
	for pos in cull_poses(t) {
		scene: Sdf_Scene
		sdf_scene_build(pos, THEMES[.Night], &scene)
		for p in 0 ..< core.PLAYER_COUNT {
			box := sdf_player_bounds(scene, p)
			centre := (box.min + box.max) / 2
			for _ in 0 ..< MARCH_RAYS {
				eye := centre + cull_rand_dir() * MARCH_EYE_DIST
				target := core.V3 {
					rand.float64_range(box.min.x, box.max.x),
					rand.float64_range(box.min.y, box.max.y),
					rand.float64_range(box.min.z, box.max.z),
				}
				dir := target - eye
				dir /= math.sqrt(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z)
				t_enter, t_exit, in_box := ray_box_entry(eye, dir, box)
				if !in_box {continue}
				start := max(t_enter, 0)
				plain := march_sdf(scene, p, eye, dir, start, t_exit, 1, HIT_EPS)
				reference := march_reference(scene, p, eye, dir, start, t_exit)
				testing.expectf(
					t,
					plain == reference,
					"omega 1: %v, the old loop: %v",
					plain,
					reference,
				)
				relaxed := march_sdf(scene, p, eye, dir, start, t_exit, MARCH_OMEGA, HIT_EPS)
				rays += 1
				steps_plain += plain.steps
				steps_relaxed += relaxed.steps
				if plain.hit != relaxed.hit {
					mismatched += 1
				} else if plain.hit && abs(plain.t - relaxed.t) > MARCH_T_TOLERANCE {
					far_apart += 1
				}
			}
		}
	}
	testing.expect(t, rays > 0)
	limit := int(MARCH_MAX_MISMATCH * f64(rays))
	testing.expectf(
		t,
		mismatched <= limit,
		"%d of %d rays hit with one march only",
		mismatched,
		rays,
	)
	testing.expectf(t, far_apart <= limit, "%d of %d hits far apart", far_apart, rays)
	testing.expectf(
		t,
		steps_relaxed < steps_plain,
		"relaxed %d steps, plain %d",
		steps_relaxed,
		steps_plain,
	)
	log.infof(
		"march steps over %d rays: plain %d, relaxed %d; hit with one only %d, hits > %v m apart %d",
		rays,
		steps_plain,
		steps_relaxed,
		mismatched,
		MARCH_T_TOLERANCE,
		far_apart,
	)
}

// march_reference is the march before #264's PR 3 (`t += d·SLAB_STEP_SCALE`, a hit at d < HIT_EPS, out past
// `t_exit`), written apart from `march_sdf`: with omega = 1 the two must agree exactly, steps included.
@(private = "file")
march_reference :: proc(
	scene: Sdf_Scene,
	p: int,
	origin, dir: core.V3,
	t, t_exit: f64,
) -> March_Result {
	t := t
	for i in 0 ..< MAX_STEPS {
		d := sdf_eval(scene, p, origin + dir * t)
		if d < HIT_EPS {return {t, true, i + 1}}
		t += d * SLAB_STEP_SCALE
		if t > t_exit {return {t, false, i + 1}}
	}
	return {t, false, MAX_STEPS}
}
