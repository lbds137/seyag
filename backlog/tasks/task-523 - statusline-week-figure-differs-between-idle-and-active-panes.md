---
id: TASK-523
title: >-
  statusline: week figure differs between two panes at the same minute (idle pane stale?)
status: To Do
assignee: []
created_date: '2026-12-21T17:50:00Z'
labels:
  - seyag
  - bin
dependencies: []
priority: medium
type: bug
ordinal: 523000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Report from a downstream consumer: two panes showed 87% and 85% for the same week at the same minute; the 85% pane had been idle about 13 h. Their guess is that the figure only refreshes on a turn. Not traced. Trace where the statusline gets the week figure and when it refreshes (turn-driven or time-driven, per-session cache), then fix or document the behaviour, with the cause confirmed at runtime before any claim.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Cause identified with a runtime observation (two renders, idle vs active)
- [ ] #2 Fixed, or the staleness is documented and the line says how old the figure is
<!-- AC:END -->
