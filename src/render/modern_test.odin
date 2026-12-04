package render

import "app:core"
import "core:math"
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

// MODERN_SOURCES are every GLSL source of the modern path.
@(private = "file", rodata)
MODERN_SOURCES := [?]string {
	MODERN_BG_VS,
	MODERN_BG_FS,
	MODERN_MAT_VS,
	MODERN_MAT_FS,
	MODERN_BODY_VS,
	MODERN_BODY_FS,
	MODERN_SHADOW_FS,
}

// MODERN_CHUNKS are the GLSL chunks modern_shader_source inserts (no #version line).
@(private = "file", rodata)
MODERN_CHUNKS := [?]string {
	MODERN_SDF_DATA_GLSL,
	MODERN_SDF_GLSL,
	MODERN_SHADOW_LOOKUP_GLSL,
	MODERN_AO_GLSL,
}

@(test)
test_modern_shader_source :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for raw in MODERN_SOURCES {
		src, err := modern_shader_source(raw, allocator = context.temp_allocator)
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
test_modern_shader_source_chunks :: proc(t: ^testing.T) {
	// Chunks go after the #define block, in order, before the source's body; they carry no #version of their own.
	defer free_all(context.temp_allocator)
	for chunk in MODERN_CHUNKS {
		testing.expect(
			t,
			!strings.has_prefix(chunk, "#version") && !strings.contains(chunk, "\n#version"),
		)
	}
	src, err := modern_shader_source(
		"#version 330\nBODY\n",
		{"CHUNK_A\n", "CHUNK_B\n"},
		context.temp_allocator,
	)
	testing.expect(t, err == nil)
	last_define := strings.last_index(src, "#define ")
	a := strings.index(src, "CHUNK_A")
	b := strings.index(src, "CHUNK_B")
	body := strings.index(src, "BODY")
	testing.expect(t, last_define >= 0 && last_define < a && a < b && b < body)
	testing.expect(t, strings.has_suffix(src, "CHUNK_A\nCHUNK_B\nBODY\n"))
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
		{"SDF_LIMBS", SDF_LIMBS},
		{"SDF_LIMB_ROW0", SDF_LIMB_ROW0},
		{"SDF_LIMB_TEXEL_SPHERE", SDF_LIMB_TEXEL_SPHERE},
		{"SDF_LIMB_TEXEL_RANGE", SDF_LIMB_TEXEL_RANGE},
		{"SMOOTH_K", SMOOTH_K},
		{"SLAB_STEP_SCALE", SLAB_STEP_SCALE},
		{"SDF_FAR", SDF_FAR},
		{"MAX_STEPS", MAX_STEPS},
		{"HIT_EPS", HIT_EPS},
		{"GHOST_ALPHA", GHOST_ALPHA},
		{"GHOST_FRESNEL_POWER", GHOST_FRESNEL_POWER},
		{"GHOST_FRESNEL_STRENGTH", GHOST_FRESNEL_STRENGTH},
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

// STRUCTURAL_LITERALS are numbers the GLSL writes for their own sake, not as a tuned value: indices and halves, the
// fullscreen triangle's `gl_VertexID == 1/2` and NDC `-1.0`/`3.0`, `1.0 - x`, `* 0.5`. A define whose text is one of
// them cannot be told apart from those uses, so the grep skips it rather than forbid a visual constant from taking
// that value (RIM_POWER = 3.0, #235); every other define is still checked in every source.
@(private = "file", rodata)
STRUCTURAL_LITERALS := [?]string{"0", "1", "2", "0.0", "0.25", "0.5", "1.0", "2.0", "3.0"}

@(private = "file")
is_structural_literal :: proc(text: string) -> bool {
	for s in STRUCTURAL_LITERALS {
		if text == s {return true}
	}
	return false
}

@(test)
test_modern_glsl_no_literal_constants :: proc(t: ^testing.T) {
	// No GLSL source spells out the value of a generated constant: it must use the #define name. Structural literals
	// are skipped (STRUCTURAL_LITERALS); `vec2` or `2.0` never match `2` (contains_token).
	defer free_all(context.temp_allocator)
	buf: [64]u8
	all_sources := [?][]string{MODERN_SOURCES[:], MODERN_CHUNKS[:]}
	for sources in all_sources do for src in sources {
		code := strip_line_comments(src, context.temp_allocator)
		for d in MODERN_GLSL_DEFINES {
			text := glsl_define_value(buf[:], d)
			if is_structural_literal(text) {continue}
			testing.expectf(t, !contains_token(code, text), "GLSL hard-codes %s (%s)", text, d.name)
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
test_structural_literals_skip_only_structural :: proc(t: ^testing.T) {
	// The skip list covers the fullscreen triangle's numbers and nothing more.
	testing.expect(t, is_structural_literal("3.0"))
	testing.expect(t, is_structural_literal("2"))
	testing.expect(t, !is_structural_literal("3")) // SDF_TEXEL_COLOR_TAG, SDF_TEXEL_POINTS, SDF_GROUP_COUNT stay grepped
	testing.expect(t, !is_structural_literal("27"))
	// The only float defines the grep skips today are RIM_POWER and the tatami's 1 m × 2 m tile (#237); any other
	// float must stay grepped.
	escaping := [?]string{"RIM_POWER", "TATAMI_TILE_W", "TATAMI_TILE_L"}
	buf: [64]u8
	skipped_floats := 0
	for d in MODERN_GLSL_DEFINES {
		if d.is_int {continue}
		text := glsl_define_value(buf[:], d)
		if is_structural_literal(text) {
			known := false
			for name in escaping {
				known ||= d.name == name
			}
			testing.expectf(t, known, "%s (%s) escapes the grep", d.name, text)
			skipped_floats += 1
		}
	}
	testing.expect_value(t, skipped_floats, len(escaping))
}

@(test)
test_strip_line_comments :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	got := strip_line_comments("a = 4; // pass 4\n// 27\nb", context.temp_allocator)
	testing.expect_value(t, got, "a = 4; \n\nb\n")
}

// glsl_uses reports whether the GLSL `src` names `tok` in code, not only in a `//` comment. Uses
// `context.temp_allocator`; the caller frees it.
@(private = "file")
glsl_uses :: proc(src, tok: string) -> bool {
	return contains_token(strip_line_comments(src, context.temp_allocator), tok)
}

@(test)
test_glsl_uses :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	testing.expect(t, glsl_uses("float x = TATAMI_TILE_W;", "TATAMI_TILE_W"))
	testing.expect(t, !glsl_uses("// tiles of TATAMI_TILE_W\nfloat x = 1.0;", "TATAMI_TILE_W"))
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
	// Every body uniform is declared in one of the body shaders; the proxy's position attribute in the vertex one.
	body := strings.concatenate(
		{
			MODERN_BODY_VS,
			MODERN_SDF_DATA_GLSL,
			MODERN_SDF_GLSL,
			MODERN_SHADOW_LOOKUP_GLSL,
			MODERN_AO_GLSL,
			MODERN_BODY_FS,
		},
		context.temp_allocator,
	)
	for name in BODY_UNIFORM_NAMES {
		found := false
		for decl in ([]string{"float", "vec3", "vec4", "mat4", "int", "sampler2D", "sampler2DShadow"}) {
			want := strings.concatenate(
				{"uniform ", decl, " ", string(name), ";"},
				context.temp_allocator,
			)
			found ||= strings.contains(body, want)
		}
		testing.expectf(t, found, "body shaders lack uniform %s", name)
	}
	testing.expect(
		t,
		strings.contains(
			MODERN_BODY_VS,
			strings.concatenate({"in vec3 ", ATTRIB_POSITION, ";"}, context.temp_allocator),
		),
	)
	free_all(context.temp_allocator)
	// Every mat uniform is declared in one of the mat shaders; the quad comes from gl_VertexID (no attributes).
	mat := strings.concatenate(
		{
			MODERN_MAT_VS,
			MODERN_SDF_DATA_GLSL,
			MODERN_SHADOW_LOOKUP_GLSL,
			MODERN_AO_GLSL,
			MODERN_MAT_FS,
		},
		context.temp_allocator,
	)
	for name in MAT_UNIFORM_NAMES {
		found := false
		for decl in ([]string{"vec2", "vec3", "vec4", "mat4", "sampler2D", "sampler2DShadow"}) {
			want := strings.concatenate(
				{"uniform ", decl, " ", string(name), ";"},
				context.temp_allocator,
			)
			found ||= strings.contains(mat, want)
		}
		testing.expectf(t, found, "mat shaders lack uniform %s", name)
	}
	testing.expect(t, strings.contains(MODERN_MAT_VS, "gl_VertexID"))
	testing.expect(t, glsl_uses(MODERN_MAT_VS, "MAT_VERTICES"))
	// TATAMI_TILE_W/L escape the literal grep (1.0/2.0): the mat must at least read them by name, in code.
	for name in ([]string{"TATAMI_TILE_W", "TATAMI_TILE_L"}) {
		testing.expectf(t, glsl_uses(MODERN_MAT_FS, name), "modern_mat.fs ignores %s", name)
	}
	testing.expect(t, !strings.contains(MODERN_MAT_VS, "\nin "))
	// The shadow program: modern_body.vs + the data and SDF chunks + modern_shadow.fs.
	shadow := strings.concatenate(
		{MODERN_BODY_VS, MODERN_SDF_DATA_GLSL, MODERN_SDF_GLSL, MODERN_SHADOW_FS},
		context.temp_allocator,
	)
	for name in SHADOW_UNIFORM_NAMES {
		found := false
		for decl in ([]string{"float", "vec3", "mat4", "int", "sampler2D"}) {
			want := strings.concatenate(
				{"uniform ", decl, " ", string(name), ";"},
				context.temp_allocator,
			)
			found ||= strings.contains(shadow, want)
		}
		testing.expectf(t, found, "shadow shaders lack uniform %s", name)
	}
	free_all(context.temp_allocator)
}

@(test)
test_mat_seam_distance :: proc(t: ^testing.T) {
	// Row 0 (0 ≤ z < W): tile ends at x = k·L; row 1 is shifted by L/2; z seams at the row borders.
	L, W :: TATAMI_TILE_L, TATAMI_TILE_W
	Case :: struct {
		x, z: f64,
		want: [2]f64,
	}
	cases := [?]Case {
		{0, W / 2, {0, W / 2}}, // row 0, on a tile end, mid-row
		{L / 2, W / 2, {L / 2, W / 2}}, // row 0, tile centre: as far from seams as it gets
		{L, W / 4, {0, W / 4}}, // the next tile end, near the row's lower border
		{0, 3 * W / 2, {L / 2, W / 2}}, // row 1: shifted, so x = 0 is a tile centre
		{L / 2, 3 * W / 2, {0, W / 2}}, // row 1: its tile end
		{L / 2, -W / 2, {0, W / 2}}, // row −1 is odd too (GLSL mod is never negative)
		{-L / 2, -3 * W / 2, {L / 2, W / 2}}, // row −2 is even
	}
	for c in cases {
		got := mat_seam_distance(c.x, c.z)
		for axis in 0 ..< 2 {
			testing.expectf(
				t,
				abs(got[axis] - c.want[axis]) < 1e-12,
				"(%v, %v): %v, want %v",
				c.x,
				c.z,
				got,
				c.want,
			)
		}
	}
}

@(test)
test_mat_edge_fade :: proc(t: ^testing.T) {
	// Full mat inside MAT_HALF_SIZE − MAT_EDGE_FALLOFF, nothing at the border, monotone in between.
	inner :: MAT_HALF_SIZE - MAT_EDGE_FALLOFF
	testing.expect_value(t, mat_edge_fade(0, 0), 1)
	testing.expect_value(t, mat_edge_fade(inner, -inner), 1)
	testing.expect_value(t, mat_edge_fade(MAT_HALF_SIZE, 0), 0)
	testing.expect_value(t, mat_edge_fade(0, -MAT_HALF_SIZE), 0)
	testing.expect_value(t, mat_edge_fade(inner + MAT_EDGE_FALLOFF / 2, 0), 0.5)
	prev := 1.0
	for i in 0 ..= 10 {
		f := mat_edge_fade(inner + MAT_EDGE_FALLOFF * f64(i) / 10, 0)
		testing.expect(t, f <= prev && f >= 0)
		prev = f
	}
	// The corner takes the nearer border (Chebyshev distance), not the diagonal.
	testing.expect_value(t, mat_edge_fade(MAT_HALF_SIZE, 0.1), 0)
}

@(test)
test_mat_covers_reference_grid :: proc(t: ^testing.T) {
	// The full-strength mat covers at least the original's grid (±GRID_SIZE m), where the DB's positions stand.
	testing.expect(t, MAT_EDGE_FALLOFF > 0)
	testing.expect(t, MAT_HALF_SIZE - MAT_EDGE_FALLOFF >= GRID_SIZE)
	testing.expect(t, TATAMI_SEAM_WIDTH > 0 && TATAMI_SEAM_WIDTH < TATAMI_TILE_W)
}

@(test)
test_modern_data_texture_layout :: proc(t: ^testing.T) {
	// One row per primitive slot, then one per limb and player (#264), one texel per packed RGBA: texel (x, y) is
	// float 4·(y·width + x) of `sdf_pack`, which puts slot i of player p at texel (p·SDF_PRIMS_PER_PLAYER + i)·
	// SDF_TEXELS_PER_PRIM and limb l of player p at row SDF_LIMB_ROW0 + p·SDF_LIMBS + l.
	testing.expect_value(t, MODERN_DATA_WIDTH, SDF_TEXELS_PER_PRIM)
	testing.expect_value(t, MODERN_DATA_HEIGHT, 2 * SDF_PRIMS_PER_PLAYER + 2 * SDF_LIMBS)
	testing.expect_value(
		t,
		MODERN_DATA_WIDTH * MODERN_DATA_HEIGHT * SDF_FLOATS_PER_TEXEL,
		SDF_PACK_FLOATS,
	)
}

@(test)
test_ray_box_entry :: proc(t: ^testing.T) {
	box := Aabb{{-1, -1, -1}, {1, 1, 1}}
	// From outside: enters at the near face, leaves at the far one.
	t0, t1, hit := ray_box_entry({0, 0, 5}, {0, 0, -1}, box)
	testing.expect(t, hit)
	testing.expect_value(t, t0, 4)
	testing.expect_value(t, t1, 6)
	// From inside: the entry is behind the origin (the march then starts at the near plane).
	t0, t1, hit = ray_box_entry({0, 0, 0}, {0, 0, -1}, box)
	testing.expect(t, hit && t0 < 0)
	testing.expect_value(t, t1, 1)
	// Parallel to the x and y faces, inside their slabs: only z limits.
	t0, t1, hit = ray_box_entry({0.5, -0.5, 3}, {0, 0, -1}, box)
	testing.expect(t, hit)
	testing.expect_value(t, t0, 2)
	testing.expect_value(t, t1, 4)
	// Parallel and outside a slab, or pointing away, or passing beside: miss.
	_, _, hit = ray_box_entry({2, 0, 3}, {0, 0, -1}, box)
	testing.expect(t, !hit)
	_, _, hit = ray_box_entry({0, 0, 5}, {0, 0, 1}, box)
	testing.expect(t, !hit)
	_, _, hit = ray_box_entry({0, 3, 5}, normalize({0, 0.1, -1}), box)
	testing.expect(t, !hit)
}

@(test)
test_proxy_box_vertices_outward_ccw :: proc(t: ^testing.T) {
	box := Aabb{{-1, 0, 2}, {3, 2, 5}}
	centre := (box.min + box.max) / 2
	verts: [PROXY_BOX_VERTICES][3]f32
	proxy_box_vertices(box, verts[:])
	to64 :: proc(v: [3]f32) -> core.V3 {return {f64(v.x), f64(v.y), f64(v.z)}}
	for tri in 0 ..< PROXY_BOX_VERTICES / 3 {
		a, b, c := to64(verts[3 * tri]), to64(verts[3 * tri + 1]), to64(verts[3 * tri + 2])
		n := cross(b - a, c - a)
		mid := (a + b + c) / 3 - centre
		// CCW seen from outside = the cross product points away from the centre (GL's front face), so front-face
		// culling leaves the back faces.
		testing.expectf(
			t,
			n.x * mid.x + n.y * mid.y + n.z * mid.z > 0,
			"triangle %d faces inward",
			tri,
		)
	}
	// Every vertex is a box corner and every corner is used.
	used: [8]bool
	for v in verts {
		corner := 0
		for axis in 0 ..< 3 {
			if f64(v[axis]) == box.max[axis] {
				corner |= 1 << uint(axis)
			} else {
				testing.expect(t, f64(v[axis]) == box.min[axis])
			}
		}
		used[corner] = true
	}
	for u in used {testing.expect(t, u)}
}

// view_point is `mv · p` (w = 1).
@(private = "file")
view_point :: proc(mv: M, p: core.V3) -> core.V3 {
	return {
		mv[0] * p.x + mv[4] * p.y + mv[8] * p.z + mv[12],
		mv[1] * p.x + mv[5] * p.y + mv[9] * p.z + mv[13],
		mv[2] * p.x + mv[6] * p.y + mv[10] * p.z + mv[14],
	}
}

@(private = "file")
EYE_TOLERANCE :: 1e-12

@(test)
test_camera_eye_and_forward :: proc(t: ^testing.T) {
	cam := image_camera(1.2, 1)
	cam.offset = {0.3, 0.4, -0.2}
	mv := model_view(cam)
	// The eye is the view-space origin; forward is view-space −z.
	e := view_point(mv, camera_eye(cam))
	for axis in 0 ..< 3 {testing.expect(t, abs(e[axis]) < EYE_TOLERANCE)}
	f := view_point(mv, camera_eye(cam) + camera_forward(cam))
	want := core.V3{0, 0, -1}
	for axis in 0 ..< 3 {testing.expect(t, abs(f[axis] - want[axis]) < EYE_TOLERANCE)}
}

@(test)
test_march_start :: proc(t: ^testing.T) {
	forward := core.V3{0, 0, -1}
	// Box entry ahead of the near plane: start there.
	testing.expect_value(t, march_start(2, forward, forward), 2)
	// Camera inside the box (entry behind): start on the near plane, farther along an oblique ray.
	testing.expect_value(t, march_start(-1, forward, forward), core.CAMERA_NEAR)
	oblique := normalize({0, 0.6, -0.8})
	got := march_start(-1, oblique, forward)
	testing.expect(t, abs(got - core.CAMERA_NEAR / 0.8) < EYE_TOLERANCE)
}

@(private = "file")
DEPTH_TOLERANCE :: 1e-9

@(test)
test_frag_depth :: proc(t: ^testing.T) {
	// A hit's depth is its window depth under the scene's projection: 0 on the near plane, 1 on the far one, and the
	// same value the rasterised mat would get at that point.
	cam := image_camera(1.2, 0)
	aspect := 1.5
	mvp := mat_mul(projection(cam, aspect), model_view(cam))
	eye, fwd := camera_eye(cam), camera_forward(cam)
	near := frag_depth(mvp, eye + fwd * core.CAMERA_NEAR)
	far := frag_depth(mvp, eye + fwd * core.CAMERA_FAR)
	testing.expect(t, abs(near) < DEPTH_TOLERANCE)
	testing.expect(t, abs(far - 1) < DEPTH_TOLERANCE)
	// Monotonic in view distance.
	a := frag_depth(mvp, eye + fwd * 2)
	b := frag_depth(mvp, eye + fwd * 3)
	testing.expect(t, 0 < a && a < b && b < 1)
}

@(private = "file")
FOOTPRINT_TOLERANCE :: 1e-9

@(test)
test_pixel_footprint_scale :: proc(t: ^testing.T) {
	// A point one footprint above the view axis at distance d lands exactly one pixel above the centre.
	cam := image_camera(1.2, 0)
	aspect, height := 1.5, 600.0
	scale := pixel_footprint_scale(cam.fov, height)
	p := projection(cam, aspect)
	for d in ([]f64{0.5, 3, 12}) {
		y := d * scale // view space (0, y, −d)
		clip_y := p[5] * y
		clip_w := p[11] * -d
		pixels := clip_y / clip_w * height / 2
		testing.expectf(t, abs(pixels - 1) < FOOTPRINT_TOLERANCE, "d = %v: %v px", d, pixels)
	}
}

@(test)
test_aa_coverage :: proc(t: ^testing.T) {
	// Touching the surface = opaque; half a footprint away = half; one footprint or more = discarded.
	alpha, keep := aa_coverage(0)
	testing.expect(t, keep && alpha == 1)
	alpha, keep = aa_coverage(0.5)
	testing.expect(t, keep && alpha == 0.5)
	alpha, keep = aa_coverage(-0.1) // inside HIT_EPS would be a hit; never above 1
	testing.expect(t, keep && alpha == 1)
	_, keep = aa_coverage(1)
	testing.expect(t, !keep)
	_, keep = aa_coverage(SDF_FAR)
	testing.expect(t, !keep)
}

@(test)
test_proxy_aa_margin :: proc(t: ^testing.T) {
	// The margin is one footprint at the farthest corner, so it covers the footprint at every point of the box.
	box := Aabb{{-1, 0, -0.5}, {1, 2, 0.5}}
	eye := core.V3{0, 1, 4}
	scale := 0.002
	m := proxy_aa_margin(box, eye, scale)
	far_corner := core.V3{1, 2, -0.5} - eye
	testing.expect(t, abs(m - norm(far_corner) * scale) < FOOTPRINT_TOLERANCE)
	for i in 0 ..< 8 {
		c := core.V3 {
			i & 1 != 0 ? box.max.x : box.min.x,
			i & 2 != 0 ? box.max.y : box.min.y,
			i & 4 != 0 ? box.max.z : box.min.z,
		}
		testing.expect(t, norm(c - eye) * scale <= m + FOOTPRINT_TOLERANCE)
	}
	testing.expect_value(t, proxy_aa_margin(box, eye, 0), 0)
}

@(private = "file")
norm :: proc(v: core.V3) -> f64 {
	return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
}

@(test)
test_ghost_player :: proc(t: ^testing.T) {
	_, ok := ghost_player(.None)
	testing.expect(t, !ok, "no ghost: every player opaque")
	p: int
	p, ok = ghost_player(.Player_0)
	testing.expect(t, ok && p == 0)
	p, ok = ghost_player(.Player_1)
	testing.expect(t, ok && p == 1)
	// One value per player plus None, None being the zero value (the default).
	testing.expect_value(t, len(Ghost), core.PLAYER_COUNT + 1)
	zero: Ghost
	testing.expect_value(t, zero, Ghost.None)
}

@(test)
test_ghost_alpha :: proc(t: ^testing.T) {
	// Facing the camera = GHOST_ALPHA; edge-on = brighter (fresnel), never above 1; the AA coverage scales it.
	testing.expect_value(t, ghost_alpha(0, 1), GHOST_ALPHA)
	edge := ghost_alpha(1, 1)
	testing.expect(t, abs(edge - min(GHOST_ALPHA + GHOST_FRESNEL_STRENGTH, 1)) < 1e-12)
	testing.expect(t, edge > GHOST_ALPHA && edge <= 1)
	prev := ghost_alpha(0, 1)
	for i in 1 ..= 10 {
		a := ghost_alpha(f64(i) / 10, 1)
		testing.expect(t, a >= prev, "the fresnel term grows toward the silhouette")
		prev = a
	}
	testing.expect_value(t, ghost_alpha(0, 0.5), GHOST_ALPHA * 0.5)
	testing.expect_value(t, ghost_alpha(1, 0), 0)
	// Out-of-range facing (f32 n·v slightly above 1) is clamped, as in the shader.
	testing.expect_value(t, ghost_alpha(-0.01, 1), GHOST_ALPHA)
	testing.expect_value(t, ghost_alpha(1.01, 1), edge)
	testing.expect(t, GHOST_ALPHA > 0 && GHOST_ALPHA < 1, "translucent")
}

@(test)
test_ghost_glsl :: proc(t: ^testing.T) {
	// The ghost constants come from the #define block and the body shader reads them in code.
	for name in ([]string{"GHOST_ALPHA", "GHOST_FRESNEL_POWER", "GHOST_FRESNEL_STRENGTH"}) {
		found := false
		for d in MODERN_GLSL_DEFINES {
			found ||= d.name == name
		}
		testing.expectf(t, found, "%s is not in MODERN_GLSL_DEFINES", name)
		testing.expectf(t, glsl_uses(MODERN_BODY_FS, name), "modern_body.fs ignores %s", name)
	}
	testing.expect_value(t, BODY_UNIFORM_NAMES[.Ghost], cstring("ghost"))
}

@(test)
test_march_rejects :: proc(t: ^testing.T) {
	// march_rejects (#264, PR 3): only with omega > 1, and then when the point is inside (d < 0) or its safe sphere
	// and the previous one leave a gap along the ray.
	step := 0.1 * SLAB_STEP_SCALE * MARCH_OMEGA // the relaxed step taken from a point at d = 0.1
	testing.expect(t, !march_rejects(0.05, 0.1, step, 1)) // plain march: never
	testing.expect(t, !march_rejects(-0.01, 0.1, step, 1))
	testing.expect(t, march_rejects(-0.001, 0.1, step, MARCH_OMEGA)) // overshot into the body
	testing.expect(t, march_rejects(0, 0, 0, MARCH_OMEGA) == false) // the first step
	testing.expect(t, !march_rejects(0.1, 0.1, step, MARCH_OMEGA)) // the spheres overlap
	gap := 0.1 * (MARCH_OMEGA - 1) // (d + 0.1)·S < 0.1·S·ω ⇔ d < 0.1·(ω − 1)
	testing.expect(t, march_rejects(gap * 0.9, 0.1, step, MARCH_OMEGA))
	testing.expect(t, !march_rejects(gap * 1.1, 0.1, step, MARCH_OMEGA))
}

@(test)
test_march_settings :: proc(t: ^testing.T) {
	// Off (the default): the plain march, so the image does not change. On: over-relaxed, footprint hit threshold.
	off := march_settings(false)
	testing.expect_value(t, off.omega, 1)
	testing.expect_value(t, off.hit_footprint, 0)
	on := march_settings(true)
	testing.expect_value(t, on.omega, MARCH_OMEGA)
	testing.expect_value(t, on.hit_footprint, HIT_FOOTPRINT)
	testing.expect(t, MARCH_OMEGA > 1 && MARCH_OMEGA < 2) // over-relaxation that still converges (Keinert et al.)
	// march_hit_eps: HIT_EPS when off, at any distance; when on, never below HIT_EPS, and a fraction of the pixel
	// footprint far away.
	scale := pixel_footprint_scale(VIEWER_FOV, 1080)
	testing.expect_value(t, march_hit_eps(10, scale, off.hit_footprint), HIT_EPS)
	testing.expect_value(t, march_hit_eps(1e-3, scale, on.hit_footprint), HIT_EPS)
	testing.expect_value(t, march_hit_eps(10, scale, on.hit_footprint), HIT_FOOTPRINT * 10 * scale)
	// shadow_hit_eps: HIT_EPS when off; on, a fraction of the shadow map texel (never below HIT_EPS).
	testing.expect_value(t, shadow_hit_eps(0.01, false), HIT_EPS)
	testing.expect_value(t, shadow_hit_eps(0.01, true), SHADOW_HIT_TEXELS * 0.01)
	testing.expect_value(t, shadow_hit_eps(1e-5, true), HIT_EPS)
	testing.expect(t, !MARCH_RELAXED_DEFAULT) // the viewer and --image keep the plain march
}
