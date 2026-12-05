package ui

import "app:core"
import "core:math"
import "core:mem"
import rl "vendor:raylib"

// The graph mini-map (#285, plan docs/plans/285-ui-minimap.md, spec docs/specs/phase-5-ux.md deliverable 9): the
// current node and its neighbourhood two steps out (taps excluded), laid out by a deterministic force layout when the
// centre changes, drawn bottom-right of the scene. Logic (`minimap_relayout`, `minimap_layout`, `minimap_pick`,
// `minimap_update`) is pure and tested; `minimap_draw` is the only raylib part. Positions are kept in box-local screen
// units (`f64`, origin at the box's top-left): the box is always `MINIMAP_SIZE` square.

MINIMAP_DEPTH :: 2
MINIMAP_SIZE :: 220
MINIMAP_MARGIN :: 12 // node centres stay this far inside the box
MINIMAP_MIN_SCREEN :: 480 // the scene must be at least this wide and this high to show the mini-map
// The closest two node centres may be after the layout: a ring node never overlaps the (bigger) centre node.
MINIMAP_MIN_GAP :: MINIMAP_CENTRE_RADIUS + MINIMAP_NODE_RADIUS
MINIMAP_PICK_RADIUS :: 8
MINIMAP_LAYOUT_BUDGET_MS :: 4 // relayout time of the largest DB neighbourhood, release build (measured in the PR)
MINIMAP_ITERATIONS :: 60
MINIMAP_START_TEMPERATURE :: 0.1 // the first iteration's step cap, in unit-square units; cools linearly to 0
MINIMAP_JITTER :: 0.05 // start-position jitter: angle (in turns of the ring step) and relative radius
MINIMAP_SEPARATION_PASSES :: 16
MINIMAP_MIN_DISTANCE :: 1e-9 // force-layout distance floor (unit square): coincident nodes repel along nothing
MINIMAP_NODE_RADIUS :: 3
MINIMAP_CENTRE_RADIUS :: 5
MINIMAP_HOVER_RING_RADIUS :: 7
MINIMAP_HOVER_RING_THICK :: 1.5
MINIMAP_HOVER_RING_SEGMENTS :: 24
MINIMAP_FULL_TURN_DEGREES :: 360
MINIMAP_EDGE_THICK :: 1
MINIMAP_ARROW_LENGTH :: 6
MINIMAP_ARROW_HALF_WIDTH :: 3
MINIMAP_TOOLTIP_HEIGHT :: HUD_TIP_HEIGHT
MINIMAP_BACKDROP_COLOR :: HUD_PANEL_COLOR
MINIMAP_NODE_COLOR :: rl.Color{150, 158, 176, 255}
MINIMAP_EDGE_COLOR :: rl.Color{96, 104, 124, 255}
MINIMAP_PATH_COLOR :: HUD_TOGGLE_ON_COLOR
MINIMAP_CENTRE_COLOR :: HUD_FILL_COLOR
MINIMAP_HOVER_COLOR :: HUD_TEXT_COLOR

// The lattice of `fit_and_separate`: points per side, and how many nodes always fit.
MINIMAP_LATTICE_SIDE :: 2 * ((MINIMAP_SIZE / 2 - MINIMAP_MARGIN) / MINIMAP_MIN_GAP) + 1
MINIMAP_GAP_GUARANTEE :: (MINIMAP_LATTICE_SIDE * MINIMAP_LATTICE_SIDE - 1) / 4

// Start radius per BFS ring (ring 0 is the centre), unit-square units.
@(rodata)
MINIMAP_RING_RADIUS := [MINIMAP_DEPTH + 1]f64{0, 0.25, 0.5}

// Minimap_Edge is one non-tap edge with both ends in the map: `a`/`b` index `Minimap.nodes` (`a` = the edge's `from`,
// so the arrowhead goes at `b`); `both` draws an arrowhead at each end.
Minimap_Edge :: struct {
	seq:  int,
	a, b: int,
	both: bool,
}

Minimap :: struct {
	nodes:       []int, // graph node indices: the centre first, then ring 1 and ring 2, each ascending
	pos:         [][2]f64, // box-local positions of `nodes`
	edges:       []Minimap_Edge,
	seen_centre: int, // the centre of the current layout, -1 before the first
	hovered:     int, // index into `nodes` under the mouse, or -1
	pressed:     int, // index into `nodes` where the press started, or -1
	captures:    bool, // a press that started in the box owns the mouse until release
	allocator:   mem.Allocator,
}

