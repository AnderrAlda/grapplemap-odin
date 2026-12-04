# Phase 4 screenshots

Before/after of the modern look (reference = before, modern = after). Debug build without ASan, under Xvfb (Mesa llvmpipe), 1280×720,
real DB. No GIF: neither `ffmpeg` nor `magick` is available in the environment.

| File | Command |
|---|---|
| `p96-reference.png` | `grapplemap --image p96 p96-reference.png --style reference --size 1280x720` |
| `p96-modern.png` | `grapplemap --image p96 p96-modern.png --style modern --size 1280x720` |
| `t337-night.png` | `grapplemap --show t337 --frames 4 --actions Tab --screenshot t337-night.png` |
| `t337-day.png` | same with `--actions Tab,T` |
| `t337-classic.png` | same with `--actions Tab,T,T` |
| `t337-ghost-p0.png` | same with `--actions Tab,G` (ghost on player 0) |
| `t337-ghost-p1.png` | same with `--actions Tab,G,G` (ghost on player 1) |
| `t337-playing.png` | same with `--actions Tab,Enter` (a frame of the playing transition) |
