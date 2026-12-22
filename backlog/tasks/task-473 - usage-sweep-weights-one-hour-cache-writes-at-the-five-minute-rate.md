---
id: TASK-473
title: >-
  usage-sweep weights one-hour cache writes at the five-minute rate
status: Done
assignee: []
created_date: '2026-12-19T21:16:16Z'
labels:
  - usage
dependencies: []
priority: low
ordinal: 473000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The sweep weights all cache_creation_input_tokens 1.25x. Published pricing is 2x for one-hour cache writes. Check whether session logs carry the per-duration split (usage.cache_creation) and how much of the window uses it before changing the weight.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Session logs do carry the split: over three days of transcripts on one machine, about 43% of all cache-write tokens were one-hour writes, nearly all in main loops (subagents write five-minute entries). `usage-sweep` now weighs `cache_creation.ephemeral_1h_input_tokens` 2x and the rest of the total 1.25x; a missing or malformed split keeps the old weight. The 5.6 Opus and Sonnet ids also get their 0.05x cache-read weight. Probe rows in `tests/usage-sweep.probe.sh`, red at base.
<!-- SECTION:FINAL_SUMMARY:END -->
