package ui

import "app:core"
import "core:slice"
import "core:testing"

// The Search tab (search_tab.odin) over a hand-made graph (as core's search tests):
//
//   node 0 "Closed guard"   tags: guard bottom
//   node 1 "Mount"          tags: mount top
//   node 2 "Half guard"     tags: guard bottom half
//   node 3 (anonymous)
//   edge 0 "Knee cut"       tags: pass    0 → 2
//   edge 1 "Sweep"          (no tags)     0 → 1
//   edge 2 "Escape"         tags: guard   1 → 3
//
// Tag ids (bytewise order): bottom 0, guard 1, half 2, mount 3, pass 4, top 5.

@(private = "file")
fake_width :: proc(s: string, data: rawptr) -> f32 {
	return f32(len(s)) * 8
}

@(private = "file")
Fixture :: struct {
	g:   core.Graph,
	idx: core.Search_Index,
	s:   Search_State,
}

// fixture_init: only what search reads (descriptions, edge ends, `named_count`); temp allocator, nothing to free.
@(private = "file")
fixture_init :: proc(t: ^testing.T, f: ^Fixture) -> bool {
	desc :: proc(lines: ..string) -> []string {
		return slice.clone(lines, context.temp_allocator)
	}
	f.g.nodes = slice.clone(
		[]core.Node {
			{description = desc("Closed guard", "tags: guard bottom")},
			{description = desc("Mount", "tags: mount top")},
			{description = desc("Half guard", "tags: guard bottom half")},
			{},
		},
		context.temp_allocator,
	)
	f.g.named_count = 3
	edge :: proc(d: []string, from, to: int) -> core.Edge {
		return {sequence = {description = d}, from = {node = from}, to = {node = to}}
	}
	f.g.edges = slice.clone(
		[]core.Edge {
			edge(desc("Knee cut", "tags: pass"), 0, 2),
			edge(desc("Sweep"), 0, 1),
			edge(desc("Escape", "tags: guard"), 1, 3),
		},
		context.temp_allocator,
	)
	err: core.Error
	f.idx, err = core.search_index_build(&f.g)
	if !testing.expectf(t, err == nil, "search_index_build: %v", err) {
		return false
	}
	search_state_init(&f.s)
	if !testing.expect_value(t, search_refresh(&f.s, &f.idx), nil) {
		fixture_destroy(f)
		return false
	}
	return true
}

@(private = "file")
fixture_destroy :: proc(f: ^Fixture) {
	search_state_destroy(&f.s)
	core.search_index_destroy(&f.idx)
}

@(private = "file")
type_text :: proc(f: ^Fixture, text: string) {
	text_field_apply(&f.s.field, {runes = slice.clone(string_runes(text), context.temp_allocator)})
	f.s.version += 1
}

@(private = "file")
string_runes :: proc(s: string) -> []rune {
	out := make([dynamic]rune, context.temp_allocator)
	for r in s {
		append(&out, r)
	}
	return out[:]
}

@(test)
test_search_chips :: proc(t: ^testing.T) {
	s: Search_State
	search_state_init(&s)
	defer search_state_destroy(&s)
	search_add_chip(&s, 1, .Include)
	testing.expect_value(t, s.version, 1)
	search_add_chip(&s, 1, .Include) // already there
	testing.expect_value(t, s.version, 1)
	testing.expect_value(t, len(s.include), 1)
	search_add_chip(&s, 1, .Exclude) // replaces the include chip
	testing.expect_value(t, s.version, 2)
	testing.expect_value(t, len(s.include), 0)
	testing.expect(t, slice.equal(s.exclude[:], []core.Tag_Id{1}))
	search_add_chip(&s, 4, .Include)
	search_remove_chip(&s, 0, .Exclude)
	testing.expect_value(t, s.version, 4)
	testing.expect_value(t, len(s.exclude), 0)
	search_remove_chip(&s, 5, .Include) // out of range: nothing
	testing.expect_value(t, s.version, 4)
}

