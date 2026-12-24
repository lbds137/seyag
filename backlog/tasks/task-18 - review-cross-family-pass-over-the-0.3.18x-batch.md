---
id: TASK-18
title: 'review: cross-family pass over the 0.3.18x batch'
status: Done
assignee: []
created_date: '2026-11-19T14:23:00Z'
updated_date: '2026-12-24T21:20:00Z'
labels:
  - probes
dependencies: []
priority: medium
ordinal: 18000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A cross-family review pass (reviewer from a different model family than the authors) is
queued for the 0.3.18x-era units that shipped without one: PRs #319, #320 and the #332
line. Trigger: a cross-family reviewer lane reopens. Reviews never block other work.

REVIEW DONE 2026-12-24: glm-5.4 fresh-context pass over the live state (main 922314c4),
verdict high 0 / medium 2 / low 9, no correctness defect. Full findings:
`.claude/dispatch/task18-findings.md` (also gitignored-dispatch; file header marked
PRIVATE working material). Remaining: route the findings — F1/F2 (medium, core.md rule
vs its own hook on no-RC lanes; a clause that lost its verb) as fix PRs with byte-budget
cuts (file sits exactly at the 24000 cap; reviewer names a 42-byte cut), F3-F8 (low) as
follow-ups, F9-F11 (low, keys bin + probe) to the B lane per the lane split; reviewer's
D1-D5 carry recommended answers for the wording calls.

ROUTED 2026-12-24: F1/F2 go in a core.md fix PR; F3-F8 and the F1 hook gap are TASK-587;
F9-F11 are TASK-588.
DONE 2026-12-24: F1/F2 merged via #967 (aa5faeaf); everything else is carried on those two tasks.
<!-- SECTION:DESCRIPTION:END -->
