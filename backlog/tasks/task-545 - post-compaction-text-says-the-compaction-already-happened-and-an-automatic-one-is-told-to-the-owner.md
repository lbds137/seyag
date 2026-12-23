---
id: TASK-545
title: >-
  post-compaction text says the compaction already happened, and an automatic
  one is told to the owner
status: Done
assignee: []
created_date: '2026-12-23T01:59:57Z'
updated_date: '2026-12-23T02:58:55Z'
labels:
  - hooks
dependencies: []
priority: high
ordinal: 545000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner request, 2026-12-22. A session compacted automatically, and its first reply then advised compacting, because the summary carried the old advice over and the SessionStart text for `source=compact` never says a compaction just ran. The owner compacted again for nothing.

Wanted:
- The first line of the post-compact text says the session was compacted just now, with the time and `auto` or `manual`, and that any earlier suggestion or plan to compact is done.
- After an automatic compaction the owner is told: by a line the harness shows, and by one short sentence in the first reply. After a manual one the reply says nothing about it.

Measured on Claude Code 2.1.356 with real compactions, one manual and one automatic:
- The `compact_boundary` row is not in the transcript yet when the SessionStart hook runs, and SessionStart input carries no trigger.
- PreCompact input carries `trigger` (`manual` or `auto`) and runs before SessionStart. It can also fire with no compaction following.
- A SessionStart hook's `systemMessage` is emitted as an informational notice.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-22, closed with #877 (7d2a1a07), released in 0.7.0. Checked with real compactions in interactive sessions on 2.1.356: one automatic, one manual, and two automatic ones between tool calls. In the last case the sentence sits in mid-turn text, not in the closing message. Not checked: how the notice looks in the phone and web clients.
<!-- SECTION:NOTES:END -->
