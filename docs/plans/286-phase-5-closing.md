# Plan: #286 docs: phase 5 smoke, UI timing, docs and epic closing
Spec: docs/specs/phase-5-ux.md (deliverable 10; «End-to-end verification» 4, 5 and 7; «Docs and ADR») · ADR 0009 ·
precedente: docs/plans/241-phase-4-docs-closing.md · puntos de revisión: comentarios del epic #7 («Item 10», «Spec wording»)

Model: sonnet. Empieza **después de que #313 (#285 2/2) esté mergeado**. Fuera de alcance: cambios de comportamiento
del visor, `tests/golden/`, `reference/`, `.github/` (si el smoke nuevo necesitara tocar un workflow → escalación).
Las comprobaciones a mano del criterio 6 de la spec las hace Ander: el PR las lista como checklist suyo.

## Pasos
1. **Smoke** (`build.sh`, función `smoke`): añadir la ejecución `--show p96 --actions 1,5,F1 --frames 30`. Ya existe
   `--show p96 --actions P,P,CtrlF --frames 30`, y el enrutado de `--actions` ya pasa por `ui.route`
   (`src/viewer_app.odin`, «replayed on the first frame … through `ui.route`»): verificar y citarlo en el PR, sin
   tocarlo. Actualizar la línea de `./build.sh smoke` en `CLAUDE.md`.
2. **Tiempo de la UI en CPU** (solo debug, `when ODIN_DEBUG`): flag `--ui-timing` en `src/main.odin` (como
   `--actions`/`--screenshot`; en release es error de uso, exit 6, como ellos) que hace que `run_viewer` mida por frame,
   con `time.tick_now`/`time.tick_diff`, la suma de `ui.panel_update` + `ui.minimap_relayout` + `ui.minimap_update` +
   `ui.minimap_draw` + `ui.panel_draw`, y al salir imprima en stderr `ui cpu: frames=N p50=… p95=… max=… ms`. Muestras
   en un buffer fijo (`[MAX]f64`, constante con nombre, sin asignar por frame); p95 por ordenación al final, en el
   temp allocator. Sin `--ui-timing` no se mide nada.
   Medida para el PR, en la máquina de Ander con pantalla y también bajo Xvfb (ambas, etiquetadas):
   `./build/grapplemap-debug --show p96 --actions CtrlF --frames 600 --ui-timing` (Search con la consulta vacía, que
   lista todas las filas, más el mini-map). Objetivo < 1 ms p95. Si no se alcanza: el PR lo dice con los números y se
   escala (no se cambia el objetivo).
3. **Docs**: `docs/architecture.md` (ficheros nuevos de `core`/`ui` de la fase 5, flujo por frame keys → `ui.route` →
   panel/mini-map → escena, vida de `Search_Index` y del layout del mini-map; la fila del tiempo de la UI en la tabla de
   comprobaciones), `README.md` (estado «Phase 4» → fase 5; teclas nuevas en una línea; enlace a la ayuda F1),
   `src/core/CLAUDE.md` y `src/ui/CLAUDE.md` (solo lo que falte tras #284/#285; no reescribir), `CLAUDE.md` (teclas del
   mini-map si #313 no las puso; verificar y no duplicar).
4. **Spec** (`docs/specs/phase-5-ux.md`, los arreglos de redacción del comentario del epic #7): `:13` «two small fixes»
   → «two named divergences»; la cita de `desc_lines = "?"` pasa de `search.js` a `gm.js:570-594` y añade que el
   original solo lista los anónimos mientras `substrs = []`; la línea de pistas dice `F1/? help`. Comprobar las citas
   en `reference/GrappleMap` (solo lectura) antes de escribirlas.
5. **Capturas** en `docs/screenshots/phase-5/` (PNG con commit; ≤ ~4 nuevas × 200 KB), con `--screenshot`/`--actions`
   bajo Xvfb, cada una con su línea de comando en `README.md` de esa carpeta: el mini-map junto al panel Search
   (p96), y una secuencia búsqueda → paseo → historial (`--actions CtrlF,Enter,…` hasta la pestaña History). No se
   tocan las existentes. **GIF**: no hay `ffmpeg`/`magick`/`gifski` en el servidor hoy; si siguen sin estar, se dice en
   el PR y en el README de capturas (como en las fases 3 y 4); sin dependencias nuevas.
6. **Epic #7**: marcar cada casilla con su PR (`gh issue edit 7` sobre el cuerpo, PRs sacados de
   `gh pr list --state merged --search "#<issue>"`). La casilla de #286 queda para cuando este PR se mergee: el PR lo
   dice; el worker no cierra el epic.
7. `changelog.d/286-phase-5-closing.md`. `./build.sh ci` y `./build.sh smoke`.

## Ficheros a tocar
`build.sh` (smoke), `src/main.odin`, `src/main_test.odin`, `src/viewer_app.odin` (medida, solo debug),
`docs/architecture.md`, `README.md`, `docs/specs/phase-5-ux.md`, `src/core/CLAUDE.md`, `src/ui/CLAUDE.md`, `CLAUDE.md`,
`docs/screenshots/phase-5/*` , `changelog.d/286-phase-5-closing.md`, este plan. Cuerpo del issue #7.

## Tests a escribir primero
- `src/main_test.odin`: `--ui-timing` se acepta en debug y pone la opción; combinado con `--headless` o `--image` es
  error de uso (exit 6), con la misma regla que `--actions` (seguir lo que ya hacen sus tests).
- Si el cálculo del percentil sale a un proc (`ui_timing_report` o similar, puro): test con muestras conocidas
  (p50/p95/max de 1..100, buffer lleno sin desbordar).
Evidencia: `./build.sh ci` verde, `./build.sh smoke` exit 0 con las seis ejecuciones, salida de `--ui-timing` en el PR.

## Riesgos
- Xvfb/llvmpipe hace que el tiempo de dibujo no sea representativo: se reportan los dos entornos y se decide con el de
  la máquina de Ander.
- Medir el dibujo en CPU solo cuenta la emisión de comandos de raylib (el lote se envía en `EndDrawing`): se dice
  explícitamente en el PR y en `architecture.md`.
- PR > 400 líneas: el código es pequeño (flag + medida + test); las PNG no cuentan; texto de docs corto, enlazando a
  los CLAUDE.md anidados en vez de copiar.
- Conflicto con #313 en `CLAUDE.md`/`src/ui/CLAUDE.md`/`viewer_app.odin`: por eso empieza tras su merge.

## Criterio de hecho
`./build.sh ci`, `./build.sh smoke` y CI verdes; `test-golden` sin cambios; p95 de la UI < 1 ms (o escalado con
números); capturas mostradas en el PR; spec y docs sin la redacción vieja; epic #7 con cada casilla enlazada;
checklist manual (criterio 6) para Ander en el PR; `code-reviewer` (sonnet) sin bloqueantes.
