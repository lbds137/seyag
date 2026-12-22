---
id: TASK-506
title: relay-ruling rejects a quote taken from an owner message delivered mid-turn
status: Done
assignee: []
created_date: '2026-12-20T23:55:00Z'
labels:
  - bug
dependencies: []
priority: low
ordinal: 506000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`relay-ruling` looks for the quoted words in the session transcript's user turns. An owner message the harness delivered while a turn was running is in the transcript, but as a queued-input record and not as a user turn, so the quote is not found: it exits 3 and the relay goes out without its ruling block (reported by the machine's management session, 2026-12-20).

Fix direction: also accept the harness's queued mid-turn input records as a source of quotes. First read a real transcript to see the record's exact shape (find one with `session-log grep`), then add a probe case with a fixture record of that shape: found in a mid-turn record, still not found in an assistant turn or a tool result (the existing not-found rows must stay red for those).
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Duplicate of TASK-525, shipped in 0.3.365 (#831): `relay-ruling` reads an owner message delivered mid-turn whether its prompt is stored as a string or as a list of content blocks.
<!-- SECTION:FINAL_SUMMARY:END -->
