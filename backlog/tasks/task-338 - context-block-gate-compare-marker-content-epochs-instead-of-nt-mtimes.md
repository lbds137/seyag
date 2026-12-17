---
id: TASK-338
title: 'context-block-gate: compare marker content epochs instead of -nt mtimes'
status: To Do
assignee: []
created_date: '2026-12-03T15:51:00Z'
updated_date: '2026-12-17T20:08:00Z'
labels: []
dependencies: []
priority: low
ordinal: 338000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The gate's armed/cleared decision (context-block-gate.sh:113) compares marker mtimes with bash -nt. Two rapid writes can land identical mtime stamps (one kernel tick), and an equal stamp reads as not-newer — the probe now stamps its markers out-of-band to stay deterministic (hpc1 tree, 2026-12-03), but the production ordering stays mtime-dependent: a handoff write landing in the same kernel tick as the armed marker would re-block once. Theoretical in production (arm happens one tool-call before the handoff write, seconds apart in practice), but the ordering semantics stay implicit and fs-dependent.

The markers already carry second-resolution epochs in their content (arm() writes "999999 <epoch>"; clear_and_allow writes "<epoch>"): compare those instead of mtimes and the ordering becomes explicit, immune to tick ties and filesystem timestamp behavior. Scope: read the epochs with a fail-open fallback, one probe row per tie shape, retire the out-of-band stamping if the row can express the tie directly.

Found while diagnosing the 2026-12-03 hpc1 cloud red (context-block-gate case 9, run hpc1-0bff1b65fe-20261203T153212Z: 150/151).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L156.1 context-block-gate: Fold the same-second-compaction release fix into TASK-338's epoch comparison. [hooks/context-block-gate.sh:262 still compares "$DONE" -nt "$ARMED" mtimes]
<!-- SECTION:NOTES:END -->