minimap_init :: proc(allocator := context.allocator) -> Minimap {
	return {seen_centre = -1, hovered = -1, pressed = -1, allocator = allocator}
}

minimap_destroy :: proc(mm: ^Minimap) {
	delete(mm.nodes, mm.allocator)
	delete(mm.pos, mm.allocator)
	delete(mm.edges, mm.allocator)
	mm.nodes, mm.pos, mm.edges = nil, nil, nil
	mm.seen_centre = -1
}

// splitmix64 (Steele, Lea, Flood 2014): a local PRNG so the layout does not depend on `core:math/rand` or the Odin
// version.
@(private = "file")
splitmix64 :: proc(state: ^u64) -> u64 {
	state^ += 0x9E3779B97F4A7C15
	z := state^
	z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ~ (z >> 27)) * 0x94D049BB133111EB
	return z ~ (z >> 31)
}

// A uniform `f64` in [-1, 1).
@(private = "file")
splitmix_signed :: proc(state: ^u64) -> f64 {
	UNIT :: 1.0 / f64(u64(1) << 53)
	return 2 * f64(splitmix64(state) >> 11) * UNIT - 1
}

// minimap_force_layout is Fruchterman–Reingold on a unit square: node 0 (the centre, `rings[0] == 0`) is pinned at
// (0, 0); the others start on circles of radius `MINIMAP_RING_RADIUS[rings[i]]`, evenly spaced per ring in index
// order, jittered by `seed`; `MINIMAP_ITERATIONS` steps with a linearly cooling step cap. `links` are pairs of node
// indices (self-loops ignored). Preconditions: every `rings[i]` in `0 ..= MINIMAP_DEPTH`, and `links` in range.
// Pure and deterministic: no maps, no time, `sqrt` and the correctly rounded `core.cr_sin`/`cr_cos` only. The
// result is in `allocator`.
minimap_force_layout :: proc(
	rings: []int,
	links: [][2]int,
	seed: u64,
	allocator := context.allocator,
) -> (
	pos: [][2]f64,
	err: core.Error,
) {
	n := len(rings)
	// Scratch first: nothing of `allocator` is live when an error returns.
	disp := make([][2]f64, n, context.temp_allocator) or_return
	pos = make([][2]f64, n, allocator) or_return
	if n <= 1 {
		return
	}
	state := seed
	ring_count: [MINIMAP_DEPTH + 1]int
	for r in rings {
		ring_count[r] += 1
	}
	ring_seen: [MINIMAP_DEPTH + 1]int
	for r, i in rings {
		if r == 0 {
			continue
		}
		step := 2 * math.PI / f64(ring_count[r])
		angle := step * (f64(ring_seen[r]) + MINIMAP_JITTER * splitmix_signed(&state))
		radius := MINIMAP_RING_RADIUS[r] * (1 + MINIMAP_JITTER * splitmix_signed(&state))
		pos[i] = {radius * core.cr_cos(angle), radius * core.cr_sin(angle)}
		ring_seen[r] += 1
	}

	k := math.sqrt(1 / f64(n))
	for it in 0 ..< MINIMAP_ITERATIONS {
		for &d in disp {
			d = {}
		}
		for a in 0 ..< n {
			for b in a + 1 ..< n {
				d := pos[a] - pos[b]
				dist := max(math.sqrt(d.x * d.x + d.y * d.y), MINIMAP_MIN_DISTANCE)
				push := d * (k * k / (dist * dist))
				disp[a] += push
				disp[b] -= push
			}
		}
		for l in links {
			if l[0] == l[1] {
				continue
			}
			d := pos[l[0]] - pos[l[1]]
			dist := math.sqrt(d.x * d.x + d.y * d.y)
			pull := d * (dist / k)
			disp[l[0]] -= pull
			disp[l[1]] += pull
		}
		temperature := MINIMAP_START_TEMPERATURE * (1 - f64(it) / MINIMAP_ITERATIONS)
		for i in 1 ..< n {
			d := disp[i]
			length := math.sqrt(d.x * d.x + d.y * d.y)
			if length > 0 {
				pos[i] += d * (min(length, temperature) / length)
			}
		}
	}
	return
}

