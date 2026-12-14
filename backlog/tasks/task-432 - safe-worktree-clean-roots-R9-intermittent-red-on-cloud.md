---
id: TASK-432
title: 'safe-worktree-clean-roots: R9 went red once on a cloud run, cause unknown'
status: To Do
assignee: []
created_date: '2026-12-14T07:03:00Z'
labels:
  - probes
  - flaky
  - safe-worktree-clean
priority: medium
type: bug
ordinal: 432000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A cloud gate run of PR #740's tree (`r740`, 169/170) went red on `tests/safe-worktree-clean-roots.probe.sh` R9:

- `FAIL: R9 unsafe entry '<tmp>/r9' allowed stray under --all (verdict=HOLD:detached-outside)`
- `FAIL: R9 failed (rc9a=0)`

The same tree passed R9 on the next cloud run (`r740b`) and 3 of 3 times locally. The probe never calls the guard that PR #740 changed. Neither TASK-287 nor TASK-419 (the open safe-worktree-clean tasks) covers this. The cause is unknown. Candidates: an ordering or timing dependency in how `--all` lists the strays, or state on the cloud VM that leaks between rows. The run's full `suite.out` is on that run's cloud-test results branch.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Cause found and recorded: either a reproduction (for example a loop run of the probe on the cloud VM) or a code-read mechanism that the R9 output confirms
- [ ] #2 Fixed so that R9 passes in a repeated run, or ruled out with the evidence recorded here
<!-- AC:END -->
