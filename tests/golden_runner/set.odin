package golden_runner

import "app:core"
import "app:render"

// The golden set (#200, docs/specs/phase-3-viewer.md "Golden set"): the images `./build.sh test-golden` renders and
// compares, pixel for pixel, with `tests/golden/<name>.png`. The data lives here; the test is golden_test.odin.

IMAGE_WIDTH :: 480
IMAGE_HEIGHT :: 360
IMAGE_HEADING :: 0 // N
GOLDEN_DIR :: "tests/golden"
ACTUAL_DIR :: "tests/golden/_actual"
DB_PATH :: "reference/GrappleMap/GrappleMap.txt"

// Mid_Transition makes a case the frame halfway through transition `seq`, played forwards from node `from_node`.
// `from_node` and `positions` are what the edge had when the case was written: a DB bump that changes either fails
// the case (`.Edge_Changed`) instead of silently changing the image.
Mid_Transition :: struct {
	seq:       int,
	from_node: int,
	positions: int,
}

// Golden_Case is one image: the position of the named node `entity` (or, with `mid`, the middle of that transition),
// then `render.image_position(…, mirror, swap)`, at IMAGE_WIDTH × IMAGE_HEIGHT, heading IMAGE_HEADING and
// `render.IMAGE_OPTIONS_DEFAULT`.
Golden_Case :: struct {
	name:         string, // file name without `.png`
	entity:       string,
	mirror, swap: bool,
	mid:          Maybe(Mid_Transition),
}

// The six oracle positions are those of `tools/oracle/images.tsv`. The mid-transition case was picked once by the
// rule "the first non-`detailed` step in p96's `outgoing` with ≥ 3 positions" (the DB has t337: p96 → 490, 3
// positions, not detailed), and is pinned here as a number.
@(rodata)
GOLDEN_SET := []Golden_Case {
	{name = "p96", entity = "p96"},
	{name = "p165", entity = "p165"},
	{name = "p223", entity = "p223"},
	{name = "p267", entity = "p267"},
	{name = "p288", entity = "p288"},
	{name = "p304", entity = "p304"},
	{name = "p96-mirror", entity = "p96", mirror = true},
	{name = "p96-swap", entity = "p96", swap = true},
	{name = "mid-t337", mid = Mid_Transition{seq = 337, from_node = 96, positions = 3}},
}

Case_Error :: enum {
	None,
	Unknown_Entity, // `entity` names nothing
	Not_A_Position, // `entity` names a transition
	Edge_Changed, // the `mid` edge does not exist, or its `from` node or position count is not the pinned one
	Playback, // `core` refused the step
}

// case_position is the position `c` renders: what `run_image` (`--image`) does for a named node, or the frame at
// `segment_count / 2` + `how_far = 0.5` of the pinned transition (`connect` from its `from` node in that node's
// stored orientation, `timed_init`, `timed_at`), then `render.image_position`.
case_position :: proc(g: ^core.Graph, c: Golden_Case) -> (p: core.Position, err: Case_Error) {
	base: core.Position
	if m, is_mid := c.mid.?; is_mid {
		base = mid_position(g, m) or_return
	} else {
		e, found := core.named_entity(g, c.entity)
		if !found {
			return {}, .Unknown_Entity
		}
		n, is_node := e.(core.Entity_Node)
		if !is_node {
			return {}, .Not_A_Position
		}
		base = g.nodes[n.node].position
	}
	return render.image_position(base, c.mirror, c.swap), .None
}

@(private = "file")
mid_position :: proc(g: ^core.Graph, m: Mid_Transition) -> (p: core.Position, err: Case_Error) {
	if m.seq < 0 || m.seq >= len(g.edges) {
		return {}, .Edge_Changed
	}
	e := &g.edges[m.seq]
	count := len(e.sequence.positions)
	if e.from.node != m.from_node || count != m.positions || count < 3 {
		return {}, .Edge_Changed
	}
	step, cerr := core.connect(g, {node = m.from_node}, {seq = m.seq})
	if cerr != nil {
		return {}, .Playback
	}
	path := [1]core.Reoriented_Step{step}
	pb, ierr := core.timed_init(g, path[:], loop = false)
	if ierr != nil {
		return {}, .Playback
	}
	pb.segment = (count - 1) / 2
	pb.how_far = 0.5
	return core.timed_at(&pb, g), .None
}
