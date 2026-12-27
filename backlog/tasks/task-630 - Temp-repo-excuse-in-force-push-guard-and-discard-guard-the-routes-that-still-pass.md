---
id: TASK-630
title: >-
  Temp-repo excuse in force-push-guard and discard-guard: the routes that still
  pass
status: To Do
assignee: []
created_date: '2026-12-27T20:27:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 630000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
0.12.19 (#987) drops the temp excuse for --git-dir, --work-tree, GIT_DIR, swapped HOME and config overrides. Observed still passing on the fixed code (2026-12-27): a GIT_DIR= prefix on 'bash -c' around a temp-repo push or checkout; 'env - git' and '/usr/bin/env -i git' (outbound._push_env_tokens knows only the bare word env); 'env -C DIR git push' after a cd into the temp repo; discard: 'git --git-dir= --work-tree= reset --hard' from a directory that is not a repo, '-c core.worktree=', and a single-path checkout with --work-tree when the path is absent in the temp repo. By code reading only: discard step0_heal has no re-pointer check. Also check the other commit_diff.parse_git callers (push_tree, worktree_branch, temporal-marker-guard, command-rules-guard, upstream_guard_lib): parse_git skips --git-dir and --work-tree. The header comments of force-push-guard.sh and discard-guard.sh do not name the new exceptions.
<!-- SECTION:DESCRIPTION:END -->
