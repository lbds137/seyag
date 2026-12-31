"""backlog-priority-guard's verdict logic as an event-bundle python member.

Judges a Bash payload for backlog.md creates, edits and draft promotions
that would land a To Do / In Progress task without a priority: the same
execution-order walk, the same store lookup per command's effective cwd,
the same CLI-shape judgment, and the same banner the fork wrapper printed.
The fork wrapper keeps the cheap prefilters (jq and python3 presence, the
SYG_TRACKING_SURFACE activation exit, the backlog mention prefilter) and
delegates here; bundle mode runs this check() directly and never sees the
wrapper. Per-command SYG_ALLOW_NO_PRIORITY=1 approval is matched via
lib/approval_token.py inside the walk.

Fail-open, as the wrapper header lists: no jq/python3 (the wrapper's
checks), unparsable JSON or an empty command, a lib import failure, any
python exception, no store, or an unresolvable (None/relative) cwd. A judged
word that is a whole-word expansion (starts with `$`) is resolved from the
walk's state before judging when it resolves to one word; one the walk
cannot resolve, or whose value holds IFS whitespace, leaves the command
unjudged (the shared shell_state.expand_judged_word rule). The
wrapper's sys.path.insert(HOOK_LIB) line died: both loaders put hooks/lib
on sys.path before importing this module, so the shell_quotes/shell_state
imports here resolve directly; they sit inside check()'s own try so an
import failure returns allow exactly as the old non-zero exit did.
CONFIG_CACHE stays a module-level dict (one process per invocation in fork
mode; in bundle mode one check() call per command still reads it through —
a cached store's config cannot change mid-bundle, and the cache's key is
the store root).

Only Python stdlib is imported at the top (plus lib/json_fields.py, which
the loaders put on sys.path), so -I -B writes zero bytecode.
"""

import json
import os
import posixpath
import re

import json_fields


REQUIRED = {
    w.strip().casefold()
    for w in (os.environ.get("SYG_BACKLOG_PRIORITY_STATUSES")
              or "To Do,In Progress").split(",")
    if w.strip()
}
# Options that take no value word when judging task edit positionals (and task
# create flags): everything else is read as one option word plus one value.
BOOLEANS = {"--plain", "--draft", "-h", "--help", "--no-dod-defaults"}
# Also value-less: any option starting with one of these (--clear-labels,
# --no-dod-defaults, ...; backlog 1.55.3 lists no value-taking option so named).
BOOLEAN_PREFIXES = ("--clear-", "--no-")
# Basenames of the CLI program (the npm package is backlog.md).
PROGRAMS = {"backlog", "backlog.md"}
HELP = {"-h", "--help"}
CONFIG_CACHE = {}


def config_value(store, key):
    """One `key: value` line of the store's backlog/config.yml, unquoted; None
    when the file or the key is missing (or the value is empty)."""
    if store not in CONFIG_CACHE:
        try:
            with open(posixpath.join(store, "backlog", "config.yml"),
                      encoding="utf-8", errors="replace") as f:
                CONFIG_CACHE[store] = f.read().splitlines()
        except OSError:
            CONFIG_CACHE[store] = []
    for line in CONFIG_CACHE[store]:
        m = re.match(r"^\s*[A-Za-z0-9_]+:\s*(.*?)\s*$", line)
        if m and line.split(":", 1)[0].strip() == key:
            return m.group(1).strip("\"'") or None
    return None


def find_store(cwd):
    """Nearest ancestor of cwd (inclusive) holding backlog/config.yml; the store
    root directory, or None at / without a hit."""
    d = posixpath.normpath(cwd)
    while True:
        if os.path.isfile(posixpath.join(d, "backlog", "config.yml")):
            return d
        if d == "/":
            return None
        d = posixpath.dirname(d)


def has_priority(path):
    """True when the file's YAML frontmatter (between the first two --- lines)
    holds a priority: key with a non-empty value."""
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            lines = f.read().splitlines()
    except OSError:
        return True  # unreadable: the CLI will complain, not this guard
    if not lines or lines[0].strip() != "---":
        return True  # no frontmatter to judge
    for line in lines[1:]:
        if line.strip() == "---":
            break
        m = re.match(r"^\s*priority:\s*(\S.*?)\s*$", line)
        if m and m.group(1).strip().strip("\"'"):
            return True
    return False


def store_file(store, subdir, want):
    """First <store>/backlog/<subdir> entry whose name starts with `want`
    (case-insensitive, `want` already ends with " - "); None when absent."""
    try:
        for entry in os.scandir(posixpath.join(store, "backlog", subdir)):
            if entry.name.lower().startswith(want) and entry.name.endswith(".md"):
                return entry.path
    except OSError:
        return None
    return None


