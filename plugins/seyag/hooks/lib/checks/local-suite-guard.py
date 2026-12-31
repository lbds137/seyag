"""local-suite-guard's verdict logic as an event-bundle python member.

Judges a Bash payload for full-suite runs on the local machine in a repo
that adopted cloud-first tests (the .claude/cloud/suite.md marker above the
runner's repo root): the same execution-order walk, the same full-vs-named
rule, the same job-runner payload judgment, and the same backup-mode probe
the fork wrapper ran. The fork wrapper keeps the cheap prefilters (jq and
python3 presence, the bypass substring, the cloud-session exemption, the
SYG_LOCAL_SUITE_MODE=local zero-fork exit, the runner-token prefilter) and
delegates here, so python stays off the non-runner path in fork mode;
bundle mode runs this check() directly and reproduces those prefilters —
bundle mode never runs the wrapper.

Fail-open, as the wrapper header lists: unparsable JSON or an empty
command, a lib import failure, any python exception, a relative or missing
cwd. The wrapper's sys.path.insert(HOOK_LIB) line died: both loaders put
hooks/lib on sys.path before importing this module, so the
shell_quotes/shell_state imports here resolve directly; they sit inside
check()'s own try so an import failure returns allow exactly as the old
non-zero exit did.

The mode probe runs only when SYG_LOCAL_SUITE_MODE is auto/unset/empty and
SYG_LOCAL_SUITE_MODE_CMD is set, ONLY after a blocking full-suite match in
an adopted repo, with the identical timeout argv, and its ASCII-trimmed
output decides local (allow) / held (block, with the on-hold message) /
cloud (block) / note (enforce cloud).

Only Python stdlib is imported at the top (plus lib/json_fields.py, which
the loaders put on sys.path), so -I -B writes zero bytecode.
"""

import json
import os
import posixpath
import re
import shutil
import subprocess

import json_fields

# Suite runner paths, repo-root-relative; the env knob EXTENDS the defaults.
RUNNERS = ["tests/run", "tests/run-probes.sh"]
RUNNERS += [w for w in re.split(r"[:,\s]+", os.environ.get("SYG_LOCAL_SUITE_RUNNERS")
                                or "") if w]

# Job runners whose `run` payload is judged as text: long-job by default,
# plus the basename of SYG_LONG_JOB_CMD's first word (the alias
# lossy-pipe-guard and long-job-chain-guard already refuse, so a renamed
# runner is judged here too), plus the env knob's entries.
JOB_WRAPPERS = {"long-job"}
_lj_words = os.environ.get("SYG_LONG_JOB_CMD", "").split()
if _lj_words:
    JOB_WRAPPERS.add(posixpath.basename(_lj_words[0]))
JOB_WRAPPERS.update(w for w in re.split(r"[:,\s]+",
                  os.environ.get("SYG_LOCAL_SUITE_JOB_WRAPPERS") or "") if w)

# File-form shell interpreters: `bash tests/run …` runs the runner file. `-c`
# strings are the walker's job and are not stripped.
SHELLS = {"bash", "sh", "zsh", "dash", "ksh", "source", "."}
# bash's long options holding an `n` or `o`, in the one-dash spelling it also accepts.
ONE_DASH_LONG = {"-dump-strings", "-dump-po-strings", "-init-file", "-login", "-noediting",
                 "-noprofile", "-norc", "-posix", "-pretty-print", "-verbose", "-version"}
# Informational commands: they report on the runner, they do not run it.
# (`command`/`builtin` are pass-through prefixes, stripped in judge.)
INFO_CMDS = {"type", "which"}
# A subset selection: any of these makes the run not-full. Exception: a
# --shard naming one shard of one (I/1 — N == 1, leading zeros included:
# 1/01 is 1/1) selects the whole suite — that is a full run (shard_full
# below); I/N with N > 1 runs only shard I of N and stays a subset.
SELECTORS = {"--class", "--shard", "--only", "--filter", "--grep", "--for-diff"}
# A repo's own runner may select a subset with a flag of its own: the env knob
# EXTENDS the built-in set (unset or empty leaves it — no disable path).
# Matching is by flag name: an entry (like a command word) may carry a =value
# suffix, so normalize each entry to its bare flag here.
for _w in re.split(r"[:,\s]+", os.environ.get("SYG_LOCAL_SUITE_SELECTION_FLAGS") or ""):
    if _w:
        SELECTORS.add(_w.partition("=")[0])
