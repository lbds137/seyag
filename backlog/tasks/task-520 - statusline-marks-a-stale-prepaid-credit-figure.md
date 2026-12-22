---
id: TASK-520
title: >-
  statusline: mark a stale prepaid-credit figure with an age word
status: Done
assignee: []
created_date: '2026-12-21T17:50:00Z'
labels:
  - seyag
  - bin
dependencies: []
priority: medium
type: enhancement
ordinal: 520000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Request from a downstream consumer. The credit figure in `bin/statusline` comes from `api-credit statusline --json`. The statusline's own cache is under 60 s, but the data behind the figure can be much older (the provider usage report is hourly, so the current hour is missing and the estimate drifts between calibrations), and the line never says how old it is. When the figure's data is older than a threshold (default 30 min, a knob), print an age word beside it (for example "as of 14:10"); nothing else in the line changes. Reader rule: every time value carries a word. Source note: code-reading only, not runtime-confirmed; probe a keyless and a keyed render.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A credit figure whose data is older than the threshold renders an age-worded time beside it; a fresher figure renders unchanged
- [x] #2 Probe rows cover a keyless and a keyed render, fresh and stale
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
The credit figure gains a gray `as of HH:MM` when its data is older than `SYG_STATUSLINE_CREDIT_STALE_MIN` minutes (default 30, `0` off): weekday form when not today, `MM-DD HH:MM` past six days. A ledger estimate ages by the ledger file's mtime, a stale-served provider sum by `provider_fetched_at`, a fresh provider sum carries no word. Rows in `tests/statusline.probe.sh` cover keyless and keyed, fresh and stale. Known bound: the ledger mtime moves only when spend is recorded, so an idle key shows an old word on a figure that is still complete. Shipped in 0.3.364 (#824).
<!-- SECTION:FINAL_SUMMARY:END -->
