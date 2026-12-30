---
id: TASK-509
title: >-
  fleet priority tier definitions for backlog-md: a proposal for the owner to
  rule on
status: Done
assignee: []
created_date: '2026-12-21T01:15:00Z'
updated_date: '2026-12-21T04:57:04Z'
labels:
  - design
  - needs-owner
dependencies: []
priority: high
ordinal: 509000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Requested by the the coordinator session (owner's words relayed second-hand, 12-20): the `high` priority is losing meaning (one project shows 50 open highs of 396 tasks). The owner is torn between a ranked order inside `high` and a new top tier (`urgent` or `critical`), and wants a clear definition of each tier so labels are applied consistently across the fleet. Owner decision: nothing is applied until she rules; the the coordinator session presents the proposal.

Deliverable: a short proposal doc (not code) containing: each tier's definition with two or three examples; an optional cap per tier; how it interacts with the standing rules (stale items rise and are never deleted; highs are ordered, not downgraded; refusal and content-censorship tasks floor at medium and are high when user-visible); both options laid out (ranked order inside `high` via the existing ordinal field, versus a new top tier) with a recommendation and its reason; and a migration plan (how existing highs are re-sorted, what `backlog-lint` and the backlog-md skill must accept, and the order repos migrate in).

Measure before recommending: count open tasks per priority in each fleet repo (one command per repo) and state the numbers in the proposal.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Ruled by the owner in the ask tool 12-20 evening: Urgent tier, the most inflated repo first, cap 5, plus a one-time ordinal re-rank of its highs. Follow-ups filed (skill/lint accept Urgent; per-repo audit pass).
<!-- SECTION:NOTES:END -->
