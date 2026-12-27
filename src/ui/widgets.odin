package ui

import "core:math"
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

// Scissor cuts: every `BeginScissorMode`/`EndScissorMode` sends the pending render batch, so the UI counts them
// (`--ui-timing` reports them per frame). A package counter that always counts (one integer increment): it is
// instrumentation, not state.
@(private = "file")
scissor_cuts: int

// begin_scissor starts a scissor on `r` (counted).
begin_scissor :: proc(r: Rect) {
	rl.BeginScissorMode(i32(r.x), i32(r.y), i32(r.w), i32(r.h))
	count_scissor_cut()
}

// end_scissor ends the scissor (counted).
end_scissor :: proc() {
	rl.EndScissorMode()
	count_scissor_cut()
}

count_scissor_cut :: proc() {
	scissor_cuts += 1
}

// scissor_cuts_take returns the cuts since the last call and resets the count.
scissor_cuts_take :: proc() -> int {
	n := scissor_cuts
	scissor_cuts = 0
	return n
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
	// Rune-boundary byte offsets.
	ends := make([dynamic]int, 0, len(text), context.temp_allocator)
	for _, i in text {
		append(&ends, i)
	}
	// The width of `prefix + …` never decreases with the prefix length (advances are >= 0, and the text has no `\n`,
	// which `MeasureTextEx` would turn into a line break), so a binary search
	// finds the longest prefix that fits in O(log n) measures. `lo` is the largest rune count known to fit (0 always
	// does: `…` alone fits, checked above); `hi` the smallest known not to (the whole text does not fit).
	lo, hi := 0, len(ends)
	for hi - lo > 1 {
		mid := lo + (hi - lo) / 2
		cand := strings.concatenate({text[:ends[mid]], ell}, context.temp_allocator)
		if width(cand, data) <= max_w {
			lo = mid
		} else {
			hi = mid
		}
	}
	if lo == 0 {
		return strings.clone(ell, allocator)
	}
	return strings.concatenate({text[:ends[lo]], ell}, allocator)
}

// wrap_text breaks `text` at spaces into lines no wider than `max_w` (`width` measures a string). A single word wider
// than `max_w` is ellipsised (`ellipsize`), never split. Empty or all-blank text gives no lines. The slice and the
// lines it holds are allocated with `allocator`; lines that are slices of `text` are not copied.
wrap_text :: proc(
	text: string,
	max_w: f32,
	width: proc(s: string, data: rawptr) -> f32,
	data: rawptr,
	allocator := context.temp_allocator,
) -> []string {
	lines := make([dynamic]string, allocator)
	words := strings.fields(text, context.temp_allocator)
	start, end := -1, 0 // byte range of the current line inside `text`
	for w in words {
		// `w` is a sub-slice of `text`: recover its offset by pointer arithmetic.
		w_start := int(uintptr(raw_data(w)) - uintptr(raw_data(text)))
		w_end := w_start + len(w)
		if start >= 0 && width(text[start:w_end], data) <= max_w {
			end = w_end
			continue
		}
		if start >= 0 {
			append(&lines, text[start:end])
		}
		start, end = w_start, w_end
		if width(w, data) > max_w {
			append(&lines, ellipsize(w, max_w, width, data, allocator))
			start = -1
		}
	}
	if start >= 0 {
		append(&lines, text[start:end])
	}
	return lines[:]
}

// measure_text is the `width` callback of `ellipsize`/`wrap_text` for a `^rl.Font` in `data`.
measure_text :: proc(s: string, data: rawptr) -> f32 {
	return text_width((^rl.Font)(data)^, s)
}

// draw_text_fit draws `text` left-aligned and vertically centred in `r`, ellipsised if wider than `r` (minus padding).
draw_text_fit :: proc(font: rl.Font, text: string, r: Rect, color: rl.Color) {
	f := font
	fitted := ellipsize(text, r.w - 2 * HUD_TEXT_PADDING, measure_text, &f)
	cs := strings.clone_to_cstring(fitted, context.temp_allocator)
	pos := rl.Vector2{r.x + HUD_TEXT_PADDING, r.y + (r.h - FONT_SIZE) / 2}
	rl.DrawTextEx(font, cs, pos, FONT_SIZE, HUD_TEXT_SPACING, color)
}

@(private)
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

// Phase 5 widgets (ADR 0009 d1/d2): chip, virtual list, tabs, panel frame. Pure `*_layout`/`*_update`, `draw_*` apart.

