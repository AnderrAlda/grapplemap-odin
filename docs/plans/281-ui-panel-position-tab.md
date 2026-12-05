# Plan: #281 feat(ui): panel shell and Position tab
Spec: docs/specs/phase-5-ux.md (deliverable 5; `ui` → `panel.odin` "Position tab", `viewer_app.odin`; "UX /
behaviour": start-up, P, Position tab; "Edge cases": small window, HiDPI, long descriptions, anonymous nodes, no DB,
reference path) · ADR 0009 (d1/d2 widgets, d3 focus: the field loses focus when the panel collapses, keymap table:
P, mouse table) · widgets from #292 (`tabs_*`, `List_State`/`draw_list`, `draw_panel_frame`) · routing from
#293/#294 (`shell_apply`, `TODO(#281)` in `src/viewer_app.odin`)

Model: sonnet. Target < 400 lines; if it passes, split as PR 1 = `panel.odin` + tests (pure, unwired), PR 2 = shell
wiring + removal of the floating list (`changelog.d/281-…-2.md`).

## Pasos
1. **`src/ui/panel.odin`** (new), pure logic + `draw_*`:
   - `Panel_Tab :: enum {Position}` for now. Search arrives with #284 and History with #283; each adds its value
     and its tab then. No placeholder tabs. The tab bar is drawn from the enum, so adding one is one line.
   - `Panel :: struct {open: bool, tab: Panel_Tab, from_list, to_list: List_State}`; `panel_init` → open on
     Position (spec "Start-up").
   - `panel_layout(screen_w, screen_h, open) -> Panel_Layout {panel, tabs, body, scene: Rect, overlay: bool}`:
     panel `PANEL_WIDTH` wide on the left, full height above nothing (the bottom bar sits in the scene part). When
     `screen_w − PANEL_WIDTH < SCENE_MIN_WIDTH` the panel **overlays** the scene (`overlay = true`, scene = whole
     window). Closed → scene = whole window. Never negative sizes. Named constants, no magic numbers.
   - **Position tab** content, top to bottom (spec): description lines (all, **wrapped** to the body width; a wrap
     helper next to `ellipsize`, pure, with the same measure callback), tags (plain text, from `core.tags_in_desc`),
     "You come from" (one row per `incoming` step: `source ← t<N> description`), "You can go to" (one row per
     `outgoing` step: `t<N> description → target`). Rows ellipsised, anonymous nodes as `(anonymous) p<index>`
     (spec edge case; check how the HUD names nodes today and reuse it).
   - **Row ↔ option mapping**: each row maps to the index in `v.options` of the same `Step` (`v.options` =
     `outgoing` + `incoming` without repeats). Tab/Shift+Tab keep cycling `v.options` exactly as today; the
     selected option is highlighted in **whichever list holds it** and that list scrolls to it
     (`list_scroll_to`). A step present in both lists (a bidirectional edge's reverse) is highlighted in both.
     Click selects (same `viewer` call the floating list uses today), double-click plays — reuse the logic of
     `hud_update`'s option rows, do not duplicate it.
   - `panel_update(p, v, g, layout, mouse, wheel, time) -> core.Error` and `panel_captures_mouse(layout, p)`;
     `panel_draw(font, p, v, g, layout, mouse)`.
   - Position content is rebuilt when `v.node` (or its options) changes, not every frame; text in the frame's
     temp allocator is fine if cheap — measure nothing, keep it simple, but no per-frame heap allocs that outlive the
     frame.
2. **`src/ui/hud.odin`**: remove the floating option list (layout fields `list`, `row_h`, `first_row`, `rows`,
   `hud_row_at`, its drawing and its click handling) — the Position tab replaces it (spec). `hud_layout` takes the
   **scene rect** (x offset and width) instead of the full window so the bottom bar and caption use the freed width.
   - **Test edits (approved with this plan):** the `hud_test.odin` tests that check the floating list's layout and
     clicks are **moved** to `panel_test.odin` against the Position tab (same assertions where they still make sense:
     row in view, click selects, double-click plays, scroll keeps the selection visible), and `hud_layout` tests get
     the scene-rect parameter. Every other existing test stays untouched; list each moved/edited test in the PR body.
3. **`src/viewer_app.odin`**:
   - `Panel` in the shell state; `shell_apply(.Toggle_Panel)` toggles `open`; collapsing it clears field focus
     (ADR 0009 d3; `focus.field_focused = false`, harmless now since `field_available` is false until #284).
   - Scene drawn in `layout.scene`: set the GL viewport to that rect (check the raylib/rlgl API in the pinned
     `vendor:raylib`, e.g. `rlViewport`, and how `modern_draw_scene` sizes its offscreen targets — the spec says the
     modern path already respects the viewport; verify, do not assume) and pass that rect's aspect. Reset the
     viewport before the 2D UI. Window size in **screen units** for layout, render size for GL (HiDPI: follow what
     the HUD already does with `GetScreenWidth` vs `GetRenderWidth`).
   - Mouse: camera ignores drag and wheel over the panel (`panel_captures_mouse` joins `hud_captures_mouse`).
   - No DB loaded ("no database" window): no panel, as today.
   - `--actions P,P` must work (it goes through `route` → `shell_apply`, #294).
4. Docs: `src/ui/CLAUDE.md` (`panel.odin`, `hud.odin` without the list), root `CLAUDE.md` key list (**P** panel),
   `docs/architecture.md` (one line: panel and viewport), `changelog.d/281-ui-panel-position-tab.md`.
5. Screenshots in the PR body (visual change): p96 with the panel open and closed at 1280×720, and the overlay mode
   at a small window (`--screenshot`, debug, Xvfb as `docs/screenshots/phase-4/README.md` does).
6. `./build.sh ci`, `./build.sh smoke` (Xvfb), skill `pr` (reviewer: opus — layout/viewport bugs are easy to miss).

## Ficheros a tocar
`src/ui/panel.odin`, `src/ui/panel_test.odin` (new); `src/ui/hud.odin`, `src/ui/hud_test.odin` (approved moves
above), `src/ui/widgets.odin` (wrap helper, if it lives there), `src/viewer_app.odin`, `src/ui/CLAUDE.md`,
`CLAUDE.md`, `docs/architecture.md`, `changelog.d/281-*.md`, this plan. Not touched: `src/core`, `src/render`
(unless the viewport check proves the modern path needs a fix → escalate first), `reference/`, golden images,
`.github/`.

## Tests a escribir primero
`src/ui/panel_test.odin`, no window:
- layout: open at 1280×720 (panel left, scene = rest), closed (scene = window), overlay when `w − PANEL_WIDTH <
  SCENE_MIN_WIDTH`, tiny and zero sizes give no negative rects.
- wrap helper: long description wraps at word boundaries; a single word longer than the width is split or
  ellipsised (pick one, test it); empty input.
- Position rows: a hand-made graph (via `core.load_graph` from inline text, as other `ui` tests do): incoming and
  outgoing rows in order, texts as specified, anonymous node label; row ↔ option mapping, including a bidirectional
  edge shown in both lists.
- selection: Tab moves the highlight across both lists in `v.options` order and scrolls the holding list; click
  selects; double-click plays; wheel scrolls only the hovered list.
- `panel_captures_mouse` inside/outside, open/closed.
- moved HUD tests (see step 2).

## Riesgos
- Viewport vs the modern path's offscreen buffers and MSAA: if the modern path does not respect the viewport,
  stop and escalate (touching `render` is outside this item).
- Removing the floating list touches existing tests: only the approved moves, listed in the PR.
- HiDPI: layout in screen units, viewport in render pixels; test by hand if possible, note it in the PR otherwise.

## Criterio de hecho
Panel with the Position tab replaces the floating list; P toggles it; scene and bottom bar use the freed width;
overlay mode on small windows; zero leaks; `./build.sh ci`, smoke and CI green; screenshots in the PR;
`code-reviewer` (opus) without blockers.
