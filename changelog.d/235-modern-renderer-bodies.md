### Added
- `grapplemap --image … --style modern|reference`: the image on the modern render path (so far the theme's
  gradient background only; the bodies follow) or on the reference one, the default; any other value is a usage
  error (exit 6), a modern renderer failure exit 7 (#235).
- `render`: `Modern_Renderer` (`modern_init`/`modern_destroy`/`modern_draw_scene`) with the gradient background pass
  and the per-frame SDF data texture (`RGBA32F`), shaders with the Odin constants injected as `#define`s, and
  `render_image_modern` (#235).
