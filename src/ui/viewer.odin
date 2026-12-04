package ui

import "app:core"
import "app:render"
import "base:intrinsics"
import "core:reflect"

// The viewer's logic (docs/specs/phase-3-viewer.md, plan #201): no drawing, no raylib. A `Viewer` is only ever used
// by pointer: `playing.path` borrows `path[:]`, so copying it while a step plays leaves a dangling slice.

@(rodata)
SPEEDS := []f64{0.25, 0.5, 1, 1.5, 2}
DEFAULT_SPEED_INDEX :: 2

Action :: enum u8 {
	Next_Transition,
	Prev_Transition,
	Play_Selected,
	Arrive,
	Back,
	Toggle_Play,
	Speed_Down,
	Speed_Up,
	Toggle_Loop,
	Toggle_Mirror,
	Toggle_Swap,
	Toggle_Style,
	Cycle_Theme,
	Cycle_Ghost,
	// Phase 5 (ADR 0009 d6/d10). The history ones change `Viewer` state; the rest are `SHELL_ACTIONS`.
	Toggle_Panel,
	Focus_Search,
	History_Back,
	History_Forward,
	Camera_Preset_N,
	Camera_Preset_E,
	Camera_Preset_S,
	Camera_Preset_W,
	Camera_Preset_Top,
	Toggle_Help,
}

// SHELL_ACTIONS are not `Viewer` state: the shell hands them to the panel, the camera or the help overlay
// (`action_is_shell`, ADR 0009 d6). `viewer_apply` ignores them.
SHELL_ACTIONS :: bit_set[Action] {
	.Toggle_Panel,
	.Focus_Search,
	.Camera_Preset_N,
	.Camera_Preset_E,
	.Camera_Preset_S,
	.Camera_Preset_W,
	.Camera_Preset_Top,
	.Toggle_Help,
}

// MODERN_ONLY_ACTIONS act only on the modern render path: without it (`modern_available` false) they do nothing and
// the HUD leaves their keys out.
MODERN_ONLY_ACTIONS :: bit_set[Action]{.Toggle_Style, .Cycle_Theme, .Cycle_Ghost}

Viewer :: struct {
	node:             core.Reoriented_Node,
	shown_before:     core.Reoriented_Node,
	options:          [dynamic]core.Step,
	selected:         int,
	path:             [1]core.Reoriented_Step,
	playing:          Maybe(core.Timed_Playback), // nil = at rest on `node`
	paused:           bool,
	speed_index:      int,
	loop:             bool,
	mirror:           bool,
	swap:             bool,
	style:            render.Render_Style, // the render path the shell draws with (`viewer_set_style`)
	modern_available: bool, // false: the modern path failed to init, `MODERN_ONLY_ACTIONS` do nothing
	theme:            render.Theme_Id, // the modern path's colour preset (`Cycle_Theme`); Night is the zero value
	ghost:            render.Ghost, // the translucent player, by colour (`Cycle_Ghost`, `viewer_ghost_slot`); None = 0
	scrubbing:        bool,
	chaser:           core.Position,
	chaser_valid:     bool,
}

// viewer_init (call `viewer_destroy` even if it fails) starts at `start`: a node (stored orientation) or a step (its own start end, then the step plays, so
// `Esc` returns to that node and `N` arrives at the other end). `v` must be zeroed and stay where it is.
viewer_init :: proc(v: ^Viewer, g: ^core.Graph, start: core.Named_Entity) -> core.Error {
	v^ = {
		speed_index = DEFAULT_SPEED_INDEX,
		loop        = true,
	}
	switch e in start {
	case core.Entity_Node:
		if e.node < 0 || e.node >= len(g.nodes) {
			return core.Graph_Error{kind = .Step_Not_Connected, line = 0, block = e.node}
		}
		v.node = {
			node = e.node,
		}
		v.shown_before = v.node
		rebuild_options(v, g) or_return
	case core.Step:
		if e.seq < 0 || e.seq >= len(g.edges) {
			return core.Graph_Error{kind = .Step_Not_Connected, line = 0, block = e.seq}
		}
		edge := g.edges[e.seq]
		v.node = edge.to if e.reverse else edge.from
		rebuild_options(v, g) or_return
		for s, i in v.options {
			if s == e {
				v.selected = i
			}
		}
		play(v, g, e) or_return
	case nil:
		return core.Graph_Error{kind = .Empty_Path, line = 0, block = core.NO_BLOCK}
	}
	return nil
}

viewer_destroy :: proc(v: ^Viewer) {
	delete(v.options)
	v.options = nil
}

// rebuild_options: the node's outgoing steps, then every incoming one not already listed (removes the self-loop's
// duplicate, adds the reverse of bidirectional edges: each played in its own direction).
@(private = "file")
rebuild_options :: proc(v: ^Viewer, g: ^core.Graph) -> core.Error {
	clear(&v.options)
	v.selected = 0
	n := g.nodes[v.node.node]
	for s in n.outgoing {
		append(&v.options, s) or_return
	}
	for s in n.incoming {
		listed := false
		for o in v.options {
			if o == s {
				listed = true
				break
			}
		}
		if !listed {
			append(&v.options, s) or_return
		}
	}
	return nil
}

@(private = "file")
play :: proc(v: ^Viewer, g: ^core.Graph, s: core.Step) -> core.Error {
	r := core.connect(g, v.node, s) or_return
	v.path[0] = r
	p := core.timed_init(g, v.path[:], v.loop) or_return
	v.playing = p
	v.shown_before = v.node
	v.chaser_valid = false
	v.paused = false
	v.scrubbing = false
	return nil
}

