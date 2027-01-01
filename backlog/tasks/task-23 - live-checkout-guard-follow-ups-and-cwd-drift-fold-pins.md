---
id: TASK-23
title: live-checkout-guard follow-ups and cwd-drift fold pins
status: Done
assignee: []
created_date: '2026-11-19T14:24:00Z'
updated_date: '2027-01-01T05:19:43Z'
labels:
  - hooks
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

L158.1 shipped in PR #1064: the guard's block message now names `git pull --ff-only` (no refspec) as the allowed post-release sync form, between the linked-worktree Fix route and the Edit/Write line; pinned by the probe's banner row. No other leftovers were open when this task closed.
<!-- SECTION:NOTES:END -->
