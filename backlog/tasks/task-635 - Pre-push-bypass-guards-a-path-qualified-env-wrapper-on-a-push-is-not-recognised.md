---
id: TASK-635
title: >-
  Pre-push bypass guards: a path-qualified env wrapper on a push is not
  recognised
status: To Do
assignee: []
created_date: '2026-12-28T12:22:00Z'
labels:
  - hooks
  - security
dependencies: []
priority: medium
ordinal: 635000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The env-operand helper in plugins/seyag/hooks/lib/outbound.py matches only a bare env word, so a path-qualified env that clears the environment gets past push-bypass-guard. By code reading session-url-gate and private-term-guard share the helper. Pinned by two known-bound rows in push-bypass-guard.probe.sh; flip them with the fix.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A path-qualified env is judged like a bare one by all three guards, with probe rows
<!-- AC:END -->
