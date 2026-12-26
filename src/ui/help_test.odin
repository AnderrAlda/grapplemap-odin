package ui

import "core:strings"
import "core:testing"

@(private = "file")
fake_glyph_width :: proc(s: string, data: rawptr) -> f32 {
	return f32(len(s)) * 8
}

@(private = "file")
help_text :: proc(modern: bool) -> string {
	b := strings.builder_make(context.temp_allocator)
	for s in help_sections(modern) {
		for r in s.rows {
			strings.write_string(&b, r.keys)
			strings.write_byte(&b, '\t')
			strings.write_string(&b, r.text)
			strings.write_byte(&b, '\n')
		}
	}
	return strings.to_string(b)
}

// Moved here from the hint line test: every binding is in the overlay, exactly once.
@(test)
test_help_has_every_binding_once :: proc(t: ^testing.T) {
	sections := help_sections(true)
	for b in BINDINGS {
		hits := 0
		for s in sections {
			for r in s.rows {
				if r.text == ACTION_HINTS[b.action] && r.keys == binding_keys(b) {
					hits += 1
				}
			}
		}
		testing.expectf(t, hits == 1, "%v appears %d times", b.action, hits)
	}
	for s in sections {
		testing.expectf(t, len(s.rows) > 0, "empty section %s", s.title)
	}
}

@(test)
test_help_modern_only_actions :: proc(t: ^testing.T) {
	with := help_text(true)
	without := help_text(false)
	for b in BINDINGS {
		if b.action in MODERN_ONLY_ACTIONS {
			testing.expect(t, strings.contains(with, ACTION_HINTS[b.action]))
			testing.expect(
				t,
				!strings.contains(
					without,
					strings.concatenate(
						{"\t", ACTION_HINTS[b.action], "\n"},
						context.temp_allocator,
					),
				),
			)
		} else {
			testing.expect(t, strings.contains(without, ACTION_HINTS[b.action]))
		}
	}
}

@(test)
test_help_camera_keys_alias_and_mouse :: proc(t: ^testing.T) {
	s := help_text(false)
	for k in Camera_Key {
		testing.expect(t, strings.contains(s, CAMERA_KEY_HELP[k]), CAMERA_KEY_HELP[k])
		testing.expect(t, strings.contains(s, key_label(CAMERA_KEYS[k])))
	}
	testing.expect(t, strings.contains(s, "R\t" + HELP_RESET_TEXT))
	testing.expect(t, strings.contains(s, "F1 or ?\t"))
	testing.expect(t, strings.contains(s, "Ctrl+F or /\t")) // the typed alias of Focus_Search (#284)
	testing.expect(t, strings.contains(s, "Click a search result\t"))
	testing.expect(t, strings.contains(s, "Drag\t"))
	testing.expect(t, strings.contains(s, "Hover a mini-map node\tits name")) // #285
	testing.expect(t, strings.contains(s, "Click a mini-map node\tgo there"))
	for k in Camera_Key {
		testing.expect(t, key_label(CAMERA_KEYS[k]) != "?")
	}
}

@(test)
test_help_layout :: proc(t: ^testing.T) {
	sections := help_sections(true)
	l := help_layout(sections, 1280, 720, fake_glyph_width, nil)
	testing.expect(t, l.box.w > 0 && l.box.h > 0)
	testing.expect(
		t,
		l.box.x >= 0 && l.box.y >= 0 && l.box.x + l.box.w <= 1280 && l.box.y + l.box.h <= 720,
	)
	testing.expect_value(t, l.box.h, l.content_h)
	small := help_layout(sections, 200, 100, fake_glyph_width, nil)
	testing.expect_value(t, small.box, Rect{0, 0, 200, 100})
	testing.expect(t, small.content_h > 100, "clipped")
	zero := help_layout(sections, -5, 0, fake_glyph_width, nil)
	testing.expect(t, zero.box.w >= 0 && zero.box.h >= 0)
}
