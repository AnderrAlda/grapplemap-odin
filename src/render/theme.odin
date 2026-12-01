package render

import "app:core"

// Theme is a colour and light preset of the modern renderer (phase 4 spec, `theme.odin`). Colours are RGB in [0, 1],
// display values like the original's `core.PLAYER_COLORS` (whether #235 shades in linear space is ADR 0008's call);
// `key`, `fill`, `rim` and `ambient` are light strengths that scale the rig's terms (`light_rig.odin`).
Theme :: struct {
	name:              string,
	background_top:    core.V3,
	background_bottom: core.V3,
	mat:               core.V3,
	mat_seam:          core.V3,
	players:           [core.PLAYER_COUNT]core.V3,
	key:               f64,
	fill:              f64,
	rim:               f64,
	ambient:           f64,
}

// Theme_Id selects a preset of `THEMES`. Night is first, so the zero value is the default theme.
Theme_Id :: enum {
	Night,
	Day,
	Classic,
}

// Night: dark background and mat, saturated players, strong rim to separate the bodies from the background.
NIGHT_BACKGROUND_TOP :: core.V3{0.10, 0.11, 0.15}
NIGHT_BACKGROUND_BOTTOM :: core.V3{0.03, 0.035, 0.05}
NIGHT_MAT :: core.V3{0.16, 0.18, 0.22}
NIGHT_MAT_SEAM :: core.V3{0.08, 0.09, 0.11}
NIGHT_PLAYER_0 :: core.V3{0.85, 0.24, 0.22}
NIGHT_PLAYER_1 :: core.V3{0.26, 0.46, 0.95}
NIGHT_KEY :: 0.9
NIGHT_FILL :: 0.3
NIGHT_RIM :: 0.6
NIGHT_AMBIENT :: 0.15

// Day: light background, tatami-coloured mat, softer rim.
DAY_BACKGROUND_TOP :: core.V3{0.93, 0.95, 0.98}
DAY_BACKGROUND_BOTTOM :: core.V3{0.78, 0.82, 0.88}
DAY_MAT :: core.V3{0.80, 0.76, 0.60}
DAY_MAT_SEAM :: core.V3{0.55, 0.50, 0.38}
DAY_PLAYER_0 :: core.V3{0.80, 0.18, 0.15}
DAY_PLAYER_1 :: core.V3{0.15, 0.35, 0.85}
DAY_KEY :: 1.0
DAY_FILL :: 0.45
DAY_RIM :: 0.35
DAY_AMBIENT :: 0.3

// Classic: the original's player colours (`core.PLAYER_COLORS`, not redefined) on its white background.
CLASSIC_MAT :: core.V3{0.92, 0.92, 0.92}
CLASSIC_MAT_SEAM :: core.V3{0.80, 0.80, 0.80}
CLASSIC_KEY :: 0.85
CLASSIC_FILL :: 0.4
CLASSIC_RIM :: 0.25
CLASSIC_AMBIENT :: LIGHT_AMBIENT_TOTAL

// THEMES holds the presets, cycled in `Theme_Id` order. A global variable, not `@(rodata)`: Classic's players are
// initialised from `core.PLAYER_COLORS`, which is a variable (Odin runs global initialisers at start-up, imported
// packages first). Read-only by convention: callers copy a preset (`theme := THEMES[id]`) and never write to it.
THEMES := [Theme_Id]Theme {
	.Night = {
		name = "Night",
		background_top = NIGHT_BACKGROUND_TOP,
		background_bottom = NIGHT_BACKGROUND_BOTTOM,
		mat = NIGHT_MAT,
		mat_seam = NIGHT_MAT_SEAM,
		players = {NIGHT_PLAYER_0, NIGHT_PLAYER_1},
		key = NIGHT_KEY,
		fill = NIGHT_FILL,
		rim = NIGHT_RIM,
		ambient = NIGHT_AMBIENT,
	},
	.Day = {
		name = "Day",
		background_top = DAY_BACKGROUND_TOP,
		background_bottom = DAY_BACKGROUND_BOTTOM,
		mat = DAY_MAT,
		mat_seam = DAY_MAT_SEAM,
		players = {DAY_PLAYER_0, DAY_PLAYER_1},
		key = DAY_KEY,
		fill = DAY_FILL,
		rim = DAY_RIM,
		ambient = DAY_AMBIENT,
	},
	.Classic = {
		name = "Classic",
		background_top = COLOR_BACKGROUND_WHITE,
		background_bottom = COLOR_BACKGROUND_WHITE,
		mat = CLASSIC_MAT,
		mat_seam = CLASSIC_MAT_SEAM,
		players = core.PLAYER_COLORS,
		key = CLASSIC_KEY,
		fill = CLASSIC_FILL,
		rim = CLASSIC_RIM,
		ambient = CLASSIC_AMBIENT,
	},
}
