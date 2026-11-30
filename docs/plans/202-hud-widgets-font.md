# Plan: #202 feat(ui): HUD with hand-drawn widgets and bundled font
Spec: docs/specs/phase-3-viewer.md (deliverable 9; "UX / behaviour: HUD, Playback, Mirror / swap", "Edge cases: Font
glyphs, HiDPI"; package layout rows `widgets.odin + hud.odin`, `font.odin + assets/fonts/`); review point 11 of
https://github.com/AnderrAlda/grapplemap-odin/issues/5#issuecomment-7193375287. Depends on #201 (merged: #217, #221).

Two PRs (the spec marks D9 at risk of 400 lines), same worker, sequential: **PR 1** = widgets (pure logic + drawing)
and the font; **PR 2** = the HUD wired into `src/viewer_app.odin`. PR 2 is branched from `main` after PR 1 merges.

## Pasos
### PR 1: widgets + font (`src/ui/widgets.odin`, `src/ui/font.odin`, `assets/fonts/`)
1. **Font asset (escalation, approved with this plan):** Inter Regular (`Inter-Regular.ttf`, SIL OFL 1.1) from the
   pinned release `v4.1` of https://github.com/rsms/inter (the release zip, file checked by SHA-256 recorded in
   `docs/ASSETS.md`), plus its `LICENSE.txt` beside it in `assets/fonts/`. It covers ASCII and the DB's non-ASCII
   characters (`¼`, `¾`, `‘`, `’`: checked with `grep -oP '[^\x00-\x7F]' GrappleMap.txt`). Registered in
   `docs/ASSETS.md` (origin URL, licence, date, hash). If Inter lacks one of them, stop and escalate (no font swap
   without Ander).
