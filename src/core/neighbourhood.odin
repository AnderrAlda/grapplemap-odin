package core

import "core:slice"

// Neighbourhood queries for the mini-map and the walk-to-here path of phase 5 (docs/specs/phase-5-ux.md):
// `nodes_around` is the original's (src/graph_util.cpp:166-230); `shortest_steps` has no original counterpart.

// is_tap is `is_tap(Sequence)` (src/graph_util.cpp:174-177): the first description line is "tap". Divergence: the
// original reads `description.front()` of a possibly empty vector (UB); an empty description is not a tap here. Our
// parser never produces one.
is_tap :: proc(e: ^Edge) -> bool {
	return len(e.sequence.description) != 0 && e.sequence.description[0] == "tap"
}

// connected is `connected(g, a, b, no_tap)` (src/graph_util.cpp:179-195): `a` is linked to `b` by a step that arrives
// at `a` and starts at `b`, or leaves `a` and ends at `b` (reverse steps of bidirectional edges included), in the
// original's order; with `no_tap`, tap edges do not count.
@(private = "file")
connected :: proc(g: ^Graph, a, b: int, no_tap: bool) -> bool {
	for s in g.nodes[a].incoming {
		if no_tap && is_tap(&g.edges[s.seq]) {
			continue
		}
		start, _ := step_ends(g, s)
		if start.node == b {
			return true
		}
	}
	for s in g.nodes[a].outgoing {
		if no_tap && is_tap(&g.edges[s.seq]) {
			continue
		}
		_, exit := step_ends(g, s)
		if exit.node == b {
			return true
		}
	}
	return false
}

// nodes_around is `nodes_around(g, nodes, depth, no_tap)` (src/graph_util.cpp:212-230): the nodes within `depth`
// edges of `seeds`, ignoring edge direction, seeds excluded, ascending (the original returns a `std::set`). Per
// level, every node is tested against the nodes known at the start of that level. With `no_tap`, tap edges are not
// followed. Seeds out of range are ignored; `depth <= 0` gives an empty result. The cost is O(depth · N · deg ·
// |known|) like the original: fine for depth 2 on the DB (~700 nodes). The result is in `allocator`; scratch in
// `context.temp_allocator`.
nodes_around :: proc(
	g: ^Graph,
	seeds: []int,
	depth: int,
	no_tap: bool,
	allocator := context.allocator,
) -> (
	result: []int,
	err: Error,
) {
	count := len(g.nodes)
	known := make([dynamic]int, context.temp_allocator) or_return
	is_known := make([]bool, count, context.temp_allocator) or_return
	for n in seeds {
		if n >= 0 && n < count && !is_known[n] {
			is_known[n] = true
			append(&known, n) or_return
		}
	}
	added := make([dynamic]int, allocator) or_return
	defer if err != nil {
		delete(added)
	}
	for _ in 0 ..< depth {
		prev := slice.clone(known[:], context.temp_allocator) or_return
		for n in 0 ..< count {
			if is_known[n] {
				continue
			}
			for p in prev {
				if connected(g, n, p, no_tap) {
					is_known[n] = true
					append(&known, n) or_return
					append(&added, n) or_return
					break
				}
			}
		}
	}
	// `added` grows level by level, each ascending: the final order is ascending only after a sort.
	slice.sort(added[:])
	return added[:], nil
}

// shortest_steps is a breadth-first search from `from` to `to` over each node's `outgoing` (which already holds the
// reverse steps of bidirectional edges; `incoming` is never followed), at most `max_steps` steps. The first parent
// to discover a node wins, so ties go to the earlier `outgoing` entry and the result is deterministic. Taps are
// walkable. `from == to` is `ok` with an empty path. No path within `max_steps`, or a node out of range, is
// `ok = false` and a nil `steps`. The result is in `allocator`; scratch in `context.temp_allocator`.
shortest_steps :: proc(
	g: ^Graph,
	from, to, max_steps: int,
	allocator := context.allocator,
) -> (
	steps: []Step,
	ok: bool,
	err: Error,
) {
	count := len(g.nodes)
	if from < 0 || from >= count || to < 0 || to >= count || max_steps < 0 {
		return nil, false, nil
	}
	if from == to {
		return make([]Step, 0, allocator) or_return, true, nil
	}
	Parent :: struct {
		node:  int,
		step:  Step,
		seen:  bool,
		depth: int,
	}
	parents := make([]Parent, count, context.temp_allocator) or_return
	queue := make([dynamic]int, context.temp_allocator) or_return
	parents[from] = {
		seen = true,
		node = -1,
	}
	append(&queue, from) or_return
	for head := 0; head < len(queue); head += 1 {
		n := queue[head]
		if parents[n].depth >= max_steps {
			continue
		}
		for s in g.nodes[n].outgoing {
			_, exit := step_ends(g, s)
			if parents[exit.node].seen {
				continue
			}
			parents[exit.node] = {
				node  = n,
				step  = s,
				seen  = true,
				depth = parents[n].depth + 1,
			}
			if exit.node == to {
				path := make([]Step, parents[to].depth, allocator) or_return
				for at, i := to, len(path) - 1; i >= 0; i -= 1 {
					path[i] = parents[at].step
					at = parents[at].node
				}
				return path, true, nil
			}
			append(&queue, exit.node) or_return
		}
	}
	return nil, false, nil
}
