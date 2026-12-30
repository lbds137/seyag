---
id: TASK-471
title: >-
  Direct-push guard for husky repos (repo-local core.hooksPath wins over the
  seyag dispatcher)
status: Done
assignee:
  - Seyag
created_date: '2026-12-19T18:48:00Z'
updated_date: '2026-12-29T09:20:32Z'
labels:
  - guard
  - hook
dependencies: []
priority: medium
ordinal: 471000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
TASK-292's direct-push check lives in git-hooks/pre-push, which a repo-local core.hooksPath (husky; the source project and machloket-server) bypasses. Add a small entry point those repos' own pre-push can call (python3 lib/prepush_direct.py with the same four args). seyag-git-hooks status already says the guard is not in force there (shipped in TASK-292); the entry point did not. Out of scope for the TASK-292 PR per the coordinator review 2026-12-19.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Added `seyag-git-hooks direct-push <remote> <url>` and shared runner `plugins/seyag/hooks/lib/prepush-direct.sh` (`_syg_load_config`, `_syg_direct_push_scan_default`, `_syg_run_direct_push`) used by both `plugins/seyag/git-hooks/pre-push` and `plugins/seyag/bin/seyag-git-hooks`. Updated `seyag-git-hooks status` to check `prepush_state.has_github_remote`, distinguish env vs `config.toml` for `SYG_DIRECT_PUSH=0`, and print the `direct-push` wiring command when inactive. Folded fresh-cache exemption skipping (`fresh_cached_rules` in `prepush_direct.py`) and simplified `range_commits`/`exempt` (`#792` (5)(6), `#793/#794` (1)(2)(3)). Verified via `tests/prepush-direct.probe.sh`, `tests/seyag-git-hooks.probe.sh`, `tests/git-hooks.probe.sh`, `shellcheck-gate`, and full cloud-test suite.
<!-- SECTION:FINAL_SUMMARY:END -->
