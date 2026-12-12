#!/bin/bash
# PreToolUse:Bash hook (seyag plugin): refuse to run the full test suite on
# the local machine in a repo that adopted cloud-first tests. The presence of
# .claude/cloud/suite.md above the runner's repo root MEANS the repo adopted
# cloud-first — full local runs are refused; the marker is the only
# configuration. The ruling it enforces is the
# adopter's: once a repo's suite is cloud-green, full suites and gate runs go
# through the repo's cloud entry point (see .claude/cloud/suite.md; a green
# run there becomes the push-gate stamp), and the local machine stops loading
# for nothing. Single probes stay local by design, and a cloud VM session is
# exempt (CLAUDE_CODE_REMOTE=true, Claude Code's cloud-session environment
# variable): the ruling bans LOCAL suite loading, so the cloud VM's own suite
# launch must not block itself.
#
# WHAT IT BLOCKS (exit 2, message on stderr), per command:
#   - the suite runner with no probe-name arguments — the full suite. The
#     runner word is matched as `tests/run` (any spelling that ends in a
#     runner path: `./tests/run`, `<abs>/tests/run`), behind VAR=val
#     assignments or runner prefixes (env, nice, sudo, timeout, xargs — lib
#     unwrap_runners), behind a file-form shell (`bash tests/run`; option
#     words skipped, `-c` strings the walker judges itself), in any chain or
#     pipeline position. Redirections are stripped before judging, so
#     `tests/run >/tmp/out` is the full suite, not a probe named /tmp/out.
#     Adoption is judged on the RUNNER's repo root — the runner word is
#     resolved against the command's effective cwd and the marker is looked
#     up above that — so `/other/repo/tests/run` from inside an adopted repo
#     is allowed and an absolute runner path from outside it is not.
#   - a job-runner `run` payload (`<wrapper> run NAME -- tests/run …`),
#     judged with the same full-vs-named rule: the payload's own runner word
#     resolves the repo root adoption is judged on (not the session cwd), a
#     single named probe through the wrapper stays ALLOWED, and a full run
#     blocks. A runner mention inside a payload can OVER-BLOCK, and the
#     bypass covers it: a runner word at any payload position, even as an
#     argument to another command (`run j -- echo tests/run` — the runner
#     word reads as the payload's runner with nothing named after it), and
#     a runner inside one payload word (a `bash -c` string the lexer
#     cannot open) gets the same full-vs-named rule on its whitespace
#     tokens — shell operators cut the segments, redirections are
#     stripped — judged as text against the wrapper's own cwd.
#     Wrappers: `long-job` by default — seyag's own job runner — plus the
#     basename of SYG_LONG_JOB_CMD's first word (the alias lossy-pipe-guard
#     and long-job-chain-guard already refuse); extend with
#     SYG_LOCAL_SUITE_JOB_WRAPPERS (project scope for a repo's runner).
#
# ALLOWED: the runner WITH probe names or globs (`tests/run probe-a`,
# `tests/run 'probe-*'`) — the local single-probe canary; a SUBSET selection —
# a known selector flag (`--class`, `--shard`, `--only`, `--filter`, `--grep`,
# `--for-diff`, plus a repo's own selection flags named by
# SYG_LOCAL_SUITE_SELECTION_FLAGS; `--shard I/1` is the exception — one shard
# of one, leading zeros included: N == 1 selects the whole suite and reads as
# a full run, while I/N with N > 1 is a slice) or a no-op flag
# (`-h`, `--help`, `--dry-run`, `--list`, `--version`);
# value-taking non-selectors (`-j 4`, `--durations-out FILE`) are consumed and leave
# the run full; an informational mention (`type`/`which`, or
# `command`/`builtin` reporting with `-v`/`-V` — otherwise they run what
# follows and are judged); any command in a repo without the adoption marker;
# the cloud entry point itself.
#
# RUNNERS: `tests/run` and `tests/run-probes.sh` by default; SYG_LOCAL_SUITE_RUNNERS
# names extra runner paths (repo-root-relative or absolute, colon-, comma- or
# whitespace-separated) that join the set, read wherever the variable is set
# (user scope). An absolute entry must live inside the repo it gates: the
# adoption walk starts at the entry's own directory, so an entry outside
# never adopts.
#
# SELECTORS: `--class`, `--shard`, `--only`, `--filter`, `--grep`,
# `--for-diff` by default; SYG_LOCAL_SUITE_SELECTION_FLAGS names extra flags
# a repo's own runner uses to mark a subset run, joined to the set (colon-,
# comma- or whitespace-separated, read from the hook's environment — a settings
# env block, or a seyag config file at user or project scope; prefer project
# scope for flags specific to one repo; unset or empty leaves the built-ins —
# no disable path). A knob entry or a command word may carry a `=value` suffix;
# matching is by flag name. SELECTORS is checked before VALUE_FLAGS, so listing
# a value-taking flag (`-j`, `--jobs`, `--durations-out`) treats it as a subset
# selector.
#
# Deliberately NOT matched: bare program names from other ecosystems
# (`pytest`, `vitest`, `make test`, `pnpm test` — lossy-pipe-guard already
# treats those as suites for pipe truncation); a variable-held runner and a
# runner path assembled by substitution are not judged.
#
# ACTIVATION: per repo, by the marker file — nothing to configure, and the
# guard is inert everywhere else.
#
# BYPASS: SYG_ALLOW_LOCAL_FULL_SUITE anywhere in the command text (the bare
# name counts — even as NAME=0 or inside another value, a plain substring
# match by intent, so a job runner can carry the name through its env
# passthrough, e.g. `RUNNER run j --env SYG_ALLOW_LOCAL_FULL_SUITE -- …`).
#
# BACKUP MODE: config-time switch for when cloud runs are unavailable, without
# injecting SYG_ALLOW_LOCAL_FULL_SUITE=1 into every command:
#   - SYG_LOCAL_SUITE_MODE (user or project config.toml, or env; default
#     `cloud`): `local` exits 0 immediately before the prefilter (zero forks);
#     `cloud` enforces cloud-first and never runs SYG_LOCAL_SUITE_MODE_CMD;
#     `auto` (or unset/empty) delegates to SYG_LOCAL_SUITE_MODE_CMD when set.
#     Any other value fails closed to `cloud` with a stderr note.
#   - SYG_LOCAL_SUITE_MODE_CMD (user config or env only — refused from project
#     `.claude/seyag.toml`): run via `bash -c` with cwd set to the command's
#     cwd and passed as `$1` (`</dev/null`, stderr discarded) ONLY when a
#     command would otherwise block. Exit 0 printing `local` (ASCII-trimmed)
#     allows; `cloud` blocks quietly; other output, non-zero exit, or timeout
#     enforces `cloud` with a stderr note.
#   - SYG_LOCAL_SUITE_MODE_CMD_TIMEOUT (internal, default 5; ASCII integer
#     1..600 of at most 8 digits, else 5): timeout in seconds for the mode probe.
#
# WHERE COMMANDS ARE FOUND: lib/shell_state.walk, the same execution-order
# walker as publish-gate and backlog-priority-guard (`cd X && tests/run`,
# newlines, `bash -c '…'` and `$(…)` included; cd/pushd/popd tracked). A
# `$(…)`/backtick span the walker could not place at a command is judged
# against every state the text passes through, as in backlog-priority-guard.
# A relative or unresolvable payload cwd allows everything, and a `cd` whose
# target the walker cannot resolve leaves the command running at the payload
# cwd — judged there, which may block an adopted-repo command whose cd went
# elsewhere; fail-open beats fail-closed on uncertainty. Quoted prose is
# skipped when shell_quotes.prose_skip_safe holds, decided once per command;
# ACCEPTED OVER-BLOCK, as in backlog-priority-guard: a single-quoted span
# that holds a shell word elsewhere in the command (a commit subject like
# `git commit -m 'bash: run tests/run first'` next to any shell word) is
# still judged and can block; the usual heredoc commit and PR-body shapes
# pass.
#
# FAIL-OPEN (exit 0): no jq/python3, unparsable JSON or empty command, lib
# import failure, any python exception, a relative or missing cwd. The
# command reaches python on fd 3, never through the environment (Linux caps
# one env string at 128 KiB).
#
# ACCEPTED GAPS (not fixed here):
#   - suite runners the runner list does not name: add them to
#     SYG_LOCAL_SUITE_RUNNERS;
#   - names fed to the runner on stdin (`… | xargs tests/run`) are judged as
#     a full run: the stdin words are not lexed;
#   - `cd tests && ./run` (a runner the list does not name under another
#     path) and a glob-only selection that still runs everything
#     (`tests/run '*'`) read as a named canary / subset;
#   - job-runner-shaped wrappers other than the wrapper list's names, wrapper
#     scripts and child processes running the suite out of sight of the
#     command text, suite invocations inside `script -c` / `flock -c` /
#     `systemd-run` / `tmux new -d` / `ssh` / `printf … | bash` (the
#     delegation skill's wrapper caveat applies);
#   - a directory change carried by a prefix the runner unwrapper does not
#     map (`env -C` and `sudo -D` are mapped; `distrobox-enter` and a
#     wrapper script's own cd are not): the runner then resolves against
#     the session cwd;
#   - inside a job-runner payload string: a `cd` (the payload's adoption is
#     judged at the wrapper's cwd, not at a cd inside the string), an
#     operator glued into a word whose left side ends on an operator
#     character (`tests/run&&echo` as one word), chained chdir prefixes
#     keeping only the last one, and a `~` chdir value joining literally;
#   - the CLI's MCP/browser surfaces.
#
# Fixture check: run hooks/local-suite-guard.probe.sh after ANY edit.

