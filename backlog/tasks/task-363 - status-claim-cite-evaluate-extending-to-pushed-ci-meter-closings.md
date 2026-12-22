---
id: TASK-363
title: 'status-claim-cite: evaluate extending to pushed / CI-green / meter closing claims'
status: Done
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

Closed 2026-12-22: ruled out, on a measurement. Closing messages of 14 days (1,025 transcripts), claims with no push, CI or meter command in the same turn: pushed 14 of 853, CI green 38 of 535, week meter 38 of 393. Read by hand, most of the pushed and CI misses are plans, negations, relays or ordinary English, so a warning would mostly be noise. The meter misses are real values repeated without a fresh reading; none was checked for being wrong. Limits: the count takes any such command in the turn as evidence, so it cannot see a claim that contradicts its own probe. Reopen on a claim shown to be FALSE, not on an uncited one.
<!-- SECTION:DESCRIPTION:END -->
