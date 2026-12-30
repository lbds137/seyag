---
id: TASK-653
title: Generic wording in docs and comments
status: Done
assignee: []
created_date: '2026-12-30T05:40:00Z'
updated_date: '2026-12-30T06:20:00Z'
labels:
  - docs
dependencies: []
priority: medium
ordinal: 653000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The repo is public, so its prose and comments use generic wording. A scan of the whole tracked tree (docs, proposals, code comments, tests, backlog cards, changelog) found wording that was specific to one environment; it is reworded to generic terms. Interface and compatibility names, vendored files kept byte-identical by path, and the lint token lists are left as they are.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The search pattern was shown to match a known case in the tree before the change
- [x] #2 The scan finds nothing left outside the kept interface names, vendored files and lint token lists
- [x] #3 Entries in the coupling allowlist that no longer match are removed (the list may only shrink)
- [x] #4 The suite is green on the cloud
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-30: reworded in docs, proposals, code comments, test comments, backlog cards and the changelog. A functional test-fixture path prefix that the code strips is kept as is. Review lows of the PR that fixed TASK-561 on the same files are folded in where they touch these files.
<!-- SECTION:NOTES:END -->
