package ui

import "core:strings"
import rl "vendor:raylib"

// Binding is one key of the viewer (docs/specs/phase-3-viewer.md). `BINDINGS` is the only place keys are bound.
Binding :: struct {
	key:    rl.KeyboardKey,
	shift:  bool,
	action: Action,
}

@(rodata)
BINDINGS := []Binding {
	{.TAB, false, .Next_Transition},
	{.TAB, true, .Prev_Transition},
	{.ENTER, false, .Play_Selected},
	{.N, false, .Arrive},
	{.ESCAPE, false, .Back},
	{.SPACE, false, .Toggle_Play},
	{.LEFT_BRACKET, false, .Speed_Down},
	{.RIGHT_BRACKET, false, .Speed_Up},
	{.L, false, .Toggle_Loop},
	{.M, false, .Toggle_Mirror},
	{.S, false, .Toggle_Swap},
	{.V, false, .Toggle_Style},
	{.T, false, .Cycle_Theme},
	{.G, false, .Cycle_Ghost},
}

// action_for is the action bound to `key` with `shift` held (pure).
action_for :: proc(key: rl.KeyboardKey, shift: bool) -> (a: Action, ok: bool) {
	for b in BINDINGS {
		if b.key == key && b.shift == shift {
			return b.action, true
		}
	}
	return {}, false
}

// poll_actions appends the actions whose key was pressed this frame (not unit-tested: calls raylib).
poll_actions :: proc(out: ^[dynamic]Action) {
	shift := rl.IsKeyDown(.LEFT_SHIFT) || rl.IsKeyDown(.RIGHT_SHIFT)
	for b in BINDINGS {
		if b.shift == shift && rl.IsKeyPressed(b.key) {
			append(out, b.action)
		}
	}
}

// CAMERA_KEYS maps held keys to `Camera_Key` (arrows, Home/End); `CAMERA_RESET_KEY` is `camera_reset`'s.
@(rodata)
CAMERA_KEYS := [Camera_Key]rl.KeyboardKey {
	.Left  = .LEFT,
	.Right = .RIGHT,
	.Up    = .UP,
	.Down  = .DOWN,
	.Home  = .HOME,
	.End   = .END,
}
CAMERA_RESET_KEY :: rl.KeyboardKey.R

// poll_camera_keys is the held-key part of `Camera_Input` (raylib; not unit-tested). Drag and wheel are the shell's.
poll_camera_keys :: proc() -> (keys: bit_set[Camera_Key], reset: bool) {
	for k in Camera_Key {
		if rl.IsKeyDown(CAMERA_KEYS[k]) {
			keys += {k}
		}
	}
	return keys, rl.IsKeyPressed(CAMERA_RESET_KEY)
}

// ACTION_NAMES are the names `--actions` (debug builds, docs/screenshots) uses for each `Action`: the key that
// triggers it. A new `Action` without a name does not compile.
@(rodata)
ACTION_NAMES := [Action]string {
	.Next_Transition = "Tab",
	.Prev_Transition = "ShiftTab",
	.Play_Selected   = "Enter",
	.Arrive          = "N",
	.Back            = "Esc",
	.Toggle_Play     = "Space",
	.Speed_Down      = "[",
	.Speed_Up        = "]",
	.Toggle_Loop     = "L",
	.Toggle_Mirror   = "M",
	.Toggle_Swap     = "S",
	.Toggle_Style    = "V",
	.Cycle_Theme     = "T",
	.Cycle_Ghost     = "G",
}

// actions_from_names parses a comma-separated list of `ACTION_NAMES` ("M,S,Tab"; "" = none). `ok` is false for an
// unknown name (and no actions are returned). The caller deletes the slice.
actions_from_names :: proc(
	text: string,
	allocator := context.allocator,
) -> (
	actions: []Action,
	ok: bool,
) {
	list: [dynamic]Action
	list.allocator = allocator
	if text != "" {
		rest := text
		for name in strings.split_iterator(&rest, ",") {
			found := false
			for n, a in ACTION_NAMES {
				if n == name {
					append(&list, a)
					found = true
					break
				}
			}
			if !found {
				delete(list)
				return nil, false
			}
		}
	}
	return list[:], true
}
