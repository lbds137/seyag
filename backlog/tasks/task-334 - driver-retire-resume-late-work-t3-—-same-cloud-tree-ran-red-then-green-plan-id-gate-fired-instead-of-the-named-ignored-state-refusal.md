---
id: TASK-334
title: >-
  driver-retire-resume late-work t3 — same cloud tree ran red then green;
  plan-id gate fired instead of the named ignored-state refusal
status: Done
assignee:
  - Seyag
created_date: '2026-12-03T04:04:00Z'
labels:
  - tests
dependencies: []
priority: low
ordinal: 334000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found during release 0.3.263's cloud runs (PR #558): the SAME tree (8da8919d64, whose diff is CHANGELOG.md + plugin.json only) ran the suite twice with nothing changed in between — run `rel263-8da8919d64-20261203T034500Z` rc=1 with the only failure `FAIL  driver-retire-resume (exit 1)` (28 passed / 2 failed, both failures the same case), and the same-tree re-run `rel263r2-8da8919d64-20261203T035513Z` rc=0 green end to end (150 passed / 0 failed). Probe, fixture and bin blob hashes are identical across 92c70eb and 8da8919d64 (bc18e107385426e... / 1f0cbd86267ecceb... / d9f455f375788aae...), and the same probe passed on the unit tree's recorded-green run `t330-78bf444928-20261203T031610Z` 40 minutes before the red.

The failing case is late-work t3 (harness `late()` in `tests/driver-retire-fixture.sh`): after the claim-stop, t3's setup (`mkdir $D/.claude/dispatch2` + files + `echo .claude/dispatch2/ >> $D/.git/info/exclude`) should make the next `--yes` refuse with `unsaved work appeared since the archive: the ignored state set differs`; the red run instead refused with the generic `plan changed since the dry run: run it again` (`plugins/seyag/bin/driver-retire:921-923` plan-id gate; the id is a sha256 over the recomputed PLAN, :766). The cleanup + rerun then finished normally (rc 0, `done. Archive ...`) — the rerun assertion failed only on knock-on conditions (the generic refusal skipped a claim call, so the rerun's claim-log count is off by one). The ONE anomaly: the first `--yes` recomputed a plan id that differs from the dry run's while the named ignored-state fingerprint found nothing to report.

Second same-night flake of the same probe, different case: TASK-333 (`extra resume`, tree 824b7dbaf7, runs task-515-r10/r10b) — red-then-green on identical bytes within the same hour. Two independent cases failing spuriously points at a shared load- or time-sensitive mechanism in the probe/fixture or the bin under VM load, not at one bad case.

Not root-caused; suspicion (leads only, undiagnosed): nondeterministic PLAN content feeding the plan id (e.g. unsorted enumeration), a real-clock stamp inside PLAN, or inter-case state leak like TASK-333's. No local repro attempted (no-local-suite-runs ruling).

Fix shape: diff the dry run's PLAN against the `--yes` recomputation on a seeded fixture to find what varies, then make PLAN deterministic (sort every enumeration feeding it, pin clocks) or give the named ignored-state refusal priority over the generic plan-id gate so the case fails with its own message. Keep every assertion's meaning: late ignored work must still stop the run, resumable, nothing trashed. Siblings: TASK-333, TASK-332.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Repeated same-tree suite runs no longer produce the generic "plan changed since the dry run" refusal in late-work t3 — the nondeterminism (in PLAN content or case ordering) is found and removed
- [ ] #2 late-work t3 keeps asserting its named "unsaved work appeared since the archive: the ignored state set differs" refusal and the resumable-stop contract — the check is not weakened
- [ ] #3 The fix carries its own probe evidence (a red-first repro or a determinism pin) and a green cloud run on the tree that carries it
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-31 (Seyag): mechanism removed by `597a0ee3` (TASK-356, 2026-12-06): the `printf | grep -q` pipelines that pick plan lines (which can flip under `pipefail` and change the plan id) became loops. Code reading, not reproduced; no recurrence seen in the 2026-12-31 survey of cloud results since 12-06.
<!-- SECTION:NOTES:END -->
