---
id: TASK-470
title: >-
  Refuse git push --no-verify (and core.hooksPath tampering) wherever the
  direct-push guard applies, private repos included
status: Done
assignee: []
created_date: '2026-12-19T18:48:00Z'
updated_date: '2026-12-28T10:25:00Z'
labels:
  - guard
  - hook
dependencies: []
priority: medium
ordinal: 470000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
TASK-292's pre-push check is skipped by git push --no-verify. Checked 2026-12-19: only hooks/private-term-guard.sh refuses --no-verify, and only where the pre-push is in force in a PUBLIC repo; private repos pass it. The direct-push guard needs the same refusal (and the git -c core.hooksPath / hooksPath config-write tokens that guard already lists) in every repo where the guard is in force, private ones included, so the admin bypass cannot be reached by skipping the hook. Reuse private-term-guard's token list and prepush_state.hooks_state instead of copying. The coordinator asked for this as its own task (2026-12-19).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
push-bypass-guard (component push-bypass) refuses the hook-skipping shapes wherever the pre-push direct-push check applies, private repos included; waiver SYG_ALLOW_DIRECT_PUSH=1. Replay of 7 days of local logs with the final hook (2026-12-28): 4 of 6505 commands blocked across 75 files. All four are throwaway test commands from building this guard: two passed a moved hooks path and an alias with git -c, two wrote a scratch script that names GIT_CONFIG_PARAMETERS and ran it as an external git subcommand.
<!-- SECTION:NOTES:END -->
