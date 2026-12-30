---
id: TASK-491
title: >-
  context-block gate counts the handoff as done before the write lands
status: Done
assignee: []
created_date: '2026-12-20T11:46:08Z'
updated_date: '2026-12-22T07:33:00Z'
labels:
  - hooks
  - mining
dependencies: []
priority: medium
ordinal: 491000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1220-16, approved by the owner on 2026-12-20 (relayed by the the coordinator session). Counts and probes are the sweep's, not re-checked here. A write another hook refuses still counts (seen once, and the code reads that way); stop mode then refuses claude-role --need, --stamp and TaskStop (4 sessions). Check the write landed, and allow those three. Guard logic: the strong-tier model builds it, with a probe row showing the true catch still blocks.

Reply to the coordinator with "w1220-16 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
The done marker records the handoff call's id, and the next tool call or prompt looks up its result in the transcript: an error removes the marker and the session is armed again. While stopped, the pick waits briefly for that result and is blocked without one. `TaskStop` and a single `claude-role --stamp`, `--need`, `--need-done` or `--size` call pass, armed or stopped, and do not count as the handoff.

Known bounds: a command whose failure is masked by a pipe reads as landed, and a write by a subagent is not checked. Closes TASK-450 too.
<!-- SECTION:FINAL_SUMMARY:END -->
