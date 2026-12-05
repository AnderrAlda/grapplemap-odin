# Plan: #283 feat(ui): walks, viewer_goto and history
Spec: docs/specs/phase-5-ux.md (deliverable 7; `src/ui/viewer.odin` "Walks", "Preview", "History"; "Edge cases":
target = current node, no path / > 4 steps, navigating during a walk, preview during playback, History; History
tab) · ADR 0009 (decision 9 and its amendment #287; d6 viewer vs shell actions; d10 keymap and mouse rows) · ADR
0007 (time-based) · review points of epic #7 (item 7) · #298 (leftovers of #287) · #302 item 2 (help rows)

Model: opus. Two PRs on one plan, as the spec allows (deliverable 7 splits as walks+preview / history):
- **PR 1 — walks and preview** (`changelog.d/283-ui-walks-history.md`), branch `feat/ui-walks`.
- **PR 2 — history** (`changelog.d/283-ui-walks-history-2.md`), branch `feat/ui-history`, from `main` after PR 1
  merges (the same worker continues: commit, push and open PR 2 when MAIN says PR 1 is merged; until then it stops
  after PR 1 is ready). `Closes #283` only in PR 2; PR 1 says `Refs #283`.

No UI caller of `viewer_goto` or the preview lands here: Search (#284) and the mini-map (#285) call them. They are
pure logic with tests; History (PR 2) is the first user-visible caller of the jump.

## Decisiones que fija este plan (dentro de lo que dejan el spec y el ADR)
1. **Automatic arrival** (epic #7 point): a walk arrives when `Timed_Playback` sets `at_end` (no `PAUSE_AFTER` wait:
   the end pose is the node's pose, so nothing visible changes; the history and options update at once). A pending
   target transition then starts at once, played as Enter plays it.
2. **`WALK_SPEEDUP :: 1.5`** (named, in `viewer.odin`), multiplies `SPEEDS[speed_index]` while a walk plays (not a
   single step, not a pending transition once it plays).
3. **A jump** (epic #7 point) resets only `node` (stored orientation), `options`/`selected`, `playing`, the walk
   state, `paused`, `scrubbing` and the chaser (`chaser_valid = false`, no glide). It keeps mirror, swap, speed,
   loop, style, theme, ghost and the history; it pushes (PR 2). `viewer_init` keeps doing `v^ = {...}` once.
4. **L during a walk** (epic #7 point) toggles `v.loop` but does not set `p.loop` while walking: a walk never loops.
5. **Interruptions drop the pending transition** (epic #7 point): N, Esc, a new `viewer_goto` and history
   back/forward clear it.
6. **Phase 3 keys are not "navigation"**: Tab/Shift+Tab/Enter keep their behaviour. Enter during a walk is today's
   Enter (plays the selected option of `v.node`, which during a walk is the walk's start node until a step
   arrives) — it ends the walk like a new play. Only `viewer_goto` (and in PR 2 the history) apply the
   "navigating during a walk" rule.
7. **Clicking the current History entry** (#298 point 1; ADR d9 vs spec "History" edge case): **at rest** it does
   nothing (spec); **during a walk or a step** it cancels it without pushing and returns to that entry's node, as
   the ADR says (the entry is the walk's start node, like Esc). PR 2 reconciles the two texts with one sentence in
   the spec's edge case. **This is the choice to confirm with this plan.**

## Pasos — PR 1 (walks and preview)
1. **State** (`src/ui/viewer.odin`):
   - `WALK_MAX_STEPS :: 4`; `path: [WALK_MAX_STEPS]core.Reoriented_Step` plus `path_len: int`; the playback borrows
     `path[:path_len]` (keep the "used only by pointer" comment).
   - `walking: bool` (the playback is a walk: no loop, auto-arrival, speed-up) and
     `pending: Maybe(core.Step)` (a target transition to play on arrival).
   - `preview: Maybe(core.Named_Entity)` and its own playback state for a previewed transition (a separate
     one-step `[1]Reoriented_Step` + `Maybe(Timed_Playback)`, looping at the current speed), so the live playback,
     chaser and history are untouched.
2. **`play`** writes `path[0]`, `path_len = 1`, `walking = false`. **`.Arrive`** uses the current step,
   `p.path[p.i]` (ADR d9), drops the rest of the walk and `pending`. `.Back` also clears `walking`/`pending`.
3. **`viewer_goto(v, g, target: core.Named_Entity) -> core.Error`** (spec):
   - if a walk or a step is playing, first complete the current step as N does (arrival pushed in PR 2), then go
     on from there;
   - node target: equal to `v.node.node` → nothing; else `core.shortest_steps(g, v.node.node, target,
     WALK_MAX_STEPS, context.temp_allocator)`: `ok` → walk (`connect` each step from the running reoriented node
     into `path`, `timed_init(..., loop = false)`, `walking = true`, `shown_before` = start node); not `ok` → jump;
   - step target: its start node (`step_ends`) is reached as above with `pending = step`; if that start node is the
     current node, it just plays (Enter behaviour, selected in `options`).
4. **Per frame** (`viewer_update`): while `walking`, progress at `SPEEDS[i] * WALK_SPEEDUP`; when `at_end` →
   arrive at the last step's exit (rebuild options), then play `pending` if set. **HUD** (`src/ui/hud.odin`): the
   slider and caption use the active playback's `p.path` and the current step `p.path[p.i]` instead of
   `v.path[:]`/`v.path[0]` (with one step this is today's behaviour).
5. **Preview**: `viewer_set_preview(v, g, target: Maybe(core.Named_Entity)) -> core.Error`; `viewer_update` returns
   the preview's pose while set (node: stored pose; step: its own looping playback) and keeps advancing the live
   state underneath; clearing it shows the live state again (chaser reset to avoid a glide back is **not** done: the
   chaser keeps tracking the live target underneath — state it in a comment and test it).
6. Tests first (`src/ui/viewer_test.odin`, real fixtures already used there or a hand-made graph): walk of 1, 2 and
   4 steps; 5 steps → jump; unreachable → jump; target = current → nothing; jump keeps mirror/swap/speed/loop/style
   and resets the chaser; transition target at the current node plays; transition target 2 steps away walks then
   plays it on arrival; auto-arrival despite `loop = true` and L during a walk; N mid-walk arrives at the end of the
   current step and drops `pending`; Esc mid-walk returns to the start node; `viewer_goto` mid-walk completes the
   current step and walks on from there; speed-up applied only to walks; preview of a node and of a step, cleared →
   live state continued underneath (time advanced, node unchanged). Existing tests stay untouched.

## Pasos — PR 2 (history)
1. **`History {entries: [dynamic]core.Reoriented_Node, cursor: int}`** in `Viewer`, `HISTORY_MAX :: 200`;
   `viewer_init` pushes the start node; `viewer_destroy` frees it. Push on N, auto-arrival and jump; a push
   truncates the forward entries; past the cap the oldest is dropped (cursor adjusted).
2. **`History_Back`/`History_Forward`** in `viewer_apply` (drop the `// … wired in #283` comment): at either end do
   nothing (a walk or step goes on); else cancel any walk/step **without completing or pushing**, drop `pending`,
   move the cursor and jump to that entry's reoriented node (no push). `viewer_history_jump(v, g, index)` for the
   History tab, same rules plus decision 7 (current entry: nothing at rest, cancel and return during a walk/step).
3. **History tab** (`src/ui/panel.odin`): `Panel_Tab.History`; rows newest first, `(anonymous)` for nodes without
   a description line (spec "Anonymous nodes"), cursor marked; click → `viewer_history_jump`; ←/→ buttons →
   `History_Back`/`History_Forward`; pure layout/content/update as the Position tab, tested in `panel_test.odin`.
4. **Help** (`src/ui/help.odin`): Alt+←/→ now work — if #302's marking of not-yet-working rows landed, unmark
   them; else nothing to do. Ctrl+F stays for #284.
5. **Docs** (closes #298): spec "History" edge case per decision 7; spec "Help overlay open" sentence per ADR d3.1
   (#298 point 2); ADR d9 names the History tab's ←/→ buttons (#298 point 3); rewrap only the lines #298 lists.
   Root `CLAUDE.md` keys (Alt+←/→, History tab), `src/ui/CLAUDE.md`, `docs/architecture.md` if it lists viewer
   state. Screenshot of the History tab in `docs/screenshots/phase-5/` (`--actions` in debug, Xvfb).
6. Tests first: push/truncate/cap/cursor; back/forward at the ends; back during a walk does not push and keeps
   the forward entries (ADR d9 example A→E: Alt+← goes to the entry before A); decision 7 both cases; History tab
   rows, order and click.

## Ficheros a tocar
PR 1: `src/ui/viewer.odin`, `src/ui/viewer_test.odin`, `src/ui/hud.odin` (path slice), `src/ui/CLAUDE.md`,
`changelog.d/283-ui-walks-history.md`, this plan. PR 2: `src/ui/viewer.odin`, `src/ui/viewer_test.odin`,
`src/ui/panel.odin`, `src/ui/panel_test.odin`, `src/ui/help.odin` (maybe), `src/viewer_app.odin` (only if the panel
needs a new call), `CLAUDE.md`, `src/ui/CLAUDE.md`, `docs/specs/phase-5-ux.md`, `docs/adr/0009-ui-approach.md`,
`docs/screenshots/phase-5/`, `changelog.d/283-ui-walks-history-2.md`. Not touched: `src/core` (uses
`shortest_steps`, `connect`, `step_ends`, `timed_*` as they are), `reference/`, golden images, `.github/`.

## Riesgos
- `playing.path` borrows `v.path`: a `Viewer` copy dangles (already documented); the preview's own path has the
  same rule.
- Reorientation across a walk: each step is `connect`ed from the previous step's `step_exit`, never from stored
  orientations, or the figure snaps between steps. Test that consecutive steps' end/start poses match.
- 400-line limit per PR: PR 1 is the riskier; if it passes, move the preview to PR 2 (say so in the PR).
- If `shortest_steps`'s tie order or the spec's arrival rules turn out to conflict with the ADR: stop and escalate.

## Criterio de hecho
PR 1: `viewer_goto` walks ≤ 4 steps or jumps, arrives on its own, plays a pending transition, preview works; PR 2:
history with Alt+←/→ and the History tab, #298 closed; only new tests (no existing one edited); zero leaks;
`./build.sh ci`, smoke and CI green on each PR; `code-reviewer` (opus) without blockers; screenshot in PR 2.
