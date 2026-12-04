### Changed
- Modern renderer: the body pass keeps the colour of the step that hits instead of evaluating the SDF again, and the four samples of the normal share one pass over the primitives; same image (#264).
- Modern renderer: the bodies and their shadows are marched with over-relaxed sphere tracing and hit thresholds sized to the pixel footprint and the shadow map texel: silhouettes and shadow edges shift by a fraction of a pixel, and the frame's p95 on an Apple M3 drops from 21.4 to 18.1 ms (#264).
