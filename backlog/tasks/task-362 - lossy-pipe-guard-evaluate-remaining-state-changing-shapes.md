---
id: TASK-362
title: 'lossy-pipe-guard: evaluate built-in defaults for remaining state-changing shapes beyond SYG_LOSSY_PIPE_STATE_CMDS'
status: Done
assignee: []
created_date: '2026-12-07T00:18:00Z'
labels:
  - hooks
dependencies: []
priority: low
ordinal: 362000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Deferred; trigger: opt-in adoption of `SYG_LOSSY_PIPE_STATE_CMDS` shows a real gap, or next `lossy-pipe-guard` touch.

Partially landed via TASK-174 (`c731a46f`, filtered long-job runs) and TASK-328 (`19b6a58b`, opt-in `SYG_LOSSY_PIPE_STATE_CMDS`, currently unset fleet-wide). 2026-12-06 7-day all-slug replay of `plugins/seyag/hooks/lossy-pipe-guard.sh` (72,482 Bash commands across 1,281 files) produced 1,060 blocks (1.46%): 188 `tests/run`/`run-probes`/`probe.sh` (17.7%), 12 `git branch -d/-D` (1.1%), 11 `tsc` (1.0%), 10 `gh run view` (0.9%), 8 `git worktree add` (0.8%); 173 read-only `git` pipes (16.3%), 166 read-only `gh` pipes (15.7%), 364 other `git` pipes (34.3%), 46 other `gh` pipes (4.3%), 311 non-`git`/`gh` pipes (29.3%).

Disposition: test-runner and `tsc` pipes are already covered by existing rules, and opt-in `SYG_LOSSY_PIPE_STATE_CMDS` covers project-specific mutating CLIs. Ruled out as a built-in default widening for the remaining low-volume shapes (`git worktree add` 8, `git branch -d/-D` 12, `gh run view` 10) unless opt-in adoption surfaces missed failures.

Reopened 2026-12-22: the next-touch trigger fired (TASK-436, TASK-439 and TASK-490 all changed the guard). Build after TASK-490: with its helper a guarded shape can be rewritten instead of refused, so adding the remaining shapes costs far less than the replay above assumed. Re-measure the shapes first.

Closed 2026-12-22: ruled out as a built-in default, on a measurement. The one shape where a filter does harm beyond hiding text is a git write whose filter status feeds `&&` (`git rebase origin/main | tail -3 && next`): the chain runs on after a failed write. 14 days of local logs hold 267 such commands with no `pipefail` (checkout family 57, fetch/pull 78, rebase family 54, worktree 78). Read by hand, 10 of them ran on past a failed git write (checkout family 4, cherry-pick 1, rebase 1, worktree 2, pull 2, plain `fetch` 0). In 9 of the 10 the filter still showed the error line, and one went on to change something (a commit after an aborted pull). A block would fire about 19 times a day to catch those 10 in two weeks. The reopening reason does not hold for this shape: the TASK-490 rewrite skips a stage whose status feeds `&&`, and `keep-tail` exits 0. Limit: failures were found by an error word in the output, so a silent one is not counted. Reopen when a masked git write causes real damage, or once `SYG_LOSSY_PIPE_REWRITE=1` has run for two weeks on a machine without a bad rewrite: then add `[ "${PIPESTATUS[0]}" -eq 0 ]` after that one pipe instead of blocking.
<!-- SECTION:DESCRIPTION:END -->
