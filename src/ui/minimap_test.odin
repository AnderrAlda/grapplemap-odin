package ui

import "app:core"
import "core:slice"
import "core:testing"

// The synthetic star's leaf count: at least the DB's largest neighbourhood (120 nodes at p265; plan decision 3).
@(private = "file")
MINIMAP_TEST_STAR_LEAVES :: 120

// A link of a synthetic graph: `from → to`, optionally bidirectional or a tap.
@(private = "file")
Link :: struct {
	from, to: int,
	both:     bool,
	tap:      bool,
}

// mm_graph builds a graph of `n` nodes with the given links, filling `incoming`/`outgoing` like `core.build` (reverse
// steps of bidirectional edges included). Positions are irrelevant to the mini-map. All in the temp allocator.
@(private = "file")
mm_graph :: proc(n: int, links: []Link) -> core.Graph {
	g: core.Graph
	g.nodes = make([]core.Node, n, context.temp_allocator)
	g.edges = make([]core.Edge, len(links), context.temp_allocator)
	incoming := make([][dynamic]core.Step, n, context.temp_allocator)
	outgoing := make([][dynamic]core.Step, n, context.temp_allocator)
	for &l in incoming {
		l = make([dynamic]core.Step, context.temp_allocator)
	}
	for &l in outgoing {
		l = make([dynamic]core.Step, context.temp_allocator)
	}
	for k, i in links {
		desc := "tap" if k.tap else "go"
		g.edges[i] = {
			sequence = {
				description = slice.clone([]string{desc}, context.temp_allocator),
				bidirectional = k.both,
			},
			from = {node = k.from},
			to = {node = k.to},
		}
		append(&outgoing[k.from], core.Step{i, false})
		append(&incoming[k.to], core.Step{i, false})
		if k.both {
			append(&outgoing[k.to], core.Step{i, true})
			append(&incoming[k.from], core.Step{i, true})
		}
	}
	for i in 0 ..< n {
		g.nodes[i].incoming = incoming[i][:]
		g.nodes[i].outgoing = outgoing[i][:]
	}
	return g
}

@(private = "file")
star :: proc(leaves: int) -> core.Graph {
	links := make([]Link, leaves, context.temp_allocator)
	for i in 0 ..< leaves {
		links[i] = {
			from = 0,
			to   = i + 1,
		}
	}
	return mm_graph(leaves + 1, links)
}

@(private = "file")
chain :: proc(n: int) -> core.Graph {
	links := make([]Link, n - 1, context.temp_allocator)
	for i in 0 ..< n - 1 {
		links[i] = {
			from = i,
			to   = i + 1,
		}
	}
	return mm_graph(n, links)
}

@(private = "file")
clique :: proc(n: int) -> core.Graph {
	links := make([dynamic]Link, context.temp_allocator)
	for a in 0 ..< n {
		for b in a + 1 ..< n {
			append(&links, Link{from = a, to = b})
		}
	}
	return mm_graph(n, links[:])
}

// fixture30 is a 30-node graph with hubs, chains, bidirectional edges, taps and self-loops, built from a fixed
// pattern so that its neighbourhoods vary in size and shape.
@(private = "file")
fixture30 :: proc() -> core.Graph {
	N :: 30
	links := make([dynamic]Link, context.temp_allocator)
	for i in 0 ..< N {
		append(&links, Link{from = i, to = (i + 1) % N})
		if i % 3 == 0 {
			append(&links, Link{from = i, to = (i * 7 + 5) % N, both = true})
		}
		if i % 5 == 0 {
			append(&links, Link{from = (i * 11 + 3) % N, to = i, tap = i % 10 == 0})
		}
		if i % 4 == 0 {
			append(&links, Link{from = 0, to = i})
		}
	}
	append(&links, Link{from = 7, to = 7})
	return mm_graph(N, links[:])
}

