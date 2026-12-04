package core

import "core:mem"
import "core:mem/virtual"
import "core:slice"
import "core:testing"

// Search (search.odin, the original's src/search.js:273-350) over a hand-made graph built with `build`:
//
//   node 0 "Closed guard"   tags: guard bottom          gp(1)
//   node 1 "Échelle Mount"  tags: mount top             gp(3)
//   node 2 "Half guard"     tags: guard bottom half     gp(5)
//   node 3 (anonymous)                                  gp(7)
//   edge 0 "Knee cut"       tags: pass    0 → 2   (both ends guard and bottom)
//   edge 1 "Sweep"          (no tags)     0 → 1   (only one end guard)
//   edge 2 "Escape"         tags: guard   1 → 3   (own guard; anonymous end)
//
// Tag ids (bytewise order): bottom 0, guard 1, half 2, mount 3, pass 4, top 5.

@(private = "file")
gp :: proc(d: f64) -> (p: Position) {
	for j in Joint {
		k := f64(j)
		p[0][j] = {0.01 * k, 0.1 + 0.05 * k, 0.02 * k}
		p[1][j] = {d + 0.03 * k, 0.1 + 0.04 * k, -0.01 * k}
	}
	return
}

@(private = "file")
mk :: proc(desc: []string, ps: ..Position) -> Sequence {
	return {
		description = slice.clone(desc, context.temp_allocator),
		positions = slice.clone(ps, context.temp_allocator),
	}
}

@(private = "file")
fixture :: proc(t: ^testing.T, loc := #caller_location) -> (g: Graph, ok: bool) {
	seqs := []Sequence {
		mk({"Closed guard", "tags: guard bottom"}, gp(1)),
		mk({"Échelle Mount", "tags: mount top"}, gp(3)),
		mk({"Half guard", "tags: guard bottom half"}, gp(5)),
		mk({"Knee cut", "tags: pass"}, gp(1), gp(5)),
		mk({"Sweep"}, gp(1), gp(3)),
		mk({"Escape", "tags: guard"}, gp(3), gp(7)),
	}
	if !testing.expect_value(
		t,
		virtual.arena_init_growing(&g.arena),
		virtual.Allocator_Error.None,
		loc = loc,
	) {
		return {}, false
	}
	if err := build(&g, seqs); !testing.expectf(t, err == nil, "build: %v", err, loc = loc) {
		graph_destroy(&g)
		return {}, false
	}
	if !testing.expect_value(t, len(g.nodes), 4, loc = loc) ||
	   !testing.expect_value(t, g.named_count, 3, loc = loc) {
		graph_destroy(&g)
		return {}, false
	}
	return g, true
}

@(private = "file")
tid :: proc(idx: ^Search_Index, name: string) -> Tag_Id {
	id, ok := tag_id(idx, name)
	assert(ok, name)
	return id
}

// expect_search runs `search` and compares both result lists.
@(private = "file")
expect_search :: proc(
	t: ^testing.T,
	idx: ^Search_Index,
	q: Search_Query,
	want_nodes, want_steps: []int,
	loc := #caller_location,
) {
	nodes, steps, err := search(idx, q, context.temp_allocator)
	if !testing.expectf(t, err == nil, "search(%v): %v", q, err, loc = loc) {
		return
	}
	testing.expectf(
		t,
		slice.equal(nodes, want_nodes),
		"search(%v) nodes = %v, want %v",
		q,
		nodes,
		want_nodes,
		loc = loc,
	)
	testing.expectf(
		t,
		slice.equal(steps, want_steps),
		"search(%v) steps = %v, want %v",
		q,
		steps,
		want_steps,
		loc = loc,
	)
}

