"""force-push-guard check module (TASK-344 event bundle): check(payload_text)
reproduces, byte for byte, what hooks/force-push-guard.sh printed and exited
before its python judge call moved here. The judgment stays in lib/force_push.py
UNCHANGED (it runs its judge walk on import, reading the command text on fd 3,
which check() feeds, capturing what the judge prints). The field reads are
lib/json_fields.py's (the check family's shared home for the jq-parity
helpers, imported at module top — a load failure is an allow, the way both
check runners fail open). Fail-open like the old wrapper: malformed JSON,
missing jq/python3/git, any internal error -> allow.
"""

import io
import json
import os
import shutil
import sys
import tempfile

import json_fields


def _run_judge(cmd, cwd, session_id):
    """Import the judge lib with the command text on fd 3 (its contract) and
    return what it printed (the ask or deny JSON, or nothing on a silent exit). fd 3
    is a temp FILE, like bash's 3<<<"$CMD": a pipe would block past 64 KiB,
    since the judge reads fd 3 only once, at import. The temp file is
    unlinked as soon as fd 3 is dup2'd, so a SIGKILL mid-judge leaves no
    path in $TMPDIR; the open fd keeps the inode alive for the judge's read.
    mkstemp and the write sit inside the restoring try, so an early error
    closes the fd, unlinks the temp file, restores the saved fd 3, and
    returns "" (the caller allows, as it allowed the old raise). A judge
    import failure still propagates, like the old code, so the caller's own
    except keeps a printed-then-raised verdict from leaking."""
    try:
        saved_fd3 = os.dup(3)
    except OSError:
        saved_fd3 = None
    fd = None
    tmp_path = None
    saved_stdout = None
    buf = io.StringIO()
    old_stdout = sys.stdout
    old_env = {name: os.environ[name] for name in ("CWD", "FP_SESSION") if name in os.environ}
    setup_failed = False
    try:
        try:
            fd, tmp_path = tempfile.mkstemp(prefix="syg-judge-cmd.")
            os.write(fd, cmd.encode("utf-8", "surrogateescape") + b"\n")
            os.close(fd)
            fd = None
            fd3 = os.open(tmp_path, os.O_RDONLY)
            if fd3 != 3:
                os.dup2(fd3, 3)
                os.close(fd3)
            os.unlink(tmp_path)  # fd 3 keeps the inode alive for the judge's read
            tmp_path = None      # the finally's guarded unlink becomes a no-op
        except Exception:
            setup_failed = True
        if not setup_failed:
            saved_stdout = os.dup(1)
            sys.stdout = buf
            os.environ["CWD"] = cwd
            os.environ["FP_SESSION"] = session_id
            # hooks/lib is already on sys.path (the one-loader contract).
            import force_push  # noqa: F401 - runs the judge walk on import
    except SystemExit as exc:
        if exc.code not in (None, 0):
            # A nonzero judge exit is the judge's failure path: the old
            # wrapper's `|| exit 0` kept nothing it printed before exiting,
            # so the buffered partial verdict is dropped too.
            buf = io.StringIO()
    finally:
        # Leave the environment and fd 3 as found (the bundle runs other
        # members after this), on EVERY path — early errors included.
        if fd is not None:
            try:
                os.close(fd)
            except OSError:
                pass
        if tmp_path is not None:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass
        if saved_stdout is not None:
            sys.stdout = old_stdout
            os.dup2(saved_stdout, 1)
            os.close(saved_stdout)
        for name in ("CWD", "FP_SESSION"):
            if name in old_env:
                os.environ[name] = old_env[name]
            else:
                os.environ.pop(name, None)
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
        payload = json_fields.normalize_surrogates(payload)
        tool_name = json_fields.s(payload.get("tool_name"))
        cmd = json_fields.s((payload.get("tool_input") or {}).get("command")
                            if isinstance(payload.get("tool_input"), dict) else None)
        cwd = json_fields.s(payload.get("cwd"))
        session_id = json_fields.s(payload.get("session_id"))
    except Exception:
        return allow
    if tool_name != "Bash" or not cmd or not cwd:
        return allow
    if "push" not in cmd:
        return allow

    try:
        result = _run_judge(cmd, cwd, session_id)
    except Exception:
        return allow
    result = result.rstrip("\n")  # RESULT=$(python): newlines the shell stripped.
    if not result:
        return allow
    return (0, result + "\n", "")
