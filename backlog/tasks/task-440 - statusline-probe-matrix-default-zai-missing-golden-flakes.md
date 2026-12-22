---
id: TASK-440
title: 'statusline probe: matrix-default "golden zai-missing" flakes (rendered the fresh segment)'
status: Done
assignee: []
created_date: '2026-12-14T19:05:00Z'
labels:
  - tests
  - flaky-probe
  - statusline
dependencies: []
priority: medium
type: bug
ordinal: 440000
---

## Description

Seen once on the cloud suite, 2026-12-14, run `t439r2-5cfedb7a6e` (tree 5cfedb7a, PR #764). That diff touches only `lossy-pipe-guard`. On the round-1 tree, the `statusline` probe passed. It failed here with 171 of 172 probes passing:

```
FAIL: golden zai-missing differs: z.ai 5h: 20% (→15:13) wk: 40% (→Sat 05:20) · session $0.00 · /tmp/ · ▲0/▼0 · SYG: 0.3.19⬆
```

The full output is on branch `cloud-test/t439r2-5cfedb7a6e-20261214T185541Z`, in `cloud-results/.../suite.out` at :339. The miss is the second `gcheck zai-missing`, in the matrix-default block of `tests/statusline.probe.sh` (~:1511). That block runs `rm -f "$gcache/zai-usage.json"`, then `drender`, then `gcheck zai-missing`. The render showed a populated z.ai segment, as if the cache was present again.

Seen again on 2026-12-22 with the same row and the same rendered bytes: run `t491-5e57ca82e9-20261222T084154Z` (PR #840, no statusline change), 183 of 184 probes passing, output in that branch's `suite.out` at :396. The same tree passed the probe once locally.

Hypothesis (not verified): a detached `--json --bg` refresh from the earlier stale render in the same block rewrote `zai-usage.json` after the `rm`. The wait loop above it polls only the cache mtime (`-lt 60`), not the exit of the refresh process, so a second write, or a slow first one, can land after the `rm`. Candidates to narrow it down:
- (a) wait on the refresh's own completion marker or PID before the `rm`;
- (b) repeat the block N times under load on the cloud VM;
- (c) log the cache mtime and `py.log` at the failure.

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Root cause established from runtime evidence (log or repro), not only from reading the code.
- [x] #2 The probe waits on the cause directly (no added sleep), and the matrix-default zai-missing check passes 20 of 20 repeated runs on the cloud VM.
<!-- AC:END -->

## Final Summary

Root cause, from a repro: the render started the detached refresh first and read the cache second, so a render that stalled between the two showed the refreshed data. A forced 1 s stall there failed this one row with the exact bytes of both cloud failures. A slow refresh alone (the hypothesis above) failed nothing. The render now reads the cache first, and `zai-usage --line` and `--json --bg` print before they refresh. The probe waits for the refresh processes themselves through a lock they inherit. The 20 repeat runs on the cloud VM are cited in the PR.
