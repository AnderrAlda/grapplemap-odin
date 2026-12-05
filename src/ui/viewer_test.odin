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

// Chain graph for walks (plan #283): nodes 0..5 in a line, edge k = k → k+1 (one segment, 0.2 s), node 6 isolated.
// Each edge end has its own stored reorientation (an x offset), so a walk that reused stored orientations instead of
// connecting each step from the previous exit would show a jump between steps.
@(private = "file")
CHAIN_NODES :: 7

@(private = "file")
chain_graph :: proc() -> core.Graph {
	g: core.Graph
	g.nodes = make([]core.Node, CHAIN_NODES, context.temp_allocator)
	for &n, k in g.nodes {
		n.position = shape(f64(k))
	}
	g.edges = make([]core.Edge, CHAIN_NODES - 2, context.temp_allocator)
	for &e, k in g.edges {
		from := core.Reoriented_Node {
			node = k,
			reorientation = {reorientation = {offset = {0.25 * f64(k + 1), 0, 0}}},
		}
		to := core.Reoriented_Node {
			node = k + 1,
			reorientation = {reorientation = {offset = {-0.5 * f64(k + 1), 0, 0.1}}},
		}
		e = {
			sequence = {
				description = slice.clone([]string{"e"}, context.temp_allocator),
				positions = slice.clone(
					[]core.Position {
						core.reorient(from.reorientation, g.nodes[k].position),
						core.reorient(to.reorientation, g.nodes[k + 1].position),
					},
					context.temp_allocator,
				),
			},
			from = from,
			to = to,
		}
		g.nodes[k].outgoing = steps({k, false})
		g.nodes[k + 1].incoming = steps({k, false})
	}
	return g
}

// run plays until the walk (and anything else) stops walking, at most `frames` frames of 50 ms.
@(private = "file")
run_walk :: proc(v: ^Viewer, g: ^core.Graph, frames := 100) {
	for _ in 0 ..< frames {
		if !v.walking {
			return
		}
		viewer_update(v, g, 0.05)
	}
}

// close: equal up to rounding (the reorientations add offsets).
@(private = "file")
close :: proc(a, b: core.Position) -> bool {
	for pl in 0 ..< 2 {
		for j in core.Joint {
			d := a[pl][j] - b[pl][j]
			if abs(d.x) > 1e-9 || abs(d.y) > 1e-9 || abs(d.z) > 1e-9 {
				return false
			}
		}
	}
	return true
}

@(test)
test_walk_lengths :: proc(t: ^testing.T) {
	g := chain_graph()
	for target in ([]int{1, 2, 4}) {
		v: Viewer
		testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
		defer viewer_destroy(&v)
		start := core.reorient(v.node.reorientation, g.nodes[0].position)
		testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{target}) == nil)
		p, ok := v.playing.?
		testing.expect(t, ok && v.walking && !p.loop, "a walk never loops")
		testing.expect_value(t, v.path_len, target)
		testing.expect(t, raw_data(p.path) == raw_data(v.path[:]) && len(p.path) == target)
		testing.expect(t, v.shown_before.node == 0)
		// Consecutive steps join: each starts where the previous one ends, from the start node's pose.
		ps := g.edges[0].sequence.positions
		testing.expect(t, close(core.reorient(v.path[0].reorientation, ps[0]), start))
		for i in 1 ..< target {
			prev := g.edges[v.path[i - 1].step.seq].sequence.positions
			next := g.edges[v.path[i].step.seq].sequence.positions
			testing.expectf(
				t,
				close(
					core.reorient(v.path[i - 1].reorientation, prev[1]),
					core.reorient(v.path[i].reorientation, next[0]),
				),
				"walk to %d: step %d does not start where step %d ends",
				target,
				i,
				i - 1,
			)
		}
		want := core.step_exit(&g, v.path[target - 1])
		run_walk(&v, &g)
		testing.expect(t, !v.walking && v.playing == nil, "arrives on its own")
		testing.expect(t, v.node == want)
		testing.expect_value(
			t,
			len(v.options),
			len(g.nodes[target].outgoing) + len(g.nodes[target].incoming),
		)
	}
}

