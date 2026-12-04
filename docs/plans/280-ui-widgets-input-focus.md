# Plan: #280 feat(ui): widgets, modifier bindings and focus routing
Spec: docs/specs/phase-5-ux.md (deliverable 4; `ui` → `widgets.odin`, `input.odin`, `focus.odin`; "Edge cases":
typing while focused, keyboard layouts, characters outside the atlas) · **ADR 0009** (decisions 2–7 and the keymap
table in decision 10 are the contract) · review points of the spec for item 4 and item 10: #7 comments

Model: opus. Two PRs (the spec flags this item for the 400-line limit), both on this issue:
- **PR 1 — widgets** (`changelog.d/280-ui-widgets.md`): pure widget logic + `draw_*`, not wired anywhere yet.
- **PR 2 — input and focus** (`changelog.d/280-ui-input-focus-2.md`): modifiers, new actions, routing step, shell
  wiring. Branch PR 2 from `main` after PR 1 is merged; if PR 1 is still open when you get there, stop and report
  (MAIN chains it).

## Pasos — PR 1 (widgets)
1. `src/ui/widgets.odin` (or a new `src/ui/text_field.odin` if `widgets.odin` passes ~400 lines; update
   `src/ui/CLAUDE.md` either way), each part pure + `draw_*`, ADR 0009 d2/d7:
   - **`Text_Input`**: `{runes: []rune, keys: bit_set[Edit_Key]}` with `Edit_Key :: enum {Backspace, Delete, Left,
     Right, Home, End, Word_Backspace}` plus `paste: string` (the shell fills it from the clipboard on Ctrl+V).
   - **`Text_Field`**: `{buf: [dynamic]u8 (UTF-8), cursor: int (byte offset, always on a rune boundary)}`;
     `text_field_apply(f, input) -> (changed: bool)`: insert runes at the cursor (UTF-8 encode), Backspace/Delete one
     **rune**, ←/→ one rune, Home/End, Ctrl+Backspace deletes back to the previous word start (skip spaces, then
     non-spaces), paste inserts after dropping control characters and line breaks; `text_field_text(f) -> string`;
     `text_field_destroy`. A max length constant (`TEXT_FIELD_MAX_BYTES`) so a giant paste is truncated on a rune
     boundary. `draw_text_field(font, r, f, focused, placeholder)`: text clipped/scrolled so the cursor stays
     visible, a caret when focused. Runes outside the atlas draw as raylib's fallback glyph (no special code).
   - **`Chip`**: `chip_layout(font-measure, label, x, y) -> Chip_Layout {rect, close}`, `chip_update(layout, mouse) ->
     (close_clicked)`, `draw_chip(font, layout, label, kind: Chip_Kind {Include, Exclude}, mouse)`; exclude chips
     read `−tag`.
   - **Virtual list**: `List_State {scroll: f32, selected: int, hovered: int}`; `list_visible_range(state, rows,
     row_h, view: Rect) -> (first, last)`; `list_update(state, rows, row_h, view, mouse, wheel) -> (clicked,
     double_clicked: int (−1 = none))` reusing the double-click rule of the HUD's option list; `list_scroll_to(state,
     index, ...)` so ↑/↓ keep the selection visible; scroll clamped. Drawing takes a row callback
     (`proc(i: int, r: Rect, data: rawptr)`) and draws only the visible rows. Must handle > 2000 rows cheaply.
   - **Tabs**: `tabs_layout(r, labels) -> []Rect` (temp allocator) and `tabs_update(..., mouse) -> (clicked: int)`,
     `draw_tabs(..., active)`. **Panel frame**: `draw_panel_frame(r)` only (layout belongs to #281).
   - Colours and sizes as new `HUD_*`/`WIDGET_*` constants next to the existing ones; no magic numbers.
2. `src/ui/CLAUDE.md` (widgets list), `changelog.d/280-ui-widgets.md` (`### Added`).
3. `./build.sh ci`, skill `pr` (reviewer: opus).

## Tests a escribir primero — PR 1
`src/ui/widgets_test.odin` (and `text_field_test.odin` if split), no window:
- text field: insert ASCII and multi-byte runes (`é`, `ñ`, `¼`, an emoji) at start/middle/end; Backspace/Delete
  remove one rune; ←/→ over multi-byte runes keep the cursor on boundaries; Home/End; Ctrl+Backspace over
  `"foo bar  "`, at start (no-op); paste with `\n`, `\t`, `\r` dropped; truncation at max length on a rune
  boundary; zero leaks with `text_field_destroy`.
- virtual list: visible range at top, middle, bottom, empty list, fewer rows than fit; scroll clamped; wheel;
  `list_scroll_to` above and below the view; click/double-click row indices; 3000 rows give a range of only the
  visible ones.
