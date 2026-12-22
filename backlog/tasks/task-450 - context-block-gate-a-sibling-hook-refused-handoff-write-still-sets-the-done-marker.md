---
id: TASK-450
title: >-
  context-block-gate: a sibling-hook-refused handoff write still sets the done
  marker
status: Done
assignee: []
created_date: '2026-12-17T16:04:00Z'
updated_date: '2026-12-22T07:33:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 450000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Seen live 2026-12-17. The gate's done marker is set at PreToolUse on the ATTEMPTED handoff write (documented bound: plugins/seyag/hooks/context-block-gate.sh:73, "PostToolUse follow-up"). On 12-17 another PreToolUse guard refused that same Write (role file over its size cap); the gate still marked the handoff as written, and with SYG_CONTEXT_BLOCK_STOP on it then blocked the corrected, smaller write and ordered a clear. The handoff on disk was 4 hours old, so the clear would have lost the session's work state.

Fix direction: set the done marker from PostToolUse on a write that succeeded, or verify the target file's mtime/content changed before entering the stop state.

Regression case: a matching Write refused by a sibling hook, then a second (corrected) Write must pass.

Not the same as TASK-327/332/335/338 (marker timing among successful writes); this is the refused-write case. Source: a downstream consumer's inbox note (2026-12-15).
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Fixed with TASK-491: a handoff write that a sibling hook refuses no longer counts, and the corrected write passes and becomes the handoff. The regression case is the "refused handoff" group in `plugins/seyag/hooks/context-block-gate.probe.sh`.
<!-- SECTION:FINAL_SUMMARY:END -->
