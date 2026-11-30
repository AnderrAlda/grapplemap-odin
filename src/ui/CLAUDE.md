# ui
- La lógica (navegación, historial, filtros) va separada del dibujo y tiene tests unitarios sin render.
- Estado en `App_State` explícito; sin globales. Atajos y presets de cámara definidos como datos.

## Ficheros
- `viewer.odin`: `Viewer` (nodo actual, opciones de transición, reproducción por tiempo, chaser, espejo/swap), `viewer_init`, `viewer_apply(Action)`, `viewer_update(dt)`, `viewer_scrub*`. Sin raylib. **Un `Viewer` solo se usa por puntero**: `playing.path` apunta a `path[:]`; copiarlo mientras suena un paso deja el slice colgando. Opciones = `outgoing` + `incoming` sin repetir (incluye el inverso de las bidireccionales).
- `input.odin`: `BINDINGS` (teclas de acciones) y `CAMERA_KEYS`/`CAMERA_RESET_KEY` (cámara), todo como datos, `action_for` (pura), `poll_actions` (raylib, sin test).
- `camera_control.odin`: `Camera_Input` → `camera_apply`, `camera_reset`; velocidades por segundo con su línea del original; mínimos propios (`CAMERA_MIN_DISTANCE`, `CAMERA_WHEEL_STEP`) documentados como nuestros.
- `font.odin`: Inter Regular incrustada con `#load` (`assets/fonts/`, ver `docs/ASSETS.md`); `font_codepoints` (ASCII + no-ASCII de las descripciones + `…`, pura), `font_load(codepoints, dpi_scale)` (solo el raster se multiplica por el DPI; el layout va en unidades de pantalla), `font_unload`.
- `widgets.odin`: `Rect`, `Mouse_State` (lo rellena el shell una vez por frame), `button_update`/`slider_update` (puras, con tests: pulsar y soltar dentro; arrastre fuera del carril acotado a [0, 1]; `began`/`ended` para el scrub), `ellipsize` (pura, con función de ancho) y `draw_*`. Colores y tamaños `HUD_*`.
