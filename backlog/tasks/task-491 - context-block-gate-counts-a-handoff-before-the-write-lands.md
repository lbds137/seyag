---
id: TASK-491
title: >-
  context-block gate counts the handoff as done before the write lands
status: To Do
assignee: []
created_date: '2026-12-20T11:46:08Z'
labels:
  - hooks
  - mining
dependencies: []
priority: medium
ordinal: 491000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1220-16, approved by the owner on 2026-12-20 (relayed by the Deck session). Counts and probes are the sweep's, not re-checked here. A write another hook refuses still counts (seen once, and the code reads that way); stop mode then refuses claude-role --need, --stamp and TaskStop (4 sessions). Check the write landed, and allow those three. Guard logic: the strong-tier model builds it, with a probe row showing the true catch still blocks.

Reply to Deck with "w1220-16 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->
