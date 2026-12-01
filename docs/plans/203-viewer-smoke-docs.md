# Plan: #203 ci: viewer smoke test, docs and screenshots
Spec: docs/specs/phase-3-viewer.md (deliverable 10; "End-to-end verification" 1, 5, 6). Depends on #200 (merged, #223)
and #202 (PR 2/2 pending at plan time: this issue starts only after it merges). Epic #5. Last issue of phase 3.

## Pasos
1. **Smoke test in CI** (`.github/workflows/ci.yml`, **escalation: CI workflow edit, Ander's OK in the PR**): the
   `build` job checks out with `submodules: true` (only needed for the smoke step; the cost is one shallow submodule
   clone per matrix entry, acceptable) and, on `ubuntu-latest` + `debug` as today, replaces
   `--headless --frames 30` with three runs under `xvfb-run -a` and the existing `LSAN_OPTIONS`:
   - `./build/grapplemap-debug --show t337 --frames 600` (a transition that plays, pauses and loops in 10 s at
     60 FPS; t337 is the golden set's mid-transition step, so a DB bump that breaks it already fails `golden`);
   - `./build/grapplemap-debug --show p96 --frames 120` (a node at rest, HUD with its transition list);
   - `./build/grapplemap-debug --frames 60` (default DB path from the repo root, no `--load`).
   Each must exit 0: the debug build exits 3 on a leak or bad free (tracking allocator), ASan/LSan fail the process
   too. No new LSan suppressions; if the HUD's font upload makes LSan report inside Mesa, stop and escalate (no
   suppression without Ander's OK, as #214 says).
2. **Same runs locally**: a `./build.sh smoke` target (debug build + the three runs under `xvfb-run -a` when
   `DISPLAY` is unset, else directly) so the CI step is `./build.sh smoke` and nothing is duplicated between
   `build.sh` and `ci.yml`. Not part of `./build.sh ci` (needs X and the submodule).
3. **Docs**:
   - root `CLAUDE.md`: commands (`smoke`, viewer keys one line), `App:` line with `--show`, map with `assets/`
     if #202 did not add it;
   - `docs/architecture.md`: data flow of the viewer frame (input → `viewer_apply`/HUD → `viewer_update` →
     `camera_follow` → `draw_scene` → HUD), test strategy row for the smoke test;
   - nested `src/*/CLAUDE.md`: only what is stale after #201/#202 (checked file by file, no rewrites);
   - `README.md` (if present, else the root one-liner in CLAUDE.md stays): how to run the viewer and the keys.
4. **Screenshots** in `docs/screenshots/phase-3/` (PNG, committed; they are docs, not goldens): node at rest with
   HUD, mid-transition playing, mirror on, swap on, transition list with a long caption ellipsised. Taken under
   Xvfb with the app's own frame capture: a hidden debug-only option `--screenshot <file> --frames N` (raylib
   `TakeScreenshot` on the last frame, after `EndDrawing`) added to `viewer_app.odin`, because the server has no
   ffmpeg/xwd/ImageMagick. Mirror/swap/list states via `--show` + a debug-only `--actions M,S,Tab` replay
   (applies the listed `Action`s on frame 1 through `viewer_apply`, so it exercises the real path). Both options
   are `when ODIN_DEBUG` only and documented in `src/CLAUDE.md`-equivalent docs. No GIF (no encoder available;
   stated in the PR). Size budget: screenshots ≤ 5 × ~150 KB.
5. **Manual checks for Ander** listed in the PR (spec E2E 5): orbit/zoom/reset, scrub, 0.25×/2×, loop off,
   `Tab`/`Enter`/`N` through two transitions, window resize, HiDPI (macOS Retina). The worker runs what Xvfb
   allows and marks the rest "por comprobar a mano".
6. **Epic #5**: tick every acceptance box with the PR links (#195–#204, #217, #221, #223, #225, #202's PR 2, this
   PR) once this PR is ready; the last box (zero leaks) cites the smoke step. Changelog fragment.

## Ficheros a tocar
`.github/workflows/ci.yml`, `build.sh`, `src/viewer_app.odin` (+ `src/main.odin` for the two debug-only options and
their parse tests in `src/main_test.odin`), `CLAUDE.md`, `docs/architecture.md`, `src/*/CLAUDE.md` (only stale
lines), `docs/screenshots/phase-3/*.png`, `changelog.d/`.

## Tests a escribir primero
- `parse_args`: `--screenshot` without a file → usage; `--actions` with an unknown name → usage; both rejected in
  release builds (`when !ODIN_DEBUG` → usage error), so they never ship.
- `actions_from_names("M,S,Tab")` (pure) → `{Toggle_Mirror, Toggle_Swap, Next_Transition}`; empty → empty.
- `./build.sh smoke` itself is the integration test (exit codes 0; a deliberate leak in a scratch build → exit 3,
  checked once locally, evidence in the PR, not committed).

## Riesgos
- **CI workflow edit** (escalation). The `build` matrix grows by a submodule checkout on all four entries; if that
  is unwanted, only the ubuntu-debug entry gets `submodules: true` via a matrix `include` flag.
- **macOS runner capacity** (seen on #223/#225): the smoke step runs on ubuntu only, so it does not add macOS load.
- **LSan inside Mesa** with the font texture: possible new driver-internal leak report → escalate, no silent
  suppression.
- **Debug-only options** are new surface: kept behind `ODIN_DEBUG`, documented, tested to be rejected in release.
- Size: ≈ 200 lines + PNGs (PNGs do not count).

## Criterio de hecho
`./build.sh ci` and `./build.sh smoke` green locally; CI green on the HEAD (smoke step visible in the `build`
ubuntu-debug log, exit 0, 600 frames); 5 screenshots committed and shown in the PR; docs current; `code-reviewer`
without blockers; epic #5 boxes ticked with links; changelog fragment.

## Desviación (aprobada por Ander en la ejecución)
El smoke **no** usa `build/grapplemap-debug` (con `-sanitize:address`): cargar la BD real tarda allí 2 min 19 s (11 s en debug sin ASan,
2,7 s en release; issue #229). `./build.sh smoke` compila `build/grapplemap-smoke` (`-debug`, sin ASan): los leaks y bad frees los
detecta el tracking allocator (exit 3); LSan queda fuera del smoke (y con ello el informe nuevo dentro de Mesa, `rlDrawVertexArray`,
que no coincide con `tests/lsan.supp`; sin supresiones nuevas). ASan sigue en `./build.sh test`. El job de CI ya no define `LSAN_OPTIONS`.
