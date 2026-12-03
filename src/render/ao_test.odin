package render

import "app:core"
import "core:math"
import "core:testing"

// AO_TEST_EPS bounds the f64 rounding of the analytic values below.
@(private = "file")
AO_TEST_EPS :: 1e-12

// AO_TEST_SURFACE_EPS bounds the occlusion left on a primitive's own surface found by bisection (its sphere's centre
// is behind the normal, so the exact value is 0; the bisection and the finite-difference normal add rounding).
@(private = "file")
AO_TEST_SURFACE_EPS :: 1e-9

@(test)
test_ao_sphere_far :: proc(t: ^testing.T) {
	// A sphere whose gap to the point is AO_MAX_DIST or more does not occlude, even straight above the normal.
	up := core.V3{0, 1, 0}
	r := 0.2
	testing.expect_value(t, ao_sphere({}, up, {0, r + AO_MAX_DIST, 0}, r), 0)
	testing.expect_value(t, ao_sphere({}, up, {0, 10, 0}, r), 0)
}

@(test)
test_ao_sphere_touching :: proc(t: ^testing.T) {
	// A point on the sphere's surface, its normal facing the centre: Quilez's cos·(r/l)² is 1, with no falloff.
	r := 0.15
	testing.expect(t, abs(ao_sphere({}, {0, 1, 0}, {0, r, 0}, r) - 1) < AO_TEST_EPS)
}

@(test)
test_ao_sphere_analytic :: proc(t: ^testing.T) {
	// Facing the centre at distance l: (r/l)², times the gap's falloff 1 − smoothstep(0, AO_MAX_DIST, l − r).
	r, l := 0.2, 0.3
	u := (l - r) / AO_MAX_DIST
	want := (r / l) * (r / l) * (1 - u * u * (3 - 2 * u))
	testing.expect(t, abs(ao_sphere({}, {0, 1, 0}, {0, l, 0}, r) - want) < AO_TEST_EPS)
	// At 60° from the normal: cos = 1/2 halves it.
	n := core.V3{0, 0.5, math.sqrt(f64(3)) / 2}
	testing.expect(t, abs(ao_sphere({}, n, {0, l, 0}, r) - want / 2) < AO_TEST_EPS)
}

@(test)
test_ao_sphere_behind :: proc(t: ^testing.T) {
	// A sphere behind the surface (below its tangent plane), or exactly on it, does not occlude.
	up := core.V3{0, 1, 0}
	testing.expect_value(t, ao_sphere({}, up, {0, -0.25, 0}, 0.2), 0)
	testing.expect_value(t, ao_sphere({}, up, {0.25, 0, 0}, 0.2), 0)
}

@(test)
test_ao_sphere_range :: proc(t: ^testing.T) {
	// Always in [0, 1], the point inside the sphere included (clamped).
	up := core.V3{0, 1, 0}
	for c in ([]core.V3{{0, 0.05, 0}, {0.1, 0.1, 0}, {0, 0.21, 0}, {0.3, 0.2, -0.1}, {0, -0.1, 0}}) {
		o := ao_sphere({}, up, c, 0.2)
		testing.expectf(t, o >= 0 && o <= 1, "%v: %v", c, o)
	}
}

@(test)
test_ao_cone_sphere :: proc(t: ^testing.T) {
	// A round cone occludes as the sphere at the axis point closest to p, its radius interpolated there.
	a, b := core.V3{0, 0, 0}, core.V3{1, 0, 0}
	ra, rb := 0.1, 0.2
	c, r := ao_cone_sphere({0.25, 0.5, 0}, a, b, ra, rb)
	testing.expect(t, abs(c.x - 0.25) < AO_TEST_EPS && c.y == 0 && c.z == 0)
	testing.expect(t, abs(r - 0.125) < AO_TEST_EPS)
	// Past an end: that end's sphere.
	c, r = ao_cone_sphere({-1, 0.3, 0}, a, b, ra, rb)
	testing.expect_value(t, c, a)
	testing.expect_value(t, r, ra)
	c, r = ao_cone_sphere({3, 0, 0}, a, b, ra, rb)
	testing.expect_value(t, c, b)
	testing.expect_value(t, r, rb)
	// Coincident ends (l2 = 0): t = 0, the first end's sphere, as modern_ao.glsl.
	c, r = ao_cone_sphere({0.3, 0.2, 0}, a, a, ra, rb)
	testing.expect_value(t, c, a)
	testing.expect_value(t, r, ra)
}

// surface_point walks from `from` toward `to` (outside and inside `prim`) by bisection to its surface, and returns
// it with the outward normal (central differences of sdf_prim_dist).
@(private = "file")
surface_point :: proc(prim: Sdf_Prim, from, to: core.V3) -> (p, n: core.V3) {
	SURFACE_BISECTIONS :: 80
	NORMAL_H :: 1e-6
	lo, hi := from, to
	for _ in 0 ..< SURFACE_BISECTIONS {
		mid := (lo + hi) / 2
		if sdf_prim_dist(prim, mid) > 0 {lo = mid} else {hi = mid}
	}
	p = (lo + hi) / 2
	for axis in 0 ..< 3 {
		e: core.V3
		e[axis] = NORMAL_H
		n[axis] = sdf_prim_dist(prim, p + e) - sdf_prim_dist(prim, p - e)
	}
	return p, normalize(n)
}

