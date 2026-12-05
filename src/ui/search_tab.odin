package ui

import "app:core"
import "core:fmt"
import "core:mem"
import "core:strings"
import rl "vendor:raylib"

// The panel's Search tab (#284, plan docs/plans/284-ui-search-tab.md, spec phase 5 "Search tab", ADR 0009 d3/d8/d10):
// the field, the include then exclude chips, the refinement dropdown and one virtual list of results with two headed
// sections. State, layout and update are pure (tested without a window); `search_draw` alone uses raylib. Results
// and refinements are recomputed only when the query changes (`version`), in the state's own allocator.

SEARCH_GAP :: 6
SEARCH_FIELD_HEIGHT :: HUD_BUTTON_HEIGHT
SEARCH_REFINE_WIDTH :: 120
SEARCH_DROPDOWN_MAX_ROWS :: 8
SEARCH_REFINE_COUNT_WIDTH :: 64 // each of the `+n/+m` and `-n/-m` hit areas of a dropdown row
SEARCH_ROW_TEXT_MIN_WIDTH :: 120 // a result row's text keeps this much; its tag chips get the rest
SEARCH_TAG_FONT_SIZE :: 12
SEARCH_TAG_CHIP_HEIGHT :: 16
SEARCH_TAG_CHIP_PAD :: 4
SEARCH_TAG_CHIP_COLOR :: rl.Color{52, 58, 74, 245}
SEARCH_TOOLTIP_OFFSET :: 16
SEARCH_PLACEHOLDER :: "Search (Ctrl+F)"
SEARCH_NO_RESULTS :: "No results"

Search_State :: struct {
	field:                 Text_Field,
	include, exclude:      [dynamic]core.Tag_Id,
	nodes, steps:          []int, // `core.search` results for the current query
	refs:                  []core.Refinement,
	version, seen_version: int, // bumped by every edit and chip change; results are for `seen_version`
	selected:              int, // result index (nodes, then steps), -1 = none
	list:                  List_State,
	refine_open:           bool,
	refine_list:           List_State,
	refine_button:         Button_State,
	allocator:             mem.Allocator,
}

search_state_init :: proc(s: ^Search_State, allocator := context.allocator) {
	s^ = {
		field = {buf = make([dynamic]u8, allocator)},
		include = make([dynamic]core.Tag_Id, allocator),
		exclude = make([dynamic]core.Tag_Id, allocator),
		seen_version = -1,
		selected = -1,
		list = LIST_STATE_INIT,
		refine_list = LIST_STATE_INIT,
		allocator = allocator,
	}
}

search_state_destroy :: proc(s: ^Search_State) {
	text_field_destroy(&s.field)
	delete(s.include)
	delete(s.exclude)
	delete(s.nodes, s.allocator)
	delete(s.steps, s.allocator)
	delete(s.refs, s.allocator)
	s^ = {}
}

// search_add_chip adds `tag` as an include or exclude chip. Already there: nothing. There as the other kind: replaced
// (spec "A tag both included and excluded").
search_add_chip :: proc(s: ^Search_State, tag: core.Tag_Id, kind: Chip_Kind) {
	same, other := &s.include, &s.exclude
	if kind == .Exclude {
		same, other = other, same
	}
	for t in same {
		if t == tag {
			return
		}
	}
	for t, i in other {
		if t == tag {
			ordered_remove(other, i)
			break
		}
	}
	append(same, tag)
	s.version += 1
}

// search_remove_chip removes chip `index` of the `kind` list (out of range: nothing).
search_remove_chip :: proc(s: ^Search_State, index: int, kind: Chip_Kind) {
	list := &s.include if kind == .Include else &s.exclude
	if index >= 0 && index < len(list) {
		ordered_remove(list, index)
		s.version += 1
	}
}

