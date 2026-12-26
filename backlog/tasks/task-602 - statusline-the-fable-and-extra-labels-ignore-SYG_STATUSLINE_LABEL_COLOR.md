---
id: TASK-602
title: 'statusline: the fable and extra labels ignore SYG_STATUSLINE_LABEL_COLOR'
status: To Do
assignee: []
created_date: '2026-12-26T01:15:00Z'
labels: []
dependencies: []
priority: low
ordinal: 602000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Evidence (reading of origin/main, 2026-12-25 ~20:25 local): plugins/seyag/lib/statusline_lanes.sh:382 draws fable in the hard-coded gray and lines 405, 485, 488 and 491 draw extra in the hard-coded gray, while 5h and wk take the label colour (bin/statusline:685). It predates the option; the changelog entry that introduced it lists only the default-colour labels as covered. Wanted: with the option set, fable and extra use it exactly like 5h and wk; with it unset, output stays as it is now; numbers, ! marks and the grey reset times do not change. Update docs/config.md and the changelog entry. Runs the accessibility skill before review (label colour is a visual-output change). Filed from the coordinating session, 2026-12-25.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 With the option set, fable and extra draw in the label colour like 5h and wk
- [ ] #2 With it unset, output is identical to today
- [ ] #3 One probe row per label with the option set and one unset; docs and changelog updated
<!-- AC:END -->
