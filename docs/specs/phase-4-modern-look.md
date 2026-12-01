# Spec: Phase 4 — modern look

Epic: #6 · Milestone: "Fase 4: Estética moderna" · Date: 2026-12-01

## Goal
A second render path, the **modern path** of ADR 0006 decision 1, that becomes the viewer's default look while the
reference path stays as it is: still the golden-image renderer and one key away in the viewer.

1. **Bodies as smooth fused capsules**, raymarched as a signed distance field (SDF) in a fragment shader. They use
   the original's joint and limb radii from `core` and blend smoothly within a player, never between the two.
2. **Lighting**: a key, fill and rim rig attached to the camera; soft shadows from a shadow map of the key light;
   ambient occlusion computed analytically from the primitive list.
3. **Scene**: a procedural tatami that receives the shadows, a gradient background, and colour themes defined in
   code that a key cycles through.
4. **Ghost player**: a key cycles between no ghost, player 0 at ~40 % opacity and player 1 at ~40 %, so grips hidden
   behind a body show.
5. **Quality and tooling**: MSAA 4× for the raster parts, analytic antialiasing on the SDF edges, 60 fps measured by
   a render bench, shader hot reload in debug builds, `--image --style modern` and before/after screenshots.

This list refines the epic's acceptance criteria (#6). When this spec is merged, MAIN rewrites the body of #6 with
it and links the phase-4 issues.

## Scope, files and interfaces

### Package layout
The interfaces are illustrative, not a final API: each issue's plan fixes the names. The rules don't change: `core`
imports nothing of `render`/`ui`, `render` only reads `core` (`src/render/CLAUDE.md`), and `ui` logic is separate
from drawing (`src/ui/CLAUDE.md`). Phase 4 needs nothing new in `core`.

