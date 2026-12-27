"""Single-check CLI runner.

`python3 -I "${SYG_PY_CACHE_ARG:--B}" "$DIR/lib/cli_runner.py" checks/<hook-name>`
reads the hook payload from stdin, loads `lib/checks/<hook-name>.py` (resolved
from this file's location, never the cwd), calls its `check(payload_text)`
returning `(rc, stdout, stderr)`, writes the returned bytes to the real
streams and exits the returned rc. hooks/lib is put on sys.path around the
load and the check() call (the one loader: the check modules' top-level
`import json_fields`), and removed again afterwards. The wrapper shells
delegate here; the same `check()` is what `lib/event_bundle.py` runs
in-process in bundle mode.
"""

import importlib.util
import os
import re
import sys

_NAME_RE = re.compile(r"\A[A-Za-z0-9._-]+\Z")


def _load(name):
    """The check module for `name`, or None when the name is not a bare hook
    name or the file is missing (the caller fails open)."""
    if not _NAME_RE.match(name):
        return None
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "checks", name + ".py")
    if not os.path.isfile(path):
        return None
    spec = importlib.util.spec_from_file_location("syg_check_" + name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def main(argv):
    if len(argv) != 1:
        return 0
    name = argv[0]
    if name.startswith("checks/"):
        name = name[len("checks/"):]
    lib_dir = os.path.dirname(os.path.abspath(__file__))
    try:
        # The one loader (TASK-438): hooks/lib on sys.path for the module's
        # top-level `import json_fields`, removed again in the finally to
        # leave the interpreter as found — the removal is inert here (this
        # fork process runs one check and exits); the contract exists for
        # bundle mode, whose single process runs later members (children
        # inherit no sys.path, and run -I).
        sys.path.insert(0, lib_dir)
        module = _load(name)
        if module is None:
            return 0
        payload = os.fsdecode(sys.stdin.buffer.read())
        try:
            rc, out, err = module.check(payload)
        except Exception as exc:
            # A check() that raised: fail open (nothing written, rc 0), unless
            # run.sh named this hook fail-closed; then rc 1 and the cause.
            # Imported only here: the usual call pays nothing for the rule.
            import fail_closed
            rc, out, err = fail_closed.crash_result(name, exc, fail_closed.names())
    except Exception:
        # Fail open: a module that is missing or does not load allows the
        # tool call, for every hook. A check module maps its own conventions
        # inside check().
        return 0
    finally:
        try:
            sys.path.remove(lib_dir)
        except ValueError:
            pass
    sys.stdout.buffer.write(out.encode("utf-8", "surrogateescape"))
    sys.stdout.buffer.flush()
    sys.stderr.buffer.write(err.encode("utf-8", "surrogateescape"))
    sys.stderr.buffer.flush()
    try:
        return int(rc)
    except (TypeError, ValueError):
        return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
