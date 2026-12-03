# Plan: #238 feat(render): colour themes and ghost player
Spec: docs/specs/phase-4-modern-look.md (deliverable 6; "Scope" → `src/ui/input.odin`/`viewer.odin` (T, G, state in
`Viewer` or `View_Options`), `modern_draw_scene(…, theme, ghost: Ghost)`, pass 5; "UX": T, G, ghost look; "Edge
cases": mirror/swap, G names players by colour; "End-to-end verification" 6-7) · ADR 0008 d9, d10 · `src/ui/viewer.odin`
(`Toggle_Style`, `viewer_set_style`, the mirror/swap view transform), `src/ui/hud.odin` (`hud_hints(modern_available)`),
`src/viewer_app.odin` (the per-frame `modern_draw_scene` with `THEMES[.Night]`), `src/render/modern.odin` (passes 1-4,
`Gl_Saved_State`), `src/render/theme.odin` (`THEMES`, `Theme_Id`), `shaders/modern_body.fs`

Model: opus. Out of scope: bench (#239), hot reload (#240), the shadow cache (#255), `--image` options for theme/ghost
(`--image` keeps the default theme and no ghost, as the spec says).

Two PRs, same worker, sequential (PR 2 branched from `main` after PR 1 merges): **PR 1** = themes (T); **PR 2** =
ghost (G and pass 5).

## Pasos
### PR 1: themes
1. **`src/ui/input.odin`**: `Action.Cycle_Theme` on **T** (`BINDINGS`, `ACTION_NAMES`, `ACTION_HINTS` "theme");
   no key bound twice.
2. **`src/ui/viewer.odin`**: `theme: render.Theme_Id` next to `style` (default `.Night`, the zero value);
   `viewer_apply(.Cycle_Theme)` cycles Night → Day → Classic → Night (by enum order, no hard-coded list), only when
   `modern_available` (as V); playback, camera, mirror, swap and style untouched. Works playing and paused.
3. **`src/ui/hud.odin`**: T absent from `hud_hints(false)`, as V (one rule for every modern-only action: a small
   `MODERN_ONLY_ACTIONS` bit_set or a proc, not two special cases).
4. **`src/viewer_app.odin`**: pass `render.THEMES[v.theme]` instead of `THEMES[.Night]`.
5. Tests (`input_test`, `viewer_test`, `hud_test`), `src/ui/CLAUDE.md`, root `CLAUDE.md` (key T),
   `changelog.d/238-themes-ghost.md`, screenshots of the three themes via `--screenshot` + `--actions T` /
   `T,T` in `docs/screenshots/238-*.png` (Xvfb/llvmpipe).

### PR 2: ghost
6. **`src/render/modern.odin`**: `Ghost :: enum {None, Player_0, Player_1}` (render slot after the view transform)
   or `Maybe(int)`: pick one, justify. `modern_draw_scene(r, pos, cam, aspect, theme, aa, ghost)`; callers updated
   (`render_image_modern` passes `.None`).
   - Passes 2 (shadow) and the AO data are unchanged: the ghost still casts its shadow and AO (spec).
   - Pass 4 draws only the non-ghost player(s).
   - **Pass 5** (new, last): the ghost player's proxy box with the same body shader in a ghost mode (uniform), alpha
     blending on (`SRC_ALPHA, ONE_MINUS_SRC_ALPHA`), depth test on, **depth write off**, alpha-to-coverage **off**
     (coverage would turn translucency into screen-door): alpha = `GHOST_ALPHA` + fresnel edge term
     (`GHOST_FRESNEL_POWER`, `GHOST_FRESNEL_STRENGTH`, named, generated `#define`s), times the AA coverage on near
     misses when `aa` is on. The single SDF march gives the front surface only, so the ghost never double-blends
     over itself. State saved/restored (blend func/equation added to `Gl_Saved_State` if not already).
7. **`src/ui`**: `Action.Cycle_Ghost` on **G** (`ACTION_HINTS` "ghost"; modern-only like V/T); `ghost` state cycles
   none → player 0 → player 1 by **colour** (spec: with swap on, "player 0" is the body drawn in player 0's colour).
   A pure proc `viewer_ghost_slot(v) -> render.Ghost` maps colour to the render slot after mirror/swap; check in
   `core.swap_players` and `sdf_scene_build` which slot gets which colour before writing it (do not assume).
8. **`src/viewer_app.odin`**: pass `ui.viewer_ghost_slot(&v)`.
9. Tests: `viewer_ghost_slot` for every ghost × swap × mirror combination; cycle order; no-op when the modern path
   is unavailable; `hud_hints`; `modern_draw_scene` signature unchanged for `--image` behaviour (no ghost).
   Names test for the new uniforms; no-literals test covers the new constants. `src/render/CLAUDE.md`,
   `src/ui/CLAUDE.md`, root `CLAUDE.md` (key G), `changelog.d/238-themes-ghost-2.md`, screenshots (ghost player 0
   and 1, with swap on, and a grip readable through the ghost: e.g. `p96` or a frame of `t337`).

## Ficheros a tocar
PR 1: `src/ui/input.odin`, `src/ui/input_test.odin`, `src/ui/viewer.odin`, `src/ui/viewer_test.odin`,
`src/ui/hud.odin`, `src/ui/hud_test.odin`, `src/viewer_app.odin`, `src/ui/CLAUDE.md`, `CLAUDE.md`,
`changelog.d/238-*.md`, `docs/screenshots/238-*`, this plan.
PR 2: the same `ui` files, `src/render/modern.odin`, `src/render/modern_test.odin`, `src/render/shaders/modern_body.fs`
(ghost mode), `src/render/image.odin` (one call), `src/viewer_app.odin`, `src/render/CLAUDE.md`, docs, changelog,
screenshots.
Not touched: `src/core/`, `reference.odin`, `render_image`, `sdf.odin`'s formulas, `shadow.odin`, `ao.odin`,
`tests/golden*`, `build.sh`, `.github/`, `reference/`.

## Tests a escribir primero
Listed per PR above (red first), tracking allocator, no window. GPU paths checked by the screenshots and the
existing smoke (unchanged; the CI smoke step time stated in each PR).

## Riesgos
- **Ghost slot vs colour under swap/mirror**: the spec's rule is by colour; get it from the code, test every
  combination.
- **Blend state leaking into the HUD** (raylib draws the HUD with its own blending after the 3D pass): restore the
  exact blend func/equation raylib expects; compare the HUD in the screenshots.
- **Ghost hiding the opaque body**: depth write off + depth test on means the opaque body behind it shows through;
  the opaque body in front of the ghost must still hide it (depth test against the opaque pass's `gl_FragDepth`).
- **Fill rate**: pass 5 marches one more box; the ghost is off by default, so the smoke is unaffected unless G is
  pressed (it isn't).
- PR size: each PR < 400 lines; if PR 2 passes it, the `ui` part (G, `viewer_ghost_slot`) moves to its own PR first.

## Criterio de hecho
Per PR: `./build.sh ci` and CI green with the new tests (red first); zero leaks; `test-golden` unchanged; screenshots
in `docs/screenshots/238-*.png` linked in the PR (Xvfb/llvmpipe); CI smoke step time stated; `code-reviewer` (opus,
`render`/`ui`) without blockers; `src/render/CLAUDE.md`, `src/ui/CLAUDE.md`, root `CLAUDE.md` and changelog updated.
