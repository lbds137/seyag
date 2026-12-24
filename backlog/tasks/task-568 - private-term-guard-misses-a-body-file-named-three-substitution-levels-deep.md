---
id: TASK-568
title: private-term-guard misses a body file named three substitution levels deep
status: Done
assignee: []
created_date: '2026-12-23T22:46:00Z'
updated_date: '2026-12-24T02:29:00Z'
labels:
  - hooks
  - false-negative
dependencies: []
priority: medium
ordinal: 568000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the #925 review, confirmed by running it on 2026-12-23. `outbound.all_pipelines` (`plugins/seyag/hooks/lib/outbound.py`) stops at depth 2, so a `gh pr create --body-file body.txt` one level further down is not among the pipelines it returns, and the body file is never read for private terms:

- found: `bash -c "$(echo 'x=$(gh pr create --body-file body.txt)')"`
- missed: `bash -c "$(echo "$(echo 'x=$(gh pr create --body-file body.txt)')")"`

The cap is older than #925. A span is strictly shorter than the text around it, so the recursion ends without a cap; check the cost on a long command before removing it. Every reader of `all_pipelines` gains the depth.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A private term that sits only in the body file blocks at three and at five levels; red before the fix
- [x] #2 The same text printed by echo is still not read
- [x] #3 Time on a long, deeply nested command is measured and stated
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in #933 (7703cd22). The cap is a named constant of 8, not removed: reading every level is quadratic in depth. CPU of the reader, cap 2 / cap 8: 400 nested levels (4 KB) 112 / 383 ms; 4,000 unclosed openers (8 KB) 140 / 543 ms; 200 commands side by side unchanged. Past eight levels the text is still skipped: TASK-577.
<!-- SECTION:NOTES:END -->
