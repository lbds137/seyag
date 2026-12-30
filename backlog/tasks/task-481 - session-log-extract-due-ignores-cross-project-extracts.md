---
id: TASK-481
title: >-
  session-log ledger --extract-due ignores extracts kept in a cross-project sweep folder
status: Done
assignee: []
created_date: '2026-12-20T11:43:52Z'
labels:
  - bin
  - mining
dependencies: []
priority: medium
ordinal: 481000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1220-05, relayed by the the coordinator mining sweep on 2026-12-20. Counts and probes are the sweep's, not re-checked here. 1,391 false due rows in one sweep. Suggested: a configurable extra extract root.

Reply to the coordinator with "w1220-05 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`session-log ledger --extract-due` also looks for each extract by file name under every corpus root, at any depth. The roots are those `session-log grep` searches (`SYG_SESSION_LOG_CORPUS`, so no new knob); `off` leaves only the project's own folder. When several copies exist, the newest header stamp decides. Probe rows in `tests/session-log.probe.sh`: fresh, stale, newest-wins, named root and knob off. On one machine's real logs the report went from 1,681 rows to none right after a full sweep.
<!-- SECTION:FINAL_SUMMARY:END -->
