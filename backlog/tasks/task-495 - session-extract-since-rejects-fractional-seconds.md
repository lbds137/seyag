---
id: TASK-495
title: >-
  session-extract --since rejects the fractional-second timestamps session-log mark writes
status: Done
assignee: []
created_date: '2026-12-20T11:46:08Z'
labels:
  - bin
  - mining
dependencies: []
priority: medium
ordinal: 495000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1201-02, approved by the owner on 2026-12-20 (relayed by the the coordinator session). Counts and probes are the sweep's, not re-checked here. --since 2026-12-01T00:00:00.123456Z exits 2 (still open 12-20).

Reply to the coordinator with "w1201-02 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`session-extract --since` takes a fraction of 1 to 9 digits after the seconds and pads or cuts it to the three digits the logs stamp, so `.1` compares as `.100` and `.123456` as `.123`. A fraction without seconds and a UTC offset are still refused with exit 2. Probe rows in `tests/session-extract.probe.sh`, red at base. Known bound: digits past the millisecond are cut, not rounded; the logs carry none.
<!-- SECTION:FINAL_SUMMARY:END -->
