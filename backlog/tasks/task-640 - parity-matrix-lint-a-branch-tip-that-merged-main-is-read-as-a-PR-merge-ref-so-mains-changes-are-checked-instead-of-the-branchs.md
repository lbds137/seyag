---
id: TASK-640
title: >-
  parity-matrix-lint: a branch tip that merged main is read as a PR merge ref,
  so main's changes are checked instead of the branch's
status: To Do
assignee: []
created_date: '2026-12-28T15:24:00Z'
labels:
  - parity
  - review-lows
dependencies: []
priority: high
ordinal: 640000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From a later Claude re-review of merged PRs, read against main 00f4393b; not re-checked since filing. (#689) bin/parity-matrix-lint:868 'if pr_head:' treats every two-parent head as a PR merge ref. The reviewer reproduced it: --diff-base cb5cf29a --diff-head 59c0945f reports SYG-01, SYG-08 and SYG-12 for files that branch never touched. Local callers hit it (hooks/lib/checks/pr-parity-gate.py:261,:268; bin/pr-open:404), CI does not. Inferred, not shown: the branch's own drift passes unseen. Fix idea: unwrap only on an explicit flag CI passes, or add the ancestor guards from #687.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A probe row for a tip that merged main is red before the fix and green after
<!-- AC:END -->
