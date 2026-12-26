package ui

import "core:strings"
import rl "vendor:raylib"

// The help overlay (#282, ADR 0009 d3.1/d10): every key of the viewer, generated from `BINDINGS`, `CAMERA_KEYS`,
// `CAMERA_RESET_KEY` and the mouse table, so it never drifts from them. `help_sections` and `help_layout` are pure
// (tested without a window); `help_draw` uses raylib. Opening and closing (F1, typed `?`, Esc) is `route`'s.

HELP_TITLE :: "Help - Esc, F1 or ? to close"
HELP_ALIAS_LABEL :: "F1 or ?"
HELP_ALIAS_JOIN :: " or " // the Focus_Search binding, then `SEARCH_ALIAS`: "Ctrl+F or /"
HELP_KEY_GAP :: 24 // between the key column and the text column
HELP_SCRIM_COLOR :: rl.Color{0, 0, 0, 140}
HELP_HEADING_COLOR :: rl.Color{64, 130, 220, 255}

Help_Group :: enum u8 {
	Navigation,
	Playback,
	View,
	Camera,
}

@(rodata)
HELP_GROUP_TITLES := [Help_Group]string {
	.Navigation = "Navigation",
	.Playback   = "Playback",
	.View       = "View",
	.Camera     = "Camera",
}

// HELP_MOUSE_TITLE is the section of the mouse rows, after the keyboard groups.
HELP_MOUSE_TITLE :: "Mouse"

// ACTION_GROUP is the section of every action; a new `Action` without a group does not compile.
@(rodata)
ACTION_GROUP := [Action]Help_Group {
	.Next_Transition   = .Navigation,
	.Prev_Transition   = .Navigation,
	.Play_Selected     = .Navigation,
	.Arrive            = .Navigation,
	.Back              = .Navigation,
	.Focus_Search      = .Navigation,
	.History_Back      = .Navigation,
	.History_Forward   = .Navigation,
	.Toggle_Play       = .Playback,
	.Speed_Down        = .Playback,
	.Speed_Up          = .Playback,
	.Toggle_Loop       = .Playback,
	.Toggle_Mirror     = .View,
	.Toggle_Swap       = .View,
	.Toggle_Style      = .View,
	.Cycle_Theme       = .View,
	.Cycle_Ghost       = .View,
	.Toggle_Panel      = .View,
	.Toggle_Help       = .View,
	.Camera_Preset_N   = .Camera,
	.Camera_Preset_E   = .Camera,
	.Camera_Preset_S   = .Camera,
	.Camera_Preset_W   = .Camera,
	.Camera_Preset_Top = .Camera,
}

Help_Row :: struct {
	keys, text: string,
}

Help_Section :: struct {
	title: string,
	rows:  []Help_Row,
}

// CAMERA_KEY_HELP describes the held camera keys, in the order they are listed.
@(rodata)
CAMERA_KEY_HELP := [Camera_Key]string {
	.Left  = "orbit left",
	.Right = "orbit right",
	.Up    = "orbit up",
	.Down  = "orbit down",
	.Home  = "zoom in",
	.End   = "zoom out",
}

HELP_RESET_TEXT :: "reset the view"

// HELP_MOUSE_ROWS are the mouse gestures that work today (the field's ↑/↓ and Enter ride along with the search rows:
// they are not bindings).
@(rodata)
HELP_MOUSE_ROWS := []Help_Row {
	{"Drag", "orbit the camera"},
	{"Wheel", "zoom"},
	{"Bar buttons and slider", "play, pause, scrub, speed, loop, mirror, swap"},
	{"Click a panel row", "select the transition"},
	{"Double-click a panel row", "play it"},
	{"Panel tabs", "switch tab"},
	{"History entry or its arrows", "jump there"},
	{"Hover a search result", "preview it (Up/Down in the field too)"},
	{"Click a search result", "go there (Enter in the field too)"},
	{"Refine + or -", "add an include or exclude tag chip"},
	{"A chip's x", "remove it"},
	{"Hover a mini-map node", "its name"},
	{"Click a mini-map node", "go there"},
}

// binding_keys is a binding's key with its modifiers ("Shift+Tab"); the help toggle shows its typed alias too.
@(private)
binding_keys :: proc(b: Binding) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for m in b.mods {
		strings.write_string(&sb, MODIFIER_LABELS[m])
	}
	strings.write_string(&sb, key_label(b.key))
	if b.action == .Toggle_Help {
		return HELP_ALIAS_LABEL
	}
	if b.action == .Focus_Search {
		strings.write_string(&sb, HELP_ALIAS_JOIN)
		strings.write_rune(&sb, SEARCH_ALIAS)
	}
	return strings.to_string(sb)
}

