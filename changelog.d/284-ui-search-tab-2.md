### Added
- Search tab in the side panel (first tab; the panel still starts on Position): Ctrl+F or a typed `/` opens the panel
  on it and focuses the field, typing filters at once, tag chips include or exclude, `Refine` adds chips with counts,
  ↑/↓ or hovering a result previews it and Enter or a click walks or jumps there and switches to Position (#284).
- The help overlay lists `Ctrl+F or /` and the search's mouse gestures (#284).

### Changed
- The clipboard is read only for Ctrl+V while the search field is focused (#295).

### Fixed
- Closing the panel with P clears its mouse capture, so it cannot come back stale when the panel reopens (#302).
