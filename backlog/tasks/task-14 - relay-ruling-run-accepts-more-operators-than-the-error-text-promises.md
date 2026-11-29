---
id: TASK-14
title: 'relay-ruling: --run accepts more operators than the error text promises'
status: Done
assignee:
  - Seyag B
created_date: '2026-11-19T14:23:00Z'
updated_date: '2026-11-29T20:03:00Z'
labels:
  - bin
  - probes
dependencies: []
priority: medium
ordinal: 70
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`relay-ruling --run` accepts `;`, `||`, `&`, `|` (and `&&&`) after the cd-to-absolute-path
prefix although the error text promises `&&`. The owner pastes the produced line into a
shell, so `;`/`&` would run the command in the wrong directory. Require exactly ` && `. Fold
in the review note about running in one login shell.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-11-29 (Seyag B): PR #490 hardened the cd-line validator over six review rounds; each found a new bypass class. The owner promoted TASK-288 (directory set by construction), which supersedes this fix; #490 is held as a draft and is reworked under TASK-288. Close this when that PR merges.

Done 2026-11-29: superseded by TASK-288 (#495, merge e5c5197); #490 closed unmerged.
<!-- SECTION:NOTES:END -->
