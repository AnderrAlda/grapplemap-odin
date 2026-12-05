### Added
- Viewer walks (`src/ui/viewer.odin`): `viewer_goto` walks to a node or transition up to `WALK_MAX_STEPS` (4) steps
  away along `core.shortest_steps`, or jumps there when it is farther or unreachable. A walk ignores loop, plays at
  `WALK_SPEEDUP` (1.5×) the current speed and arrives on its own, then plays a target transition. N during a walk
  arrives at the end of the current step. `viewer_set_preview` draws a node or a looping transition without
  navigating. No UI calls them yet: Search (#284) and the mini-map (#285) will (#283).
