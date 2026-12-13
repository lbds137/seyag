---
id: TASK-420
title: 'agy: transcript-reading Stop gates fail open on agy-shaped transcripts'
status: To Do
assignee: []
created_date: '2026-12-13T22:49:00Z'
updated_date: '2026-12-13T22:51:00Z'
labels:
  - hooks
  - agy
dependencies: []
priority: high
type: bug
ordinal: 420000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the TASK-404 audit (2026-12-13). The agy adapter (hooks/lib/agy_adapter.py translate_in) passes agy's transcriptPath through unchanged. agy transcripts are step records ({step_index, type: USER_INPUT | PLANNER_RESPONSE | ..., tool_calls}), not Claude Code entries ({type: user|assistant, message.content}). lib/turn_scan.current_turn finds no genuine user record, so closing_text is empty and no last_assistant_message is supplied either.

Runtime evidence (local canary, run.sh --harness agy --event Stop --only blocking-question-channel-check): one closing question ('Should I merge it into main now, or wait for you?') blocks in Claude shape (decision continue) and passes in agy shape ({}). Other transcript readers (turn-end-shape-gate, handoff-pick-check, lesson-claim-check, promise-ledger-check, queued-message-receipt, lib/handback_tasks.py) share the loader; their agy outcome is code-reading only.

The agy tool names a normaliser must map, seen in recent agy conversations and not mapped today: manage_task (TaskStop/TaskOutput by action), schedule, call_mcp_tool, update_steps, manage_subagents. Only mappings some hook matches on are needed: FORMAL_TOOLS in blocking-question-channel-check and ENDING_TOOLS in lib/handback_tasks.py read tool names from the transcript.

Reuse first: bin/session-log, bin/session-context, bin/relay-ruling and bin/session-stalled already parse agy step records.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 One live agy Stop payload is captured (fields only, no content) and records what transcriptPath points at
- [ ] #2 Transcript-reading Stop gates see agy turns: the adapter or a shared loader yields Claude-shape records (or last_assistant_message) from agy step records, reusing an existing agy parser
- [ ] #3 A probe feeds the same closing question in both shapes through run.sh --harness agy and asserts both block, for at least two gates
- [ ] #4 manage_task kill maps to TaskStop for lib/handback_tasks.py; unmapped tool names stay raw
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
On landing, notify the platform session: its agy worker paths treat agy-worker output as unguarded until this ships (platform-side follow-ups wait on it).
<!-- SECTION:NOTES:END -->