@(test)
test_search_refresh :: proc(t: ^testing.T) {
	f: Fixture
	if !fixture_init(t, &f) {
		return
	}
	defer fixture_destroy(&f)
	// Empty query: every named node, every edge; the anonymous node 3 is never a row.
	testing.expect(t, slice.equal(f.s.nodes, []int{0, 1, 2}))
	testing.expect(t, slice.equal(f.s.steps, []int{0, 1, 2}))
	testing.expect_value(t, search_row_count(&f.s), 8)

	f.s.selected = 2
	nodes := raw_data(f.s.nodes)
	testing.expect_value(t, search_refresh(&f.s, &f.idx), nil) // unchanged query: no recompute
	testing.expect_value(t, raw_data(f.s.nodes), nodes)
	testing.expect_value(t, f.s.selected, 2)

	type_text(&f, "guard")
	search_add_chip(&f.s, 0, .Include) // bottom
	testing.expect_value(t, search_refresh(&f.s, &f.idx), nil)
	testing.expect_value(t, f.s.selected, -1)
	q := core.Search_Query{"guard", {0}, {}}
	want_n, want_s, err := core.search(&f.idx, q, context.temp_allocator)
	testing.expect_value(t, err, nil)
	testing.expect(t, slice.equal(f.s.nodes, want_n))
	testing.expect(t, slice.equal(f.s.steps, want_s))
	refs, _ := core.refinements(&f.idx, q, want_n, want_s, context.temp_allocator)
	testing.expect(t, slice.equal(f.s.refs, refs))

	// A query with nothing to refine closes the dropdown (it would be invisible and eat the next Esc).
	f.s.refine_open = true
	search_remove_chip(&f.s, 0, .Include)
	clear(&f.s.field.buf)
	f.s.field.cursor = 0
	type_text(&f, "mount")
	testing.expect_value(t, search_refresh(&f.s, &f.idx), nil)
	testing.expect_value(t, len(f.s.refs), 0)
	testing.expect(t, !f.s.refine_open)
}

@(test)
test_search_move_enter :: proc(t: ^testing.T) {
	s := Search_State {
		nodes    = []int{0, 2},
		steps    = []int{1},
		selected = -1,
	}
	testing.expect_value(t, search_enter_target(&s), core.Named_Entity(core.Entity_Node{0}))
	search_move(&s, 1)
	testing.expect_value(t, s.selected, 0)
	search_move(&s, 2)
	testing.expect_value(t, s.selected, 2)
	testing.expect_value(t, search_enter_target(&s), core.Named_Entity(core.Step{1, false}))
	search_move(&s, 1) // wraps
	testing.expect_value(t, s.selected, 0)
	search_move(&s, -1)
	testing.expect_value(t, s.selected, 2)
	s.selected = -1
	search_move(&s, -1) // from none, ↑ is the last
	testing.expect_value(t, s.selected, 2)

	empty := Search_State {
		selected = -1,
	}
	search_move(&empty, 1)
	testing.expect_value(t, empty.selected, -1)
	testing.expect_value(t, search_enter_target(&empty), nil)
}

@(test)
test_search_rows :: proc(t: ^testing.T) {
	Case :: struct {
		nodes, steps: []int,
		kinds:        []Search_Row_Kind,
	}
	cases := []Case {
		{nil, nil, nil},
		{{4}, nil, {.Heading_Nodes, .Node, .Heading_Steps}},
		{nil, {7, 8}, {.Heading_Nodes, .Heading_Steps, .Step, .Step}},
		{{4}, {7}, {.Heading_Nodes, .Node, .Heading_Steps, .Step}},
	}
	for c in cases {
		s := Search_State {
			nodes = c.nodes,
			steps = c.steps,
		}
		testing.expect_value(t, search_row_count(&s), len(c.kinds))
		result := 0
		for k, row in c.kinds {
			kind, r := search_row_kind(&s, row)
			testing.expect_value(t, kind, k)
			if k == .Node || k == .Step {
				testing.expect_value(t, r, result)
				testing.expect_value(t, search_result_row(&s, r), row)
				result += 1
			} else {
				testing.expect_value(t, r, -1)
			}
		}
	}
}

@(test)
test_search_preview :: proc(t: ^testing.T) {
	s := Search_State {
		nodes    = []int{5},
		steps    = []int{9},
		selected = 0,
	}
	step := core.Named_Entity(core.Step{9, false})
	node := core.Named_Entity(core.Entity_Node{5})
	testing.expect_value(t, search_preview(&s, 3, false), step) // hovered wins, focused or not
	testing.expect_value(t, search_preview(&s, 3, true), step)
	testing.expect_value(t, search_preview(&s, -1, true), node) // selection while focused
	testing.expect_value(t, search_preview(&s, -1, false), nil)
	s.selected = -1
	testing.expect_value(t, search_preview(&s, 0, true), nil) // a heading
	testing.expect_value(t, search_preview(&s, 2, true), nil)
}

