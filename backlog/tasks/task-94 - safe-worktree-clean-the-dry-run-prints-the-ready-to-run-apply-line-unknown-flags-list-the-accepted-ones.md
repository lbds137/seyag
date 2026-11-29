---
id: TASK-94
title: 'safe-worktree-clean: the dry run prints the ready-to-run apply line; unknown flags list the accepted ones'
status: Done
assignee:
  - Seyag B
created_date: '2026-11-22T17:10:00Z'
updated_date: '2026-11-29T23:58:00Z'
labels:
  - worktrees
dependencies: []
priority: medium
ordinal: 94000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Mining row w1122-26 (about 14 items in about 11 sessions). Sessions invoke `safe-worktree-clean` wrongly:
- they run `--apply-hold` without the dry run's `--only` (the plan id then mismatches);
- they pass bare names instead of paths;
- they pass a `--dry-run` flag that does not exist.

The plan-id check always held, but each miss cost a retry, and once a second round of asking the owner.

Fix:
- When the dry run prints a hold plan, it also prints the exact apply command, ready to run: every `--only` from the dry run, the plan id, and absolute paths. Do the same for the `--apply-eligible` and plain `--apply` forms where they apply.
- An unknown flag exits 2 and lists the accepted flags.

Probes:
- the printed line, run verbatim, applies the same plan;
- `--dry-run` exits 2 and names the accepted flags.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Done 2026-11-29 in #497 (merge 5945c0f). The text dry run prints ready-to-run `apply on the owner's yes for plan <id>: …`, `scoped dry run first (…)`, `remove the SAFE ones: …` and `--apply-eligible` lines, plus sweep forms; each starts with the bare tool name and every argument is %q-quoted. An arg error prints a 2-line usage instead of the accepted-flag list the fix asked for, and the usage line names them. `--dry-run` gets a hint, and a bare-name `--only` gets a did-you-mean. Reviews: council (openai) as the cross-family fallback (two fixes) and claude-review PASS. A cross-family pass is still owed. claude-review's six lows (probe gaps for the eligible, --all and --base lines; eligible-line wording; no sweep eligible line; header space at :131; short_usage keyed to line 5; sweep text coupling) ride the next safe-worktree-clean PR.
<!-- SECTION:NOTES:END -->
