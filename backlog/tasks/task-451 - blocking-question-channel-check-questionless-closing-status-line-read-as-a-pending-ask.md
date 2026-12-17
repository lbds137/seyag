---
id: TASK-451
title: >-
  blocking-question-channel-check: questionless closing status line read as a
  pending ask
status: To Do
assignee: []
created_date: '2026-12-17T16:04:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 451000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
False positive x2 on 2026-12-17 (10:25, 11:25): a closing status line with no question mark ("no questions are waiting on you") was read as a pending ask. Likely trigger: the word 'questions' plus 'waiting on you' co-occurring in a line that asks nothing.

Suggested fix: require a literal '?' or an ask verb aimed at the owner before treating a line as a pending ask.

Source: DP TASK-850 step 3 inbox, ~/Projects/deck/seyag-inbox-2026-12-15.md.
<!-- SECTION:DESCRIPTION:END -->
