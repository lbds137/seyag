---
id: TASK-599
title: 'after a literal for-loop, the entry merge keeps the loop var None: post-loop $var stays unverifiable'
status: Done
assignee:
  - Seyag
created_date: '2026-12-25T23:52:05Z'
labels:
  - hooks
dependencies: []
priority: low
type: bug
ordinal: 599000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Sibling of the TASK-593 guard fix, found in its grounding. The walk's `done` merge for a `for` frame unions the entry worlds (vars[vname]=None) with the body-end worlds (lib/shell_state.py, for/select handler + done pop). After `for r in a b; do :; done`, bash's r is the last item, but a merged None world survives, so a post-loop `gh pr create --repo me-owner/$r` is judged unverifiable and blocks. Runtime-confirmed at base (exit 2, Seyag 2026-12-25). Fix shape: at the done pop for a for-frame whose list was iterated (nonempty literal list), drop the None entry world, leaving the per-item body ends. Walk-level: affects every walk consumer (publish-gate, outbound) — their probes pin post-loop states and may need rows flipped in the same diff. Not fixed in the TASK-593 fix PR (outside that ruling's scope).

Two further costs of the same merge shape, both code-read + review-trace (not runtime-observed): (i) world growth — each literal for-loop leaves N+1 unmergeable worlds (the None entry world plus one per item), so a second 8-item loop after a first hits the 64 cap and falls back to the None marking: fail-closed but false-block-prone; (ii) truncation — when body branching pushes the world set past MAX_WORLDS, `_dedup` keeps the first 63 plus the last, so a middle non-own item's world can drop unjudged; the end-item row pins only the kept-last. Runtime verdict of that end-item row at the round base: exit 2 naming `other/x` (the kept-last world is the one judged).

Resolved by the TASK-593 redesign (PR #976): the guard no longer relies on the walk for for-list values. A name written once by a literal for-list resolves to every item, inside or after the loop, so the walk's merge does not matter to it. `lib/shell_state.py` is unchanged from main, so the two walk-level costs above never shipped.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 `for r in a b; do :; done; gh pr create --repo me-owner/$r` (me-owner the own owner) exits 0 on the fixed walk, with a row in upstream-submission-guard.probe.sh, and any walk-consumer probe rows it flips updated in the same diff
<!-- AC:END -->
