# Spec: Phase 4 — modern look

Epic: #6 · Milestone: "Fase 4: Estética moderna" · Date: 2026-12-01

## Goal
Phase 4 adds a second render path, the **modern path** of ADR 0006 decision 1. It becomes the viewer's default look.
The reference path stays as it is: it still renders the golden images and is one key away in the viewer.

1. **Bodies as smooth fused capsules**, raymarched as a signed distance field (SDF) in a fragment shader. They use
   the original's joint, limb and fat-triangle radii from `core`. Fillets appear only where the torso meets a limb,
   and the two players never blend into each other.
2. **Lighting**: a key, fill and rim rig attached to the camera, soft shadows from a shadow map of the key light,
   and ambient occlusion computed analytically from the primitive list.
3. **Scene**: a procedural tatami that receives the shadows, a gradient background, and colour themes defined in
   code that a key cycles through.
4. **Ghost player**: a key cycles between no ghost, player 0 at ~40 % opacity and player 1 at ~40 %, so grips hidden
   behind a body show.
5. **Quality and tooling**:
   - MSAA 4× with alpha-to-coverage antialiasing on the SDF edges.
   - 60 fps, measured by a render bench.
   - Shader hot reload in debug builds.
   - `--image --style modern`.
   - Before/after screenshots.

This list refines the epic's acceptance criteria (#6). Once this spec is merged, MAIN rewrites the body of #6 with
it and links the phase-4 issues.

## Scope, files and interfaces

### Package layout
The interfaces are illustrative, not a final API: each issue's plan fixes the names.

The rules don't change:
- `core` imports nothing from `render` or `ui`.
- `render` only reads `core` (`src/render/CLAUDE.md`).
- `ui` logic stays separate from drawing (`src/ui/CLAUDE.md`).

Phase 4 needs nothing new in `core`.

**`docs/adr/0008-modern-render-path.md`.** A new ADR that records the decisions below:
- SDF raymarching for the body, with the primitive model and the blending rule (`smin` only at the torso–limb
  junctions).
- The primitives packed in a data texture.
- One proxy box per player, drawn with back faces only and writing `gl_FragDepth`.
- The shadow map, rendered by marching the same SDF.
- Analytic AO.
- The light rig attached to the camera.
- Alpha-to-coverage antialiasing.
- Themes.
- Fallback to the reference path.
- Hot reload in debug builds only.

ADR 0006 gets one line linking to it and is otherwise unchanged.

**`src/render/sdf.odin`.** The CPU side of the SDF, with no GL and unit tests. `Sdf_Scene` holds about 27 primitives
per player (22 round cones and 5 slabs), each with a colour:
- `Round_Cone`: the visible limbs. A limb with `mid_radius` is split in two at `(a + b) / 2`, as in `build_body`.
- `Slab`: the five fat triangles (`FAT_TRIANGLES`): three for the torso and pelvis, and one per foot. Each is a
  triangle with **per-corner radii**, giving `d(p) = d_tri(p) − r(q)`, where `r(q)` is the barycentric interpolation
  of the corner radii at the closest point `q`. That gives the same thickness `2·r` at each corner as the original's
  slab (`docs/original.md` §7.1). `d` is not an exact distance (its Lipschitz constant is above 1), so the march
  scales its step by `SLAB_STEP_SCALE` (< 1).
- `Sphere`: none in phase 4. Every joint is the end of a visible limb or a corner of a slab (`Core`), and both already
  contain the joint's sphere. The type exists for the degenerate-cone fallback below.

Blending rule (`SMOOTH_K`), within each player:
- **Hard `min`**: between round cones, and between each foot slab and the foot's cones. They meet with no bulge,
  because the joint's sphere is part of both.
- **Polynomial `smin`**: only between the three torso and pelvis slabs and the limbs attached to them, i.e. where the
  torso meets the neck, arms and legs. Those junctions get a fillet.
- **Bulge**: `smin(a, a, k) = a − k/4`, so up to `SMOOTH_K/4` near the corners of the torso and pelvis slabs (Neck,
  shoulders, hips) and nowhere else. Wrists, fingers, ankles, heels and toes keep the original's radius exactly.

A round cone whose joints coincide, or with `|a − b| ≤ |r_a − r_b|`, falls back to the larger sphere. That input is
reachable, not an invariant, so it gets no assert.

