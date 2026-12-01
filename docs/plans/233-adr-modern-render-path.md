# Plan: #233 docs(adr): ADR 0008 modern render path
Spec: docs/specs/phase-4-modern-look.md (deliverable 1; "Scope" → `docs/adr/0008-modern-render-path.md`, "Decisions
and trade-offs", "Edge cases") · ADR 0006 d1 · review points of the spec: #6 comment 7311664551 · docs/original.md §7.1

Docs-only PR. Model: opus. No code, no tests beyond `./build.sh ci` (changelog fragment format, links).

## Pasos
1. **`docs/adr/0008-modern-render-path.md`** (new), same shape and language as 0006/0007 (`Status`, `Date`,
   `Context`, `Decision`, `Alternatives`, `Consequences`). `Status: Accepted (decisions approved in the phase 4 spec,
   docs/specs/phase-4-modern-look.md, PR #232)`.
   - **Context**: ADR 0006 d1 left the modern path free; the reference path and the golden images stay as they are;
     what raylib 6.2 / GL 3.3 offers (MSAA via the window hint, alpha-to-coverage, `gl_FragDepth`, float textures,
     `texelFetch`); the ES 3.0 constraint for phase 7. Cite files, not memory: check each GL feature claim against
     `vendor:OpenGL` / `vendor/raylib` in the pinned Odin (`.odin-version`), as 0006 did.
   - **Decision**, numbered, one item per spec bullet:
     1. SDF raymarching of the bodies; primitive model: 22 round cones (visible limbs, `mid_radius` split at
        `(a + b) / 2` as in `build_body`) + 5 slabs per player (`FAT_TRIANGLES`, per-corner radii,
        `d = d_tri − r(q)`, not exact → `SLAB_STEP_SCALE` < 1); `Sphere` only as the degenerate-cone fallback.
     2. **Blending rule**, within one player only (players never blend):
        - slab ↔ slab: hard `min` (the two torso slabs share the shoulder edge; torso and pelvis share `Core`), so no
          `SMOOTH_K/4` bulge along those seams — review point 1;
        - cone ↔ cone and foot slab ↔ foot cones: hard `min` (shared joint spheres);
        - polynomial `smin(SMOOTH_K)` only between the torso/pelvis slab group and the cones **attached** to it (the
          upper arm, one cone since Shoulder–Elbow has no `mid_radius`, the hip half of each thigh, the neck half of Neck–Head);
        - the resulting formula: `d = min(smin(min(torso slabs), min(attached cones), K), min(other cones, foot slabs))`;
        - bulge ≤ `SMOOTH_K/4` only at Neck, shoulders and hips;
        - **self-contact exception** (review point 2): an attached limb lying against its own torso (upper arm on the
          ribs, thigh on the pelvis) gets a fillet where it touches; a non-attached part (a hand on its own chest)
          does not, it meets with a hard `min`. Recorded as accepted.
     3. Primitives in an `RGBA32F` data texture read with `texelFetch` (no uniform arrays; ES 3.0 limits).
     4. One proxy box per player (`sdf_player_bounds`), back faces only, ray from `max(near, box entry)`,
        `gl_FragDepth` with the same projection as the mat; `MAX_STEPS` without convergence = miss.
     5. Shadow map of the key light rendered by marching the same SDF; PCF on mat and bodies; ortho frustum fitted to
        both players' bounds with a minimum size.
     6. Analytic AO over both players' primitives (a slab occludes as its three corner spheres).
     7. Light rig attached to the camera: fill and rim from the full view; key = shadow direction from yaw only and a
        fixed elevation.
     8. Alpha-to-coverage AA under the window's MSAA 4×, coverage from the closest approach; offscreen images use the
        2× supersampling instead (no MSAA), 24-bit depth.
     9. Themes as code presets (Night default, Day, Classic from `core.PLAYER_COLORS`); no theme files.
     10. Ghost player: last pass, blended, depth test on / write off, still casts shadow and AO.
     11. Fallback: `modern_init` failure → warning + reference path, V disabled; draw errors exit 7; `--image --style
         modern` failure exit 7.
     12. Shader hot reload in debug builds only (`when ODIN_DEBUG`, `#directory`, mtime poll, keep last good program).
     13. No golden images for the modern path; guarded by CPU-mirror unit tests (`sdf_eval` in `f64`), smoke runs and
         screenshots.
   - **Alternatives**: the spec's rejected options (dense capsule meshes, marching cubes, SDF soft shadows, SSAO,
     world-fixed lights, FXAA/post AA, theme files), one line each with why.
   - **Consequences**: new files (`sdf.odin`, `theme.odin`, `light_rig.odin`, `modern.odin`, `hot_reload.odin`,
     shaders), fill-rate cost measured by `bench-render` (#239) against p95 ≤ 16.6 ms, phase 7 needs the ES variant,
     the editor (phase 6) adds an `overrides` input. Open points: the tuning values (`SMOOTH_K`, `SLAB_STEP_SCALE`,
     `MAX_STEPS`, `HIT_EPS`, `SHADOW_MAP_SIZE`, `GHOST_ALPHA`) live as named constants in code and are tuned in the
     deliverable PRs, not in the ADR.
2. **ADR 0006**: one line under "Decision" item 1 (modern path) linking `0008-modern-render-path.md`. Nothing else.
3. `docs/adr/` index if one exists (check `0001-registro-de-decisiones.md` for a list) and `docs/architecture.md`
   only if it lists ADRs. `changelog.d/233-adr-modern-render-path.md` if `changelog.d/README.md` asks for docs PRs.
4. `./build.sh ci`, `/pr` (reviewer: opus, architecture).

## Ficheros a tocar
`docs/adr/0008-modern-render-path.md` (new), `docs/adr/0006-body-rendering.md` (one line), possibly an ADR index,
`changelog.d/233-*.md`, this plan. Not touched: `src/`, `tests/`, `reference/`, `.github/`, the spec.

## Tests a escribir primero
None (docs). `./build.sh ci` must stay green (it checks changelog fragments).

## Riesgos
- Drift from the spec: the ADR records the spec's decisions, it does not reopen them. Any disagreement found while
  writing it → escalate, do not change the decision silently.
- Claims about GL/raylib features must be checked in the pinned sources (CLAUDE.md: never assume APIs).
- #234 is written in parallel from the same decisions: the blending formula in item 2 is the contract both use.

## Criterio de hecho
ADR 0008 merged-ready with every spec decision and both review points (slab–slab hard `min`, self-contact
exception); ADR 0006 has only the link added; `./build.sh ci` and CI green; `code-reviewer` (opus) without blockers.
