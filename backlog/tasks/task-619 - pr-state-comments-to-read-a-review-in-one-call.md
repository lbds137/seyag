---
id: TASK-619
title: 'pr-state: --comments to read a review in one call'
status: To Do
assignee:
  - Seyag
created_date: '2026-12-27T16:20:00Z'
labels: []
dependencies: []
priority: low
ordinal: 619000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From another session's weekly session mining, 2026-12-27 (their id w1227-13). Reading a PR's review takes a `gh pr view` plus two `gh api` calls (their estimate: about 45 times a week). `pr-state` gives the verdict but no inline comment text. TASK-459 is the nearest open card.

- [ ] `pr-state --comments` prints the review's inline comment text.
<!-- SECTION:DESCRIPTION:END -->
