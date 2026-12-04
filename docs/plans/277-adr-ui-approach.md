# Plan: #277 docs(adr): ADR 0009 UI approach and final keymap
Spec: docs/specs/phase-5-ux.md (deliverable 1; "Scope" → "Docs and ADR", `ui` → `input.odin` / `focus.odin`,
"Edge cases", "Decisions and trade-offs") · review points of the spec: #7 comments · ADR 0006/0008 for shape

Docs-only PR. Model: opus. No code, no tests beyond `./build.sh ci` (changelog fragment format, links).

## Pasos
1. **`docs/adr/0009-ui-approach.md`** (new), same shape and language as 0008 (`Status`, `Date`, `Context`,
   `Decision`, `Alternatives`, `Consequences`). `Status: Accepted (decisions approved in the phase 5 spec,
   docs/specs/phase-5-ux.md, PR #276)`.
   - **Context**: what `src/ui` has today (`widgets.odin`, `hud.odin`, `input.odin` `BINDINGS` with `shift: bool`,
     `hud_captures_mouse`, the floating option list) and what phase 5 adds (panel with three tabs, text field,
     mini-map). Cite files and lines, not memory.
   - **Decision**, numbered, one item per spec decision:
     1. Hand-drawn widgets in `src/ui/widgets.odin`, not raygui nor `vendor:microui`.
     2. Immediate mode: pure `*_layout` / `*_update` procs (unit-tested without a window, `src/ui/CLAUDE.md`) and
        separate `draw_*`; state lives in plain structs owned by `App_State`, passed by parameter.
     3. **Focus model**: one owner of the keys per frame (search field focused / help overlay open / otherwise
        `BINDINGS`), with the exact pass-through list of the spec (Esc, Enter, ↑/↓, Ctrl+V, Ctrl+Backspace to the
        field; Ctrl+F and Alt+←/→ still fire; letters, digits, typed `/` `?`, camera keys and R gated). Settle the two
        review points of item 4 here: the `/` that opens the search is consumed in the same frame (the query never
        starts with `/`); **F1 while the field has focus opens the help** (it is not a text key, so nothing is lost;
        the field keeps its query and focus returns when the overlay closes) — if you find a reason against it while
        writing, escalate instead of choosing silently.
     4. Bindings are physical US-layout key codes; `/` and `?` are typed-character aliases read from
        `GetCharPressed`, outside `BINDINGS`, so they work on any layout (Spanish: `/` = Shift+7, `?` = Shift+').
     5. `Binding` gets a modifier set `{shift, ctrl, alt}` in place of `shift: bool`; Alt+arrows never orbit.
     6. Viewer actions vs shell actions: `Toggle_Panel`, `Focus_Search`, `Camera_Preset_*`, `Toggle_Help` are routed
        to the shell; `viewer_apply` keeps an exhaustive `switch` with an explicit no-op case (the plan of #280 may
        split the enum; the ADR records both options and that #280 decides).
     7. No text selection, no IME, no undo in the text field; clipboard paste only.
     8. Search lives in `core` (TDD, reused by phase 6/7), index built once after load and owned by the shell.
     9. Walk vs jump: walk up to `WALK_MAX_STEPS = 4` steps along `shortest_steps` over `outgoing`, jump beyond or
        when unreachable; history jumps; Esc keeps its phase 3 meaning.
     10. **Final keymap** as a table: every existing binding (phases 3/4, from `BINDINGS`, `CAMERA_KEYS`, mouse) plus
         the new ones (P, Ctrl+F, `/`, Alt+←, Alt+→, 1–5, F1, `?`), with owner (viewer / shell / field) and whether it
         is gated while the field has focus. Check that no new key collides with an existing one (read `input.odin`).
   - **Alternatives**: `vendor:microui` (pure Odin, ships with the pinned compiler — check it is there under the
     pinned `.odin-version` — rejected: its look and layout model fight the modern theme, and we already own working
     widgets); raygui (C dependency, same look problem); `.SLASH`/`.F1`-only bindings for `/` `?` (dead on non-US
     layouts); search in `ui` (not reusable, not TDD).
   - **Consequences**: new files (`focus.odin`, `panel.odin`, `minimap.odin`, `core/search.odin`,
     `core/neighbourhood.odin`); the one expected test edit in #280 (`test_bindings_unique`, `test_action_for`,
     shift → modifiers, every assertion kept); the help overlay is generated from the tables, so the keymap has one
     source; phase 7 (wasm) keeps the same model.
2. `docs/adr/0001-registro-de-decisiones.md`: add 0009 if it lists ADRs. `docs/architecture.md` only if it lists ADRs.
3. `changelog.d/277-adr-ui-approach.md` (`### Added` — ADR 0009).
4. `./build.sh ci`, skill `pr` (reviewer: opus, architecture).

## Ficheros a tocar
`docs/adr/0009-ui-approach.md` (new), possibly the ADR index / `docs/architecture.md` (one line),
`changelog.d/277-adr-ui-approach.md`, this plan. Not touched: `src/`, `tests/`, `reference/`, `.github/`, the spec.

## Tests a escribir primero
None (docs). `./build.sh ci` must stay green.

## Riesgos
- Drift from the spec: the ADR records the spec's decisions, it does not reopen them. Disagreement → escalate.
- Key collisions: verify each new key against the current `BINDINGS` and `CAMERA_KEYS` in the code, not the spec.
- `vendor:microui` claims must be checked in the pinned Odin sources (CLAUDE.md: never assume APIs).

## Criterio de hecho
ADR 0009 with every spec decision, the full keymap table and the two item-4 review points settled; `./build.sh ci`
and CI green; `code-reviewer` (opus) without blockers.
