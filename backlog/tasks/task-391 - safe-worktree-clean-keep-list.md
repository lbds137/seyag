---
id: TASK-391
title: >-
  safe-worktree-clean: keep list (SYG_WORKTREE_KEEP_FILE) so an owner-kept tree
  is never removed
status: Done
assignee:
  - seyag-b
created_date: '2026-12-09T00:00:00Z'
updated_date: '2026-12-13T03:21:09Z'
labels:
  - safe-worktree-clean
dependencies: []
priority: medium
ordinal: 391000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Ask from a consumer session (12-09). A generic keep list so an owner-kept worktree can never be removed by `safe-worktree-clean`.

Proposed shape (a consumer session; counter-design in the reply, which this task follows):
- `SYG_WORKTREE_KEEP_FILE` points at a file of entries: absolute tree path (matched on the resolved path, never the leaf name), reason, ruling ref, optional review-by date (YYYY-MM-DD). Blank lines and `#` comments allowed.
- A kept tree gets a KEEP verdict decided before any other judging. Every removal path refuses it: `--apply` (even if it would judge SAFE), `--apply-eligible`, `--apply-hold` with a valid plan id, the merged-PR exception route, and `--locks-apply`.
- Check KEEP again at apply time, not only at plan time, so a plan id made before the entry was added still refuses.
- A review-by date in the past still refuses removal; it only sets `review_due: true` for the caller to re-alert.
- Fail closed: env set but file missing, unreadable or malformed means every apply mode exits 2 with a message. A dry run still reports.
- `--json` carries per-tree `kept`, `reason`, `review_by`, `review_due` (the a consumer session sweep reads it).
- Probes red-first: kept + valid plan id + `--apply-hold` refused with the tree present; kept + SAFE + `--apply` present; expired review-by still refused with `review_due` true; unreadable file makes every apply refuse.

Filed 12-09 from a Seyag session. Design is open for review; implementation waits for the GPU-only restriction to lift (z.ai or later).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A kept tree (resolved path match) is never removed by any apply mode, including with a valid plan id
- [x] #2 A kept tree still reports KEEP in dry run and `--json`, with reason, review_by and review_due
- [x] #3 An expired review-by refuses removal and sets review_due true
- [x] #4 An env-set but missing, unreadable or malformed keep file makes every apply mode exit 2; dry run still reports
- [x] #5 Probes pin each of the above, red-first
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Fleet stale-claim clock reset 12-12 (relayed by Seyag A). Implementation EXISTS: PR #683 (head `ceac2cea` = round 2, 12-11 18:27 — mid-run keep-file veto + header premises; round 1 `2de0cccd` 14:42) is OPEN as a draft with checks green incl. claude-review PASS via the zai lane, held for the owner's draft read per repo policy. The description's 12-09 "implementation waits for the GPU-only restriction to lift" line is superseded — it predates the round-2 commit. Next: the owner's read → merge; any further review rounds route through review-response as usual.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped and merged in PR #683 (`ceac2cea`, automerged 2026-12-12).
<!-- SECTION:FINAL_SUMMARY:END -->
