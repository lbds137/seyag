---
id: TASK-646
title: >-
  relay-ruling: a check-only mode that says whether a quote is in the owner's
  own messages
status: To Do
assignee: []
created_date: '2026-12-28T17:15:00Z'
labels:
  - relay-ruling
dependencies: []
priority: medium
ordinal: 646000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Peer request (their TASK-1241). Exit 0 when the quote appears in the owner's own messages, non-zero when not; sends and prints no relay; needs no --to (today --to is required, so such a caller always fails). Use: a config tool wants evidence that the owner asked for a change. Tell the requester when it ships.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Check-only mode pinned by probe rows: hit, miss, no --to, nothing printed or sent
<!-- AC:END -->
