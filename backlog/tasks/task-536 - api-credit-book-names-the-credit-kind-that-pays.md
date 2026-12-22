---
id: TASK-536
title: >-
  api-credit book names the credit kind that pays
status: Done
assignee: []
created_date: '2026-12-22T07:12:53Z'
labels:
  - bin
  - api-credit
dependencies: []
priority: medium
type: enhancement
ordinal: 536000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`api-credit book` takes only `--session`, so every booked request drains the grants in the built-in order. Some API calls can't be paid with promotional credit and draw only purchased credit. For those, `remaining_by_kind` comes out wrong, while the total stays right. Requested by a program that books such calls.

Wanted: an optional `--kind KIND` on `book`. Build it together with TASK-478, which changes the same tool.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 a booking with a kind draws only grants of that kind
- [x] #2 when that kind can't cover the booking, the uncovered amount is shown in the `balance` text and in `--json`, and is not moved to another kind
- [x] #3 bookings without a kind give the same output as before, and ledger rows written before the option still read
- [x] #4 rows cover a calibrate instant that splits a booked entry, and the provider-sum path, both with a kind
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`api-credit book --kind KIND` stores the kind with the booked request, and `balance` draws that request only from grants of that kind. What they can't cover counts in `overage_usd` and shows as `uncovered_by_kind` and on a "not covered by kind:" line; no other kind pays, and unlabelled money doesn't either. A provider day total carries no kind, so the split comes from that day's booked requests, capped at the total. Probe phases 106 and 107 (rows 47a to 48j) cover it, calibrate and the provider path included.
<!-- SECTION:FINAL_SUMMARY:END -->
