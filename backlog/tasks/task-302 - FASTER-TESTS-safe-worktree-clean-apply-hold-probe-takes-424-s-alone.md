---
id: TASK-302
title: 'FASTER TESTS: safe-worktree-clean-apply-hold probe takes 424 s alone'
status: Done
assignee:
  - Seyag B
created_date: '2026-11-30T02:06:00Z'
updated_date: '2026-11-30T11:38:00Z'
labels:
  - tests
  - faster-tests
  - lane-b
dependencies: []
priority: low
ordinal: 302000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Measured 2026-11-29 during the #500 gate: safe-worktree-clean-apply-hold.probe.sh took 424 s alone (near the 600 s per-probe cap); safe-worktree-clean.probe 297 s. Under -j 4 at high load both timed out. bin probe, lane B.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Profile recorded (wall vs CPU, spawn counts) before any change
- [x] #2 Probe well under the cap on a loaded machine
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Profile 2026-11-30 at base 7053149 (Seyag B), serial, load ~7: 113 s wall, 45 s user + 54 s sys (CPU-bound, no waiting). 157 ok rows. ~20,000 execve: git 9,304, realpath 3,668 (2,753 `-m`), readlink 686, python3 491, sha256sum 490. Git by subcommand: rev-parse 1,395, diff 1,235, for-each-ref 1,114, ls-files 969, status 841, worktree 467, maintenance (auto) 290. The probe runs the tool 152 times; one representative tool run (3 trees) = 121 spawns (61 git, 32 realpath) in 0.69 s, so the tool's own per-tree spawns are ~18k of the 20k: the fixture is not the cost. Per-phase times are flat (phase_pm 17 s of 93 s timed; the rest 1-5 s each).
Under 4 CPU burners (load 7.9): 108 s, so CPU contention does not reproduce the 424 s; that run's cause stays unknown (not measured; memory pressure or a -j suite are untested candidates).
Ruled out on merit: caching realpath in the tool (realpath is cheap, estimated ~5% of wall, not worth editing a safety tool for); disabling auto-maintenance in the fixture (290 short spawns, and the injected config would reach the tool under test).
Fix: split by phase into four files over the shared fixture, groups closed under cross-phase globals and balanced on measured phase times.
Result: apply-hold (P1-P20 minus P11), hold-refs (P11, P21-P34), blast-radius (P35-P47b), eligible (PM1-PM10, L7, P48). Under the same 4 burners (load 6.8): 27.4 / 20.9 / 35.1 / 23.0 s, so the longest file is 35 s against 108 s before (cap 600). Same 157 ok rows (sorted labels equal after normalizing plan ids and tmp paths), every phase block byte-identical; a hold() no-op mutation turns all four files red (39-52 FAIL each). Suite at -j 4: 144/144. The single-repo safe-worktree-clean.probe (63.8 s serial) is unchanged and out of scope.
<!-- SECTION:NOTES:END -->
