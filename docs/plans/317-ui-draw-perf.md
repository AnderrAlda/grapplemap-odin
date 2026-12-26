# Plan: #317 perf(ui): panel + mini-map draw takes ~6 ms p95 of CPU per frame (target < 1 ms)
Spec: docs/specs/phase-5-ux.md («End-to-end verification» 5) · antecedente: #286 / PR #316 (`--ui-timing`, tabla en
`docs/architecture.md`) · puntos del revisor: comentario en #317

Model: sonnet. Fuera de alcance: cambios visuales, `tests/golden/`, `reference/`, `.github/`, raylib (no se parchea).

## Hipótesis principal (leída en el código, no medida)
`ellipsize` (`src/ui/widgets.odin:100`) es **cuadrático**: si el texto no cabe, prueba todos los prefijos del más largo
al más corto, y por cada uno hace `strings.concatenate` + `clone_to_cstring` + `MeasureTextEx` (`text_width`,
`src/ui/text_field.odin:195`), que recorre el texto y busca cada glifo por búsqueda lineal (`GetGlyphIndex`, 100
glifos). Se llama en cada frame para cada fila visible (`draw_text_fit` en `draw_result_row` y en los demás 25 usos),
y la consulta vacía de Search llena la lista de nombres largos. Además, `draw_result_row` mide dos veces el texto
(tooltip) y el ancho de cada chip de tag (`search_tag_chips_fit` y el bucle de dibujo).

## Pasos
1. **Medida por sección, versionada** (solo debug, en lo que ya hay de `--ui-timing`): la salida pasa a una línea
   por sección más el total, `ui cpu: total p50=… p95=… max=…` y `ui cpu: minimap_draw …`, `panel_draw …`,
   `logic …` (mismas muestras por frame, mismo buffer fijo). Medir **antes** del arreglo bajo Xvfb con
   `-debug -o:speed`, `--frames 600` en todas las filas (es lo que decía el revisor). Con eso se confirma o descarta la
   hipótesis antes de tocar nada; si el coste no está en `panel_draw`, parar y escalar con los números.
2. **`ellipsize` en O(log L) medidas**: búsqueda binaria sobre el número de runas del prefijo (el ancho de
   `prefijo + "…"` es monótono no decreciente en la longitud del prefijo: avances ≥ 0 y espaciado fijo), con el mismo
   callback `width`. Mismo resultado que hoy en todos los casos (el prefijo más largo que cabe), sin asignar por
   candidato (candidatos en `context.temp_allocator`; solo el resultado con `allocator`). La firma no cambia.
3. **Quitar las medidas repetidas** de `draw_result_row`: el ancho de cada chip se calcula una vez (`search_tag_chips_fit`
   devuelve o rellena los anchos, en temp) y el tooltip usa si `draw_text_fit` recortó (que devuelva `bool`, o
   comparar con el texto ellipsizado) en vez de volver a medir.
4. Medir **después** igual que en el paso 1 y comparar. Si el total sigue ≥ 1 ms p95 bajo Xvfb, mirar la siguiente
   sección más cara con la división del paso 1 (candidatos: `wrap_text` en Position, cortes de lote de rlgl entre
   texto y formas en el mini-map) y aplicar **solo** arreglos del mismo tipo (trabajo repetido por frame, sin cambio
   visual); lo que no lo sea → escalar.
5. **Sin cambio visual, con evidencia**: captura `--show p96 --frames 8 --actions CtrlF --screenshot` (y una con la
   pestaña Position en un nodo de descripción larga) antes y después bajo Xvfb, comparadas byte a byte o pixel a pixel
   (`cmp`, o el comparador de `tools/golden/measure` si las PNG difieren en metadatos). `./build.sh test-golden` sin
   cambios.
6. Docs: la tabla de `docs/architecture.md` («UI timing») con antes/después por sección; `changelog.d/317-ui-draw-perf.md`.
   El PR pide a Ander la medida final en su M3 (`-debug -o:speed`, `--frames 600`, reference y modern) como casilla suya.

## Ficheros a tocar
`src/ui/widgets.odin`, `src/ui/widgets_test.odin`, `src/ui/search_tab.odin`, `src/viewer_app.odin` (y donde viva
`ui_timing_*`, con su test), `docs/architecture.md`, `changelog.d/317-ui-draw-perf.md`, este plan.

## Tests a escribir primero
- `test_ellipsize` **no se toca**. Nuevo `test_ellipsize_matches_linear`: compara contra una copia local de la versión
  lineal actual (en el test) sobre textos ASCII, multibyte (`¼¾‘’`), vacíos y anchos de 0 a > ancho total, con un
  `width` falso de anchos por runa distintos.
- Nuevo `test_ellipsize_measure_count`: un `width` falso que cuenta llamadas; para un texto de 200 runas que no cabe,
  como mucho `2 + ceil(log2(201))` medidas (hoy son ~200).
- Si `draw_text_fit` pasa a devolver si recortó, lo cubre un test del helper puro que use (no de raylib).
- `ui_timing_report` por sección: muestras conocidas → p50/p95/max por sección y total.
Evidencia: `./build.sh ci` verde, `./build.sh smoke` exit 0, números antes/después en el PR, capturas idénticas.

## Riesgos
- La hipótesis puede no explicar todo el coste (p. ej. `GetGlyphIndex` lineal dentro de `MeasureTextEx` y `DrawTextEx`
  o los cortes de lote): por eso el paso 1 mide primero y el 4 limita lo que se arregla en este PR.
- La búsqueda binaria depende de la monotonía del ancho; se documenta en el comentario de `ellipsize` y el test de
  equivalencia lo comprueba.
- Xvfb/llvmpipe no es la máquina de Ander: el «hecho» se decide con su medida.
- PR > 400 líneas: si los pasos 1-3 ya lo llenan, el 4 va a otro PR (`#317, 2/2`).

## Criterio de hecho
`./build.sh ci`, `./build.sh smoke` y CI verdes; `test-golden` sin cambios; capturas antes/después idénticas;
p95 del total < 1 ms en el M3 de Ander con `-debug -o:speed` (o escalado con números); tabla por sección en
`docs/architecture.md`; `code-reviewer` (sonnet) sin bloqueantes.
