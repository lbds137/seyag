---
id: TASK-488
title: >-
  a re-check time is written down with no wake armed
status: Done
assignee: []
created_date: '2026-12-20T11:43:53Z'
labels:
  - hooks
  - mining
dependencies: []
priority: low
ordinal: 488000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1213-07, relayed by the the coordinator mining sweep on 2026-12-20. Counts and probes are the sweep's, not re-checked here. 11/8. Advisory, non-blocking Stop-hook note when the final text names a future re-check and the turn armed nothing. A blocking version would be a new guard: the owner's call.

Reply to the coordinator with "w1213-07 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Ruled out 2026-12-22. The newest mining sweep has eight rows where a wake was armed or re-armed properly and one miss: a session said it had scheduled a wake and had made no schedule call, which cost 18 minutes. An advisory note on any mention of a later time would mostly fire on turns that need none. Reopen if a later sweep shows two or more misses; the check to build then is "said scheduled, no schedule call in the turn".
<!-- SECTION:FINAL_SUMMARY:END -->
