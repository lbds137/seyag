---
id: TASK-647
title: >-
  relay-ruling: transcript path, session id precedence and relayed
  AskUserQuestion answers
status: To Do
assignee: []
created_date: '2026-12-28T17:15:00Z'
labels:
  - relay-ruling
  - security
dependencies: []
priority: medium
ordinal: 647000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Peer request (their TASK-1246), from a code reading, not reproduced: check each first. (a) refuse a --transcript file outside the harness transcript folder; (b) do not let an env session id outrank the real one; (c) do not quote as the owner's words an AskUserQuestion answer that the typed log marks as relayed by another program.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Each of a, b, c is reproduced and fixed with a probe row, or ruled out with the reason
<!-- AC:END -->
