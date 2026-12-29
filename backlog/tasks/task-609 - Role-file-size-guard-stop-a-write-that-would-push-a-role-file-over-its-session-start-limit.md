---
id: TASK-609
title: >-
  Role-file size guard: stop a write that would push a role file over its
  session-start limit
status: Done
assignee: []
created_date: '2026-12-27T14:02:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 609000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A hook that refuses a write which would take a role file over its limit, measured as claude-role --size measures it, with the limit a setting. It covers edit-tool writes and writes made through the shell (sed -i, redirects). claude-role already caps the writes it makes itself; no hook found that judges direct ones (check before building). Ships with its own toggle.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Implemented `role-file-size-guard` (PreToolUse on `Bash` and `Edit|Write|MultiEdit|NotebookEdit`, `"runner": "python"`, no `onFailure: "block"`) with component toggle `role-file-size` in `@profile full` and `@profile guards` and host-scoped knob `SYG_ROLE_SIZE_LIMIT` (default `10000`, `0`/`off` disables). Shared `DEFAULT_PREAMBLE`, `context_prefix()`, `load_template()`, and `measure_bytes()` in `plugins/seyag/lib/role_head.py` so `claude-role --size` and the guard measure rendered UTF-16 length identically (including readable 0-byte `SYG_ROLE_PREAMBLE_FILE`). Added `plugins/seyag/hooks/role-file-size-guard.probe.sh`, wired `tests/event-bundle.probe.sh`, updated `docs/hooks.md`, and regenerated `docs/config.md` and `docs/harness-coverage.md`.
<!-- SECTION:NOTES:END -->
