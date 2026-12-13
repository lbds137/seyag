---
id: TASK-425
title: >-
  Measure KEEP-habit rates per role across Claude Code and agy before claiming a
  harness gap
status: To Do
assignee: []
created_date: '2026-12-13T22:50:00Z'
labels:
  - mining
  - agy
dependencies: []
priority: low
type: task
ordinal: 425000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the TASK-404 audit (2026-12-13). In the 2026-12-13 weekly fleet mining run, several positive (KEEP) habits show far fewer agy sessions than Claude sessions, but agy sessions are mostly dispatched workers while Claude sessions include drivers, so raw counts confound harness with role. Deferred: trigger is the next weekly fleet mining run. Normalise each KEEP theme by role (driver vs worker) and harness, and file a port task only for a habit whose per-role rate is materially lower on agy.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Per-role denominators for both harnesses are computed from the run's item table and recorded with the method
- [ ] #2 Each KEEP theme gets a disposition: gap (port task filed), no gap, or too few sessions to say
<!-- AC:END -->
