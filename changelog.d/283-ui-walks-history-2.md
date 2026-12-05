### Added
- Viewer history (`src/ui/viewer.odin`): every arrival (N, the end of a walk, a jump) is recorded, up to
  `HISTORY_MAX` (200) nodes. Alt+← / Alt+→ jump back and forward, never walking; during a walk or a step they cancel
  it without recording it. A History tab in the side panel lists the visited nodes, newest first, with the current one
  highlighted; clicking an entry or its Back / Forward buttons jumps there (#283).

### Changed
- `viewer_goto` and `viewer_set_preview` reject a reversed step of a one-way edge (#283).
