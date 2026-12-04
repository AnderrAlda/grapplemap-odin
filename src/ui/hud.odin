package ui

import "app:core"
import "core:fmt"
import "core:strings"
import rl "vendor:raylib"

// The viewer's HUD (plan #202, PR 2): layout (pure), mouse handling through the same `viewer_apply`/`viewer_scrub*` as
// the keys, and drawing. Everything is in screen units; the bar sits at the bottom, the key hints under it.

HUD_PAD :: 8
HUD_BAR_HEIGHT :: 44
HUD_TIP_HEIGHT :: 22
HUD_CAPTION_HEIGHT :: 30
HUD_BUTTON_HEIGHT :: 28
HUD_ROW_HEIGHT :: 26
HUD_LIST_MAX_ROWS :: 10
HUD_LIST_WIDTH :: 340
HUD_PLAY_WIDTH :: 64
HUD_STEP_WIDTH :: 28
HUD_SPEED_WIDTH :: 48
HUD_LOOP_WIDTH :: 56
HUD_MIRROR_WIDTH :: 68
HUD_SWAP_WIDTH :: 60
HUD_DOUBLE_CLICK_SECONDS :: 0.4
HUD_PANEL_COLOR :: rl.Color{24, 28, 38, 215}
HUD_ROW_SELECTED_COLOR :: rl.Color{64, 130, 220, 235}
HUD_ROW_HOVER_COLOR :: rl.Color{52, 58, 74, 235}

Hud_Layout :: struct {
	bar, tip, caption, list:           Rect,
	play, scrub:                       Rect,
	speed_down, speed_label, speed_up: Rect,
	loop, mirror, swap:                Rect,
	row_h:                             f32,
	first_row, rows:                   int, // visible window of the transition list
}

// hud_layout places every element for a `screen_w`×`screen_h` window, a list of `options` rows and the row to keep in
// view. Pure. In a tiny window the slider shrinks to nothing and the buttons may run off-screen, but no rect has a
// negative size and the caption/list stay above the bar.
hud_layout :: proc(screen_w, screen_h: f32, options, selected: int) -> (l: Hud_Layout) {
	sw, sh := max(screen_w, 0), max(screen_h, 0)
	l.tip = {0, max(sh - HUD_TIP_HEIGHT, 0), sw, min(HUD_TIP_HEIGHT, sh)}
	l.bar = {0, max(l.tip.y - HUD_BAR_HEIGHT, 0), sw, min(HUD_BAR_HEIGHT, l.tip.y)}
	by := l.bar.y + (l.bar.h - HUD_BUTTON_HEIGHT) / 2
	x: f32 = HUD_PAD
	place :: proc(x: ^f32, by, w: f32) -> Rect {
		r := Rect{x^, by, w, HUD_BUTTON_HEIGHT}
		x^ += w + HUD_PAD
		return r
	}
	l.play = place(&x, by, HUD_PLAY_WIDTH)
	slider_x := x

	// Right group, laid out from the right edge.
	right := sw - HUD_PAD
	back :: proc(right: ^f32, by, w: f32) -> Rect {
		right^ -= w
		r := Rect{right^, by, w, HUD_BUTTON_HEIGHT}
		right^ -= HUD_PAD
		return r
	}
	l.swap = back(&right, by, HUD_SWAP_WIDTH)
	l.mirror = back(&right, by, HUD_MIRROR_WIDTH)
	l.loop = back(&right, by, HUD_LOOP_WIDTH)
	l.speed_up = back(&right, by, HUD_STEP_WIDTH)
	l.speed_label = back(&right, by, HUD_SPEED_WIDTH)
	l.speed_down = back(&right, by, HUD_STEP_WIDTH)

	// The knob (radius `HUD_KNOB_RADIUS`) sticks out of the track at both ends: keep it clear of the neighbours.
	sx := slider_x + HUD_KNOB_RADIUS
	l.scrub = {
		sx,
		l.bar.y + (l.bar.h - 2 * HUD_KNOB_RADIUS) / 2,
		max(right - HUD_KNOB_RADIUS - sx, 0),
		2 * HUD_KNOB_RADIUS,
	}

	cy := min(f32(HUD_PAD), l.bar.y)
	l.caption = {HUD_PAD, cy, max(sw - 2 * HUD_PAD, 0), clamp(l.bar.y - cy, 0, HUD_CAPTION_HEIGHT)}
	l.row_h = HUD_ROW_HEIGHT
	top := l.caption.y + l.caption.h + HUD_PAD
	fit := max(int((l.bar.y - HUD_PAD - top) / HUD_ROW_HEIGHT), 0)
	l.rows = min(options, HUD_LIST_MAX_ROWS, fit)
	l.first_row = clamp(selected - l.rows / 2, 0, max(options - l.rows, 0))
	lw := min(f32(HUD_LIST_WIDTH), max(sw - 2 * HUD_PAD, 0))
	l.list = {sw - HUD_PAD - lw, top, lw, f32(l.rows) * HUD_ROW_HEIGHT}
	return
}

