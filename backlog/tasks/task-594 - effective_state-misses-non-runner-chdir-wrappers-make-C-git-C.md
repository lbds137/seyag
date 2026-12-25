---
id: TASK-594
title: effective_state misses non-runner chdir wrappers (make -C, git -C)
status: To Do
assignee: []
created_date: '2026-12-25T15:31:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 594000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found in the TASK-593 review round 1 (PR #971), deferred there: `effective_state()` (plugins/seyag/hooks/lib/shell_state.py) corrects a recorded state for runner wrappers by applying `unwrap_runners()`'s `info["chdir"]` (plugins/seyag/hooks/lib/shell_quotes.py), so both consuming guards (push_tree replay and checks/upstream-submission-guard.py) judge the inner command in the directory it actually ran in. Wrappers outside the runner set that move the effective cwd for their inner command — `make -C dir`, `git -C dir`, `tar -C`, container `-w` — are not unwrapped: a state recorded for a command under such a wrapper anchors and replays with the shell's cwd, not the wrapper's.

Work: (1) falsification pass first — replay local session logs for these wrappers under commands that also carry substitution spans; if none appear, record that here and close as Ruled Out. (2) If they appear: a shared unwrap_runners change (both guards consume it), one probe per added wrapper, and the deferral-anchor docs updated in the same diff.
<!-- SECTION:DESCRIPTION:END -->
