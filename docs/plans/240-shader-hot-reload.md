# Plan: #240 feat(render): shader hot reload in debug builds
Spec: docs/specs/phase-4-modern-look.md (deliverable 8; "Scope" → `src/render/hot_reload.odin`; "Edge cases" → hot
reload with a broken shader; "Non-goals": no code/DLL reload, nothing in release) · ADR 0008 d12 ·
`src/render/modern.odin` (`#load` sources, `modern_shader_source` with the define block and `fs_chunks`,
`modern_load_shader`, uniform locations and the `Shader_Interface` check in `modern_init`), `src/viewer_app.odin`
(per-frame loop)

Model: sonnet. One PR (≈ 300 lines). Out of scope: #239 (render bench, in parallel: no shared files), any shader
change.

## Pasos
1. **Refactor in `modern.odin` (no behaviour change)**: one table describing each program: its `vs`, `fs` and
   `fs_chunks` as **file names** plus the embedded `#load` text (e.g. `Shader_Program_Desc {vs, fs: Shader_File;
   chunks: []Shader_File}` with `Shader_File {name: string, embedded: string}`), and a proc
   `modern_link_program(r, id, sources) -> Modern_Error` that compiles and fetches that program's uniform locations
   (and runs the `Shader_Interface` check). `modern_init` uses it for every program, so init and reload share one
   path. Existing tests (names, no-literals) keep passing unchanged.
2. **`src/render/hot_reload.odin`** (new), everything under `when ODIN_DEBUG` (release compiles none of it; a
   release `hot_reload_poll` is an empty proc or absent with the call site under `when` too, pick one):
   - Shader directory from `#directory` + `shaders/` (never the working directory).
   - State in `Modern_Renderer` (debug only) or a separate `Hot_Reload` struct owned by the shell: last mtimes per
     file, last poll time.
   - `hot_reload_poll(r, now)`: at most every `HOT_RELOAD_INTERVAL` (0.5 s, named), `os.stat` each file; a changed
     file → every program that uses it (as `vs`, `fs` or chunk: `modern_sdf.glsl` → body and shadow, etc.) is rebuilt
     from the files on disk (with the define block, as at init). Success → swap in the new program, unload the old
     one, new uniform locations. Failure (compile, link or `Shader_Interface`) → keep the old program, print the GLSL
     log once per change, retry on the next save. Never exits, never falls back to the reference path.
   - Files missing (debug binary run elsewhere) → silently keep the embedded copies, no log spam.
3. **`src/viewer_app.odin`**: call `hot_reload_poll` once per frame in debug builds, only while the modern renderer
   is initialised (fallback path: no call).
4. **Tests** (pure parts, no GL):
   - dependency table: changing each file maps to the expected programs (body+shadow for `modern_sdf.glsl`, mat+body
     for the shadow lookup / AO chunks, etc.: derive the expected sets from the table, and one hand-written case);
   - interval gating with an injected clock (no poll before 0.5 s, one at 0.5 s);
   - change detection on a temp dir (write file, bump mtime → reported once; missing dir → nothing reported, no
     error);
   - `when ODIN_DEBUG` guard: release `./build.sh release` still builds (CI covers it).
   GL reload is checked by hand: run `./build/grapplemap-debug --show p96` under Xvfb, edit a colour in
   `modern_bg.fs`, screenshot changes; save a broken shader, the log is printed and the frame keeps drawing; fix it,
   it reloads. Describe it in the PR (screenshots before/after the edit).
5. Docs: `src/render/CLAUDE.md` (hot reload, debug only), `changelog.d/240-shader-hot-reload.md`. Root `CLAUDE.md` is
   #239's in this batch: leave it alone (a one-line mention can go in #241).

## Ficheros a tocar
`src/render/modern.odin`, `src/render/modern_test.odin`, `src/render/hot_reload.odin` (new),
`src/render/hot_reload_test.odin` (new), `src/viewer_app.odin`, `src/render/CLAUDE.md`, `changelog.d/240-*.md`, this
plan. Not touched: shaders, `bench/`, `build.sh`, root `CLAUDE.md`, `src/core/`, `reference.odin`, `tests/golden*`,
`.github/`, `reference/`.

## Tests a escribir primero
As in step 4 (red first); tracking allocator, zero leaks (file reads on the temp allocator or freed).

## Riesgos
- The refactor of `modern_init` touches every program's setup: the existing tests and `--image --style modern`
  (exit 0, non-empty PNG) must be unchanged; keep the refactor a separate commit.
- Uniform locations change on relink: every cached location must come from `modern_link_program`, none left stale.
- `#directory` gives the source dir at compile time: on another machine the files are missing (handled silently).
- File reads in the frame loop: only on change, and only every 0.5 s a `stat` per file (≈ 12 files).

## Criterio de hecho
`./build.sh ci` and CI green with the new tests (red first); zero leaks; `test-golden` unchanged; release build
contains no hot reload code (`when ODIN_DEBUG`); the hand check described in the PR with screenshots; `code-reviewer`
(sonnet; opus if the refactor touches GL state handling) without blockers; `src/render/CLAUDE.md` and changelog updated.
