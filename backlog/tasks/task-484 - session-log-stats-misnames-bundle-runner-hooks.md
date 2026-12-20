---
id: TASK-484
title: >-
  session-log stats cannot name hooks blocked through the event bundle runner
status: To Do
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
Weekly mining row w1220-22, relayed by the Deck mining sweep on 2026-12-20. Counts and probes are the sweep's, not re-checked here. A bracket of the form 'bash .../hooks/run.sh' is not resolved (bin/session-log, about lines 1837-1842); 231 of 537 lossy-pipe blocks in the window have it. Suggested: read the banner whenever the bracket is the bundle runner. Until then guard counts from stats are low.

Reply to Deck with "w1220-22 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->
