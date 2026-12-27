---
id: TASK-627
title: 'env-print-guard: env-file reads it does not see'
status: To Do
assignee: []
created_date: '2026-12-27T19:36:00Z'
updated_date: '2026-12-27T20:27:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 627000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Shape 3 (0.12.19) knows env files by name and a fixed set of printers. Unseen: rg, sed, awk, the Grep tool, a path held in a variable, .netrc and key files.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
#987 review L3: a downstream printer is excused as a consumer (cat .env | less, | more, | tac, | nl, | column -t, | awk 1, | tr a a).
<!-- SECTION:NOTES:END -->
