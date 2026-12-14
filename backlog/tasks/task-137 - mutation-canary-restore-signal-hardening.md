---
id: TASK-137
title: 'mutation-canary: restore hardening against terminal signals (TASK-110 review lows)'
status: Done
assignee: []
created_date: '2026-11-24T04:46:00Z'
updated_date: '2026-12-14T07:08:00Z'
labels:
  - mutation-canary
  - tests
dependencies: []
priority: low
ordinal: 137000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Two items left open when TASK-110 shipped in 0.3.220. Both fail safe: the restore reports exit 3 and keeps the journal, and `mutation-canary --restore` recovers it.

1. A terminal Ctrl-C during the restore reaches the tool's own child processes (`cp`, `mv`, `cmp`, `stat`), because they share the terminal's foreground process group. The bash-level signal deferral in `restore_targets` and `cleanup` protects only bash itself. A killed `cp` or `mv` makes that file's restore fail, which gives exit 3 with the journal kept. This was found by reading the code; it was not reproduced. Candidate fixes: run the restore commands under `setsid`, or retry a failed restore once before reporting exit 3.
2. No test covers a signal that lands mid-restore. There is no deterministic seam to stop the tool between journal steps. Candidate fix: a test-only env hook that pauses inside `restore_targets`, if it can be added without shipping a knob that users could trip over.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Item 1 is fixed with a probe case that sends INT to the tool's process group during the restore, or ruled out with the reason recorded here
- [x] #2 Item 2 gets a seam and a case, or is ruled out with the reason recorded here
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in PR #744 (merged `47f6913d`, `claude[bot]` PASS `508c3686`, cloud suite `b137-508c3686f3-20261214T065447Z` 170/170 green):

- Added `restore_run()` (`( trap '' INT TERM HUP; exec "$@" )`) wrapping all restore-path child commands (`stat`, `cmp`, `cp`, `mv`, `touch`, `dirname`, `basename`, `rm`, `rmdir`) and apply-window commands under `defer_signal_traps`, pinned by `tests/mutation-canary.probe.sh` case 52 (process-group `SIGINT` during restore `cp -p` completes restore and exits `130`).
- Added internal test-only seam `SYG_MUTATION_CANARY_RESTORE_SEAM_CMD` (registered in `plugins/seyag/config/knobs.tsv` with `scope=internal` and `docs/config.md`) pausing at each `restore_targets` entry under `restore_run`, pinned by case 53 (deterministic mid-restore pause between 2-file patch entries + process-group `SIGINT` exits `130` with both targets restored).
- Also folded PR #684 carried lows 1–6 (cases 54–57, pre-`mv` `0.mutant` write, `RESTORE_RC=3` with `KEEP_ON_EXIT=1`, `refuse_changed()`/`refuse_no_mutant()`, usage line 23) and PR #741 low 1 (`mutation-canary:626` comment).
<!-- SECTION:NOTES:END -->
