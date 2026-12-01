package render

import "app:core"
import "core:testing"

// LIGHT_RIG_EPS: the rig composes rotations with cr_sin/cr_cos, so identities such as "yaw + θ = rotation by θ" hold
// up to a few ulps per product, not bit for bit. 1e-12 is far above that rounding and far below any visible angle.
LIGHT_RIG_EPS :: 1e-12

@(private = "file")
dot :: proc(a, b: core.V3) -> f64 {
	return a.x * b.x + a.y * b.y + a.z * b.z
}

@(private = "file")
near :: proc(a, b: core.V3) -> bool {
	d := a - b
	return abs(d.x) <= LIGHT_RIG_EPS && abs(d.y) <= LIGHT_RIG_EPS && abs(d.z) <= LIGHT_RIG_EPS
}

@(private = "file")
rig_cameras :: proc() -> [6]Camera {
	return {
		camera_default(VIEWER_FOV),
		{orientation = {0, 0, 2.9}},
		{orientation = {1.3, -0.4, 2}},
		{orientation = {-2.7, 1.2, 5}, offset = {3, 1, -2}},
		{orientation = {4.0, core.PI / 2, 1}},
		{orientation = {0.5, -core.PI / 2, 0.5}},
	}
}

@(test)
test_light_rig_unit_vectors :: proc(t: ^testing.T) {
	for cam in rig_cameras() {
		r := light_rig(cam)
		for d in ([3]core.V3{r.key, r.fill, r.rim}) {
			testing.expectf(
				t,
				abs(dot(d, d) - 1) <= LIGHT_RIG_EPS,
				"not unit: %v (camera %v)",
				d,
				cam,
			)
		}
	}
}

// Fill and rim keep their view-space coordinates: their components along the camera's right, up and back axes (in
// world space) are the normalised constants, whatever the yaw and pitch.
@(test)
test_light_rig_fill_rim_follow_view :: proc(t: ^testing.T) {
	fill := normalize(FILL_DIR_VIEW)
	rim := normalize(RIM_DIR_VIEW)
	for cam in rig_cameras() {
		mv := model_view(cam)
		// Rows of model_view's rotation are the camera's axes in world space.
		right := core.V3{mv[0], mv[4], mv[8]}
		up := core.V3{mv[1], mv[5], mv[9]}
		back := core.V3{mv[2], mv[6], mv[10]}
		r := light_rig(cam)
		testing.expectf(
			t,
			near({dot(r.fill, right), dot(r.fill, up), dot(r.fill, back)}, fill),
			"fill %v",
			cam,
		)
		testing.expectf(
			t,
			near({dot(r.rim, right), dot(r.rim, up), dot(r.rim, back)}, rim),
			"rim %v",
			cam,
		)
	}
}

@(test)
test_light_rig_key_ignores_pitch_zoom_offset :: proc(t: ^testing.T) {
	base := Camera {
		orientation = {0.8, 0, 2},
	}
	want := light_rig(base).key
	for pitch in ([?]f64{-core.PI / 2, -0.7, 0.3, 1.1, core.PI / 2}) {
		c := base
		c.orientation.y = pitch
		c.orientation.z = 7
		c.offset = {1, 2, 3}
		testing.expect_value(t, light_rig(c).key, want)
	}
}

@(test)
test_light_rig_key_turns_with_yaw :: proc(t: ^testing.T) {
	for yaw in ([?]f64{0, 0.4, -1.9, 3}) {
		for theta in ([?]f64{0.25, -1, core.PI / 2, 2.5}) {
			a := light_rig({orientation = {yaw, 0.3, 2}}).key
			b := light_rig({orientation = {yaw + theta, 0.3, 2}}).key
			// Turning the camera by θ around +y (yaw) turns the key by θ the same way: b = Yᵀ(θ)·a.
			testing.expectf(
				t,
				near(b, rotate_dir(yrot(-theta), a)),
				"yaw %v θ %v: %v vs %v",
				yaw,
				theta,
				a,
				b,
			)
		}
	}
}

@(test)
test_light_rig_key_elevation_and_azimuth :: proc(t: ^testing.T) {
	for cam in rig_cameras() {
		k := light_rig(cam).key
		testing.expectf(
			t,
			abs(k.y - core.cr_sin(SHADOW_ELEVATION)) <= LIGHT_RIG_EPS,
			"elevation of %v",
			k,
		)
		// Horizontal angle from the camera's horizontal "back" direction (toward the viewer) is KEY_AZIMUTH_OFFSET.
		back := core.V3{-core.cr_sin(cam.orientation.x), 0, core.cr_cos(cam.orientation.x)}
		h := normalize({k.x, 0, k.z})
		testing.expectf(
			t,
			abs(dot(h, back) - core.cr_cos(KEY_AZIMUTH_OFFSET)) <= LIGHT_RIG_EPS,
			"azimuth of %v",
			k,
		)
	}
}

@(test)
test_light_rig_shadow_is_key :: proc(t: ^testing.T) {
	for cam in rig_cameras() {
		testing.expect_value(t, light_rig_shadow_dir(cam), light_rig(cam).key)
	}
}

// The key at yaw 0 sits on the camera's side of the scene (front-lit bodies), lifted above the mat.
@(test)
test_light_rig_key_front_and_above :: proc(t: ^testing.T) {
	k := light_rig(camera_default(VIEWER_FOV)).key
	testing.expect(t, k.y > 0)
	testing.expect(t, k.z > 0)
}

// Key and fill light opposite sides of the view (key on the viewer's left, fill on the right), so no side of a body
// is left to the rim and ambient alone. The camera's right axis is the first row of model_view's rotation.
@(test)
test_light_rig_key_and_fill_opposite_sides :: proc(t: ^testing.T) {
	for cam in rig_cameras() {
		mv := model_view(cam)
		right := core.V3{mv[0], mv[4], mv[8]}
		r := light_rig(cam)
		testing.expectf(
			t,
			dot(r.key, right) < 0,
			"key not on the left: %v (camera %v)",
			r.key,
			cam,
		)
		testing.expectf(
			t,
			dot(r.fill, right) > 0,
			"fill not on the right: %v (camera %v)",
			r.fill,
			cam,
		)
	}
}
