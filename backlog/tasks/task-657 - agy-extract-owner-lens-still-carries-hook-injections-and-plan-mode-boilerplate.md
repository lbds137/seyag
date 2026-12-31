---
id: TASK-657
title: 'agy-extract: owner lens still carries hook injections and plan-mode boilerplate'
status: To Do
assignee:
  - Seyag
created_date: '2026-12-31T17:36:39Z'
labels: []
dependencies: []
priority: low
ordinal: 657000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found in TASK-618, measured over 44 agy conversations. Of about 4.5 MB of owner-lens text before that change: SessionStart hook injections about 1.75 MB (35 blocks), plan-mode execution-model prompts about 0.94 MB (86), plan review prompts about 0.18 MB (49), PreInvocation injections about 0.10 MB (200). None is a prompt anyone typed. Decide which to drop from the owner lens.
<!-- SECTION:DESCRIPTION:END -->
