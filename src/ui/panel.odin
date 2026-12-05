package ui

import "app:core"
import "core:fmt"
import "core:strings"
import rl "vendor:raylib"

// The side panel (plan #281, docs/specs/phase-5-ux.md, ADR 0009): a column on the left with tabs. Search (#284,
// `search_tab.odin`), Position (the node's description, tags and its two transition lists) and History (#283: the
// visited nodes, newest first, with back/forward buttons). Layout, content and update are pure (tested
// without a window); only `panel_draw` uses raylib. Everything is in screen units. Arrows in the rows are ASCII (`<-`,
// `->`): the font atlas holds no U+2190.

PANEL_WIDTH :: 340
// Below this much room beside the panel the panel overlays the scene instead of shrinking it.
SCENE_MIN_WIDTH :: 480
PANEL_TAB_HEIGHT :: 30
PANEL_PAD :: 8
PANEL_LINE_HEIGHT :: 20
PANEL_HEADING_HEIGHT :: 24
PANEL_ROW_HEIGHT :: HUD_ROW_HEIGHT
PANEL_DESC_MAX_SHARE :: 3 // the description gets at most 1/3 of the body
PANEL_ANONYMOUS_LABEL :: "(anonymous) p"
PANEL_FROM_HEADING :: "You come from"
PANEL_TO_HEADING :: "You can go to"
// Opaque under the translucent frame: the reference renderer clears the whole window to white, which would wash the panel out.
PANEL_BACKDROP_COLOR :: rl.Color{24, 28, 38, 255}
PANEL_TAGS_PREFIX :: "Tags: "
// The DB's tags line marker (core keeps its own copy private); those lines are shown as tags, not as description.
DESC_TAGS_PREFIX :: "tags:"
// ASCII arrows: the font atlas holds no U+2190/U+2192.
PANEL_HISTORY_BACK_LABEL :: "<- Back"
PANEL_HISTORY_FORWARD_LABEL :: "Forward ->"

// Tab order as in the spec (Search · Position · History); the panel starts on Position (`panel_init`).
Panel_Tab :: enum {
	Search,
	Position,
	History,
}

@(rodata)
PANEL_TAB_LABELS := [Panel_Tab]string {
	.Search   = "Search",
	.Position = "Position",
	.History  = "History",
}

Panel :: struct {
	open:             bool,
	tab:              Panel_Tab,
	from_list:        List_State, // "You come from" (the node's `incoming`)
	to_list:          List_State, // "You can go to" (the node's `outgoing`)
	captures:         bool, // a press that started on the panel owns the mouse until release
	seen_node:        int, // what the lists were last scrolled for
	seen_selected:    int,
	history_list:     List_State, // row 0 = the newest entry
	seen_cursor:      int, // the history entry and length the list was last scrolled for (a push keeps row 0)
	seen_len:         int,
	history_back:     Button_State,
	history_next:     Button_State,
	// Until this time the Position lists ignore presses: the second click of a double click on a search result would
	// otherwise land on the Position row now under the mouse and select it.
	goto_guard_until: f64,
}

// panel_init: open, on the Position tab (spec "Start-up").
panel_init :: proc(p: ^Panel) {
	p^ = {
		open          = true,
		tab           = .Position,
		from_list     = LIST_STATE_INIT,
		to_list       = LIST_STATE_INIT,
		seen_node     = -1,
		seen_selected = -1,
		history_list  = LIST_STATE_INIT,
		seen_cursor   = -1,
	}
}

Panel_Layout :: struct {
	panel, tabs, body, scene: Rect,
	overlay:                  bool, // the panel covers part of the scene (`scene` is the whole window)
}

