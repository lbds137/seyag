"""Event bundle: run several check modules in ONE python process for one hook
event.

    python3 -I "${SYG_PY_CACHE_ARG:--B}" "$DIR/lib/event_bundle.py" <name>=<deadline> ...

The payload text arrives on stdin; argv carries the member list with each
member's deadline in seconds (the same `eff_to` fork mode would export as
SYG_HOOK_TIMEOUT_SECONDS). Members run SEQUENTIALLY on the main thread; before
each one a SIGALRM deadline is armed and, only when SYG_HOOK_TIMEOUT_SECONDS
was in this process's environment at start (run.sh sets it only when a timeout
binary runs the bundle, as fork mode exports it only then), the variable is
set to that member's deadline in fork mode's form (`600`, not `600.0`).

Member-level failure is fork mode's fail-open: a member whose module file is
missing, fails to import, or raises out of check() reports
`(0, buffered stdout, buffered stderr)` — byte for byte what lib/cli_runner.py
(the fork path) returns, which writes nothing and exits 0. Buffered output is
kept faithful for a module that printed before raising (the shipped modules
never print). Only two member results block, both matching what fork mode's
process death produces: a deadline hit `(124, buffered stdout, buffered
stderr)` — no synthetic stderr text, because run.sh's merge synthesizes the
fail-closed timeout message from rc 124 and fork mode's `timeout(1)` kills
silently — and a non-deadline BaseException escaping the member `(1, buffered
stdout, "run.sh: bundle member <name> raised: <exception line>")` (fork's
analog is a crash rc such as 130).

Stdout is JSONL: as each member finishes, one line
`{"i": <argv index>, "name": n, "rc": r, "out": s, "err": s}` is written and
flushed, so a bundle that dies later (a timeout kill, os._exit, a crash) keeps
every verdict already written. run.sh treats a member with no valid record as
an infra failure (fail-closed for fail-closed members); members that finished
keep their own verdicts.
"""

import importlib.util
import io
import json
import os
import re
import signal
import sys
import traceback

_NAME_RE = re.compile(r"\A[A-Za-z0-9._-]+\Z")
CHECKS_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "checks")


class _Deadline(BaseException):
    """The member's deadline fired. BaseException, so no `except Exception` in
    member code can swallow it."""


def _load(name):
    """The check module for `name`, or None when the file is missing."""
    if not _NAME_RE.match(name):
        return None
    path = os.path.join(CHECKS_DIR, name + ".py")
    if not os.path.isfile(path):
        return None
    spec = importlib.util.spec_from_file_location("syg_check_" + name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _exc_line(exc):
    lines = [ln for ln in traceback.format_exception_only(type(exc), exc) if ln.strip()]
    return lines[-1].strip() if lines else repr(exc)


def _deadline_text(deadline):
    """The deadline as fork mode exports it: `600`, not `600.0`."""
    if deadline.is_integer():
        return str(int(deadline))
    return str(deadline)


def _buffered(buf):
    """A member's buffered text; "" when the member closed the buffer."""
    try:
        return buf.getvalue()
    except ValueError:
        return ""


def _run_member(name, deadline, payload, timeout_env=False):
    """(rc, stdout, stderr) for one member, run in this process.

    Member-level failure (missing module, import error, a raised check()) is
    fork mode's fail-open: (0, buffered stdout, buffered stderr), matching
    lib/cli_runner.py byte for byte. Only _Deadline (124) and a non-deadline
    BaseException (1) block, as fork mode's process death would.

    SYG_HOOK_TIMEOUT_SECONDS is set to the member's deadline only when
    `timeout_env` is true (fork mode exports it only under timeout(1)).

    The deadline raises _Deadline at most once. The body only records what
    happened (the returned triple, or the exception that stopped it); every
    buffer read and exception formatting waits until the alarm is disarmed, so
    a late alarm cannot escape this function. A check() that returned keeps
    its result even if the alarm fires during cleanup; 124 means the deadline
    interrupted the member before it returned."""
    if timeout_env:
        os.environ["SYG_HOOK_TIMEOUT_SECONDS"] = _deadline_text(deadline)
    out, err = io.StringIO(), io.StringIO()
    real_out, real_err = sys.stdout, sys.stderr
    state = {"may_raise": True}

    def _on_alarm(_signum, _frame):
        if state["may_raise"]:
            state["may_raise"] = False
            raise _Deadline()

    old_handler = signal.getsignal(signal.SIGALRM)
    # The mask at member entry, restored by cleanup: a member that leaves
    # SIGALRM blocked must not disable the next member's deadline.
    old_mask = signal.pthread_sigmask(signal.SIG_BLOCK, ())
    result = None  # check()'s converted triple, once it returned
    missing = False
    failure = None  # the BaseException that stopped the member, if any

    def _cleanup():
        state["may_raise"] = False
        signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGALRM})
        signal.setitimer(signal.ITIMER_REAL, 0)
        if signal.SIGALRM in signal.sigpending():
            signal.sigwait({signal.SIGALRM})
        signal.signal(signal.SIGALRM, old_handler)
        sys.stdout, sys.stderr = real_out, real_err
        signal.pthread_sigmask(signal.SIG_SETMASK, old_mask)

    try:
        try:
            signal.signal(signal.SIGALRM, _on_alarm)
            sys.stdout, sys.stderr = out, err
            signal.setitimer(signal.ITIMER_REAL, deadline)
            module = _load(name)
            if module is None:
                missing = True
            else:
                got = module.check(payload)
                result = (int(got[0]), got[1], got[2])
        except BaseException as exc:
            failure = exc
        finally:
            _cleanup()
    except _Deadline as exc:
        # The deadline fired inside the handler above or before cleanup
        # disarmed it; it cannot fire again, so this cleanup runs through.
        if failure is None:
            failure = exc
        _cleanup()
    if missing:
        return (0, "", "")
    if result is not None:
        return result
    if failure is None or isinstance(failure, _Deadline):
        return (124, _buffered(out), _buffered(err))
    if isinstance(failure, Exception):
        # Fork mode's cli_runner catches everything and allows; so does a
        # member here, keeping whatever it printed before raising.
        return (0, _buffered(out), _buffered(err))
    return (1, _buffered(out),
            "run.sh: bundle member %s raised: %s" % (name, _exc_line(failure)))


def main(argv):
    members = []
    for arg in argv:
        name, _, deadline = arg.rpartition("=")
        if not name or not _NAME_RE.match(name):
            print("run.sh: event_bundle: bad member %r" % arg, file=sys.stderr)
            return 1
        try:
            seconds = float(deadline)
        except ValueError:
            print("run.sh: event_bundle: bad deadline %r" % arg, file=sys.stderr)
            return 1
        members.append((name, seconds))
    payload = os.fsdecode(sys.stdin.buffer.read())
    sys.stdout.flush()
    sys.stderr.flush()
    timeout_env = "SYG_HOOK_TIMEOUT_SECONDS" in os.environ
    for i, (name, deadline) in enumerate(members):
        rc, out, err = _run_member(name, deadline, payload, timeout_env)
        # One record per finished member, flushed at once: a later bundle
        # death cannot take back a verdict already on stdout.
        sys.stdout.write(json.dumps({"i": i, "name": name, "rc": rc, "out": out, "err": err}) + "\n")
        sys.stdout.flush()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
