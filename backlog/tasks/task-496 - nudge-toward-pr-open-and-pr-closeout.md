---
id: TASK-496
title: >-
  pr-open and pr-closeout go unused though pr-monitoring names them
status: Done
assignee: []
created_date: '2026-12-20T11:46:08Z'
labels:
  - hooks
  - mining
dependencies: []
priority: low
ordinal: 496000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1201-05, approved by the owner on 2026-12-20 (relayed by the the coordinator session). Counts and probes are the sweep's, not re-checked here. No hook or skill step points at them. Warn-only nudge.

Reply to the coordinator with "w1201-05 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".

Closed 2026-12-22: shipped in 600ed978 (#846). The reminder after a hand-made PR create names `pr-open` and `pr-closeout`; a plain push does not. The skill already named both, so the gap was the moment, not the text.
<!-- SECTION:DESCRIPTION:END -->
