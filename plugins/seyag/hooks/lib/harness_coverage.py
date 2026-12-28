"""Print docs/harness-coverage.md: per hook, what reaches Antigravity (agy).

Nothing is listed by hand: the wired events come from running
bin/agy-plugin-build, and the reachable Claude events, blocking and added text
from running hooks/lib/agy_adapter.py. Any failure exits 1 and prints no
document. Pure Python 3 standard library.
"""

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile

_REGEN = (
    "python3 -I -B plugins/seyag/hooks/lib/harness_coverage.py"
    " > docs/harness-coverage.md"
)
_SENTINEL = "harness-coverage-sentinel"


class CoverageError(Exception):
    pass


def _run(argv, stdin=""):
    try:
        proc = subprocess.run(
            argv,
            input=stdin,
            capture_output=True,
            encoding="utf-8",
            errors="replace",
            timeout=120,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise CoverageError(f"cannot run {' '.join(argv)}: {exc}") from exc
    if proc.returncode != 0:
        raise CoverageError(
            f"{' '.join(argv)} exited {proc.returncode}: {proc.stderr.strip()}"
        )
    return proc.stdout


def _adapter(root, *args, stdin=""):
    path = os.path.join(root, "hooks", "lib", "agy_adapter.py")
    out = _run([sys.executable, "-I", "-B", path, *args], stdin)
    try:
        doc = json.loads(out)
    except ValueError as exc:
        raise CoverageError(
            f"unparsable output from agy_adapter.py {' '.join(args)}: {exc}"
        ) from exc
    return doc, out


def _wired_events(root, tmp):
    """The --event names of the hooks.json that agy-plugin-build writes."""
    build = os.path.join(root, "bin", "agy-plugin-build")
    out_dir = os.path.join(tmp, "out")
    _run([build, out_dir])
    path = os.path.join(out_dir, "hooks.json")
    events = []
    try:
        with open(path, encoding="utf-8") as fh:
            doc = json.load(fh)
        for plugin in doc.values():
            for entries in plugin.values():
                for entry in entries:
                    for hook in entry.get("hooks", [entry]):
                        match = re.search(r"--event (\S+)", hook["command"])
                        if not match:
                            raise CoverageError(
                                f"no --event in {path} command: {hook['command']}"
                            )
                        events.append(match.group(1))
    except (OSError, ValueError, AttributeError, KeyError, TypeError) as exc:
        raise CoverageError(f"unparsable {path}: {exc!r}") from exc
    if not events:
        raise CoverageError(f"no hook commands in {path}")
    return events


def _reachable(root, wired):
    """(Claude events agy can produce, the SessionStart source or None)."""
    events = set()
    source = None
    for name in wired:
        for stdin in ("{}", '{"error":"boom"}'):
            doc, _ = _adapter(root, "in", "--event", name, stdin=stdin)
            try:
                events.add(doc["event"])
                if doc["event"] == "SessionStart":
                    source = doc["payload"]["source"]
            except (KeyError, TypeError) as exc:
                raise CoverageError(
                    f"unexpected output from agy_adapter.py in --event {name}: {exc!r}"
                ) from exc
    return events, source


def _channels(root, event, tmp):
    """(can block, added text shown) for one reachable Claude event."""
    err_file = os.path.join(tmp, "err")
    out_file = os.path.join(tmp, "stdout")
    with open(err_file, "w", encoding="utf-8") as fh:
        fh.write(_SENTINEL)
    with open(out_file, "w", encoding="utf-8") as fh:
        json.dump({"hookSpecificOutput": {"additionalContext": _SENTINEL}}, fh)
    _, blocked = _adapter(
        root, "out", "--event", event, "--rc", "2", "--err-file", err_file
    )
    _, added = _adapter(
        root, "out", "--event", event, "--rc", "0", "--out-file", out_file
    )
    return _SENTINEL in blocked, _SENTINEL in added


def _components(root):
    path = os.path.join(root, "hooks", "components.tsv")
    found = {}
    try:
        with open(path, encoding="utf-8") as fh:
            for line in fh:
                line = line.rstrip("\r\n")
                if not line or line.startswith(("#", "@")):
                    continue
                fields = line.split("\t")
                if len(fields) >= 2 and fields[1]:
                    found[fields[0]] = fields[1]
    except (OSError, ValueError) as exc:
        raise CoverageError(f"cannot read {path}: {exc}") from exc
    return found


def _registrations(root):
    """Distinct (hook, event) pairs in events.json order."""
    path = os.path.join(root, "hooks", "events.json")
    pairs = {}
    try:
        with open(path, encoding="utf-8") as fh:
            doc = json.load(fh)
        for event, groups in doc["hooks"].items():
            for group in groups:
                for hook in group["hooks"]:
                    match = re.search(
                        r'hooks/run\.sh" *([A-Za-z0-9._-]+)', hook["command"]
                    )
                    if not match:
                        raise CoverageError(
                            f"no hook name in {path} command: {hook['command']}"
                        )
                    pairs[(match.group(1), event)] = None
    except (OSError, ValueError, AttributeError, KeyError, TypeError) as exc:
        raise CoverageError(f"unparsable {path}: {exc!r}") from exc
    return list(pairs)


def render(root):
    pairs = _registrations(root)
    components = _components(root)
    missing = sorted({hook for hook, _ in pairs if hook not in components})
    if missing:
        raise CoverageError(
            f"registered but absent from components.tsv: {', '.join(missing)}"
        )
    with tempfile.TemporaryDirectory() as tmp:
        events, source = _reachable(root, _wired_events(root, tmp))
        channels = {
            event: _channels(root, event, tmp)
            for event in dict.fromkeys(e for _, e in pairs)
            if event in events
        }

    notes = (
        "The columns say what the wiring and the adapter carry for each event;"
        " tool matchers are not evaluated. They do not say whether a hook finds"
        " what it reads: for example, hooks that read the transcript outside"
        " Stop and ask calls see agy's raw format (TASK-426 records each reader)."
    )
    if source is not None:
        notes += (
            f" agy reports SessionStart source `{source}` every time, so"
            " branches for other sources never run."
        )
    lines = [
        "# Hook coverage per harness",
        "",
        "Generated by `plugins/seyag/hooks/lib/harness_coverage.py`, do not edit;"
        f" regenerate with `{_REGEN}`.",
        "",
        "## Antigravity (agy)",
        "",
        notes,
        "",
        "| Hook | Component | Event | Fires on agy | Can block | Added text shown |",
        "|---|---|---|---|---|---|",
    ]
    for hook, event in pairs:
        fires = event in events
        block, text = channels.get(event, (False, False))
        cells = ["yes" if flag else "no" for flag in (fires, block, text)]
        lines.append(
            f"| `{hook}` | {components[hook]} | {event} | {' | '.join(cells)} |"
        )
    return "\n".join(lines) + "\n"


def main(argv=None):
    here = os.path.dirname(os.path.realpath(__file__))
    parser = argparse.ArgumentParser(prog="harness_coverage.py")
    parser.add_argument("--root", default=os.path.dirname(os.path.dirname(here)))
    args = parser.parse_args(argv)
    try:
        doc = render(os.path.abspath(args.root))
    except (CoverageError, OSError) as exc:
        sys.stderr.write(f"harness_coverage: {exc}\n")
        return 1
    sys.stdout.write(doc)
    return 0


if __name__ == "__main__":
    sys.exit(main())
