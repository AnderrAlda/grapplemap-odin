package ui

import "app:core"
import "app:render"
import "base:intrinsics"
import "core:reflect"

// The viewer's logic (docs/specs/phase-3-viewer.md, plan #201): no drawing, no raylib. A `Viewer` is only ever used
// by pointer: `playing.path` borrows `path[:path_len]` (and `preview_playing.path` borrows `preview_path[:]`), so
// copying it while a step plays leaves a dangling slice.

@(rodata)
SPEEDS := []f64{0.25, 0.5, 1, 1.5, 2}
DEFAULT_SPEED_INDEX :: 2

// WALK_MAX_STEPS is the longest walk `viewer_goto` plays (ADR 0009 d9); a farther or unreachable target is jumped to.
WALK_MAX_STEPS :: 4
// WALK_SPEEDUP multiplies `SPEEDS[speed_index]` while a walk plays (plan #283, decision 2): not a single step, not
// the pending transition once it plays.
WALK_SPEEDUP :: 1.5
// HISTORY_MAX caps the history (spec phase 5, "History"): past it the oldest entry is dropped.
HISTORY_MAX :: 200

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

// History is the nodes visited, browser-like (spec phase 5, "History"; ADR 0009 d9). At rest `entries[cursor]` is
// the current node (unless Esc went back from it: Esc does not touch the history); during a walk or a step it is the
// node the playback started from, again unless Esc went back from it before (arrivals push only when they happen).
// So right after Esc, back jumps to `entries[cursor - 1]`, often the node Esc already returned to.
History :: struct {
	entries: [dynamic]core.Reoriented_Node,
	cursor:  int,
}

Viewer :: struct {
	node:             core.Reoriented_Node,
	shown_before:     core.Reoriented_Node,
	options:          [dynamic]core.Step,
	selected:         int,
	path:             [WALK_MAX_STEPS]core.Reoriented_Step,
	path_len:         int, // the playback's steps: `path[:path_len]`
	playing:          Maybe(core.Timed_Playback), // nil = at rest on `node`
	walking:          bool, // `playing` is a walk: no loop, arrives on its own, `WALK_SPEEDUP`
	pending:          Maybe(core.Reoriented_Step), // a transition target, played when the walk arrives
	preview:          Maybe(core.Named_Entity), // drawn instead of the live state (`viewer_set_preview`)
	preview_path:     [1]core.Reoriented_Step,
	preview_playing:  Maybe(core.Timed_Playback), // a previewed step, looping; nil for a previewed node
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
	history:          History,
	last_error:       core.Error, // an error of `viewer_update`'s automatic arrival, for the shell (`viewer_take_error`)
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
		history_push(v, v.node) or_return
	case core.Step:
		if e.seq < 0 || e.seq >= len(g.edges) {
			return core.Graph_Error{kind = .Step_Not_Connected, line = 0, block = e.seq}
		}
		// Lenient: a reversed step of a one-way edge plays it backwards (`viewer_goto` rejects it).
		v.node = step_start(g, e)
		rebuild_options(v, g) or_return
		history_push(v, v.node) or_return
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
	delete(v.history.entries)
	v.history.entries = nil
}

// history_push records an arrival at `node`: the forward entries are dropped, then past `HISTORY_MAX` the oldest.
@(private = "file")
history_push :: proc(v: ^Viewer, node: core.Reoriented_Node) -> core.Error {
	h := &v.history
	if len(h.entries) > 0 {
		resize(&h.entries, h.cursor + 1) or_return
	}
	append(&h.entries, node) or_return
	if len(h.entries) > HISTORY_MAX {
		ordered_remove(&h.entries, 0)
	}
	h.cursor = len(h.entries) - 1
	return nil
}

// viewer_history_jump jumps to history entry `index` (Alt+←/→ and the History tab; ADR 0009 d9), never walking and
// never pushing. A walk or step in progress is cancelled without completing it, its pending transition dropped.
// Outside the history nothing happens and a playback goes on. The current entry does nothing at rest; during a walk
// or step it cancels it and returns to that entry, its start node (plan #283 decision 7); after Esc went back from it,
// it returns to it.
viewer_history_jump :: proc(v: ^Viewer, g: ^core.Graph, index: int) -> core.Error {
	h := &v.history
	if index < 0 ||
	   index >= len(h.entries) ||
	   (index == h.cursor && v.playing == nil && v.node == h.entries[index]) {
		return nil
	}
	h.cursor = index
	return jump(v, g, h.entries[index])
}

