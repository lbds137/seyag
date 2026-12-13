---
id: TASK-417
title: 'safe-worktree-clean: sweep --apply repeats the broken keep-file line per repo'
status: To Do
assignee:
  - seyag-b
created_date: '2026-12-13T10:40:00Z'
labels:
  - bin
  - lane-b
dependencies: []
priority: low
type: bug
ordinal: 417000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
PR #706 review low 4 (TASK-416 scope gap). The multi-repo sweep parent's early paths run before `keep_load`, and each child repo run loads the keep file itself, so a sweep `--apply` with a broken keep file prints the keep-file line once per child repo instead of once. Output before and after #706 is identical; nothing is removed wrongly (each child still refuses on the broken keep file).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A sweep `--apply` (and `--locks-apply`) with a broken keep file prints the keep-file line exactly once
- [ ] #2 A probe row pins the once-per-sweep count
<!-- AC:END -->
