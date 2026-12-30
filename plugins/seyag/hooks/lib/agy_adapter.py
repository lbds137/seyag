"""Generic Antigravity (agy) hook payload/response adapter for hooks/run.sh.

Translates native Antigravity hook stdin JSON into Claude Code's normalized
hook payload shape (`in`), and translates run.sh's merged event-mode output
back into Antigravity's JSON hook response contract (`out`).

Pure Python 3 standard library; no third-party dependencies.
"""

import argparse
import json
import os
import re
import sys


def _resolve_event(data, explicit_event):
    raw = (
        explicit_event
        if isinstance(explicit_event, str) and explicit_event
        else data.get("hookEventName")
    )
    if not isinstance(raw, str) or not raw:
        return ""
    if raw == "PreToolUse":
        return "PreToolUse"
    if raw == "PostToolUse":
        err = data.get("error")
        if isinstance(err, str) and err.strip():
            return "PostToolUseFailure"
        return "PostToolUse"
    if raw == "SessionStart":
        return "SessionStart"
    if raw == "PreInvocation":
        return "UserPromptSubmit"
    if raw == "Stop":
        return "Stop"
    return raw


def _resolve_cwd(data):
    cwd = data.get("cwd")
    if isinstance(cwd, str) and cwd:
        return cwd
    wp = data.get("workspacePaths")
    if isinstance(wp, list):
        for entry in wp:
            if isinstance(entry, str) and entry:
                return entry
    return ""


def _normalize_questions(raw):
    if not isinstance(raw, list):
        return []
    normalized = []
    for q in raw:
        if not isinstance(q, dict):
            normalized.append(q)
            continue
        nq = dict(q)
        opts = nq.get("options")
        if isinstance(opts, list):
            nq["options"] = [
                {"label": opt} if isinstance(opt, str) else opt
                for opt in opts
            ]
        normalized.append(nq)
    return normalized


def _map_tool_call(tc):
    name = tc.get("name") if isinstance(tc.get("name"), str) else ""
    args = tc.get("args") if isinstance(tc.get("args"), dict) else {}

    if name == "run_command":
        return "Bash", {"command": args.get("CommandLine", "")}

    if name == "edit_file":
        edits = args.get("Edits")
        if isinstance(edits, list):
            dict_edits = [e for e in edits if isinstance(e, dict)]
            if dict_edits:
                return "MultiEdit", {
                    "file_path": args.get("Path", ""),
                    "edits": [
                        {
                            "old_string": e.get("Target", ""),
                            "new_string": e.get("Replacement", ""),
                        }
                        for e in dict_edits
                    ],
                }
        return "Edit", {
            "file_path": args.get("Path", ""),
            "old_string": args.get("Target", ""),
            "new_string": args.get("Replacement", ""),
        }

    if name == "write_file":
        file_path = args.get("Path") or args.get("TargetFile") or ""
        content = (
            args["Content"]
            if isinstance(args.get("Content"), str)
            else (
                args["CodeContent"]
                if isinstance(args.get("CodeContent"), str)
                else ""
            )
        )
        return "Write", {"file_path": file_path, "content": content}

    if name == "read_file":
        return "Read", {"file_path": args.get("Path", "")}

    if name == "ask_question":
        tool_input = {"questions": _normalize_questions(args.get("questions"))}
        # ask-quiet-hours reads metadata.source for its urgent escape. Live
        # agy 1.6.5 ask_question declares no metadata arg; passthrough stays
        # harmless in case a later agy adds it.
        if isinstance(args.get("metadata"), dict):
            tool_input["metadata"] = args["metadata"]
        return "AskUserQuestion", tool_input

    if name == "invoke_subagent":
        tool_input = {
            "prompt": args.get("Prompt", ""),
            "subagent_type": args.get("TypeName", ""),
            "description": args.get("Role", ""),
        }
        model = args.get("Model")
        if isinstance(model, str) and model:
            tool_input["model"] = model
        if args.get("Workspace") in ("branch", "share"):
            tool_input["isolation"] = "worktree"
        return "Agent", tool_input

    if name == "send_message":
        return "SendMessage", {
            "to": args.get("Recipient", ""),
            "message": args.get("Message", ""),
        }

    # Only the kill action maps (to TaskStop, which handback_tasks reads);
    # every other manage_task action stays raw.
    if name == "manage_task" and args.get("Action") == "kill":
        return "TaskStop", {"task_id": args.get("TaskId", "")}

    return name, args


