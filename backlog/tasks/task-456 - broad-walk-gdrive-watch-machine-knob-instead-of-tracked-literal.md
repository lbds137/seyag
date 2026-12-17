---
id: TASK-456
title: 'broad-walk mount watch: machine knob instead of tracked literal'
status: To Do
assignee: []
created_date: '2026-12-17T19:55:00Z'
updated_date: '2026-12-17T19:56:00Z'
labels:
  - hooks
  - config
dependencies: []
priority: medium
ordinal: 456000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The event-bundle port (d9027254) moved broad-walk-guard's verbatim scan body into lib/checks/broad-walk-guard.py, carrying the rclone mount literal into a coupling-lint-scanned surface. The coupling allowlist entry added there for that file licenses it deliberately; per the allowlist header the entry dies the day the reference dies. Make the watch configurable instead: env knob (envonly path row in knobs.tsv, SYG_AGY_BRAIN_DIR precedent), module reads it (unset = no mount watching), this machine's settings env wires the real path, then delete the allowlist entry. Probes: broad-walk fixtures point the knob at a temp dir; add an unset-behavior row. Acceptance: no mount-name literal in any scanned surface; guard behavior on this machine unchanged.
<!-- SECTION:DESCRIPTION:END -->
