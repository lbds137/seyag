---
id: TASK-561
title: >-
  live-checkout-guard: a commit in a scratch repo named through a variable is
  blocked as one in the live checkout
status: To Do
assignee: []
created_date: '2026-12-23T13:18:00Z'
labels:
  - guard
dependencies: []
priority: low
ordinal: 561000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
With the session cwd in the live checkout, a command that makes a scratch repo and commits there through a variable is blocked with "git commit in live checkout". Seen twice on 2026-12-23: `R=$(mktemp -d $B/gr.XXXX); git init -q $R; git -C $R ... commit`, and `S=/tmp/...; cd $S/gr && git init -q r && git -C r ... commit`.

Inferred, not checked in the code: the guard cannot resolve the folder and falls back to the cwd. Failing closed is right when the target is unknown, so the fix is to resolve the plain cases (a variable assigned one literal in the same command; a value from mktemp -d, which is never the live checkout), not to let unknown targets through.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Both commands above pass from a cwd in the live checkout
- [ ] #2 A commit whose folder cannot be resolved is still blocked there
<!-- AC:END -->
