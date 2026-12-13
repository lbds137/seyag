---
id: TASK-405
title: >-
  suite flakes under parallel load: claude-usage minute-boundary renders,
  pr-ci-wait warn-once polls
status: Done
assignee:
  - Seyag B
created_date: '2026-12-11T18:49:00Z'
updated_date: '2026-12-13T03:21:09Z'
labels:
  - probes
dependencies: []
priority: low
ordinal: 405000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Two timing flakes seen in one local full-suite run (task394 worktree, 2026-12-11, tests/run-probes.sh -j 0, 162/164), both green standalone immediately after and both outside that run's diff area (byte-identical bins+probes to the base commit):

1. tests/claude-usage.probe.sh S3/S4 --session-start rows compare a bare render and a got render taken at slightly different times; the volatile 'in Xh Ym' span ticked 26m -> 25m across a minute boundary mid-test (4 rows red: '--session-start vs bare (S3, ...)' x3, 'bare mode ignores the switch (S4)'). Fix sketch: normalize the volatile span before compare, or pin one render time for both outputs.

2. tests/pr-ci-wait.probe.sh row 'stuck queued: warned exactly once across several polls' degraded to warnings=1 polls=1 under -j 0 load — one poll cannot prove warn-once; the row needs the fake GH to force >=2 poll cycles regardless of host load.

Repro: local -j 0 full suite (parallel load); both rows pass in isolation.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped and merged in PR #691 (`a78965c8`, automerged 2026-12-12).
<!-- SECTION:FINAL_SUMMARY:END -->