@(test)
test_search_layout :: proc(t: ^testing.T) {
	f: Fixture
	if !fixture_init(t, &f) {
		return
	}
	defer fixture_destroy(&f)
	for tag in 0 ..< 6 {
		search_add_chip(&f.s, core.Tag_Id(tag), .Include if tag % 2 == 0 else .Exclude)
	}
	body := Rect{8, 38, 200, 600}
	l := search_layout(body, &f.s, &f.idx, fake_width, nil)
	testing.expect_value(t, len(l.chips), 6)
	testing.expect_value(t, l.chips[0].kind, Chip_Kind.Include) // includes first
	testing.expect_value(t, l.chips[5].kind, Chip_Kind.Exclude)
	testing.expect(t, l.chips[5].layout.rect.y > l.chips[0].layout.rect.y) // wrapped
	for c in l.chips {
		testing.expect(t, c.layout.rect.x + c.layout.rect.w <= body.x + body.w)
	}
	last := l.chips[5].layout.rect
	testing.expect(t, l.refine.y >= last.y + last.h)
	testing.expect(t, l.results.y >= l.refine.y + l.refine.h)

	for h in ([]f32{0, 10, 40, 90}) {
		small := Rect{8, 38, 200, h}
		l = search_layout(small, &f.s, &f.idx, fake_width, nil)
		for r in ([]Rect{l.field, l.refine, l.dropdown, l.results}) {
			testing.expectf(t, r.w >= 0 && r.h >= 0, "negative rect %v at h=%v", r, h)
		}
		for c in l.chips { 	// chips past the body are left out (they would sit over the HUD)
			testing.expectf(
				t,
				c.layout.rect.y + c.layout.rect.h <= small.y + small.h,
				"chip %v past h=%v",
				c,
				h,
			)
		}
	}
}

@(test)
test_search_virtualised :: proc(t: ^testing.T) {
	many := make([]int, 2000, context.temp_allocator)
	s := Search_State {
		nodes = many,
		steps = many,
		list  = LIST_STATE_INIT,
	}
	view := Rect{0, 0, 300, 10 * PANEL_ROW_HEIGHT}
	s.list.scroll = 1000 * PANEL_ROW_HEIGHT
	first, end := list_visible_range(s.list, search_row_count(&s), PANEL_ROW_HEIGHT, view)
	testing.expect_value(t, end - first, 10)
}

@(test)
test_search_tag_chips_fit :: proc(t: ^testing.T) {
	f: Fixture
	if !fixture_init(t, &f) {
		return
	}
	defer fixture_destroy(&f)
	tags := f.idx.nodes[2].tags // bottom guard half
	n, total := search_tag_chips_fit(&f.idx, tags, 1000, fake_width, nil)
	testing.expect_value(t, n, 3)
	n, total = search_tag_chips_fit(&f.idx, tags, SEARCH_ROW_TEXT_MIN_WIDTH + 50, fake_width, nil)
	testing.expect_value(t, n, 1)
	testing.expect(t, total <= 50)
	n, _ = search_tag_chips_fit(&f.idx, tags, SEARCH_ROW_TEXT_MIN_WIDTH, fake_width, nil)
	testing.expect_value(t, n, 0)
}

@(private = "file")
press :: proc(p: [2]f32) -> Mouse_State {
	return {pos = p, pressed = true, down = true}
}

@(private = "file")
row_center :: proc(l: Search_Layout, row: int) -> [2]f32 {
	return {l.results.x + 20, l.results.y + (f32(row) + 0.5) * PANEL_ROW_HEIGHT}
}

