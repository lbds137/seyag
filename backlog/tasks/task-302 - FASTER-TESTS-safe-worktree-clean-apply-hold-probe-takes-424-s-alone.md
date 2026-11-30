---
id: TASK-302
title: 'FASTER TESTS: safe-worktree-clean-apply-hold probe takes 424 s alone'
status: In Progress
assignee:
  - Seyag B
created_date: '2026-11-30T02:06:00Z'
updated_date: '2026-11-30T11:38:00Z'
labels:
  - tests
  - faster-tests
  - lane-b
dependencies: []
priority: low
ordinal: 302000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Measured 2026-11-29 during the #500 gate: safe-worktree-clean-apply-hold.probe.sh took 424 s alone (near the 600 s per-probe cap); safe-worktree-clean.probe 297 s. Under -j 4 at high load both timed out. bin probe, lane B.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Profile recorded (wall vs CPU, spawn counts) before any change
- [ ] #2 Probe well under the cap on a loaded machine
<!-- AC:END -->