def scan_options(words):
    """One pass over the CLI words of a judged verb: returns (positionals,
    booleans, status_value, has_priority). Every option word except the known
    boolean flags is treated as taking one value word, so a value is never
    mistaken for a positional ID."""
    positionals, bools, status, prio = [], set(), None, False
    i = 0
    while i < len(words):
        w = words[i]
        if w == "--":
            positionals.extend(words[i + 1:])
            break
        if w.startswith("-") and w != "-":
            if w in BOOLEANS or w.startswith(BOOLEAN_PREFIXES):
                bools.add(w)
                i += 1
                continue
            if w.startswith("-s") and len(w) > 2 and not w.startswith("--"):
                status = w[2:]  # glued -sVALUE (quotes already removed)
                i += 1
                continue
            if "=" in w:
                key, val = w.split("=", 1)
                i += 1
            else:
                key, val = w, None
                i += 1
                if i < len(words):
                    val = words[i]
                    i += 1
            if key in ("-s", "--status"):
                status = val
            elif key == "--priority":
                if val and val.strip():
                    prio = True
            continue
        positionals.append(w)
        i += 1
    return positionals, bools, status, prio


def cli_of(unwrapped):
    """(cli_argv_after_backlog, reroot) when unwrapped runs the backlog CLI,
    else None. Basenames are compared, so node_modules/.bin/backlog matches.
    reroot is a pnpm/yarn -C/--dir directory that re-roots the store lookup."""
    argv = strip_redirections(list(unwrapped))
    if not argv:
        return None
    name = argv[0].rsplit("/", 1)[-1]
    rest = argv[1:]
    if name in PROGRAMS:
        return rest, None
    if name in ("npx", "pnpx", "bunx"):
        i = 0
        while i < len(rest) and rest[i].startswith("-") and rest[i] != "-":
            # -p/--package VALUE consumes the next word; --package=VALUE is one.
            i += 2 if rest[i] in ("-p", "--package") else 1
        if i < len(rest) and rest[i].rsplit("/", 1)[-1] in PROGRAMS:
            return rest[i + 1:], None
        return None
    if name in ("pnpm", "yarn"):
        reroot = None
        i = 0
        while i < len(rest) and rest[i].startswith("-") and rest[i] != "-":
            flag = rest[i]
            if flag.startswith("--dir="):
                reroot = flag.split("=", 1)[1]
                i += 1
            elif flag in ("--dir", "-C"):
                if i + 1 < len(rest):
                    reroot = rest[i + 1]
                i += 2
            else:
                i += 1
        if i < len(rest) and rest[i] in ("exec", "run", "dlx"):
            i += 1
        if i < len(rest) and rest[i].rsplit("/", 1)[-1] in PROGRAMS:
            return rest[i + 1:], reroot
    return None


class Context:
    def __init__(self):
        self.lines = []  # violation lines, in first-seen order
        self.seen = set()
        self.promotes = []  # draft IDs a promote would strand without a priority
        self.visited = set()  # State snapshots the text passes through
        self.leftovers = []  # (span, depth) not placed at a command
        self.leftover_mode = False
        self.approved = False

    def add(self, line, promote=None):
        if line not in self.seen:
            self.seen.add(line)
            self.lines.append(line)
        if promote is not None and promote not in self.promotes:
            self.promotes.append(promote)


def expand_cli_words(cli, state):
    """`cli` with each whole-word expansion (a word starting with `$`) replaced
    by the single word shell_state.expand_judged_word resolves it to. A word
    the walk cannot resolve, or whose value holds IFS whitespace (one quoted
    word or several split ones — indistinguishable after dequoting, never
    split here), keeps its raw text, so the caller's `$`-word rule still sees
    it; a word with `$` later in it, not at its start, is judged raw."""
    out = []
    for w in cli:
        if w.startswith("$"):
            resolved = expand_judged_word(w, state)
            if resolved is not None:
                out.append(resolved)
                continue
        out.append(w)
    return out


def judge(cli, reroot, state, ctx):
    cli = expand_cli_words(cli, state)
    if not cli:
        return
    base = state.cwd
    if reroot is not None:
        base = resolve_cd(base, reroot) if base is not None else None
    if not base or not base.startswith("/"):
        return  # unresolvable cwd: that command is allowed
    store = find_store(base)
    if store is None:
        return
    prefix = (config_value(store, "task_prefix") or "task").lower()
    ident_re = re.compile(
        rf"^(?:{re.escape(prefix)}-)?(\d+(?:\.\d+)*)$", re.IGNORECASE)

    if (len(cli) >= 2 and cli[0] == "task" and cli[1] in ("create", "edit")
            and any(w.startswith("$") for w in cli[2:])):
        return  # an unresolvable expansion may carry --priority: not judged

    if len(cli) >= 2 and cli[0] == "task" and cli[1] == "create":
        _, bools, status, prio = scan_options(cli[2:])
        if prio or "--draft" in bools or HELP & bools:
            return
        if status is None:
            status = config_value(store, "default_status") or "To Do"
        if status.strip().casefold() in REQUIRED:
            ctx.add(f'create: resulting status "{status}"')
        return

    if len(cli) >= 2 and cli[0] == "task" and cli[1] == "edit":
        ids, bools, status, prio = scan_options(cli[2:])
        if HELP & bools:
            return
        if prio or status is None or status.strip().casefold() not in REQUIRED:
            return
        for ident in ids:
            m = ident_re.match(ident)
            if not m:
                continue
            f = store_file(store, "tasks", f"{prefix}-{m.group(1)} - ".lower())
            if f is not None and not has_priority(f):
                ctx.add(f"edit {ident}: file has no priority")
        return

    if len(cli) >= 2 and cli[0] == "draft" and cli[1] == "promote":
        if "to do" not in REQUIRED:
            return
        idents, bools, _, _ = scan_options(cli[2:])
        if HELP & bools:
            return
        for ident in idents:
            m = re.match(r"^(?:draft-)?(\d+(?:\.\d+)*)$", ident, re.IGNORECASE)
            if not m:
                continue
            f = store_file(store, "drafts", f"draft-{m.group(1)} - ".lower())
            if f is not None and not has_priority(f):
                ctx.add(f"draft promote {ident}: file has no priority",
                        promote=ident)
        return


