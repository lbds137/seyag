---
id: TASK-92
title: 'Version-drift nudge and blocked-page-read hint'
status: Ruled Out
assignee: []
created_date: '2026-11-22T16:45:00Z'
updated_date: '2026-12-24T13:47:00Z'
labels:
  - session
  - guards
dependencies: []
priority: medium
ordinal: 92000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Mining rows w1108-08 (counts 15/11: items/sessions) and w1108-09 (counts 7/4: items/sessions). (a) Add a nudge when the loaded plugin version differs from the checkout's version. (b) When a page read is blocked, with a 402, 403 or refusal, a hint names the working fallback route. The route is configured by a knob and is never a hardcoded tool.
<!-- SECTION:DESCRIPTION:END -->

- Ruled out, both halves (owner decision, 2026-12-24).
- (a) Version-drift nudge: no hook event fires on `/reload-plugins` (TASK-104, checked on one transcript then, not re-probed now), so a record of the loaded version would stay wrong after a reload. `plugin-release-check` already names stale sessions: 12 of 13 live sessions were current when checked.
- (b) Blocked-page hint: 21 days of session logs hold 532 WebFetch calls, 10 of them blocked (six 403, one 401, one 429, two refused domains), 9 of the 10 inside subagents. The blocked reads behind this task came mostly through other tools (browser, video download, search), which a WebFetch hook would not see.
- Reopen (a) if Claude Code adds a hook event that fires on a plugin reload; reopen (b) if blocked WebFetch calls in main sessions become common.
