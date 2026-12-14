---
id: TASK-434
title: 'discard-guard: blind-tagged files deny even when unchanged (ask instead?)'
status: To Do
assignee: []
created_date: '2026-12-14T08:08:00Z'
labels:
  - discard-guard
  - security
priority: medium
type: bug
ordinal: 434000
---

## Description

PR #743 PASS-review low (2), filed rather than carried because it touches a deletion guard. `_blind_tagged_on_disk` treats any on-disk skip-worktree or assume-unchanged tag as a reason to deny the step-0 heal and path-scoped checkout/restore. A tag only says porcelain cannot see the file, not that it differs: an assume-unchanged file identical to HEAD, or any touched file under `core.ignoreStat=true`, now hard-denies, and the owner cannot approve it at a prompt. Elsewhere in `discard.py` an unobservable tree maps to ask, not deny.

Options: (a) map blind-tag cases to ask, so the owner can approve; (b) compare the blind file's content to its index blob (`git hash-object` against `git ls-files -s`) and deny only when it differs; (c) keep the deny as documented (the `core.ignoreStat` over-deny is already named in docs/ask-to-block-audit.md). Deny vs ask on a deletion guard is the owner's call.

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Owner's ruling on deny vs ask (or content compare) recorded here
- [ ] #2 discard-guard probe rows pin the ruled behaviour for an unchanged assume-unchanged file and for a changed skip-worktree file, red-first
<!-- AC:END -->
