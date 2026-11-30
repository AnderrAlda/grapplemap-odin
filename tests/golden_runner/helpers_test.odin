package golden_runner

import "app:core"
import "app:render"
import "core:os"
import "core:testing"

// The pure parts of the runner: no GL, no raylib. The case builder needs the original's DB (the submodule), as the
// runner itself.

@(test)
compare_identical_is_zero :: proc(t: ^testing.T) {
	a := []u8{1, 2, 3, 4, 5, 6}
	d, err := compare_rgb(a, a, 2, 1)
	testing.expect_value(t, err, Compare_Error.None)
	testing.expect_value(t, d, Diff{})
}

@(test)
compare_one_channel_off :: proc(t: ^testing.T) {
	a := []u8{1, 2, 3, 4, 5, 6}
	b := []u8{1, 2, 3, 4, 5, 10}
	mask := make([]bool, 2)
	defer delete(mask)
	d, err := compare_rgb(a, b, 2, 1, mask)
	testing.expect_value(t, err, Compare_Error.None)
	testing.expect_value(t, d, Diff{differing = 1, max_delta = 4})
	testing.expect_value(t, mask[0], false)
	testing.expect_value(t, mask[1], true)
}

@(test)
compare_size_mismatch :: proc(t: ^testing.T) {
	_, err := compare_rgb([]u8{1, 2, 3}, []u8{1, 2, 3, 4, 5, 6}, 2, 1)
	testing.expect_value(t, err, Compare_Error.Size_Mismatch)
	_, err = compare_rgb(
		[]u8{1, 2, 3},
		[]u8{1, 2, 3},
		1,
		1,
		make([]bool, 2, context.temp_allocator),
	)
	testing.expect_value(t, err, Compare_Error.Size_Mismatch)
}

@(test)
diff_image_marks_and_fades :: proc(t: ^testing.T) {
	ours := []u8{0, 0, 0, 255, 255, 255}
	out := make([]u8, 6)
	defer delete(out)
	diff_image(ours, {true, false}, out)
	testing.expect_value(t, [3]u8{out[0], out[1], out[2]}, DIFF_MARK)
	testing.expect_value(t, [3]u8{out[3], out[4], out[5]}, [3]u8{255, 255, 255})
}

@(test)
golden_set_names_are_unique_file_names :: proc(t: ^testing.T) {
	for a, i in GOLDEN_SET {
		testing.expect(t, a.name != "", "empty case name")
		for b in GOLDEN_SET[i + 1:] {
			testing.expectf(t, a.name != b.name, "duplicate case name %q", a.name)
		}
		for ch in transmute([]u8)a.name {
			ok := ch == '-' || (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
			testing.expectf(t, ok, "case name %q: only [a-z0-9-]", a.name)
		}
	}
}

@(private = "file")
load_db :: proc(t: ^testing.T) -> (g: core.Graph, ok: bool) {
	data, rerr := os.read_entire_file(DB_PATH, context.allocator)
	if rerr != nil {
		testing.expectf(
			t,
			false,
			"cannot read %s (git submodule update --init): %v",
			DB_PATH,
			rerr,
		)
		return {}, false
	}
	defer delete(data)
	err: core.Error
	g, err = core.load_graph(data)
	free_all(context.temp_allocator)
	testing.expect_value(t, err, nil)
	return g, err == nil
}

@(test)
every_case_builds :: proc(t: ^testing.T) {
	g, ok := load_db(t)
	if !ok {
		return
	}
	defer core.graph_destroy(&g)
	for c in GOLDEN_SET {
		_, err := case_position(&g, c)
		testing.expectf(t, err == .None, "case %q: %v", c.name, err)
	}
}

@(test)
mid_case_differs_from_its_ends :: proc(t: ^testing.T) {
	g, ok := load_db(t)
	if !ok {
		return
	}
	defer core.graph_destroy(&g)
	mid := GOLDEN_SET[len(GOLDEN_SET) - 1]
	m, is_mid := mid.mid.?
	testing.expect(t, is_mid, "the last case is the mid-transition one")
	p, err := case_position(&g, mid)
	testing.expect_value(t, err, Case_Error.None)
	ps := g.edges[m.seq].sequence.positions
	testing.expect(
		t,
		p != render.image_position(ps[0], false, false),
		"mid differs from the first position",
	)
	testing.expect(
		t,
		p != render.image_position(ps[len(ps) - 1], false, false),
		"mid differs from the last position",
	)
}

@(test)
mid_case_asserts_its_edge :: proc(t: ^testing.T) {
	g, ok := load_db(t)
	if !ok {
		return
	}
	defer core.graph_destroy(&g)
	good := GOLDEN_SET[len(GOLDEN_SET) - 1].mid.?
	for bad in ([]Mid_Transition{{seq = good.seq, from_node = good.from_node + 1, positions = good.positions}, {seq = good.seq, from_node = good.from_node, positions = good.positions + 1}, {seq = len(g.edges), from_node = good.from_node, positions = good.positions}, {seq = -1, from_node = good.from_node, positions = good.positions}}) {
		_, err := case_position(&g, {name = "bad", mid = bad})
		testing.expectf(t, err == .Edge_Changed, "%v: %v", bad, err)
	}
}

@(test)
unknown_and_transition_entities :: proc(t: ^testing.T) {
	g, ok := load_db(t)
	if !ok {
		return
	}
	defer core.graph_destroy(&g)
	_, err := case_position(&g, {name = "x", entity = "no such position"})
	testing.expect_value(t, err, Case_Error.Unknown_Entity)
	_, err = case_position(&g, {name = "x", entity = "last-trans"})
	testing.expect_value(t, err, Case_Error.Not_A_Position)
}
