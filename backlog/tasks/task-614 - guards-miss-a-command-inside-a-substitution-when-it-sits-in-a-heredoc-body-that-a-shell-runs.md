---
id: TASK-614
title: >-
  guards miss a command inside a substitution when it sits in a heredoc body
  that a shell runs
status: To Do
assignee:
  - Seyag
created_date: '2026-12-27T15:59:00Z'
labels:
  - bug
dependencies: []
priority: medium
ordinal: 614000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found during the #983 sweep; all miss with or without any quote in the body, so this is a different class from TASK-152. Related: TASK-565, TASK-544.

- [ ] lossy-pipe-guard allows a filtered push inside a substitution inside a shell-read heredoc (verified by running the hook: rc 0, against rc 2 for the same text outside the heredoc).
- [ ] substitution_spans_matching strips every body, shell-read ones included (read and probed, not run through a hook).
- [ ] branch_switch _substitution_hides_execution misses the same shape (probed, not through a hook).
- [ ] shell_state.walk missed a gh subject nested as eval of a quoted substitution inside another (reported by the fix worker, not re-verified).
<!-- SECTION:DESCRIPTION:END -->
