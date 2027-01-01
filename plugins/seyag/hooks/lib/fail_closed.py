"""Which check modules block when their check() crashes.

run.sh names the fail-closed hooks of the call it dispatches in
SYG_HOOK_FAIL_CLOSED (space-separated hook names; its syg_is_fail_closed
decides, so the manifest's `"onFailure": "block"` and SYG_FAIL_CLOSED_HOOKS
both count). For a hook named there, an exception out of check() is a failed
guard, not a verdict: the runner reports rc 1 with one stderr line naming the
exception, and run.sh's merge turns that into the usual fail-closed block.
Every other hook keeps the fail-open result: nothing written, rc 0. So does a
run outside run.sh (a wrapper called directly), where the variable is unset.

A load failure in the runners — a missing check module or a module whose
top level fails to load (`_load`) — is judged by the same rule as an
exception out of `check()`: a named hook blocks with the cause, every other
hook fails open. A lazy import failure inside `check()` (other than
`SyntaxError`) fails closed like any other exception out of `check()`.
A SyntaxError — at load time like run.sh's own skip of a hook file with a
syntax error, or inside `check()` — stays fail-open for every hook: one
half-saved lib file must not stop every tool call.
"""

import os
import traceback


def names(environ=None):
    """The fail-closed hook names run.sh passed to this process."""
    environ = os.environ if environ is None else environ
    return frozenset(environ.get("SYG_HOOK_FAIL_CLOSED", "").split())


def crash_result(name, exc, fail_closed):
    """The (rc, stdout, stderr) a runner reports for a check() that raised
    `exc`: the block-on-failure triple when `name` is in `fail_closed`, else
    the fail-open (0, "", "")."""
    if name not in fail_closed or isinstance(exc, SyntaxError):
        return (0, "", "")
    lines = [ln for ln in traceback.format_exception_only(type(exc), exc) if ln.strip()]
    what = lines[-1].strip() if lines else repr(exc)
    return (1, "", "run.sh: check '%s' raised: %s\n" % (name, what))