// viewer_take_error returns and clears the error `viewer_update` could not return (an allocation failure in the
// automatic arrival); the shell checks it every frame.
viewer_take_error :: proc(v: ^Viewer) -> core.Error {
	err := v.last_error
	v.last_error = nil
	return err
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
	return start_playing(v, g, 1, false)
}

// start_playing plays `path[:n]` from `node`: a walk (`walking`) never loops, a single step follows `loop`. It drops
// any pending transition (a new play ends a walk, plan #283 decision 6).
@(private = "file")
start_playing :: proc(v: ^Viewer, g: ^core.Graph, n: int, walking: bool) -> core.Error {
	p := core.timed_init(g, v.path[:n], v.loop && !walking) or_return
	v.path_len = n
	v.playing = p
	v.walking = walking
	v.pending = nil
	v.shown_before = v.node
	v.chaser_valid = false
	v.paused = false
	v.scrubbing = false
	return nil
}

// stop_playing goes back to rest: no playback, no walk, no pending transition.
@(private = "file")
stop_playing :: proc(v: ^Viewer) {
	v.playing = nil
	v.walking = false
	v.pending = nil
	v.chaser_valid = false
}

// arrive is N (`.Arrive`): the end of the **current** step (`path[i]`, ADR 0009 d9), the rest of the walk and the
// pending transition dropped.
@(private = "file")
arrive :: proc(v: ^Viewer, g: ^core.Graph) -> core.Error {
	if p, ok := v.playing.?; ok {
		v.node = core.step_exit(g, p.path[p.i])
		stop_playing(v)
		rebuild_options(v, g) or_return
		history_push(v, v.node) or_return
	}
	return nil
}

// arrive_walk is the automatic arrival at the end of a walk (plan #283 decision 1): at the last step's exit, then the
// pending transition plays as Enter plays it. The chaser is kept as it was: the walk's end pose is the node's, and
// the pending step starts there, so there is nothing to snap (and a chaser still to be snapped, e.g. a walk that ends
// in its first frame, still snaps). The arrival is pushed to the history before the pending step plays.
@(private = "file")
arrive_walk :: proc(v: ^Viewer, g: ^core.Graph) -> core.Error {
	pending := v.pending
	chaser_valid := v.chaser_valid
	defer v.chaser_valid = chaser_valid
	v.node = core.step_exit(g, v.path[v.path_len - 1])
	stop_playing(v)
	rebuild_options(v, g) or_return
	history_push(v, v.node) or_return
	if r, ok := pending.?; ok {
		select(v, r.step)
		v.path[0] = r
		start_playing(v, g, 1, false) or_return
	}
	return nil
}

// select makes `s` the selected option, if listed.
@(private = "file")
select :: proc(v: ^Viewer, s: core.Step) {
	for o, i in v.options {
		if o == s {
			v.selected = i
		}
	}
}

// jump goes to `node` at once, in its stored orientation (plan #283 decision 3): options, playback, walk, pause,
// scrub and chaser reset (no glide across the mat); mirror, swap, speed, loop, style, theme, ghost and history kept.
// It does not push: `viewer_goto` pushes its jumps, the history's own jumps move the cursor instead.
@(private = "file")
jump :: proc(v: ^Viewer, g: ^core.Graph, node: core.Reoriented_Node) -> core.Error {
	v.node = node
	v.shown_before = node
	stop_playing(v)
	v.paused = false
	v.scrubbing = false
	return rebuild_options(v, g)
}

// step_start is the step's own start end in its stored orientation (`core.step_ends`'s `start`, private to core).
@(private = "file")
step_start :: proc(g: ^core.Graph, s: core.Step) -> core.Reoriented_Node {
	e := g.edges[s.seq]
	return e.to if s.reverse else e.from
}

// check_target rejects an index out of range and a reversed step of a one-way edge (it is in no option list).
@(private = "file")
check_target :: proc(g: ^core.Graph, target: core.Named_Entity) -> core.Error {
	switch e in target {
	case core.Entity_Node:
		if e.node < 0 || e.node >= len(g.nodes) {
			return core.Graph_Error{kind = .Step_Not_Connected, line = 0, block = e.node}
		}
	case core.Step:
		if e.seq < 0 ||
		   e.seq >= len(g.edges) ||
		   (e.reverse && !g.edges[e.seq].sequence.bidirectional) {
			return core.Graph_Error{kind = .Step_Not_Connected, line = 0, block = e.seq}
		}
	case nil:
		return core.Graph_Error{kind = .Empty_Path, line = 0, block = core.NO_BLOCK}
	}
	return nil
}

