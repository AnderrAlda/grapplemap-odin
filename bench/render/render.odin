// Render benchmark (phase 4, spec deliverable 7): plays `t337` on the reference and the modern path at 1920×1080
// with 4× MSAA and no vsync, one `glFinish` per frame so GPU time is inside the sample. Reports p50/p95/max per
// path and the GL renderer, with a verdict against TARGET_P95_MS. No optimisation lives here. Needs a display:
// `./build.sh bench-render`. The numbers measure latency per frame (draw + finish), not throughput.
package bench_render

import "app:core"
import "app:render"
import "app:ui"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:time"
import gl "vendor:OpenGL"
import rl "vendor:raylib"

DB_PATH :: #directory + "../../reference/GrappleMap/GrappleMap.txt"
ENTITY :: "t337"
WIDTH :: 1920
HEIGHT :: 1080
BENCH_FRAMES :: #config(BENCH_FRAMES, 600) // `-define:BENCH_FRAMES=n` only for smoke runs on software GL
BENCH_WARMUP :: #config(BENCH_WARMUP, 30)
FRAME_DT :: 1.0 / 60.0 // the playback clock advances as at 60 fps, whatever the real frame time
TARGET_P95_MS :: 16.6

EXIT_OK :: 0
EXIT_LOAD_ERROR :: 1
EXIT_RENDER_ERROR :: 2
EXIT_LEAK :: 3

Path :: enum {
	Reference,
	Modern,
	Modern_Ghost,
}

PATH_LABELS := [Path]string {
	.Reference    = "reference",
	.Modern       = "modern (Night, AA)",
	.Modern_Ghost = "modern + ghost (extra)",
}

main :: proc() {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	context.allocator = mem.tracking_allocator(&track)
	code := run()
	leaked := len(track.allocation_map) + len(track.bad_free_array)
	for _, entry in track.allocation_map {
		fmt.eprintfln("leak: %v bytes at %v", entry.size, entry.location)
	}
	mem.tracking_allocator_destroy(&track)
	os.exit(EXIT_LEAK if code == EXIT_OK && leaked > 0 else code)
}

run :: proc() -> int {
	data, read_err := os.read_entire_file(DB_PATH, context.allocator)
	if read_err != nil {
		fmt.eprintfln("error: cannot read %s: %s", DB_PATH, os.error_string(read_err))
		fmt.eprintln("run git submodule update --init")
		return EXIT_LOAD_ERROR
	}
	defer delete(data)
	g, load_err := core.load_graph(data)
	if load_err != nil {
		fmt.eprintfln("error: load_graph: %v", load_err)
		return EXIT_LOAD_ERROR
	}
	defer core.graph_destroy(&g)
	start, found := core.named_entity(&g, ENTITY)
	if !found {
		fmt.eprintfln("error: no position or transition named %q", ENTITY)
		return EXIT_LOAD_ERROR
	}

	// Hidden window, the viewer's flags minus VSYNC_HINT; the output says if the driver ignored MSAA.
	rl.SetConfigFlags({.MSAA_4X_HINT, .WINDOW_HIDDEN})
	rl.InitWindow(WIDTH, HEIGHT, "grapplemap render bench")
	if !rl.IsWindowReady() {
		fmt.eprintln("error: no GL context (needs a display; see ./build.sh bench-render)")
		return EXIT_RENDER_ERROR
	}
	defer rl.CloseWindow()
	rl.ClearWindowState({.VSYNC_HINT}) // the driver may default to vsync
	rl.SetTargetFPS(0)

	scene: render.Reference_Renderer
	if err := render.reference_init(&scene); err != .None {
		fmt.eprintfln("error: reference renderer: %v", err)
		return EXIT_RENDER_ERROR
	}
	defer render.reference_destroy(&scene)
	modern: render.Modern_Renderer
	if err := render.modern_init(&modern); err != .None {
		fmt.eprintfln("error: modern renderer: %v", err)
		return EXIT_RENDER_ERROR
	}
	defer render.modern_destroy(&modern)

	samples: i32
	gl.GetIntegerv(gl.SAMPLES, &samples)
	fmt.printfln("GL renderer: %s", gl.GetString(gl.RENDERER))
	fmt.printfln(
		"%dx%d, MSAA samples=%d, %s, %d frames (+%d warm-up) per path",
		rl.GetRenderWidth(),
		rl.GetRenderHeight(),
		samples,
		ENTITY,
		BENCH_FRAMES,
		BENCH_WARMUP,
	)

	comparable := rl.GetRenderWidth() == WIDTH && rl.GetRenderHeight() == HEIGHT
	if !comparable {
		fmt.printfln(
			"warning: the window is not %dx%d: numbers are not comparable with the target",
			WIDTH,
			HEIGHT,
		)
	}
	verdict_ok := true
	for path in Path {
		times: [BENCH_FRAMES]f64
		if code := bench_path(path, &g, start, &scene, &modern, times[:]); code != EXIT_OK {
			return code
		}
		s := summarize(times[:])
		fmt.printfln(
			"%-24s p50 %7.2f ms  p95 %7.2f ms  max %7.2f ms",
			PATH_LABELS[path],
			s.p50,
			s.p95,
			s.max,
		)
		if path == .Modern && s.p95 > TARGET_P95_MS {
			verdict_ok = false
		}
	}
	if !comparable {
		fmt.printfln("verdict: not comparable (window size differs from %dx%d)", WIDTH, HEIGHT)
	} else if verdict_ok {
		fmt.printfln("verdict: modern p95 <= %.1f ms: target met", TARGET_P95_MS)
	} else {
		fmt.printfln(
			"verdict: modern p95 > %.1f ms: target MISSED (escalate with these numbers)",
			TARGET_P95_MS,
		)
	}
	return EXIT_OK
}

