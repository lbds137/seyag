---
id: TASK-483
title: >-
  claude-role flag shapes get guessed
status: Done
assignee: []
created_date: '2026-12-20T11:43:52Z'
labels:
  - bin
  - mining
dependencies: []
priority: low
ordinal: 483000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1220-08, relayed by the the coordinator mining sweep on 2026-12-20. Counts and probes are the sweep's, not re-checked here. --set status "x" (space form), a positional role name, --file before the verb. Suggested: accept the space form, or print the exact corrected command in the error.

Reply to the coordinator with "w1220-08 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`--set status "x"` works like `status="x"` for the five keys, and a missing value names the right form. `--file F` may stand before the verb. A positional role name or role file prints the `--file` command to run. All refusals exit 2 and write nothing.
<!-- SECTION:FINAL_SUMMARY:END -->
