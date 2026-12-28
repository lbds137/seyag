---
id: TASK-633
title: >-
  agy: context, queued-message and task-liveness hooks need ports the converter
  does not carry
status: To Do
assignee: []
created_date: '2026-12-28T01:55:00Z'
updated_date: '2026-12-28T02:22:00Z'
labels:
  - hooks
  - agy
dependencies: []
priority: medium
ordinal: 633000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Left over from TASK-426, which recorded each non-Stop transcript reader on agy. Nothing here was run against a live agy.

- context-size-reminder, context-block-gate, session-start compact-streak: agy PLANNER_RESPONSE steps carry input_tokens, cache_read_tokens, output_tokens and model, which the converter drops. A port needs: what api-credit-ledger does once converted rows carry usage for a non-Claude model; which threshold an unknown model gets (session-context keeps a separate agy value); how CHECKPOINT maps to compaction; how often PreInvocation fires (it maps to UserPromptSubmit).
- queued-message-receipt: the converter emits no queue records. Sample how agy delivers a mid-turn message before porting or ruling out.
- handoff-pick-check live-task hold (lib/handback_tasks.py): agy results carry no backgroundTaskId.
- dispatch-posture-gate: the adapter sets no agent_id, so subagent edits are not exempt (code reading).
- ask hooks, check live: whether ask_question accepts a metadata argument (the quiet-hours urgent escape); whether the current step is on disk at PreToolUse; how many fractional-second digits a live `created_at` carries, since an unparsable value earns no owner credit.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Each item has a recorded disposition: ported with a probe, or ruled out with a reason
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
On agy a USER_EXPLICIT input can be a dispatching driver's prompt (docs/tools.md, agy-extract row), so quiet hours' 'owner typed recently' may be a machine. The Completed At answer format is taken from relay-ruling and its fixtures; no local transcript holds an agy ask, so it is unverified live.
<!-- SECTION:NOTES:END -->
