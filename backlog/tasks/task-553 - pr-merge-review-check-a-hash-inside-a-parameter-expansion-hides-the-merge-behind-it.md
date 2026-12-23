---
id: TASK-553
title: >-
  pr-merge-review-check: a hash inside a parameter expansion hides the merge
  behind it
status: Done
assignee: []
created_date: '2026-12-23T09:46:31Z'
updated_date: '2026-12-23T11:47:01Z'
labels:
  - guard
  - security
dependencies:
  - TASK-401
priority: medium
type: bug
ordinal: 553000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
bash does not start a comment at the `#` in `${x:-a #b}`. Two comment readers do, so the rest of the line is invisible to them. Seen on the running hook, each against a control with `${x:-a b}` that the gate judges right:

- `echo ${x:-a #b}; echo "$(gh pr merge 2002 --rebase)"` exits 0 and fetches no review. The backtick form and `x="$(gh -R $(calc) pr merge 2002)"` do the same.
- `echo ${x:-a #b}; GH_REPO=$(calc) gh pr merge 2002 --rebase` reads the review of the current repository, where the control refuses the dynamic scope.

A plain merge, the `-R` forms and `export GH_REPO=` behind the same text are judged right. The discard guard asks for a hard reset in all three positions (plain, `"$(...)"`, backticks).

The two readers: `_lexer_regions` in `plugins/seyag/hooks/lib/shell_quotes.py` (its comment ranges feed `_unsplit_span_interiors` and `root_sub_merge`), and the private `_strip_comments_for_view` in `plugins/seyag/hooks/lib/checks/pr-merge-review-check.py`. The bash-words scanner already records the right ranges (`_ScanState.comments`, behind `strip_comments`). Take both from there.

`_unsplit_span_interiors` is shared: check each guard that reaches it, force-push first, with a control that fires. `shell_quotes.py` is close to its line ceiling, so split a part out first if the fix adds lines.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A merge inside a quoted or backtick substitution behind `${x:-a #b}` reaches the gate, pinned by a row that is red before the fix
- [x] #2 `GH_REPO=$(...)` behind `${x:-a #b}` is refused as an unresolvable scope, pinned by a row that is red before the fix
- [x] #3 A merge named in a real comment still does not arm the gate, pinned by a row
- [x] #4 One reader decides where a comment starts, and `_strip_comments_for_view` is gone
- [x] #5 Every guard that uses `_unsplit_span_interiors` is checked with the same shape and a firing control
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #897. `_comment_ranges` in `plugins/seyag/hooks/lib/shell_quotes.py` is the one reader that decides where a comment starts; `strip_comments`, `_lexer_regions` and `_extract_spans` use it, and `_strip_comments_for_view` is gone.

AC #5: with the command inside a substitution behind `${x:-a #b}`, recursive-rm, broad-walk, env-print, cache-rm-redirect, clock-stamp-bash and temporal-marker went from missed to blocked; lossy-pipe did for a commit and its pipe inside one substitution. The other guards already caught it. `turn_scan.py` returns nothing for any command with a word-start `#`, before it reaches the changed readers.

After review: 720 generated commands with quotes in heredoc bodies, read raw, lose nothing against the version before the fix. A lone backtick in a heredoc body hides a later backtick span from `substitution_spans` on raw text, before and after the fix; the open review lows are in the carried-lows file.
<!-- SECTION:FINAL_SUMMARY:END -->