@(test)
test_walk_far_or_unreachable_jumps :: proc(t: ^testing.T) {
	g := chain_graph()
	for target in ([]int{5, 6}) {
		v: Viewer
		testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
		defer viewer_destroy(&v)
		viewer_set_style(&v, .Modern, true)
		viewer_apply(&v, &g, .Toggle_Style)
		viewer_apply(&v, &g, .Toggle_Mirror)
		viewer_apply(&v, &g, .Toggle_Swap)
		viewer_apply(&v, &g, .Speed_Up)
		viewer_apply(&v, &g, .Toggle_Loop)
		viewer_apply(&v, &g, .Cycle_Theme)
		viewer_apply(&v, &g, .Cycle_Ghost)
		viewer_update(&v, &g, 0.05)
		if target == 6 {
			// From a paused step: it completes first (at node 1), then the jump.
			viewer_apply(&v, &g, .Play_Selected)
			viewer_update(&v, &g, 0.05)
			viewer_apply(&v, &g, .Toggle_Play)
			testing.expect(t, v.paused)
		}
		testing.expect(t, v.chaser_valid)
		testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{target}) == nil)
		testing.expectf(
			t,
			v.node == core.Reoriented_Node{node = target},
			"%d: stored orientation",
			target,
		)
		testing.expect(t, v.shown_before == v.node)
		testing.expect(t, v.playing == nil && !v.walking && v.pending == nil)
		testing.expect(t, !v.paused && !v.scrubbing && !v.chaser_valid, "no glide across the mat")
		testing.expect(t, v.mirror && v.swap && !v.loop)
		testing.expect_value(t, v.speed_index, DEFAULT_SPEED_INDEX + 1)
		testing.expect_value(t, v.style, render.Render_Style.Reference)
		testing.expect_value(t, v.theme, render.Theme_Id.Day)
		testing.expect_value(t, v.ghost, render.Ghost.Player_0)
		testing.expect_value(
			t,
			len(v.options),
			len(g.nodes[target].outgoing) + len(g.nodes[target].incoming),
		)
	}
}

@(test)
test_goto_current_node_and_errors :: proc(t: ^testing.T) {
	g := chain_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{2}) == nil)
	defer viewer_destroy(&v)
	viewer_update(&v, &g, 0.05)
	before := v.node
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{2}) == nil)
	testing.expect(
		t,
		v.node == before && v.playing == nil && v.chaser_valid,
		"the current node: nothing",
	)
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{CHAIN_NODES}) != nil)
	testing.expect(t, viewer_goto(&v, &g, core.Step{len(g.edges), false}) != nil)
	testing.expect(t, viewer_goto(&v, &g, nil) != nil)
	testing.expect(
		t,
		v.node == before && v.playing == nil && v.chaser_valid,
		"an error changes nothing",
	)
}

