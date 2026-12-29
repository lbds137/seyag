"""worktree-branch-guard check module (TASK-438 event bundle).

`check(payload_text)` reproduces, byte for byte, what hooks/worktree-branch-
guard.sh printed and exited before its verdict rendering moved here: the jq
field reads, the raw-text prefilters (`worktree`, `add`), the judge call
(lib/worktree_branch.py, UNCHANGED: it runs on import, reading the command on
fd 3 and CWD in the environment, its contract), and the per-add verdict loop —
the 5-field tab split (a 6th field folds into steer_base, like bash `read`),
the branch match run as `[[ $branch =~ $RE ]]` IN A BASH CHILD (python re is
not ERE and cannot reproduce rc 2, the invalid-regex case), the sanitized-slug
fix candidate, and the two block heredocs byte-identical, each denied add
contributing one block to the collected stderr. The invalid-regex path emits
the additionalContext JSON (json_fields.dumps of the literal dict, byte-equal
to the old `jq -Rsc '{hookSpecificOutput: ...}'`: insertion key order, raw
UTF-8, DEL-escaped) on stdout and allows. Fail-open like the old wrapper:
malformed JSON, missing jq/python3/git, an unreadable verdict, or any internal
error -> (0, "", "").

The one departure from the old wrapper is kind `remote` (a name only a remote
has, judged by lib/worktree_branch.py): its Fix line is new text, not a copy of
an old wrapper line, and it prints the start point (field 5) where the other
kinds print `<base>`.
"""

import fnmatch
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

import json_fields
import worktree_rewrite

_DEFAULT_BRANCH_RE = "^worktree-agent-"
# `[[ $b =~ $r ]]` in a bash child: $1 the branch, $2 the ERE. set -f keeps
# globbing out of it; the rhs stays an unquoted variable so bash compiles it
# as an ERE (rc 0 match, rc 1 no-match, rc 2 invalid regex).
_ERE_SCRIPT = "b=$1 r=$2; set -f; eval '[[ $b =~ $r ]]'"

_BAD_REF_GLOBS = (".*", "/*", "-*", "*.", "*/", "*.lock", "*..*", "*//*", "*/.*", "*.lock/*")


