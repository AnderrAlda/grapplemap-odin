# Plan: #278 feat(core): search index, search and refinements
Spec: docs/specs/phase-5-ux.md (deliverable 2; "Scope" → `core` → `search.odin`; "Edge cases"; "End-to-end
verification" 2) · docs/original.md §8.2 · original `src/search.js:273-350,495-520,755-765`, `src/js_conversions.cpp`
(`tags(...)`), `src/metadata.cpp` (`tags`)

Model: opus. TDD: every test below is written and seen failing before the code. Target < 400 lines of diff; if the
tests push it over, split: PR 1 index + `search`, PR 2 `refinements` + fidelity counts (`changelog.d/278-…-2.md`).

## Desviaciones (PR 1)
- El índice vive en bloques del allocator del llamador, no en un `virtual.Arena` propio: un arena virtual no
  admite allocator inyectado (sin test de fallo de asignación) y `mem.Dynamic_Arena` ignora los fallos de `append`.
- Los recuentos de fidelidad de `search` van en el PR 1 (prueban su código); el PR 2 añade `refinements` y su
  recuento de fidelidad.
- PR 2: la nota de `refinements` («el original oculta un tag solo del desplegable de su polaridad») no describe una
  divergencia: un tag de la consulta nunca parte sus propios resultados, así que el original tampoco lo ofrece en
  ningún desplegable. El código lo explica así, sin llamarlo divergencia, y el test fija el filtro con resultados
  puestos a mano.

## Pasos
1. **Read the original first** (CLAUDE.md: never assume the format): which tags a transition has in the JS DB
   (`tags(edge)` in `src/js_conversions.cpp:113` → `src/metadata.cpp`), and whether they are the sequence's own
   `tags:` lines only. Our equivalent is `tags_in_desc(sequence.description)`; node tags are
   `tags_in_desc(node.description)`; anonymous nodes have none. Write the answer as a comment in `search.odin`.
2. **`src/core/search.odin`** (new):
   - `Tag_Id :: distinct int`; `Search_Index` holds its own `virtual.Arena` (like `Graph`: slices only, no
     `[dynamic]`, never copied after build) with:
     - `tags: []string` — sorted bytewise, unique, every tag of every node and edge (the original `db.tags`);
     - per named node (index < `named_count`): lower-cased description lines and `[]Tag_Id` (sorted);
     - per edge: lower-cased description lines, its own `[]Tag_Id`, and the `from.node`/`to.node` indices (the
       end-node tag sets come from the node entries; anonymous ends have no tags).
   - `search_index_build(g: ^Graph, allocator) -> (Search_Index, Error)`, `search_index_destroy(^Search_Index)`;
     a failed build frees everything (test with a failing allocator, as other `core` tests do).
   - `tag_id(idx, name) -> (Tag_Id, bool)` (binary search) for the shell and the tests.
   - `Search_Query :: struct {text: string, include, exclude: []Tag_Id}`.
   - `search(idx, q, allocator) -> (nodes: []int, steps: []int, err: Error)`: node indices and edge indices in file
     order. Rules (`src/search.js:290-327`):
     - node: every include present, every exclude absent, every substring in some lower-cased description line or
       some tag (lower-cased too, `any_has_substr(node.tags, s)` lowers the tag);
     - edge: same, with `trans_kinda_has_tag` (edge has it, or **both** end nodes have it) for include/exclude;
       substrings still test the edge's own description and own tags only (as the JS does).
     - `text` split on `' '` only (JS `split(' ')`), each piece lowered.
   - Lower-casing: port of JS `toLowerCase` as per-rune `unicode.to_lower` over UTF-8 (`core:unicode`,
     `core:unicode/utf8`; check the exact proc names in the pinned Odin). Invalid UTF-8 bytes are kept as is.
   - `Refinement :: struct {tag: Tag_Id, keep_nodes, keep_steps, drop_nodes, drop_steps: int}`;
     `refinements(idx, q, nodes, steps, allocator) -> ([]Refinement, Error)`: for each tag in `tags` order, not
     already in `q.include` nor `q.exclude`, count over the current results how many have it (keep = `*_in`) and how
     many do not (drop = `*_out`), node test `node_has_tag`, edge test `trans_kinda_has_tag` (`tag_refines`,
     `src/search.js:330-350`); return only tags with `(keep_nodes != 0 && drop_nodes != 0) || (keep_steps != 0 &&
     drop_steps != 0)` (`src/search.js:509-511`). Note in the code: the original hides a tag only from the list of
     its own polarity; ours hides it from both because the UI shows one dropdown with `+`/`−` (spec: adding the
     opposite chip replaces the existing one, so a selected tag never needs to be offered again).
   - **Divergences**, each with its own test, a code comment and a line in `src/core/CLAUDE.md`:
     1. empty substrings (consecutive, leading or trailing spaces) are ignored — the original's `indexOf("")` matches
        everything;
     2. anonymous nodes are never returned (the original lists them with `desc_lines = "?"` only before the box is
        first edited, `gm.js:570-594`).
3. **`tests/fidelity/search_test.odin`** (new): on `shared_graph`, build the index and check result counts
   (`len(nodes)`, `len(steps)`) for 4–5 fixed queries: empty query (named nodes / all edges), `"guard"`, one include
   tag, one include + one exclude, one multi-word text. Compute the expected numbers **independently of the Odin
   code**: a throw-away script (not committed; Python run with `-I` over `reference/GrappleMap/GrappleMap.txt`,
   reimplementing the rules from `search.js` directly) — state in the test comment how they were obtained, and
   paste the script in the PR body. Also check `refinements` counts for one query against the same script.
4. `src/core/CLAUDE.md` (file entry + the two divergences + the lower-casing note), `docs/architecture.md` (one line:
   `Search_Index` built after `load_graph`, owned by the caller), `changelog.d/278-core-search.md` (`### Added`).
5. `./build.sh ci`, skill `pr` (reviewer: opus).

## Ficheros a tocar
`src/core/search.odin`, `src/core/search_test.odin`, `tests/fidelity/search_test.odin` (new);
`src/core/CLAUDE.md`, `docs/architecture.md`, `changelog.d/278-core-search.md`, this plan. Not touched: `src/ui`,
`src/render`, `reference/`, golden images.

## Tests a escribir primero
`src/core/search_test.odin`, on small hand-made graphs (build via `load_graph` from an inline DB text, as
`graph_test.odin` does):
- index: tag table sorted and unique; per-node tags; anonymous nodes have no entry in results; destroy frees all
  (tracking allocator); a failing allocator returns the error and leaks nothing;
- include, exclude, include + exclude; substring in description, substring in a tag, case-insensitive;
- `trans_kinda_has_tag`: edge with the tag; edge without it but both ends with it (matches); only one end with it
  (does not match); exclude with both ends tagged (excluded);
- substrings on an edge do **not** look at end-node tags;
- divergence 1: `"guard "`, `" guard"`, `"a  b"` behave as `"guard"`/`"a b"`; divergence 2: empty query returns no
  anonymous node;
- lower-casing: `"ÉCHELLE"` matches `"échelle"`; the multi-rune case named (`İ` → JS gives `i̇`, two runes; ours one
  rune) with a test that documents our result;
- `refinements`: counts on a fixture; a tag that does not split is omitted; a tag already in the query is omitted;
- results in file order.

## Riesgos
- Getting transition tags wrong (own tags vs inherited): step 1 settles it from the source before any code.
- `core:unicode` lowering differs from JS beyond the multi-rune cases: test a few Latin-1/Latin Extended letters
  from the DB's actual characters.
- Diff size: split as described above if needed.
- Expected fidelity counts must not come from our own implementation (circular); the independent script is the
  evidence.

## Criterio de hecho
`search_index_build`/`search`/`refinements` with the rules above; both divergences named in tests and
`src/core/CLAUDE.md`; fidelity counts match the independent script; zero leaks; `./build.sh ci` and CI green;
`code-reviewer` (opus) without blockers.