viewer_apply :: proc(v: ^Viewer, g: ^core.Graph, a: Action) -> core.Error {
	switch a {
	case .Next_Transition:
		if len(v.options) > 0 {
			v.selected = (v.selected + 1) % len(v.options)
		}
	case .Prev_Transition:
		if len(v.options) > 0 {
			v.selected = (v.selected + len(v.options) - 1) % len(v.options)
		}
	case .Play_Selected:
		if len(v.options) > 0 {
			play(v, g, v.options[v.selected]) or_return
		}
	case .Arrive:
		if _, ok := v.playing.?; ok {
			v.node = core.step_exit(g, v.path[0])
			v.playing = nil
			v.chaser_valid = false
			rebuild_options(v, g) or_return
		}
	case .Back:
		v.node = v.shown_before
		v.playing = nil
		v.chaser_valid = false
		rebuild_options(v, g) or_return
	case .Toggle_Play:
		if p, ok := &v.playing.?; ok {
			if p.at_end && !p.loop {
				core.timed_reset(p, g)
				v.paused = false
			} else {
				v.paused = !v.paused
			}
		}
	case .Speed_Down:
		v.speed_index = max(v.speed_index - 1, 0)
	case .Speed_Up:
		v.speed_index = min(v.speed_index + 1, len(SPEEDS) - 1)
	case .Toggle_Loop:
		v.loop = !v.loop
		if p, ok := &v.playing.?; ok {
			p.loop = v.loop
		}
	case .Toggle_Mirror:
		v.mirror = !v.mirror
	case .Toggle_Swap:
		v.swap = !v.swap
	case .Toggle_Style:
		if v.modern_available {
			v.style = .Reference if v.style == .Modern else .Modern
		}
	case .Cycle_Theme:
		if v.modern_available {
			v.theme = enum_next(v.theme)
		}
	case .Cycle_Ghost:
		if v.modern_available {
			v.ghost = enum_next(v.ghost)
		}
	case .History_Back, .History_Forward:
	// Viewer state, but the history does not exist yet: wired in #283.
	case .Toggle_Panel,
	     .Focus_Search,
	     .Camera_Preset_N,
	     .Camera_Preset_E,
	     .Camera_Preset_S,
	     .Camera_Preset_W,
	     .Camera_Preset_Top,
	     .Toggle_Help:
	// `SHELL_ACTIONS`: not `Viewer` state, the shell handles them.
	}
	return nil
}

// enum_next is the value after `x` in declaration order, the last wrapping to the first (`Cycle_Theme`,
// `Cycle_Ghost`); it does not assume the values are 0..n-1.
@(private)
enum_next :: proc(x: $T) -> T where intrinsics.type_is_enum(T) {
	values := reflect.enum_field_values(T)
	for v, i in values {
		if T(v) == x {
			return T(values[(i + 1) % len(values)])
		}
	}
	return x
}

// viewer_ghost_slot is the ghost's render slot for `render.modern_draw_scene`. The spec names the ghost by colour
// ("player 0" = the body drawn in player 0's colour, also with swap on). `viewer_update` applies swap with
// `core.swap_players` (it exchanges the position arrays) and mirror keeps each player in its array, while
// `render.sdf_scene_build` colours slot p with `theme.players[p]`: the colour's slot never moves, so the mapping is
// the identity under mirror and swap (test_viewer_ghost_slot pins every combination).
viewer_ghost_slot :: proc(v: ^Viewer) -> render.Ghost {
	return v.ghost
}

// viewer_set_style sets the render path and whether the modern one can be used; an unavailable modern path forces
// the reference one. Call after `viewer_init`, which resets both.
viewer_set_style :: proc(v: ^Viewer, style: render.Render_Style, modern_available: bool) {
	v.modern_available = modern_available
	v.style = style if modern_available else .Reference
}

// viewer_scrub_begin pauses and lets the HUD drive the time with `viewer_scrub`.
viewer_scrub_begin :: proc(v: ^Viewer) {
	if _, ok := v.playing.?; ok {
		v.scrubbing = true
		v.paused = true
	}
}

// viewer_scrub seeks to playing time `t` (seconds, pauses excluded).
viewer_scrub :: proc(v: ^Viewer, g: ^core.Graph, t: f64) {
	if p, ok := &v.playing.?; ok {
		core.timed_seek(p, g, t)
	}
}

viewer_scrub_end :: proc(v: ^Viewer) {
	v.scrubbing = false
}

// viewer_update advances one frame and returns the position to show. The target is sampled before `timed_progress`
// (ADR 0007); paused or scrubbing bypasses the chaser.
viewer_update :: proc(v: ^Viewer, g: ^core.Graph, dt: f64) -> core.Position {
	target: core.Position
	frozen := v.paused || v.scrubbing
	if p, ok := &v.playing.?; ok {
		target = core.timed_at(p, g)
		if !frozen {
			core.timed_progress(p, g, dt * SPEEDS[v.speed_index])
		}
	} else {
		target = core.reorient(v.node.reorientation, g.nodes[v.node.node].position)
	}
	if frozen || !v.chaser_valid {
		v.chaser = target
		v.chaser_valid = true
	} else {
		v.chaser = core.chase(v.chaser, target, dt)
	}
	pos := v.chaser
	if v.mirror {
		pos = core.mirror(pos)
	}
	if v.swap {
		pos = core.swap_players(pos)
	}
	return pos
}
