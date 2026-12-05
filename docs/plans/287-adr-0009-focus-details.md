# Plan: #287 docs(adr): ADR 0009 focus details to settle before focus routing
Spec: docs/specs/phase-5-ux.md (decisions on focus, history and walks) · ADR 0009 (decisions 3, 9 and the mouse
table of decision 10) · issue #287 (three non-blocking findings of the second ADR review, commit 4a3a010)

Model: opus (ADR). Docs only, < 100 lines. Branch `docs/adr-0009-focus-details`.

The focus routing of #280 is merged and no code depends on these three points yet: the search field arrives with
#284 (points 1 and 2) and walks/history with #283 (point 3). Settling them now means the plans of #283/#284 start
from a closed ADR.

## Pasos
1. **Point 1 — clicks that keep the focus** (`docs/adr/0009-ui-approach.md`, decision 3, "Gaining and losing focus",
   and the mouse-table row "Click on the search field / outside it"): the field loses focus "on a click outside the
   Search tab"; clicks on the tab's own chips, refinements and result scrollbar keep it. A click on a result still
   navigates (and so loses focus, as already written). Row: "Click on the search field / outside the Search tab".
2. **Point 2 — "not visible" vs the help overlay** (decision 3): replace "A field that is not visible is never
   focused" with "A field that is not shown (panel collapsed or another tab) is never focused; the help overlay
   covering it does not count (decision 3.1: it keeps its focus and gets it back when the overlay closes)".
3. **Point 3 — Alt+←/→ during a walk** (decision 9): history back/forward are **not** "navigating" in the sense of
   the "Navigating during a walk or a step" bullet. They cancel the walk or step in progress **without completing it
   and without pushing anything** (so no forward entry is truncated and Alt+→ keeps its target), and jump to the
   entry before/after the current one; the current entry during a walk is the node it started from (arrivals are
   pushed only when they happen). Add it as a bullet next to "Navigating during a walk or a step", and say in that
   bullet "(history back/forward excepted, below)".
   - Why this and not "complete the current step without pushing" (the issue's alternative): completing would leave
     the viewer at a node that is in no history entry and then jump anyway; cancelling is one state change and
     matches "History back/forward **jump**, never walk".
4. **Amendment record**: add `## Amendment (#287), 2026-12-05` at the end of the ADR (precedent: ADR 0003's
   amendment #161) listing the three changes in one line each and why (review findings of #277). Status line
   unchanged (still Accepted).
5. Check `docs/specs/phase-5-ux.md` says nothing contrary (lines 109, 276, 287 today: consistent; line 302, "Navigating during a walk or a step", gets the history exception —
   if one is needed, edit only the conflicting sentence).
6. `changelog.d/287-adr-0009-focus-details.md` (format per `changelog.d/README.md`, validated by `./build.sh check`).
7. Close #287 from the PR (`Closes #287`); `./build.sh ci`, skill `pr` (reviewer: opus, docs/architecture).

## Ficheros a tocar
`docs/adr/0009-ui-approach.md`, `changelog.d/287-adr-0009-focus-details.md`, this plan. Possibly one sentence of
`docs/specs/phase-5-ux.md` (step 5). No code, no tests, no `reference/`, no golden images, no `.github/`.

## Tests a escribir primero
None (docs only). Evidence: `./build.sh ci` green (fragment format, markdown checks), and the reviewer checking the
three new texts against decisions 3, 3.1, 9 and the keymap/mouse tables for contradictions.

## Riesgos
- Point 3 constrains #283's design: written so it fits the ADR's existing `History` model (entries pushed on
  arrival). If the reviewer finds a contradiction with decision 9's push rules, stop and escalate (plan wrong).
- Overlap with #282 (in parallel): none — #282 touches `src/ui`, root `CLAUDE.md` and its own changelog fragment.

## Criterio de hecho
ADR 0009 states the three points unambiguously with an amendment record; #287 closed by the PR; `./build.sh ci` and
CI green; `code-reviewer` (opus) without blockers.