@(test)
test_goto_transition :: proc(t: ^testing.T) {
	g := chain_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)

	// At the current node: it just plays, as Enter plays it.
	testing.expect(t, viewer_goto(&v, &g, core.Step{0, false}) == nil)
	p, ok := v.playing.?
	testing.expect(
		t,
		ok && !v.walking && p.loop == v.loop && v.path[0].step == core.Step{0, false},
	)
	testing.expect(t, v.node.node == 0)

	// Two steps away (edge 3 starts at node 3, reached from node 1 after completing edge 0): walk, then play it.
	testing.expect(t, viewer_goto(&v, &g, core.Step{3, false}) == nil)
	testing.expect(t, v.walking && v.path_len == 2 && v.pending != nil && v.shown_before.node == 1)
	run_walk(&v, &g)
	p, ok = v.playing.?
	testing.expect(
		t,
		ok && !v.walking && v.pending == nil && p.loop,
		"the target plays as Enter plays it",
	)
	testing.expect_value(t, v.node.node, 3)
	testing.expect(t, v.path_len == 1 && v.path[0].step == core.Step{3, false})
	testing.expect(t, v.options[v.selected] == core.Step{3, false})
	testing.expect(t, v.chaser_valid, "arrival keeps the chaser: the pose is continuous")
	viewer_apply(&v, &g, .Back)
	testing.expect_value(t, v.node.node, 3)

	// Unreachable (the chain is one-way): jump to its start node, then play.
	testing.expect(t, viewer_init_again(&v, &g, 5))
	testing.expect(t, viewer_goto(&v, &g, core.Step{0, false}) == nil)
	testing.expect(
		t,
		!v.walking && v.node == g.edges[0].from && v.path[0].step == core.Step{0, false},
	)
	testing.expect(
		t,
		v.shown_before == g.edges[0].from && v.options[v.selected] == core.Step{0, false},
	)
}

// viewer_init_again resets `v` to node `n` (it must be destroyed first: `viewer_init` zeroes it).
@(private = "file")
viewer_init_again :: proc(v: ^Viewer, g: ^core.Graph, n: int) -> bool {
	viewer_destroy(v)
	return viewer_init(v, g, core.Entity_Node{n}) == nil
}

@(test)
test_walk_ignores_loop :: proc(t: ^testing.T) {
	g := chain_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	testing.expect(t, v.loop)
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{2}) == nil)
	viewer_apply(&v, &g, .Toggle_Loop)
	viewer_apply(&v, &g, .Toggle_Loop)
	p, _ := v.playing.?
	testing.expect(t, v.loop && !p.loop, "L toggles `loop` but a walk never loops")
	run_walk(&v, &g)
	testing.expect(t, v.node.node == 2 && v.playing == nil)
}

// into_step plays until the walk is on step `i`.
@(private = "file")
into_step :: proc(v: ^Viewer, g: ^core.Graph, i: int) -> bool {
	for _ in 0 ..< 100 {
		if p, ok := v.playing.?; ok && p.i == i && !p.at_end {
			return true
		}
		viewer_update(v, g, 0.05)
	}
	return false
}

@(test)
test_interrupt_walk :: proc(t: ^testing.T) {
	g := chain_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)

	// N: the end of the current step; the rest of the walk and the pending transition dropped.
	testing.expect(t, viewer_goto(&v, &g, core.Step{4, false}) == nil)
	testing.expect(t, v.walking && v.path_len == 4 && v.pending != nil)
	testing.expect(t, into_step(&v, &g, 1))
	want := core.step_exit(&g, v.path[1])
	viewer_apply(&v, &g, .Arrive)
	testing.expect(t, v.node == want && v.node.node == 2)
	testing.expect(t, v.playing == nil && !v.walking && v.pending == nil)

	// Esc: back to the walk's start node.
	start := v.node
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{5}) == nil)
	testing.expect(t, into_step(&v, &g, 2))
	viewer_apply(&v, &g, .Back)
	testing.expect(t, v.node == start && v.playing == nil && !v.walking)

	// A new goto: completes the current step, then walks on from there.
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{5}) == nil)
	testing.expect(t, into_step(&v, &g, 1))
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{5}) == nil)
	testing.expect(t, v.walking && v.path_len == 1 && v.shown_before.node == 4)
	run_walk(&v, &g)
	testing.expect_value(t, v.node.node, 5)

	// Enter during a walk plays the selected option of the walk's start node, ending the walk.
	testing.expect(t, viewer_init_again(&v, &g, 0))
	testing.expect(t, viewer_goto(&v, &g, core.Step{3, false}) == nil)
	viewer_apply(&v, &g, .Play_Selected)
	p, _ := v.playing.?
	testing.expect(
		t,
		!v.walking && v.pending == nil && p.loop && v.path[0].step == core.Step{0, false},
	)
}