@(private = "file")
check_layout :: proc(t: ^testing.T, mm: ^Minimap, centre: int, loc := #caller_location) {
	testing.expect_value(t, mm.nodes[0], centre, loc = loc)
	half := f64(MINIMAP_SIZE) / 2
	testing.expect_value(t, mm.pos[0], [2]f64{half, half}, loc = loc)
	for p in mm.pos {
		ok :=
			p.x >= MINIMAP_MARGIN &&
			p.x <= MINIMAP_SIZE - MINIMAP_MARGIN &&
			p.y >= MINIMAP_MARGIN &&
			p.y <= MINIMAP_SIZE - MINIMAP_MARGIN
		testing.expectf(t, ok, "node at %v outside the box", p, loc = loc)
	}
	for a in 0 ..< len(mm.pos) {
		for b in a + 1 ..< len(mm.pos) {
			d := mm.pos[a] - mm.pos[b]
			d2 := d.x * d.x + d.y * d.y
			testing.expectf(
				t,
				d2 >= MINIMAP_MIN_GAP * MINIMAP_MIN_GAP,
				"nodes %d and %d of centre %d are %v apart",
				mm.nodes[a],
				mm.nodes[b],
				centre,
				d2,
				loc = loc,
			)
		}
	}
}

@(test)
test_minimap_shapes_fit_and_keep_gap :: proc(t: ^testing.T) {
	graphs := [?]core.Graph {
		star(MINIMAP_TEST_STAR_LEAVES),
		chain(12),
		clique(12),
		mm_graph(1, nil),
	}
	centres := [?]int{0, 5, 3, 0}
	for &g, i in graphs {
		mm := minimap_init()
		defer minimap_destroy(&mm)
		testing.expect_value(t, minimap_relayout(&mm, &g, centres[i]), nil)
		check_layout(t, &mm, centres[i])
	}
	free_all(context.temp_allocator)
}

@(test)
test_minimap_property_every_centre :: proc(t: ^testing.T) {
	g := fixture30()
	mm := minimap_init()
	defer minimap_destroy(&mm)
	for c in 0 ..< len(g.nodes) {
		testing.expect_value(t, minimap_relayout(&mm, &g, c), nil)
		check_layout(t, &mm, c)
	}
	free_all(context.temp_allocator)
}

@(test)
test_minimap_deterministic :: proc(t: ^testing.T) {
	g := fixture30()
	a := minimap_init()
	defer minimap_destroy(&a)
	b := minimap_init()
	defer minimap_destroy(&b)
	for c in ([]int{0, 9, 21}) {
		testing.expect_value(t, minimap_relayout(&a, &g, c), nil)
		testing.expect_value(t, minimap_relayout(&b, &g, (c + 1) % 30), nil)
		testing.expect_value(t, minimap_relayout(&b, &g, c), nil)
		testing.expect(t, slice.equal(a.nodes, b.nodes))
		testing.expect_value(t, len(a.pos), len(b.pos))
		for p, i in a.pos {
			testing.expect(t, transmute([2]u64)p == transmute([2]u64)b.pos[i])
		}
	}
	free_all(context.temp_allocator)

	// The pure layout too.
	rings := []int{0, 1, 1, 2}
	links := [][2]int{{0, 1}, {0, 2}, {1, 3}}
	p, perr := minimap_force_layout(rings, links, 42)
	q, qerr := minimap_force_layout(rings, links, 42)
	testing.expect_value(t, perr, nil)
	testing.expect_value(t, qerr, nil)
	defer delete(p)
	defer delete(q)
	testing.expect_value(t, p[0], [2]f64{0, 0})
	for v, i in p {
		testing.expect(t, transmute([2]u64)v == transmute([2]u64)q[i])
	}
}

@(test)
test_minimap_alone :: proc(t: ^testing.T) {
	g := mm_graph(3, []Link{{from = 1, to = 2}})
	mm := minimap_init()
	defer minimap_destroy(&mm)
	testing.expect_value(t, minimap_relayout(&mm, &g, 0), nil)
	testing.expect(t, slice.equal(mm.nodes, []int{0}))
	testing.expect_value(t, len(mm.edges), 0)
	half := f64(MINIMAP_SIZE) / 2
	testing.expect_value(t, mm.pos[0], [2]f64{half, half})
	free_all(context.temp_allocator)
}

