---
id: TASK-397
title: >-
  agy-plugin-build copies the Claude Code hooks.json into the built tree, where
  agy never loads it (validate warning noise)
status: To Do
assignee: []
created_date: 2026-12-10 13:56
updated_date: '2026-12-17T20:08:00Z'
labels:
  - agy
dependencies: []
priority: low
ordinal: 397000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`agy-plugin-build OUT` writes a correct root `hooks.json` (agy reads plugin hooks only from the plugin root — the build's own comment documents this), but it also copies the plugin's `hooks/` directory whole, which includes the Claude Code-layout `hooks/hooks.json`. On a built tree, `agy plugin validate` therefore warns every time:

```
⚠ hooks/hooks.json: never loaded: plugin hooks are read only from hooks.json at the plugin root
```

Non-strict validate still passes (observed 2026-12-10 on a fresh build from main: `Validation passed with 1 warning`; counts `skills 23 · agents 1 · rules 1 · hooks 1`), and the deny wiring is unaffected — the warning is noise on every validate, and `--strict` fails on it, so TASK-384 AC#6's "validate clean" cannot be read as strict-clean until the duplicate is dropped.

Fix: the build excludes `hooks/hooks.json` (and only that file) from the copy — the hook scripts under `hooks/` stay, since the generated root `hooks.json` references them.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 a built tree contains no `hooks/hooks.json`; `agy plugin validate OUT --strict` reports no warnings beyond the informational logo note and exits 0
- [ ] #2 `tests/agy-plugin-build.probe.sh` pins the exclusion, and its existing "generated PreToolUse hook denies env" row stays green
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Found 2026-12-10 while verifying the TASK-384 AC#6 recipe steps (build + validate need no OAuth, so they were run in a scratch dir before the owner's login step).
- Small enough to fold into any touch of `agy-plugin-build`; not worth its own dispatch alone.

Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L097.1 agy-plugin-build: Prune the copied probe/Claude-wiring files per TASK-397 on the next build touch. [plugins/seyag/bin/agy-plugin-build:52 `cp -a "$SRC/." "$OUT/"` copies the tree whole (no prune of *.probe.sh, .claude-plugin/, hooks/hooks.json); TASK-397 tracks the hooks.json copy noise]
<!-- SECTION:NOTES:END -->