def _resolve_session_id(data):
    conv_id = data.get("conversationId")
    if isinstance(conv_id, str) and conv_id.strip():
        return conv_id.strip()
    for env_key in ("SYG_SESSION_ID", "ANTIGRAVITY_CONVERSATION_ID"):
        val = os.environ.get(env_key, "")
        if isinstance(val, str) and re.fullmatch(r"[A-Za-z0-9_-]{1,128}", val.strip()):
            return val.strip()
    return ""


def _transcript_events():
    """Events on which the agy transcript is converted (SYG_AGY_TRANSCRIPT_EVENTS:
    comma-separated names, default Stop; `off` or an empty value disables).
    While the set is non-empty, a PreToolUse ask call converts too."""
    raw = os.environ.get("SYG_AGY_TRANSCRIPT_EVENTS")
    if raw is None:
        raw = "Stop"
    raw = raw.strip()
    if not raw or raw.lower() == "off":
        return set()
    return {part.strip() for part in raw.split(",") if part.strip()}


def _maybe_convert_transcript(data, payload, event):
    """Point payload["transcript_path"] at a Claude-shape copy of the agy
    step-record transcript when the event (a listed one, or a PreToolUse
    AskUserQuestion call while any is listed) and, on Stop, the termination and
    conversation allow. Skipping is deliberate (raw path kept, nothing printed); a conversion
    failure keeps the raw path and says so on stderr, never raises."""
    events = _transcript_events()
    ask_call = event == "PreToolUse" and payload.get("tool_name") == "AskUserQuestion"
    if not events or (event not in events and not ask_call):
        return
    if event == "Stop":
        # Only a clean end of the driver's turn: a cancel, error, step limit or
        # terminal step must never be re-entered by a gate's `continue`.
        if data.get("terminationReason") != "NO_TOOL_CALL":
            return
        err = data.get("error")
        if err is not None and err != "":
            return
        conv = data.get("conversationId")
        root = data.get("rootConversationId")
        # A child subagent's Stop is not the driver's turn end. Unmeasured whether
        # agy sends child Stops to plugin hooks; the check is cheap insurance.
        # A child's ask still converts, into its own copy, and is judged on its
        # own records.
        if root not in (None, "") and root != conv:
            return
    src = payload.get("transcript_path")
    if not isinstance(src, str) or not src or not os.path.isfile(src):
        return
    if not payload.get("session_id"):
        return
    try:
        here = os.path.dirname(os.path.realpath(__file__))
        if here not in sys.path:
            sys.path.insert(0, here)
        import agy_transcript  # lazy: a call that does not convert pays nothing

        out, state = agy_transcript.converted_path(
            payload["session_id"], os.stat(src).st_ino
        )
        agy_transcript.convert_file(src, out, state, _map_tool_call)
    except Exception as exc:  # never raise out of the adapter
        sys.stderr.write(
            f"agy_adapter: transcript conversion failed ({type(exc).__name__}: {exc}); "
            "transcript-reading gates see the raw agy transcript\n"
        )
        return
    payload["transcript_path"] = out
    payload["agy_transcript_path"] = src