- chip: close hit-test inside/outside the `×`.
- tabs: click picks the right tab; rects cover the bar without overlap.

## Pasos — PR 2 (input and focus)
1. **`src/ui/input.odin`** (ADR 0009 d4/d5/d6):
   - `Modifier :: enum {Shift, Ctrl, Alt}`; `Binding {key, mods: bit_set[Modifier], action}`; exact match.
   - **One `Action` enum** (ADR 0009 d6, first shape): add `Toggle_Panel`, `Focus_Search`, `History_Back`,
     `History_Forward`, `Camera_Preset_N/E/S/W/Top`, `Toggle_Help`, one binding each (P, Ctrl+F, Alt+←, Alt+→,
     1–5, F1). Rationale for the single enum: `test_every_action_bound_once` covers everything unchanged, and
     `--actions` keeps one name table. `viewer_apply` gets an explicit case that does nothing for the shell actions
     **and** for `History_Back/Forward` (comment: wired in #283).
   - `ACTION_NAMES`: `P`, `CtrlF`, `AltLeft`, `AltRight`, `1`–`5`, `F1`. `ACTION_HINTS` (or whatever table
     `hud_hints` uses — check `hud.odin`) gets an entry each; the hint line itself is not redesigned (that is #282),
     but it must not grow absurdly: if it does, keep the new actions out of the hint line with a named set and leave
     a `// TODO(#282)`.
   - `action_for(key, mods)`.
   - **The one expected test edit** (approved with this plan, spec "Decisions" → escalations):
     `test_bindings_unique` compares `key + mods`, `test_action_for` calls `action_for(key, mods)`; every existing
     assertion is kept, only `shift: bool` → `mods`. `test_every_action_bound_once` is **not** touched. Any other edit
     to an existing test → escalate.
2. **`src/ui/focus.odin`** (new), pure (ADR 0009 d3):
   - `Key_Press {key: rl.KeyboardKey, mods: bit_set[Modifier]}`; `Frame_Input {presses: []Key_Press, runes: []rune,
     camera_keys: bit_set[Camera_Key], camera_reset: bool, paste: string}` (the shell fills it once per frame).
   - `Focus {field_focused, help_open: bool}`.
   - `route(focus, frame, modern_available?) -> Routed {actions: []Action (temp allocator), text: Text_Input,
     camera_keys: bit_set[Camera_Key], camera_reset: bool, field_esc, field_enter: bool, field_up, field_down: int}`
     implementing exactly the order of d3: help overlay layer (Esc/F1/typed `?` close and are consumed; while it
     covers a focused field the field receives no text or edit keys), focused field layer (pass-through list,
     gating list, F1 opens help, Alt+←/→ fire and the field ignores ←/→ with Alt held), otherwise `BINDINGS` + typed
     aliases + camera keys. Alt held → arrows never orbit.
   - **Typed `/`**: consumed in the frame it is typed; the runes **after** it in the same frame go to the newly
     focused field (ADR 0009 d3). Implement it in `route` by setting `field_focused` mid-frame in the returned
     `Focus` (return the new `Focus` too).
   - Gaining/losing focus by mouse is #281/#284's; here only the keys.
3. **`src/viewer_app.odin`**: replace `poll_actions` + `poll_camera_keys` with one `gather_frame_input()` (raylib,
   not unit-tested: `GetKeyPressed` loop or `IsKeyPressed` over the bound keys + Backspace/Delete/… , modifiers
   from Left/Right Shift/Ctrl/Alt, `GetCharPressed` loop, `GetClipboardText` only when Ctrl+V) then `route`. The
   shell keeps a `Focus` in its state (nothing sets `field_focused` yet except Ctrl+F / `/`, which also need the
   panel — until #281 exists, `Focus_Search` and `Toggle_Panel` are no-ops in the shell, so the field never gets
   focus: say so in a comment). Shell actions (`Camera_Preset_*`, `Toggle_Help`, `Toggle_Panel`, `Focus_Search`) are
   received and ignored for now, with a `// TODO(#281)` / `// TODO(#282)` each.
   - **Review point of item 10**: `--actions` must go through the same routing as keys. Feed the scripted actions as
     already-routed `Action`s **after** `route` in the same per-frame dispatch that handles both viewer and shell
     actions (one `dispatch(action)` proc used by keys and script), so a scripted `P` or `1` reaches the same shell
     code a key does. Test the dispatch split (viewer vs shell) as a pure proc.
   - `poll_actions` is removed; `poll_camera_keys` is folded into `gather_frame_input`.
4. `src/ui/CLAUDE.md` (`input.odin`, new `focus.odin`), root `CLAUDE.md` key list only for keys that **do**
   something after this PR (none new — leave it; #281/#282/#283 add theirs), `changelog.d/280-ui-input-focus-2.md`.
5. `./build.sh ci`, `./build.sh smoke` if X is available (it is in CI), skill `pr` (reviewer: opus).

## Tests a escribir primero — PR 2
`src/ui/focus_test.odin` (new) and `input_test.odin`:
- unfocused: N → `.Arrive`; Shift+Tab → `.Prev_Transition`; Ctrl+N → nothing; Ctrl+V → nothing (and no
  `Toggle_Style`); AltGr as Right Alt + L → nothing; Ctrl+F → `.Focus_Search`; P, 1–5, F1 → their actions;
  typed `/` → `.Focus_Search` and the field gets focus with the rest of the frame's runes (`"/abc"` → query `abc`);
  typed `?` → `.Toggle_Help`; Alt+← → `.History_Back` and no camera orbit; plain ← → camera key.
- focused: every letter/digit/Space/Tab/`[`/`]` binding gated and its rune typed; typed `/` and `?` typed, no
  action; R gated (types `r`); ←/→/Home/End go to the field, not the camera; ↑/↓ → selection moves; Esc → leave
  the field, no `.Back`; Enter → `field_enter`, no `.Play_Selected`; Ctrl+V → paste; Ctrl+Backspace → word delete;
  Ctrl+F still fires; Alt+←/→ fire and the cursor does not move; F1 opens help.
- help open: Esc/F1/`?` close it and are consumed (no `.Back`); other keys route normally; with a focused field
  under the overlay, the field gets no text.
- `test_bindings_unique`, `test_action_for` adapted as above; `test_every_action_bound_once` unchanged and green;
  `actions_from_names` with the new names.
- dispatch: a scripted `P` and a key P take the same path.

## PR 3 — shell wiring (split from PR 2 by the size clause of "Riesgos")
PR 2 (pure routing, bindings, actions) passed 400 lines with its tests alone (~610), so step 3 of PR 2 moved here.
Branch `feat/ui-input-focus-wiring` (pushed; rebase on `main` after PR 2 merges), `changelog.d/280-ui-input-focus-3.md`:
- `src/viewer_app.odin`: `gather_frame_input()` (modifiers left/right, `IsKeyPressed` over `BINDINGS` + the field's
  keys with OS repeat for arrows/Backspace/Delete except with Alt, `GetCharPressed` loop, clipboard only on Ctrl+V,
  camera keys) → `ui.route(focus, keys, false)` → per action `viewer_apply` or `shell_apply` (`ui.action_is_shell`);
  `--actions` in `Frame_Input.scripted` on frame 0; camera input from `Routed`.
- `shell_apply` with `TODO(#281)` (P), `TODO(#284)` (Ctrl+F / `/`), `TODO(#282)` (presets, help).
- Remove `poll_actions`/`poll_camera_keys` and their `TODO(#280)` from `src/ui/input.odin`; `src/ui/CLAUDE.md`.
- `./build.sh ci`, `./build.sh smoke`, skill `pr`.

## Ficheros a tocar
PR 1: `src/ui/widgets.odin` (+ maybe `text_field.odin`), `src/ui/widgets_test.odin` (+ maybe
`text_field_test.odin`), `src/ui/CLAUDE.md`, `changelog.d/280-ui-widgets.md`, this plan.
PR 2: `src/ui/input.odin`, `src/ui/input_test.odin` (the approved edit), `src/ui/focus.odin`,
`src/ui/focus_test.odin`, `src/ui/viewer.odin` (no-op case), `src/ui/hud.odin` (hint table), `src/viewer_app.odin`,
`src/ui/CLAUDE.md`, `changelog.d/280-ui-input-focus-2.md`. Not touched: `src/core`, `src/render`, `reference/`,
golden images, `.github/`.

## Riesgos
- Keyboard gathering with raylib: `GetKeyPressed` returns a queue; modifiers must be sampled per press. Check the
  raylib API in the pinned `vendor:raylib` (CLAUDE.md: never assume APIs).
- Behaviour change approved in ADR 0009 d5: Ctrl/Alt + a phase 3/4 key no longer fires it. Nothing else of
  phases 3/4 changes; the smoke and `viewer_test` must stay green untouched.
- Diff size: PR 2 is the risk. If it passes 400 lines, move `gather_frame_input`/dispatch wiring to a PR 3 rather
  than trimming tests.

## Criterio de hecho
PR 1 and PR 2 merged-ready: widgets and routing pure and tested; only the approved test edit; zero leaks;
`./build.sh ci`, smoke and CI green; `code-reviewer` (opus) without blockers on each PR's final HEAD.