@(test)
test_walk_speedup :: proc(t: ^testing.T) {
	g := chain_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	viewer_apply(&v, &g, .Speed_Down) // 0.5x
	viewer_apply(&v, &g, .Play_Selected)
	viewer_update(&v, &g, 0.1)
	p, _ := v.playing.?
	testing.expect(
		t,
		abs(core.timed_elapsed(&p, &g) - 0.1 * 0.5) < 1e-12,
		"a single step: no speed-up",
	)
	viewer_apply(&v, &g, .Back)
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{2}) == nil)
	viewer_update(&v, &g, 0.1)
	p, _ = v.playing.?
	testing.expect(
		t,
		abs(core.timed_elapsed(&p, &g) - 0.1 * 0.5 * WALK_SPEEDUP) < 1e-12,
		"a walk: sped up",
	)
}

@(test)
test_preview :: proc(t: ^testing.T) {
	g := chain_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	viewer_apply(&v, &g, .Play_Selected)
	viewer_update(&v, &g, 0.02)
	live, _ := v.playing.?
	before := core.timed_elapsed(&live, &g)

	// A node: its stored pose, mirrored and swapped like the scene; the live step goes on underneath.
	v.mirror, v.swap = true, true
	testing.expect(t, viewer_set_preview(&v, &g, core.Entity_Node{3}) == nil)
	got := viewer_update(&v, &g, 0.05)
	testing.expect(t, bits(got) == bits(core.swap_players(core.mirror(g.nodes[3].position))))
	live, _ = v.playing.?
	testing.expect(t, core.timed_elapsed(&live, &g) > before, "the live playback advanced")
	testing.expect(t, v.node.node == 0)
	v.mirror, v.swap = false, false

	// A step: its own looping playback at the current speed; setting it again keeps it going.
	testing.expect(t, viewer_set_preview(&v, &g, core.Step{2, false}) == nil)
	pp, ok := v.preview_playing.?
	testing.expect(t, ok && pp.loop && raw_data(pp.path) == raw_data(v.preview_path[:]))
	want := core.timed_at(&pp, &g)
	testing.expect(t, bits(viewer_update(&v, &g, 0.05)) == bits(want))
	testing.expect(t, viewer_set_preview(&v, &g, core.Step{2, false}) == nil)
	pp, _ = v.preview_playing.?
	testing.expect(t, abs(core.timed_elapsed(&pp, &g) - 0.05) < 1e-12, "not restarted")
	testing.expect(t, viewer_set_preview(&v, &g, core.Entity_Node{CHAIN_NODES}) != nil)
	testing.expect(
		t,
		v.preview == core.Named_Entity(core.Step{2, false}),
		"an error changes nothing",
	)

	// Cleared: the live state, whose chaser kept tracking the live target (no glide back).
	chaser := v.chaser
	live, _ = v.playing.?
	target := core.timed_at(&live, &g)
	testing.expect(t, viewer_set_preview(&v, &g, nil) == nil)
	testing.expect(t, v.preview == nil && v.preview_playing == nil)
	got = viewer_update(&v, &g, 0.05)
	testing.expect(t, bits(got) == bits(core.chase(chaser, target, 0.05)))
	testing.expect(t, v.node.node == 0)
}

