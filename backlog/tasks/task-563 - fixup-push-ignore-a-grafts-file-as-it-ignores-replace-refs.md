---
id: TASK-563
title: 'fixup-push: ignore a grafts file as it ignores replace refs'
status: To Do
assignee: []
created_date: '2026-12-23T15:03:11Z'
labels:
  - git
dependencies: []
priority: low
ordinal: 563000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`bin/fixup-push` exports GIT_NO_REPLACE_OBJECTS=1 and leaves grafts on, so its history checks before a force push can read other parents than the real ones. From reading the code; no wrong verdict was produced. TASK-560 closed the same gap in the pre-push checks with GIT_GRAFT_FILE=/dev/null/none (a plain /dev/null makes git print a deprecation hint).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A probe row with a grafts file that changes a verdict of fixup-push fails before the change and passes after it, or the task closes with the check that shows no verdict can change
<!-- AC:END -->
