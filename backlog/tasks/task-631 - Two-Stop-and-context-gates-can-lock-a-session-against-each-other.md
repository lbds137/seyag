---
id: TASK-631
title: Two Stop and context gates can lock a session against each other
status: Merged
assignee: []
created_date: '2026-12-27T22:50:00Z'
updated_date: '2026-12-29T22:58:23Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 631000
merged_into: TASK-606
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Reported 2026-12-26 by the coordinating session; not reproduced here. (a) blocking-question-channel-check, on a lane with no Remote Control: a SendMessage earns credit only if it is the turn's last tool call or its text holds the closing question word for word (_same_question). A session that sends the ask, then notes the pending ask in its role file, then closes with the question reworded is blocked although the ask was delivered; it tries to send again and context-block-gate refuses SendMessage because context is full. (b) While stopped, context-block-gate allows only a write to a handoff path; with the role file near its cap, role-cap-guard refuses that write and the gate text never mentions the size limit, so a small model loops. Ideas: a delivered SendMessage stays valid when only role-file or tracking writes follow it; the stop text says that an already-sent ask needs one line and a stop; the context block lets through one SendMessage that the stop check demanded; the block text names the cap and the way out (shorten the handoff, or a second file the path glob allows). Related: TASK-451, 491, 587, 589.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-29: merged into TASK-606. All four ideas already shipped on main:
- TASK-606 (076b0258, 0.12.11): record-keeping credit after a delivered SendMessage, stop text telling the session an already-sent ask needs one line and a second stop, one-shot demanded-call allowance in context-block-gate, and size-refusal way-out wording in the armed text.
- TASK-650 (26a103eb, a0f45f9a): short-handoff wording plus optional SYG_CONTEXT_BLOCK_SIZE_HINT in context-block-gate and context-size-reminder, and task-list tools added to NEUTRAL_TOOLS in blocking-question-channel-check.
<!-- SECTION:NOTES:END -->