@(test)
test_ao_prim_own_surface_uneven :: proc(t: ^testing.T) {
	// The self-occlusion risk of the plan: a tapered cone and a slab with unequal corner radii must not darken their
	// own surface either, wherever the normal tilts toward the thinner end.
	cone := Sdf_Prim {
		kind = .Round_Cone,
		p    = {{0, 0, 0}, {0.4, 0, 0}, {}},
		r    = {0.12, 0.05, 0},
	}
	slab := Sdf_Prim {
		kind = .Slab,
		p    = {{0, 0.3, 0}, {0.3, 0.3, 0}, {0, 0.3, 0.25}},
		r    = {0.1, 0.15, 0.08},
	}
	Probe :: struct {
		prim:     Sdf_Prim,
		from, to: core.V3,
	}
	probes := [?]Probe {
		{cone, {0.05, 1, 0}, {0.05, 0, 0}},
		{cone, {0.2, 0.5, 0.5}, {0.2, 0, 0}},
		{cone, {0.35, -1, 0}, {0.35, 0, 0}},
		{slab, {0.1, 1, 0.08}, {0.1, 0.3, 0.08}},
		{slab, {0.05, -1, 0.15}, {0.05, 0.3, 0.15}},
		{slab, {0.2, 1, 0.03}, {0.2, 0.3, 0.03}},
	}
	for pr in probes {
		p, n := surface_point(pr.prim, pr.from, pr.to)
		v := ao_prim_visibility(pr.prim, p, n)
		testing.expectf(
			t,
			v > 1 - AO_TEST_SURFACE_EPS,
			"%v at %v (n %v): %v",
			pr.prim.kind,
			p,
			n,
			v,
		)
	}
}

@(test)
test_ao_prim_slab_is_three_spheres :: proc(t: ^testing.T) {
	// A slab occludes as its three corner spheres (phase 4 spec): visibility is the product of theirs.
	slab := Sdf_Prim {
		kind = .Slab,
		p    = {{0, 0.3, 0}, {0.2, 0.3, 0}, {0, 0.3, 0.2}},
		r    = {0.1, 0.12, 0.08},
	}
	p, n := core.V3{0.05, 0, 0.05}, core.V3{0, 1, 0}
	want := 1.0
	for i in 0 ..< 3 {
		want *= 1 - ao_sphere(p, n, slab.p[i], slab.r[i])
	}
	testing.expect(t, abs(ao_prim_visibility(slab, p, n) - want) < AO_TEST_EPS)
	testing.expect(t, want < 1)
}

@(test)
test_ao_prim_own_surface :: proc(t: ^testing.T) {
	// A point on a cone's or sphere's own surface (normal outward) is not occluded by it: its sphere is behind.
	cone := Sdf_Prim {
		kind = .Round_Cone,
		p    = {{0, 0, 0}, {1, 0, 0}, {}},
		r    = {0.1, 0.1, 0},
	}
	testing.expect_value(t, ao_prim_visibility(cone, {0.5, 0.1, 0}, {0, 1, 0}), 1)
	ball := Sdf_Prim {
		kind = .Sphere,
		p    = {{0, 1, 0}, {}, {}},
		r    = {0.1, 0, 0},
	}
	testing.expect_value(t, ao_prim_visibility(ball, {0.1, 1, 0}, {1, 0, 0}), 1)
	// Nor a hit point a little inside it (the march stops within HIT_EPS).
	testing.expect_value(t, ao_prim_visibility(ball, {0.0999, 1, 0}, {1, 0, 0}), 1)
}

@(test)
test_ao_bounds_cull_exact :: proc(t: ^testing.T) {
	// Outside ao_bounds (the players' boxes grown by AO_MAX_DIST) nothing occludes, so the shader may skip the loop.
	theme := THEMES[.Night]
	pos: core.Position
	for &pl, p in pos {
		for &j, joint in pl {
			i := int(joint)
			j = {f64(p) * 0.4 + f64(i % 3) * 0.1, 0.1 + f64(i) * 0.07, f64(i % 4) * 0.08}
		}
	}
	scene: Sdf_Scene
	sdf_scene_build(pos, theme, &scene)
	boxes: [core.PLAYER_COUNT]Aabb
	for p in 0 ..< core.PLAYER_COUNT {boxes[p] = sdf_player_bounds(scene, p)}
	bounds := ao_bounds(boxes[:])
	ns := [?]core.V3{{0, 1, 0}, {1, 0, 0}, {0, 0, -1}, normalize({-1, 1, 1})}
	for x := -1.5; x <= 2.0; x += 0.25 {
		for z := -1.5; z <= 2.0; z += 0.25 {
			for y in ([]f64{0, 0.8, 2.5}) {
				p := core.V3{x, y, z}
				inside := true
				for axis in 0 ..< 3 {
					inside &&= p[axis] >= bounds.min[axis] && p[axis] <= bounds.max[axis]
				}
				if inside {continue}
				for n in ns {
					testing.expectf(t, ao_visibility(scene, p, n) == 1, "%v %v", p, n)
				}
			}
		}
	}
	// Under the players, on the mat, it does darken.
	testing.expect(t, ao_visibility(scene, {0.2, 0, 0.1}, {0, 1, 0}) < 1)
}

@(test)
test_ao_factor :: proc(t: ^testing.T) {
	// ao_factor scales the darkening by AO_STRENGTH: visibility 1 → 1, 0 → 1 − AO_STRENGTH.
	testing.expect_value(t, ao_factor(1), 1)
	testing.expect(t, abs(ao_factor(0) - (1 - AO_STRENGTH)) < AO_TEST_EPS)
	testing.expect(t, AO_STRENGTH > 0 && AO_STRENGTH <= 1)
}
