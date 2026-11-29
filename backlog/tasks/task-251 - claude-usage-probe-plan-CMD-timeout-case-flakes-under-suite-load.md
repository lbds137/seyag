---
id: TASK-251
title: claude-usage probe "plan CMD timeout" case flakes under suite load
status: Done
assignee:
  - Seyag B
created_date: '2026-11-26T12:16:00Z'
updated_date: '2026-11-29T07:25:00Z'
labels:
  - tests
  - flaky
dependencies: []
priority: low
ordinal: 251000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Seen 2026-11-26 in the TASK-191 full gate (`bash tests/run-probes.sh -j 4`, machine under load from other sessions' gates): `FAIL: plan CMD timeout: rc=1 elapsed=7299ms`. The reserve command timed out (exit 124), so the week reserve fell back to 75, and `--ok` failed at week=85%. Run alone right after, `bash tests/claude-usage.probe.sh` exits 0. The case's timing budget does not survive -j 4 under load. Fix direction: make the case independent of wall-clock (a stub CMD that exits on a signal or sentinel, or a budget derived from a measured baseline), then re-run it under `-j 4` with load.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Fixed in the FASTER TESTS 7/N PR (branch worktree-agent-bft7). The plan CMD `sleep 30` case is now the single real-clock pin of the 5 s default, asserted as 4.5-20 s (lower bound proves the default; upper bound only rules out the 30 s sleep) under an outer `timeout 25`. The exact default is pinned load-free by a PATH `timeout` argv shim (`-k 1 5`). The other timeout cases use `CLAUDE_USAGE_CMD_TIMEOUT=1` with 3 s helpers, so their exit-124 note holds at any load.
<!-- SECTION:FINAL_SUMMARY:END -->