@(test)
test_minimap_node_and_edge_sets :: proc(t: ^testing.T) {
	// 0 → 1 → 2 → 3 (3 is out at depth 3); 0 ⇄ 4 bidirectional; 5 → 0 a tap (5 excluded); 4 → 6 against direction
	// (6 → 4) still in; 1 → 1 self-loop not drawn; 2 → 4 inside the set; 4 → 1 a tap with both ends inside (not drawn).
	g := mm_graph(
		7,
		[]Link {
			{from = 0, to = 1},
			{from = 1, to = 2},
			{from = 2, to = 3},
			{from = 0, to = 4, both = true},
			{from = 5, to = 0, tap = true},
			{from = 6, to = 4},
			{from = 1, to = 1},
			{from = 2, to = 4},
			{from = 4, to = 1, tap = true},
		},
	)
	mm := minimap_init()
	defer minimap_destroy(&mm)
	testing.expect_value(t, minimap_relayout(&mm, &g, 0), nil)
	// Centre first, then ring 1 ascending, then ring 2 ascending.
	testing.expect(t, slice.equal(mm.nodes, []int{0, 1, 4, 2, 6}))
	around, err := core.nodes_around(&g, {0}, MINIMAP_DEPTH, true, context.temp_allocator)
	testing.expect_value(t, err, nil)
	set := slice.clone(mm.nodes[1:], context.temp_allocator)
	slice.sort(set)
	testing.expect(t, slice.equal(set, around))

	// Edges as global (seq, from node, to node).
	testing.expect_value(t, len(mm.edges), 5)
	want := []Minimap_Edge {
		{seq = 0, a = 0, b = 1},
		{seq = 1, a = 1, b = 3},
		{seq = 3, a = 0, b = 2, both = true},
		{seq = 5, a = 4, b = 2},
		{seq = 7, a = 3, b = 2},
	}
	testing.expect(t, slice.equal(mm.edges, want))
	free_all(context.temp_allocator)
}

@(test)
test_minimap_relayout_only_on_centre_change :: proc(t: ^testing.T) {
	g := fixture30()
	mm := minimap_init()
	defer minimap_destroy(&mm)
	testing.expect_value(t, minimap_relayout(&mm, &g, 4), nil)
	nodes := raw_data(mm.nodes)
	testing.expect_value(t, minimap_relayout(&mm, &g, 4), nil)
	testing.expect(t, raw_data(mm.nodes) == nodes)
	testing.expect_value(t, mm.seen_centre, 4)
	testing.expect_value(t, minimap_relayout(&mm, &g, 5), nil)
	testing.expect_value(t, mm.seen_centre, 5)
	testing.expect_value(t, mm.nodes[0], 5)
	free_all(context.temp_allocator)
}

@(private = "file")
picking_map :: proc() -> Minimap {
	mm := minimap_init()
	mm.nodes = slice.clone([]int{10, 11, 12})
	mm.pos = slice.clone([][2]f64{{100, 100}, {150, 100}, {150 + 2 * MINIMAP_PICK_RADIUS, 100}})
	return mm
}

@(test)
test_minimap_pick :: proc(t: ^testing.T) {
	mm := picking_map()
	defer minimap_destroy(&mm)
	box := Rect{1000, 500, MINIMAP_SIZE, MINIMAP_SIZE}
	testing.expect_value(t, minimap_pick(&mm, box, {1100, 600}), 0)
	testing.expect_value(t, minimap_pick(&mm, box, {1102, 598}), 0)
	testing.expect_value(t, minimap_pick(&mm, box, {1100 + MINIMAP_PICK_RADIUS + 1, 600}), -1)
	// Midway between nodes 1 and 2: both at PICK_RADIUS, the lower index wins.
	testing.expect_value(t, minimap_pick(&mm, box, {1150 + MINIMAP_PICK_RADIUS, 600}), 1)
	testing.expect_value(t, minimap_pick(&mm, box, {1150 + MINIMAP_PICK_RADIUS + 1, 600}), 2)
	// Outside the box, even if near a node position mapped elsewhere.
	testing.expect_value(t, minimap_pick(&mm, Rect{1000, 500, 50, 50}, {1100, 600}), -1)
	testing.expect_value(t, minimap_pick(&mm, Rect{}, {100, 100}), -1)
	testing.expect_value(t, minimap_to_screen(box, mm.pos[0]), [2]f32{1100, 600})
}

@(test)
test_minimap_layout :: proc(t: ^testing.T) {
	_, shown := minimap_layout({0, 0, MINIMAP_MIN_SCREEN - 1, 800})
	testing.expect(t, !shown)
	box: Rect
	box, shown = minimap_layout({0, 0, 800, MINIMAP_MIN_SCREEN - 1})
	testing.expect(t, !shown)
	testing.expect_value(t, box, Rect{})

	for scene in ([]Rect{{0, 0, MINIMAP_MIN_SCREEN, MINIMAP_MIN_SCREEN}, {0, 0, 1280, 720}, {PANEL_WIDTH, 0, 1920 - PANEL_WIDTH, 1080}}) {
		box, shown = minimap_layout(scene)
		testing.expect(t, shown)
		testing.expect_value(t, box.w, MINIMAP_SIZE)
		testing.expect_value(t, box.h, MINIMAP_SIZE)
		testing.expect(t, box.x >= scene.x && box.x + box.w <= scene.x + scene.w)
		testing.expect(t, box.y >= scene.y && box.y + box.h <= scene.y + scene.h)
		testing.expect_value(t, box.x + box.w, scene.x + scene.w - HUD_PAD)
		h := hud_layout(scene)
		for r in ([]Rect{h.bar, h.tip, h.caption}) {
			overlap :=
				box.x < r.x + r.w &&
				r.x < box.x + box.w &&
				box.y < r.y + r.h &&
				r.y < box.y + box.h
			testing.expectf(t, !overlap, "mini-map %v overlaps %v", box, r)
		}
	}
}

