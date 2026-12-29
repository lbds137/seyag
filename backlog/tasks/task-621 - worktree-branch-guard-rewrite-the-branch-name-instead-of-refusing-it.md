---
id: TASK-621
title: 'worktree-branch guard: rewrite the branch name instead of refusing it'
status: Done
assignee:
  - Seyag
created_date: '2026-12-27T16:45:00Z'
updated_date: '2026-12-29T04:55:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 621000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From another session's weekly sweep, 2026-12-27; an engineering decision made there, not by the owner. The guard refused a name 94 times in the week; in the cases they read, the session only added the prefix from the block text.

- [x] Run one real rewrite case first: nobody has tried a rewrite for this command.
- [x] The guard rewrites the branch name, prints the new name, and blocks only what it cannot rewrite.
- [x] Later commands in the same chain that use the old name do not go wrong.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Implemented SYG_WORKTREE_BRANCH_REWRITE (default 1; 0 blocks instead) in plugins/seyag/hooks/lib/worktree_rewrite.py, wired into hooks/lib/checks/worktree-branch-guard.py, and updated hooks/run.sh so a winning rewrite candidate forwards its non-empty additionalContext beside updatedInput (SYG-01). Folded #942(1)-(4) into worktree_branch.py, worktree-branch-guard.py, and worktree-branch-guard.probe.sh. Real rewrite test: executed run.sh --event PreToolUse output for explicit (worktree-demo -> worktree-agent-demo), implied (imp -> worktree-agent-imp), and full-event explicit (worktree-fe -> worktree-agent-fe); all exited 0 with git branch --show-current matching and safe-worktree-clean --base main reporting SAFE, while chain ref (&& git push -u origin bad) stayed rc 2. 7-day replay (112 files, 9309 commands): 0 blocked, 36 rewritten (down from 36/9294 blocked before).
<!-- SECTION:NOTES:END -->
