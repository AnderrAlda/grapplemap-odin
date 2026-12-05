package ui

import "app:core"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
shape :: proc(dx: f64) -> (p: core.Position) {
	for j in core.Joint {
		k := f64(j)
		p[0][j] = {dx + 0.01 * k, 0.1 + 0.05 * k, 0.02 * k}
		p[1][j] = {dx + 0.6 + 0.03 * k, 0.1 + 0.04 * k, 0.3 - 0.01 * k}
	}
	return
}

// Two nodes, one edge A→B.
@(private = "file")
hud_graph :: proc() -> core.Graph {
	g: core.Graph
	g.nodes = make([]core.Node, 2, context.temp_allocator)
	g.nodes[0].position = shape(0)
	g.nodes[1].position = shape(1)
	g.edges = slice.clone(
		[]core.Edge {
			{
				sequence = {
					description = slice.clone(
						[]string{"a very long caption"},
						context.temp_allocator,
					),
					positions = slice.clone(
						[]core.Position{shape(0), shape(1)},
						context.temp_allocator,
					),
				},
				from = {node = 0},
				to = {node = 1},
			},
		},
		context.temp_allocator,
	)
	g.nodes[0].outgoing = slice.clone([]core.Step{{0, false}}, context.temp_allocator)
	g.nodes[1].incoming = slice.clone([]core.Step{{0, false}}, context.temp_allocator)
	return g
}

@(private = "file")
all_rects :: proc(l: Hud_Layout) -> [11]Rect {
	return {
		l.bar,
		l.tip,
		l.caption,
		l.play,
		l.scrub,
		l.speed_down,
		l.speed_label,
		l.speed_up,
		l.loop,
		l.mirror,
		l.swap,
	}
}

@(test)
test_hud_layout_sizes :: proc(t: ^testing.T) {
	for size in ([][2]f32{{1280, 720}, {200, 100}, {0, 0}, {50, 30}}) {
		l := hud_layout({0, 0, size.x, size.y})
		for r in all_rects(l) {
			testing.expectf(t, r.w >= 0 && r.h >= 0, "negative rect %v at %v", r, size)
		}
		// the caption never reaches the bar
		testing.expect(t, l.caption.y + l.caption.h <= l.bar.y)
	}
	l := hud_layout({0, 0, 1280, 720})
	testing.expect(t, l.bar.y + l.bar.h <= l.tip.y)
}

@(test)
test_hud_layout_follows_scene :: proc(t: ^testing.T) {
	l := hud_layout({340, 0, 940, 720})
	for r in all_rects(l) {
		testing.expectf(
			t,
			r.x >= 340 && r.x + r.w <= 1280 + 0.01 || r.w == 0,
			"rect %v leaves the scene",
			r,
		)
	}
	testing.expect_value(t, l.bar.x, 340)
	testing.expect_value(t, l.bar.w, 940)
}

@(test)
test_hud_layout_knob_fits :: proc(t: ^testing.T) {
	l := hud_layout({0, 0, 1280, 720})
	// the slider rect holds the whole knob height and its overhang stays inside the bar and off the neighbours
	testing.expect(t, l.scrub.h >= 2 * HUD_KNOB_RADIUS)
	left := l.scrub.x - HUD_KNOB_RADIUS
	right := l.scrub.x + l.scrub.w + HUD_KNOB_RADIUS
	testing.expect(t, left >= l.play.x + l.play.w)
	testing.expect(t, right <= l.speed_down.x)
	testing.expect(t, l.scrub.y >= l.bar.y && l.scrub.y + l.scrub.h <= l.bar.y + l.bar.h)
}

@(private = "file")
center :: proc(r: Rect) -> [2]f32 {
	return {r.x + r.w / 2, r.y + r.h / 2}
}

@(private = "file")
click :: proc(h: ^Hud, v: ^Viewer, g: ^core.Graph, l: Hud_Layout, r: Rect) {
	p := center(r)
	hud_update(h, v, g, l, {pos = p, down = true, pressed = true})
	hud_update(h, v, g, l, {pos = p, released = true})
}

@(test)
test_hud_buttons :: proc(t: ^testing.T) {
	g := hud_graph()
	v: Viewer
	defer viewer_destroy(&v)
	testing.expect_value(t, viewer_init(&v, &g, core.Entity_Node{node = 0}), nil)
	h: Hud
	hud_init(&h)
	l := hud_layout({0, 0, 1280, 720})

	click(&h, &v, &g, l, l.mirror)
	testing.expect(t, v.mirror)
	click(&h, &v, &g, l, l.swap)
	testing.expect(t, v.swap)
	click(&h, &v, &g, l, l.loop)
	testing.expect(t, !v.loop)
	click(&h, &v, &g, l, l.speed_up)
	testing.expect_value(t, v.speed_index, DEFAULT_SPEED_INDEX + 1)

	// at rest the play button plays the selected transition, then toggles pause
	click(&h, &v, &g, l, l.play)
	_, playing := v.playing.?
	testing.expect(t, playing && !v.paused)
	click(&h, &v, &g, l, l.play)
	testing.expect(t, v.paused)
}

