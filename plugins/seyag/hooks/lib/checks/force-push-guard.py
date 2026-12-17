"""force-push-guard check module (TASK-344 event bundle): check(payload_text)
reproduces, byte for byte, what hooks/force-push-guard.sh printed and exited
before its python judge call moved here. The judgment stays in lib/force_push.py
UNCHANGED (it runs its judge walk on import, reading the command text on fd 3,
which check() feeds, capturing what the judge prints). The field reads are
lib/json_fields.py's (the check family's shared home for the jq-parity
helpers). Fail-open like the old wrapper: malformed JSON, missing
jq/python3/git, a json_fields import failure, any internal error -> allow.
"""

import io
import json
import os
import shutil
import sys
import tempfile


def _run_judge(lib_dir, cmd, cwd, session_id):
    """Import the judge lib with the command text on fd 3 (its contract) and
    return what it printed (the ask JSON, or nothing on a silent exit). fd 3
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
    old_env = {name: os.environ[name] for name in ("CWD", "FP_SESSION") if name in os.environ}
    os.environ["CWD"] = cwd
    os.environ["FP_SESSION"] = session_id
    try:
        sys.path.insert(0, lib_dir)
        import force_push  # noqa: F401 - runs the judge walk on import
    except SystemExit:
        pass  # the judge's fail-open exit
    finally:
        # Leave sys.path as found (the bundle runs other members after this):
        # drop the one entry inserted above, if it is still there.
        try:
            sys.path.remove(lib_dir)
        except ValueError:
            pass
        for name in ("CWD", "FP_SESSION"):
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
    lib_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    try:
        sys.path.insert(0, lib_dir)
        import json_fields
    except Exception:
        return allow
    finally:
        # Leave sys.path as found (the bundle runs other members after this):
        # drop the one entry inserted above, if it is still there.
        try:
            sys.path.remove(lib_dir)
        except ValueError:
            pass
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
        result = _run_judge(lib_dir, cmd, cwd, session_id)
    except Exception:
        return allow
    result = result.rstrip("\n")  # RESULT=$(python): newlines the shell stripped.
    if not result:
        return allow
    return (0, result + "\n", "")
