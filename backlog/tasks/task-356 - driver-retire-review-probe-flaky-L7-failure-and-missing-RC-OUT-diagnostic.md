---
id: TASK-356
title: >-
  driver-retire-review probe: L7 (r13) flaky cloud failure with missing RC/OUT
  diagnostic
status: To Do
assignee: []
created_date: '2026-12-06T13:15:30Z'
labels:
  - tests
  - bin
dependencies: []
priority: medium
ordinal: 356000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
During the `0.3.272` release cloud suite run (`rel-0-3-272-7ce4c6d284-20261206T124646Z` on `7ce4c6d284`), `tests/driver-retire-review.probe.sh` failed 1 of 35 cases (L7 / `r13`, lines 112-115) while passing 35/35 locally and 155/155 on the immediately following cloud run (`rel-0-3-272-r2-7ce4c6d284-20261206T125841Z`).

Observed failure output:
```
FAIL  state.list: data/| / data/
data/build/
data/build/important.db
```

Both `state.list` (`data/\0`) and `tar -tzf "$AR/state.tar.gz"` (`data/`, `data/build/`, `data/build/important.db` — zero duplicates) satisfied their assertions, meaning `yes_run "$id"` returned a non-zero `$RC` under parallel cloud load, and line 115's `bad` message omitted `$RC` and `$OUT`, hiding the actual cause of the refusal or failure.

Fix:
1. Include `rc=$RC` and `$OUT` in line 115's `bad` diagnostic (and check sibling `bad` lines in `tests/driver-retire-review.probe.sh` for the same omission).
2. Investigate why `yes_run "$id"` in case `r13` can exit non-zero under parallel probe load (for example, a transient `/proc` scan collision, timestamp/plan race, or `flock` contention) and make the case hermetic if a real race exists.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 `tests/driver-retire-review.probe.sh` L7 (`r13`) failure branch prints `$RC` and `$OUT` alongside `state.list` and `tar` output
- [ ] #2 Root cause of transient non-zero `yes_run` in `r13` under parallel load is diagnosed and fixed (or confirmed and hardened with a probe)
<!-- AC:END -->
