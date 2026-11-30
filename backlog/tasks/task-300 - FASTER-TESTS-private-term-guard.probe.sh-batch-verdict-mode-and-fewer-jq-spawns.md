---
id: TASK-300
title: >-
  FASTER TESTS: private-term-guard.probe.sh batch-verdict mode and fewer jq
  spawns
status: To Do
assignee: []
created_date: '2026-11-30T02:06:00Z'
labels:
  - tests
  - faster-tests
  - lane-a
dependencies: []
priority: low
ordinal: 300000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Follow-up to #500 (9/N). After #500 the probe still spawns 277 python3 and 1112 jq per run (local profiling, 11-29). Estimates, not measured: python startup ~20 s CPU of ~50 s; 3 jq per hook call. Options: a batch mode that scores many fixture commands in one python process; one jq per call instead of 3. Measure first per seyag:testing-discipline.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Before/after CPU and spawn counts recorded in the PR
- [ ] #2 Replay blocked set unchanged (paired base vs branch)
<!-- AC:END -->