// search_refresh runs `core.search` and `core.refinements` when the query changed since the last run; then the
// selection is cleared and the lists scroll to the top. On error the previous results stay.
search_refresh :: proc(s: ^Search_State, idx: ^core.Search_Index) -> core.Error {
	if s.version == s.seen_version {
		return nil
	}
	q := core.Search_Query{text_field_text(&s.field), s.include[:], s.exclude[:]}
	nodes, steps := core.search(idx, q, s.allocator) or_return
	refs, err := core.refinements(idx, q, nodes, steps, s.allocator)
	if err != nil {
		delete(nodes, s.allocator)
		delete(steps, s.allocator)
		return err
	}
	delete(s.nodes, s.allocator)
	delete(s.steps, s.allocator)
	delete(s.refs, s.allocator)
	s.nodes, s.steps, s.refs = nodes, steps, refs
	s.seen_version = s.version
	s.selected = -1
	if len(s.refs) == 0 {
		s.refine_open = false // nothing to pick: a dropdown left open would be invisible and eat the next Esc
	}
	s.list.scroll, s.refine_list.scroll = 0, 0
	return nil
}

search_result_count :: proc(s: ^Search_State) -> int {
	return len(s.nodes) + len(s.steps)
}

// search_move moves the selection by `delta` results (↑ < 0 < ↓), wrapping; from none, ↓ goes to the first result
// and ↑ to the last.
search_move :: proc(s: ^Search_State, delta: int) {
	n := search_result_count(s)
	if n == 0 {
		return
	}
	dir := 1 if delta > 0 else -1
	for _ in 0 ..< abs(delta) {
		if s.selected < 0 {
			s.selected = 0 if dir > 0 else n - 1
		} else {
			s.selected = (s.selected + dir + n) % n
		}
	}
}

// search_target: a node result is the node; an edge result is the edge in its own direction (`t<N>`).
search_target :: proc(s: ^Search_State, i: int) -> core.Named_Entity {
	if i < len(s.nodes) {
		return core.Entity_Node{s.nodes[i]}
	}
	return core.Step{seq = s.steps[i - len(s.nodes)], reverse = false}
}

// search_enter_target is where Enter goes: the selection, or the first result when none is selected.
search_enter_target :: proc(s: ^Search_State) -> Maybe(core.Named_Entity) {
	if search_result_count(s) == 0 {
		return nil
	}
	return search_target(s, max(s.selected, 0))
}

Search_Row_Kind :: enum {
	Heading_Nodes,
	Heading_Steps,
	Node,
	Step,
}

// The result list: "Positions (n)", the node rows, "Transitions (m)", the step rows; no rows at all when both are
// empty ("No results").
search_row_count :: proc(s: ^Search_State) -> int {
	n := search_result_count(s)
	return n + 2 if n > 0 else 0
}

// search_row_kind: what row `row` (0 ≤ row < `search_row_count`) is and, for a result, its result index (-1 for a
// heading).
search_row_kind :: proc(s: ^Search_State, row: int) -> (kind: Search_Row_Kind, result: int) {
	n := len(s.nodes)
	switch {
	case row == 0:
		return .Heading_Nodes, -1
	case row <= n:
		return .Node, row - 1
	case row == n + 1:
		return .Heading_Steps, -1
	}
	return .Step, row - 2
}

// search_result_row: the row of result `result` (0 ≤ result < `search_result_count`).
search_result_row :: proc(s: ^Search_State, result: int) -> int {
	return result + 1 if result < len(s.nodes) else result + 2
}

// search_preview is what the scene shows instead of the live state: the hovered result row, else the selection
// while the field is focused, else nothing.
search_preview :: proc(
	s: ^Search_State,
	hovered_row: int,
	focused: bool,
) -> Maybe(core.Named_Entity) {
	if hovered_row >= 0 && hovered_row < search_row_count(s) {
		if kind, r := search_row_kind(s, hovered_row); kind == .Node || kind == .Step {
			return search_target(s, r)
		}
	}
	if focused && s.selected >= 0 && s.selected < search_result_count(s) {
		return search_target(s, s.selected)
	}
	return nil
}

Search_Chip :: struct {
	layout: Chip_Layout,
	kind:   Chip_Kind,
	index:  int, // in `include` or `exclude`
}

// Search_Layout: top to bottom the field, the chips (flowing in lines), the refine button and the results; the open
// dropdown sits under the button, over the results.
Search_Layout :: struct {
	field, refine, dropdown, results: Rect,
	chips:                            []Search_Chip, // temp allocator
}

