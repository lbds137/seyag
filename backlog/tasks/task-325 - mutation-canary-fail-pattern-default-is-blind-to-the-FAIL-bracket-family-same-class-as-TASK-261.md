---
id: TASK-325
title: 'mutation-canary --fail-pattern default is blind to the `FAIL [` bracket family (same class as TASK-261)'
status: Done
assignee:
  - Seyag B
created_date: '2026-12-02T20:11:00Z'
updated_date: '2026-12-06T10:03:07Z'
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

2026-12-06 (Seyag B): shipped — widened `plugins/seyag/bin/mutation-canary`'s default `FAIL_PATTERN` and usage header from `^FAIL(:|  )` to `^FAIL(:|  | \[)` and updated the `README.md` row; recorded the companion carve in `TASK-155`. Folded the four `#464` carried lows: factored duplicated touch error handling into `touch_restored()`, gated live early-continue `touch_restored` on `MUTATION_APPLIED` (restoring the backed-up `.orig` mtime when a never-mutated live exit such as a no-op `--patch` was rewritten in place by `git apply`), wrapped `tests/mutation-canary.probe.sh` cases 42–43 in a single `command -v make` guard, and removed the stray double blank line before case 43. Added probe cases 44–47 (bracket catch, `^FAIL:` opt-out, TASK-155 negative pins, and live no-op patch mtime preservation) and updated case 3's pinned default pattern string. Verified red-first against `5bc4c4f5` (cases 44 and 47 failed at base), green on `tests/mutation-canary.probe.sh`, and both self-canaries (`FAIL_PATTERN` revert caught on cases 3 and 44; `MUTATION_APPLIED` guard revert caught on case 47) with byte-identical restore.
<!-- SECTION:NOTES:END -->
