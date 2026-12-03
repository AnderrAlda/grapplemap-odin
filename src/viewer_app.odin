package main

import "app:core"
import "app:render"
import "app:ui"
import "core:fmt"
import rl "vendor:raylib"

// The window: the interactive viewer (`run_viewer`) or, with no database, a placeholder (`run_placeholder`).

NO_DATABASE_TEXT :: "no database: use --load <file>"
EMPTY_DATABASE_TEXT :: "database has no positions"

// open_window opens the resizable, HiDPI, vsynced, 4× MSAA window. `Esc` is the viewer's `Back`, so raylib's exit key
// is disabled: the window closes with its button.
@(private = "file")
open_window :: proc(state: ^App_State) -> bool {
	flags := rl.ConfigFlags{.WINDOW_RESIZABLE, .WINDOW_HIGHDPI, .VSYNC_HINT, .MSAA_4X_HINT}
	if state.headless {
		flags += {.WINDOW_HIDDEN}
	}
	rl.SetConfigFlags(flags)
	rl.InitWindow(WINDOW_WIDTH, WINDOW_HEIGHT, WINDOW_TITLE)
	if !rl.IsWindowReady() {
		// No CloseWindow here: raylib never set up rlgl, and closing would dereference its null GL procs.
		fmt.eprintln("error: no GL context")
		return false
	}
	rl.SetTargetFPS(TARGET_FPS) // VSYNC_HINT is only a hint (hidden windows, Xvfb)
	rl.SetExitKey(.KEY_NULL)
	return true
}

// run_placeholder shows `text` until the window closes (or `--frames` frames). Returns the exit code.
@(private)
run_placeholder :: proc(state: ^App_State, text: string) -> int {
	if !open_window(state) {
		return EXIT_RENDER_ERROR
	}
	defer rl.CloseWindow()
	frame := 0
	for !rl.WindowShouldClose() {
		rl.BeginDrawing()
		rl.ClearBackground(BACKGROUND)
		rl.DrawText(fmt.ctprintf("%s", text), 32, 32, 24, rl.RAYWHITE)
		rl.EndDrawing()
		free_all(context.temp_allocator)
		frame += 1
		if state.max_frames > 0 && frame >= state.max_frames {
			break
		}
	}
	return 0
}

// save_screenshot writes the window's last drawn frame to `path` (`--screenshot`, debug builds; the docs' PNGs).
// The server's Xvfb has no screenshot tool, so the app captures itself.
@(private = "file")
save_screenshot :: proc(path: string) -> bool {
	img := rl.LoadImageFromScreen()
	defer rl.UnloadImage(img)
	if !rl.ExportImage(img, fmt.ctprintf("%s", path)) {
		fmt.eprintfln("error: cannot write %s", path)
		return false
	}
	return true
}

