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
