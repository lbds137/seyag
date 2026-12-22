---
id: TASK-516
title: >-
  backlog-md skill and backlog-lint accept an Urgent priority (the first repo
  first)
status: In Progress
assignee: []
created_date: '2026-12-21T04:57:03Z'
updated_date: '2026-12-22T18:57:00Z'
labels:
  - skills
  - backlog
  - owner-ruled
dependencies: []
priority: high
ordinal: 516000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner ruling (ask tool, 12-20 evening, TASK-509): add a real Urgent priority, capped at 5 per repo, the most inflated repo first; its highs get a one-time ordinal re-rank, none demoted. backlog.md 1.57.4 accepts it via priorities: ["Urgent","High","Medium","Low"] in the repo backlog/config.yml (tested in a scratch repo). Work: skill documents the tier definitions and bucket order urgent, high, medium, low; backlog-lint and backlog-priority-guard accept Urgent and refuse a Deferred Urgent as they refuse a Deferred high; config line lands in the first repo (its own session). Proposal: docs/local/task-509-priority-tiers.md (Seyag checkout, gitignored).
<!-- SECTION:DESCRIPTION:END -->
