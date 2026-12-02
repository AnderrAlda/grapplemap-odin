# Plan: #237 feat(render): procedural tatami, shadow map and analytic AO
Spec: docs/specs/phase-4-modern-look.md (deliverable 5; "Scope" → `modern.odin` passes 2-4, `shaders/modern_mat.{vs,fs}`,
`shaders/modern_shadow.fs`; "UX": lights follow the view, contact AO; "Edge cases": depth interplay, positions far from
the origin) · ADR 0008 d4-d7 · `src/render/modern.odin` (`modern_draw_scene`, `Gl_Saved_State`, GLSL `#define`
injection and the no-literals test), `shaders/modern_body.fs`, `light_rig.odin` (`light_rig_shadow_dir`),
`theme.odin` (`mat`, `mat_seam`), `sdf.odin` (`sdf_player_bounds`, `sdf_pack` layout), `image.odin`
(`render_image_modern`: draws inside `BeginTextureMode`)

Model: opus. Out of scope: ghost pass, T/G (#238); bench (#239); hot reload (#240). The reference path, `render_image`
and the golden set are untouched.

Three PRs, same worker, sequential, each branched from `main` after the previous merges (the spec deliverable is well
over 400 lines with shaders and tests): **PR 1** = mat; **PR 2** = shadow map + PCF; **PR 3** = analytic AO.

## Pasos
### PR 1: procedural tatami (pass 3)
1. **`shaders/modern_mat.{vs,fs}`** (new): one quad at `y = 0` of half-size `MAT_HALF_SIZE`, centred on the origin
   (spec: finite mat, not following the players), drawn after the background and before the bodies, depth test and
   write on, same `mvp` as the bodies (so `gl_FragDepth` of the bodies and the mat's depth agree; bodies crossing
   `y = 0` sink into it). Fragment: tiles of `TATAMI_TILE_W × TATAMI_TILE_L` (alternating orientation per row, or a
   simple grid: pick one, justify in the PR), seams of `TATAMI_SEAM_WIDTH` in `theme.mat_seam`, antialiased with
   `fwidth` (no hard step aliasing; `fwidth` is core in GLSL 330 and ES 3.0), lit by the key and ambient with the
   up normal, and an edge falloff over `MAT_EDGE_FALLOFF` that blends to the background gradient's colour at that
   screen row (or to `background_bottom`; pick one, justify) so the mat's border never shows a hard edge.
   All constants as generated `#define`s (no-literals test extended to the new files).
2. **`modern.odin`**: mat shader load/locations/destroy in `modern_init`/`modern_destroy` (released on error),
   `Modern_Error` unchanged; pass 3 in `modern_draw_scene`; uniform names tested against the GLSL (as
   `test_modern_shader_names_match`).
3. Tests, `src/render/CLAUDE.md`, `changelog.d/237-mat-shadows-ao-1.md`, screenshots (`--image p96 … --style modern`
   and the viewer via `--screenshot`) in `docs/screenshots/237-*.png`, labelled Xvfb/llvmpipe.

### PR 2: shadow map (pass 2) and PCF
4. **CPU side, unit-tested** (`modern.odin` or a new `shadow.odin`):
   - `shadow_frustum(bounds: [PLAYER_COUNT]Aabb, dir: core.V3) -> (view_proj: M, ...)`: an orthographic light view
     looking along `-dir` (`light_rig_shadow_dir`), fitted to the union of both players' boxes (the 8 corners each,
     projected onto the light basis), with a minimum extent `SHADOW_MIN_EXTENT` and the depth range covering the
     boxes plus the mat plane under them (the mat is the receiver: its points under the players must fall inside
     the depth range, or be clamped to "lit").
   - A stable up vector for the light basis when `dir` is near vertical (the elevation is fixed at 55°, but assert
     nothing: choose the basis so any `dir` works).
5. **`shaders/modern_shadow.fs`** (+ the vertex shader it needs; reuse `modern_body.vs` if it fits): renders into
   a depth texture of `SHADOW_MAP_SIZE²` attached to an FBO (`vendor:OpenGL`; check how raylib's
   `rlLoadFramebuffer`/`rlLoadTextureDepth` behave in the pinned `vendor/raylib` before choosing). Each player's
   proxy box is rasterised in light space and each fragment marches that player's SDF along the light direction
   (orthographic: parallel rays), writing the hit's light-space depth via `gl_FragDepth`, misses discarded. No AA,
   no colour. Reuse the body shader's SDF code: if the GLSL has to be shared, do it by concatenating a common
   `#load`ed chunk in `modern_shader_source` (one source of truth for `sceneDist`), not by copying it.
6. **FBO state**: `modern_draw_scene` is called both on the window and inside `BeginTextureMode` (`render_image_modern`):
   save the bound draw framebuffer and viewport before pass 2 and restore them after (add them to `Gl_Saved_State`).
   Test-by-hand: `--image … --style modern` still writes the same framing.
