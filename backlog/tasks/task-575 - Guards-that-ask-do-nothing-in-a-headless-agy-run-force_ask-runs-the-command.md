---
id: TASK-575
title: 'Guards that ask do nothing in a headless agy run: force_ask runs the command'
status: To Do
assignee: []
created_date: '2026-12-24T02:23:00Z'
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
- [ ] #1 A guard's ask answers deny in a headless agy run, with a row that was red first
- [ ] #2 An interactive agy run still gets force_ask
- [ ] #3 When the headless check cannot tell, the answer is deny
- [ ] #4 Checked once against a real agy -p run: the command does not run
<!-- AC:END -->
