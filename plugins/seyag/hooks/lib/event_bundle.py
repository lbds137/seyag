"""Event bundle: run several check modules in ONE python process for one hook
event.

    python3 -I "${SYG_PY_CACHE_ARG:--B}" "$DIR/lib/event_bundle.py" <name>=<deadline> ...

The payload text arrives on stdin; argv carries the member list with each
member's deadline in seconds (the same `eff_to` fork mode would export as
SYG_HOOK_TIMEOUT_SECONDS). Members run SEQUENTIALLY on the main thread; before
each one, SYG_HOOK_TIMEOUT_SECONDS is set to that member's deadline (the same
value fork mode would export) and a SIGALRM deadline is armed.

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
analog is a crash rc such as 130). Bundle-level infra death — the bundle
process itself killed or crashed before JSON — is handled by run.sh and stays
fail-closed for fail-closed members. Exactly one JSON object goes to stdout:
`{"members":[{"name":n,"rc":r,"out":s,"err":s}, ...]}` in argv order.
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


def _run_member(name, deadline, payload):
    """(rc, stdout, stderr) for one member, run in this process.

    Member-level failure (missing module, import error, a raised check()) is
    fork mode's fail-open: (0, buffered stdout, buffered stderr), matching
    lib/cli_runner.py byte for byte. Only _Deadline (124) and a non-deadline
    BaseException (1) block, as fork mode's process death would."""
    os.environ["SYG_HOOK_TIMEOUT_SECONDS"] = str(deadline)
    out, err = io.StringIO(), io.StringIO()
    real_out, real_err = sys.stdout, sys.stderr
    state = {"fired": False}

    def _on_alarm(_signum, _frame):
        state["fired"] = True
        raise _Deadline()

    old_handler = signal.getsignal(signal.SIGALRM)
    rc, m_out, m_err = 0, "", ""
    try:
        signal.signal(signal.SIGALRM, _on_alarm)
        sys.stdout, sys.stderr = out, err
        signal.setitimer(signal.ITIMER_REAL, deadline)
        try:
            module = _load(name)
            if module is None:
                return (0, "", "")
            got = module.check(payload)
            rc, m_out, m_err = int(got[0]), got[1], got[2]
        except _Deadline:
            rc, m_out, m_err = 124, out.getvalue(), err.getvalue()
        except Exception:
            # Fork mode's cli_runner catches everything and allows; so does a
            # member here, keeping whatever it printed before raising.
            rc, m_out, m_err = 0, out.getvalue(), err.getvalue()
        except BaseException as exc:
            rc = 1
            m_out = out.getvalue()
            m_err = "run.sh: bundle member %s raised: %s" % (name, _exc_line(exc))
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)
        signal.signal(signal.SIGALRM, old_handler)
        sys.stdout, sys.stderr = real_out, real_err
    return (rc, m_out, m_err)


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
    results = []
    for name, deadline in members:
        rc, out, err = _run_member(name, deadline, payload)
        results.append({"name": name, "rc": rc, "out": out, "err": err})
    sys.stdout.write(json.dumps({"members": results}))
    sys.stdout.flush()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
