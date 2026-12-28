---
id: TASK-29
title: carry the claude-role hooks wiring deferral and siblings
status: To Do
assignee: []
created_date: '2026-11-19T14:24:00Z'
updated_date: '2026-12-28T12:52:00Z'
labels:
  - hooks
  - deferred
dependencies: []
priority: low
ordinal: 29000
blocked_on:
  - event:"Deck session recovers the deferred item list from the private ledger"
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Deferred items from a review round, carried so the trigger is not lost: claude-role hooks
wiring plus siblings. Full list in the private ledger; trigger: next claude-role touch.

Promoted 2026-11-19 (prioritization pass): trigger fired - claude-role was touched (bytecode-flag additions) by the python-config unit; the wiring question itself stays a small design item, hence Low.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
W53 review 2026-12-28: the item list is in a private ledger not found on this machine (searched .claude/dispatch and shared memory); no role hook ships in hooks/hooks.json. Waits on the Deck session recovering the list.
<!-- SECTION:NOTES:END -->