set -uo pipefail
command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

INPUT=$(cat)
CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null) || CMD=""
[ -n "$CMD" ] || exit 0

# Bypass: a cloud outage, or a deliberate local full run. The bare name
# counts — even as NAME=0 or inside another value, a plain substring match
# by intent — so a job runner can carry it with --env.
case "$CMD" in *SYG_ALLOW_LOCAL_FULL_SUITE*) exit 0 ;; esac
# Cloud sessions are exempt: the ruling bans LOCAL suite loading, and the
# cloud VM's own suite launch (which loads this plugin like any session)
# must not block itself. CLAUDE_CODE_REMOTE=true is Claude Code's
# cloud-session environment variable (set in Claude Code cloud/remote
# sessions); the plugin loads in repos with no cloud setup of their own, so
# the signal is read from the environment, never from a repo file.
[ "${CLAUDE_CODE_REMOTE:-}" = true ] && exit 0
# Config-time backup mode: `local` allows immediately (zero forks); `cloud`
# enforces cloud-first without consulting SYG_LOCAL_SUITE_MODE_CMD; `auto` or
# unset/empty delegates to SYG_LOCAL_SUITE_MODE_CMD only if a command would
# otherwise block. Unrecognized values fail closed to `cloud` with a note.
_mode=${SYG_LOCAL_SUITE_MODE:-}
_mode_note=""
_mode_consult_cmd=0
case "$_mode" in
  local) exit 0 ;;
  cloud) ;;
  "" | auto) _mode_consult_cmd=1 ;;
  *)
    _mode_disp=${_mode:0:40}
    _mode_disp=${_mode_disp//[[:cntrl:]]/}
    _mode_note="Note: SYG_LOCAL_SUITE_MODE '${_mode_disp}' is unrecognized (expected cloud, local, or auto); enforcing cloud mode."
    ;;
esac
# Cheap prefilter: nothing to judge without a runner mention. The runners
# SYG_LOCAL_SUITE_RUNNERS names join the default token, so the shortcut
# survives the knob; a command mentioning none of them exits 0 before python.
hit=
# Knob entries are matched literally: no pathname expansion against the cwd.
set -f
for t in tests/run $(printf %s "${SYG_LOCAL_SUITE_RUNNERS:-}" | tr ',:' '  '); do
  case "$CMD" in *"$t"*) hit=1; break ;; esac
