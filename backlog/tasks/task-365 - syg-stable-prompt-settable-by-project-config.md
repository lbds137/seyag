---
id: TASK-365
title: 'SYG_STABLE_PROMPT is settable from a project''s .claude/seyag.toml'
status: To Do
assignee: []
created_date: '2026-12-07T05:50:00Z'
labels:
  - config
  - security
  - review-follow-up
dependencies: []
priority: medium
ordinal: 365000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
PR #625 review r2, low 2, filed rather than carried because it touches security surfacing. The `SYG_STABLE_PROMPT` row in `plugins/seyag/config/knobs.tsv` has no `envonly`/`host` flag, so a cloned repo's `.claude/seyag.toml` can set it. In sessions opened there, session-start then prints the fixed pointer line instead of the live security-alert count. The knob is meant to be launcher-set per lane, not per project.

Mitigations already in place: the pointer line names the command, and a project can likely disable the `security` component anyway (unverified; check that first, since it decides whether this is a new exposure).

Fix: mark the knob user/host-only using whatever flag the config loader honours (read `syg_config_env` for the flag set). Alternatively, record in the row why project scope is acceptable. Also fold in the carried #625 r2 lows if they're still open: the knob row should say "replaces the security-sweep line with a fixed pointer line", and the `--session-start` help line in `claude-usage` should be wrapped.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A project-level `.claude/seyag.toml` can no longer set SYG_STABLE_PROMPT, or the row records why it may (decision cited)
- [ ] #2 Probe pins the chosen scope
<!-- AC:END -->
