---
id: TASK-393
title: 'statusline: interrupted cache write can leave a *.tmp.PID file behind'
status: Done
assignee:
  - Seyag B
created_date: '2026-12-09T00:00:00Z'
updated_date: '2026-12-14T02:43:57Z'
labels:
  - statusline
dependencies: []
priority: low
ordinal: 393000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Filed from a the coordinator session (11-28) and re-filed 12-09 by the Seyag session.

Code-reading suggests (not runtime-confirmed): `plugins/seyag/bin/statusline` writes cache files through a temp name `"$cache.tmp.$$"` (line 422, and the same pattern for the OpenRouter cache near line 519 and the usage cache near line 617). Cleanup `rm -f "$tmp"` runs only on the failure branch of each write. If the process is killed between creating the temp file and the `mv`, nothing removes it, so `*.tmp.PID` files can accumulate in the cache directory.

Not checked yet: whether the failure is reachable in practice (the statusline is short-lived, so a kill mid-write may be rare) and how many files a long-running machine accumulates. First step is to count leftover `*.tmp.*` files in the real cache directory and to reproduce a kill between write and `mv`.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A probe kills the statusline between temp create and mv, and the leftover file is observed (or the path is shown unreachable)
- [x] #2 Interrupted writes leave no *.tmp.* file behind, or the cache directory is swept of them on the next run
- [x] #3 Probe rows pin both the success path and the interrupted path
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #733 (`dae8d50d`, cloud suite `b393-a7b621d34a-20261214T022947Z` green & recorded, `claude[bot]` PASS `a7b621d3`): added subshell-scoped `EXIT`/`TERM`/`INT`/`HUP` cleanup traps (`_syg_tmp_cleanup`, `_syg_bg_fetch_cache`) across all three `*.tmp.*` write sites in `plugins/seyag/bin/statusline` (`credit_balance_json`, OpenRouter credits, OAuth usage) while `sweep_writer_litter` (>60m, `TASK-408`) reaps uncatchable `SIGKILL` residue. Added Section 62 (`62a`–`62f`) in `tests/statusline.probe.sh` pinning success paths, `SIGTERM` between temp create and `mv` on all three sites, and `SIGKILL` leftover observation + janitor sweep. Folded `#712` lows 1–2 and `#700` low 3 (`tests/zai-usage.probe.sh` Case 10).
<!-- SECTION:FINAL_SUMMARY:END -->