| File | Contents |
|---|---|
| `docs/adr/0008-modern-render-path.md` | New ADR covering: SDF raymarching for the body; primitives packed in a data texture; one proxy box draw per player writing `gl_FragDepth`; a shadow map rendered by marching the same SDF; analytic AO; a light rig attached to the camera; themes; fallback to the reference path; debug-only hot reload. ADR 0006 gets one line linking to it and is otherwise unchanged. |
| `src/render/sdf.odin` | CPU side of the SDF (no GL, unit-tested). `Sdf_Scene` holds, per player, a list of primitives: `Sphere` (joints, with the original's radius plus `OVERRIDE_RADIUS_DELTA` when a colour override applies); `Round_Cone` (limbs; split in two at `(a + b) / 2` when the limb has `mid_radius`, as in `build_body`); `Slab` (the five fat triangles of each player as triangles inflated by a small `SLAB_RADIUS`). Each primitive has a colour. `sdf_scene_build(pos: core.Position, theme: Theme, out: ^Sdf_Scene)` builds the scene. `sdf_pack(scene, out: ^[]f32)` writes the texel layout of the data texture. `sdf_player_bounds(scene, player) -> AABB` covers every primitive plus `SMOOTH_K`. `sdf_eval(scene, player, p: V3) -> f64` mirrors the GLSL in `f64` (`smin` polynomial with `SMOOTH_K`) so tests can check distances and signs. All of it uses persistent buffers that are cleared each frame, with no allocations per frame (the same pattern as `Body_Mesh`). |
| `src/render/theme.odin` | `Theme` struct: `name`, `background_top`/`_bottom`, `mat`/`mat_seam`, `players: [2]V3`, `key`/`fill`/`rim` light strengths, `ambient`. `THEMES` is an array of presets: **Night** (dark, the default), **Day** (light) and **Classic** (the original's red `(1,0,0)` / blue `(0.15,0.15,1)` on white, `docs/original.md` §7.2). Only named constants, no magic numbers (`src/render/CLAUDE.md`). |
| `src/render/modern.odin` + `shaders/modern_body.{vs,fs}`, `modern_mat.{vs,fs}`, `modern_bg.{vs,fs}`, `modern_shadow.fs` (embedded with `#load`) | `Modern_Renderer` with `modern_init(r) -> Modern_Error`, `modern_destroy` and `modern_draw_scene(r, pos, cam, aspect, theme, ghost: Ghost) -> Modern_Error`. Its passes: (1) the gradient background, a fullscreen triangle with no depth; (2) the shadow map, an orthographic view from the key light's direction with the bodies' SDF marched into a depth texture (`SHADOW_MAP_SIZE`); (3) the mat, a finite square of tatami tiles with seams and an edge falloff, procedural in the shader, receiving PCF shadows and contact AO; (4) the opaque player(s), each as one proxy box draw (`sdf_player_bounds`) whose fragments march their own player's SDF (`MAX_STEPS`, `HIT_EPS`), write `gl_FragDepth`, and shade with the rig, the shadow map and analytic AO over both players' primitives; (5) the ghost player, if any, drawn last with alpha blending, depth test on, depth write off, at `GHOST_ALPHA` ≈ 0.4 plus a fresnel edge term. Culling and depth state are set explicitly and restored afterwards, as `draw_scene` does. The camera is the original's matrices (`camera.odin`), as in phase 3. |
| `src/render/light_rig.odin` | `light_rig(cam: Camera) -> Light_Rig`: key, fill and rim directions in world space, built from fixed angles relative to the view (unit-tested). The shadow direction is the key direction with the camera's **yaw only** and a fixed elevation (`SHADOW_ELEVATION`), so the shadow stays on the mat whatever the pitch. |
| `src/render/hot_reload.odin` (`when ODIN_DEBUG`) | Polls the mtime of `src/render/shaders/*` at most every `HOT_RELOAD_INTERVAL` (0.5 s) and recompiles a shader when its file changes. A shader that fails to compile keeps the previous one and logs the GLSL error. Release builds compile none of this and embed the shaders with `#load`. |
| `src/render/image.odin` | `Image_Options` gets `style: Render_Style` (`.Reference` by default, `.Modern`). `IMAGE_OPTIONS_DEFAULT` doesn't change, so the golden images don't either. `.Modern` renders the modern path offscreen with the default theme and no ghost. |
| `src/ui/input.odin`, `src/ui/viewer.odin` | New actions and keys in `BINDINGS`/`ACTION_NAMES`: **V** `Toggle_Style` (modern ↔ reference), **T** `Cycle_Theme`, **G** `Cycle_Ghost` (none → player 0 → player 1). Their state (`style`, `theme`, `ghost`) lives in `Viewer` or a small `View_Options` next to it, and is unit-tested without a window. Mirror and swap stay view transforms of the position, so the modern path draws the same `Position` the reference path gets. `Cycle_Ghost` follows the colour: once swap is on, "player 0" means the body drawn in player 0's colour. |
| `src/main.odin`, `src/viewer_app.odin` | `--style modern\|reference` for the viewer (default `modern`) and for `--image` (default `reference`). The viewer initialises both renderers. If `modern_init` fails, it prints a warning, starts on the reference path and V does nothing (exit 0). `--image --style modern` failing is exit 7 (render). |
| `bench/render.odin` | Render bench: a hidden window, vsync off, offscreen at 1920×1080. It plays `t337` for 600 frames on each path and reports ms/frame p50/p95, with `glFinish` per frame so GPU time is included. `./build.sh bench` runs the load bench and the render bench; the render bench needs a display and fails with a clear message without one. It is not part of `ci`. |
| `build.sh` (`smoke`) | The existing smoke runs now use the modern default. One run with `--style reference` is added, plus `--image --style modern` to a temporary PNG (exit 0, file not empty). |
| Docs | `docs/architecture.md` (the two paths, the new files, the bench), `src/render/CLAUDE.md`, `src/ui/CLAUDE.md`, `CLAUDE.md` (keys V/T/G, `--style`), `docs/screenshots/` (before/after), `changelog.d/` fragments. |

### Deliverables (proposed issues, each PR < 400 lines)
1. **ADR 0008** (docs; this is a plan escalation).
2. **SDF scene on the CPU**: `sdf.odin`, `theme.odin`, `light_rig.odin` with unit tests. No GL.
3. **Modern renderer, bodies only**: `modern.odin`, background, body raymarch with the rig, analytic AA, and the
   fallback to the reference path; wired into the viewer as the default, with V to toggle. Screenshots.
4. **Mat, shadows and AO**: the procedural tatami, the shadow map pass with PCF, and analytic AO. Screenshots.
5. **Themes and ghost**: T and G, the blended ghost pass, and the `ui` state with tests. Screenshots.
6. **`--image --style modern` and render bench**: `image.odin`, `bench/render.odin`, the smoke additions, and the
   bench numbers in the PR.
7. **Shader hot reload (debug)**: `hot_reload.odin`.
8. **Docs and closing**: architecture, the nested CLAUDE.md files, before/after screenshots and GIF, and epic #6
   ticked.

Dependencies: 2 → 3 → {4, 5} → 6. 7 depends only on 3. 8 is last.

## Out of scope
- Any change to the reference path, `--image`'s default output or the golden images (`tests/golden/`). The modern
  path has **no** golden images.
- Themes loaded from a file and per-player opacity sliders. Theme editing is phase 5/6.
- Automatic ghosting by occlusion, quality levels, dynamic resolution scaling.
- Screen-space effects (SSAO, bloom, FXAA, DOF), textures or any new third-party asset.
- Editor colours and overlays (`docs/original.md` §7.2 editor rows): phase 6.
- GLSL ES / wasm: phase 7. The shaders stay GLSL 330 but avoid features ES 3.0 lacks (see the edge cases).
- Hot reload of code (DLL), and hot reload in release builds.
- HUD changes beyond what the new keys strictly need. Help or legend overlays are phase 5.
- The Backlog's tech-debt issues of phase 3.

## UX / behaviour
- **Start-up**: the viewer opens on the modern path with the Night theme and no ghost. `--style reference` starts on
  the faithful look.
- **V** switches path instantly, keeping the camera, playback, mirror and swap. **T** cycles Night → Day → Classic.
  **G** cycles none → player 0 ghost → player 1 ghost. The three keys work while playing and while paused.
- **Lights follow the view**: orbiting never leaves the visible side of a body in the dark. The shadow falls on the
  mat in a direction tied to the yaw, so turning the camera rotates it with the view and it never rises up the
  bodies when the pitch changes.
- **Body look**: the same silhouette as the original's, without facets. Joints blend into limbs with smooth
  "fillets". The two players never blend into each other: where they touch, there is a crisp contact line with AO
  darkening.
- **Ghost**: the ghost body is drawn translucent with brighter edges (fresnel), and the opaque body behind it shows
  through, with its grips readable.
- **`--image <e> out.png --style modern`**: the same framing as the reference image (`image_camera`, heading,
  `--mirror`/`--swap`), drawn in the modern look with the default theme.

## Edge cases
- **Modern shaders fail to compile/link**, or there is no float data texture: the viewer warns once and runs on the
  reference path (V disabled); `--image --style modern` exits 7.
- **Hot reload with a broken shader**: keep the last working program, print the GLSL log, retry on the next save.
  Never exit and never fall back to the reference path because of it.
- **Uniform limits**: the primitives go in an `RGBA32F` data texture read with `texelFetch` (no filtering), not in
  uniform arrays. That stays within ES 3.0's limits for phase 7.
- **Ray misses inside the proxy box**: `discard`. A march that hits `MAX_STEPS` without converging counts as a miss
  (no speckles). Any NaN in a primitive asserts on the CPU side in debug builds.
- **Camera inside a proxy box** (zoomed into a body): culling is off and back faces are drawn, so the march starts
  at the near plane instead of the box face.
- **Depth interplay**: `gl_FragDepth` uses the same projection as the mat and grid, so bodies sink into the mat
  correctly. The mat is at `y = 0`. `apply_limits` keeps each joint at `y ≥ radius` (`src/core/types.odin:170`),
  but bodies from the DB may still touch the mat.
- **Positions far from the origin**: the mat is finite (`MAT_HALF_SIZE`) with an edge falloff. The shadow map's
  orthographic frustum fits the union of both players' bounds each frame (with a minimum size), not the mat, so
  shadow resolution doesn't depend on where the players stand.
- **Mirror/swap**: they change only the position that is passed in. Swapped colours follow the bodies, and G names
  players by colour.
- **Colour overrides** (`docs/original.md` §7.2): honoured on the joint spheres. The colour is blended through the
  same `smin` weight, so an override fades into the limb instead of ending in a seam.
- **Zero-size window / HiDPI**: as in phase 3. The proxy and the projection use the render size, and the HUD uses
  screen coordinates.
- **Weak GPU / llvmpipe (CI smoke)**: the smoke only checks exit codes. If 600 frames of SDF under llvmpipe make the
  CI job too slow, the modern runs use fewer frames (the plan of deliverable 6 decides with timings), never a
  smaller test.
- **Performance budget**: the target is p95 ≤ 16.6 ms at 1920×1080 on Ander's machine with a real GPU. If the bench
  misses it, the plan of deliverable 6 proposes per-limb proxies or a lower shadow-map resolution, with numbers.

## Decisions and trade-offs
- **SDF raymarch over meshes**: real smooth fusion and no facets at any zoom, with no per-frame mesh rebuild. The cost
  is fill rate: about 45 primitives × the march steps per covered pixel. One proxy box per player bounds that, and
  the bench measures it. Dense capsule meshes were rejected because they show seams; marching cubes, because of the
  CPU cost per frame.
- **Shadow map + analytic AO** over all-SDF soft shadows or SSAO. The shadow map reuses the same SDF in one more pass
  and lands on both the mat and the bodies. Analytic sphere/capsule occlusion is stable and noise-free, and needs no
  G-buffer. SDF soft shadows would cost a second march per pixel.
- **Rig attached to the camera, shadow by yaw only**: the bodies stay readable from every angle, at the cost of the
  physical consistency of a studio. The shadow keeps a sense of ground.
- **Same radii as the original**: the silhouette stays recognisable and comparable with the reference path (V
  toggles between them). Stylised proportions were rejected.
- **Themes in code**: no file I/O or parser, works on wasm. A theme file waits for the editor phase.
- **Modern by default, reference one key away**: the user sees the new look first, and fidelity stays checkable at
  any moment. The golden images and `--image` defaults are untouched.
- **No golden images for the modern path**: its look will change while it is tuned. Unit tests on the CPU mirror,
  smoke runs and screenshots in each PR guard it, and no regenerated golden images are needed.
- **Fallback over a hard error** in the viewer: a GPU that can't run the modern path still shows the faithful one.
- **Escalations in this phase**: ADR 0008 (plan); the smoke changes in `build.sh` (and the CI workflow, if the smoke
  timings need it); the performance target, if the bench misses it.

## End-to-end verification
1. `./build.sh ci` is green locally and in CI, with zero leaks under the tracking allocator and ASan in tests.
2. `./build.sh test` covers `sdf_scene_build`/`sdf_eval` (signs and distances at hand-computed points: inside a joint
   sphere, on a limb axis, between the players > 0, `smin` continuity), `sdf_pack` (layout and count),
   `light_rig` (angles relative to the view, shadow independent of pitch), `THEMES` (Classic = the original's
   colours), and the new `ui` actions (V/T/G cycles, ghost following swap), all without a window.
3. `./build.sh test-golden` passes **unchanged**: no file under `tests/golden/` is touched.
4. `./build.sh smoke` exits 0 with the modern default (`--show t337`, `--show p96`, default DB), with
   `--style reference`, and with `--image p96 <tmp>.png --style modern`.
5. `./build.sh bench` on Ander's machine reports p50/p95 per path at 1920×1080. The numbers go in deliverable 6's PR
   and meet the 16.6 ms p95 target, or come with the escalation.
6. By hand with `./build/grapplemap-debug`: orbit and zoom (lights follow, shadow stays on the mat), V/T/G while
   playing `t337`, mirror + swap + ghost together, zoom into a body, resize, HiDPI; editing `modern_body.fs` while
   running reloads it, and a syntax error keeps the old shader.
7. Before/after screenshots (reference vs modern, three themes, ghost) in `docs/screenshots/` and in the PRs; epic #6
   with every box ticked and linked to its PR.
