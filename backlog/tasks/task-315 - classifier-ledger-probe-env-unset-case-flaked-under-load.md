---
id: TASK-315
title: >-
  classifier-ledger probe: "env unset exit 0 + silent" flaked once under CPU
  load
status: Done
assignee:
  - Seyag
created_date: '2026-11-30T18:12:48Z'
updated_date: '2026-12-17T20:08:00Z'
labels:
  - probes
  - flaky
dependencies: []
priority: medium
ordinal: 315000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Seyag B, 11-30: the full gate (`bash tests/run-probes.sh -j 4`, job-runner b111-gate, worktree b111c at d31eb51, a delegation SKILL.md-only diff) went 143/144; the one FAIL was `classifier-ledger` → `FAIL: env unset exit 0 + silent` (plugins/seyag/hooks/classifier-ledger.probe.sh:88). That run was under load (`resource-profile: clamped jobs 4 -> 1 (auto: cpu some avg60 68.87 >= 50)`, about 66 min wall). Run alone right after on 78f8d39 (same hook and probe bytes) it passed 23/23. Cause unknown: the case asserts rc 0 AND empty combined stdout+stderr from the hook under `env -i`, and the FAIL line prints neither, so the run could not tell rc from stray output.

First step (as TASK-312 did for scope-drift): make the bad line print `$RC` and `$OUT`, then look for any stderr the hook or run.sh can emit under load (a timeout or a slow-path message) when the ledger env is unset.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-09 (Seyag, backlog sweep): deferred, not active. Step 1 shipped (e90a257c: the FAIL line prints the last RC and OUT head); no recurrence seen since. Trigger: the next `env unset exit 0 + silent` FAIL in any suite run, whose RC and OUT then start the diagnosis.

Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L003.1 classifier-ledger probe: Reword the bad() comment to "the most recent captured RC/OUT" on the next classifier-ledger probe touch (TASK-315). [plugins/seyag/hooks/classifier-ledger.probe.sh:25 comment still says "the most recent run()'s RC" though the probe inlines RC=/OUT= per case]
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
The cause is a race in the probe, not in the hook. With its variable unset the hook exits before it reads stdin, so the probe's `printf` could take SIGPIPE, and `pipefail` made the RC 141. Reproduced every time with a payload larger than the pipe buffer: 141 through a pipe, 0 through a here-string. The probe now feeds every payload by here-string. L003.1's comment is reworded. The rest of the class is TASK-431.
<!-- SECTION:FINAL_SUMMARY:END -->