// fit_and_separate scales the unit layout (centre at (0, 0)) into the box keeping the aspect, the centre in the
// middle; then pushes apart pairs closer than `MINIMAP_MIN_GAP` (bounded passes, the centre never moves) and clamps
// into the box; any pair still too close is fixed by moving the later node (in `nodes` order) to the nearest point of
// a `MINIMAP_MIN_GAP` lattice around the centre that keeps the gap to every earlier node. Each placed node rules out
// at most 4 lattice points (an open disc of radius `MINIMAP_MIN_GAP`), so this always succeeds while the lattice has
// more than 4 points per node: `MINIMAP_GAP_GUARANTEE` nodes (the DB's largest map has 120). Past that, a node with no
// free point keeps its too-close position.
@(private)
fit_and_separate :: proc(pos: [][2]f64) {
	half := f64(MINIMAP_SIZE) / 2
	inner := half - MINIMAP_MARGIN
	extent := 0.0
	for p in pos {
		extent = max(extent, abs(p.x), abs(p.y))
	}
	scale := inner / extent if extent > 0 else 0
	for &p in pos {
		p = half + p * scale
	}
	lo, hi := f64(MINIMAP_MARGIN), f64(MINIMAP_SIZE - MINIMAP_MARGIN)
	GAP2 :: f64(MINIMAP_MIN_GAP * MINIMAP_MIN_GAP)
	n := len(pos)
	for _ in 0 ..< MINIMAP_SEPARATION_PASSES {
		moved := false
		for a in 0 ..< n {
			for b in a + 1 ..< n {
				d := pos[b] - pos[a]
				d2 := d.x * d.x + d.y * d.y
				if d2 >= GAP2 {
					continue
				}
				moved = true
				dist := math.sqrt(d2)
				dir := d / dist if dist > 0 else [2]f64{1, 0}
				short := f64(MINIMAP_MIN_GAP) - dist
				if a == 0 {
					pos[b] += dir * short
				} else {
					pos[a] -= dir * (short / 2)
					pos[b] += dir * (short / 2)
				}
			}
		}
		for &p in pos[1:] {
			p = {clamp(p.x, lo, hi), clamp(p.y, lo, hi)}
		}
		if !moved {
			break
		}
	}

	too_close :: proc(pos: [][2]f64, i: int, p: [2]f64) -> bool {
		for q in pos[:i] {
			d := p - q
			if d.x * d.x + d.y * d.y < GAP2 {
				return true
			}
		}
		return false
	}
	cells := (MINIMAP_LATTICE_SIDE - 1) / 2
	for i in 1 ..< n {
		if !too_close(pos, i, pos[i]) {
			continue
		}
		best: [2]f64
		best_d2 := math.INF_F64
		for y in -cells ..= cells {
			for x in -cells ..= cells {
				c := [2]f64{half + f64(x * MINIMAP_MIN_GAP), half + f64(y * MINIMAP_MIN_GAP)}
				d := c - pos[i]
				d2 := d.x * d.x + d.y * d.y
				if d2 < best_d2 && !too_close(pos, i, c) {
					best, best_d2 = c, d2
				}
			}
		}
		if best_d2 < math.INF_F64 {
			pos[i] = best
		}
	}
}

