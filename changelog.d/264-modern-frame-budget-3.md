### Changed
- Modern renderer: the body pass keeps the colour of the step that hits instead of evaluating the SDF again, and the four samples of the normal share one pass over the primitives; same image (#264).

### Added
- Modern renderer: an over-relaxed march with hit thresholds sized to the pixel footprint and the shadow map texel (`Modern_Renderer.relaxed`), off by default; `./build.sh bench-render` measures it in its own row (#264).
