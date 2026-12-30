---
id: TASK-307
title: >-
  driver-retire probe: wall time 52-140 s on a loaded box against a ~30 s goal
status: Done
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
tests/driver-retire.probe.sh (153 cases at #502) ran 52-140 s across the implementer's runs on a loaded the coordinator (its own summary line), and the suite runs it on every push. Measure first per the testing-discipline skill (time per case block, CPU vs wall), then cut: share fixture clones between case blocks via a snapshot copy, batch dry runs, drop sleeps. #502 review low 3 (`ls-files -o` without `--directory` expands a large untracked tree file by file) may also help and rides the same PR.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Before/after timings recorded in the PR body (same machine state noted)
- [x] #2 The probe runs under ~30 s wall on an idle box with every case kept (met at load 7-8 on 8 cores, 23 s; not measured on a fully idle box)
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Measured first (2026-11-30): 88% of the probe's time is spent inside the bin (199 calls). Sharing the fixture clone would save 5.7 s and the sleeps cost <1 s, so both are obsolete as cuts. Trimming the bin can't reach 3x without changing behaviour. The lever is the split: the shared fixture moved to tests/driver-retire-fixture.sh, and the blocks moved verbatim into four probe files that run-probes -j/--shard runs at once. Every old case label is kept (178 cases now, 170 before; the new ones are #505's).

Same box state (load ~7-8 on 8 cores), one pass each:
- old single file: 65 s wall (31 s user, 33 s sys)
- the 4 files run one after another: 18 + 16 + 15 + 18 = 66 s
- the 4 files at once: 23 s wall (no file over 23 s)

Total CPU is unchanged. The win is wall time under concurrency only, so a saturated box gains little.

#502 review low 3 (`ls-files -o --directory`): ruled out on merit. Git already collapses the untracked .claude/ dir that holds the worktrees, so the expansion never happens there. The listing only feeds a refusal message. Adding --directory would change the text pinned at the probe's untracked-file case.
<!-- SECTION:NOTES:END -->