@(test)
test_search_index_tags :: proc(t: ^testing.T) {
	g, ok := fixture(t)
	if !ok {
		return
	}
	defer graph_destroy(&g)
	idx, err := search_index_build(&g)
	if !testing.expectf(t, err == nil, "build: %v", err) {
		return
	}
	defer search_index_destroy(&idx)

	want := []string{"bottom", "guard", "half", "mount", "pass", "top"}
	testing.expectf(t, slice.equal(idx.tags, want), "tags = %v, want %v", idx.tags, want)
	for name, i in want {
		id, found := tag_id(&idx, name)
		testing.expectf(t, found && id == Tag_Id(i), "tag_id(%q) = %v, %v", name, id, found)
	}
	_, found := tag_id(&idx, "guar")
	testing.expect(t, !found, "unknown tag")

	testing.expect_value(t, len(idx.nodes), 4)
	testing.expect_value(t, len(idx.edges), 3)
	testing.expectf(
		t,
		slice.equal(idx.nodes[2].tags, []Tag_Id{0, 1, 2}),
		"node 2 tags = %v",
		idx.nodes[2].tags,
	)
	testing.expectf(t, len(idx.nodes[3].tags) == 0, "anonymous node tags = %v", idx.nodes[3].tags)
	testing.expectf(
		t,
		slice.equal(idx.edges[0].tags, []Tag_Id{4}),
		"edge 0 tags = %v",
		idx.edges[0].tags,
	)
	testing.expectf(t, len(idx.edges[1].tags) == 0, "edge 1 tags = %v", idx.edges[1].tags)
	testing.expect_value(t, idx.edges[2].from, 1)
	testing.expect_value(t, idx.edges[2].to, 3)
}

@(test)
test_search_tags :: proc(t: ^testing.T) {
	g, ok := fixture(t)
	if !ok {
		return
	}
	defer graph_destroy(&g)
	idx, err := search_index_build(&g)
	if !testing.expectf(t, err == nil, "build: %v", err) {
		return
	}
	defer search_index_destroy(&idx)
	guard, bottom, half := tid(&idx, "guard"), tid(&idx, "bottom"), tid(&idx, "half")

	// Divergence 2: the anonymous node 3 is never a result.
	expect_search(t, &idx, {}, {0, 1, 2}, {0, 1, 2})
	// trans_kinda_has_tag: edge 0 by both ends, edge 2 by its own tag; edge 1 has only one end with it.
	expect_search(t, &idx, {include = {guard}}, {0, 2}, {0, 2})
	expect_search(t, &idx, {exclude = {guard}}, {1}, {1})
	expect_search(t, &idx, {include = {guard}, exclude = {half}}, {0}, {0, 2})
	// An end tag counts only when both ends have it: exclude drops edge 0, keeps edge 2 (anonymous end).
	expect_search(t, &idx, {include = {bottom}}, {0, 2}, {0})
	expect_search(t, &idx, {exclude = {bottom}}, {1}, {1, 2})
	expect_search(t, &idx, {include = {guard, half}}, {2}, {})
}

@(test)
test_search_text :: proc(t: ^testing.T) {
	g, ok := fixture(t)
	if !ok {
		return
	}
	defer graph_destroy(&g)
	idx, err := search_index_build(&g)
	if !testing.expectf(t, err == nil, "build: %v", err) {
		return
	}
	defer search_index_destroy(&idx)

	// Edge 0's ends both have `guard`, but substrings only look at the edge's own text and tags.
	expect_search(t, &idx, {text = "guard"}, {0, 2}, {2})
	expect_search(t, &idx, {text = "GUARD"}, {0, 2}, {2})
	expect_search(t, &idx, {text = "ÉCHELLE"}, {1}, {})
	expect_search(t, &idx, {text = "échelle mount"}, {1}, {})
	expect_search(t, &idx, {text = "half guard"}, {2}, {})
	expect_search(t, &idx, {text = "guard half"}, {2}, {})
	// Pieces may match different lines.
	expect_search(t, &idx, {text = "cut pass"}, {}, {0})
	expect_search(t, &idx, {text = "pass"}, {}, {0})
	expect_search(t, &idx, {text = "guard", include = {tid(&idx, "bottom")}}, {0, 2}, {})
	expect_search(t, &idx, {text = "nothing"}, {}, {})
}

