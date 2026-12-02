### Added
- Modern renderer: shadows from the key light. Both players cast shadows on the mat and on each other (a shadow map
  made by raymarching the same body shapes from the light, with soft PCF edges). The shadow follows the camera's yaw
  and stays on the mat whatever the pitch (#237).
