---
id: TASK-665
title: >-
  verify WT-empty step-0 self-heal against the discard guard from a live
  checkout
status: To Do
assignee: []
created_date: '2027-01-01T06:47:00Z'
labels:
  - hooks
dependencies: []
blocked_on:
  - seyag:TASK-659
priority: medium
ordinal: 665000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Advisor-pass claim from 2027-01-01, unverified on the shipped shape (its control command used hand-transcribed paths, not the delegation skill's empty-WT spelling): with WT empty, the discard guard's wt_literal_verdict keys its allowance on a WT literal, so an isolation dispatch (WT left empty per the delegation skill) running the sanctioned step-0 reset from a live-root session may hit a discard-guard ask that a headless worker turns into a deny. Verify on PR #1064's branch once TASK-659 lands there (live-checkout passes first on that tree), replaying the verbatim block with WT empty; then either record the intended allowance path in the card or file the owner question. Daily isolation dispatches work on this machine, which is evidence against the claim - treat it as a hypothesis to test, not a bug.
<!-- SECTION:DESCRIPTION:END -->