Procs:
- `sdf_scene_build(pos: core.Position, theme: Theme, out: ^Sdf_Scene)` builds the scene.
- `sdf_pack(scene, out: ^[]f32)` writes the texel layout of the data texture.
- `sdf_player_bounds(scene, player) -> AABB` covers every primitive plus `SMOOTH_K`.
- `sdf_eval(scene, player, p: V3) -> f64` mirrors the GLSL in `f64`, so tests can check distances and signs.

The buffers are persistent and cleared each frame, with no allocations per frame (the `Body_Mesh` pattern).

**`src/render/theme.odin`.** A `Theme` struct with these fields:
- `name`
- `background_top`, `background_bottom`
- `mat`, `mat_seam`
- `players: [2]V3`
- `key`, `fill` and `rim` light strengths
- `ambient`

`THEMES` holds three presets:
- **Night**: dark, the default.
- **Day**: light.
- **Classic**: takes `core.PLAYER_COLORS` (it does not redefine them) on a white background.

All values are named constants, with no magic numbers (`src/render/CLAUDE.md`).

**`src/render/modern.odin` and its shaders.** The shaders are `shaders/modern_body.{vs,fs}`,
`shaders/modern_mat.{vs,fs}`, `shaders/modern_bg.{vs,fs}` and `shaders/modern_shadow.fs`, embedded with `#load`.
`Modern_Renderer` has these procs:
- `modern_init(r) -> Modern_Error`
- `modern_destroy`
- `modern_draw_scene(r, pos, cam, aspect, theme, ghost: Ghost) -> Modern_Error`

The passes, in order:
1. **Gradient background**: a fullscreen triangle, with no depth.
2. **Shadow map**: an orthographic view from the shadow direction (see `light_rig`). The SDF of the bodies is
   marched into a depth texture of `SHADOW_MAP_SIZE`. Both players cast shadows, including the ghost.
3. **Mat**: a finite square of tatami tiles with seams and an edge falloff, procedural in the shader. It receives
   PCF shadows and contact AO.
4. **Opaque players**: each player is one proxy box (`sdf_player_bounds`) drawn with front-face culling, so only back
   faces are rasterised. The ray starts at `max(near plane, box entry)`, which also covers a camera inside the box.
   Each fragment marches its own player's SDF (`MAX_STEPS`, `HIT_EPS`), writes `gl_FragDepth`, and shades with:
   - the rig;
   - the shadow map;
   - analytic AO over both players' primitives, where a slab occludes as its three corner spheres.

   Edges are antialiased with alpha-to-coverage under the window's MSAA 4×. The coverage comes from the closest
   approach along the ray, so a ray that misses but passes within a pixel's footprint still writes partial coverage,
   and only a ray farther away is discarded.
5. **Ghost player**: if there is one, it is drawn last with alpha blending, depth test on and depth write off, at
   `GHOST_ALPHA` ≈ 0.4 plus a fresnel edge term.

Culling, depth and alpha-to-coverage state are set explicitly and restored afterwards, as `draw_scene` does. The
camera is the original's matrices (`camera.odin`), as in phase 3.

**`src/render/light_rig.odin`.** `light_rig(cam: Camera) -> Light_Rig` gives directions in world space, unit-tested:
- **Fill and rim** use fixed angles relative to the full view.
- **Key**: its direction is also the shadow direction, built from the camera's **yaw only** and a fixed elevation
  (`SHADOW_ELEVATION`). The diffuse term `n·L` and the shadow map therefore always agree on the bodies, and the
  shadow stays on the mat whatever the pitch.

**`src/render/hot_reload.odin`** (`when ODIN_DEBUG`).
- It finds the shaders through `#directory`, not the working directory.
- It polls their mtime at most every `HOT_RELOAD_INTERVAL` (0.5 s) and recompiles a shader when its file changes.
- If the files don't exist (a debug binary run elsewhere), it silently keeps the embedded copy.
- If a shader fails to compile, it keeps the previous program and logs the GLSL error.
- Release builds compile none of this.

**`src/render/image.odin`.** A new `render_image_modern(m: ^Modern_Renderer, …)` sits next to `render_image`, using
the same 2× render and truncating 2×2 downsample.
- `render_image`, `Image_Options`, `IMAGE_OPTIONS_DEFAULT` and the golden runner's call
  (`tests/golden_runner/golden_test.odin`) are **unchanged**.
- The modern image uses raylib's 24-bit depth, not `.Bits16`: with near 0.01, a 16-bit step is about 1.4 cm at 3 m,
  which would make the contact lines jagged.
- Offscreen targets have no MSAA. The 2× supersampling is their antialiasing.

