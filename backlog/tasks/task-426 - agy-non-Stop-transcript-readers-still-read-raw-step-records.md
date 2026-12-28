---
id: TASK-426
title: 'agy: non-Stop transcript readers still read raw step records'
status: Done
assignee: []
created_date: '2026-12-13T23:59:00Z'
updated_date: '2026-12-28T01:55:00Z'
labels:
  - hooks
  - agy
dependencies:
  - TASK-420
priority: medium
type: bug
ordinal: 426000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
TASK-420 converts agy's step-record transcript to Claude shape on Stop only (knob SYG_AGY_TRANSCRIPT_EVENTS, default Stop). Every other hook that reads transcript_path under run.sh --harness agy still gets the raw agy file and fails open, per events.json: ask-pretext-guard (PreToolUse AskUserQuestion), ask-pretext-reminder (PostToolUse AskUserQuestion), cwd-drift-guard (PreToolUse Bash), dispatch-posture-gate (PreToolUse Edit|Write|MultiEdit|NotebookEdit), handback-live-task-gate (PreToolUse SubagentHandback), context-size-reminder and queued-message-receipt (UserPromptSubmit). Their agy outcome is code-reading only.

Decide per reader: add its event to the default conversion set (cost: incremental conversion runs per tool call; measure it), port it to agy fields directly, or rule it out on agy with the reason recorded. lib/handback_tasks.py liveness also needs an agy equivalent of toolUseResult.backgroundTaskId, which agy GENERIC results do not carry.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Each listed reader has a recorded disposition (converted, ported, or ruled out with reason)
- [x] #2 Incremental conversion cost per PreToolUse is measured before any PreToolUse event joins the default set
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Also a reader, found grounding TASK-421 (code reading, not run on agy): context-block-gate scans assistant usage rows at PreToolUse, which neither the raw agy transcript nor the converted one carries (git grep usage hooks/lib/agy_transcript.py matches nothing), so it cannot self-arm on agy even with conversion on.

Dispositions (2026-12-27; agy behaviour from code reading and synthesized transcripts, not a live agy run):
- ask-quiet-hours (missing from the card's list): converted. It denied an ask on agy just after the owner typed, converted or not, because converted records had no timestamp.
- ask-pretext-guard: converted (PreToolUse ask calls).
- ask-pretext-reminder: ruled out on agy. Its text is PostToolUse context, which agy does not take (docs/install.md).
- cwd-drift-guard, dispatch-posture-gate: not transcript readers (they only strip or name transcript_path).
- handback-live-task-gate: ruled out on agy. The adapter sets no agent_id and nothing maps to SubagentHandback.
- context-size-reminder, context-block-gate, session-start compact-streak, queued-message-receipt, handback_tasks liveness: TASK-633.
Only ask calls join PreToolUse conversion; the Stop default is otherwise unchanged.
AC2: run.sh --harness agy --event PreToolUse --only ask-quiet-hours, median of 50, knob off vs default, 200 files in the cache dir: added 76 ms with no new bytes, 73 ms with one new step, 73 ms on a cold 5 MB transcript (baselines 247 to 323 ms; each run checked for empty stderr and a non-empty converted copy).
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Ask calls on agy now read a Claude-shape, timestamped transcript; every other listed reader is ruled out, not a reader, or carried to TASK-633.
<!-- SECTION:FINAL_SUMMARY:END -->
