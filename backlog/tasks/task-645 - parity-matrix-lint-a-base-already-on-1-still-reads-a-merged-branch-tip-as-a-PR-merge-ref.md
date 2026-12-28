---
id: TASK-645
title: >-
  parity-matrix-lint: a base already on ^1 still reads a merged branch tip as a
  PR merge ref
status: To Do
assignee: []
created_date: '2026-12-28T16:16:00Z'
labels:
  - parity
dependencies: []
priority: low
ordinal: 645000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A head unwraps when it has exactly two parents, --diff-base is on ^1 and ^2 is not. A branch tip that merged its base has that shape too when the base sha is already on ^1 (the fork point, or a tip that merged a sibling branch), so the second parent's delta is checked and the branch's own drift passes unseen. Local callers only; CI passes a base-branch sha against a real merge ref. A flag CI passes would close it, at the cost of every adopter editing their workflow.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A probe row for a tip that merged a sibling branch flags the branch's own uncited row, or the limit is recorded as ruled out
<!-- AC:END -->
