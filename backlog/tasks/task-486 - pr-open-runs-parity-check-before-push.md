---
id: TASK-486
title: >-
  missing parity-matrix citation is found only by CI after the push
status: Done
assignee: []
created_date: '2026-12-20T11:43:52Z'
labels:
  - bin
  - mining
dependencies: []
priority: medium
ordinal: 486000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1213-05, relayed by the the coordinator mining sweep on 2026-12-20. Counts and probes are the sweep's, not re-checked here. 13/11. Suggested: pr-open (and the pr-monitoring pre-push step) runs the parity check on the draft body and prints missing row ids, non-blocking.

Reply to the coordinator with "w1213-05 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`pr-open` runs `parity-matrix-lint` on the diff and the body before it creates the PR and names the uncited rows on stderr; it never blocks. The pr-monitoring skill runs the same check on the draft body before the first push. Probe cases 31-34 in `tests/pr-open.probe.sh`.
<!-- SECTION:FINAL_SUMMARY:END -->