// panel_layout places the panel for a `screen_w`×`screen_h` window. Closed: the scene is the whole window and the
// panel rects are empty. Pure; no rect has a negative size.
panel_layout :: proc(screen_w, screen_h: f32, open: bool) -> (l: Panel_Layout) {
	sw, sh := max(screen_w, 0), max(screen_h, 0)
	l.scene = {0, 0, sw, sh}
	if !open {
		return
	}
	pw := min(f32(PANEL_WIDTH), sw)
	l.overlay = sw - pw < SCENE_MIN_WIDTH
	// Overlaying the scene, the panel stops above the HUD's bar and tip line so Play, the slider and the keys stay usable
	// (#296). Beside the scene the HUD sits in the scene's own rect, so the panel keeps the full height.
	ph := sh
	if l.overlay {
		ph = max(sh - HUD_BAR_HEIGHT - HUD_TIP_HEIGHT, 0)
	}
	l.panel = {0, 0, pw, ph}
	th := min(f32(PANEL_TAB_HEIGHT), ph)
	l.tabs = {0, 0, pw, th}
	l.body = {
		PANEL_PAD,
		th + PANEL_PAD,
		max(pw - 2 * PANEL_PAD, 0),
		max(ph - th - 2 * PANEL_PAD, 0),
	}
	if !l.overlay {
		l.scene = {pw, 0, sw - pw, sh}
	}
	return
}

// Position_Content is what the Position tab shows for the viewer's node, in the temp allocator. Row `i` of the
// "from" list is the option `from_rows[i]` of `v.options` (same for "to"), so selection is shared with Tab.
Position_Content :: struct {
	desc:       []string, // wrapped description lines (tags lines left out)
	tags:       string, // "" if none
	from_rows:  []int,
	to_rows:    []int,
	from_texts: []string,
	to_texts:   []string,
}

// panel_node_label names a node: its first description line, or `(anonymous) p<index>`.
panel_node_label :: proc(g: ^core.Graph, node: int) -> string {
	n := g.nodes[node]
	if len(n.description) > 0 {
		text, _ := strings.replace_all(n.description[0], `\n`, " ", context.temp_allocator)
		return text
	}
	return fmt.tprintf("%s%d", PANEL_ANONYMOUS_LABEL, node)
}

@(private = "file")
option_index :: proc(v: ^Viewer, s: core.Step) -> int {
	for o, i in v.options {
		if o == s {
			return i
		}
	}
	return -1
}

// position_content builds the Position tab's content for `body_w` (`width` measures text). Allocated in the temp
// allocator: rebuilt every frame, which is cheap (a handful of lines and rows).
position_content :: proc(
	v: ^Viewer,
	g: ^core.Graph,
	body_w: f32,
	width: proc(s: string, data: rawptr) -> f32,
	data: rawptr,
) -> (
	c: Position_Content,
) {
	n := g.nodes[v.node.node]
	text_w := body_w - 2 * HUD_TEXT_PADDING
	lines := make([dynamic]string, context.temp_allocator)
	for line in n.description {
		if strings.has_prefix(line, DESC_TAGS_PREFIX) {
			continue
		}
		// The DB writes line breaks as a literal backslash-n (see `hud_caption_text`).
		for part in strings.split(line, `\n`, context.temp_allocator) {
			append(&lines, ..wrap_text(part, text_w, width, data))
		}
	}
	c.desc = lines[:]
	if tags, err := core.tags_in_desc(n.description, context.temp_allocator);
	   err == nil && len(tags) > 0 {
		c.tags = strings.concatenate(
			{PANEL_TAGS_PREFIX, strings.join(tags, ", ", context.temp_allocator)},
			context.temp_allocator,
		)
	}

	from_rows := make([dynamic]int, context.temp_allocator)
	from_texts := make([dynamic]string, context.temp_allocator)
	for s in n.incoming {
		i := option_index(v, s)
		if i < 0 {
			continue
		}
		e := g.edges[s.seq]
		source := e.to if s.reverse else e.from
		append(&from_rows, i)
		append(
			&from_texts,
			fmt.tprintf("%s <- %s", panel_node_label(g, source.node), hud_option_text(g, s)),
		)
	}
	to_rows := make([dynamic]int, context.temp_allocator)
	to_texts := make([dynamic]string, context.temp_allocator)
	for s in n.outgoing {
		i := option_index(v, s)
		if i < 0 {
			continue
		}
		e := g.edges[s.seq]
		target := e.from if s.reverse else e.to
		append(&to_rows, i)
		append(
			&to_texts,
			fmt.tprintf("%s -> %s", hud_option_text(g, s), panel_node_label(g, target.node)),
		)
	}
	c.from_rows, c.from_texts = from_rows[:], from_texts[:]
	c.to_rows, c.to_texts = to_rows[:], to_texts[:]
	return
}

