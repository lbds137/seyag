---
id: TASK-637
title: >-
  install.md plugin-disabled recipe merges role-start output, so a large role
  file is cut to a preview
status: Done
assignee: []
created_date: '2026-12-28T14:01:00Z'
updated_date: '2026-12-29T23:40:37Z'
labels:
  - hooks
  - docs
dependencies: []
priority: medium
ordinal: 637000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
PR #998 review low 2. docs/install.md wires run.sh --event SessionStart as one command. A project using that recipe with SYG_ENABLE=role-start gets the role text merged with the other SessionStart output; claude-role measures only its own, so Claude Code can cut the merged output to a 2 KB preview. Show the two-command form hooks.json uses: --event SessionStart --exclude role-start, plus run.sh role-start. The agy build merges it the same way (bin/agy-plugin-build); whether agy has such a cap is unchecked.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Updated `docs/install.md` plugin-disabled `SessionStart` recipe to the two-command `hooks.json` form (`--event SessionStart --exclude role-start` + `run.sh role-start`), updated the intro paragraph, and added a bullet explaining why `role-start` is split out (Claude Code's ~10 KB single-hook cap can cut combined output to a 2 KB preview; without `SYG_ENABLE=role-start`, the second command exits 0 silently).
- Validated the fenced JSON block with `jq .`, executed both recipe commands verbatim against a clean role fixture in default (`SYG_PROFILE=guards`) and `SYG_ENABLE=role-start` modes, and ran `tests/docs-coverage.probe.sh`, `plugins/seyag/hooks/role-start.probe.sh`, `tests/coupling-lint.probe.sh`, `tests/store-lint.sh`, and `cloud-test`.
- `plugins/seyag/bin/agy-plugin-build` remains tracked separately under `#998` (agy's output cap is unchecked).
<!-- SECTION:NOTES:END -->
