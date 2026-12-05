# Plan: #284 feat(ui): Search tab
Spec: docs/specs/phase-5-ux.md (deliverable 8; `src/ui/panel.odin` "Search tab"; "UX / behaviour" Ctrl+F, results;
"Edge cases": typing while focused, empty query, a tag both included and excluded, anonymous nodes, preview during
playback, long descriptions) · ADR 0009 (d3 focus gain/loss and its amendment #287, d8 search in `core`, d10 mouse
rows) · `core` search (#278, `src/core/search.odin`) · walks/preview/history (#283) · #302 item 2 · #295 (clipboard)

Model: opus. Two PRs on one plan (the spec's 400-line limit; same split as #283):
- **PR 1 — search tab logic and drawing, not wired** (`changelog.d/284-ui-search-tab.md`), branch `feat/ui-search-tab`.
  Only new files (`src/ui/search_tab.odin`, `src/ui/search_tab_test.odin`) plus the `src/ui/CLAUDE.md` line, so it
  runs in parallel with #285 PR 1 (`minimap.odin`). Says `Refs #284`.
- **PR 2 — wiring** (`changelog.d/284-ui-search-tab-2.md`), branch `feat/ui-search-wiring`, from `main` after PR 1
  merges (the same worker continues when MAIN says PR 1 is merged; until then it stops after PR 1 is ready).
  `Closes #284`.

## Decisiones que fija este plan (dentro de lo que dejan el spec y el ADR)
1. **One result list with two headed sections.** Rows are "Positions (n)" heading, the node rows, "Transitions (n)"
   heading, the step rows, in one `List_State` (virtualised; headings are rows that can't be selected or clicked).
   ↑/↓ move a **result index** (0..nodes+steps) that skips headings; the list scrolls to it.
2. **Selection**: `-1` after every query change (typing never previews by itself). ↓ from `-1` goes to the first result,
   ↑ from `-1` to the last. **Enter with no selection goes to the first result** (if any); with no results it does
   nothing.
3. **Preview target per frame** (`search_preview`): the hovered result row if any; else the selected result while the
   field is focused; else nil. The shell calls `viewer_set_preview` with it every frame the Search tab is shown and
   with nil otherwise (setting the same target keeps the animation: no restart).
4. **Transition targets** are `core.Step{seq = edge, reverse = false}` (an edge result is the edge, in its own
   direction, as `t<N>`). Node targets `core.Entity_Node{node}`.
5. **Navigating** (Enter, click on a result): preview cleared, `viewer_goto`, panel switches to Position, field loses
   focus (ADR d3). A `viewer_goto` error is printed and changes nothing, as elsewhere.
6. **Chips and refinements**: chips are in `Search_State` as `include`/`exclude: [dynamic]core.Tag_Id`. Adding a chip
   of the opposite kind for the same tag replaces it; adding an existing one does nothing. The refinement dropdown is
   a button `Refine (k)` that opens a scrolling list under it (rows `tag  +n/+m  -n/-m`, the `+` and `-` parts are
   two hit areas); it closes on a pick, on a second click or on Esc while focused (Esc then does not leave the field
   in that frame). Clicks on chips, the dropdown and the result scrollbar keep the focus (amendment #287).
7. **Recompute only on change**: `search_refresh` compares a version counter bumped by every edit, chip change and
   (re)build; results and refinements live in `Search_State`'s own allocator (`context.allocator` of the shell),
   replaced on change, freed in `search_state_destroy`. Row texts are built per visible row in the temp allocator
   (never for all 2000 rows).
8. **Row text**: `p<N> desc` / `t<N> desc` (first description line, `\n` as space, ellipsised); its tags as small
   non-clickable chips at the right, as many as fit (the rest omitted, no `…` chip). `N` is the node index / edge
   index, like `--show`. Full text as a tooltip on hover (spec "Long descriptions"); the tooltip uses the HUD's tip
   style.
9. **Field availability** (PR 2): `route` gets `field_available = true` whenever the viewer runs (there is always a
   panel); after shell actions the shell enforces "a field not shown is never focused":
   `focus.field_focused &&= panel.open && panel.tab == .Search` (help overlay does not count). `Focus_Search` opens the
   panel and selects Search, so Ctrl+F / `/` with the panel closed focuses the field in the same frame. A click on the
   field focuses it; a click inside the panel but outside the Search tab's body (the tabs) or anywhere outside the panel
   unfocuses it.
10. **Clipboard** (#295): `GetClipboardText` runs only when Ctrl+V is pressed **and** the field is focused.

## Pasos — PR 1 (`src/ui/search_tab.odin`, not wired)
1. **State**: `Search_State {field: Text_Field, include, exclude: [dynamic]core.Tag_Id, nodes, steps: []int,
   refs: []core.Refinement, version, seen_version: int, selected: int, list: List_State, refine_open: bool,
   refine_list: List_State, refine_button: Button_State, allocator}`; `search_state_init(allocator)`,
   `search_state_destroy`.
2. **Pure logic** (tests first, `search_tab_test.odin`, with a hand-made `core.Graph` built through `load_graph` on an
   inline DB string, as other ui tests do):
   - `search_add_chip(s, tag, kind)` / `search_remove_chip(s, index, kind)`: replace-opposite, no duplicates, bumps
     `version`.
   - `search_refresh(s, idx) -> core.Error`: runs `core.search` + `core.refinements` only if `version != seen_version`;
     resets `selected = -1` and the list scroll on change.
   - `search_move(s, delta)` (↑/↓ wraps per decision 2), `search_target(s, i) -> core.Named_Entity`,
     `search_enter_target(s) -> Maybe(core.Named_Entity)` (decision 2), `search_preview(s, hovered_row, focused)`.
   - Row model: `search_row_count`, `search_row_kind(s, row) -> (Heading_Nodes | Heading_Steps | Node | Step, result
     index)`; result index ↔ row.
   - `search_layout(body, s) -> Search_Layout` (field, chips flowing in lines, refine button + dropdown rect, results
     view); pure.
   - `search_update(s, idx, g, l, focused, routed field keys (Text_Input, up/down/enter/esc), mouse, wheel, now)
     -> Search_Event` (returns `goto: Maybe(Named_Entity)`, `preview`, `focus_field: Maybe(bool)`): applies text, chips,
     dropdown, list clicks/double clicks (single click navigates, decision 5), hover. Pure (`text_field_apply`,
     `chip_update`, `list_update`, `button_update`).
3. **Draw**: `search_draw(font, s, idx, g, l, m)` with `draw_text_field`, `draw_chip`, `draw_list` and a row callback
   that builds the row text for visible rows only; "No results" when both lists are empty (chips still removable).
4. Constants `SEARCH_*` (no magic numbers); `src/ui/CLAUDE.md` line for `search_tab.odin`; changelog fragment.

## Pasos — PR 2 (wiring)
1. `panel.odin`: `Panel_Tab` gains `Search` **first** (tab order Search · Position · History as in the spec; start-up
   tab stays Position, `panel_init`); `panel_update`/`panel_draw` delegate the Search tab to `search_update`/
   `search_draw` (the panel passes `Search_State` and the index through; signature grows a `^Search_Context` bundle to
   keep the call short). `panel_update` returns the `Search_Event`.
2. `viewer_app.odin`: build `core.search_index_build(g, …)` after the viewer init and destroy it on exit (error →
   `EXIT_LOAD_ERROR`, printed); `search_state_init/destroy`; `route(focus, keys, true)`; `shell_apply` `.Focus_Search`
   opens the panel on Search (remove the `TODO(#284)`); after the shell actions and the panel update apply decision 9;
   act on `Search_Event` (preview each frame / nil when not shown, goto + switch to Position + unfocus); pass
   `routed.text`/`field_*` to the panel; clipboard per decision 10; clear `panel.captures` when P closes the panel
   (#302 item 3, one line, same function).
3. `help.odin`: `/` next to Ctrl+F (`Ctrl+F or /`), mouse rows for the search (hover/↑↓ preview, click/Enter go),
   and drop whatever #302 item 2 note says Ctrl+F does not work yet. Test in `help_test.odin` that the alias row is
   there.
4. Tests (PR 2): field availability rule (pure helper `field_shown(panel) -> bool` in `panel.odin`), `Focus_Search`
   with the panel closed opens it on Search and focuses (shell logic kept as a pure helper in `ui`, e.g.
   `panel_focus_search(panel, focus)`), tab switch unfocuses.
5. Screenshot `docs/screenshots/phase-5/search.png` (`--show p96 --actions CtrlF --screenshot`; typing is not
   scriptable, so the screenshot shows the empty-query list) and the PR body; `src/ui/CLAUDE.md` (panel line:
   Search tab; viewer_app flow); changelog fragment.

## Ficheros a tocar
PR 1: `src/ui/search_tab.odin` (new), `src/ui/search_tab_test.odin` (new), `src/ui/CLAUDE.md`,
`changelog.d/284-ui-search-tab.md`.
PR 2: `src/ui/panel.odin`, `src/ui/panel_test.odin`, `src/viewer_app.odin`, `src/ui/help.odin`,
`src/ui/help_test.odin`, `src/ui/CLAUDE.md`, `changelog.d/284-ui-search-tab-2.md`, `docs/screenshots/phase-5/`.

## Tests a escribir primero
- Chips: add include, add same → no change, add exclude of same tag → replaces, remove; each bumps `version`.
- Refresh: query unchanged → no recompute (counter), change → results + refinements match `core.search` on the
  hand-made graph; `selected` reset to -1.
- Empty query lists every named node and every edge; anonymous node never a row.
- ↑/↓: from -1, wrap, skipping headings; Enter with -1 → first result; Enter with no results → nil.
- Row ↔ result index mapping with 0 nodes, 0 steps, both.
- Preview: hovered row wins; selection only while focused; heading hovered → nil.
- Step targets are `Step{seq, reverse = false}`; node targets `Entity_Node`.
- Layout: chips wrap to a second line, results view never negative at small panel heights.
- Virtualisation: the draw callback is asked only for visible rows (count via a test callback on `list_visible_range`).
- PR 2: `field_shown`, `panel_focus_search`, help alias row.

## Riesgos
- **Size**: PR 1 is the bigger half (logic + draw + tests); if it passes ~400 lines, move the dropdown (refinements UI)
  into PR 2 and say so in the PR.
- **Focus bugs between frames** (route uses last frame's focus): decision 9 runs after the actions and before the
  next `route`; tests cover the closed-panel Ctrl+F case.
- **Preview fights the live state**: preview is set every frame from the pure `search_preview`; leaving the tab sets
  nil. Covered by the #283 preview tests plus the new preview-target tests.
- **Text field rendering of runes outside the atlas**: drawn as fallback, matching still uses the real rune (spec);
  no change needed.

## Criterio de hecho
Both PRs: `./build.sh ci` green locally and in CI, zero leaks, `code-reviewer` (opus: ui logic) without blockers,
checklist complete, `test-golden` unchanged. PR 2: by hand on the real DB — Ctrl+F and `/` (panel closed and open),
type "guard", add/remove chips (include, exclude, replace), refinements, ↑/↓ preview, Enter on a near result (walks)
and a far one (jumps), Esc leaves the field then Esc is "back"; screenshot in the PR; `./build.sh smoke` green.
