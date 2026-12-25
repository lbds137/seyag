---
id: TASK-451
title: >-
  blocking-question-channel-check: questionless closing status line read as a
  pending ask
status: Done
assignee: []
created_date: '2026-12-17T16:04:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 451000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
False positive x2 on 2026-12-17 (10:25, 11:25): a closing status line with no question mark ("no questions are waiting on you") was read as a pending ask. Likely trigger: the word 'questions' plus 'waiting on you' co-occurring in a line that asks nothing.

Suggested fix: require a literal '?' or an ask verb aimed at the owner before treating a line as a pending ask.

Source: a downstream consumer's inbox note (2026-12-15).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 "no questions are waiting on you" and "no open questions are waiting on you" (a subject noun of up to two words after "no") no longer trip the pending-marker pass; a comma, "but" or three-plus words between "no" and the subject still fire
- [x] #2 Probe rows cover both shapes and the two still-fires controls
- [x] #3 On main (PR #973, 0.12.8)
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Checked against the code 2026-12-25: the negator walk already handled "nothing/no/not ... is waiting on you" but stopped at the first non-filler word, so the subject noun in "no questions are waiting on you" broke it. The suggested fix (require a literal '?' or ask verb) is not needed: the marker pass only runs on closings that already lack a '?', and the existing markers are the intended asks.
<!-- SECTION:NOTES:END -->
