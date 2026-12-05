package ui

import "app:core"
import "core:slice"
import "core:testing"

// Fake text measure: 8 units per byte.
@(private = "file")
fake_width :: proc(s: string, data: rawptr) -> f32 {
	return f32(len(s)) * 8
}

@(private = "file")
shape :: proc(dx: f64) -> (p: core.Position) {
	for j in core.Joint {
		k := f64(j)
		p[0][j] = {dx + 0.01 * k, 0.1 + 0.05 * k, 0.02 * k}
		p[1][j] = {dx + 0.6 + 0.03 * k, 0.1 + 0.04 * k, 0.3 - 0.01 * k}
	}
	return
}

// Node 0 (named, with tags) and node 1 (anonymous). Edge 0: 0→1 (outgoing of 0). Edge 1: 1→0 (incoming of 0).
// Edge 2: 0→1 and 1→0 bidirectional-style: step {2,false} is outgoing of 0 and {2,true} is incoming of 0.
@(private = "file")
panel_graph :: proc() -> core.Graph {
	g: core.Graph
	g.nodes = make([]core.Node, 2, context.temp_allocator)
	g.nodes[0].position = shape(0)
	g.nodes[1].position = shape(1)
	g.nodes[0].description = slice.clone(
		[]string{"Mount top", "tags: a b", "second line of the node"},
		context.temp_allocator,
	)
	edge :: proc(desc: string, from, to: int) -> core.Edge {
		return {
			sequence = {
				description = slice.clone([]string{desc}, context.temp_allocator),
				positions = slice.clone(
					[]core.Position{shape(0), shape(1)},
					context.temp_allocator,
				),
			},
			from = {node = from},
			to = {node = to},
		}
	}
	g.edges = slice.clone(
		[]core.Edge{edge("go", 0, 1), edge("back", 1, 0), edge("both", 0, 1)},
		context.temp_allocator,
	)
	g.nodes[0].outgoing = slice.clone([]core.Step{{0, false}, {2, false}}, context.temp_allocator)
	g.nodes[0].incoming = slice.clone([]core.Step{{1, false}, {2, true}}, context.temp_allocator)
	g.nodes[1].incoming = slice.clone([]core.Step{{0, false}, {2, false}}, context.temp_allocator)
	g.nodes[1].outgoing = slice.clone([]core.Step{{1, false}, {2, true}}, context.temp_allocator)
	return g
}

@(test)
test_panel_layout :: proc(t: ^testing.T) {
	l := panel_layout(1280, 720, true)
	testing.expect(t, !l.overlay)
	testing.expect_value(t, l.panel, Rect{0, 0, PANEL_WIDTH, 720})
	testing.expect_value(t, l.scene, Rect{PANEL_WIDTH, 0, 1280 - PANEL_WIDTH, 720})

	l = panel_layout(1280, 720, false)
	testing.expect_value(t, l.scene, Rect{0, 0, 1280, 720})
	testing.expect_value(t, l.panel, Rect{})

	l = panel_layout(PANEL_WIDTH + SCENE_MIN_WIDTH - 1, 720, true)
	testing.expect(t, l.overlay)
	testing.expect_value(t, l.scene.w, PANEL_WIDTH + SCENE_MIN_WIDTH - 1)
	l = panel_layout(PANEL_WIDTH + SCENE_MIN_WIDTH, 720, true)
	testing.expect(t, !l.overlay)

	for size in ([][2]f32{{200, 100}, {0, 0}, {50, 10}, {-5, -5}}) {
		l = panel_layout(size.x, size.y, true)
		for r in ([]Rect{l.panel, l.tabs, l.body, l.scene}) {
			testing.expectf(t, r.w >= 0 && r.h >= 0, "negative rect %v at %v", r, size)
		}
	}
}

@(test)
test_panel_overlay_ends_above_the_hud_bar :: proc(t: ^testing.T) {
	l := panel_layout(800, 500, true)
	testing.expect(t, l.overlay)
	h := hud_layout(l.scene)
	testing.expect(t, l.panel.y + l.panel.h <= h.bar.y, "panel above the bar")
	testing.expect(t, l.body.y + l.body.h <= l.panel.y + l.panel.h, "body inside the panel")
	testing.expect(
		t,
		!rect_contains(l.panel, {h.play.x + 1, h.play.y + 1}),
		"Play stays clickable",
	)
	// Beside the scene the panel keeps the whole height.
	wide := panel_layout(1280, 720, true)
	testing.expect_value(t, wide.panel.h, f32(720))
	for size in ([][2]f32{{200, 100}, {400, 30}, {0, 0}}) {
		s := panel_layout(size.x, size.y, true)
		for r in ([]Rect{s.panel, s.tabs, s.body}) {
			testing.expectf(t, r.w >= 0 && r.h >= 0, "negative rect %v at %v", r, size)
		}
	}
}

