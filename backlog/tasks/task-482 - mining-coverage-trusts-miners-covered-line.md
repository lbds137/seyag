---
id: TASK-482
title: >-
  mining-coverage trusts each miner's own COVERED line
status: Done
assignee: []
created_date: '2026-12-20T11:43:52Z'
labels:
  - bin
  - mining
dependencies: []
priority: low
ordinal: 482000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1220-07, relayed by the the coordinator mining sweep on 2026-12-20. Counts and probes are the sweep's, not re-checked here. Suggested: an optional audit input with the ranges the miner was actually shown.

Reply to the coordinator with "w1220-07 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 a sweep can check, with the shipped tool, that the lines its miners claim were shown to them
- [x] #2 without the new option the output is unchanged
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`mining-coverage --shown PATH` compares the text of each claimed range with the tool results in the miners' own transcripts and prints `UNSEEN` for a range below 95%. It takes transcripts, not a list of shown ranges as the row suggested: matching read offsets flagged 265 of 737 ranges in one sweep, because miners also read through the shell.

Run on the w1220 sweep: 1,436 ranges, 0 unseen, as in that sweep's hand-written audit; against one transcript instead of all 251, 1,426 unseen. Limits: a line that another miner was shown counts as shown, and only Claude Code transcripts are read.
<!-- SECTION:FINAL_SUMMARY:END -->
