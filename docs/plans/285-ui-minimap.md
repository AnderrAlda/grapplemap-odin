# Plan: #285 feat(ui): graph mini-map
Spec: docs/specs/phase-5-ux.md (deliverable 9; `src/ui/minimap.odin`; "UX / behaviour" Mini-map; "Edge cases":
node reachable only against edge direction, mini-map with a large neighbourhood, a node with no neighbours, small
window, reference path, no DB) · ADR 0009 (d2 pure layout/update + separate draw, d10 mouse rows) · `core`
neighbourhood (#279: `nodes_around`, `shortest_steps`) · walks (#283: `viewer_goto`, `walking`, `path[:path_len]`)

Model: opus. Two PRs on one plan:
- **PR 1 — layout, picking and drawing, not wired** (`changelog.d/285-ui-minimap.md`), branch `feat/ui-minimap`.
  Only new files (`src/ui/minimap.odin`, `src/ui/minimap_test.odin`) plus the `src/ui/CLAUDE.md` line, so it runs in
  parallel with #284 PR 1. Says `Refs #285`.
- **PR 2 — wiring** (`changelog.d/285-ui-minimap-2.md`), branch `feat/ui-minimap-wiring`, from `main` after PR 1 **and
  #284 PR 2** merge (both touch `src/viewer_app.odin` and `src/ui/help.odin`). The same worker continues when MAIN says
  so; until then it stops after PR 1 is ready. `Closes #285`.

## Decisiones que fija este plan (dentro de lo que dejan el spec y el ADR)
1. **Nodes**: centre + `core.nodes_around(g, {centre}, MINIMAP_DEPTH = 2, no_tap = true)`. **Edges drawn**: every edge
   whose two ends are in that set and that is not a tap (`core.is_tap`), once per edge, arrowhead at `to` (two
   arrowheads for a bidirectional edge); a self-loop is not drawn.
2. **Layout**: Fruchterman–Reingold in `f64` on a unit square, the centre pinned at (0, 0). Start positions: nodes
   ordered by BFS ring (1 or 2 steps, ascending index), placed on circles of radius `MINIMAP_RING_RADIUS[ring]` at
   evenly spaced angles plus a jitter from a local **splitmix64** seeded with the centre index (own 10-line PRNG, not
   `core:math/rand`, so the result does not depend on the Odin version). Fixed `MINIMAP_ITERATIONS` with a linearly
   cooling step; then the layout is scaled to fit the box minus `MINIMAP_MARGIN` (aspect kept, centre stays in the
   middle). A final **separation pass** pushes apart any pair closer than `MINIMAP_MIN_GAP` (bounded passes), then
   clamps into the box. Deterministic by construction (no maps iterated, no time).
3. **Budget**: the worker measures the largest neighbourhood in the real DB (a throwaway debug loop over every node;
   the numbers go in the PR, the loop is not committed) and sets `MINIMAP_ITERATIONS` so the relayout of that node
   stays under `MINIMAP_LAYOUT_BUDGET_MS :: 4` in a release build. The relayout runs only when the centre node changes
   (`seen_centre`), never per frame. If the budget can't be met, the escalation is "plan erróneo" (do not add a node
   cut-off: out of the spec).
4. **Placement**: bottom-right of the **scene** rect (`Panel_Layout.scene`), above the HUD bar and tip line, square
   `MINIMAP_SIZE`; hidden when the scene is narrower or lower than `MINIMAP_MIN_SCREEN`. `minimap_layout(scene)` pure.
5. **Highlights**: current node (accent fill, bigger), nodes and edges of the walk in progress (`v.walking`: the exits
   of `v.path[:v.path_len]` and the edges `seq`), hovered node (ring). Others neutral. Labels only on hover: a tooltip
   with `panel_node_label` (anonymous → `(anonymous) p<N>`), in the HUD tip style.
6. **Click** on a node calls `viewer_goto(Entity_Node{n})` (walks if reachable along `outgoing` within 4, else jumps;
   a node reachable only against direction jumps, as the spec says). Click on the centre does nothing (goto already
   no-ops). Re-centring happens on arrival (the centre is `v.node.node`, so a walk keeps the old map until it arrives).
7. **Mouse**: the minimap captures drag and wheel over its rect (same pattern as `panel_captures_mouse`, with a
   `captures` flag from press to release); the help overlay masks it like the panel.
8. **Picking**: nearest node within `MINIMAP_PICK_RADIUS` of the point, ties to the lower index; outside → -1.

