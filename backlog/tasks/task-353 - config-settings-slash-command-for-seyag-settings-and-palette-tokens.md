---
id: TASK-353
title: 'config: settings slash command for seyag SYG_* settings and palette tokens on both harnesses'
status: To Do
assignee: []
created_date: '2026-12-05T23:53:31Z'
labels:
  - deferred
dependencies: []
priority: low
ordinal: 353000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Provide a settings slash command for seyag's own configuration (view and set `SYG_*` settings and status-line palette tokens) on both Claude Code and Antigravity (`agy`), modelled on each harness's `/config` UX.

Feasibility notes (not yet verified end-to-end): Claude Code supports plugin skills and slash commands natively (seyag already ships as a plugin); Antigravity (`agy` 1.5.25) has `agy plugin` and slash-command/skill expansion (`--disable-slash-commands` exists), making a shared command plausible on both harnesses.

Disposition: **DEFERRED** (low priority). Tracked as a gap row in `docs/harness-parity.md`.

Trigger to promote: the shared palette/config surface lands, or the owner raises it again.
<!-- SECTION:DESCRIPTION:END -->
