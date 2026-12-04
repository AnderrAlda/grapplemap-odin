package render

import "app:core"
import "core:c"
import "core:math"
import "core:mem"
import "core:strconv"
import "core:strings"
import gl "vendor:OpenGL"
import rl "vendor:raylib"
import "vendor:raylib/rlgl"

// Modern render path (ADR 0008; phase 4 spec, `modern.odin`): pass 1 (gradient background), pass 2 (the shadow map:
// both players' SDFs marched from the key, shadow.odin), pass 3 (the procedural tatami) and pass 4 (opaque players:
// each player's proxy box raymarching its SDF from the per-frame data texture), with alpha-to-coverage edges when `aa`
// is on (ADR 0008 d8), then pass 5 (the ghost player, if any: alpha-blended, ADR 0008 d10). Passes 3, 4 and 5 sample
// the shadow map with PCF and the analytic AO (ao.odin).

// Render_Style picks the render path: `.Reference` = the original's look (reference.odin), `.Modern` = this file.
Render_Style :: enum {
	Reference,
	Modern,
}

@(private)
MODERN_BG_VS :: #load("shaders/modern_bg.vs", string)
@(private)
MODERN_BG_FS :: #load("shaders/modern_bg.fs", string)
@(private)
MODERN_MAT_VS :: #load("shaders/modern_mat.vs", string)
@(private)
MODERN_MAT_FS :: #load("shaders/modern_mat.fs", string)
@(private)
MODERN_BODY_VS :: #load("shaders/modern_body.vs", string)
@(private)
MODERN_BODY_FS :: #load("shaders/modern_body.fs", string)
@(private)
MODERN_SHADOW_FS :: #load("shaders/modern_shadow.fs", string)
// Chunks without a #version line, inserted by modern_shader_source after the #define block: the data texture
// (`sdfTexel`; every program that reads it, before the chunks that do), the player's SDF and proxy box (body and
// shadow passes), the shadow map lookup and the analytic AO (mat and body passes).
@(private)
MODERN_SDF_DATA_GLSL :: #load("shaders/modern_sdf_data.glsl", string)
@(private)
MODERN_SDF_GLSL :: #load("shaders/modern_sdf.glsl", string)
@(private)
MODERN_AO_GLSL :: #load("shaders/modern_ao.glsl", string)
@(private)
MODERN_SHADOW_LOOKUP_GLSL :: #load("shaders/modern_shadow_lookup.glsl", string)

// Uniform names shared with the GLSL (test_modern_shader_names_match keeps them in sync).
@(private)
UNIFORM_BACKGROUND_TOP :: "backgroundTop"
@(private)
UNIFORM_BACKGROUND_BOTTOM :: "backgroundBottom"

// Body_Uniform names modern_body's uniforms; BODY_UNIFORM_NAMES are their GLSL names (test_modern_shader_names_match).
@(private)
Body_Uniform :: enum {
	Mvp,
	Data,
	Player,
	Eye,
	Forward,
	Box_Min,
	Box_Max,
	Key_Dir,
	Fill_Dir,
	Rim_Dir,
	Light_Strength,
	Aa,
	Pixel_Scale,
	Shadow_Map,
	Shadow_View_Proj,
	Ao_Min,
	Ao_Max,
	Ghost,
	March_Omega,
	Hit_Footprint,
}

@(private, rodata)
BODY_UNIFORM_NAMES := [Body_Uniform]cstring {
	.Mvp              = "mvp",
	.Data             = UNIFORM_SDF_DATA,
	.Player           = "player",
	.Eye              = "eye",
	.Forward          = "camForward",
	.Box_Min          = "boxMin",
	.Box_Max          = "boxMax",
	.Key_Dir          = "keyDir",
	.Fill_Dir         = "fillDir",
	.Rim_Dir          = "rimDir",
	.Light_Strength   = "lightStrength",
	.Aa               = "aa",
	.Pixel_Scale      = "pixelScale",
	.Shadow_Map       = UNIFORM_SHADOW_MAP,
	.Shadow_View_Proj = UNIFORM_SHADOW_VIEW_PROJ,
	.Ao_Min           = UNIFORM_AO_MIN,
	.Ao_Max           = UNIFORM_AO_MAX,
	.Ghost            = "ghost",
	.March_Omega      = UNIFORM_MARCH_OMEGA,
	.Hit_Footprint    = "hitFootprint",
}

// The march's over-relaxation (modern_sdf.glsl: march_settings), in the body and shadow programs.
@(private)
UNIFORM_MARCH_OMEGA :: "marchOmega"

// The data texture's sampler (modern_sdf_data.glsl), in the body, shadow and mat programs.
@(private)
UNIFORM_SDF_DATA :: "sdfData"

// The AO chunk's bounds (modern_ao.glsl: ao_bounds), in the mat and the body programs.
@(private)
UNIFORM_AO_MIN :: "aoMin"
@(private)
UNIFORM_AO_MAX :: "aoMax"

// The shadow lookup's uniforms (modern_shadow_lookup.glsl), in both the mat and the body programs.
@(private)
UNIFORM_SHADOW_MAP :: "shadowMap"
@(private)
UNIFORM_SHADOW_VIEW_PROJ :: "shadowViewProj"

// Shadow_Uniform names modern_shadow's uniforms (modern_body.vs + the SDF chunk + modern_shadow.fs);
// SHADOW_UNIFORM_NAMES are their GLSL names (test_modern_shader_names_match).
@(private)
Shadow_Uniform :: enum {
	Mvp,
	Data,
	Player,
	Box_Min,
	Box_Max,
	Ray,
	March_Omega,
	Hit_Eps,
}

@(private, rodata)
SHADOW_UNIFORM_NAMES := [Shadow_Uniform]cstring {
	.Mvp         = "mvp",
	.Data        = UNIFORM_SDF_DATA,
	.Player      = "player",
	.Box_Min     = "boxMin",
	.Box_Max     = "boxMax",
	.Ray         = "shadowRay",
	.March_Omega = UNIFORM_MARCH_OMEGA,
	.Hit_Eps     = "hitEps",
}

// Mat_Uniform names modern_mat's uniforms; MAT_UNIFORM_NAMES are their GLSL names (test_modern_shader_names_match).
@(private)
Mat_Uniform :: enum {
	Mvp,
	Key_Dir,
	Light_Strength,
	Mat,
	Seam,
	Background_Top,
	Background_Bottom,
	Viewport_Rows,
	Shadow_Map,
	Shadow_View_Proj,
	Data,
	Ao_Min,
	Ao_Max,
}

@(private, rodata)
MAT_UNIFORM_NAMES := [Mat_Uniform]cstring {
	.Mvp               = "mvp",
	.Key_Dir           = "keyDir",
	.Light_Strength    = "lightStrength",
	.Mat               = "matColor",
	.Seam              = "seamColor",
	.Background_Top    = UNIFORM_BACKGROUND_TOP,
	.Background_Bottom = UNIFORM_BACKGROUND_BOTTOM,
	.Viewport_Rows     = "viewportRows",
	.Shadow_Map        = UNIFORM_SHADOW_MAP,
	.Shadow_View_Proj  = UNIFORM_SHADOW_VIEW_PROJ,
	.Data              = UNIFORM_SDF_DATA,
	.Ao_Min            = UNIFORM_AO_MIN,
	.Ao_Max            = UNIFORM_AO_MAX,
}

// The mat (pass 3, metres): a finite square of half-size MAT_HALF_SIZE centred on the origin (it does not follow the
// players), so its full-strength part (MAT_HALF_SIZE − MAT_EDGE_FALLOFF) covers the original's grid (±GRID_SIZE),
// where the DB's positions stand, and MAT_EDGE_FALLOFF fades it into the background. Tiles are a judo tatami's
// TATAMI_TILE_L × TATAMI_TILE_W, the long side along x, laid in rows offset by half a tile as tatami are laid (a plain
// grid reads as a floor grid, and the offset breaks the long lines across the mat); TATAMI_SEAM_WIDTH is a seam's
// full width.
MAT_HALF_SIZE :: 4.0
MAT_EDGE_FALLOFF :: 1.5
TATAMI_TILE_L :: 2.0
TATAMI_TILE_W :: 1.0
TATAMI_SEAM_WIDTH :: 0.015

// MAT_MIN_FOOTPRINT (m) is the smallest pixel footprint the seams' antialiasing ramp uses: the mat seen edge-on has a
// footprint of 0 along one axis, and smoothstep with equal edges is undefined in GLSL.
MAT_MIN_FOOTPRINT :: 1e-6

// MAT_VERTICES: the mat is two triangles from gl_VertexID (modern_mat.vs).
@(private)
MAT_VERTICES :: 6

// MAX_STEPS is the march's step limit: a ray that has not converged by then is a miss (no speckles). HIT_EPS (m) is
// the distance that counts as a hit. NORMAL_EPS (m) is the offset of the tetrahedron gradient that gives the normal.
// RIM_POWER sharpens the rim term `(1 − n·v)^RIM_POWER` toward the silhouette. Checked on screen with p96 (#235):
// no speckles or holes with these and SMOOTH_K/SLAB_STEP_SCALE as they are.
@(private)
MAX_STEPS :: 96
@(private)
HIT_EPS :: 0.0005
@(private)
NORMAL_EPS :: 0.0005
@(private)
RIM_POWER :: 3.0

