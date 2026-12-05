# Plan: #282 feat(ui): camera presets and help overlay
Spec: docs/specs/phase-5-ux.md (deliverable 6; `ui` → `camera_control.odin` / `render/camera.odin` "Camera_Preset",
`hud.odin` "help overlay" and "hint line"; "UX / behaviour": camera, F1/`?`; review point "hint line should read
`F1/? help`") · ADR 0007 (time-based) · ADR 0009 (d3.1 help overlay layer, keymap and mouse tables in d10) ·
#296 (non-blocking findings of #281: the overlay-mode item is fixed here)

Model: sonnet. Target < 400 lines; if it passes, split as PR 1 = camera presets, PR 2 = help overlay + hint line +
panel overlay fix (`changelog.d/282-…-2.md`).

## Pasos
1. **Camera presets** (`src/ui/camera_control.odin`, pure):
   - `Camera_Preset :: enum {N, E, S, W, Top}`; `preset_target(p) -> (yaw, pitch: f64)`. N/E/S/W use the **same
     world-space yaw as `render.image_camera`** for `--image --heading` (`rotate_horizontal(heading_angle(h))` from
     the default orientation's yaw): check the heading order in `--image` (`N|E|S|W` → which `h`) in
     `src/main.odin`/`image.odin` and reuse it, do not re-derive. Pitch for N/E/S/W = the default orientation's
     pitch (`core.CAMERA_DEFAULT_ORIENTATION.y`). **Top** = pitch at `±(π/2 − CAMERA_TOP_MARGIN)` on the side that
     looks down (check the sign against the default `-0.6` and `rotate_vertical`'s clamp), yaw unchanged.
   - `Camera_Ease {active: bool, from_yaw, from_pitch, to_yaw, to_pitch, t: f64}`; `camera_preset_start(ease, cam,
     preset)` takes the **shortest** yaw turn (wrap the delta to (−π, π]); `camera_ease_step(ease, cam, dt)` eases
     over `CAMERA_PRESET_SECONDS` (time-based, ADR 0007; a smoothstep or ease-out, named), finishing exactly on the
     target. Distance and offset are untouched (R still resets everything).
   - A mouse drag (non-zero `drag`) or R cancels the ease at once (spec: "a mouse drag takes over at once"). Keys
     that orbit (arrows) also cancel it — state it in a comment.
   - Shell: `shell_apply(.Camera_Preset_*)` starts the ease; per frame `camera_ease_step` runs after `camera_apply`.
     Remove the `TODO(#282)` there.
2. **Help overlay** (`src/ui/hud.odin`, or `src/ui/help.odin` if hud passes ~400 lines):
   - `help_lines(modern_available) -> []Help_Group` (pure, temp allocator): groups navigation, playback, view,
     camera, mouse, generated from `BINDINGS` (+ `ACTION_HINTS`/`key_label`), `CAMERA_KEYS`/`CAMERA_RESET_KEY`, a
     new data table for the mouse (the mouse rows of ADR 0009 d10 that **already work** after #281: drag, wheel, bar
     buttons and slider, option rows, P panel; rows for features not wired yet — Search, History, mini-map — are
     added by their own issues), and the typed aliases next to their keys (`Ctrl+F or /` — note: `/` and the search
     field arrive with #284; list `/` only when `Focus_Search` does something, i.e. leave it to #284; `F1 or ?`
     now). `MODERN_ONLY_ACTIONS` left out without the modern path, as `hud_hints` does. Group of each action as a
     data table `[Action]Help_Group` so a new action without a group does not compile.
   - Drawn as a centred panel over everything (scene, panel, HUD), sized to its content, clipped on tiny windows.
   - Shell: keep `focus.help_open` (drop the `TODO(#282)` that forces it false) and draw the overlay while it is
     open. `route` already handles Esc/F1/`?` closing it (ADR 0009 d3.1). The mouse over the overlay does not reach
     the camera, the panel or the HUD (capture it).
3. **Hint line**: shrink to the essentials plus `F1/? help` (review point): keep Tab, Enter, N, Esc, Space, P and
   the help hint; drop the rest (they live in the overlay). Remove the hint `TODO(#282)` in `hud.odin`.
   - **Test edit (approved with this plan):** `test_hud_hints_follow_bindings` today requires every binding's text
     in the hint line; it is adapted so **the help overlay** contains every binding (the spec's "the help overlay
     containing every binding"), and the hint line is tested for the essentials + `F1/? help`. Every assertion about
     coverage is kept, only its target moves. List it in the PR body. No other existing test is edited.
4. **Panel overlay fix (#296, first item)**: in overlay mode the panel ends **above** the HUD bar and tip line
   (`panel_layout` gets the bar height or the HUD layout's top), so Play, the slider and the caption stay usable.
   Test it in `panel_test.odin` (new test; existing ones untouched unless they assert the old full height — then it
   is an escalation, stop and report). Tick that item in #296 with a comment linking the PR.
5. Docs: root `CLAUDE.md` keys (1–5 presets, F1/`?` help), `src/ui/CLAUDE.md`, `docs/architecture.md` if it lists
   the camera flow, `changelog.d/282-ui-camera-presets-help.md`. Screenshots in `docs/screenshots/phase-5/`: the help
   overlay, a top-down preset, and the overlay mode at 800×500 with the bar visible; `--actions 1,5,F1` with
   `--screenshot` (debug, Xvfb).
6. `./build.sh ci`, `./build.sh smoke`, skill `pr` (reviewer: opus).

## Ficheros a tocar
`src/ui/camera_control.odin`, `src/ui/camera_control_test.odin`, `src/ui/hud.odin` (or new `help.odin` +
`help_test.odin`), `src/ui/hud_test.odin` (the approved edit), `src/ui/panel.odin`, `src/ui/panel_test.odin` (new
test), `src/viewer_app.odin`, `CLAUDE.md`, `src/ui/CLAUDE.md`, `docs/screenshots/phase-5/`, `changelog.d/282-*.md`,
this plan. `src/render/camera.odin` only to **reuse** an existing proc (e.g. export the heading → yaw mapping); no
change to how `--image` renders (golden images must not move). Not touched: `src/core`, `reference/`, golden
images, `.github/`.

## Tests a escribir primero
- `camera_control_test.odin`: each preset's target (N/E/S/W yaw equals `image_camera`'s for the same heading,
  computed through the same proc); Top pitch inside the clamp and looking down; shortest turn across the ±π wrap
  (from yaw 3.0 to −3.0 turns ~0.28, not ~6); after `CAMERA_PRESET_SECONDS` exactly on target; monotonic progress;
  `dt = 0` no change; a drag cancels; R cancels; distance and offset unchanged.
- help: every `Action` in `BINDINGS` appears exactly once in the overlay (moved coverage), the modern-only ones
  absent without the modern path, camera keys and R present, `F1 or ?` alias shown; groups non-empty.
- hint line: contains the essentials and `F1/? help`, and fits 1280 px with the font measure used by the HUD tests
  (or the same measure stub they use).
- panel overlay: at 800×500 the panel's bottom ≤ the HUD bar's top.

## Riesgos
- Yaw convention: reusing `heading_angle`/the `--image` heading table is the guard; a hand-derived angle would pass
  at N and fail at E/W.
- The pitch sign for Top: test that the camera's eye is above the target, not by the angle's sign alone.
- Diff size: split as described if needed.

## Criterio de hecho
1–5 ease to the presets (drag/R cancel), F1/`?` show a generated help overlay, the hint line is short with
`F1/? help`, the overlay-mode panel no longer covers the bar; only the approved test edit; zero leaks;
`./build.sh ci`, smoke and CI green; screenshots; `code-reviewer` (opus) without blockers.
