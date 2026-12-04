package core

import "core:mem/virtual"
import "core:slice"
import "core:testing"

// nodes_around and shortest_steps (neighbourhood.odin, src/graph_util.cpp:166-230). Graphs are hand-made with
// `build`: one named node per index (`n<k>`, so node k = index k), then the edges in the given order.

@(private = "file")
Edge_Spec :: struct {
	a, b:  int,
	bidir: bool,
	tap:   bool,
}

// Positions of different nodes are 5 m apart in head-to-head distance: never matched with each other.
@(private = "file")
NODE_GAP :: 5.0

@(private = "file")
node_names := [?]string{"n0", "n1", "n2", "n3", "n4", "n5", "n6", "n7", "n8", "n9"}

@(private = "file")
tap_desc := [1]string{"tap"}

@(private = "file")
plain_desc := [1]string{"t"}

@(private = "file")
make_graph :: proc(
	t: ^testing.T,
	node_count: int,
	edges: []Edge_Spec,
	loc := #caller_location,
) -> (
	g: Graph,
	ok: bool,
) {
	seqs := make([]Sequence, node_count + len(edges), context.temp_allocator)
	for k in 0 ..< node_count {
		seqs[k] = {
			description = node_names[k:k + 1],
			positions   = slice.clone(
				[]Position{gap_position(NODE_GAP * f64(k))},
				context.temp_allocator,
			),
		}
	}
	for e, i in edges {
		desc := e.tap ? tap_desc[:] : plain_desc[:]
		seqs[node_count + i] = {
			description   = desc,
			positions     = slice.clone(
				[]Position{gap_position(NODE_GAP * f64(e.a)), gap_position(NODE_GAP * f64(e.b))},
				context.temp_allocator,
			),
			bidirectional = e.bidir,
		}
	}
	if !testing.expect_value(
		t,
		virtual.arena_init_growing(&g.arena),
		virtual.Allocator_Error.None,
		loc = loc,
	) {
		return {}, false
	}
	err := build(&g, seqs)
	if !testing.expectf(t, err == nil, "build: %v", err, loc = loc) {
		graph_destroy(&g)
		return {}, false
	}
	// The graph must be what the spec says: node k is index k and edge i is sequence i.
	if !testing.expect_value(t, len(g.nodes), node_count, loc = loc) {
		graph_destroy(&g)
		return {}, false
	}
	return g, true
}

@(private = "file")
around :: proc(
	t: ^testing.T,
	g: ^Graph,
	seeds: []int,
	depth: int,
	no_tap: bool,
	want: []int,
	loc := #caller_location,
) {
	got, err := nodes_around(g, seeds, depth, no_tap)
	defer delete(got)
	if !testing.expectf(t, err == nil, "nodes_around: %v", err, loc = loc) {
		return
	}
	testing.expectf(
		t,
		slice.equal(got, want),
		"nodes_around(%v, depth %d) = %v, want %v",
		seeds,
		depth,
		got,
		want,
		loc = loc,
	)
}

@(private = "file")
CHAIN :: [?]Edge_Spec{{a = 0, b = 1}, {a = 1, b = 2}, {a = 2, b = 3}}

@(test)
test_around_chain_depths :: proc(t: ^testing.T) {
	edges := CHAIN
	g, g_ok := make_graph(t, 4, edges[:])
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	around(t, &g, {0}, 0, false, {})
	around(t, &g, {0}, 1, false, {1})
	around(t, &g, {0}, 2, false, {1, 2})
	around(t, &g, {0}, 3, false, {1, 2, 3})
	around(t, &g, {0}, 9, false, {1, 2, 3})
	around(t, &g, {1}, 1, false, {0, 2}) // seeds left out, ascending
	around(t, &g, {}, 2, false, {})
}

@(test)
test_around_two_seeds :: proc(t: ^testing.T) {
	edges := CHAIN
	g, g_ok := make_graph(t, 4, edges[:])
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	around(t, &g, {0, 3}, 1, false, {1, 2})
	around(t, &g, {3, 0}, 1, false, {1, 2})
}

@(test)
test_around_ignores_direction :: proc(t: ^testing.T) {
	// 2 -> 0 only: 2 is a neighbour of 0 although no edge leaves 0, and 0 of 2.
	g, g_ok := make_graph(t, 3, {{a = 2, b = 0}})
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	around(t, &g, {0}, 1, false, {2})
	around(t, &g, {2}, 1, false, {0})
}

@(test)
test_around_self_loop :: proc(t: ^testing.T) {
	g, g_ok := make_graph(t, 2, {{a = 0, b = 0}, {a = 0, b = 1}})
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	around(t, &g, {0}, 1, false, {1})
	around(t, &g, {0}, 2, false, {1})
}

@(test)
test_around_taps :: proc(t: ^testing.T) {
	// 0 -tap-> 1 -> 2, and 0 -> 3 -tap-> 2.
	g, g_ok := make_graph(
		t,
		4,
		{{a = 0, b = 1, tap = true}, {a = 1, b = 2}, {a = 0, b = 3}, {a = 3, b = 2, tap = true}},
	)
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	around(t, &g, {0}, 1, false, {1, 3})
	around(t, &g, {0}, 1, true, {3})
	around(t, &g, {0}, 2, false, {1, 2, 3})
	around(t, &g, {0}, 5, true, {3}) // 1 and 2 only through taps
}

