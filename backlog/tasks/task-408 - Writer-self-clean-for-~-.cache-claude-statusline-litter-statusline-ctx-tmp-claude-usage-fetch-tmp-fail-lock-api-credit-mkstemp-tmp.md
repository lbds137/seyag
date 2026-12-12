---
id: TASK-408
title: >-
  Writer self-clean for ~/.cache/claude-statusline litter (statusline ctx-*/tmp,
  claude-usage fetch tmp/fail/lock, api-credit mkstemp tmp)
status: In Progress
assignee:
  - Seyag B
created_date: '2026-12-12T06:26:00Z'
labels:
  - bin
  - lane-b
dependencies: []
priority: low
type: bug
ordinal: 408000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
DP TASK-550's seyag side (handed over by Seyag A 12-12; the DP store marks Done pending 'the seyag lane's writer-cleanup PR'; landing it also closes DP PR #16's lows row 'cache TTL & prune ctx-*' — cite both in the PR body). Every litter writer is a seyag plugin bin writing ~/.cache/claude-statusline/ (HYPHENATED path — trust the writers' code, not the DP comment's ~/.cache/claude/statusline). Writers self-clean (safe-clean ruled out: ~/.cache is outside any repo). Retention classes (DP task-550 comment 12-04, verified against the writers 12-12): statusline render path, throttled daily — ctx-* >30d + .tmp.$$ residue >1h; claude-usage fetch path — usage.json.tmp.$$ (+ .hdr residue) >1h, refreshing >1h, usage.json.fail >24h with PAST mtime (future mtime = live backoff marker, never delete), lock >30d; api-credit — mkstemp .api-credit.*.tmp / .api-credit-live.*.tmp >1h (a kill leaves them behind). Litter measured 12-12 by Seyag A: 7.6M, 1753 ctx-* files, 203 .tmp files. Probes statusline/claude-usage/api-credit .probe.sh all exist — extend each. Lane B (bin/** + their probes).
<!-- SECTION:DESCRIPTION:END -->
