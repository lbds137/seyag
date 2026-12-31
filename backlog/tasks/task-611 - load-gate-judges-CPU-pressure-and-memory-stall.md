---
id: TASK-611
title: load-gate judges CPU pressure and memory stall
status: Done
assignee: []
created_date: '2026-12-27T14:02:00Z'
updated_date: '2026-12-31T16:20:10Z'
labels:
  - bin
dependencies: []
priority: medium
ordinal: 611000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
load-gate judges 1m and 5m load; it reads /proc/pressure/cpu only to print it and reads no memory stall. Gate on CPU pressure and on /proc/pressure/memory, each with a limit setting and an off switch. long-job already waits for load-gate before starting a job (a test seam empties it); give users an off switch for that wait if none exists.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 load-gate stops on CPU pressure over its ceiling with the load under its limits
- [x] #2 load-gate stops on a memory stall over its ceiling
- [x] #3 Each ceiling is settable and can be switched off; unreadable pressure passes
- [x] #4 long-job run --heavy forwards the ceilings and has an off switch for its load wait
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-31. Before: a fixture with CPU pressure at 99 and load 1 exited 0. The premise about long-job is narrower than written: only `run --heavy` waits on load-gate, and it had no user off switch.

The CPU figure moved from `some avg300` (printed only) to `some avg60` (gated); no earlier decision for avg300 was found beyond the commit that added load-gate. Defaults: CPU 50, memory `full` 5. Only the plain memory ceiling is here: no lower tier when swap is full and no CPU-quota handling. **Behaviour change for the release notes:** load-gate can now stop on pressure with the load under its limits.

Review on #1040: the CPU ceiling is a setting of its own because `SYG_RESOURCE_CPU_PSI_MAX` caps test parallelism, while this one holds a launch and needs `off`. Unset, it follows that setting, and both stop at or above it. Both read pressure through `plugins/seyag/lib/psi.sh`.
<!-- SECTION:NOTES:END -->
