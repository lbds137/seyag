---
id: TASK-618
title: 'mining tools: skip the auditing session, drop background results from the owner lens'
status: Done
assignee:
  - Seyag
created_date: '2026-12-27T16:20:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 618000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From another session's weekly session mining, 2026-12-27 (their id w1227-12); claims not re-checked here.

- [x] `mining-coverage --shown` refuses a list that holds the auditing session's own extract: skip that session by id and say so.
- [x] `agy-extract` keeps background task results in the owner file (about 13 MB in their week): drop them from the owner lens.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Claim 1 reproduced: LIST holding the sweep's own extract, with its subagents folder, exited 2. `--auditing ID` leaves that session's extracts unchecked (their source is its own transcripts) and prints a `skipped` line.
- Claim 2 measured on 44 agy databases: both lenses together went from 5.6 MB to 4.3 MB; 263 task results became one-line agent stubs. Timer prompts from the same sender stay.
- The hook injections and plan-mode boilerplate still in the owner lens are TASK-657.
<!-- SECTION:NOTES:END -->
