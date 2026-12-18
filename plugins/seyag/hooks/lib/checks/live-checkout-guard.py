"""live-checkout-guard check module (TASK-438 cohort 3).

One module serves BOTH events.json rows (the Bash matcher and the
Edit|Write|MultiEdit|NotebookEdit matcher): `check(payload_text)` reproduces
what hooks/live-checkout-guard.sh did after its fast path — the jq-parity field
reads (json_fields.s), the live-root discovery (git rev-parse + one realpath
fork per candidate, fail-toward-skip, dedupe in discovery order), the
default-branch fallback, the file-path resolution and per-root
check-ignore/linked-worktree walk for the edit tools, the judge import
(lib/live_checkout.py — top-level code re-imported per call, cmd on fd 3, CWD
and LIVE_ROOTS in the env, three-line stdout verdict), and the block banner.
Fail-open like the old wrapper: bad JSON, a non-object tool_input, missing
jq/git, any internal error -> (0, "", "").

The wrapper keeps the env bypass, the one jq fork and the cheap prefilters;
the discovery and judging moved here unchanged in shape. Here the cheap
exits (missing command / file_path, the Bash prefilter regex) precede
discovery, because the module is called directly in two modes — bundle
members and run.sh's single-hook exec — and a plain allow must not pay
discovery's git+realpath forks.
"""

import json
import os
import re
import shutil
import subprocess
import sys
import io
import tempfile

import json_fields

_TOOLS = ("Bash", "Edit", "Write", "MultiEdit", "NotebookEdit")
allow = (0, "", "")


def _fields(payload_text):
    """The jq program's four field reads, or None wherever jq exited
    non-zero (invalid JSON, top-level non-object, non-null non-object
    tool_input): those made the wrapper `|| exit 0`. `// ""` maps null and
    false to ""; other scalars go through json_fields.s. FILE_PATH is
    notebook_path for NotebookEdit, else file_path — the raw tool_name makes
    that choice, as the jq program's `if` did."""
    try:
        payload = json.loads(payload_text)
    except ValueError:
        return None
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return None
    tool_input = payload.get("tool_input")
    if tool_input is not None and not isinstance(tool_input, dict):
        return None
    if not isinstance(tool_input, dict):
        tool_input = {}
    tool_name = json_fields.s(payload.get("tool_name"))
    if tool_name == "NotebookEdit":
        raw_path = tool_input.get("notebook_path")
    else:
        raw_path = tool_input.get("file_path")
    return (
        tool_name,
        json_fields.s(tool_input.get("command")),
        json_fields.s(raw_path),
        json_fields.s(payload.get("cwd")),
    )


def _git_lines(args):
    """stdout lines of a git invocation, or None on OSError; the caller
    decides what a non-zero rc means (the old wrappers read pipes and fell
    through on empty reads)."""
    try:
        r = subprocess.run(args, capture_output=True)
    except OSError:
        return None
    out = r.stdout.decode("utf-8", "replace")
    lines = out.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    return lines


def _realpath_lines(paths):
    """realpath's stdout lines for every path in one fork; a failed argument
    drops its line (the old wrappers ignored realpath's rc and counted
    lines)."""
    try:
        r = subprocess.run(["realpath", "--"] + list(paths), capture_output=True)
    except OSError:
        return []
    out = r.stdout.decode("utf-8", "replace")
    lines = out.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    return lines


def _plugin_root():
    root = os.environ.get("CLAUDE_PLUGIN_ROOT")
    if root:
        return root
    here = os.path.realpath(__file__)  # .../hooks/lib/checks/<name>.py
    return os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(here))))


def _discover_live_roots():
    """The wrapper's LIVE_ROOTS discovery, same fork shapes: per candidate one
    `git rev-parse --show-toplevel --git-dir --git-common-dir` and one
    `realpath -- gd cd top`; a candidate missing any of the three realpaths,
    or whose git-dir and common-dir differ (a linked worktree), is skipped;
    the marketplace check applies only to the auto root; dedupe keeps
    discovery order."""
    roots = []

    def add(cand, need_marketplace):
        if not cand or not os.path.isdir(cand):
            return
        lines = _git_lines(["git", "-C", cand, "rev-parse", "--show-toplevel",
                            "--git-dir", "--git-common-dir"])
        if lines is None or len(lines) < 3:
            return
        top, gd, cd = lines[0], lines[1], lines[2]
        if not top or not gd or not cd:
            return
        if not gd.startswith("/"):
            gd = cand + "/" + gd
        if not cd.startswith("/"):
            cd = cand + "/" + cd
        real = _realpath_lines([gd, cd, top])
        if len(real) != 3:
            return
        gd_real, cd_real, top_real = real
        if not gd_real or gd_real != cd_real:
            return
        if need_marketplace and not os.path.isfile(top_real + "/.claude-plugin/marketplace.json"):
            return
        if top_real not in roots:
            roots.append(top_real)

    if os.environ.get("SYG_LIVE_CHECKOUT_AUTO", "1") != "0":
        add(_plugin_root(), 1)
    extra = os.environ.get("SYG_LIVE_CHECKOUTS", "")
    if extra:
        for cand in extra.split(":"):
            if cand.startswith("/"):
                add(cand, 0)
    return roots


