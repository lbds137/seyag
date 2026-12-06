---
id: TASK-355
title: >-
  session-context / session-stalled: extract shared agy discovery helpers into
  plugins/seyag/lib/
status: To Do
assignee: []
created_date: '2026-12-06T05:28:00Z'
labels:
  - bin
  - tests
dependencies: []
priority: low
ordinal: 355000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
PR #590 (79571145) added native Antigravity (agy) session discovery to both plugins/seyag/bin/session-context and plugins/seyag/bin/session-stalled, duplicating ~170-250 lines of presence-lock, /proc inspection, SQLite summary DB, and workspace URI helpers (load_proc_locks, inspect_proc, open_agy_db, cwd_of_uris, folder_of, and discovery glue) across plugins/seyag/bin/session-context (lines 227-387+) and plugins/seyag/bin/session-stalled (lines 366-525+).

Extract the shared agy discovery logic into a single Python helper module under plugins/seyag/lib/ imported by both bins. Fold related PR #590 review follow-ups as appropriate (for example, flock(LOCK_SH|LOCK_NB) fallback when /proc/locks has no matching (st_dev, st_ino) entry under btrfs/overlay/PID namespaces, re.finditer for Resets in duration parsing, and derive_status recency / ask_question call-ID refinement).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Shared agy presence-lock, process inspection, SQLite summary DB, and workspace URI helpers live in one module under plugins/seyag/lib/ imported by both bin/session-context and bin/session-stalled
- [ ] #2 tests/session-context.probe.sh and tests/session-stalled.probe.sh pass with no behavioral regression
<!-- AC:END -->