## Pasos — PR 1 (`src/ui/minimap.odin`, not wired)
1. Tests first (`minimap_test.odin`), with hand-made graphs (inline DB strings through `load_graph`, as other ui tests)
   and synthetic ones for the properties.
2. `Minimap {centre, nodes: []int, pos: [][2]f64, edges: []Minimap_Edge, seen_centre, hovered, captures, allocator}`;
   `minimap_init(allocator)`, `minimap_destroy`.
3. `minimap_relayout(mm, g, centre) -> core.Error` (decisions 1–2; no-op if `centre == seen_centre`);
   `minimap_force_layout(n, adjacency, seed) -> [][2]f64` pure and exposed to tests.
4. `minimap_layout(scene) -> (box: Rect, shown: bool)`; `minimap_to_screen`, `minimap_pick(mm, box, p) -> int`.
5. `minimap_update(mm, v, g, box, mouse) -> (goto: Maybe(core.Named_Entity))` (hover, click; no raylib) and
   `minimap_captures_mouse`.
6. `minimap_draw(font, mm, v, g, box, mouse)`: backdrop (`PANEL_BACKDROP_COLOR` family), edges as lines with
   arrowheads, nodes as circles, highlights, tooltip.
7. `MINIMAP_*` constants; `src/ui/CLAUDE.md` line; changelog fragment.

## Pasos — PR 2 (wiring)
1. `viewer_app.odin`: `minimap_init/destroy`; per frame, after the panel/HUD updates and before drawing:
   `minimap_relayout(v.node.node)`, `minimap_update` (mouse masked by the help, and by the panel
   when it overlays that corner), act on `goto` (print errors); extend the camera's mouse exclusion with
   `minimap_captures_mouse`; draw after the HUD, before the panel and the help.
2. `help.odin`: mouse rows "hover a mini-map node: its name", "click a mini-map node: go there" (`HELP_MOUSE_ROWS`);
   `help_test.odin` checks them.
3. Screenshot `docs/screenshots/phase-5/minimap.png` (`--show p96 --screenshot`) in the PR; `src/ui/CLAUDE.md`
   (viewer_app flow); changelog fragment.

## Ficheros a tocar
PR 1: `src/ui/minimap.odin` (new), `src/ui/minimap_test.odin` (new), `src/ui/CLAUDE.md`, `changelog.d/285-ui-minimap.md`.
PR 2: `src/viewer_app.odin`, `src/ui/help.odin`, `src/ui/help_test.odin`, `src/ui/CLAUDE.md`,
`changelog.d/285-ui-minimap-2.md`, `docs/screenshots/phase-5/`.

## Tests a escribir primero
- Determinism: same graph and centre twice → bit-identical positions.
- Every node inside the box (after scaling), for a star of 60 leaves, a chain, a clique of 12, a node alone.
- Min gap: no two nodes closer than `MINIMAP_MIN_GAP` on those graphs and on every centre of a 30-node fixture graph
  built in the test (the property test the spec asks for).
- Centre pinned at the box centre; a node with no neighbours → one node at the centre, no edges.
- Node set = centre + `nodes_around(…, 2, true)` (taps excluded); edge set excludes taps and edges leaving the set.
- Picking: hit, miss, tie → lower index; out of the box → -1.
- `minimap_layout`: hidden under `MINIMAP_MIN_SCREEN`; never overlaps the HUD bar rect.
- Update: click → `goto` with `Entity_Node`; click on empty space → nil; relayout only when the centre changes.
- PR 2: help mouse rows.

## Riesgos
- **Big neighbourhoods**: the hubs of the DB may have 100+ nodes at depth 2; dots get small and cluttered. Mitigated by
  the separation pass and hover labels; the measurement (decision 3) goes in the PR. No cut-off (out of scope).
- **Separation pass vs. box clamp** can fight on very large sets: bounded passes, and the min-gap property test uses
  sizes at least as large as the measured maximum (the worker raises the synthetic star size to that maximum).
- **`viewer_app.odin` conflicts** with #284 PR 2: PR 2 here starts only after it merges (decision above).

## Criterio de hecho
Both PRs: `./build.sh ci` green locally and in CI, zero leaks, `code-reviewer` (opus: ui logic) without blockers,
checklist complete, `test-golden` unchanged. PR 1 body: largest neighbourhood size and relayout time. PR 2: by hand on
the real DB — hover shows names, click walks (near) and jumps (far / against direction), the path highlights during
a walk, re-centres on arrival, dragging over the map doesn't orbit, small window hides it; screenshot; smoke green.
