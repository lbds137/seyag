---
id: TASK-430
title: 'shell_state: getopts does not invalidate OPTARG/OPTIND (implicit builtin writes)'
status: To Do
assignee: []
created_date: '2026-12-14T06:32:00Z'
labels:
  - hooks
  - shell-state
priority: medium
type: bug
ordinal: 430000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the rule-2a class sweep of PR #740's review finding 1 (recursive-rm-guard trusted `OPTARG` after `getopts` rewrote it). The same class sits in `plugins/seyag/hooks/lib/shell_state.py`: its `getopts` branch invalidates the named variable but not `OPTARG`/`OPTIND`, which bash writes without either appearing in argv. Code-reading only, not runtime-confirmed: `OPTARG=<x>; getopts a: o -a <y>; <guarded cmd> "$OPTARG"` would leave the walker's state holding `<x>` while bash holds `<y>`. The `read`/`mapfile` default names (`REPLY`, `MAPFILE`) are already handled there. Also check other implicit writers (`hash -p` → `BASH_CMDS`, `alias` → `BASH_ALIASES`, `checkwinsize` → `COLUMNS`/`LINES`) and which guards consume shell_state's var bindings.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 shell_state's `getopts` branch sets `OPTARG` and `OPTIND` to unknown (None), with a probe row through one consuming guard that fails before the fix
- [ ] #2 Remaining implicit-write builtins checked against shell_state and each either handled or recorded as not reaching a guard decision
<!-- AC:END -->
