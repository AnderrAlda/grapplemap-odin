# Plan: #241 docs: phase 4 docs, screenshots and epic closing
Spec: docs/specs/phase-4-modern-look.md («Docs», «Acceptance» 6-7, deliverable 9) · ADR 0008 · precedente:
docs/plans/203-viewer-smoke-docs.md (capturas de la fase 3) · #264 (cerrado en ≈ 18 ms, seguimiento #271)

Model: sonnet. Empieza **después de que #270 esté mergeado** (la marcha relajada encendida y sus números cambian lo
que se documenta). Fuera de alcance: código Odin y shaders (solo docs y capturas), `tests/golden/`, `reference/`,
`.github/`; las comprobaciones a mano del criterio 6 de la spec las hace Ander (el PR las lista como checklist suyo).

## Pasos
1. **Inventario de lo desactualizado** (`grep` de `phase 3`, `Phase 3`, `hc`, teclas, `--style`, `bench-render`):
   `README.md` (estado «Phase 3» → fase 4; teclas V/T/G; `--image … --style modern`; `bench-render` en la lista de
   comandos), `docs/architecture.md` (los dos caminos de render con sus ficheros —`modern.odin`, `sdf.odin`, `ao.odin`,
   shaders—, los 5 pases, cull por miembros y marcha relajada en una línea cada uno, hot reload en debug, la fila del
   bench de render en la tabla de comprobaciones), `src/render/CLAUDE.md` y `src/ui/CLAUDE.md` (solo lo que falte tras
   #268/#270; no reescribir), `CLAUDE.md` (V/T/G, `--style` y `bench-render` ya están: verificar y no duplicar).
2. **Rendimiento**: una sección corta en `docs/architecture.md` (o en ADR 0008 como «Estado», si allí encaja mejor;
   decide y justifica) con la tabla del M3 a 1920×1080 MSAA 4× t337: 36,44 → 20,72 → 18,09 ms p95 (#265/#268/#270),
   objetivo 16,6 no alcanzado, cerrado por decisión de Ander con seguimiento en #271.
3. **Capturas** en `docs/screenshots/phase-4/` (PNG con commit; son docs, no goldens; ≤ ~8 × 200 KB), con el binario
   debug y `--screenshot`/`--actions` bajo Xvfb, o `--image --style modern|reference` donde baste:
   referencia frente a moderno (p96), los tres temas (t337 o p96), fantasma (jugador 0 y 1) y un frame de `t337`
   reproduciendo. Antes/después = referencia/moderno. GIF: solo si hay codificador en el entorno (`ffmpeg`/`magick` no
   están en el servidor hoy); si no, se dice en el PR, como en la fase 3. No se tocan las capturas por-PR existentes
   (`235-…`, `237-…`, `238-…`).
4. **Epic #6**: marcar cada casilla con su PR (`gh issue edit 6` sobre el cuerpo; el criterio de 60 fps se marca como
   «escalado con números: 18,09 ms, #264 → #271»). La casilla de docs queda para cuando este PR se mergee: el PR lo
   dice; no se cierra el epic desde el worker.
5. `changelog.d/241-phase-4-docs.md`. `./build.sh ci` (incluye `changelog-check`).

## Ficheros a tocar
`README.md`, `docs/architecture.md`, (quizá `docs/adr/0008-modern-render-path.md`, solo una sección de estado),
`src/render/CLAUDE.md`, `src/ui/CLAUDE.md`, `CLAUDE.md` (solo si falta algo), `docs/screenshots/phase-4/*.png`,
`changelog.d/241-phase-4-docs.md`, este plan. Cuerpo del issue #6.

## Tests a escribir primero
Ninguno nuevo (solo docs). Evidencia: `./build.sh ci` verde; la línea de comando exacta de cada captura en el PR.

## Riesgos
- Capturas no reproducibles del visor (cámara en tiempo real, ver #270): usar `--image` para las comparaciones y el
  visor solo para HUD/reproducción.
- Docs que repiten lo que ya dicen los CLAUDE.md anidados: enlazar en vez de copiar.
- PR > 400 líneas por las imágenes: las PNG no cuentan como líneas, pero mantener el texto corto.

## Criterio de hecho
`./build.sh ci` y CI verdes; capturas en `docs/screenshots/phase-4/` mostradas en el PR; docs sin referencias a la
fase 3 como estado actual; epic #6 con cada casilla enlazada; checklist manual de la spec (criterio 6) para Ander en
el PR; `code-reviewer` (sonnet) sin bloqueantes.
