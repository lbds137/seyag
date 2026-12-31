"""pr-parity-gate check module (TASK-344 event bundle).

`check(payload_text)` reproduces, byte for byte, what hooks/pr-parity-gate.sh
printed and exited before its python and its bash lint loop moved here: the
jq field reads, the gh/pr/create|edit prefilters, the candidate walk
(lib/shell_quotes + lib/shell_state + lib/turn_scan), and the per-candidate
loop (repo toplevel, docs/harness-parity.md, lint execution under the budget,
the `pr-parity-gate: skipped (<reason>)` stderr notes and the block text).
Fail-open (exit 0, one skip note) on any lint result but 1, per the old
wrapper; a repo without docs/harness-parity.md is untouched. A --body-file,
--base or --head value the walk cannot expand is judged as a block (exit 2)
rather than read as raw text, which could only reach a skip note.
"""

import json
import os
import posixpath
import shutil
import subprocess
import time

import json_fields


def _jq_raw_str(payload, *keys):
    """`.a // empty` as `jq -r` prints it, with trailing newlines the shell
    would strip removed; None when jq prints nothing or fails to parse. The
    load normalizes lone-surrogate escapes and a non-string value dumps
    through the shared emitter's DEL escape (lib/json_fields.py, the check
    family's shared home for the jq-parity helpers)."""
    try:
        value = json.loads(payload)
    except Exception:
        return None
    value = json_fields.normalize_surrogates(value)
    for key in keys:
        value = value.get(key) if isinstance(value, dict) else None
    if value is None or value is False:
        return ""
    if isinstance(value, str):
        return value.rstrip("\n")
    return json_fields.dumps(value).rstrip("\n")


