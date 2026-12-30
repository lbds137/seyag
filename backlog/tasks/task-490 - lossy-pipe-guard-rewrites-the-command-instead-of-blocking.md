---
id: TASK-490
title: >-
  lossy-pipe guard: remove the retry it forces
status: Done
assignee: []
created_date: '2026-12-20T11:46:08Z'
labels:
  - hooks
  - mining
dependencies: []
priority: medium
ordinal: 490000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1220-01, approved by the owner on 2026-12-20 (relayed by the the coordinator session). Counts and probes are the sweep's, not re-checked here. 537 blocks in 140 transcripts in a week. Keep the rule. First TEST whether the hook can rewrite a plain trailing tail or head into save-to-file plus bounded print (untested; the event bundle does not forward rewritten input today). If it cannot, ship one helper command that the block text names. Guard logic: the strong-tier model builds it, with a probe row showing the true catch still blocks.

Reply to the coordinator with "w1220-01 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".

Closed 2026-12-22: shipped in 7a12c4c5 (#852). A PreToolUse hook can rewrite the input (tested live), so the guard can swap a final tail or head for the new bin keep-tail: SYG_LOSSY_PIPE_REWRITE=1, off by default. Over a week of logged calls 327 of 682 blocks become rewrites and 355 stay blocks. An allowlist has to permit keep-tail before the setting is switched on.
<!-- SECTION:DESCRIPTION:END -->
