---
id: TASK-649
title: >-
  Detect direct-push wiring in repo-local pre-push for push-bypass-guard and
  status
status: To Do
assignee: []
created_date: '2026-12-29T09:45:10Z'
labels:
  - guard
  - hook
dependencies: []
priority: low
ordinal: 649000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Follow-up from PR #1012 (`TASK-471`) review findings 2 and 3. Teach `prepush_state` (used by `push-bypass-guard` and `seyag-git-hooks status`) to detect when a repo with a repo-local `core.hooksPath` wires `seyag-git-hooks direct-push` in `<hooksPath>/pre-push` (or `.husky/pre-push`), so `push-bypass-guard` enforces `SYG_ALLOW_DIRECT_PUSH` / `SYG_DIRECT_PUSH=0` bypass checks there and `seyag-git-hooks status` reports `yes (via seyag-git-hooks direct-push in <hook>)` instead of suggesting wiring again (and keeps the local-`hooksPath` note visible when `SYG_DIRECT_PUSH=0`).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 `push-bypass-guard` judges `SYG_ALLOW_DIRECT_PUSH` / `SYG_DIRECT_PUSH=0` in repos whose repo-local `pre-push` calls `seyag-git-hooks direct-push`
- [ ] #2 `seyag-git-hooks status` reports wired repos as active via `direct-push` (and retains the local-`hooksPath` note when `SYG_DIRECT_PUSH=0`), with probe coverage
<!-- AC:END -->
