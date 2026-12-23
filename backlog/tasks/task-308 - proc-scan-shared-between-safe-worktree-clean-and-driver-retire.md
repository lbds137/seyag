---
id: TASK-308
title: >-
  One /proc cwd scan for safe-worktree-clean and driver-retire (driver-retire
  copies proc_scan's cwd mode)
status: Done
assignee: []
created_date: '2026-11-30T04:22:00Z'
updated_date: '2026-12-23T17:19:01Z'
labels:
  - bin
  - lane-b
dependencies: []
priority: medium
ordinal: 308000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
driver-retire's proc_cwds (#502) embeds a copy of safe-worktree-clean's proc_scan cwd mode (the python /proc walk that excludes its own pid and descendants). Two copies drift: driver-retire's now ends with an end-of-scan marker and refuses on a non-zero exit, which safe-worktree-clean's copy does not. Move the scan into one shared helper (e.g. a hooks/lib or bin/lib python module both call), keep both callers' refusal semantics, and give the shared helper the fail-closed end marker.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 One implementation of the cwd scan; both tools call it
- [x] #2 Both probes still pass; a scan that exits 0 without its end marker refuses in both
- [x] #3 driver-retire refuses while a process started from another folder runs a program, or names a path, inside the clone; pinned by a row that is red before the change
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L233.2 driver-retire probe: Fold the two #704 probe lows (r9d refused-helper form, stubbed-python3 feeds-backlog comment) into TASK-308's probe updates. [tests/driver-retire-review.probe.sh:96-98 r9d asserts its message directly rather than via the refused helper r9e uses, and the stubbed-python3 comment note is absent per entry]
- Since #903, proc_scan also counts a process executable and its path arguments. driver-retire still reads only the cwd, so it can move a clone away under a running program that was started from another folder. The shared helper should give it the same rule. Raised from low to medium for that reason.
- #903 review lows for the same helper: compute normpath and realpath once per argument instead of once per tree; realpath on an argument under a hung mount can block the scan; say in the README that a script inside a tree that runs the cleaner itself does not hold that tree; replace the fixed 0.3 s sleep in the probe with a readiness wait. safe-worktree-clean is at 3098 of its 3100 lines, so moving the scan out also makes room.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #911 (ac7e4c7c). Both tools call `lib/proc_scan.sh`, which runs the one walk in `lib/proc_scan.py`; a homes row fails a second `/proc` listing. driver-retire now also refuses for a program run from, or a path named, inside the clone, and still leaves out itself and its children.

A scan without its end marker, with a non-zero exit, past 30 seconds, or with no helper file is "unknown": the cleaner holds the tree or lock, driver-retire refuses. The cleaner used to accept an empty scan with exit 0 in all three places it scans.

Twenty mutations were caught in the cloud. A 21st (driver-retire scanning in the cleaner's mode, so counting itself) survived until case b2 in `tests/driver-retire.probe.sh` gained a row. The hung-mount deadline is tested with a sleeping stand-in, not a real mount. The review lows are carried for the next change to these files.
<!-- SECTION:FINAL_SUMMARY:END -->