// hud_row_at is the option index under `p`, or -1.
hud_row_at :: proc(l: Hud_Layout, p: [2]f32) -> int {
	if l.rows == 0 || !rect_contains(l.list, p) {
		return -1
	}
	return l.first_row + int((p.y - l.list.y) / l.row_h)
}

Hud :: struct {
	play, speed_down, speed_up, loop, mirror, swap: Button_State,
	scrub:                                          Slider_State,
	row:                                            Button_State,
	last_row:                                       int,
	last_click:                                     f64,
	captures:                                       bool, // a press that started on the HUD owns the mouse until release
}

hud_init :: proc(h: ^Hud) {
	h^ = {
		last_row = -1,
	}
}

// hud_over is true when `p` is over any HUD element.
hud_over :: proc(l: Hud_Layout, p: [2]f32) -> bool {
	return(
		rect_contains(l.bar, p) ||
		rect_contains(l.tip, p) ||
		rect_contains(l.caption, p) ||
		rect_contains(l.list, p) \
	)
}

// hud_captures_mouse: the camera must ignore the mouse (drag and wheel) this frame.
hud_captures_mouse :: proc(h: ^Hud, l: Hud_Layout, p: [2]f32) -> bool {
	return h.captures || hud_over(l, p)
}

// hud_update applies this frame's mouse to the viewer through the same paths as the keys. Call after the key
// actions and before `viewer_update`. `now` is the time in seconds (double clicks).
hud_update :: proc(
	h: ^Hud,
	v: ^Viewer,
	g: ^core.Graph,
	l: Hud_Layout,
	m: Mouse_State,
	now: f64,
) -> core.Error {
	if m.pressed {
		h.captures = hud_over(l, m.pos)
	}
	defer if m.released {
		h.captures = false
	}
	if button_update(&h.play, l.play, m) {
		_, playing := v.playing.?
		viewer_apply(v, g, .Toggle_Play if playing else .Play_Selected) or_return
	}
	if button_update(&h.speed_down, l.speed_down, m) {
		viewer_apply(v, g, .Speed_Down) or_return
	}
	if button_update(&h.speed_up, l.speed_up, m) {
		viewer_apply(v, g, .Speed_Up) or_return
	}
	if button_update(&h.loop, l.loop, m) {
		viewer_apply(v, g, .Toggle_Loop) or_return
	}
	if button_update(&h.mirror, l.mirror, m) {
		viewer_apply(v, g, .Toggle_Mirror) or_return
	}
	if button_update(&h.swap, l.swap, m) {
		viewer_apply(v, g, .Toggle_Swap) or_return
	}

	if _, ok := v.playing.?; ok {
		value, changed, began, ended := slider_update(&h.scrub, l.scrub, m)
		if began {
			viewer_scrub_begin(v)
		}
		if changed {
			viewer_scrub(v, g, value * core.timed_duration(v.path[:], g))
		}
		if ended {
			viewer_scrub_end(v)
		}
	} else {
		h.scrub = {}
	}

	if m.pressed {
		if row := hud_row_at(l, m.pos); row >= 0 && row < len(v.options) {
			v.selected = row
			if row == h.last_row && now - h.last_click <= HUD_DOUBLE_CLICK_SECONDS {
				viewer_apply(v, g, .Play_Selected) or_return
				h.last_row = -1
			} else {
				h.last_row, h.last_click = row, now
			}
		}
	}
	return nil
}

// hud_scrub_value is the scrub bar position in [0, 1] (0 at rest).
hud_scrub_value :: proc(v: ^Viewer, g: ^core.Graph) -> f64 {
	if p, ok := &v.playing.?; ok {
		d := core.timed_duration(v.path[:], g)
		if d > 0 {
			return clamp(core.timed_elapsed(p, g) / d, 0, 1)
		}
	}
	return 0
}

// hud_caption_text: at rest the node's first description line, or `p<N>` if anonymous; playing, the step's caption.
// Allocated in `context.temp_allocator`.
hud_caption_text :: proc(v: ^Viewer, g: ^core.Graph) -> string {
	if _, ok := v.playing.?; ok {
		if s, err := core.caption(g, v.path[0].step.seq, context.temp_allocator); err == nil {
			return s
		}
		return ""
	}
	n := g.nodes[v.node.node]
	if len(n.description) > 0 {
		// The DB writes line breaks as a literal backslash-n; `core.caption` shows them as spaces, so do the same.
		text, _ := strings.replace_all(n.description[0], `\n`, " ", context.temp_allocator)
		return text
	}
	return fmt.tprintf("p%d", v.node.node)
}

// hud_option_text is a list row: `t<N>` and the step's caption.
hud_option_text :: proc(g: ^core.Graph, s: core.Step) -> string {
	c, _ := core.caption(g, s.seq, context.temp_allocator)
	return fmt.tprintf("t%d  %s", s.seq, c)
}

