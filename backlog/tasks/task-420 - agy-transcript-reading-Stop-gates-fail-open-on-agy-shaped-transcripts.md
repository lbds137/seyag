---
id: TASK-420
title: 'agy: transcript-reading Stop gates fail open on agy-shaped transcripts'
status: Done
assignee: []
created_date: '2026-12-13T22:49:00Z'
updated_date: '2026-12-14T01:32:54Z'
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
- [x] #1 One live agy Stop payload is captured (fields only, no content) and records what transcriptPath points at
- [x] #2 Transcript-reading Stop gates see agy turns: the adapter or a shared loader yields Claude-shape records (or last_assistant_message) from agy step records, reusing an existing agy parser
- [x] #3 A probe feeds the same closing question in both shapes through run.sh --harness agy and asserts both block, for at least two gates
- [x] #4 manage_task kill maps to TaskStop for lib/handback_tasks.py; unmapped tool names stay raw
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
On landing, notify the platform session: its agy worker paths treat agy-worker output as unguarded until this ships (platform-side follow-ups wait on it).

AC#1 (2026-12-13, agy print mode, two turns: no-tool, and one read_file call; captured by a workspace-scoped `.agents/hooks.json` that dumps key names and types only):
- Stop payload keys: artifactDirectoryPath, continuationActive (bool), conversationId, cwd, error, executionNum, fullyIdle (bool), hookEventName, lastUserInput, modelName, rootConversationId, terminationReason, transcriptPath, workspacePaths. No last-assistant field (agy's own Stop contract agrees). continuationActive is agy's stop_hook_active analogue.
- transcriptPath points at the step-record file `<agy data dir>/brain/<conversation-id>/.system_generated/logs/transcript_full.jsonl`. In print mode both turns had the closing PLANNER_RESPONSE (with content) on disk when Stop ran; interactive (TTY) flush timing is unmeasured, so the converter must not depend on it.
- tool_calls entries carry {args, name} only, with no id (every call in 1411 local transcripts). Results are GENERIC steps (content, status, step_index, plus exit_code | error | media). Pairing is positional: a step with k tool_calls is followed by exactly k GENERIC steps, except when the transcript ends mid-run (call still in flight or killed) or an ERROR_MESSAGE follows. A converter synthesizes ids and leaves unmatched calls without a tool_result.
- Spec item: a machine that wires its own agy Stop hook porting some of these gates will double-fire them once seyag's agy build is installed too.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #726 (430a5b05). hooks/lib/agy_transcript.py converts agy step records to Claude-shape records (AC#2). run.sh runs it as an adapter `convert` step after the event-mode config load, so user and project config can switch it off (SYG_AGY_TRANSCRIPT_EVENTS, default Stop). run.probe.sh 8d blocks the same closing question in both shapes for blocking-question-channel-check and promise-ledger-check (AC#3). manage_task kill maps to TaskStop; other names stay raw (AC#4). Three review lows are carried in the local next-PR lows file. The platform session was notified on landing.
<!-- SECTION:FINAL_SUMMARY:END -->
