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
missing, fails to import, or raises out of check() reports `(0, "", "")` —
byte for byte what lib/cli_runner.py (the fork path) returns, which writes
nothing and exits 0, dropping whatever the member printed before raising.
The exception, in both runners: a member of a hook run.sh named in
SYG_HOOK_FAIL_CLOSED whose module is missing, fails to load, or raises out
of check() reports rc 1 and the cause (lib/fail_closed.py) — a load failure
reports the load error's own exception line, a missing module a synthesized
`ImportError: no check module for '<name>'`, so a guard that cannot judge
does not wave the call through.
Only two other member results block, both matching what fork mode's
process death produces: a deadline hit `(124, buffered stdout, buffered
stderr)` — no synthetic stderr text, because run.sh's merge synthesizes the
fail-closed timeout message from rc 124 and fork mode's `timeout(1)` kills
silently — and a non-deadline BaseException escaping the member `(1, buffered
stdout, "run.sh: bundle member <name> raised: <exception line>")` (fork's
analog is a crash rc such as 130).

Each member's module loads with hooks/lib on sys.path (inserted after the
state snapshot, restored by the cleanup): the check modules' top-level
`import json_fields`, the one loader cli_runner.py provides on the fork path.

Stdout is JSONL: as each member finishes, one line
`{"i": <argv index>, "name": n, "rc": r, "out": s, "err": s}` is written and
flushed, so a bundle that dies later (a timeout kill, os._exit, a crash) keeps
every verdict already written. run.sh treats a member with no valid record as
an infra failure (fail-closed for fail-closed members); members that finished
keep their own verdicts. Member stdout/stderr that is not valid UTF-8 is not
preserved byte for byte through the merge: surrogate-escaped bytes arrive as
U+FFFD replacement characters and a NUL arrives as the two-character text
`\0` — and the merge applies the same mangling to fork mode's captured files,
so the two modes stay identical (pinned by tests/event-bundle.probe.sh's
non-utf8 row).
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


def _run_member(name, deadline, payload, timeout_env=False, on_crash=None):
    """(rc, stdout, stderr) for one member, run in this process.

    Member-level failure (missing module, import error, a raised check()) is
    fork mode's fail-open: (0, "", ""), matching lib/cli_runner.py byte for
    byte (it writes nothing when check() raises). Only _Deadline (124) and a
    non-deadline BaseException (1) block, as fork mode's process death would.
    `on_crash(name, exc)`, when given, decides the triple for a load failure
    (a missing module passes a synthesized ImportError) or an Exception out
    of check() (main passes lib/fail_closed.py's rule).

    SYG_HOOK_TIMEOUT_SECONDS is set to the member's deadline only when
    `timeout_env` is true (fork mode exports it only under timeout(1)).

    The process state a member could mutate for later members — os.environ,
    sys.path and the cwd — is snapshotted at entry and restored by the
    cleanup, so members stay as isolated as fork mode's separate processes.
    That isolation covers env/sys.path/cwd, not sys.modules: each member
    resets the stateful libs it touches at ENTRY, before use, so member order
    cannot matter (git_unanswered's arm/deadline/notes and commit_diff's
    toplevel cache; see lib/checks/temporal-marker-guard.py and
    lib/checks/session-url-gate.py — the bundle's arm() callers, that one and
    push-bypass-guard, also clear at exit, belt-and-braces). A new stateful
    lib must follow the same entry-reset rule.

    The deadline raises _Deadline at most once. The body only records what
    happened (the returned triple, or the exception that stopped it); every
    buffer read and exception formatting waits until the alarm is disarmed, so
    a late alarm cannot escape this function. A check() that returned keeps
    its result even if the alarm fires during cleanup; 124 means the deadline
    interrupted the member before it returned."""
    # Snapshot before the timeout_env set below: each member must see the
    # process state its fork-mode counterpart would start from, not the
    # previous member's leftovers.
    snap_env = dict(os.environ)
    snap_path = list(sys.path)
    try:
        snap_cwd = os.getcwd()
    except OSError:
        # The cwd is gone (a previous member deleted it); nothing to restore.
        snap_cwd = None
    # The one loader (TASK-438): hooks/lib on sys.path for the member module's
    # top-level `import json_fields`; the snapshot above makes _cleanup's
    # `sys.path[:] = snap_path` restore the path as found.
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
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
        # Restore what the member could have mutated for later members. The
        # outer _Deadline handler may re-run this cleanup verbatim; every step
        # is idempotent, so the double restore is harmless. The chdir is
        # guarded because the member may have deleted the directory it is
        # sitting in; cleanup never raises.
        sys.path[:] = snap_path
        if snap_cwd is not None:
            try:
                os.chdir(snap_cwd)
            except OSError:
                pass
        os.environ.clear()
        os.environ.update(snap_env)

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
        # A missing module is a load failure like a top-level ImportError: the
        # same rule decides, with a synthesized ImportError standing in for
        # the load error (identical to cli_runner.py's, so the two modes stay
        # byte-identical). Unnamed: (0, "", ""), as before.
        if on_crash is not None:
            return on_crash(name, ImportError("no check module for '%s'" % name))
        return (0, "", "")
    if result is not None:
        return result
    if failure is None or isinstance(failure, _Deadline):
        return (124, _buffered(out), _buffered(err))
    if isinstance(failure, Exception):
        # Fork mode's cli_runner catches everything from _load and check() and
        # exits 0 writing nothing; so does a member here: buffered output is
        # dropped, exactly as fork mode drops it. Both runners ask the same
        # rule about a load failure or a check() that raised in a fail-closed
        # hook (a SyntaxError carves itself out inside the rule).
        if on_crash is not None:
            return on_crash(name, failure)
        return (0, "", "")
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
    lib_dir = os.path.dirname(os.path.abspath(__file__))

    def on_crash(name, exc):
        # hooks/lib is on sys.path only while a member runs (and never under
        # -I), so the shared rule is loaded the same way, and only when a
        # check() raised or a member failed to load. A rule that does not
        # load keeps fork mode's answer for that case: allow.
        sys.path.insert(0, lib_dir)
        try:
            import fail_closed
            return fail_closed.crash_result(name, exc, fail_closed.names())
        except Exception:
            return (0, "", "")
        finally:
            sys.path.remove(lib_dir)

    for i, (name, deadline) in enumerate(members):
        rc, out, err = _run_member(name, deadline, payload, timeout_env, on_crash)
        # One record per finished member, flushed at once: a later bundle
        # death cannot take back a verdict already on stdout.
        sys.stdout.write(json.dumps({"i": i, "name": name, "rc": rc, "out": out, "err": err}) + "\n")
        sys.stdout.flush()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
