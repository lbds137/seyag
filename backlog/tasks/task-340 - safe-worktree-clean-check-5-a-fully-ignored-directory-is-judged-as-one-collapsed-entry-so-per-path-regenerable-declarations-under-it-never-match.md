---
id: TASK-340
title: >-
  safe-worktree-clean check 5: a fully-ignored directory is judged as one
  collapsed entry, so per-path regenerable declarations under it never match
status: To Do
assignee:
  - Seyag
created_date: '2026-12-03T16:51:00Z'
labels:
  - bin
  - tests
dependencies: []
priority: high
ordinal: 340000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner ruling via Deck (AskUserQuestion 12-03 ~12:07 EST): Seyag owns it; machloket
TASK-181 resumes its own queue and re-proves once this lands. Raised to high by the same
ruling (it blocks machloket TASK-181): when the release carrying the fix ships, Seyag
messages Machloket Server with that release. Unit assigned to whichever Seyag lane frees
first — lane A took it (B mid-unit, 12-03 12:0x).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A repo declaring an inner path under a whole-dir-ignored directory: a worktree holding only that inner path's scratch (empty dir and populated shapes both) shows no ignored hold on the outer directory
- [ ] #2 A non-declared file elsewhere under that same directory still produces an ignored hold (the widening case cannot recur)
- [ ] #3 Probe or unit coverage pins both shapes (collapsed entry empty; collapsed entry with content)
<!-- AC:END -->