// The relaxed march (#264, PR 3, block B; off by default, `Modern_Renderer.relaxed`): it changes pixels, so it stays
// off until Ander decides on the screenshots and the M3 numbers. MARCH_OMEGA over-relaxes each step (Keinert et al.
// 2014, "Enhanced Sphere Tracing"), chosen with test_march_relaxed_matches_plain's rays (at the time, 39528 plain
// steps; ω 1.1 → 35768, 1.15 → 35105, 1.2 → 35315, 1.3 → 37011, 1.5 → 39988: above, the rejections cost more than
// the longer steps save, since the steps are already SLAB_STEP_SCALE short and the limbs close). HIT_FOOTPRINT is
// pass 4's hit threshold as a fraction of the pixel footprint (a quarter: aa_coverage's ramp spans a whole one, so
// most of it stays). SHADOW_HIT_TEXELS is pass 2's, in shadow map texels: half a texel is ≈ 2.5-4 mm for
// shadow_frustum's usual 2.5-4 m extent at SHADOW_MAP_SIZE 512, under SHADOW_BIAS but not far from it, and along a
// grazing light the hit moves ≈ hitEps / cos θ (it shifts shadow edges a little: the screenshots of the PR). Both never
// go below HIT_EPS. GM_MARCH_RELAXED turns it on by default, for the screenshots only.
@(private)
MARCH_OMEGA :: 1.15
@(private)
HIT_FOOTPRINT :: 0.25
@(private)
SHADOW_HIT_TEXELS :: 0.5
@(private)
MARCH_RELAXED_DEFAULT :: #config(GM_MARCH_RELAXED, false)

// March_Settings are the march's uniforms: `omega` (1 = plain sphere tracing) and `hit_footprint` (0 = HIT_EPS only).
@(private)
March_Settings :: struct {
	omega, hit_footprint: f64,
}

// march_settings is the plain march when `relaxed` is false (the image of #268, unchanged), else the relaxed one.
@(private)
march_settings :: proc(relaxed: bool) -> March_Settings {
	return relaxed ? {MARCH_OMEGA, HIT_FOOTPRINT} : {1, 0}
}

// march_hit_eps is pass 4's hit threshold at `t` (modern_body.fs): `hit_footprint` pixel footprints, at least HIT_EPS.
@(private)
march_hit_eps :: proc(t, pixel_scale, hit_footprint: f64) -> f64 {
	return max(HIT_EPS, hit_footprint * t * pixel_scale)
}

// shadow_hit_eps is pass 2's hit threshold (the uniform `hitEps` of modern_shadow.fs): HIT_EPS, or relaxed
// SHADOW_HIT_TEXELS shadow map texels (`Shadow_Frustum.texel`), at least HIT_EPS.
@(private)
shadow_hit_eps :: proc(texel: f64, relaxed: bool) -> f64 {
	return relaxed ? max(HIT_EPS, SHADOW_HIT_TEXELS * texel) : HIT_EPS
}

// march_rejects is the over-relaxed march's check (marchRejects in modern_sdf.glsl; Keinert et al.): with omega > 1 a
// point is rejected, and the march goes back to the plain step from the previous point, when it is inside the body
// (d < 0: the step overshot) or its safe sphere and the previous one do not overlap along the ray, so a surface may
// lie between them. Never with omega = 1: the plain march.
@(private)
march_rejects :: proc(d, prev_d, step, omega: f64) -> bool {
	return omega > 1 && (d < 0 || (d + prev_d) * SLAB_STEP_SCALE < step)
}

// March_Result: where the march stopped, whether it hit and how many distance evaluations it took.
@(private)
March_Result :: struct {
	t:     f64,
	hit:   bool,
	steps: int,
}

// march_sdf is the CPU mirror of the shaders' march (modern_shadow.fs; modern_body.fs without the AA bookkeeping):
// from `t` to `t_exit` along `origin + t·dir` over player `player`'s `sdf_eval`, a hit at d < `hit_eps`, each step
// d·SLAB_STEP_SCALE·omega, a rejected point (march_rejects) replaced by the plain step from the previous one (omega
// drops to 1 for the rest of the ray). Leaving the box ends the march only if the plain step would leave it too.
@(private)
march_sdf :: proc(
	scene: Sdf_Scene,
	player: int,
	origin, dir: core.V3,
	t, t_exit, omega, hit_eps: f64,
) -> March_Result {
	t, omega := t, omega
	prev_d, step := 0.0, 0.0
	for i in 0 ..< MAX_STEPS {
		d := sdf_eval(scene, player, origin + dir * t)
		if march_rejects(d, prev_d, step, omega) {
			t += prev_d * SLAB_STEP_SCALE - step
			step = prev_d * SLAB_STEP_SCALE
			omega = 1
			continue
		}
		if d < hit_eps {
			return {t, true, i + 1}
		}
		t_prev := t
		step = d * SLAB_STEP_SCALE * omega
		prev_d = d
		t += step
		if t > t_exit && (omega <= 1 || t_prev + d * SLAB_STEP_SCALE > t_exit) {
			return {t, false, i + 1}
		}
	}
	return {t, false, MAX_STEPS}
}

// Ghost picks the player drawn translucent by pass 5 (ADR 0008 d10), by render slot: slot p is the body in
// `theme.players[p]`'s colour (sdf_scene_build). An enum rather than `Maybe(int)`: the zero value is "no ghost" (the
// default), it cycles in declaration order like `Theme_Id`, and it cannot name a slot that does not exist.
Ghost :: enum {
	None,
	Player_0,
	Player_1,
}
#assert(len(Ghost) == core.PLAYER_COUNT + 1)

// ghost_player is the render slot `g` names; `ok` = false for `.None`. Public: `ui`'s tests check which body that
// slot holds.
ghost_player :: proc(g: Ghost) -> (p: int, ok: bool) {
	switch g {
	case .None:
		return 0, false
	case .Player_0:
		return 0, true
	case .Player_1:
		return 1, true
	}
	return 0, false
}

// The ghost's alpha (pass 5, `ghost_alpha`): GHOST_ALPHA facing the camera, plus a fresnel term
// `GHOST_FRESNEL_STRENGTH·(1 − n·v)^GHOST_FRESNEL_POWER` so its silhouette reads brighter than its inside. Our values
// (spec: ≈ 0.4), chosen on the screenshots; none is a STRUCTURAL_LITERALS value, so the GLSL grep still sees them.
@(private)
GHOST_ALPHA :: 0.4
@(private)
GHOST_FRESNEL_POWER :: 2.5
@(private)
GHOST_FRESNEL_STRENGTH :: 0.45

// The data texture holds `sdf_pack`'s output: one row per primitive slot (both players) then one per limb and player
// (#264), one RGBA32F texel per packed texel, so texel (x, y) is texel `y·SDF_TEXELS_PER_PRIM + x` of `sdf_pack`'s
// layout.
MODERN_DATA_WIDTH :: SDF_TEXELS_PER_PRIM
MODERN_DATA_HEIGHT :: SDF_ROWS
#assert(MODERN_DATA_WIDTH * MODERN_DATA_HEIGHT * SDF_FLOATS_PER_TEXEL == SDF_PACK_FLOATS)

// DATA_TEXTURE_UNIT is the texture unit the data texture is bound to for the body and shadow passes (`sdfData`);
// SHADOW_TEXTURE_UNIT is the shadow map's for the mat and body passes (`shadowMap`).
@(private)
DATA_TEXTURE_UNIT :: 0
@(private)
SHADOW_TEXTURE_UNIT :: 1

// SHADOW_BIAS and SHADOW_NORMAL_OFFSET (m) move a receiver toward the light and along its normal before the lookup,
// so a surface does not shadow itself (acne) and contact shadows do not detach (peter-panning: the smaller the
// better). SHADOW_PCF_RADIUS: the PCF grid is (2·radius + 1)² texel-spaced taps. Tuned on screen (#237 PR 2).
@(private)
SHADOW_BIAS :: 0.005
@(private)
SHADOW_NORMAL_OFFSET :: 0.01
@(private)
SHADOW_PCF_RADIUS :: 1

// FULLSCREEN_TRIANGLE_VERTICES: a background pass is one triangle covering the viewport (modern_bg.vs).
@(private)
FULLSCREEN_TRIANGLE_VERTICES :: 3

// Glsl_Define is one `#define name value` of the block modern_shader_source inserts: the GLSL never spells these
// values (test_modern_glsl_no_literal_constants). `is_int` = written as a GLSL int, otherwise as a float literal.
@(private)
Glsl_Define :: struct {
	name:   string,
	value:  f64,
	is_int: bool,
}