WIDGET_CHIP_HEIGHT :: 22
WIDGET_CHIP_CLOSE_WIDTH :: 18
WIDGET_CHIP_INCLUDE_COLOR :: rl.Color{52, 96, 160, 245}
WIDGET_CHIP_EXCLUDE_COLOR :: rl.Color{150, 60, 64, 245}
// The `×` is drawn as two lines and the minus is ASCII: the font atlas holds printable ASCII, not U+00D7 or U+2212.
WIDGET_CHIP_CROSS_HALF :: 4
WIDGET_CHIP_CROSS_THICK :: 1.5
WIDGET_CHIP_EXCLUDE_PREFIX :: "-"
WIDGET_PILL_ROUNDNESS :: 1
WIDGET_LIST_WHEEL_ROWS :: 3
WIDGET_TAB_ACTIVE_COLOR :: rl.Color{64, 130, 220, 245}
WIDGET_PANEL_BORDER_COLOR :: rl.Color{72, 80, 102, 255}
WIDGET_PANEL_BORDER :: 1

Chip_Kind :: enum {
	Include,
	Exclude,
}

// Chip_Layout: the whole chip and its `×` hit area (the right end of `rect`).
Chip_Layout :: struct {
	rect, close: Rect,
}

// chip_text is the label as drawn: exclude chips read `-tag`. Allocated with `allocator` for `.Exclude`.
chip_text :: proc(label: string, kind: Chip_Kind, allocator := context.temp_allocator) -> string {
	if kind == .Exclude {
		return strings.concatenate({WIDGET_CHIP_EXCLUDE_PREFIX, label}, allocator)
	}
	return label
}

// chip_layout places a chip with its top-left at (x, y): padding, the label (`width` measures it), the `×`.
chip_layout :: proc(
	label: string,
	kind: Chip_Kind,
	x, y: f32,
	width: proc(s: string, data: rawptr) -> f32,
	data: rawptr,
) -> Chip_Layout {
	w := HUD_TEXT_PADDING + width(chip_text(label, kind), data) + WIDGET_CHIP_CLOSE_WIDTH
	return {
		rect = {x, y, w, WIDGET_CHIP_HEIGHT},
		close = {x + w - WIDGET_CHIP_CLOSE_WIDTH, y, WIDGET_CHIP_CLOSE_WIDTH, WIDGET_CHIP_HEIGHT},
	}
}

// chip_update is true on the frame the mouse is pressed on the `×`.
chip_update :: proc(l: Chip_Layout, m: Mouse_State) -> (close_clicked: bool) {
	return m.pressed && rect_contains(l.close, m.pos)
}

draw_chip :: proc(font: rl.Font, l: Chip_Layout, label: string, kind: Chip_Kind, m: Mouse_State) {
	color := WIDGET_CHIP_INCLUDE_COLOR if kind == .Include else WIDGET_CHIP_EXCLUDE_COLOR
	rl.DrawRectangleRounded(to_rl(l.rect), WIDGET_PILL_ROUNDNESS, HUD_ROUND_SEGMENTS, color)
	text := l.rect
	text.w -= WIDGET_CHIP_CLOSE_WIDTH - HUD_TEXT_PADDING // draw_text_fit pads both sides
	draw_text_fit(font, chip_text(label, kind), text, HUD_TEXT_COLOR)
	cross := HUD_TEXT_COLOR if rect_contains(l.close, m.pos) else HUD_TEXT_DISABLED_COLOR
	c := rl.Vector2{l.close.x + l.close.w / 2, l.close.y + l.close.h / 2}
	d: f32 = WIDGET_CHIP_CROSS_HALF
	rl.DrawLineEx(c - {d, d}, c + {d, d}, WIDGET_CHIP_CROSS_THICK, cross)
	rl.DrawLineEx(c + {-d, d}, c + {d, -d}, WIDGET_CHIP_CROSS_THICK, cross)
}

// List_State: a virtual list of fixed-height rows. `scroll` is in pixels from the top; `selected`/`hovered` are row
// indices (`hovered` = -1 when the mouse is not over a row; start from `LIST_STATE_INIT` or run `list_update` before
// the first `draw_list`). The click fields implement the double click.
List_State :: struct {
	scroll:      f32,
	selected:    int,
	hovered:     int,
	click_armed: bool,
	click_row:   int,
	click_time:  f64,
}

LIST_STATE_INIT :: List_State {
	hovered = -1,
}

list_max_scroll :: proc(rows: int, row_h: f32, view: Rect) -> f32 {
	return max(f32(rows) * row_h - view.h, 0)
}

// list_visible_range is the half-open row range [first, end) that intersects `view`: only those are drawn.
list_visible_range :: proc(s: List_State, rows: int, row_h: f32, view: Rect) -> (first, end: int) {
	if rows <= 0 || row_h <= 0 || view.h <= 0 {
		return 0, 0
	}
	scroll := clamp(s.scroll, 0, list_max_scroll(rows, row_h, view))
	first = min(int(scroll / row_h), rows)
	end = min(int(math.ceil((scroll + view.h) / row_h)), rows)
	return
}

// list_row_at is the row under `p`, or -1.
list_row_at :: proc(s: List_State, rows: int, row_h: f32, view: Rect, p: [2]f32) -> int {
	if row_h <= 0 || !rect_contains(view, p) {
		return -1
	}
	scroll := clamp(s.scroll, 0, list_max_scroll(rows, row_h, view))
	row := int((p.y - view.y + scroll) / row_h)
	return row if row < rows else -1
}

