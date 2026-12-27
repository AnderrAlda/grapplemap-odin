# Architecture

What exists or is decided today. Pieces that arrive later are marked with their phase. Decisions live in ADRs
(`docs/adr/`); the behaviour of the original we reimplement is in [`docs/original.md`](original.md).

## Packages and dependency direction

| Package | Role | Phase |
|---|---|---|
| `src` (`main`) | entry point: `App_State`, args, tracking allocator (`src/main.odin`); window and viewer loop (`src/viewer_app.odin`) | viewer (phase 3, modern look phase 4) |
| `src/core` | data model, `GrappleMap.txt` parser, graph, transforms, interpolation, playback. No raylib, no file system: parsers take `[]byte`/`string` (`src/core/CLAUDE.md`) | 2 |
| `src/render` | draws `core` structures read-only, never mutates them: the reference path and the modern SDF path ([Render paths](#render-paths); `src/render/CLAUDE.md`) | 3, 4 |
| `src/ui` | viewer logic (`Viewer`: transitions, playback, arrive/back, mirror/swap), key bindings and camera controls as data, hand-drawn HUD (widgets, bar, caption) and the side panel (Search tab: field, tag chips, refinements, results with preview and goto; Position tab: description, tags, transition lists; History tab: visited nodes, back/forward), walks and the history and the bundled font; logic separated from drawing (`src/ui/CLAUDE.md`) | 3+ |
| `src/editor` | editing of our own graph (own JSON format, [ADR 0005](adr/0005-json-format.md)), commands with undo/redo (`src/editor/CLAUDE.md`) | 6 |

```
main ──► ui ──► render ──► core
  │       └───────────────► core
  └──► editor ────────────► core
```

- `core` imports none of `render`, `ui`, `editor` (rule in `CLAUDE.md` and `src/core/CLAUDE.md`).
- `render` only reads `core`. Whether `ui` and `editor` may import each other is decided when phase 3/6 needs it.
- Imports go through the collection `app` (`-collection:app=src`, `build.sh:6`): `import "app:core"`.

## Data flow

```
GrappleMap.txt (bytes) ──► parser ──► graph (arena) ──► transforms / interpolation ──► render
                          core       core              core                         render (f32)
```

1. **Bytes**: `main` reads the file and hands `core` a `[]byte`. The format is `docs/original.md` §1.
2. **Parser** (phase 2): base62 positions decoded to `f64` exactly as the original (`docs/original.md` §1.3);
   errors are values (`or_return`), never `panic` on malformed input.
3. **Graph** (phase 2): named positions and transitions, node matching by reorientation, anonymous nodes
   (`docs/original.md` §2). Stored in an arena with indices instead of pointers.
4. **Transforms and interpolation** (phase 2): `mirror`, `swap_players`, reorientations, canonical orientation,
   `between`, playback frames (`docs/original.md` §5, §6). Computed in `f64` ([ADR 0003](adr/0003-numeric-precision.md)).
5. **Render** (phase 3; modern path phase 4): converts the positions of the current frame to `f32` when uploading them to raylib.
   The original's axes are used as-is, with no swap or flip ([ADR 0004](adr/0004-axes-and-units.md)); how the
   body is drawn is [ADR 0006](adr/0006-body-rendering.md).
6. **Viewer** (phase 3): `main` (`src/viewer_app.odin`) owns the window and the frame loop; per frame it feeds the
   keyboard (`gather_frame_input`) to `ui.route` (phase 5 focus routing, ADR 0009 d3), whose actions go to `ui.viewer_apply` or, for `ui.SHELL_ACTIONS`, to the shell's `shell_apply`; the mouse and the routed camera keys go to `ui.camera_apply` (a drag, an arrow or `R` first cancels any running preset ease, `ui.camera_ease_cancel`; a preset key pressed that frame then starts its `ui.Camera_Ease`, which `ui.camera_ease_step` advances after `camera_apply`; while the help overlay is open the mouse does not reach the scene, the panel or the HUD), then the panel's mouse (`ui.panel_update`, with the Search tab's keys in a `ui.Search_Context`; after it `ui.panel_field_focus` settles the field's focus, `ui.viewer_set_preview` gets the tab's preview target every frame it is shown (nil otherwise) and a result's goto goes to `ui.viewer_goto`; the scene is drawn in the panel's `scene` rect through the GL viewport, laid out in screen units and set in render pixels) and the HUD's mouse
   (`ui.hud_update`, same `viewer_apply`/`viewer_scrub*` path), then `ui.viewer_update(dt)` returns the position to show, `render.camera_follow` smooths the camera and
   `render.modern_draw_scene` (default; V toggles) or `render.draw_scene` (reference, and the fallback if the modern path fails to init) draws it, and `ui.hud_draw`, `ui.panel_draw` and, while `Focus.help_open`, `ui.help_draw` draw the HUD, the panel and the help overlay on top. `ui` holds the logic (no drawing); `render` never knows the viewer.
   Debug builds only: `--actions M,S,Tab` replays `ui.ACTION_NAMES` on the first frame through `ui.route` (`Frame_Input.scripted`), the keys' path, and
   `--screenshot <file>` saves the last frame (`rl.LoadImageFromScreen`); both produce `docs/screenshots/` and are rejected in release builds.
   `--ui-timing` (debug only, `src/ui_timing.odin`) sums per frame the CPU time of `ui.panel_update`, `ui.minimap_relayout`/`minimap_update` and `ui.minimap_draw`/`ui.panel_draw` into a fixed buffer and prints `ui cpu: frames=N p50 p95 max` (the frame total) plus one `ui cpu: <section> …` line per section (`Logic`, `Minimap_Draw`, `Minimap_Submit`, `Panel_Draw`, `Panel_Submit`, `Pre_Flush`) and `ui cpu: flushes` (scissor cuts per frame) on exit (target p95 < 1 ms, **not met**: see [UI timing](#ui-timing)); drawing counts only raylib's command emission, the batch is sent in `EndDrawing`.
7. **Phase 5 UI** (ADR 0009). Per frame: keys → `ui.route` (one owner per key: help, the search field, `BINDINGS`, camera) → panel (Search / Position / History) and mini-map → scene → HUD, mini-map, panel, help on top. Two long-lived structures are built once in `run_viewer`: `core.Search_Index` (`core.search_index_build`, from the graph; lives as long as the viewer, queried by `core.search`/`core.refinements` from `ui.search_refresh` only when the query changes) and the `ui.Minimap` (`minimap_relayout` recomputes the force layout of the 2-step neighbourhood only when the current node changes; a walk keeps the old map until it arrives). Everything else (panel rows, search rows) is rebuilt per frame in the temp allocator. Files: `src/core/search.odin`, `neighbourhood.odin`, `lookup.odin`; `src/ui/focus.odin`, `panel.odin`, `search_tab.odin`, `text_field.odin`, `minimap.odin`, `help.odin`, `camera_control.odin` (see their `CLAUDE.md`).

## Render paths

Two paths draw the same `core` frame; the viewer defaults to the modern one (`V` toggles, `--style` picks) and falls back to the
reference one if the modern one fails to start ([ADR 0008](adr/0008-modern-render-path.md)).

- **Reference** (`reference.odin`, `mesh.odin`, `shaders/reference.{vs,fs}`): the original's triangle mesh and fixed lighting
  ([ADR 0006](adr/0006-body-rendering.md)). Used by `render_image` and the golden images; `--image` uses it by default.
- **Modern** (`modern.odin`, `sdf.odin`, `ao.odin`, `shadow.odin`, `theme.odin`, `light_rig.odin`, `shaders/modern_*`): the body as an
  SDF raymarched in a fragment shader; primitives built on the CPU in `f64` (`sdf.odin`) and packed in a data texture. Per frame, up to 5 passes:
  1. background gradient;
  2. shadow map (the same SDF, marched from the key light);
  3. tatami mat (shadow lookup + analytic AO);
  4. bodies (proxy box per player, back faces only, writing `gl_FragDepth`; key + fill + rim light following the camera,
     alpha-to-coverage edges);
  5. ghost player, alpha-blended last (`G`).
  Cost control: the **limb cull** skips the limb primitives that cannot change the distance at the evaluated point (exact, in the SDF and the AO) and
  the march is **over-relaxed** (`MARCH_OMEGA`) with a one-pass normal and hit colour (#268, #270).
- **Hot reload** (debug builds only, `hot_reload.odin`): shader files are watched and relinked without restarting; both builds embed the shaders with `#load` (debug falls back to those copies if the files are missing);
  release builds compile none of the reload code.

### Render performance

`./build.sh bench-render` (`bench/render`): `t337` at 1920×1080 with MSAA 4× in its own framebuffer, p95 per frame on Ander's machine (M3).
Target: ≤ 16.6 ms (60 fps).

| Step | PR | Modern p95 |
|---|---|---|
| Comparable bench with per-pass GPU times | #265 | 36.44 ms |
| Exact limb cull in the SDF and the AO | #268 | 20.72 ms |
| One-pass normal and hit colour, over-relaxed march | #270 | 18.09 ms |

The target is **not met**. #264 was closed at 18.09 ms by Ander's decision; the remaining work is tracked in #271. Why here and not in
ADR 0008: the numbers keep changing, the ADR records decisions.

### UI timing

`--ui-timing` on `--show p96 --actions CtrlF --frames 600` (Search with the empty query plus the mini-map), real DB. Target: p95 < 1 ms. **Not met; escalated in [#317](https://github.com/AnderrAlda/grapplemap-odin/issues/317).**

| Machine / build | Renderer | p50 | p95 | max |
|---|---|---|---|---|
| Mac M3, 1280×720 HiDPI (2560×1440), `./build.sh debug` (ASan, unoptimised) | modern | 8.858 ms | 10.008 ms | 89.281 ms |
| Mac M3, same, `-debug -o:speed` (no ASan) | reference | 5.529 ms | 6.788 ms | 32.675 ms |
| Mac M3, same, `-debug -o:speed` (no ASan) | modern | 4.991 ms | 6.126 ms | 11.434 ms |
| Linux, Xvfb/llvmpipe (not representative: software GL), `-debug -o:speed`, 150 frames | modern | ~7.7–8.4 ms | ~9.6–18 ms | ~19–43 ms |

The two renderers give almost the same time, so the cost is not the 3D scene but the drawing of the panel and the mini-map (on the Linux run a temporary per-section counter gave ≈ 0.07 ms/frame for the panel logic, ≈ 0.008 ms for the mini-map update and ≈ 8 ms for the draw calls).

Per section (#317; Linux, Xvfb/llvmpipe, `-debug -o:speed`, `--frames 150`, p50 / p95, ms):

| Section | Before (linear `ellipsize`) | After (binary-search `ellipsize`) |
|---|---|---|
| Total | 7.960 / 9.988 | 7.384 / 9.825 |
| Logic (panel update, mini-map relayout/update) | 0.045 / 0.062 | 0.044 / 0.063 |
| `minimap_draw` | 0.210 / 0.271 | 0.211 / 0.272 |
| `panel_draw` | 7.702 / 9.672 | 7.131 / 9.507 |

`ellipsize` was quadratic and is now O(log n) measures, but it was not the main cost: temporary experiments on the same run (not committed) gave `panel_draw` p50 7.6 ms with `DrawTextEx` removed, 6.8 ms with every `draw_text_fit` removed, and 4.4 ms with the result rows' body removed too, so most of the rest is outside text (frame, tabs, scissor and list backdrops, rounded tag chips). On llvmpipe a batch flush (`BeginScissorMode`, texture switches) rasterises on the CPU inside the draw call, so this number cannot be read as the M3's. Open: measure on the M3 with `-debug -o:speed` and this per-section output.

What each section measures (#317): `Draw` is raylib command emission; `Submit` is a forced `rlgl.DrawRenderBatchActive()` right after it (the batch rasterised/sent to the driver); `Pre_Flush` is the same flush before the UI draws, to take the scene's and HUD's pending work out of the UI numbers, and is **not** in the total. `flushes` counts scissor begin/end calls (each cuts the batch); texture switches between shapes and text are not counted. The forced flushes change the batch send order, so they only happen with `--ui-timing`. Linux, Xvfb/llvmpipe, `-debug -o:speed`, reference renderer, `--frames 600`, p50 / p95 ms: total 7.174 / 9.456; Logic 0.043 / 0.061; `Minimap_Draw` 0.211 / 0.284; `Minimap_Submit` 3.490 / 4.679; `Panel_Draw` 3.409 / 4.550; `Panel_Submit` 0.001 / 0.001; `Pre_Flush` 0.182 / 0.249 (outside the total); 4 scissor cuts per frame. So on llvmpipe about half of the former `panel_draw` time is the mini-map's batch going out, and the panel's own flushes happen inside its draw (its last scissor already sent the batch): the emission itself is small, the rest is software rasterisation, which says nothing about the M3. The modern renderer was not re-measured under Xvfb (software SDF, too slow).

If the cost is mostly in `*_Submit` it is GPU/driver (fewer cuts, one scissor per list); if it stays in `*_Draw` it is raylib CPU.

## Memory strategy

- **Graph in an arena** (`core:mem/virtual`): built once per load, freed in one go. Inside it, references are
  indices into slices, never pointers, so the graph can be copied, serialized and checked without fix-ups.
- **Search index** (`core.Search_Index`, phase 5): built by `search_index_build` after `load_graph` in a few blocks of
  the caller's allocator, owned by the caller (`search_index_destroy`); it refers to nodes and edges by index. The viewer
  (`run_viewer`) builds it once after the window opens and keeps it for the whole session; the Search tab's
  `ui.Search_State` holds the results of the current query in its own allocator, recomputed only when the query changes.
- **Per frame**: `context.temp_allocator`, emptied with `free_all` at the end of each frame.
- **Leaks**: debug builds wrap the default allocator in `mem.Tracking_Allocator` and report leaks at exit
  (`TRACK_LEAKS :: ODIN_DEBUG`, `src/main.odin:13,28-45`); tests run under the tracking allocator of `core:testing`
  (`-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true`: a leak or bad free fails the test, #151) and, on Linux and macOS, AddressSanitizer (`sanitize_flag`, `build.sh:14-22`; skipped on the macOS CI runners).
  Target: zero leaks.
- **Global state**: minimal. `App_State` is passed explicitly.

## Test strategy

| Kind | Where | Runs |
|---|---|---|
| Unit, property, round-trip, robustness | `core` (TDD: the failing test first), `ui` logic | `./build.sh test`, part of `./build.sh ci` |
| Fidelity (sample) | package `fidelity` (`tests/fidelity/`) over the committed oracle sample `tests/fixtures/oracle/` and the real DB of the submodule (a missing submodule fails, never skips) | `./build.sh test`, locally, no Docker |
| Fidelity (full DB) | the same package with `GM_ORACLE_DIR=<dir>` pointing at the full oracle dump (the `oracle` workflow's `oracle-full-dump` artifact) | `fidelity` workflow (`.github/workflows/fidelity.yml`, linux + macOS, PRs touching core/fidelity/fixtures/build.sh, nightly, manual); or by hand |
| Oracle self-check | the dumper over `tools/oracle/dump/testdata/` | `./build.sh oracle --test` (Docker) |
| Golden images | `tests/golden_runner/` renders the 9 cases of its golden set in the pinned Mesa image (`tools/golden`) and compares the decoded pixels, exactly, with `tests/golden/*.png` | `./build.sh test-golden [--update]` (Docker; the CI `golden` job) |
| Viewer smoke | the debug build runs the viewer on the real DB under Xvfb: `--show t337 --frames 120` (a step that plays), `--show p96 --frames 30` (a position at rest), `--style reference --show p96 --frames 120` (the reference path), `--frames 20` (default DB) and `--show p96 --actions P,P,CtrlF` and `--show p96 --actions 1,5,F1` (panel and camera presets/help through `ui.route`), `--image p96 <png> --style modern` (non-empty file); the viewer runs use the modern path and few frames because llvmpipe takes ~0.4 s/frame in CI (#236); each must exit 0 (3 = leak or bad free, from the tracking allocator; the binary is `-debug` without ASan/LSan because loading the real DB under ASan takes minutes, #229; ASan stays in `./build.sh test`) | `./build.sh smoke` (needs the submodule, not part of `ci`; the CI `build` job, ubuntu + debug) |
| UI timing | `--ui-timing` (debug build): CPU time per frame of the panel and mini-map code on `--show p96 --actions CtrlF` (Search with the empty query plus the mini-map), p95 against 1 ms | by hand: `./build/grapplemap-debug --show p96 --actions CtrlF --frames 600 --ui-timing` (needs a display or Xvfb) |
| Render bench | `bench/render`: `t337` at 1920×1080 MSAA 4×, p50/p95 per frame and GPU time per pass, reference vs modern, against 16.6 ms ([Render performance](#render-performance)) | `./build.sh bench-render` (needs a display and the submodule, not part of `ci`) |
| Hook tests | `tests/hooks/*.test.sh` | `./build.sh test` |

- The **oracle** is the original GrappleMap, pinned and built in Docker; it is the source of truth
  ([ADR 0002](adr/0002-oracle.md), `tools/oracle/README.md`).
- Only a **sample** of its output is committed. The full dump (~0.54 GB) is generated in CI and checked against
  committed hashes (`tests/fixtures/oracle/FULL.sha256`); both pending (#35, #36). `./build.sh ci` never needs Docker.
- What must match bit for bit and what may use a tolerance: [ADR 0003](adr/0003-numeric-precision.md).
- Every build and test uses `-vet -strict-style -warnings-as-errors` (`build.sh:7`).

## ADRs

- [0001](adr/0001-registro-de-decisiones.md) Architecture decision records.
- [0002](adr/0002-oracle.md) Oracle: the original built in Docker as the source of truth.
- [0003](adr/0003-numeric-precision.md) Numeric precision.
- [0004](adr/0004-axes-and-units.md) Axes and units.
- [0005](adr/0005-json-format.md) Own JSON format.
- [0006](adr/0006-body-rendering.md) Body rendering technique.
- [0007](adr/0007-timed-playback.md) Timed playback, chaser and interactive camera.
- [0008](adr/0008-modern-render-path.md) Modern render path.
- [0009](adr/0009-ui-approach.md) UI approach, focus model and final keymap.