// search_layout places the tab's parts in `body` (`width` measures text, for the chips). Pure; no negative sizes.
search_layout :: proc(
	body: Rect,
	s: ^Search_State,
	idx: ^core.Search_Index,
	width: proc(s: string, data: rawptr) -> f32,
	data: rawptr,
) -> (
	l: Search_Layout,
) {
	bottom := body.y + body.h
	y := body.y
	take :: proc(body: Rect, bottom: f32, y: ^f32, h: f32) -> Rect {
		top := min(y^, bottom)
		r := Rect{body.x, top, body.w, clamp(h, 0, bottom - top)}
		y^ = min(top + r.h + SEARCH_GAP, bottom)
		return r
	}
	l.field = take(body, bottom, &y, SEARCH_FIELD_HEIGHT)
	chips := make([dynamic]Search_Chip, context.temp_allocator)
	x, line_y := body.x, y
	chip_loop: for kind in Chip_Kind {
		tags := s.include[:] if kind == .Include else s.exclude[:]
		for t, i in tags {
			c := chip_layout(idx.tags[t], kind, x, line_y, width, data)
			if x > body.x && x + c.rect.w > body.x + body.w {
				x, line_y = body.x, line_y + WIDGET_CHIP_HEIGHT + SEARCH_GAP
				c = chip_layout(idx.tags[t], kind, x, line_y, width, data)
			}
			if line_y + WIDGET_CHIP_HEIGHT > bottom {
				// Past the body: neither drawn nor clickable (it would sit over the HUD). Known limitation: such a
				// chip still filters but can't be seen or removed until the panel is taller (very short windows only).
				break chip_loop
			}
			if c.rect.w > body.w {
				c.rect.w = max(body.w, 0)
				c.close.x = c.rect.x + c.rect.w - c.close.w
			}
			append(&chips, Search_Chip{c, kind, i})
			x += c.rect.w + SEARCH_GAP
		}
	}
	l.chips = chips[:]
	if len(chips) > 0 {
		y = min(line_y + WIDGET_CHIP_HEIGHT + SEARCH_GAP, bottom)
	}
	l.refine = take(body, bottom, &y, PANEL_ROW_HEIGHT)
	l.refine.w = min(f32(SEARCH_REFINE_WIDTH), body.w)
	l.results = {body.x, y, body.w, bottom - y}
	if s.refine_open {
		rows := min(len(s.refs), SEARCH_DROPDOWN_MAX_ROWS)
		top := l.refine.y + l.refine.h
		l.dropdown = {body.x, top, body.w, clamp(f32(rows) * PANEL_ROW_HEIGHT, 0, bottom - top)}
	}
	return
}

// search_refine_parts splits a dropdown row: the tag name, then the `+` and `-` hit areas at the right.
search_refine_parts :: proc(r: Rect) -> (name, plus, minus: Rect) {
	cw := min(f32(SEARCH_REFINE_COUNT_WIDTH), r.w / 3)
	minus = {r.x + r.w - cw, r.y, cw, r.h}
	plus = {minus.x - cw, r.y, cw, r.h}
	name = {r.x, r.y, max(plus.x - r.x, 0), r.h}
	return
}

// Search_Keys: the field's keys of this frame, from `route` (only while the field is focused).
Search_Keys :: struct {
	text:     Text_Input,
	up, down: int,
	enter:    bool,
	esc:      bool,
}

// Search_Event: what the shell does after `search_update`. `goto` → `viewer_goto` and the Position tab; `preview` →
// `viewer_set_preview` (every frame the tab is shown); `focus_field` overrides the field's focus when set.
Search_Event :: struct {
	goto:        Maybe(core.Named_Entity),
	preview:     Maybe(core.Named_Entity),
	focus_field: Maybe(bool),
}

