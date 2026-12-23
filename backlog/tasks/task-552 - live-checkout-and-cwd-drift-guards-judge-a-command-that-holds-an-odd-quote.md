---
id: TASK-552
title: >-
  live-checkout and cwd-drift guards: judge a command that holds an odd quote
status: Done
assignee: []
created_date: '2026-12-23T09:42:15Z'
updated_date: '2026-12-23T12:50:20Z'
updated_date: '2026-12-23T11:47:01Z'
labels:
  - guard
dependencies:
  - TASK-401
priority: medium
type: bug
ordinal: 552000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Both guards exit silently when the whole command holds an odd quote, the class TASK-401 closed in discard, force-push, push-tree and worktree-branch. Seen on the running hooks: `git switch -c foo` in a live checkout blocks, and the same command behind the comment `# it's`, or before a line with an open quote, passes. `git add` of a root-relative path from a subfolder does the same in `cwd-drift-guard`. bash skips the comment and runs the lines before an open quote.

Not fixed with TASK-401 because the exit cannot simply go. In `plugins/seyag/hooks/lib/live_checkout.py` the stripped view is only that exit (the walk splits the command itself), but without it a `git switch -c foo` on or after the line that opens the quote blocks, and bash runs nothing from that line on (checked with `bash -c` and `eval`; the lines before it do run). `_scan` in `plugins/seyag/hooks/lib/checks/cwd-drift-guard.py` reads the view itself. Both need the text up to the start of the line that opens the quote, with the comments out: one shared helper beside `strip_comments` in `shell_quotes.py`. `repo-declaration-guard.py` runs the same `live_checkout.py`, so it is a third guard with this gap.

The comment "a bash syntax error anyway" in `cwd-drift-guard.py` gives a false reason and goes with the fix.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 In each guard, a command it blocks still blocks behind a comment with an apostrophe, pinned by a row
- [x] #2 In each guard, a command it blocks still blocks when a later line opens a quote, pinned by a row
- [x] #3 A quoted mention of the command (a commit message, an echo) still passes in both cases, pinned by a row
- [x] #4 A replay of the logged commands with an odd quote lists every changed verdict, each one read
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #899. `before_open_quote` in `plugins/seyag/hooks/lib/open_quote.py` cuts a command at the line that opens a quote nothing closes; live-checkout-guard, repo-declaration-guard and cwd-drift-guard judge what is left, with comments skipped as bash skips them.

AC #4: of 114 logged commands with an odd quote, 26 changed, all from pass to block, each read in full; 1,500 commands with even quotes gave no change. Against `bash -n` on 3,114 commands the cut hit all 10 real open quotes and none of the 3,000 even ones.

Known limit: an open quote inside an unfinished `if`, loop or `&&` list keeps the lines before it, so the guard can block a command bash would refuse to run. The review lows are in the carried-lows file.
<!-- SECTION:FINAL_SUMMARY:END -->
