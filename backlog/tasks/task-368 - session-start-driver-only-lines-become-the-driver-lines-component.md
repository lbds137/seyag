---
id: TASK-368
title: 'session-start: driver-only lines become the driver-lines component; SYG_STABLE_PROMPT back to byte-stable only'
status: Done
assignee: []
created_date: '2026-12-07T17:27:08Z'
labels:
  - session-start
dependencies: []
priority: high
ordinal: 368000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
0.3.286 (TASK-366, #633) omitted the memory-gate, long-job, cross-family review and pick-command lines under `SYG_STABLE_PROMPT=1`. An interactive driver on a prompt-cache lane also sets that knob, and it can run those gates, so it lost them (#633 review low 1). The four lines are static text and do not affect byte stability. Move them under a new component, `driver-lines`, listed in every profile so nothing changes by default; a headless-worker launcher switches it off with `SYG_DISABLE=driver-lines`. `SYG_STABLE_PROMPT` returns to meaning byte-stable output only.
<!-- SECTION:DESCRIPTION:END -->
