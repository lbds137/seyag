---
id: TASK-308
title: >-
  One /proc cwd scan for safe-worktree-clean and driver-retire (driver-retire
  copies proc_scan's cwd mode)
status: To Do
assignee: []
created_date: '2026-11-30T04:22:00Z'
updated_date: '2026-12-17T20:08:00Z'
labels:
  - bin
  - lane-b
dependencies: []
priority: low
ordinal: 308000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
driver-retire's proc_cwds (#502) embeds a copy of safe-worktree-clean's proc_scan cwd mode (the python /proc walk that excludes its own pid and descendants). Two copies drift: driver-retire's now ends with an end-of-scan marker and refuses on a non-zero exit, which safe-worktree-clean's copy does not. Move the scan into one shared helper (e.g. a hooks/lib or bin/lib python module both call), keep both callers' refusal semantics, and give the shared helper the fail-closed end marker.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 One implementation of the cwd scan; both tools call it
- [ ] #2 Both probes still pass; a scan that exits 0 without its end marker refuses in both
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L233.2 driver-retire probe: Fold the two #704 probe lows (r9d refused-helper form, stubbed-python3 feeds-backlog comment) into TASK-308's probe updates. [tests/driver-retire-review.probe.sh:96-98 r9d asserts its message directly rather than via the refused helper r9e uses, and the stubbed-python3 comment note is absent per entry]
<!-- SECTION:NOTES:END -->
