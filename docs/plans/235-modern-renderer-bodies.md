# Plan: #235 feat(render): modern renderer, bodies, and --image --style modern
Spec: docs/specs/phase-4-modern-look.md (deliverable 3; "Scope" → `modern.odin` passes 1 and 4, `image.odin`,
`parse_args`/`image_cli.odin`; "Edge cases") · ADR 0008 (d1-d4, d7, d8, d11, d13) · `src/render/sdf.odin` (the
`sdf_pack` comment is the GLSL contract), `theme.odin`, `light_rig.odin`, `reference.odin` (`reference_init`,
`draw_scene`: GL state save/restore, `vendor:OpenGL` procs), `image.odin` (`render_image`) · review points of #6
(comment 7311664551: invalid `--style` → exit 6) and the leftover nits on #234 (integer decode of the tag)

Model: opus. Out of scope here (later issues): mat, shadow map, AO (#237); viewer wiring, V, window MSAA, fallback,
smoke (#236); themes cycling and ghost (#238); hot reload (#240). The viewer and `render_image` are **unchanged**.

Two PRs, same worker, sequential (≈ 700 lines with shaders and tests): **PR 1** = plumbing (renderer skeleton,
data texture, background pass, `render_image_modern`, `--style`); **PR 2** = the body raymarch. PR 2 is branched from
`main` after PR 1 merges.

## Pasos
### PR 1: renderer skeleton, background and `--style`
1. **`src/render/modern.odin`** (new):
   - `Modern_Renderer :: struct` with the body and background shaders, uniform locations, the `RGBA32F` data texture
     (`SDF_TEXELS_PER_PRIM × (PLAYER_COUNT·SDF_PRIMS_PER_PLAYER)` texels, or a width/height that the plan's tests fix),
     a persistent `Sdf_Scene` and a persistent `[SDF_PACK_FLOATS]f32` buffer (no per-frame allocation).
   - `Modern_Error :: enum {None, Shader_Compile, Shader_Interface, Gl_Procs, Data_Texture}`.
   - `modern_init(r) -> Modern_Error`: compiles shaders from `#load`ed sources, loads the GL procs it calls directly
     through `rlgl.GetProcAddress` (as `reference_init`), creates the float texture (check how raylib's
     `rlLoadTexture` handles `PixelFormat.UNCOMPRESSED_R32G32B32A32` and whether it sets `GL_NEAREST`; if it cannot,
     use `vendor:OpenGL` directly). Releases everything made so far on error. `modern_destroy`.
   - `modern_draw_scene(r, pos, cam, aspect, theme: Theme, aa: bool) -> Modern_Error`: in PR 1 only pass 1 (gradient
     background: fullscreen triangle from `gl_VertexID`, no VBO, depth off) and the per-frame `sdf_scene_build` +
     `sdf_pack` + texture update. Flushes raylib's batch first and saves/restores culling, depth test/func/mask and
     alpha-to-coverage, as `draw_scene` does.
   - **GLSL constants without literals**: a `#define` block generated in Odin from the named constants
     (`SDF_PRIMS_PER_PLAYER`, `SDF_TEXELS_PER_PRIM`, `SDF_TAG_KINDS`, `SMOOTH_K`, `SLAB_STEP_SCALE`, `MAX_STEPS`,
     `HIT_EPS`, `SDF_FAR`, …) and inserted after the `#version` line of each `#load`ed source before compiling (into
     a builder on the init allocator, freed after compile). `modern_shader_source(src, allocator) -> string` is unit-
     tested: `#version` stays the first line and every define is present.
2. **`src/render/shaders/modern_bg.{vs,fs}`** (new): GLSL 330 that avoids what ES 3.0 lacks; vertical gradient
   `background_bottom → background_top` from uniforms.
3. **`src/render/image.odin`**: `render_image_modern(m: ^Modern_Renderer, p, heading, w, h, theme, out) ->
   Image_Error` next to `render_image`: same 2× render texture, `image_camera`, readback and `downsample_2x`; raylib's
   default 24-bit depth (not `.Bits16`), no MSAA, `aa = false`. `render_image`, `Image_Options`,
   `IMAGE_OPTIONS_DEFAULT` and the golden runner are not touched.
4. **`src/main.odin` / `src/image_cli.odin`**: `--style modern|reference` parsed in `parse_args` (not
   `parse_image_arg`), stored as `state.style: Maybe(Render_Style)` or similar; any other value or a missing value →
   usage error (exit 6). `--image` default = reference; `--style modern` → `run_image` inits `Modern_Renderer` and
   calls `render_image_modern` with `THEMES[.Night]`; init or render failure → exit 7. `--style` with
   `--headless --load` is accepted and ignored. The viewer ignores it until #236 (say so in a comment pointing to
   #236, no TODO without issue). Usage line in `CLAUDE.md`.
5. Tests, `src/render/CLAUDE.md`, root `CLAUDE.md` (`--style`), `changelog.d/235-modern-renderer-bodies-1.md`.

### PR 2: bodies
6. **`src/render/shaders/modern_body.{vs,fs}`** (new):
   - One proxy box per player from `sdf_player_bounds` (36 vertices built on the CPU per frame into a persistent
     buffer; or a unit cube + per-player `min/max` uniforms: pick one, justify), drawn with **front-face culling** so
     only back faces raster.
   - The ray goes from the eye through the fragment; starts at `max(near-plane distance, box entry)` (camera inside
     the box works); marches the player's SDF read with `texelFetch` (tag decoded as integers:
     `int t = int(tag); kind = t % SDF_TAG_KINDS; group = t / SDF_TAG_KINDS`), the same formula as `sdf_eval`
     (`min(smin_poly(Torso, Attached), Other)`), step scaled by `SLAB_STEP_SCALE`; `MAX_STEPS` without convergence =
     miss; slots with `r0 < 0` are padding (distance only).
   - Hit: normal by central differences (or tetrahedron), colour of the nearest primitive, shading with the rig
     (`light_rig(cam)` → uniforms: key/fill/rim directions, theme strengths, ambient). No shadows/AO yet (#237).
   - `gl_FragDepth` from the hit point with the same projection matrix as the scene (`(ndc.z + 1)/2` under the
     default depth range; check with `gl_DepthRange` semantics).
   - AA: track the closest approach along the ray; `aa` on → alpha = coverage from `closest / pixel footprint` with
     `GL_SAMPLE_ALPHA_TO_COVERAGE` enabled (via `vendor:OpenGL`); miss farther than the footprint → `discard`.
     `aa` off (offscreen images) → any miss is discarded (ADR 0008 d8).
   - Proxy margin: the box must contain the AA footprint around the silhouette: grow it by a named
     `PROXY_AA_MARGIN` (or by a footprint at the near distance), documented.
7. **`modern_draw_scene`** adds pass 4 (opaque players, each player its own SDF, never blended); depth test on,
   write on; state restored.
8. CPU mirrors with tests: `ray_box_entry(origin, dir, box) -> (t_enter, t_exit, hit)` in `f64` (the GLSL does the
   same), the proxy box vertex winding (outward faces CCW, so front-face culling leaves back faces), and
   `sdf_eval` stays the reference for the distance.
9. Screenshots (PR 2): `--image p96 … --style modern` and `--style reference` side by side, plus `t337`'s first
   frame and a close-up, in the PR body (and `docs/screenshots/` only if `docs/screenshots` already holds PR
   captures; final before/after belong to #241). Tune `SMOOTH_K`/`SLAB_STEP_SCALE`/`MAX_STEPS`/`HIT_EPS` by eye if
   needed, with numbers in the PR. `src/render/CLAUDE.md`, `changelog.d/235-modern-renderer-bodies-2.md`.

## Ficheros a tocar
PR 1: `src/render/modern.odin`, `src/render/modern_test.odin`, `src/render/shaders/modern_bg.{vs,fs}`,
`src/render/image.odin`, `src/main.odin`, `src/main_test.odin` (or wherever `parse_args` tests live),
`src/image_cli.odin`, `src/render/CLAUDE.md`, `CLAUDE.md`, `changelog.d/235-…-1.md`, this plan.
PR 2: `src/render/modern.odin`, `src/render/modern_test.odin`, `src/render/shaders/modern_body.{vs,fs}`,
`src/render/CLAUDE.md`, `changelog.d/235-…-2.md`.
PR 3 (AA, split out of PR 2 by size): `src/render/modern.odin`, `src/render/modern_test.odin`,
`src/render/shaders/modern_body.fs`, `src/render/CLAUDE.md`, `changelog.d/235-…-3.md`. The proxy margin is computed
(`proxy_aa_margin`: one pixel footprint at the box's farthest corner from the eye), not a fixed `PROXY_AA_MARGIN`:
a constant would hold for one viewport size and distance only.
Not touched: `src/core/`, `reference.odin`, `render_image`, `tests/golden*`, `src/viewer_app.odin`, `src/ui/`,
`build.sh`, `.github/`, `reference/`.

## Tests a escribir primero
- PR 1:
  - `parse_args`: `--style modern`/`reference` accepted with `--image`; missing or unknown value → not ok (exit 6
    through `run_app`); default for `--image` is reference; `--style` with `--headless --load` accepted.
  - `modern_shader_source`: `#version` first, every define present, values equal to the Odin constants (parsed back
    from the text); the GLSL files themselves contain no numeric literal for those constants (grep-style test, as
    `test_shader_names_match`).
  - Uniform/attribute names used in Odin exist in the GLSL source (same pattern as `test_shader_names_match`).
- PR 2:
  - `ray_box_entry`: origin outside (enter/exit), inside (`t_enter < 0` → start at near), parallel to a face, miss.
  - Proxy box: 12 triangles, each outward-facing CCW seen from outside (normal · (centroid − box centre) > 0).
  - Window/GPU paths are not unit-tested; they are checked by `--image --style modern` (exit 0, non-empty PNG) run
    locally and the screenshots.

## Riesgos
- Float textures: RGBA32F + `texelFetch` is core GL 3.3/ES 3.0, but raylib's loader may set filtering or mipmaps:
  verify in `vendor/raylib` (CLAUDE.md: never assume) and use `vendor:OpenGL` if needed.
- `gl_FragDepth` must match the reference projection (`camera.odin`, near 0.01); a wrong depth only shows once the mat
  exists (#237), so add a check now: a hit's depth equals the depth of the same world point through the projection
  (CPU mirror test of the formula).
- Alpha-to-coverage without MSAA does nothing: offscreen must discard misses (ADR 0008 d8), never rely on alpha.
- Fill rate on llvmpipe: `--image` is a single frame, fine; the viewer is not wired yet.
- GLSL 330 features absent in ES 3.0 (e.g. implicit int↔float conversions, `texelFetch` on `sampler2D` is fine):
  keep explicit casts.
- PR size: if PR 2 passes 400 lines, the AA (alpha-to-coverage, footprint, margin) moves to a PR 3.

## Criterio de hecho
Per PR: `./build.sh ci` and CI green with the new tests (red first); zero leaks; `./build.sh test-golden` unchanged;
`--image p96 out.png --style modern` exits 0 with a non-empty PNG (PR 1: gradient only; PR 2: bodies) and PR 2's
screenshots in its body; `code-reviewer` (opus, `render`) without blockers; `src/render/CLAUDE.md`, `CLAUDE.md` and
changelog fragment updated.
