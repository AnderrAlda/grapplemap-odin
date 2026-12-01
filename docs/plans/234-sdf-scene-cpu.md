# Plan: #234 feat(render): SDF scene on the CPU, themes and light rig
Spec: docs/specs/phase-4-modern-look.md (deliverable 2; "Scope" → `sdf.odin`, `theme.odin`, `light_rig.odin`;
"End-to-end verification" point 2) · ADR 0008 (#233, written in parallel; its blending item is the contract) ·
review points: #6 comment 7311664551 · `src/render/mesh.odin` (`build_body`, `fat_triangle_points`),
`src/render/constants.odin` (`FAT_TRIANGLES`), `src/render/camera.odin` · `core.SEGMENTS`, `core.JOINT_DEFS`,
`core.PLAYER_COLORS`

No GL anywhere in this issue. Model: opus. Two PRs, same worker, sequential (the spec deliverable is ≈ 600 lines with
tests): **PR 1** = `theme.odin` + `light_rig.odin`; **PR 2** = `sdf.odin`, branched from `main` after PR 1 merges.

## Pasos
### PR 1: themes and light rig
1. **`src/render/theme.odin`**: `Theme :: struct {name: string, background_top, background_bottom, mat, mat_seam:
   core.V3, players: [core.PLAYER_COUNT]core.V3, key, fill, rim, ambient: f64}`; `Theme_Id :: enum {Night, Day,
   Classic}` (Night first = default). Presets as named constants. **Check in the Odin compiler/docs** whether a
   `@(rodata)` global initialiser may reference `core.PLAYER_COLORS` (a variable, not a constant); if not, expose
   `theme_preset(id: Theme_Id) -> Theme` that fills Classic's `players` from `core.PLAYER_COLORS` at run time. Never
   copy the colour literals.
2. **`src/render/light_rig.odin`**: `Light_Rig :: struct {key, fill, rim: core.V3}` (unit vectors **toward** the
   light, world space); `light_rig(cam: Camera) -> Light_Rig`.
   - View basis from `camera.orientation` (x = yaw, y = pitch; `model_view` = `T·X(pitch)·Y(yaw)·T(−offset)`): the
     world-space direction of a view-space vector is `Yᵀ(yaw)·Xᵀ(pitch)·v`. Reuse `xrot`/`yrot`/`mat_mul` (trig via
     `core.cr_sin`/`cr_cos`, never `core:math`, as `camera.odin`).
   - Fill and rim: fixed view-space directions (`FILL_DIR_VIEW`, `RIM_DIR_VIEW`, named, normalised) rotated by the
     full view.
   - Key: azimuth `yaw + KEY_AZIMUTH_OFFSET` (to the viewer's left; fill on the right), elevation
     `SHADOW_ELEVATION`; independent of pitch and zoom. `light_rig_shadow_dir` = key (one source, no duplicate
     formula).
3. Tests (`theme_test.odin`, `light_rig_test.odin`), `src/render/CLAUDE.md` bullets, `changelog.d/234-sdf-scene-cpu.md`.

### PR 2: SDF scene
4. **`src/render/sdf.odin`**, all `f64`, zero allocations (fixed arrays):
   - `Sdf_Kind :: enum u8 {Round_Cone, Slab, Sphere}`; `Sdf_Group :: enum u8 {Torso, Attached, Other}` (blend class);
     `Sdf_Prim :: struct {kind, group, p: [3]core.V3, r: [3]f64, color: core.V3}` (cone uses `p[0..1]`, sphere
     `p[0]`).
   - `SDF_PRIMS_PER_PLAYER :: 27`; `Sdf_Scene :: struct {prims: [core.PLAYER_COUNT][SDF_PRIMS_PER_PLAYER]Sdf_Prim,
     count: [core.PLAYER_COUNT]int}` (count < 27 never happens on valid input, but cones may become spheres).
   - `sdf_scene_build(pos, theme: Theme, out: ^Sdf_Scene)`: per player, each visible `core.SEGMENTS` entry →
     one cone, or two through `(a + b) / 2` with `mid_radius` (same split as `build_body`); then the five
     `FAT_TRIANGLES` as slabs with `JOINT_DEFS` corner radii. Groups: the three torso/pelvis slabs → `Torso`; cones
     with an end at a torso slab corner joint (Shoulder–Elbow at the shoulder, the hip half of Knee–Hip, the neck half
     of Neck–Head) → `Attached`; everything else, incl. foot slabs → `Other`. Colour = `theme.players[p]`.
     Degenerate cone (`|a − b| ≤ |r_a − r_b|`, incl. coincident joints) → `Sphere` of the larger end, no assert.
   - Distance functions: `sd_round_cone` (exact round cone, port a known formula and cite it in a comment),
     `sd_slab` = `d_tri(p) − r(q)` with `q` the closest point on the triangle and `r(q)` barycentric of the corner
     radii, `sd_sphere`. `smin_poly(a, b, k)` with `smin(a, a, k) = a − k/4`.
   - `sdf_eval(scene, player, p) -> f64` = `min(smin(min Torso, min Attached, SMOOTH_K), min Other)` — exactly ADR 0008's
     formula; slab ↔ slab hard `min` (review point 1). `SMOOTH_K :: 0.04` (m; bulge ≤ 1 cm), `SLAB_STEP_SCALE :: 0.8`
     as starting values with a comment that #235 tunes them.
   - `sdf_player_bounds(scene, player) -> Aabb` (`Aabb :: struct {min, max: core.V3}`): every primitive's extent
     (cone/sphere: ends ± r; slab: corners ± r) grown by `SMOOTH_K`.
   - `sdf_pack(scene, out: []f32) -> int` (returns floats written; `out` too small = returns 0, caller's error):
     `SDF_TEXELS_PER_PRIM :: 4` RGBA texels per primitive, player 0 then player 1:
     texel 0 `(p0, r0)`, texel 1 `(p1, r1)`, texel 2 `(p2, r2)`, texel 3 `(color, f32(kind) + 4·f32(group))`, so the
     shader decodes `kind = tag mod 4`, `group = tag / 4`. `SDF_PACK_FLOATS` constant for the full size. Document the
     layout in a comment: it is the contract with #235's GLSL.
5. Tests (`sdf_test.odin`), `src/render/CLAUDE.md` bullet, `changelog.d/234-sdf-scene-cpu-2.md`.

## Ficheros a tocar
PR 1: `src/render/theme.odin`, `src/render/theme_test.odin`, `src/render/light_rig.odin`,
`src/render/light_rig_test.odin`, `src/render/CLAUDE.md`, `changelog.d/234-sdf-scene-cpu.md`, this plan.
PR 2: `src/render/sdf.odin`, `src/render/sdf_test.odin`, `src/render/CLAUDE.md`, `changelog.d/234-sdf-scene-cpu-2.md`.
Not touched: `src/core/`, `mesh.odin`, `reference.odin`, `image.odin`, shaders, `src/ui`, `main.odin`, `build.sh`,
`tests/golden/`, `reference/`, `.github/`, `docs/adr/` (#233's).

## Tests a escribir primero
Hand-built positions (no DB, no file system); tolerances only where the spec says ≈, written as a named `EPS` with
the reason; tracking allocator (zero leaks).
- PR 1:
  - `THEMES[.Classic].players == core.PLAYER_COLORS` (the global works; no `theme_preset`); Night is the zero/default id; every preset has a name.
  - `light_rig`: unit vectors; fill/rim angle to the view direction equals the constant's angle for several
    yaw/pitch; changing pitch leaves `key` unchanged; changing yaw by θ rotates `key` by θ about +y; key elevation =
    `SHADOW_ELEVATION`; `shadow_dir == key`.
- PR 2 (`sdf_eval` at hand-computed points, spec verification 2):
  - inside a joint and on a limb axis: `< 0`;
  - a point between the two players: `> 0`; the other player's primitives never affect `sdf_eval(…, player, …)`;
  - wrist + `r_wrist` along a direction away from the limb: `≈ 0` (no bulge);
  - interior point of a torso slab face + `fwd·r(q)`, away from attached limbs: `≈ 0`;
  - foot slab: **toe** corner + `fwd·r_toe` on the side away from the ankle (review point 3; not the ankle, which
    can fall inside the Ankle–Knee cone): `≈ 0` (the Toe–Heel round cone gives ≈ −6 µm there; use `EPS = 1e-5`);
  - at a Neck / shoulder / hip corner: value in `[−SMOOTH_K/4, 0]`;
  - on the shared shoulder edge of the two torso slabs and at `Core`: no bulge from slab ↔ slab (hard `min`);
  - degenerate cone (coincident joints, and `|a − b| ≤ |r_a − r_b|`): equals the larger sphere's distance;
  - `smin_poly(a, a, k) == a − k/4`; `smin_poly(a, b, k) == min(a, b)` when `|a − b| ≥ k`.
  - `sdf_scene_build`: 27 primitives per player, 22 cones + 5 slabs; group counts (3 Torso, 5 Attached).
  - `sdf_player_bounds`: contains every primitive's extent + `SMOOTH_K`; sample points outside the box have
    `sdf_eval > 0`.
  - `sdf_pack`: returns `SDF_PACK_FLOATS`; layout of the first cone and first slab texel by texel; tag decodes back
    to kind/group; too-small `out` returns 0.

## Riesgos
- Slab `d` is not an exact distance: tests at exact surface points are fine; the march's step scale is #235's.
- Round-cone formula sign/branch errors: test both end caps and the slanted side by hand values.
- `fwd` orientation of `fat_triangle_points` depends on winding; tests compute it from the same triangle, not assume.
- Starting values of `SMOOTH_K`/`SLAB_STEP_SCALE` may change in #235; tests use the constants, not literals.
- ADR 0008 written in parallel: if its blending formula changes in review, align `sdf_eval` before PR 2 is ready.

## Criterio de hecho
Per PR: `./build.sh ci` and CI green with the new tests (red first); zero leaks; no allocations in `sdf_scene_build`/
`sdf_eval`/`sdf_pack`; `code-reviewer` (opus, `render`) without blockers; `src/render/CLAUDE.md` and changelog
fragment updated. PR 2 references the layout comment that #235 will consume.
