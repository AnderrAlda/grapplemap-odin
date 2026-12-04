# Plan: #279 feat(core): nodes_around and shortest_steps
Spec: docs/specs/phase-5-ux.md (deliverable 3; "Scope" → `core` → `neighbourhood.odin`; "Edge cases": mini-map node
reachable only against edge direction; "End-to-end verification" 2) · original `src/graph_util.cpp:166-230`

Model: sonnet. TDD: every test below is written and seen failing before the code.

## Pasos
1. **`src/core/neighbourhood.odin`** (new):
   - `is_tap(e: ^Edge) -> bool`: first description line `== "tap"` (`src/graph_util.cpp:174-177`). Divergence (UB in
     the original, `description.front()` on an empty vector): an empty description is not a tap. Our parser never
     produces one, but the proc must not index out of range.
   - `connected(g, a, b: int, no_tap: bool) -> bool`: port of `src/graph_util.cpp:179-195`: over `g.nodes[a].incoming`,
     skip taps if `no_tap`, true if the step's start node is `b`; over `outgoing`, true if the step's end node is `b`.
     Use the existing helpers for a step's start/end node (look in `graph.odin`/`timed.odin`: `step_exit` and the
     `from`/`to` logic with `Step.reverse`; reuse, do not duplicate). Keep the original's order of checks.
   - `nodes_around(g, seeds: []int, depth: int, no_tap: bool, allocator) -> ([]int, Error)`: port of
     `src/graph_util.cpp:212-230`: `all` starts as the seeds; per depth level, iterate **all** node indices in order,
     and add `n` when `connected(g, n, prev, no_tap)` and `n ∉ all` (`prev` is the snapshot of `all` at the start of
     the level). Return only the added nodes, **sorted ascending** (the original returns a `std::set`). Scratch
     (membership bitsets) in `context.temp_allocator`. Note in a comment: the cost is O(depth · N · deg · |prev|)
     like the original; fine for depth 2 on the DB (~700 nodes) — measure it once in the PR (one line, real DB,
     the largest seed found).
   - `shortest_steps(g, from, to, max_steps: int, allocator) -> (steps: []Step, ok: bool, err: Error)`: BFS from
     `from` over each node's `outgoing` (which already holds the reverses of bidirectional edges); never follows
     `incoming`. Ties broken by `outgoing` order (first discovered parent wins) so the result is deterministic.
     `from == to` → `ok = true`, empty path. Unreachable, or the shortest path is longer than `max_steps` →
     `ok = false`, `nil`. BFS stops expanding past depth `max_steps`. Taps are **not** skipped (walks may use any
     transition; the spec only excludes taps from the mini-map neighbourhood).
   - Out-of-range node indices: return `ok = false` / empty result, no panic (errors as values).
2. `src/core/CLAUDE.md` (file entry + the empty-description divergence + "BFS over `outgoing` only"),
   `changelog.d/279-core-neighbourhood.md` (`### Added`).
3. `./build.sh ci`, skill `pr` (reviewer: sonnet).

## Ficheros a tocar
`src/core/neighbourhood.odin`, `src/core/neighbourhood_test.odin` (new), `src/core/CLAUDE.md`,
`changelog.d/279-core-neighbourhood.md`, this plan. Not touched: `src/ui`, `src/render`, `tests/fidelity` (the
original has no `shortest_steps`, and `nodes_around` has no oracle dump; a fidelity test would need an oracle change,
out of scope), `reference/`.

## Tests a escribir primero
`src/core/neighbourhood_test.odin`, on hand-made graphs built with `load_graph` from inline DB text (see
`graph_test.odin` for the pattern; a tap is a transition whose first description line is `tap`):
- `nodes_around`: a chain A–B–C–D with depth 1 and 2 (seeds left out of the result; sorted); direction ignored
  (an edge C→A makes C a neighbour of A); `no_tap = true` skips a tap edge, `false` keeps it; depth 0 → empty;
  two seeds; a self-loop does not add anything; a hand-built `Edge` with empty description is not a tap.
- `shortest_steps`: path of length 1, 2, 3; `from == to` → empty, ok; unreachable → not ok; longer than
  `max_steps` → not ok; a one-way edge B→A is never walked backwards (A→B unreachable through it); a bidirectional
  edge is walked both ways (the step has `reverse = true` the other way); tie order: two equal-length paths, the
  one through the earlier `outgoing` entry wins.
- **Property tests** over the fixture graph (and, if cheap, a few nodes of a bigger inline graph): for every pair
  (a, b) with a path ≤ `max_steps`, consecutive steps connect (the end node of step i is the start node of step
  i+1, first starts at `a`, last ends at `b`), and no shorter path exists (compare with a brute-force
  enumeration of paths up to `max_steps` in the test).
- Zero leaks (tracking allocator), out-of-range indices.

## Riesgos
- Step start/end with `reverse`: reuse the existing helpers; a wrong orientation would pass on symmetric fixtures,
  so the one-way and bidirectional tests are the guard.
- `nodes_around` is quadratic-ish: fine for the mini-map (depth 2), measured once.

## Criterio de hecho
`nodes_around` faithful to `src/graph_util.cpp:166-230` (plus the named divergence), `shortest_steps` with the
properties above; zero leaks; `./build.sh ci` and CI green; `code-reviewer` (sonnet) without blockers.
