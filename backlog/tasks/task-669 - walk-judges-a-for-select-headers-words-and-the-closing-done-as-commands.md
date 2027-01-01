---
id: TASK-669
title: >-
  walk judges a for/select header's words and the closing done as commands
status: To Do
assignee: []
created_date: '2027-01-01T13:45:00Z'
updated_date: '2027-01-01T13:45:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 669000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
shell_state.walk judges a for/select loop's header words as a command named `for` (or `select`) with the loop variable, `in` and the raw list items as arguments, and judges the closing `done` as a bare command: `for i in $V; do echo $i; done` records `('for', 'i', 'in', '$V')` and `('done',)` as judged commands (runtime capture 2027-01-01, during TASK-662's round-1 driver verification). bash runs neither: the header is consumed by the loop itself and `done` is syntax. Whatever a judge surface does with an unknown `for`/`done` command, the records are noise at best and false judgments at worst.

Found while verifying TASK-662's review round: `_loop_body_tokens` hands the header words to the walk's consumers and the walk's piece loop judges them; TASK-662's fix slices the header for the rebind scan only (`loop_rebinds._body_after_header`), not for the walk. Fix shape (to measure): stop emitting the header words and the matching `done` as judged commands. Careful: probe rows and consumers may pin today's records — grep for `('for'`-shaped and `('done',)` judged-record wants in tests before changing anything, and re-pin those rows in the same diff.

Related: TASK-662 (found during its review), TASK-670 (the other walk-side defect found in the same verification).
<!-- SECTION:DESCRIPTION:END -->