@(test)
test_hud_scrub :: proc(t: ^testing.T) {
	g := hud_graph()
	v: Viewer
	defer viewer_destroy(&v)
	testing.expect_value(t, viewer_init(&v, &g, core.Step{seq = 0}), nil)
	h: Hud
	hud_init(&h)
	l := hud_layout({0, 0, 1280, 720})
	mid := center(l.scrub)
	hud_update(&h, &v, &g, l, {pos = mid, down = true, pressed = true})
	testing.expect(t, v.scrubbing && v.paused)
	testing.expect(t, h.captures)
	hud_update(&h, &v, &g, l, {pos = {l.scrub.x + l.scrub.w + 300, mid.y}, down = true})
	testing.expect(t, v.scrubbing)
	testing.expect(t, hud_scrub_value(&v, &g) > 0.9)
	hud_update(&h, &v, &g, l, {pos = mid, released = true})
	testing.expect(t, !v.scrubbing && v.paused)
	testing.expect(t, !h.captures)
}

@(test)
test_hud_captures_mouse :: proc(t: ^testing.T) {
	h: Hud
	hud_init(&h)
	l := hud_layout({0, 0, 1280, 720})
	testing.expect(t, hud_captures_mouse(&h, l, center(l.play)))
	testing.expect(t, !hud_captures_mouse(&h, l, {640, 300}))
}

// Approved edit (plan #282): the coverage of every binding moved from the hint line to the help overlay
// (`help_sections`); the hint line is tested for the essentials and `F1/? help`.
@(test)
test_hud_hints_follow_bindings :: proc(t: ^testing.T) {
	s := hud_hints()
	for b in BINDINGS {
		if b.action in HINT_ACTIONS {
			testing.expect(t, strings.contains(s, ACTION_HINTS[b.action]), ACTION_HINTS[b.action])
		}
	}
	testing.expect(t, strings.contains(s, "Tab next"))
	testing.expect(t, strings.contains(s, "Esc back"))
	testing.expect(t, strings.has_suffix(s, "F1/? help"))
	testing.expect(t, !strings.contains(s, "V style"), "the rest lives in the help overlay")
	for b in BINDINGS {
		testing.expect(t, key_label(b.key) != "?")
	}
	// It fits the scene's width with the panel open (the narrowest it gets beside the scene), at ~8 px per glyph.
	tip := hud_layout(panel_layout(1280, 720, true).scene).tip
	testing.expect(t, f32(len(s)) * 8 < tip.w)
	testing.expect_value(t, HINT_ACTIONS & MODERN_ONLY_ACTIONS, bit_set[Action]{})
}

// A walk 0 → 1 → 2: the caption is the step playing now and the slider spans the whole walk.
@(test)
test_hud_multi_step_walk :: proc(t: ^testing.T) {
	g: core.Graph
	g.nodes = make([]core.Node, 3, context.temp_allocator)
	edge :: proc(desc: string, from, to: int) -> core.Edge {
		return {
			sequence = {
				description = slice.clone([]string{desc}, context.temp_allocator),
				positions = slice.clone(
					[]core.Position{shape(f64(from)), shape(f64(to))},
					context.temp_allocator,
				),
			},
			from = {node = from},
			to = {node = to},
		}
	}
	for &n, k in g.nodes {
		n.position = shape(f64(k))
	}
	g.edges = slice.clone(
		[]core.Edge{edge("first", 0, 1), edge("second", 1, 2)},
		context.temp_allocator,
	)
	g.nodes[0].outgoing = slice.clone([]core.Step{{0, false}}, context.temp_allocator)
	g.nodes[1].incoming = slice.clone([]core.Step{{0, false}}, context.temp_allocator)
	g.nodes[1].outgoing = slice.clone([]core.Step{{1, false}}, context.temp_allocator)
	g.nodes[2].incoming = slice.clone([]core.Step{{1, false}}, context.temp_allocator)
	v: Viewer
	defer viewer_destroy(&v)
	testing.expect_value(t, viewer_init(&v, &g, core.Entity_Node{0}), nil)
	testing.expect_value(t, viewer_goto(&v, &g, core.Entity_Node{2}), nil)
	testing.expect_value(t, hud_caption_text(&v, &g), "first")
	testing.expect(t, hud_scrub_value(&v, &g) < 0.5)
	for _ in 0 ..< 100 {
		if p, ok := v.playing.?; !ok || p.i == 1 {
			break
		}
		viewer_update(&v, &g, 0.01)
	}
	p, ok := v.playing.?
	testing.expect(t, ok && p.i == 1, "on the second step")
	testing.expect_value(t, hud_caption_text(&v, &g), "second")
	testing.expect(t, hud_scrub_value(&v, &g) >= 0.5, "the slider spans both steps")
}
