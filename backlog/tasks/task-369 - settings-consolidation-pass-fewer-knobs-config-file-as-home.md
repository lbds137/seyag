---
id: TASK-369
title: 'settings consolidation pass: fewer knobs, config file as their home'
status: Deferred
assignee: []
created_date: '2026-12-07T17:43:00Z'
labels:
  - config
dependencies: []
priority: medium
ordinal: 369000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The plugin's environment switches keep growing: `plugins/seyag/config/knobs.tsv` lists 345 rows (268 user-scope, 77 internal) as of 2026-12-07. Each one is paid in docs, probes and the reader's attention. A tidy-up pass, on a small budget:

1. Usage audit: for each knob, who reads it and whether anything sets it. Remove dead knobs, merge near-duplicates.
2. Group related switches into components (the `SYG_DISABLE` mechanism) where that removes knobs rather than adding a layer.
3. Make the user config file (`${XDG_CONFIG_HOME:-~/.config}/seyag/config.toml`) the documented home for user settings; docs and `--help` text steer away from env.
4. A probe that caps or flags new user-scope knobs, so growth needs a stated reason.

Related: TASK-199 measures hook count, not knobs.

Trigger: the local-model lane's replay verdict is recorded and the week has headroom. Budget: small (owner-approved "a little bit of weekly usage").
<!-- SECTION:DESCRIPTION:END -->