// Position_Layout: where the Position tab's parts sit inside the body, top to bottom.
Position_Layout :: struct {
	desc, tags:           Rect,
	from_head, from_view: Rect,
	to_head, to_view:     Rect,
}

// position_layout stacks the parts in `body`: the description (capped at a third of the body, so the lists keep
// room), the tags line, then the two lists sharing what is left. Pure; no negative sizes.
position_layout :: proc(body: Rect, c: Position_Content) -> (l: Position_Layout) {
	y := body.y
	take :: proc(body: Rect, y: ^f32, h: f32) -> Rect {
		bottom := body.y + body.h
		top := min(y^, bottom)
		r := Rect{body.x, top, body.w, clamp(h, 0, bottom - top)}
		y^ = top + r.h
		return r
	}
	l.desc = take(
		body,
		&y,
		min(f32(len(c.desc)) * PANEL_LINE_HEIGHT, body.h / PANEL_DESC_MAX_SHARE),
	)
	l.tags = take(body, &y, PANEL_LINE_HEIGHT if c.tags != "" else 0)
	left := max(body.y + body.h - y - 2 * PANEL_HEADING_HEIGHT, 0)
	half := left / 2
	l.from_head = take(body, &y, PANEL_HEADING_HEIGHT)
	l.from_view = take(body, &y, half)
	l.to_head = take(body, &y, PANEL_HEADING_HEIGHT)
	l.to_view = take(body, &y, half)
	return
}

// history_rows labels the history entries newest first (row r is entry `len - 1 - r`), anonymous nodes as
// `(anonymous) p<index>` (spec "Anonymous nodes"). Temp allocator.
history_rows :: proc(v: ^Viewer, g: ^core.Graph) -> []string {
	n := len(v.history.entries)
	rows := make([]string, n, context.temp_allocator)
	for &r, i in rows {
		r = panel_node_label(g, v.history.entries[n - 1 - i].node)
	}
	return rows
}

// History_Layout: the back/forward buttons side by side on top, the entries below.
History_Layout :: struct {
	back, forward, list: Rect,
}

// history_layout places the History tab's parts in `body`. Pure; no negative sizes.
history_layout :: proc(body: Rect) -> (l: History_Layout) {
	bh := min(f32(PANEL_ROW_HEIGHT), body.h)
	bw := max(body.w - PANEL_PAD, 0) / 2
	l.back = {body.x, body.y, bw, bh}
	l.forward = {body.x + body.w - bw, body.y, bw, bh}
	top := min(body.y + bh + PANEL_PAD, body.y + body.h)
	l.list = {body.x, top, body.w, body.y + body.h - top}
	return
}

@(private = "file")
row_of :: proc(rows: []int, option: int) -> int {
	for r, i in rows {
		if r == option {
			return i
		}
	}
	return -1
}

// field_shown: the search field is on screen (panel open on Search; the help overlay does not count, ADR 0009
// amendment #287). A field not shown is never focused.
field_shown :: proc(p: ^Panel) -> bool {
	return p.open && p.tab == .Search
}

// panel_focus_search is `Focus_Search` (Ctrl+F, typed `/`): open the panel on Search and focus its field.
panel_focus_search :: proc(p: ^Panel, focus: ^Focus) {
	p.open = true
	p.tab = .Search
	focus.field_focused = true
}

// panel_field_focus is the field's focus at the end of a frame (plan #284 decision 9): `focused` after `route` and
// the shell actions, overridden by the Search tab's `event`; a press outside the panel's body (the tabs, the scene,
// the HUD) leaves the field; a field not shown is never focused.
panel_field_focus :: proc(
	p: ^Panel,
	l: Panel_Layout,
	m: Mouse_State,
	focused: bool,
	event: Search_Event,
) -> bool {
	f := event.focus_field.? or_else focused
	if m.pressed && !rect_contains(l.body, m.pos) {
		f = false
	}
	return f && field_shown(p)
}

// Search_Context is what the Search tab needs from the shell for one frame; `event` is filled by `panel_update`.
Search_Context :: struct {
	state:   ^Search_State,
	idx:     ^core.Search_Index,
	focused: bool, // after `route` and the shell actions
	keys:    Search_Keys,
	width:   proc(s: string, data: rawptr) -> f32,
	data:    rawptr,
	event:   Search_Event,
}

