---
id: TASK-535
title: >-
  say once when jq is missing and every hook is skipped
status: To Do
assignee: []
created_date: '2026-12-22T05:50:18Z'
labels:
  - hooks
dependencies: []
priority: low
ordinal: 535000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Without `jq` on PATH, `hooks/run.sh` drains stdin and allows the call, under Claude Code and under agy, so every guard is off and nothing says so. Raised in the #838 review.

The allow is deliberate: the row "event: no jq on PATH fails open" in `plugins/seyag/hooks/run.probe.sh` pins it, and a denial would also refuse the command that installs `jq`. What is missing is the notice. `hooks/session-start.sh` builds its output with `jq` and is silent too in that state.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 a session on a machine without `jq` shows one line saying that seyag's hooks are not running and why
- [ ] #2 tool calls are still allowed in that state
<!-- AC:END -->