// bench_path plays `start` with the viewer's own `ui.Viewer` and camera (same frame sequence on every path) and
// stores the milliseconds of each timed frame in `out` (len BENCH_FRAMES).
bench_path :: proc(
	path: Path,
	g: ^core.Graph,
	start: core.Named_Entity,
	scene: ^render.Reference_Renderer,
	modern: ^render.Modern_Renderer,
	out: []f64,
) -> int {
	v: ui.Viewer // by pointer only (see ui.Viewer)
	defer ui.viewer_destroy(&v)
	if err := ui.viewer_init(&v, g, start); err != nil {
		fmt.eprintfln("error: viewer_init: %v", err)
		return EXIT_LOAD_ERROR
	}
	shown := ui.viewer_update(&v, g, 0)
	cam := render.viewer_camera(shown)
	aspect := f64(rl.GetRenderWidth()) / f64(rl.GetRenderHeight())
	ghost := render.Ghost.Player_0 if path == .Modern_Ghost else render.Ghost.None

	for frame in 0 ..< BENCH_WARMUP + BENCH_FRAMES {
		shown = ui.viewer_update(&v, g, FRAME_DT)
		render.camera_follow(&cam, render.camera_offset_for(shown), FRAME_DT)
		start_tick := time.tick_now()
		rl.BeginDrawing()
		switch path {
		case .Reference:
			if err := render.draw_scene(
				scene,
				shown,
				cam,
				aspect,
				render.COLOR_BACKGROUND_WHITE,
				.Quads,
			); err != .None {
				rl.EndDrawing()
				fmt.eprintfln("error: draw: %v", err)
				return EXIT_RENDER_ERROR
			}
		case .Modern, .Modern_Ghost:
			if err := render.modern_draw_scene(
				modern,
				shown,
				cam,
				aspect,
				render.THEMES[.Night],
				true,
				ghost,
			); err != .None {
				rl.EndDrawing()
				fmt.eprintfln("error: draw: %v", err)
				return EXIT_RENDER_ERROR
			}
		}
		rl.EndDrawing()
		gl.Finish()
		elapsed := time.duration_milliseconds(time.tick_since(start_tick))
		if frame >= BENCH_WARMUP {
			out[frame - BENCH_WARMUP] = elapsed
		}
		free_all(context.temp_allocator)
	}
	return EXIT_OK
}
