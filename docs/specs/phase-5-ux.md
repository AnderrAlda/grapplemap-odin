# Spec: Phase 5 — UX

Epic: #7 · Milestone: "Fase 5: UX" · Date: 2026-12-04

## Goal
Phase 5 turns the viewer from "step through the current node's transitions" into a tool for exploring the whole graph.

1. **Collapsible left panel** with three tabs:
   - **Search**: instant search as you type, with tag chips. It replaces nothing that exists today.
   - **Position**: lists of "you come from" and "you can go to". It replaces the floating transition list.
   - **History**: the nodes visited, browser-like.
2. **Search** by text and by tags (include/exclude), with refinements that show counts. It follows the original's
   `search.js` rules, with two named divergences. The logic lives in `core` and is built with TDD.
3. **Walking navigation**: choosing a node or transition that is not adjacent plays the shortest path to it, up to
   4 steps. Past that, the viewer jumps there. This is the original's hover-to-walk, extended to any target.
4. **Graph mini-map**: the neighbourhood two steps out, taps excluded (the original's `nodes_around(…, 2, true)`), in a
   deterministic force-directed layout. Clicking a node walks there.
5. **History** with back/forward (Alt+←/Alt+→), camera presets (1–4 = N/E/S/W, 5 = top-down), and a help overlay (F1 or a typed `?`)
   generated from the bindings.
6. **ADR 0009**: the UI approach. Hand-drawn widgets, the focus model, and logic kept separate from drawing.

This list refines the epic's acceptance criteria (#7). Once this spec is merged, MAIN rewrites the body of #7 with it
and links the phase-5 issues.

## Scope, files and interfaces
The interfaces are illustrative, not a final API: each issue's plan fixes the names. The rules don't change:
- `core` imports nothing from `render` or `ui`, and stays TDD.
- `render` only reads `core`.
- `ui` logic stays separate from drawing, and is unit-tested without a window (`src/ui/CLAUDE.md`).

### `core` (TDD)
**`src/core/search.odin`** (new). This is the original's search (`docs/original.md` §8.2), built on an index:
- `Search_Index`: built once after `load_graph`, in its own allocator. It holds:
  - per named node: its lower-cased description lines, and its tags as ids into a sorted, unique tag table;
  - per edge: the same, plus the tag ids of its two end nodes.
- `search_index_build(g, allocator) -> (Search_Index, Error)` and `search_index_destroy`.
- `Search_Query`: `{text: string, include, exclude: []Tag_Id}`.
- `search(idx, q, allocator) -> (nodes: []int, steps: []int)`: indices in file order.
- `refinements(idx, q, results, allocator) -> []Refinement`. A `Refinement` is
  `{tag, keep_nodes, keep_steps, drop_nodes, drop_steps}`. Only tags that split the current result are returned
  (`src/search.js:495-520`).
- **Matching rules**:
  - A node matches when every included tag is present, every excluded tag is absent, and every substring of `text`
    (split on spaces) occurs in some description line or some tag.
  - An edge matches under the same rules. A tag counts for an edge if the edge has it, **or both its end nodes have
    it** (`trans_kinda_has_tag`).
- **Lower-casing** ports JS `toLowerCase()` (`src/search.js:310,757-763`, which is Unicode-aware) as per-rune lowering
  with `core:unicode`. It differs only in the multi-rune special cases (e.g. `İ`), which a test names.
- **Two divergences from the original**, each with its own test and a line in `src/core/CLAUDE.md`:
  - empty substrings are ignored, so a trailing space no longer matches everything;
  - `search` skips anonymous nodes. The original lists them (`desc_lines = "?"`, `src/gm.js:570-594`) only until the text
    box is first edited: `substrs` starts as `[]` (`src/search.js:267`), and from then on an empty box gives `[""]`
    (`on_substrs`, `src/search.js:757-762`), which no empty description matches (`src/search.js:296-298`). Ours never returns them as position results. They are still reachable from the Position
    tab, the mini-map and walks.

**`src/core/neighbourhood.odin`** (new):
- `nodes_around(g, nodes, depth, no_tap, allocator) -> []int` ports `nodes_around` (`src/graph_util.cpp:212-230`), with
  `connected`/`is_tap` (`:166-195`). Like the original, it returns only the **added** nodes, not the seeds, so the
  mini-map adds the centre node itself. A tap is a sequence whose first description line is `tap`. The original reads
  `description.front()` even when the description is empty (UB); ours treats an empty description as not a tap.
- `shortest_steps(g, from, to: int, max_steps, allocator) -> (steps: []Step, ok: bool)` is a BFS over each node's
  **`outgoing`** steps. `outgoing` already holds the reverses of bidirectional edges (`{s, true}` when `to == n`).
  `incoming` steps are not followed: their exit is the node itself (`step_exit`), so they never lead anywhere else.
  Ties are broken by `outgoing` order, so the result is deterministic.
  - The original has no such function. Its tests are property tests (each step connects to the next; no path is
    shorter) plus hand-made graphs.

### `ui`
**`src/ui/widgets.odin`** gains the widgets below. Each one is pure logic plus `draw_*`, with tests:
- **Text field**:
  - editing: UTF-8 insert at the cursor, Backspace/Delete, Left/Right, Home/End, Ctrl+Backspace (one word), and
    Ctrl+V (clipboard, which the shell passes in);
  - **no selection and no IME**;
  - input arrives as a `Text_Input` (runes and edit keys) that the shell fills once per frame.
- **Chip**: a label, an include/exclude style, and an `×` button.
- **Virtualised scroll list**: only the visible rows are laid out and drawn (over 2000 rows with an empty query).
  Hover, click, double-click and the selected row work as today.
- **Tabs** and the **panel** frame.

**`src/ui/input.odin`**:
- `Binding` gains a modifier set (`{shift, ctrl, alt}`) in place of `shift: bool`.
- New actions, **one binding each** in `BINDINGS`:
  - `Toggle_Panel` (**P**);
  - `Focus_Search` (**Ctrl+F**);
  - `History_Back` / `History_Forward` (**Alt+←** / **Alt+→**);
  - `Camera_Preset_N/E/S/W/Top` (**1–5**);
  - `Toggle_Help` (**F1**).
- **Typed aliases**: `/` (Focus_Search) and `?` (Toggle_Help) are recognised as **characters** from `GetCharPressed`
  in the routing step, outside `BINDINGS`. Key codes are US-layout physical keys: on a Spanish layout, `/` is Shift+7
  and `?` is Shift+', so a `.SLASH` binding would never fire there. Characters work on any layout.
  - The help overlay lists the aliases next to the keys.
- `test_every_action_bound_once` (`src/ui/input_test.odin`) stays as it is.
- **One expected test edit** (item 4, covered by approving its plan): replacing `shift: bool` with a modifier set breaks
  `test_bindings_unique` and `test_action_for`, which read `.shift` and call `action_for(key, bool)`. Item 4 adapts them
  mechanically (shift → modifiers) and keeps every assertion. `test_bindings_unique` then compares key + modifiers;
  no duplicate test is added.
- `ACTION_NAMES` gets an entry for each new action (`CtrlF`, `AltLeft`, `AltRight`, `P`, `1`–`5`, `F1`), as `--actions`
  needs. `ACTION_HINTS` (`src/ui/hud.odin`) gets one too: both are `[Action]string`, so the compiler requires it.
- **Viewer actions and shell actions are separate.** `Toggle_Panel`, `Focus_Search`, `Camera_Preset_*` and `Toggle_Help`
  are not `Viewer` state. The routing step hands them to the panel, camera or HUD, and `viewer_apply`'s exhaustive
  `switch` gets an explicit no-op case for them. The plan for item 4 may instead split them into their own enum.
- When Alt is held, the arrow keys don't orbit the camera.

**`src/ui/focus.odin`** (new, or part of `hud.odin` if it stays small). Keys are routed to exactly one owner per frame:
- **Search field focused**: every key goes to the field except these:
  - Esc leaves the field and keeps the query;
  - Enter navigates to the selected result;
  - ↑/↓ move the result selection.
  
  Ctrl+V and Ctrl+Backspace go to the field. The other Ctrl/Alt bindings (Ctrl+F, Alt+←/→) still fire. The
  single-letter, digit and typed `/` `?` bindings do nothing while the field has focus. The **camera keys** do nothing
  either: `poll_camera_keys` (arrows, Home/End) and **R** are gated, because the field uses Left/Right/Home/End and
  typing "r" must not reset the camera.
- **Help overlay open**: Esc, `?` or F1 close it. Other keys work as usual, except that a focused field receives no
  text or edit keys while the overlay covers it (ADR 0009 decision 3.1).
- **Otherwise**: `BINDINGS`, as today. Esc keeps its phase 3 meaning, "back".
- This is pure logic with tests. `poll_actions` gives way to a routing step that the shell calls.

**`src/ui/viewer.odin`**:
- **Walks**: `path` grows from `[1]Reoriented_Step` to up to `WALK_MAX_STEPS = 4` steps, played by the existing
  `Timed_Playback` (it already takes a multi-step path).
  - `viewer_goto(v, g, target: core.Named_Entity)`:
    - a target at the current node does nothing;
    - an adjacent target, or one reachable within `WALK_MAX_STEPS` (`shortest_steps`), is walked;
    - an unreachable or farther target is jumped to, with the same state as `viewer_init`;
    - a transition target goes to its start node first (a walk within the limit, or a jump). On arrival it is
      selected and played as Enter plays it (`--show t<N>` behaviour). The transition itself is not part of the walk,
      so `path` stays `[WALK_MAX_STEPS]`.
  - **Walks versus single steps.** Today a step never arrives on its own: it loops (`loop = true` by default), and
    only N (`.Arrive`) or Esc change `v.node`. That stays true for a **single step played with Enter**: it follows
    `loop`, and it arrives only on N.
    - A **walk ignores `loop`**. Its steps play in a chain, and when `Timed_Playback` reaches its end the viewer
      **arrives automatically** at the last node.
    - `.Arrive` (N) during a walk arrives at the end of the **current** step (`path[i]` of the playback, not
      `path[0]`) and drops the rest of the walk.
  - While a walk plays, its steps run at the current speed × `WALK_SPEEDUP`, a named constant set by the plan. The
    original's queue speed-up (`(n−10)/2` past 10 queued **segments**) is not ported.
- **Preview**: `preview: Maybe(core.Named_Entity)` sets what is drawn without navigating.
  - A node shows its stored pose.
  - A transition loops at the current speed.
  - Clearing the preview restores the drawn state. Playback, chaser and history underneath are untouched.
- **History**: `History {entries: [dynamic]Reoriented_Node, cursor: int}`, capped at `HISTORY_MAX = 200` (the oldest entry
  is dropped).
  - `viewer_init` pushes the start node, so back can always return to it.
  - Every arrival at a node pushes an entry: N, the automatic arrival at the end of a walk, and a jump. A push
    truncates any forward entries. A single step looping does not push; it pushes when N arrives.
  - Back and forward move the cursor and **jump**, with no walk and no push.
  - Esc ("back") does not touch the history.

**`src/ui/panel.odin`** (new): the panel layout and the three tabs.
- `panel_layout(screen_w, screen_h, open) -> Panel_Layout` is pure. The panel is `PANEL_WIDTH` wide on the left. When it
  is open, the scene keeps the rest of the window.
  - The shell does this with a viewport and that rectangle's aspect when it calls the render paths.
  - `render` is untouched. The modern path already respects the viewport. The reference path's `glClear` clears the
    whole framebuffer, which is harmless because the panel is drawn on top.
- **Search tab**, from top to bottom:
  - the field;
  - the include chips, then the exclude chips (`−tag`);
  - a refinement dropdown that lists tag, `+n/+m` and `−n/−m`. Clicking `+` adds an include chip and `−` adds an
    exclude chip;
  - two result sections, "Positions (n)" and "Transitions (n)". Each row reads `p<N> description` or
    `t<N> description`, with its tags as small chips that you can't click.
  
  Results react to hover and keys:
  - hovering a row, or selecting it with ↑/↓, previews it;
  - clicking a row, or pressing Enter, calls `viewer_goto`.
  
  Search runs again only when the query changes, never every frame.
- **Position tab**, from top to bottom:
  - the description (all lines);
  - the tags (plain text);
  - **"You come from"** (`incoming`), one row per step, `source ← t<N> description`;
  - **"You can go to"** (`outgoing`), one row per step, `t<N> description → target`.
  
  The rows behave like today's floating list. Tab/Shift+Tab cycle the same option order and highlight the row in
  whichever list holds it, click selects, and double-click plays. The floating list in `hud.odin` is removed.
- **History tab**: the entries, newest first, with the cursor marked. Clicking an entry jumps there, like back/forward.
  A row also has ←/→ buttons.

**`src/ui/minimap.odin`** (new):
- The current node plus its neighbourhood, `nodes_around({node}, 2, no_tap = true)`, drawn bottom-right in
  `MINIMAP_SIZE`.
- **Layout**: a force-directed layout in `f64` with a fixed seed (derived from the node index) and a fixed number of
  iterations. It is deterministic, and it is computed when the centre node changes, not every frame. The current node is
  pinned at the centre.
- Edges are drawn as lines with an arrowhead. The current node, the walk in progress and the hovered node are
  highlighted. Hovering a node shows its description; clicking it calls `viewer_goto`.
- Tests:
  - determinism (same input, same output);
  - all nodes inside the box;
  - no two nodes closer than `MINIMAP_MIN_GAP` on DB neighbourhoods (a property test over a fixture graph);
  - picking a node from a point.

**`src/ui/camera_control.odin`** and **`src/render/camera.odin`**:
- `Camera_Preset` sets a target yaw/pitch:
  - N/E/S/W use the same **world-space** yaw as `image_camera` for `--image --heading`. `--image` draws the position
    in canonical orientation and the viewer draws the reoriented node, so the side shown matches the image only for a
    node already in canonical orientation;
  - Top is pitch ≈ 90° minus a margin, so the view stays clear of gimbal lock.
- The camera eases to the target over `CAMERA_PRESET_SECONDS`, time-based like ADR 0007. Dragging the mouse cancels
  the easing. R still resets.

**`src/ui/hud.odin`**:
- The bottom bar stays as it is.
- The hint line shrinks to the essentials plus `F1/? help`.
- The **help overlay** is a centred panel that lists every binding by group (navigation, playback, view, camera,
  mouse). It is generated from `BINDINGS`, `CAMERA_KEYS` and the mouse table, so a new binding shows up with no extra
  text. `MODERN_ONLY_ACTIONS` are left out without the modern path, as `hud_hints` already does.

**`src/viewer_app.odin`**:
- It builds the `Search_Index` after the load and owns it.
- Per frame it fills `Text_Input` from `GetCharPressed` and the edit keys, routes the keys (`focus`), and calls panel,
  minimap and HUD update before `viewer_update`.
- The camera ignores drag and wheel over the panel or the minimap (it extends `hud_captures_mouse`).

### Docs and ADR
- **`docs/adr/0009-ui-approach.md`** records these decisions:
  - hand-drawn widgets, not raygui or microui;
  - immediate-mode, with pure layout and update plus separate draw;
  - the focus model;
  - no text selection or IME;
  - search in `core`;
  - walk versus jump.
  
  The `vendor:microui` option (pure Odin, ships with the pinned compiler) is recorded as the alternative and why it was
  rejected.
- `docs/architecture.md`: new files, data flow per frame, the `Search_Index` lifetime.
- `CLAUDE.md`: the new keys. `src/core/CLAUDE.md` and `src/ui/CLAUDE.md` list the new files.
- `docs/screenshots/phase-5/`, plus `changelog.d/` fragments in each PR.

### Deliverables (proposed issues, each PR < 400 lines)
| # | Issue | Area | Model | Depends on |
|---|---|---|---|---|
| 1 | ADR 0009 UI approach + final keymap (docs; plan escalation) | ui | opus | – |
| 2 | `core` search: `Search_Index`, `search`, `refinements` (TDD, real-DB checks in `fidelity` style: counts for a few known queries) | core | opus | – |
| 3 | `core` neighbourhood: `nodes_around`, `shortest_steps` (TDD) | core | sonnet | – |
| 4 | Widgets and input: text field, chips, virtual list, tabs; `Binding` modifiers; key focus routing with typed aliases and camera-key gating; new actions bound (no-ops until wired) | ui | opus | 1 |
| 5 | Panel shell + Position tab (replaces the floating list), `P` toggle, viewport, mouse capture | ui | sonnet | 4 |
| 6 | Camera presets 1–5 + help overlay F1/`?`, shorter hint line | ui, render | sonnet | 5 |
| 7 | Walks + history: multi-step `path`, `viewer_goto`, automatic arrival, preview, `History`, Alt+←/→, History tab | ui | opus | 3, 6 |
| 8 | Search tab: field, chips, refinements, results, preview, Enter/click → `viewer_goto` | ui | opus | 2, 7 |
| 9 | Mini-map: force layout, draw, hover/click → `viewer_goto` | ui | opus | 3, 7 |
| 10 | Smoke additions, UI timing, docs, screenshots/GIF, epic #7 closing | infra | sonnet | 8, 9 |

Order: {1, 2, 3} → 4 → 5 → 6 → 7 → {8, 9} → 10.
- Items 5, 6 and 7 run one after another because they all touch `hud.odin`, `viewer_app.odin` or `panel.odin`.
- Items 8 and 9 share only `viewer_app.odin`'s per-frame calls. If `/orchestrate` can't keep their files apart, they
  run one after the other.
- Items 4 and 7 are at risk of the 400-line limit. They split as widgets / input+focus, and as walks+preview /
  history.

## Out of scope
- Thumbnails or clips of the results, and pre-rendered views (the original's PNG/MP4 store).
- Persistence between sessions, and state in a URL. `--show` stays the "link". URLs come with wasm (phase 7).
- Clickable tags in the Position tab, and the top/bottom tint and grouping of `mkpospages`.
- First-person and per-player views (§7.5), auto-orbit, and user-remappable keys.
- The full graph as a zoomable map. The mini-map is the 2-step neighbourhood only.
- Fuzzy or ranked search, a search syntax beyond the original's, and search over `properties`.
- Text selection, IME, and undo in the text field.
- The composer: multi-step drills chosen by the user, random drill, info mode.
- Editing anything (phase 6), themes from a file, and wasm (phase 7).
- Any change to `reference/GrappleMap`, `tests/golden/`, or the render paths beyond what the camera presets need.
- The Backlog's tech-debt issues (#271 and the others).

## UX / behaviour
- **Start-up**: the panel opens on the Position tab for the `--show` node (or node 0). The mini-map shows bottom-right.
  `--show t<N>` still plays at start.
- **P** collapses and expands the panel. The scene and the bottom bar use the freed width.
- **Ctrl+F** or a typed **`/`** opens the panel if it is collapsed, switches to Search and focuses the field. Typing filters
  on every keystroke. **Esc** leaves the field, and a second Esc is "back" as today.
- **Results**: moving through the results with ↑/↓, or hovering a row, previews it in the scene; the camera follows as
  today. **Enter** or a click goes there: it walks when the target is within 4 steps and jumps otherwise. The panel
  then switches to Position.
- **Position tab**: "You can go to" is today's option list. Tab, Enter, N and double-click keep working, and Enter plays
  the selected row whichever list holds it.
- **Mini-map**: hovering shows the description, and clicking walks there. While a walk plays, the mini-map highlights
  its path, and it re-centres on arrival.
- **History**: **Alt+←/Alt+→** and the tab's buttons jump instantly.
- **Camera**:
  - **1–4** turn to N/E/S/W and **5** to the top-down view, easing over `CAMERA_PRESET_SECONDS`;
  - **R** resets;
  - a mouse drag takes over at once.
- **F1** or a typed **?** opens the help overlay, and it closes the same way or with Esc.
- **Mirror, swap, theme and ghost** are unchanged. They are view transforms and do not affect the lists or the
  mini-map.

## Edge cases
- **Typing while focused**: no binding fires. That includes digits, `/`, `?`, M, S, R, the arrows and Space (Space
  types a space). Ctrl+V and Ctrl+Backspace edit the field. The other Ctrl/Alt bindings (Ctrl+F, Alt+←/→) still fire.
- **Keyboard layouts**: bindings are physical US-layout key codes (raylib/GLFW). P, digits, F1, Ctrl+F and Alt+arrows
  are in the same place on common layouts. `/` and `?` are read as typed characters, so they work on any layout.
- **Characters outside the font atlas**: the atlas is built from the DB's characters plus ASCII. A typed rune outside
  it is drawn as the fallback glyph, and matching still uses the real rune.
- **Empty query**: the results list every named position and every transition, virtualised. With no results, the list
  shows "No results" and the chips can still be removed.
- **A tag both included and excluded**: adding a chip of the opposite kind replaces the existing one.
- **Anonymous nodes**: they have no row in Search. In Position, the mini-map and History they are shown as `(anonymous)`
  with their index.
- **Target equals the current node**: nothing happens. A target transition that starts at the current node plays it.
- **Mini-map node reachable only against edge direction**: the neighbourhood ignores direction, but walks follow
  `outgoing`, so clicking such a node jumps.
- **No path, or a path over 4 steps**: the viewer jumps. A jump resets the chaser like `viewer_init`, so the figure
  does not glide across the mat.
- **Navigating during a walk or a step** (history back/forward excepted: they cancel it without pushing and jump, ADR
  0009 decision 9): the current step completes at once (as **N** does: the end of the current step, not of the walk),
  its arrival is pushed to the history, and the new navigation starts from there. Esc during a walk returns to the
  walk's start node.
- **Preview during playback**: the preview replaces what is drawn and playback state underneath continues. Leaving the
  preview (the mouse leaves the row, the field loses focus, Esc) shows the live state again.
- **History**: at either end, back or forward does nothing. Past `HISTORY_MAX` the oldest entry is dropped. A jump from
  history to the current entry does nothing at rest; during a walk or a step it cancels it and returns to that entry,
  usually the node the playback started from (ADR 0009 decision 9; plan #283 decision 7). Esc does not move the
  cursor, so after Esc the current entry is still the node Esc went back from.
- **Mini-map with a large neighbourhood**: there is no cut-off like the original's "≤ 30 nodes". Node labels are shown
  only on hover; the plan measures the largest DB neighbourhood and sets the layout's iteration budget so the relayout
  stays under `MINIMAP_LAYOUT_BUDGET_MS`.
- **A node with no neighbours**: the mini-map shows it alone.
- **Small window**: when `screen_w − PANEL_WIDTH < SCENE_MIN_WIDTH` the panel overlays the scene instead of narrowing
  it. The mini-map hides below `MINIMAP_MIN_SCREEN`.
- **HiDPI and resizing**: everything is in screen units, as the HUD is.
- **Long descriptions**: they are ellipsised in rows, with the full text as a tooltip. Descriptions in the Position tab
  wrap.
- **Reference render path, or no modern path**: the panel, the mini-map and the presets all work. Only V, T and G
  depend on the modern path, as today.
- **No DB loaded** (the "no database" window): no panel and no mini-map, as today.

## Decisions and trade-offs
- **Hand-drawn widgets over `vendor:microui`.**
  - microui is pure Odin and ships with the pinned compiler, so it would cost no build complexity.
  - Its look and layout model fight the modern theme, though, and we already own widgets that work.
  - The expensive new piece is the text field, and without selection or IME it stays small.
  - This is recorded in ADR 0009.
- **Search in `core`, with TDD.** It is graph logic with rules taken from the original, it needs no raylib, and the
  editor (phase 6) and the web (phase 7) reuse it.
  - A prebuilt index keeps each keystroke cheap (about 2,100 entries, done in well under a millisecond), and search
    runs again only when the query changes.
- **The original's rules plus two divergences** (empty substrings ignored, anonymous nodes skipped), rather than
  matching the original bit for bit. Lower-casing is a port of `toLowerCase`, not a divergence. These are UX behaviours, not data fidelity: ADR 0003 does not apply, and each divergence is named in a
  test and in `src/core/CLAUDE.md`.
- **Walk up to 4 steps, jump beyond.** Walking shows how positions connect, which is the original's best UX idea.
  Long walks waste time, so the limit is a named constant.
- **History jumps, Esc keeps its meaning.** Browser back/forward is familiar, and it does not change phase 3's keys.
- **A 2-step neighbourhood in a force layout.** It is the original position page's view and gives enough context. A
  fixed seed and a fixed iteration count make it deterministic and testable. A precomputed whole-graph map would be a
  bigger project.
- **One left panel with tabs** keeps the most room for the scene at 1280×720. The floating list goes away because the
  Position tab replaces it.
- **No persistence**: it avoids picking a config location and file format now, and phase 7 brings URLs.
- **Escalations in this phase**:
  - ADR 0009 (plan, item 1);
  - a CI workflow edit, only if the smoke additions need one;
  - the one expected test edit: item 4 adapts `test_bindings_unique` and `test_action_for` from `shift` to modifiers,
    keeping every assertion. Any other change to an existing test (e.g. `test_every_action_bound_once`) is an
    escalation of its own;
  - any change to the bindings of phases 3 and 4 beyond adding modifiers.

## End-to-end verification
1. `./build.sh ci` is green locally and in CI, with zero leaks under the tracking allocator and ASan in tests.
2. `./build.sh test` covers these, all without a window:
   - `core` search on hand-made graphs:
     - include, exclude and substring tags;
     - `trans_kinda_has_tag`;
     - the empty-substring divergence, and non-ASCII lower-casing (including a named multi-rune case);
     - refinements and their counts;
     - anonymous nodes excluded.
   - `core` search on the real DB (the `fidelity` package): result counts for a few fixed queries. The plan computes
     the expected counts by hand from the rules and states them in the test.
   - `nodes_around` against hand-made graphs with taps, an empty description, and seeds left out of the result.
   - `shortest_steps`: properties, the tie order, and one-way edges never walked backwards.
   - `ui`:
     - text field editing, including multi-byte runes;
     - focus routing (no binding fires while focused);
     - every `Action` bound exactly once (`test_every_action_bound_once`, unchanged), and no two bindings sharing
       key + modifiers (`test_bindings_unique`, adapted to modifiers);
     - the typed `/` and `?` aliases, and camera keys gated while focused;
     - `viewer_goto`: walk, jump, transition target, interruption, automatic arrival despite `loop`, N mid-walk;
     - preview restore;
     - history push, truncation, cap, back and forward;
     - panel layout at small sizes;
     - minimap layout determinism and picking;
     - camera preset easing;
     - the help overlay containing every binding.
3. `./build.sh test-golden` passes **unchanged**.
4. `./build.sh smoke` exits 0 with the new runs:
   - `--show p96 --actions P,P,CtrlF --frames 30`, which shows the panel toggling and focus;
   - a run with `--actions 1,5,F1 --frames 30`;
   - the existing runs.
   
   `--actions` gains the new names. Typing is covered by unit tests, not by the smoke.
5. `./build.sh bench-render` shows no regression in the scene. It does not draw the UI, so item 10 measures the UI
   separately: in a debug run of the viewer on the real DB, it times panel + mini-map update and draw on the CPU per
   frame (p95 over the run, with the empty query listing every row). The target is < 1 ms. The numbers go in the PR.
6. By hand with `./build/grapplemap-debug` on the real DB:
   - search "guard" and add or remove chips;
   - preview with ↑/↓;
   - Enter on a result 3 steps away (it walks) and on one far away (it jumps);
   - Alt+← / Alt+→;
   - click on the mini-map;
   - P collapses the panel;
   - presets 1–5;
   - `?`;
   - a window resized down to the overlay mode, and HiDPI.
7. Screenshots and a GIF (search → walk → history) in `docs/screenshots/phase-5/` and in the PRs. Epic #7 has every box
   ticked and linked to its PR.
