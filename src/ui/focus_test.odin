package ui

import "core:slice"
import "core:testing"
import "core:unicode/utf8"
import rl "vendor:raylib"

// Helpers: one frame with the given presses (all with `mods`) and typed text.
@(private = "file")
frame_of :: proc(
	keys: []rl.KeyboardKey,
	mods: bit_set[Modifier] = {},
	text := "",
	camera_keys: bit_set[Camera_Key] = {},
) -> Frame_Input {
	presses := make([]Key_Press, len(keys), context.temp_allocator)
	for k, i in keys {
		presses[i] = {k, mods}
	}
	runes := make([dynamic]rune, context.temp_allocator)
	for r in text {
		append(&runes, r)
	}
	return {presses = presses, runes = runes[:], mods = mods, camera_keys = camera_keys}
}

@(private = "file")
UNFOCUSED :: Focus{}
@(private = "file")
FOCUSED :: Focus {
	field_focused = true,
}

@(private = "file")
only :: proc(t: ^testing.T, r: Routed, want: []Action, loc := #caller_location) {
	testing.expectf(
		t,
		slice.equal(r.actions, want),
		"actions %v, want %v",
		r.actions,
		want,
		loc = loc,
	)
}

@(test)
test_route_unfocused_bindings :: proc(t: ^testing.T) {
	only(t, route(UNFOCUSED, frame_of({.N}), true), {.Arrive})
	only(t, route(UNFOCUSED, frame_of({.TAB}, {.Shift}), true), {.Prev_Transition})
	only(t, route(UNFOCUSED, frame_of({.N}, {.Ctrl}), true), {})
	only(t, route(UNFOCUSED, frame_of({.V}, {.Ctrl}), true), {}) // paste never toggles the style
	only(t, route(UNFOCUSED, frame_of({.L}, {.Alt}), true), {}) // AltGr+L on X11
	only(t, route(UNFOCUSED, frame_of({.F}, {.Ctrl}), true), {.Focus_Search})
	only(t, route(UNFOCUSED, frame_of({.P}), true), {.Toggle_Panel})
	only(
		t,
		route(UNFOCUSED, frame_of({.ONE, .TWO, .THREE, .FOUR, .FIVE}), true),
		{
			.Camera_Preset_N,
			.Camera_Preset_E,
			.Camera_Preset_S,
			.Camera_Preset_W,
			.Camera_Preset_Top,
		},
	)
	r := route(UNFOCUSED, frame_of({.F1}), true)
	only(t, r, {.Toggle_Help})
	testing.expect(t, r.focus.help_open)
	// the field gets nothing while unfocused
	r = route(UNFOCUSED, frame_of({.A, .BACKSPACE}, text = "a"), true)
	testing.expect_value(t, len(r.text.runes), 0)
	testing.expect_value(t, r.text.keys, bit_set[Edit_Key]{})
}

@(test)
test_route_typed_aliases :: proc(t: ^testing.T) {
	r := route(UNFOCUSED, frame_of({}, text = "/abc"), true)
	only(t, r, {.Focus_Search})
	testing.expect(t, r.focus.field_focused)
	testing.expect_value(t, string_of(r.text.runes), "abc")
	// without a field to focus the alias still fires, and the runes go nowhere
	r = route(UNFOCUSED, frame_of({}, text = "/abc"), false)
	only(t, r, {.Focus_Search})
	testing.expect(t, !r.focus.field_focused)
	testing.expect_value(t, len(r.text.runes), 0)
	r = route(UNFOCUSED, frame_of({}, text = "?"), true)
	only(t, r, {.Toggle_Help})
	testing.expect(t, r.focus.help_open)
	// other runes do nothing
	only(t, route(UNFOCUSED, frame_of({}, text = "x7"), true), {})
}

