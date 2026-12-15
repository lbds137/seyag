---
id: TASK-448
title: >-
  api-credit: serve the newest cached provider record, stale-marked, when the
  fetch lock is held
status: To Do
assignee: []
created_date: '2026-12-15T22:05:00Z'
labels:
  - bin
  - api-credit
  - lane-b
dependencies: []
priority: medium
type: enhancement
ordinal: 448000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Relayed by Deck from DP TASK-850 step 3 (inbox `seyag-inbox-2026-12-15.md`); hardening, not a blocker. `plugins/seyag/bin/api-credit`: a caller that finds the provider-fetch lock held gets `provider_spend` = None on the non-blocking flock, and `with_provider` then returns source `ledger` with `estimate` true. Two callers in the same instant therefore see different figures (one provider, one labelled estimate), so any display polling it flips between the two. LIVE_TTL (300 s) is the cache window.

Ask: when the lock is held, serve the newest cached provider record for the window even past LIVE_TTL, marked `provider_stale: true` with its `fetched_at`; fall back to the ledger only when no provider record exists. Optional: a short bounded wait on the lock (configurable, default 0, keeping today's "not a queue" behaviour) before the fallback. The same applies to a fresh cached failed record (`{"failed": true}`): with an older good record present, prefer it, stale-marked, over the ledger.

DP-side caller (`lane-meters`) is already fixed (serialized calls, holds the last provider reading); this hardens the other callers. Backlog grep 2026-12-15 (provider_stale, LIVE_TTL, fetch lock, api-credit titles) found no existing task. Lane B (`bin/**`); adjacent: TASK-286, TASK-392, TASK-441.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Lock held plus an expired good provider record: the record is served with `provider_stale: true` and its `fetched_at`; no ledger fallback
- [ ] #2 Lock held with no provider record: ledger estimate, as today
- [ ] #3 A fresh cached failed record with an older good record present serves the good record, stale-marked
- [ ] #4 Optional bounded lock wait knob, default 0, listed in the config reference (`bash tests/config-reference.probe.sh`)
- [ ] #5 Probe rows for each case in the api-credit probe, red-first
<!-- AC:END -->
