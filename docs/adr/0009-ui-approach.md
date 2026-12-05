# 0009. UI approach and final keymap
Status: Accepted (decisions approved in the phase 5 spec, `docs/specs/phase-5-ux.md`, PR #276)
Date: 2026-12-04

## Context
Paths `src/…` are this repo's; paths `vendor/…` are in the pinned Odin distribution (`.odin-version`,
`dev-2026-11a`).

What `src/ui` has today (end of phase 4):
- `src/ui/widgets.odin`: hand-drawn widgets over raylib's 2D calls. `Rect`, `Mouse_State` (filled once per frame by
  the shell, `widgets.odin:32`), `button_update` and `slider_update` (pure, `:47`, `:73`), `ellipsize` (pure, with a
  width function, `:99`) and the `draw_*` procs (`:136-196`). Colours and sizes are `HUD_*` constants.
- `src/ui/hud.odin`: `hud_layout` (pure, `:42`) places the bottom bar, the key tooltip, the caption and the
  **floating transition list** (top right, `HUD_LIST_WIDTH`, at most `HUD_LIST_MAX_ROWS`, `:85-89`); `hud_update`
  (`:132`) turns the mouse into the same `viewer_apply` calls as the keys; `hud_captures_mouse` (`:126`) tells the
  shell when the camera must ignore drag and wheel; `hud_hints` (`:283`) builds the tooltip from `BINDINGS`.
- `src/ui/input.odin`: `Binding {key, shift: bool, action}` (`:7-11`) and `BINDINGS` (`:14-29`), the only place
  action keys are bound; `action_for(key, shift)` (pure, `:32`); `poll_actions` (`:42`) fires a binding when its key
  is pressed and Shift matches exactly; `CAMERA_KEYS` (arrows, Home/End, held, `:53-60`) and `CAMERA_RESET_KEY = R`
  (`:61`), read by `poll_camera_keys` (`:64`); `ACTION_NAMES` for `--actions` (`:76`).
- `src/ui/viewer.odin`: `Action` (14 values, `:15-30`), `viewer_apply` with an exhaustive `switch` (`:136`), and
  `path: [1]core.Reoriented_Step` (`:41`): one step at a time.
- `src/viewer_app.odin`: the shell. Per frame it polls the actions, applies them, fills `Mouse_State`, runs
  `hud_update`, then the camera (drag with the left button, wheel; skipped when `hud_captures_mouse`), then
  `viewer_update`. Esc is not raylib's exit key (`SetExitKey(.KEY_NULL)`, `:30`): it is the viewer's "back".

Phase 5 adds a left panel with three tabs (Search, Position, History), a **text field**, a virtualised list, chips,
a graph mini-map, walks along shortest paths, a history and a help overlay (spec, "Scope"). That is the first text
input of the program: from now on a key can mean "type this" or "run this", and someone has to decide which.

What the pinned toolchain offers, checked in the sources:
- **`vendor:microui`** (`vendor/microui/microui.odin`, 1567 lines, plus `default_atlas.odin`): pure Odin, no C library.
  Retained-id immediate mode with its own layout (`layout_row`, `:749`), windows/containers (`begin_window`, `:1410`),
  a command list that the host replays (`Command`, `:147`), its own `Style` (`:199`) and a baked bitmap atlas; its
  `textbox_raw` (`:991`) edits through `core:text/edit` (`:33`).
- **raygui** (`vendor/raylib/raygui.odin`): bindings only. On Linux it links `system:raygui` ("No raygui libs are
  shipped for Linux", `:13-14`), so it would be a system C dependency.
- raylib's text input: `GetCharPressed` (unicode rune, queued) and `GetKeyPressed` (key code, queued)
  (`vendor/raylib/raylib.odin:1186-1187`). `KeyboardKey` values are physical US-layout keys.

## Decision
1. **Hand-drawn widgets in `src/ui/widgets.odin`**, not raygui nor `vendor:microui`. Phase 5 adds a text field, a
   chip, a virtualised scroll list, tabs and the panel frame next to the existing button and slider, drawn with
   raylib's 2D calls, the Inter font (`font.odin`) and the `HUD_*` constants.
2. **Immediate mode with logic and drawing apart.** Each widget is pure `*_layout` / `*_update` procs, unit-tested
   without a window (`src/ui/CLAUDE.md`), plus a separate `draw_*` that only reads. Widget state lives in plain structs
   (`Button_State`, the field's text and cursor, the list's scroll) owned by the shell's state (`App_State` or the
   structs it owns) and passed by parameter. No hidden ids, no globals, no retained widget tree.
