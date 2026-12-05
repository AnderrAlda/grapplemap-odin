package ui

import "app:core"
import "app:render"
import "core:math"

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

CAMERA_PRESET_SECONDS :: 0.35 // ours: duration of the ease to a preset (time-based, ADR 0007)
CAMERA_TOP_MARGIN :: 0.1 // rad (ours): the top-down pitch stops this far short of straight down (gimbal lock)

// Camera_Preset is a view direction the camera eases to (keys 1-5).
Camera_Preset :: enum u8 {
	N,
	E,
	S,
	W,
	Top,
}

// preset_target is the yaw and pitch of a preset. N/E/S/W use the world-space yaw of `render.image_camera` for
// `--image --heading` (the default yaw turned by `render.heading_angle`) and the default pitch; Top looks straight
// down (negative pitch: the default -0.6 already looks down), `CAMERA_TOP_MARGIN` short of it, keeping `yaw`.
preset_target :: proc(p: Camera_Preset, yaw: f64) -> (target_yaw, target_pitch: f64) {
	heading: int
	switch p {
	case .N:
		heading = 0
	case .E:
		heading = 1
	case .S:
		heading = 2
	case .W:
		heading = 3
	case .Top:
		return yaw, -(core.PI / 2 - CAMERA_TOP_MARGIN)
	}
	return core.CAMERA_DEFAULT_ORIENTATION.x + render.heading_angle(heading),
		core.CAMERA_DEFAULT_ORIENTATION.y
}

// Camera_Ease is an ease of yaw and pitch towards a preset. Distance and offset are never touched.
Camera_Ease :: struct {
	active:               bool,
	from_yaw, from_pitch: f64,
	to_yaw, to_pitch:     f64,
	t:                    f64, // seconds elapsed
}

// camera_preset_start begins an ease from the camera's current angles; the yaw turns the shortest way. Top keeps
// the yaw the camera is heading to: during an active ease that is `e.to_yaw`, not the half-turned current yaw.
camera_preset_start :: proc(e: ^Camera_Ease, c: render.Camera, p: Camera_Preset) {
	yaw, pitch := preset_target(p, e.to_yaw if e.active else c.orientation.x)
	delta := math.mod(yaw - c.orientation.x, 2 * core.PI)
	if delta > core.PI {
		delta -= 2 * core.PI
	} else if delta <= -core.PI {
		delta += 2 * core.PI
	}
	e^ = {
		active     = true,
		from_yaw   = c.orientation.x,
		from_pitch = c.orientation.y,
		to_yaw     = c.orientation.x + delta,
		to_pitch   = pitch,
	}
}

// camera_ease_cancel stops an ease where it is. Mouse drags, arrow keys and R take over at once (spec).
camera_ease_cancel :: proc(e: ^Camera_Ease) {
	e.active = false
}

// camera_ease_step advances the ease by `dt` seconds (smoothstep), finishing exactly on the target.
camera_ease_step :: proc(e: ^Camera_Ease, c: ^render.Camera, dt: f64) {
	if !e.active {
		return
	}
	e.t += dt
	k := min(e.t / CAMERA_PRESET_SECONDS, 1)
	s := k * k * (3 - 2 * k)
	if k >= 1 {
		c.orientation.x, c.orientation.y = e.to_yaw, e.to_pitch
		e.active = false
		return
	}
	c.orientation.x = e.from_yaw + (e.to_yaw - e.from_yaw) * s
	c.orientation.y = e.from_pitch + (e.to_pitch - e.from_pitch) * s
}

// camera_input_takes_over reports whether this frame's input cancels a running ease.
camera_input_takes_over :: proc(in_: Camera_Input) -> bool {
	return in_.drag != {} || in_.reset || (in_.keys & {.Left, .Right, .Up, .Down}) != {}
}
