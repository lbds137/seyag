"""recursive-rm-guard check module.

`check(payload_text)` reproduces, byte for byte, what hooks/recursive-rm-guard.sh
printed and exited before its inline python body moved here: the jq field reads,
the loose prefilter, the delete analysis itself (the inline body, plus the
per-command `SYG_ALLOW_RM=1` approval, lib/approval_token.py: the token
approves the delete it stands in front of, not every delete in the command),
the exit-code protocol (rc 10 = allow with the safe-worktree-clean
nudge on stdout; rc 11/12/13 with hits = the block text, whose job-dir and
worktree hints the exit code selects; anything else = allow), and the block
text. The command reaches the body on fd 3 and CWD/SID reach it in the
environment, exactly as the old invocation fed them. Fail-open like the old
wrapper: no jq/python3, unparsable input or command -> (0, "", ""). An error
while judging a command that passed the prefilter is not swallowed here: it
leaves check(), and the runner blocks when run.sh runs this hook fail-closed
and allows otherwise.
"""

import io
import json
import os
import re
import shutil
import sys
import tempfile

import json_fields

# The nudge's additionalContext, byte-identical to the old wrapper's jq --arg.
NUDGE_CONTEXT = ("worktree removal is gated by safe-worktree-clean — run it first; "
                 "it removes SAFE trees on --apply")


def _bare(value):
    """jq's `// empty` in front of the shared `s` read: null AND false yield
    nothing, everything else reads like `jq -r`."""
    return "" if value is None or value is False else json_fields.s(value)


def _fields(payload_text):
    """(cmd, cwd, session_id) as the old wrapper's three jq reads produced
    them. Returns None wherever the old wrapper exited 0 (an unparsable
    payload)."""
    try:
        payload = json.loads(payload_text)
    except Exception:
        return None
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return None
    tool_input = payload.get("tool_input")
    command = tool_input.get("command") if isinstance(tool_input, dict) else None
    return (_bare(command), _bare(payload.get("cwd")),
            _bare(payload.get("session_id")))


def _run_body(cmd, cwd, session_id):
    """The moved inline body: run with the command on fd 3 (its read happens
    once, at body start) and CWD/SID in the environment, the old invocation's
    contract. fd 3 is a temp FILE, like bash's 3<<<"$CMD": a pipe would block
    past 64 KiB. The temp file is unlinked as soon as fd 3 is dup2'd, so a
    SIGKILL mid-judge leaves no path in $TMPDIR; the open fd keeps the inode
    alive for the judge's read. mkstemp and the write sit inside the
    restoring try, so an early error closes the fd, unlinks the temp file and
    restores the saved fd 3 before it leaves this function. That error, and
    any error out of the body, propagates: the command was not judged, and
    the runner decides what an unjudged command gets (lib/fail_closed.py)."""
    try:
        saved_fd3 = os.dup(3)
    except OSError:
        saved_fd3 = None
    fd = None
    tmp_path = None
    saved_stdout = None
    buf = io.StringIO()
    old_stdout = sys.stdout
    old_env = {name: os.environ[name] for name in ("CWD", "SID") if name in os.environ}
    rc = None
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
        os.environ["SID"] = session_id
        # --- the moved inline body, verbatim (os/re/sys are this module's own
        # imports; the old body's inline `import os, re, sys` would make them
        # function-local and unbind the uses above); hooks/lib is already on
        # sys.path (the one-loader contract) ---
        from approval_token import unapproved
        from delete_commands import analyze, cache_lines, cache_only, scratch_target, worktree_target
        from scratch_roots import session_roots
        from shell_quotes import command_pipelines, unwrap_runners

        # git's global options that take the next word as their value.
        GIT_VALUE_OPTS = ("-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env")


        def forced_worktree_remove(argv):
            if not argv or os.path.basename(argv[0]) != "git":
                return False
            i = 1
            while i < len(argv) and argv[i].startswith("-"):
                i += 2 if argv[i] in GIT_VALUE_OPTS else 1
            rest = argv[i:]
            return rest[:2] == ["worktree", "remove"] and any(
                a == "--force" or re.fullmatch(r"-f+", a) for a in rest[2:])


        text = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
        hits, dir_changed, relinked = analyze(text)
        hits = unapproved(hits, text, "SYG_ALLOW_RM=1")
        try:  # the nudge must never cost the block below
            ALLOW = 10 if any(forced_worktree_remove(unwrap_runners(raw)[0])
                              for pipeline in command_pipelines(text) for raw in pipeline) else 0
        except Exception:
            ALLOW = 0
        if not hits:
            sys.exit(ALLOW)
        if all(cache_only(h) for h in hits) and cache_lines(hits):
            sys.exit(ALLOW)  # cache-rm-redirect blocks these with its safe-clean message
        # The session's job scratch dir. Claude Code sets CLAUDE_JOB_DIR in the hook's environment
        # (observed on live hook processes); an interactive session without a job dir gets no exemption.
        cwd = os.environ.get("CWD", "")
        # Job tmp plus the session scratch dir (scratch-dir bin); a failure only drops an exemption.
        roots, job_dir = session_roots(
            os.environ.get("CLAUDE_JOB_DIR", ""), os.environ.get("SID", ""),
            os.environ.get("SYG_SCRATCH_ROOT", ""), os.environ.get("SYG_SCRATCH_RM_EXEMPT") != "0")
        if not relinked and all(
                cache_only(h) or scratch_target(h, roots, cwd, dir_changed, job_dir) for h in hits):
            sys.exit(ALLOW)
        for h in hits:
            line = h["line"]
            print(line if len(line) <= 160 else line[:157] + "...")
        # Exit code carries the hints: 11 = worktree target, 12 = no usable job dir, 13 = both.
        wt = worktree_target(hits)
        sys.exit((13 if wt else 12) if not job_dir else (11 if wt else 0))
    except SystemExit as exc:
        rc = exc.code
    finally:
        # Leave sys.path, the environment and fd 3 as found (the bundle runs
        # other members after this), on EVERY path — an early fd-3 setup error
        # closes the fd, unlinks the temp file and restores the saved fd 3
        # before the error leaves this function.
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
        for name in ("CWD", "SID"):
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
    return rc, buf.getvalue()