3. **Focus model: one owner of the keys per frame.** The shell gathers the frame's input once (pressed keys with their
   modifiers and the typed runes from `GetCharPressed`) and a pure routing step (`src/ui/focus.odin`) hands each key to
   exactly one owner, checked in this order:
   1. **Help overlay open**: Esc, F1 and a typed `?` close it and are consumed. Every other key is routed by the
      layers below, as if the overlay were not there, except that a focused field receives no text or edit keys
      while it is covered (its gating, item 2 below, still holds).
   2. **Search field focused**: every key and typed rune goes to the field, except:
      - **Esc** leaves the field and keeps the query (a second Esc is "back");
      - **Enter** navigates to the selected result;
      - **↑/↓** move the result selection;
      - **Ctrl+V** (paste) and **Ctrl+Backspace** (delete a word) are field edits;
      - the other **Ctrl/Alt bindings still fire**: Ctrl+F (already focused: no-op) and Alt+←/→ (history). With Alt
        held the field ignores ←/→;
      - **F1 opens the help overlay.** It is not a text key, so nothing typed is lost: the field keeps its query, and
        its focus returns when the overlay closes.
      
      Gated while focused (they do nothing, or only type): every single-key binding (letters, digits, Space, Tab,
      `[`, `]`), the typed `/` and `?` (they are text), the camera keys of `poll_camera_keys` (arrows, Home/End: the
      field uses ←/→/Home/End) and **R** (typing "r" must not reset the camera).
   3. **Otherwise**: `BINDINGS` as today, plus the typed aliases (decision 4) and the camera keys. Esc keeps its
      phase 3 meaning, "back".
   
   **The `/` that opens the search is consumed in the frame it is typed**: the routing step takes it before the field
   gets that frame's runes, so a query never starts with `/`; runes queued after it in the same frame go to the
   newly focused field, so no keystroke is lost. `poll_actions` gives way to this routing step; the routing is pure
   and tested (no binding fires while the field is focused, the aliases, the camera gating).

   **Gaining and losing focus.** The field **gains** focus with Ctrl+F, a typed `/` or a click on it (Ctrl+F and `/`
   open the panel and switch to Search first). It **loses** focus, keeping its query, with Esc; when it navigates
   (Enter, or a click on a result: the panel then switches to Position); when the tab changes; when the panel collapses;
   and on a click outside the Search tab's area (clicks on the tab's own chips, refinements and result scrollbar keep
   the focus, so typing can go on after them). A field that is not shown (panel collapsed or another tab) is never
   focused, so after a search the phase 3/4 keys work again without an extra Esc; the help overlay covering it does not
   count (decision 3.1: the field keeps its focus and receives keys again when the overlay closes).
4. **Bindings are physical US-layout key codes; `/` and `?` are typed-character aliases.** `BINDINGS` holds
   `KeyboardKey` values. `/` (Focus_Search) and `?` (Toggle_Help) are recognised as **runes** from `GetCharPressed`
   in the routing step, outside `BINDINGS`, so they work on any layout (Spanish: `/` = Shift+7, `?` = Shift+'; a
   `.SLASH` binding would never fire there). P, the digits, F1, Ctrl+F and Alt+arrows sit in the same place on the
   common layouts. The help overlay lists each alias next to its key.