// Divergence 1: the original's `split(' ')` yields empty pieces, which only reject entries without description or
// tags (anonymous nodes, already out); ours ignores them, so leading, trailing and repeated spaces change nothing.
@(test)
test_search_empty_pieces :: proc(t: ^testing.T) {
	g, ok := fixture(t)
	if !ok {
		return
	}
	defer graph_destroy(&g)
	idx, err := search_index_build(&g)
	if !testing.expectf(t, err == nil, "build: %v", err) {
		return
	}
	defer search_index_destroy(&idx)

	expect_search(t, &idx, {text = "guard "}, {0, 2}, {2})
	expect_search(t, &idx, {text = " guard"}, {0, 2}, {2})
	expect_search(t, &idx, {text = "half  guard"}, {2}, {})
	expect_search(t, &idx, {text = "   "}, {0, 1, 2}, {0, 1, 2})
	// Only ' ' splits (JS `split(' ')`): a tab is part of the piece.
	expect_search(t, &idx, {text = "half\tguard"}, {}, {})
}

@(test)
test_search_lower :: proc(t: ^testing.T) {
	cases := [][2]string {
		{"ABC xyz", "abc xyz"},
		{"ÉCHELLE", "échelle"},
		{"ÀÇÑÖØÞ", "àçñöøþ"},
		{"ĀĞŁŒŠŽ", "āğłœšž"},
		// JS gives "i̇" (U+0069 U+0307, two runes); the simple mapping gives one rune.
		{"İ", "i"},
		// JS lowers a final Σ to ς; the simple mapping always gives σ.
		{"ΟΔΟΣ", "οδοσ"},
		// Invalid UTF-8 bytes are kept as they are.
		{"A\xffB", "a\xffb"},
		{"", ""},
	}
	for c in cases {
		got, err := lower_text(c[0], context.temp_allocator)
		testing.expectf(
			t,
			err == nil && got == c[1],
			"lower_text(%q) = %q, %v; want %q",
			c[0],
			got,
			err,
			c[1],
		)
	}
}

@(private = "file")
expect_refinements :: proc(
	t: ^testing.T,
	idx: ^Search_Index,
	q: Search_Query,
	want: []Refinement,
	loc := #caller_location,
) {
	nodes, steps, err := search(idx, q, context.temp_allocator)
	if !testing.expectf(t, err == nil, "search: %v", err, loc = loc) {
		return
	}
	got, rerr := refinements(idx, q, nodes, steps, context.temp_allocator)
	testing.expectf(
		t,
		rerr == nil && slice.equal(got, want),
		"refinements(%v) = %v, %v; want %v",
		q,
		got,
		rerr,
		want,
		loc = loc,
	)
}

@(test)
test_search_refinements :: proc(t: ^testing.T) {
	g, ok := fixture(t)
	if !ok {
		return
	}
	defer graph_destroy(&g)
	idx, err := search_index_build(&g)
	if !testing.expectf(t, err == nil, "build: %v", err) {
		return
	}
	defer search_index_destroy(&idx)
	guard, mount := tid(&idx, "guard"), tid(&idx, "mount")

	expect_refinements(
		t,
		&idx,
		{},
		{
			{tag = 0, keep_nodes = 2, drop_nodes = 1, keep_steps = 1, drop_steps = 2},
			{tag = 1, keep_nodes = 2, drop_nodes = 1, keep_steps = 2, drop_steps = 1},
			{tag = 2, keep_nodes = 1, drop_nodes = 2, keep_steps = 0, drop_steps = 3},
			{tag = 3, keep_nodes = 1, drop_nodes = 2, keep_steps = 0, drop_steps = 3},
			{tag = 4, keep_nodes = 0, drop_nodes = 3, keep_steps = 1, drop_steps = 2},
			{tag = 5, keep_nodes = 1, drop_nodes = 2, keep_steps = 0, drop_steps = 3},
		},
	)
	// `guard` is in the query; `mount` and `top` split neither the nodes {0, 2} nor the steps {0, 2}.
	expect_refinements(
		t,
		&idx,
		{include = {guard}},
		{
			{tag = 0, keep_nodes = 2, drop_nodes = 0, keep_steps = 1, drop_steps = 1},
			{tag = 2, keep_nodes = 1, drop_nodes = 1, keep_steps = 0, drop_steps = 2},
			{tag = 4, keep_nodes = 0, drop_nodes = 2, keep_steps = 1, drop_steps = 1},
		},
	)
	// Query tags are filtered even when they would split: here `nodes`/`steps` are all results (not those of `q`),
	// which `guard` and `mount` both split; every other tag keeps its counts from the empty query.
	{
		all_nodes, all_steps, serr := search(&idx, {}, context.temp_allocator)
		if !testing.expectf(t, serr == nil, "search: %v", serr) {
			return
		}
		q := Search_Query {
			include = {guard},
			exclude = {mount},
		}
		got, rerr := refinements(&idx, q, all_nodes, all_steps, context.temp_allocator)
		want := []Refinement {
			{tag = 0, keep_nodes = 2, drop_nodes = 1, keep_steps = 1, drop_steps = 2},
			{tag = 2, keep_nodes = 1, drop_nodes = 2, keep_steps = 0, drop_steps = 3},
			{tag = 4, keep_nodes = 0, drop_nodes = 3, keep_steps = 1, drop_steps = 2},
			{tag = 5, keep_nodes = 1, drop_nodes = 2, keep_steps = 0, drop_steps = 3},
		}
		testing.expectf(
			t,
			rerr == nil && slice.equal(got, want),
			"query tags offered: %v, %v",
			got,
			rerr,
		)
	}
	// Nothing left to split: no refinement.
	expect_refinements(t, &idx, {text = "nothing"}, {})
}