// MODERN_GLSL_DEFINES are the Odin constants the modern shaders read, by the same name.
@(private, rodata)
MODERN_GLSL_DEFINES := [?]Glsl_Define {
	{"PLAYER_COUNT", core.PLAYER_COUNT, true},
	{"SDF_PRIMS_PER_PLAYER", SDF_PRIMS_PER_PLAYER, true},
	{"SDF_TEXELS_PER_PRIM", SDF_TEXELS_PER_PRIM, true},
	{"SDF_TEXEL_POINTS", SDF_TEXEL_POINTS, true},
	{"SDF_TEXEL_COLOR_TAG", SDF_TEXEL_COLOR_TAG, true},
	{"SDF_TAG_KINDS", SDF_TAG_KINDS, true},
	{"SDF_KIND_ROUND_CONE", f64(Sdf_Kind.Round_Cone), true},
	{"SDF_KIND_SLAB", f64(Sdf_Kind.Slab), true},
	{"SDF_KIND_SPHERE", f64(Sdf_Kind.Sphere), true},
	{"SDF_GROUP_TORSO", f64(Sdf_Group.Torso), true},
	{"SDF_GROUP_ATTACHED", f64(Sdf_Group.Attached), true},
	{"SDF_GROUP_OTHER", f64(Sdf_Group.Other), true},
	{"SDF_GROUP_COUNT", len(Sdf_Group), true},
	{"SDF_LIMBS", SDF_LIMBS, true},
	{"SDF_LIMB_ROW0", SDF_LIMB_ROW0, true},
	{"SDF_LIMB_TEXEL_SPHERE", SDF_LIMB_TEXEL_SPHERE, true},
	{"SDF_LIMB_TEXEL_RANGE", SDF_LIMB_TEXEL_RANGE, true},
	{"MAX_STEPS", MAX_STEPS, true},
	{"SMOOTH_K", SMOOTH_K, false},
	{"SLAB_STEP_SCALE", SLAB_STEP_SCALE, false},
	{"SDF_FAR", SDF_FAR, false},
	{"HIT_EPS", HIT_EPS, false},
	{"NORMAL_EPS", NORMAL_EPS, false},
	{"NORMAL_REACH", NORMAL_REACH, false},
	{"RIM_POWER", RIM_POWER, false},
	{"CAMERA_NEAR", core.CAMERA_NEAR, false},
	{"MAT_HALF_SIZE", MAT_HALF_SIZE, false},
	{"MAT_EDGE_FALLOFF", MAT_EDGE_FALLOFF, false},
	{"TATAMI_TILE_L", TATAMI_TILE_L, false},
	{"TATAMI_TILE_W", TATAMI_TILE_W, false},
	{"TATAMI_SEAM_WIDTH", TATAMI_SEAM_WIDTH, false},
	{"MAT_MIN_FOOTPRINT", MAT_MIN_FOOTPRINT, false},
	{"MAT_VERTICES", MAT_VERTICES, true},
	{"SHADOW_BIAS", SHADOW_BIAS, false},
	{"SHADOW_NORMAL_OFFSET", SHADOW_NORMAL_OFFSET, false},
	{"SHADOW_PCF_RADIUS", SHADOW_PCF_RADIUS, true},
	{"AO_MAX_DIST", AO_MAX_DIST, false},
	{"AO_STRENGTH", AO_STRENGTH, false},
	{"GHOST_ALPHA", GHOST_ALPHA, false},
	{"GHOST_FRESNEL_POWER", GHOST_FRESNEL_POWER, false},
	{"GHOST_FRESNEL_STRENGTH", GHOST_FRESNEL_STRENGTH, false},
}

// glsl_define_value writes `d.value` as GLSL source into `buf`: an int, or the shortest f64 round-trip text with a
// `.0` added when it would otherwise read as an int (`1e+30` is already a float literal).
@(private)
glsl_define_value :: proc(buf: []u8, d: Glsl_Define) -> string {
	if d.is_int {
		return strconv.write_int(buf, i64(d.value), 10)
	}
	s := strconv.write_float(buf, d.value, 'g', -1, 64, nil)
	if !strings.contains_any(s, ".e") {
		n := len(s)
		buf[n], buf[n + 1] = '.', '0'
		return string(buf[:n + 2])
	}
	return s
}

// modern_shader_source returns `src` with one `#define` per MODERN_GLSL_DEFINES entry, then each of `chunks` in order
// (GLSL without a #version line, e.g. MODERN_SDF_GLSL), inserted after its first line (the `#version` line, which must
// stay first). Allocated with `allocator`.
modern_shader_source :: proc(
	src: string,
	chunks: []string = nil,
	allocator := context.allocator,
) -> (
	out: string,
	err: mem.Allocator_Error,
) {
	nl := strings.index_byte(src, '\n')
	assert(strings.has_prefix(src, "#version") && nl >= 0, "modern shader without a #version line")
	b := strings.builder_make(allocator) or_return
	want, wrote := 0, 0
	write :: proc(b: ^strings.Builder, s: string, want, wrote: ^int) {
		want^ += len(s)
		wrote^ += strings.write_string(b, s)
	}
	write(&b, src[:nl + 1], &want, &wrote)
	buf: [64]u8
	for d in MODERN_GLSL_DEFINES {
		for piece in ([]string{"#define ", d.name, " ", glsl_define_value(buf[:], d), "\n"}) {
			write(&b, piece, &want, &wrote)
		}
	}
	for chunk in chunks {
		write(&b, chunk, &want, &wrote)
	}
	write(&b, src[nl + 1:], &want, &wrote)
	if wrote != want {
		strings.builder_destroy(&b)
		return "", .Out_Of_Memory // the builder could not grow
	}
	return strings.to_string(b), nil
}

Modern_Error :: enum {
	None,
	Shader_Compile, // a GLSL source did not compile or link (raylib fell back to its default shader)
	Shader_Interface, // a uniform or vertex attribute of the GLSL is missing
	Gl_Procs, // raylib's context gave no address for a GL function this file calls directly
	Data_Texture, // the RGBA32F data texture could not be made or updated
	Shadow_Map, // the shadow map's depth texture or framebuffer could not be made (incomplete)
	Out_Of_Memory,
}

// Modern_Renderer owns the shaders, the empty VAO of the fullscreen passes, the proxy boxes' VAO/VBO, the SDF data
// texture and the per-frame CPU scene, packed buffer and proxy vertices (persistent: no allocation per frame). Needs a
// GL context (after `rl.InitWindow`).
Modern_Renderer :: struct {
	bg_shader:       rl.Shader,
	loc_bg_top:      c.int,
	loc_bg_bottom:   c.int,
	mat_shader:      rl.Shader,
	loc_mat:         [Mat_Uniform]c.int,
	body_shader:     rl.Shader,
	loc_body:        [Body_Uniform]c.int,
	shadow_shader:   rl.Shader,
	attrib_position: c.int, // the location of `vertexPosition` in body and shadow (the proxy VAO's attribute)
	loc_shadow:      [Shadow_Uniform]c.int,
	shadow_fbo:      u32, // depth only: shadow_map attached, no colour buffer
	shadow_map:      u32, // SHADOW_MAP_SIZE² DEPTH_COMPONENT24 with GL_COMPARE_REF_TO_TEXTURE
	empty_vao:       u32, // core profile needs a bound VAO even for a draw without attributes
	proxy_vao:       u32,
	proxy_vbo:       u32,
	data_texture:    u32,
	timing:          ^Pass_Timings, // nil (the default) = no GPU timer queries; set by the render bench only
	relaxed:         bool, // the relaxed march (march_settings); MARCH_RELAXED_DEFAULT, set by the render bench
	scene:           Sdf_Scene,
	packed:          [SDF_PACK_FLOATS]f32,
	proxy:           [PROXY_BOXES * PROXY_BOX_VERTICES][3]f32,
}

// PROXY_BOXES: the proxy VBO holds each player's box twice, as pass 4 draws it (grown by proxy_aa_margin with aa) and
// then as pass 2 does (sdf_player_bounds), so one upload per frame serves both passes.
@(private)
PROXY_BOXES :: 2 * core.PLAYER_COUNT

@(private = "file")
modern_set_proc_address :: proc(p: rawptr, name: cstring) {
	(^rawptr)(p)^ = rlgl.GetProcAddress(name)
}

// MAX_STALE_GL_ERRORS bounds the loop that clears errors left by earlier GL calls before checking our own.
@(private = "file")
MAX_STALE_GL_ERRORS :: 16

@(private = "file")
gl_clear_errors :: proc() {
	for _ in 0 ..< MAX_STALE_GL_ERRORS {
		if gl.GetError() == gl.NO_ERROR {
			return
		}
	}
}

// modern_load_shader compiles `vs`/`fs` with the define block, `fs` also with `fs_chunks` (modern_shader_source).
// Returns a zero shader on failure.
@(private = "file")
modern_load_shader :: proc(
	vs, fs: string,
	fs_chunks: []string,
	allocator: mem.Allocator,
) -> (
	shader: rl.Shader,
	err: Modern_Error,
) {
	vs_src, vs_err := modern_shader_source(vs, nil, allocator)
	if vs_err != nil {
		return {}, .Out_Of_Memory
	}
	defer delete(vs_src, allocator)
	fs_src, fs_err := modern_shader_source(fs, fs_chunks, allocator)
	if fs_err != nil {
		return {}, .Out_Of_Memory
	}
	defer delete(fs_src, allocator)
	vs_c, vs_c_err := strings.clone_to_cstring(vs_src, allocator)
	if vs_c_err != nil {
		return {}, .Out_Of_Memory
	}
	defer delete(vs_c, allocator)
	fs_c, fs_c_err := strings.clone_to_cstring(fs_src, allocator)
	if fs_c_err != nil {
		return {}, .Out_Of_Memory
	}
	defer delete(fs_c, allocator)
	shader = rl.LoadShaderFromMemory(vs_c, fs_c)
	if shader.id == rlgl.GetShaderIdDefault() || !rl.IsShaderValid(shader) {
		return {}, .Shader_Compile
	}
	return shader, .None
}

// Modern_Program names the four shader programs; the order is the link order (the shadow program checks its attribute
// against the body's).
Modern_Program :: enum {
	Bg,
	Mat,
	Body,
	Shadow,
}

// Shader_File is one GLSL source: its file name in `shaders/` (what hot reload re-reads) and the `#load`ed text.
@(private)
Shader_File :: struct {
	name:     string,
	embedded: string,
}

// Shader_Program_Desc: a program's vertex and fragment sources and the chunks inserted into the fragment one.
@(private)
Shader_Program_Desc :: struct {
	vs, fs: Shader_File,
	chunks: []Shader_File,
}

