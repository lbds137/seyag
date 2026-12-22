---
id: TASK-529
title: >-
  session-log and session-extract miss mid-turn messages whose content is a list
status: Done
assignee: []
created_date: '2026-12-22T01:22:10Z'
labels:
  - bin
  - mining
dependencies:
  - TASK-528
priority: medium
type: bug
ordinal: 529000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Both tools read a message sent during a running turn only from a `queue-operation` enqueue row with string content. When the message is a list of content blocks (an image with text, for example) the enqueue row has no content; the text is in the `queued_command` attachment and in the later `remove` row, which neither tool reads. Reported by lane A. Counted over three days of local logs: 94 of 246 `queued_command` attachments with a human origin had a list prompt, and 964 enqueue rows carried no content.

Measured before the fix, on a later three-day window: 103 human list prompts, 97 of them with text; none had an enqueue row carrying the text and none was repeated as a user row, so all 97 were lost to both tools. A fix must not count one message twice when it has both an enqueue row and an attachment, and must keep peer and task-notification attachments out of the owner's messages.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 a list-content mid-turn message shows up once in `session-log` and once in `session-extract`
- [x] #2 a string-content message with both an enqueue row and an attachment still counts once
- [x] #3 peer and task-notification attachments do not count as the owner's
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`queued_list_enqueue` in `plugins/seyag/lib/session_common.py` turns a human `queued_command` attachment with a list prompt into the enqueue form that `session-log` already reads; `session-extract` applies the same conditions in its mid-turn pass. An image-only message has no text and is not shown. Rows in both probes cover a list message shown once, a string message with both rows shown once, and peer and task-notification attachments left out. `bin/relay-ruling` and the receipt hook read these rows too and are unchanged; the hook already reports these messages from their `remove` row (TASK-532).
<!-- SECTION:FINAL_SUMMARY:END -->
