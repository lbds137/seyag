---
id: TASK-604
title: an eval that exports GH_REPO leaves upstream-submission-guard judging the earlier value
status: To Do
assignee: []
created_date: '2026-12-27T06:30:00Z'
labels:
  - hooks
dependencies: []
priority: medium
type: bug
ordinal: 604000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`export GH_REPO=<own>/x; eval 'export GH_REPO=<other>/x'; gh pr create --fill` exits 0, while bash targets `<other>/x` (observed against main's check module on 2026-12-27). The shared walk runs an `eval` body on a copy of the state, so the export never reaches the state the guard reads. `.`/`source` of a script that exports GH_REPO is likely the same (not run). Found while reverting the TASK-593 resolver, which had covered it from the guard side. Related: TASK-430 and TASK-530 (other writes the walk does not see).

Control rows, run by a second session against the installed 0.12.10 guard with `SYG_OWN_OWNERS=me-owner` (each followed by `gh pr create --fill`):
1. `export GH_REPO=other/x` exits 2 (right).
2. `export GH_REPO=me-owner/x` exits 0 (right).
3. `export GH_REPO=me-owner/x; eval 'export GH_REPO=other/x'` exits 0 (wrong, should be 2).

Rows 1 and 2 show the guard does read GH_REPO, so row 3 fails on the eval alone.

Fix direction: after `eval`, `source`, `.` or a same-text function call, the tracked GH_REPO/GH_HOST-style exports become unverifiable rather than keep their old value.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The eval, `.` and function-call forms exit 2, red-first rows in upstream-submission-guard.probe.sh, and any walk-consumer rows the change flips are updated in the same diff
<!-- AC:END -->
