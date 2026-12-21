---
id: TASK-504
title: 'architecture practice step 2: homes-check, one file per repo listing jobs with one home'
status: In Progress
assignee: []
created_date: '2026-12-20T16:45:00Z'
labels:
  - architecture
  - guards
dependencies:
  - TASK-502
priority: high
ordinal: 504000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
One standard-library Python script over `git grep`, reading `.github/homes.toml`: rows of kind `home` (a pattern allowed only in listed files), `count` (may only go down) and `size` (a line for files, with ceilings for listed large ones), plus a short path-checked map. `twin` rows come in a later step.

Owner ruling (2026-12-20): **block, with a way through.** A new copy of a listed job, a raised count or a new oversized file fails the pull request; raising a limit is a visible line in the homes file that the reviewer must accept. Growth of an already-large file within its ceiling, and all trend numbers, only report. A path named in the file that does not exist fails.

The delegation spec gate requires the `Existing home?` row (TASK-502). The check and the gate change each ship with a toggle.

**First acceptance test, before anything can block a merge:** replay five or six real past cases against the commits that introduced them. The design's estimate of what the check would have stopped is reasoning, not a run. If the replay disagrees, report that before going further.

Seed this repo's rows from the design (size and twin rows; check each pattern and today's count first). Other repos seed their own.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-20: part 1 shipped as #815 (0.3.356: `homes-check`, its probe, `.github/homes.toml`, the CI job). Part 2 shipped as #816 (0.3.357): `dispatch-spec-ledger-gate` requires an `Existing home?` ledger row behind `SYG_DISPATCH_EXISTING_HOME`, default off because most existing specs predate the row; default-on is Deck's call. Part 3 (review-workflow base-homes staging and padding wording, folded with the TASK-988 review-guard rollout) is still open, so the task stays In Progress.
<!-- SECTION:NOTES:END -->