def translate_in(data, explicit_event=""):
    event = _resolve_event(data, explicit_event)
    cwd = _resolve_cwd(data)

    transcript = data.get("transcriptPath")
    payload = {
        "session_id": _resolve_session_id(data),
        "transcript_path": transcript if isinstance(transcript, str) else "",
        "cwd": cwd,
        "hook_event_name": event,
    }
    # When agy supplies a rootConversationId distinct from conversationId, mark
    # the call as a subagent. Hooks reading agent_id: dispatch-posture-gate
    # (exempts edits), context-block-gate (drops tool_use_id), cwd-drift-guard,
    # command-rules-guard, handback-live-task-gate, push-tree-guard,
    # ask-quiet-hours and subagent-alias-notice (scoping state/markers). On agy
    # agent_id equals session_id (both come from conversationId).
    # Note: agy 1.6.5 docs/hooks.md omits rootConversationId from Common Input
    # Fields; worktree path exemption remains the fallback.
    conv = data.get("conversationId")
    root = data.get("rootConversationId")
    if (
        isinstance(conv, str)
        and conv.strip()
        and isinstance(root, str)
        and root.strip()
        and root.strip() != conv.strip()
    ):
        payload["agent_id"] = conv.strip()

    tc = data.get("toolCall")
    if isinstance(tc, dict):
        if isinstance(tc.get("id"), str):
            payload["tool_use_id"] = tc["id"]
        tool_name, tool_input = _map_tool_call(tc)
        payload["tool_name"] = tool_name
        payload["tool_input"] = tool_input

    if event == "PostToolUseFailure":
        payload["error"] = data.get("error", "")
        payload["is_interrupt"] = False
    elif event == "SessionStart":
        payload["source"] = "startup"
    elif event == "UserPromptSubmit":
        last_input = data.get("lastUserInput")
        payload["prompt"] = last_input if isinstance(last_input, str) else ""
    elif event == "Stop":
        cont = data.get("continuationActive") is True
        exec_num = data.get("executionNum")
        exec_active = (
            isinstance(exec_num, int)
            and not isinstance(exec_num, bool)
            and exec_num > 0
        ) or (
            isinstance(exec_num, str)
            and exec_num.strip().isdigit()
            and int(exec_num.strip()) > 0
        )
        payload["stop_hook_active"] = cont or exec_active

    return {"event": event, "cwd": cwd, "payload": payload}


def _first_non_blank(*values):
    for val in values:
        if isinstance(val, str):
            stripped = val.strip()
            if stripped:
                return stripped
    return None


def _read_optional_file(path):
    if not path:
        return ""
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return ""


_AGY_ASK_DENY_NOTE = (
    "Denied, not asked: agy can run a command without showing this prompt. "
    "Ask the owner; if they agree, they run it themselves. "
    "(SYG_AGY_ASK=ask sends a prompt instead, for an agy whose toolPermission is request-review.)"
)


