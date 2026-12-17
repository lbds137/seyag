---
id: TASK-337
title: next-unit tail form false-positives on conversational closings
status: To Do
assignee: []
created_date: '2026-12-03T15:29:00Z'
updated_date: '2026-12-17T20:08:00Z'
labels: []
dependencies: []
priority: low
ordinal: 337000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Replay evidence 2026-12-03 (replay-stop-hook handoff-pick-check --since 7; 7186 turn ends across 7 days): of the next-unit verdict's 26 trips, the TAIL form (a closing-final "X is/are next" line) accounts for 5 of 7 tail-form blocks as clear false positives — conversational speculation about outside queues ("the next episode is next" class) in one low-stakes chat project. The LINE form (Next: / Next up: / Next is X) was clean: 17 of 19 clear true positives (closings naming the next unit of work), 2 borderline (work-queue headings in the same project), 0 clear false.

Options: (a) tighten the tail form (reject speculation contexts — hard to pin without overfitting to this sample); (b) drop the tail form from DEFAULT_NEXT_RE (still reachable via a SYG_NEXT_UNIT_RE override); (c) accept + document (the block is once-per-turn; SYG_DISABLE=next-unit and profiles exist for low-stakes projects). Owner call: user-visible blocks, taste.

Also fold in: a bare bold "Next:" heading line matches via \S+ eating the closing markdown asterisks — semantics hold (a Next: heading precedes named next steps) but the match is on punctuation, not a unit name.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L021.1 handoff-pick-check: Fold the DEFAULT_NEXT_RE markup cases (`**Next**:`, `## Next:`, numbered, tail false-positives) into TASK-337's decision. [DEFAULT_NEXT_RE markup cases per entry; TASK-337 (open in backlog) owns the next-unit tail-form tighten/drop/accept call — regex not re-verified line-by-line this run]
<!-- SECTION:NOTES:END -->
