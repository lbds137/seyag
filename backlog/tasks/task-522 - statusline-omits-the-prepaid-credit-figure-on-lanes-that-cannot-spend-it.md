---
id: TASK-522
title: >-
  statusline: omit the prepaid API-credit figure on sessions whose lane cannot spend that credit
status: Done
assignee: []
created_date: '2026-12-21T17:50:00Z'
labels:
  - seyag
  - bin
dependencies: []
priority: medium
type: enhancement
ordinal: 522000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Request from a downstream consumer. A session whose lane cannot spend the prepaid credit should not show its balance (a status line shows only the credit its session can spend). Decide the lane-to-credit test generically (config or env, not a hardcoded lane name) and omit the figure when it fails.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A session on a lane that cannot spend the credit renders no credit figure; one that can renders it unchanged
- [x] #2 Probe rows cover both cases
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
No code change was needed: `SYG_CREDIT_WHEN` (`VAR=value`) already makes a session whose environment does not match render no credit figure. New rows in `tests/statusline.probe.sh` pin both cases, including a mismatch with a key set, and the README names the knob as the lane test. Shipped in 0.3.364 (#824).
<!-- SECTION:FINAL_SUMMARY:END -->
