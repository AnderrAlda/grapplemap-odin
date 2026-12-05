### Added
- Help overlay (`F1` or `?`, Esc closes), generated from the key bindings, the camera keys and the mouse gestures; it captures the mouse (#282).

### Changed
- The hint line shows only the essentials plus `F1/? help`; the full list lives in the help overlay (#282).
- With a narrow window the panel overlays the scene but stops above the bar, so Play, the slider and the hints stay usable (#296).

### Fixed
- A camera preset key pressed while dragging or holding an arrow is no longer cancelled in the same frame; `5` during an ease to N/E/S/W keeps the yaw that ease was heading to (#282).
