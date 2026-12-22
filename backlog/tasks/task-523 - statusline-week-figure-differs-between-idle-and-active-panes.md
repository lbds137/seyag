---
id: TASK-523
title: >-
  statusline: week figure differs between two panes at the same minute (idle pane stale?)
status: Done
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
- [x] #1 Cause identified with a runtime observation (two renders, idle vs active)
- [x] #2 Fixed, or the staleness is documented and the line says how old the figure is
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Observed on 2026-12-21: an idle pane showed 49% while busy panes and the usage cache read 53%, with a 5 s statusline refresh configured. The figure came from the statusline input, which (read from the code) only changes when the harness has a new API response. The plan lane now takes the week figure and reset from the usage cache's `weekly_all` entry while the cache is at most `SYG_STATUSLINE_WEEK_CACHE_MAX_AGE` seconds old (default 1800: a week of readings had 4 of 193 sampled refresh gaps over 300 s, the longest 1030 s). A cache behind the input in the same week never replaces it; a later reset always wins; `SYG_STATUSLINE_WEEK_SOURCE=stdin` restores the old source. Same input, cache 980 s old: the old script printed 49%, the new one 53%. Known bounds: the cache is the default account's; an input with no `rate_limits` at all still renders the label alone. Shipped in 0.3.364 (#824).
<!-- SECTION:FINAL_SUMMARY:END -->
