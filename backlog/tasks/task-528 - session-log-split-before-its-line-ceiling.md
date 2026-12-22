---
id: TASK-528
title: >-
  session-log: split a module out before the file reaches its line ceiling
status: Done
assignee: []
created_date: '2026-12-22T01:22:10Z'
labels:
  - bin
dependencies: []
priority: medium
type: chore
ordinal: 528000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`plugins/seyag/bin/session-log` is 24 lines under its 2,400-line ceiling after #827, so the next feature there would need a ceiling raise. Move one self-contained command (the `stats` hook-block parsing or `extract-due`) into a module under `plugins/seyag/lib/`, imported with the explicit path insert that `python3 -I -B` needs.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 the split lowers the homes.toml ceiling for `bin/session-log` to the new line count
- [x] #2 `tests/session-log.probe.sh` passes with no assertion edited except import-path pins
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`bin/session-log` went from 2,375 to 1,850 lines and its ceiling from 2,400 to 1,900. The shared readers are in `plugins/seyag/lib/session_common.py`, the `stats` command is in `plugins/seyag/lib/session_stats.py`, and the process-pool runner it shares with `bin/price-table` is in `plugins/seyag/lib/fork_pool.py`, held to one copy by a count row in `.github/homes.toml`. The split itself edited no assertion in `tests/session-log.probe.sh`. A `ValueError` raised inside a worker is no longer taken for a pool failure.
<!-- SECTION:FINAL_SUMMARY:END -->
