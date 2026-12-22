---
id: TASK-516
title: >-
  backlog-md skill and backlog-lint accept an Urgent priority (the first repo
  first)
status: Done
assignee: []
created_date: '2026-12-21T04:57:03Z'
updated_date: '2026-12-22T19:43:00Z'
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

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in #866 (3ec88910): backlog-lint refuses a Deferred urgent as it does a Deferred high; the skill has the tier meanings, the bucket order and the config line; backlog-priority-guard already accepted any value, now pinned by a probe row. The config line was tried in scratch repos on backlog.md 1.57.4 and on the pinned 1.55.3 (without the line 1.55.3 rejects urgent). The cap of 5 is documented, not enforced. The first repo's config line and re-rank are its own session's change.
<!-- SECTION:NOTES:END -->
