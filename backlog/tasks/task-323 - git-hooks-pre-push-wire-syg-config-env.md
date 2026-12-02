---
id: TASK-323
title: >-
  git-hooks/pre-push: wire syg_config_env so config-set SYG_PRIVATE_TERMS_FILE
  reaches terminal pushes
status: In Progress
assignee:
  - Seyag
created_date: '2026-12-02T12:24:00Z'
updated_date: '2026-12-02T16:32:00Z'
labels:
  - git-hooks
  - lane-a
dependencies: []
priority: medium
ordinal: 323000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Split from TASK-42 (PR #536 wired all 15 remaining `scope=user`-reading bash bins under `plugins/seyag/bin/`, including `bin/seyag-git-hooks`). `plugins/seyag/git-hooks/pre-push` lives outside `bin/**` (Lane A) and still reads `SYG_PRIVATE_TERMS_FILE` (line 127) and `SYG_PRIVATE_TERMS_MATCH_SECONDS` (via `prepush_scan.py`) without calling `syg_config_env`, so a user `config.toml` setting for `syg_private_terms_file` is silently ignored on pushes run outside the Claude Code hook runner unless `seyag-git-hooks install --global` recorded `seyag.privateTermsFile` in global git config.

Fix: wire the absolute-path-guarded `syg_config_env` bootstrap (`_syg_self=$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || true); _syg_root=${_syg_self%/*/*}; [[ $_syg_self == /*/*/* ]] && ...`) in `plugins/seyag/git-hooks/pre-push` (with `CLAUDE_PROJECT_DIR` scoped to the repo root or unset so a foreign env does not bleed across repos), add `export SYG_CONFIG=0` isolation + a `config.toml` `syg_private_terms_file` test case to `tests/git-hooks.probe.sh`, and update the stale `(by hooks/run.sh and bin/claude-usage)` header comment in `plugins/seyag/hooks/lib/config-env.sh:2`.
<!-- SECTION:DESCRIPTION:END -->