done
set +f
[ -n "$hit" ] || exit 0

CWD=$(jq -r '.cwd // empty' <<<"$INPUT" 2>/dev/null) || CWD=""
[ -n "$CWD" ] || CWD=$PWD

HOOK_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib"
# Python prints one line per violation; an empty body (or any python failure)
# allows.
RESULT=$(CWD="$CWD" HOOK_LIB="$HOOK_LIB" python3 -I "${SYG_PY_CACHE_ARG:--B}" - 3<<<"$CMD" <<'PYEOF' 2>/dev/null
import os
import posixpath
import re
import sys

# An import failure exits non-zero, which the caller treats as allow (fail-open).
sys.path.insert(0, os.environ["HOOK_LIB"])
from shell_quotes import prose_skip_safe, strip_redirections, unwrap_runners
from shell_state import State, apply_dir_builtin, walk

cmd = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
payload_cwd = os.environ.get("CWD") or os.getcwd()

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


def full_run(words):
    """(is_full, detail) for the words after the runner: a subset selection,
    a no-op flag, or probe names make it not-full; words running out with
    none of those is the full suite."""
    i = 0
    while i < len(words):
        w = words[i]
        if w in NOOPS:
            return False, ""
        if w.startswith("-") and w != "-":
            base, eq, val = w.partition("=")
            if base in SELECTORS:
                # A --shard value naming one shard of one is the full suite:
                # keep judging (a later probe name still makes it a canary).
                if base == "--shard":
                    v = val if eq else (words[i + 1] if i + 1 < len(words) else "")
                    if not shard_full(v):
                        return False, ""
                    if not eq:
                        i += 1  # consume the value word
                else:
                    return False, ""
            elif base in VALUE_FLAGS and not eq:
                i += 1  # consume the value word
            i += 1
            continue
        if _ASSIGN.match(w):
            i += 1
            continue
        return False, w[:40]  # a probe name: the local canary
    return True, ""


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
        for j, w in enumerate(pargv):
            if runner_word(w):
                root = runner_root(w, pcwd)
                if root is None or not adopted(root):
                    return
                is_full, _detail = full_run(pargv[j + 1:])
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
                        is_full, _detail = full_run(a2[j + 1:])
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

    # A file-form shell prefix: `bash -eu tests/run` runs the runner file;
    # option words are skipped, `-o`/`--rcfile` consume a value, `--` ends
    # them, and the loop stops at `-c`: `bash -c '…'` strings are the
    # walker's child shells (its walk judges them there), not this branch.
    if name in SHELLS:
        i = 1
        while i < len(a) and a[i].startswith("-") and a[i] not in ("--", "-c"):
            i += 2 if a[i] in ("-o", "--rcfile", "--init-file") else 1
        if i < len(a) and a[i] == "--":
            i += 1
        if i < len(a) and runner_word(a[i]):
            a = a[i:]

    if not runner_word(a[0]):
        return
    if not adopted(runner_root(a[0], cwd)):
        return
    is_full, _detail = full_run(a[1:])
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


ctx = Context()
# Decided once on the whole command; nested and leftover walks inherit it.
prose_gate = prose_skip_safe(cmd)
walk(cmd, 0, State(payload_cwd, payload_cwd=payload_cwd), ctx, run_command,
     skip_single_quoted_spans=prose_gate)

# A substitution span the walk couldn't place at a command is judged against
# EVERY state the text passed through; block if any resolves.
ctx.leftover_mode = True
states = sorted(ctx.visited)
done = set()
while ctx.leftovers:
    span, depth = ctx.leftovers.pop(0)
    if (span, depth) in done:
        continue
    done.add((span, depth))
    for cwd, env in states:
        walk(span, depth, State(cwd, dict(env), payload_cwd), ctx, run_command,
             skip_single_quoted_spans=prose_gate)

if not ctx.lines:
    sys.exit(0)

for line in ctx.lines:
    print(f"  - {line}")
PYEOF
) || exit 0

