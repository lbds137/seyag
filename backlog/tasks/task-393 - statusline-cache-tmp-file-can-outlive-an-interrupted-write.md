---
id: TASK-393
title: 'statusline: interrupted cache write can leave a *.tmp.PID file behind'
status: To Do
assignee: []
created_date: '2026-12-09T00:00:00Z'
labels:
  - statusline
dependencies: []
priority: low
ordinal: 393000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Filed from a Deck session (11-28) and re-filed 12-09 by the Seyag session.

Code-reading suggests (not runtime-confirmed): `plugins/seyag/bin/statusline` writes cache files through a temp name `"$cache.tmp.$$"` (line 422, and the same pattern for the OpenRouter cache near line 519 and the usage cache near line 617). Cleanup `rm -f "$tmp"` runs only on the failure branch of each write. If the process is killed between creating the temp file and the `mv`, nothing removes it, so `*.tmp.PID` files can accumulate in the cache directory.

Not checked yet: whether the failure is reachable in practice (the statusline is short-lived, so a kill mid-write may be rare) and how many files a long-running machine accumulates. First step is to count leftover `*.tmp.*` files in the real cache directory and to reproduce a kill between write and `mv`.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A probe kills the statusline between temp create and mv, and the leftover file is observed (or the path is shown unreachable)
- [ ] #2 Interrupted writes leave no *.tmp.* file behind, or the cache directory is swept of them on the next run
- [ ] #3 Probe rows pin both the success path and the interrupted path
<!-- AC:END -->
