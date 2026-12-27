---
id: TASK-606
title: question check and context block can lock a session between them
status: Done
assignee: []
created_date: '2026-12-27T07:18:00Z'
labels:
  - hooks
dependencies: []
priority: high
type: bug
ordinal: 606000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
On a no-Remote-Control lane, a session that sent its ask, filed the pending-ask note and then closed with the question reworded was blocked, told to send again, and refused by the context block. The same stop state's handoff write can also be refused by another guard for size, which the gate's text did not mention.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A delivered SendMessage still credits when only record-keeping follows it
- [x] #2 The stop text says an ask already sent needs one line and a second stop
- [x] #3 The context gate lets the demanded call through once
- [x] #4 The armed text names the way out when the handoff write is refused for size
<!-- AC:END -->