def run_command(argv, state, ctx):
    if apply_dir_builtin(argv, state):
        return
    if ctx.approved:
        return
    if argv and argv[0].startswith("$"):
        argv = [expand_vars(argv[0], state)] + list(argv[1:])
    unwrapped, info = unwrap_runners(argv)
    if not unwrapped:
        return
    hit = cli_of(unwrapped)
    if hit is None:
        return
    judge(hit[0], hit[1], state, ctx)


def _bare(value):
    """jq's `// empty` in front of the shared `s` read: null AND false yield
    nothing, everything else reads like `jq -r`."""
    return "" if value is None or value is False else json_fields.s(value)


def check(payload_text):
    allow = (0, "", "")

    # Activation: only a backlog.md project (the settings env pin) runs this
    # guard. Bundle mode never runs the wrapper, so the module repeats it.
    if os.environ.get("SYG_TRACKING_SURFACE", "") != "backlog-md":
        return allow

    # --- payload (fail-open: the old jq failure made CMD empty, exit 0) ---
    try:
        payload = json.loads(payload_text)
    except Exception:
        return allow
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return allow
    tool_input = payload.get("tool_input")
    if not isinstance(tool_input, dict):
        return allow
    cmd = _bare(tool_input.get("command"))
    if not cmd:
        return allow

    # The lib imports live INSIDE check()'s try: an import failure returns
    # allow exactly as the old non-zero exit did. The global declaration
    # binds the module-level names the helpers above resolve at call time.
    global prose_skip_safe, strip_redirections, unwrap_runners
    global State, apply_dir_builtin, expand_judged_word, expand_vars
    global resolve_cd, walk
    try:
        from approval_token import pipeline_approved
        from prose_skip import prose_skip_safe
        from shell_quotes import strip_redirections, unwrap_runners
        from shell_state import (State, apply_dir_builtin, expand_judged_word,
                                 expand_vars, resolve_cd, walk)
    except Exception:
        return allow

    # Cheap prefilter: nothing to judge without a backlog mention at all.
    if "backlog" not in cmd:
        return allow

    payload_cwd = _bare(payload.get("cwd")) or os.getcwd()

    ctx = Context()
    # Decided once on the whole command; nested and leftover walks inherit it.
    prose_gate = prose_skip_safe(cmd)
    approve = (
        (lambda p: pipeline_approved(p, "SYG_ALLOW_NO_PRIORITY=1"))
        if "SYG_ALLOW_NO_PRIORITY=1" in cmd
        else None
    )
    walk(cmd, 0, State(payload_cwd, payload_cwd=payload_cwd), ctx, run_command,
         skip_single_quoted_spans=prose_gate, approve=approve)

    # A substitution span the walk couldn't place at a command (its text
    # doesn't survive into any word as written) is judged against EVERY state
    # the text passed through: block if any resolves, same as publish-gate.
    ctx.leftover_mode = True
    states = sorted(ctx.visited)
    done = set()
    while ctx.leftovers:
        span, depth = ctx.leftovers.pop(0)
        if (span, depth) in done:
            continue
        done.add((span, depth))
        for cwd, env in states:
            walk(span, depth, State(cwd, dict(env), payload_cwd), ctx,
                 run_command, skip_single_quoted_spans=prose_gate, approve=approve)

    if not ctx.lines:
        return allow

    body = "".join("  - " + line + "\n" for line in ctx.lines)
    body += "add --priority high|medium|low (or another priority backlog/config.yml lists)\n"
    for ident in ctx.promotes:
        body += "set it first: backlog draft edit " + ident \
            + " --priority <p>\n"

    banner = ("BACKLOG PRIORITY GUARD — task left without a priority\n"
              + body
              + "If the owner approved a priority-less task, prefix the "
                "command with SYG_ALLOW_NO_PRIORITY=1.\n")
    return (2, "", banner)
