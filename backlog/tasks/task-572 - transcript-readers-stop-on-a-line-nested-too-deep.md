---
id: TASK-572
title: Transcript readers stop on a line nested too deep
status: To Do
assignee: []
created_date: '2026-12-24T00:12:00Z'
labels:
  - usage
dependencies: []
priority: medium
ordinal: 572000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`json.loads` raises `RecursionError` on text nested too deep, and that is not a `ValueError`. #927 fixes it for session-log, session-context, session-stalled and agy_discovery. These readers parse transcript lines too and still catch only `ValueError` (read in the code, no run shown yet), so one such line would end the whole run:

- `bin/driver-busy-hours` lines 126, 156, 184
- `bin/usage-sweep` line 763 (201 reads a meter log)
- `bin/relay-ruling` line 409
- `bin/context-audit` line 191
- `bin/classifier-denials` line 66
- `bin/chrome-loss-scan` lines 78, 110
- `lib/week_burn.py` line 96
- `bin/zai-usage` line 115
- `bin/api-credit` lines 488, 604

Notes for the build:
- #927 adds `load_json` to `lib/session_common.py`, next to transcript code most of these do not import. A small JSON helper of its own is the better home for this many readers.
- How deep is too deep follows the stack size: 100,000 brackets are refused with 8 MB and parsed with 16 MB. A probe row pins `ulimit -Ss 8192`.
- With a larger stack the line parses, and a field of the wrong type is the next thing to fail. Check each reader for `.get` on a value that may not be an object.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Each reader above skips such a line and still counts the good lines around it, with a row that was red first
- [ ] #2 The readers that report skipped lines count it there
<!-- AC:END -->
