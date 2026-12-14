---
id: TASK-31
title: 'bin SCRIPT_DIR resolution: readlink -f idiom vs raw dirname'
status: Done
assignee: []
created_date: '2026-11-19T18:03:00Z'
updated_date: '2026-12-14T08:39:28Z'
labels:
  - bin
dependencies: []
priority: low
ordinal: 31000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Class sweep during a review round (a stronger-model reviewer, 11-19): plugins/seyag/bin/shellcheck-gate needed readlink -f "${BASH_SOURCE[0]}" because a symlinked invocation resolves SCRIPT_DIR through the link and mis-derives the repo root (review finding 1 trigger D). Five bin scripts already use the readlink -f idiom (classifier-denials, claude-role, claude-usage, driver-clone, safe-worktree-clean); three derive SCRIPT_DIR with raw cd dirname and would mis-resolve under the same symlinked invocation: bin/lines-check:145, bin/pr-closeout:40, bin/pr-open:79. Unbroken in practice today: PATH access goes through the machine's bin wrappers that exec the real script by absolute path, so BASH_SOURCE is never a symlink. Trigger: next touch of any of the three scripts, or the next wrapper/symlink wiring change.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #747 (`26968a84`, cloud suite `b31-8c1bfc25fe-20261214T082503Z` 170/170 green, `claude[bot]` PASS `8c1bfc25`):
- `plugins/seyag/bin/lines-check`, `plugins/seyag/bin/pr-closeout`, and `plugins/seyag/bin/pr-open` now resolve `SCRIPT_DIR` / `BIN_DIR` / `PLUGIN_ROOT` via `readlink -f -- "${BASH_SOURCE[0]}"` (with fallback to `${BASH_SOURCE[0]}`) and `pwd -P`, matching every other script under `plugins/seyag/bin/`.
- Added chained-symlink probe cases in `tests/lines-check.probe.sh` (Case 17), `tests/pr-closeout.probe.sh` (Case 20), and `tests/pr-open.probe.sh` (Case 30a/30b); also folded `#503` lows 2–3 in `pr-open`.
<!-- SECTION:FINAL_SUMMARY:END -->
