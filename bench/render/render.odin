// Render benchmark (phase 4, spec deliverable 7): plays `t337` on the reference and the modern path into an offscreen
// framebuffer of BENCH_WIDTH×BENCH_HEIGHT with BENCH_SAMPLES× MSAA (its own, so the window and screen size do not
// matter: macOS clips a hidden window to the screen), no vsync, one `glFinish` per frame so GPU time is inside the
// sample. Each frame ends resolving the samples into a single-sample framebuffer of the same size (the viewer pays
// that resolve too, when the window is presented). Reports p50/p95/max per path, the modern path's GPU time per pass (`GL_TIME_ELAPSED` queries, #264) and
// the GL renderer, with a verdict against TARGET_P95_MS for the exact modern path and for it with the relaxed march
// (#264, PR 3: `Modern_Renderer.relaxed`, off in the viewer). No optimisation lives here. Needs a display:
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
import "vendor:raylib/rlgl"

DB_PATH :: #directory + "../../reference/GrappleMap/GrappleMap.txt"
ENTITY :: "t337"
BENCH_WIDTH :: 1920
BENCH_HEIGHT :: 1080
BENCH_SAMPLES :: 4
// The window is only the GL context: every frame goes to the offscreen target.
WINDOW_WIDTH :: 320
WINDOW_HEIGHT :: 180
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
	Modern_Relaxed,
	Modern_Ghost,
}

PASS_LABELS := [render.Modern_Pass]string {
	.Background = "pass 1 background",
	.Shadow     = "pass 2 shadow map",
	.Mat        = "pass 3 mat",
	.Bodies     = "pass 4 bodies",
	.Ghost      = "pass 5 ghost",
}

