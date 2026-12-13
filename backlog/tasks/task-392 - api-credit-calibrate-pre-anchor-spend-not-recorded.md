---
id: TASK-392
title: 'api-credit calibrate: warn on non-zero pre_anchor_day_usd and mark provider balance est'
status: Done
assignee: []
created_date: '2026-12-09T00:00:00Z'
labels:
  - api-credit
dependencies: []
priority: medium
ordinal: 392000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Originally raised 2026-11-28 and re-filed 2026-12-09; re-grounded 2026-12-13 against the original incident before coding.

Context: `plugins/seyag/bin/api-credit` queries whole-UTC-day provider `cost_report` buckets, so `anchored_balance()` subtracts the local ledger's `pre_anchor_day_usd` from the anchor day's provider bucket. When the local ledger under- or over-prices relative to the provider (observed 2026-11-21: ledger `$40.28` vs provider `$46.82`, local pre-anchor `$3.19`, causing a permanent `-$2.89` drift), `anchored_balance()` still reported `"estimate": false` (no `est` suffix), and `calibrate` gave no warning when `pre_anchor_day_usd > 0`.

Owner ruling (2026-12-13): warn on stderr (exit 0) in `calibrate` whenever `pre_anchor_day_usd > 0`, and mark anchored provider balances `estimate: true` (`provider_anchor_pre: true`, basis naming `pre-anchor <day>`) until re-anchored on a UTC day with `$0` prior spend.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A fixture with non-zero pre-anchor spend on an underpriced ledger day vs a provider bucket reproduces the drift shape, warns on `calibrate` stderr (exit 0), and marks provider `estimate: true` / `provider_anchor_pre: true` with `pre-anchor <day>` in the basis
- [x] #2 A zero pre-anchor spend (`$0.00`) control on the same provider day is silent on stderr and stays exact (`estimate: false`, `provider_anchor_pre: false`, no `est`)
- [x] #3 The `api-credit` usage text describes how `pre_anchor_day_usd` is applied, the stderr warning, and `provider_anchor_pre`
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-13 (PR #718, merged `acc4dc6e`, `claude-review` PASS `a00070b8`, cloud `b392-a00070b834-20261213T203125Z` green `167/167` tree `4dba8f4bcf`):
- `plugins/seyag/bin/api-credit`: `calibrate()` emits a stderr warning (exit 0, stdout unchanged) when `pre > EPS`; `anchored_balance()` sets `provider_anchor_pre: True` and folds it into `estimate` whenever non-zero `pre_anchor_day_usd` is subtracted from the anchor day's provider bucket (`pre == 0` stays exact `estimate: false`); `main()` adds `pre-anchor <YYYY-MM-DD>` to the provider basis's `from the ledger` list; module and `anchored_balance()` docstrings updated.
- `tests/api-credit.probe.sh`: updated cases `20`, `20b`, `23`, `37`, `38`, `39`, added `phase_101` (`42a` non-zero pre-anchor spend + `42b` zero-pre control), and folded two `#555` carried lows (`cache_ident()` extracts `_CACHE_ID_KEY` from `bin/api-credit`; `phase_26b` seeds real pre-HMAC `sha256("fixture-admin-key")`).
- Review lows (sub-cent `$0.00` formatting/threshold alignment and `day > as_of` boundary probe) logged in `.claude/dispatch/b-carried-lows.md`.
<!-- SECTION:NOTES:END -->
