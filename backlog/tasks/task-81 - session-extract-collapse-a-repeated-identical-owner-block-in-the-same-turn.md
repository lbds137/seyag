---
id: TASK-81
title: 'session-extract: collapse a repeated identical owner block in the same turn'
status: Done
assignee: []
created_date: '2026-11-22T16:45:00Z'
labels:
  - session-mining
dependencies: []
priority: low
ordinal: 81000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Mining row w1122-03 (counts 13/13: items/sessions). Headless sessions carry the whole user payload twice in owner extracts. Drop an owner block that is identical to the previous one in the same turn, and print a count line of the blocks dropped.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in 0.3.285. Scope, read against the code: the doubled block is a queued `enqueue` entry followed by an identical non-meta `type=="user"` entry (a headless `-p` prompt, or a mid-turn message that was later delivered as a turn), not two identical user blocks. `session-extract` now writes such an enqueue only once, as the user block, and the count line ends `, N repeats dropped`. A streaming first pass keeps only user text and enqueues, so the second, in-memory pass stays small (11 MB peak on a 43 MB log, where reading the whole log into memory peaked at 146 MB). The `--since` and empty-content filters apply before the repeat check. Probe: four rows (written once, a different queued message kept, the count line, `--since` before the repeat check). Red-first: against the 0.3.284 code, four rows FAIL. The first attempt came from the Gemma worker lane and was discarded (FAIL: its probe rows were trapped in a heredoc with no end line, so the probe passed without running them, and its mid-turn path dropped `--since`; kept as wip commit 56bc5c45 on `worktree-gemma-81`). A Claude implementer then redid it.
<!-- SECTION:FINAL_SUMMARY:END -->
