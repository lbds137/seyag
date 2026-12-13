---
id: TASK-416
title: 'safe-worktree-clean: apply runs that exit early omit the broken keep-file line'
status: Done
assignee:
  - seyag-b
created_date: '2026-12-13T10:05:00Z'
updated_date: '2026-12-13T10:40:00Z'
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
- [x] #1 Apply modes print the keep-file problem at startup without the "; the keep list is ignored this run" clause, and the apply-time re-check does not print it a second time
- [x] #2 Probe rows: an early apply exit with a broken keep file names the keep problem; a normal apply run prints it exactly once
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #706 (merged 2026-12-13): apply modes print the keep-file line at startup without the ignored-this-run clause; the apply-time re-check prints only when the error text changed since startup (`KEEP_ERR_SHOWN`). Probe rows K5e (early `--only` exit names the keep problem) and K5f (each apply mode prints it once). Known gap filed as TASK-417: the multi-repo sweep parent exits before `keep_load`.
<!-- SECTION:FINAL_SUMMARY:END -->