@(private = "file")
Failing_Allocator :: struct {
	backing: mem.Allocator,
	fail_at: int,
	count:   int,
}

@(private = "file")
failing_allocator_proc :: proc(
	data: rawptr,
	mode: mem.Allocator_Mode,
	size, alignment: int,
	old_memory: rawptr,
	old_size: int,
	loc := #caller_location,
) -> (
	[]byte,
	mem.Allocator_Error,
) {
	f := (^Failing_Allocator)(data)
	#partial switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
		n := f.count
		f.count += 1
		if n == f.fail_at {
			return nil, .Out_Of_Memory
		}
	}
	return f.backing.procedure(f.backing.data, mode, size, alignment, old_memory, old_size, loc)
}

// Every allocation of build, search and refinements is made to fail in turn: each failure returns Out_Of_Memory
// and leaks nothing; once no allocation fails, everything succeeds and destroy frees it all.
@(test)
test_search_allocation_failures :: proc(t: ^testing.T) {
	g, ok := fixture(t)
	if !ok {
		return
	}
	defer graph_destroy(&g)
	q := Search_Query {
		text = "guard",
	}
	for fail_at := 0;; fail_at += 1 {
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, context.allocator)
		failer := Failing_Allocator {
			backing = mem.tracking_allocator(&track),
			fail_at = fail_at,
		}
		allocator := mem.Allocator{failing_allocator_proc, &failer}

		done := false
		idx, err := search_index_build(&g, allocator)
		if err == nil {
			nodes, steps: []int
			nodes, steps, err = search(&idx, q, allocator)
			if err == nil {
				refs: []Refinement
				refs, err = refinements(&idx, q, nodes, steps, allocator)
				if err == nil {
					done = true
					delete(refs, allocator)
				}
				delete(nodes, allocator)
				delete(steps, allocator)
			} else {
				testing.expectf(
					t,
					nodes == nil && steps == nil,
					"fail_at %d: search results on error",
					fail_at,
				)
			}
			search_index_destroy(&idx)
		}
		if !done {
			ae, is_alloc := err.(mem.Allocator_Error)
			testing.expectf(t, is_alloc && ae == .Out_Of_Memory, "fail_at %d: %v", fail_at, err)
		}
		testing.expectf(
			t,
			len(track.allocation_map) == 0,
			"fail_at %d: %d leaks",
			fail_at,
			len(track.allocation_map),
		)
		testing.expectf(t, len(track.bad_free_array) == 0, "fail_at %d: bad frees", fail_at)
		mem.tracking_allocator_destroy(&track)
		if done || fail_at > 100 {
			testing.expect(t, done, "never succeeded")
			break
		}
	}
}
