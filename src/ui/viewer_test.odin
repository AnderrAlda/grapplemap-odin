package ui

import "app:core"
import "app:render"
import "core:slice"
import "core:testing"

// Hand-made graph: nodes A(0), B(1), C(2, isolated); edges e0 A→B, e1 B→A bidirectional, e2 A→A (self-loop).
// The incident lists are those of `compute_in_out` (src/core/graph.odin).
@(private = "file")
shape :: proc(dx: f64) -> (p: core.Position) {
	for j in core.Joint {
		k := f64(j)
		p[0][j] = {dx + 0.01 * k, 0.1 + 0.05 * k, 0.02 * k}
		p[1][j] = {dx + 0.6 + 0.03 * k, 0.1 + 0.04 * k, 0.3 - 0.01 * k}
	}
	return
}

@(private = "file")
edge :: proc(from, to: int, bidirectional: bool, a, b: f64) -> core.Edge {
	return {
		sequence = {
			description = slice.clone([]string{"e"}, context.temp_allocator),
			positions = slice.clone([]core.Position{shape(a), shape(b)}, context.temp_allocator),
			bidirectional = bidirectional,
		},
		from = {node = from},
		to = {node = to},
	}
}

@(private = "file")
steps :: proc(s: ..core.Step) -> []core.Step {
	return slice.clone(s, context.temp_allocator)
}

@(private = "file")
test_graph :: proc() -> core.Graph {
	g: core.Graph
	g.nodes = make([]core.Node, 3, context.temp_allocator)
	g.nodes[0].position = shape(0)
	g.nodes[1].position = shape(1)
	g.nodes[2].position = shape(5)
	g.edges = slice.clone(
		[]core.Edge{edge(0, 1, false, 0, 1), edge(1, 0, true, 1, 0), edge(0, 0, false, 0, 0)},
		context.temp_allocator,
	)
	// Reverse steps only for the bidirectional e1 (as `compute_in_out`).
	g.nodes[0].outgoing = steps({0, false}, {1, true}, {2, false})
	g.nodes[0].incoming = steps({1, false}, {2, false})
	g.nodes[1].outgoing = steps({1, false})
	g.nodes[1].incoming = steps({0, false}, {1, true})
	return g
}

@(private = "file")
bits :: proc(p: core.Position) -> [size_of(core.Position) / 8]u64 {
	return transmute([size_of(core.Position) / 8]u64)p
}

@(test)
test_options :: proc(t: ^testing.T) {
	g := test_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	want := []core.Step{{0, false}, {1, true}, {2, false}, {1, false}}
	testing.expect(t, slice.equal(v.options[:], want), "outgoing, then deduped incoming")
	viewer_apply(&v, &g, .Prev_Transition)
	testing.expect_value(t, v.selected, 3)
	viewer_apply(&v, &g, .Next_Transition)
	testing.expect_value(t, v.selected, 0)

	// B: both directions of the bidirectional edge, the plain incoming step.
	b: Viewer
	testing.expect(t, viewer_init(&b, &g, core.Entity_Node{1}) == nil)
	defer viewer_destroy(&b)
	testing.expect(t, slice.equal(b.options[:], []core.Step{{1, false}, {0, false}, {1, true}}))
	viewer_apply(&b, &g, .Back)
	testing.expect_value(t, b.node.node, 1) // Esc before any Enter does nothing

	w: Viewer
	testing.expect(t, viewer_init(&w, &g, core.Entity_Node{2}) == nil)
	defer viewer_destroy(&w)
	testing.expect_value(t, len(w.options), 0)
	viewer_apply(&w, &g, .Next_Transition)
	viewer_apply(&w, &g, .Play_Selected)
	testing.expect(t, w.playing == nil)
}

@(test)
test_play_arrive_back :: proc(t: ^testing.T) {
	g := test_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	viewer_apply(&v, &g, .Toggle_Loop)
	testing.expect(t, viewer_apply(&v, &g, .Play_Selected) == nil)
	p, ok := v.playing.?
	testing.expect(t, ok && raw_data(p.path) == raw_data(v.path[:]), "path borrows the viewer's")
	viewer_update(&v, &g, 10)
	viewer_update(&v, &g, 10)
	testing.expect_value(t, v.node.node, 0)
	p2, _ := v.playing.?
	testing.expect(t, p2.at_end, "holds the end, never arrives by itself")
	viewer_apply(&v, &g, .Arrive)
	want := core.step_exit(&g, v.path[0])
	testing.expect_value(t, v.node.node, 1)
	testing.expect(t, v.node == want)
	testing.expect(t, v.playing == nil)
	viewer_apply(&v, &g, .Back)
	testing.expect_value(t, v.node.node, 0)
}

