---
id: TASK-430
title: >-
  shell_state: getopts does not invalidate OPTARG/OPTIND (implicit builtin
  writes)
status: Done
assignee: []
created_date: '2026-12-14T06:32:00Z'
updated_date: '2026-12-20T14:27:00Z'
labels:
  - hooks
  - shell-state
dependencies: []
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
- [x] #1 shell_state's `getopts` branch sets `OPTARG` and `OPTIND` to unknown (None), with a probe row through one consuming guard that fails before the fix
- [x] #2 Remaining implicit-write builtins checked against shell_state and each either handled or recorded as not reaching a guard decision
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
AC1: getopts now masks OPTARG and OPTIND. Runtime row: local-suite-guard passed (rc 0) a full-suite run reached through a stale OPTARG before the fix and blocks it (rc 2) after.
AC2: also handled alias NAME=VALUE (BASH_ALIASES), hash -p (BASH_CMDS) and select (loop variable, REPLY). Not modelled: let, (( )), wait -p, coproc, checkwinsize COLUMNS/LINES write integers only, so they cannot name a chosen directory. source and eval are the module docstring's known gap. ${x:=y} assigns only when x is unset or empty, where the walker already leaves the word unresolved. declare -n namerefs: filed separately.

Review round 1 (#808): the AC2 sweep missed the string writers. $_, BASH_REMATCH, BASH_COMMAND, BASH_ARGV, BASH_ARGV0, BASH_SOURCE, FUNCNAME and DIRSTACK are now always unresolved in expand_vars; unalias and hash -r/-d mask too. The integer-only writers stay unmodelled: a numeric directory name is judged too contrived.
<!-- SECTION:NOTES:END -->
