---
id: TASK-369
title: 'settings consolidation pass: fewer knobs, config file as their home'
status: To Do
assignee: []
created_date: '2026-12-07T17:43:00Z'
labels:
  - config
dependencies: []
priority: high
ordinal: 369000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The plugin's environment switches keep growing: `plugins/seyag/config/knobs.tsv` lists 345 rows (268 user-scope, 77 internal) as of 2026-12-07. Each one is paid in docs, probes and the reader's attention. A tidy-up pass, on a small budget:

1. Usage audit: for each knob, who reads it and whether anything sets it. Remove dead knobs, merge near-duplicates.
2. Group related switches into components (the `SYG_DISABLE` mechanism) where that removes knobs rather than adding a layer.
3. Make the user config file (`${XDG_CONFIG_HOME:-~/.config}/seyag/config.toml`) the documented home for user settings; docs and `--help` text steer away from env.
4. A probe that caps or flags new user-scope knobs, so growth needs a stated reason.

Scope includes the blast radius: anything the audit finds near the knobs (duplicate config paths, stale knob docs, environment reads missing from knobs.tsv) is fixed here, not filed separately. A knob that belongs to this plugin lives in its own config file; agree one config-file convention with any companion tooling that runs its own twin pass.

Related: TASK-199 measures hook count, not knobs.

Start condition: after the local-model lane's replay verdict is recorded (that work comes first). Owner priority: important now (raised from deferred 2026-12-07).
<!-- SECTION:DESCRIPTION:END -->