@(test)
test_route_unfocused_camera :: proc(t: ^testing.T) {
	r := route(UNFOCUSED, frame_of({}, camera_keys = {.Left, .Home}), true)
	testing.expect_value(t, r.camera_keys, bit_set[Camera_Key]{.Left, .Home})
	r = route(UNFOCUSED, frame_of({.LEFT}, {.Alt}, camera_keys = {.Left, .Up, .Home}), true)
	only(t, r, {.History_Back})
	testing.expect_value(t, r.camera_keys, bit_set[Camera_Key]{.Home}) // with Alt the arrows never orbit
	r = route(UNFOCUSED, frame_of({.RIGHT}, {.Alt}), true)
	only(t, r, {.History_Forward})
	f := frame_of({})
	f.camera_reset = true
	testing.expect(t, route(UNFOCUSED, f, true).camera_reset)
}

@(test)
test_route_focused_gates_bindings :: proc(t: ^testing.T) {
	for b in BINDINGS {
		if .Ctrl in b.mods || .Alt in b.mods || b.action == .Toggle_Help || b.action == .Back {
			continue
		}
		r := route(FOCUSED, frame_of({b.key}, b.mods), true)
		testing.expectf(t, len(r.actions) == 0, "%v fires while focused", b.key)
		testing.expect(t, r.focus.field_focused)
	}
	r := route(FOCUSED, frame_of({.N, .SPACE, .R, .SLASH}, text = "n r/?1["), true)
	only(t, r, {})
	testing.expect_value(t, string_of(r.text.runes), "n r/?1[")
	testing.expect(t, !r.focus.help_open)
	f := frame_of({.R}, text = "r", camera_keys = {.Left, .Right, .Up, .Down, .Home, .End})
	f.camera_reset = true
	r = route(FOCUSED, f, true)
	testing.expect(t, !r.camera_reset)
	testing.expect_value(t, r.camera_keys, bit_set[Camera_Key]{})
}

@(test)
test_route_focused_field_keys :: proc(t: ^testing.T) {
	r := route(FOCUSED, frame_of({.LEFT, .RIGHT, .HOME, .END, .BACKSPACE, .DELETE}), true)
	only(t, r, {})
	testing.expect_value(
		t,
		r.text.keys,
		bit_set[Edit_Key]{.Left, .Right, .Home, .End, .Backspace, .Delete},
	)
	r = route(FOCUSED, frame_of({.UP, .DOWN, .DOWN}), true)
	testing.expect_value(t, r.field_up, 1)
	testing.expect_value(t, r.field_down, 2)
	r = route(FOCUSED, frame_of({.ESCAPE}), true)
	only(t, r, {})
	testing.expect(t, r.field_esc)
	testing.expect(t, !r.focus.field_focused)
	r = route(FOCUSED, frame_of({.ENTER}), true)
	only(t, r, {})
	testing.expect(t, r.field_enter)
	f := frame_of({.V}, {.Ctrl})
	f.paste = "ab"
	r = route(FOCUSED, f, true)
	only(t, r, {})
	testing.expect_value(t, r.text.paste, "ab")
	r = route(FOCUSED, frame_of({.BACKSPACE}, {.Ctrl}), true)
	testing.expect_value(t, r.text.keys, bit_set[Edit_Key]{.Word_Backspace})
	// the clipboard reaches the field only with Ctrl+V
	f = frame_of({.V})
	f.paste = "ab"
	testing.expect_value(t, route(FOCUSED, f, true).text.paste, "")
}

@(test)
test_route_focused_pass_through :: proc(t: ^testing.T) {
	r := route(FOCUSED, frame_of({.F}, {.Ctrl}), true)
	only(t, r, {.Focus_Search})
	testing.expect(t, r.focus.field_focused)
	r = route(FOCUSED, frame_of({.LEFT, .RIGHT}, {.Alt}), true)
	only(t, r, {.History_Back, .History_Forward})
	testing.expect_value(t, r.text.keys, bit_set[Edit_Key]{}) // the cursor does not move
	r = route(FOCUSED, frame_of({.F1}), true)
	only(t, r, {.Toggle_Help})
	testing.expect(t, r.focus.help_open && r.focus.field_focused)
}

