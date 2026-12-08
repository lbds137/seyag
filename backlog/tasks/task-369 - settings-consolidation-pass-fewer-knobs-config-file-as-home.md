---
id: TASK-369
title: 'settings consolidation pass: fewer knobs, config file as their home'
status: Done
assignee:
  - Seyag
created_date: '2026-12-07T17:43:00Z'
updated_date: '2026-12-08T13:15:00Z'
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

Lane and start (owner ruling 2026-12-07, details agreed with the machine coordinator): the edits run on the hosted Gemini API lane as the worker, in unit worktrees; this session drives and reviews on its usual lane and does not drive from the Gemini lane. Start when BOTH hold: (a) the replay verdict above is recorded (it decides which local-model routing knobs survive), and (b) the Gemini lane is proven working: a headless unit runs through its route, Bash/Read/Edit/Write/Grep/Glob calls round-trip, a small edit lands in a worktree, and its spend is recorded and reconciles against the provider's own figure. The coordinator signals (b). Stop before any edit to the user-level Claude settings file (moving env entries out of it included): that step needs the owner's direct yes, asked by the coordinator. Repo-side changes need no such ask. Briefs stay generic (public repo).
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #638-#645 (0.3.291-0.3.298), units U0-U5: knob audit and rescoping (internal and command scopes, env-only bypasses), security as an opt-in component, SYG_SHELLCHECK_ROOT, the user-ceiling growth ratchet at 237 (#644), and config-file-first docs and hints (#645). Convention agreed with the companion tooling: config file first; precedence env > config file > default. Not done here, by the task's own stop: moving env entries out of the user-level Claude settings file (the coordinator's ask to the owner). Follow-ups: #644 low 4 and the #645 review lows ride the carried-lows file.
<!-- SECTION:FINAL_SUMMARY:END -->