2. `font.odin`: `#load("../../assets/fonts/Inter-Regular.ttf")` (path checked against `#load`'s rules),
   `font_codepoints(g, out)` = ASCII 32–126 + every non-ASCII rune in the graph's node descriptions and sequence
   descriptions (pure, deduped, sorted, tested), `font_load(codepoints, raster_px) -> rl.Font` via
   `LoadFontFromMemory(".ttf", …)` with `TEXTURE_FILTER_BILINEAR`; `font_unload`. Review point 11: with
   `FLAG_WINDOW_HIGHDPI` raylib already scales screen coordinates, so only the **raster size** is multiplied by
   `GetWindowScaleDPI().y` (crisp glyphs); layout stays in screen units. Missing glyph → raylib draws its `?`
   fallback (spec: never a crash); a test checks `GetGlyphIndex` is not used for logic.
3. `widgets.odin`: pure state + hit-testing, drawing separate:
   - `Rect {x, y, w, h: f32}`, `rect_contains`.
   - `Button`: `button_update(rect, mouse: Mouse_State) -> (clicked: bool)` (press and release inside; release
     outside cancels). `Mouse_State {pos: [2]f32, down, pressed, released: bool}` is filled once per frame by the
     shell (the only raylib read).
   - `Toggle` = button + `on: bool`.
   - `Slider`: `slider_update(^Slider_State, rect, mouse) -> (value: f64, changed, began, ended: bool)`, value in
     [0, 1] from the x of the mouse while dragging (drag starts on press inside the track or knob, continues outside,
     ends on release), clamped; `began`/`ended` drive `viewer_scrub_begin`/`viewer_scrub_end`.
   - `draw_button`, `draw_toggle`, `draw_slider`, `draw_text_fit(font, text, rect)` (ellipsis `…` if wider than the
     rect, by `MeasureTextEx` per shrinking prefix on rune boundaries; the ellipsis pure helper takes a width
     function so it is tested without raylib).
   - Colours and sizes as named constants (`HUD_*`), no magic numbers.

### PR 2: HUD (`src/ui/hud.odin`, `src/viewer_app.odin`)
4. `hud.odin`: `hud_layout(screen_w, screen_h) -> Hud_Layout` (pure, tested: bottom bar height `HUD_BAR_HEIGHT`,
   buttons left to right play/pause, scrub slider filling the middle, speed `−`/label/`+`, loop, mirror, swap;
   top caption strip; transition list on the right, `HUD_LIST_MAX_ROWS` visible, scrolled to keep `selected` in
   view). `hud_update(^Hud, ^Viewer, g, layout, mouse) -> []Action/scrub calls` applies widget results through the
   same `viewer_apply` / `viewer_scrub*` as the keys (one path for both). Clicking a list row selects it (sets
   `selected`, then `Play_Selected` on double click or on `Enter` as today).
5. Caption (spec "HUD"): at rest, the node's description first line, or `p<N>` if anonymous; playing, `core.caption`
   of the step (allocated in `context.temp_allocator`). List rows: `core.caption` per option (`t<N>` + its
   description first line), selected one highlighted. Key hints as one tooltip line under the bar (from `BINDINGS`,
   so they never drift from the bindings).
6. Scrub bar value = `timed_elapsed / timed_duration` while playing; disabled (drawn greyed) at rest.
7. Shell (`viewer_app.odin`): load the font after `open_window` (codepoints from the graph), per frame build
   `Mouse_State`, `hud_update` before `viewer_update`, draw the HUD after `draw_scene` inside the same
   `BeginDrawing`; mouse over the HUD does not drag the camera (`hud_captures_mouse`). Unload the font on exit.
8. Docs: `src/ui/CLAUDE.md` (files), root `CLAUDE.md` (map: `assets/`), `docs/architecture.md` (ui row),
   changelog fragments (one per PR), screenshots (at rest, playing, list with long captions ellipsised, mirror/swap
   toggles on) under Xvfb with `--frames` and `TakeScreenshot`-free capture as #221 did.

## Ficheros a tocar
PR 1: `assets/fonts/Inter-Regular.ttf`, `assets/fonts/LICENSE.txt`, `docs/ASSETS.md`, `src/ui/font.odin`,
`src/ui/font_test.odin`, `src/ui/widgets.odin`, `src/ui/widgets_test.odin`, `src/ui/CLAUDE.md`, `CLAUDE.md`,
`changelog.d/`. PR 2: `src/ui/hud.odin`, `src/ui/hud_test.odin`, `src/viewer_app.odin`, `src/ui/CLAUDE.md`,
`docs/architecture.md`, `changelog.d/`. No overlap with #223 except root `CLAUDE.md`/`docs/architecture.md` if #223
is still open (merge `origin/main` as usual).

## Tests a escribir primero
- `font_codepoints`: ASCII range present once; `¼`/`¾`/`‘`/`’` from a fixture graph included; no duplicates; sorted;
  graph with ASCII-only descriptions gives exactly 95 codepoints.
- Ellipsis helper with a fake width (1 unit per rune): fits → unchanged; too long → prefix + `…` within width;
  multi-byte runes never cut; width smaller than `…` → `""`.
- Button: press+release inside → clicked; press inside, release outside → not clicked; press outside, release
  inside → not clicked.
- Slider: press on track sets value from x; drag outside the track clamps to 0/1; `began` once, `ended` once; no
  press → no change.
- `hud_layout`: at 1280×720 and at a tiny 200×100 window no rect has negative size and nothing overlaps the bar;
  list scroll keeps `selected` visible for 0, middle and last.
- `hud_update` with synthetic mouse: clicking play toggles `paused`; dragging the slider calls scrub begin/end and
  pauses; clicking mirror flips `v.mirror` (same state as the `M` key).

## Riesgos
- **New asset** (escalation): Inter v4.1 under OFL 1.1; the TTF (~400 KB) is embedded with `#load` in every build
  (also wasm later). Smaller alternative if Ander prefers: DejaVu Sans (Bitstream Vera licence, larger) or a subset
  (needs a font tool in setup: rejected).
- `#load` path is relative to the source file; a wrong path is a compile error, not a runtime one (safe).
- HiDPI is only checkable by hand on macOS/Wayland (CI is headless); stated in the PR.
- Mouse capture between HUD and camera drag must not regress #221's camera controls: test via `hud_captures_mouse`.
- Size: PR 1 ≈ 300 lines with tests; PR 2 ≈ 350. If PR 2 grows, the transition list moves to its own PR.

## Criterio de hecho
Both PRs: `./build.sh ci` green locally and in CI, the tests above, zero leaks (font unloaded; tracking allocator
run of `--show t1 --frames 600`), `code-reviewer` without blockers, docs/ASSETS/CLAUDE.md/changelog fragments.
PR 2: screenshots of the HUD at rest and playing, with a long caption ellipsised, and a manual check note for
HiDPI.
