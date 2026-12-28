---
id: TASK-426
title: 'agy: non-Stop transcript readers still read raw step records'
status: To Do
assignee: []
created_date: '2026-12-13T23:59:00Z'
updated_date: '2026-12-28T00:49:00Z'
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
- [ ] #1 Each listed reader has a recorded disposition (converted, ported, or ruled out with reason)
- [ ] #2 Incremental conversion cost per PreToolUse is measured before any PreToolUse event joins the default set
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Also a reader, found grounding TASK-421 (code reading, not run on agy): context-block-gate scans assistant usage rows at PreToolUse, which neither the raw agy transcript nor the converted one carries (git grep usage hooks/lib/agy_transcript.py matches nothing), so it cannot self-arm on agy even with conversion on.
<!-- SECTION:NOTES:END -->
