---
id: TASK-519
title: >-
  api-credit: split the usage-report and provider-spend code into a sibling
  module
status: Done
assignee: []
created_date: '2026-12-21T15:45:00Z'
labels:
  - seyag
  - bin
dependencies: []
priority: medium
type: chore
ordinal: 519000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`plugins/seyag/bin/api-credit` is 2620 lines against the homes-check limit of 1500. TASK-518 raised its ceiling once, from 2400 to 2700, to fit the hourly usage-report path (`parse_usage_page`, `fetch_usage_report`, `usage_today_spend`, `_today_usage` and their cache and lock helpers, about 330 lines). The `why` on that row names this task as the split.

Move the provider-facing code (cost_report and usage_report parsing, fetch, cache, lock, admin-key resolution) into a module under `plugins/seyag/lib/`, imported the way `price-table` imports `config_env` (the bin runs `python3 -I -B`, so the import needs the explicit path insert). Keep the probe's loopback-mock phases green unchanged. The ceiling drops with the split.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 the split lowers the homes.toml ceiling for `bin/api-credit` to the new line count (the file may stay over 1500; a file under it loses its row)
- [x] #2 `tests/api-credit.probe.sh` passes with no phase edited except import-path pins
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`bin/api-credit` went from 2620 to 1731 lines and its ceiling from 2700 to 1800. The code moved into two modules, not one, because the bin and the provider code both need the pricing helpers: `lib/credit_common.py` (time, money, pricing) and `lib/credit_provider.py` (Admin API reports, cache, lock, admin key). Every moved definition is unchanged except `price_command`, which now finds `bin/price-table` from `lib/`, and the docstring of `price_source_paths`, which names that file by its new relation. The size limit in `.github/homes.toml` covers `plugins/seyag/lib/**` too, so moved code stays measured. No existing probe phase changed beyond the import-path pin; two rows are new (the modules load on the fast paths, and a symlinked bin works).
<!-- SECTION:FINAL_SUMMARY:END -->
