# Plan: #264 perf(render): modern path within the 16.6 ms p95 frame budget
Spec: docs/specs/phase-4-modern-look.md ("Edge cases" → performance budget; deliverable 7) · ADR 0008 d1-d4, d7, d8 ·
#263 (bench; PR body: Ander's M3 numbers and the options) · `bench/render/render.odin` + `stats.odin` (`verdict`) ·
`src/render/modern.odin` (`modern_draw_scene` passes 1-5, `Modern_Renderer`, `Gl_Saved_State`) · `sdf.odin`
(`sdf_scene_build`, `sdf_pack` layout, `sdf_eval`, `Sdf_Group`) · `shaders/modern_sdf.glsl` (`sceneDist`: 27 primitives
× 4 `texelFetch` per step, up to `MAX_STEPS` 96), `modern_body.fs` (march + 5 more `sceneDist` for colour and normal),
`modern_ao.glsl` (54 primitives per shaded pixel), `modern_shadow.fs`, `modern_mat.fs`

Model: opus. Out of scope: the reference path, `render_image`, golden images, the look (no visual change unless step 6
is needed, and then only with screenshots and Ander's OK), #255 (the shadow cache does not help playback), #241.

Two PRs, same worker, sequential: **PR 1** = bench comparable and per-pass breakdown (then Ander measures); **PR 2** =
the optimisation guided by PR 1's numbers (then Ander measures again).

## Pasos
### PR 1: a comparable bench with a per-pass breakdown (type:test, area:infra)
1. **Offscreen 1920×1080 target**: the bench draws each frame into its own framebuffer of `BENCH_WIDTH × BENCH_HEIGHT`
   with a 4-sample colour and depth renderbuffer (`glRenderbufferStorageMultisample`, `vendor:OpenGL`), so the window
   size no longer matters (macOS clamped it to the screen). Report `GL_SAMPLES` of that framebuffer (must be 4) and the
   target size; the "window is not 1920x1080" warning goes away when the FBO is complete; an incomplete FBO → error
   exit. `modern_draw_scene` already saves/restores the bound framebuffer and viewport (#252): check it works with a
   caller FBO; the reference path draws into the same FBO (raylib's `rlEnableFramebuffer` or plain GL; check).
2. **Per-pass GPU time**: `GL_TIME_ELAPSED` queries (core since 3.3; Apple GL 4.1 has them) around passes 1-5. The
   hook lives in `Modern_Renderer` as an optional, off-by-default field (e.g. `timing: ^Pass_Timings`; nil = no
   queries, no cost), so the viewer is untouched. Results are read after `glFinish`. The bench prints p50/p95 per pass
   for the modern path (and the frame row as today). Keep it small; no new dependency.
3. Tests: pure helpers only (the per-pass stats reuse `percentile`; the FBO is checked by running). `./build.sh
   bench-render` under `xvfb-run` once as a smoke (llvmpipe numbers labelled as such).
4. **Stop and escalate to MAIN** with the PR open in draft and green: Ander runs `./build.sh bench-render` on the M3; the
   PR body records the full output. The PR goes ready with the numbers in (a miss is expected here: this PR measures).

### PR 2: cut the per-pixel work without changing the image (type:refactor, area:render)
Branch from `main` after PR 1 merges. Order the work by PR 1's breakdown (biggest pass first); the expected leader is
pass 4, then the AO inside passes 3-4, then pass 2.
5. **Group bounds** (the "proxies per limb group" option, done inside the shader so rasterisation, the AA edge and
   the proxy boxes stay as they are):
   - CPU: `sdf_pack` also writes, per player, `SDF_BOUND_GROUPS` bounding spheres (e.g. each arm, each leg, head+neck,
     torso; pick the partition from `SEGMENTS`/`FAT_TRIANGLES` and justify it), each enclosing its primitives
     (centre + radius covering every cone end sphere and slab corner). Extra rows in the data texture after the
     primitives (or a uniform array; pick one, justify); primitives reordered so each group is a contiguous range
     (the order is not observable: the distance is a min, the colour is the nearest's). Padding rule kept.
   - GLSL `sceneDist`: for each bound group, skip it when `length(p − c) − r > running_min + SMOOTH_K` (a group that
     far changes neither the min nor the `smin` between Torso and Attached, and is never the nearest's colour: argue
     it in a comment and test it). The result must equal the full evaluation.
   - AO (`aoVisibility`): skip a group whose sphere's gap is ≥ `AO_MAX_DIST` (each primitive's `aoSphere` is then 0
     exactly, since its own gap is larger). Same result.
   - Shadow pass uses `sceneDist`, so it benefits for free.
   - CPU mirror: `sdf_eval_culled` (or `sdf_eval` with the bounds) and `ao_visibility_culled` in f64; tests: equal to
     the unculled procs on many points (random within the boxes, seeded, plus hand cases at a group's boundary and
     within `SMOOTH_K` of a torso slab); every primitive is inside its group's sphere for poses from the real DB
     (fixture or a few known poses).
6. **Only if PR 1's/PR 2's numbers still miss** after step 5: cheaper normal (reuse the hit's evaluation for the
   colour; central differences are not cheaper, keep the tetrahedron) and step relaxation (over-relaxed sphere
   tracing or a larger `HIT_EPS` far from the camera). These can change pixels: screenshots before/after in the PR and
   **escalate to MAIN** before keeping them.
7. Tests as above (red first), no-literals test covers the new constants, names test for any new uniform,
   `src/render/CLAUDE.md`, changelog fragments `264-modern-frame-budget-1.md`/`-2.md`, screenshots before/after
   (`--image p96 … --style modern` and a t337 frame): must look the same.
8. **Stop and escalate to MAIN** for Ander's run on the M3 (full output in the PR body). p95 ≤ 16.6 ms at 1920×1080 →
   ready. Still a miss → the PR stays draft and the worker reports the per-pass numbers and the next option.

## Ficheros a tocar
PR 1: `bench/render/render.odin`, `bench/render/stats.odin` (+ test), `src/render/modern.odin` (the optional timing
hook only), `src/render/CLAUDE.md`, `changelog.d/264-*-1.md`, this plan.
PR 2: `src/render/sdf.odin`, `sdf_test.odin`, `ao.odin`, `ao_test.odin`, `modern.odin` (data texture size, defines),
`modern_test.odin`, `shaders/modern_sdf.glsl`, `modern_ao.glsl`, `modern_sdf_data.glsl`, possibly `modern_body.fs`
(step 6), `src/render/CLAUDE.md`, `changelog.d/264-*-2.md`, screenshots.
Not touched: `src/core/`, `reference.odin`, `render_image`, `tests/golden*`, `src/ui/`, `.github/`, `reference/`,
`build.sh` (unless the bench needs a flag; say so).

## Tests a escribir primero
PR 1: per-pass stats helper. PR 2: culled == unculled for the distance, the colour and the AO (seeded random points +
boundary cases); every primitive inside its group bound on real poses; tracking allocator, zero leaks.

## Riesgos
- **Exactness of the cull with `smin`**: the skip test must use the running minimum plus `SMOOTH_K`; any looser bound
  changes the blended surface near the shoulders and hips. The CPU equality test is the guard.
- **Branch divergence**: neighbouring pixels skipping different groups can make the GPU slower, not faster: the
  numbers decide; if a group cull does not pay, drop it.
- **Data texture layout change** touches `sdf_pack` readers (shadow frustum, bounds, AO): grep every reader.
- **Timer queries on Apple GL**: if `GL_TIME_ELAPSED` is missing or zero, fall back to frame time only and say so.
- Every Mac measurement is a round trip with Ander: batch them (one run per PR).

## Criterio de hecho
Per PR: `./build.sh ci` and CI green with the new tests (red first); zero leaks; `test-golden` unchanged; screenshots
unchanged (PR 2); `code-reviewer` (opus for PR 2, sonnet for PR 1) without blockers; docs and changelog updated;
Ander's M3 output in the PR body. Issue done when PR 2's numbers give p95 ≤ 16.6 ms at 1920×1080 (else escalation
with the numbers).

## PR 3 (añadido tras medir #268 en el M3: p95 20,72 ms; decidido dividir)
Rama `refactor/264-frame-budget-relax` desde `main` (con #268 mergeado). Es el paso 6, según la propuesta de
https://github.com/AnderrAlda/grapplemap-odin/issues/264#issuecomment-7395690477:
- **A, exacto**: el color sale del paso que impacta (sin la evaluación extra; en los casi-fallos con AA se mantiene) y
  las 4 muestras de la normal en una sola pasada por las primitivas (cull con el hueco en `p` − `NORMAL_EPS·√3`). Tests
  de igualdad en CPU como los del cull (`==`, sin tolerancia).
- **B, cambia píxeles**, detrás de un define (por defecto **apagado** en el visor y en `--image`): sphere tracing
  sobre-relajado (ω, con retroceso) y umbral de impacto según la huella (pase 4) / el texel del mapa (pase 2).
- `bench-render` mide en la misma ejecución dos filas del moderno: «exacto» (A) y «exacto + relajado» (A + B), con
  desglose por pase en las dos.
- Capturas antes/después de B (`--image p96 … --style modern` y un frame de t337), con B encendido solo para ellas.
- Paso 8 igual: escalar a MAIN con el PR en draft y CI verde para la ejecución de Ander en el M3. Con esas cifras y las
  capturas, Ander decide si B se enciende por defecto (entonces se borra la rama apagada en el mismo PR) o se quita.
Ficheros extra: `bench/render/render.odin` (la fila nueva), `changelog.d/264-modern-frame-budget-3.md`.
