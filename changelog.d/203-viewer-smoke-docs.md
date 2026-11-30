### Added
- `./build.sh smoke`: the debug viewer on the real database under Xvfb (a playing step, a position at rest, the
  default database); the CI `build` job (ubuntu, debug) runs it instead of the placeholder smoke test (#203).
- Debug builds: `--actions <names>` and `--screenshot <file>` (used for `docs/screenshots/`); release builds reject them (#203).