@(test)
test_around_bidirectional_tap :: proc(t: ^testing.T) {
	// A bidirectional tap is skipped in both directions.
	g, g_ok := make_graph(t, 2, {{a = 0, b = 1, bidir = true, tap = true}})
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	around(t, &g, {0}, 1, true, {})
	around(t, &g, {1}, 1, true, {})
	around(t, &g, {1}, 1, false, {0})
}

@(test)
test_is_tap :: proc(t: ^testing.T) {
	e: Edge
	testing.expect(t, !is_tap(&e), "an empty description is not a tap")
	e.sequence.description = {"tap"}
	testing.expect(t, is_tap(&e))
	e.sequence.description = {"tap", "more"}
	testing.expect(t, is_tap(&e), "only the first line counts")
	e.sequence.description = {"x", "tap"}
	testing.expect(t, !is_tap(&e))
	e.sequence.description = {"Tap"}
	testing.expect(t, !is_tap(&e))
}

@(test)
test_around_empty_description_not_a_tap :: proc(t: ^testing.T) {
	g, g_ok := make_graph(t, 2, {{a = 0, b = 1, tap = true}})
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	around(t, &g, {0}, 1, true, {})
	g.edges[0].sequence.description = nil
	around(t, &g, {0}, 1, true, {1})
}

@(test)
test_around_out_of_range :: proc(t: ^testing.T) {
	edges := CHAIN
	g, g_ok := make_graph(t, 4, edges[:])
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	// Invalid seeds are ignored; negative depth does nothing.
	around(t, &g, {-1, 99, 0}, 1, false, {1})
	around(t, &g, {0}, -3, false, {})
}

@(private = "file")
steps_ok :: proc(
	t: ^testing.T,
	g: ^Graph,
	from, to, max_steps: int,
	want: []Step,
	loc := #caller_location,
) {
	got, ok, err := shortest_steps(g, from, to, max_steps)
	defer delete(got)
	if !testing.expectf(t, err == nil, "shortest_steps: %v", err, loc = loc) {
		return
	}
	if !testing.expectf(
		t,
		ok,
		"shortest_steps(%d -> %d, max %d): no path",
		from,
		to,
		max_steps,
		loc = loc,
	) {
		return
	}
	testing.expectf(
		t,
		slice.equal(got, want),
		"shortest_steps(%d -> %d) = %v, want %v",
		from,
		to,
		got,
		want,
		loc = loc,
	)
}

@(private = "file")
steps_none :: proc(t: ^testing.T, g: ^Graph, from, to, max_steps: int, loc := #caller_location) {
	got, ok, err := shortest_steps(g, from, to, max_steps)
	defer delete(got)
	testing.expect(t, err == nil, "shortest_steps failed", loc = loc)
	testing.expectf(
		t,
		!ok,
		"shortest_steps(%d -> %d, max %d) = %v, want no path",
		from,
		to,
		max_steps,
		got,
		loc = loc,
	)
	testing.expect(t, got == nil, "no path is a nil slice", loc = loc)
}

@(test)
test_steps_lengths :: proc(t: ^testing.T) {
	edges := CHAIN
	g, g_ok := make_graph(t, 4, edges[:])
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	steps_ok(t, &g, 0, 1, 5, {{0, false}})
	steps_ok(t, &g, 0, 2, 5, {{0, false}, {1, false}})
	steps_ok(t, &g, 0, 3, 5, {{0, false}, {1, false}, {2, false}})
}

@(test)
test_steps_same_node :: proc(t: ^testing.T) {
	edges := CHAIN
	g, g_ok := make_graph(t, 4, edges[:])
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	steps_ok(t, &g, 2, 2, 0, {})
	steps_ok(t, &g, 2, 2, 5, {})
}

@(test)
test_steps_unreachable_and_too_long :: proc(t: ^testing.T) {
	edges := CHAIN
	g, g_ok := make_graph(t, 5, edges[:])
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	steps_none(t, &g, 0, 4, 9)
	steps_none(t, &g, 0, 3, 2)
	steps_none(t, &g, 0, 3, 0)
	steps_none(t, &g, 0, 3, -1)
	steps_ok(t, &g, 0, 3, 3, {{0, false}, {1, false}, {2, false}})
}

@(test)
test_steps_one_way_never_backwards :: proc(t: ^testing.T) {
	g, g_ok := make_graph(t, 2, {{a = 1, b = 0}})
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	steps_ok(t, &g, 1, 0, 3, {{0, false}})
	steps_none(t, &g, 0, 1, 3)
}

@(test)
test_steps_bidirectional_both_ways :: proc(t: ^testing.T) {
	g, g_ok := make_graph(t, 2, {{a = 0, b = 1, bidir = true}})
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	steps_ok(t, &g, 0, 1, 3, {{0, false}})
	steps_ok(t, &g, 1, 0, 3, {{0, true}})
}

