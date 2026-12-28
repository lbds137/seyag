---
id: TASK-434
title: 'discard-guard: blind-tagged files deny even when unchanged (ask instead?)'
status: Done
assignee: []
created_date: '2026-12-14T08:08:00Z'
updated_date: '2026-12-28T14:49:00Z'
labels:
  - discard-guard
  - security
dependencies: []
priority: medium
type: bug
ordinal: 434000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
PR #743 PASS-review low (2), filed rather than carried because it touches a deletion guard. `_blind_tagged_on_disk` treats any on-disk skip-worktree or assume-unchanged tag as a reason to deny the step-0 heal and path-scoped checkout/restore. A tag only says porcelain cannot see the file, not that it differs: an assume-unchanged file identical to HEAD, or any touched file under `core.ignoreStat=true`, now hard-denies, and the owner cannot approve it at a prompt. Elsewhere in `discard.py` an unobservable tree maps to ask, not deny.

Options: (a) map blind-tag cases to ask, so the owner can approve; (b) compare the blind file's content to its index blob (`git hash-object` against `git ls-files -s`) and deny only when it differs; (c) keep the deny as documented (the `core.ignoreStat` over-deny is already named in docs/ask-to-block-audit.md). Deny vs ask on a deletion guard is the owner's call.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Owner's ruling on deny vs ask (or content compare) recorded here
- [x] #2 discard-guard probe rows pin the ruled behaviour for an unchanged assume-unchanged file and for a changed skip-worktree file, red-first
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Owner ruling 2026-12-25 (option b, compare first): a blind-tagged file identical to git's copy passes; a different file, a failed comparison or anything unclear still denies.

Build notes (engineering, not part of the ruling): "git's copy" is the version showing nothing would be lost, taken from the code per path (heal, checkout, restore from another commit), with staged changes counted. Red probe rows first: unchanged assume-unchanged file, changed skip-worktree file, failing comparison, `core.ignoreStat=true` with one changed file. It is a deletion guard: an Opus reviewer in a fresh context reads the diff before the push.

Built 12-28 (discard.py _blind_differs_on_disk, rows R44-R53): raw bytes against the index, plus type and exec bit. Also denies now where it passed before: a non-UTF-8 name, and a tagged file whose parent became a regular file.
<!-- SECTION:NOTES:END -->
