---
id: TASK-397
title: >-
  agy-plugin-build copies the Claude Code hooks.json into the built tree, where
  agy never loads it (validate warning noise)
status: Done
assignee: []
created_date: 2026-12-10 13:56
updated_date: '2026-12-22T04:02:00Z'
labels:
  - agy
dependencies: []
priority: medium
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
- [x] #1 a built tree contains no `hooks/hooks.json`; `agy plugin validate OUT --strict` reports no warnings beyond the informational logo note and exits 0
- [x] #2 `tests/agy-plugin-build.probe.sh` pins the exclusion, and its existing "generated PreToolUse hook denies env" row stays green
- [x] #3 the built `agents/reviewer.md` carries a `tools` value agy loads (or none), pinned by a probe row; the form is chosen from what agy does with it at run time, since `validate` accepts any names
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Found 2026-12-10 while verifying the TASK-384 AC#6 recipe steps (build + validate need no OAuth, so they were run in a scratch dir before the owner's login step).
- Small enough to fold into any touch of `agy-plugin-build`; not worth its own dispatch alone.

Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L097.1 agy-plugin-build: Prune the copied probe/Claude-wiring files per TASK-397 on the next build touch. [plugins/seyag/bin/agy-plugin-build:52 `cp -a "$SRC/." "$OUT/"` copies the tree whole (no prune of *.probe.sh, .claude-plugin/, hooks/hooks.json); TASK-397 tracks the hooks.json copy noise]

Checked 2026-12-21 with agy 1.6.1 on a build from 0.3.365 (lane A, handed to lane B, which owns the file):
- Leaving out `hooks/hooks.json` is safe: `run.sh` event mode reads `hooks/events.json` and uses `hooks.json` only when that file is missing. SessionStart, PreInvocation, PreToolUse (`env` denied), PostToolUse and Stop gave the same output with and without it.
- Priority raised low to medium: `validate` now fails without `--strict` too. `agents/reviewer.md` has `tools: Read, Grep, ...` as a string where agy wants a YAML list, so the loader skips the agent. A list passes, and so does dropping the line; a list holding an invented tool name also passes, so `validate` cannot say whether Claude Code's tool names mean anything to agy. agy's names in `hooks/lib/agy_adapter.py`: `read_file`, `run_command`, `write_file`, `edit_file`.
- The third finding, `rules/core.md` over agy's 24000-byte rule limit, is being fixed in lane A's 0.3.366 PR.
- Do not prune `.claude-plugin/` from the copy: `hooks/session-start.sh` and `bin/statusline` read the version from its `plugin.json`. The `*.probe.sh` files were not checked for readers.
- The removal must be a no-op when the file is absent (the probe's `mkfx` fixtures have no `hooks/`), and README's "What the build changes" bullet needs the new behaviour.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
The build leaves out `hooks/hooks.json` and rewrites each agent's `tools` as a list of agy's names (`read_file`, `edit_file`, `write_file`, `run_command`, `manage_task`, `search_web`). An agent without the line gets the full list, and an unknown name stops the build. `mainAgent: false` and `subagent: true` are added when absent. The form comes from the converter guide shipped with agy 1.6.1, which says an omitted `tools` gets only a small read-only set. That a built agent can now edit files in a live agy session was not checked: no agy run was made.

`agy plugin validate --strict` passes on the build (agy 1.6.1, on the 0.3.366 tree); `tests/agy-plugin-build.probe.sh` runs it where agy is installed. The copied `*.probe.sh` files and `.claude-plugin/` stay: the version is read from the second, and the first are harmless.
<!-- SECTION:FINAL_SUMMARY:END -->
