---
id: TASK-476
title: >-
  queued-message-receipt: peer messages are counted as user messages, and the
  human-message lag path is unmeasured
status: To Do
assignee: []
created_date: '2026-12-19T23:20:00Z'
labels:
  - hooks
dependencies: []
priority: low
ordinal: 476000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Left over from TASK-467.

1. A peer message absorbed mid-turn with no prompt-submit firing of its own is still listed on the next prompt under the banner's "user message(s)" wording.
2. A human-typed message absorbed mid-turn may get its receipt only because its `remove` record lands after the hook fires (the lag TASK-467 closed for peers). Not measured: a silent firing leaves no transcript record. Establish which before changing the human path.
<!-- SECTION:DESCRIPTION:END -->
