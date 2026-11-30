package ui

import "core:strings"
import "core:unicode/utf8"
import rl "vendor:raylib"

// Hand-drawn HUD widgets (plan #202). State and hit-testing are pure (tested without a window); only `draw_*` use
// raylib. The shell fills one `Mouse_State` per frame: the only place the mouse is read.

ELLIPSIS :: '…'

HUD_TEXT_COLOR :: rl.Color{235, 238, 245, 255}
HUD_TEXT_DISABLED_COLOR :: rl.Color{130, 136, 150, 255}
HUD_BUTTON_COLOR :: rl.Color{52, 58, 74, 235}
HUD_BUTTON_HOVER_COLOR :: rl.Color{72, 80, 102, 245}
HUD_BUTTON_DOWN_COLOR :: rl.Color{36, 41, 54, 245}
HUD_TOGGLE_ON_COLOR :: rl.Color{64, 130, 220, 245}
HUD_TRACK_COLOR :: rl.Color{52, 58, 74, 235}
HUD_FILL_COLOR :: rl.Color{64, 130, 220, 255}
HUD_KNOB_COLOR :: rl.Color{235, 238, 245, 255}
HUD_ROUNDNESS :: 0.25
HUD_ROUND_SEGMENTS :: 6
HUD_TRACK_HEIGHT :: 6
HUD_KNOB_RADIUS :: 8
HUD_TEXT_PADDING :: 6
HUD_TEXT_SPACING :: 0

Rect :: struct {
	x, y, w, h: f32,
}

Mouse_State :: struct {
	pos:                     [2]f32,
	down, pressed, released: bool,
}

rect_contains :: proc(r: Rect, p: [2]f32) -> bool {
	return p.x >= r.x && p.x < r.x + r.w && p.y >= r.y && p.y < r.y + r.h
}

// Button_State remembers whether the press started inside the button.
Button_State :: struct {
	armed: bool,
}

// button_update is true on the frame the mouse is released inside a button that was also pressed inside.
button_update :: proc(s: ^Button_State, r: Rect, m: Mouse_State) -> (clicked: bool) {
	inside := rect_contains(r, m.pos)
	if m.pressed {
		s.armed = inside
	}
	if m.released {
		clicked = s.armed && inside
		s.armed = false
	}
	return
}

Slider_State :: struct {
	dragging: bool,
}

// slider_value maps the mouse x to [0, 1] along `track`, clamped.
slider_value :: proc(track: Rect, x: f32) -> f64 {
	if track.w <= 0 {
		return 0
	}
	return f64(clamp((x - track.x) / track.w, 0, 1))
}

// slider_update: a drag starts on a press inside `r` (track or knob), follows the mouse even outside, and ends on
// release. `began`/`ended` are true on one frame each; `value` is meaningful when `began || changed`.
slider_update :: proc(
	s: ^Slider_State,
	r: Rect,
	m: Mouse_State,
) -> (
	value: f64,
	changed, began, ended: bool,
) {
	if m.pressed && rect_contains(r, m.pos) {
		s.dragging = true
		began = true
	}
	if s.dragging {
		value = slider_value(r, m.pos.x)
		changed = true
		if m.released || !m.down && !began {
			s.dragging = false
			ended = true
		}
	}
	return
}

// ellipsize returns the longest prefix of `text` (cut on rune boundaries) that, followed by `…`, fits in `max_w`; the
// text itself if it fits; "" if not even `…` fits. `width` measures a string (a fake in tests, `MeasureTextEx` in the
// app). The result is allocated with `allocator` unless it is `text` itself.
ellipsize :: proc(
	text: string,
	max_w: f32,
	width: proc(s: string, data: rawptr) -> f32,
	data: rawptr,
	allocator := context.temp_allocator,
) -> string {
	if width(text, data) <= max_w {
		return text
	}
	ell := utf8.runes_to_string([]rune{ELLIPSIS}, context.temp_allocator) or_else ""
	if width(ell, data) > max_w {
		return ""
	}
	// Rune-boundary byte offsets, longest prefix first.
	ends := make([dynamic]int, 0, len(text), context.temp_allocator)
	for _, i in text {
		append(&ends, i)
	}
	for k := len(ends) - 1; k >= 0; k -= 1 {
		cand := strings.concatenate({text[:ends[k]], ell}, allocator)
		if width(cand, data) <= max_w {
			return cand
		}
		delete(cand, allocator)
	}
	return ell
}

