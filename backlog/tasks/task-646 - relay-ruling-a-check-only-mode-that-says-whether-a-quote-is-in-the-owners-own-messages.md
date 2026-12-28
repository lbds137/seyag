---
id: TASK-646
title: >-
  relay-ruling: a check-only mode that says whether a quote is in the owner's
  own messages
status: Done
assignee: []
created_date: '2026-12-28T17:15:00Z'
updated_date: '2026-12-28T18:11:00Z'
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
- [x] #1 Check-only mode pinned by probe rows: hit, miss, no --to, nothing printed or sent
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
relay-ruling --check --quote TEXT [--transcript FILE]: exit 0 if the quote is in an owner turn or answer, 3 if not, both silent; peer messages never count and the relay-only flags are refused. Exit 0 shows the words appear, not that a change was asked for.
<!-- SECTION:FINAL_SUMMARY:END -->