@(private, rodata)
MODERN_PROGRAMS := [Modern_Program]Shader_Program_Desc {
	.Bg = {vs = {"modern_bg.vs", MODERN_BG_VS}, fs = {"modern_bg.fs", MODERN_BG_FS}},
	.Mat = {
		vs = {"modern_mat.vs", MODERN_MAT_VS},
		fs = {"modern_mat.fs", MODERN_MAT_FS},
		chunks = {
			{"modern_sdf_data.glsl", MODERN_SDF_DATA_GLSL},
			{"modern_shadow_lookup.glsl", MODERN_SHADOW_LOOKUP_GLSL},
			{"modern_ao.glsl", MODERN_AO_GLSL},
		},
	},
	.Body = {
		vs = {"modern_body.vs", MODERN_BODY_VS},
		fs = {"modern_body.fs", MODERN_BODY_FS},
		chunks = {
			{"modern_sdf_data.glsl", MODERN_SDF_DATA_GLSL},
			{"modern_sdf.glsl", MODERN_SDF_GLSL},
			{"modern_shadow_lookup.glsl", MODERN_SHADOW_LOOKUP_GLSL},
			{"modern_ao.glsl", MODERN_AO_GLSL},
		},
	},
	// Pass 2 rasterises the same proxy VAO with modern_body.vs.
	.Shadow = {
		vs = {"modern_body.vs", MODERN_BODY_VS},
		fs = {"modern_shadow.fs", MODERN_SHADOW_FS},
		chunks = {
			{"modern_sdf_data.glsl", MODERN_SDF_DATA_GLSL},
			{"modern_sdf.glsl", MODERN_SDF_GLSL},
		},
	},
}

// MAX_PROGRAM_CHUNKS bounds a program's chunk list (the body's four).
@(private)
MAX_PROGRAM_CHUNKS :: 4

// Shader_Sources are the GLSL texts of one program, from the embedded copies or from disk (hot reload).
@(private)
Shader_Sources :: struct {
	vs, fs:      string,
	chunks:      [MAX_PROGRAM_CHUNKS]string,
	chunk_count: int,
}

@(private)
modern_embedded_sources :: proc(id: Modern_Program) -> (src: Shader_Sources) {
	d := MODERN_PROGRAMS[id]
	src.vs, src.fs = d.vs.embedded, d.fs.embedded
	for c, i in d.chunks {
		src.chunks[i] = c.embedded
	}
	src.chunk_count = len(d.chunks)
	return
}

// modern_link_program compiles program `id` from `src`, fetches its uniform locations and checks its interface
// (`Shader_Interface`: a uniform or the vertex attribute is missing, or the shadow program's attribute differs from the
// body's: raylib binds `vertexPosition` to a fixed location before linking, checked rather than assumed). On success
// the program and its locations replace the renderer's and the old program is unloaded; on error `r` is untouched.
// Init and hot reload share this path.
@(private)
modern_link_program :: proc(
	r: ^Modern_Renderer,
	id: Modern_Program,
	src: Shader_Sources,
	allocator: mem.Allocator,
) -> Modern_Error {
	src := src
	shader, err := modern_load_shader(src.vs, src.fs, src.chunks[:src.chunk_count], allocator)
	if err != .None {
		return err
	}
	ok := false
	defer if !ok {
		rl.UnloadShader(shader)
	}
	old: ^rl.Shader
	switch id {
	case .Bg:
		top := rl.GetShaderLocation(shader, UNIFORM_BACKGROUND_TOP)
		bottom := rl.GetShaderLocation(shader, UNIFORM_BACKGROUND_BOTTOM)
		if top < 0 || bottom < 0 {
			return .Shader_Interface
		}
		r.loc_bg_top, r.loc_bg_bottom = top, bottom
		old = &r.bg_shader
	case .Mat:
		locs: [Mat_Uniform]c.int
		for name, u in MAT_UNIFORM_NAMES {
			locs[u] = rl.GetShaderLocation(shader, name)
			if locs[u] < 0 {
				return .Shader_Interface
			}
		}
		r.loc_mat = locs
		old = &r.mat_shader
	case .Body:
		locs: [Body_Uniform]c.int
		for name, u in BODY_UNIFORM_NAMES {
			locs[u] = rl.GetShaderLocation(shader, name)
			if locs[u] < 0 {
				return .Shader_Interface
			}
		}
		attrib := rl.GetShaderLocationAttrib(shader, ATTRIB_POSITION)
		// Once the proxy VAO exists its attribute pointer is bound to `attrib_position`.
		if attrib < 0 || (r.proxy_vao != 0 && attrib != r.attrib_position) {
			return .Shader_Interface
		}
		r.loc_body = locs
		r.attrib_position = attrib
		old = &r.body_shader
	case .Shadow:
		locs: [Shadow_Uniform]c.int
		for name, u in SHADOW_UNIFORM_NAMES {
			locs[u] = rl.GetShaderLocation(shader, name)
			if locs[u] < 0 {
				return .Shader_Interface
			}
		}
		if rl.GetShaderLocationAttrib(shader, ATTRIB_POSITION) != r.attrib_position {
			return .Shader_Interface
		}
		r.loc_shadow = locs
		old = &r.shadow_shader
	}
	if old.id != 0 {
		rl.UnloadShader(old^)
	}
	old^ = shader
	ok = true
	return .None
}

// modern_init loads the GL procs this file calls, compiles the shaders (sources `#load`ed, define block built on
// `allocator` and freed after compiling) and makes the data texture. On error everything made so far is released.
modern_init :: proc(r: ^Modern_Renderer, allocator := context.allocator) -> Modern_Error {
	r^ = {
		relaxed = MARCH_RELAXED_DEFAULT,
	}
	gl.load_up_to(GL_MAJOR, GL_MINOR, modern_set_proc_address)
	procs := [?]rawptr {
		rawptr(gl.impl_GenTextures),
		rawptr(gl.impl_DeleteTextures),
		rawptr(gl.impl_BindTexture),
		rawptr(gl.impl_TexParameteri),
		rawptr(gl.impl_TexImage2D),
		rawptr(gl.impl_TexSubImage2D),
		rawptr(gl.impl_GetError),
		rawptr(gl.impl_GenVertexArrays),
		rawptr(gl.impl_DeleteVertexArrays),
		rawptr(gl.impl_BindVertexArray),
		rawptr(gl.impl_DrawArrays),
		rawptr(gl.impl_IsEnabled),
		rawptr(gl.impl_Enable),
		rawptr(gl.impl_Disable),
		rawptr(gl.impl_GetIntegerv),
		rawptr(gl.impl_GetBooleanv),
		rawptr(gl.impl_DepthMask),
		rawptr(gl.impl_ColorMask),
		rawptr(gl.impl_DepthFunc),
		rawptr(gl.impl_Clear),
		rawptr(gl.impl_CullFace),
		rawptr(gl.impl_ActiveTexture),
		rawptr(gl.impl_GenBuffers),
		rawptr(gl.impl_DeleteBuffers),
		rawptr(gl.impl_BindBuffer),
		rawptr(gl.impl_BufferData),
		rawptr(gl.impl_BufferSubData),
		rawptr(gl.impl_VertexAttribPointer),
		rawptr(gl.impl_EnableVertexAttribArray),
		rawptr(gl.impl_GenFramebuffers),
		rawptr(gl.impl_DeleteFramebuffers),
		rawptr(gl.impl_BindFramebuffer),
		rawptr(gl.impl_FramebufferTexture2D),
		rawptr(gl.impl_CheckFramebufferStatus),
		rawptr(gl.impl_DrawBuffers),
		rawptr(gl.impl_ReadBuffer),
		rawptr(gl.impl_Viewport),
	}
	for p in procs {
		if p == nil {
			return .Gl_Procs
		}
	}

	for id in Modern_Program {
		src := modern_embedded_sources(id)
		if err := modern_link_program(r, id, src, allocator); err != .None {
			modern_destroy(r)
			return err
		}
	}
	attrib := r.attrib_position

	gl.GenVertexArrays(1, &r.empty_vao)
	gl.GenVertexArrays(1, &r.proxy_vao)
	gl.GenBuffers(1, &r.proxy_vbo)
	if r.empty_vao == 0 || r.proxy_vao == 0 || r.proxy_vbo == 0 {
		modern_destroy(r)
		return .Out_Of_Memory
	}
	prev_vao, prev_vbo: i32
	gl.GetIntegerv(gl.VERTEX_ARRAY_BINDING, &prev_vao)
	gl.GetIntegerv(gl.ARRAY_BUFFER_BINDING, &prev_vbo)
	gl.BindVertexArray(r.proxy_vao)
	gl.BindBuffer(gl.ARRAY_BUFFER, r.proxy_vbo)
	gl.BufferData(gl.ARRAY_BUFFER, size_of(r.proxy), nil, gl.DYNAMIC_DRAW)
	gl.VertexAttribPointer(u32(attrib), 3, gl.FLOAT, false, 0, 0)
	gl.EnableVertexAttribArray(u32(attrib))
	gl.BindVertexArray(u32(prev_vao))
	gl.BindBuffer(gl.ARRAY_BUFFER, u32(prev_vbo))

	// Our own texture through vendor:OpenGL, not rlLoadTexture: texelFetch needs a complete texture, so no mipmaps
	// and NEAREST filtering, set here rather than left to raylib's defaults.
	gl_clear_errors()
	gl.GenTextures(1, &r.data_texture)
	if r.data_texture == 0 {
		modern_destroy(r)
		return .Data_Texture
	}
	prev: i32
	gl.GetIntegerv(gl.TEXTURE_BINDING_2D, &prev)
	gl.BindTexture(gl.TEXTURE_2D, r.data_texture)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
	gl.TexImage2D(
		gl.TEXTURE_2D,
		0,
		gl.RGBA32F,
		MODERN_DATA_WIDTH,
		MODERN_DATA_HEIGHT,
		0,
		gl.RGBA,
		gl.FLOAT,
		nil,
	)
	tex_err := gl.GetError()
	gl.BindTexture(gl.TEXTURE_2D, u32(prev))
	if tex_err != gl.NO_ERROR {
		modern_destroy(r)
		return .Data_Texture
	}
	if !shadow_map_init(r) {
		modern_destroy(r)
		return .Shadow_Map
	}
	return .None
}

