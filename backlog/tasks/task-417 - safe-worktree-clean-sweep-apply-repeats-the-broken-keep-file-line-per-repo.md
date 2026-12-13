---
id: TASK-417
title: 'safe-worktree-clean: sweep --apply repeats the broken keep-file line per repo'
status: Done
assignee:
  - seyag-b
created_date: '2026-12-13T10:40:00Z'
updated_date: '2026-12-13T16:04:01Z'
labels:
  - bin
  - lane-b
dependencies: []
priority: low
type: bug
ordinal: 417000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
PR #706 review low 4 (TASK-416 scope gap). The multi-repo sweep parent's early paths run before `keep_load`, and each child repo run loads the keep file itself, so a sweep `--apply` with a broken keep file prints the keep-file line once per child repo instead of once. Output before and after #706 is identical; nothing is removed wrongly (each child still refuses on the broken keep file).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A sweep `--apply` (and `--locks-apply`) with a broken keep file prints the keep-file line exactly once
- [x] #2 A probe row pins the once-per-sweep count
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #709 (merged 2026-12-13, commit `ef0eaabf`): hoisted `keep_load` above the multi-repo sweep loop and added a parent-level fail-closed exit 2 for sweep apply modes (`--apply`, `--apply-eligible`, `--apply-hold`, `--locks-apply`) before spawning children; folded #706 lows 1–2 (header `no timeout`/exit 137 wording and wrap) and #683 lows 2 & 6 (header wording + K10 valid-keep `--apply-eligible` + K8b sweep malformed-keep probe covering all four apply modes).
<!-- SECTION:FINAL_SUMMARY:END -->