# No-op flags: the runner would not run the suite at all.
NOOPS = {"-h", "--help", "--dry-run", "--list", "--version"}
# Value-taking flags that do NOT select a subset; their value word is
# consumed (`-j 4` stays a full run). Only flags the default runners define:
# a flag here swallows the following word, so anything else (an unknown
# option, or a probe named after one) must not be listed.
VALUE_FLAGS = {"-j", "--jobs", "--durations-out"}

MARKER = posixpath.join(".claude", "cloud", "suite.md")
_ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
# A --shard value selecting one shard of one (I/N with N == 1) is the whole
# suite, not a subset; N > 1 runs only shard I of N, whatever I is (4/4 is
# the last quarter).
SHARD_FULL = re.compile(r"^(\d+)/(\d+)$")
# Shell control operators that end a command inside a payload string: the
# standalone words, and the same glued onto a word's tail (`4;`). The tail
# group cannot end on an operator character, so a standalone `&&` stays
# whole here and cuts at the standalone test below, instead of splitting
# into `&` + `&` and reading the leftover as a probe name.
_CTRL_TAIL = re.compile(r"^(.*[^\s;&|])(&&|\|\||\|&|[;|&])$")
_CTRL = re.compile(r"^(?:&&|\|\||\|&|[;|&])$")


def shard_full(v):
    """True for a --shard value that selects the whole suite (N == 1)."""
    m = SHARD_FULL.match(v)
    return bool(m) and int(m.group(2)) == 1


def _judged_word(word, state):
    """The word the runner would see, or None when the word must be judged
    as the full suite: expand_or_none (the walk state's bound variables),
    plus the word-split rule of shell_state._loop_item_value — a `$` word
    whose expansion holds IFS whitespace is dropped or split by bash
    (`P=' '; tests/run $P` runs the bare runner), so it is not a probe-name
    canary."""
    w = expand_or_none(word, state)
    if w is None or ("$" in word and any(c in w for c in " \t\n")):
        return None
    return w


def _segments(tokens):
    """A token stream cut at shell control operators into segments; a
    trailing operator glued onto a word (`4;`) cuts too. Redirections stay
    in, for strip_redirections."""
    segs, cur = [], []
    for t in tokens:
        while True:
            if _CTRL.fullmatch(t):   # a bare operator cuts cleanly — testing it
                segs.append(cur)     # first keeps `&&` from splitting into `&`+`&`
                cur = []
                t = ""
                break
            m = _CTRL_TAIL.match(t)
            if m:
                cur.append(m.group(1))
                segs.append(cur)
                cur = []
                t = m.group(2)
            else:
                break
        if t:
            cur.append(t)
    segs.append(cur)
    return segs


def adopted(root):
    """True when root or an ancestor holds the adoption marker. A relative
    root (a relative payload cwd) is unresolvable: fail open."""
    if not root or not root.startswith("/"):
        return False
    d = posixpath.normpath(root)
    while True:
        if os.path.isfile(posixpath.join(d, MARKER)):
            return True
        # The walk stops at a .git DIRECTORY — an independent repo nested
        # inside an adopted one is its own boundary, unadopted. A .git FILE
        # is a gitdir pointer: a linked worktree's points into the parent's
        # .git/worktrees/ and stays adopted; a submodule's points into
        # .git/modules/ — its own tree, unadopted; any other or unreadable
        # pointer stops the walk (unadopted).
        if os.path.isdir(posixpath.join(d, ".git")):
            return False
        gp = posixpath.join(d, ".git")
        if os.path.isfile(gp):
            try:
                with open(gp, encoding="utf-8", errors="replace") as fh:
                    m = re.search(r"gitdir:\s*(\S+)", fh.read(4096))
            except OSError:
                return False
            if not m or "/worktrees/" not in m.group(1):
                return False
        if d == "/":
            return False
        d = posixpath.dirname(d)