// shadow_map_init makes the shadow map: a SHADOW_MAP_SIZE² `DEPTH_COMPONENT24` texture through vendor:OpenGL (not
// raylib's rlLoadTextureDepth, which sets neither the compare mode nor LINEAR), compared with
// `GL_COMPARE_REF_TO_TEXTURE`/`LEQUAL` so `sampler2DShadow` returns how lit a tap is and LINEAR filtering makes each
// tap a bilinear 2×2 compare; and a framebuffer with only that depth attachment (draw and read buffers NONE). The
// texture and framebuffer bindings are restored. False when either cannot be made or the framebuffer is incomplete.
@(private = "file")
shadow_map_init :: proc(r: ^Modern_Renderer) -> bool {
	gl_clear_errors()
	gl.GenTextures(1, &r.shadow_map)
	gl.GenFramebuffers(1, &r.shadow_fbo)
	if r.shadow_map == 0 || r.shadow_fbo == 0 {
		return false
	}
	prev_tex, prev_draw, prev_read: i32
	gl.GetIntegerv(gl.TEXTURE_BINDING_2D, &prev_tex)
	gl.GetIntegerv(gl.DRAW_FRAMEBUFFER_BINDING, &prev_draw)
	gl.GetIntegerv(gl.READ_FRAMEBUFFER_BINDING, &prev_read)
	defer {
		gl.BindTexture(gl.TEXTURE_2D, u32(prev_tex))
		gl.BindFramebuffer(gl.DRAW_FRAMEBUFFER, u32(prev_draw))
		gl.BindFramebuffer(gl.READ_FRAMEBUFFER, u32(prev_read))
	}
	gl.BindTexture(gl.TEXTURE_2D, r.shadow_map)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_COMPARE_MODE, gl.COMPARE_REF_TO_TEXTURE)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_COMPARE_FUNC, gl.LEQUAL)
	gl.TexImage2D(
		gl.TEXTURE_2D,
		0,
		gl.DEPTH_COMPONENT24,
		SHADOW_MAP_SIZE,
		SHADOW_MAP_SIZE,
		0,
		gl.DEPTH_COMPONENT,
		gl.UNSIGNED_INT,
		nil,
	)
	gl.BindFramebuffer(gl.FRAMEBUFFER, r.shadow_fbo)
	gl.FramebufferTexture2D(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, r.shadow_map, 0)
	none := u32(gl.NONE)
	gl.DrawBuffers(1, &none)
	gl.ReadBuffer(gl.NONE)
	complete := gl.CheckFramebufferStatus(gl.FRAMEBUFFER) == gl.FRAMEBUFFER_COMPLETE
	return complete && gl.GetError() == gl.NO_ERROR
}

// Modern_Pass names modern_draw_scene's passes for the optional GPU timings (Pass_Timings).
Modern_Pass :: enum {
	Background, // pass 1
	Shadow, // pass 2
	Mat, // pass 3
	Bodies, // pass 4
	Ghost, // pass 5 (only with a ghost)
}

// Pass_Timings holds one `GL_TIME_ELAPSED` query per pass. With `Modern_Renderer.timing` pointing at one,
// modern_draw_scene wraps each pass it draws in its query and marks it in `ran` (cleared at the start of the call).
// The queries are never nested (one pass at a time). Read the results with pass_timings_read after `glFinish`.
Pass_Timings :: struct {
	queries: [Modern_Pass]u32,
	ran:     [Modern_Pass]bool,
}

// pass_timings_init makes the queries; false if the context has no timer queries (GL 3.3 core has them) or gave
// no ids. Needs the GL procs modern_init loads.
pass_timings_init :: proc(t: ^Pass_Timings) -> bool {
	t^ = {}
	if gl.impl_GenQueries == nil ||
	   gl.impl_DeleteQueries == nil ||
	   gl.impl_BeginQuery == nil ||
	   gl.impl_EndQuery == nil ||
	   gl.impl_GetQueryObjectui64v == nil {
		return false
	}
	gl.GenQueries(len(t.queries), &t.queries[Modern_Pass(0)])
	for q in t.queries {
		if q == 0 {
			pass_timings_destroy(t)
			return false
		}
	}
	return true
}

// pass_timings_destroy deletes the queries. Safe on a zero or partly made Pass_Timings.
pass_timings_destroy :: proc(t: ^Pass_Timings) {
	if gl.impl_DeleteQueries != nil {
		gl.DeleteQueries(len(t.queries), &t.queries[Modern_Pass(0)])
	}
	t^ = {}
}

// pass_timings_read returns each pass's GPU time in nanoseconds for the last modern_draw_scene (0 for a pass that
// did not run, see `ran`). Blocks until the results are available: call it after `glFinish`.
pass_timings_read :: proc(t: ^Pass_Timings) -> (ns: [Modern_Pass]u64) {
	for pass in Modern_Pass {
		if t.ran[pass] {
			gl.GetQueryObjectui64v(t.queries[pass], gl.QUERY_RESULT, &ns[pass])
		}
	}
	return
}

@(private = "file")
timing_begin :: proc(r: ^Modern_Renderer, pass: Modern_Pass) {
	if r.timing != nil {
		gl.BeginQuery(gl.TIME_ELAPSED, r.timing.queries[pass])
		r.timing.ran[pass] = true
	}
}

@(private = "file")
timing_end :: proc(r: ^Modern_Renderer) {
	if r.timing != nil {
		gl.EndQuery(gl.TIME_ELAPSED)
	}
}

// modern_destroy releases the GL objects and the shaders. Safe on a partly initialised renderer.
modern_destroy :: proc(r: ^Modern_Renderer) {
	if r.data_texture != 0 {
		gl.DeleteTextures(1, &r.data_texture)
	}
	if r.shadow_fbo != 0 {
		gl.DeleteFramebuffers(1, &r.shadow_fbo)
	}
	if r.shadow_map != 0 {
		gl.DeleteTextures(1, &r.shadow_map)
	}
	if r.empty_vao != 0 {
		gl.DeleteVertexArrays(1, &r.empty_vao)
	}
	if r.proxy_vao != 0 {
		gl.DeleteVertexArrays(1, &r.proxy_vao)
	}
	if r.proxy_vbo != 0 {
		gl.DeleteBuffers(1, &r.proxy_vbo)
	}
	if r.bg_shader.id != 0 {
		rl.UnloadShader(r.bg_shader)
	}
	if r.mat_shader.id != 0 {
		rl.UnloadShader(r.mat_shader)
	}
	if r.body_shader.id != 0 {
		rl.UnloadShader(r.body_shader)
	}
	if r.shadow_shader.id != 0 {
		rl.UnloadShader(r.shadow_shader)
	}
	r^ = {}
}

@(private = "file")
v3_to_f32 :: proc(v: core.V3) -> [3]f32 {
	return {f32(v.x), f32(v.y), f32(v.z)}
}

// Gl_Saved_State is the GL state modern_draw_scene changes and restores, so raylib's 2D overlays drawn later work.
@(private = "file")
Gl_Saved_State :: struct {
	culling, depth_test, alpha_to_coverage, blend:            bool,
	depth_mask:                                               bool,
	color_mask:                                               [4]bool,
	depth_func, cull_face, active_texture, texture, vao, vbo: i32,
	shadow_texture:                                           i32, // SHADOW_TEXTURE_UNIT's binding
	draw_fbo, read_fbo:                                       i32, // the window's (0) or BeginTextureMode's
	viewport:                                                 [4]i32,
	blend_src_rgb, blend_dst_rgb, blend_src_a, blend_dst_a:   i32, // pass 5 sets the blend func
	blend_eq_rgb, blend_eq_a:                                 i32,
}

@(private = "file")
gl_save_state :: proc() -> (s: Gl_Saved_State) {
	s.culling = gl.IsEnabled(gl.CULL_FACE)
	s.depth_test = gl.IsEnabled(gl.DEPTH_TEST)
	s.alpha_to_coverage = gl.IsEnabled(gl.SAMPLE_ALPHA_TO_COVERAGE)
	s.blend = gl.IsEnabled(gl.BLEND)
	gl.GetBooleanv(gl.DEPTH_WRITEMASK, &s.depth_mask)
	gl.GetBooleanv(gl.COLOR_WRITEMASK, &s.color_mask[0])
	gl.GetIntegerv(gl.DEPTH_FUNC, &s.depth_func)
	gl.GetIntegerv(gl.CULL_FACE_MODE, &s.cull_face)
	gl.GetIntegerv(gl.ACTIVE_TEXTURE, &s.active_texture)
	gl.ActiveTexture(gl.TEXTURE0 + SHADOW_TEXTURE_UNIT)
	gl.GetIntegerv(gl.TEXTURE_BINDING_2D, &s.shadow_texture)
	gl.ActiveTexture(gl.TEXTURE0 + DATA_TEXTURE_UNIT) // `texture` is the data texture unit's binding
	gl.GetIntegerv(gl.TEXTURE_BINDING_2D, &s.texture)
	gl.GetIntegerv(gl.DRAW_FRAMEBUFFER_BINDING, &s.draw_fbo)
	gl.GetIntegerv(gl.READ_FRAMEBUFFER_BINDING, &s.read_fbo)
	gl.GetIntegerv(gl.VIEWPORT, &s.viewport[0])
	gl.GetIntegerv(gl.VERTEX_ARRAY_BINDING, &s.vao)
	gl.GetIntegerv(gl.ARRAY_BUFFER_BINDING, &s.vbo)
	gl.GetIntegerv(gl.BLEND_SRC_RGB, &s.blend_src_rgb)
	gl.GetIntegerv(gl.BLEND_DST_RGB, &s.blend_dst_rgb)
	gl.GetIntegerv(gl.BLEND_SRC_ALPHA, &s.blend_src_a)
	gl.GetIntegerv(gl.BLEND_DST_ALPHA, &s.blend_dst_a)
	gl.GetIntegerv(gl.BLEND_EQUATION_RGB, &s.blend_eq_rgb)
	gl.GetIntegerv(gl.BLEND_EQUATION_ALPHA, &s.blend_eq_a)
	return
}