def check(payload_text):
    allow = (0, "", "")
    if shutil.which("jq") is None or shutil.which("python3") is None:
        return allow
    cmd = _jq_raw_str(payload_text, "tool_input", "command")
    if not cmd:
        return allow
    # Fast path: nothing to judge without gh, pr and create|edit in the text.
    if "gh" not in cmd or "pr" not in cmd \
            or ("create" not in cmd and "edit" not in cmd):
        return allow
    cwd = _jq_raw_str(payload_text, "cwd")
    if cwd is None:
        cwd = ""
    if not cwd:
        cwd = os.getcwd()

    lib_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    hooks_dir = os.path.dirname(lib_dir)
    lint = os.path.join(hooks_dir, "..", "bin", "parity-matrix-lint")

    try:
        # hooks/lib is already on sys.path (the one-loader contract).
        from prose_skip import prose_skip_safe
        from shell_quotes import strip_redirections, unwrap_runners
        from shell_state import State, apply_dir_builtin, expand_or_none, walk
        from written_files import WriteLog
    except Exception:
        return allow

    # The candidate walk, verbatim from the old inline python with the command
    # text as a parameter instead of fd 3.
    VALUE_FLAGS = frozenset((
        "-a", "--assignee", "--attach", "-B", "--base", "-H", "--head",
        "-l", "--label", "-m", "--milestone", "-p", "--project", "--recover",
        "-r", "--reviewer", "-T", "--template", "-t", "--title", "-R", "--repo",
        "--add-assignee", "--add-label", "--add-project", "--add-reviewer",
        "--remove-assignee", "--remove-label", "--remove-project", "--remove-reviewer",
        "-b", "--body", "-F", "--body-file",
    ))
    # The flags the verdict reads: their value is judged as the word the shell
    # passes (expand_or_none from the walk state). A value the walk cannot
    # expand could name any file or branch, so it blocks (fail closed) rather
    # than linting the raw `$f` text, which only reaches a skip note.
    TARGET_FLAGS = frozenset(("-B", "--base", "-H", "--head", "-F", "--body-file"))
    log = WriteLog(cmd)
    payload_cwd = cwd

    class Context:
        def __init__(self):
            self.lines = []
            self.seen = set()
            self.visited = set()
            self.leftovers = []
            self.leftover_mode = False

        def add(self, line):
            if line not in self.seen:
                self.seen.add(line)
                self.lines.append(line)

    def judge(argv, state, ctx):
        stripped = strip_redirections(argv)
        a, _info = unwrap_runners(stripped)
        if len(a) < 3 or posixpath.basename(a[0]) != "gh" or a[1] != "pr" \
                or a[2] not in ("create", "edit"):
            return
        # A non-empty GH_REPO= prefix (bare or under env) targets another repo, like -R.
        prefix = stripped[: len(stripped) - len(a)]
        if any(w.startswith("GH_REPO=") and len(w) > len("GH_REPO=") for w in prefix):
            return
        verb = a[2]
        body_file = None
        base = ""
        head = ""
        unresolved = ""
        positional = False
        other_repo = False
        i = 3
        while i < len(a):
            w = a[i]
            i += 1
            if w == "--":
                positional = positional or i < len(a)
                break
            if not w.startswith("-") or w == "-":
                positional = True
                continue
            flag, eq, val = w.partition("=")
            if w.startswith("--"):
                name = flag
            else:
                name = w[:2]
                if len(w) > 2:
                    eq, val = "=", w[2:].removeprefix("=")
            if name in ("-R", "--repo"):
                other_repo = True
            if name in VALUE_FLAGS:
                if not eq:
                    if i >= len(a):
                        return
                    val = a[i]
                    i += 1
                if name in TARGET_FLAGS:
                    # The same value in its `-F F`, `--body-file=F` and
                    # `-FF` spellings: the word the shell will pass.
                    expanded = expand_or_none(val, state)
                    if expanded is None:
                        unresolved = val
                    val = expanded
                if name in ("--body-file", "-F"):
                    body_file = val
                elif name in ("--base", "-B"):
                    base = val
                elif name in ("--head", "-H"):
                    head = val
        if other_repo or (verb == "edit" and positional):
            return
        if unresolved:
            ctx.add(f"#unresolved\t{state.cwd}\t-\t{unresolved}")
            return
        if not body_file or body_file == "-":
            return
        if not body_file.startswith("/"):
            body_file = posixpath.normpath(posixpath.join(state.cwd, body_file))
        if "\t" in body_file or "\n" in body_file or "\t" in base or "\n" in base \
                or "\t" in head or "\n" in head \
                or "\t" in state.cwd or "\n" in state.cwd:
            return
        if body_file in log.written:
            ctx.add(f"#skip\t-\t-\t{body_file}")
            return
        ctx.add(f"{state.cwd}\t{base or '-'}\t{head}\t{body_file}")

    def run_command(argv, state, ctx):
        # A directory move is neither judged nor recorded (apply_dir_builtin returns early).
        if apply_dir_builtin(argv, state):
            return
        judge(list(argv), state, ctx)
        log.record(argv, state)

    ctx = Context()
    prose_gate = prose_skip_safe(cmd)
    walk(log.text, 0, State(payload_cwd, payload_cwd=payload_cwd), ctx, run_command,
         skip_single_quoted_spans=prose_gate)
    ctx.leftover_mode = True
    states = sorted(ctx.visited)
    done = set()
    while ctx.leftovers:
        span, depth = ctx.leftovers.pop(0)
        if (span, depth) in done:
            continue
        done.add((span, depth))
        for st_cwd, env in states:
            walk(span, depth, State(st_cwd, dict(env), payload_cwd), ctx, run_command,
                 skip_single_quoted_spans=prose_gate)

    candidates = "\n".join(ctx.lines)
    if not candidates.rstrip("\n"):
        return allow

    err = []
    blocked = ""
    unresolved = []
    budget = os.environ.get("SYG_PR_PARITY_BUDGET_S", "")
    if not budget or any(c not in "0123456789" for c in budget) or budget == "0":
        budget = 25
    else:
        budget = int(budget)
    started = time.monotonic()
    for line in candidates.rstrip("\n").split("\n"):
        # `dir\tbase\thead\tfile`: file stays last so it takes any remainder;
        # missing fields read as empty.
        fields = line.split("\t", 3)
        directory = fields[0]
        if directory == "#unresolved":
            # `#unresolved\tdir\t-\traw word`: a --body-file/--base/--head
            # value the walk could not expand. The shell could pass anything,
            # so it blocks (never skips) where a readable body file would be
            # linted: the adoption checks below run on dir.
            directory = fields[1] if len(fields) > 1 else ""
        base = fields[1] if len(fields) > 1 else ""
        head = fields[2] if len(fields) > 2 else ""
        file = fields[3] if len(fields) > 3 else ""
        if not directory:
            continue
        if directory == "#skip":
            err.append(f"pr-parity-gate: skipped (body file written in this command: {file})")
            continue
        if not os.path.isdir(directory):
            continue
        try:
            top = subprocess.run(["git", "-C", directory, "rev-parse", "--show-toplevel"],
                                 capture_output=True)
        except OSError:
            continue
        if top.returncode != 0:
            continue
        top = top.stdout.decode("utf-8", "replace").rstrip("\n")
        if not os.path.isfile(os.path.join(top, "docs", "harness-parity.md")):
            continue
        if fields[0] == "#unresolved":
            unresolved.append(file)
            continue
        if head:
            head_branch = head.partition(":")[2] if ":" in head else head
            try:
                cur = subprocess.run(
                    ["git", "-C", directory, "symbolic-ref", "--short", "-q", "HEAD"],
                    capture_output=True)
            except OSError:
                cur = None
            cur_branch = cur.stdout.decode("utf-8", "replace").rstrip("\n") \
                if cur is not None and cur.returncode == 0 else ""
            if not cur_branch or head_branch != cur_branch:
                err.append(f"pr-parity-gate: skipped (--head names another branch: {head})")
                continue
        if not os.path.isfile(lint) or not os.access(lint, os.X_OK):
            err.append("pr-parity-gate: skipped (parity-matrix-lint not found)")
            continue
        if not os.access(file, os.R_OK) or os.path.isdir(file):
            err.append(f"pr-parity-gate: skipped (body file not readable: {file})")
            continue
        if not base or base == "-":
            try:
                got = subprocess.run(
                    ["git", "-C", directory, "symbolic-ref", "--short",
                     "refs/remotes/origin/HEAD"], capture_output=True)
            except OSError:
                got = None
            base = got.stdout.decode("utf-8", "replace").rstrip("\n") \
                if got is not None and got.returncode == 0 else ""
            if not base:
                base = "origin/main"
        if not (base.startswith("origin/") ):
            base = "origin/" + base
        remaining = budget - int(time.monotonic() - started)
        if remaining < 2:
            err.append("pr-parity-gate: skipped (time budget spent)")
            continue
        if shutil.which("timeout") is not None:
            try:
                got = subprocess.run(
                    ["timeout", str(remaining), lint, "--root", directory,
                     "--diff-base", base, "--pr-body", file],
                    capture_output=True)
            except OSError:
                continue
        else:
            try:
                got = subprocess.run(
                    [lint, "--root", directory, "--diff-base", base, "--pr-body", file],
                    capture_output=True)
            except OSError:
                continue
        rc = got.returncode
        out = (got.stdout + got.stderr).decode("utf-8", "replace").rstrip("\n")
        if rc == 0:
            continue
        if rc == 1:
            blocked = blocked + "\n" + out if blocked else out
        elif rc == 124:
            err.append(f"pr-parity-gate: skipped (parity-matrix-lint timed out (budget {budget} s))")
        else:
            err.append(f"pr-parity-gate: skipped (parity-matrix-lint exited {rc})")

    if not blocked and not unresolved:
        return (0, "", "\n".join(err) + "\n" if err else "")

    stderr = ""
    if unresolved:
        stderr += (
            "PR PARITY GATE — a --body-file, --base or --head value cannot be resolved (blocked, not skipped)\n"
            + "".join("  raw word: " + word + "\n" for word in unresolved)
            + "Fix: name the body file, base and head as literal words (a value the shell builds from a loop item, a command's output or an unset name could be anything, so it is blocked here), then retry.\n"
            "Off switch: SYG_DISABLE=pr-parity\n"
        )
    if blocked:
        stderr += (
            "PR PARITY GATE — parity-matrix-lint failed on this PR (a missing row citation or a matrix error)\n"
            + blocked + "\n"
            "Fix: cite each missing row ID above in the PR body, or fix the docs/harness-parity.md error it names, then retry.\n"
            "Off switch: SYG_DISABLE=pr-parity\n"
        )
    if err:
        stderr = "\n".join(err) + "\n" + stderr
    return (2, "", stderr)
