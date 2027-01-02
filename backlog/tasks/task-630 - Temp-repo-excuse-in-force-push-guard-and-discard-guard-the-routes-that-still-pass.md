---
id: TASK-630
title: >-
  Temp-repo excuse in force-push-guard and discard-guard: the routes that still
  pass
status: Done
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

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- needs Opus read before release
- Driver: Gemini Neon (High)
- Review rounds: 0
- Shared helpers placed in `plugins/seyag/hooks/lib/commit_diff.py` (`REPO_OPTS`, `REPO_ENV`, `CONFIG_READS`, `_key_matches`, `global_repoints`, `config_writes_key`, `cmd_prefix`); `plugins/seyag/hooks/lib/outbound.py` gained `unwrap_past_env` and folded `#1009(2)` (reusing `_ASSIGN_WORD` in `_is_env_word`).
- `plugins/seyag/hooks/lib/force_push.py`, `plugins/seyag/hooks/lib/discard.py`, and `plugins/seyag/hooks/lib/push_tree.py` updated to close remaining temp-repo / step-0 / clean-path / wrapper / `env -` / `env -C` / `sudo -D` / config-override routes, folding `#1013(r2-3)` (discard half: `state.vars_disabled`), `#856(1)` (header note), and `#856(2)` (`-od` probe pin).
- `/usr/bin/env -i git` was already fixed in `TASK-635` (#1009, `1762d0b0`) and is now pinned in `force-push-guard.probe.sh` (`5bk`).
- Verified dispositions of all `commit_diff.parse_git` callers:
  - `plugins/seyag/hooks/lib/push_tree.py`: fixed in this unit (`--git-dir`/`--work-tree`/`GIT_DIR`/`GIT_WORK_TREE` record an unknown-tree commit and drop the push).
  - `plugins/seyag/hooks/lib/worktree_branch.py` (`line 245`): out of scope for temp-repo excuse; reads `subcmd == "worktree"` and `rest` (not a temp-repo excuse; tracked separately if re-pointer support is needed for `worktree add`).
  - `plugins/seyag/hooks/lib/checks/temporal-marker-guard.py` (`line 140`): out of scope; calls `commit_lines(d, ...)` for added commit lines against `toplevel(d)` (no temp-repo excuse).
  - `plugins/seyag/hooks/lib/checks/command-rules-guard.py` (`line 108`): out of scope; uses `parse_git(words[1:], "/")` only to strip global options for pattern matching (ignores `_dir`).
  - `plugins/seyag/hooks/lib/upstream_guard_lib.py`: does NOT call `commit_diff.parse_git` (only defines `parse_github_remote_url`).
  - `plugins/seyag/hooks/lib/worktree_rewrite.py` (`line 656`): out of scope; resolves `eff_dir` for rewriting `git worktree add` (no temp-repo excuse).
- PR #1086 Round 1 review fixes (Review rounds: 1): added `plugins/seyag/hooks/lib/wrapper_shapes.py` `WRAPPER_SHELLS` (reused by `shell_quotes._WRAPPER_SHELLS`/`_STDIN_SHELLS` and `runner_wrap`), `plugins/seyag/hooks/lib/runner_wrap.py` (`MAX_WRAP_DEPTH`, `is_env_word`, `cmd_prefix` across `env -S` splits, `unwrap_past_env` shared by `outbound._past_env_operands`, `walk_wrapped`), and `plugins/seyag/hooks/lib/discard_git.py` (git-inspection and blind-change hashing split out of `discard.py`, leaving `discard.py` at 1339/1500 lines with restored formatting and TASK-603 `wkey` comment).
<!-- SECTION:NOTES:END -->