@(test)
test_route_help_open :: proc(t: ^testing.T) {
	help := Focus {
		help_open = true,
	}
	for keys in ([][]rl.KeyboardKey{{.ESCAPE}, {.F1}}) {
		r := route(help, frame_of(keys), true)
		only(t, r, {}) // consumed: Esc does not also go back
		testing.expect(t, !r.focus.help_open)
	}
	r := route(help, frame_of({}, text = "?"), true)
	only(t, r, {})
	testing.expect(t, !r.focus.help_open)
	r = route(help, frame_of({.N}), true)
	only(t, r, {.Arrive})
	testing.expect(t, r.focus.help_open)
	// a focused field under the overlay gets no text nor edit keys, and stays gated
	covered := Focus {
		help_open     = true,
		field_focused = true,
	}
	r = route(covered, frame_of({.N, .BACKSPACE, .LEFT}, text = "n"), true)
	only(t, r, {})
	testing.expect_value(t, len(r.text.runes), 0)
	testing.expect_value(t, r.text.keys, bit_set[Edit_Key]{})
	r = route(covered, frame_of({.ESCAPE}), true)
	testing.expect(t, !r.focus.help_open && r.focus.field_focused) // Esc closes the help, not the field
	testing.expect(t, !r.field_esc)
	// once closed in this frame, the rest of the frame's runes reach the field
	r = route(covered, frame_of({.F1}, text = "ab"), true)
	testing.expect_value(t, string_of(r.text.runes), "ab")
}

@(test)
test_route_scripted_like_keys :: proc(t: ^testing.T) {
	// `--actions` goes through the same routing: a scripted action has the same effect as its key.
	for b in BINDINGS {
		key := route(UNFOCUSED, frame_of({b.key}, b.mods), true)
		f := frame_of({})
		f.scripted = {b.action}
		scripted := route(UNFOCUSED, f, true)
		testing.expectf(t, slice.equal(key.actions, scripted.actions), "%v", b.action)
		testing.expectf(t, key.focus == scripted.focus, "%v", b.action)
	}
	// and splits the same way between the viewer and the shell
	testing.expect(t, action_is_shell(.Toggle_Panel))
	testing.expect(t, action_is_shell(.Camera_Preset_N))
	testing.expect(t, !action_is_shell(.Arrive))
	testing.expect(t, !action_is_shell(.History_Back))
}

@(private = "file")
string_of :: proc(rs: []rune) -> string {
	return utf8.runes_to_string(rs, context.temp_allocator)
}

@(test)
test_route_scripted_focused :: proc(t: ^testing.T) {
	// with the field focused a scripted action is gated like its key: N types nothing and fires nothing, Esc leaves
	f := frame_of({})
	f.scripted = {.Arrive}
	only(t, route(FOCUSED, f, true), {})
	f.scripted = {.Back}
	r := route(FOCUSED, f, true)
	only(t, r, {})
	testing.expect(t, r.field_esc && !r.focus.field_focused)
	f.scripted = {.Focus_Search}
	only(t, route(FOCUSED, f, true), {.Focus_Search})
}

@(test)
test_route_slash_frame_gates_presses :: proc(t: ^testing.T) {
	// "/s" typed in one frame: the S press does not also swap, the s is the query's first letter
	r := route(UNFOCUSED, frame_of({.S}, text = "/s"), true)
	only(t, r, {.Focus_Search})
	testing.expect(t, r.focus.field_focused)
	testing.expect_value(t, string_of(r.text.runes), "s")
	// a press that fires with focus still fires
	r = route(UNFOCUSED, frame_of({.LEFT}, {.Alt}, text = "/"), true)
	only(t, r, {.History_Back, .Focus_Search})
	// without a field the `/` focuses nothing, so the presses fire as usual
	only(t, route(UNFOCUSED, frame_of({.S}, text = "/s"), false), {.Toggle_Swap, .Focus_Search})
}