// gl_restore_target binds the saved draw and read framebuffers and viewport again (after pass 2's shadow framebuffer).
@(private = "file")
gl_restore_target :: proc(s: Gl_Saved_State) {
	gl.BindFramebuffer(gl.DRAW_FRAMEBUFFER, u32(s.draw_fbo))
	gl.BindFramebuffer(gl.READ_FRAMEBUFFER, u32(s.read_fbo))
	gl.Viewport(s.viewport[0], s.viewport[1], s.viewport[2], s.viewport[3])
}

@(private = "file")
gl_set :: proc(cap: u32, on: bool) {
	if on {
		gl.Enable(cap)
	} else {
		gl.Disable(cap)
	}
}

@(private = "file")
gl_restore_state :: proc(s: Gl_Saved_State) {
	gl_set(gl.CULL_FACE, s.culling)
	gl_set(gl.DEPTH_TEST, s.depth_test)
	gl_set(gl.SAMPLE_ALPHA_TO_COVERAGE, s.alpha_to_coverage)
	gl_set(gl.BLEND, s.blend)
	gl.BlendFuncSeparate(
		u32(s.blend_src_rgb),
		u32(s.blend_dst_rgb),
		u32(s.blend_src_a),
		u32(s.blend_dst_a),
	)
	gl.BlendEquationSeparate(u32(s.blend_eq_rgb), u32(s.blend_eq_a))
	gl.DepthMask(s.depth_mask)
	gl.ColorMask(s.color_mask[0], s.color_mask[1], s.color_mask[2], s.color_mask[3])
	gl.DepthFunc(u32(s.depth_func))
	gl.CullFace(u32(s.cull_face))
	gl.BindTexture(gl.TEXTURE_2D, u32(s.texture)) // DATA_TEXTURE_UNIT, active since gl_save_state
	gl.ActiveTexture(gl.TEXTURE0 + SHADOW_TEXTURE_UNIT)
	gl.BindTexture(gl.TEXTURE_2D, u32(s.shadow_texture))
	gl.ActiveTexture(u32(s.active_texture))
	gl_restore_target(s)
	gl.BindVertexArray(u32(s.vao))
	gl.BindBuffer(gl.ARRAY_BUFFER, u32(s.vbo))
}