def _default_branch_of(root):
    lines = _git_lines(["git", "-C", root, "symbolic-ref", "--short",
                        "refs/remotes/origin/HEAD"])
    ref = lines[0] if lines else ""
    if ref.startswith("origin/") and len(ref) > len("origin/"):
        return ref[len("origin/"):]
    return "main"


def _branch_label():
    re_val = os.environ.get("SYG_WORKTREE_BRANCH_RE", "")
    if not re_val:
        re_val = "^worktree-agent-"
    try:
        if re.search(re_val, "worktree-agent-x"):
            return "worktree-agent-<name>"
    except re.error:
        pass
    return "<branch matching " + re_val + ">"


def _banner(root, def_branch, reason):
    return (
        "LIVE-CHECKOUT GUARD — blocked: " + reason + "\n"
        "Live root: " + root + " (default branch: " + def_branch + ")\n"
        "Why: this checkout's files are the code every session loads; switching branches, stashing, committing, or leaving tracked edits in it makes that state live in every session on the machine.\n"
        "Fix: do the work in a linked worktree (git fetch origin && git worktree add -b "
        + _branch_label() + " " + root + "/.claude/worktrees/<name> origin/" + def_branch
        + ") and commit/push from there; for Edit/Write, edit the same path inside that worktree.\n"
        "Bypass (only for an action the owner approved): SYG_ALLOW_LIVE_CHECKOUT=1\n"
    )


def _git_rc(args):
    """Exit status of a git invocation, or 127 (command not found's shell rc)
    on OSError — both are != 1, which is what every caller tests."""
    try:
        return subprocess.run(args, capture_output=True).returncode
    except OSError:
        return 127


def _edit_path(tool_name, file_path, cwd, roots):
    resolved = None
    if file_path.startswith("/"):
        resolved = file_path
    else:
        if not cwd:
            return allow
        resolved = cwd.rstrip("/") + "/" + file_path
    try:
        resolved = subprocess.run(["realpath", "-m", "--", resolved],
                                  capture_output=True).stdout.decode("utf-8", "replace").rstrip("\n")
    except (OSError, subprocess.SubprocessError):
        return allow
    if not resolved:
        return allow
    for root in roots:
        if resolved == root + "/.git" or resolved.startswith(root + "/.git/"):
            rel = resolved[len(root) + 1:]
            return (2, "", _banner(root, _default_branch_of(root),
                                   tool_name + " of " + rel + " in live checkout"))
        if not resolved.startswith(root + "/"):
            continue
        walk_dir = os.path.dirname(resolved)
        while not os.path.isdir(walk_dir) and walk_dir != root and walk_dir != "/":
            walk_dir = os.path.dirname(walk_dir)
        lines = _git_lines(["git", "-C", walk_dir, "rev-parse", "--show-toplevel",
                            "--git-dir", "--git-common-dir"])
        if not lines or len(lines) < 3:
            continue
        wt_top, wt_gd, wt_cd = lines[0], lines[1], lines[2]
        if not wt_gd.startswith("/"):
            wt_gd = walk_dir + "/" + wt_gd
        if not wt_cd.startswith("/"):
            wt_cd = walk_dir + "/" + wt_cd
        # One realpath fork for all three. Any failure (top included, which used
        # to fall back to the unresolved top) drops that argument's line, so the
        # third stays empty: allow.
        # A newline inside one of the three paths would shift this line-for-line mapping; the
        # shifted top then misses the root match below and allows, like the empty read a
        # failed resolution leaves.
        real = _realpath_lines([wt_gd, wt_cd, wt_top])
        wt_gd_real = real[0] if len(real) > 0 else ""
        wt_cd_real = real[1] if len(real) > 1 else ""
        wt_top_real = real[2] if len(real) > 2 else ""
        if not wt_gd_real or not wt_cd_real or not wt_top_real:
            continue
        if wt_top_real != root or wt_gd_real != wt_cd_real:
            continue
        ci_rc = _git_rc(["git", "-C", root, "check-ignore", "-q", "--", resolved])
        if ci_rc != 1:
            continue
        ignored_parent = False
        p_dir = os.path.dirname(resolved)
        while not os.path.exists(p_dir) and p_dir != root and p_dir != "/":
            ci_rc = _git_rc(["git", "-C", root, "check-ignore", "-q", "--", p_dir + "/"])
            if ci_rc != 1:
                ignored_parent = True
                break
            p_dir = os.path.dirname(p_dir)
        if ignored_parent:
            continue
        rel = resolved[len(root) + 1:]
        return (2, "", _banner(root, _default_branch_of(root),
                               tool_name + " of " + rel + " in live checkout"))
    return allow