@(test)
test_wrap_text :: proc(t: ^testing.T) {
	lines := wrap_text("aaa bbb ccc ddd", 8 * 7, fake_width, nil)
	testing.expect_value(t, len(lines), 2)
	testing.expect_value(t, lines[0], "aaa bbb")
	testing.expect_value(t, lines[1], "ccc ddd")
	// a word wider than the line is ellipsised, not split
	lines = wrap_text("ab verylongword cd", 8 * 5, fake_width, nil)
	testing.expect_value(t, len(lines), 3)
	testing.expect_value(t, lines[0], "ab")
	testing.expect(t, fake_width(lines[1], nil) <= 8 * 5)
	testing.expect_value(t, lines[2], "cd")
	testing.expect_value(t, len(wrap_text("", 100, fake_width, nil)), 0)
	testing.expect_value(t, len(wrap_text("   ", 100, fake_width, nil)), 0)
	testing.expect_value(t, len(wrap_text("short", 100, fake_width, nil)), 1)
}

@(test)
test_position_content :: proc(t: ^testing.T) {
	g := panel_graph()
	v: Viewer
	defer viewer_destroy(&v)
	testing.expect_value(t, viewer_init(&v, &g, core.Entity_Node{node = 0}), nil)
	c := position_content(&v, &g, 300, fake_width, nil)
	// description without the tags line; tags apart
	testing.expect_value(t, len(c.desc), 2)
	testing.expect_value(t, c.desc[0], "Mount top")
	testing.expect_value(t, c.tags, "Tags: a, b")
	// options: outgoing {0,2} then incoming {1, 2r}
	testing.expect_value(t, len(v.options), 4)
	testing.expect_value(t, len(c.to_rows), 2)
	testing.expect_value(t, c.to_rows[0], 0)
	testing.expect_value(t, c.to_rows[1], 1)
	testing.expect_value(t, len(c.from_rows), 2)
	testing.expect_value(t, c.from_rows[0], 2)
	testing.expect_value(t, c.from_rows[1], 3)
	testing.expect_value(t, c.to_texts[0], "t0  go -> (anonymous) p1")
	testing.expect_value(t, c.from_texts[0], "(anonymous) p1 <- t1  back")
	testing.expect_value(t, c.from_texts[1], "(anonymous) p1 <- t2  both")
}

@(test)
test_position_layout_sizes :: proc(t: ^testing.T) {
	g := panel_graph()
	v: Viewer
	defer viewer_destroy(&v)
	testing.expect_value(t, viewer_init(&v, &g, core.Entity_Node{node = 0}), nil)
	c := position_content(&v, &g, 300, fake_width, nil)
	for h in ([]f32{0, 10, 100, 600}) {
		body := Rect{8, 38, 324, h}
		l := position_layout(body, c)
		for r in ([]Rect{l.desc, l.tags, l.from_head, l.from_view, l.to_head, l.to_view}) {
			testing.expectf(
				t,
				r.w >= 0 && r.h >= 0 && r.y >= body.y && r.y + r.h <= body.y + body.h + 0.01,
				"rect %v outside body %v",
				r,
				body,
			)
		}
	}
}

@(private = "file")
Fixture :: struct {
	g: core.Graph,
	v: Viewer,
	p: Panel,
	l: Panel_Layout,
}

@(private = "file")
fixture_init :: proc(t: ^testing.T, f: ^Fixture) {
	f.g = panel_graph()
	testing.expect_value(t, viewer_init(&f.v, &f.g, core.Entity_Node{node = 0}), nil)
	panel_init(&f.p)
	f.l = panel_layout(1280, 720, true)
}

@(private = "file")
fixture_update :: proc(
	t: ^testing.T,
	f: ^Fixture,
	m: Mouse_State,
	wheel: f32 = 0,
	now: f64 = 0,
) -> Position_Content {
	c := position_content(&f.v, &f.g, f.l.body.w, fake_width, nil)
	testing.expect_value(t, panel_update(&f.p, &f.v, &f.g, f.l, c, m, wheel, now), nil)
	return c
}

