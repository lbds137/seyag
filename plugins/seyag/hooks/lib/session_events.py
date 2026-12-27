"""SYG_EVENT_CMD: hand the configured command one JSON line per session event.

`python3 -I "${SYG_PY_CACHE_ARG:--B}" "$DIR/lib/session_events.py" EVENT` with the
hook payload on stdin. hooks/run.sh starts it in the background, with every stream
redirected, once the event is known not to be blocked, and never waits for it.

Each line is {"ts","session_id","cwd","kind","detail"} (ts: UTC, second precision):
    ask-open         PreToolUse of AskUserQuestion; detail: the first question's
                     text, cut at DETAIL_MAX characters
    handoff-written  Stop whose turn wrote a handoff; detail: the file, or "" for a
                     command write (never the command's text)
    pick-named       Stop whose turn carries a boundary pick; detail: clear, compact
                     or keep
    idle             every Stop, always the last line; detail: ""

What counts as a handoff or a pick is the handoff-pick-check gate's own reading
(handoff_scan). With SYG_PICK_CMD set the pick is the turn's last call of it; on a
turn that wrote a handoff, only a call made from the write on counts. Without it the pick is a token in the closing text, and only on a turn that wrote a
handoff, the one case where the gate reads the closing for a pick: `keep` is an
ordinary word anywhere else.

The command runs as `bash -c` in its own session, once per line, one after the
other, its output discarded. One still running after CMD_TIMEOUT seconds has its
process group killed. Every error is swallowed: nothing here can reach the hooks.
"""

import json
import os
import signal
import subprocess
import sys
from datetime import datetime, timezone

CMD_TIMEOUT = 5
DETAIL_MAX = 500


def turn_events(payload):
    """[(kind, detail)] for the handoff and the pick of the turn that just ended."""
    import handoff_scan
    from turn_scan import closing_text

    path = payload.get("transcript_path")
    records = handoff_scan.load_offset_records(path) if isinstance(path, str) and path else None
    start = handoff_scan.turn_start_index(records) if records else None
    if start is None:
        return []
    turn = records[start:]
    events = []
    write = handoff_scan.newest_handoff_write(turn, handoff_scan.load_config(os.environ))
    if write is not None:
        events.append(("handoff-written", write[1]))
    words = handoff_scan.parse_emitter(os.environ.get("SYG_PICK_CMD", ""))
    pick = None
    if words is not None:
        for off, word in handoff_scan.emitter_calls(turn, words, handoff_scan.tool_error_map(records)):
            if write is None or off >= write[0]:  # the gate's rule: a pick before the write is stale
                pick = word  # the last call wins
    elif write is not None:
        lam = payload.get("last_assistant_message")
        closing = closing_text([entry for _, entry in turn], lam if isinstance(lam, str) else "")
        pick = handoff_scan.text_pick(closing)
    if pick:
        events.append(("pick-named", pick))
    return events


def first_question(payload):
    try:
        text = payload["tool_input"]["questions"][0]["question"]
    except (KeyError, IndexError, TypeError):
        return ""
    return text[:DETAIL_MAX] if isinstance(text, str) else ""


def events_for(event, payload):
    if event == "PreToolUse":
        return [("ask-open", first_question(payload))]
    if event != "Stop":
        return []
    try:
        events = turn_events(payload)
    except Exception:
        events = []  # an unreadable turn still ended
    return events + [("idle", "")]


def deliver(cmd, line):
    try:
        proc = subprocess.Popen(
            ["bash", "-c", cmd],
            stdin=subprocess.PIPE,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    except OSError:
        return
    try:
        proc.communicate(line, timeout=CMD_TIMEOUT)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            pass
        proc.wait()
    except OSError:
        proc.wait()


def main(argv):
    cmd = os.environ.get("SYG_EVENT_CMD", "")
    if len(argv) != 1 or not cmd.strip():
        return
    try:
        os.setsid()  # outlive a kill of the dispatcher's process group
    except OSError:
        pass
    payload = json.loads(sys.stdin.buffer.read())
    if not isinstance(payload, dict):
        return
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    ts = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    session_id = payload.get("session_id")
    cwd = payload.get("cwd")
    for kind, detail in events_for(argv[0], payload):
        record = {
            "ts": ts,
            "session_id": session_id if isinstance(session_id, str) else "",
            "cwd": cwd if isinstance(cwd, str) else "",
            "kind": kind,
            "detail": detail,
        }
        deliver(cmd, (json.dumps(record) + "\n").encode("ascii"))


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except Exception:
        pass
