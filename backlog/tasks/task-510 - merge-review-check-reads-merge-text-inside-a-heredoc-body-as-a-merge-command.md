---
id: TASK-510
title: >-
  merge-review check reads merge command text inside a heredoc body as a merge
  command
status: Done
assignee: []
created_date: '2026-12-21T01:15:00Z'
updated_date: '2026-12-29T22:55:00Z'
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

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Closed as already fixed, checked against the code 2026-12-29 (no change needed). The heredoc-body handling this card asks for shipped earlier under TASK-146, 152 and 154: `pr-merge-review-check` neutralizes heredoc bodies before looking for a merge, and the quote check runs on the neutralized text. Runtime check on current main: five heredoc shapes carrying merge words in prose (unquoted and quoted delimiter, tab-indented, a front-matter line with a six-digit number, an apostrophe in the body, a following `bash -c`) all exit 0 with no review fetch, and a real `gh pr merge N` still exits 2. `plugins/seyag/hooks/pr-merge-review-check.probe.sh` already pins the heredoc-data rows and the real-merge rows (search for "heredoc body").
<!-- SECTION:NOTES:END -->
