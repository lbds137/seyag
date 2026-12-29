---
id: TASK-635
title: >-
  Pre-push bypass guards: a path-qualified env wrapper on a push is not
  recognised
status: Done
assignee:
  - Seyag
created_date: '2026-12-28T12:22:00Z'
updated_date: '2026-12-29T06:03:34Z'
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
- [x] #1 A path-qualified env is judged like a bare one by all three guards, with probe rows
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Added `_is_env_word` in `plugins/seyag/hooks/lib/outbound.py` (matching bare or path-qualified `env`, excluding `VAR=.../env` assignments) and used it in `_push_env_tokens` and `_past_env_operands`. Flipped the two known-bound rows in `plugins/seyag/hooks/push-bypass-guard.probe.sh` and added path-qualified `env` rows (and twins) across `push-bypass-guard.probe.sh`, `session-url-gate.probe.sh`, and `private-term-guard.probe.sh`. `force-push-guard` shares `_push_env_tokens` and gains the fix automatically. Removed the stale known-bound bullet in `plugins/seyag/hooks/push-bypass-guard.sh`. Also folded same-file carried lows in `outbound.py` (single `git_parts` call per state in hook-skipping mode, `MAX_SUBSTITUTION_DEPTH` comment and docstring reflow) and the `${SYG_DIRECT_PUSH:=1}` known bound note in `push-bypass-guard.sh`.
<!-- SECTION:FINAL_SUMMARY:END -->
