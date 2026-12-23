---
id: TASK-556
title: >-
  guards miss a quoted substitution behind an escaped quote in an ANSI-C string
status: Done
assignee: []
created_date: '2026-12-23T10:45:24Z'
labels:
  - guard
  - security
dependencies: []
priority: medium
type: bug
ordinal: 556000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
In `$'a \'b'` bash reads `\'` as a quote inside the string. The span reader in `plugins/seyag/hooks/lib/shell_quotes.py` (`_extract_spans`) ends the string there, so a later `"$(...)"` counts as single-quoted text when another quote follows. Seen on `recursive-rm-guard` at 0.9.0, and bash runs the inner command each time:

- `echo $'a \'b'; echo "$(rm -rf X)"; echo 'x'` exits 0 (missed)
- `echo $'a b'; echo "$(rm -rf X)"; echo 'x'` exits 2 (control)
- `echo $'a \'b'; rm -rf X; echo 'x'` exits 2 (plain command, judged right)

`simple_commands` misses `gh pr merge` in the same place, so every guard that reads it is affected. The bash-words scanner already reads ANSI-C strings correctly.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The missed shape above blocks, pinned by a row that is red before the fix
- [x] #2 The same shape reaches the merge gate, pinned by a row that is red before the fix
- [x] #3 A substitution that really is inside `'...'` or `$'...'` still does not count as run, pinned by a row
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Done: PR #909, merged cd5a0691 (review PASS on ff5e53ee). `_extract_spans` takes the end of a `$'…'` string from `_ansi_c_span`, and all three readers take `$$` as the process id, so `$$'a\'` no longer hides the command behind it. The rows for #1 and #2 were red before the fix. For #3 the recursive-rm rows pin that quoted text stays inert; the merge gate still over-blocks merge text inside a `$'…\'…'` string, because the reader that skips single-quoted text falls back to reading everything there. That is pinned as a row. Two older gaps found on the way are TASK-565. Four review lows are carried in the repo's carried-lows file under #909.
<!-- SECTION:NOTES:END -->
