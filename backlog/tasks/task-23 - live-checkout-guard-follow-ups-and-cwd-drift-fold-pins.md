---
id: TASK-23
title: live-checkout-guard follow-ups and cwd-drift fold pins
status: Deferred
assignee: []
created_date: '2026-11-19T14:24:00Z'
updated_date: '2026-12-17T20:08:00Z'
labels:
  - hooks
  - deferred
dependencies: []
ordinal: 23000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Deferred; follow-ups from a re-review round (findings archived privately) and cwd-drift fold
pins from a snapshot review. Trigger: next live-checkout-guard touch.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L158.1 live-checkout-guard: Add to the block message that a plain 'git pull --ff-only' (no refspec) is the allowed way to sync the live checkout after a release. [hooks/live-checkout-guard.sh:224 Fix line names only the linked-worktree route; no 'git pull --ff-only' mention anywhere in the file]
<!-- SECTION:NOTES:END -->
