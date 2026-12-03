### Added
- `G` cycles a translucent ghost player in the viewer's modern renderer (none → player 0 → player 1, named by colour, also with swap on): drawn last with alpha blending and a brighter fresnel edge, so the grips of the body behind it stay readable; it still casts its shadow and AO. Like `V`/`T`, it is absent without the modern renderer (#238).
