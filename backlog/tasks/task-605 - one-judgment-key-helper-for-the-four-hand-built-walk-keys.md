---
id: TASK-605
title: one judgment-key helper for the four hand-built walk keys
status: Done
assignee: []
created_date: '2026-12-27T06:30:00Z'
labels:
  - hooks
dependencies: []
priority: low
type: chore
ordinal: 605000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Split from TASK-593 (a low from #970's merge review). Four lib sites still hand-build `(argv, cwd, unknown, sorted env[, worktrees])`; stored-key and lookup-key drift is the bug class #970 fixed. Add a helper next to `State.snapshot()`. Rides the next PR touching those four files.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The four sites build their key through one helper, with their probes green
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
needs Opus read before release

Driver model: gemini-pro-orchestrator-neon (plan: Gemini Neon High, exec: Gemini Helium High); worker model: gemini-4-neon-high (agy-worker). Review rounds: pending.

- Added `State.judgment_key(self, argv, *extra)` in `plugins/seyag/hooks/lib/shell_state.py` and switched all four `ctx.judged` callers (`discard.py`, `force_push.py`, `live_checkout.py`, `worktree_branch.py`) to it (closing `#1054` #1 as well).
- Folded carried lows: `#1054` #1 (`vars_disabled` in `discard.py`), `#1087` #4 (`discard._bind_stage` `for i in do` alignment), `#1089` #1 (`t1087-low1` discriminating `S`/`F` check), `#1089` #4 (`called_func` expands against `before`), `#1089` #5 (`task-530` `is_eval_like` note wording).
- Note `discard._bind_stage` is not imported directly in `tests/shell-state.probe.sh` because `discard.py` runs `_main()` on import; `cloud-test` exercises `discard-guard.probe.sh`.
<!-- SECTION:NOTES:END -->