@(test)
test_walk_arrival_chaser :: proc(t: ^testing.T) {
	g := chain_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)

	// A walk that ends in its first frame still snaps the chaser (no glide from a stale pose).
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{1}) == nil)
	p, _ := v.playing.?
	start := core.timed_at(&p, &g)
	viewer_update(&v, &g, 1)
	testing.expect(t, !v.walking && v.node.node == 1)
	testing.expect(t, bits(v.chaser) == bits(start), "snapped to the walk's first target")

	// A later arrival chases on: no snap to the arrival pose.
	testing.expect(t, viewer_goto(&v, &g, core.Step{2, false}) == nil)
	viewer_update(&v, &g, 0.01)
	dt := 0.03
	arrived := false
	for _ in 0 ..< 1000 {
		if !v.walking {
			break
		}
		prev := v.chaser
		p, _ = v.playing.?
		target := core.timed_at(&p, &g)
		viewer_update(&v, &g, dt)
		if !v.walking {
			arrived = true
			testing.expect(
				t,
				bits(v.chaser) == bits(core.chase(prev, target, dt)),
				"arrival keeps chasing",
			)
		}
	}
	testing.expect(t, arrived, "the walk arrives in a later frame")
	testing.expect(t, v.node.node == 2 && v.path[0].step == core.Step{2, false})
}

@(test)
test_goto_error_mid_walk :: proc(t: ^testing.T) {
	g := chain_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{3}) == nil)
	testing.expect(t, into_step(&v, &g, 1))
	before, _ := v.playing.?
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{CHAIN_NODES}) != nil)
	after, ok := v.playing.?
	testing.expect(
		t,
		ok && v.walking && v.node.node == 0,
		"an invalid target does not complete the step",
	)
	testing.expect(
		t,
		after.i == before.i && after.how_far == before.how_far && after.segment == before.segment,
	)
}

// history_nodes: the entries' node indices.
@(private = "file")
history_nodes :: proc(v: ^Viewer) -> []int {
	out := make([]int, len(v.history.entries), context.temp_allocator)
	for e, i in v.history.entries {
		out[i] = e.node
	}
	return out
}

@(test)
test_history_push_back_forward_truncate :: proc(t: ^testing.T) {
	g := chain_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	testing.expect(t, slice.equal(history_nodes(&v), []int{0}), "init pushes the start node")

	// The walk's arrival, then N after a single step (a looping step pushes only on N).
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{1}) == nil)
	run_walk(&v, &g)
	at_1 := v.node
	testing.expect(t, viewer_goto(&v, &g, core.Step{1, false}) == nil)
	viewer_update(&v, &g, 5)
	testing.expect(t, slice.equal(history_nodes(&v), []int{0, 1}), "a looping step does not push")
	viewer_apply(&v, &g, .Arrive)
	testing.expect(t, slice.equal(history_nodes(&v), []int{0, 1, 2}))
	testing.expect_value(t, v.history.cursor, 2)
	viewer_apply(&v, &g, .Back)
	testing.expect(
		t,
		v.node.node == 1 && len(v.history.entries) == 3,
		"Esc leaves the history alone",
	)

	// Back and forward jump (entry's orientation, no push); at either end nothing.
	viewer_update(&v, &g, 0.05)
	viewer_apply(&v, &g, .History_Back)
	testing.expect(t, v.node == at_1 && v.history.cursor == 1 && len(v.history.entries) == 3)
	testing.expect(t, v.playing == nil && !v.chaser_valid, "a jump: no glide")
	viewer_apply(&v, &g, .History_Back)
	viewer_apply(&v, &g, .History_Back)
	testing.expect(t, v.node.node == 0 && v.history.cursor == 0)
	viewer_apply(&v, &g, .History_Forward)
	testing.expect(t, v.node == at_1 && v.history.cursor == 1)

	// A push from the middle truncates the forward entries; a jump of `viewer_goto` pushes.
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{6}) == nil)
	testing.expect(t, slice.equal(history_nodes(&v), []int{0, 1, 6}))
	testing.expect_value(t, v.history.cursor, 2)
	viewer_apply(&v, &g, .History_Forward)
	testing.expect(t, v.node.node == 6 && v.history.cursor == 2)
}

