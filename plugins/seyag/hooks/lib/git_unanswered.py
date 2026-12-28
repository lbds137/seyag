"""A record of git calls that did not answer, for the outbound guards.

The git helpers under lib/ (prepush_state, commit_diff, outbound,
shell_state) read a failed call as "unset", "not a repo" or "no output". That
is right for a git that ANSWERED with an error (a returncode above zero is the
normal "not set" answer), and wrong for a git that did not answer at all: a
timeout, a start failure or a kill by a signal says nothing about the repo, and
reading it as "nothing to check" lets an outbound command run unchecked.

Each helper keeps returning what it always returned and also calls `note` for a
call that did not answer. private-term-guard.sh, session-url-gate.sh and
push-bypass-guard.sh call `arm(budget)` before their first git call, make their
git calls, read `unanswered()` and block when it is not empty. Every other
consumer
(temporal-marker-guard, bin/seyag-git-hooks, push_tree, ...) never arms,
ignores the record and keeps its own limits: its behaviour is unchanged.

Armed, four more things hold:
  - `timeout(default)` is SYG_HOOK_GIT_TIMEOUT_SECONDS when that is a positive
    plain number (an integer or a decimal) of at most 600, else the call's own
    `default`; and never more than the time left in the hook's budget.
    Unarmed it is always `default`.
  - A circuit breaker: once one call has not answered (`tripped()`), every
    helper skips its later git calls (it returns its failure value without
    spawning git and without recording the skip: the record already names the
    calls that did not answer).
  - ONE DEADLINE: `arm(budget)` gives the process `budget` seconds of git work
    (None: no deadline). A call with no time left (`spent()`) is recorded and
    not run, and every call's limit is capped by `remaining()`. A hook killed
    at its own limit reads as allow (rc 124: run.sh drops such a hook in run.sh
    event mode, and the harness does the same to a hooks.json hook under its
    timeout), so the budget keeps the block ahead of that kill even when the
    knob is above the hook limit.
  - commit_diff._log_patch, which has no timeout of its own unarmed, runs a
    timer of `timeout(30)` around its read of `git log -p`, kills the whole
    process group of that git, and kills it at once when the read is cut short.

No top-level side effects: importing this module runs nothing.
"""

import os
import re
import time

MAX_TIMEOUT_SECONDS = 600
_NUMBER = re.compile(r"[0-9]+(\.[0-9]+)?")

_unanswered = []
_armed = [False]
_deadline = [None]  # a time.monotonic() value; None: no deadline


def arm(budget=None):
    """Opt this process in: the knob applies, the breaker works and, given a
    `budget` (seconds from now that git work may run), one deadline caps every
    call. Called by the three guards that block on the record."""
    _armed[0] = True
    _deadline[0] = None if budget is None else time.monotonic() + budget


def armed():
    return _armed[0]


def remaining():
    """Seconds left of the budget `arm` was given (zero or negative once it is
    spent), or None when unarmed or armed without a budget."""
    if not _armed[0] or _deadline[0] is None:
        return None
    return _deadline[0] - time.monotonic()


def spent():
    """True when armed with a budget that has run out: no call may start."""
    left = remaining()
    return left is not None and left <= 0


def tripped():
    """True when armed and a git call has not answered: the helpers skip the
    git calls they have left, unrecorded (the record is already non-empty)."""
    return _armed[0] and bool(_unanswered)


def note(argv):
    """Record a git call that did not answer, by its subcommand word alone (the
    first argv word after `git` that is not an option, nor the value of
    `-C`/`-c`), never a path, a ref or file contents. Recorded whether or not
    armed (an unarmed consumer never reads it)."""
    sub = "git"
    skip = False
    for a in list(argv)[1:]:
        if skip:
            skip = False
        elif a in ("-C", "-c"):
            skip = True
        elif not a.startswith("-"):
            sub = a
            break
    _unanswered.append(sub)


def unanswered():
    """A copy of the descriptions `note` recorded, in call order."""
    return list(_unanswered)


def reset():
    """Clear the record and the deadline, and disarm (for tests)."""
    del _unanswered[:]
    _armed[0] = False
    _deadline[0] = None


def timeout(default):
    """The per-call limit in seconds: SYG_HOOK_GIT_TIMEOUT_SECONDS when armed
    and it is a positive plain number of at most MAX_TIMEOUT_SECONDS, else
    `default`; armed with a budget, never more than what is left of it (always
    `default` when unarmed)."""
    if not _armed[0]:
        return default
    limit = default
    raw = os.environ.get("SYG_HOOK_GIT_TIMEOUT_SECONDS", "").strip()
    if _NUMBER.fullmatch(raw):
        value = float(raw)
        if 0 < value <= MAX_TIMEOUT_SECONDS:
            limit = value
    left = remaining()
    return limit if left is None else min(limit, left)
