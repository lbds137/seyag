---
id: TASK-530
title: 'shell_state: a mapfile/readarray -C callback can change tracked variables unseen'
status: To Do
assignee: []
created_date: '2026-12-22T04:02:00Z'
labels:
  - hooks
  - security
dependencies: []
priority: low
type: bug
ordinal: 530000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Sibling of TASK-477, found in its sweep by reading the code, not by a run. `hooks/lib/shell_state.py` handles `mapfile`/`readarray` by marking only the array name unknown and skips the value of `-C`, which bash runs as code. A callback such as `export` can therefore set a variable (`GH_REPO`, a `cd` target) that the guards built on this module still expand to its earlier value. `eval` and `source` are a documented known gap in the same module, so the choice is to mark every tracked variable unknown on `-C`, or to name the callback in that known-gap line.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A `-C` callback (attached, separate or clustered) either makes tracked variables unknown, with a row in `tests/shell-state.probe.sh` that fails before the fix, or is listed in the module's known gaps with the reason
<!-- AC:END -->
