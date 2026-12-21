---
id: TASK-527
title: >-
  clock-stamp Bash hook: a stamp that appears only inside a backtick span stays unjudged
status: To Do
assignee: []
created_date: '2026-12-21T23:21:00Z'
labels:
  - seyag
  - hooks
dependencies: []
priority: low
type: bug
ordinal: 527000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Left open by the clock-stamp Bash guard (TASK-445, #820): when the only clock stamp in a command sits inside a backtick command-substitution span, the hook does not judge it, so an invented time passes. Reproduce first with a probe-style fixture (a note or file-write command whose only stamp is inside backticks), and confirm against `plugins/seyag/hooks/lib/clock_stamp_bash.py` that the span is skipped rather than assumed from this note. Then judge the span's content like any other word, or record why backtick spans are out of scope.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Reproduction recorded (command shape, hook output)
- [ ] #2 A stamp inside a backtick span is judged like one outside it, or the exclusion is documented with its reason
- [ ] #3 Probe row for each outcome
<!-- AC:END -->
