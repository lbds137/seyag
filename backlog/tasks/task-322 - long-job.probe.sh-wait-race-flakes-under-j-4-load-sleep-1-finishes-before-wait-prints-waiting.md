---
id: TASK-322
title: >-
  long-job.probe.sh: wait race flakes under -j 4 load (sleep 1 finishes before
  wait prints waiting)
status: In Progress
assignee:
  - Seyag B
created_date: '2026-12-02T09:00:00Z'
updated_date: '2026-12-02T09:56:00Z'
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
