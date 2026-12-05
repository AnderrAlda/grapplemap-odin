package ui

import "app:core"
import "app:render"
import "core:testing"

@(test)
test_camera_drag :: proc(t: ^testing.T) {
	c := render.camera_default(50)
	camera_apply(&c, {drag = {100, 0}}, 0)
	testing.expect(t, abs(c.orientation.x - 0.2) < 1e-12, "100 px = 0.2 rad")
	camera_apply(&c, {drag = {0, -1e6}}, 0)
	testing.expect_value(t, c.orientation.y, core.PI / 2)
	camera_apply(&c, {drag = {0, 1e9}}, 0)
	testing.expect_value(t, c.orientation.y, -core.PI / 2)
}

@(test)
test_camera_keys_and_zoom :: proc(t: ^testing.T) {
	c := render.camera_default(50)
	camera_apply(&c, {keys = {.Right}}, 1.0 / 60)
	testing.expect(t, abs(c.orientation.x - 0.03) < 1e-12, "per-frame step of the original")
	camera_apply(&c, {keys = {.Home}, wheel = 1000}, 1)
	testing.expect_value(t, c.orientation.z, CAMERA_MIN_DISTANCE)
}

@(test)
test_camera_reset :: proc(t: ^testing.T) {
	c := render.camera_default(50)
	camera_apply(&c, {drag = {50, 50}, keys = {.End}}, 0.5)
	camera_apply(&c, {reset = true}, 0)
	testing.expect_value(t, c.orientation, render.viewer_camera(core.Position{}).orientation)
}

@(test)
test_preset_targets_match_image_camera :: proc(t: ^testing.T) {
	for h in 0 ..< 4 {
		p := Camera_Preset(h)
		yaw, pitch := preset_target(p, 0.7)
		testing.expect_value(t, yaw, render.image_camera(1, h).orientation.x)
		testing.expect_value(t, pitch, core.CAMERA_DEFAULT_ORIENTATION.y)
	}
}

@(test)
test_preset_top_looks_down :: proc(t: ^testing.T) {
	yaw, pitch := preset_target(.Top, 0.7)
	testing.expect_value(t, yaw, 0.7)
	testing.expect(t, abs(pitch) < core.PI / 2, "inside the clamp")
	c := render.camera_default(50)
	c.orientation.y = pitch
	view := render.model_view(c)
	// Column-major: world +y (column 1) seen from the view has z = view[6]. The eye sits at view-space z > 0 relative
	// to the target, so a positive z means the eye is above the target: looking down.
	testing.expect(t, view[6] > 0.9, "world +y points at the camera: looking down")
}

@(test)
test_preset_shortest_turn :: proc(t: ^testing.T) {
	c := render.camera_default(50)
	c.orientation.x = 3.0
	e: Camera_Ease
	camera_preset_start(&e, c, .Top) // yaw unchanged: no turn
	testing.expect_value(t, e.to_yaw, 3.0)
	c.orientation.x = 3.0
	camera_preset_start(&e, c, .N) // target 0: 3.0 down to 0 is shorter than 3.28 up to 2π
	testing.expect_value(t, e.to_yaw, 0.0)
	c.orientation.x = 3.0
	e2: Camera_Ease
	camera_preset_start(&e2, c, .S) // target π: delta ≈ 0.14
	testing.expect(t, abs(e2.to_yaw - core.PI) < 1e-12, "short way")
	c.orientation.x = -3.0
	camera_preset_start(&e2, c, .W) // target 3π/2 ≡ -π/2: delta from -3.0 is +? shortest
	testing.expect(t, abs(e2.to_yaw - e2.from_yaw) <= core.PI, "never more than half a turn")
	testing.expect(
		t,
		abs(e2.to_yaw + core.PI / 2) < 1e-12,
		"-3.0 to W (3π/2 ≡ -π/2) turns +1.43",
	)
}