@(test)
test_init_step :: proc(t: ^testing.T) {
	g := test_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Step{0, true}) == nil)
	defer viewer_destroy(&v)
	testing.expect_value(t, v.node.node, 1)
	viewer_apply(&v, &g, .Arrive)
	testing.expect_value(t, v.node.node, 0)
	viewer_apply(&v, &g, .Back)
	testing.expect_value(t, v.node.node, 1)
}

@(test)
test_speed_and_loop :: proc(t: ^testing.T) {
	g := test_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	for _ in 0 ..< 10 {
		viewer_apply(&v, &g, .Speed_Up)
	}
	testing.expect_value(t, SPEEDS[v.speed_index], 2.0)
	for _ in 0 ..< 10 {
		viewer_apply(&v, &g, .Speed_Down)
	}
	testing.expect_value(t, SPEEDS[v.speed_index], 0.25)
	viewer_apply(&v, &g, .Speed_Up)
	viewer_apply(&v, &g, .Speed_Up) // 1x
	viewer_apply(&v, &g, .Play_Selected)
	viewer_apply(&v, &g, .Toggle_Loop)
	p, _ := v.playing.?
	testing.expect(t, !p.loop)
}

@(test)
test_paused_scrub_mirror_swap :: proc(t: ^testing.T) {
	g := test_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	viewer_apply(&v, &g, .Play_Selected)
	viewer_update(&v, &g, 0.05) // first frame snaps
	viewer_apply(&v, &g, .Toggle_Play)
	p, _ := v.playing.?
	before := p
	got := viewer_update(&v, &g, 0.5)
	p, _ = v.playing.?
	testing.expect(
		t,
		p.segment == before.segment && p.how_far == before.how_far && p.wait == before.wait,
		"paused: no progress",
	)
	testing.expect(t, bits(got) == bits(core.timed_at(&p, &g)), "paused: chaser bypassed")

	viewer_scrub_begin(&v)
	viewer_scrub(&v, &g, 0.1)
	p, _ = v.playing.?
	testing.expect(t, abs(core.timed_elapsed(&p, &g) - 0.1) < 1e-12)
	plain := viewer_update(&v, &g, 0.5)
	viewer_scrub_end(&v)
	v.mirror, v.swap = true, true
	both := viewer_update(&v, &g, 0.5)
	testing.expect(t, bits(both) == bits(core.swap_players(core.mirror(plain))))
}

@(test)
test_sampling_order_and_chaser :: proc(t: ^testing.T) {
	g := test_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	viewer_apply(&v, &g, .Play_Selected)
	p, _ := v.playing.?
	start := core.timed_at(&p, &g)
	first := viewer_update(&v, &g, 5)
	testing.expect(
		t,
		bits(first) == bits(start),
		"first frame: target sampled before progress, chaser snapped",
	)
	p, _ = v.playing.?
	target := core.timed_at(&p, &g)
	second := viewer_update(&v, &g, 1.0 / 60)
	testing.expect(
		t,
		bits(second) == bits(core.chase(first, target, 1.0 / 60)),
		"later frames chase",
	)
}

@(test)
test_loop_resets_and_elapsed_uses_speed :: proc(t: ^testing.T) {
	g := test_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	viewer_apply(&v, &g, .Speed_Up) // 1.5x
	viewer_apply(&v, &g, .Play_Selected)
	viewer_update(&v, &g, 0.1)
	p, _ := v.playing.?
	want := 0.1 * 1.5
	testing.expect(t, abs(core.timed_elapsed(&p, &g) - want) < 1e-12, "progress gets dt * speed")
	for _ in 0 ..< 2 {
		viewer_update(&v, &g, 10)
	}
	p, _ = v.playing.?
	testing.expect(t, v.loop && !p.at_end, "looping restarts after the end")
}

@(test)
test_toggle_style :: proc(t: ^testing.T) {
	g := test_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	viewer_apply(&v, &g, .Play_Selected)
	v.mirror, v.swap = true, true
	_, playing := v.playing.?

	// Unavailable: forced to the reference path, the toggle does nothing.
	viewer_set_style(&v, .Modern, false)
	testing.expect_value(t, v.style, render.Render_Style.Reference)
	viewer_apply(&v, &g, .Toggle_Style)
	testing.expect_value(t, v.style, render.Render_Style.Reference)

	viewer_set_style(&v, .Modern, true)
	testing.expect_value(t, v.style, render.Render_Style.Modern)
	viewer_apply(&v, &g, .Toggle_Style)
	testing.expect_value(t, v.style, render.Render_Style.Reference)
	viewer_apply(&v, &g, .Toggle_Style)
	testing.expect_value(t, v.style, render.Render_Style.Modern)
	_, still_playing := v.playing.?
	testing.expect(t, still_playing == playing && v.mirror && v.swap && !v.paused)
}

