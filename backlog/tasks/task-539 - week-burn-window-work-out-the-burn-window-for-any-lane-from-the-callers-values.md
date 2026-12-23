---
id: TASK-539
title: >-
  week-burn-window: work out the burn window for any lane from the caller's
  values
status: Done
assignee: []
created_date: '2026-12-22T18:35:00Z'
updated_date: '2026-12-23T06:14:00Z'
labels:
  - usage
dependencies: []
priority: medium
type: feature
ordinal: 539000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`plugins/seyag/bin/week-burn-window` answers "should the expiring tail of the week be spent now?" only for the plan week that `claude-usage` logs, with 100 as the ceiling. A caller with several usage lanes needs the same calculation for each, so today it keeps its own copy. Searched the store, code and docs for week-burn-window, burn-before-reset, burn window and burn_window: no open entry covers this (TASK-339 is the 5h gate, TASK-42 the config loader).

Requested shape:
- Inputs from the caller: week % used, reset time, ceiling (1-100), rate (points an hour, > 0), margin in minutes, and an optional normal cap. The values stay in the caller's config. With none given, the readings log stays the source and today's output is unchanged.
- Two times. Start = `reset - ((ceiling - week) / rate + margin)`, when work should begin. Lift = `reset - ((ceiling - max(week, cap)) / rate + margin)`, when the normal cap gives way to the ceiling. Room kept under a cap then opens only for the last stretch, while the room below it starts burning earlier. With no cap the two are equal, which is today's window at ceiling 100.
- Output: the cap in force now and whether it is burning, plus both times on request so a caller can announce a burn ahead.
- No fresh reading, no known reset or a reset already past: no burn. A lift never lowers a cap.
- A command and an importable Python function, since one caller works out several lanes in one process.

To settle in the spec:
- A cap above the ceiling, and a week already past the cap or the ceiling.
- How the caller states a reading's age, since "no fresh reading" cannot be judged from the listed inputs alone.
- Where the Python function lives: the arithmetic is an inline heredoc in the bash file today.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 With no caller values the output and exit codes are unchanged and the existing probe rows pass unedited
- [x] #2 With caller values it reports the cap in force, whether it is burning, and on request the start and lift times, each pinned by a row
- [x] #3 With a cap, start comes before lift while the week is under the cap; with no cap the two are equal
- [x] #4 No fresh reading, no reset or a past reset never burns, and a lift never lowers a cap
- [x] #5 The command and the importable function give the same result for the same input
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Settled with the requester on 2026-12-22: the caller passes the reading's time and the tool judges staleness, with the limit as an optional input (default today's 2 h). Caller values without a reading time count as stale: no burn. A cap above the ceiling stays as it is (no lift). A week at or past the ceiling never burns. The Python function is `burn_state` in `plugins/seyag/lib/week_burn.py`, which the command runs too. Shipped in #887.
<!-- SECTION:NOTES:END -->
