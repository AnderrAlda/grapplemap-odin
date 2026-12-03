# Plan: #239 test(bench): render bench for both paths
Spec: docs/specs/phase-4-modern-look.md (deliverable 7; "Scope" → package `bench_render` (`bench/render/render.odin`),
`build.sh` `bench-render`; "Edge cases" → performance budget; "Decisions" → separate render bench; "End-to-end
verification" 5) · review points: #6 comment 7311664551 · `bench/load.odin` (package `bench`, its `main`),
`build.sh` (`cmd_bench`, `cmd_check`), `src/viewer_app.odin` (window flags: MSAA 4×, how a transition is played),
`src/render/modern.odin` (`modern_init`, `modern_draw_scene(…, theme, aa, ghost)`), `src/render/reference.odin`
(`reference_init`, `draw_scene`) · #255 (shadow pass cache, to decide with these numbers)

Model: sonnet. One PR (≈ 250 lines). Out of scope: any optimisation (a miss of the target is proposed with numbers,
not fixed here), the CI `bench` job and `.github/` (unchanged), #240 (hot reload, in parallel: no shared files).

## Pasos
1. **`bench/render/render.odin`** (new), package `bench_render`:
   - Loads `reference/GrappleMap/GrappleMap.txt` (missing → message, exit non-zero), finds `t337` the way `--show`
     does (reuse the resolver; check where it lives before choosing an import).
   - Opens a **hidden** 1920×1080 window with `FLAG_MSAA_4X_HINT` (the viewer's flags) and vsync off
     (`SetTargetFPS(0)` and no `FLAG_VSYNC_HINT`; check raylib's defaults in `vendor/raylib`). If a hidden window
     doesn't render on a platform (check GLFW/raylib behaviour), use a visible one and say so in the output.
   - Plays `t337` frame by frame for `BENCH_FRAMES` (600) on each path: the reference path (`draw_scene`, as the
     viewer's Reference branch) and the modern path (`modern_draw_scene` with `THEMES[.Night]`, `aa = true`, no
     ghost), with the viewer's camera and the same frame sequence on both. Interpolate the frames with the same
     `core` procs the viewer uses for playback (find them; do not re-implement interpolation). Warm-up
     `BENCH_WARMUP` frames not counted.
   - Per frame: draw, `glFinish` (via `vendor:OpenGL`, so GPU time is inside), time with `time.tick_now`/`tick_diff`.
   - Reports per path: ms/frame p50, p95, max, and the GL renderer string (`glGetString(GL_RENDERER)`) so a llvmpipe
     run is obvious. Percentiles from a sorted copy (pure proc `percentile(samples, p)`, tested). A one-line verdict
     against `TARGET_P95_MS` (16.6).
   - A third row with the ghost on (`.Player_0`), cheap and useful for #238's cost; say in the PR it is extra.
   - Tracking allocator, zero leaks, exit codes: 0 ok, non-zero on load/init/draw errors (names as constants).
2. **`build.sh`**: `bench-render` (release build `-o:speed` of `bench/render` into `$OUT/bench-render`, then run;
   needs a display: no automatic `xvfb-run`, print a hint if `DISPLAY`/Wayland is missing on Linux); `cmd_check` adds
   `odin check bench/render $COLLECTION $VET`. `cmd_bench` and the CI `bench` job unchanged (check that
   `odin run bench` does not pick up `bench/render`'s package: a subdirectory is a separate package, verify).
   Usage line at the top of `build.sh` and root `CLAUDE.md` (`bench-render`).
3. Tests: `percentile` (odd/even counts, p50/p95 on a known list, single sample); in `bench/render` or a tested pure
   helper wherever `./build.sh test` already runs tests (check how `test` collects packages; if it doesn't run
   `bench/`, put the pure proc where it is tested, e.g. a small `bench/render/stats.odin` + add it to `cmd_test`).
4. **Numbers**: the server has no GPU (llvmpipe), so its numbers are meaningless except as a smoke run. Run it once
   under `xvfb-run` to prove it works (state the llvmpipe numbers as such), then **stop and escalate to MAIN**: Ander
   runs `./build.sh bench-render` on his machine and pastes the output; the PR body records it. If p95 > 16.6 ms on
   the modern path, the PR proposes options with numbers (per-limb-group proxies, `SHADOW_MAP_SIZE`, #255's cache),
   no code change here. The PR stays draft until the numbers are in.
5. Docs: `bench/` line in root `CLAUDE.md` "Mapa", `docs/architecture.md` if it lists the benches,
   `changelog.d/239-render-bench.md`.

## Ficheros a tocar
`bench/render/render.odin` (+ `stats.odin` / test), `build.sh`, `CLAUDE.md`, `docs/architecture.md` (if it lists
benches), `changelog.d/239-*.md`, this plan. Not touched: `src/` (except reading APIs), `bench/load.odin`,
`.github/`, `tests/golden*`, `reference/`, `src/render/CLAUDE.md` (#240's).

## Tests a escribir primero
`percentile` as above (red first). The GPU loop is checked by running it (xvfb once; Ander's machine for the numbers).

## Riesgos
- Hidden window + MSAA: some drivers ignore MSAA on hidden windows or don't swap; verify the modern path's
  alpha-to-coverage really runs (the GL renderer string and `GL_SAMPLES` printed).
- `glFinish` per frame measures latency, not throughput: that is what the spec asks; say so.
- Reusing the viewer's playback without importing the shell: if the needed procs live in `src/viewer_app.odin`
  (package `main`), move nothing; use `core` directly and document the equivalence.
- The macOS/Linux difference in `DISPLAY` handling: the hint only on Linux.

## Criterio de hecho
`./build.sh ci` and CI green (CI `bench` job unchanged); `./build.sh bench-render` runs and prints p50/p95 per path;
Ander's numbers in the PR body (target met, or the options with numbers); zero leaks; `code-reviewer` (sonnet)
without blockers; docs and changelog updated.
