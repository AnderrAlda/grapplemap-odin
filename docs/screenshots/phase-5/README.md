# Phase 5 screenshots

Debug build, Xvfb (llvmpipe), real DB, as `docs/screenshots/phase-4/README.md`.

| File | Command |
|---|---|
| `p96-panel-open.png` | `grapplemap --show p96 --frames 6 --screenshot p96-panel-open.png` (1280×720) |
| `p96-panel-closed.png` | same with `--actions P` |
| `p96-panel-overlay-800x500.png` | same as the first on an 800×500 screen (the panel overlays the scene) |
| `p96-help.png` | `grapplemap --show p96 --frames 8 --actions F1 --screenshot p96-help.png` (1280×720) |
| `p96-preset-top.png` | `grapplemap --show p96 --frames 40 --actions 5 --screenshot p96-preset-top.png` (top-down preset, eased to its end) |
| `t337-history-tab.png` | `grapplemap --show t337 --frames 8 --actions N,Enter,N,AltLeft --screenshot t337-history-tab.png` (1280×720) with `panel.tab = .History` added locally after `ui.panel_init` in `src/viewer_app.odin` (no key switches tabs): three entries, the cursor on the middle one |
| `p96-minimap.png` | `grapplemap --show p96 --frames 8 --screenshot p96-minimap.png` (1280×720): the mini-map bottom-right of the scene, p96 at its centre (#285) |
| `p96-search.png` | `grapplemap --show p96 --frames 8 --actions CtrlF --screenshot p96-search.png` (1280×720): the Search tab with the field focused and the empty query's list (typing is not scriptable) |

`p96-panel-overlay-800x500.png` was retaken in #282: the panel now ends above the bar, so Play, the slider and the hint line show.
