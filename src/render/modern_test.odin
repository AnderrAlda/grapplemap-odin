package render

import "core:strconv"
import "core:strings"
import "core:testing"

// define_value returns the text after `#define <name> ` in `src`, up to the end of that line.
@(private = "file")
define_value :: proc(src, name: string) -> (string, bool) {
	key := strings.concatenate({"#define ", name, " "}, context.temp_allocator)
	i := strings.index(src, key)
	if i < 0 {
		return "", false
	}
	rest := src[i + len(key):]
	end := strings.index_byte(rest, '\n')
	if end < 0 {
		return "", false
	}
	return rest[:end], true
}

@(test)
test_modern_shader_source :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for raw in ([]string{string(MODERN_BG_VS), string(MODERN_BG_FS)}) {
		src, err := modern_shader_source(raw, context.temp_allocator)
		testing.expect(t, err == nil)
		// #version stays the first line; the defines follow it and the original body is kept.
		testing.expect(t, strings.has_prefix(src, "#version 330\n#define "))
		body := raw[strings.index_byte(raw, '\n') + 1:]
		testing.expect(t, strings.has_suffix(src, body))
		for d in MODERN_GLSL_DEFINES {
			text, found := define_value(src, d.name)
			testing.expectf(t, found, "missing #define %s", d.name)
			if !found {continue}
			if d.is_int {
				v, ok := strconv.parse_int(text)
				testing.expectf(
					t,
					ok && f64(v) == d.value,
					"%s = %q, want %v",
					d.name,
					text,
					d.value,
				)
			} else {
				// A float literal for GLSL (never an int, so `x * SMOOTH_K` stays float), exact in f64.
				testing.expectf(
					t,
					strings.contains_any(text, ".e"),
					"%s = %q is not a float",
					d.name,
					text,
				)
				v, ok := strconv.parse_f64(text)
				testing.expectf(t, ok && v == d.value, "%s = %q, want %v", d.name, text, d.value)
			}
		}
	}
}

@(test)
test_modern_glsl_defines_match_constants :: proc(t: ^testing.T) {
	// The table is the only source of the GLSL constants: spot-check it against the Odin names.
	Want :: struct {
		name:  string,
		value: f64,
	}
	want := [?]Want {
		{"PLAYER_COUNT", 2},
		{"SDF_PRIMS_PER_PLAYER", SDF_PRIMS_PER_PLAYER},
		{"SDF_TEXELS_PER_PRIM", SDF_TEXELS_PER_PRIM},
		{"SDF_TEXEL_COLOR_TAG", SDF_TEXEL_COLOR_TAG},
		{"SDF_TAG_KINDS", SDF_TAG_KINDS},
		{"SDF_KIND_SLAB", f64(Sdf_Kind.Slab)},
		{"SDF_GROUP_OTHER", f64(Sdf_Group.Other)},
		{"SMOOTH_K", SMOOTH_K},
		{"SLAB_STEP_SCALE", SLAB_STEP_SCALE},
		{"SDF_FAR", SDF_FAR},
		{"MAX_STEPS", MAX_STEPS},
		{"HIT_EPS", HIT_EPS},
	}
	seen := 0
	for w in want {
		for d in MODERN_GLSL_DEFINES {
			if d.name == w.name {
				testing.expectf(
					t,
					w.value == d.value,
					"%s = %v, want %v",
					d.name,
					d.value,
					w.value,
				)
				seen += 1
			}
		}
	}
	testing.expect_value(t, seen, len(want))
}

@(private = "file")
MIN_GREPPED_INT :: 3