// modern_draw_scene draws `pos` in the modern look with `theme`, seen by `cam` with `aspect`, after rebuilding the SDF
// scene and uploading it to the data texture: pass 1, the gradient background (no depth); pass 2, the shadow map
// (each player's `sdf_player_bounds` box from the key, `shadow_frustum`, into the depth-only framebuffer, then the
// caller's framebuffer and viewport again); pass 3, the mat (back faces culled, so it is hidden from below; depth
// test `GL_LESS` and write on; the same `mvp` as the bodies; blending off); then pass 4, each player's proxy box (back
// faces only, depth test `GL_LESS` and write on, blending off; the fragment writes the hit's depth). Passes 3 and 4
// darken the key by the shadow map with PCF (SHADOW_TEXTURE_UNIT) and the ambient (and the bodies' fill) by the
// analytic AO of both players' primitives (ao.odin; the data texture, inside `ao_bounds`).
// `aa` on (a window with MSAA; ADR 0008 d8) = alpha-to-coverage on and a near miss within one pixel footprint writes
// its coverage (`aa_coverage`), the boxes grown by `proxy_aa_margin`; `aa` off (offscreen) = every miss discarded.
// `ghost` != `.None`: pass 4 skips that player and pass 5, last, draws it with the same shader in ghost mode (uniform
// `ghost`): alpha `ghost_alpha` blended `SRC_ALPHA, ONE_MINUS_SRC_ALPHA`, depth test on and depth write off (the
// opaque body behind it shows through; in front, it hides it), alpha-to-coverage off (coverage would turn the
// translucency into screen-door); the near-miss coverage, with `aa`, multiplies the alpha instead (the box keeps its
// `proxy_aa_margin`, so where a near miss lies over the opaque partner the ghost's edge is a faint ring of
// GHOST_ALPHA × coverage). The single march stops at the front surface, so a pixel blends the ghost once. Pass 2
// and the AO still see both players.
// Call between `BeginDrawing`/`EndDrawing` or `BeginTextureMode`/`EndTextureMode`; raylib's batch is flushed first and
// the GL state it changes (culling and cull face, depth test/func/mask, colour mask, alpha-to-coverage, blending and
// its func and equation, active texture, the data and shadow units' textures, VAO and array-buffer bindings, draw and
// read framebuffers, viewport) restored. An empty viewport (height 0, e.g. a minimised window) draws the background
// only.
modern_draw_scene :: proc(
	r: ^Modern_Renderer,
	pos: core.Position,
	cam: Camera,
	aspect: f64,
	theme: Theme,
	aa: bool,
	ghost: Ghost,
) -> Modern_Error {
	rlgl.DrawRenderBatchActive()
	if r.timing != nil {
		r.timing.ran = {}
	}
	sdf_scene_build(pos, theme, &r.scene)
	if sdf_pack(r.scene, r.packed[:]) != SDF_PACK_FLOATS {
		return .Data_Texture
	}

	saved := gl_save_state()
	defer gl_restore_state(saved)

	gl_clear_errors()
	gl.BindTexture(gl.TEXTURE_2D, r.data_texture)
	gl.TexSubImage2D(
		gl.TEXTURE_2D,
		0,
		0,
		0,
		MODERN_DATA_WIDTH,
		MODERN_DATA_HEIGHT,
		gl.RGBA,
		gl.FLOAT,
		&r.packed[0],
	)
	if gl.GetError() != gl.NO_ERROR {
		return .Data_Texture
	}

	// A fresh depth buffer for the body pass (PR 2 of #235) and the mat (#237): anything drawn earlier in the frame
	// loses its depth. glClear honours the depth mask.
	gl.DepthMask(true)
	gl.Clear(gl.DEPTH_BUFFER_BIT)

	// Pass 1: background.
	timing_begin(r, .Background)
	gl.Disable(gl.DEPTH_TEST)
	gl.Disable(gl.CULL_FACE)
	gl.Disable(gl.SAMPLE_ALPHA_TO_COVERAGE)
	top := v3_to_f32(theme.background_top)
	bottom := v3_to_f32(theme.background_bottom)
	rlgl.EnableShader(r.bg_shader.id)
	rlgl.SetUniform(r.loc_bg_top, &top, c.int(rl.ShaderUniformDataType.VEC3), 1)
	rlgl.SetUniform(r.loc_bg_bottom, &bottom, c.int(rl.ShaderUniformDataType.VEC3), 1)
	gl.BindVertexArray(r.empty_vao)
	gl.DrawArrays(gl.TRIANGLES, 0, FULLSCREEN_TRIANGLE_VERTICES)
	rlgl.DisableShader()
	timing_end(r)

	viewport: [4]i32
	gl.GetIntegerv(gl.VIEWPORT, &viewport[0])
	if viewport[3] <= 0 {
		return .None // no pixel footprint (pixel_footprint_scale would be +Inf): nothing to raster anyway
	}
	rig := light_rig(cam)
	mvp := mat_mul(projection(cam, aspect), model_view(cam))
	strength := [4]f32{f32(theme.key), f32(theme.fill), f32(theme.rim), f32(theme.ambient)}

	// Proxy boxes: pass 4's (grown by proxy_aa_margin with aa) then pass 2's (sdf_player_bounds), one upload.
	pixel_scale := pixel_footprint_scale(cam.fov, f64(viewport[3]))
	eye := camera_eye(cam)
	boxes, casters: [core.PLAYER_COUNT]Aabb
	for p in 0 ..< core.PLAYER_COUNT {
		casters[p] = sdf_player_bounds(r.scene, p)
		boxes[p] = casters[p]
		if aa {
			m := proxy_aa_margin(boxes[p], eye, pixel_scale)
			boxes[p].min -= {m, m, m}
			boxes[p].max += {m, m, m}
		}
		proxy_box_vertices(boxes[p], r.proxy[p * PROXY_BOX_VERTICES:][:PROXY_BOX_VERTICES])
		shadow_slot := (core.PLAYER_COUNT + p) * PROXY_BOX_VERTICES
		proxy_box_vertices(casters[p], r.proxy[shadow_slot:][:PROXY_BOX_VERTICES])
	}
	gl.BindBuffer(gl.ARRAY_BUFFER, r.proxy_vbo)
	gl.BufferSubData(gl.ARRAY_BUFFER, 0, size_of(r.proxy), &r.proxy[0])

	// Pass 2: the shadow map. Each player's box seen from the key, front faces only (the light is orthographic: a
	// front face is the ray's entry), depth test and write on, into the depth-only framebuffer; then the caller's
	// framebuffer and viewport again (a window, or BeginTextureMode's target in render_image_modern).
	frustum := shadow_frustum(casters[:], rig.key)
	timing_begin(r, .Shadow)
	gl.BindFramebuffer(gl.FRAMEBUFFER, r.shadow_fbo)
	gl.Viewport(0, 0, SHADOW_MAP_SIZE, SHADOW_MAP_SIZE)
	gl.Clear(gl.DEPTH_BUFFER_BIT) // the depth mask is still on
	gl.Enable(gl.DEPTH_TEST)
	gl.DepthFunc(gl.LESS)
	gl.Enable(gl.CULL_FACE)
	gl.CullFace(gl.BACK) // proxy_box_vertices is CCW outward, the light's basis right-handed (test_shadow_front_faces)
	gl.Disable(gl.BLEND)
	ray := v3_to_f32(-rig.key)
	data_unit: c.int = DATA_TEXTURE_UNIT
	rlgl.EnableShader(r.shadow_shader.id)
	rlgl.SetUniformMatrix(r.loc_shadow[.Mvp], to_raylib(frustum.view_proj))
	rlgl.SetUniform(r.loc_shadow[.Data], &data_unit, c.int(rl.ShaderUniformDataType.INT), 1)
	rlgl.SetUniform(r.loc_shadow[.Ray], &ray, c.int(rl.ShaderUniformDataType.VEC3), 1)
	march := march_settings(r.relaxed)
	omega := f32(march.omega)
	shadow_eps := f32(shadow_hit_eps(frustum.texel, r.relaxed))
	rlgl.SetUniform(r.loc_shadow[.March_Omega], &omega, c.int(rl.ShaderUniformDataType.FLOAT), 1)
	rlgl.SetUniform(r.loc_shadow[.Hit_Eps], &shadow_eps, c.int(rl.ShaderUniformDataType.FLOAT), 1)
	gl.BindVertexArray(r.proxy_vao)
	for box, p in casters {
		lo, hi := v3_to_f32(box.min), v3_to_f32(box.max)
		player := c.int(p)
		rlgl.SetUniform(r.loc_shadow[.Player], &player, c.int(rl.ShaderUniformDataType.INT), 1)
		rlgl.SetUniform(r.loc_shadow[.Box_Min], &lo, c.int(rl.ShaderUniformDataType.VEC3), 1)
		rlgl.SetUniform(r.loc_shadow[.Box_Max], &hi, c.int(rl.ShaderUniformDataType.VEC3), 1)
		first := (core.PLAYER_COUNT + p) * PROXY_BOX_VERTICES
		gl.DrawArrays(gl.TRIANGLES, i32(first), PROXY_BOX_VERTICES)
	}
	rlgl.DisableShader()
	timing_end(r)
	gl_restore_target(saved)
	// Sampled by passes 3 and 4, now that it is no longer the bound framebuffer's attachment.
	gl.ActiveTexture(gl.TEXTURE0 + SHADOW_TEXTURE_UNIT)
	gl.BindTexture(gl.TEXTURE_2D, r.shadow_map)
	gl.ActiveTexture(gl.TEXTURE0 + DATA_TEXTURE_UNIT)
	shadow_unit: c.int = SHADOW_TEXTURE_UNIT
	shadow_view_proj := to_raylib(frustum.view_proj)
	// Passes 3 and 4 read both players' primitives for the AO (the data texture stays on DATA_TEXTURE_UNIT).
	ao := ao_bounds(casters[:])
	ao_min, ao_max := v3_to_f32(ao.min), v3_to_f32(ao.max)

	// Pass 3: the mat. Depth on, so the bodies (whose gl_FragDepth uses the same mvp) sink into it where they cross
	// y = 0; its edge fades into pass 1's colour at the same row (viewportRows). The faded band writes depth too, so a
	// body below y = 0 there would be cut by a plane that looks like background (the DB's bodies stand on the floor).
	// Back faces culled: a camera below the floor (pitch reaches −π/2) sees the players, not the mat's underside.
	// Set here, not inherited from pass 2, so the passes stay independent if pass 2 is ever reordered or cached.
	timing_begin(r, .Mat)
	gl.Enable(gl.DEPTH_TEST)
	gl.DepthFunc(gl.LESS)
	gl.Enable(gl.CULL_FACE)
	gl.CullFace(gl.BACK) // modern_mat.vs's CORNERS are CCW seen from +y
	gl.Disable(gl.BLEND) // opaque: independent of raylib's blend mode
	rows := [2]f32{f32(viewport[1]), f32(viewport[3])}
	key := v3_to_f32(rig.key)
	mat_colour := v3_to_f32(theme.mat)
	seam_colour := v3_to_f32(theme.mat_seam)
	rlgl.EnableShader(r.mat_shader.id)
	rlgl.SetUniformMatrix(r.loc_mat[.Mvp], to_raylib(mvp))
	rlgl.SetUniform(r.loc_mat[.Key_Dir], &key, c.int(rl.ShaderUniformDataType.VEC3), 1)
	rlgl.SetUniform(r.loc_mat[.Light_Strength], &strength, c.int(rl.ShaderUniformDataType.VEC4), 1)
	rlgl.SetUniform(r.loc_mat[.Mat], &mat_colour, c.int(rl.ShaderUniformDataType.VEC3), 1)
	rlgl.SetUniform(r.loc_mat[.Seam], &seam_colour, c.int(rl.ShaderUniformDataType.VEC3), 1)
	rlgl.SetUniform(r.loc_mat[.Background_Top], &top, c.int(rl.ShaderUniformDataType.VEC3), 1)
	rlgl.SetUniform(
		r.loc_mat[.Background_Bottom],
		&bottom,
		c.int(rl.ShaderUniformDataType.VEC3),
		1,
	)
	rlgl.SetUniform(r.loc_mat[.Viewport_Rows], &rows, c.int(rl.ShaderUniformDataType.VEC2), 1)
	rlgl.SetUniform(r.loc_mat[.Shadow_Map], &shadow_unit, c.int(rl.ShaderUniformDataType.INT), 1)
	rlgl.SetUniformMatrix(r.loc_mat[.Shadow_View_Proj], shadow_view_proj)
	rlgl.SetUniform(r.loc_mat[.Data], &data_unit, c.int(rl.ShaderUniformDataType.INT), 1)
	rlgl.SetUniform(r.loc_mat[.Ao_Min], &ao_min, c.int(rl.ShaderUniformDataType.VEC3), 1)
	rlgl.SetUniform(r.loc_mat[.Ao_Max], &ao_max, c.int(rl.ShaderUniformDataType.VEC3), 1)
	gl.BindVertexArray(r.empty_vao)
	gl.DrawArrays(gl.TRIANGLES, 0, MAT_VERTICES)
	rlgl.DisableShader()
	timing_end(r)

	// Pass 4: opaque players, each its own proxy box and SDF (the players never blend).
	timing_begin(r, .Bodies)
	gl.CullFace(gl.FRONT) // with raylib's glFrontFace(GL_CCW), which it never changes: proxy_box_vertices is CCW outward
	gl_set(gl.SAMPLE_ALPHA_TO_COVERAGE, aa) // the edge alpha becomes MSAA coverage; offscreen discards near misses
	// The edge alpha is coverage, not translucency: keep it out of the colour buffer's alpha (GL_SAMPLE_ALPHA_TO_ONE
	// would too, but GLES/wasm lacks it), so a target later drawn with blending stays opaque.
	gl.ColorMask(true, true, true, false)

	vec3s := [?]struct {
		u: Body_Uniform,
		v: core.V3,
	} {
		{.Eye, eye},
		{.Forward, camera_forward(cam)},
		{.Key_Dir, rig.key},
		{.Fill_Dir, rig.fill},
		{.Rim_Dir, rig.rim},
	}
	aa_on := c.int(aa ? 1 : 0)
	scale := f32(pixel_scale)
	rlgl.EnableShader(r.body_shader.id)
	rlgl.SetUniformMatrix(r.loc_body[.Mvp], to_raylib(mvp))
	rlgl.SetUniform(r.loc_body[.Data], &data_unit, c.int(rl.ShaderUniformDataType.INT), 1)
	rlgl.SetUniform(r.loc_body[.Shadow_Map], &shadow_unit, c.int(rl.ShaderUniformDataType.INT), 1)
	rlgl.SetUniformMatrix(r.loc_body[.Shadow_View_Proj], shadow_view_proj)
	rlgl.SetUniform(r.loc_body[.Ao_Min], &ao_min, c.int(rl.ShaderUniformDataType.VEC3), 1)
	rlgl.SetUniform(r.loc_body[.Ao_Max], &ao_max, c.int(rl.ShaderUniformDataType.VEC3), 1)
	rlgl.SetUniform(r.loc_body[.Aa], &aa_on, c.int(rl.ShaderUniformDataType.INT), 1)
	rlgl.SetUniform(r.loc_body[.Pixel_Scale], &scale, c.int(rl.ShaderUniformDataType.FLOAT), 1)
	footprint := f32(march.hit_footprint)
	rlgl.SetUniform(r.loc_body[.March_Omega], &omega, c.int(rl.ShaderUniformDataType.FLOAT), 1)
	rlgl.SetUniform(
		r.loc_body[.Hit_Footprint],
		&footprint,
		c.int(rl.ShaderUniformDataType.FLOAT),
		1,
	)
	for e in vec3s {
		v := v3_to_f32(e.v)
		rlgl.SetUniform(r.loc_body[e.u], &v, c.int(rl.ShaderUniformDataType.VEC3), 1)
	}
	rlgl.SetUniform(
		r.loc_body[.Light_Strength],
		&strength,
		c.int(rl.ShaderUniformDataType.VEC4),
		1,
	)
	gl.BindVertexArray(r.proxy_vao)
	draw_body :: proc(r: ^Modern_Renderer, box: Aabb, p: int, ghost: bool) {
		lo, hi := v3_to_f32(box.min), v3_to_f32(box.max)
		player, ghost_on := c.int(p), c.int(ghost ? 1 : 0)
		rlgl.SetUniform(r.loc_body[.Player], &player, c.int(rl.ShaderUniformDataType.INT), 1)
		rlgl.SetUniform(r.loc_body[.Ghost], &ghost_on, c.int(rl.ShaderUniformDataType.INT), 1)
		rlgl.SetUniform(r.loc_body[.Box_Min], &lo, c.int(rl.ShaderUniformDataType.VEC3), 1)
		rlgl.SetUniform(r.loc_body[.Box_Max], &hi, c.int(rl.ShaderUniformDataType.VEC3), 1)
		gl.DrawArrays(gl.TRIANGLES, i32(p * PROXY_BOX_VERTICES), PROXY_BOX_VERTICES)
	}
	ghost_slot, has_ghost := ghost_player(ghost)
	for box, p in boxes {
		if !(has_ghost && p == ghost_slot) {
			draw_body(r, box, p, false)
		}
	}
	timing_end(r)

	// Pass 5: the ghost, last, over everything opaque. Same shader, program and uniforms as pass 4 but `ghost`; the
	// front-face culling, depth func and colour mask (no alpha write) carry over from pass 4.
	if has_ghost {
		timing_begin(r, .Ghost)
		gl.Disable(gl.SAMPLE_ALPHA_TO_COVERAGE)
		gl.Enable(gl.BLEND)
		gl.BlendEquation(gl.FUNC_ADD)
		gl.BlendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA)
		gl.DepthMask(false)
		draw_body(r, boxes[ghost_slot], ghost_slot, true)
		timing_end(r)
	}
	rlgl.DisableShader()
	return .None
}