// minimap_relayout recomputes the map around `centre` (plan decisions 1–2); nothing happens if it is already the
// centre. Nodes: `centre` + `nodes_around({centre}, MINIMAP_DEPTH, no_tap = true)`. Edges: every non-tap edge between
// two of them, self-loops left out. Seed: the centre index. On error the previous map is kept.
minimap_relayout :: proc(mm: ^Minimap, g: ^core.Graph, centre: int) -> core.Error {
	if centre == mm.seen_centre || centre < 0 || centre >= len(g.nodes) {
		return nil
	}
	ring1 := core.nodes_around(g, {centre}, 1, true, context.temp_allocator) or_return
	all := core.nodes_around(g, {centre}, MINIMAP_DEPTH, true, context.temp_allocator) or_return
	local := make([]int, len(g.nodes), context.temp_allocator) or_return
	for &l in local {
		l = -1
	}
	rings := make([]int, len(all) + 1, context.temp_allocator) or_return
	nodes := make([]int, len(all) + 1, mm.allocator) or_return
	nodes[0] = centre
	local[centre] = 0
	count := 1
	for n in ring1 {
		nodes[count], rings[count], local[n] = n, 1, count
		count += 1
	}
	for n in all {
		if local[n] < 0 {
			nodes[count], rings[count], local[n] = n, 2, count
			count += 1
		}
	}
	assert(count == len(nodes)) // ring 1 is part of `all`
	edges := make([dynamic]Minimap_Edge, mm.allocator)
	links := make([dynamic][2]int, context.temp_allocator)
	ok := false
	defer if !ok {
		delete(nodes, mm.allocator)
		delete(edges)
	}
	for &e, seq in g.edges {
		a, b := local[e.from.node], local[e.to.node]
		if a < 0 || b < 0 || a == b || core.is_tap(&e) {
			continue
		}
		append(
			&edges,
			Minimap_Edge{seq = seq, a = a, b = b, both = e.sequence.bidirectional},
		) or_return
		append(&links, [2]int{a, b}) or_return
	}
	// Exact capacity: `delete(slice, allocator)` frees `len`, which a size-aware allocator would check.
	shrink(&edges) or_return
	pos := minimap_force_layout(rings, links[:], u64(centre), mm.allocator) or_return
	fit_and_separate(pos)
	ok = true
	minimap_destroy(mm)
	mm.nodes, mm.pos, mm.edges = nodes, pos, edges[:]
	mm.seen_centre = centre
	mm.hovered, mm.pressed = -1, -1
	return nil
}

// minimap_layout places the mini-map bottom-right of `scene`, above the HUD's bar and tip line. Hidden (and an empty
// box) when the scene is narrower or lower than `MINIMAP_MIN_SCREEN`. Pure.
minimap_layout :: proc(scene: Rect) -> (box: Rect, shown: bool) {
	if scene.w < MINIMAP_MIN_SCREEN || scene.h < MINIMAP_MIN_SCREEN {
		return {}, false
	}
	return {
			scene.x + scene.w - HUD_PAD - MINIMAP_SIZE,
			scene.y + scene.h - HUD_TIP_HEIGHT - HUD_BAR_HEIGHT - HUD_PAD - MINIMAP_SIZE,
			MINIMAP_SIZE,
			MINIMAP_SIZE,
		},
		true
}

// minimap_to_screen maps a box-local position to the screen.
minimap_to_screen :: proc(box: Rect, p: [2]f64) -> [2]f32 {
	return {box.x + f32(p.x), box.y + f32(p.y)}
}

// minimap_pick is the node (index into `mm.nodes`) nearest to `p` within `MINIMAP_PICK_RADIUS`, ties to the lower
// index; -1 when there is none or `p` is outside the box.
minimap_pick :: proc(mm: ^Minimap, box: Rect, p: [2]f32) -> int {
	if !rect_contains(box, p) {
		return -1
	}
	best, best_d2 := -1, f32(MINIMAP_PICK_RADIUS * MINIMAP_PICK_RADIUS)
	for q, i in mm.pos {
		d := minimap_to_screen(box, q) - p
		d2 := d.x * d.x + d.y * d.y
		if d2 < best_d2 || (best < 0 && d2 == best_d2) {
			best, best_d2 = i, d2
		}
	}
	return best
}

// minimap_update applies this frame's mouse: hover, and a click (press and release on the same node) returns that
// node as the target for `viewer_goto`; the centre (the current node) is no target, also during a walk (plan decision
// 6: clicking it does nothing). `box` is `minimap_layout`'s (empty when hidden). No raylib.
minimap_update :: proc(
	mm: ^Minimap,
	box: Rect,
	m: Mouse_State,
) -> (
	goto: Maybe(core.Named_Entity),
) {
	mm.hovered = minimap_pick(mm, box, m.pos)
	if m.pressed {
		mm.captures = rect_contains(box, m.pos)
		mm.pressed = mm.hovered if mm.captures else -1
	}
	if m.released {
		if mm.captures && mm.pressed > 0 && mm.pressed == mm.hovered {
			goto = core.Entity_Node{mm.nodes[mm.pressed]}
		}
		mm.captures, mm.pressed = false, -1
	}
	return
}

