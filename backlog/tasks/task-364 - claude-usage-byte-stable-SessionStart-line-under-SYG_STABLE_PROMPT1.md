---
id: TASK-364
title: 'claude-usage: byte-stable SessionStart line under SYG_STABLE_PROMPT=1'
status: To Do
assignee: []
created_date: '2026-12-07T04:40:00Z'
labels:
  - hooks
  - perf
dependencies: []
priority: high
ordinal: 364000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
claude-usage's SessionStart line should be byte-stable when SYG_STABLE_PROMPT=1 is set (a launcher sets it for lanes served by a local model whose prompt cache only reuses an identical prefix across sessions). Under the switch, print nothing or one fixed line. Today the line carries the live week %, a reset date and a relative countdown ('in 6d 1h'), which change between sessions and invalidate the cached prefix behind them. The same env switch could gate any other SessionStart output that varies per read.

Blocks: a local-model lane's prompt-cache reuse (priority high).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Two SessionStart runs minutes apart with SYG_STABLE_PROMPT=1 produce byte-identical output
- [ ] #2 Without SYG_STABLE_PROMPT=1, claude-usage SessionStart output is unchanged
- [ ] #3 Other seyag SessionStart hooks are swept for per-read variance under the same switch; each finding is fixed or filed
<!-- AC:END -->
