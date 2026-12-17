"""handback-live-task-gate check module.

`check(payload_text)` reproduces, byte for byte, what
hooks/handback-live-task-gate.sh printed and exited before its judge call and
state accounting moved here: the jq field reads, the id validations, the agent
transcript path build and readability check, the judge call (lib/
handback_tasks.py, UNCHANGED: it runs on import, reading the transcript from
HT_TRANSCRIPT in the environment, its contract), the clean-pass state-file
removal, the refusal count read, the cap and its knob, the count write, and the
block text. Fail-open like the old wrapper: not SubagentHandback, a missing or
invalid session or agent id, a missing or unreadable agent transcript,
unreadable or unwritable state, malformed JSON, missing jq/python3, or any
internal error -> (0, "", ""). The state is written before the refusal is
shown, so a write failure passes rather than blocking without a count.
"""

import io
import json
import os
import re
import shutil
import sys


def _shared():
    """The shared jq-parity helpers module (lib/json_fields.py, the check
    family's shared home for the jq-parity helpers), or None when the import
    fails (fail-open like the caller)."""
    lib_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    import sys
    try:
        sys.path.insert(0, lib_dir)
        import json_fields
    except Exception:
        return None
    finally:
        # Leave sys.path as found (the bundle runs other members after this):
        # drop the one entry inserted above, if it is still there.
        try:
            sys.path.remove(lib_dir)
        except ValueError:
            pass
    return json_fields


def _valid_id(value):
    """The state-key shape the wrapper validated (the way push-tree-guard
    validates its own): bare id characters, and not one of the dot names."""
    return bool(re.fullmatch(r"[A-Za-z0-9._-]+", value)) and value not in (".", "..")


def _run_judge(transcript):
    """Import the judge with the transcript path in HT_TRANSCRIPT (its
    contract; it reads the environment, not fd 3) and return what it printed:
    one `<id>\\t<label>` line per live task, or nothing. A judge failure is the
    old nonzero exit (the caller allows)."""
    lib_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    saved_stdout = os.dup(1)
    buf = io.StringIO()
    old_stdout = sys.stdout
    sys.stdout = buf
    old_env = {name: os.environ[name] for name in ("HT_TRANSCRIPT",) if name in os.environ}
    os.environ["HT_TRANSCRIPT"] = transcript
    ok = True
    try:
        sys.path.insert(0, lib_dir)
        import handback_tasks  # noqa: F401 - runs the scan on import
    except SystemExit:
        pass  # the judge's fail-open exit
    except Exception:
        ok = False
    finally:
        # Leave sys.path and the environment as found (the bundle runs other
        # members after this).
        try:
            sys.path.remove(lib_dir)
        except ValueError:
            pass
        for name in ("HT_TRANSCRIPT",):
            if name in old_env:
                os.environ[name] = old_env[name]
            else:
                os.environ.pop(name, None)
        sys.stdout = old_stdout
        os.dup2(saved_stdout, 1)
        os.close(saved_stdout)
    return buf.getvalue().rstrip("\n") if ok else None


def check(payload_text):
    allow = (0, "", "")
    if shutil.which("jq") is None or shutil.which("python3") is None:
        return allow
    shared = _shared()
    if shared is None:
        return allow
    try:
        payload = json.loads(payload_text)
    except Exception:
        return allow
    payload = shared.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return allow
    tool_name = shared.s(payload.get("tool_name"))
    session_id = shared.s(payload.get("session_id"))
    agent_id = shared.s(payload.get("agent_id"))
    transcript = shared.s(payload.get("transcript_path"))
    if tool_name != "SubagentHandback":
        return allow
    if not session_id or not agent_id or not transcript:
        return allow

    # Ids are validated the way push-tree-guard validates its own (no state and
    # no block when either id is invalid).
    if not _valid_id(session_id) or not _valid_id(agent_id):
        return allow

    agent_t = os.path.join(os.path.dirname(transcript), session_id, "subagents",
                           "agent-" + agent_id + ".jsonl")
    if not os.access(agent_t, os.R_OK):
        return allow

    live = _run_judge(agent_t)
    if live is None:
        return allow
    state_base = os.environ.get("XDG_STATE_HOME") or (
        (os.environ.get("HOME") or "") + "/.local/state")
    state_dir = state_base + "/seyag/handback-live-task-gate"
    state_file = state_dir + "/" + session_id + "/" + agent_id

    # A clean pass (no live task) clears this agent's counter, so a resumed
    # agent's next episode starts at refusal 1.
    if not live:
        try:
            os.remove(state_file)
        except OSError:
            pass  # rm -f: an absent file (or one that cannot go) stays a pass
        return allow

    count = 0
    try:
        with open(state_file, "rb") as f:
            raw = f.readline()
    except OSError:
        raw = b""
    raw = raw.decode("utf-8", "replace").rstrip("\n")  # bash `read -r` strips the newline only
    if re.fullmatch(r"[0-9]{1,9}", raw):
        count = int(raw)

    max_denies = 3
    max_raw = os.environ.get("SYG_HANDBACK_GATE_MAX_DENIES", "")
    if re.fullmatch(r"[1-9][0-9]{0,8}", max_raw):
        max_denies = int(max_raw)

    if count >= max_denies:
        return allow

    new_count = count + 1
    try:
        os.makedirs(state_dir + "/" + session_id, exist_ok=True)
        with open(state_file, "w", encoding="utf-8") as f:
            f.write(str(new_count) + "\n")
    except OSError:
        return allow

    lines = ["HANDBACK GATE — hand-back refused: background task(s) you started are still running:"]
    for entry in live.split("\n"):
        task_id, _, label = entry.partition("\t")
        if task_id:
            lines.append("    " + task_id + "  " + label)
    lines.append("Your report would reach the caller while they run, and a second hand-back after they finish is refused by the harness, so your final result would be lost.")
    lines.append("Stop each one now: load TaskStop (ToolSearch \"select:TaskStop\"), then TaskStop with task_id <id>. If you need its output, read its output file first, then stop it. Then hand back.")
    lines.append("Refusal " + str(new_count) + " of " + str(max_denies)
                 + "; after that the hand-back passes. Off switch: SYG_DISABLE=handback-tasks.")
    return (2, "", "\n".join(lines) + "\n")
