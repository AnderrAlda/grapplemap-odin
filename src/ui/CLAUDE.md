# ui
- La lógica (navegación, historial, filtros) va separada del dibujo y tiene tests unitarios sin render.
- Estado en `App_State` explícito; sin globales. Atajos y presets de cámara definidos como datos.

## Ficheros
- `viewer.odin`: `Viewer` (nodo actual, opciones de transición, reproducción por tiempo, chaser, espejo/swap), `viewer_init`, `viewer_apply(Action)`, `viewer_update(dt)`, `viewer_scrub*`. Sin raylib. **Un `Viewer` solo se usa por puntero**: `playing.path` apunta a `path[:]`; copiarlo mientras suena un paso deja el slice colgando. Opciones = `outgoing` + `incoming` sin repetir (incluye el inverso de las bidireccionales).
- `input.odin`: `BINDINGS` (teclas de acciones) y `CAMERA_KEYS`/`CAMERA_RESET_KEY` (cámara), todo como datos, `action_for` (pura), `poll_actions` (raylib, sin test), `ACTION_NAMES` y `actions_from_names` (pura: los nombres de `--actions M,S,Tab`, solo debug).
- `camera_control.odin`: `Camera_Input` → `camera_apply`, `camera_reset`; velocidades por segundo con su línea del original; mínimos propios (`CAMERA_MIN_DISTANCE`, `CAMERA_WHEEL_STEP`) documentados como nuestros.
- `font.odin`: Inter Regular incrustada con `#load` (`assets/fonts/`, ver `docs/ASSETS.md`); `font_codepoints` (ASCII + no-ASCII de las descripciones + `…`, pura), `font_load(codepoints, dpi_scale)` (solo el raster se multiplica por el DPI; el layout va en unidades de pantalla), `font_unload`.
- `widgets.odin`: `Rect`, `Mouse_State` (lo rellena el shell una vez por frame), `button_update`/`slider_update` (puras, con tests: pulsar y soltar dentro; arrastre fuera del carril acotado a [0, 1]; `began`/`ended` para el scrub), `ellipsize` (pura, con función de ancho) y `draw_*`. Colores y tamaños `HUD_*`.
- `hud.odin`: `hud_layout` (pura: barra inferior, tooltip de teclas, caption, lista de transiciones con scroll; el slider tiene `h = 2*HUD_KNOB_RADIUS` e inset horizontal para que el pomo no sobresalga), `hud_update` (ratón → mismos `viewer_apply`/`viewer_scrub*` que las teclas; doble clic en una fila = reproducir), `hud_captures_mouse` (la cámara ignora arrastre y rueda sobre el HUD o tras un clic que empezó en él), `hud_draw`. Los textos de ayuda salen de `BINDINGS`.
