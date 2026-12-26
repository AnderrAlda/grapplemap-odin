package main

import "app:core"
import "app:render"
import "app:ui"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strconv"
import rl "vendor:raylib"

WINDOW_WIDTH :: 1280
WINDOW_HEIGHT :: 720
WINDOW_TITLE :: "grapplemap-odin"
TARGET_FPS :: 60
TRACK_LEAKS :: ODIN_DEBUG

// Process exit codes, all distinct. 0 = success; 1/2 are left to the runtime and the shell.
EXIT_MEMORY_ERROR :: 3 // the leak tracker found a leak or a bad free (debug builds only)
EXIT_LOAD_ERROR :: 4 // the database was read but is not valid
EXIT_IO_ERROR :: 5 // the database could not be read (`--load`, or the default one with `--show`/`--image`)
EXIT_USAGE_ERROR :: 6 // bad command line (e.g. `--load` without a file, `--show` of an unknown entity)
EXIT_RENDER_ERROR :: 7 // no GL context, the renderer failed to start or the render failed (`--image`, window)
USAGE :: "usage: grapplemap [--headless] [--frames N] [--load <file>] [--show <entity>] [--style modern|reference]\n       grapplemap --image <entity> <out.png> [--size WxH] [--heading N|E|S|W] [--mirror] [--swap] [--load <file>] [--style modern|reference]"
BACKGROUND :: rl.Color{24, 26, 32, 255}

// App_State holds all mutable application state; it is passed explicitly.
App_State :: struct {
	headless:   bool,
	max_frames: int,
	load_path:  string, // `--load <file>`; "" = none
	show:       string, // `--show <entity>`: the viewer starts there; "" = node 0
	image:      Maybe(Image_Args), // `--image …` (image_cli.odin); nil = the window
	style:      Maybe(render.Render_Style), // `--style modern|reference`; nil = the mode's default (image_style)
	screenshot: string, // `--screenshot <file>` (debug builds): the viewer saves its last frame there; "" = no
	actions:    string, // `--actions A,B,…` (debug builds): ui.ACTION_NAMES applied on frame 1; "" = none
	ui_timing:  bool, // `--ui-timing` (debug builds): the viewer prints its per-frame UI CPU time on exit (ui_timing.odin)
}

// frames_label returns the text shown on the placeholder screen.
frames_label :: proc(frame: int, allocator := context.temp_allocator) -> string {
	return fmt.aprintf("grapplemap-odin  frame %d", frame, allocator = allocator)
}

main :: proc() {
	track: mem.Tracking_Allocator
	if TRACK_LEAKS {
		mem.tracking_allocator_init(&track, context.allocator)
		context.allocator = mem.tracking_allocator(&track)
	}

	code := run_app(os.args)

	if TRACK_LEAKS {
		has_problems := report_leaks(&track)
		mem.tracking_allocator_destroy(&track)
		if has_problems {
			code = EXIT_MEMORY_ERROR
		}
	}
	if code != 0 {
		os.exit(code)
	}
}

// run_app is everything `main` does except the leak report; it returns the exit code. All exits go through
// `main` so the leak report always runs.
@(private)
run_app :: proc(args: []string) -> int {
	state, ok := parse_args(args)
	if !ok {
		fmt.eprintln(USAGE)
		return EXIT_USAGE_ERROR
	}
	if img, has_image := state.image.?; has_image {
		return run_image(&state, img)
	}
	return run_with_default_db(&state, DEFAULT_DB_PATH)
}

// run_with_default_db loads `--load` or else `default_db`, resolves `--show` (both before any window) and runs the
// viewer. Without `--load` and with an unreadable default: `--show` is an I/O error, a plain run shows the
// placeholder window.
@(private)
run_with_default_db :: proc(state: ^App_State, default_db: string) -> int {
	path := state.load_path
	if path == "" {
		path = default_db
		if !os.exists(path) {
			if state.show != "" {
				fmt.eprintfln("error: --show: cannot read %s (use --load <file>)", path)
				return EXIT_IO_ERROR
			}
			return run_placeholder(state, NO_DATABASE_TEXT)
		}
	}
	g, code := load_summary(path)
	if code != 0 {
		return code
	}
	defer core.graph_destroy(&g)
	start := core.Named_Entity(core.Entity_Node{0})
	if state.show != "" {
		found: bool
		if start, found = core.named_entity(&g, state.show); !found {
			fmt.eprintfln("error: --show: no position or transition named %q", state.show)
			return EXIT_USAGE_ERROR
		}
	}
	// `--headless --load` stops here, before any raylib call (`--headless` alone opens a hidden window).
	if state.headless && state.load_path != "" {
		return 0
	}
	if len(g.nodes) == 0 {
		return run_placeholder(state, EMPTY_DATABASE_TEXT)
	}
	return run_viewer(state, &g, start)
}

// load_summary loads the database at `path` and prints its summary line to stdout; the caller frees the graph with
// `core.graph_destroy`. On failure it prints the error to stderr and returns EXIT_IO_ERROR or EXIT_LOAD_ERROR (and
// no graph).
@(private)
load_summary :: proc(path: string) -> (g: core.Graph, code: int) {
	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		fmt.eprintfln("error: cannot read %s: %s", path, os.error_string(read_err))
		return {}, EXIT_IO_ERROR
	}
	defer delete(data)

	// `load_graph` leaves its scratch in the temp allocator for the caller to free.
	defer free_all(context.temp_allocator)
	err: core.Error
	g, err = core.load_graph(data)
	if err != nil {
		fmt.eprintln(format_load_error(err, context.temp_allocator))
		return {}, EXIT_LOAD_ERROR
	}
	fmt.println(summary_line(&g, context.temp_allocator))
	return g, 0
}

