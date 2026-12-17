"""discard-guard check module (TASK-344 event bundle).

`check(payload_text)` reproduces, byte for byte, what hooks/discard-guard.sh
printed and exited before its python judge call moved here: the jq field reads
(NUL-separated, NUL-stripped, trailing-newline-stripped), the bash prefilter,
the `<verdict>\t<reason>` split on the first tab with the ask fallback, and the
compact hookSpecificOutput JSON live here now. The block text in the reason is
owner-pinned and must stay byte-identical. The judgment itself stays in
lib/discard.py UNCHANGED: the module runs its judge walk on import, reading
the command text on fd 3 (the old invocation's contract), so check() feeds fd
3, captures what the judge prints, and swallows its silent exits — the same
bytes the old wrapper captured with $( ).
Fail-open like the old wrapper: malformed JSON, a non-Bash tool, no command,
missing jq/python3/git, or any internal error -> (0, "", "").
"""

import io
import json
import os
import shutil
import sys
import tempfile


def _jq_dumps(value):
    """Compact json.dumps with the old fork construction's one extra escape:
    the old wrapper emitted the ask JSON with `jq -cn --arg r "$R"` (git
    3c4132e2), and jq escapes U+007F (DEL) as \\u007f where the
    python emitter (ensure_ascii=False) emits the raw byte. Every other
    byte matches json.dumps compact with ensure_ascii=False — both escape
    only ", \\ and <0x20, with the same \\b \\f \\n \\r \\t shortcuts and
    \\u00xx lowercase hex for the rest, leaving all other non-ASCII raw
    UTF-8. The raw DEL byte is unambiguous in the dumps output, so a plain
    replace is byte-exact."""
    return json.dumps(value, separators=(",", ":"),
                      ensure_ascii=False).replace("\x7f", "\\u007f")


def _normalize_surrogates(value):
    """Normalize lone surrogates to U+FFFD — one per lone surrogate —
    recursively (dict keys and values, list items): json.loads keeps a lone
    \\ud800 escape as a lone surrogate in the str, and any later utf-8
    encode of it raises UnicodeEncodeError — here the fd-3 command write
    inside _run_judge, which check() then swallows as fail-open, so the
    hook would allow silently instead of judging. Valid text (a surrogate
    PAIR is already combined by json.loads) round-trips byte-unchanged."""
    if isinstance(value, str):
        if not any("\ud800" <= ch <= "\udfff" for ch in value):
            return value
        return "".join("\ufffd" if "\ud800" <= ch <= "\udfff" else ch
                       for ch in value)
    if isinstance(value, list):
        return [_normalize_surrogates(item) for item in value]
    if isinstance(value, dict):
        return {key: _normalize_surrogates(item) for key, item in value.items()}
    return value


def _s(value):
    """jq's `s`: null -> "", non-string -> compact JSON (jq-escaped, like the
    ask JSON), NUL bytes dropped, every trailing newline stripped."""
    if value is None:
        text = ""
    elif isinstance(value, str):
        text = value
    else:
        text = _jq_dumps(value)
    return text.replace("\x00", "").rstrip("\n")


def _run_judge(lib_dir, cmd, cwd, session_id):
    """Import the judge lib with the command text on fd 3 (its contract) and
    return what it printed: one `<verdict>\t<reason>` line, or nothing. fd 3
    is a temp FILE, like bash's 3<<<"$CMD": a pipe would block past 64 KiB,
    since the judge reads fd 3 only once, at import."""
    try:
        saved_fd3 = os.dup(3)
    except OSError:
        saved_fd3 = None
    fd, tmp_path = tempfile.mkstemp(prefix="syg-judge-cmd.")
    try:
        os.write(fd, cmd.encode("utf-8", "surrogateescape") + b"\n")
        os.close(fd)
        fd3 = os.open(tmp_path, os.O_RDONLY)
        if fd3 != 3:
            os.dup2(fd3, 3)
            os.close(fd3)
    finally:
        os.unlink(tmp_path)
    saved_stdout = os.dup(1)
    buf = io.StringIO()
    old_stdout = sys.stdout
    sys.stdout = buf
    old_env = {name: os.environ[name] for name in ("CWD", "DG_SESSION") if name in os.environ}
    os.environ["CWD"] = cwd
    os.environ["DG_SESSION"] = session_id
    try:
        sys.path.insert(0, lib_dir)
        import discard  # noqa: F401 - runs the judge walk on import
    except SystemExit:
        pass  # the judge's fail-open exit
    finally:
        # Leave sys.path as found (the bundle runs other members after this):
        # drop the one entry inserted above, if it is still there.
        try:
            sys.path.remove(lib_dir)
        except ValueError:
            pass
        for name in ("CWD", "DG_SESSION"):
            if name in old_env:
                os.environ[name] = old_env[name]
            else:
                os.environ.pop(name, None)
        sys.stdout = old_stdout
        os.dup2(saved_stdout, 1)
        os.close(saved_stdout)
        if saved_fd3 is not None:
            os.dup2(saved_fd3, 3)
            os.close(saved_fd3)
        else:
            try:
                os.close(3)
            except OSError:
                pass
    return buf.getvalue()


def check(payload_text):
    allow = (0, "", "")
    if not all(shutil.which(binary) for binary in ("jq", "python3", "git")):
        return allow
    try:
        payload = json.loads(payload_text)
        payload = _normalize_surrogates(payload)
        tool_name = _s(payload.get("tool_name"))
        cmd = _s((payload.get("tool_input") or {}).get("command")
                 if isinstance(payload.get("tool_input"), dict) else None)
        cwd = _s(payload.get("cwd"))
        session_id = _s(payload.get("session_id"))
    except Exception:
        return allow
    if tool_name != "Bash" or not cmd or not cwd:
        return allow
    if not any(word in cmd for word in ("reset", "restore", "clean", "checkout", "switch")):
        return allow

    lib_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    try:
        reason_out = _run_judge(lib_dir, cmd, cwd, session_id)
    except Exception:
        return allow
    # REASON=$(python): trailing newlines the shell strips come back here.
    reason = reason_out.rstrip("\n")
    if not reason:
        return allow

    # The judge emits "<verdict>\t<reason>"; split on the FIRST tab only (the
    # reason can itself carry a tab inside a quoted command arg). Malformed
    # non-empty output falls back to the ask (fail open, as before).
    decision = reason.split("\t", 1)[0]
    if decision in ("ask", "deny"):
        body = reason.split("\t", 1)[1]
    else:
        decision, body = "ask", reason
    stdout = _jq_dumps({
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": decision,
            "permissionDecisionReason": body,
        }
    })
    return (0, stdout + "\n", "")