// minimap_captures_mouse: the camera must ignore the mouse (drag and wheel) this frame.
minimap_captures_mouse :: proc(mm: ^Minimap, box: Rect, p: [2]f32) -> bool {
	return mm.captures || rect_contains(box, p)
}

// arrowhead draws a filled triangle with its tip at `tip`, pointing along `dir` (unit).
@(private = "file")
arrowhead :: proc(tip, dir: [2]f32, color: rl.Color) {
	base := tip - dir * MINIMAP_ARROW_LENGTH
	side := [2]f32{-dir.y, dir.x} * MINIMAP_ARROW_HALF_WIDTH
	l, r := base + side, base - side
	// raylib wants counter-clockwise on screen (y down): a negative cross product.
	cross := (l.x - tip.x) * (r.y - tip.y) - (l.y - tip.y) * (r.x - tip.x)
	if cross < 0 {
		rl.DrawTriangle(tip, l, r, color)
	} else {
		rl.DrawTriangle(tip, r, l, color)
	}
}

// minimap_draw draws the map in `box` (nothing when empty): the backdrop, edges with arrowheads, nodes, the current
// node (accent, bigger), the walk in progress (`v.walking`: its steps and their exits), the hovered node (a ring) and
// its name as a tooltip above the box.
minimap_draw :: proc(font: rl.Font, mm: ^Minimap, v: ^Viewer, g: ^core.Graph, box: Rect) {
	if box.w <= 0 || len(mm.nodes) == 0 {
		return
	}
	draw_panel_frame(box)

	on_path :: proc(v: ^Viewer, seq: int) -> bool {
		if !v.walking {
			return false
		}
		for r in v.path[:v.path_len] {
			if r.step.seq == seq {
				return true
			}
		}
		return false
	}
	node_on_path :: proc(v: ^Viewer, g: ^core.Graph, node: int) -> bool {
		if !v.walking {
			return false
		}
		for r in v.path[:v.path_len] {
			if core.step_exit(g, r).node == node {
				return true
			}
		}
		return false
	}
	radius :: proc(i: int) -> f32 {
		return MINIMAP_CENTRE_RADIUS if i == 0 else MINIMAP_NODE_RADIUS
	}

	for e in mm.edges {
		a, b := minimap_to_screen(box, mm.pos[e.a]), minimap_to_screen(box, mm.pos[e.b])
		d := b - a
		length := math.sqrt(d.x * d.x + d.y * d.y)
		if length <= 0 {
			continue
		}
		dir := d / length
		color := MINIMAP_PATH_COLOR if on_path(v, e.seq) else MINIMAP_EDGE_COLOR
		rl.DrawLineEx(a, b, MINIMAP_EDGE_THICK, color)
		arrowhead(b - dir * radius(e.b), dir, color)
		if e.both {
			arrowhead(a + dir * radius(e.a), -dir, color)
		}
	}
	for n, i in mm.nodes {
		p := minimap_to_screen(box, mm.pos[i])
		color := MINIMAP_NODE_COLOR
		if i == 0 {
			color = MINIMAP_CENTRE_COLOR
		} else if node_on_path(v, g, n) {
			color = MINIMAP_PATH_COLOR
		}
		rl.DrawCircleV(p, radius(i), color)
	}
	if mm.hovered >= 0 && mm.hovered < len(mm.nodes) {
		p := minimap_to_screen(box, mm.pos[mm.hovered])
		r := f32(MINIMAP_HOVER_RING_RADIUS)
		rl.DrawRing(
			p,
			r - MINIMAP_HOVER_RING_THICK,
			r,
			0,
			MINIMAP_FULL_TURN_DEGREES,
			MINIMAP_HOVER_RING_SEGMENTS,
			MINIMAP_HOVER_COLOR,
		)

		label := panel_node_label(g, mm.nodes[mm.hovered])
		w := text_width(font, label) + 2 * HUD_TEXT_PADDING
		tip := Rect {
			max(box.x + box.w - w, 0),
			box.y - MINIMAP_TOOLTIP_HEIGHT,
			w,
			MINIMAP_TOOLTIP_HEIGHT,
		}
		rl.DrawRectangleRec(to_rl(tip), HUD_PANEL_COLOR)
		draw_text_fit(font, label, tip, HUD_TEXT_COLOR)
	}
}
