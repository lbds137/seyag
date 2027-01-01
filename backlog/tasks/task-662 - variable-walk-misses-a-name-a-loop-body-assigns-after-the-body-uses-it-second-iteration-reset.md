---
id: TASK-662
title: >-
  variable walk misses a name a loop body assigns after the body uses it
  (second-iteration reset)
status: In Progress
assignee:
  - Seyag B
created_date: '2027-01-01T01:24:00Z'
updated_date: '2027-01-01T14:13:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 662000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
In a loop whose body assigns a tracked name AFTER the body's judged stage uses it, the second iteration runs the rebound value, and neither the judgment walk nor the reset count sees it: V=log; for i in 1 2; do git $V --hard; V=reset; done runs git reset --hard on iteration two, while both readers take V=log at the body stage. judge_git never sees a reset - no ask, no deny - a silent pass of the same class the TASK-603 families close for straight-line texts.

Found during TASK-603's PR review as a walk-level gap outside that PR's diff (the PR's scan-side fix reads a rebound name as unknown in forked straight-line stages; a loop back-edge rebinds inside the body, after the judged stage). Measure the shape on main before fixing; expected today: silent pass.

Fix direction (to measure, not decided): when the walk enters a loop whose body assigns tracked names, bind those names unknown for the body's worlds - over-counting asks; alternatively model the back-edge with a second body world carrying the rebindings. Red-first probe rows per construct on the walk's own probe.

Related: TASK-603 (the silent-pass family this was found under), TASK-659 and TASK-660 (walk and guard shape cousins).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Red-first rows on the walk's own probe: a loop body that assigns a tracked name after the body's judged stage turns the second iteration's rebinding into an ask (or a recorded ruled-out with evidence)
- [ ] #2 The reset count agrees with the walk on the same shape (whichever semantics lands)
<!-- AC:END -->

Stays open: TASK-669, TASK-670 and TASK-672 (walk-side defects found while verifying this fix) stay open after this lands.
