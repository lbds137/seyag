---
id: TASK-617
title: 'core.md: a review-low home named by the project or owner wins'
status: Done
assignee:
  - Seyag
created_date: '2026-12-27T16:20:00Z'
updated_date: '2026-12-30T00:59:17Z'
labels: []
dependencies: []
priority: medium
ordinal: 617000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From another session's weekly session mining, 2026-12-27 (their id w1227-04). core.md sends review lows to the carried-lows file, but a project or owner may name another home (such as the open card for the area). Both texts load together and sessions follow either one (their count: 35 items in 34 sessions, labelled by a model, not re-checked here).

- [x] The carried-lows lines in rules/core.md say that a home named by the project or owner wins; cut equal length, the file is at its cap.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Updated the three carried-lows lines in `plugins/seyag/rules/core.md` (lines 53, 54, and 60, +82 bytes total) so a review-low home named by the project or owner wins over the default carried-lows file, and made six lossless prose trims (-90 bytes total) to stay under agy's 24,000-byte rule cap (`23,997 -> 23,989` bytes, 176 lines).
<!-- SECTION:FINAL_SUMMARY:END -->
