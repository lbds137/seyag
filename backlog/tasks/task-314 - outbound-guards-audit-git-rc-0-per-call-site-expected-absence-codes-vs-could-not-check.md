---
id: TASK-314
title: >-
  outbound guards: audit git rc>0 per call site (expected-absence codes vs
  could-not-check)
status: Deferred
assignee: []
created_date: '2026-11-30T14:22:00Z'
labels:
  - security
  - hooks
dependencies: []
priority: medium
ordinal: 313000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Council review of TASK-305 found that every git returncode above zero reads as "not set" in the git helpers under hooks/lib (prepush_state._git, commit_diff.git, outbound.pushed_messages, shell_state._read_toplevel). For each git call in the two outbound guards (private-term-guard, session-url-gate) path, list the exit codes that mean absence (config --get 1, rev-parse 128 outside a repo, ...) and decide whether other codes should be recorded in lib/git_unanswered.py as could-not-check. Measure the false-block risk on recent session logs first (tests/replay-hook.sh). Deferred trigger: before TASK-304 fail-closed marker ships.
<!-- SECTION:DESCRIPTION:END -->
