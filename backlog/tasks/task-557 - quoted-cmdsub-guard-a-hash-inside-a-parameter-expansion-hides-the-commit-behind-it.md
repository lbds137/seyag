---
id: TASK-557
title: >-
  quoted-cmdsub-guard: a hash inside a parameter expansion hides the commit
  behind it
status: To Do
assignee: []
created_date: '2026-12-23T10:45:24Z'
labels:
  - guard
dependencies:
  - TASK-553
priority: low
type: bug
ordinal: 557000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`plugins/seyag/hooks/lib/checks/quoted-cmdsub-guard.py` has its own tokenizer, which takes the `#` in `${x:-a #b}` for a comment and skips the rest of the line. Seen on the hook:

- `echo ${x:-a #b}; git commit -m "fix $(id)"` exits 0 (missed)
- `echo ${x:-a b}; git commit -m "fix $(id)"` exits 2 (control)
- `echo $(( 1 #b )); git commit -m "fix $(id)"` exits 2 (judged right)

The guard warns about an accidental substitution in a commit message, so a miss costs a wrong message, not a destructive command. Take the comment ranges from `lib/shell_quotes.py`, or teach the tokenizer to pass over `${...}`.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The missed shape above blocks, pinned by a row that is red before the fix
- [ ] #2 A commit named in a real comment still passes, pinned by a row
<!-- AC:END -->
