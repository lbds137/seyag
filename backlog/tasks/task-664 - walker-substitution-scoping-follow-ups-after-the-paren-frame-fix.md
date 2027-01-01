---
id: TASK-664
title: walker substitution-scoping follow-ups after the paren-frame fix
status: To Do
assignee: []
created_date: '2027-01-01T06:46:00Z'
labels:
  - hooks
dependencies: []
blocked_on:
  - seyag:TASK-659
priority: low
ordinal: 664000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Residuals from the TASK-659 advisor pass and PR #1064, after the substitution-interior fix lands. (1) expand_vars conflates empty with unknown (a known-empty value returns the raw token), so a parent-shell chdir into an empty variable still false-blocks a judged mutating git later (bash fails that chdir and stays put; observed on bash 5.3.20). (2) Still-leaking shapes, false blocks only: process substitution (kept the plain entry-plus-after merge deliberately per the PR #1064 round-1 note), array literals, function-definition bodies (known gap since fdbf4f81), bare subshell groups (deliberate, pinned by the cd-a-then-x-both row in tests/shell-state.probe.sh). (3) discard.py wt_literal_verdict tolerates a step-0 reset judged at the payload cwd only because of the leak PR #1064 removes; it can narrow back to worktree-only once the PR lands.
<!-- SECTION:DESCRIPTION:END -->
