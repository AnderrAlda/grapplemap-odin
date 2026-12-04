# 0008. Modern render path
Status: Accepted (decisions approved in the phase 4 spec, `docs/specs/phase-4-modern-look.md`, PR #232)
Date: 2026-12-01

## Context
Paths `src/…` are this repo's; paths `vendor/…` are in the pinned Odin distribution (`.odin-version`, raylib 6.2);
`§` refers to `docs/original.md`.

ADR 0006 decision 1 split rendering into two paths over the same `core` data. The **reference path** (phase 3)
reproduces the original's images and is guarded by the golden images; the **modern path** was left free ("free look,
never compared with the oracle"). Phase 4 builds it and makes it the viewer's default. The reference path,
`render_image`, `--image`'s default output and `tests/golden/` stay exactly as they are.

What the body is made of (§7.1, `src/render/mesh.odin` `build_body`, `src/core/types.odin`):
- Per player, 15 visible `SEGMENTS`; the seven with a `mid_radius` (Ankle–Knee, Knee–Hip and Elbow–Wrist on each
  side, and Neck–Head) are drawn as two pillars through `(a + b) / 2`, so **22 truncated cones** per player.
  Shoulder–Elbow has no mid radius: the upper arm is one cone.
- Five fat triangles per player (`FAT_TRIANGLES`, `src/render/constants.odin`): pelvis `(LeftHip, Core, RightHip)`,
  two torso slabs `(LeftShoulder, Neck, RightShoulder)` and `(LeftShoulder, Core, RightShoulder)`, which share the
  shoulder edge, and one per foot `(Ankle, Heel, Toe)`. Torso and pelvis share `Core`. Each corner has its joint's
  radius, and the slab is `2·r` thick at each corner.
- The pillars are uncapped and the slabs are flat prisms: the 23 joint spheres per player close the joins and round
  the corners.

What the pinned GL stack offers, checked in the sources:
- raylib's OpenGL 3.3 backend: the pinned `libraylib.a`'s default shaders are `#version 330` (ADR 0006, "Context"),
  and so are ours (`src/render/shaders/reference.*`).
- **MSAA 4×** through the window hint `ConfigFlag.MSAA_4X_HINT` (`vendor/raylib/raylib.odin:523`); the viewer already
  sets it (`src/viewer_app.odin:18`), and `libraylib.a` logs `DISPLAY: Trying to enable MSAA x4`.
- **Alpha-to-coverage**: `gl.SAMPLE_ALPHA_TO_COVERAGE` (`vendor/OpenGL/constants.odin:608`), enabled through
  `vendor:OpenGL`, which `render` already loads (`gl.load_up_to` in `src/render/reference.odin:195`); `rlgl` has no
  setter for it.
- **Float textures**: `PixelFormat.UNCOMPRESSED_R32G32B32A32` (`vendor/raylib/raylib.odin:807`, `gl.RGBA32F` in
  `vendor/OpenGL/constants.odin:894`) through `rlgl.LoadTexture`/`UpdateTexture`
  (`vendor/raylib/rlgl/rlgl.odin:544,547`). The pinned `libraylib.a` has refusal messages only for compressed formats
  (`GL: DXT … not supported` etc.), none for float ones.
- Depth textures and framebuffers (`rlgl.LoadTextureDepth`, `LoadFramebuffer`, `rlgl.odin:545,556`), face culling with
  a selectable face (`SetCullFace`, `CullMode.FRONT`, `rlgl.odin:380-383,469`) and depth-write control
  (`EnableDepthMask`/`DisableDepthMask`, `rlgl.odin:465-466`).
- `gl_FragDepth` and `texelFetch` are built-ins of GLSL 3.30 core and of GLSL ES 3.00 (language features, not
  library ones: nothing to check in `vendor/`).

**Phase 7 constraint** (wasm): WebGL 2 is OpenGL ES 3.0. The shaders stay GLSL 330 but use nothing ES 3.0 lacks: no
large uniform arrays, no filtering of float textures, no float render targets.

## Decision
1. **Bodies are raymarched as a signed distance field (SDF)** in a fragment shader, from `core`'s joints and radii.
   Primitive model, per player (`src/render/sdf.odin`, about 27 primitives):
   - **22 round cones**, the visible limbs, a limb with `mid_radius` split at `(a + b) / 2` as in `build_body`.
   - **5 slabs**, the fat triangles of `FAT_TRIANGLES`, with **per-corner radii**:
     `d(p) = d_tri(p) − r(q)`, `r(q)` the barycentric interpolation of the corner radii at the closest point `q` of
     the triangle. Same `2·r` thickness at each corner as the original's slab. `d` is not an exact distance (its
     Lipschitz constant is above 1), so the march scales its step by `SLAB_STEP_SCALE` < 1.
   - No joint spheres: every joint is the end of a visible limb or a slab corner, and a round cone or a
     per-corner-radius slab already contains its end and corner spheres.
   - **`Sphere`** only as the fallback of a degenerate round cone (coincident joints, or `|a − b| ≤ |r_a − r_b|`): the
     larger end sphere. That input is reachable, not an invariant: no assert.
