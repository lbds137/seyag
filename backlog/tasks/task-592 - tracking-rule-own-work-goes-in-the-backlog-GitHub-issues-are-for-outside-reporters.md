---
id: TASK-592
title: >-
  tracking rule: own work goes in the backlog, GitHub issues are for outside
  reporters
status: Done
assignee: []
created_date: '2026-12-25T05:21:00Z'
updated_date: '2026-12-27T08:02:00Z'
labels:
  - docs
dependencies: []
priority: low
ordinal: 592000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner decision 2026-12-25: this repo's own work is tracked in the backlog; GitHub issues are for outside reporters only. A valid outside issue is first filed as a backlog card (with the issue's repro), fixed through the normal PR flow, and the issue is closed with a one-line pointer to the card.

Work (rides the next PR touching each file - not standalone):
- one line in the backlog-md skill stating the rule (generic wording: own work goes in the backlog; issues are for outside reporters; a valid issue gets a card filed and linked)
- one short README line for outside readers saying the same

Filed alongside the guard-dedup card so the rule is not lost when issue #69 is closed.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped with TASK-600: the backlog-md skill's "Issues are for outside reporters" bullet and the README's Issues section.
<!-- SECTION:FINAL_SUMMARY:END -->
