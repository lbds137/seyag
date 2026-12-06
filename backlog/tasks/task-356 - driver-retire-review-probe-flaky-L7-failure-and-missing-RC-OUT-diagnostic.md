---
id: TASK-356
title: >-
  driver-retire-review probe: L7 (r13) flaky cloud failure with missing RC/OUT
  diagnostic
status: Done
assignee:
  - Seyag B
created_date: '2026-12-06T13:15:30Z'
updated_date: '2026-12-06T16:10:00Z'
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

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Root cause confirmed (2026-12-06): 5 transient cloud failures across 169 Ubuntu 24.04 (bash 5.2.21) runs (rel-0-3-272 r13, task-515-r10 case x, task-350 case g, rel263 case t3, bdoclint-r1 case j); task-515-r10 printed exact error '<dest> is not a readable git work tree' in do_trash()->check_tree(). Directly reproduced in local ubuntu:24.04 podman container (bash 5.2.21): 'mapfile -d "" -t __arr < <(...); wait $!' returned rc=255 at iter 1972 under 4-way load even though child exited 0. Replacing wait $! with an in-band NUL-delimited sentinel (\0<rc>\0) passed 40,000/40,000 calls (0 failures) in the same bash 5.2.21 container. Fix: eliminate all 4 'wait $!' sites in plugins/seyag/bin/driver-retire (lines 299, 367, 395, 414), add rc/OUT diagnostics to tests/driver-retire-review.probe.sh, add regression/invariant probes, and fold #507 carried lows.

Shipped in PR #607 (merged 597a0ee3, 16/16 CI + Anthropic Sonnet PASS + claude[bot] PASS, cloud suite b356r2-1661858f8d-20261206T155429Z 156/156 green). Eliminated all 4 wait-$! sites in plugins/seyag/bin/driver-retire via in-band NUL exit sentinels (nul_list / \0RC:%d\0), removed 2 pipefail+grep -q pipelines, added L7/sibling diagnostics + r13b/r13c/t505g/static probes, and folded #507 lows.
<!-- SECTION:NOTES:END -->
