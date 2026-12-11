---
id: TASK-402
title: 'discard-guard: switch dirty-path ask and step-0 heal failure to BLOCK'
status: In Progress
assignee:
  - seyag
created_date: '2026-12-11T00:47:00Z'
updated_date: '2026-12-11T13:38:00Z'
labels:
  - guard
dependencies:
  - TASK-395
priority: medium
ordinal: 402000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner decision (2026-12-10 19:42 EST, direct answer + relay confirm): rows A and B of docs/ask-to-block-audit.md (in PR #680) switch from ask to hard BLOCK; row C (force-push backup-ref route) stays an ask - declined for now.

A) discard-guard on a path-scoped checkout/restore of dirty paths: permissionDecision deny with the existing reason text (blocking loses nothing - commit or stash first, then retry).
B) discard-guard on a failing delegation step-0 self-heal: deny - the worker gets a hard stop-and-report instead of a prompt.

Gate: after PR #680 merges (TASK-395). Probe rows must flip ask -> deny in the same diff; replay-hook samples re-checked after.
<!-- SECTION:DESCRIPTION:END -->
