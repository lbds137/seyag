---
id: TASK-633
title: >-
  agy: context, queued-message and task-liveness hooks need ports the converter
  does not carry
status: Done
assignee: []
created_date: '2026-12-28T01:55:00Z'
updated_date: '2026-12-30T01:44:36Z'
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
- [x] #1 Each item has a recorded disposition: ported with a probe, or ruled out with a reason
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
On agy a USER_EXPLICIT input can be a dispatching driver's prompt (docs/tools.md, agy-extract row), so quiet hours' 'owner typed recently' may be a machine. The Completed At answer format is taken from relay-ruling and its fixtures; no local transcript holds an agy ask, so it is unverified live.

### Dispositions (live `agy 1.6.5` survey across 39 transcripts / 6,406 steps, 2026-12-30)

- **`context-size-reminder` — PORTED (soft tier) + probe**: `context-size-reminder.sh` reads raw agy `PLANNER_RESPONSE` (`input_tokens` + `cache_read_tokens`, `output_tokens`, `model`) and `CHECKPOINT` boundaries directly (so `PreInvocation` needs no transcript conversion); `agy_transcript.py` also copies `model`/`usage` and emits `compact_boundary` on `CHECKPOINT`. Unknown/agy models use `SYG_CONTEXT_THRESHOLD` (default `300000`). Hard tier (`SYG_CONTEXT_BLOCK`) never arms on raw or `agyStep`-tagged agy transcripts. Live `PreInvocation` fires before every model call (`invocationNum: 0, 1, 2, ...`), not once per user prompt, so `SYG_AGY_TRANSCRIPT_EVENTS` default stays `Stop` (plus ask `PreToolUse`). When `api-credit-ledger` is route-gated on for a non-Claude model, `bin/api-credit` records tokens with `cost_usd: null` and lists the model in `unpriced_models` (deduped by `agy-<step_index>`). Probes: `plugins/seyag/hooks/context-size-reminder.probe.sh`, `tests/agy-transcript.probe.sh`.
- **`context-block-gate` — RULED OUT on agy**: Both `transcript.jsonl` and `transcript_full.jsonl` drop `toolCall.id`, so `block_settle_done` / `await_handoff_result` cannot verify whether a handoff write landed (under `SYG_CONTEXT_BLOCK_STOP=1` it would deadlock; dropping id check lets a sibling `PreToolUse` refusal falsely clear the block). Documented in `plugins/seyag/hooks/context-block-gate.sh` header; `context-size-reminder.sh` suppresses hard-tier arming for agy transcripts.
- **`session-start` `compact-streak` — RULED OUT on agy**: `agy` `SessionStart` fires once at conversation start (`docs/hooks.md`), never on `CHECKPOINT` compaction, and `agy_adapter.py` always sets `source = "startup"`. Documented in `plugins/seyag/hooks/session-start.sh` header.
- **`queued-message-receipt` — RULED OUT on agy**: Zero `queue-operation` records across 39 live transcripts (6,406 steps); 42/42 `USER_INPUT` steps are `source: "USER_EXPLICIT"` with none mid-turn during tool execution; `SYSTEM_MESSAGE` carries only hook injections, plan-mode switches, and `[Message]` deliveries. Documented in `plugins/seyag/hooks/queued-message-receipt.sh` header.
- **`handoff-pick-check` live-task hold (`lib/handback_tasks.py`) — PORTED (run_command background tasks) + probe**: `agy_transcript.py` emits `toolUseResult.backgroundTaskId` on `RUNNING` `Bash` (`run_command`) `GENERIC` steps matching `Tool is running as a background task with task id: ...`, and emits an `attachment` (`queued_command`, `origin.kind: "task-notification"`) on `SYSTEM` `SYSTEM_MESSAGE` steps matching `Task id "..." finished|was canceled with result:`. `schedule` is excluded by design; `invoke_subagent` has no terminal lifecycle marker (accepted residual). Probes: `tests/agy-transcript.probe.sh`, `plugins/seyag/hooks/run.probe.sh`.
- **`dispatch-posture-gate` (`agent_id`) — PORTED + probe**: `agy_adapter.py` `translate_in` sets `payload["agent_id"] = conv` when `rootConversationId` is non-empty and differs from `conversationId`. Caveat: `agy 1.6.5` `docs/hooks.md` omits `rootConversationId` from Common Input Fields (unverified live on child `PreToolUse`; `.claude/worktrees/` path exemption remains the fallback). Probe: `tests/agy-adapter.probe.sh`.
- **Ask hooks (live `agy 1.6.5` checks)**:
  - `ask_question` `metadata` arg: absent from live `agy 1.6.5` tool declaration (accepts only `questions`); quiet-hours urgent escape is unavailable on `agy 1.6.5` (harmless passthrough kept in `agy_adapter.py`).
  - Current step on disk at `PreToolUse`: YES — the `PLANNER_RESPONSE` step containing the tool call batch is already written (`status: DONE`) while the executing `GENERIC` step is not.
  - `created_at` / `Created At` / `Completed At` fractional digits: 0 across all 6,406 steps and 4 live `ask_question` results; all parse cleanly with `datetime.fromisoformat()`.
  - **Live bug fixed**: 3/4 live `ask_question` `GENERIC` results include `Duration: <val>` between `Completed At:` and `A1:`, causing `agy_transcript.parse_ask_answers()` to return `None`. Fixed in `agy_transcript.py` (inherited by `relay-ruling` and `session-log`) and pinned in `tests/agy-transcript.probe.sh` and `plugins/seyag/hooks/run.probe.sh`.
- **PR #1033 review follow-ups**: `.github/homes.toml` `queued-command-reader` raised `max = 4 -> 5` (writer in `agy_transcript.py`, not reader); `context-size-reminder.sh` also matches `message.id` prefix `agy-` so missing/non-int `step_index` (`agy-na`) cannot arm the hard tier (probed); `agy_adapter.py` notes all `agent_id` consumers (`dispatch-posture-gate`, `context-block-gate`, `cwd-drift-guard`, `command-rules-guard`, `handback-live-task-gate`, `push-tree-guard`, `ask-quiet-hours`, `subagent-alias-notice`; on agy `agent_id == session_id` from `conversationId`); `agy_transcript.py` records the `agy 1.6.5` capture version on `_BG_TASK_RE`/`_TASK_DONE_RE`.
<!-- SECTION:NOTES:END -->
