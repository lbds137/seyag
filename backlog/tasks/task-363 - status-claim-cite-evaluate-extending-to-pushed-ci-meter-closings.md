---
id: TASK-363
title: 'status-claim-cite: evaluate extending to pushed / CI-green / meter closing claims'
status: To Do
assignee: []
created_date: '2026-12-07T00:18:00Z'
labels:
  - hooks
dependencies: []
priority: low
ordinal: 363000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Deferred; trigger: recurrence of uncited pushed, CI-green, or usage-meter claims in session mining.

2026-12-06 7-day all-slug replay of `plugins/seyag/hooks/status-claim-cite.sh` produced 0 blocks across 5,644 tool calls (`SendMessage` 0/4,988 across 1,272 files; `AskUserQuestion` 0/656 across 1,271 files — 0% FP, 0% catch rate). Ruled out for immediate implementation without fresh failure evidence; revisit if uncited status claims recur.

Reopened 2026-12-22: the recurrence trigger fired (later mining weeks counted the pattern again, 9 items in 6 sessions in one partial recount). A replay of the CURRENT hook cannot show what an extension would catch, so its 0 blocks were no evidence either way. Next step: sample recent closings that claim pushed, CI green or a meter value with no probe in the same turn, and size the extension from that. Warn only.
<!-- SECTION:DESCRIPTION:END -->
