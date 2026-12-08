---
id: TASK-284
title: 'claude-usage: SYG_EXTRA_USAGE_BUDGET_CMD_TIMEOUT settable from a project config'
status: Done
assignee: []
created_date: '2026-11-29T09:51:00Z'
labels:
  - bin
  - claude-usage
  - config
dependencies: []
priority: low
ordinal: 284000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From the #480 claude-review (both rounds, low; filed rather than carried because it touches config trust). `SYG_EXTRA_USAGE_BUDGET_CMD_TIMEOUT` (`plugins/seyag/config/knobs.tsv`, default 10) renders `user + project` in `docs/config.md`, so a project `.claude/seyag.toml` can set it to as much as 99999999 s. That stretches how long `SYG_EXTRA_USAGE_BUDGET_CMD` (itself user-only, as a `_CMD`) may hold a claude-usage gate call. #480 closed the same route for its sibling `CLAUDE_USAGE_CMD_TIMEOUT` by giving it the `envonly` flag.

Decide: `envonly` (matching the sibling), add it to the loader's project-secure list, or record that project scope is intended. The project file already has settings.json-level trust (per `docs/config.md`), so the extra exposure is small; the point is consistency between the two timeout knobs. A probe row should pin whichever is chosen (`tests/config-env.probe.sh` flag coverage, plus a claude-usage row if the behaviour changes).

Done in TASK-369 U3 (release 0.3.294): both timeout knobs became `internal`, so no config file (user or project) can set either; each is still read from the environment. Pinned by `tests/config-env.probe.sh` case (q3).
<!-- SECTION:DESCRIPTION:END -->