def _ere_match(text, pattern, cache=None):
    """The wrapper's `[[ $branch =~ $RE ]] 2>/dev/null` in a bash child: its
    output (an invalid-regex error line) is discarded, like the wrapper's
    redirect; the return code is the verdict (0 match, 1 no-match, 2 invalid
    extended regex). `cache` (a dict owned by ONE check() call) memoizes
    (text, pattern) -> rc, so a denied add's repeated verdicts do not respawn
    the child; it must never be module-level."""
    if cache is not None and (text, pattern) in cache:
        return cache[(text, pattern)]
    proc = subprocess.run(["bash", "-c", _ERE_SCRIPT, "syg", text, pattern],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if cache is not None:
        cache[(text, pattern)] = proc.returncode
    return proc.returncode


def _sanitize_slug(value):
    """The wrapper's syg_sanitize_slug: non ref characters become '-', '..'
    collapses to '-', and the '.lock'/edge strip loop runs until stable."""
    s = re.sub(r"[^A-Za-z0-9._-]", "-", value)
    while ".." in s:
        s = s.replace("..", "-")
    while True:
        prev = s
        if s.endswith(".lock"):
            s = s[:-len(".lock")]
        if s.startswith("."):
            s = s[1:]
        if s.startswith("-"):
            s = s[1:]
        if s.endswith("."):
            s = s[:-1]
        if s.endswith("-"):
            s = s[:-1]
        if s == prev:
            break
    return s


def _valid_ref(ref):
    """The wrapper's syg_valid_ref: nonempty, and not one of the bad git-ref
    shapes (bash case globs, `/` an ordinary character)."""
    if not ref:
        return False
    return not any(fnmatch.fnmatchcase(ref, g) for g in _BAD_REF_GLOBS)


def _extract_prefix(branch_re):
    """The wrapper's syg_extract_prefix: a literal anchored prefix — plain
    `^<lit>` or the first alternative of `^(<lit>|...)` — trimmed where the
    character that follows makes the last prefix character optional."""
    pfx = ""
    nxt = ""
    m = re.match(r"\^([A-Za-z0-9._/-]+)(.*)$", branch_re)
    if not m:
        m = re.match(r"\^\(([A-Za-z0-9._/-]+)([?*{+][^|]*)?\|", branch_re)
    if m:
        pfx = m.group(1)
        nxt = (m.group(2) or "")[:1]
    if nxt in ("?", "*", "{"):
        pfx = pfx[:-1]
    elif nxt == "+":
        if pfx.endswith("."):
            pfx = pfx[:-1]
    return pfx


def _run_judge(cmd, cwd, rerun=False):
    """Import the judge with the command on fd 3 (read once, at import) and
    CWD in the environment, the old invocation's contract. fd 3 is a temp
    FILE, like bash's 3<<<"$CMD": a pipe would block past 64 KiB. The temp
    file is unlinked as soon as fd 3 is dup2'd, so a SIGKILL mid-judge leaves
    no path in $TMPDIR; the open fd keeps the inode alive for the judge's
    read. mkstemp and the write sit inside the restoring try, so an early
    error closes the fd, unlinks the temp file, restores the saved fd 3, and
    returns None — the old nonzero exit (the caller allows)."""
    try:
        saved_fd3 = os.dup(3)
    except OSError:
        saved_fd3 = None
    fd = None
    tmp_path = None
    saved_stdout = None
    buf = io.StringIO()
    old_stdout = sys.stdout
    old_env = {name: os.environ[name] for name in ("CWD",) if name in os.environ}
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
        try:
            # hooks/lib is already on sys.path (the one-loader contract).
            if rerun and "worktree_branch" in sys.modules:
                sys.modules["worktree_branch"]._main()
            else:
                import worktree_branch  # noqa: F401 - runs the judge walk on import
        except SystemExit as exc:
            if exc.code not in (None, 0):
                # A nonzero judge exit is the judge's failure path (the
                # caller allows): the old wrapper's `|| exit 0` kept nothing
                # the judge printed before exiting.
                ok = False
            # code 0 (or None) is the judge's fail-open exit.
    except Exception:
        ok = False
    finally:
        # Leave the environment, fd 1 and fd 3 as found (the bundle runs
        # other members after this), on EVERY path.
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
        for name in ("CWD",):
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
    tool_name = ("" if payload.get("tool_name") is None or payload.get("tool_name") is False
                 else json_fields.s(payload.get("tool_name")))
    cmd = ("" if tool_input.get("command") is None or tool_input.get("command") is False
           else json_fields.s(tool_input.get("command")))
    cwd = ("" if payload.get("cwd") is None or payload.get("cwd") is False
           else json_fields.s(payload.get("cwd")))
    if tool_name != "Bash" or not cmd:
        return allow
    if "worktree" not in cmd or "add" not in cmd:
        return allow

    result = _run_judge(cmd, cwd)
    if not result:
        return allow

    branch_re = os.environ.get("SYG_WORKTREE_BRANCH_RE") or _DEFAULT_BRANCH_RE

    stderr = ""
    branch_hits = []
    steer_count = 0
    ere_cache = {}  # (text, pattern) -> rc, THIS check() call only
    for line in result.split("\n"):
        # bash `IFS=$TAB read -r kind branch wt_path steer_main steer_base`:
        # a 6th field folds into steer_base (read hands the unsplit remainder
        # to the last variable), a shorter line leaves the rest empty.
        parts = line.split("\t", 4)
        kind = parts[0] if len(parts) > 0 else ""
        branch = parts[1] if len(parts) > 1 else ""
        wt_path = parts[2] if len(parts) > 2 else ""
        steer_main = parts[3] if len(parts) > 3 else ""
        steer_base = parts[4] if len(parts) > 4 else ""
        if not kind or not branch or not wt_path:
            continue
        branch_bad = False
        if kind != "none":
            match_rc = _ere_match(branch, branch_re, ere_cache)
            if match_rc == 0:
                pass
            elif match_rc == 2:
                text = ("worktree-branch-guard: SYG_WORKTREE_BRANCH_RE is not a valid extended regex ("
                        + branch_re
                        + "); safe-worktree-clean will HOLD every tree as branch-name until it is fixed")
                context = json_fields.dumps({
                    "hookSpecificOutput": {
                        "hookEventName": "PreToolUse",
                        "additionalContext": text,
                    }
                })
                return (0, context + "\n", "")
            else:
                branch_bad = True
        if not branch_bad and not steer_main:
            continue

        base = wt_path.rsplit("/", 1)[-1]
        slug = _sanitize_slug(base)
        if not slug:
            slug = "branch"
        cand = slug if slug.startswith("worktree-agent-") else "worktree-agent-" + slug
        if not _valid_ref(cand) or _ere_match(cand, branch_re, ere_cache) != 0:
            pfx = _extract_prefix(branch_re)
            cand = ""
            if pfx:
                cand = slug if slug.startswith(pfx) else pfx + slug

        if branch_bad:
            branch_hits.append((kind, branch, wt_path, steer_main, steer_base))
            if kind == "remote":
                if steer_base.startswith("<remote>/"):
                    remote_lead = ("several remotes have " + branch
                                   + " (git refuses without checkout.defaultRemote, or creates that branch and ignores any -b); ")
                else:
                    remote_lead = "only a remote has " + branch + ", so git creates that branch and ignores any -b; "
                if cand and _valid_ref(cand) and _ere_match(cand, branch_re, ere_cache) == 0:
                    fix = (remote_lead
                           + "name the branch " + cand + " and start from the remote ref: git worktree add -b "
                           + cand + " " + wt_path + " " + steer_base)
                else:
                    fix = (remote_lead
                           + "use a branch name matching " + branch_re
                           + " (git worktree add -b <branch> " + wt_path + " " + steer_base + ")")
            elif cand and _valid_ref(cand) and _ere_match(cand, branch_re, ere_cache) == 0:
                fix = "name the branch " + cand + ": git worktree add -b " + cand + " " + wt_path + " <base>"
            else:
                fix = "use a branch name matching " + branch_re
                if kind == "implied":
                    fix += " (git worktree add -b <branch> " + wt_path + " <base>)"
            if kind == "implied":
                fix = "without -b, git names the new branch after the directory (" + branch + "); " + fix
            stderr += (
                "WORKTREE-BRANCH GUARD — blocked: branch " + branch + " for " + wt_path
                + " does not match SYG_WORKTREE_BRANCH_RE (" + branch_re + ")\n"
                "Why: safe-worktree-clean holds a tree under .claude/worktrees/ or SYG_WORKTREE_ROOTS "
                "whose branch fails that pattern (HOLD:branch-name), so removing it later needs the "
                "owner's approval.\n"
                "Fix: " + fix + "\n"
                "Off switch: SYG_DISABLE=worktree-branch (or set SYG_WORKTREE_BRANCH_RE to the pattern "
                "your branches use).\n"
            )

        if steer_main:
            steer_count += 1
            steer_branch = cand if cand else "<branch>"
            stderr += (
                "WORKTREE-BRANCH GUARD — blocked: git worktree add target " + wt_path + " is outside "
                + steer_main + "/.claude/worktrees/ (SYG_WORKTREE_STEER=1)\n"
                "Why: new worktrees belong under the main checkout's .claude/worktrees/, where "
                "safe-worktree-clean finds them.\n"
                "Fix: git -C " + steer_main + " worktree add -b " + steer_branch + " " + steer_main
                + "/.claude/worktrees/" + slug + " " + (steer_base if steer_base else "<base>") + "\n"
                "Off switch: SYG_DISABLE=worktree-branch (or unset SYG_WORKTREE_STEER).\n"
            )

    if stderr:
        if (
            os.environ.get("SYG_WORKTREE_BRANCH_REWRITE", "1") != "0"
            and steer_count == 0
            and len(branch_hits) == 1
            and branch_hits[0][0] in ("explicit", "implied")
        ):
            rw_out = _rewrite_output(payload_text, cwd, branch_hits[0], branch_re, ere_cache)
            if rw_out:
                return (2, rw_out, stderr)
        return (2, "", stderr)
    return allow


def _rewrite_output(payload_text, cwd, hit, branch_re, ere_cache):
    """Build the rewrite candidate JSON beside a block, or "" to keep the block.

    Self-verifies the rewritten command through `_run_judge` before emitting
    `updatedInput` + `additionalContext`. Any error keeps the plain block.
    """
    try:
        tool_input = json.loads(payload_text)["tool_input"]
        command = tool_input["command"]
        if (
            not isinstance(command, str)
            or json_fields.normalize_surrogates(tool_input) != tool_input
            or json_fields.s(command) != command.rstrip("\n")
        ):
            return ""
        rewritten = worktree_rewrite.rewrite_command(
            command,
            cwd,
            hit,
            branch_re,
            lambda text, pat: _ere_match(text, pat, ere_cache),
            _valid_ref,
            _sanitize_slug,
            _extract_prefix,
        )
        if rewritten is None:
            return ""
        swapped, old_branch, new_branch = rewritten
        # Self-verify: re-judge the rewritten command; if any violation remains
        # (or the judge fails), abort the rewrite and keep the plain block.
        verify = _run_judge(swapped, cwd, rerun=True)
        if verify is None:
            return ""
        for vline in verify.split("\n"):
            vparts = vline.split("\t", 4)
            vkind = vparts[0] if len(vparts) > 0 else ""
            vbranch = vparts[1] if len(vparts) > 1 else ""
            vpath = vparts[2] if len(vparts) > 2 else ""
            vsteer = vparts[3] if len(vparts) > 3 else ""
            if not vkind or not vbranch or not vpath:
                continue
            if vsteer:
                return ""
            if vkind != "none" and _ere_match(vbranch, branch_re, ere_cache) != 0:
                return ""
        ctx = (
            "worktree-branch-guard: branch " + old_branch
            + " did not match " + branch_re
            + "; rewrote to " + new_branch
        )
        return json.dumps({
            "hookSpecificOutput": {
                "hookEventName": "PreToolUse",
                "additionalContext": ctx,
                "updatedInput": {**tool_input, "command": swapped},
            }
        }) + "\n"
    except Exception:
        return ""