// viewer_goto navigates to `target` (spec phase 5, `viewer.odin` "Walks"; ADR 0009 d9). A walk or step in progress
// is first completed as N completes it; then a node target equal to the current node does nothing, one within
// `WALK_MAX_STEPS` (`core.shortest_steps`) is walked, and a farther or unreachable one is jumped to. A transition
// target goes to its start node that way and plays on arrival (at once if it starts at the current node). Arrivals and
// jumps are pushed to the history. A target `check_target` rejects is an error and changes nothing.
viewer_goto :: proc(v: ^Viewer, g: ^core.Graph, target: core.Named_Entity) -> core.Error {
	check_target(g, target) or_return
	goal: int
	step: Maybe(core.Step)
	#partial switch e in target {
	case core.Entity_Node:
		goal = e.node
	case core.Step:
		goal = step_start(g, e).node
		step = e
	}
	arrive(v, g) or_return
	if goal != v.node.node {
		steps, ok := core.shortest_steps(
			g,
			v.node.node,
			goal,
			WALK_MAX_STEPS,
			context.temp_allocator,
		) or_return
		if !ok {
			to := core.Reoriented_Node {
				node = goal,
			}
			if s, has := step.?; has {
				to = step_start(g, s)
			}
			jump(v, g, to) or_return
			history_push(v, to) or_return
		} else {
			at := v.node
			for s, i in steps {
				v.path[i] = core.connect(g, at, s) or_return
				at = core.step_exit(g, v.path[i])
			}
			pending: Maybe(core.Reoriented_Step)
			if s, has := step.?; has {
				pending = core.connect(g, at, s) or_return
			}
			start_playing(v, g, len(steps), true) or_return
			v.pending = pending
			return nil
		}
	}
	if s, ok := step.?; ok {
		select(v, s)
		play(v, g, s) or_return
	}
	return nil
}

// viewer_set_preview draws `target` instead of the live state without navigating (spec phase 5, "Preview"): a node
// in its stored pose, a step looping at the current speed. nil clears it. Setting the target already shown keeps
// its animation going. The live playback, the walk and the chaser go on underneath: the chaser keeps tracking the
// live target, so clearing the preview shows the live state with no glide back. A previewed step plays even while
// the live state is paused: Space pauses the live playback, not the preview.
viewer_set_preview :: proc(
	v: ^Viewer,
	g: ^core.Graph,
	target: Maybe(core.Named_Entity),
) -> core.Error {
	if target == v.preview {
		return nil
	}
	playing: Maybe(core.Timed_Playback)
	if t, ok := target.?; ok {
		check_target(g, t) or_return
		if e, is_step := t.(core.Step); is_step {
			v.preview_path[0] = core.connect(g, step_start(g, e), e) or_return
			playing = core.timed_init(g, v.preview_path[:], true) or_return
		}
	}
	v.preview = target
	v.preview_playing = playing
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
		arrive(v, g) or_return
	case .Back:
		// During a walk `shown_before` is the walk's start node.
		v.node = v.shown_before
		stop_playing(v)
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
		if p, ok := &v.playing.?; ok && !v.walking {
			p.loop = v.loop // a walk never loops (plan #283 decision 4)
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
	case .History_Back:
		viewer_history_jump(v, g, v.history.cursor - 1) or_return
	case .History_Forward:
		viewer_history_jump(v, g, v.history.cursor + 1) or_return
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
// (ADR 0007); paused or scrubbing bypasses the chaser. A walk that reaches its end arrives in the same frame. With a
// preview set, the live state still advances (chaser included) and the preview's pose is returned instead, with
// mirror and swap applied, not chased.
viewer_update :: proc(v: ^Viewer, g: ^core.Graph, dt: f64) -> core.Position {
	target: core.Position
	frozen := v.paused || v.scrubbing
	if p, ok := &v.playing.?; ok {
		target = core.timed_at(p, g)
		if !frozen {
			core.timed_progress(
				p,
				g,
				dt * SPEEDS[v.speed_index] * (WALK_SPEEDUP if v.walking else 1),
			)
			if v.walking && p.at_end {
				// Only an allocation failure (options, history) can fail here: the pending step was connected by
				// `viewer_goto`. The viewer stays on the arrived node; the shell reports it (`viewer_take_error`).
				if err := arrive_walk(v, g); err != nil {
					v.last_error = err
				}
			}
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
	if t, ok := v.preview.?; ok {
		if p, playing := &v.preview_playing.?; playing {
			pos = core.timed_at(p, g)
			core.timed_progress(p, g, dt * SPEEDS[v.speed_index])
		} else {
			pos = g.nodes[t.(core.Entity_Node).node].position
		}
	}
	if v.mirror {
		pos = core.mirror(pos)
	}
	if v.swap {
		pos = core.swap_players(pos)
	}
	return pos
}