// run_viewer opens the window and runs the viewer on `g` starting at `start`. Per frame: actions → `viewer_apply`,
// camera input → `camera_apply`, `viewer_update` → `camera_follow` → `draw_scene`. Returns the exit code.
@(private)
run_viewer :: proc(state: ^App_State, g: ^core.Graph, start: core.Named_Entity) -> int {
	v: ui.Viewer // by pointer only: `playing.path` borrows `v.path`
	defer ui.viewer_destroy(&v)
	if err := ui.viewer_init(&v, g, start); err != nil {
		fmt.eprintln(format_load_error(err, context.temp_allocator))
		return EXIT_LOAD_ERROR
	}
	if !open_window(state) {
		return EXIT_RENDER_ERROR
	}
	defer rl.CloseWindow()
	scene: render.Reference_Renderer
	if err := render.reference_init(&scene); err != .None {
		fmt.eprintfln("error: reference renderer: %v", err)
		return EXIT_RENDER_ERROR
	}
	defer render.reference_destroy(&scene)
	// The modern path is optional: if it fails to start the viewer falls back to the reference one (ADR 0008 d11).
	modern: render.Modern_Renderer
	modern_ok := true
	if err := render.modern_init(&modern); err != .None {
		fmt.eprintfln("warning: modern renderer: %v; using the reference path", err)
		modern_ok = false
	}
	defer if modern_ok {
		render.modern_destroy(&modern)
	}
	ui.viewer_set_style(&v, viewer_style(state), modern_ok)
	// Shader hot reload (debug builds, modern renderer only).
	when ODIN_DEBUG {
		hot: render.Hot_Reload
		render.hot_reload_init(&hot, render.HOT_RELOAD_SHADER_DIR, rl.GetTime())
	}

	codepoints := ui.font_codepoints(g)
	defer delete(codepoints)
	font := ui.font_load(codepoints, rl.GetWindowScaleDPI().y)
	defer ui.font_unload(font)
	hud: ui.Hud
	ui.hud_init(&hud)

	shown := ui.viewer_update(&v, g, 0)
	cam := render.viewer_camera(shown)
	actions: [dynamic]ui.Action
	defer delete(actions)

	// `--actions` (debug builds): replayed on frame 1 through `viewer_apply`, the path the keys take.
	scripted, _ := ui.actions_from_names(state.actions)
	defer delete(scripted)

	frame := 0
	for !rl.WindowShouldClose() {
		dt := f64(rl.GetFrameTime())

		clear(&actions)
		ui.poll_actions(&actions)
		if frame == 0 {
			append(&actions, ..scripted)
		}
		for a in actions {
			if err := ui.viewer_apply(&v, g, a); err != nil {
				fmt.eprintln(format_load_error(err, context.temp_allocator))
			}
		}

		mp := rl.GetMousePosition()
		mouse := ui.Mouse_State {
			pos      = {mp.x, mp.y},
			down     = rl.IsMouseButtonDown(.LEFT),
			pressed  = rl.IsMouseButtonPressed(.LEFT),
			released = rl.IsMouseButtonReleased(.LEFT),
		}
		layout := ui.hud_layout(
			f32(rl.GetScreenWidth()),
			f32(rl.GetScreenHeight()),
			len(v.options),
			v.selected,
		)
		if err := ui.hud_update(&hud, &v, g, layout, mouse, rl.GetTime()); err != nil {
			fmt.eprintln(format_load_error(err, context.temp_allocator))
		}

		input: ui.Camera_Input
		input.keys, input.reset = ui.poll_camera_keys()
		if !ui.hud_captures_mouse(&hud, layout, mouse.pos) {
			if mouse.down {
				d := rl.GetMouseDelta()
				input.drag = {f64(d.x), f64(d.y)}
			}
			input.wheel = f64(rl.GetMouseWheelMove())
		}
		ui.camera_apply(&cam, input, dt)

		shown = ui.viewer_update(&v, g, dt)
		render.camera_follow(&cam, render.camera_offset_for(shown), dt)

		when ODIN_DEBUG {
			if modern_ok {
				render.hot_reload_poll(&modern, &hot, rl.GetTime())
			}
		}
		rl.BeginDrawing()
		// A minimised window can report a zero size: skip drawing (the clock keeps running), no NaN projection.
		if w, h := rl.GetRenderWidth(), rl.GetRenderHeight(); w > 0 && h > 0 {
			aspect := f64(w) / f64(h)
			switch v.style {
			case .Modern:
				if err := render.modern_draw_scene(
					&modern,
					shown,
					cam,
					aspect,
					render.THEMES[v.theme],
					true,
					ui.viewer_ghost_slot(&v),
				); err != .None {
					rl.EndDrawing()
					fmt.eprintfln("error: draw: %v", err)
					return EXIT_RENDER_ERROR
				}
			case .Reference:
				if err := render.draw_scene(
					&scene,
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
			}
		}
		ui.hud_draw(font, &v, g, layout, mouse)
		rl.EndDrawing()
		free_all(context.temp_allocator)
		frame += 1
		if state.max_frames > 0 && frame >= state.max_frames {
			break
		}
	}
	if state.screenshot != "" && !save_screenshot(state.screenshot) {
		return EXIT_IO_ERROR
	}
	return 0
}