def runner_root(word, cwd):
    """The directory the runner path resolves against: dirname of the word
    resolved against cwd (absolute words ignore cwd), or None when that is
    not a usable absolute path."""
    p = word if word.startswith("/") else posixpath.join(cwd or "/", word)
    p = posixpath.normpath(p)
    return posixpath.dirname(p) if p.startswith("/") else None


def runner_word(word):
    return any(word == r or word.endswith("/" + r) for r in RUNNERS)


def full_run(words, state):
    """(is_full, detail) for the words after the runner: a subset selection,
    a no-op flag, or probe names make it not-full; words running out with
    none of those is the full suite. Each judged word is expanded from the
    walk `state` first (a `--shard $s` whose loop bound s is judged as its
    value); a word still holding `$` or a backtick could spell anything,
    including no selection at all, so it reads as the full suite (fail
    closed), as does a `--shard` or value-flag word bash would drop or split
    (an unset `$N` before a probe name makes it the flag's value). Leading
    VAR=val assignments are skipped unexpanded, as before."""
    i = 0
    while i < len(words):
        if _ASSIGN.match(words[i]):
            i += 1
            continue
        w = _judged_word(words[i], state)
        if w is None:
            return True, ""
        if w in NOOPS:
            return False, ""
        if w.startswith("-") and w != "-":
            base, eq, val = w.partition("=")
            if base in SELECTORS:
                # A --shard value naming one shard of one is the full suite:
                # keep judging (a later probe name still makes it a canary).
                if base == "--shard":
                    v = val if eq else _judged_word(words[i + 1] if i + 1 < len(words) else "", state)
                    if v is None:
                        return True, ""
                    if not shard_full(v):
                        return False, ""
                    if not eq:
                        i += 1  # consume the value word
                else:
                    return False, ""
            elif base in VALUE_FLAGS and not eq:
                # The value word is consumed only when it is a word bash
                # passes: an unset `$N` is dropped and the next word (a probe
                # name) becomes this flag's value, so the runner goes bare.
                if i + 1 >= len(words) or _judged_word(words[i + 1], state) is None:
                    return True, ""
                i += 1  # consume the value word
            i += 1
            continue
        return False, w[:40]  # a probe name: the local canary
    return True, ""


def shell_script_at(a):
    """(index, noexec) for a file-form shell command `a` (a[0] is the shell):
    the index of the script word (len(a) when there is none) and whether an
    option word before it sets noexec, so the shell only reads the script.
    `-o`/`-O`, alone or in a cluster (`-euo pipefail`), and `--rcfile` consume a
    value, `--` ends the options and the scan stops at `-c`. bash also takes its
    long options with one dash (`-login`), which are no clusters. A `+` word
    unsets what the `-` word sets, and the last setting wins. `source` and `.`
    take no such options: a `+` word is their script, and noexec never holds."""
    i, noexec = 1, False
    sources = a[0].rsplit("/", 1)[-1] in ("source", ".")
    signs = ("-",) if sources else ("-", "+")
    while i < len(a) and a[i].startswith(signs) and a[i] not in ("--", "-c"):
        w = a[i]
        cluster = not w.startswith("--") and w not in ONE_DASH_LONG
        if cluster and ("n" in w or "o" in w and a[i + 1:i + 2] == ["noexec"]):
            noexec = w[0] == "-"
        takes_value = (cluster and ("o" in w or "O" in w)
                       or w.lstrip("-") in ("rcfile", "init-file"))
        i += 2 if takes_value else 1
    if i < len(a) and a[i] == "--":
        i += 1
    return i, noexec and not sources


