---
id: TASK-471
title: >-
  Direct-push guard for husky repos (repo-local core.hooksPath wins over the
  seyag dispatcher)
status: To Do
assignee: []
created_date: '2026-12-19T18:48:00Z'
labels:
  - guard
  - hook
dependencies: []
priority: medium
ordinal: 471000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
TASK-292's direct-push check lives in git-hooks/pre-push, which a repo-local core.hooksPath (husky; tzurot and machloket-server) bypasses. Add a small entry point those repos' own pre-push can call (python3 lib/prepush_direct.py with the same four args). seyag-git-hooks status already says the guard is not in force there (shipped in TASK-292); the entry point did not. Out of scope for the TASK-292 PR per Deck review 2026-12-19.
<!-- SECTION:DESCRIPTION:END -->
