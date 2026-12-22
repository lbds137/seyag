---
id: TASK-446
title: >-
  price-table --audit counts placeholder model ids from scratch probe
  transcripts as uncovered
status: Done
assignee: []
created_date: '2026-12-14T22:10:00Z'
labels:
  - bin
  - price-table
dependencies: []
priority: low
type: bug
ordinal: 446000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Reported by a peer session after TASK-407: with PRICE_TABLE_LOCAL_TAGS set, `price-table --audit` drops from 11 uncovered ids to 3, and all 3 are placeholder model ids written by probe sessions run from scratch directories (project dirs shaped `-tmp-*-scratchpad-*`), not served models. They keep the audit at rc 1, so it cannot act as a clean gate. Also reported: a 30-day audit takes over 2 minutes on that machine (unverified here).

Candidate fixes: skip transcripts under scratch-shaped project dirs (configurable pattern), or an allowlist knob of ignored placeholder ids.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Placeholder ids from scratch probe transcripts no longer count as uncovered (via a configurable skip or allowlist), with probe rows for both a skipped and a still-counted id
- [x] #2 The 30-day audit runtime measured; if over a minute, a follow-up filed or the scan sped up
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`PRICE_TABLE_AUDIT_SKIP` takes `dir:GLOB` and `id:GLOB` entries and the audit's last line names what was left out. The 30-day audit went from 5m10s to 49s on the same machine and corpus (block reads, a byte regex that picks candidate lines, three processes over 64 MB) and reported the same uncovered ids as before, minus the two 5.6 ids that now have rows. Also here: `claude-opus-5-6` and `claude-sonnet-5-6` rows, OpenRouter rows re-synced, and the six review lows of the kept-rows change.
<!-- SECTION:FINAL_SUMMARY:END -->
