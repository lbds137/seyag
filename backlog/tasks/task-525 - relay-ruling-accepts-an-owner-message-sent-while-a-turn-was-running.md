---
id: TASK-525
title: >-
  relay-ruling: accept an owner message sent while a turn was running
status: Done
assignee: []
created_date: '2026-12-21T23:21:00Z'
labels:
  - seyag
  - bin
  - relay
dependencies: []
priority: medium
type: bug
ordinal: 525000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Report from a peer session. A message the owner sends while a turn is running ("The user sent a new message while you were working: ...") is stored in the session JSONL as a mid-turn attachment, not as a user turn. `relay-ruling --quote` exits 3 ("the quote is not in one of the owner's turns") for such a quote, even minutes later; a `grep -c` of the JSONL finds the text many times, so the text is there and the lookup does not read that record shape. Effect: a mid-turn owner clarification cannot be relayed through the tool.

Read mid-turn user messages as owner turns when matching a quote. First read the real record shape in a session JSONL (the attachment's type and the field that holds the text) before writing the matcher, and keep a record that merely quotes the owner (tool output, a subagent hand-back) from counting as an owner turn.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A quote taken from a mid-turn owner message is accepted by `relay-ruling --quote` (probe row built from a fixture JSONL in the real record shape)
- [x] #2 A quote that only appears in tool output or a subagent hand-back is still refused (probe row)
- [x] #3 Existing relay-ruling probe rows still pass
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in 0.3.365 (#831). The string form of a mid-turn message was already read; the list-of-content-blocks form was not, and now is. A task notification, a subagent hand-back and a tool result with the same text are still refused (probe rows). The list form is stamped with its delivery time, because its queue record carries no text.
<!-- SECTION:FINAL_SUMMARY:END -->