**`src/main.odin` (`parse_args`) and `src/image_cli.odin`.**
- `--style modern|reference` is parsed in `parse_args`, not in `parse_image_arg`, because both modes use it.
- The default is `modern` for the viewer and `reference` for `--image`, which calls `render_image_modern` on `modern`.
- `--style` with `--headless --load` (no window) is accepted and ignored.

**`src/viewer_app.odin`.** The viewer initialises both renderers.
- If `modern_init` fails, the viewer prints one warning and runs on the reference path, and the V binding is
  disabled. The HUD's key tooltip, generated from `BINDINGS`, then omits V. Exit code 0.
- A `modern_draw_scene` error at runtime is exit 7, as `draw_scene` already is (`src/viewer_app.odin:156-166`).
- If `--image --style modern` fails, the exit code is 7.

**`src/ui/input.odin`, `src/ui/viewer.odin`.** New actions and keys in `BINDINGS` and `ACTION_NAMES`:
- **V**: `Toggle_Style` (modern ↔ reference).
- **T**: `Cycle_Theme`.
- **G**: `Cycle_Ghost` (none → player 0 → player 1).

Their state (`style`, `theme`, `ghost`) lives in `Viewer` or in a small `View_Options` next to it, unit-tested without
a window. Mirror and swap stay view transforms of the position, so the modern path draws the same `Position` as the
reference path. `Cycle_Ghost` follows the colour: once swap is on, "player 0" means the body drawn in player 0's
colour.

**Render bench: package `bench_render`** (`bench/render/render.odin`). It is a separate package because package `bench`
already has its `main`.
- It opens a hidden 1920×1080 window with MSAA 4× (as the viewer has), vsync off.
- It plays `t337` for 600 frames on each path, with `glFinish` per frame so GPU time is included.
- It reports ms/frame p50/p95.
- It runs through a new `./build.sh bench-render`, which needs a display. `./build.sh bench` and the CI `bench` job
  (`.github/workflows/ci.yml`, `xvfb-run -a ./build.sh bench`) don't change, so CI never runs the render bench.

**`build.sh`.**
- `bench-render` (above).
- The existing smoke runs now use the modern default, plus one run with `--style reference` and one with
  `--image p96 <tmp>.png --style modern` (exit 0, file not empty).

**Docs.**
- `docs/architecture.md`: the two paths, the new files, the render bench.
- `src/render/CLAUDE.md`, `src/ui/CLAUDE.md`.
- `CLAUDE.md`: keys V/T/G, `--style`, `bench-render`.
- `docs/screenshots/`: before/after.
- `changelog.d/` fragments.

### Deliverables (proposed issues, each PR < 400 lines)
| # | Issue | Area | Model | Depends on |
|---|---|---|---|---|
| 1 | ADR 0008 (docs; plan escalation) | render | opus | – |
| 2 | SDF scene on the CPU: `sdf.odin`, `theme.odin`, `light_rig.odin` + unit tests | render | opus | 1 |
| 3 | Modern renderer, bodies only: `modern.odin`, background, body raymarch with the rig, alpha-to-coverage, `render_image_modern` + `--image --style modern`. Screenshots via `--image` | render | opus | 2 |
| 4 | Viewer wiring: `--style` for the viewer, V, fallback, HUD without V, smoke additions | ui, infra | sonnet | 3 |
| 5 | Mat, shadows and AO: tatami, shadow map pass with PCF, analytic AO. Screenshots | render | opus | 4 |
| 6 | Themes and ghost: T and G, `ui` state with tests, blended ghost pass. Screenshots | render, ui | opus | 5 |
| 7 | Render bench: `bench/render`, `./build.sh bench-render`, numbers in the PR | infra | sonnet | 6 |
| 8 | Shader hot reload (debug): `hot_reload.odin` | render | sonnet | 6 |
| 9 | Docs and closing: architecture, the nested CLAUDE.md files, before/after screenshots and GIF, epic #6 ticked | infra | sonnet | 7, 8 |

The chain is linear up to 6, because 3, 5, 6 and 8 all touch `modern.odin` and the body shader, and the `/orchestrate`
batches can't share files. 7 and 8 can go in one batch.

## Out of scope
- Any change to the reference path, `render_image`, `--image`'s default output or the golden images
  (`tests/golden/`). The modern path has **no** golden images.
- Joint colour overrides in the modern path: nothing in phase 4 produces them. They come with the editor (phase 6),
  which adds an `overrides` input to `sdf_scene_build`.
