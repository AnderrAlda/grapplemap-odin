package ui

import rl "vendor:raylib"

// Keyboard routing (ADR 0009 d3/d4/d5): the shell gathers one frame of input (`Frame_Input`) and `route` hands each
// key and typed rune to exactly one owner — the help overlay, the focused search field, or the bindings and the
// camera. Pure: no raylib calls, tested in `focus_test.odin`.

// Typed-character aliases: recognised as runes (`GetCharPressed`), so they work on any keyboard layout (d4).
SEARCH_ALIAS :: '/'
HELP_ALIAS :: '?'

// While the field is focused, a binding still fires if it has one of these modifiers (Ctrl+F, Alt+←/→) or its
// action is in `FIELD_PASS_THROUGH` (F1); every other binding is gated (d3.2).
FIELD_FIRING_MODS :: bit_set[Modifier]{.Ctrl, .Alt}
FIELD_PASS_THROUGH :: bit_set[Action]{.Toggle_Help}
// With Alt held the arrows never orbit: Alt+←/→ are history, Alt+↑/↓ do nothing (d5).
CAMERA_ARROWS :: bit_set[Camera_Key]{.Left, .Right, .Up, .Down}

// Key_Press is one key pressed this frame with the modifiers held at the time.
Key_Press :: struct {
	key:  rl.KeyboardKey,
	mods: bit_set[Modifier],
}

// Frame_Input is one frame of keyboard input, filled once by the shell (`gather_frame_input`). `paste` is the
// clipboard when Ctrl+V was pressed ("" otherwise). `scripted` are `--actions` (debug builds): already actions, they
// take the same path as the keys after the presses.
Frame_Input :: struct {
	presses:      []Key_Press,
	runes:        []rune,
	mods:         bit_set[Modifier], // held this frame
	camera_keys:  bit_set[Camera_Key], // held this frame
	camera_reset: bool, // `CAMERA_RESET_KEY` pressed
	paste:        string,
	scripted:     []Action,
}

// Focus is who owns the keys between frames. The search field and the help overlay arrive with #281/#282; until then
// the shell passes `field_available = false` and `field_focused` stays false.
Focus :: struct {
	field_focused: bool,
	help_open:     bool,
}

// Routed is what one frame's keys mean. `focus` is the focus after the frame (a typed `/` or Ctrl+F focuses the
// field, Esc leaves it, F1/`?`/Esc open or close the help). `actions` are in the temp allocator, in order: the
// shell sends each to `viewer_apply` or, for `SHELL_ACTIONS`, to its own code. `text` and the `field_*` fields are
// for the focused field only.
Routed :: struct {
	focus:        Focus,
	actions:      []Action,
	text:         Text_Input,
	camera_keys:  bit_set[Camera_Key],
	camera_reset: bool,
	field_esc:    bool, // the field was left with Esc
	field_enter:  bool, // go to the selected result
	field_up:     int, // ↑ presses: move the result selection
	field_down:   int,
}

// action_is_shell tells whether `a` is the shell's (panel, camera preset, help) rather than `viewer_apply`'s.
action_is_shell :: proc(a: Action) -> bool {
	return a in SHELL_ACTIONS
}

// route applies the order of ADR 0009 d3 to one frame: presses, then typed runes, then the scripted actions, each
// seeing the focus left by the ones before (so the runes after a typed `/` reach the newly focused field). Without a
// field (`field_available` false) the field is never focused.
route :: proc(focus: Focus, frame: Frame_Input, field_available: bool) -> (r: Routed) {
	r.focus = focus
	if !field_available {
		r.focus.field_focused = false
	}
	actions := make([dynamic]Action, context.temp_allocator)
	runes := make([dynamic]rune, context.temp_allocator)

	for p in frame.presses {
		a, bound := action_for(p.key, p.mods)
		if bound && help_consumes(&r.focus, a) {
			continue
		}
		if r.focus.field_focused {
			if bound && (p.mods & FIELD_FIRING_MODS != {} || a in FIELD_PASS_THROUGH) {
				fire(&r.focus, &actions, a, field_available)
			} else if !r.focus.help_open {
				field_key(&r, p, frame.paste)
			}
			continue
		}
		if bound {
			fire(&r.focus, &actions, a, field_available)
		}
	}

	for ch in frame.runes {
		if r.focus.help_open && ch == HELP_ALIAS {
			r.focus.help_open = false
			continue
		}
		if r.focus.field_focused {
			if !r.focus.help_open {
				append(&runes, ch)
			}
			continue
		}
		switch ch {
		case SEARCH_ALIAS:
			fire(&r.focus, &actions, .Focus_Search, field_available)
		case HELP_ALIAS:
			fire(&r.focus, &actions, .Toggle_Help, field_available)
		}
	}

	for a in frame.scripted {
		if !help_consumes(&r.focus, a) {
			fire(&r.focus, &actions, a, field_available)
		}
	}

	// The camera keys are gated while the field is focused: it uses ←/→/Home/End and "r" is text.
	if !r.focus.field_focused {
		r.camera_keys = frame.camera_keys
		if .Alt in frame.mods {
			r.camera_keys -= CAMERA_ARROWS
		}
		r.camera_reset = frame.camera_reset
	}
	r.actions = actions[:]
	r.text.runes = runes[:]
	return r
}

// help_consumes closes the open help overlay on Esc (`Back`) or F1 (`Toggle_Help`): the key does nothing else (d3.1).
@(private = "file")
help_consumes :: proc(f: ^Focus, a: Action) -> bool {
	if f.help_open && (a == .Back || a == .Toggle_Help) {
		f.help_open = false
		return true
	}
	return false
}

// fire emits `a` with the focus change it makes.
@(private = "file")
fire :: proc(f: ^Focus, actions: ^[dynamic]Action, a: Action, field_available: bool) {
	append(actions, a)
	#partial switch a {
	case .Focus_Search:
		f.field_focused = field_available
	case .Toggle_Help:
		f.help_open = !f.help_open
	}
}

// field_key is a non-firing press while the field is focused and visible: an edit, Esc, Enter or ↑/↓; anything else
// is gated (it only types, through its rune).
@(private = "file")
field_key :: proc(r: ^Routed, p: Key_Press, paste: string) {
	alt := .Alt in p.mods
	#partial switch p.key {
	case .ESCAPE:
		r.field_esc = true
		r.focus.field_focused = false
	case .ENTER:
		r.field_enter = true
	case .UP:
		if !alt {
			r.field_up += 1
		}
	case .DOWN:
		if !alt {
			r.field_down += 1
		}
	case .LEFT:
		if !alt {
			r.text.keys += {.Left}
		}
	case .RIGHT:
		if !alt {
			r.text.keys += {.Right}
		}
	case .HOME:
		r.text.keys += {.Home}
	case .END:
		r.text.keys += {.End}
	case .BACKSPACE:
		r.text.keys += {.Word_Backspace} if .Ctrl in p.mods else {.Backspace}
	case .DELETE:
		r.text.keys += {.Delete}
	case .V:
		if .Ctrl in p.mods && !alt {
			r.text.paste = paste
		}
	}
}