@(private = "file")
center :: proc(r: Rect) -> [2]f32 {
	return {r.x + r.w / 2, r.y + r.h / 2}
}

@(private = "file")
row_rect :: proc(view: Rect, row: int) -> Rect {
	return {view.x, view.y + f32(row) * PANEL_ROW_HEIGHT, view.w, PANEL_ROW_HEIGHT}
}

@(test)
test_panel_selection_follows_viewer :: proc(t: ^testing.T) {
	f: Fixture
	defer viewer_destroy(&f.v)
	fixture_init(t, &f)
	c := fixture_update(t, &f, {})
	// option 0 is the first "to" row; Tab moves to option 2 = first "from" row
	testing.expect_value(t, f.p.to_list.selected, 0)
	testing.expect_value(t, f.p.from_list.selected, -1)
	viewer_apply(&f.v, &f.g, .Next_Transition)
	viewer_apply(&f.v, &f.g, .Next_Transition)
	c = fixture_update(t, &f, {})
	testing.expect_value(t, f.p.to_list.selected, -1)
	testing.expect_value(t, f.p.from_list.selected, 0)
	// the step {2,false} is "to" row 1; the reverse {2,true} is "from" row 1: distinct options, one highlight each
	viewer_apply(&f.v, &f.g, .Prev_Transition)
	c = fixture_update(t, &f, {})
	testing.expect_value(t, f.p.to_list.selected, 1)
	testing.expect_value(t, len(c.to_rows), 2)
}

@(test)
test_panel_click_and_double_click :: proc(t: ^testing.T) {
	f: Fixture
	defer viewer_destroy(&f.v)
	fixture_init(t, &f)
	c := fixture_update(t, &f, {})
	pl := position_layout(f.l.body, c)
	p := center(row_rect(pl.from_view, 1))
	press := Mouse_State {
		pos     = p,
		down    = true,
		pressed = true,
	}
	fixture_update(t, &f, press, 0, 1.0)
	fixture_update(t, &f, {pos = p, released = true}, 0, 1.0)
	testing.expect_value(t, f.v.selected, 3)
	_, playing := f.v.playing.?
	testing.expect(t, !playing)
	fixture_update(t, &f, press, 0, 1.2)
	_, playing = f.v.playing.?
	testing.expect(t, playing)
}

@(test)
test_panel_wheel_scrolls_hovered_list_only :: proc(t: ^testing.T) {
	f: Fixture
	defer viewer_destroy(&f.v)
	fixture_init(t, &f)
	f.l = panel_layout(1280, 150, true) // short: the lists are smaller than their rows
	c := fixture_update(t, &f, {})
	pl := position_layout(f.l.body, c)
	testing.expect(t, pl.to_view.h < 2 * PANEL_ROW_HEIGHT)
	fixture_update(t, &f, {pos = center(pl.to_view)}, -1)
	testing.expect(t, f.p.to_list.scroll > 0)
	testing.expect_value(t, f.p.from_list.scroll, 0)
}

@(test)
test_panel_tab_scrolls_holding_list :: proc(t: ^testing.T) {
	f: Fixture
	defer viewer_destroy(&f.v)
	fixture_init(t, &f)
	f.l = panel_layout(1280, 150, true)
	fixture_update(t, &f, {})
	viewer_apply(&f.v, &f.g, .Prev_Transition) // wraps to the last option: "from" row 1
	c := fixture_update(t, &f, {})
	pl := position_layout(f.l.body, c)
	testing.expect_value(t, f.p.from_list.selected, 1)
	bottom := f32(2) * PANEL_ROW_HEIGHT
	testing.expect(t, f.p.from_list.scroll + pl.from_view.h >= bottom - 0.01)
}

@(test)
test_panel_captures_mouse :: proc(t: ^testing.T) {
	p: Panel
	panel_init(&p)
	l := panel_layout(1280, 720, true)
	testing.expect(t, panel_captures_mouse(l, &p, {10, 300}))
	testing.expect(t, !panel_captures_mouse(l, &p, {800, 300}))
	p.open = false
	l = panel_layout(1280, 720, false)
	testing.expect(t, !panel_captures_mouse(l, &p, {10, 300}))
}

@(test)
test_panel_press_on_panel_captures_until_release :: proc(t: ^testing.T) {
	f: Fixture
	defer viewer_destroy(&f.v)
	fixture_init(t, &f)
	fixture_update(t, &f, {pos = {10, 300}, down = true, pressed = true})
	testing.expect(t, panel_captures_mouse(f.l, &f.p, {800, 300}))
	fixture_update(t, &f, {pos = {800, 300}, released = true})
	testing.expect(t, !panel_captures_mouse(f.l, &f.p, {800, 300}))
}

