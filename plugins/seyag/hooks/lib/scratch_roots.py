"""Session scratch roots shared by the guards that exempt scratch-dir work.

session_roots: the job tmp dir and the per-session scratch dir (recursive-rm-guard,
python-heredoc-edit-guard). harness_scratchpad_root_ok: the Claude Code session
scratchpad dirs under a per-user base (python-heredoc-edit-guard). Every failure
drops a root or answers False; nothing here raises.
"""
import os
import re
import stat


def _mine(p):
    """A real directory (not a symlink) this user owns."""
    st = os.lstat(p)
    return stat.S_ISDIR(st.st_mode) and st.st_uid == os.getuid()


def session_roots(job_dir, sid, scratch_root_env, scratch_enabled):
    """Return (roots, job_dir): realpath'd exempt roots, and job_dir if it was usable else "".

    The job tmp dir counts when job_dir is a directory. The per-session scratch dir
    (scratch_root_env, default /tmp/seyag-scratch-<uid>, then sid) counts when
    scratch_enabled, sid is a plain id, and both levels are real directories this
    user owns. The owner is the payload's session id, never command text.
    """
    roots = []
    try:  # a failure here only drops an exemption
        if job_dir and os.path.isdir(job_dir):
            roots.append(os.path.realpath(os.path.join(job_dir, "tmp")))
        else:
            job_dir = ""
        if scratch_enabled and re.fullmatch(r"[A-Za-z0-9_-]{1,128}", sid or ""):
            sroot = scratch_root_env or f"/tmp/seyag-scratch-{os.getuid()}"
            d = os.path.join(sroot, sid)
            if os.path.isabs(sroot) and _mine(sroot) and _mine(d):
                roots.append(os.path.realpath(d))
    except Exception:
        pass
    return roots, job_dir


def harness_scratchpad_root_ok(path, base=None):
    """True when path lies strictly below <base>/<a>/<b>/scratchpad (or deeper).

    base defaults to env SYG_HARNESS_SCRATCH_ROOT, then /tmp/claude-<uid>, and must itself
    be a real directory this user owns.
    """
    try:
        base = base or os.environ.get("SYG_HARNESS_SCRATCH_ROOT") or f"/tmp/claude-{os.getuid()}"
        if not os.path.isabs(base) or not _mine(base):
            return False
        rbase = os.path.realpath(base)
        rpath = os.path.realpath(path)
        if not rpath.startswith(rbase.rstrip("/") + "/"):
            return False
        parts = rpath[len(rbase.rstrip("/")) + 1:].split("/")
        # "scratchpad" at index >= 2 (two components below base) with something after it.
        return any(parts[i] == "scratchpad" for i in range(2, len(parts) - 1))
    except Exception:
        return False
