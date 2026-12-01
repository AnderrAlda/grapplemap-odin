### Added
- Modern renderer: alpha-to-coverage edge antialiasing for the raymarched bodies when drawn with `aa` (window with
  MSAA): a ray that misses within one pixel footprint writes partial coverage, and the proxy boxes grow by that
  footprint; offscreen images (`--image --style modern`) still discard every miss (#235).

### Changed
- Modern renderer: rim exponent `RIM_POWER` back to 3; the GLSL literal-constant test skips structural literals
  instead of forcing visual values around them (#235).
