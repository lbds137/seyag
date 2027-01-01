---
id: TASK-671
title: >-
  run.probe.sh: the agy Stop closing-question row fails locally
  (order/state-dependent; cloud green on base)
status: To Do
assignee: []
created_date: '2027-01-01T13:52:43Z'
labels:
  - probes
  - hooks
dependencies: []
priority: low
ordinal: 671000
---

## Description

Found during the TASK-269 unit (worker A/B, 2027-01-01): `plugins/seyag/hooks/run.probe.sh` fails exactly one row in a local non-fleet environment:

```
FAIL [rc 0, got block want pass, stderr '' want empty]: agy Stop: (a) closing question after an ask_question call in the same turn passes
```

Three facts narrow it:

- The row's standalone manual repro passes; only the whole-probe run fails it — order/state dependence inside the probe (a shared fixture, an env var, or a stub state left by an earlier case).
- A/B proof it is not the TASK-269 Stop entry: with the unit's `events.json` entry removed and `components.sh` reverted to base, the probe still exits 1 with exactly that one row.
- The cloud suite is green on the same base, so the row is environment-sensitive: it passes where the suite runs, fails here.

Fix direction: make the row order-independent (fresh env/stub per case, or reset whatever state the earlier cases leave) or gate it on the environment difference once identified — a probe row that reddens for an unrelated reason turns the whole dispatcher probe into local noise. Verify the fix by running the probe twice in the affected environment (row order permuted) without the FAIL.

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Filed from the TASK-269 unit (worker Deviation 4, A/B evidence above); not caused by that PR, which carries this pointer in its body per the report discipline. Low: the row passes in the environment the suite gates on.
<!-- SECTION:NOTES:END -->
