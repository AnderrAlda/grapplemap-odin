### Added
- `render`: the modern renderer's SDF scene on the CPU (`sdf_scene_build`, `sdf_eval`, `sdf_player_bounds`,
  `sdf_pack`): round cones and per-corner-radius slabs per player, smooth union only between the torso and the limbs
  attached to it, and the packed data-texture layout the shaders will read (#234).
