---
id: TASK-42
title: 'bash consumers: wire the config loader (cfg2b)'
status: Done
assignee:
  - Seyag B
created_date: '2026-11-20T03:08:00Z'
updated_date: '2026-12-02T12:24:00Z'
labels:
  - bin
dependencies: []
priority: medium
ordinal: 42000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Bash bins that read user-scope knobs but never load the config files, so scope=user config.toml values are ignored by them (the python bins are covered by the shared python loader, TASK-4). Biggest gap: the statusline (reads ~20 registry knobs including SYG_STATUSLINE_ZAI_USAGE, and carries its own mini TOML parser for the extra-usage file at statusline:631-676). Then: gate-sandbox, worker-sandbox, safe-worktree-clean, plugin-release-check, pr-open, shellcheck-gate, mem-gate, mem-pressure-log, mem-watch, week-burn-window, gate-lock, seyag-git-hooks (note: the git pre-push chain reads SYG_PRIVATE_TERMS_FILE outside the hook runner, which IS config-wired - a config-set private-terms file is silently ignored there today), removed-identifier-sweep. Pattern to copy: the guarded loader block in the usage bin (source the shell lib, call syg_config_env with the plugin root). Old cfg2 plan parked this as cfg2b. NOTE: renumbered twice - first filed as TASK-38, then TASK-39; both IDs were taken by parallel merged tasks before this branch landed.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in PR #536 (merged b02545e, 15/15 CI green, claude[bot] PASS, openai/gpt-6.2-sol R2 PASS, 148/148 local probes, shellcheck-gate 0 warnings). Wired absolute-path-guarded `syg_config_env` into all 15 remaining `scope=user`-reading bash bins under `plugins/seyag/bin/` (`gate-lock`, `gate-sandbox`, `load-gate`, `mem-gate`, `mem-pressure-log`, `mem-watch`, `plugin-release-check`, `pr-open`, `removed-identifier-sweep`, `seyag-git-hooks`, `shellcheck-gate`, `statusline`, `week-burn-window`, `worker-sandbox`, `worker-tree-check`), `host`-hardened 13 sandbox/resource/billing-cap knobs in `knobs.tsv` + `docs/config.md`, isolated + added end-to-end `config.toml` cases to all 15 bin probes, and added `(w2)` bash-bin adoption + `R4_REQ` pins to `tests/config-env.probe.sh`. Non-`bin/` git hook `plugins/seyag/git-hooks/pre-push` split out to TASK-323 (Lane A).
<!-- SECTION:NOTES:END -->