2. **Blending rule**, within one player only. **The two players never blend**: each player's proxy (decision 4)
   marches its own SDF, and they meet through the depth buffer.
   - **slab ↔ slab: hard `min`.** The two torso slabs share the shoulder edge, and torso and pelvis share `Core`; a
     smooth union there would bulge by `SMOOTH_K/4` along the seams.
   - **cone ↔ cone, and foot slab ↔ foot cones: hard `min`.** They share the joint's sphere, so they meet exactly
     with no bulge.
   - **Quadratic polynomial `smin` only between the torso/pelvis slab group and the cones attached to it**: the neck
     half of Neck–Head, each upper arm (Shoulder–Elbow), and the hip half of each thigh (Knee–Hip).
     `smin(a, b, k) = min(a, b) − h²·k/4`, with `h = max(k − |a − b|, 0)/k`.
   - Resulting formula, per player:

     ```
     d = min( smin( min(torso and pelvis slabs), min(attached cones), SMOOTH_K ),
              min(other cones, foot slabs) )
     ```
   - **Bulge**: `smin(a, a, k) = a − k/4`, so the surface grows by at most `SMOOTH_K/4`, and only near Neck, the
     shoulders and the hips (but see the self-contact exception below). Wrists, fingers, ankles, heels and toes keep
     the original's radii exactly.
   - **Self-contact exception** (accepted): an attached limb lying against its own torso (an upper arm on the ribs,
     a thigh on the pelvis) also gets a fillet where it touches, because `smin` does not know where the junction
     is. A non-attached part (a hand or forearm on its own chest) meets the torso with a hard `min`: a crisp line,
     like the contact between players.
   - The formula and the `smin` above are the contract between the CPU mirror (`sdf_eval`) and the GLSL;
     `SMOOTH_K`'s value is tuned in deliverable 2 (`sdf.odin`).
3. **The primitives go in an `RGBA32F` data texture**, read with `texelFetch` (no filtering), both players in one
   texture (about 54 primitives), uploaded per frame with `UpdateTexture`. No uniform arrays: they would hit ES 3.0's
   uniform limits. The layout is `sdf_pack`'s, unit-tested. Since #264 it also holds, after the primitives, one row
   per limb and player (`Sdf_Limb`: bounding sphere and slot range), for the exact limb cull of `sceneDist` and the AO.
