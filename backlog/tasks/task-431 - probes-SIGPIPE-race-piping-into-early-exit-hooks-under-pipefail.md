---
id: TASK-431
title: 'probes: SIGPIPE race when piping a payload into a hook that exits before reading stdin (pipefail → RC 141)'
status: Done
assignee: []
created_date: '2026-12-14T07:03:00Z'
labels:
  - probes
  - flaky
priority: medium
type: bug
ordinal: 431000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A cloud gate run of PR #740's tree (`r740b`, 169/170) went red on `classifier-ledger`'s row "env unset exit 0 + silent" with `last run RC=141, OUT empty`. The same row was green on the run before it and 3 of 3 times locally on the same tree.

Mechanism (code read plus the observed RC; the race itself is not reproduced):
- `plugins/seyag/hooks/classifier-ledger.probe.sh` sets `-uo pipefail` (line 8) and runs `printf '%s' "$PAYLOAD" | env -i ... bash "$HOOK"` (line 98).
- With `SYG_CLASSIFIER_LEDGER` unset, `classifier-ledger.sh` exits at line 28, before it reads stdin.
- If the hook exits before `printf` has written, `printf` takes SIGPIPE and `pipefail` makes the pipeline's RC 141.

The class: piping a payload into any hook that can exit before it reads stdin, under `pipefail`. `git grep` for `printf '%s' "$X" | env -i` across `*.probe.sh` files that set pipefail finds 16 sites; 6 are in classifier-ledger. Each still has to be read to see whether its hook can exit before reading stdin.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Every early-exit site in the class feeds its payload without a pipe the hook can close first (a here-string or a file redirect), or takes the hook's own status from `PIPESTATUS`
- [x] #2 A check (lint or probe helper) stops new pipe-into-hook rows that test an early-exit path under pipefail, or the sweep records why it isn't needed
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
`plugins/seyag/hooks/classifier-ledger.probe.sh` is done under TASK-315 (here-strings). The race is reproduced: a payload larger than the pipe buffer gives RC 141 every time, which also makes a cheap test for each remaining site.

The remaining rows are converted to here-strings. Two cloud runs of an unread-stdin bash shim (the second with hook shebangs resolving bash via PATH) found the racy rows, in `tests/cloud-gate.probe.sh`, `plugins/seyag/hooks/route-check.probe.sh` and `plugins/seyag/hooks/upstream-submission-guard.probe.sh`; a positive control (the pre-TASK-315 classifier-ledger row) was flagged. `tests/cloud-guard.probe.sh` rows were flagged too and left alone: that file sets no `pipefail`, so they are outside the class.

AC 2 outcome: no lint shipped, because a static scan finds several hundred pipe sites and cannot tell which hooks exit unread, while the shim finds them in one cloud run. Limit: the shim misses hooks run through python or a PATH without it.
<!-- SECTION:NOTES:END -->
