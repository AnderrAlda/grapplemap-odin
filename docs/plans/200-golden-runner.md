# Plan: #200 test(render): golden runner and CI job in pinned Mesa
Spec: docs/specs/phase-3-viewer.md (deliverable 7; "Golden set", "Edge cases: determinism"); review point 9 of
https://github.com/AnderrAlda/grapplemap-odin/issues/5#issuecomment-7193375287; ADR 0006 (Accepted, tolerance d5);
`tools/golden/README.md`. Closes #14.

## Pasos
1. **Golden set as data** (`tests/golden_runner/set.odin`): `@(rodata) GOLDEN_SET := []Golden_Case{…}`, each with a
   file name, how its position is made and its options (480×360, heading N, `render.IMAGE_OPTIONS_DEFAULT`):
   - the 6 oracle positions of `tools/oracle/images.tsv` (`p96 p165 p223 p267 p288 p304`), `image_position(p, false, false)`;
   - `p96-mirror`: `image_position(p96, true, false)`; `p96-swap`: `image_position(p96, false, true)`;
   - `mid-transition`: fixed by a rule evaluated once by the worker and then **pinned as a number** in the table
     (`t<N>` + its block line comment): the first non-`detailed` step in node p96's `outgoing` with ≥ 3 positions, if
     any, else the first edge of the DB with ≥ 3 positions. Built as the spec says: `connect` from its `from` node in
     that node's stored orientation, `timed_init`, segment = `segment_count / 2`, `how_far = 0.5`, `timed_at`, then
     `orient_canonically_with_mirror` (via `image_position`). The table entry asserts the edge still has the
     expected `from` node and position count, so a DB bump fails loudly instead of silently changing the image.
2. **Runner** (`tests/golden_runner/golden_test.odin`): **one** `@(test)` proc that owns the GL context (hidden
   window, `IsWindowReady` checked before `defer CloseWindow`, as `run_image`), loads
   `reference/GrappleMap/GrappleMap.txt` (missing → test fails with a clear message; the submodule is required),
   `reference_init`, then for each case `render_image` → RGB8 → compare **decoded pixels** with
   `tests/golden/<name>.png` (loaded with `rl.LoadImage` + `ImageFormat(UNCOMPRESSED_R8G8B8)`; size mismatch = fail).
   Exact equality; no tolerance (ADR 0006 d5's tolerance is against the oracle, not between our own images).
   On a difference: write `tests/golden/_actual/<name>.png` and `<name>-diff.png` (magenta over faded, reusing
   `tools/golden/measure`'s diff logic: moved into a small shared proc only if it is a clean import, otherwise a
   20-line local copy, documented), log differing count / max Δ, and keep going so every case is reported.
   `-define:GOLDEN_UPDATE=true` (already passed by `build.sh:143`): write the PNGs into `tests/golden/` instead of
   comparing. Tracking allocator in the test; temp allocator freed per case.
3. **`build.sh`**: `test-golden [--update]` runs in the pinned image like `golden-measure` (`docker build` +
   `docker run … ./build.sh test-golden-inner [--update]`); `test-golden-inner` checks `/opt/VERSIONS` and the Odin
   version as `golden-measure-inner`, then `xvfb-run -a odin test tests/golden_runner … -define:GOLDEN_UPDATE=…`.
   Point 9: `tests/golden_runner` in `FMT_DIRS` and in `cmd_check` (`odin check tests/golden_runner`). Not in
   `TEST_PKGS` (needs GL and Docker). Remove the "golden tests arrive in phase 3" guard.
4. **Generate the images** in the pinned image (`./build.sh test-golden --update`), twice, check byte-identical
   decoded pixels between the two runs, and run `golden-measure` to confirm the 6 oracle ones are within ADR 0006 d5
   (`body_ok`). **Escalation: the 9 PNGs are shown to Ander (side by side with the oracle for the 6) and only
   committed with his explicit OK.**
5. **CI** (`.github/workflows/ci.yml`, **escalation: CI workflow edit, Ander's OK in the PR**): the `golden` job
   checks out with `submodules: true`, drops `./.github/actions/setup` + bare `xvfb-run`, and runs
   `./build.sh test-golden` (Docker is on `ubuntu-latest`). Image build cached with `docker/setup-buildx-action` +
   `cache-from/to: type=gha` (pinned action versions, as the rest of the file), so the snapshot apt install does not
   run on every PR. Uploads `tests/golden/_actual/` on failure (unchanged). #14: the golden half is satisfied by
   the job now running something real; `bench` already exists, so #14 is closed by this PR.
6. Docs: `tools/golden/README.md` (test-golden section; regenerating = step 4 with Ander's OK), `tests/golden_runner`
   in root `CLAUDE.md` map and `test-golden --update` in commands, `docs/architecture.md` if it lists test layers,
   changelog fragment.

## Ficheros a tocar
`tests/golden_runner/{golden_test,set}.odin`, `tests/golden/*.png` (9, after OK), `build.sh`,
`.github/workflows/ci.yml`, `tools/golden/README.md`, maybe `tools/golden/measure/compare.odin` (shared diff),
`CLAUDE.md`, `changelog.d/`. No overlap with #201 PR 1 (`src/ui`); with #201 PR 2 only `CLAUDE.md` (lines in
different sections; whoever merges second does `git merge origin/main`).

## Tests a escribir primero
- The golden test itself, red first: with `tests/golden/` empty every case fails with "missing golden" (not a crash).
- Pure helpers unit-tested in the package without GL: the mid-transition case builder (segment, `how_far`, the
  asserted `from`/count), the pixel comparison (identical → 0; one channel off → 1 differing, Δ reported; size
  mismatch → error), PNG name derivation from the table.
- Determinism: step 4's two runs identical (evidence in the PR), and the CI run equal to the local one (the job
  passing on the committed images is that check).

## Riesgos
- **LSan/ASan and Mesa** (#214 last item): the runner is not built with `-sanitize:address` (Mesa leaks inside the
  driver); leaks are checked with the Odin tracking allocator only. Stated in the PR; if Ander wants ASan, a scoped
  `tests/lsan.supp` entry instead.
- **Docker in CI**: first build of the image is slow (apt from the snapshot). The gha cache mitigates; if the
  snapshot service is down, the job fails, it does not flake silently. Same risk as `golden-measure`, documented.
- **Odin `test` threads**: one test proc only, so the GL context stays on one thread (spec). The pure helper tests
  must not touch raylib.
- `golden-measure` exits 0 even with `BODY_OVER` (#214): step 4 reads its output by hand; making it exit non-zero
  stays in #214 (not needed by the runner, which compares against our own images).
- `rl.LoadImage` decoding vs `ExportImage` encoding round-trip: exact for 8-bit RGB PNG (lossless); checked by the
  first `--update` + compare passing.
- Size: runner + set + build.sh ≈ 250–300 lines; PNGs do not count.

## Criterio de hecho
`./build.sh ci` green; `./build.sh test-golden` green locally in the pinned image and in the CI `golden` job on the
PR's HEAD; 9 golden PNGs committed with Ander's OK (screenshots of them in the PR); a deliberately altered PNG
makes the job fail and upload `_actual/` + diff (checked once locally, evidence in the PR); `code-reviewer` without
blockers; README/CLAUDE.md/changelog fragment updated.