@(test)
test_history_cap :: proc(t: ^testing.T) {
	g := test_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	// A, then B, A, B, … : 301 entries in all, the last 200 kept, so the first kept one is the 102nd (B).
	for k in 0 ..< 300 {
		s := core.Step{0, false} if k % 2 == 0 else core.Step{1, false}
		testing.expect(t, viewer_goto(&v, &g, s) == nil)
		viewer_apply(&v, &g, .Arrive)
	}
	testing.expect_value(t, len(v.history.entries), HISTORY_MAX)
	testing.expect_value(t, v.history.cursor, HISTORY_MAX - 1)
	testing.expect(
		t,
		v.history.entries[0].node == 1 && v.history.entries[HISTORY_MAX - 1].node == 0,
	)
}

@(test)
test_history_during_walk :: proc(t: ^testing.T) {
	g := chain_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{1}) == nil)
	run_walk(&v, &g)

	// At the end of the history forward does nothing: the walk goes on.
	testing.expect(t, viewer_goto(&v, &g, core.Step{3, false}) == nil)
	testing.expect(t, into_step(&v, &g, 1))
	viewer_apply(&v, &g, .History_Forward)
	testing.expect(t, v.walking && v.pending != nil)

	// Back from a walk 1 → 4 (then t3): the entry before 1, not 1 (ADR 0009 d9); no push, forward entries kept.
	viewer_apply(&v, &g, .History_Back)
	testing.expect(t, v.node.node == 0 && v.history.cursor == 0)
	testing.expect(t, v.playing == nil && !v.walking && v.pending == nil)
	testing.expect(t, slice.equal(history_nodes(&v), []int{0, 1}))
	viewer_apply(&v, &g, .History_Forward)
	testing.expect(t, v.node.node == 1 && v.history.cursor == 1)
}

@(test)
test_history_current_entry :: proc(t: ^testing.T) {
	g := chain_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{0}) == nil)
	defer viewer_destroy(&v)
	testing.expect(t, viewer_goto(&v, &g, core.Entity_Node{1}) == nil)
	run_walk(&v, &g)
	at_1 := v.node
	viewer_update(&v, &g, 0.05)

	// At rest: nothing (the chaser is not reset).
	testing.expect(t, viewer_history_jump(&v, &g, 1) == nil)
	testing.expect(t, v.node == at_1 && v.chaser_valid)
	testing.expect(
		t,
		viewer_history_jump(&v, &g, 2) == nil && viewer_history_jump(&v, &g, -1) == nil,
	)
	testing.expect(t, v.node == at_1 && v.chaser_valid, "outside the history: nothing")

	// During a walk or a step: cancelled, back to the entry, nothing pushed (plan #283 decision 7).
	for target in ([]core.Named_Entity{core.Entity_Node{3}, core.Step{1, false}}) {
		testing.expect(t, viewer_goto(&v, &g, target) == nil)
		viewer_update(&v, &g, 0.05)
		testing.expect(t, viewer_history_jump(&v, &g, 1) == nil)
		testing.expect(t, v.node == at_1 && v.playing == nil && !v.walking)
		testing.expect(t, slice.equal(history_nodes(&v), []int{0, 1}))
	}

	// After Esc went back from the current entry, it returns to it.
	viewer_apply(&v, &g, .Play_Selected)
	viewer_apply(&v, &g, .Arrive)
	viewer_apply(&v, &g, .Back)
	testing.expect(t, v.node == at_1 && v.history.cursor == 2)
	testing.expect(t, viewer_history_jump(&v, &g, 2) == nil)
	testing.expect(t, v.node.node == 2)
}

@(test)
test_goto_rejects_reversed_one_way_step :: proc(t: ^testing.T) {
	g := chain_graph()
	v: Viewer
	testing.expect(t, viewer_init(&v, &g, core.Entity_Node{1}) == nil)
	defer viewer_destroy(&v)
	testing.expect(t, viewer_goto(&v, &g, core.Step{0, true}) != nil)
	testing.expect(t, viewer_set_preview(&v, &g, core.Step{0, true}) != nil)
	testing.expect(t, v.node.node == 1 && v.playing == nil && v.preview == nil)
}