// search_update applies one frame to the tab: the typed text, Esc (closes an open dropdown and keeps the field),
// the mouse (field, chip `×`, refine button and dropdown, result rows: a click goes there), ↑/↓ and Enter. Clicks on
// chips, the dropdown and the list keep the focus (ADR 0009 amendment #287). `focused` is the focus after this
// frame's `route` (`routed.focus.field_focused`), so the runes typed after a `/` in the same frame are kept; on an
// Esc frame it is already false. Pure.
search_update :: proc(
	s: ^Search_State,
	idx: ^core.Search_Index,
	body: Rect,
	focused: bool,
	keys: Search_Keys,
	m: Mouse_State,
	wheel: f32,
	now: f64,
	width: proc(s: string, data: rawptr) -> f32,
	data: rawptr,
) -> (
	ev: Search_Event,
	err: core.Error,
) {
	if focused && text_field_apply(&s.field, keys.text) {
		s.version += 1
	}
	if keys.esc && s.refine_open {
		s.refine_open = false
		ev.focus_field = true // this Esc closed the dropdown, not the field
	}
	search_refresh(s, idx) or_return
	l := search_layout(body, s, idx, width, data)

	if m.pressed && rect_contains(l.field, m.pos) {
		ev.focus_field = true
	}
	#reverse for c in l.chips {
		if chip_update(c.layout, m) {
			search_remove_chip(s, c.index, c.kind)
		}
	}
	if button_update(&s.refine_button, l.refine, m) {
		s.refine_open = !s.refine_open && len(s.refs) > 0
	}
	// Nothing under the open dropdown sees the mouse, also on the frame a pick closes it.
	over_dropdown := s.refine_open && rect_contains(l.dropdown, m.pos)
	list_mouse, list_wheel := m, wheel
	if over_dropdown {
		list_mouse, list_wheel = {
				pos = {min(f32), min(f32)},
			}, 0
	}
	if s.refine_open {
		clicked, _ := list_update(
			&s.refine_list,
			len(s.refs),
			PANEL_ROW_HEIGHT,
			l.dropdown,
			m,
			wheel,
			now,
		)
		s.refine_list.selected = -1 // a pick closes the dropdown; no row stays highlighted
		if clicked >= 0 && clicked < len(s.refs) {
			// Only x matters: a 1-px row at the mouse reuses the parts' columns.
			row := Rect{l.dropdown.x, m.pos.y, l.dropdown.w, 1}
			_, plus, minus := search_refine_parts(row)
			kind: Maybe(Chip_Kind)
			if rect_contains(plus, m.pos) {
				kind = .Include
			} else if rect_contains(minus, m.pos) {
				kind = .Exclude
			}
			if k, ok := kind.?; ok {
				search_add_chip(s, s.refs[clicked].tag, k)
				s.refine_open = false
			}
		}
	}
	rows := search_row_count(s)
	clicked, _ := list_update(
		&s.list,
		rows,
		PANEL_ROW_HEIGHT,
		l.results,
		list_mouse,
		list_wheel,
		now,
	)
	if s.list.hovered >= 0 {
		if kind, _ := search_row_kind(s, s.list.hovered);
		   kind == .Heading_Nodes || kind == .Heading_Steps {
			s.list.hovered = -1
		}
	}
	if clicked >= 0 {
		if kind, r := search_row_kind(s, clicked); kind == .Node || kind == .Step {
			ev.goto = search_target(s, r)
		}
	}

	if focused {
		search_move(s, keys.down - keys.up)
		if keys.up != keys.down && s.selected >= 0 {
			list_scroll_to(
				&s.list,
				search_result_row(s, s.selected),
				rows,
				PANEL_ROW_HEIGHT,
				l.results,
			)
		}
		if keys.enter && ev.goto == nil {
			ev.goto = search_enter_target(s)
		}
	}
	// Chip changes are searched now, so the shell and `search_draw` see results of this frame's query.
	search_refresh(s, idx) or_return
	s.list.selected = search_result_row(s, s.selected) if s.selected >= 0 else -1
	if ev.goto != nil {
		ev.focus_field = false
		return
	}
	still_focused := ev.focus_field.? or_else focused
	ev.preview = search_preview(s, s.list.hovered, still_focused)
	return
}

