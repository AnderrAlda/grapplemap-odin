package ui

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
