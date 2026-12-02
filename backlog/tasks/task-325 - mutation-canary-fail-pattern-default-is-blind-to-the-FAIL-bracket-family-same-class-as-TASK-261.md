---
id: TASK-325
title: 'mutation-canary --fail-pattern default is blind to the `FAIL [` bracket family (same class as TASK-261)'
status: To Do
assignee:
  - Seyag B
created_date: '2026-12-02T20:11:00Z'
labels:
  - bin
  - lane-b
dependencies: []
priority: low
ordinal: 325000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found 2026-12-02 (Seyag B, during the TASK-260/261 diff read): `mutation-canary`'s default `--fail-pattern` is `^FAIL(:|  )` (its README row documents it as "a `FAIL:` or `FAIL  ` line at column 0") — the same blind regex TASK-261 just fixed in probe-red-check. CAUGHT requires "at least one new failing label vs the baseline", and a failing label is a line matching the pattern: a mutated probe whose assertion failures use the `FAIL [exit=... want=...]: label` bracket family (35 probe files, see TASK-261's inventory) shows no recognizable labels on either run, so the canary reports SURVIVED (vacuous canary) instead of CAUGHT. Not silent — SURVIVED exit 1 reads as a definite failure and the driver investigates — but the canary cannot prove its catch for a third of the probe files. Fix shape: mirror the TASK-261 carve deliberately — widen the default to `^FAIL(:|  | \[)` (column 0, one space + square bracket), update the README row's pattern quote, the header usage text, and the probe pins that assert the default's classification (TASK-155's negatives — indented, `FAILED`, bare one-space `FAIL label` — stay unrecognized); red-check the probe change against origin/main and mutation-canary the canary (a mutated default must still be caught). Lane B area (bin/**). Found from the positive experience: the TASK-261 widen run today caught a reverted widen through the NEW bracket cases while the default pattern remained blind.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-02 (Seyag B): evidence — mutation-canary's README row (`plugins/seyag/bin/mutation-canary`) documents the default as `^FAIL(:|  )`; its CAUGHT verdict counts "new failing lines matching --fail-pattern", so bracket-family reds are invisible to the default. The TASK-260/261 PR (b261) runtime-confirms the family shape (`FAIL [exit=1 want=0]: subject printed: old`) and the fix carve; reuse its FAIL_RE wording and its probe-case style. Check whether any probe pins the canary's default pattern behavior before widening (tests/mutation-canary.probe.sh negative fixtures), and record the carve in TASK-155's Implementation Notes beside the probe-red-check one.
<!-- SECTION:NOTES:END -->