def judge(argv, state, ctx):
    if not argv:
        return
    # `command`/`builtin` run what follows unless reporting (-v/-V): strip
    # them (and command's -p path option) and judge the rest; bare, or
    # before -v/-V, they are informational.
    while argv and argv[0].rsplit("/", 1)[-1] in ("command", "builtin"):
        if len(argv) > 1 and argv[1] in ("-v", "-V"):
            return
        argv = argv[1:]
        if argv and argv[0] == "-p":
            if len(argv) > 1 and argv[1] in ("-v", "-V"):
                return
            argv = argv[1:]
    if not argv:
        return
    # type/which report on their argument in any form; they never run it.
    if argv[0].rsplit("/", 1)[-1] in INFO_CMDS:
        return
    unwrapped, info = unwrap_runners(argv)
    if not unwrapped:
        return
    # Redirections are not arguments: `tests/run >/tmp/out` is the full suite
    # with its output redirected, not a probe named /tmp/out.
    a = strip_redirections(list(unwrapped))
    if not a:
        return
    # A runner prefix that changed directory (`env -C DIR`, `sudo -D DIR`)
    # moves where the runner resolves: judge adoption there, not on the
    # session cwd. A relative DIR resolves against it.
    cwd = state.cwd or ""
    d = info.get("chdir_dir")
    if d:
        cwd = posixpath.join(cwd or "/", d)
    name = a[0].rsplit("/", 1)[-1]

    if name in JOB_WRAPPERS:
        rest = a[1:]
        i = 0
        while i < len(rest) and rest[i].startswith("-") and rest[i] != "-":
            # long-job itself takes no options before `run` (its run options
            # come after `run NAME`); this loop serves knob-named wrappers of
            # other repos, which may take pre-run options. The list mirrors
            # long-job's own value-taking options as the closest default:
            # those are skipped with their value; an unknown option consumes
            # only itself, so if it takes a value that value lands where
            # `run` is expected, the wrapper is not judged, and the hook
            # fails open.
            i += 2 if rest[i] in ("--env", "--nice", "--min-mb", "--wait-mem",
                                  "--mem-max", "--slice", "-p", "--property") else 1
        if i >= len(rest) or rest[i] != "run":
            return
        payload = []
        for j in range(i + 1, len(rest)):
            if rest[j] == "--":
                payload = rest[j + 1:]
                break
        if not payload:
            return
        # The payload is judged like a command line: its own runner prefixes
        # are unwrapped the same way (a payload `env -C DIR` moves where its
        # runner resolves), its runner word resolves the repo root adoption
        # is judged on (not the session cwd), and the same full-vs-named
        # rule applies — a single named probe through the wrapper stays
        # local, a full run blocks. Fail open when the payload's root or
        # marker cannot be resolved.
        pargv, pinfo = unwrap_runners(list(payload))
        pcwd = cwd
        pd = pinfo.get("chdir_dir")
        if pd:
            pcwd = posixpath.join(cwd or "/", pd)
        # A payload that is a noexec shell runs nothing, as on the direct path.
        if pargv and pargv[0].rsplit("/", 1)[-1] in SHELLS and shell_script_at(pargv)[1]:
            return
        for j, w in enumerate(pargv):
            if runner_word(w):
                root = runner_root(w, pcwd)
                if root is None or not adopted(root):
                    return
                is_full, _detail = full_run(pargv[j + 1:], state)
                if is_full:
                    ctx.add(f"{name} run … -- {w[:40]}…: "
                            "the payload runs the full suite locally")
                return
        # The runner only appears inside a payload word (a `bash -c` string
        # the lexer cannot open): its whitespace tokens get the same
        # full-vs-named rule, judged as text against the wrapper's own cwd.
        # Shell operators cut the segments (`;`, `&&`, `||`, `|`, `&`, and a
        # trailing one glued onto a word) and redirections are stripped
        # first, as on the direct path. A runner word whose tail holds
        # nothing (`echo tests/run`) still reads as a full run — the
        # accepted over-block, the bypass covers it.
        tokens = [t for w in pargv for t in w.split()]
        if adopted(pcwd or ""):
            done = False
            for seg in _segments(tokens):
                a2 = strip_redirections(seg)
                for j, t in enumerate(a2):
                    if runner_word(t):
                        is_full, _detail = full_run(a2[j + 1:], state)
                        if is_full:
                            why = ("the payload mentions the runner"
                                   if not a2[j + 1:]
                                   else "the payload runs the full suite locally")
                            ctx.add(f"{name} run … -- {t[:40]}…: {why}")
                            done = True
                        break
                if done:
                    break
        return

    # A file-form shell prefix: `bash -eu tests/run` runs the runner file, and
    # `bash -n tests/run` only checks its syntax. `bash -c '…'` strings are the
    # walker's child shells (its walk judges them there), not this branch.
    if name in SHELLS:
        i, noexec = shell_script_at(a)
        if noexec:
            return
        if i < len(a) and runner_word(a[i]):
            a = a[i:]

    if not runner_word(a[0]):
        return
    if not adopted(runner_root(a[0], cwd)):
        return
    is_full, _detail = full_run(a[1:], state)
    if not is_full:
        return
    ctx.add(f"full suite: {a[0]} with no probe names")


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


