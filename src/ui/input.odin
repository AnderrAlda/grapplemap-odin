package ui

import "core:strings"
import rl "vendor:raylib"

// Modifier is a held modifier key, left or right (ADR 0009 d5). AltGr arrives as Right Alt (X11) or Ctrl+Right Alt
// (Windows), so it matches no binding.
Modifier :: enum u8 {
	Shift,
	Ctrl,
	Alt,
}

// Binding is one key of the viewer (docs/specs/phase-3-viewer.md, ADR 0009 d10). `BINDINGS` is the only place
// action keys are bound. It fires when `key` is pressed and the held modifiers equal `mods` exactly, so Ctrl+V
// (paste) never also fires V.
Binding :: struct {
	key:    rl.KeyboardKey,
	mods:   bit_set[Modifier],
	action: Action,
}

@(rodata)
BINDINGS := []Binding {
	{.TAB, {}, .Next_Transition},
	{.TAB, {.Shift}, .Prev_Transition},
	{.ENTER, {}, .Play_Selected},
	{.N, {}, .Arrive},
	{.ESCAPE, {}, .Back},
	{.SPACE, {}, .Toggle_Play},
	{.LEFT_BRACKET, {}, .Speed_Down},
	{.RIGHT_BRACKET, {}, .Speed_Up},
	{.L, {}, .Toggle_Loop},
	{.M, {}, .Toggle_Mirror},
	{.S, {}, .Toggle_Swap},
	{.V, {}, .Toggle_Style},
	{.T, {}, .Cycle_Theme},
	{.G, {}, .Cycle_Ghost},
	{.P, {}, .Toggle_Panel},
	{.F, {.Ctrl}, .Focus_Search},
	{.LEFT, {.Alt}, .History_Back},
	{.RIGHT, {.Alt}, .History_Forward},
	{.ONE, {}, .Camera_Preset_N},
	{.TWO, {}, .Camera_Preset_E},
	{.THREE, {}, .Camera_Preset_S},
	{.FOUR, {}, .Camera_Preset_W},
	{.FIVE, {}, .Camera_Preset_Top},
	{.F1, {}, .Toggle_Help},
}

// action_for is the action bound to `key` with exactly `mods` held (pure).
action_for :: proc(key: rl.KeyboardKey, mods: bit_set[Modifier]) -> (a: Action, ok: bool) {
	for b in BINDINGS {
		if b.key == key && b.mods == mods {
			return b.action, true
		}
	}
	return {}, false
}

// poll_actions appends the actions whose key was pressed this frame with exactly its modifiers held (not
// unit-tested: calls raylib).
// TODO(#280): the wiring PR replaces it with `route` (`focus.odin`).
poll_actions :: proc(out: ^[dynamic]Action) {
	mods: bit_set[Modifier]
	if rl.IsKeyDown(.LEFT_SHIFT) || rl.IsKeyDown(.RIGHT_SHIFT) {
		mods += {.Shift}
	}
	if rl.IsKeyDown(.LEFT_CONTROL) || rl.IsKeyDown(.RIGHT_CONTROL) {
		mods += {.Ctrl}
	}
	if rl.IsKeyDown(.LEFT_ALT) || rl.IsKeyDown(.RIGHT_ALT) {
		mods += {.Alt}
	}
	for b in BINDINGS {
		if b.mods == mods && rl.IsKeyPressed(b.key) {
			append(out, b.action)
		}
	}
}

// CAMERA_KEYS maps held keys to `Camera_Key` (arrows, Home/End); `CAMERA_RESET_KEY` is `camera_reset`'s. Both ignore
// modifiers, except that with Alt held the arrows never orbit (`route`, ADR 0009 d5).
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
// TODO(#280): folded into the wiring PR's `gather_frame_input`, like `poll_actions`.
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
	.Next_Transition   = "Tab",
	.Prev_Transition   = "ShiftTab",
	.Play_Selected     = "Enter",
	.Arrive            = "N",
	.Back              = "Esc",
	.Toggle_Play       = "Space",
	.Speed_Down        = "[",
	.Speed_Up          = "]",
	.Toggle_Loop       = "L",
	.Toggle_Mirror     = "M",
	.Toggle_Swap       = "S",
	.Toggle_Style      = "V",
	.Cycle_Theme       = "T",
	.Cycle_Ghost       = "G",
	.Toggle_Panel      = "P",
	.Focus_Search      = "CtrlF",
	.History_Back      = "AltLeft",
	.History_Forward   = "AltRight",
	.Camera_Preset_N   = "1",
	.Camera_Preset_E   = "2",
	.Camera_Preset_S   = "3",
	.Camera_Preset_W   = "4",
	.Camera_Preset_Top = "5",
	.Toggle_Help       = "F1",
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
