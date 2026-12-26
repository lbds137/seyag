---
id: TASK-599
title: 'after a literal for-loop, the entry merge keeps the loop var None: post-loop $var stays unverifiable'
status: To Do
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
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 `for r in a b; do :; done; gh pr create --repo me-owner/$r` (me-owner the own owner) exits 0 on the fixed walk, with a row in upstream-submission-guard.probe.sh, and any walk-consumer probe rows it flips updated in the same diff
<!-- AC:END -->
