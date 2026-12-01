package render

import "app:core"
import "core:c"
import "core:mem"
import "core:strconv"
import "core:strings"
import gl "vendor:OpenGL"
import rl "vendor:raylib"
import "vendor:raylib/rlgl"

// Modern render path (ADR 0008; phase 4 spec, `modern.odin`). This PR: pass 1 (gradient background) and the
// per-frame SDF data texture; the body raymarch (pass 4) lands with the rest of #235.

// Render_Style picks the render path: `.Reference` = the original's look (reference.odin), `.Modern` = this file.
Render_Style :: enum {
	Reference,
	Modern,
}

@(private)
MODERN_BG_VS :: #load("shaders/modern_bg.vs", string)
@(private)
MODERN_BG_FS :: #load("shaders/modern_bg.fs", string)

// Uniform names shared with the GLSL (test_modern_shader_names_match keeps them in sync).
@(private)
UNIFORM_BACKGROUND_TOP :: "backgroundTop"
@(private)
UNIFORM_BACKGROUND_BOTTOM :: "backgroundBottom"

// MAX_STEPS is the march's step limit: a ray that has not converged by then is a miss (no speckles). HIT_EPS (m) is
// the distance that counts as a hit. Starting values, tuned on screen with the body raymarch (#235).
@(private)
MAX_STEPS :: 96
@(private)
HIT_EPS :: 0.0005

// The data texture holds `sdf_pack`'s output: one row per primitive slot (both players), one RGBA32F texel per packed
// texel, so texel (x, y) is texel `y·SDF_TEXELS_PER_PRIM + x` of `sdf_pack`'s layout.
MODERN_DATA_WIDTH :: SDF_TEXELS_PER_PRIM
MODERN_DATA_HEIGHT :: core.PLAYER_COUNT * SDF_PRIMS_PER_PLAYER
#assert(MODERN_DATA_WIDTH * MODERN_DATA_HEIGHT * SDF_FLOATS_PER_TEXEL == SDF_PACK_FLOATS)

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
	{"MAX_STEPS", MAX_STEPS, true},
	{"SMOOTH_K", SMOOTH_K, false},
	{"SLAB_STEP_SCALE", SLAB_STEP_SCALE, false},
	{"SDF_FAR", SDF_FAR, false},
	{"HIT_EPS", HIT_EPS, false},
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

// modern_shader_source returns `src` with one `#define` per MODERN_GLSL_DEFINES entry inserted after its first line
// (the `#version` line, which must stay first). Allocated with `allocator`.
modern_shader_source :: proc(
	src: string,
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
	Shader_Interface, // a uniform of the GLSL is missing
	Gl_Procs, // raylib's context gave no address for a GL function this file calls directly
	Data_Texture, // the RGBA32F data texture could not be made or updated
	Out_Of_Memory,
}

// Modern_Renderer owns the shaders, the empty VAO of the fullscreen passes, the SDF data texture and the per-frame
// CPU scene and packed buffer (persistent: no allocation per frame). Needs a GL context (after `rl.InitWindow`).
Modern_Renderer :: struct {
	bg_shader:     rl.Shader,
	loc_bg_top:    c.int,
	loc_bg_bottom: c.int,
	empty_vao:     u32, // core profile needs a bound VAO even for a draw without attributes
	data_texture:  u32,
	scene:         Sdf_Scene,
	packed:        [SDF_PACK_FLOATS]f32,
}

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

// modern_load_shader compiles `vs`/`fs` with the define block. Returns a zero shader on failure.
@(private = "file")
modern_load_shader :: proc(
	vs, fs: string,
	allocator: mem.Allocator,
) -> (
	shader: rl.Shader,
	err: Modern_Error,
) {
	vs_src, vs_err := modern_shader_source(vs, allocator)
	if vs_err != nil {
		return {}, .Out_Of_Memory
	}
	defer delete(vs_src, allocator)
	fs_src, fs_err := modern_shader_source(fs, allocator)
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

// modern_init loads the GL procs this file calls, compiles the shaders (sources `#load`ed, define block built on
// `allocator` and freed after compiling) and makes the data texture. On error everything made so far is released.
modern_init :: proc(r: ^Modern_Renderer, allocator := context.allocator) -> Modern_Error {
	r^ = {}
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
		rawptr(gl.impl_DepthFunc),
		rawptr(gl.impl_Clear),
	}
	for p in procs {
		if p == nil {
			return .Gl_Procs
		}
	}

	err: Modern_Error
	r.bg_shader, err = modern_load_shader(MODERN_BG_VS, MODERN_BG_FS, allocator)
	if err != .None {
		return err
	}
	r.loc_bg_top = rl.GetShaderLocation(r.bg_shader, UNIFORM_BACKGROUND_TOP)
	r.loc_bg_bottom = rl.GetShaderLocation(r.bg_shader, UNIFORM_BACKGROUND_BOTTOM)
	if r.loc_bg_top < 0 || r.loc_bg_bottom < 0 {
		modern_destroy(r)
		return .Shader_Interface
	}

	gl.GenVertexArrays(1, &r.empty_vao)
	if r.empty_vao == 0 {
		modern_destroy(r)
		return .Out_Of_Memory
	}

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
	return .None
}

// modern_destroy releases the GL objects and the shaders. Safe on a partly initialised renderer.
modern_destroy :: proc(r: ^Modern_Renderer) {
	if r.data_texture != 0 {
		gl.DeleteTextures(1, &r.data_texture)
	}
	if r.empty_vao != 0 {
		gl.DeleteVertexArrays(1, &r.empty_vao)
	}
	if r.bg_shader.id != 0 {
		rl.UnloadShader(r.bg_shader)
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
	culling, depth_test, alpha_to_coverage: bool,
	depth_mask:                             bool,
	depth_func, texture, vao:               i32,
}

@(private = "file")
gl_save_state :: proc() -> (s: Gl_Saved_State) {
	s.culling = gl.IsEnabled(gl.CULL_FACE)
	s.depth_test = gl.IsEnabled(gl.DEPTH_TEST)
	s.alpha_to_coverage = gl.IsEnabled(gl.SAMPLE_ALPHA_TO_COVERAGE)
	gl.GetBooleanv(gl.DEPTH_WRITEMASK, &s.depth_mask)
	gl.GetIntegerv(gl.DEPTH_FUNC, &s.depth_func)
	gl.GetIntegerv(gl.TEXTURE_BINDING_2D, &s.texture)
	gl.GetIntegerv(gl.VERTEX_ARRAY_BINDING, &s.vao)
	return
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
	gl.DepthMask(s.depth_mask)
	gl.DepthFunc(u32(s.depth_func))
	gl.BindTexture(gl.TEXTURE_2D, u32(s.texture))
	gl.BindVertexArray(u32(s.vao))
}

// modern_draw_scene draws `pos` in the modern look with `theme`: pass 1, the gradient background (no depth), after
// rebuilding the SDF scene and uploading it to the data texture. `cam`/`aspect` place the bodies and `aa` turns on
// alpha-to-coverage edges (window with MSAA; off for offscreen images, ADR 0008 d8): both are for the body pass.
// Call between `BeginDrawing`/`EndDrawing` or `BeginTextureMode`/`EndTextureMode`; raylib's batch is flushed first
// and the GL state it changes (culling, depth test/func/mask, alpha-to-coverage, texture and VAO bindings) restored.
modern_draw_scene :: proc(
	r: ^Modern_Renderer,
	pos: core.Position,
	cam: Camera,
	aspect: f64,
	theme: Theme,
	aa: bool,
) -> Modern_Error {
	rlgl.DrawRenderBatchActive()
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
	return .None
}
