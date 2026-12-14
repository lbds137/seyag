---
id: TASK-432
title: 'safe-worktree-clean-roots: R9 went red once on a cloud run, cause unknown'
status: Done
assignee: []
created_date: '2026-12-14T07:03:00Z'
updated_date: '2026-12-14T08:05:00Z'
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
- [x] #1 Cause found and recorded: either a reproduction (for example a loop run of the probe on the cloud VM) or a code-read mechanism that the R9 output confirms
- [x] #2 Fixed so that R9 passes in a repeated run, or ruled out with the evidence recorded here
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Fixed in PR #745 (merge commit `a88bb6fe`, head `90153092`, `claude[bot]` PASS).

- **Root cause:** On cloud run `r740` (Ubuntu 24.04.5 LTS, `bash 5.2.21(1)-release`), `phase_r9` captured `$j_e_all` once and printed `verdict=HOLD:detached-outside` with zero stderr, proving `$j_e_all` was valid JSON with `stray` held as `detached-outside` (which unconditionally emits `"approvable": false` in `plugins/seyag/bin/safe-worktree-clean`). Thus `_swc_load_json "$j_e_all"` failed silently on one call while succeeding on the next for the same immutable JSON string. `tests/safe-worktree-clean-fixture.sh` (`_swc_load_json`) used `exec {fd}< <(jq ...); jq_pid=$!; ...; exec {fd}<&-; wait "$jq_pid" || return 1` — bash 5.2's racy `wait`-on-process-substitution return under parallel load (the same mechanism fixed in `plugins/seyag/bin/driver-retire`, `597a0ee3` / `TASK-356`, and the last remaining process-substitution `wait $!` site in the repo).
- **Fix:** Replaced process-substitution fd + `wait "$jq_pid"` in `_swc_load_json` with `mapfile -d ''` and an in-band `\001rc=%d\0` sentinel, switched R9's loop and `MIXED` check to parent-shell `_swc_verdict_into` + `_swc_approvable_into`, added `phase_r11` (and folded all five `#721` review lows across `tests/safe-worktree-clean-{fixture.sh,roots.probe.sh,keep.probe.sh}`).
- **Verification:** `tests/safe-worktree-clean-roots.probe.sh` 5/5 PASS in a repeated local run; `probe-red-check --both --expect "R11 failed"` base RED / here PASS; 3/3 `mutation-canary` CAUGHT; all 5 sibling probes PASS; full cloud suite `b432-90153092b0-20261214T074710Z` green (`170/170`, `rc=0`, tree `0c0d95c92a`).
<!-- SECTION:FINAL_SUMMARY:END -->
