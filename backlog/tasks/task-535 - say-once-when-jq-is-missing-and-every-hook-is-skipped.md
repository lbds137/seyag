---
id: TASK-535
title: >-
  say once when jq is missing and every hook is skipped
status: Done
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
- [x] #1 a session on a machine without `jq` shows one line saying that seyag's hooks are not running and why
- [x] #2 tool calls are still allowed in that state
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`hooks/run.sh --event SessionStart` prints one fixed line when `jq` is missing, as a user-visible message and as context, in the Claude or the agy shape. Every other event is unchanged, so tool calls are still allowed. Rows in `run.probe.sh` pin both shapes and the unchanged events. Checked by probe only, not in a live session without `jq`.
<!-- SECTION:FINAL_SUMMARY:END -->
