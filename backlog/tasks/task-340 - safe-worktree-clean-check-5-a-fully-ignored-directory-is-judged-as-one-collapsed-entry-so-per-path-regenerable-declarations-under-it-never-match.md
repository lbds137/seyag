---
id: TASK-340
title: >-
  safe-worktree-clean check 5: a fully-ignored directory is judged as one
  collapsed entry, so per-path regenerable declarations under it never match
status: To Do
assignee: []
created_date: '2026-12-03T16:51:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 340000
---

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A repo declaring an inner path under a whole-dir-ignored directory: a worktree holding only that inner path's scratch (empty dir and populated shapes both) shows no ignored hold on the outer directory
- [ ] #2 A non-declared file elsewhere under that same directory still produces an ignored hold (the widening case cannot recur)
- [ ] #3 Probe or unit coverage pins both shapes (collapsed entry empty; collapsed entry with content)
<!-- AC:END -->
