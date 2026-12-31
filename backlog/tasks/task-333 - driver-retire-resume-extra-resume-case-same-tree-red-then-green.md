---
id: TASK-333
title: 'driver-retire-resume "extra resume" case — same cloud tree ran red then green'
status: Done
assignee:
  - Seyag
created_date: '2026-12-03T04:05:00Z'
labels:
  - tests
dependencies: []
priority: low
ordinal: 333000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found during PR #556's cloud runs: the SAME tree (824b7dbaf7, the round-9 commit) ran the suite twice with nothing changed in between — run `task-515-r10-824b7dbaf7-20261203T034726Z` rc=1 (150 passed, 1 failed) with the only failure in `tests/driver-retire-resume.probe.sh`'s "extra resume" case, and the same-tree re-run `task-515-r10b-824b7dbaf7-20261203T035503Z` rc=0 green end to end. The branch under test touches `local-suite-guard`, not driver-retire; both runs agree on that.

The failing case's captured output (r10):

```
FAIL  extra resume (rc 1): driver-retire: moved a partial extra/ from an earlier attempt to /tmp/driver-retire-probe.JgfiVG/case-x/state/widget-b.journal.extra-stale-20261203T035204Z
driver-retire: unsaved work appeared since the archive: /tmp/driver-retire-probe.JgfiVG/case-x/projects/widget-b is not a readable git work tree; commit/push or move it, then rerun --yes (or re-archive) / widget-b ...
```

The case passed in r10b, and the case right after it ("a partial extra/ from an earlier attempt is moved aside, not archived") passed in both runs. The case that precedes it in the file is "refuses a worktree whose gitdir is gone (unreadable work tree)", which deliberately leaves `projects/widget-b` unreadable — the suspected mechanism is state leaking from that predecessor into the extra-resume case (the unsaved-work guard firing before or instead of the extra/ move-aside depending on what the predecessor left behind), or the case asserting on the move-aside journal's `now()`-stamped name. The probe body needs reading before trusting either lead.

Fix shape: make the case's input state deterministic — a fresh fixture directory for the case (not state inherited from the unreadable-worktree predecessor), or a pinned clock for the journal stamp — keeping every assertion intact. Sibling: TASK-332 (same discovered-on-a-cloud-run pattern; distinct-mtimes fix).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The "extra resume" case no longer depends on state left by the preceding unreadable-worktree case (or on a real-clock journal stamp): repeated same-tree runs are deterministic
- [ ] #2 Every assertion in the case keeps its current meaning (rc, messages, move-aside behavior) — the race or leak is removed, not the check weakened
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-31 (Seyag): mechanism removed by `597a0ee3` (TASK-356, 2026-12-06): `git_list` no longer reads its status with `wait $!`, which fits the "not a readable git work tree" refusal. Code reading, not reproduced; no recurrence seen in the 2026-12-31 survey of cloud results since 12-06.
<!-- SECTION:NOTES:END -->
