### Changed
- `./build.sh bench-render` draws into its own 1920×1080 framebuffer with 4× MSAA, whatever the window or screen size, and prints the modern path's GPU time per pass (`GL_TIME_ELAPSED` queries) (#264).