PATH_LABELS := [Path]string {
	.Reference      = "reference",
	.Modern         = "modern exact (Night, AA)",
	.Modern_Relaxed = "modern exact + relaxed",
	.Modern_Ghost   = "modern + ghost (extra)",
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

	// Hidden window without MSAA or vsync: only the GL context (the target carries the samples).
	rl.SetConfigFlags({.WINDOW_HIDDEN})
	rl.InitWindow(WINDOW_WIDTH, WINDOW_HEIGHT, "grapplemap render bench")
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

	target, target_ok := target_init() // after modern_init, which loads the GL procs
	defer target_destroy(&target)
	if !target_ok {
		fmt.eprintfln(
			"error: no complete %dx%d framebuffer with %d samples",
			BENCH_WIDTH,
			BENCH_HEIGHT,
			BENCH_SAMPLES,
		)
		return EXIT_RENDER_ERROR
	}
	timings: render.Pass_Timings
	has_timings := render.pass_timings_init(&timings)
	defer render.pass_timings_destroy(&timings)

	fmt.printfln("GL renderer: %s", gl.GetString(gl.RENDERER))
	fmt.printfln(
		"offscreen %dx%d, MSAA samples=%d, %s, %d frames (+%d warm-up) per path",
		target.width,
		target.height,
		target.samples,
		ENTITY,
		BENCH_FRAMES,
		BENCH_WARMUP,
	)
	if target.samples != BENCH_SAMPLES {
		fmt.printfln("warning: the driver gave %d samples, not %d", target.samples, BENCH_SAMPLES)
	}
	if !has_timings {
		fmt.println("warning: no GPU timer queries: frame times only")
	}

	p95: [Path]f64
	for path in Path {
		times: [BENCH_FRAMES]f64
		pass_storage: [render.Modern_Pass][BENCH_FRAMES]f64
		pass_ms: [render.Modern_Pass][]f64
		for &samples, pass in pass_storage {
			pass_ms[pass] = samples[:]
		}
		modern.timing = &timings if has_timings && path != .Reference else nil
		modern.relaxed = path == .Modern_Relaxed // the relaxed march of #264 (PR 3, block B), off elsewhere
		if code := bench_path(path, &g, start, &scene, &modern, &target, times[:], pass_ms);
		   code != EXIT_OK {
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
		if modern.timing != nil {
			for pass in render.Modern_Pass {
				if pass == .Ghost && path != .Modern_Ghost {
					continue
				}
				ps := summarize(pass_ms[pass])
				fmt.printfln(
					"  %-22s p50 %7.2f ms  p95 %7.2f ms  max %7.2f ms  (%4.1f%% of the frame p50)",
					PASS_LABELS[pass],
					ps.p50,
					ps.p95,
					ps.max,
					share_percent(ps.p50, s.p50),
				)
			}
			if all_zero(pass_ms[.Bodies]) {
				fmt.println("  warning: the timer queries read 0: the per-pass rows mean nothing")
			}
		}
		p95[path] = s.p95
	}
	modern.timing = nil
	modern.relaxed = false
	for path in ([?]Path{.Modern, .Modern_Relaxed}) {
		fmt.printfln(
			"verdict: %s p95 %.2f ms vs %.1f ms: %s",
			PATH_LABELS[path],
			p95[path],
			TARGET_P95_MS,
			verdict(
				p95[path],
				TARGET_P95_MS,
				int(target.width),
				int(target.height),
				int(target.samples),
				BENCH_WIDTH,
				BENCH_HEIGHT,
				BENCH_SAMPLES,
			),
		)
	}
	return EXIT_OK
}

// Bench_Target is the offscreen framebuffer every frame is drawn into: BENCH_SAMPLES-sample colour (RGBA8) and depth
// (24-bit) renderbuffers of BENCH_WIDTH×BENCH_HEIGHT, plus `resolve_fbo`, a single-sample RGBA8 one of the same
// size the samples are resolved into. `width`, `height` and `samples` are read back from GL.
Bench_Target :: struct {
	fbo, color, depth:      u32,
	resolve_fbo, resolved:  u32,
	width, height, samples: i32,
}

// target_init makes the target; false if a GL proc is missing or the framebuffer is incomplete (the caller still
// calls target_destroy). Leaves framebuffer 0 bound.
target_init :: proc() -> (t: Bench_Target, ok: bool) {
	procs := [?]rawptr {
		rawptr(gl.impl_GenRenderbuffers),
		rawptr(gl.impl_DeleteRenderbuffers),
		rawptr(gl.impl_BindRenderbuffer),
		rawptr(gl.impl_RenderbufferStorageMultisample),
		rawptr(gl.impl_GetRenderbufferParameteriv),
		rawptr(gl.impl_FramebufferRenderbuffer),
		rawptr(gl.impl_BlitFramebuffer),
	}
	for p in procs {
		if p == nil {
			return
		}
	}
	gl.GenFramebuffers(1, &t.fbo)
	gl.GenRenderbuffers(1, &t.color)
	gl.GenRenderbuffers(1, &t.depth)
	gl.BindRenderbuffer(gl.RENDERBUFFER, t.color)
	gl.RenderbufferStorageMultisample(
		gl.RENDERBUFFER,
		BENCH_SAMPLES,
		gl.RGBA8,
		BENCH_WIDTH,
		BENCH_HEIGHT,
	)
	gl.GetRenderbufferParameteriv(gl.RENDERBUFFER, gl.RENDERBUFFER_WIDTH, &t.width)
	gl.GetRenderbufferParameteriv(gl.RENDERBUFFER, gl.RENDERBUFFER_HEIGHT, &t.height)
	gl.BindRenderbuffer(gl.RENDERBUFFER, t.depth)
	gl.RenderbufferStorageMultisample(
		gl.RENDERBUFFER,
		BENCH_SAMPLES,
		gl.DEPTH_COMPONENT24,
		BENCH_WIDTH,
		BENCH_HEIGHT,
	)
	gl.GenRenderbuffers(1, &t.resolved)
	gl.BindRenderbuffer(gl.RENDERBUFFER, t.resolved)
	gl.RenderbufferStorage(gl.RENDERBUFFER, gl.RGBA8, BENCH_WIDTH, BENCH_HEIGHT)
	gl.BindRenderbuffer(gl.RENDERBUFFER, 0)
	gl.GenFramebuffers(1, &t.resolve_fbo)
	gl.BindFramebuffer(gl.FRAMEBUFFER, t.resolve_fbo)
	gl.FramebufferRenderbuffer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, t.resolved)
	if gl.CheckFramebufferStatus(gl.FRAMEBUFFER) != gl.FRAMEBUFFER_COMPLETE {
		gl.BindFramebuffer(gl.FRAMEBUFFER, 0)
		return
	}
	gl.BindFramebuffer(gl.FRAMEBUFFER, t.fbo)
	gl.FramebufferRenderbuffer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, t.color)
	gl.FramebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, t.depth)
	ok = gl.CheckFramebufferStatus(gl.FRAMEBUFFER) == gl.FRAMEBUFFER_COMPLETE
	if ok {
		gl.GetIntegerv(gl.SAMPLES, &t.samples) // of the bound (draw) framebuffer
	}
	gl.BindFramebuffer(gl.FRAMEBUFFER, 0)
	return
}

