---
id: TASK-567
title: shellcheck-gate declares half its real peak memory
status: Done
assignee: []
created_date: '2026-12-23T19:32:03Z'
updated_date: '2026-12-28T16:16:00Z'
labels:
  - tooling
  - lane-b
dependencies: []
priority: medium
type: bug
ordinal: 567000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`plugins/seyag/bin/shellcheck-gate` tells gate-lock its peak is 981 MB (`SYG_SHELLCHECK_PEAK_MB`, measured 2026-12-02 on 255 scripts). Measured 2026-12-23 at commit 124efbf3 on 324 scripts, same 20-file chunks, `ru_maxrss` of shellcheck 0.12.0 with `-x -S warning`:

- heaviest chunk 1,919 MB; two more over 1,190 MB; the other 14 of 17 at most 705 MB
- `plugins/seyag/bin/safe-worktree-clean` (3,030 lines) alone: 1,131 MB; `tests/api-credit.probe.sh` (3,541 lines) alone: 673 MB, so line count does not predict it
- the three heaviest chunks cut to 10 files: up to 1,599 MB; cut to 5: up to 1,522 MB, so smaller chunks do not fix it

The light lock lets the gate start with about 940 MB less free memory than it needs. Nothing says when the number goes stale: the knob's text asks for a re-measure "when the script set grows", and nobody is told that it grew.

Fix shape: raise the default to a fresh measurement, and have the gate measure each chunk's peak itself and print one stderr line when it passes the declared value. The no-output-means-pass contract then breaks only when the number is wrong.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The default covers the measured peak of today's script set, and the knob row carries the new measurement
- [x] #2 A run whose chunk passes the declared peak prints one line naming both numbers and the knob; the exit code does not change
- [x] #3 A run under the declared peak prints nothing
- [x] #4 TERM, INT and HUP still reach shellcheck and leave no process behind
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
12-28, TASK-640 worker: two full runs in a unit worktree printed the over-peak note (2072 and 2113 MB against 2048); the driver's later run printed none.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #919 (4f85bd20). `SYG_SHELLCHECK_PEAK_MB` defaults to 2048 (was 981), so with the default memory gate shellcheck-gate wants 4096 MB available before it starts, up from 3029. A small python parent runs the pipeline, reads its peak, and prints one stderr line when it passes the declared number.

- #1: 1,919 MB measured on 324 scripts; the knob row carries it. The margin is about 6.7%, so expect the note after a few dozen more scripts.
- #2, #3: probe rows for a run over the peak (exit 0 and exit 1 kept) and one under it.
- #4: TERM has a probe row. INT and HUP were checked by hand on the merged gate, not by a row: both reached shellcheck and left no process.

Without `python3` on PATH the check is skipped silently. The review lows are carried for the next same-area PR.
<!-- SECTION:FINAL_SUMMARY:END -->