- Themes loaded from a file and per-player opacity sliders. Theme editing is phase 5/6.
- Automatic ghosting by occlusion, quality levels, dynamic resolution scaling.
- Screen-space effects (SSAO, bloom, FXAA, DOF), textures or any new third-party asset.
- Editor colours and overlays (the editor rows of `docs/original.md` §7.2): phase 6.
- GLSL ES / wasm: phase 7. The shaders stay GLSL 330 but avoid features ES 3.0 lacks.
- Hot reload of code (DLL), and hot reload in release builds.
- HUD changes beyond what the new keys strictly need. Help or legend overlays are phase 5.
- The Backlog's tech-debt issues of phase 3.

## UX / behaviour
- **Start-up**: the viewer opens on the modern path with the Night theme and no ghost. `--style reference` starts on
  the faithful look.
- **V** switches path instantly, keeping the camera, playback, mirror and swap.
- **T** cycles Night → Day → Classic.
- **G** cycles none → player 0 ghost → player 1 ghost.
- V, T and G work while playing and while paused.
- **Lights follow the view**: orbiting never leaves the visible side of a body in the dark. The key light and the
  shadow turn with the yaw, so the shadow stays on the mat and never rises up the bodies when the pitch changes.
- **Body look**: the same silhouette and thickness as the original's, without facets. The torso blends into the neck,
  arms and legs with smooth fillets.
- **Contact between players**: they never blend into each other. Where they touch, there is a crisp contact line
  with AO darkening.
- **Ghost**: the ghost body is drawn translucent with brighter edges (fresnel), and the opaque body behind it shows
  through, with its grips readable. The ghost still casts its shadow and its AO, because it is still there.
- **`--image <e> out.png --style modern`**: the same framing as the reference image (`image_camera`, heading,
  `--mirror`/`--swap`), drawn in the modern look with the default theme.

## Edge cases
- **Modern shaders fail to compile or link**, or there is no float data texture: the viewer warns once and runs on
  the reference path (V disabled and absent from the tooltip). `--image --style modern` exits 7.
- **Hot reload with a broken shader**: keep the last working program, print the GLSL log, and retry on the next save.
  It never exits and never falls back to the reference path because of it.
- **Uniform limits**: the primitives (about 54 for both players) go in an `RGBA32F` data texture read with
  `texelFetch` (no filtering), not in uniform arrays. That stays within ES 3.0's limits for phase 7.
- **Ray misses inside the proxy box**: a fragment farther than the AA footprint is discarded. A march that hits
  `MAX_STEPS` without converging counts as a miss, so there are no speckles.
- **Degenerate round cone** (coincident joints): it falls back to the larger sphere, with no assert.
- **Camera inside a proxy box** (zoomed into a body): only back faces are drawn, and the ray starts at the near plane.
- **Depth interplay**: `gl_FragDepth` uses the same projection as the mat and grid, so bodies sink into the mat
  correctly. The mat is at `y = 0`. Our data has no ground limit: `apply_limits` (`y ≥ radius`) is the original's
  (`src/positions.cpp:318-320`), runs only in its editor and is not in our `core`, so a DB body may touch or cross
  the mat.
- **Positions far from the origin**: the mat is finite (`MAT_HALF_SIZE`) with an edge falloff. The shadow map's
  orthographic frustum fits the union of both players' bounds each frame, with a minimum size, not the mat, so
  shadow resolution doesn't depend on where the players stand.
- **Mirror/swap**: they change only the position passed in. Swapped colours follow the bodies, and G names players by
  colour.
- **Alpha-to-coverage order**: it is order-independent among the opaque bodies, so there is no mat-coloured halo
  where one player's edge overlaps the other.
- **Zero-size window / HiDPI**: as in phase 3. The proxy and the projection use the render size, and the HUD uses
  screen coordinates.
- **Weak GPU / llvmpipe (CI smoke)**: the smoke only checks exit codes. If 600 frames of SDF under llvmpipe make the
  CI job too slow, the modern runs use fewer frames (deliverable 4 decides with timings), never a smaller test.
- **Performance budget**: the target is p95 ≤ 16.6 ms at 1920×1080 with MSAA 4× on Ander's machine with a real GPU.
  If the bench misses it, deliverable 7's PR proposes, with numbers, per-limb-group proxies or a lower shadow-map
  resolution.

## Decisions and trade-offs
- **SDF raymarch over meshes.**
  - Gains: real smooth fusion, no facets at any zoom, no per-frame mesh rebuild.
  - Cost: fill rate, about 27 primitives × the march steps per covered pixel, plus about 54 for AO. Back-face-only
    proxy boxes bound it, and the bench measures it.
  - Rejected: dense capsule meshes show seams; marching cubes cost too much CPU per frame.
