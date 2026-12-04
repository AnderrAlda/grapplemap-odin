# Phase 4 screenshots

Before/after of the modern look (reference = before, modern = after). Debug build without ASan (`odin build src -collection:app=src -vet -strict-style -warnings-as-errors -debug -out:grapplemap`, as `./build.sh smoke`; ASan reports the GL driver's leaks at exit), under Xvfb (Mesa llvmpipe), 1280×720,
real DB. No GIF: neither `ffmpeg` nor `magick` is available in the environment.

Viewer shots use `Tab`, which selects the next transition (t381) in the list of the t337 position; `t337-playing.png` is t337 itself.

| File | Command |
|---|---|
| `p96-reference.png` | `grapplemap --image p96 p96-reference.png --style reference --size 1280x720` |
| `p96-modern.png` | `grapplemap --image p96 p96-modern.png --style modern --size 1280x720` |
| `t337-night.png` | `grapplemap --show t337 --frames 4 --actions Tab --screenshot t337-night.png` |
| `t337-day.png` | same with `--actions Tab,T` |
| `t337-classic.png` | same with `--actions Tab,T,T` |
| `t337-ghost-p0.png` | same with `--actions Tab,G` (ghost on player 0) |
| `t337-ghost-p1.png` | same with `--actions Tab,G,G` (ghost on player 1) |
| `t337-playing.png` | `grapplemap --show t337 --frames 12 --screenshot t337-playing.png` (t337 playing) |
