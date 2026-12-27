---
id: TASK-628
title: >-
  broad-walk-guard and backlog-priority-guard: match the approval word per
  command, not as a substring
status: To Do
assignee: []
created_date: '2026-12-27T19:36:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 628000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
0.12.19 scoped SYG_ALLOW_RM and SYG_ALLOW_CACHE_RM to the command they prefix (lib/approval_token.py). These two guards still accept the token anywhere in the command text, so a comment or a quoted string approves.
<!-- SECTION:DESCRIPTION:END -->
