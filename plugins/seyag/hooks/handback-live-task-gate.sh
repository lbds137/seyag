#!/usr/bin/env bash
# PreToolUse hook (matcher: SubagentHandback): refuse a subagent's hand-back
# while background tasks it started still run. Component `handback-tasks`;
# `SYG_DISABLE=handback-tasks` turns it off. At most SYG_HANDBACK_GATE_MAX_DENIES
# refusals per agent (default 3), then the hand-back passes.
#
# WHY:
#   A subagent that starts a background task (Bash run_in_background, Monitor or
#   async Agent) and hands back while it runs gets parked by the harness. When
#   the task finishes the agent resumes, and its second SubagentHandback is refused ("one report
#   per result"), so the final report is lost. SubagentStop is too late: the
#   report is already delivered through the SubagentHandback call by then. A
#   PreToolUse deny on SubagentHandback holds the report (live captures on
#   Claude Code 2.1.330, TASK-118).
#
# THE RULE (judged by `hooks/lib/handback_tasks.py` on the agent's own
# transcript, `<dir of transcript_path>/<session_id>/subagents/agent-<agent_id>.jsonl`):
#   - A task is owned when a user entry's toolUseResult carries a
#     backgroundTaskId (Bash), a taskId with a persistent key (Monitor), or
#     isAsync true with an agentId (async Agent). It is ended when a
#     task-notification names it (unless that text's status is running or
#     pending, or it is a status-less Monitor event with no harness
#     stopped/timed out/expired notice), or when a TaskStop or KillShell
#     call on it has a result whose text says "Successfully stopped task" or
#     "is not running". Any other result leaves it live. Owned and not ended = live.
#   - Any live task refuses the hand-back (exit 2, the ids and labels on stderr),
#     up to the cap. The harness's PreToolUse payload has no background_tasks
#     field, so the agent's own transcript is the only source.
#   - A hand-back with no live task passes and clears that agent's refusal count,
#     so the next episode of a resumed agent starts at refusal 1.
#   - Other agents' tasks never block: only the agent's own transcript is read.
#
# KNOWN BOUNDS:
#   - Bash run_in_background, Monitor and async Agent launches are recognised.
#     An agent resumed by SendMessage after its completion notice is not counted
#     again.
#   - Notification statuses other than completed (failed, killed) are unobserved;
#     any status except running or pending is taken as terminal.
#   - The cap is per (session, agent) and counted in a state file at
#     <state>/seyag/handback-live-task-gate/<session>/<agent>: a denied
#     hand-back that is never re-sent leaves the count where it is. The file is
#     removed on a clean pass, so it stays only for an agent that hit the cap or
#     never re-sent; nothing prunes it otherwise.
#   - The hook reads transcripts, not live process state, so a task that died
#     without a notification or a TaskStop, or a Monitor or agent whose end
#     notice never reaches the transcript, stays live until the cap.
#
# FAIL-OPEN:
#   Not SubagentHandback, a missing or invalid session or agent id, a missing or
#   unreadable agent transcript, unreadable or unwritable state, malformed JSON,
#   missing jq/python3, or any internal error -> exit 0 with nothing on stdout
#   or stderr. The state is written before the refusal is shown, so a write
#   failure passes rather than blocking without a count.
#
# Fixture check: run hooks/handback-live-task-gate.probe.sh after ANY edit.

set -uo pipefail

syg_drain_stdin() { IFS= read -r -d '' _ || true; }

type -P jq python3 >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

TOOL_NAME='' SESSION_ID='' AGENT_ID='' TRANSCRIPT=''
{
  IFS= read -r -d '' TOOL_NAME \
    && IFS= read -r -d '' SESSION_ID \
    && IFS= read -r -d '' AGENT_ID \
    && IFS= read -r -d '' TRANSCRIPT
} < <(jq -j '
  def s: if . == null then "" elif type == "string" then . else tostring end
    | split(([0]|implode)) | join("")
    | ([10]|implode) as $nl | until((endswith($nl)|not); .[:-1]);
  "\(.tool_name | s)\u0000\(.session_id | s)\u0000\(.agent_id | s)\u0000\(.transcript_path | s)\u0000"
' <<<"$INPUT" 2>/dev/null) || exit 0
[ "$TOOL_NAME" = "SubagentHandback" ] || exit 0
[ -n "$SESSION_ID" ] && [ -n "$AGENT_ID" ] && [ -n "$TRANSCRIPT" ] || exit 0

# Ids are validated the way push-tree-guard validates its own (no state and no
# block when either id is invalid).
[[ "$SESSION_ID" =~ ^[A-Za-z0-9._-]+$ ]] && [ "$SESSION_ID" != "." ] && [ "$SESSION_ID" != ".." ] || exit 0
[[ "$AGENT_ID" =~ ^[A-Za-z0-9._-]+$ ]] && [ "$AGENT_ID" != "." ] && [ "$AGENT_ID" != ".." ] || exit 0

AGENT_T="$(dirname "$TRANSCRIPT")/$SESSION_ID/subagents/agent-$AGENT_ID.jsonl"
[ -r "$AGENT_T" ] || exit 0

# The reads, id validations and transcript check above keep python off the fork
# path for a call that cannot hit; lib/checks/handback-live-task-gate.py's
# check() repeats them and holds the rest (the judge call, the state-file
# accounting and the block text). This wrapper delegates the captured payload
# and exits with its rc. The same check() runs in-process in event-bundle mode
# (run.sh --event with runner: "python", lib/event_bundle.py).
HOOKS_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/handback-live-task-gate <<<"$INPUT"