// list_update: the wheel (over the list) scrolls `WIDGET_LIST_WHEEL_ROWS` rows per notch; a press on a row selects it
// (`clicked`) and a second press on the same row within `HUD_DOUBLE_CLICK_SECONDS` is a double click. -1 = none.
list_update :: proc(
	s: ^List_State,
	rows: int,
	row_h: f32,
	view: Rect,
	m: Mouse_State,
	wheel: f32,
	now: f64,
) -> (
	clicked, double_clicked: int,
) {
	clicked, double_clicked = -1, -1
	if wheel != 0 && rect_contains(view, m.pos) {
		s.scroll -= wheel * WIDGET_LIST_WHEEL_ROWS * row_h
	}
	s.scroll = clamp(s.scroll, 0, list_max_scroll(rows, row_h, view))
	s.hovered = list_row_at(s^, rows, row_h, view, m.pos)
	if m.pressed && s.hovered >= 0 {
		row := s.hovered
		s.selected, clicked = row, row
		if s.click_armed && row == s.click_row && now - s.click_time <= HUD_DOUBLE_CLICK_SECONDS {
			double_clicked = row
			s.click_armed = false
		} else {
			s.click_armed, s.click_row, s.click_time = true, row, now
		}
	}
	return
}

// list_scroll_to scrolls the least needed to show row `index` whole (↑/↓ keep the selection visible).
list_scroll_to :: proc(s: ^List_State, index, rows: int, row_h: f32, view: Rect) {
	top := f32(index) * row_h
	if top < s.scroll {
		s.scroll = top
	} else if top + row_h > s.scroll + view.h {
		s.scroll = top + row_h - view.h
	}
	s.scroll = clamp(s.scroll, 0, list_max_scroll(rows, row_h, view))
}

// draw_list draws the background, then only the visible rows (selected/hovered highlighted), each through `row`.
// Rows sit at the clamped scroll, as in `list_visible_range`, even if `rows` shrank since `list_update`. Clips with
// raylib's scissor, which does not nest: it ends any scissor the caller had set.
draw_list :: proc(
	s: List_State,
	rows: int,
	row_h: f32,
	view: Rect,
	row: proc(i: int, r: Rect, data: rawptr),
	data: rawptr,
) {
	rl.DrawRectangleRec(to_rl(view), HUD_PANEL_COLOR)
	begin_scissor(view)
	defer end_scissor()
	first, end := list_visible_range(s, rows, row_h, view)
	scroll := clamp(s.scroll, 0, list_max_scroll(rows, row_h, view))
	for i in first ..< end {
		r := Rect{view.x, view.y + f32(i) * row_h - scroll, view.w, row_h}
		if i == s.selected {
			rl.DrawRectangleRec(to_rl(r), HUD_ROW_SELECTED_COLOR)
		} else if i == s.hovered {
			rl.DrawRectangleRec(to_rl(r), HUD_ROW_HOVER_COLOR)
		}
		row(i, r, data)
	}
}

// tabs_layout splits `r` into `n` tabs of equal width that cover it edge to edge (temp allocator).
tabs_layout :: proc(r: Rect, n: int, allocator := context.temp_allocator) -> []Rect {
	out := make([]Rect, max(n, 0), allocator)
	for &t, i in out {
		x0 := r.x + r.w * f32(i) / f32(n)
		x1 := r.x + r.w * f32(i + 1) / f32(n)
		t = {x0, r.y, x1 - x0, r.h}
	}
	return out
}

// tabs_update is the tab pressed this frame, or -1.
tabs_update :: proc(tabs: []Rect, m: Mouse_State) -> (clicked: int) {
	if m.pressed {
		for t, i in tabs {
			if rect_contains(t, m.pos) {
				return i
			}
		}
	}
	return -1
}

draw_tabs :: proc(font: rl.Font, tabs: []Rect, labels: []string, active: int, m: Mouse_State) {
	for t, i in tabs {
		color := HUD_BUTTON_COLOR
		if i == active {
			color = WIDGET_TAB_ACTIVE_COLOR
		} else if rect_contains(t, m.pos) {
			color = HUD_BUTTON_HOVER_COLOR
		}
		rl.DrawRectangleRec(to_rl(t), color)
		if i < len(labels) {
			draw_text_fit(font, labels[i], t, HUD_TEXT_COLOR)
		}
	}
}

// draw_panel_frame: the panel background and its border (the layout inside is the panel's, #281).
draw_panel_frame :: proc(r: Rect) {
	rl.DrawRectangleRec(to_rl(r), HUD_PANEL_COLOR)
	rl.DrawRectangleLinesEx(to_rl(r), WIDGET_PANEL_BORDER, WIDGET_PANEL_BORDER_COLOR)
}
