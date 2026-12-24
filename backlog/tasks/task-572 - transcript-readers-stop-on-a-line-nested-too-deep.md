---
id: TASK-572
title: Transcript readers stop on a line nested too deep
status: Done
assignee: []
created_date: '2026-12-24T00:12:00Z'
updated_date: '2026-12-24T00:50:00Z'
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
- [x] #1 Each reader above skips such a line and still counts the good lines around it, with a row that was red first
- [x] #2 The readers that report skipped lines count it there
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Done in #930. Every reader listed here, and two more spots in the same files (the readings log in `usage-sweep`, the questions string in `relay-ruling`), now catches `RecursionError` beside `ValueError`, so the line is skipped and counted as any broken line is. Each has a row that failed first, with the stack pinned at 8 MB.

No shared helper: one `except` per site is smaller than a new module.

Not covered: `bin/price-table` and the hooks, which the review of #930 named. They are TASK-573.

Only `zai-usage` used fields without checking their type; it now reads wrong-typed ones as empty or 0. `driver-busy-hours` also skips a workspace URI that `urlparse` refuses.
<!-- SECTION:FINAL_SUMMARY:END -->