// TODO(#282): the phase 5 keys are listed though their owners (#281-#284) are not wired yet; #282 shortens the
// hint line and moves the full list to the help overlay.
@(rodata)
ACTION_HINTS := [Action]string {
	.Next_Transition   = "next",
	.Prev_Transition   = "prev",
	.Play_Selected     = "play",
	.Arrive            = "arrive",
	.Back              = "back",
	.Toggle_Play       = "pause",
	.Speed_Down        = "slower",
	.Speed_Up          = "faster",
	.Toggle_Loop       = "loop",
	.Toggle_Mirror     = "mirror",
	.Toggle_Swap       = "swap",
	.Toggle_Style      = "style",
	.Cycle_Theme       = "theme",
	.Cycle_Ghost       = "ghost",
	.Toggle_Panel      = "panel",
	.Focus_Search      = "search",
	.History_Back      = "history back",
	.History_Forward   = "history forward",
	.Camera_Preset_N   = "view N",
	.Camera_Preset_E   = "view E",
	.Camera_Preset_S   = "view S",
	.Camera_Preset_W   = "view W",
	.Camera_Preset_Top = "view top",
	.Toggle_Help       = "help",
}

// MODIFIER_LABELS prefix a binding's key in the hint line ("Ctrl+F").
@(rodata)
MODIFIER_LABELS := [Modifier]string {
	.Shift = "Shift+",
	.Ctrl  = "Ctrl+",
	.Alt   = "Alt+",
}

// key_label names a bound key for the hint line.
key_label :: proc(k: rl.KeyboardKey) -> string {
	#partial switch k {
	case .TAB:
		return "Tab"
	case .ENTER:
		return "Enter"
	case .ESCAPE:
		return "Esc"
	case .SPACE:
		return "Space"
	case .LEFT_BRACKET:
		return "["
	case .RIGHT_BRACKET:
		return "]"
	case .L:
		return "L"
	case .M:
		return "M"
	case .N:
		return "N"
	case .S:
		return "S"
	case .G:
		return "G"
	case .T:
		return "T"
	case .V:
		return "V"
	case .P:
		return "P"
	case .F:
		return "F"
	case .LEFT:
		return "Left"
	case .RIGHT:
		return "Right"
	case .ONE:
		return "1"
	case .TWO:
		return "2"
	case .THREE:
		return "3"
	case .FOUR:
		return "4"
	case .FIVE:
		return "5"
	case .F1:
		return "F1"
	}
	return "?"
}

// hud_hints is the one-line key tooltip, built from `BINDINGS` so it never drifts from them. Without the modern
// path (`modern_available` false) the `MODERN_ONLY_ACTIONS` are left out: their keys do nothing.
hud_hints :: proc(modern_available: bool) -> string {
	b := strings.builder_make(context.temp_allocator)
	first := true
	for bind in BINDINGS {
		if bind.action in MODERN_ONLY_ACTIONS && !modern_available {
			continue
		}
		if !first {
			strings.write_string(&b, "   ")
		}
		first = false
		for m in bind.mods {
			strings.write_string(&b, MODIFIER_LABELS[m])
		}
		strings.write_string(&b, key_label(bind.key))
		strings.write_byte(&b, ' ')
		strings.write_string(&b, ACTION_HINTS[bind.action])
	}
	return strings.to_string(b)
}

hud_draw :: proc(font: rl.Font, v: ^Viewer, g: ^core.Graph, l: Hud_Layout, m: Mouse_State) {
	panel :: proc(r: Rect) {
		rl.DrawRectangleRec({r.x, r.y, r.w, r.h}, HUD_PANEL_COLOR)
	}
	panel(l.caption)
	draw_text_fit(font, hud_caption_text(v, g), l.caption, HUD_TEXT_COLOR)
	panel(l.bar)
	panel(l.tip)
	draw_text_fit(font, hud_hints(v.modern_available), l.tip, HUD_TEXT_DISABLED_COLOR)

	_, playing := v.playing.?
	label := "Pause" if playing && !v.paused else "Play"
	draw_button(font, l.play, label, m)
	draw_slider(l.scrub, hud_scrub_value(v, g), playing)
	draw_button(font, l.speed_down, "-", m)
	speed := fmt.ctprintf("%gx", SPEEDS[v.speed_index])
	draw_text_fit(font, string(speed), l.speed_label, HUD_TEXT_COLOR)
	draw_button(font, l.speed_up, "+", m)
	draw_toggle(font, l.loop, "Loop", v.loop, m)
	draw_toggle(font, l.mirror, "Mirror", v.mirror, m)
	draw_toggle(font, l.swap, "Swap", v.swap, m)

	for i in 0 ..< l.rows {
		idx := l.first_row + i
		r := Rect{l.list.x, l.list.y + f32(i) * l.row_h, l.list.w, l.row_h}
		color := HUD_PANEL_COLOR
		if idx == v.selected {
			color = HUD_ROW_SELECTED_COLOR
		} else if rect_contains(r, m.pos) {
			color = HUD_ROW_HOVER_COLOR
		}
		rl.DrawRectangleRec({r.x, r.y, r.w, r.h}, color)
		draw_text_fit(font, hud_option_text(g, v.options[idx]), r, HUD_TEXT_COLOR)
	}
}
