---
id: TASK-652
title: >-
  lossy-pipe-guard: a long-job runner piped to a filter inside a for-loop body
  passes, and so does a loop piped to a filter
status: To Do
assignee: []
created_date: '2026-12-29T23:05:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 652000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found while closing TASK-188 (2026-12-29, confirmed by the cloud run of that PR's probe): `for c in a b; do long-job run x -- $c | tail -1; done` and `for c in a b; do long-job run x -- $c; done | tail -1` both exit 0 from lossy-pipe-guard, while `long-job run x -- a | tail -1` blocks. A real runner whose output is cut by a filter is the case the job rule exists for, so these are missed blocks. Fix direction: judge the runner inside loop bodies and for a loop-level pipe. Failing probe rows first; keep the quoted-data non-blocks added under TASK-188 and every existing real-block row red without the change; replay with `tests/replay-hook.sh lossy-pipe-guard --since 7` and sample the new blocks before landing.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A runner piped to a filter inside a loop body blocks
- [ ] #2 A loop whose output is piped to a filter, with a runner in its body, blocks
- [ ] #3 The quoted-data non-block rows and every existing real-block row stay as they are
<!-- AC:END -->
