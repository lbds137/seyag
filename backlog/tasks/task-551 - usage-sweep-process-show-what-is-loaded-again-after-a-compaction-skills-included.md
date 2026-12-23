---
id: TASK-551
title: >-
  usage-sweep --process: show what is loaded again after a compaction, skills included
status: To Do
assignee: []
created_date: '2026-12-23T07:22:00Z'
labels:
  - usage
dependencies: []
priority: low
type: feature
ordinal: 551000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`usage-sweep --process` gives the context right after a compaction as one number. What it is made of decides the fix: instruction files are cut by moving rules to skills or path-scoped rules, while re-attached skill bodies grow with every skill the session invokes and only `/clear` removes them.

Estimates from character counts in one session's last compaction: about 41k tokens of instructions, 26k of skills invoked earlier, 16k of skill listing and 13k of nested memory.

Ask: split the "new" median into instructions, re-attached skills, skill listing, memory and the rest, from the attachment lines that follow a compaction.

Two traps found while measuring by hand: an attachment line stores its text twice, so raw line sizes read about double; and the log holds characters, not tokens, so the split is an estimate and must say so.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A fixture with one attachment of each kind gives the hand-counted split, labelled as an estimate
- [ ] #2 The parts and the rest add up to the measured context of the first call after the compaction
<!-- AC:END -->
