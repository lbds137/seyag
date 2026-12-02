---
id: TASK-30
title: 'shellcheck: chunk the file list and serialize with the gate slot'
status: In Progress
assignee:
  - Seyag B
created_date: '2026-11-19T14:24:00Z'
updated_date: '2026-12-02T06:08:00Z'
labels:
  - probes
  - perf
dependencies: []
priority: medium
ordinal: 30000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
One shellcheck invocation over the repo's ~190 shell files grows memory with the file count. ORIGINAL FIX (shipped #347, 0013207): bin/shellcheck-gate chunks the list (-n 20 -P 1) under the gate lock. The gate lock matters because the pre-#347 documented recipe ran shellcheck OUTSIDE it, so a gate run could overlap a probe suite run on this 14 GB machine (the 11-19 sighting). REOPENED by a machine-management re-measure 11-19 (396d1fb): one 20-file chunk still peaked 3,177 MB — chunking fixed overlap only.

PROFILED (b-t30-profile, 11-19, per-file VmHWM under the machine's long-job runner + gate lock, real binary 0.11.0, 194 files, table at .claude/dispatch/b-t30-profile.tsv in the main checkout, local-only): tests/safe-worktree-clean.probe.sh alone peaks 3,734,948 KB (~3.7 GB) / 17.4 s — 3.4x the runner-up (tests/api-credit.probe.sh 1.08 GB), median file 90 MB; 13 files over 200 MB sum ~9.4 GB. THE SPIKE IS ONE FILE. (That re-measure's 3,177 MB chunk = whichever chunk contained this probe.)

NEXT (bisect the cliff, then fix the construct — do not gate-dodge):
1. Binary-search the line count: shellcheck on head -n K of the probe (via stdin, -s bash) for K at powers of two, find where RSS cliffs; then narrow to the construct.
2. Expected shape (hypothesis, verify): a giant runtime fixture literal living IN the linted probe — structural fix is moving big literals out of linted files into data files the probe reads (runtime-equivalent, shellcheck never parses them). Splitting the probe file works too but is bigger surgery; decide by what the bisect shows.
3. PREMISE SWEEP (same unit): knobs.tsv SYG_SHELLCHECK_CHUNK description ('bounds one invocation's memory') over-claims — chunking bounds overlap/serialization, not per-invocation footprint; correct durable prose (knobs row + README row phrasing + any spike-fix claim).
4. Re-gate, push as follow-up PR, then the machine-management session re-measures; WATCH closes only on a flattened spike (target: no process over ~1 GB during the documented recipe run; state the target measured, not promised).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Released 2026-11-20 local time (the claimant session was retired; no branch carries the work). Prior work, gitignored in the main checkout: the retired claimant's archive folder under .claude/dispatch/, files b-t30sc-* (spec, apply/blocks/namecheck/verify scripts, blocks.tsv/txt, 11-19) and the profile table .claude/dispatch/b-t30-profile.tsv. The 3.7 GB outlier, tests/safe-worktree-clean.probe.sh, is the probe TASK-49 saw time out under suite load.
<!-- SECTION:NOTES:END -->
