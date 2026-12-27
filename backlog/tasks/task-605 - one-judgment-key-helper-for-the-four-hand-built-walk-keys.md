---
id: TASK-605
title: one judgment-key helper for the four hand-built walk keys
status: To Do
assignee: []
created_date: '2026-12-27T06:30:00Z'
labels:
  - hooks
dependencies: []
priority: low
type: chore
ordinal: 605000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Split from TASK-593 (a low from #970's merge review). Four lib sites still hand-build `(argv, cwd, unknown, sorted env[, worktrees])`; stored-key and lookup-key drift is the bug class #970 fixed. Add a helper next to `State.snapshot()`. Rides the next PR touching those four files.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The four sites build their key through one helper, with their probes green
<!-- AC:END -->
