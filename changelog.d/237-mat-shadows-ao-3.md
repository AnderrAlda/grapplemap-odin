### Added
- Modern renderer: contact ambient occlusion. Where the players touch each other, in the body's creases (neck,
  armpits, hips) and under knees and feet on the mat, the ambient and fill light darken softly. It is computed
  analytically from the body shapes, with no screen-space effect, so it does not flicker or change with the
  camera (#237).
