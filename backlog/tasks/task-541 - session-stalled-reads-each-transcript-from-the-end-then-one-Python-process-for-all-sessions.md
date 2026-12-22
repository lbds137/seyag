---
id: TASK-541
title: >-
  session-stalled reads each transcript from the end; then one Python process
  for all sessions
status: To Do
assignee: []
created_date: '2026-12-22T20:13:00Z'
labels:
  - seyag
  - performance
dependencies: []
priority: high
ordinal: 541000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Reported by a machine-operations session on 2026-12-22, with measurements from its machine (not re-measured here). Lane B (bin/**).

Problem: one run costs about 9 s of CPU and 12 to 14 s of wall time; 10 s of it is in check_file (32 calls). Checked against origin/main: its loop (plugins/seyag/bin/session-stalled:110) runs json.loads on every line of the transcript and keeps only the last entry whose type is in CLAUDE_TYPES or AGY_TYPES.

Step 1: read blocks from the end and stop at the first line, going backwards, that parses to a dict with such a type. Everything after 'last' stays as it is. Reported: 150 Claude transcripts (1.6 GB) 17.74 s of CPU against 0.12 s, 1,539 agy transcripts (634 MB) 6.8 s against 0.66 s, the same entry in every file.

Step 2, smaller: one Python process for all sessions (32 starts took 2.9 s wall, 2.3 s CPU). Today each session's failure is contained: one bad transcript gives rc 2 for that session and the rest are still checked. Keep that, the exit codes and the --file form.

Notes for the build:
- The hooks' tail readers (hooks/lib/turn_scan.py load_records and others) read a fixed window from the end, so they can miss an entry longer than the window. This needs an unbounded backwards reader; put it in a shared lib if a second caller wants it.
- Split on the newline byte and decode whole lines, so a block edge never cuts a character.
- The reporter's prototype was a scratch file and is gone.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The result is the same as the full read when the last matching entry is longer than one block
- [ ] #2 A multi-byte character split across a block edge is read correctly
- [ ] #3 A half-written last line is skipped, as now
- [ ] #4 A file with no trailing newline, a file with no matching entry and an empty file each behave as now
- [ ] #5 CPU time before and after is measured on the same real transcripts and stated in the PR
<!-- AC:END -->
