---
id: TASK-679
title: >-
  push-tree-guard: run_command scans all of argv instead of cmd_prefix for
  repo-env assignments
status: Done
assignee: []
created_date: '2027-01-02T11:09:00Z'
labels:
  - push-tree-guard
  - security
dependencies: []
priority: medium
ordinal: 677000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From PR #1086 (TASK-630) round-2 review low 1: plugins/seyag/hooks/lib/push_tree.py run_command scans all of argv for REPO_ENV assignments rather than runner_wrap.cmd_prefix(argv, unwrapped). A commit message such as git commit -m 'GIT_DIR=foo' is misread as re-pointed and records an unknown-tree commit, creating a small fail-open route where a subsequent push from another worktree passes. Also pin prefix/exported GIT_DIR= and GIT_COMMON_DIR= rows (PR #1086 low 7).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 git commit -m 'GIT_DIR=foo' does not record an unknown-tree commit; prefix/exported GIT_DIR= and GIT_COMMON_DIR= rows pinned red-first in push-tree-guard.probe.sh
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- `plugins/seyag/hooks/lib/push_tree.py`: imported `cmd_prefix` and `unwrap_past_env` from `runner_wrap` (dropping `unwrap_runners`), propagated `commit_diff.REPO_ENV` from `state.vars` into `state.env` at the top of `run_command` before early returns (without tainting `state.vars_disabled`, since marking a commit re-pointed is fail-open here) so deferred heredoc openers snapshot exported `GIT_COMMON_DIR`, and switched the `git` branch from scanning all of `argv` to scanning `cmd_prefix(argv, unwrapped)`.
- `plugins/seyag/hooks/push-tree-guard.probe.sh`: added `# TASK-679` rows `t679a`–`t679i3` covering commit/push message text (`GIT_DIR=foo`, `GIT_COMMON_DIR=foo`, `-o GIT_DIR=foo`), `env - GIT_DIR=...`, `env -S` prefix vs argument positions, prefix and exported `GIT_DIR`/`GIT_COMMON_DIR`, and deferred heredoc `export GIT_COMMON_DIR=...`.
- Verified red-first against base before editing `push_tree.py`, green after editing, and all three mutation canaries (`prefix`->`argv`, `unwrap_past_env`->`unwrap_runners`, and moving `REPO_ENV` copy back below the early return).
- Gates run in worker sandbox: `push-tree-guard.probe.sh`, `shell-syntax.probe.sh`, `pipe-early-exit.probe.sh`, `coupling-lint.probe.sh`.
- Driver gates run in worktree: `scope-drift` clean (3 paths, 0 manifest changes), `probe-red-check --both --base 88d1256c` (RED at base, PASS here), `event-bundle.probe.sh` (`EVENT_BUNDLE_OK`), `shell-syntax.probe.sh`, `json-line-readers.probe.sh`, `pipe-early-exit.probe.sh`, `config-hermeticity.probe.sh`, `coupling-lint.probe.sh`, `python3 plugins/seyag/bin/homes-check`, `shellcheck -x -S warning` on `push-tree-guard.probe.sh` (clean), and 7-day replay (`0/20540` commands blocked across 198 files).
<!-- SECTION:NOTES:END -->
