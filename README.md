# grapplemap-odin

A modern viewer (and, later, editor) for graphs of grappling positions, reimplemented in
[Odin](https://odin-lang.org) with raylib. Based on the data and ideas of
[GrappleMap](https://github.com/Eelis/GrappleMap) by Eelis (public domain).

> Status: Phase 5 (UX: side panel, search, history, mini-map, camera presets and help). Browse the position graph, play transitions and save images, with a modern SDF-raymarched renderer (default) or the reference one. See [docs/](docs/) and the GitHub issues.

## Requirements

- Odin **dev-2026-11a** (pinned in `.odin-version`). Install: <https://odin-lang.org/docs/install/>
  (macOS: `brew install odin`; Linux/Windows: release archive from <https://github.com/odin-lang/Odin/releases>).
- `odinfmt` and `ols` from <https://github.com/DanielGavin/ols> (formatting and language server).
- `jq` (used by the Claude Code hooks), `git`, `gh` (optional).

## Build, run, test

The original GrappleMap lives in `reference/GrappleMap` as a pinned, read-only submodule. Clone with
`--recurse-submodules`, or run `git submodule update --init` (`./build.sh setup` does it too).

```sh
./build.sh setup        # activate git hooks (core.hooksPath=.githooks) and init the reference submodule
./build.sh debug        # debug build (+ AddressSanitizer on Linux/macOS)
./build.sh release      # optimized build
./build.sh run          # build debug and run
./build.sh test         # unit/property/round-trip/robustness/fidelity tests
./build.sh smoke        # the viewer on the real database under Xvfb (needs the submodule)
./build.sh test-golden  # golden images (--update to regenerate, explicit only)
./build.sh bench        # benchmarks
./build.sh bench-render # per-frame render time of t337, reference vs modern (needs a display and the submodule)
./build.sh check        # odin check with -vet -strict-style -warnings-as-errors
./build.sh fmt          # format;  fmt-check: verify only
./build.sh ci           # everything CI runs, locally
./build.sh worktree <branch>   # git worktree in ../grapplemap-odin-wt/
```

## The viewer

`./build.sh run` opens the viewer on `reference/GrappleMap/GrappleMap.txt` (or `--load <file>`; `--show p96` or `--show t337` starts
there). Keys: `Tab`/`Shift+Tab` choose a transition · `Enter` play · `N` arrive at the end · `Esc` back · `Space` pause ·
`[`/`]` speed · `L` loop · `M` mirror · `S` swap players · `V` modern/reference renderer · `T` theme (Night → Day → Classic) · `G` ghost (none → player 0 → player 1); `P` side panel (Search · Position · History) · `Ctrl+F` or `/` search · `Alt+←`/`Alt+→` history back/forward · camera: `1`–`4` face N/E/S/W, `5` top-down, drag, wheel, arrows, `Home`/`End`, `R` reset; the mini-map (bottom right) jumps on click. `F1` or `?` opens the full list of keys. The HUD bar and the
transition list do the same with the mouse. `grapplemap --image p96 out.png [--style modern|reference]` writes a position's image without opening a window (`--style` also picks the viewer's renderer; `modern` is the viewer's default). `V`, `T` and `G` need the modern renderer; if it fails to start the viewer falls back to the reference one with a warning.

Screenshots (reference vs modern, the three themes, the ghost): [docs/screenshots/phase-4/](docs/screenshots/phase-4/). Phase 5 (panel, search, history, mini-map): [docs/screenshots/phase-5/](docs/screenshots/phase-5/).

Windows: `build.bat` offers a subset (setup, check, fmt, debug, release, run, test, ci); the rest needs `build.sh` (WSL/Git Bash).

## Contributing

Trunk-based: short branches (`feat/…`, `fix/…`), squash-merge PRs with a Conventional Commit title,
never commit to `main`. See [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/ai-workflow.md](docs/ai-workflow.md).

## Credits

Data model and position database: [GrappleMap](https://github.com/Eelis/GrappleMap) by Eelis.
Third-party assets are listed in [docs/ASSETS.md](docs/ASSETS.md).

## License

[MIT](LICENSE) for the code. Original GrappleMap data is public domain.