4. **One proxy box per player** (`sdf_player_bounds`: every primitive plus `SMOOTH_K`), drawn with **front-face
   culling, so only back faces** are rasterised.
   - The ray starts at `max(near plane, box entry)`, which also covers a camera inside the box.
   - The march runs at most `MAX_STEPS`, hit at `HIT_EPS`; a march that ends at `MAX_STEPS` without converging is a
     miss (no speckles). Since #264 (#270) it is over-relaxed (Keinert et al. 2014: each step × `MARCH_OMEGA`; a
     point inside the body, or whose safe sphere misses the previous one, falls back to the plain step and ω = 1 for
     the rest of the ray), and the hit threshold grows with the pixel footprint in the body pass
     (`max(HIT_EPS, HIT_FOOTPRINT·footprint)`) and with the shadow map texel in the shadow pass (`SHADOW_HIT_TEXELS`).
   - A hit writes `gl_FragDepth` with the same projection (the original's matrices, `camera.odin`) as the mat and
     grid, so bodies sink into the mat and into each other correctly.
5. **Shadows: a shadow map of the key light, rendered by marching the same SDF** into a depth texture of
   `SHADOW_MAP_SIZE`. Both players cast, the ghost included. PCF lookups on the mat and on the bodies. The
   orthographic frustum fits the union of both players' bounds each frame, with a minimum size, not the mat, so the
   shadow resolution does not depend on where the players stand.
6. **Ambient occlusion is analytic** over both players' primitives (sphere/capsule occlusion formulas), a slab
   occluding as its three corner spheres. No G-buffer, no noise.
7. **The light rig is attached to the camera** (`src/render/light_rig.odin`, unit-tested):
   - fill and rim at fixed angles relative to the full view;
   - the **key** is also the shadow direction, built from the camera's **yaw only** and a fixed `SHADOW_ELEVATION`,
     so the diffuse `n·L` and the shadow map always agree, and the shadow stays on the mat whatever the pitch.
8. **Antialiasing: alpha-to-coverage under the window's MSAA 4×.** The coverage comes from the closest approach along
   the ray, so a ray that misses but passes within a pixel's footprint writes partial coverage; only a ray farther
   away is discarded. It is order-independent among the opaque bodies (no halo where one player's edge overlaps the
   other). Offscreen images (`render_image_modern`) have no MSAA: their antialiasing is the 2× render and truncating
   2×2 downsample of `render_image`. With a single sample per pixel alpha-to-coverage changes nothing, so a
   near-miss fragment would be written fully opaque and fatten the silhouette: the offscreen pass treats near misses
   as misses (deliverable 3 sets the exact rule). Offscreen targets use raylib's 24-bit depth: a 16-bit step is about
   1.4 cm at 3 m with near 0.01, which would make contact lines jagged.
9. **Themes are presets in code** (`src/render/theme.odin`, `THEMES`): Night (dark, the default), Day (light) and
   Classic (`core.PLAYER_COLORS`, not redefined, on a white background). All values are named constants. No theme
   files.
10. **Ghost player**: drawn last, alpha-blended at `GHOST_ALPHA` (≈ 0.4) plus a fresnel edge term, depth test on and
    depth write off. It still casts its shadow and its AO: it is still there.
11. **Fallback to the reference path**:
    - `modern_init` failing (shaders that do not compile or link, no float data texture): the viewer prints one
      warning and runs on the reference path, with V disabled and absent from the HUD tooltip. Exit 0.
    - A `modern_draw_scene` error at runtime: exit 7, as `draw_scene` already is.
    - `--image --style modern` failing: exit 7.
12. **Shader hot reload in debug builds only** (`src/render/hot_reload.odin`, `when ODIN_DEBUG`): the shaders are found
    through `#directory`, their mtime polled every `HOT_RELOAD_INTERVAL`, a changed file recompiled. Missing files keep
    the embedded (`#load`) copy silently; a failed compile keeps the last good program and logs the GLSL error. Release
    builds compile none of it.
13. **No golden images for the modern path.** Its look changes while it is tuned. It is guarded by unit tests on the
    CPU mirror (`sdf_eval` in `f64`, the same formula as the GLSL), by `light_rig` and `THEMES` tests, by smoke runs
    and by screenshots in each PR.

Culling, depth, blending and alpha-to-coverage state are set explicitly by `render` and restored afterwards, never
left to raylib's defaults (ADR 0006, "Consequences").

## Alternatives
- **Dense capsule meshes** (high-tessellation cones and spheres per frame): visible seams where they intersect, no
  real fusion at the torso, and facets come back when zooming in.
- **Marching cubes over the SDF on the CPU**: smooth, but too much CPU per frame, and resolution-dependent.
- **`smin` everywhere** (one smooth union over all primitives): inflates every junction by `SMOOTH_K/4`, so wrists,
  ankles and toes would no longer have the original's radii.
- **Uniform arrays for the primitives**: simpler binding, but close to or over ES 3.0's uniform limits for phase 7.
- **SDF soft shadows** (a second march toward the light per pixel): nicer penumbras, but double the fill-rate cost,
  and the mat would need it too.
- **SSAO**: needs a G-buffer and a blur, is noisy, and costs a screen-space pass; the analytic form is exact for our
  primitives.
- **Lights fixed in world space**: physically consistent, but some views leave the visible side of a body in the
  dark, and a world-fixed shadow climbs the bodies at low pitch.
- **FXAA or another post-process AA**: an extra full-screen pass that blurs edges and detail alike; alpha-to-coverage
  needs no sorting, uses the MSAA the window already has and exists in GL 3.3 and ES 3.0.
- **Theme files**: need file I/O and a parser, and do not work as-is on wasm; theme editing waits for the editor phase.

## Consequences
- New files in `src/render`: `sdf.odin` (CPU scene, `sdf_scene_build`, `sdf_pack`, `sdf_player_bounds`, `sdf_eval`),
  `theme.odin`, `light_rig.odin`, `modern.odin` (`Modern_Renderer`), `hot_reload.odin`, and the shaders
  `modern_body.{vs,fs}`, `modern_mat.{vs,fs}`, `modern_bg.{vs,fs}`, `modern_shadow.fs`. Nothing new in `core`.
- The cost moves from vertices to fill rate: about 27 primitives × the march steps per covered pixel, plus about 54
  for AO. The back-face-only proxies bound it; the render bench (`bench-render`, #239) measures it against p95 ≤
  16.6 ms at 1920×1080 with MSAA 4×, and a miss is escalated with numbers.
- Phase 7 needs an ES 3.00 variant of the shaders; decisions 3 and 8 keep that a header change, not a redesign.
- The editor (phase 6) adds an `overrides` input to `sdf_scene_build` for joint colour overrides.
- The reference path, `render_image`, `--image`'s default and the golden images are unchanged.

### Open points
- The tuning values are named constants in code and are tuned in the deliverable PRs, not here: `SMOOTH_K`,
  `SLAB_STEP_SCALE`, `MAX_STEPS`, `HIT_EPS`, `MARCH_OMEGA`, `HIT_FOOTPRINT`, `SHADOW_HIT_TEXELS`, `SHADOW_MAP_SIZE`,
  `SHADOW_ELEVATION`, `GHOST_ALPHA`.
