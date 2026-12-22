---
id: TASK-435
title: 'queued-message-receipt: a content-less remove drops a real pending message'
status: Done
assignee: []
created_date: '2026-12-14T08:30:00Z'
updated_date: '2026-12-17T20:08:00Z'
labels:
  - hooks
  - queued-message-receipt
dependencies: []
priority: medium
type: bug
ordinal: 435000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
PR #746 PASS-review low (1), filed because a lost receipt is user-visible. In `plugins/seyag/hooks/queued-message-receipt.sh` (the content-less `remove` branch of the jq filter, about lines 196-198), when the queue holds no null placeholder, `// (if ($q|length) > 0 then 0 else null end)` splices `q[0]`, a real pending message, which is then never reported on a later dequeue. The sibling content-bearing branch removes nothing when nothing matches. Fix: drop the index-0 fallback so both branches agree, unless a reason to keep it is found.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A content-less `remove` with no null placeholder in the queue leaves real pending messages in place
- [x] #2 A probe row (queue = [real M1], content-less remove, then dequeue of M1) reports M1, red before the fix
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L040.1 queued-message-receipt: Fix the content-less remove q[0] fallback per TASK-435 (a lost receipt is user-visible). [TASK-435 (open): the content-less remove branch still splices q[0] when no null placeholder exists, dropping a real pending message]
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
The content-less `remove` branch splices a null placeholder or nothing. Cases 25c and 25d in `queued-message-receipt.probe.sh` cover it; 25d fails on the old hook.

Measured on the 400 newest local transcripts: every `remove` row carries its content, so no receipt is known to have been lost this way. The fix is hardening.
<!-- SECTION:FINAL_SUMMARY:END -->
