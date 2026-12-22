---
id: TASK-478
title: >-
  api-credit: text output does not show that a provider sum is stale
status: Done
assignee: []
created_date: '2026-12-20T10:30:00Z'
labels:
  - bin
  - api-credit
dependencies: []
priority: low
type: enhancement
ordinal: 478000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Review low on #804 (TASK-448), user-visible so the owner decides. A stale-served sum prints the same statusline and `balance` text as a fresh one, so a revoked admin key or a dead endpoint can look exact until the UTC day rolls over; only `--json` shows `provider_stale`. Options: a short marker on the `balance` second line only (e.g. "; provider cached HH:MM"), or document in the README that text never shows staleness. Recommendation: the second-line marker; the statusline stays unchanged.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Owner's choice recorded and applied
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-20 owner's ruling: mark the balance only. `api-credit balance` adds "provider cached HH:MM" to its second line when the sum is stale; the status line stays unchanged.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
When the sum is stale, `balance` ends its second line with "; provider cached HH:MM" in local time, as the status line prints the same stamp. With `--month` it also marks a stale month sum. The status line is unchanged.
<!-- SECTION:FINAL_SUMMARY:END -->
