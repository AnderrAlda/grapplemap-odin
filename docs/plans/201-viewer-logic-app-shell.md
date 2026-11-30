# Plan: #201 feat(ui): viewer logic, bindings, camera controls and app shell
Spec: docs/specs/phase-3-viewer.md (deliverable 8; "UX / behaviour", "Edge cases"); review points 1, 2, 3, 4, 7 of
https://github.com/AnderrAlda/grapplemap-odin/issues/5#issuecomment-7193375287; ADR 0007 (chaser, camera smoothing).

Two PRs (the spec marks D8 at risk of 400 lines), same worker, sequential: **PR 1** = `Viewer` logic and bindings
(`src/ui`, no raylib calls except the `KeyboardKey`/`MouseButton` enum types in `BINDINGS`); **PR 2** = app shell
(`src/main.odin`, `--show`, default DB, window, camera controls wired). PR 2 is branched from `main` after PR 1 merges.

## Pasos
### PR 1: `Viewer` logic (`src/ui/viewer.odin`, `src/ui/input.odin`, `src/ui/camera_control.odin`)
1. `Viewer` struct (no drawing, `ui` owns nothing of `render`'s GL): `node: core.Reoriented_Node` (current node),
   `shown_before: core.Reoriented_Node` (for `Esc`), `options: []core.Step` + `selected: int` (the transition list),
   `path: [1]core.Reoriented_Step` (owned by the `Viewer`; `Timed_Playback.path` borrows `path[:]`, so the `Viewer`
   is never copied while a step plays: documented, and `viewer_init` takes `^Viewer`), `playing: Maybe(core.Timed_Playback)`
   (nil = at rest on the node), `paused`, `speed_index` into `@(rodata) SPEEDS := []f64{0.25, 0.5, 1, 1.5, 2}` (default 1×),
   `loop` (default true), `mirror`, `swap`, `scrubbing`, `chaser: core.Position`, `chaser_valid: bool`.
2. **Selection** (review point 1, overriding the spec's `reverse = false` filter): `options` = node's `outgoing`, then every
   `incoming` step not already in `outgoing` (dedup by `Step` equality: removes the self-loop's duplicate). For a
   bidirectional edge `n→m` at `m`, this offers `{s, false}` (outgoing reverse is `{s,true}`, incoming is `{s,false}`):
   each entry played in its own direction. Built into a `[dynamic]Step` owned by the `Viewer` (`viewer_destroy` frees).
   `Tab`/`Shift+Tab` cycle with wrap; empty list (isolated node) → actions are no-ops.
3. `Action` enum and `viewer_apply(^Viewer, g, Action) -> core.Error`: `Next_Transition`, `Prev_Transition`, `Play_Selected`
   (`Enter`: `connect(g, node, options[selected])` → path, `timed_init(loop)`, `shown_before = node`), `Arrive` (`N`:
   only while a step is shown; `node = step_exit(g, path[0])`; rebuild options; back at rest; review point 2: never
   automatic at the end), `Back` (`Esc`: `node = shown_before`, at rest), `Toggle_Play` (`Space`; at the end with loop off
   it restarts: `timed_reset`), `Speed_Down`/`Speed_Up` (`[`/`]`, clamped to the ends of `SPEEDS`), `Toggle_Loop` (`L`,
   also sets `playing.loop`), `Toggle_Mirror` (`M`), `Toggle_Swap` (`S`). `Scrub_Begin`/`Scrub_To(t)`/`Scrub_End` are procs
   with a value (`viewer_scrub`), not keys: the HUD of #202 calls them; `Scrub_Begin` pauses.
4. `viewer_update(^Viewer, g, dt) -> core.Position`: target = `timed_at` (or the node's `reorient(r, position)` at rest)
   sampled **before** `timed_progress(dt · SPEEDS[speed_index])` (ADR 0007 order); paused or scrubbing → no progress and
   chaser bypassed (`chaser = target`); else `chaser = chase(chaser, target, dt)`; the first frame and every
   `Play_Selected`/`Arrive`/`Back` snap the chaser (`chaser_valid = false`), as the original starts the chaser at the
   first frame. Then `mirror` then `swap_players` on a copy: returns the shown position.
5. `viewer_init(^Viewer, g, start: core.Named_Entity) -> core.Error` (review point 4): `Entity_Node` → that node in its
   stored orientation (identity reorientation); `Step` → current node = the step's own start end (`from` if not
   `reverse`, else `to`) in its stored orientation, then `Play_Selected` of that step (so `Esc` returns to that node
   and `N` arrives at the other end). Empty graph → `Graph_Error{.Empty_Path}`-like value is not used: main never calls
   it without nodes (step 9).
6. `input.odin`: `Binding :: struct {key: rl.KeyboardKey, shift: bool, action: Action}` and
   `@(rodata) BINDINGS := []Binding{…}` with every key above; `action_for(key, shift) -> (Action, bool)` (pure, tested).
   `poll_actions(out: ^[dynamic]Action)` (the only raylib-calling proc in PR 1, not unit-tested: `IsKeyPressed`).
7. `camera_control.odin` (pure): `Camera_Input {drag: [2]f64, wheel: f64, keys: bit_set[Camera_Key]}` →
   `camera_apply(^render.Camera, Camera_Input, dt)`: drag at `CAMERA_DRAG_RATE :: 0.002` rad/px (`glfw_editor`), keys
   `←/→`, `↑/↓`, `Home/End` at named per-second rates (`CAMERA_KEY_YAW_RATE`, `CAMERA_KEY_PITCH_RATE`,
   `CAMERA_KEY_ZOOM_RATE`, from `glfw_playback`'s per-frame steps × 60 with the source line), wheel via
   `CAMERA_WHEEL_STEP`; distance clamped below at `CAMERA_MIN_DISTANCE` (named); `R` → `camera_reset` =
   `render.viewer_camera`'s orientation (review point 7: `VIEWER_ZOOM` added at runtime, already true in
   `render.viewer_camera`). Target smoothing: `camera_follow(^Camera, target, dt)` with `CAMERA_OFFSET_FACTOR` /
   `per_second_factor` (ADR 0007 d6; lives in `render/camera.odin` as the ADR says; added there if missing). `ui`
   imports `render` only for `Camera`, never draws.
8. `src/ui/CLAUDE.md`: file list and rules (Viewer not copied while playing; bindings only in `BINDINGS`).
   Changelog fragment.

### PR 2: app shell (`src/main.odin`)
9. `App_State` gains `graph`, `viewer`, `camera`, `show: string`. Start-up (review point 3): DB = `--load` or
   `reference/GrappleMap/GrappleMap.txt`. Without `--load` and the default unreadable: plain run → window with
   "no database: use --load <file>" and exit 0 (spec); with `--show` → exit 5 before any window (the entity cannot be
   resolved; same code as an unreadable `--load`). `--show <entity>` resolved with `core.named_entity` before the
   window; unknown → usage, exit 6. `--load` errors keep 4/5. `--headless` keeps phase 2 (no window with `--load`).
10. Window `1280×720`, flags `WINDOW_RESIZABLE | WINDOW_HIGHDPI | VSYNC_HINT | MSAA_4X_HINT`, `SetExitKey(.KEY_NULL)`,
    projection from `GetRenderWidth/Height`, zero size → skip drawing, keep the clock. Frame: `dt = GetFrameTime()`,
    poll actions → `viewer_apply`, camera input → `camera_apply`, `viewer_update` → `camera_follow(camera_offset_for(shown))`
    → `draw_scene` (white background, `.Quads`). Per-frame `free_all(context.temp_allocator)`; `--frames N` stops.
11. Root `CLAUDE.md` (`--show`, default DB, keys), `docs/architecture.md` (ui layer), changelog fragment, screenshots.

## Ficheros a tocar
PR 1: `src/ui/viewer.odin`, `src/ui/viewer_test.odin`, `src/ui/input.odin`, `src/ui/input_test.odin`,
`src/ui/camera_control.odin`, `src/ui/camera_control_test.odin`, `src/ui/CLAUDE.md`, maybe `src/render/camera.odin`
(+ test) for `CAMERA_OFFSET_FACTOR`/`camera_follow`, `changelog.d/`.
PR 2: `src/main.odin`, `src/main_test.odin`, `CLAUDE.md`, `docs/architecture.md`, `changelog.d/`.
No overlap with #216 (`src/render/image.odin`, `tools/golden`, `build.sh`, ADR 0006) except possibly
`src/render/camera.odin` in PR 1; if #216 touches it at merge time, `git merge origin/main`.

## Tests a escribir primero
Fixture graph built from a small `GrappleMap.txt` text in the test (as the `core` tests do): two nodes `A`, `B`, a
normal edge `A→B`, a bidirectional edge `B→A`, a self-loop on `A`, an isolated node.
- options: at `A` = outgoing then deduped incoming, in that order; the self-loop listed once; bidirectional gives
  both directions at both ends; isolated node → empty, `Tab`/`Enter` no-op.
- `Enter` + `viewer_update` with large `dt` reaches the end and holds/loops as `loop`; at the end the node does
  **not** change; `N` moves `node` to `step_exit` (bits equal to `core.step_exit`); `Esc` restores the previous node.
- `--show t<N>` init: current node = step's start end; `N` arrives at the other end; reversed step starts at `to`.
- speed: `]` beyond 2× stays 2×; `[` below 0.25× stays; `progress` receives `dt·speed` (checked via elapsed).
- paused / scrubbing: shown position == `timed_at` exactly (chaser bypassed); `viewer_scrub(t)` ↔ `timed_elapsed`.
- mirror/swap: shown == `swap_players(mirror(x))` of the unmirrored result; the playback state is untouched.
- `action_for`: every binding unique (no key+shift pair twice); `Shift+Tab` ≠ `Tab`; `Esc` bound.
- camera: drag of 100 px = 0.2 rad yaw; pitch clamped at `±PI/2`; distance never below `CAMERA_MIN_DISTANCE`;
  reset equals `render.viewer_camera`'s orientation; `camera_follow` with `dt = 0` leaves the offset unchanged.
- PR 2: `parse_args` for `--show` (missing value → usage), and `run_app` exits 6 for an unknown entity and 5 for
  `--show` with no DB (both before any window; `--load` of a fixture). Leak-free under the tracking allocator.

## Riesgos
- `Timed_Playback.path` is borrowed: a copied `Viewer` would dangle. Mitigation: `Viewer` only by pointer, a test
  that `playing.path` points into the `Viewer`.
- Point 1 changes the spec's selection rule (adds reversed bidirectional incoming steps). This was decided in the
  spec review; the plan applies it and says so in the PR.
- `glfw_playback`'s key steps must be read from `reference/GrappleMap/src/playback.cpp` (no guessing); if a rate has
  no original counterpart (wheel minimum) it is named and documented as ours.
- The app shell is not unit-testable beyond `parse_args`/`run_app` exit codes; checked by hand with screenshots
  (Linux, X11) and by #203's smoke test later.
- Size: PR 1 ≈ 350 lines with tests; if it goes over, `camera_control` moves to PR 2.

## Criterio de hecho
Both PRs: `./build.sh ci` green locally and in CI, tests above passing, zero leaks, `code-reviewer` without
blockers, docs/CLAUDE.md/changelog fragment. PR 2: screenshots of the window at rest, playing, mirrored and swapped;
`grapplemap --show t<N> --frames 600` runs leak-free; exit codes 0/4/5/6 as described.
