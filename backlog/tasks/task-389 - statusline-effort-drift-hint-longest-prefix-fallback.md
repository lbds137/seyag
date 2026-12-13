---
id: TASK-389
title: 'statusline: effort-drift hint matches a model by longest prefix; match exact canonical/variants only'
status: Done
assignee: []
created_date: '2026-12-09T00:00:00Z'
labels:
  - statusline
dependencies: []
priority: medium
ordinal: 389000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
User-visible. `plugins/seyag/bin/statusline` (effort-drift hint, about lines 335-345) falls back to the longest `modelSettings` key that is a prefix of the live model id when there is no exact match. A key can therefore match an unrelated model family or a stale variant, and the hint reports drift that is not real. The fallback should match only the exact canonical id or its declared variants (suffixes such as `[1m]` are the case it was written for; keep that one), not any prefix.

Filed 12-09 from a Seyag session per the owner's decision. Not to be implemented before the GPU-only restriction lifts (z.ai or later).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A model id with an exact key or a declared variant (including a `[1m]`-style suffix) resolves to that key's effortLevel
- [x] #2 A model id that only shares a prefix with a key (e.g. `glm-5.3-flash-x` against key `glm-5.3`) gets no drift intent from that key
- [x] #3 Probe rows pin both cases
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #712 (`0f1486fe`, 2026-12-13; claude-review PASS `5ffc737e`, cloud run `b389-5ffc737e8c-20261213T174128Z` green): replaced the `startswith` longest-prefix fallback in `plugins/seyag/bin/statusline` with a single-pass `jq` lookup over exact key and declared variant suffixes (`[...]` bracket tags and letter-initial `:variant` routing tags), pinned by 7 new rows in `tests/statusline.probe.sh`. Also folded PR #700 statusline carried lows (1) and (2).
<!-- SECTION:FINAL_SUMMARY:END -->
