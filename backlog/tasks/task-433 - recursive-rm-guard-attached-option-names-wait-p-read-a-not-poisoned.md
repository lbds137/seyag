---
id: TASK-433
title: 'recursive-rm-guard: attached-option names (wait -pD, read -aD) are not poisoned'
status: To Do
assignee: []
created_date: '2026-12-14T07:40:00Z'
labels:
  - hooks
  - recursive-rm-guard
  - security
priority: medium
type: bug
ordinal: 433000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From PR #740's PASS review (low 1, a guard bypass, so it is filed here rather than carried). The mutator loop in `plugins/seyag/hooks/lib/delete_commands.py` (~344-350) poisons only arguments that start with an identifier. A name glued to its option letter slips through, and the reviewer confirmed both forms against the merged tree:

- `D=/s/x; wait -pD 1; rm -rf "$D"` leaves D bound to `/s/x`.
- `D=/s/x; read -aD; rm -rf "$D"` leaves D bound to `/s/x`.

The impact is small. `wait -pD` writes a pid, so the target becomes a cwd-relative number. `read -aD` reads stdin, which is normally empty in a tool call. Either way the scratch exemption trusts a binding that bash has changed. `printf -vNAME` already gets this treatment in `_poison_from_printf`.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 For wait/read/mapfile/readarray, the identifier attached to a name-taking option (`-p`, `-a`, or a cluster ending in one) is poisoned, with probe pins for `wait -pD` and `read -aD` that fail before the fix
- [x] #2 Class sweep over the other `_VAR_MUTATORS` entries' name-taking options, recorded here
<!-- AC:END -->

## Sweep (AC #2)

`unset`, `declare`, `typeset`, `local`, `export`, `readonly`, `getopts`, `let`: no option takes a variable name. `mapfile`/`readarray`: the array name is positional; `-d -n -O -s -u -c -C` take non-name values. The `-C` callback gap is TASK-477.