@(test)
test_cycle_theme :: proc(t: ^testing.T) {
	g := test_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	testing.expect_value(t, v.theme, render.Theme_Id.Night)

	// Unavailable modern path: the key does nothing.
	viewer_set_style(&v, .Modern, false)
	viewer_apply(&v, &g, .Cycle_Theme)
	testing.expect_value(t, v.theme, render.Theme_Id.Night)

	viewer_set_style(&v, .Modern, true)
	viewer_apply(&v, &g, .Play_Selected)
	v.mirror, v.swap = true, true
	_, playing := v.playing.?
	speed := v.speed_index
	want := [?]render.Theme_Id{.Day, .Classic, .Night}
	for w in want {
		viewer_apply(&v, &g, .Cycle_Theme)
		testing.expect_value(t, v.theme, w)
	}
	_, still_playing := v.playing.?
	testing.expect(t, still_playing == playing && v.mirror && v.swap && !v.paused)
	testing.expect_value(t, v.speed_index, speed)
	testing.expect_value(t, v.style, render.Render_Style.Modern)

	// Paused, it still cycles.
	viewer_apply(&v, &g, .Toggle_Play)
	testing.expect(t, v.paused)
	viewer_apply(&v, &g, .Cycle_Theme)
	testing.expect_value(t, v.theme, render.Theme_Id.Day)
	testing.expect(t, v.paused)
}

@(test)
test_cycle_ghost :: proc(t: ^testing.T) {
	g := test_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	testing.expect_value(t, v.ghost, render.Ghost.None)

	// Unavailable modern path: the key does nothing.
	viewer_set_style(&v, .Modern, false)
	viewer_apply(&v, &g, .Cycle_Ghost)
	testing.expect_value(t, v.ghost, render.Ghost.None)

	viewer_set_style(&v, .Modern, true)
	viewer_apply(&v, &g, .Play_Selected)
	_, playing := v.playing.?
	want := [?]render.Ghost{.Player_0, .Player_1, .None}
	for w in want {
		viewer_apply(&v, &g, .Cycle_Ghost)
		testing.expect_value(t, v.ghost, w)
	}
	_, still_playing := v.playing.?
	testing.expect(t, still_playing == playing && !v.paused && !v.mirror && !v.swap)
	testing.expect_value(t, v.theme, render.Theme_Id.Night)
	testing.expect_value(t, v.style, render.Render_Style.Modern)
}

@(test)
test_enum_next :: proc(t: ^testing.T) {
	// Declaration order, wrapping; no assumption that the values are 0..n-1.
	Holey :: enum {
		A = 3,
		B = 10,
		C = -1,
	}
	testing.expect_value(t, enum_next(Holey.A), Holey.B)
	testing.expect_value(t, enum_next(Holey.B), Holey.C)
	testing.expect_value(t, enum_next(Holey.C), Holey.A)
	testing.expect_value(t, enum_next(render.Theme_Id.Classic), render.Theme_Id.Night)
}

@(test)
test_ghost_follows_colour :: proc(t: ^testing.T) {
	// End to end, for every swap × mirror: the slot `viewer_ghost_slot` names holds the body drawn in the ghost's
	// colour (sdf_scene_build), and with swap on that body is the other athlete.
	g := test_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	viewer_set_style(&v, .Modern, true)
	theme := render.THEMES[.Night]
	colour := [render.Ghost]int {
		.None     = -1,
		.Player_0 = 0,
		.Player_1 = 1,
	}
	base := viewer_update(&v, &g, 0) // neither mirror nor swap
	scene: render.Sdf_Scene
	for swap in ([]bool{false, true}) {
		for mirror in ([]bool{false, true}) {
			v.swap, v.mirror = swap, mirror
			shown := viewer_update(&v, &g, 0)
			render.sdf_scene_build(shown, theme, &scene)
			want := core.mirror(base) if mirror else base
			for ghost in ([]render.Ghost{.Player_0, .Player_1}) {
				v.ghost = ghost
				slot, ok := render.ghost_player(viewer_ghost_slot(&v))
				testing.expect(t, ok)
				c := colour[ghost]
				for prim in scene.prims[slot][:scene.count[slot]] {
					testing.expect_value(t, prim.color, theme.players[c])
				}
				athlete := 1 - c if swap else c
				testing.expectf(
					t,
					shown[slot] == want[athlete],
					"ghost %v swap %v mirror %v: slot %d is not athlete %d",
					ghost,
					swap,
					mirror,
					slot,
					athlete,
				)
			}
		}
	}
}
