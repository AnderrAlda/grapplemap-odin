package ui

import "app:core"
import "core:slice"
import "core:testing"

@(private = "file")
graph_with :: proc(node_desc, edge_desc: []string) -> core.Graph {
	g: core.Graph
	g.nodes = make([]core.Node, 1, context.temp_allocator)
	g.nodes[0].description = node_desc
	g.edges = make([]core.Edge, 1, context.temp_allocator)
	g.edges[0].sequence.description = edge_desc
	return g
}

@(test)
test_font_codepoints_ascii_only :: proc(t: ^testing.T) {
	g := graph_with({"plain"}, {"also plain"})
	cps := font_codepoints(&g, context.temp_allocator)
	// 95 printable ASCII + the ellipsis.
	testing.expect_value(t, len(cps), 96)
	testing.expect(t, slice.is_sorted(cps))
	testing.expect_value(t, cps[0], ' ')
	testing.expect(t, slice.contains(cps, ELLIPSIS))
}

@(test)
test_font_codepoints_non_ascii :: proc(t: ^testing.T) {
	g := graph_with({"¼ guard ‘x’"}, {"¾ ¼ ’"})
	cps := font_codepoints(&g, context.temp_allocator)
	for r in ([]rune{'¼', '¾', '‘', '’'}) {
		n := 0
		for c in cps {
			n += int(c == r)
		}
		testing.expectf(t, n == 1, "rune %v appears %d times", r, n)
	}
	testing.expect_value(t, len(cps), 96 + 4)
	testing.expect(t, slice.is_sorted(cps))
}