// search_row_text is a result row as `p<N> desc` / `t<N> desc` (first line, `\n` as a space), temp allocator.
@(private = "file")
search_row_text :: proc(s: ^Search_State, g: ^core.Graph, result: int) -> string {
	switch t in search_target(s, result) {
	case core.Entity_Node:
		return fmt.tprintf("p%d %s", t.node, panel_node_label(g, t.node))
	case core.Step:
		c, _ := core.caption(g, t.seq, context.temp_allocator)
		return fmt.tprintf("t%d %s", t.seq, c)
	}
	return ""
}

// search_row_tags: the own tags of a result (a transition's, not its ends').
@(private = "file")
search_row_tags :: proc(s: ^Search_State, idx: ^core.Search_Index, result: int) -> []core.Tag_Id {
	if result < len(s.nodes) {
		return idx.nodes[s.nodes[result]].tags
	}
	return idx.edges[s.steps[result - len(s.nodes)]].tags
}

// search_tag_chips_fit is how many of `tags` (in order) fit as small chips at the right of a `row_w` row, leaving
// `SEARCH_ROW_TEXT_MIN_WIDTH` to the text; `total` is their width with gaps.
search_tag_chips_fit :: proc(
	idx: ^core.Search_Index,
	tags: []core.Tag_Id,
	row_w: f32,
	width: proc(s: string, data: rawptr) -> f32,
	data: rawptr,
) -> (
	count: int,
	total: f32,
) {
	room := row_w - SEARCH_ROW_TEXT_MIN_WIDTH
	for t in tags {
		w := search_tag_chip_width(idx.tags[t], width, data) + SEARCH_GAP
		if total + w > room {
			break
		}
		total += w
		count += 1
	}
	return
}

@(private = "file")
search_tag_chip_width :: proc(
	tag: string,
	width: proc(s: string, data: rawptr) -> f32,
	data: rawptr,
) -> f32 {
	return width(tag, data) * SEARCH_TAG_FONT_SIZE / FONT_SIZE + 2 * SEARCH_TAG_CHIP_PAD
}

@(private = "file")
Search_Draw_Ctx :: struct {
	font: rl.Font,
	s:    ^Search_State,
	idx:  ^core.Search_Index,
	g:    ^core.Graph,
	tip:  string, // the full text of the hovered row when it was ellipsised
	m:    Mouse_State,
}

@(private = "file")
draw_result_row :: proc(i: int, r: Rect, data: rawptr) {
	ctx := (^Search_Draw_Ctx)(data)
	s := ctx.s
	kind, result := search_row_kind(s, i)
	switch kind {
	case .Heading_Nodes:
		draw_text_fit(
			ctx.font,
			fmt.tprintf("Positions (%d)", len(s.nodes)),
			r,
			HUD_TEXT_DISABLED_COLOR,
		)
		return
	case .Heading_Steps:
		draw_text_fit(
			ctx.font,
			fmt.tprintf("Transitions (%d)", len(s.steps)),
			r,
			HUD_TEXT_DISABLED_COLOR,
		)
		return
	case .Node, .Step:
	}
	f := ctx.font
	tags := search_row_tags(s, ctx.idx, result)
	n, total := search_tag_chips_fit(ctx.idx, tags, r.w, measure_text, &f)
	text := search_row_text(s, ctx.g, result)
	text_r := Rect{r.x, r.y, r.w - total, r.h}
	draw_text_fit(ctx.font, text, text_r, HUD_TEXT_COLOR)
	if i == s.list.hovered && measure_text(text, &f) > text_r.w - 2 * HUD_TEXT_PADDING {
		ctx.tip = text
	}
	x := r.x + r.w - total
	for t in tags[:n] {
		w := search_tag_chip_width(ctx.idx.tags[t], measure_text, &f)
		chip := Rect{x, r.y + (r.h - SEARCH_TAG_CHIP_HEIGHT) / 2, w, SEARCH_TAG_CHIP_HEIGHT}
		rl.DrawRectangleRounded(
			to_rl(chip),
			WIDGET_PILL_ROUNDNESS,
			HUD_ROUND_SEGMENTS,
			SEARCH_TAG_CHIP_COLOR,
		)
		cs := strings.clone_to_cstring(ctx.idx.tags[t], context.temp_allocator)
		pos := rl.Vector2{x + SEARCH_TAG_CHIP_PAD, chip.y + (chip.h - SEARCH_TAG_FONT_SIZE) / 2}
		rl.DrawTextEx(
			ctx.font,
			cs,
			pos,
			SEARCH_TAG_FONT_SIZE,
			HUD_TEXT_SPACING,
			HUD_TEXT_DISABLED_COLOR,
		)
		x += w + SEARCH_GAP
	}
}