@(test)
test_search_update :: proc(t: ^testing.T) {
	f: Fixture
	if !fixture_init(t, &f) {
		return
	}
	defer fixture_destroy(&f)
	body := Rect{8, 38, 324, 600}
	away := Mouse_State {
		pos = {-50, -50},
	}
	upd :: proc(
		f: ^Fixture,
		body: Rect,
		focused: bool,
		k: Search_Keys,
		m: Mouse_State,
	) -> Search_Event {
		ev, err := search_update(&f.s, &f.idx, body, focused, k, m, 0, 0, fake_width, nil)
		assert(err == nil)
		return ev
	}

	// Typing searches again in the same frame; typing alone never previews.
	ev := upd(&f, body, true, {text = {runes = []rune{'s', 'w'}}}, away)
	testing.expect(t, slice.equal(f.s.steps, []int{1}))
	testing.expect_value(t, len(f.s.nodes), 0)
	testing.expect_value(t, ev.preview, nil)
	// ↓ selects and previews; Enter goes there and leaves the field.
	ev = upd(&f, body, true, {down = 1}, away)
	testing.expect_value(t, ev.preview, core.Named_Entity(core.Step{1, false}))
	testing.expect_value(t, f.s.list.selected, 2) // headings: Positions (0), Transitions (1)
	ev = upd(&f, body, true, {enter = true}, away)
	testing.expect_value(t, ev.goto, core.Named_Entity(core.Step{1, false}))
	testing.expect_value(t, ev.focus_field, false)
	testing.expect_value(t, ev.preview, nil)

	// Clear the text: a click on a node row navigates; hovering a heading previews nothing.
	upd(&f, body, true, {text = {keys = {.Backspace}}}, away)
	upd(&f, body, true, {text = {keys = {.Backspace}}}, away)
	testing.expect_value(t, search_row_count(&f.s), 8)
	l := search_layout(body, &f.s, &f.idx, fake_width, nil)
	ev = upd(&f, body, false, {}, {pos = row_center(l, 0)})
	testing.expect_value(t, ev.preview, nil)
	ev = upd(&f, body, false, {}, {pos = row_center(l, 2)})
	testing.expect_value(t, ev.preview, core.Named_Entity(core.Entity_Node{1}))
	ev = upd(&f, body, true, {}, press(row_center(l, 2)))
	testing.expect_value(t, ev.goto, core.Named_Entity(core.Entity_Node{1}))
	ev = upd(&f, body, false, {}, press(row_center(l, 4))) // the Transitions heading
	testing.expect_value(t, ev.goto, nil)

	// A click on the field focuses it.
	ev = upd(&f, body, false, {}, press({l.field.x + 5, l.field.y + 5}))
	testing.expect_value(t, ev.focus_field, true)

	// Refine: open, pick `-` of the second refinement, over a result row: the list under the dropdown sees no hover
	// and no press, also on the frame the pick closes it. Esc closes the dropdown and keeps the focus.
	refine := [2]f32{l.refine.x + 5, l.refine.y + 5}
	upd(&f, body, true, {}, press(refine))
	upd(&f, body, true, {}, {pos = refine, released = true})
	testing.expect(t, f.s.refine_open)
	l = search_layout(body, &f.s, &f.idx, fake_width, nil)
	_, _, minus := search_refine_parts(
		{l.dropdown.x, l.dropdown.y, l.dropdown.w, PANEL_ROW_HEIGHT},
	)
	over := [2]f32{minus.x + 5, minus.y + 1.5 * PANEL_ROW_HEIGHT}
	testing.expect(t, rect_contains(l.results, over) && len(f.s.refs) >= 2)
	ev = upd(&f, body, true, {}, {pos = over})
	testing.expect_value(t, f.s.list.hovered, -1)
	testing.expect_value(t, ev.preview, nil)
	tag := f.s.refs[1].tag
	ev = upd(&f, body, true, {}, press(over))
	testing.expect_value(t, ev.goto, nil)
	testing.expect_value(t, f.s.list.hovered, -1)
	testing.expect(t, !f.s.refine_open)
	testing.expect(t, slice.equal(f.s.exclude[:], []core.Tag_Id{tag}))
	testing.expect_value(t, f.s.seen_version, f.s.version) // searched in the same frame

	// The chip's × removes it (excluding guard left nothing to refine).
	l = search_layout(body, &f.s, &f.idx, fake_width, nil)
	x := l.chips[0].layout.close
	upd(&f, body, true, {}, press({x.x + 2, x.y + 2}))
	testing.expect_value(t, len(f.s.exclude), 0)

	upd(&f, body, true, {}, press(refine))
	upd(&f, body, true, {}, {pos = refine, released = true})
	testing.expect(t, f.s.refine_open)
	ev = upd(&f, body, false, {esc = true}, away) // route already unfocused the field on this Esc
	testing.expect(t, !f.s.refine_open)
	testing.expect_value(t, ev.focus_field, true)
	ev = upd(&f, body, false, {esc = true}, away) // a second Esc is the field's
	testing.expect_value(t, ev.focus_field, nil)
}
