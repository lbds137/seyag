---
id: TASK-487
title: >-
  pr-body-ref-gate refuses a command-substituted --body-file path
status: Done
assignee: []
created_date: '2026-12-20T11:43:52Z'
labels:
  - hooks
  - mining
dependencies: []
priority: low
ordinal: 487000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1213-06, relayed by the the coordinator mining sweep on 2026-12-20. Counts and probes are the sweep's, not re-checked here. 9/9. Mechanism inferred from two trips: verify, then resolve it or name the compliant form in the block text.

Reply to the coordinator with "w1213-06 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
The row's inferred cause (a command-substituted path) was mostly wrong. Of 115 local blocks over 21 days, 60 could be parsed, and 55 of those were a variable set to a literal path in the same command. The gate now reads the value the command sets, ahead of its own environment, when every path through the command agrees on it and the file already exists. Before, a variable also set in the environment made it scan the wrong file. Command substitutions, `read`, loop variables and files written by the same command still block, and the block names the form that passes. Twelve probe rows fail before the fix.
<!-- SECTION:FINAL_SUMMARY:END -->
