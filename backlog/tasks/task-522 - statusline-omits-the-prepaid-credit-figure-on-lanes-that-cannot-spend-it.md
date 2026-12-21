---
id: TASK-522
title: >-
  statusline: omit the prepaid API-credit figure on sessions whose lane cannot spend that credit
status: To Do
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
- [ ] #1 A session on a lane that cannot spend the credit renders no credit figure; one that can renders it unchanged
- [ ] #2 Probe rows cover both cases
<!-- AC:END -->
