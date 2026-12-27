---
id: TASK-618
title: 'mining tools: skip the auditing session, drop background results from the owner lens'
status: To Do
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

- [ ] `mining-coverage --shown` refuses a list that holds the auditing session's own extract: skip that session by id and say so.
- [ ] `agy-extract` keeps background task results in the owner file (about 13 MB in their week): drop them from the owner lens.
<!-- SECTION:DESCRIPTION:END -->
