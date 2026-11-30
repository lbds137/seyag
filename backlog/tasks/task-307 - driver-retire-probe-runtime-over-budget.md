---
id: TASK-307
title: >-
  driver-retire probe: wall time 52-140 s on a loaded box against a ~30 s goal
status: To Do
assignee: []
created_date: '2026-11-30T04:22:00Z'
labels:
  - tests
  - lane-b
dependencies: []
priority: low
ordinal: 307000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
tests/driver-retire.probe.sh (153 cases at #502) ran 52-140 s across the implementer's runs on a loaded Deck (its own summary line), and the suite runs it on every push. Measure first per the testing-discipline skill (time per case block, CPU vs wall), then cut: share fixture clones between case blocks via a snapshot copy, batch dry runs, drop sleeps. #502 review low 3 (`ls-files -o` without `--directory` expands a large untracked tree file by file) may also help and rides the same PR.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Before/after timings recorded in the PR body (same machine state noted)
- [ ] #2 The probe runs under ~30 s wall on an idle box with every case kept
<!-- AC:END -->
