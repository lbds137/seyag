---
id: TASK-531
title: 'upstream-submission-guard prints its preflight as an absolute path'
status: To Do
assignee: []
created_date: '2026-12-22T04:23:20Z'
labels:
  - hooks
dependencies: []
priority: low
type: bug
ordinal: 531000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Sibling of TASK-489, found in its sweep. The `--check` block in `hooks/upstream-submission-guard.sh` ends with a `Preflight: bash <absolute path> --check` line. A private-terms list that holds the home path can block a command copied from it, as happened with the PR body gate before `pr-body-check`.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The printed preflight names a command on PATH, with no absolute path, and a probe row pins that
<!-- AC:END -->