5. **`Binding` gets a modifier set** `bit_set[Modifier]` with `Modifier :: enum {Shift, Ctrl, Alt}`, in place of
   `shift: bool`. A binding fires when its key is pressed and the held modifiers (left or right) **equal** its set,
   which generalises today's exact Shift match (`input.odin:45`: Shift+N does not fire N today either). The key →
   action table of phases 3/4 does not change; what changes is how a binding is compared. Consequence for the phase
   3/4 keys: Ctrl or Alt plus one of them (Ctrl+N, Alt+M, Ctrl+Tab) no longer fires it; Tab and Shift+Tab without
   Ctrl/Alt are unchanged. Exact matching is what keeps Ctrl+V (paste) from also firing V (`Toggle_Style`) and keeps
   AltGr characters from firing letters: AltGr is reported as Right Alt on X11 and as Ctrl+Right Alt on Windows, so
   AltGr+L (`ł`) matches no binding, and its rune still reaches a focused field through `GetCharPressed`. No binding
   uses Ctrl+Alt.
   - **Camera keys**: **with Alt held the arrow keys never orbit**: Alt+← and Alt+→ are history, Alt+↑ and Alt+↓
     do nothing. Otherwise the camera keys (arrows, Home/End) and R keep ignoring modifiers, as today
     (`poll_camera_keys` reads `IsKeyDown` / `IsKeyPressed` alone).
6. **Viewer actions and shell actions are separate.** `History_Back` / `History_Forward` change `Viewer` state (the
   history lives in the viewer) and go through `viewer_apply`. `Toggle_Panel`, `Focus_Search`, `Camera_Preset_*` and
   `Toggle_Help` are not `Viewer` state: the routing step hands them to the panel, the camera or the HUD. Two
   shapes are allowed, and the plan of #280 picks one:
   - one `Action` enum, with `viewer_apply` keeping its exhaustive `switch` and an explicit no-op case for the shell
     actions; or
   - a second enum for the shell actions, with `BINDINGS` holding either.
   
   Either way `ACTION_NAMES` and `ACTION_HINTS` stay `[Action]string` (or one table per enum), so a new action without
   a name or a hint does not compile. `test_every_action_bound_once` is not edited: with one enum it covers every
   action as it is; with the split, a new sibling test covers the shell enum the same way.
7. **The text field has no selection, no IME and no undo.** It edits UTF-8 at a cursor: insert, Backspace/Delete,
   ←/→, Home/End, Ctrl+Backspace (one word), Ctrl+V (the shell passes the clipboard in). Input arrives as a
   `Text_Input` (runes and edit keys) that the shell fills once per frame. A paste drops control characters and line
   breaks (the field is one line). A rune outside the font atlas is drawn as the fallback glyph; matching uses the
   real rune.
8. **Search lives in `core`** (`src/core/search.odin`, TDD): graph logic with rules ported from the original's
   `search.js`, no raylib, reused by the editor (phase 6) and the web (phase 7). Its `Search_Index` is built once after
   `load_graph`, in its own allocator, and is owned by the shell; search runs again only when the query changes.
