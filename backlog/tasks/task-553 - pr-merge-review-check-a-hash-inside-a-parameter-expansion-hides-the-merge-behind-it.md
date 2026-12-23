---
id: TASK-553
title: >-
  pr-merge-review-check: a hash inside a parameter expansion hides the merge
  behind it
status: To Do
assignee: []
created_date: '2026-12-23T09:46:31Z'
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
- [ ] #1 A merge inside a quoted or backtick substitution behind `${x:-a #b}` reaches the gate, pinned by a row that is red before the fix
- [ ] #2 `GH_REPO=$(...)` behind `${x:-a #b}` is refused as an unresolvable scope, pinned by a row that is red before the fix
- [ ] #3 A merge named in a real comment still does not arm the gate, pinned by a row
- [ ] #4 One reader decides where a comment starts, and `_strip_comments_for_view` is gone
- [ ] #5 Every guard that uses `_unsplit_span_interiors` is checked with the same shape and a firing control
<!-- AC:END -->
