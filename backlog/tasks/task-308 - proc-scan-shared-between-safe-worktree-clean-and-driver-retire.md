---
id: TASK-308
title: >-
  One /proc cwd scan for safe-worktree-clean and driver-retire (driver-retire
  copies proc_scan's cwd mode)
status: To Do
assignee: []
created_date: '2026-11-30T04:22:00Z'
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
