---
id: TASK-521
title: >-
  statusline: label colour, critical mark, alert hoist and narrow-width version drop
status: Done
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
- [x] #1 Each of (a), (b) and (d) renders as described, with probe rows for each ((c) withdrawn by the requester 2026-12-21)
- [x] #2 Accessibility check recorded for the new label colour and the critical mark
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
(a), (b) and (d) shipped in 0.3.364 (#824): opt-in `SYG_STATUSLINE_LABEL_COLOR`, the default-on critical mark (bold plus `!`, also on the fable cap; `SYG_STATUSLINE_CRITICAL_MARK=0` off) and opt-in `SYG_STATUSLINE_VERSION_MIN_COLUMNS`. Accessibility: `#d0d0d0` is 10.81:1 on `#1e1e1e`, 13.62:1 on black and 1.54:1 on white, so the label colour stays opt-in; the mark carries its signal in `!` and weight.

(c), the alert hoist, is ruled out: the requester withdrew it on 2026-12-21. `confirm!` and `state:error` come from `tool_confirmation_pending` and `agent_state`, fields another harness passes to its status line. Per the requester's reading of the Claude Code status line docs that day, its input has no such field and the line is hidden during permission prompts. Reopen if that input gains one.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Label colour, critical mark and narrow-width version drop shipped in 0.3.364 (#824). The alert hoist was withdrawn by the requester: the Claude Code status line has no input that feeds those alerts.
<!-- SECTION:FINAL_SUMMARY:END -->
