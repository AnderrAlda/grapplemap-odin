package render

import "app:core"
import "core:testing"

@(test)
test_theme_classic_uses_player_colors :: proc(t: ^testing.T) {
	testing.expect_value(t, THEMES[.Classic].players, core.PLAYER_COLORS)
	testing.expect_value(t, THEMES[.Classic].background_top, COLOR_BACKGROUND_WHITE)
	testing.expect_value(t, THEMES[.Classic].background_bottom, COLOR_BACKGROUND_WHITE)
}

@(test)
test_theme_night_is_default :: proc(t: ^testing.T) {
	id: Theme_Id
	testing.expect_value(t, id, Theme_Id.Night)
	testing.expect_value(t, THEMES[id].name, "Night")
}

@(test)
test_theme_presets_valid :: proc(t: ^testing.T) {
	for th, id in THEMES {
		testing.expectf(t, th.name != "", "%v: empty name", id)
		colors := [?]core.V3 {
			th.background_top,
			th.background_bottom,
			th.mat,
			th.mat_seam,
			th.players[0],
			th.players[1],
		}
		for c, i in colors {
			for ch in c {
				testing.expectf(t, ch >= 0 && ch <= 1, "%v: colour %d out of [0, 1]: %v", id, i, c)
			}
		}
		strengths := [?]f64{th.key, th.fill, th.rim, th.ambient}
		for s, i in strengths {
			testing.expectf(t, s >= 0 && s <= 1, "%v: strength %d out of [0, 1]: %v", id, i, s)
		}
	}
	for a in Theme_Id {
		for b in Theme_Id {
			testing.expectf(
				t,
				a == b || THEMES[a].name != THEMES[b].name,
				"%v and %v share a name",
				a,
				b,
			)
		}
	}
}
