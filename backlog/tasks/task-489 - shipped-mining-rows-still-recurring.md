---
id: TASK-489
title: >-
  shipped mining rows that still recur
status: Done
assignee: []
created_date: '2026-12-20T11:43:53Z'
labels:
  - hooks
  - mining
dependencies: []
priority: medium
ordinal: 489000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1213-08, relayed by the the coordinator mining sweep on 2026-12-20. Counts and probes are the sweep's, not re-checked here. w1206-05 (33), w1025-08 (24), w1101-18 (17), w1206-01 (15). For each say whether the trips are the guard working or the fix not holding; reply per row.

Reply to the coordinator with "w1213-08 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Verdict per row, from the sweep's evidence and the code:

- w1206-01 (branch guard): the guard working. Its block prints a usable branch name, so a trip costs one retry.
- w1206-05 (guessed identifiers): ruled out for more work. The shipped fix covers SHAs given to `pr-ci-wait` (not re-tested here); most of the listed trips are guessed file names, which fail at once and cost one listing.
- w1025-08 (spec ledger): the fix was not holding. `dispatch-spec-ledger-gate` now prints a row shape to copy, and says when the prompt itself must hold the section.
- w1101-18 (PR body preflight): the fix was not holding. The banner never said a cite needs backticks, and the preflight it printed was an absolute path. It now says so and names the new `pr-body-check` command.

The same absolute-path preflight in `upstream-submission-guard` is TASK-531.
<!-- SECTION:FINAL_SUMMARY:END -->
