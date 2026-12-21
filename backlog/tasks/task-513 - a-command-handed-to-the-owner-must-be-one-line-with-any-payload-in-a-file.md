---
id: TASK-513
title: >-
  a ready command handed to the owner must be one line, with any payload in a
  file: enforce it
status: To Do
assignee: []
created_date: '2026-12-21T01:25:00Z'
labels:
  - hook
  - owner-experience
dependencies: []
priority: medium
ordinal: 513000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Requested by the Deck session (12-20): the core rules already say a command handed to the owner is one short line with payloads in a file, but nothing enforces it, and a multi-line paste failed today. Build a Stop-time check (own toggle, opt-in profile first, message Deck before it is default-on): in the final message, a fenced block that is introduced as something for the owner to run (a `!` line, or text such as "run this") and has more than one command line, or contains a heredoc, is flagged with the fix (write the payload to a file, hand a one-line command that reads it). Design questions: how to tell a command meant for the owner from an example or output block (marker words plus a fence language of bash/sh; err toward not blocking); a multi-line block of code that is output, not a command, must pass. Probe: replay over local logs (`tests/replay-stop-hook.sh <hook> --since 7`), sample the blocks, and include a true-catch row (multi-line paste handed to the owner) and a pass row (a quoted log excerpt).
<!-- SECTION:DESCRIPTION:END -->