@(private = "file")
draw_refine_row :: proc(i: int, r: Rect, data: rawptr) {
	ctx := (^Search_Draw_Ctx)(data)
	ref := ctx.s.refs[i]
	name, plus, minus := search_refine_parts(r)
	for part in ([]Rect{plus, minus}) {
		if rect_contains(part, ctx.m.pos) {
			rl.DrawRectangleRec(to_rl(part), HUD_BUTTON_HOVER_COLOR)
		}
	}
	draw_text_fit(ctx.font, ctx.idx.tags[ref.tag], name, HUD_TEXT_COLOR)
	draw_text_fit(
		ctx.font,
		fmt.tprintf("+%d/+%d", ref.keep_nodes, ref.keep_steps),
		plus,
		HUD_TEXT_COLOR,
	)
	draw_text_fit(
		ctx.font,
		fmt.tprintf("-%d/-%d", ref.drop_nodes, ref.drop_steps),
		minus,
		HUD_TEXT_COLOR,
	)
}

// search_draw draws the tab in `body` after `search_update` for the same frame: the field, chips, refine button,
// results (only the visible rows are built) or "No results", the open dropdown over them, and the full text of an
// ellipsised hovered row as a tooltip in the HUD's tip style.
search_draw :: proc(
	font: rl.Font,
	s: ^Search_State,
	idx: ^core.Search_Index,
	g: ^core.Graph,
	body: Rect,
	focused: bool,
	m: Mouse_State,
) {
	f := font
	l := search_layout(body, s, idx, measure_text, &f)
	draw_text_field(font, l.field, &s.field, focused, SEARCH_PLACEHOLDER)
	for c in l.chips {
		tags := s.include[:] if c.kind == .Include else s.exclude[:]
		draw_chip(font, c.layout, idx.tags[tags[c.index]], c.kind, m)
	}
	draw_button(
		font,
		l.refine,
		fmt.tprintf("Refine (%d)", len(s.refs)),
		m,
		s.refine_open,
		len(s.refs) > 0,
	)
	ctx := Search_Draw_Ctx {
		font = font,
		s    = s,
		idx  = idx,
		g    = g,
		m    = m,
	}
	if rows := search_row_count(s); rows > 0 {
		draw_list(s.list, rows, PANEL_ROW_HEIGHT, l.results, draw_result_row, &ctx)
	} else {
		r := l.results
		r.h = min(r.h, PANEL_ROW_HEIGHT)
		draw_text_fit(font, SEARCH_NO_RESULTS, r, HUD_TEXT_DISABLED_COLOR)
	}
	if s.refine_open {
		draw_list(s.refine_list, len(s.refs), PANEL_ROW_HEIGHT, l.dropdown, draw_refine_row, &ctx)
		if rect_contains(l.dropdown, m.pos) {
			ctx.tip = "" // the hovered result is under the dropdown
		}
	}
	if ctx.tip != "" {
		sw := f32(rl.GetScreenWidth())
		w := min(measure_text(ctx.tip, &f) + 2 * HUD_TEXT_PADDING, sw)
		tip := Rect {
			clamp(m.pos.x, 0, max(sw - w, 0)),
			m.pos.y + SEARCH_TOOLTIP_OFFSET,
			w,
			HUD_TIP_HEIGHT,
		}
		rl.DrawRectangleRec(to_rl(tip), HUD_PANEL_COLOR)
		draw_text_fit(font, ctx.tip, tip, HUD_TEXT_COLOR)
	}
}
