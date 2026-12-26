### Changed
- `ellipsize` finds the longest fitting prefix with a binary search (O(log n) text measures instead of O(n)), same result (#317).
- `--ui-timing` also prints one line per section (logic, mini-map draw, panel draw) (#317).