// panel_over is true when `pos` is over the open panel.
panel_over :: proc(l: Panel_Layout, p: ^Panel, pos: [2]f32) -> bool {
	return p.open && rect_contains(l.panel, pos)
}

// panel_captures_mouse: the camera must ignore the mouse (drag and wheel) this frame, and so must the HUD under an
// overlaid panel.
panel_captures_mouse :: proc(l: Panel_Layout, p: ^Panel, pos: [2]f32) -> bool {
	return p.open && (p.captures || panel_over(l, p, pos))
}

// panel_update applies this frame's mouse to the panel and, through `viewer_apply`, to the viewer (the same calls as
// the keys): tabs, wheel scrolling of the hovered list, click selects, double click plays. The highlighted row is
// the viewer's selected option in whichever list holds it; when the node or the selection changed (Tab, a click in
// the other list) that list scrolls to it. `c` is this frame's `position_content`. On the History tab the cursor's
// row is highlighted (and scrolled to when it moves); a click on an entry or a button jumps
// (`viewer_history_jump`, `History_Back`/`History_Forward`). On the Search tab `search_update` runs with `search`
// (nil: the tab does nothing) and leaves its event in `search.event`; a `goto` switches to Position.
panel_update :: proc(
	p: ^Panel,
	v: ^Viewer,
	g: ^core.Graph,
	l: Panel_Layout,
	c: Position_Content,
	m: Mouse_State,
	wheel: f32,
	now: f64,
	search: ^Search_Context = nil,
) -> core.Error {
	if search != nil {
		search.event = {}
	}
	if !p.open {
		p.captures = false
		return nil
	}
	if m.pressed {
		p.captures = rect_contains(l.panel, m.pos)
	}
	defer if m.released {
		p.captures = false
	}
	tabs := tabs_layout(l.tabs, len(Panel_Tab))
	if i := tabs_update(tabs, m); i >= 0 {
		p.tab = Panel_Tab(i)
	}
	switch p.tab {
	case .Search:
		if search != nil {
			search.event = search_update(
				search.state,
				search.idx,
				l.body,
				search.focused,
				search.keys,
				m,
				wheel,
				now,
				search.width,
				search.data,
			) or_return
			if search.event.goto != nil {
				p.tab = .Position
				p.goto_guard_until = now + HUD_DOUBLE_CLICK_SECONDS
			}
		}
	case .Position:
		m := m
		if now < p.goto_guard_until {
			m.pressed = false
		}
		pl := position_layout(l.body, c)
		if v.node.node != p.seen_node {
			p.from_list.scroll, p.to_list.scroll = 0, 0
		}
		p.from_list.selected = row_of(c.from_rows, v.selected)
		p.to_list.selected = row_of(c.to_rows, v.selected)
		if v.node.node != p.seen_node || v.selected != p.seen_selected {
			if p.from_list.selected >= 0 {
				list_scroll_to(
					&p.from_list,
					p.from_list.selected,
					len(c.from_rows),
					PANEL_ROW_HEIGHT,
					pl.from_view,
				)
			}
			if p.to_list.selected >= 0 {
				list_scroll_to(
					&p.to_list,
					p.to_list.selected,
					len(c.to_rows),
					PANEL_ROW_HEIGHT,
					pl.to_view,
				)
			}
			p.seen_node, p.seen_selected = v.node.node, v.selected
		}
		play := false
		pick :: proc(rows: []int, clicked, double: int, v: ^Viewer, play: ^bool) {
			if clicked >= 0 && clicked < len(rows) {
				v.selected = rows[clicked]
			}
			if double >= 0 {
				play^ = true
			}
		}
		fc, fd := list_update(
			&p.from_list,
			len(c.from_rows),
			PANEL_ROW_HEIGHT,
			pl.from_view,
			m,
			wheel,
			now,
		)
		pick(c.from_rows, fc, fd, v, &play)
		tc, td := list_update(
			&p.to_list,
			len(c.to_rows),
			PANEL_ROW_HEIGHT,
			pl.to_view,
			m,
			wheel,
			now,
		)
		pick(c.to_rows, tc, td, v, &play)
		if play {
			viewer_apply(v, g, .Play_Selected) or_return
		}
		p.seen_selected = v.selected // a click's selection is already in view
	case .History:
		hl := history_layout(l.body)
		n := len(v.history.entries)
		if button_update(&p.history_back, hl.back, m) {
			viewer_apply(v, g, .History_Back) or_return
		}
		if button_update(&p.history_next, hl.forward, m) {
			viewer_apply(v, g, .History_Forward) or_return
		}
		clicked, _ := list_update(&p.history_list, n, PANEL_ROW_HEIGHT, hl.list, m, wheel, now)
		if clicked >= 0 {
			viewer_history_jump(v, g, n - 1 - clicked) or_return
		}
		// After this frame's jumps, so the highlight is never a frame late.
		p.history_list.selected = n - 1 - v.history.cursor
		if v.history.cursor != p.seen_cursor || n != p.seen_len {
			list_scroll_to(&p.history_list, p.history_list.selected, n, PANEL_ROW_HEIGHT, hl.list)
			p.seen_cursor, p.seen_len = v.history.cursor, n
		}
	}
	return nil
}

