---
id: TASK-320
title: >-
  price-table: add glm-5.4 row and sync ~anthropic/claude-fable-latest alias
  drift
status: To Do
assignee: []
created_date: '2026-12-01T22:24:00Z'
labels:
  - bin
  - price-table
  - lane-b
dependencies: []
priority: low
ordinal: 320000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found during TASK-44 (2026-12-01): (1) live price-table --audit reports 1 remaining uncovered id in the last 30d: glm-5.4; verify z.ai pricing and add the glm-5.4 row(s); (2) live OpenRouter /api/v1/models (2026-12-01) reports ~anthropic/claude-fable-latest at 8/40/0.20/10 (matching claude-fable-5-2), whereas TABLE still has 10/50/0.25/12.5 from 2026-10-02 — run price-table --sync and update drifted OR rows and probe fixtures. Lane B area (bin/**).
<!-- SECTION:DESCRIPTION:END -->
