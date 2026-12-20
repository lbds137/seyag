---
id: TASK-477
title: 'recursive-rm-guard: a mapfile/readarray -C callback is evaluated unseen'
status: To Do
assignee: []
created_date: '2026-12-20T01:10:00Z'
labels:
  - hooks
  - recursive-rm-guard
  - security
priority: medium
type: bug
ordinal: 477000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found during the TASK-433 sweep. `mapfile -c1 -C<cb>` and `readarray` evaluate the callback as shell code, so a callback can rebind a variable the scratch exemption trusts (the worker observed this with a quoted assignment; a one-word callback such as `-Cunset` also runs). Likely fix: disable variable trust (`vars_disabled`) when either builtin gets `-C`.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A `mapfile`/`readarray` with `-C` (attached, separate or clustered) stops the scratch exemption trusting same-command bindings, with probe rows that fail before the fix
<!-- AC:END -->