// help_sections lists every key. Without the modern path (`modern_available` false) the `MODERN_ONLY_ACTIONS` are
// left out: their keys do nothing. All in the temp allocator.
help_sections :: proc(modern_available: bool) -> []Help_Section {
	sections := make([dynamic]Help_Section, context.temp_allocator)
	for group in Help_Group {
		rows := make([dynamic]Help_Row, context.temp_allocator)
		for b in BINDINGS {
			if ACTION_GROUP[b.action] != group ||
			   (b.action in MODERN_ONLY_ACTIONS && !modern_available) {
				continue
			}
			append(&rows, Help_Row{binding_keys(b), ACTION_HINTS[b.action]})
		}
		if group == .Camera {
			for k in Camera_Key {
				append(&rows, Help_Row{key_label(CAMERA_KEYS[k]), CAMERA_KEY_HELP[k]})
			}
			append(&rows, Help_Row{key_label(CAMERA_RESET_KEY), HELP_RESET_TEXT})
		}
		append(&sections, Help_Section{HELP_GROUP_TITLES[group], rows[:]})
	}
	append(&sections, Help_Section{HELP_MOUSE_TITLE, HELP_MOUSE_ROWS})
	return sections[:]
}

HELP_COLUMNS :: 2

Help_Column :: struct {
	x:         f32, // left edge, relative to the box
	key_width: f32,
	width:     f32, // key column + gap + text column
	height:    f32, // headings and rows
}

Help_Layout :: struct {
	box:       Rect, // the panel, centred and clamped to the window
	columns:   [HELP_COLUMNS]Help_Column,
	column_of: []int, // per section: its column (greedy: the shorter one, so the box stays wide rather than tall)
	content_h: f32, // the full height of the content (may exceed `box.h`: the overflow is clipped)
}

// help_layout sizes the overlay to its content (`width` measures a string) and centres it in a `screen_w`×`screen_h`
// window; on a tiny window the box is the window and the content is clipped. Sections go in two columns. Pure; no
// negative size; `column_of` is in the temp allocator.
help_layout :: proc(
	sections: []Help_Section,
	screen_w, screen_h: f32,
	width: proc(s: string, data: rawptr) -> f32,
	data: rawptr,
) -> (
	l: Help_Layout,
) {
	l.column_of = make([]int, len(sections), context.temp_allocator)
	text_w: [HELP_COLUMNS]f32
	for s, i in sections {
		c := 0
		for k in 1 ..< HELP_COLUMNS {
			if l.columns[k].height < l.columns[c].height {
				c = k
			}
		}
		l.column_of[i] = c
		l.columns[c].height += PANEL_HEADING_HEIGHT + f32(len(s.rows)) * PANEL_LINE_HEIGHT
		for r in s.rows {
			l.columns[c].key_width = max(l.columns[c].key_width, width(r.keys, data))
			text_w[c] = max(text_w[c], width(r.text, data))
		}
	}
	x: f32 = PANEL_PAD
	tallest: f32
	for &c, k in l.columns {
		c.x = x
		c.width = c.key_width + HELP_KEY_GAP + text_w[k]
		x += c.width + HELP_KEY_GAP
		tallest = max(tallest, c.height)
	}
	w := x - HELP_KEY_GAP + PANEL_PAD
	l.content_h = PANEL_HEADING_HEIGHT + tallest + 2 * PANEL_PAD // the title row
	sw, sh := max(screen_w, 0), max(screen_h, 0)
	bw, bh := min(w, sw), min(l.content_h, sh)
	l.box = {(sw - bw) / 2, (sh - bh) / 2, bw, bh}
	return
}

// help_draw draws the overlay over everything (scene, panel, HUD) on a dimmed window.
help_draw :: proc(font: rl.Font, sections: []Help_Section, screen_w, screen_h: f32) {
	f := font
	l := help_layout(sections, screen_w, screen_h, measure_text, &f)
	rl.DrawRectangleRec({0, 0, screen_w, screen_h}, HELP_SCRIM_COLOR)
	rl.DrawRectangleRec({l.box.x, l.box.y, l.box.w, l.box.h}, PANEL_BACKDROP_COLOR)
	draw_panel_frame(l.box)
	rl.BeginScissorMode(i32(l.box.x), i32(l.box.y), i32(l.box.w), i32(l.box.h))
	defer rl.EndScissorMode()
	line :: proc(font: rl.Font, text: string, x, y, w: f32, color: rl.Color) {
		draw_text_fit(
			font,
			text,
			{x - HUD_TEXT_PADDING, y, w + 2 * HUD_TEXT_PADDING, PANEL_LINE_HEIGHT},
			color,
		)
	}
	top := l.box.y + PANEL_PAD
	line(font, HELP_TITLE, l.box.x + PANEL_PAD, top, l.box.w, HUD_TEXT_COLOR)
	ys: [HELP_COLUMNS]f32
	for &y in ys {
		y = top + PANEL_HEADING_HEIGHT
	}
	for s, i in sections {
		k := l.column_of[i]
		c := l.columns[k]
		x := l.box.x + c.x
		line(font, s.title, x, ys[k], c.width, HELP_HEADING_COLOR)
		ys[k] += PANEL_HEADING_HEIGHT
		for r in s.rows {
			line(font, r.keys, x, ys[k], c.key_width, HUD_TEXT_COLOR)
			line(
				font,
				r.text,
				x + c.key_width + HELP_KEY_GAP,
				ys[k],
				c.width - c.key_width - HELP_KEY_GAP,
				HUD_TEXT_DISABLED_COLOR,
			)
			ys[k] += PANEL_LINE_HEIGHT
		}
	}
}