@(test)
test_minimap_update :: proc(t: ^testing.T) {
	mm := picking_map()
	defer minimap_destroy(&mm)
	box := Rect{1000, 500, MINIMAP_SIZE, MINIMAP_SIZE}
	on := [2]f32{1150, 600}

	// Hover.
	goto := minimap_update(&mm, box, {pos = on})
	testing.expect(t, goto == nil)
	testing.expect_value(t, mm.hovered, 1)
	testing.expect(t, minimap_captures_mouse(&mm, box, on))

	// Click: press and release on the node.
	goto = minimap_update(&mm, box, {pos = on, down = true, pressed = true})
	testing.expect(t, goto == nil)
	testing.expect(t, mm.captures)
	goto = minimap_update(&mm, box, {pos = on, released = true})
	testing.expect_value(t, goto.?, core.Named_Entity(core.Entity_Node{11}))
	testing.expect(t, !mm.captures)

	// Click on the centre (index 0): nothing, even during a walk.
	centre := [2]f32{1100, 600}
	minimap_update(&mm, box, {pos = centre, down = true, pressed = true})
	goto = minimap_update(&mm, box, {pos = centre, released = true})
	testing.expect(t, goto == nil)
	testing.expect_value(t, mm.hovered, 0)

	// Click on empty space in the box.
	empty := [2]f32{1010, 510}
	minimap_update(&mm, box, {pos = empty, down = true, pressed = true})
	goto = minimap_update(&mm, box, {pos = empty, released = true})
	testing.expect(t, goto == nil)
	testing.expect_value(t, mm.hovered, -1)

	// Press on a node, release on another: nothing.
	minimap_update(&mm, box, {pos = on, down = true, pressed = true})
	goto = minimap_update(&mm, box, {pos = {1100, 600}, released = true})
	testing.expect(t, goto == nil)

	// A drag that started in the box keeps the mouse outside it until release.
	outside := [2]f32{10, 10}
	minimap_update(&mm, box, {pos = on, down = true, pressed = true})
	minimap_update(&mm, box, {pos = outside, down = true})
	testing.expect(t, minimap_captures_mouse(&mm, box, outside))
	minimap_update(&mm, box, {pos = outside, released = true})
	testing.expect(t, !minimap_captures_mouse(&mm, box, outside))

	// A press outside, released over a node: no click.
	minimap_update(&mm, box, {pos = outside, down = true, pressed = true})
	testing.expect(t, !mm.captures)
	goto = minimap_update(&mm, box, {pos = on, released = true})
	testing.expect(t, goto == nil)

	// Hidden (empty box): nothing hovers or captures.
	goto = minimap_update(&mm, Rect{}, {pos = on, down = true, pressed = true})
	testing.expect(t, goto == nil)
	testing.expect_value(t, mm.hovered, -1)
	testing.expect(t, !minimap_captures_mouse(&mm, Rect{}, on))
	minimap_update(&mm, Rect{}, {pos = on, released = true})
}

// The lattice fallback of `fit_and_separate`: as many coincident nodes as it guarantees all end up apart and in the box,
// the centre unmoved. The guarantee covers the DB's largest map.
@(test)
test_minimap_lattice_fallback :: proc(t: ^testing.T) {
	testing.expect(t, MINIMAP_GAP_GUARANTEE >= MINIMAP_TEST_STAR_LEAVES + 1)
	mm := minimap_init()
	defer minimap_destroy(&mm)
	mm.nodes = make([]int, MINIMAP_GAP_GUARANTEE)
	mm.pos = make([][2]f64, MINIMAP_GAP_GUARANTEE)
	for &n, i in mm.nodes {
		n = i
	}
	fit_and_separate(mm.pos)
	check_layout(t, &mm, 0)
}
