---
id: TASK-639
title: >-
  discard-guard: hidden tagged edits missed by an exclude-only pathspec and by
  submodule.recurse
status: To Do
assignee: []
created_date: '2026-12-28T14:55:00Z'
labels:
  - discard-guard
  - security
dependencies: []
priority: low
ordinal: 639000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the TASK-434 review (same result before and after that change), reproduced on git 2.98.0. (1) Root file a is assume-unchanged and edited, cwd is a subdirectory: 'git checkout HEAD -- :!b' passes and resets a, because ls-files limits an exclude-only pathspec to the cwd while checkout applies it tree-wide. Fix idea: judge as opaque when every path word is an exclusion. (2) With submodule.recurse=true, 'git checkout HEAD -- .' resets a tagged edit inside a submodule; the parent's ls-files never lists it.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Both repros no longer pass silently, pinned red-first in discard-guard.probe.sh
<!-- AC:END -->