@(private = "file")
Row_Ctx :: struct {
	font:  rl.Font,
	texts: []string,
}

@(private = "file")
draw_row :: proc(i: int, r: Rect, data: rawptr) {
	ctx := (^Row_Ctx)(data)
	if i < len(ctx.texts) {
		draw_text_fit(ctx.font, ctx.texts[i], r, HUD_TEXT_COLOR)
	}
}

// panel_draw draws the open panel over the scene. Does nothing when closed.
panel_draw :: proc(
	font: rl.Font,
	p: ^Panel,
	v: ^Viewer,
	g: ^core.Graph,
	l: Panel_Layout,
	c: Position_Content,
	m: Mouse_State,
	search: ^Search_Context = nil,
) {
	if !p.open {
		return
	}
	rl.DrawRectangleRec({l.panel.x, l.panel.y, l.panel.w, l.panel.h}, PANEL_BACKDROP_COLOR)
	draw_panel_frame(l.panel)
	tabs := tabs_layout(l.tabs, len(Panel_Tab))
	labels: [len(Panel_Tab)]string
	for t in Panel_Tab {
		labels[int(t)] = PANEL_TAB_LABELS[t]
	}
	draw_tabs(font, tabs, labels[:], int(p.tab), m)
	switch p.tab {
	case .Search:
		if search != nil {
			search_draw(font, search.state, search.idx, g, l.body, search.focused, m)
		}
	case .Position:
		pl := position_layout(l.body, c)
		fit := int(pl.desc.h / PANEL_LINE_HEIGHT)
		for line, i in c.desc {
			if i >= fit {
				break
			}
			r := Rect {
				pl.desc.x,
				pl.desc.y + f32(i) * PANEL_LINE_HEIGHT,
				pl.desc.w,
				PANEL_LINE_HEIGHT,
			}
			draw_text_fit(font, line, r, HUD_TEXT_COLOR)
		}
		if c.tags != "" {
			draw_text_fit(font, c.tags, pl.tags, HUD_TEXT_DISABLED_COLOR)
		}
		draw_text_fit(font, PANEL_FROM_HEADING, pl.from_head, HUD_TEXT_DISABLED_COLOR)
		from := Row_Ctx{font, c.from_texts}
		draw_list(p.from_list, len(c.from_rows), PANEL_ROW_HEIGHT, pl.from_view, draw_row, &from)
		draw_text_fit(font, PANEL_TO_HEADING, pl.to_head, HUD_TEXT_DISABLED_COLOR)
		to := Row_Ctx{font, c.to_texts}
		draw_list(p.to_list, len(c.to_rows), PANEL_ROW_HEIGHT, pl.to_view, draw_row, &to)
	case .History:
		hl := history_layout(l.body)
		cursor, n := v.history.cursor, len(v.history.entries)
		draw_button(font, hl.back, PANEL_HISTORY_BACK_LABEL, m, enabled = cursor > 0)
		draw_button(font, hl.forward, PANEL_HISTORY_FORWARD_LABEL, m, enabled = cursor < n - 1)
		rows := Row_Ctx{font, history_rows(v, g)}
		draw_list(p.history_list, n, PANEL_ROW_HEIGHT, hl.list, draw_row, &rows)
	}
}
