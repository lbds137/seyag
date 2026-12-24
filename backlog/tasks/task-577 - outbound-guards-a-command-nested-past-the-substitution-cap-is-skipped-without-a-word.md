---
id: TASK-577
title: >-
  outbound guards: a command nested past the substitution cap is skipped without
  a word
status: To Do
assignee: []
created_date: '2026-12-24T02:28:00Z'
labels:
  - hooks
  - false-negative
dependencies: []
priority: low
ordinal: 577000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From the #933 review. `outbound.all_pipelines` reads eight substitution levels (`MAX_SUBSTITUTION_DEPTH`); deeper text is skipped, so private-term-guard and session-url-gate pass it silently. `branch_switch._substitution_hides_execution` gives up the read and fails closed at the same depth. Reaching nine levels by accident is unlikely.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A command with unread levels past the cap blocks or is named as unread, in both guards
- [ ] #2 A replay of local logs shows no false block
<!-- AC:END -->
