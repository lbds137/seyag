"""push-tree-guard check module.

`check(payload_text)` reproduces, byte for byte, what hooks/push-tree-guard.sh
printed and exited before its judge call moved here: the jq field reads, the
raw-text prefilter, the state-key validation (no state and no block when either
id is invalid), the state-file path (the key already validated), the judge call
(lib/push_tree.py, UNCHANGED: it runs on import, reading the command on fd 3
and CWD/PT_STATE in the environment, its contract), the first-line tab split
with the three non-empty field checks, the branch reads, and the block text.
Fail-open like the old wrapper: no session id (or an invalid one), an invalid
agent id, unreadable or unwritable state, malformed JSON, missing
jq/python3/git, or any internal error -> (0, "", "").
"""

import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile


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
    """The state-key shape the wrapper validated: bare id characters, and not
    one of the dot names."""
    return bool(re.fullmatch(r"[A-Za-z0-9._-]+", value)) and value not in (".", "..")


def _run_judge(cmd, cwd, state_file):
    """Import the judge with the command on fd 3 (read once, at import) and
    CWD/PT_STATE in the environment, the old invocation's contract. fd 3 is a
    temp FILE, like bash's 3<<<"$CMD": a pipe would block past 64 KiB. Returns
    what the judge printed, or None when it failed, which is the old nonzero
    exit (the caller allows)."""
    lib_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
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
    old_env = {name: os.environ[name] for name in ("CWD", "PT_STATE") if name in os.environ}
    os.environ["CWD"] = cwd
    os.environ["PT_STATE"] = state_file
    ok = True
    try:
        sys.path.insert(0, lib_dir)
        import push_tree  # noqa: F401 - runs the judge walk on import
    except SystemExit:
        pass  # the judge's fail-open exit
    except Exception:
        ok = False
    finally:
        # Leave sys.path, the environment and fd 3 as found (the bundle runs
        # other members after this).
        try:
            sys.path.remove(lib_dir)
        except ValueError:
            pass
        for name in ("CWD", "PT_STATE"):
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
    return buf.getvalue() if ok else None


def _branch_of(top):
    """`git -C <top> branch --show-current`, its trailing newline stripped like
    the old command substitution; an empty read (a detached HEAD, or a failed
    call) reads as (detached HEAD)."""
    try:
        proc = subprocess.run(["git", "-C", top, "branch", "--show-current"],
                              capture_output=True)
        branch = proc.stdout.decode("utf-8", "replace").rstrip("\n")
    except (OSError, subprocess.SubprocessError):
        branch = ""
    return branch or "(detached HEAD)"


def check(payload_text):
    allow = (0, "", "")
    if not all(shutil.which(binary) for binary in ("jq", "python3", "git")):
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
    tool_input = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
    tool_name = shared.s(payload.get("tool_name"))
    cmd = shared.s(tool_input.get("command"))
    cwd = shared.s(payload.get("cwd"))
    session_id = shared.s(payload.get("session_id"))
    agent_id = shared.s(payload.get("agent_id"))
    if tool_name != "Bash" or not cmd or not cwd:
        return allow
    if not ("commit" in cmd or "push" in cmd or re.search(r"pr.*create", cmd, re.S)):
        return allow

    # State key, validated the way the wrapper validated its own (no state when
    # either id is invalid: nothing recorded, nothing blocked).
    if not _valid_id(session_id):
        return allow
    key = session_id
    if agent_id:
        if not _valid_id(agent_id):
            return allow
        key = session_id + "." + agent_id
    state_base = os.environ.get("XDG_STATE_HOME") or (
        (os.environ.get("HOME") or "") + "/.local/state")
    state_file = state_base + "/seyag/push-tree-guard/" + key

    result = _run_judge(cmd, cwd, state_file)
    if not result:
        return allow
    # The bash `IFS=$TAB read -r label commit_top push_top` read the FIRST line
    # only; the judge prints at most one, three tab-separated fields.
    parts = result.split("\n", 1)[0].split("\t")
    label = parts[0]
    commit_top = parts[1] if len(parts) > 1 else ""
    push_top = parts[2] if len(parts) > 2 else ""
    if not label or not commit_top or not push_top:
        return allow

    b1 = _branch_of(commit_top)
    b2 = _branch_of(push_top)
    stderr = (
        "PUSH-TREE GUARD — blocked once: '" + label + "' runs in a different worktree than this session's last commit\n"
        "    last commit in: " + commit_top + " (branch '" + b1 + "')\n"
        "    this command in: " + push_top + " (branch '" + b2 + "')\n"
        "If you meant the committed tree: anchor it (git -C \"" + commit_top + "\" push ..., or cd \"" + commit_top + "\" first).\n"
        "If this tree is right, re-run the same command: it passes (warn-once per commit tree and push tree).\n"
        "Off switch: SYG_DISABLE=push-tree.\n"
    )
    return (2, "", stderr)
