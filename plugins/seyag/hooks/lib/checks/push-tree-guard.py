"""push-tree-guard check module.

`check(payload_text)` reproduces, byte for byte, what hooks/push-tree-guard.sh
printed and exited before its judge call moved here: the jq field reads, the
raw-text prefilter, the state-key validation (no state and no block when either
id is invalid), the state-file path (the key already validated), the judge call
(lib/push_tree.py, UNCHANGED: it runs on import, reading the command on fd 3
and CWD/PT_STATE in the environment, its contract), the first-line tab split
with the three non-empty field checks, the branch reads, and the block text.
Fail-open like the old wrapper: no session id (or an invalid one), an invalid
agent id, unreadable or unwritable state, malformed JSON or missing
jq/python3/git -> (0, "", ""). An error while judging a command that passed
the prefilter is not swallowed here: it leaves check(), and the runner blocks
when run.sh runs this hook fail-closed and allows otherwise.
"""

import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

import json_fields


def _valid_id(value):
    """The state-key shape the wrapper validated: bare id characters, and not
    one of the dot names."""
    return bool(re.fullmatch(r"[A-Za-z0-9._-]+", value)) and value not in (".", "..")


def _run_judge(cmd, cwd, state_file):
    """Import the judge with the command on fd 3 (read once, at import) and
    CWD/PT_STATE in the environment, the old invocation's contract. fd 3 is a
    temp FILE, like bash's 3<<<"$CMD": a pipe would block past 64 KiB.
    The temp file is unlinked as soon as fd 3 is dup2'd, so a SIGKILL
    mid-judge leaves no path in $TMPDIR; the open fd keeps the inode alive
    for the judge's read. mkstemp and the write sit inside the restoring try,
    so an early error closes the fd, unlinks the temp file and restores the
    saved fd 3 before it leaves this function. That error, and any error out
    of the judge, propagates: the command was not judged, and the runner
    decides what an unjudged command gets (lib/fail_closed.py). None is the
    judge's own nonzero exit (the caller allows)."""
    try:
        saved_fd3 = os.dup(3)
    except OSError:
        saved_fd3 = None
    fd = None
    tmp_path = None
    saved_stdout = None
    buf = io.StringIO()
    old_stdout = sys.stdout
    old_env = {name: os.environ[name] for name in ("CWD", "PT_STATE") if name in os.environ}
    ok = True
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
        saved_stdout = os.dup(1)
        sys.stdout = buf
        os.environ["CWD"] = cwd
        os.environ["PT_STATE"] = state_file
        try:
            # hooks/lib is already on sys.path: both loaders hold it there for
            # the whole check() call (the one-loader contract).
            import push_tree  # noqa: F401 - runs the judge walk on import
        except SystemExit as exc:
            if exc.code not in (None, 0):
                # A nonzero judge exit is the judge's failure path (the
                # caller allows): the old wrapper's `|| exit 0` kept nothing
                # the judge printed before exiting.
                ok = False
            # code 0 (or None) is the judge's fail-open exit.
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
        for name in ("CWD", "PT_STATE"):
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
    try:
        payload = json.loads(payload_text)
    except Exception:
        return allow
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return allow
    tool_input = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
    tool_name = json_fields.s(payload.get("tool_name"))
    cmd = json_fields.s(tool_input.get("command"))
    cwd = json_fields.s(payload.get("cwd"))
    session_id = json_fields.s(payload.get("session_id"))
    agent_id = json_fields.s(payload.get("agent_id"))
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
