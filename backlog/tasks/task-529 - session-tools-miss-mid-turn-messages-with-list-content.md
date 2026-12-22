---
id: TASK-529
title: >-
  session-log and session-extract miss mid-turn messages whose content is a list
status: To Do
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
Both tools read a message sent during a running turn only from a `queue-operation` enqueue row with string content. When the message is a list of content blocks (an image with text, for example) the enqueue row has no content, and the text sits only in the `queued_command` attachment. Reported by lane A. Counted over three days of local logs: 94 of 246 `queued_command` attachments with a human origin had a list prompt, and 964 enqueue rows carried no content.

Not checked: how many of those 94 also appear as an ordinary user row, which the tools do read. Measure that first; the count sets the real loss. A fix must not count one message twice when it has both an enqueue row and an attachment, and must keep peer and task-notification attachments out of the owner's messages.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 a list-content mid-turn message shows up once in `session-log` and once in `session-extract`
- [ ] #2 a string-content message with both an enqueue row and an attachment still counts once
- [ ] #3 peer and task-notification attachments do not count as the owner's
<!-- AC:END -->
