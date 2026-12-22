---
id: TASK-532
title: >-
  queued-message-receipt: a mid-turn message with list content never gets a
  receipt
status: Done
assignee: []
created_date: '2026-12-22T03:48:26Z'
labels:
  - hooks
dependencies: []
priority: medium
type: bug
ordinal: 532000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`plugins/seyag/hooks/queued-message-receipt.sh` reads a mid-turn message's text from its `queue-operation` rows only. When the message is a list of content blocks, the enqueue row has no content, so its `dequeue` or `remove` is marked `skip` and the reply is never asked to acknowledge it. The text is in the `queued_command` attachment (`attachment.origin.kind` "human", `attachment.prompt` a list).

Counted over three days of local logs: 97 list messages with text against 153 string ones, so about two in five of the owner's mid-turn messages. The attachment's timestamp matches its contentless enqueue row's, which is how the two can be paired. Related: TASK-435 (a contentless `remove`) and TASK-476 (peer messages counted as the user's).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 a delivered list-content message from the owner is listed once, with its text as the preview
- [ ] #2 a string message with both an enqueue row and an attachment is still listed once
- [ ] #3 a peer or task-notification attachment is not listed as the owner's
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Obsolete: the premise was wrong, and no code changed. The enqueue row of a list message has no content, but its delivery row (`operation: "remove"`, reason `absorbed_mid_turn`) carries the full text, and the hook reports from that row. Checked over three days of local logs: all 105 list messages with text had a `remove` row holding exactly that text. The hook, run on that row shape, lists the message once. The acceptance criteria are left unticked because nothing was built for them.
<!-- SECTION:FINAL_SUMMARY:END -->
