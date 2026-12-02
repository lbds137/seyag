---
id: TASK-324
title: >-
  gate-lock (and wrapper bins): syg_config_env leaks unrelated config.toml keys
  into wrapped child process env
status: In Progress
assignee:
  - Seyag B
created_date: '2026-12-02T14:11:00Z'
updated_date: '2026-12-02T15:22:00Z'
labels:
  - bin
  - lane-b
dependencies: []
priority: high
ordinal: 324000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Regression from TASK-42 (0.3.259): plugins/seyag/bin/gate-lock calls syg_config_env in its own shell before execing the wrapped command, exporting every key from ~/.config/seyag/config.toml (e.g. SYG_ROLE_DIR) into the child process's environment. Repro: SYG_GATE_LOCK_FILE=/tmp/t.lock gate-lock bash -c 'echo $SYG_ROLE_DIR' prints the host value instead of leaving it unset, breaking hermetic probes that run under a locked job runner. Audit sibling command-wrapping bins that call syg_config_env before exec/spawning a user command (gate-lock, gate-sandbox, worker-sandbox, long-job) so they read only their own knobs (e.g. via subshell capture or restoring/avoiding exporting unrelated SYG_* vars) without leaking unrelated config.toml keys into the wrapped command.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 gate-lock (and any sibling wrapper bin that execs a user command) does not leak unrelated config.toml keys such as SYG_ROLE_DIR into the wrapped command's environment
- [ ] #2 Probes pin non-leakage under a populated user config.toml while preserving each wrapper's own config.toml knobs
<!-- AC:END -->
