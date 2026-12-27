package main

import "app:core"
import "app:render"
import "app:ui"
import "core:fmt"
import "core:strings"
import rl "vendor:raylib"
import "vendor:raylib/rlgl"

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
// history. The clipboard is read only for Ctrl+V while the search field is focused (`field_focused`, last frame's
// focus): nothing else uses it (#295). Slices are in the temp allocator.
@(private = "file")
gather_frame_input :: proc(field_focused: bool) -> (f: ui.Frame_Input) {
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
	if field_focused && .Ctrl in f.mods && rl.IsKeyPressed(.V) {
		if c := rl.GetClipboardText(); c != nil {
			f.paste = strings.clone_from_cstring(c, context.temp_allocator)
		}
	}
	return f
}

// preset_for_action maps a `Camera_Preset_*` action to its preset; `ok` is false for any other action.
@(private = "file")
preset_for_action :: proc(a: ui.Action) -> (p: ui.Camera_Preset, ok: bool) {
	#partial switch a {
	case .Camera_Preset_N:
		return .N, true
	case .Camera_Preset_E:
		return .E, true
	case .Camera_Preset_S:
		return .S, true
	case .Camera_Preset_W:
		return .W, true
	case .Camera_Preset_Top:
		return .Top, true
	}
	return {}, false
}

// shell_apply runs one of `ui.SHELL_ACTIONS`: the panel toggle, the search focus (opens the panel on Search) and the
// camera presets; `Toggle_Help` needs nothing (`route` already toggled `Focus.help_open`, which the frame draws). A
// preset is returned, not started: the frame starts it after its input cancelled any running ease, so a held arrow or a drag does not
// swallow the key press.
@(private = "file")
shell_apply :: proc(
	a: ui.Action,
	panel: ^ui.Panel,
	focus: ^ui.Focus,
) -> (
	preset: Maybe(ui.Camera_Preset),
) {
	#partial switch a {
	case .Toggle_Panel:
		panel.open = !panel.open
		if !panel.open {
			focus.field_focused = false // ADR 0009 d3: the field loses focus when the panel collapses
			panel.captures = false // a stale capture would come back if the panel reopens under the help (#302)
		}
	case .Focus_Search:
		ui.panel_focus_search(panel, focus)
	case .Camera_Preset_N,
	     .Camera_Preset_E,
	     .Camera_Preset_S,
	     .Camera_Preset_W,
	     .Camera_Preset_Top:
		if p, ok := preset_for_action(a); ok {
			preset = p
		}
	case .Toggle_Help:
	}
	return
}

