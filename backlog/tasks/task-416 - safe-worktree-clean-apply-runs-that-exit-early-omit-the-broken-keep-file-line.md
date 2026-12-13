---
id: TASK-416
title: 'safe-worktree-clean: apply runs that exit early omit the broken keep-file line'
status: To Do
assignee:
  - seyag-b
created_date: '2026-12-13T10:05:00Z'
labels:
  - bin
  - lane-b
dependencies: []
priority: medium
type: bug
ordinal: 416000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
PR #703 review finding 1 (gemma unit syb-683): the startup "keep list is ignored" warning is now dry-run only, and apply modes report a broken keep file only at the apply-time re-check. Apply exits that fire before it (`--only` on a non-worktree, backup dir inside a worktree, `hold plan changed`, the commit-carrying `--apply-hold` refusal) now say nothing about the broken keep file, so the operator fixes one error and learns of the keep problem only on the next run. Nothing is removed on those paths (all exit 2).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Apply modes print the keep-file problem at startup without the "; the keep list is ignored this run" clause, and the apply-time re-check does not print it a second time
- [ ] #2 Probe rows: an early apply exit with a broken keep file names the keep problem; a normal apply run prints it exactly once
<!-- AC:END -->
