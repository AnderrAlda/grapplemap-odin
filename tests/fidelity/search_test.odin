package fidelity

import "app:core"
import "core:testing"

// `core.search` and `core.refinements` over the real DB. The expected counts (and first results) were computed
// outside Odin by a throw-away Python script (in the PR bodies of #278: #288, #291) that reimplements the original's
// rules from src/search.js (`node_is_selected`, `trans_is_selected`, `trans_kinda_has_tag`, `tag_refines`,
// `on_substrs`) over GrappleMap.txt; only the edge ends came from `core.load_graph`, checked against the oracle in
// graph_test.odin (and spot-checked by the script against graph.ndjson).

@(private = "file")
Search_Case :: struct {
	text:             string,
	include, exclude: []string,
	nodes, steps:     int,
	first_nodes:      []int,
	first_steps:      []int,
}

@(test)
test_search_db :: proc(t: ^testing.T) {
	g, ok := shared_graph(t)
	if !ok {
		return
	}
	idx, err := core.search_index_build(g)
	if !testing.expectf(t, err == nil, "search_index_build: %v", err) {
		return
	}
	defer core.search_index_destroy(&idx)
	testing.expect_value(t, len(idx.tags), 161)

	cases := []Search_Case {
		{nodes = 601, steps = 1485, first_nodes = {0, 1, 2}, first_steps = {0, 1, 2}},
		{
			text = "guard",
			nodes = 156,
			steps = 335,
			first_nodes = {4, 7, 10},
			first_steps = {16, 17, 18},
		},
		{
			include = {"side_control"},
			nodes = 46,
			steps = 45,
			first_nodes = {0, 1, 17},
			first_steps = {0, 1, 5},
		},
		{
			include = {"side_control"},
			exclude = {"bottom_supine"},
			nodes = 19,
			steps = 22,
			first_nodes = {17, 50, 51},
			first_steps = {236, 246, 259},
		},
		{
			text = "half guard",
			nodes = 55,
			steps = 92,
			first_nodes = {10, 19, 36},
			first_steps = {147, 148, 149},
		},
		{
			text = "GUARD pass",
			exclude = {"mount"},
			nodes = 9,
			steps = 112,
			first_nodes = {35, 41, 77},
			first_steps = {19, 72, 131},
		},
	}
	for c in cases {
		q, known := make_query(t, &idx, c.text, c.include, c.exclude)
		if !known {
			continue
		}
		nodes, steps, serr := core.search(&idx, q, context.temp_allocator)
		if !testing.expectf(t, serr == nil, "search(%v): %v", c, serr) {
			continue
		}
		testing.expectf(
			t,
			len(nodes) == c.nodes && len(steps) == c.steps,
			"%v: %d nodes, %d steps",
			c,
			len(nodes),
			len(steps),
		)
		for want, k in c.first_nodes {
			testing.expectf(t, k < len(nodes) && nodes[k] == want, "%v: nodes[%d]", c, k)
		}
		for want, k in c.first_steps {
			testing.expectf(t, k < len(steps) && steps[k] == want, "%v: steps[%d]", c, k)
		}
	}
}

@(private = "file")
Refinements_Case :: struct {
	text:             string,
	include, exclude: []string,
	count:            int, // tags offered
	first, last:      core.Refinement,
}

@(test)
test_search_refinements_db :: proc(t: ^testing.T) {
	g, ok := shared_graph(t)
	if !ok {
		return
	}
	idx, err := core.search_index_build(g)
	if !testing.expectf(t, err == nil, "search_index_build: %v", err) {
		return
	}
	defer core.search_index_destroy(&idx)

	// Tags by id: 0 `50_50`, 5 `arm_triangle`, 156 `whizzer`, 158 `wrist_pin` (bytewise order of the 161 tags).
	cases := []Refinements_Case {
		{
			include = {"side_control"},
			count = 35,
			first = {tag = 5, keep_nodes = 1, drop_nodes = 45, keep_steps = 1, drop_steps = 44},
			last = {tag = 156, keep_nodes = 1, drop_nodes = 45, keep_steps = 0, drop_steps = 45},
		},
		{
			text = "GUARD pass",
			exclude = {"mount"},
			count = 37,
			first = {tag = 0, keep_nodes = 0, drop_nodes = 9, keep_steps = 2, drop_steps = 110},
			last = {tag = 158, keep_nodes = 0, drop_nodes = 9, keep_steps = 1, drop_steps = 111},
		},
	}
	for c in cases {
		q, known := make_query(t, &idx, c.text, c.include, c.exclude)
		if !known {
			continue
		}
		nodes, steps, serr := core.search(&idx, q, context.temp_allocator)
		if !testing.expectf(t, serr == nil, "search(%v): %v", c, serr) {
			continue
		}
		refs, rerr := core.refinements(&idx, q, nodes, steps, context.temp_allocator)
		if !testing.expectf(t, rerr == nil, "refinements(%v): %v", c, rerr) {
			continue
		}
		if !testing.expectf(t, len(refs) == c.count, "%v: %d refinements", c, len(refs)) {
			continue
		}
		testing.expectf(t, refs[0] == c.first, "%v: first %v", c, refs[0])
		testing.expectf(t, refs[len(refs) - 1] == c.last, "%v: last %v", c, refs[len(refs) - 1])
	}
}

// make_query resolves the tag names (in `context.temp_allocator`); every unknown name fails the test.
@(private = "file")
make_query :: proc(
	t: ^testing.T,
	idx: ^core.Search_Index,
	text: string,
	include, exclude: []string,
) -> (
	q: core.Search_Query,
	known: bool,
) {
	q = {
		text    = text,
		include = make([]core.Tag_Id, len(include), context.temp_allocator),
		exclude = make([]core.Tag_Id, len(exclude), context.temp_allocator),
	}
	known = true
	for name, k in include {
		id, found := core.tag_id(idx, name)
		known = testing.expectf(t, found, "tag %q", name) && known
		q.include[k] = id
	}
	for name, k in exclude {
		id, found := core.tag_id(idx, name)
		known = testing.expectf(t, found, "tag %q", name) && known
		q.exclude[k] = id
	}
	return q, known
}
