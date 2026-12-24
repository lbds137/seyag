---
id: TASK-84
title: 'Pre-push warning when the branch''s PR is already merged or closed'
status: Done
assignee: []
created_date: '2026-11-22T16:45:00Z'
updated_date: '2026-12-24T11:25:00Z'
labels:
  - guards
  - pr
dependencies: []
priority: medium
ordinal: 84000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Mining row w1122-06 (counts 5/5: items/sessions). Pushes land on a PR branch whose PR is already MERGED or CLOSED. Add a pre-push WARNING, not a block, that names the PR and its state.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Shipped in #953 (ff90cf1a): the git pre-push hook warns once, naming the PR and its state, when a push continues a merged or closed pull request. It never blocks. SYG_PRE_PUSH_PR_STATE=0 turns it off.
- Known bounds: a PR opened from a fork into another repo is not found, and only the first push past the PR's head warns.
- The review lows are carried in the lows file.
<!-- SECTION:NOTES:END -->
