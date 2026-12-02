# Plan: #236 feat(ui): viewer on the modern path with V toggle and fallback
Spec: docs/specs/phase-4-modern-look.md (deliverable 4; "Scope" → `src/main.odin`, `src/viewer_app.odin`,
`src/ui/input.odin`/`viewer.odin`, `build.sh`; "UX": start-up, V; "Edge cases": fallback, llvmpipe smoke) · ADR 0008
d8 (alpha-to-coverage under the window's MSAA), d11 (fallback) · notes on #236 (far plane vs proxy back faces; rim
stripe on near misses with real MSAA) · `src/render/modern.odin` (`modern_init`, `modern_draw_scene(…, theme, aa)`),
`src/image_cli.odin` (`image_style`)

Model: sonnet. One PR (≈ 300 lines with tests). Out of scope: T/G and theme/ghost state (#238), mat/shadows (#237),
bench (#239), hot reload (#240).

## Pasos
1. **`src/ui/input.odin`**: new `Action.Toggle_Style`, bound to **V** in `BINDINGS`; `ACTION_NAMES[.Toggle_Style] =
   "V"`; `ACTION_HINTS[.Toggle_Style] = "style"` (`hud.odin`).
2. **`src/ui/viewer.odin`**: view state next to `mirror`/`swap`: `style: render.Render_Style` and
   `modern_available: bool` (or a small `View_Options` struct embedded in `Viewer`, as the spec allows; pick one and
   keep it raylib-free; `ui` already imports `render` in `camera_control.odin`). `viewer_init` takes the initial
   style and availability (or a separate `viewer_set_style(v, style, available)` called by the shell, simpler to
   test). `viewer_apply(.Toggle_Style)` flips Modern ↔ Reference only when `modern_available`; otherwise a no-op.
   Playback, camera, mirror and swap are untouched by the toggle.
3. **`src/ui/hud.odin`**: `hud_hints(modern_available: bool)` skips bindings whose action is `.Toggle_Style` when
   the modern path is unavailable (spec: "V absent from the tooltip"); callers updated.
4. **`src/main.odin` / `src/viewer_app.odin`**:
   - `viewer_style(state) = state.style.? or_else .Modern` next to `image_style` (viewer default modern; invalid
     value is already exit 6 since #246).
   - `run_viewer` inits both renderers. `modern_init` failure → one `warning: modern renderer: <err>; using the
     reference path` on stderr, `modern_available = false`, style forced to Reference, exit code stays 0.
     `reference_init` failure stays exit 7.
   - Per frame: `v.style == .Modern` → `render.modern_draw_scene(&modern, shown, cam, aspect, render.THEMES[.Night],
     aa = true)`, else `draw_scene` as today. A modern draw error → exit 7 (same pattern as `draw_scene`).
   - `--style` with `--headless --load` stays accepted and ignored.
5. **Near-miss rim stripe** (note on #236): check with the real window MSAA (`./build/grapplemap-debug --show p96`,
   a screenshot via `--screenshot`). If the bright rim band shows where one player's silhouette crosses the other,
   attenuate the rim term on near misses by the coverage in `modern_body.fs` (one-line change, documented); if it
   does not show, say so in the PR with the screenshot.
6. **Far plane** (note on #236): zoom out until the bodies approach `CAMERA_FAR`; compare with `--style reference`.
   If modern bodies vanish earlier, open a `tech-debt` issue (Backlog) with the measurement (clamp the proxy box to
   the frustum, or a zoom limit); no fix in this PR unless it is a one-liner in the shell.
7. **`build.sh` `cmd_smoke`**: the existing runs now use the modern default; add `--style reference --show p96
   --frames 120` and `--image p96 "$tmp".png --style modern` (exit 0 and non-empty file, `mktemp` in `$OUT`,
   removed afterwards). Time the modern runs under `xvfb-run` (llvmpipe) locally; if `--show t337 --frames 600`
   takes much longer than today's run (state both timings in the PR), lower **only the modern runs'** frame counts
   (never drop a run). No change to `.github/workflows/` (escalation if it would be needed).
8. Docs: root `CLAUDE.md` (key V, `--style` for the viewer, default modern, fallback), `src/ui/CLAUDE.md`,
   `docs/architecture.md` if it describes the viewer's render call, `changelog.d/236-viewer-modern-path.md`.
   Screenshots: viewer on the modern path (p96 and a frame of t337) and after V, via `--screenshot` +
   `--actions V`, in the PR body.

## Ficheros a tocar
`src/ui/input.odin`, `src/ui/input_test.odin`, `src/ui/viewer.odin`, `src/ui/viewer_test.odin`, `src/ui/hud.odin`,
`src/ui/hud_test.odin`, `src/viewer_app.odin`, `src/main.odin` (+ `main_test.odin`), possibly
`src/render/shaders/modern_body.fs` (step 5 only), `build.sh`, `CLAUDE.md`, `src/ui/CLAUDE.md`,
`changelog.d/236-*.md`, this plan. Not touched: `src/core/`, `reference.odin`, `image.odin`, `tests/golden*`,
`.github/`, `reference/`.

## Tests a escribir primero
- `action_for(.KEY_V, false) == .Toggle_Style`; `actions_from_names("V")` parses; no key bound twice.
- `viewer_apply(.Toggle_Style)`: Modern → Reference → Modern when available; no-op when unavailable; playing state,
  mirror and swap unchanged across the toggle.
- `hud_hints(true)` contains `V style`; `hud_hints(false)` does not, and still lists every other binding.
- `viewer_style`: nil → Modern; `--style reference` → Reference; `image_style` unchanged (nil → Reference).
- `parse_args`: `--style reference --show p96` accepted.
- GL paths (fallback, draw error) are not unit-tested: the fallback is checked by hand by forcing `modern_init` to
  fail in a local build (not committed) and noted in the PR.

## Riesgos
- Fill rate under llvmpipe in the CI smoke (spec "Edge cases"): measure before changing frame counts.
- The HUD is drawn after the 3D pass; `modern_draw_scene` must leave raylib's GL state as `draw_scene` does (it
  saves/restores since #246); verify the HUD looks identical on both paths in the screenshots.
- Alpha-to-coverage is first exercised here with real MSAA: if Xvfb has no MSAA, the smoke still passes (exit codes
  only), but the screenshot must come from a real GPU or be labelled.
- `Viewer` is used by pointer only (`src/ui/CLAUDE.md`): new fields must not change that.

## Criterio de hecho
`./build.sh ci` and CI green (the `build` job runs the new smoke); `./build.sh smoke` exits 0 locally with the three
kinds of runs, timings in the PR; `test-golden` unchanged; zero leaks; screenshots of both paths and the V toggle in
the PR; `code-reviewer` (sonnet; opus if the shader changes) without blockers; docs and changelog updated.
