---
id: TASK-575
title: 'Guards that ask do nothing under agy: force_ask runs the command'
status: Done
assignee: []
created_date: '2026-12-24T02:23:00Z'
updated_date: '2026-12-24T03:49:00Z'
labels:
  - hooks
  - agy
  - guards
dependencies: []
priority: high
type: bug
ordinal: 575000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A guard that answers `ask` does nothing in a headless Antigravity run. `plugins/seyag/hooks/lib/agy_adapter.py` turns `permissionDecision: "ask"` into `{"decision": "force_ask"}`, and `agy -p` runs the command anyway. So the force-push and discard guards, and any other guard that asks, are off there, while the hook reports that it asked.

Measured 2026-12-23 with agy 1.6.3 and `toolPermission` set to `always-proceed`: one workspace per answer, a `PreToolUse` hook in `.agents/hooks.json`, and `agy -p` told to run `cat` on a file holding a token. `allow`: token printed. `force_ask`: token printed. `ask`: token printed. `deny`: refused, with the hook's reason. The hook was called once in each run. Not measured: other `toolPermission` values, and an interactive session.

Fix: answer `deny` with the same reason when the run is headless, and keep `force_ask` when a person can answer. Neither the hook payload's keys nor the names of the hook's environment variables showed headless; the parent `agy` process carries `-p` (aliases `--print`, `--prompt`). When the check cannot tell, deny. Say in the reason that nobody could be asked.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A guard's ask answers deny under agy by default, headless and interactive, with a row that was red first
- [x] #2 A user whose agy prompts (request-review) can switch force_ask back on; a project file cannot
- [x] #3 An unset, empty or unknown value of the setting is deny
- [x] #4 Checked once against a real agy -p run: the command does not run
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in #936 (920a4ea4). The premise was too narrow: with `toolPermission` `always-proceed`, an interactive session ran a `force_ask` command without a prompt too, in Auto and in accept-edits mode. Only `request-review` prompted. So the planned check for `-p` would have left interactive sessions open; criteria 2 and 3 were rewritten for that. An ask is now a deny under agy, and `SYG_AGY_ASK=ask` (environment or user config, not a project file) sends the prompt. The adapter does not read `toolPermission`, because `--settings` can override it for one session. Live with agy 1.6.3: the old adapter ran the command, the new one refused it with the guard's reason, and the switch with `request-review` prompted.
<!-- SECTION:NOTES:END -->
