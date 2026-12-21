---
id: TASK-526
title: >-
  pr-merge-review-check: the added-comment claim scan silently skips a diff that carries escape bytes
status: To Do
assignee: []
created_date: '2026-12-21T23:21:00Z'
labels:
  - seyag
  - hooks
  - review
dependencies: []
priority: low
type: bug
ordinal: 526000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found in the review of the review-workflow diff-fetch fix (the fix itself: `gh pr diff` refuses a diff with terminal escape bytes unless `--allow-escape-sequences`; the workflow now passes it and shows each ESC as `<ESC>`).

`plugins/seyag/hooks/lib/checks/pr-merge-review-check.py` (the `gh pr diff` call, about line 2146) has the same refusal: on a PR whose diff carries ESC bytes `gh` exits non-zero, `pr_diff` becomes the empty string, and the added-comment claim scan finds nothing. The code comment says a failed diff must never block a merge, so the loss is silent. Do not just add the flag there: the matched claim lines are printed in the merge-gate banner on a terminal, so sanitize (replace ESC with a visible marker) before scanning or printing.

Related, same area, optional: with the flag, `gh` no longer neutralizes other control bytes (BEL, BS, CR, DEL, C1 controls such as U+009B, bidi overrides) in the diff the review workflow hands the reviewer model. For a model reader this matters little; extend the workflow's `sed` to mark them if parity with `gh`'s old default is wanted.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A diff with ESC bytes is scanned for added-comment claims, and nothing raw reaches the banner (probe row with a stubbed `gh`)
- [ ] #2 A failing `gh pr diff` still never blocks a merge
- [ ] #3 Decision recorded on marking the other control bytes in the workflow's diff file (do it, or rule it out with the reason)
<!-- AC:END -->
