### Changed
- Modern renderer: the SDF and the analytic AO skip whole limbs (torso, head, each arm, each leg) whose bounding sphere is too far to change the result, so the body and shadow passes evaluate far fewer primitives per step; same image (#264).