@(test)
test_panel_closed_while_pressed_releases_mouse :: proc(t: ^testing.T) {
	f: Fixture
	defer viewer_destroy(&f.v)
	fixture_init(t, &f)
	fixture_update(t, &f, {pos = {10, 300}, down = true, pressed = true})
	f.p.open = false // P pressed while the button is down: the shell stops calling panel_update
	l := panel_layout(1280, 720, false)
	testing.expect(t, !panel_captures_mouse(l, &f.p, {800, 300}))
}

// click: a press and a release at `pos`.
@(private = "file")
click :: proc(t: ^testing.T, f: ^Fixture, pos: [2]f32) {
	fixture_update(t, f, {pos = pos, down = true, pressed = true})
	fixture_update(t, f, {pos = pos, released = true})
}

@(test)
test_panel_history_tab :: proc(t: ^testing.T) {
	f: Fixture
	defer viewer_destroy(&f.v)
	fixture_init(t, &f)
	// History 0, 1, 0 (cursor on the last).
	for s in ([]core.Step{{0, false}, {1, false}}) {
		testing.expect_value(t, viewer_goto(&f.v, &f.g, s), nil)
		testing.expect_value(t, viewer_apply(&f.v, &f.g, .Arrive), nil)
	}
	tabs := tabs_layout(f.l.tabs, len(Panel_Tab))
	click(t, &f, center(tabs[int(Panel_Tab.History)]))
	testing.expect_value(t, f.p.tab, Panel_Tab.History)

	rows := history_rows(&f.v, &f.g)
	testing.expect(t, slice.equal(rows, []string{"Mount top", "(anonymous) p1", "Mount top"}))
	testing.expect_value(t, f.p.history_list.selected, 0)

	hl := history_layout(f.l.body)
	testing.expect(t, hl.list.y > hl.back.y + hl.back.h && hl.list.h > 0)
	testing.expect(t, hl.back.x + hl.back.w <= hl.forward.x)
	click(t, &f, center(hl.back))
	testing.expect(t, f.v.history.cursor == 1 && f.v.node.node == 1)
	fixture_update(t, &f, {})
	testing.expect_value(t, f.p.history_list.selected, 1)

	// Row 2 is the oldest entry.
	click(t, &f, center(row_rect(hl.list, 2)))
	testing.expect(t, f.v.history.cursor == 0 && f.v.node.node == 0)
	testing.expect_value(t, len(f.v.history.entries), 3)
	click(t, &f, center(hl.forward))
	testing.expect(t, f.v.history.cursor == 1 && f.v.node.node == 1)
}

@(test)
test_history_layout_small_body :: proc(t: ^testing.T) {
	for body in ([]Rect{{0, 0, 0, 0}, {8, 38, 5, 10}, {8, 38, 324, 600}}) {
		l := history_layout(body)
		for r in ([]Rect{l.back, l.forward, l.list}) {
			testing.expectf(t, r.w >= 0 && r.h >= 0, "%v: %v", body, r)
			testing.expect(t, r.y + r.h <= body.y + body.h + 1e-3)
		}
	}
}

// A push while the cursor is already on row 0 scrolls the list back to it.
@(test)
test_panel_history_push_scrolls_to_cursor :: proc(t: ^testing.T) {
	f: Fixture
	defer viewer_destroy(&f.v)
	fixture_init(t, &f)
	f.p.tab = .History
	f.l = panel_layout(1280, 160, true) // room for ~2 rows: the list scrolls
	for k in 0 ..< 6 {
		s := core.Step{0, false} if k % 2 == 0 else core.Step{1, false}
		testing.expect_value(t, viewer_goto(&f.v, &f.g, s), nil)
		testing.expect_value(t, viewer_apply(&f.v, &f.g, .Arrive), nil)
	}
	hl := history_layout(f.l.body)
	fixture_update(t, &f, {}) // the first frame scrolls to the cursor
	fixture_update(t, &f, {pos = center(hl.list)}, -10)
	testing.expect(t, f.p.history_list.scroll > 0, "wheeled down")
	testing.expect_value(t, viewer_apply(&f.v, &f.g, .Play_Selected), nil)
	testing.expect_value(t, viewer_apply(&f.v, &f.g, .Arrive), nil)
	fixture_update(t, &f, {})
	testing.expect_value(t, f.p.history_list.selected, 0)
	testing.expect_value(t, f.p.history_list.scroll, 0)
}

