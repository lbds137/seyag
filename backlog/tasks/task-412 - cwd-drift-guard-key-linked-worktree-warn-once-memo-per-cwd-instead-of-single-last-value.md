---
id: TASK-412
title: >-
  cwd-drift-guard: key linked-worktree warn-once memo per cwd instead of single
  last value
status: Done
assignee: []
created_date: '2026-12-12T23:26:00Z'
labels:
  - hooks
  - bug
dependencies: []
priority: medium
ordinal: 412000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
cwd-drift-guard records only a single last-warned effective cwd per session/agent in its state file. When a session operates across two or more linked worktrees in parallel tool batches (or alternates between linked worktrees), each call overwrites the other worktree's memo entry so neither converges and both repeatedly warn. Key the warn-once memo per effective cwd (or store a bounded set of warned cwds per session/agent) so parallel/alternating linked-worktree batches warn once per worktree instead of thrashing. Keep fail-open behavior on unreadable/unwritable state and add probe coverage for alternating/parallel linked worktrees.

Closed 2026-12-22: shipped in a648c908 and 2b6280f0 (#848). The state file holds every directory already warned about, so alternating worktrees warn once each.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Warn-once memo in cwd-drift-guard tracks warned linked-worktree cwds as a set (or per-cwd key) per session/agent rather than overwriting a single last value
- [x] #2 Alternating or parallel batches across two linked worktrees warn once per worktree and then allow repeats in both without re-warning
- [x] #3 Probe coverage in plugins/seyag/hooks/cwd-drift-guard.probe.sh pins alternating two-worktree convergence and existing fail-open/read-only behavior
<!-- AC:END -->