def translate_out(event, rc, out_text, err_text):
    j = None
    if isinstance(out_text, str) and out_text.strip():
        try:
            parsed = json.loads(out_text)
            if isinstance(parsed, dict):
                j = parsed
        except json.JSONDecodeError:
            j = None

    hso_raw = j.get("hookSpecificOutput") if j else None
    hso = hso_raw if isinstance(hso_raw, dict) else {}
    pd = hso.get("permissionDecision")

    if event == "PreToolUse":
        if rc == 2 or pd == "deny" or (j and j.get("decision") == "block"):
            reason = (
                _first_non_blank(
                    hso.get("permissionDecisionReason"),
                    j.get("reason") if j else None,
                    err_text,
                    out_text,
                )
                or "blocked by seyag hook"
            )
            return {"decision": "deny", "reason": reason}
        if pd == "ask":
            reason = (
                _first_non_blank(
                    hso.get("permissionDecisionReason"),
                    err_text,
                )
                or "confirmation required by seyag hook"
            )
            # agy runs a command with no prompt under toolPermission always-proceed,
            # and this adapter cannot read that setting, so an ask is a deny unless
            # the user opts in with SYG_AGY_ASK=ask.
            if os.environ.get("SYG_AGY_ASK", "").strip().lower() == "ask":
                return {"decision": "force_ask", "reason": reason}
            return {"decision": "deny", "reason": reason + "\n\n" + _AGY_ASK_DENY_NOTE}
        return {"decision": "allow"}

    if event in ("SessionStart", "UserPromptSubmit"):
        if rc != 0:
            return {}
        parts = []
        if j is not None:
            ctx = hso.get("additionalContext")
            if isinstance(ctx, str) and ctx.strip():
                parts.append(ctx.strip())
            sys_msg = j.get("systemMessage")
            if isinstance(sys_msg, str) and sys_msg.strip():
                parts.append(sys_msg.strip())
        else:
            if isinstance(out_text, str) and out_text.strip():
                parts.append(out_text.strip())
        if parts:
            text = "\n\n".join(parts)
            # run.sh writes this same shape by hand in its no-jq SessionStart branch; keep the two alike.
            return {"injectSteps": [{"systemMessage": {"systemMessage": text}}]}
        return {}

    if event == "Stop":
        if rc == 2 or (j and j.get("decision") == "block"):
            # Stop prefers err_text ahead of j.reason: run.sh event mode turns any
            # blocking Stop hook (exit 2 or JSON decision:"block") into rc=2 with
            # MERGED_OUT="" and block text in MERGED_ERR (keeping j.reason as a
            # fallback for direct callers), whereas PreToolUse checks structured
            # permissionDecisionReason / j.reason first.
            reason = (
                _first_non_blank(
                    err_text,
                    j.get("reason") if j else None,
                    out_text,
                )
                or "stopped by seyag hook"
            )
            return {"decision": "continue", "reason": reason}
        return {}

    return {}


def _cmd_in(args):
    raw = sys.stdin.read()
    try:
        data = json.loads(raw)
    except json.JSONDecodeError as exc:
        sys.stderr.write(f"agy_adapter: invalid JSON input: {exc}\n")
        return 1
    if not isinstance(data, dict):
        sys.stderr.write("agy_adapter: input JSON must be an object\n")
        return 1
    result = translate_in(data, args.event or "")
    sys.stdout.write(json.dumps(result) + "\n")
    return 0


def _cmd_convert(args):
    """stdin {"raw": <agy payload>, "payload": <translated payload>}; prints the
    payload, transcript-converted when the knobs allow. Unreadable input prints
    nothing (rc 1); the caller keeps its own payload."""
    try:
        doc = json.loads(sys.stdin.read())
        raw = doc["raw"]
        payload = doc["payload"]
        if not isinstance(raw, dict) or not isinstance(payload, dict):
            return 1
    except (ValueError, KeyError, TypeError) as exc:
        sys.stderr.write(f"agy_adapter: invalid convert input: {exc}\n")
        return 1
    _maybe_convert_transcript(raw, payload, args.event or "")
    sys.stdout.write(json.dumps(payload) + "\n")
    return 0


def _cmd_out(args):
    try:
        rc = int(args.rc)
    except (TypeError, ValueError):
        rc = 0
    out_text = _read_optional_file(args.out_file)
    err_text = _read_optional_file(args.err_file)
    result = translate_out(args.event or "", rc, out_text, err_text)
    sys.stdout.write(json.dumps(result) + "\n")
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(prog="agy_adapter.py")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_in = sub.add_parser("in")
    p_in.add_argument("--event", default="")

    p_conv = sub.add_parser("convert")
    p_conv.add_argument("--event", default="")

    p_out = sub.add_parser("out")
    p_out.add_argument("--event", default="")
    p_out.add_argument("--rc", default="0")
    p_out.add_argument("--out-file", default="")
    p_out.add_argument("--err-file", default="")

    args = parser.parse_args(argv)
    if args.cmd == "in":
        return _cmd_in(args)
    if args.cmd == "convert":
        return _cmd_convert(args)
    if args.cmd == "out":
        return _cmd_out(args)
    return 1


if __name__ == "__main__":
    sys.exit(main())