@(test)
test_steps_taps_are_walkable :: proc(t: ^testing.T) {
	g, g_ok := make_graph(t, 2, {{a = 0, b = 1, tap = true}})
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	steps_ok(t, &g, 0, 1, 3, {{0, false}})
}

@(test)
test_steps_tie_order :: proc(t: ^testing.T) {
	// Two paths of length 2 from 0 to 3: via 1 (edges 0, 1) and via 2 (edges 2, 3). 0's outgoing lists edge 0
	// before edge 2, so the path through 1 wins.
	g, g_ok := make_graph(t, 4, {{a = 0, b = 1}, {a = 1, b = 3}, {a = 0, b = 2}, {a = 2, b = 3}})
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	steps_ok(t, &g, 0, 3, 5, {{0, false}, {1, false}})
	// Swapped declaration order: the other path wins.
	g2, g2_ok := make_graph(t, 4, {{a = 0, b = 2}, {a = 2, b = 3}, {a = 0, b = 1}, {a = 1, b = 3}})
	if !g2_ok {
		return
	}
	defer graph_destroy(&g2)
	steps_ok(t, &g2, 0, 3, 5, {{0, false}, {1, false}})
	// A shorter path declared later beats a longer one declared earlier.
	g3, g3_ok := make_graph(t, 3, {{a = 0, b = 1}, {a = 1, b = 2}, {a = 0, b = 2}})
	if !g3_ok {
		return
	}
	defer graph_destroy(&g3)
	steps_ok(t, &g3, 0, 2, 5, {{2, false}})
}

@(test)
test_steps_out_of_range :: proc(t: ^testing.T) {
	edges := CHAIN
	g, g_ok := make_graph(t, 4, edges[:])
	if !g_ok {
		return
	}
	defer graph_destroy(&g)
	steps_none(t, &g, -1, 1, 5)
	steps_none(t, &g, 0, 4, 5)
	steps_none(t, &g, 99, 99, 5)
}

// ends_of: the nodes a step starts and ends at.
@(private = "file")
ends_of :: proc(g: ^Graph, s: Step) -> (start, exit: int) {
	a, b := step_ends(g, s)
	return a.node, b.node
}

// brute_force_distance: the length of the shortest walk a -> b over `outgoing`, by exhaustive DFS up to `limit`
// steps; -1 if there is none.
@(private = "file")
brute_force_distance :: proc(g: ^Graph, a, b, limit: int) -> int {
	if a == b {
		return 0
	}
	if limit == 0 {
		return -1
	}
	best := -1
	for s in g.nodes[a].outgoing {
		_, next := ends_of(g, s)
		d := brute_force_distance(g, next, b, limit - 1)
		if d >= 0 && (best < 0 || d + 1 < best) {
			best = d + 1
		}
	}
	return best
}

@(test)
test_steps_property_matches_brute_force :: proc(t: ^testing.T) {
	// Deterministic pseudo-random graphs: mixed one-way, bidirectional, tap, self-loop and parallel edges.
	NODES :: 7
	for seed in 0 ..< 6 {
		state := u32(seed * 2654435761 + 12345)
		specs := make([]Edge_Spec, 6 + seed * 2, context.temp_allocator)
		for &e in specs {
			state = state * 1664525 + 1013904223
			e.a = int((state >> 16) % NODES)
			state = state * 1664525 + 1013904223
			e.b = int((state >> 16) % NODES)
			state = state * 1664525 + 1013904223
			e.bidir = (state >> 16) % 3 == 0
			e.tap = (state >> 20) % 4 == 0
		}
		g, g_ok := make_graph(t, NODES, specs)
		if !g_ok {
			continue
		}
		defer graph_destroy(&g)
		for a in 0 ..< NODES {
			for b in 0 ..< NODES {
				for limit in 0 ..= 4 {
					want := brute_force_distance(&g, a, b, limit)
					got, ok, err := shortest_steps(&g, a, b, limit)
					defer delete(got)
					if !testing.expect(t, err == nil, "shortest_steps failed") {
						return
					}
					if !testing.expectf(
						t,
						ok == (want >= 0),
						"seed %d %d->%d max %d: ok %v, brute force %d",
						seed,
						a,
						b,
						limit,
						ok,
						want,
					) {
						continue
					}
					if !ok {
						continue
					}
					testing.expectf(
						t,
						len(got) == want,
						"seed %d %d->%d max %d: %d steps, shortest is %d",
						seed,
						a,
						b,
						limit,
						len(got),
						want,
					)
					// The path is a walk: first starts at a, each end is the next start, last ends at b.
					at := a
					for s in got {
						start, exit := ends_of(&g, s)
						testing.expectf(
							t,
							start == at,
							"seed %d %d->%d: step %v starts at %d, expected %d",
							seed,
							a,
							b,
							s,
							start,
							at,
						)
						at = exit
					}
					testing.expectf(t, at == b, "seed %d %d->%d: path ends at %d", seed, a, b, at)
				}
			}
		}
	}
}
