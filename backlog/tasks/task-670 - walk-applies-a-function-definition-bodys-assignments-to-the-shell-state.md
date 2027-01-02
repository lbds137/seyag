---
id: TASK-670
title: >-
  walk applies a function-definition body's assignments to the shell state
status: In Progress
assignee:
  - seyag-b
created_date: '2027-01-01T13:45:00Z'
updated_date: '2027-01-02T06:57:22Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 670000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Defining a function runs nothing, but the walk applies a definition body's assignments to the shell state: `f() { V=status; }; git $V --hard` walks `('f',)`, then `('V=status',)` with `V` applied, and judges `git status --hard` — a value bash never sets (runtime capture 2027-01-01, during TASK-662's round-1 driver verification). Downstream, a reset-hard judged with a fabricated value asks or denies on the wrong count; and the loop-rebind scanner must exclude definition-body assignments it can never see run (`loop_rebinds.py` carries that exclusion as a conditional frame — it exists because the walk cannot be trusted here yet).

Fix shape (to measure): a definition's body should not execute into the state at the definition site, mirroring the walk's treatment of other non-executed compounds. Careful: probe rows pin today's judged records (`('f',)`, the applied `V=status`) — grep `shell-state.probe.sh` and the guard probes for function-definition shapes before changing, and re-pin those rows in the same diff.

Related: TASK-662 (found during its review), TASK-669 (the other walk-side defect found in the same verification).
<!-- SECTION:DESCRIPTION:END -->
