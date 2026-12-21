---
id: TASK-510
title: >-
  merge-review check reads merge command text inside a heredoc body as a merge
  command
status: To Do
assignee: []
created_date: '2026-12-21T01:15:00Z'
labels:
  - bug
  - hook
dependencies: []
priority: low
ordinal: 510000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Seen 12-20: a Bash call that only wrote two backlog task files through a heredoc was blocked with "MERGE REVIEW UNREADABLE ... PR #509000". The heredoc body contained the words of a `gh pr merge` command inside prose and a front-matter line `ordinal: 509000`; the pre-merge review hook took them as a merge command for a PR number. Nothing ran. Fix direction: parse the command with the shell-quote helper the other guards use and look for `gh pr merge` only in command position, not inside heredoc bodies or quoted strings; add a probe row with a heredoc carrying the merge words that must pass, and keep the existing real-merge rows red. Replay with `tests/replay-hook.sh <hook> --since 7` and sample the blocks before changing it.
<!-- SECTION:DESCRIPTION:END -->
