---
id: TASK-665
title: >-
  verify WT-empty step-0 self-heal against the discard guard from a live
  checkout
status: Done
assignee: []
created_date: '2027-01-01T06:47:00Z'
updated_date: '2027-01-01T06:58:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 665000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Advisor-pass claim from 2027-01-01, unverified on the shipped shape (its control command used hand-transcribed paths, not the delegation skill's empty-WT spelling): with WT empty, the discard guard's wt_literal_verdict keys its allowance on a WT literal, so an isolation dispatch (WT left empty per the delegation skill) running the sanctioned step-0 reset from a live-root session may hit a discard-guard ask that a headless worker turns into a deny. Verify on PR #1064's branch once TASK-659 lands there (live-checkout passes first on that tree), replaying the verbatim block with WT empty; then either record the intended allowance path in the card or file the owner question. Daily isolation dispatches work on this machine, which is evidence against the claim - treat it as a hypothesis to test, not a bug.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Verified against merged main (ac37f01a) on 2027-01-01, not by this session: with WT empty, the verbatim step-0 shape passes - rc 0 allow, the walk follows the cd into the non-live repo and judges the reset there; the unknown-fallback control blocks rc 2 via the payload-cwd fallback. Both rows valid as filed. Gotcha for whoever lands them: the clone fixture is required - a linked worktree is never a live root, so a harness pointed at a worktree cwd silently allows everything. Rows ride as one-line review lows (docs/local/next-pr-lows.md convention) until the next PR touching the probe; fold them into the TASK-663 fail-closed PR when it lands.
<!-- SECTION:NOTES:END -->
