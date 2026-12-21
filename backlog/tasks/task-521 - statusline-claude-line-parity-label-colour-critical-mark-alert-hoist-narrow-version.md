---
id: TASK-521
title: >-
  statusline: label colour, critical mark, alert hoist and narrow-width version drop
status: To Do
assignee: []
created_date: '2026-12-21T17:50:00Z'
labels:
  - seyag
  - bin
dependencies: []
priority: medium
type: enhancement
ordinal: 521000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Request from a downstream consumer whose second status line already renders these; the Claude line does not. (a) Labels such as `5h:`, `wk:`, the effort mark and session $ in a lighter foreground (#d0d0d0) than the default grey (#949494). (b) A `!` mark plus bold on any quota window at or past the critical threshold (80%), so colour is never the only signal. (c) Alerts (`confirm!`, `state:error`) hoisted to the front of the line. (d) The version block dropped under 100 columns unless an update is pending. Each item behind its own toggle where it changes defaults (core rule: every component switchable). The accessibility skill applies (contrast AA, colour never alone).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Each of (a)-(d) renders as described, with probe rows for each
- [ ] #2 Accessibility check recorded for the new label colour and the critical mark
<!-- AC:END -->
