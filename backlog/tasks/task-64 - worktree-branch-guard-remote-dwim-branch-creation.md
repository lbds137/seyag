---
id: TASK-64
title: 'worktree-branch-guard: judge the branch git DWIM-creates from a remote'
status: Done
assignee: []
created_date: '2026-11-21T13:00:00Z'
updated_date: '2026-12-24T06:57:00Z'
labels:
  - guards
  - worktrees
dependencies: []
priority: medium
ordinal: 64000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`git worktree add <path> <name>` where `<name>` exists only as a remote-tracking branch makes git create local branch `<name>`. The guard passes this form (no `-b`, commit-ish given) as a known bound. Judge it when `<name>` has no local branch and exactly one remote has it (or `--guess-remote` / `worktree.guessRemote` applies), with probe cases.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in #942 (2668a32a). Wider than filed: git also ignores -b and -B when only a remote has the name, so both forms are judged by the name git creates (observed on git 2.55.0 with configured remotes). --guess-remote and worktree.guessRemote need no code: in the form without a name the branch is the directory name either way. The Fix line and the steer line start from the remote ref. Review lows are carried in the lows file.
<!-- SECTION:NOTES:END -->