// PROXY_BOX_VERTICES: a player's proxy box as a triangle list, 6 faces × 2 triangles × 3 vertices.
@(private)
PROXY_BOX_VERTICES :: 36

// PROXY_BOX_FACES lists each face's corners in CCW order seen from outside (GL's default front face), a corner
// index having bit `axis` set when it takes `box.max[axis]`. Front-face culling then rasterises the back faces only.
@(private, rodata)
PROXY_BOX_FACES := [6][4]int {
	{0, 4, 6, 2}, // −x
	{1, 3, 7, 5}, // +x
	{0, 1, 5, 4}, // −y
	{2, 6, 7, 3}, // +y
	{0, 2, 3, 1}, // −z
	{4, 5, 7, 6}, // +z
}

// proxy_box_vertices writes `box` as PROXY_BOX_VERTICES vertices to `out`: each face as the triangles (a, b, c) and
// (a, c, d) of its PROXY_BOX_FACES quad.
@(private)
proxy_box_vertices :: proc(box: Aabb, out: [][3]f32) {
	assert(len(out) == PROXY_BOX_VERTICES, "proxy_box_vertices: size")
	corner :: proc(box: Aabb, i: int) -> [3]f32 {
		v: [3]f32
		for axis in 0 ..< 3 {
			v[axis] = f32(i & (1 << uint(axis)) != 0 ? box.max[axis] : box.min[axis])
		}
		return v
	}
	n := 0
	for q in PROXY_BOX_FACES {
		for k in ([6]int{0, 1, 2, 0, 2, 3}) {
			out[n] = corner(box, q[k])
			n += 1
		}
	}
}

// ray_box_entry is the slab test of the ray `origin + t·dir` against `box`: the parameters where it enters and leaves,
// and whether it meets the box ahead of the origin (`t_exit ≥ max(t_enter, 0)`). A component of `dir` that is 0 is
// parallel to that slab: inside it the slab does not limit `t`, outside it the ray misses. modern_body.fs does the same.
@(private)
ray_box_entry :: proc(origin, dir: core.V3, box: Aabb) -> (t_enter, t_exit: f64, hit: bool) {
	t_enter, t_exit = -SDF_FAR, SDF_FAR
	for axis in 0 ..< 3 {
		if dir[axis] == 0 {
			if origin[axis] < box.min[axis] || origin[axis] > box.max[axis] {
				return 0, 0, false
			}
			continue
		}
		a := (box.min[axis] - origin[axis]) / dir[axis]
		b := (box.max[axis] - origin[axis]) / dir[axis]
		t_enter = max(t_enter, min(a, b))
		t_exit = min(t_exit, max(a, b))
	}
	return t_enter, t_exit, t_exit >= max(t_enter, 0)
}

// camera_eye is the camera's position in world space: the point `model_view` maps to the view origin,
// `offset + view_to_world·(0, 0, distance)`.
@(private)
camera_eye :: proc(cam: Camera) -> core.V3 {
	return cam.offset + rotate_dir(view_to_world(cam), {0, 0, cam.orientation.z})
}

// camera_forward is the unit view direction in world space (view-space −z).
@(private)
camera_forward :: proc(cam: Camera) -> core.V3 {
	return rotate_dir(view_to_world(cam), {0, 0, -1})
}

// march_start is where a ray along the unit `dir` starts marching: the box entry `t_enter`, or the near plane when that
// is farther (a camera inside the box), the near plane being `CAMERA_NEAR / (dir·forward)` along the ray. Needs
// `dir·forward > 0`, true for any ray through a rasterised fragment.
@(private)
march_start :: proc(t_enter: f64, dir, forward: core.V3) -> f64 {
	cos_angle := dir.x * forward.x + dir.y * forward.y + dir.z * forward.z
	return max(t_enter, core.CAMERA_NEAR / cos_angle)
}

// frag_depth is the window depth modern_body.fs writes for the world point `p`: `(ndc.z + 1) / 2` with `mvp` the
// scene's projection × model-view, as GL computes it for the rasterised mat under the default depth range [0, 1].
@(private)
frag_depth :: proc(mvp: M, p: core.V3) -> f64 {
	z := mvp[2] * p.x + mvp[6] * p.y + mvp[10] * p.z + mvp[14]
	w := mvp[3] * p.x + mvp[7] * p.y + mvp[11] * p.z + mvp[15]
	return (z / w + 1) / 2
}

// pixel_footprint_scale is the height of one pixel per metre of view depth: a viewport `height` pixels tall spans
// `2·tan(fov/2)` per metre (`fov` in degrees, as `perspective`). modern_body.fs (`pixelScale`) multiplies it by the
// distance `t` along the ray rather than the view depth, which off axis is `1/cos θ` larger (≈ 1.2 in the corners at
// fov 50): a slightly wider, conservative AA band toward the screen edges.
@(private)
pixel_footprint_scale :: proc(fov, height: f64) -> f64 {
	x := fov * core.PI / 360
	return 2 * (core.cr_sin(x) / core.cr_cos(x)) / height
}

// aa_coverage is the edge alpha of a ray that missed (ADR 0008 d8), `closest` being its smallest `d / footprint` along
// the march: 1 − closest, so it falls from 1 at the surface to 0 one pixel footprint away, continuous with the hits'
// alpha 1. `keep` = false (discard) for a ray farther than the footprint. modern_body.fs does the same.
@(private)
aa_coverage :: proc(closest: f64) -> (alpha: f64, keep: bool) {
	if closest >= 1 {
		return 0, false
	}
	return 1 - max(closest, 0), true
}

// ghost_alpha is pass 5's fragment alpha: `coverage` (aa_coverage on a near miss, 1 on a hit) times
// `min(GHOST_ALPHA + GHOST_FRESNEL_STRENGTH·facing^GHOST_FRESNEL_POWER, 1)`, `facing` = 1 − n·v clamped to [0, 1]
// (0 facing the camera, 1 edge-on). modern_body.fs does the same when `ghost` is 1.
@(private)
ghost_alpha :: proc(facing, coverage: f64) -> f64 {
	f := clamp(facing, 0, 1)
	return(
		coverage *
		min(GHOST_ALPHA + GHOST_FRESNEL_STRENGTH * math.pow(f, GHOST_FRESNEL_POWER), 1) \
	)
}

// proxy_aa_margin is how much a proxy box grows when `aa` is on, so it contains every near miss that gets coverage:
// one pixel footprint at the box's farthest corner from `eye`. The surface is at least 3·SMOOTH_K/4 inside the box
// (`smin_poly` pushes it out by at most SMOOTH_K/4), so while a footprint is below that a near miss lies within the
// original box and no ray that writes coverage is farther than that corner; the margin then covers its footprint.
@(private)
proxy_aa_margin :: proc(box: Aabb, eye: core.V3, pixel_scale: f64) -> f64 {
	far := 0.0
	for axis in 0 ..< 3 {
		d := max(abs(box.min[axis] - eye[axis]), abs(box.max[axis] - eye[axis]))
		far += d * d
	}
	return math.sqrt(far) * pixel_scale
}

// mat_seam_distance is modern_mat.fs's `seamDistance`: the distance from the ground point (x, z) to the nearest seam
// across x (a tile end of its row) and across z (a row border). Row `floor(z / TATAMI_TILE_W)` is shifted by half a
// tile when odd (GLSL `mod`, never negative, so row −1 is odd).
@(private)
mat_seam_distance :: proc(x, z: f64) -> [2]f64 {
	row := math.floor(z / TATAMI_TILE_W)
	odd := row - 2 * math.floor(row / 2)
	local := [2]f64{x + odd * TATAMI_TILE_L / 2, z}
	period := [2]f64{TATAMI_TILE_L, TATAMI_TILE_W}
	d: [2]f64
	for axis in 0 ..< 2 {
		d[axis] = abs(local[axis] - period[axis] * math.floor(local[axis] / period[axis] + 0.5))
	}
	return d
}

// mat_edge_fade is modern_mat.fs's edge falloff: how much of the mat shows at the ground point (x, z), from 1 inside
// `MAT_HALF_SIZE − MAT_EDGE_FALLOFF` to 0 at the border (GLSL smoothstep of the distance to the nearer border).
@(private)
mat_edge_fade :: proc(x, z: f64) -> f64 {
	edge := MAT_HALF_SIZE - max(abs(x), abs(z))
	u := clamp(edge / MAT_EDGE_FALLOFF, 0, 1)
	return u * u * (3 - 2 * u)
}
