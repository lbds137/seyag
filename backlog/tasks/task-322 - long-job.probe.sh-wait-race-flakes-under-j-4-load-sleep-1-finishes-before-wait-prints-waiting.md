---
id: TASK-322
title: >-
  long-job.probe.sh: wait race flakes under -j 4 load (sleep 1 finishes before
  wait prints waiting)
status: Done
assignee:
  - Seyag B
created_date: '2026-12-02T09:00:00Z'
updated_date: '2026-12-02T11:11:00Z'
labels:
  - tests
  - flaky
dependencies: []
priority: medium
ordinal: 322000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Observed 2026-12-02 during bash tests/run-probes.sh -j 4 (b85-probes): tests/long-job.probe.sh:499-501 failed with: FAIL wait race (rc 0: probe-248470-race: done, exit 0 ...). Under -j 4 load, sleep 1 exited before long-job wait printed 'waiting for ...'. Passed 116/116 immediately on standalone rerun. Fix shape (also carried from #486 low): widen sleep 1 to sleep 2 with --interval 4 (and check Case B --wait-mem 8 / lock-holder exec sleep cleanup from #486).
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #535 (d3e3c55): synchronized tests/long-job.probe.sh wait-race case via sentinel file + ps --ppid sleep child confirmation, added bg_pids/kill_bg cleanup to both exit traps, widened lock-holder poll to seq 100, and tightened Case B poll to seq 100 x 0.1 s (148/148 probes, 15/15 CI, claude[bot] + claude-sonnet-5-5-high PASS, 2/2 mutation-canary CAUGHT).
<!-- SECTION:FINAL_SUMMARY:END -->
