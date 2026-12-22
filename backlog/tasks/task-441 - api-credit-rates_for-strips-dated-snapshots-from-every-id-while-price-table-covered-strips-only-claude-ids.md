---
id: TASK-441
title: >-
  api-credit rates_for strips dated snapshots from every id while price-table
  covered() strips only claude-* ids
status: Done
assignee: []
created_date: '2026-12-14T20:26:00Z'
labels:
  - bin
  - price-table
  - api-credit
dependencies: []
priority: low
type: bug
ordinal: 441000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Both docstrings say the two functions mirror each other ("keep the two normalization orders in sync"). They do not. `rates_for()` (`plugins/seyag/bin/api-credit`, around line 622) tries `re.sub(r"-\d{8}$", "", model)` for every id. `covered()` (`plugins/seyag/bin/price-table`) strips a dated snapshot only for `claude-*` and `anthropic/claude-*`. Its docstring says dated OR permaslugs such as `z-ai/glm-*-20260826` are deliberately not stripped, so that flagging one means a real row is missing.

Effect: for a non-Claude dated id, api-credit would price it from the undated row, while `--audit` flags it and CC (which matches non-built-in keys exactly, per its settings-reference docs) prices it at the fallback. Harmless today, by code-reading only: api-credit records only sessions on an anthropic.com host (`is_metered()`), whose ids are all `claude-*`. Found while reading both functions during TASK-407.

Fix: align `rates_for()` with `covered()`, so a non-Claude id gets no date strip. Add an api-credit probe row: a dated non-Claude id gets no rates, and a dated claude id still does.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 rates_for and covered apply the same normalization set; a probe row pins a dated non-Claude id unpriced and a dated Claude id priced
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`rates_for()` now strips a trailing date only for Claude ids, as `covered()` does. Row 8b pins a dated non-Claude id as unpriced and a dated Claude id as priced.
<!-- SECTION:FINAL_SUMMARY:END -->
