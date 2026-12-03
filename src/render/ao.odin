package render

import "app:core"
import "core:math"

// Analytic ambient occlusion of the modern renderer (phase 4 spec: AO from the primitive list, no screen space): the
// CPU side in f64 and unit-tested, mirrored by shaders/modern_ao.glsl for the mat (pass 3) and the bodies (pass 4).
// Every primitive of both players occludes as spheres: a sphere as itself, a round cone as its sphere at the axis
// point closest to the receiver (ao_cone_sphere), a slab as its three corner spheres (spec). A sphere's occlusion is
// Inigo Quilez's analytic sphere AO, `cos θ · (r / l)²` ("Sphere ambient occlusion",
// https://iquilezles.org/articles/sphereao/), faded to 0 as the gap to the sphere grows to AO_MAX_DIST.

// AO_MAX_DIST (m): a sphere whose surface is this far or farther from the receiver does not occlude it. Bounds the
// reach (contact AO, not a global darkening) and lets the shader skip receivers outside ao_bounds. AO_STRENGTH: the
// darkening at full occlusion, `ao_factor(0) = 1 − AO_STRENGTH`. Both tuned on screen (#237 PR 3).
@(private)
AO_MAX_DIST :: 0.3
@(private)
AO_STRENGTH :: 0.8

@(private = "file")
ao_dot :: proc(a, b: core.V3) -> f64 {
	return a.x * b.x + a.y * b.y + a.z * b.z
}

// ao_sphere is the occlusion in [0, 1] of the receiver `p` (unit normal `n`) by the sphere (`centre`, `r`):
// `max(cos θ, 0) · (r / l)²` clamped to 1 (θ between `n` and the centre, `l` the distance to it), times
// `1 − smoothstep(0, AO_MAX_DIST, l − r)`. No special case inside the sphere: a body's hit point can sit HIT_EPS
// inside its own primitive, whose centre is then behind its normal (cos θ < 0), so it must not count as occluded.
@(private)
ao_sphere :: proc(p, n, centre: core.V3, r: f64) -> f64 {
	d := centre - p
	l := math.sqrt(ao_dot(d, d))
	if l == 0 {
		return 1 // at the centre: no direction to weigh, and deep inside
	}
	c := ao_dot(n, d) / l
	if c <= 0 {
		return 0
	}
	return min(c * (r / l) * (r / l), 1) * (1 - math.smoothstep(0.0, AO_MAX_DIST, l - r))
}

// ao_cone_sphere is the sphere a round cone (`a`, `b`, radii `ra`, `rb`) occludes `p` with: centred at the point of
// segment ab closest to `p`, radius interpolated there. It lies inside the cone and inside its sdf_player_bounds.
@(private)
ao_cone_sphere :: proc(p, a, b: core.V3, ra, rb: f64) -> (centre: core.V3, r: f64) {
	ab := b - a
	l2 := ao_dot(ab, ab)
	t := l2 == 0 ? 0 : clamp(ao_dot(p - a, ab) / l2, 0, 1)
	return a + ab * t, ra + (rb - ra) * t
}

// ao_prim_visibility is how much of `p`'s sky `prim` leaves open: `1 − occlusion` of each of its spheres, multiplied.
@(private)
ao_prim_visibility :: proc(prim: Sdf_Prim, p, n: core.V3) -> f64 {
	switch prim.kind {
	case .Round_Cone:
		c, r := ao_cone_sphere(p, prim.p[0], prim.p[1], prim.r[0], prim.r[1])
		return 1 - ao_sphere(p, n, c, r)
	case .Slab:
		v := 1.0
		for i in 0 ..< SDF_TEXEL_POINTS {
			v *= 1 - ao_sphere(p, n, prim.p[i], prim.r[i])
		}
		return v
	case .Sphere:
		return 1 - ao_sphere(p, n, prim.p[0], prim.r[0])
	}
	return 1
}

// ao_visibility is the product of ao_prim_visibility over both players' primitives: 1 = nothing occludes `p`.
@(private)
ao_visibility :: proc(scene: Sdf_Scene, p, n: core.V3) -> f64 {
	v := 1.0
	for pl in 0 ..< core.PLAYER_COUNT {
		for i in 0 ..< scene.count[pl] {
			v *= ao_prim_visibility(scene.prims[pl][i], p, n)
		}
	}
	return v
}

// ao_visibility_culled is `ao_visibility` with the limb cull of #264, the CPU mirror of the shader's `aoVisibility`: a
// limb whose sphere's gap (`sdf_limb_gap`) is ≥ AO_MAX_DIST is skipped. Every occluding sphere of its primitives lies
// inside the limb sphere (`ao_cone_sphere` is in the cone, a slab's corner spheres are its end spheres), so its own gap
// is at least as large, its fade `1 − smoothstep(0, AO_MAX_DIST, gap)` is exactly 0 and its factor `1 − 0` leaves the
// product as it is: the result equals `ao_visibility` (tests).
@(private)
ao_visibility_culled :: proc(scene: Sdf_Scene, p, n: core.V3) -> f64 {
	v := 1.0
	for pl in 0 ..< core.PLAYER_COUNT {
		for limb in Sdf_Limb {
			if sdf_limb_gap(scene, pl, limb, p) >= AO_MAX_DIST {continue}
			r := scene.limbs[limb]
			for i in r.first ..< min(r.end, scene.count[pl]) {
				v *= ao_prim_visibility(scene.prims[pl][i], p, n)
			}
		}
	}
	return v
}

// ao_bounds is the union of `boxes` (sdf_player_bounds, which contain every occluding sphere) grown by AO_MAX_DIST:
// outside it no sphere is within AO_MAX_DIST, so the visibility is exactly 1 and the shader skips the loop.
@(private)
ao_bounds :: proc(boxes: []Aabb) -> Aabb {
	out := Aabb {
		min = {SDF_FAR, SDF_FAR, SDF_FAR},
		max = {-SDF_FAR, -SDF_FAR, -SDF_FAR},
	}
	for b in boxes {
		for axis in 0 ..< 3 {
			out.min[axis] = min(out.min[axis], b.min[axis])
			out.max[axis] = max(out.max[axis], b.max[axis])
		}
	}
	grow := core.V3{AO_MAX_DIST, AO_MAX_DIST, AO_MAX_DIST}
	return {out.min - grow, out.max + grow}
}

// ao_factor is what the ambient and fill terms are multiplied by: `1 − AO_STRENGTH · (1 − visibility)`.
@(private)
ao_factor :: proc(visibility: f64) -> f64 {
	return 1 - AO_STRENGTH * (1 - visibility)
}
