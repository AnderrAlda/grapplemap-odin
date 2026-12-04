package main

import "app:core"
import "app:render"
import "app:ui"
import "core:fmt"
import "core:strings"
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

// GATHER_KEYS are the search field's keys (ADR 0009 d3.2), reported besides the `BINDINGS` keys whether or not a
// binding uses them, so the field keeps Enter, Esc and the rest if the bindings change (`add` skips repeats).
@(private = "file", rodata)
GATHER_KEYS := []rl.KeyboardKey {
	.ENTER,
	.ESCAPE,
	.UP,
	.DOWN,
	.LEFT,
	.RIGHT,
	.HOME,
	.END,
	.BACKSPACE,
	.DELETE,
	.V,
}

// gather_frame_input reads one frame of keyboard input for `ui.route` (raylib; not unit-tested). Modifiers are left
// or right; the presses all carry the modifiers held this frame. The field's arrows, Backspace and Delete also report
// the OS key repeat (a held Backspace keeps deleting), except with Alt held: a held Alt+← must not walk the whole
// history. Slices are in the temp allocator.
@(private = "file")
gather_frame_input :: proc() -> (f: ui.Frame_Input) {
	if rl.IsKeyDown(.LEFT_SHIFT) || rl.IsKeyDown(.RIGHT_SHIFT) {
		f.mods += {.Shift}
	}
	if rl.IsKeyDown(.LEFT_CONTROL) || rl.IsKeyDown(.RIGHT_CONTROL) {
		f.mods += {.Ctrl}
	}
	if rl.IsKeyDown(.LEFT_ALT) || rl.IsKeyDown(.RIGHT_ALT) {
		f.mods += {.Alt}
	}
	presses := make([dynamic]ui.Key_Press, context.temp_allocator)
	pressed :: proc(k: rl.KeyboardKey, mods: bit_set[ui.Modifier]) -> bool {
		if rl.IsKeyPressed(k) {
			return true
		}
		#partial switch k {
		case .UP, .DOWN, .LEFT, .RIGHT, .BACKSPACE, .DELETE:
			return .Alt not_in mods && rl.IsKeyPressedRepeat(k)
		}
		return false
	}
	add :: proc(presses: ^[dynamic]ui.Key_Press, k: rl.KeyboardKey, mods: bit_set[ui.Modifier]) {
		for p in presses {
			if p.key == k {
				return
			}
		}
		if pressed(k, mods) {
			append(presses, ui.Key_Press{k, mods})
		}
	}
	for b in ui.BINDINGS {
		add(&presses, b.key, f.mods)
	}
	for k in GATHER_KEYS {
		add(&presses, k, f.mods)
	}
	f.presses = presses[:]

	runes := make([dynamic]rune, context.temp_allocator)
	for r := rl.GetCharPressed(); r != 0; r = rl.GetCharPressed() {
		append(&runes, r)
	}
	f.runes = runes[:]

	for k in ui.Camera_Key {
		if rl.IsKeyDown(ui.CAMERA_KEYS[k]) {
			f.camera_keys += {k}
		}
	}
	f.camera_reset = rl.IsKeyPressed(ui.CAMERA_RESET_KEY)
	if .Ctrl in f.mods && rl.IsKeyPressed(.V) {
		if c := rl.GetClipboardText(); c != nil {
			f.paste = strings.clone_from_cstring(c, context.temp_allocator)
		}
	}
	return f
}

// shell_apply runs one of `ui.SHELL_ACTIONS`. Their owners arrive later in phase 5, so for now they do nothing;
// without a panel there is no search field either (`route` gets `field_available = false`).
@(private = "file")
shell_apply :: proc(a: ui.Action) {
	#partial switch a {
	case .Toggle_Panel:
	// TODO(#281): show or hide the panel.
	case .Focus_Search:
	// TODO(#284): open the panel on the Search tab; `route` then focuses its field.
	case .Camera_Preset_N,
	     .Camera_Preset_E,
	     .Camera_Preset_S,
	     .Camera_Preset_W,
	     .Camera_Preset_Top:
	// TODO(#282): ease the camera to the preset.
	case .Toggle_Help:
	// TODO(#282): draw the help overlay while `Focus.help_open` (`route` already toggles it).
	}
}

// run_viewer opens the window and runs the viewer on `g` starting at `start`. Per frame: keys → `ui.route` →
// `viewer_apply` or `shell_apply`, camera input → `camera_apply`, `viewer_update` → `camera_follow` → `draw_scene`.
// Returns the exit code.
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
	focus: ui.Focus

	// `--actions` (debug builds): replayed on the first frame (`frame == 0`) through `ui.route` and the same dispatch
	// as the keys.
	scripted, _ := ui.actions_from_names(state.actions)
	defer delete(scripted)

	frame := 0
	for !rl.WindowShouldClose() {
		dt := f64(rl.GetFrameTime())

		keys := gather_frame_input()
		if frame == 0 {
			keys.scripted = scripted
		}
		routed := ui.route(focus, keys, false)
		focus = routed.focus
		// TODO(#282): keep `help_open` once the overlay is drawn. Until then an invisible "open" help would swallow
		// the next Esc (ADR 0009 d3.1), so F1 and `?` stay harmless no-ops and Esc always goes back.
		focus.help_open = false
		for a in routed.actions {
			if ui.action_is_shell(a) {
				shell_apply(a)
			} else if err := ui.viewer_apply(&v, g, a); err != nil {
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

		input := ui.Camera_Input {
			keys  = routed.camera_keys,
			reset = routed.camera_reset,
		}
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
