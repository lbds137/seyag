---
id: TASK-579
title: >-
  hooks: one shared once-per-session marker for subagent-alias-notice and
  command-rules-guard
status: To Do
assignee: []
created_date: '2026-12-24T06:57:00Z'
labels:
  - guards
dependencies: []
priority: medium
type: bug
ordinal: 579000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Two hooks keep a show-once marker with near-copied code: _claim in plugins/seyag/hooks/lib/checks/subagent-alias-notice.py and _show_notice in plugins/seyag/hooks/lib/checks/command-rules-guard.py. By code reading, _claim joins os.environ.get("HOME", "") with .local/state, so with HOME and XDG_STATE_HOME unset the path is relative and the marker folder lands in the current directory. _show_notice checks os.path.isabs and does not have this. A shared hooks/lib/once_marker.py could serve both. Their layouts differ: one keeps a folder per caller, the other one file per notice.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 With HOME and XDG_STATE_HOME unset, subagent-alias-notice writes nothing under the current directory and still warns
- [ ] #2 Both hooks take their marker from one hooks/lib module, and the two copies are gone
<!-- AC:END -->