@(test)
test_ease_progress_and_end :: proc(t: ^testing.T) {
	c := render.camera_default(50)
	c.orientation.z = 3
	c.offset = {1, 2, 3}
	e: Camera_Ease
	camera_preset_start(&e, c, .Top)
	prev := c.orientation.y
	camera_ease_step(&e, &c, 0)
	testing.expect_value(t, c.orientation.y, prev)
	for _ in 0 ..< 10 {
		camera_ease_step(&e, &c, CAMERA_PRESET_SECONDS / 20)
		testing.expect(t, c.orientation.y <= prev, "monotonic (pitch falls towards Top)")
		prev = c.orientation.y
	}
	testing.expect(t, e.active, "half way")
	camera_ease_step(&e, &c, CAMERA_PRESET_SECONDS)
	testing.expect(t, !e.active, "done")
	testing.expect_value(t, c.orientation.y, -(core.PI / 2 - CAMERA_TOP_MARGIN))
	testing.expect_value(t, c.orientation.z, 3.0)
	testing.expect_value(t, c.offset, core.V3{1, 2, 3})
}

@(test)
test_ease_cancelled_by_input :: proc(t: ^testing.T) {
	testing.expect(t, camera_input_takes_over({drag = {1, 0}}), "drag")
	testing.expect(t, camera_input_takes_over({reset = true}), "R")
	testing.expect(t, camera_input_takes_over({keys = {.Left}}), "arrows")
	testing.expect(t, !camera_input_takes_over({wheel = 1, keys = {.Home}}), "zoom keeps the ease")
	c := render.camera_default(50)
	e: Camera_Ease
	camera_preset_start(&e, c, .Top)
	camera_ease_cancel(&e)
	camera_ease_step(&e, &c, 1)
	testing.expect_value(t, c.orientation.y, core.CAMERA_DEFAULT_ORIENTATION.y)
}

@(test)
test_preset_turn_across_wrap :: proc(t: ^testing.T) {
	c := render.camera_default(50)
	c.orientation.x = 3.0
	e: Camera_Ease
	camera_preset_start(&e, c, .W) // target 3π/2: 3.0 -> 4.71 is +1.71, the short way
	testing.expect(t, abs(e.to_yaw - 1.5 * core.PI) < 1e-12, "up through π")
	c.orientation.x = -3.0
	camera_preset_start(&e, c, .S) // target π: -3.0 -> -π is -0.14 (not +6.14)
	testing.expect(t, abs(e.to_yaw + core.PI) < 1e-12, "down through -π")
}

@(test)
test_ease_yaw_progress_is_monotonic_without_overshoot :: proc(t: ^testing.T) {
	for p in ([]Camera_Preset{.N, .E, .S, .W}) {
		for start in ([]f64{-3.0, -1.0, 0.3, 3.0}) {
			c := render.camera_default(50)
			c.orientation.x = start
			e: Camera_Ease
			camera_preset_start(&e, c, p)
			dir := 1.0 if e.to_yaw >= start else -1.0
			prev := start
			for _ in 0 ..< 40 {
				camera_ease_step(&e, &c, CAMERA_PRESET_SECONDS / 30)
				x := c.orientation.x
				testing.expectf(
					t,
					(x - prev) * dir >= -1e-12,
					"%v from %v: went back (%v -> %v)",
					p,
					start,
					prev,
					x,
				)
				testing.expectf(
					t,
					(x - e.to_yaw) * dir <= 1e-12,
					"%v from %v: overshoot %v",
					p,
					start,
					x,
				)
				prev = x
			}
			testing.expect(t, !e.active)
			testing.expect_value(t, c.orientation.x, prev)
		}
	}
}

@(test)
test_top_during_ease_keeps_the_target_yaw :: proc(t: ^testing.T) {
	c := render.camera_default(50)
	e: Camera_Ease
	camera_preset_start(&e, c, .E)
	target := e.to_yaw
	camera_ease_step(&e, &c, CAMERA_PRESET_SECONDS / 2) // yaw is half way
	camera_preset_start(&e, c, .Top)
	testing.expect(
		t,
		abs(e.to_yaw - target) < 1e-12,
		"Top ends on the yaw the E ease was heading to",
	)
}
