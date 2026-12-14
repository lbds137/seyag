---
id: TASK-429
title: >-
  backlog-priority-guard: judge shell-wrapper shapes ($SHELL -c without decoy,
  globbed shell path, source/. from stdin or <(...), flock -c)
status: To Do
assignee: []
created_date: '2026-12-14T01:56:00Z'
labels:
  - hooks
  - false-negative
dependencies: []
priority: medium
ordinal: 429000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Split from TASK-196 (third form, execution-confirmed in TASK-191 review 4). shell_quotes.wrapped_command_strings does not know $SHELL -c / $BASH -c without a decoy, a globbed shell path (/bin/ba?h -c), source/. reading /dev/stdin <<< or <(...), or flock F -c; a single-quoted $(npx backlog task create foo) run by one of them is rc 0. Unconfirmed: su -c, ash/mksh/fish -c, ssh host. Fix: add each wrapper shape to wrapped_command_strings with run 2 probe rows, with and without the decoy; or list the remaining ones in ACCEPTED GAPS.
<!-- SECTION:DESCRIPTION:END -->
