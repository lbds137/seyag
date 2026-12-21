---
id: TASK-445
title: >-
  clock-stamp-guard: judge generic Bash-written stamps (commands regex,
  mid-line, near-future-today)
status: Done
assignee: []
created_date: '2026-12-14T22:10:00Z'
labels:
  - hooks
dependencies:
  - TASK-45
priority: medium
type: enhancement
ordinal: 445000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Split from TASK-45, whose claude-role writer path shipped in PR #767. What remains is mechanisms 1-4 of TASK-45's description: an opt-in commands-regex Bash branch (SYG_CLOCK_STAMP_COMMANDS_FILE) for other Bash writers (a task-tracker CLI's notes flags, printf >>, sed -i), judging mid-line stamps and a "near-future today" rule (SYG_CLOCK_STAMP_NEAR_SECS). The must-pass and must-block lists in TASK-45's description carry over unchanged. Also covers the known gap of a bare time with no date (`23:25:`), which the checker does not judge today.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Mechanisms 1-4 of TASK-45 implemented behind their opt-in config, with TASK-45's must-pass and must-block rows as probe rows
- [x] #2 A decision recorded (and probe rows if adopted) on judging a bare time with no date in claude-role and Bash writes
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped 0.3.360: new clock-stamp-bash-guard hook (opt-in commands file, redirect-paths selector), near-future-today rule, SYG_CLOCK_STAMP_NEAR_SECS for the Edit hook's mid-line stamps. AC2 decision: a bare time with no date stays unjudged everywhere (schedules, durations and cron-like text make the false-positive rate unbounded, and there is no date to anchor today); a probe row pins it.
<!-- SECTION:NOTES:END -->
