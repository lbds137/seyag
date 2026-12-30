---
id: TASK-377
title: >-
  run.sh plain-C locale fallback can cut multibyte text in a guard's emitted
  JSON
status: To Do
assignee: []
created_date: '2026-12-08T16:56:00Z'
updated_date: '2026-12-17T20:08:00Z'
labels:
  - security
  - locale
dependencies: []
priority: medium
ordinal: 377000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From the #649 review (low 2), filed instead of carried because it touches a guard's output path. hooks/run.sh syg_c_locale pins LC_ALL=C.UTF-8 and falls back to plain C when a builtin check shows C.UTF-8 did not take (run.sh:212-222). Measured in #649: under plain C, ${x:0:2} of 'hé…' gives 'h \303', a cut multibyte character. Review claim, not yet probed: a guard that truncates a message with ${x:0:N} and emits it in hook JSON would then emit invalid UTF-8, and if Claude Code fails to parse that output the guard's decision may be lost (possible fail-open). Unverified which hosts take the fallback: the the coordinator and the Ubuntu cloud VM both have C.UTF-8. Fix options from the review: (a) in the fallback, keep the caller's UTF-8 LC_CTYPE and set LC_COLLATE=C with LC_ALL unset (moving a set LC_ALL into LANG first; #649 measured that LC_COLLATE=C fixes ranges under LANG=tr_TR); measure ranges under tr_TR before choosing; (b) a probe that forces the fallback and asserts every emitted JSON parses. Start condition: the next run.sh touch, or before any report of a host without C.UTF-8.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L081.1 run-sh dispatcher: Fix the plain-C locale fallback per TASK-377 (possible invalid UTF-8 in emitted hook JSON). [entry item 2: the plain-C fallback can cut a guard's multibyte message into invalid JSON; filed as TASK-377, which is open in the backlog]
<!-- SECTION:NOTES:END -->