7. **PCF**: the mat and the bodies sample the shadow map with `PCF_TAPS` (e.g. a 3×3 or Poisson set, named) with a
   depth bias `SHADOW_BIAS` (+ slope term if acne shows; named); `sampler2DShadow` with `GL_COMPARE_REF_TO_TEXTURE`
   is available in 330 and ES 3.0, prefer it. Outside the shadow frustum = lit. Shadow multiplies the key term only
   (fill, rim and ambient untouched).
8. Init failure of the FBO / depth texture → a new `Modern_Error.Shadow_Map` (fallback path of #236 applies).
   Tests: `shadow_frustum` (every box corner inside the NDC cube; extent ≥ minimum; a far-from-origin pose gets the
   same texel size as at the origin; yaw rotates the frustum with the key), names test, `src/render/CLAUDE.md`,
   `changelog.d/237-…-2.md`, screenshots (orbit: two yaws and two pitches; the shadow stays on the mat).

### PR 3: analytic AO
9. **AO in `modern_body.fs` and `modern_mat.fs`**: occlusion of a point `p` with normal `n` by both players'
   primitives read from the data texture: sphere occlusion (Quilez's analytic sphere AO, cite it), a round cone as
   its closest sphere along the axis (or a capsule formula, cite it), a slab as its three corner spheres (spec).
   The body's own nearby primitives must not self-occlude its surface: skip the primitive that produced the hit or
   bound by `AO_MAX_DIST`; decide with screenshots. `AO_STRENGTH` named; AO multiplies ambient and fill (not key).
10. **CPU mirror**: `ao_sphere(p, n, centre, r) -> f64` (and the cone/slab reductions) in `f64`, unit-tested: point
    far away → 0; point on the sphere's surface facing it → the formula's analytic value; behind the normal → 0;
    result in `[0, 1]`. The GLSL uses the same formula (comment naming the proc).
11. Tests, `src/render/CLAUDE.md`, `changelog.d/237-…-3.md`, screenshots (contact between players darkens; feet on
    the mat).

## Ficheros a tocar
PR 1: `src/render/shaders/modern_mat.{vs,fs}`, `src/render/modern.odin`, `src/render/modern_test.odin`,
`src/render/CLAUDE.md`, `changelog.d/237-…-1.md`, `docs/screenshots/237-*`, this plan.
PR 2: `src/render/shaders/modern_shadow.fs` (+ vs if needed), `modern_body.fs`, `modern_mat.fs`, `modern.odin` (or
new `shadow.odin` + test), `modern_test.odin`, `src/render/CLAUDE.md`, `changelog.d/237-…-2.md`, screenshots.
PR 3: `modern_body.fs`, `modern_mat.fs`, `modern.odin` or new `ao.odin` + test, `src/render/CLAUDE.md`,
`changelog.d/237-…-3.md`, screenshots.
Not touched: `src/core/`, `sdf.odin`'s formulas, `reference.odin`, `render_image`, `tests/golden*`, `src/ui/`,
`viewer_app.odin`, `build.sh`, `.github/`, `reference/`.

## Tests a escribir primero
Listed per PR above; all `f64` CPU mirrors with tracking allocator (zero leaks), constants never as literals in tests
or GLSL. GPU paths are checked by `--image p96 … --style modern` (exit 0, non-empty PNG) and screenshots.

## Riesgos
- **CI smoke time** (76 s after #236): shadow pass + AO add per-frame cost under llvmpipe. Each PR states the CI
  "Smoke test" step time; if it grows much, escalate (do not drop runs; frame counts were already cut in #236).
- **FBO inside `BeginTextureMode`**: forgetting to restore the framebuffer breaks `--image --style modern` silently
  (black or wrong image); the hand check in step 6 covers it.
- **Shadow acne / peter-panning**: tune `SHADOW_BIAS` by eye, numbers in the PR.
- **Mat depth vs bodies**: a mismatch shows as bodies floating over or cut by the mat; check a pose with a foot on
  the ground in the screenshots.
- **AO self-occlusion** darkening whole limbs: step 9's skip/bound rule; compare screenshots with and without.
- Fill rate on a real GPU is #239's; keep `SHADOW_MAP_SIZE` a single named constant so the bench can change it.

## Criterio de hecho
Per PR: `./build.sh ci` and CI green with the new tests (red first); zero leaks; `test-golden` unchanged;
`--image p96 out.png --style modern` exits 0 with a non-empty PNG; screenshots in `docs/screenshots/237-*.png`
linked in the PR (labelled Xvfb/llvmpipe); CI smoke step time stated; `code-reviewer` (opus, `render`) without
blockers; `src/render/CLAUDE.md` and changelog fragment updated.
