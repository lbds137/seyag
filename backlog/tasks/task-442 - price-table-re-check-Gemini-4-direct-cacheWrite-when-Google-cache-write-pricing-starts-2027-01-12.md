---
id: TASK-442
title: >-
  price-table: re-check Gemini 4 direct cacheWrite when Google's cache-write
  pricing starts (2027-01-12)
status: To Do
assignee: []
created_date: '2026-12-14T20:37:00Z'
labels:
  - bin
  - price-table
dependencies: []
priority: low
ordinal: 442000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Deferred, with a dated trigger. TASK-407 added the direct Gemini 4 rows (`gemini-4-carbon`, `gemini-4-hydrogen`, `gemini-4-neon`) in `plugins/seyag/bin/price-table`. They set cacheWrite to the input rate, because on 2026-12-14 Google's AI Studio pricing page listed implicit context caching with no separate write charge. The same page announces that cache writes on every Gemini 4 model cost 1.25x the base input rate from 2027-01-12, with a 0.05x read rate and a 5-minute minimum TTL.

Promote on or after 2027-01-12: re-read the page, update the three direct rows' cacheWrite (and cacheRead if the 0.05x rate differs from the table), then re-run `price-table --sync` for the OR `google/gemini-4-*` rows. The code comment above the direct rows points here.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The three direct gemini-4 rows carry the post-2027-01-12 rates, with the page re-read on that date cited in the commit
<!-- AC:END -->