@(private = "file")
measure :: proc(s: string, data: rawptr) -> f32 {
	font := (^rl.Font)(data)^
	cs := strings.clone_to_cstring(s, context.temp_allocator)
	return rl.MeasureTextEx(font, cs, FONT_SIZE, HUD_TEXT_SPACING).x
}

// draw_text_fit draws `text` left-aligned and vertically centred in `r`, ellipsised if wider than `r` (minus padding).
draw_text_fit :: proc(font: rl.Font, text: string, r: Rect, color: rl.Color) {
	f := font
	fitted := ellipsize(text, r.w - 2 * HUD_TEXT_PADDING, measure, &f)
	cs := strings.clone_to_cstring(fitted, context.temp_allocator)
	pos := rl.Vector2{r.x + HUD_TEXT_PADDING, r.y + (r.h - FONT_SIZE) / 2}
	rl.DrawTextEx(font, cs, pos, FONT_SIZE, HUD_TEXT_SPACING, color)
}

@(private = "file")
to_rl :: proc(r: Rect) -> rl.Rectangle {
	return {r.x, r.y, r.w, r.h}
}

// draw_button draws a labelled button; `on` highlights a toggle (a button with a state kept by the caller).
draw_button :: proc(
	font: rl.Font,
	r: Rect,
	label: string,
	m: Mouse_State,
	on := false,
	enabled := true,
) {
	color := HUD_BUTTON_COLOR
	if on {
		color = HUD_TOGGLE_ON_COLOR
	} else if enabled && rect_contains(r, m.pos) {
		color = HUD_BUTTON_DOWN_COLOR if m.down else HUD_BUTTON_HOVER_COLOR
	}
	rl.DrawRectangleRounded(to_rl(r), HUD_ROUNDNESS, HUD_ROUND_SEGMENTS, color)
	f := font
	cs := strings.clone_to_cstring(label, context.temp_allocator)
	size := rl.MeasureTextEx(f, cs, FONT_SIZE, HUD_TEXT_SPACING)
	pos := rl.Vector2{r.x + (r.w - size.x) / 2, r.y + (r.h - size.y) / 2}
	rl.DrawTextEx(
		f,
		cs,
		pos,
		FONT_SIZE,
		HUD_TEXT_SPACING,
		HUD_TEXT_COLOR if enabled else HUD_TEXT_DISABLED_COLOR,
	)
}

draw_toggle :: proc(font: rl.Font, r: Rect, label: string, on: bool, m: Mouse_State) {
	draw_button(font, r, label, m, on)
}

// draw_slider draws the track, the filled part and the knob at `value` ∈ [0, 1]; greyed when not `enabled`.
draw_slider :: proc(r: Rect, value: f64, enabled := true) {
	cy := r.y + r.h / 2
	track := Rect{r.x, cy - HUD_TRACK_HEIGHT / 2, r.w, HUD_TRACK_HEIGHT}
	rl.DrawRectangleRounded(to_rl(track), 1, HUD_ROUND_SEGMENTS, HUD_TRACK_COLOR)
	if !enabled {
		return
	}
	v := f32(clamp(value, 0, 1))
	fill := track
	fill.w *= v
	rl.DrawRectangleRounded(to_rl(fill), 1, HUD_ROUND_SEGMENTS, HUD_FILL_COLOR)
	rl.DrawCircleV({r.x + r.w * v, cy}, HUD_KNOB_RADIUS, HUD_KNOB_COLOR)
}