@(test)
test_panel_search_focus_rules :: proc(t: ^testing.T) {
	p: Panel
	panel_init(&p)
	testing.expect_value(t, p.tab, Panel_Tab.Position) // start-up tab
	testing.expect(t, !field_shown(&p))

	// Ctrl+F or `/` with the panel closed: opens it on Search and focuses the field.
	p.open = false
	focus: Focus
	panel_focus_search(&p, &focus)
	testing.expect(t, p.open && p.tab == .Search && focus.field_focused)
	testing.expect(t, field_shown(&p))

	l := panel_layout(1280, 720, true)
	in_body := Mouse_State {
		pos     = {l.body.x + 10, l.body.y + 200},
		pressed = true,
	}
	on_tabs := Mouse_State {
		pos     = {l.tabs.x + 10, l.tabs.y + 5},
		pressed = true,
	}
	in_scene := Mouse_State {
		pos     = {800, 300},
		pressed = true,
	}
	testing.expect(t, panel_field_focus(&p, l, {}, true, {}))
	testing.expect(t, panel_field_focus(&p, l, in_body, true, {})) // chips, dropdown, list keep it (#287)
	testing.expect(t, !panel_field_focus(&p, l, on_tabs, true, {}))
	testing.expect(t, !panel_field_focus(&p, l, in_scene, true, {}))
	testing.expect(t, panel_field_focus(&p, l, in_body, false, {focus_field = true})) // a click on the field
	testing.expect(t, !panel_field_focus(&p, l, {}, true, {focus_field = false})) // a goto
	p.tab = .History // another tab: never focused
	testing.expect(t, !panel_field_focus(&p, l, {}, true, {focus_field = true}))
	p.tab = .Search
	p.open = false // collapsed: never focused
	testing.expect(t, !panel_field_focus(&p, l, {}, true, {}))
}

@(test)
test_panel_search_tab_goto :: proc(t: ^testing.T) {
	f: Fixture
	defer viewer_destroy(&f.v)
	fixture_init(t, &f)
	f.g.named_count = 1 // node 0 is named, node 1 anonymous: the first result is node 0
	idx, err := core.search_index_build(&f.g)
	testing.expect_value(t, err, nil)
	defer core.search_index_destroy(&idx)
	s: Search_State
	search_state_init(&s)
	defer search_state_destroy(&s)
	ctx := Search_Context {
		state = &s,
		idx = &idx,
		focused = true,
		keys = {enter = true},
		width = fake_width,
	}
	f.p.tab = .Search
	c := position_content(&f.v, &f.g, f.l.body.w, fake_width, nil)
	testing.expect_value(t, panel_update(&f.p, &f.v, &f.g, f.l, c, {}, 0, 0, &ctx), nil)
	// Enter with no selection goes to the first result (node 0) and the panel switches to Position.
	testing.expect_value(t, ctx.event.goto, core.Named_Entity(core.Entity_Node{0}))
	testing.expect_value(t, ctx.event.focus_field, false)
	testing.expect_value(t, f.p.tab, Panel_Tab.Position)
	testing.expect(t, slice.equal(s.steps, []int{0, 1, 2}))

	// The second click of a double click on the result lands on Position: it must not select the row under it.
	pl := position_layout(f.l.body, c)
	row := center(row_rect(pl.to_view, 1))
	before := f.v.selected
	fixture_update(
		t,
		&f,
		{pos = row, down = true, pressed = true},
		now = HUD_DOUBLE_CLICK_SECONDS / 2,
	)
	testing.expect_value(t, f.v.selected, before)
	fixture_update(t, &f, {pos = row, released = true}, now = HUD_DOUBLE_CLICK_SECONDS / 2)
	fixture_update(
		t,
		&f,
		{pos = row, down = true, pressed = true},
		now = 2 * HUD_DOUBLE_CLICK_SECONDS,
	)
	testing.expect_value(t, f.v.selected, c.to_rows[1])
	fixture_update(t, &f, {pos = row, released = true}, now = 2 * HUD_DOUBLE_CLICK_SECONDS)

	// The panel's tab bar has Search first.
	tabs := tabs_layout(f.l.tabs, len(Panel_Tab))
	click(t, &f, center(tabs[0]))
	testing.expect_value(t, f.p.tab, Panel_Tab.Search)
}