9. **Walk vs jump.** Choosing a node or a transition that is not at the current node **walks** along
   `shortest_steps` (a BFS over `outgoing`, `src/core/neighbourhood.odin`) when it is within
   `WALK_MAX_STEPS = 4` steps, and **jumps** (same state as `viewer_init`) when it is farther or unreachable. A walk
   ignores `loop` and arrives on its own; a single step played with Enter still loops and arrives only with N. History
   back/forward **jump**, never walk. Esc keeps its phase 3 meaning ("back") and does not touch the history.
   - A **transition target** goes to its start node first (a walk within the limit, or a jump); on arrival it is
     selected and played as Enter plays it. The transition itself does not count towards the 4 steps. A transition
     that starts at the current node just plays.
   - **N during a walk** arrives at the end of the **current** step (`path[i]` of the playback, not `path[0]` as
     `viewer.odin:152` does today with its single step) and drops the rest of the walk. With one step this is the
     phase 3 behaviour.
   - **Navigating during a walk or a step** (history back/forward excepted, below) completes the current step at
     once (as N does), pushes that arrival to the history and starts the new navigation from there.
   - **History back/forward during a walk or a step** (Alt+←/→, and the History tab's entries and ←/→ buttons) cancel it
     **without completing it and without pushing**, so no forward entry is truncated and the target entry still exists,
     and jump to that entry (for Alt+←/→ and the tab's ←/→ buttons, the one before/after the current one). During a walk
     the current entry is the node it started from: arrivals are pushed only when they happen. So in a walk from A to E,
     Alt+← goes to the entry before A, not to A (Esc returns to A). At either end of the history, back or forward does
     nothing and the walk or step goes on.
10. **Final keymap.** Owners: **viewer** = `viewer_apply`; **shell** = routed to the panel, camera or HUD;
    **camera** = `poll_camera_keys` / `CAMERA_RESET_KEY`; **field** = the focused search field. "Gated" = does nothing
    (or types) while the field is focused. Every new key was checked against `BINDINGS` and `CAMERA_KEYS` in
    `src/ui/input.odin`: none collides. F, P, the digits and F1 are unbound today; Alt+←/→ share the arrow keys
    with the camera, and decision 5 resolves it (with Alt held the arrows don't orbit).

    | Key | Action | Phase | Owner | While the field is focused |
    |---|---|---|---|---|
    | Tab | `Next_Transition` | 3 | viewer | gated |
    | Shift+Tab | `Prev_Transition` | 3 | viewer | gated |
    | Enter | `Play_Selected` | 3 | viewer | field: go to the selected result |
    | N | `Arrive` | 3 | viewer | gated (types) |
    | Esc | `Back` | 3 | viewer | field: leave the field, keep the query |
    | Space | `Toggle_Play` | 3 | viewer | gated (types a space) |
    | `[` / `]` | `Speed_Down` / `Speed_Up` | 3 | viewer | gated (types) |
    | L | `Toggle_Loop` | 3 | viewer | gated (types) |
    | M | `Toggle_Mirror` | 3 | viewer | gated (types) |
    | S | `Toggle_Swap` | 3 | viewer | gated (types) |
    | V | `Toggle_Style` (modern only) | 4 | viewer | gated (types) |
    | T | `Cycle_Theme` (modern only) | 4 | viewer | gated (types) |
    | G | `Cycle_Ghost` (modern only) | 4 | viewer | gated (types) |
    | ← / → (held) | orbit | 3 | camera | field: move the cursor |
    | ↑ / ↓ (held) | pitch | 3 | camera | field: move the result selection |
    | Home / End (held) | zoom | 3 | camera | field: cursor to start / end |
    | R | `camera_reset` | 3 | camera | gated (types) |
    | P | `Toggle_Panel` | 5 | shell | gated (types) |
    | Ctrl+F | `Focus_Search` | 5 | shell | fires (already focused: no-op) |
    | typed `/` | `Focus_Search` (alias) | 5 | shell | gated (types `/`) |
    | Alt+← / Alt+→ | `History_Back` / `History_Forward` | 5 | viewer | fires |
    | 1 / 2 / 3 / 4 / 5 | `Camera_Preset_N/E/S/W/Top` | 5 | shell | gated (types) |
    | F1 | `Toggle_Help` | 5 | shell | fires (opens the help; focus returns on close) |
    | typed `?` | `Toggle_Help` (alias) | 5 | shell | gated (types `?`) |
    | Backspace / Delete | edit | 5 | field | field only |
    | Ctrl+Backspace | delete a word | 5 | field | field only |
    | Ctrl+V | paste | 5 | field | field only |

    While the help overlay is open, Esc, F1 and a typed `?` close it and are consumed (decision 3.1): Esc does not
    also go "back".

    Mouse (unchanged from phases 3/4 unless marked 5):

    | Input | Effect | Phase |
    |---|---|---|
    | Left drag over the scene | orbit and pitch | 3 |
    | Wheel over the scene | zoom | 3 |
    | Click on a bar button, drag on the slider | as the matching key; scrub | 3 |
    | Click / double click on an option row | select / play (rows move to the Position tab) | 3, 5 |
    | Click on a tab (Search / Position / History) | switch tab (the field loses focus) | 5 |
    | Click on the search field / outside the Search tab | focus / unfocus the field (decision 3) | 5 |
    | Wheel over a panel list | scroll the list | 5 |
    | Hover / click on a search result | preview / `viewer_goto` | 5 |
    | Click on a chip's `×`, a refinement's `+` / `−` | remove chip; add include / exclude chip | 5 |
    | Click on a History entry or its ←/→ | jump | 5 |
    | Hover / click on a mini-map node | description / `viewer_goto` | 5 |

    Drag and wheel over the panel or the mini-map do not reach the camera (`hud_captures_mouse` extended).

## Alternatives
- **`vendor:microui`**: pure Odin and shipped with the pinned compiler, so no build cost, and its textbox already
  edits through `core:text/edit`. Rejected: its look (a baked bitmap atlas, its own `Style`) and its layout model
  (row-based containers and windows with retained ids) fight the modern theme and our screen-unit, Inter-font HUD; we
  already own working, tested widgets; and the only expensive new piece, the text field, stays small without
  selection or IME. Adopting it would mean two widget systems or rewriting the HUD.
- **raygui**: a C library (`system:raygui` on Linux, not shipped), with the same look problem and a third style
  system to theme.
- **Binding `/` and `?` as key codes (`.SLASH`, Shift+`.SLASH`)**: dead on non-US layouts. Binding Help to F1 only
  works everywhere but loses the discoverable `?`; the typed alias keeps both.
- **Field focus by "the field eats letters only"** (let Space, digits, Tab or the camera keys through): typing a
  query with a space, a digit or an "r" would also pause, move the camera or reset it.
- **Search in `ui`**: not reusable by the editor or the web, and not TDD.
- **A walk of unbounded length**: shows every connection, but a 10-step walk wastes the user's time; the limit is a
  named constant.

## Consequences
- New files: `src/ui/focus.odin` (routing), `src/ui/panel.odin` (panel and tabs), `src/ui/minimap.odin`,
  `src/core/search.odin`, `src/core/neighbourhood.odin`; `widgets.odin` grows the text field, chip, virtual list and
  tabs. The floating list of `hud.odin` goes away (the Position tab replaces it).
- **One expected test edit**, in #280: replacing `shift: bool` with the modifier set breaks `test_bindings_unique` and
  `test_action_for` (`src/ui/input_test.odin`), which read `.shift` and call `action_for(key, bool)`. They are adapted
  mechanically (shift → modifiers), keeping every assertion; `test_bindings_unique` then compares key + modifiers.
  `test_every_action_bound_once` stays unchanged. Any other edit to an existing test is an escalation.
- **The keymap has one source.** The hint line and the help overlay are generated from `BINDINGS`, `CAMERA_KEYS`,
  the typed aliases and the mouse table, so a new binding shows up without extra text; `MODERN_ONLY_ACTIONS` are left
  out without the modern path, as `hud_hints` does today.
- `poll_actions` disappears into the routing step; `viewer_apply` stays the single entry point for viewer state,
  for keys and mouse alike.
- No new dependency: raylib's 2D calls and the font we already embed.
- Phase 7 (wasm) keeps the same model: the routing and widgets are pure Odin over raylib input, which the web build
  also has. A browser binds some keys itself (Ctrl+F, F1): phase 7 decides whether to prevent the default or rely on
  the typed aliases.

## Amendment (#287), 2026-12-05
Three non-blocking findings of the second review of this ADR (#277), settled before the search field (#284) and
walks/history (#283) are implemented. The status stays Accepted.
- **Decision 3, clicks**: the field loses focus on a click outside the Search tab, not outside the field, so adding a
  chip or refinement does not turn the next typed letters into bindings (L, M, S). The mouse table row follows.
- **Decision 3, "not visible"**: "not shown" means panel collapsed or another tab; the help overlay does not count,
  which matches decision 3.1.
- **Decision 9, history back/forward during a walk** (Alt+←/→ and the History tab's entries and buttons): they cancel
  the walk or step without pushing. Counting them as "navigating" would push the arrival, truncate the forward entries
  and leave a forward jump with no target; completing the step instead would stop at a node that is in no entry and then
  jump anyway.