target_destroy :: proc(t: ^Bench_Target) {
	if t.fbo != 0 {
		gl.DeleteFramebuffers(1, &t.fbo)
	}
	if t.color != 0 {
		gl.DeleteRenderbuffers(1, &t.color)
	}
	if t.depth != 0 {
		gl.DeleteRenderbuffers(1, &t.depth)
	}
	if t.resolve_fbo != 0 {
		gl.DeleteFramebuffers(1, &t.resolve_fbo)
	}
	if t.resolved != 0 {
		gl.DeleteRenderbuffers(1, &t.resolved)
	}
	t^ = {}
}

// bench_path plays `start` with the viewer's own `ui.Viewer` and camera (same frame sequence on every path) and
// stores the milliseconds of each timed frame in `out` (len BENCH_FRAMES), all drawn into `target`. With
// `modern.timing` set, each modern pass's GPU milliseconds go to `pass_ms[pass]` (same length; 0 where it did not run).
bench_path :: proc(
	path: Path,
	g: ^core.Graph,
	start: core.Named_Entity,
	scene: ^render.Reference_Renderer,
	modern: ^render.Modern_Renderer,
	target: ^Bench_Target,
	out: []f64,
	pass_ms: [render.Modern_Pass][]f64,
) -> int {
	v: ui.Viewer // by pointer only (see ui.Viewer)
	defer ui.viewer_destroy(&v)
	if err := ui.viewer_init(&v, g, start); err != nil {
		fmt.eprintfln("error: viewer_init: %v", err)
		return EXIT_LOAD_ERROR
	}
	shown := ui.viewer_update(&v, g, 0)
	cam := render.viewer_camera(shown)
	aspect := f64(target.width) / f64(target.height)
	ghost := render.Ghost.Player_0 if path == .Modern_Ghost else render.Ghost.None

	for frame in 0 ..< BENCH_WARMUP + BENCH_FRAMES {
		shown = ui.viewer_update(&v, g, FRAME_DT)
		render.camera_follow(&cam, render.camera_offset_for(shown), FRAME_DT)
		start_tick := time.tick_now()
		rl.BeginDrawing()
		gl.BindFramebuffer(gl.FRAMEBUFFER, target.fbo)
		// Left as is for the window too: nothing is drawn to it (it is only the GL context).
		gl.Viewport(0, 0, target.width, target.height)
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
				end_frame(target)
				fmt.eprintfln("error: draw: %v", err)
				return EXIT_RENDER_ERROR
			}
		case .Modern, .Modern_Relaxed, .Modern_Ghost:
			if err := render.modern_draw_scene(
				modern,
				shown,
				cam,
				aspect,
				render.THEMES[.Night],
				true,
				ghost,
			); err != .None {
				end_frame(target)
				fmt.eprintfln("error: draw: %v", err)
				return EXIT_RENDER_ERROR
			}
		}
		end_frame(target)
		gl.Finish()
		elapsed := time.duration_milliseconds(time.tick_since(start_tick))
		if frame >= BENCH_WARMUP {
			out[frame - BENCH_WARMUP] = elapsed
			if modern.timing != nil {
				ns := render.pass_timings_read(modern.timing)
				for pass in render.Modern_Pass {
					pass_ms[pass][frame - BENCH_WARMUP] = ns_to_ms(ns[pass])
				}
			}
		}
		free_all(context.temp_allocator)
	}
	return EXIT_OK
}

// end_frame flushes raylib's batch into the target, resolves its samples into `resolve_fbo`, binds the window again
// and ends raylib's frame.
end_frame :: proc(target: ^Bench_Target) {
	rlgl.DrawRenderBatchActive()
	gl.BindFramebuffer(gl.READ_FRAMEBUFFER, target.fbo)
	gl.BindFramebuffer(gl.DRAW_FRAMEBUFFER, target.resolve_fbo)
	gl.BlitFramebuffer(
		0,
		0,
		target.width,
		target.height,
		0,
		0,
		target.width,
		target.height,
		gl.COLOR_BUFFER_BIT,
		gl.NEAREST,
	)
	gl.BindFramebuffer(gl.FRAMEBUFFER, 0)
	rl.EndDrawing()
}
