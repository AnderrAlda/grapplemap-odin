# Plan: #317 (2/2) perf(ui): separate the UI's CPU work from the GPU/driver work in `--ui-timing`
Spec: docs/specs/phase-5-ux.md («End-to-end verification» 5) · 1/2: PR #318 (`ellipsize` binary search, per-section
`--ui-timing`) · revisor: comentario de #317

Model: sonnet. Fuera de alcance: cambiar el aspecto, `tests/golden/`, `reference/`, `.github/`, parchear raylib. Sin
`--ui-timing` el visor no cambia en nada.

## Por qué
Tras #318, `panel_draw` sigue en ~7–9,5 ms bajo Xvfb, y quitar todo el texto y el cuerpo de las filas aún deja 4,4 ms
para el marco, las pestañas y los fondos de la lista: demasiado para unos rectángulos. Hipótesis: el tiempo lo ponen
los **envíos del lote de rlgl** (cada `BeginScissorMode`/`EndScissorMode` en `draw_list`, `text_field_draw`, y cada
cambio de textura entre formas y texto, llaman a `rlDrawRenderBatchActive`), que en llvmpipe rasterizan en CPU y en el
M3 (OpenGL sobre Metal) pueden esperar al driver. Además el temporizador arranca con el lote del HUD aún pendiente, así
que su primer envío cae dentro de `Panel_Draw`. Este PR hace que la medida separe las dos cosas; los números del M3
deciden el arreglo (o el cierre con números).

## Pasos
1. **Fronteras de lote en la medida** (solo con `--ui-timing`, solo debug): antes de cada `ui_timing_start` de dibujo,
   `rlgl.DrawRenderBatchActive()` (vacía lo pendiente del HUD/escena; ese tiempo va a una sección nueva `Pre_Flush`
   que **no** suma al total de la UI), y al final de cada sección de dibujo otro `DrawRenderBatchActive()` medido en
   su propia sección (`Minimap_Submit`, `Panel_Submit`, que sí suman). Comprobar en el código de raylib vendorizado
   (`vendor/raylib/rlgl.h` del compilador fijado) que la proc existe en el binding de Odin y qué hace; no suponer.
2. **Contador de envíos por frame** (si el binding lo permite sin parchear raylib): envolver las llamadas de la UI
   que cortan el lote (scissor) en un helper de `ui` que cuenta en debug; reportar `ui cpu: flushes p50=… max=…`. Si
   no hay forma limpia de contar los cortes por cambio de textura, contar solo los de scissor y decirlo.
3. Informe: `Logic`, `Minimap_Draw`, `Minimap_Submit`, `Panel_Draw`, `Panel_Submit`, total (sin `Pre_Flush`), y
   `Pre_Flush` aparte. Medir bajo Xvfb (`-debug -o:speed`, `--frames 600`, reference y modern) y ponerlo en el PR.
4. Docs: `docs/architecture.md` («UI timing»: qué mide cada sección y que los envíos explícitos cambian el orden de
   envío solo con `--ui-timing`); los no bloqueantes de #318 que siguen vigentes: comentario de monotonía sin `\n` en
   `ellipsize`, líneas por sección en `src/ui/CLAUDE.md`/`CLAUDE.md` si faltan, «dentro del ruido» en la tabla;
   `changelog.d/317-ui-batch-flush.md`.
5. El PR pide a Ander, como casilla suya, la medida en el M3 (mismos comandos). Con ella:
   - si casi todo está en `*_Submit`/flushes → el coste es GPU/driver: proponer (en el PR, no implementar) reducir
     cortes de lote (un solo scissor por lista, agrupar formas y texto) o cerrar el objetivo como «CPU de la UI < 1 ms»
     con números; decide Ander;
   - si sigue en `*_Draw` → el coste es CPU en raylib: proponer el siguiente perfil (p. ej. `DrawRectangleRounded` con
     `HUD_ROUND_SEGMENTS`, `DrawTextEx`).
   Este PR lleva `Refs #317`; cerrar #317 lo decide Ander con esos números.

## Ficheros a tocar
`src/ui_timing.odin`, `src/ui_timing_test.odin`, `src/viewer_app.odin`, quizá `src/ui/widgets.odin`/`text_field.odin`/
`help.odin` (helper de scissor contado), `docs/architecture.md`, `src/ui/CLAUDE.md`, `changelog.d/317-ui-batch-flush.md`,
este plan.

## Tests a escribir primero
- `ui_timing`: `Pre_Flush` no suma al total; las secciones `*_Submit` sí; el informe lista todas las secciones en
  orden fijo (muestras conocidas → p50/p95/max).
- Contador de envíos (si se hace): el helper cuenta cuando la medida está activa y no hace nada si no (sin raylib en
  el test: el helper recibe la cuenta por parámetro o tiene una parte pura).
Evidencia: `./build.sh ci` verde, `./build.sh smoke` exit 0, salida de `--ui-timing` (Xvfb) en el PR.

## Riesgos
- Forzar envíos cambia el orden de envío respecto a un frame normal: solo con `--ui-timing`, y documentado.
- Bajo llvmpipe los envíos son rasterización en CPU y dominarán por definición: el PR no saca conclusiones de Xvfb;
  decide la medida del M3.
- Que el binding de Odin no exponga lo necesario para el contador: el paso 2 es opcional y se dice.

## Criterio de hecho
`./build.sh ci`, `./build.sh smoke` y CI verdes; `test-golden` sin cambios; visor idéntico sin `--ui-timing`;
informe por sección con envíos separados en el PR y en `docs/architecture.md`; casilla de medida en el M3 para Ander;
`code-reviewer` (sonnet) sin bloqueantes.
