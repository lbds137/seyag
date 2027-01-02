---
id: TASK-679
title: >-
  push-tree-guard: run_command scans all of argv instead of cmd_prefix for
  repo-env assignments
status: To Do
assignee: []
created_date: '2027-01-02T11:09:00Z'
labels:
  - push-tree-guard
  - security
dependencies: []
priority: medium
ordinal: 677000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From PR #1086 (TASK-630) round-2 review low 1: plugins/seyag/hooks/lib/push_tree.py run_command scans all of argv for REPO_ENV assignments rather than runner_wrap.cmd_prefix(argv, unwrapped). A commit message such as git commit -m 'GIT_DIR=foo' is misread as re-pointed and records an unknown-tree commit, creating a small fail-open route where a subsequent push from another worktree passes. Also pin prefix/exported GIT_DIR= and GIT_COMMON_DIR= rows (PR #1086 low 7).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 git commit -m 'GIT_DIR=foo' does not record an unknown-tree commit; prefix/exported GIT_DIR= and GIT_COMMON_DIR= rows pinned red-first in push-tree-guard.probe.sh
<!-- AC:END -->
