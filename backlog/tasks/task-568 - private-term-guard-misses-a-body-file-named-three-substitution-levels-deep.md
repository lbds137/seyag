---
id: TASK-568
title: private-term-guard misses a body file named three substitution levels deep
status: To Do
assignee: []
created_date: '2026-12-23T22:46:00Z'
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
- [ ] #1 A private term that sits only in the body file blocks at three and at five levels; red before the fix
- [ ] #2 The same text printed by echo is still not read
- [ ] #3 Time on a long, deeply nested command is measured and stated
<!-- AC:END -->