[ -n "$RESULT" ] || exit 0

_syg_lsm_trim() {
  local LC_ALL=C s=$1
  s=${s#"${s%%[![:space:]]*}"}
  s=${s%"${s##*[![:space:]]}"}
  _mode_trim=$s
}

# Dynamic backup-mode probe: invoked ONLY after a blocking full-suite match in
# an adopted repo, when SYG_LOCAL_SUITE_MODE is auto/unset/empty and
# SYG_LOCAL_SUITE_MODE_CMD is non-empty.
if [ "$_mode_consult_cmd" = 1 ] && [ -n "${SYG_LOCAL_SUITE_MODE_CMD:-}" ]; then
  _mode_to=5
  _mode_raw_to=${SYG_LOCAL_SUITE_MODE_CMD_TIMEOUT:-}
  if [[ $_mode_raw_to =~ ^[0123456789]{1,8}$ ]]; then
    _mode_to_n=$((10#$_mode_raw_to))
    if [ "$_mode_to_n" -ge 1 ] && [ "$_mode_to_n" -le 600 ]; then
      _mode_to=$_mode_to_n
    fi
  fi
  _mode_used_to=0
  if command -v timeout >/dev/null 2>&1; then
    _mode_used_to=1
    _mode_out=$(
      cd -- "$CWD" >/dev/null 2>&1 || true
      timeout -k 1 "$_mode_to" bash -c "$SYG_LOCAL_SUITE_MODE_CMD" _ "$CWD" </dev/null 2>/dev/null
    )
    _mode_rc=$?
  else
    _mode_out=$(
      cd -- "$CWD" >/dev/null 2>&1 || true
      bash -c "$SYG_LOCAL_SUITE_MODE_CMD" _ "$CWD" </dev/null 2>/dev/null
    )
    _mode_rc=$?
  fi
  if [ "$_mode_rc" -eq 0 ]; then
    _syg_lsm_trim "$_mode_out"
    case "$_mode_trim" in
      local) exit 0 ;;
      cloud) ;;
      *)
        _mode_note="Note: SYG_LOCAL_SUITE_MODE_CMD returned an unrecognized mode (expected 'local' or 'cloud'); enforcing cloud mode."
        ;;
    esac
  elif [ "$_mode_used_to" = 1 ] && { [ "$_mode_rc" -eq 124 ] || [ "$_mode_rc" -eq 137 ]; }; then
    _mode_note="Note: SYG_LOCAL_SUITE_MODE_CMD timed out after ${_mode_to}s; enforcing cloud mode."
  else
    _mode_note="Note: SYG_LOCAL_SUITE_MODE_CMD failed (exit ${_mode_rc}); enforcing cloud mode."
  fi
fi

cat >&2 <<EOF
LOCAL SUITE GUARD — full suite on the local machine
$RESULT
This repo adopted cloud-first tests (.claude/cloud/suite.md): the full suite runs on the repo's cloud runner, not here.
  run the suite through this repo's cloud entry point (see .claude/cloud/suite.md)
  a green run there becomes the push-gate stamp
Single probes stay local: run the probe file directly, e.g. bash tests/<name>.probe.sh.
--shard is a suite slice, not a canary: --shard 1/1 (one shard of one) runs the whole suite.
When cloud runs are unavailable, switch to backup local mode in seyag config
(SYG_LOCAL_SUITE_MODE=local or SYG_LOCAL_SUITE_MODE_CMD), or for one command
prefix it with SYG_ALLOW_LOCAL_FULL_SUITE=1 (behind a job runner, pass the bare
name through, e.g. its --env flag: RUNNER run j --env SYG_ALLOW_LOCAL_FULL_SUITE -- …).
EOF
[ -n "$_mode_note" ] && printf '%s\n' "$_mode_note" >&2
exit 2
