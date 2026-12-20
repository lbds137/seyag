---
id: TASK-498
title: 'shell_state: declare -n namerefs keep the target''s stale value'
status: To Do
assignee: []
created_date: '2026-12-20T14:07:00Z'
labels:
  - hooks
  - shell-state
dependencies: []
priority: medium
ordinal: 498000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the TASK-430 class sweep. plugins/seyag/hooks/lib/shell_state.py does not model namerefs: in the walker, D=a; declare -n r=D; r=b; cd "$D" still reaches a (run through walk(), 2026-12-20), while bash writes b into D. A guard that trusts $D then judges the wrong directory. lib/delete_commands.py handles declare -n by disabling variables; shell_state has no equivalent.
<!-- SECTION:DESCRIPTION:END -->
