---
id: TASK-469
title: claude-role refuses a write when the calling session cannot be identified
status: To Do
assignee: []
created_date: '2026-12-19T18:25:00Z'
labels:
  - claude-role
  - fleet
dependencies: []
priority: high
ordinal: 469000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found 12-19 by the Deck session. A role handoff written by an agy-driven session landed in a different role's file twice (10:44 and 11:13 EST). Both writes were `claude-role --set --handoff <file>` run with no `--file`, from the caller's HOME directory, so no role folder matched the working directory. Writes from a role's own repo directory landed in the right file. The other role's file was restored from git; nothing was lost, but a role's handoff and Next steer its next session.

The fallback that chose the file instead of failing has not been traced yet. One guess, not proven: with no folder match and no Claude session id (an agy pane has none), the resolver falls back to the most recently active role or session. Trace it first.

Wanted: a write (`--set`, `--handoff`, `--next`, `--stamp`) whose caller cannot be identified (cwd matches no role folder, no `--file`, and no Claude session id to look up) refuses with a non-zero exit instead of guessing. The message names the file it would have chosen and shows the explicit `--file` form to use.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The fallback that picked another role's file is traced and named in the task notes
- [ ] #2 A write with no `--file`, no cwd match and no identifiable session exits non-zero, changes no role file, and prints the file it would have picked plus the `--file` form
- [ ] #3 Writes that identify the caller by cwd, by `--file`, or by session id behave as today
- [ ] #4 Red-first probe: run from `$HOME` with no `--file`, assert a non-zero exit and that no role file changed; plus one row per accepted way of identifying the caller
<!-- AC:END -->