def _bash_path(cmd, cwd, roots):
    """The judge import: lib/live_checkout.py is top-level code (its docstring
    pins the contract), so it is popped from sys.modules and re-imported per
    call, with the command on fd 3 (one trailing newline, like the old
    herestring) and CWD/LIVE_ROOTS in the env. Its stdout is captured; a
    non-zero exit, an empty verdict or any exception allows."""
    sys.modules.pop("live_checkout", None)
    saved_stdout = sys.stdout
    saved_cwd_env = os.environ.get("CWD")
    saved_roots_env = os.environ.get("LIVE_ROOTS")
    tmp = None
    captured = ""
    failed = False
    # fd-3 dance: TemporaryFile grabs the lowest free fd — fd 3 itself when the
    # caller's process has none there — and the judge's open(3) file object is
    # collected at the end of the import, closing that same fd. So fd 3 is
    # occupied first (a dup of the caller's fd 3 when it exists, a devnull
    # holder when it doesn't), the tempfile lands higher, and dup2 re-points
    # fd 3 at the tempfile; the original is restored in finally. The judge may
    # close fd 3 on collection, so every restore tolerates EBADF.
    saved3 = None
    holder = None
    had_fd3 = True
    try:
        saved3 = os.dup(3)
    except OSError:
        had_fd3 = False
        # os.open grabs the lowest free fd — fd 3 itself when 0-2 are open,
        # something lower when the caller closed one of those. Either way fd 3
        # must end up holding the devnull: dup2 the holder onto 3 when os.open
        # landed elsewhere (3 is free here — os.dup(3) just failed), else leave
        # it where it is. holder=None both ways — the finally's close(3)
        # releases it — so the tempfile below can never land on fd 3 and be
        # closed out from under the judge.
        holder = os.open(os.devnull, os.O_RDWR)
        if holder != 3:
            os.dup2(holder, 3)
            os.close(holder)
        holder = None
    try:
        tmp = tempfile.TemporaryFile()
        tmp.write((cmd + "\n").encode("utf-8", "surrogateescape"))
        tmp.flush()
        tmp.seek(0)
        os.dup2(tmp.fileno(), 3)
        os.environ["CWD"] = cwd
        os.environ["LIVE_ROOTS"] = "\n".join(roots)
        sys.stdout = io.StringIO()
        try:
            import live_checkout  # noqa: F401
        except SystemExit as exc:
            # The old wrapper allowed on ANY non-zero judge exit (`|| exit 0`):
            # a judge that exits nonzero has no verdict, so never parse
            # whatever stdout it left behind (recursive-rm-guard's pattern).
            if exc.code not in (None, 0):
                failed = True
        except Exception:
            failed = True
        captured = sys.stdout.getvalue()
    except Exception:
        failed = True
    finally:
        sys.stdout = saved_stdout
        if saved_cwd_env is None:
            os.environ.pop("CWD", None)
        else:
            os.environ["CWD"] = saved_cwd_env
        if saved_roots_env is None:
            os.environ.pop("LIVE_ROOTS", None)
        else:
            os.environ["LIVE_ROOTS"] = saved_roots_env
        if had_fd3 and saved3 is not None:
            try:
                os.dup2(saved3, 3)
                os.close(saved3)
            except OSError:
                pass
        else:
            try:
                os.close(3)
            except OSError:
                pass
            if holder is not None:
                try:
                    os.close(holder)
                except OSError:
                    pass
        if tmp is not None:
            try:
                tmp.close()
            except OSError:
                pass
    if failed:
        return allow
    lines = captured.split("\n")
    block_root = lines[0] if len(lines) > 0 else ""
    block_def = lines[1] if len(lines) > 1 else ""
    block_reason = lines[2] if len(lines) > 2 else ""
    if not block_root or not block_reason:
        return allow
    return (2, "", _banner(block_root, block_def or "main", block_reason))


def check(payload_text):
    if os.environ.get("SYG_ALLOW_LIVE_CHECKOUT") == "1":
        return allow
    if not shutil.which("jq") or not shutil.which("git"):
        return allow
    fields = _fields(payload_text)
    if fields is None:
        return allow
    tool_name, cmd, file_path, cwd = fields
    if tool_name not in _TOOLS:
        return allow
    # The cheap exits precede discovery: bundle mode and run.sh's single-hook
    # branch call this check() directly, so a plain `ls` would otherwise pay
    # discovery's git+realpath forks before an in-process allow.
    if tool_name != "Bash":
        if not file_path:
            return allow
    else:
        if not cmd:
            return allow
        # Cheap prefilter: only a command mentioning `git` (case-insensitive) or
        # ANSI-C / locale quoting that could spell it can ever block.
        if not re.search(r"(^|[^A-Za-z0-9_.-])[Gg][Ii][Tt]([^A-Za-z0-9_-]|$)|\$[\"']", cmd):
            return allow
    roots = _discover_live_roots()
    if not roots:
        return allow
    if tool_name != "Bash":
        return _edit_path(tool_name, file_path, cwd, roots)
    return _bash_path(cmd, cwd, roots)
