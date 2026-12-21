"""Shared in-process runner for lib/live_checkout.py (the walker).

live_checkout.py is top-level code with no main(): it runs on import, reads the
command from fd 3 and its inputs from the environment, and prints its verdict
on stdout. Two check modules drive it — checks/live-checkout-guard.py (env CWD
and LIVE_ROOTS) and checks/repo-declaration-guard.py (env CWD and
DECLARED_REPO_IDS) — so the fd-3 handling lives here once.

`judge(cmd, env)` returns the verdict as a list of stdout lines, or None when
the walker failed (a non-zero SystemExit, any exception): the caller treats
None as allow. An empty list is "nothing to report".
"""

import io
import os
import sys
import tempfile


def judge(cmd, env):
    """Import lib/live_checkout.py once, afresh: it is popped from sys.modules
    and re-imported per call, with the command on fd 3 (one trailing newline,
    like the old herestring) and each name in `env` set for the duration (a None value unsets it)."""
    sys.modules.pop("live_checkout", None)
    saved_stdout = sys.stdout
    saved_env = {k: os.environ.get(k) for k in env}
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
        for k, v in env.items():
            if v is None:
                # None = unset for the duration: a name the caller's mode must
                # never inherit (live-checkout mode vs DECLARED_REPO_IDS).
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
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
        for k, v in saved_env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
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
        return None
    return captured.split("\n")
