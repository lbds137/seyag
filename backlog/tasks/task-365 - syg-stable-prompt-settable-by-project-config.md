---
id: TASK-365
title: SYG_STABLE_PROMPT is settable from a project's .claude/seyag.toml
status: Done
assignee: []
created_date: '2026-12-07T05:50:00Z'
updated_date: '2026-12-08T17:18:00Z'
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
- [x] #1 A project-level `.claude/seyag.toml` can no longer set SYG_STABLE_PROMPT, or the row records why it may (decision cited)
- [x] #2 Probe pins the chosen scope
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-08: SYG_STABLE_PROMPT is now a host knob (knobs.tsv flag host): a project's .claude/seyag.toml is refused with the host-knob warning; the environment and user config.toml still set it. Probe (p2c) in tests/config-env.probe.sh pins both halves (red with the flag reverted). Exposure check first: SYG_DISABLE/SYG_ENABLE (knobs.tsv:121,137) are unflagged, so a project file could already turn the security component off; this was not a new hole, and host matches the knob's launcher-set intent. config_env.py reads the flag from knobs.tsv, so the Python twin follows. #625 r2 low 3 (claude-usage --session-start help wrap) folded; the description wording from low 2 is in the row.
<!-- SECTION:NOTES:END -->
