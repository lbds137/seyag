---
id: TASK-504
title: 'architecture practice step 2: homes-check, one file per repo listing jobs with one home'
status: Done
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
2026-12-20: part 1 shipped as #815 (0.3.356: `homes-check`, its probe, `.github/homes.toml`, the CI job). Part 2 shipped as #816 (0.3.357): `dispatch-spec-ledger-gate` requires an `Existing home?` ledger row behind `SYG_DISPATCH_EXISTING_HOME`, default off because most existing specs predate the row; default-on is the coordinator's call. Part 3 shipped 2026-12-21 as #818 (merge 14761bc9, workflow plus one probe, no version bump): the review workflow stages the base branch's `.github/homes.toml` (regular files only) as `.review-context/homes.toml`, the prompts read that copy, "unit of reach" wording, twin wording trimmed, a deleted or loosened homes row is a loosened limit; folded with the TASK-988 review-guard rollout for this repo. Not folded, still carried in docs/local/next-pr-lows.md under #815: the `homes-check` script lows (deleted homes file passing quietly, self-match, ceiling validation, rev-mode size, probe rows, README note). Done as scoped; the carried lows ride the next homes-check touch.
<!-- SECTION:NOTES:END -->