def check(payload_text):
    allow = (0, "", "")
    if shutil.which("jq") is None or shutil.which("python3") is None:
        return allow
    fields = _fields(payload_text)
    if fields is None:
        return allow
    cmd, cwd, session_id = fields
    if not cmd:
        return allow
    # Cheap prefilter, deliberately loose so the word splitter decides: an r followed anywhere later
    # by an m (rm, r\m, r''m), a -delete, or an ANSI-C / locale string that could spell either.
    if not (re.search(r"r.*m", cmd, re.S) or "-delete" in cmd or "$'" in cmd or '$"' in cmd):
        return allow

    rc, out = _run_body(cmd, cwd, session_id)
    if rc == 10:
        # "Allow, with the worktree-removal nudge": one line of
        # hookSpecificOutput.additionalContext on stdout, byte-identical to the
        # old wrapper's jq -nc construction.
        stdout = json_fields.dumps({
            "hookSpecificOutput": {
                "hookEventName": "PreToolUse",
                "additionalContext": NUDGE_CONTEXT,
            }
        })
        return (0, stdout + "\n", "")
    if rc not in (0, 11, 12, 13):
        return allow
    hits = out.rstrip("\n")
    if not hits:
        return allow

    # The exit code carries the hints: 12/13 = no usable job dir, 11/13 = worktree target.
    nojob_hint = ""
    if rc in (12, 13):
        nojob_hint = ("\n    (this session has no usable job dir: CLAUDE_JOB_DIR is unset or not a "
                      "directory in the hook, so the $CLAUDE_JOB_DIR/tmp exemption does not apply)")
    worktree_hint = ""
    if rc in (11, 13):
        worktree_hint = ("\n  - agent worktrees: safe-worktree-clean --repo <repo> [--apply] "
                         "(it judges its SAFE criteria first).")
    indented = "".join("  - " + line + "\n" for line in hits.split("\n"))
    stderr = (
        "RECURSIVE-RM GUARD — a recursive or mass delete needs the owner's approval\n"
        "\n"
        "This command deletes recursively, or many files at once:\n"
        + indented
        + "\n"
        "Gitignored data is unrecoverable once deleted, so every such delete needs approval, scratch included. Instead:\n"
        "  - put scratch in the dir `scratch-dir NAME` prints ($CLAUDE_JOB_DIR/tmp/NAME in a job); rm -r there is\n"
        "    allowed when each target is a literal path inside it (absolute, $CLAUDE_JOB_DIR/tmp/<name>, or a\n"
        "    single-assignment literal var, not an unassigned $T or $(mktemp -d)) and uses plain words\n"
        "    (no single quotes, $(...), or redirects other than >/dev/null and 2>&1);" + nojob_hint + "\n"
        "  - anywhere else, leave scratch where it is or make a NEW directory rather than emptying one;\n"
        "  - regenerable caches: safe-clean <path> (safe-clean --dry-run shows what would go)." + worktree_hint + "\n"
        "Prefix SYG_ALLOW_RM=1 ONLY for a deletion the owner approved in this conversation\n"
        "(File Deletion Protocol: list what goes, check gitignored, wait for the owner's yes).\n"
    )
    return (2, "", stderr)