- **`smin` only at the torso–limb junctions.**
  - A smooth union inflates a surface by `k/4` wherever two equal distances meet.
  - Limb chains and the foot slabs are therefore joined with a hard `min`, which is exact because they share the
    joint sphere.
  - The fillet stays where it reads as anatomy, and the extremities keep the original's radii.
- **Slabs with per-corner radii**, as thick as the original's torso and pelvis. The non-exact distance costs a step
  scale, so the march takes more steps.
- **Shadow map + analytic AO** over all-SDF soft shadows or SSAO.
  - The shadow map reuses the same SDF in one more pass, and lands on both the mat and the bodies.
  - Analytic sphere/capsule occlusion is stable and noise-free, and needs no G-buffer.
  - SDF soft shadows would cost a second march per pixel.
- **Rig attached to the camera**: fill and rim use the full view; the key and shadow use yaw and a fixed elevation.
  The bodies stay readable from every angle and the shadow keeps a sense of ground. The cost is a studio's physical
  consistency.
- **Alpha-to-coverage AA**: it needs no sorting and uses the MSAA the window already has, and it exists in GL 3.3 and
  ES 3.0. Offscreen images rely on their 2× supersampling instead.
- **Themes in code**: no file I/O or parser, and it works on wasm. A theme file waits for the editor phase.
- **Modern by default, reference one key away**: the user sees the new look first, and fidelity stays checkable at
  any moment. The golden images, `render_image` and `--image`'s default are untouched.
- **No golden images for the modern path**: its look will change while it is tuned. Unit tests on the CPU mirror,
  smoke runs and screenshots in each PR guard it.
- **A separate render bench** (`bench-render`): it keeps the GPU-dependent numbers out of the CI `bench` job, whose
  llvmpipe numbers would mean nothing.
- **Fallback over a hard error at init**: a GPU that can't run the modern path still shows the faithful one. Errors
  during drawing keep phase 3's exit 7.
- **Escalations in this phase**:
  - ADR 0008 (plan).
  - A CI workflow edit, only if the smoke timings need one.
  - The performance target, if the bench misses it.

## End-to-end verification
1. `./build.sh ci` is green locally and in CI, with zero leaks under the tracking allocator and ASan in tests.
2. `./build.sh test` covers these, all without a window:
   - `sdf_scene_build` / `sdf_eval`, checked at hand-computed points:
     - inside a joint, on a limb axis;
     - between the players, `> 0`;
     - a point at distance `r` from a wrist, pointing away from the limb, gives `≈ 0` (no bulge);
     - an interior point of a torso slab's face offset by `fwd·r(q)`, where no limb attaches, gives `≈ 0` (the
       original's thickness);
     - `corner + fwd·r_corner` of a foot slab gives `≈ 0` (hard `min`, no bulge);
     - at a torso or pelvis corner (Neck, shoulder, hip), the value is in `[−SMOOTH_K/4, 0]`;
     - a degenerate cone gives the larger sphere's distance.
   - `sdf_pack`: layout and count.
   - `light_rig`: fill and rim angles relative to the view; key and shadow independent of pitch and equal to each
     other.
   - `THEMES`: Classic uses `core.PLAYER_COLORS`.
   - The new `ui` actions: the V/T/G cycles, the ghost following swap, V disabled on fallback.
3. `./build.sh test-golden` passes **unchanged**: no file under `tests/golden/` or the golden runner is touched.
4. `./build.sh smoke` exits 0:
   - with the modern default (`--show t337`, `--show p96`, default DB);
   - with `--style reference`;
   - with `--image p96 <tmp>.png --style modern`.
5. `./build.sh bench-render` on Ander's machine reports p50/p95 per path at 1920×1080 with MSAA 4×. The numbers go in
   deliverable 7's PR and meet the 16.6 ms p95 target, or come with the escalation. The CI `bench` job is unchanged.
6. By hand with `./build/grapplemap-debug`:
   - orbit and zoom: the lights follow and the shadow stays on the mat;
   - V/T/G while playing `t337`;
   - mirror + swap + ghost together;
   - zoom into a body;
   - resize, HiDPI;
   - editing `modern_body.fs` while running reloads it, and a syntax error keeps the old shader.
7. Before/after screenshots (reference vs modern, the three themes, ghost) in `docs/screenshots/` and in the PRs.
   Epic #6 has every box ticked and linked to its PR.
