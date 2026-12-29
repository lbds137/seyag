---
id: TASK-604
title: an eval that exports GH_REPO leaves upstream-submission-guard judging the earlier value
status: Done
assignee: []
created_date: '2026-12-27T06:30:00Z'
updated_date: '2026-12-29T13:38:26Z'
labels:
  - hooks
dependencies: []
priority: medium
type: bug
ordinal: 604000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`export GH_REPO=<own>/x; eval 'export GH_REPO=<other>/x'; gh pr create --fill` exits 0, while bash targets `<other>/x` (observed against main's check module on 2026-12-27). The shared walk runs an `eval` body on a copy of the state, so the export never reaches the state the guard reads. `.`/`source` of a script that exports GH_REPO is likely the same (not run). Found while reverting the TASK-593 resolver, which had covered it from the guard side. Related: TASK-430 and TASK-530 (other writes the walk does not see).

Control rows, run by a second session against the installed 0.12.10 guard with `SYG_OWN_OWNERS=me-owner` (each followed by `gh pr create --fill`):
1. `export GH_REPO=other/x` exits 2 (right).
2. `export GH_REPO=me-owner/x` exits 0 (right).
3. `export GH_REPO=me-owner/x; eval 'export GH_REPO=other/x'` exits 0 (wrong, should be 2).

Rows 1 and 2 show the guard does read GH_REPO, so row 3 fails on the eval alone.

Fix direction: after `eval`, `source`, `.` or a same-text function call, the tracked GH_REPO/GH_HOST-style exports become unverifiable rather than keep their old value.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The eval, `.` and function-call forms exit 2, red-first rows in upstream-submission-guard.probe.sh, and any walk-consumer rows the change flips are updated in the same diff
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Implemented in `plugins/seyag/hooks/lib/shell_state.py`:
- Added `_VOIDING_NAMES` (`eval`, `source`, `.`), `_collect_functions`, `_void_tracked`, `_is_voiding_cmd`, `_loop_body_tokens`, and `_scan_env_writes` (with a 1-level inner scan of `wrapped_command_strings`).
- `walk()` now collects same-text functions (propagated via `_functions=` to recursive walks), voids tracked `state.vars` and present `TRACKED_ENV` entries in `state.env` (to `"$"`) after `eval`, `source`, `.`, same-text function calls (including `builtin`/`command` and variable-spelled invocations), or unresolvable command words when `TRACKED_ENV` is set, and returns `[w], [w.copy()]` so both `&&` and `||` paths retain the voided state.
- In `_run_pipeline` single-stage wrapper walks, `TRACKED_ENV` keys newly exported inside a same-shell `eval`/`source`/`.` inner walk propagate back as `"$"`.
- At `while`/`until`/`for`/`select` loop entry, loop bodies are scanned for voiding commands, dynamic command words, and `TRACKED_ENV` exports/unsets and voided up front.
- Folded carried lows: `#1013 (r2-2)` (`_disable_vars` docstring note), `#1013 (r2-3)` (`upstream-submission-guard.probe.sh` alias-export rows), and `#996` (here-string comment fix in `upstream-submission-guard.probe.sh`).

Verification:
- Red-first: `tests/shell-state.probe.sh` failed 7/7 new `t604` assertions pre-fix; direct `upstream-submission-guard.py` repro returned `rc=0` on all 6 `TASK-604` shapes pre-fix.
- Post-fix: `tests/shell-state.probe.sh` passed all cases; direct `upstream-submission-guard.py` check passed 27/27 shapes; walk-consumer probes (`live-checkout-guard`, `force-push-guard`, `discard-guard`, `push-tree-guard`, `worktree-branch-guard`, `local-suite-guard`, `backlog-priority-guard`, `pr-body-ref-gate`, `pr-parity-gate`, `tests/event-bundle.probe.sh`) all passed with exit 0; `bash -n`, `shellcheck -S warning`, `homes-check`, and `tests/store-lint.sh` all passed.
- Local run of `plugins/seyag/hooks/upstream-submission-guard.probe.sh` is verified in the cloud suite (local invocation blocked by a driver command guard).
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Voided tracked `state.vars` and `TRACKED_ENV` exports (`GH_REPO`, `GIT_DIR`, `GIT_WORK_TREE`) in `shell_state.walk` after `eval`, `source`/`.`, same-text function calls, indirect/dynamic command words, inner same-shell `TRACKED_ENV` exports, and loop bodies containing them, so `upstream-submission-guard` and sibling consumers never trust a stale pre-call export value. Added probe coverage in `tests/shell-state.probe.sh` and `plugins/seyag/hooks/upstream-submission-guard.probe.sh` and folded `#1013 (r2-2)`, `#1013 (r2-3)` (upstream-submission half), and `#996`.
<!-- SECTION:FINAL_SUMMARY:END -->
