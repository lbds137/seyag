---
id: TASK-366
title: 'session-start: under SYG_STABLE_PROMPT=1, omit lines a headless worker cannot act on'
status: To Do
assignee: []
created_date: '2026-12-07T16:08:55Z'
labels:
  - worker-lane
dependencies: []
priority: medium
ordinal: 366000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A headless worker started with SYG_STABLE_PROMPT=1 still gets SessionStart lines aimed at an interactive driver: the memory-gate line, the long-job runner line, the lane routing line and the pick-command line. A local-model worker read the memory-gate line and made 8 permission-denied calls to the gate during one unit. Under SYG_STABLE_PROMPT=1, leave those four lines out of SessionStart output; keep them unchanged otherwise. Probe: one row per line, present without the variable and absent with it.
<!-- SECTION:DESCRIPTION:END -->
