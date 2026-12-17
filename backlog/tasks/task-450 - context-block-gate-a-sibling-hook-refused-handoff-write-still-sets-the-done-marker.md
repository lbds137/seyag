---
id: TASK-450
title: >-
  context-block-gate: a sibling-hook-refused handoff write still sets the done
  marker
status: To Do
assignee: []
created_date: '2026-12-17T16:04:00Z'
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

Not the same as TASK-327/332/335/338 (marker timing among successful writes); this is the refused-write case. Source: DP TASK-850 step 3 inbox, ~/Projects/deck/seyag-inbox-2026-12-15.md.
<!-- SECTION:DESCRIPTION:END -->
