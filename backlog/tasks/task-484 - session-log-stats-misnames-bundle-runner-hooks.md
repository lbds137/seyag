---
id: TASK-484
title: >-
  session-log stats cannot name hooks blocked through the event bundle runner
status: Done
assignee: []
created_date: '2026-12-20T11:43:52Z'
labels:
  - bin
  - mining
dependencies: []
priority: medium
ordinal: 484000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1220-22, relayed by the the coordinator mining sweep on 2026-12-20. Counts and probes are the sweep's, not re-checked here. A bracket of the form 'bash .../hooks/run.sh' is not resolved (bin/session-log, about lines 1837-1842); 231 of 537 lossy-pipe blocks in the window have it. Suggested: read the banner whenever the bracket is the bundle runner. Until then guard counts from stats are low.

Reply to the coordinator with "w1220-22 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`session-log stats` reads the guard's name from the banner title when the bracket is the event bundle runner (`run.sh --event <Event>`), as it already did for `command hook <N>`. A body without a title falls back to the event name, and a named `run.sh <hook>` keeps its bracket name. Probe row in `tests/session-log.probe.sh`, red at base.
<!-- SECTION:FINAL_SUMMARY:END -->