// summary_line is the one-line `--load` report (docs/original.md §10.1 counts): `blocks` = named positions +
// transitions, `positions` = every position of every block, `anonymous` = nodes that are not named positions.
@(private)
summary_line :: proc(g: ^core.Graph, allocator := context.allocator) -> string {
	positions := g.named_count
	for e in g.edges {
		positions += len(e.sequence.positions)
	}
	return fmt.aprintf(
		"blocks=%d positions=%d named=%d transitions=%d nodes=%d anonymous=%d",
		g.named_count + len(g.edges),
		positions,
		g.named_count,
		len(g.edges),
		len(g.nodes),
		len(g.nodes) - g.named_count,
		allocator = allocator,
	)
}

// format_load_error renders a `core.Error` as `error: <kind> at line <n> (block <b>)`; line 0 and `NO_BLOCK` are
// omitted.
@(private)
format_load_error :: proc(err: core.Error, allocator := context.allocator) -> string {
	located :: proc(kind: any, line, block: int, allocator: mem.Allocator) -> string {
		b := fmt.aprintf("error: %v", kind, allocator = allocator)
		if line != 0 {
			b = fmt.aprintf("%s at line %d", b, line, allocator = allocator)
		}
		if block != core.NO_BLOCK {
			b = fmt.aprintf("%s (block %d)", b, block, allocator = allocator)
		}
		return b
	}
	switch e in err {
	case core.Parse_Error:
		return located(e.kind, e.line, e.block, allocator)
	case core.Graph_Error:
		return located(e.kind, e.line, e.block, allocator)
	case core.Json_Error:
		return fmt.aprintf("error: %v", e, allocator = allocator)
	case core.Export_Error:
		return fmt.aprintf("error: %v", e, allocator = allocator)
	case mem.Allocator_Error:
		return fmt.aprintf("error: out of memory (%v)", e, allocator = allocator)
	}
	return fmt.aprintf("error: %v", err, allocator = allocator)
}

// has_memory_problems reports whether the tracker holds a live allocation or a bad free.
// It does not print anything.
@(private)
has_memory_problems :: proc(track: ^mem.Tracking_Allocator) -> bool {
	return len(track.allocation_map) > 0 || len(track.bad_free_array) > 0
}

// report_leaks prints every live allocation and bad free to stderr.
// It returns true if there was at least one leak or bad free.
@(private)
report_leaks :: proc(track: ^mem.Tracking_Allocator) -> bool {
	for _, leak in track.allocation_map {
		fmt.eprintfln("leak: %v bytes at %v", leak.size, leak.location)
	}
	for bad in track.bad_free_array {
		fmt.eprintfln("bad free at %v", bad.location)
	}
	return has_memory_problems(track)
}

// parse_args reads `--headless`, `--frames N`, `--load <file>`, `--show <entity>`, `--style modern|reference`, the debug-only `--screenshot <file>`/`--actions <names>`/`--ui-timing` and the image options (parse_image_arg) from the
// command line. `ok` is false for `--load`/`--show` without a value, `--style` without a value or with another one, `--show` with `--image`, `--screenshot`/`--actions`/`--ui-timing` in a release build, `--ui-timing` with `--headless` or `--image`, `--actions` with a bad value, a malformed image option, an image option without
// `--image`, and `--image` with `--headless`; `--frames` is lenient.
@(private)
parse_args :: proc(args: []string) -> (state: App_State, ok: bool) {
	img := Image_Args {
		width  = render.IMAGE_DEFAULT_WIDTH,
		height = render.IMAGE_DEFAULT_HEIGHT,
		opts   = render.IMAGE_OPTIONS_DEFAULT,
	}
	image_options := false
	for i := 1; i < len(args); i += 1 {
		if handled, valid := parse_image_arg(args, &i, &img); handled {
			if !valid {
				return state, false
			}
			image_options = true
			continue
		}
		switch args[i] {
		case "--headless":
			state.headless = true
		case "--load":
			if i + 1 >= len(args) {
				return state, false
			}
			i += 1
			state.load_path = args[i]
		case "--show":
			if i + 1 >= len(args) {
				return state, false
			}
			i += 1
			state.show = args[i]
		case "--style":
			// Here, not in parse_image_arg: the viewer takes it too (phase 4 spec). The viewer ignores it until #236
			// wires the modern path; `--headless --load` (no window) accepts and ignores it.
			if i + 1 >= len(args) {
				return state, false
			}
			i += 1
			switch args[i] {
			case "modern":
				state.style = .Modern
			case "reference":
				state.style = .Reference
			case:
				return state, false
			}
		case "--screenshot", "--actions":
			// Debug-only (docs/screenshots, `./build.sh smoke`): a release build rejects them.
			if !ODIN_DEBUG || i + 1 >= len(args) {
				return state, false
			}
			i += 1
			if args[i - 1] == "--screenshot" {
				state.screenshot = args[i]
			} else {
				_, valid := ui.actions_from_names(args[i], context.temp_allocator)
				if !valid {
					return state, false
				}
				state.actions = args[i]
			}
		case "--ui-timing":
			if !ODIN_DEBUG {
				return state, false
			}
			state.ui_timing = true
		case "--frames":
			if i + 1 < len(args) {
				i += 1
				state.max_frames, _ = strconv.parse_int(args[i])
			}
		}
	}
	if image_options {
		if img.entity == "" || state.headless || state.ui_timing {
			return state, false
		}
		state.image = img
	}
	if state.ui_timing && state.headless {
		return state, false
	}
	if state.image != nil && state.show != "" {
		return state, false
	}
	return state, true
}