@(test)
test_modern_glsl_no_literal_constants :: proc(t: ^testing.T) {
	// No GLSL source spells out the value of a generated constant: it must use the #define name. Integers below
	// MIN_GREPPED_INT are skipped (the fullscreen triangle's `gl_VertexID == 1/2`); `vec2` or `2.0` never match
	// (contains_token).
	defer free_all(context.temp_allocator)
	buf: [64]u8
	for src in ([]string{string(MODERN_BG_VS), string(MODERN_BG_FS)}) {
		code := strip_line_comments(src, context.temp_allocator)
		for d in MODERN_GLSL_DEFINES {
			if d.is_int && d.value < MIN_GREPPED_INT {continue}
			text := glsl_define_value(buf[:], d)
			testing.expectf(
				t,
				!contains_token(code, text),
				"GLSL hard-codes %s (%s)",
				text,
				d.name,
			)
		}
	}
}

// strip_line_comments returns `src` without its `//` comments (the GLSL here has no block comments).
@(private = "file")
strip_line_comments :: proc(src: string, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	rest := src
	for line in strings.split_lines_iterator(&rest) {
		code := line
		if i := strings.index(line, "//"); i >= 0 {
			code = line[:i]
		}
		strings.write_string(&b, code)
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

// contains_token reports whether `tok` occurs in `src` not touching another digit, letter, `_` or `.`.
@(private = "file")
contains_token :: proc(src, tok: string) -> bool {
	is_word :: proc(b: u8) -> bool {
		return(
			b == '_' ||
			b == '.' ||
			('0' <= b && b <= '9') ||
			('a' <= b && b <= 'z') ||
			('A' <= b && b <= 'Z') \
		)
	}
	from := 0
	for {
		i := strings.index(src[from:], tok)
		if i < 0 {
			return false
		}
		at := from + i
		end := at + len(tok)
		if (at == 0 || !is_word(src[at - 1])) && (end == len(src) || !is_word(src[end])) {
			return true
		}
		from = at + 1
	}
}

@(test)
test_strip_line_comments :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	got := strip_line_comments("a = 4; // pass 4\n// 27\nb", context.temp_allocator)
	testing.expect_value(t, got, "a = 4; \n\nb\n")
}

@(test)
test_contains_token :: proc(t: ^testing.T) {
	testing.expect(t, contains_token("x = 0.04;", "0.04"))
	testing.expect(t, !contains_token("x = 0.045;", "0.04"))
	testing.expect(t, !contains_token("x = 10.04;", "0.04"))
	testing.expect(t, contains_token("27", "27"))
	testing.expect(t, !contains_token("i < 270", "27"))
}

@(test)
test_modern_shader_names_match :: proc(t: ^testing.T) {
	// The uniform names `modern.odin` binds must be the ones the GLSL declares.
	fs := string(MODERN_BG_FS)
	for name in ([]string{UNIFORM_BACKGROUND_TOP, UNIFORM_BACKGROUND_BOTTOM}) {
		testing.expectf(
			t,
			strings.contains(
				fs,
				strings.concatenate({"uniform vec3 ", name, ";"}, context.temp_allocator),
			),
			"fragment shader lacks %s",
			name,
		)
	}
	free_all(context.temp_allocator)
	// The background is a fullscreen triangle from gl_VertexID (no vertex attributes).
	testing.expect(t, strings.contains(string(MODERN_BG_VS), "gl_VertexID"))
	testing.expect(t, !strings.contains(string(MODERN_BG_VS), "\nin "))
}

@(test)
test_modern_data_texture_layout :: proc(t: ^testing.T) {
	// One row per primitive slot, one texel per packed RGBA: texel (x, y) is float 4·(y·width + x) of `sdf_pack`,
	// which puts slot i of player p at texel (p·SDF_PRIMS_PER_PLAYER + i)·SDF_TEXELS_PER_PRIM.
	testing.expect_value(t, MODERN_DATA_WIDTH, SDF_TEXELS_PER_PRIM)
	testing.expect_value(t, MODERN_DATA_HEIGHT, 2 * SDF_PRIMS_PER_PLAYER)
	testing.expect_value(
		t,
		MODERN_DATA_WIDTH * MODERN_DATA_HEIGHT * SDF_FLOATS_PER_TEXEL,
		SDF_PACK_FLOATS,
	)
}