// run_viewer opens the window and runs the viewer on `g` starting at `start`. Per frame: keys → `ui.route` →
// `viewer_apply` or `shell_apply`, mouse → panel, HUD and mini-map, camera input → `camera_apply`, `viewer_update` →
// `camera_follow` → `draw_scene`, then the HUD, the mini-map, the panel and the help on top.
// Returns the exit code.
@(private)
run_viewer :: proc(state: ^App_State, g: ^core.Graph, start: core.Named_Entity) -> int {
	v: ui.Viewer // by pointer only: `playing.path` borrows `v.path`
	defer ui.viewer_destroy(&v)
	if err := ui.viewer_init(&v, g, start); err != nil {
		fmt.eprintln(format_load_error(err, context.temp_allocator))
		return EXIT_LOAD_ERROR
	}
	// Before the window: it needs no GL, and a failure does not flash a window.
	search_idx, idx_err := core.search_index_build(g)
	if idx_err != nil {
		fmt.eprintln(format_load_error(idx_err, context.temp_allocator))
		return EXIT_LOAD_ERROR
	}
	defer core.search_index_destroy(&search_idx)
	search: ui.Search_State
	ui.search_state_init(&search)
	defer ui.search_state_destroy(&search)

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
	panel: ui.Panel
	ui.panel_init(&panel)
	minimap := ui.minimap_init()
	defer ui.minimap_destroy(&minimap)

	shown := ui.viewer_update(&v, g, 0)
	cam := render.viewer_camera(shown)
	focus: ui.Focus
	ease: ui.Camera_Ease

	// `--actions` (debug builds): replayed on the first frame (`frame == 0`) through `ui.route` and the same dispatch
	// as the keys.
	scripted, _ := ui.actions_from_names(state.actions)
	defer delete(scripted)

	timing: ^Ui_Timing // `--ui-timing` (debug builds): CPU time of the UI code per frame
	when ODIN_DEBUG {
		if state.ui_timing {
			timing = new(Ui_Timing)
			timing.enabled = true
		}
	}
	defer if timing != nil {
		fmt.eprintln(ui_timing_report(timing))
		free(timing)
	}

	frame := 0
	for !rl.WindowShouldClose() {
		dt := f64(rl.GetFrameTime())

		keys := gather_frame_input(focus.field_focused)
		if frame == 0 {
			keys.scripted = scripted
		}
		routed := ui.route(focus, keys, true) // there is always a panel; `panel_field_focus` hides an unshown field
		focus = routed.focus
		pending_preset: Maybe(ui.Camera_Preset)
		for a in routed.actions {
			if ui.action_is_shell(a) {
				if p, ok := shell_apply(a, &panel, &focus).?; ok {
					pending_preset = p
				}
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
		wheel := rl.GetMouseWheelMove()
		if focus.help_open &&
		   !hud.captures &&
		   !(panel.open && panel.captures) &&
		   !minimap.captures {
			// The open help captures the mouse: the camera, the panel, the HUD and the mini-map see none of it. A press
			// that began on one of them before F1 keeps its owner until the release (masking it mid-drag would send
			// the scrub slider to 0, and the mini-map would never see the release).
			mouse = {
				pos = {-1, -1},
			}
			wheel = 0
		}
		// Layout in screen units; the GL viewport (below) is in render pixels (they differ on HiDPI).
		screen_w, screen_h := f32(rl.GetScreenWidth()), f32(rl.GetScreenHeight())
		pl := ui.panel_layout(screen_w, screen_h, panel.open)
		layout := ui.hud_layout(pl.scene)
		content: ui.Position_Content
		search_ctx := ui.Search_Context {
			state = &search,
			idx = &search_idx,
			focused = focus.field_focused,
			keys = {
				text = routed.text,
				up = routed.field_up,
				down = routed.field_down,
				enter = routed.field_enter,
				esc = routed.field_esc,
			},
			width = ui.measure_text,
			data = &font,
		}
		tick := ui_timing_start(timing)
		if panel.open {
			content = ui.position_content(&v, g, pl.body.w, ui.measure_text, &font)
			if err := ui.panel_update(
				&panel,
				&v,
				g,
				pl,
				content,
				mouse,
				wheel,
				rl.GetTime(),
				&search_ctx,
			); err != nil {
				fmt.eprintln(format_load_error(err, context.temp_allocator))
			}
		}
		ui_timing_stop(timing, tick, .Logic)
		focus.field_focused = ui.panel_field_focus(
			&panel,
			pl,
			mouse,
			focus.field_focused,
			search_ctx.event,
		)
		search_ctx.focused = focus.field_focused
		// The preview follows the Search tab every frame (the same target keeps its animation); a goto clears it first.
		preview := search_ctx.event.preview if ui.field_shown(&panel) else nil
		if err := ui.viewer_set_preview(&v, g, preview); err != nil {
			fmt.eprintln(format_load_error(err, context.temp_allocator))
		}
		if target, ok := search_ctx.event.goto.?; ok {
			if err := ui.viewer_goto(&v, g, target); err != nil {
				fmt.eprintln(format_load_error(err, context.temp_allocator))
			}
		}
		// A press on the panel never reaches the HUD under it (an overlaid panel).
		hud_mouse := mouse
		if !hud.captures && ui.panel_captures_mouse(pl, &panel, mouse.pos) {
			hud_mouse = {
				pos = {-1, -1},
			}
		}
		if err := ui.hud_update(&hud, &v, g, layout, hud_mouse); err != nil {
			fmt.eprintln(format_load_error(err, context.temp_allocator))
		}

		// The mini-map (#285): re-laid out only when the current node changes (a walk keeps the old map until it
		// arrives). The mouse over the panel or a drag that began on the HUD never reaches it, but a press that began
		// on the map keeps it until the release (released over the panel, it would stay captured).
		tick = ui_timing_start(timing)
		if err := ui.minimap_relayout(&minimap, g, v.node.node); err != nil {
			fmt.eprintln(format_load_error(err, context.temp_allocator))
		}
		minimap_box, _ := ui.minimap_layout(pl.scene)
		minimap_mouse := mouse if minimap.captures else hud_mouse
		if hud.captures {
			minimap_mouse = {
				pos = {-1, -1},
			}
		}
		if target, ok := ui.minimap_update(&minimap, minimap_box, minimap_mouse).?; ok {
			if err := ui.viewer_goto(&v, g, target); err != nil {
				fmt.eprintln(format_load_error(err, context.temp_allocator))
			}
		}

		ui_timing_stop(timing, tick, .Logic)

		// Only the mouse is captured by the help; the other keys act as if it were not there (ADR 0009 d3.1).
		input := ui.Camera_Input {
			keys  = routed.camera_keys,
			reset = routed.camera_reset,
		}
		if !ui.hud_captures_mouse(&hud, layout, mouse.pos) &&
		   !ui.panel_captures_mouse(pl, &panel, mouse.pos) &&
		   !ui.minimap_captures_mouse(&minimap, minimap_box, mouse.pos) {
			if mouse.down && !focus.help_open {
				d := rl.GetMouseDelta()
				input.drag = {f64(d.x), f64(d.y)}
			}
			input.wheel = f64(wheel)
		}
		if ui.camera_input_takes_over(input) {
			ui.camera_ease_cancel(&ease)
		}
		if p, ok := pending_preset.?; ok {
			ui.camera_preset_start(&ease, cam, p) // after the cancel: a held arrow does not eat the key press
		}
		ui.camera_apply(&cam, input, dt)
		ui.camera_ease_step(&ease, &cam, dt)

		shown = ui.viewer_update(&v, g, dt)
		if err := ui.viewer_take_error(&v); err != nil {
			fmt.eprintln(format_load_error(err, context.temp_allocator))
		}
		render.camera_follow(&cam, render.camera_offset_for(shown), dt)

		when ODIN_DEBUG {
			if modern_ok {
				render.hot_reload_poll(&modern, &hot, rl.GetTime())
			}
		}
		rl.BeginDrawing()
		rl.ClearBackground(BACKGROUND) // the part of the window the scene's viewport leaves out
		// A minimised window can report a zero size: skip drawing (the clock keeps running), no NaN projection.
		w, h := rl.GetRenderWidth(), rl.GetRenderHeight()
		if w > 0 && h > 0 && pl.scene.w > 0 && pl.scene.h > 0 {
			// The scene's rect in render pixels (GL's origin is the bottom-left, the scene spans the full height).
			k := f32(w) / max(screen_w, 1)
			rlgl.Viewport(i32(pl.scene.x * k), 0, i32(pl.scene.w * k), i32(pl.scene.h * k))
			aspect := f64(pl.scene.w) / f64(pl.scene.h)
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
		rlgl.Viewport(0, 0, w, h)
		ui.hud_draw(font, &v, g, layout, hud_mouse)
		ui_timing_flush(timing, .Pre_Flush)
		_ = ui.scissor_cuts_take() // reset the cut count before the UI draws
		tick = ui_timing_start(timing)
		ui.minimap_draw(font, &minimap, &v, g, minimap_box)
		ui_timing_stop(timing, tick, .Minimap_Draw)
		ui_timing_flush(timing, .Minimap_Submit)
		tick = ui_timing_start(timing)
		ui.panel_draw(font, &panel, &v, g, pl, content, mouse, &search_ctx)
		ui_timing_stop(timing, tick, .Panel_Draw)
		ui_timing_flush(timing, .Panel_Submit)
		if timing != nil {
			timing.cuts = ui.scissor_cuts_take()
		}
		if focus.help_open {
			ui.help_draw(font, ui.help_sections(v.modern_available), screen_w, screen_h)
		}
		rl.EndDrawing()
		ui_timing_end_frame(timing)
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