def run_command(argv, state, ctx):
    if apply_dir_builtin(argv, state):
        return
    judge(list(argv), state, ctx)


def _bare(value):
    """jq's `// empty` in front of the shared `s` read: null AND false yield
    nothing, everything else reads like `jq -r`."""
    return "" if value is None or value is False else json_fields.s(value)


def check(payload_text):
    allow = (0, "", "")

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
    global State, apply_dir_builtin, expand_or_none, walk
    try:
        from prose_skip import prose_skip_safe
        from shell_quotes import strip_redirections, unwrap_runners
        from shell_state import State, apply_dir_builtin, expand_or_none, walk
    except Exception:
        return allow

    # Bypass: a cloud outage, or a deliberate local full run. The bare name
    # counts — even as NAME=0 or inside another value, a plain substring
    # match by intent — so a job runner can carry it with --env.
    if "SYG_ALLOW_LOCAL_FULL_SUITE" in cmd:
        return allow
    # Cloud sessions are exempt: the ruling bans LOCAL suite loading, and the
    # cloud VM's own suite launch must not block itself.
    if os.environ.get("CLAUDE_CODE_REMOTE", "") == "true":
        return allow
    # Config-time backup mode: `local` allows immediately; `held` refuses a
    # blocking full suite with a says-on-hold message (no route is offered);
    # `cloud` enforces cloud-first; `auto` or unset/empty delegates to
    # SYG_LOCAL_SUITE_MODE_CMD only when a command would otherwise block.
    # Unrecognized values fail closed to `cloud` with a note.
    mode = os.environ.get("SYG_LOCAL_SUITE_MODE") or ""
    mode_note = ""
    mode_consult_cmd = False
    held_by = ""
    if mode == "local":
        return allow
    if mode == "held":
        held_by = "SYG_LOCAL_SUITE_MODE"
    elif mode == "cloud":
        pass
    elif mode in ("", "auto"):
        mode_consult_cmd = True
    else:
        # The wrapper's 40-char cntrl-stripped display value ([[:cntrl:]]).
        disp = "".join(ch for ch in mode[:40]
                       if not (ch < " " or ch == "\x7f"))
        mode_note = ("Note: SYG_LOCAL_SUITE_MODE '" + disp
                     + "' is unrecognized (expected cloud, local, held, or "
                       "auto); enforcing cloud mode.")
    # Cheap prefilter: nothing to judge without a runner mention. The runners
    # SYG_LOCAL_SUITE_RUNNERS names join the default token, so the shortcut
    # survives the knob.
    hit = False
    for t in ["tests/run"] + [w for w in re.split(
            r"[:,\s]+", os.environ.get("SYG_LOCAL_SUITE_RUNNERS") or "") if w]:
        if t in cmd:
            hit = True
            break
    if not hit:
        return allow

    payload_cwd = _bare(payload.get("cwd")) or os.getcwd()

    ctx = Context()
    # Decided once on the whole command; nested and leftover walks inherit it.
    prose_gate = prose_skip_safe(cmd)
    walk(cmd, 0, State(payload_cwd, payload_cwd=payload_cwd), ctx, run_command,
         skip_single_quoted_spans=prose_gate)

    # A substitution span the walk couldn't place at a command is judged
    # against EVERY state the text passes through; block if any resolves.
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
                 run_command, skip_single_quoted_spans=prose_gate)

    if not ctx.lines:
        return allow

    body = "".join("  - " + line + "\n" for line in ctx.lines)

    # Dynamic backup-mode probe: invoked ONLY after a blocking full-suite
    # match in an adopted repo, when SYG_LOCAL_SUITE_MODE is auto/unset/empty
    # and SYG_LOCAL_SUITE_MODE_CMD is non-empty.
    if mode_consult_cmd and (os.environ.get("SYG_LOCAL_SUITE_MODE_CMD") or ""):
        mode_cmd = os.environ["SYG_LOCAL_SUITE_MODE_CMD"]
        mode_to = 5
        raw_to = os.environ.get("SYG_LOCAL_SUITE_MODE_CMD_TIMEOUT") or ""
        if re.fullmatch(r"[0123456789]{1,8}", raw_to):
            mode_to_n = int(raw_to, 10)
            if 1 <= mode_to_n <= 600:
                mode_to = mode_to_n
        if shutil.which("timeout"):
            argv_tail = ["timeout", "-k", "1", str(mode_to), "bash", "-c",
                         mode_cmd, "_", payload_cwd]
            try:
                # The old `cd -- "$CWD" || true`: cwd kwarg, falling back to
                # the hook's own cwd when setting it fails (the except below).
                proc = subprocess.run(argv_tail, stdin=subprocess.DEVNULL,
                                      cwd=payload_cwd, capture_output=True)
            except OSError:
                proc = subprocess.run(argv_tail, stdin=subprocess.DEVNULL,
                                      capture_output=True)
            if proc.returncode == 0:
                # The wrapper's LC_ALL=C [[:space:]] trim: the ASCII
                # whitespace class, both ends.
                trimmed = proc.stdout.decode(
                    "utf-8", "replace").strip(" \t\n\r\f\v")
                if trimmed == "local":
                    return allow
                if trimmed == "held":
                    held_by = "SYG_LOCAL_SUITE_MODE_CMD"
                elif trimmed != "cloud":
                    mode_note = ("Note: SYG_LOCAL_SUITE_MODE_CMD returned "
                                 "an unrecognized mode (expected 'local', "
                                 "'cloud' or 'held'); enforcing cloud mode.")
            elif proc.returncode in (124, 137):
                mode_note = ("Note: SYG_LOCAL_SUITE_MODE_CMD timed out after "
                             + str(mode_to) + "s; enforcing cloud mode.")
            else:
                mode_note = ("Note: SYG_LOCAL_SUITE_MODE_CMD failed (exit "
                             + str(proc.returncode) + "); enforcing cloud "
                               "mode.")
        else:
            mode_note = ("Note: SYG_LOCAL_SUITE_MODE_CMD skipped (no timeout "
                         "binary on PATH); enforcing cloud mode.")

    # The two closing lines both banners share.
    probe_tail = ("Single probes stay local: run the probe file directly, e.g."
                  " bash tests/<name>.probe.sh.\n"
                  + "--shard is a suite slice, not a canary: --shard 1/1 (one "
                    "shard of one) runs the whole suite.\n")
    if held_by:
        return (2, "", "LOCAL SUITE GUARD — full suites are on hold\n"
                + body
                + "Full suites are on hold on every route (" + held_by
                + " says held), for example until the usage limit resets.\n"
                + "Keep the run for later; nothing here can start it now.\n"
                + probe_tail)
    banner = ("LOCAL SUITE GUARD — full suite on the local machine\n"
              + body
              + "This repo adopted cloud-first tests (.claude/cloud/suite.md):"
                " the full suite runs on the repo's cloud runner, not here.\n"
              + "  run the suite through this repo's cloud entry point (see "
                ".claude/cloud/suite.md)\n"
              + "  a green run there becomes the push-gate stamp\n"
              + probe_tail
              + "When cloud runs are unavailable, switch to backup local mode"
                " in seyag config\n"
              + "(SYG_LOCAL_SUITE_MODE=local or SYG_LOCAL_SUITE_MODE_CMD), or"
                " for one command\n"
              + "prefix it with SYG_ALLOW_LOCAL_FULL_SUITE=1 (behind a job"
                " runner, pass the bare\n"
              + "name through, e.g. its --env flag: RUNNER run j --env"
                " SYG_ALLOW_LOCAL_FULL_SUITE -- …).\n")
    if mode_note:
        banner += mode_note + "\n"
    return (2, "", banner)
