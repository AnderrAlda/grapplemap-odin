package ui

import "app:core"
import "app:render"

// Interactive camera input (pure). Rates are per second: the original's per-frame steps of `glfw_playback`
// (src/glfw_playback.cpp:74-79) times `core.CHASER_REFERENCE_HZ`.
CAMERA_DRAG_RATE :: 0.002 // rad/px, glfw_editor.cpp cursor_pos_callback `speed`
CAMERA_KEY_YAW_RATE :: 0.03 * core.CHASER_REFERENCE_HZ // rad/s; rotateHorizontal(±0.03), glfw_playback.cpp:76-77
CAMERA_KEY_PITCH_RATE :: 0.05 * core.CHASER_REFERENCE_HZ // rad/s; rotateVertical(±0.05), :74-75
CAMERA_KEY_ZOOM_RATE :: 0.05 * core.CHASER_REFERENCE_HZ // m/s; zoom(∓0.05), :78-79
CAMERA_WHEEL_STEP :: 0.1 // m per wheel notch (ours: the original has no wheel)
CAMERA_MIN_DISTANCE :: 0.3 // m (ours: the original's zoom is unclamped)

Camera_Key :: enum u8 {
	Left,
	Right,
	Up,
	Down,
	Home,
	End,
}

Camera_Input :: struct {
	drag:  [2]f64, // pixels moved while the drag button is held
	wheel: f64, // notches, positive = zoom in
	keys:  bit_set[Camera_Key], // held this frame
	reset: bool, // `R`
}

// camera_apply applies one frame of input; the distance never goes below `CAMERA_MIN_DISTANCE`.
camera_apply :: proc(c: ^render.Camera, in_: Camera_Input, dt: f64) {
	render.rotate_horizontal(c, in_.drag.x * CAMERA_DRAG_RATE)
	render.rotate_vertical(c, -in_.drag.y * CAMERA_DRAG_RATE)
	if .Left in in_.keys {
		render.rotate_horizontal(c, -CAMERA_KEY_YAW_RATE * dt)
	}
	if .Right in in_.keys {
		render.rotate_horizontal(c, CAMERA_KEY_YAW_RATE * dt)
	}
	if .Up in in_.keys {
		render.rotate_vertical(c, -CAMERA_KEY_PITCH_RATE * dt)
	}
	if .Down in in_.keys {
		render.rotate_vertical(c, CAMERA_KEY_PITCH_RATE * dt)
	}
	if .Home in in_.keys {
		render.zoom(c, -CAMERA_KEY_ZOOM_RATE * dt)
	}
	if .End in in_.keys {
		render.zoom(c, CAMERA_KEY_ZOOM_RATE * dt)
	}
	render.zoom(c, -in_.wheel * CAMERA_WHEEL_STEP)
	c.orientation.z = max(c.orientation.z, CAMERA_MIN_DISTANCE)
	if in_.reset {
		camera_reset(c)
	}
}

// camera_reset restores the viewer's orientation (default pitch/yaw, distance + `VIEWER_ZOOM`); the offset stays.
camera_reset :: proc(c: ^render.Camera) {
	c.orientation = core.CAMERA_DEFAULT_ORIENTATION
	render.zoom(c, render.VIEWER_ZOOM)
}
