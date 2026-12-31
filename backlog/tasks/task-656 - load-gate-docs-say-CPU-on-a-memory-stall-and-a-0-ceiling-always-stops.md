---
id: TASK-656
title: 'load-gate: docs still say CPU on a memory stall, and a 0 ceiling always stops'
status: To Do
assignee:
  - Seyag
created_date: '2026-12-31T17:36:39Z'
labels: []
dependencies: []
priority: low
ordinal: 656000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From the #1040 re-review (both low, user-visible doc and knob behaviour).

- [ ] docs/tools.md: the load-gate row still says "top 3 CPU processes" twice, though a memory stall lists RSS; the long-job row's knob list lacks SYG_LONG_JOB_LOAD_WAIT.
- [ ] A pressure ceiling of 0 stops every time. Either treat 0 as off, like sibling knobs, or say so in the knob text.
<!-- SECTION:DESCRIPTION:END -->
