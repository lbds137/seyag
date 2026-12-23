---
id: TASK-567
title: 'shellcheck-gate declares half its real peak memory'
status: To Do
assignee: []
created_date: '2026-12-23T19:32:03Z'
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
- [ ] #1 The default covers the measured peak of today's script set, and the knob row carries the new measurement
- [ ] #2 A run whose chunk passes the declared peak prints one line naming both numbers and the knob; the exit code does not change
- [ ] #3 A run under the declared peak prints nothing
- [ ] #4 TERM, INT and HUP still reach shellcheck and leave no process behind
<!-- AC:END -->
