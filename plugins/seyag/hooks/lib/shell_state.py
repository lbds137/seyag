"""The shell-state machine the guards walk a command line with.

publish-gate.sh, upstream-submission-guard.sh and lib/outbound.py (for
session-url-gate.sh and private-term-guard.sh) judge commands by the directory
and variables they run under, which earlier commands in the same text can
change (cd/pushd/popd, export, VAR=val). This module walks the text in
execution order across a list of possible states ("worlds", capped at
MAX_WORLDS = 64; past it, the first MAX_WORLDS - 1 and the last are kept),
branching at conditional and uncertain directory moves, background lists,
pipelines and compound commands, iterating literal for-lists one world per
item, and tracks the directory (with OLDPWD, the
pushd stack and unknown moves), shell variables for expansion (`expand_vars`),
and exported values; each caller passes its own `run_command(argv, state, ctx)`.
Known gap: variable assignments and directory moves inside `eval` (walked on a
state copy) and `source`/`.` scripts are not tracked in the outer state, so the
walk voids every tracked name once an `eval`, a `source`/`.` or a same-text
function call finishes rather than trust a stale value — the
upstream-submission-guard's target resolution depends on this. Pinned
directly by tests/shell-state.probe.sh and end-to-end by the guards' probes.
"""

import os
import posixpath
import re
import shlex
import subprocess

import git_unanswered

# The underscored names are the splitter's own pieces behind simple_commands
# (see pipelines_of): used so wrapper and substitution commands can be placed
# in execution order, which simple_commands' appended output loses.
from shell_quotes import (
    MAX_WRAPPER_DEPTH,
    _Op,
    _PIPE_OPS,
    _pipelines,
    _reads_script_from_stdin,
    _tokens,
    heredoc_body_spans,
    single_quoted_regions,
    strip_heredoc_bodies,
    strip_redirections,
    substitution_span_offsets,
    unwrap_runners,
    wrapped_command_strings,
)
from prose_skip import executed_spans, names_shell

GLOB_CHARS = set("*?[")
MAX_WORLDS = 64

# Exported variables that decide a gh command's target, tracked through the
# command text (export / declare -x / typeset -x set, unset / export -n clear)
# and read from a gh command's own prefix.
TRACKED_ENV = ("GH_REPO", "GIT_DIR", "GIT_WORK_TREE")
CD_OPTION_RE = re.compile(r"^-[LPe@]+$")
VAR_REF_RE = re.compile(r"\$(?:([A-Za-z_][A-Za-z0-9_]*)|\{([A-Za-z_][A-Za-z0-9_]*)\})")
_ASSIGN_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)(\+?)=(.*)$", re.S)
_IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
_BUILTIN_RUNNERS = {"builtin", "command"}
_PWD_CD = ("$(pwd)", "`pwd`")
_TOPLEVEL_CD = (
    "$(git rev-parse --show-toplevel)",
    "`git rev-parse --show-toplevel`",
    '"$(git rev-parse --show-toplevel)"',
    '"`git rev-parse --show-toplevel`"',
)
_PWD_PREFIXES = ("$(pwd)/", "`pwd`/")
# Names bash rewrites itself on every command or match. A tracked value or an
# environment entry of the same name is not what bash expands, so they stay
# unresolved.
_BASH_SET_NAMES = frozenset({
    "_", "BASH_REMATCH", "BASH_COMMAND", "BASH_ARGV", "BASH_ARGV0",
    "BASH_SOURCE", "FUNCNAME", "DIRSTACK",
})


_TOPLEVELS = {}  # per process: up to MAX_WORLDS worlds may ask for the same cwd


def _git_toplevel(cwd):
    if cwd not in _TOPLEVELS:
        _TOPLEVELS[cwd] = _read_toplevel(cwd)
    return _TOPLEVELS[cwd]


def _read_toplevel(cwd):
    if not cwd or not posixpath.isdir(cwd):
        return None
    argv = ["git", "-C", cwd, "rev-parse", "--show-toplevel"]
    if git_unanswered.tripped():  # an earlier call did not answer: skip this one (already recorded)
        return None
    if git_unanswered.spent():  # no time left in the hook's budget: record, do not run
        git_unanswered.note(argv)
        return None
    try:
        res = subprocess.run(
            argv,
            capture_output=True,
            timeout=git_unanswered.timeout(5),
        )
    except (OSError, ValueError, subprocess.SubprocessError):
        git_unanswered.note(argv)
        return None
    if res.returncode < 0:  # killed by a signal: git did not answer
        git_unanswered.note(argv)
        return None
    if res.returncode != 0:
        return None
    top = res.stdout.decode("utf-8", "replace").rstrip("\r\n")
    return top if top.startswith("/") else None


def unresolvable_cd_target(word):
    # `~`-words other than `~` and `~/…` are judged in chdir, which has the
    # state the decision needs.
    return "$" in word or "`" in word or any(c in GLOB_CHARS for c in word)


def unresolvable_for_item(word):
    # For-list items take the stricter test: brace expansion (`{a,b}`) and
    # tilde expansion (`~/…`) make a "literal" item more than the word the
    # tokenizer saw, and the walk cannot see past them.
    return (
        "$" in word
        or "`" in word
        or any(c in GLOB_CHARS for c in word)
        or "{" in word
        or word.startswith("~")
    )


def expand_vars(word, state, use_env=True):
    """Replace `$NAME` and `${NAME}` in `word` from `state` (`PWD`, `OLDPWD`,
    `state.vars`, else `os.environ`; with `use_env=False` the environment is
    not consulted — the upstream-submission-guard's expansion runs that way,
    since a hook-environment value can never verify a target). A name with no
    value, a `vars` entry of None, or any other `$` form leaves `$` in the word
    so it stays unresolvable. A name in `_BASH_SET_NAMES` always stays
    unresolved, even when `state.vars` or the environment holds a value for
    it."""
    if word is None or "$" not in word:
        return word

    def _sub(m):
        name = m.group(1) or m.group(2)
        if name == "PWD":
            val = state.cwd
        elif name == "OLDPWD":
            val = state.oldpwd
        elif name in _BASH_SET_NAMES:
            val = None
        elif name in state.vars:
            val = state.vars[name]
        elif use_env:
            val = os.environ.get(name)
        else:
            val = None
        return val if val else m.group(0)

    return VAR_REF_RE.sub(_sub, word)


def expand_home(word):
    home = os.environ.get("HOME", "")
    if word == "~":
        return home
    if word.startswith("~/"):
        return home + word[1:]
    return word


def resolve_cd(base_cwd, word):
    word = expand_home(word)
    if word.startswith("/"):
        return posixpath.normpath(word)
    return posixpath.normpath(posixpath.join(base_cwd, word))


class State:
    """What the shell carries from one command to the next: the directory
    (with OLDPWD, the pushd stack, `unknown` when an unresolvable cd target
    reset to `payload_cwd`, and per-command `uncertain`), tracked shell
    variables `vars`, and the exported TRACKED_ENV values. `payload_cwd` is
    where the text starts, the directory an unknown move resets to."""

    def __init__(self, cwd, env=None, payload_cwd=None):
        self.cwd = cwd
        self.oldpwd = None
        self.stack = []
        self.env = dict(env or {})
        self.payload_cwd = payload_cwd
        self.vars = {}
        self.unknown = False
        self.uncertain = False

    def copy(self):
        s = State(self.cwd, self.env, self.payload_cwd)
        s.oldpwd = self.oldpwd
        s.stack = list(self.stack)
        s.vars = dict(self.vars)
        s.unknown = self.unknown
        s.uncertain = self.uncertain
        return s

    def snapshot(self):
        return (self.cwd, tuple(sorted(self.env.items())))

    def _key(self):
        return (
            self.cwd,
            self.oldpwd,
            tuple(self.stack),
            tuple(sorted(self.env.items())),
            tuple(sorted(self.vars.items())),
            self.unknown,
        )


def chdir(state, word):
    """Expand `$NAME`/`${NAME}` via `expand_vars` and move to `word`
    (`$(pwd)`/`` `pwd` `` stays at `state.cwd` and `$(pwd)/…`/`` `pwd`/… ``
    joins against it; `$(git rev-parse --show-toplevel)` and its backtick/
    unquoted spellings resolve via `git -C <state.cwd> rev-parse
    --show-toplevel` when `state.cwd` exists); None or an unresolvable word
    resets to `payload_cwd` (an unresolvable word also sets
    `state.unknown = True`, cleared by a later literal absolute or `~`
    target). Sets `state.uncertain = True` when the target is None,
    unresolvable, or not an existing directory. Returns True when the move
    happened (resolved or reset), False for a known failure that leaves the
    state as it is."""
    if word is not None:
        word = expand_vars(word, state)
    if word in _PWD_CD:
        state.oldpwd = state.cwd
        return True
    if word in _TOPLEVEL_CD:
        top = _git_toplevel(state.cwd)
        if top is not None:
            word = top
    pwd_prefix = False
    for prefix in _PWD_PREFIXES:
        if word is not None and word.startswith(prefix):
            word = posixpath.join(state.cwd, word[len(prefix):])
            pwd_prefix = True
            break
    if word is not None and word.startswith("~") and word != "~" \
            and not word.startswith("~/"):
        # bash always expands `~+` to PWD and `~-` to OLDPWD; with no OLDPWD
        # `~-` stays literal and cd fails, changing nothing: a known failure,
        # so the state stays as it is and False tells the caller.
        if word == "~+":
            state.oldpwd = state.cwd
            if state.unknown or not posixpath.isdir(state.cwd):
                state.uncertain = True
            return True
        if word == "~-":
            if state.oldpwd is None:
                return False
            chdir(state, state.oldpwd)
            return True
        # `~user`/`~N`: when bash can't expand the word it stays literal and
        # cd enters a literal directory of that name in the cwd (a crafted
        # `~other` repo), so one that exists is followed. Without one, bash
        # went to a home (`~user`) or a dirstack entry (`~N`) the hook can't
        # know, or failed and stayed: reset. Accepted edge: a user that exists
        # AND a literal directory of the same name; bash goes home, the model
        # follows the literal one.
        if not posixpath.isdir(posixpath.join(state.cwd, word)):
            word = None
    before = state.cwd
    if word is None or unresolvable_cd_target(word):
        if word is not None:
            state.unknown = True
        state.cwd = state.payload_cwd
        state.uncertain = True
    else:
        if not pwd_prefix and (word.startswith("/") or word == "~" or word.startswith("~/")):
            state.unknown = False
        state.cwd = resolve_cd(state.cwd, word)
        if not posixpath.isdir(state.cwd):
            state.uncertain = True
    state.oldpwd = before
    return True


def do_cd(state, args):
    while args and args[0].startswith("-") and args[0] != "-":
        if args[0] == "--":
            args = args[1:]
            break
        if not CD_OPTION_RE.match(args[0]):
            return  # an invalid option: bash errors out, the directory stays
        args = args[1:]
    if len(args) > 1 and args[0].startswith("`") and "`" in args[-1]:
        args = [" ".join(args)]
    elif args == ["git", "rev-parse", "--show-toplevel"]:
        args = ["`git rev-parse --show-toplevel`"]
    if len(args) > 1:
        return  # too many arguments: bash errors out, the directory stays
    if not args:
        home = os.environ.get("HOME")  # bare cd: $HOME
        if home:
            chdir(state, home)
        # else: no HOME, bash's cd fails and nothing moves
    elif args[0] == "-":
        chdir(state, state.oldpwd)  # cd -: OLDPWD (unknown at start → reset)
    else:
        chdir(state, args[0])


def do_pushd(state, args):
    if args[:1] == ["--"]:
        args = args[1:]
    before = state.cwd
    if not args:
        # Swap with the top of the stack; a stack this text didn't build is
        # unknown, so an empty one resets.
        if not state.stack:
            chdir(state, None)
            return
        chdir(state, state.stack.pop(0))
        state.stack.insert(0, before)
        return
    if len(args) > 1 or (args[0].startswith(("-", "+")) and args[0] != "-"):
        chdir(state, None)  # -n, +N/-N rotations: not modelled, reset
        return
    if chdir(state, state.oldpwd if args[0] == "-" else args[0]):
        state.stack.insert(0, before)  # a failed pushd pushes nothing


def do_popd(state, args):
    if args[:1] == ["--"]:
        args = args[1:]
    if args or not state.stack:
        chdir(state, None)  # options, or a stack this text didn't build: reset
        return
    chdir(state, state.stack.pop(0))


def apply_dir_builtin(argv, state):
    """Apply a `cd`, `pushd` or `popd` in `argv` to `state`, where `argv` is a
    command as the walker hands it over (runner words such as `builtin` and
    `command` may lead it, and redirections are ignored). True when it was one
    of the three; any other command leaves `state` alone and gives False."""
    unwrapped, info = unwrap_runners(argv)
    if not unwrapped or not (set(info["runners"]) <= _BUILTIN_RUNNERS):
        return False
    name = unwrapped[0]
    args = strip_redirections(unwrapped[1:])
    if name == "cd":
        do_cd(state, args)
    elif name == "pushd":
        do_pushd(state, args)
    elif name == "popd":
        do_popd(state, args)
    else:
        return False
    return True


def effective_state(state, info):
    """Apply a runner chdir (`env -C`, `sudo -D`) to a copy of `state`."""
    if not info.get("chdir"):
        return state
    copy = state.copy()
    if info.get("chdir_dir") is None:
        copy.unknown = True
    else:
        chdir(copy, info["chdir_dir"])
    return copy


def _tokens_of(text):
    body_free = strip_heredoc_bodies(text)
    tokens = _tokens(body_free)
    pipelines = _pipelines(tokens)
    if body_free != text and any(
        _reads_script_from_stdin(c) for p in pipelines for c in p
    ):
        tokens = _tokens(text)
        return tokens, _pipelines(tokens), text
    return tokens, pipelines, body_free


def pipelines_of(text):
    """The top-level pipelines of `text`, exactly as `simple_commands` splits
    them (heredoc bodies dropped unless a shell reads its script from stdin),
    WITHOUT its trailing wrapper expansion — the walk below places each
    wrapper's commands right after the pipeline that runs them.
    Also returns the text the walk scans for substitutions: the same
    body-free text, since a heredoc body is data (the lib's convention);
    `walk` adds the `$( )` spans an unquoted-delimiter body runs
    (`heredoc_body_spans`)."""
    _, pipelines, scan_text = _tokens_of(text)
    return pipelines, scan_text


def _dedup(worlds):
    out = []
    seen = set()
    for w in worlds:
        k = w._key()
        if k not in seen:
            seen.add(k)
            out.append(w)
    if len(out) > MAX_WORLDS:
        return out[: MAX_WORLDS - 1] + [out[-1]]
    return out


def _assign_word(m, state):
    name, plus, val = m.group(1), m.group(2), m.group(3)
    if plus:
        state.vars[name] = None
        return
    val = expand_vars(val, state)
    if not val or unresolvable_cd_target(val):
        state.vars[name] = None
    else:
        state.vars[name] = val


def _track_vars(argv, state):
    words = strip_redirections(argv)
    if not words:
        return
    matches = [_ASSIGN_RE.match(w) for w in words]
    if all(matches):
        for m in matches:
            _assign_word(m, state)
        return
    unwrapped, info = unwrap_runners(argv)
    if not unwrapped or not (set(info["runners"]) <= _BUILTIN_RUNNERS):
        return
    name = unwrapped[0]
    args = strip_redirections(unwrapped[1:])
    # Integer-only writers (let, (( )), wait -p, coproc, checkwinsize's
    # COLUMNS/LINES) are deliberately not modelled: they only write integers,
    # and a numeric directory name is too contrived to model.
    if name == "unset":
        i = 0
        while i < len(args) and args[i].startswith("-"):
            opt = args[i]
            i += 1
            if opt == "--":
                break
            if "f" in opt[1:]:
                return
        for w in args[i:]:
            state.vars.pop(w, None)
            state.vars[w] = None
    elif name in ("export", "declare", "typeset", "local", "readonly"):
        i = 0
        while i < len(args) and args[i][:1] in ("-", "+") and len(args[i]) > 1:
            opt = args[i]
            i += 1
            if opt == "--":
                break
            if "f" in opt[1:]:
                return
        for w in args[i:]:
            m = _ASSIGN_RE.match(w)
            if m:
                _assign_word(m, state)
    elif name == "read":
        i = 0
        while i < len(args) and args[i].startswith("-") and len(args[i]) > 1:
            opt = args[i]
            i += 1
            if opt == "--":
                break
            for j, ch in enumerate(opt[1:], 1):
                if ch in "dinNptu":
                    if j == len(opt) - 1:
                        i += 1
                    break
        for w in args[i:] or ["REPLY"]:
            v = w.split("[", 1)[0]
            if _IDENT_RE.match(v):
                state.vars[v] = None
    elif name in ("mapfile", "readarray"):
        i = 0
        while i < len(args) and args[i].startswith("-") and len(args[i]) > 1:
            opt = args[i]
            i += 1
            if opt == "--":
                break
            for j, ch in enumerate(opt[1:], 1):
                if ch in "dnOsuCc":
                    if j == len(opt) - 1:
                        i += 1
                    break
        v = (args[i] if i < len(args) else "MAPFILE").split("[", 1)[0]
        if _IDENT_RE.match(v):
            state.vars[v] = None
    elif name == "printf":
        i = 0
        while i < len(args) and args[i].startswith("-") and len(args[i]) > 1:
            opt = args[i]
            i += 1
            if opt == "--":
                break
            if opt == "-v":
                if i < len(args):
                    v = args[i].split("[", 1)[0]
                    if _IDENT_RE.match(v):
                        state.vars[v] = None
                    i += 1
            elif opt.startswith("-v"):
                v = opt[2:].split("[", 1)[0]
                if _IDENT_RE.match(v):
                    state.vars[v] = None
    elif name == "getopts":
        if args[:1] == ["--"]:
            args = args[1:]
        if len(args) >= 2:
            v = args[1].split("[", 1)[0]
            if _IDENT_RE.match(v):
                state.vars[v] = None
            # getopts also rewrites OPTARG and OPTIND without naming them.
            state.vars["OPTARG"] = None
            state.vars["OPTIND"] = None
    elif name in ("alias", "unalias"):
        if name == "unalias" or any("=" in a for a in args):
            state.vars["BASH_ALIASES"] = None
    elif name == "hash":
        if any(a.startswith("-") and set(a[1:]) & set("prd") for a in args):
            state.vars["BASH_CMDS"] = None


# A simple command of one of these names (argv[0] basename) writes tracked
# names the walk never sees into the shell's state: `eval` walks a COPY, and
# `source`/`.` scripts are never read. The walk voids every tracked name when
# one finishes rather than trust a stale value; a same-text function call joins
# them via the collected function names.
_VOIDING_NAMES = frozenset(("eval", "source", "."))
_LOOP_OPENER_WORDS = ("for", "select", "while", "until")


def _assigned_names(argvs):
    """The names `_track_vars` would write, for `argvs` (one argv per simple
    command): tracked on a scratch state so the recognizer is not duplicated.
    Inherits `_track_vars`' deliberate skips (the integer-only writers `let`
    and `(( ))` are not modelled)."""
    scratch = State(None)
    for argv in argvs:
        _track_vars(argv, scratch)
    return set(scratch.vars)


def _loop_body_words(pieces, p_idx, start):
    """The token stream of the loop body opening at `pieces[p_idx][0][start]`:
    the words and ops from its `do` through the matching `done`, where only a
    piece-head `done` closes (a nested loop's does not end the scan) — the
    same leading-run discipline the walker's own keyword handlers use. None
    when no matching `done` follows within `pieces`."""
    depth = 1
    seen_do = False
    body = []
    for i in range(p_idx, len(pieces)):
        piece, op = pieces[i]
        toks = piece[start + 1 :] if i == p_idx else piece
        head = True
        ended = False
        for tok in toks:
            if isinstance(tok, _Op):
                head = False
                body.append(tok)
                continue
            if head:
                if tok == "do":
                    seen_do = True
                    continue
                if tok == "done":
                    if not seen_do:
                        head = False
                    elif depth == 1:
                        ended = True
                        break
                    else:
                        depth -= 1
                    continue
                if tok in _LOOP_OPENER_WORDS:
                    depth += 1
                    continue
                if tok in ("!", "then", "time"):
                    continue
                head = False
            body.append(tok)
        if ended:
            return body
        body.append(op)
    return None


def _loop_rebinds(pieces, p_idx, start, pending=(), heredoc_spans=()):
    """The names the body of the loop opening at `pieces[p_idx][0][start]`
    reassigns, per `_track_vars`' recognizer — the body words up to the
    matching `done` (nesting-aware) plus the inner text of each substitution
    span inside the body. bash reruns the body per iteration but the walk
    runs it once, so callers mark every name here None at the body's entry
    (the loop variables excluded: bash resets those per item) and a later
    iteration's command never judges against an earlier one's reassignment."""
    body = _loop_body_words(pieces, p_idx, start)
    if body is None:
        return set()
    names = _assigned_names(
        [argv for pipeline in _pipelines(body) for argv in pipeline]
    )
    if pending:
        words = " ".join(t for t in body if not isinstance(t, _Op))
        for span in pending:
            if span in heredoc_spans:
                continue
            if f"$({span})" in words or f"`{span}`" in words:
                names |= _assigned_names(
                    [argv for pipeline in _pipelines(_tokens(span)) for argv in pipeline]
                )
    return names


def _anchor_snapshot(st):
    """`(cwd, sorted env items, unknown)` for recording/replaying deferral anchors."""
    return (st.cwd, tuple(sorted(st.env.items())), st.unknown)


def _subseq_indices(seq, sub):
    """Start indices where `sub` appears as a contiguous slice of `seq`,
    distinguishing `_Op` control operators from plain string tokens."""
    n = len(sub)
    if not n or n > len(seq):
        return []
    return [
        i
        for i in range(len(seq) - n + 1)
        if all(type(a) is type(b) and a == b for a, b in zip(seq[i : i + n], sub))
    ]


def _unplaced_anchor(span, piece_records, entry_snapshots):
    """Anchor snapshots for a deferred span whose text did not survive into a
    command's words (e.g. `PR=$(gh ...)` exploded by `_tokens`). Checks single-
    piece token containment, multi-piece token-stream containment, then joined
    word containment (backticks / inner quotes); falls back to the union of
    every walked piece world in this call plus `entry_snapshots`."""
    span_tokens = _tokens(span)
    if span_tokens:
        anchors = set()
        for piece, _op, p_worlds in piece_records:
            if p_worlds and _subseq_indices(piece, span_tokens):
                anchors.update(p_worlds)
        if anchors:
            return anchors
        flat_tokens = []
        flat_worlds = []
        for piece, op, p_worlds in piece_records:
            for tok in piece:
                flat_tokens.append(tok)
                flat_worlds.append(p_worlds)
            flat_tokens.append(op)
            flat_worlds.append(p_worlds)
        for idx in _subseq_indices(flat_tokens, span_tokens):
            if flat_worlds[idx]:
                anchors.update(flat_worlds[idx])
        if anchors:
            return anchors
        span_words = " ".join(t for t in span_tokens if not isinstance(t, _Op))
        if span_words:
            for piece, _op, p_worlds in piece_records:
                if p_worlds and span_words in " ".join(
                    t for t in piece if not isinstance(t, _Op)
                ):
                    anchors.update(p_worlds)
            if anchors:
                return anchors
    out = set(entry_snapshots)
    for _piece, _op, p_worlds in piece_records:
        out.update(p_worlds)
    return out


def walk(text, depth, state, ctx, run_command, *, skip_single_quoted_spans=False):
    """Walk `text`'s commands in EXECUTION order across possible states
    ("worlds", capped at MAX_WORLDS), updating `state` to the final S-path
    world. A command substitution runs just before the command whose word
    holds it; a wrapper's string (`bash -c`, `eval`, …) runs as the pipeline
    does. Both run in a child shell, so each walks a COPY of the world. At
    MAX_WRAPPER_DEPTH a substitution is not walked inline but left over, so
    the caller's replay still judges it.

    Outputs on `ctx`: `ctx.visited` (all visited `State.snapshot()` values),
    `ctx.leftovers` (`(span, depth + 1)` tuples for deferred spans), and
    `ctx.deferral_states` (lazily created on `ctx` if absent, mapping each
    `(span, depth + 1)` in `ctx.leftovers` to the set of
    `(cwd, sorted-env, unknown)` anchor snapshots at deferral time).

    With `skip_single_quoted_spans=True` (the caller decides the gate on the
    top-level text, e.g. via `prose_skip_safe`, and `walk` threads the boolean
    unchanged to every recursive walk), a `$(…)` or backtick span whose opener
    sits strictly inside a `single_quoted_regions(scan_text)` region is dropped
    from `pending` as inert prose; otherwise `pending` comes from
    `executed_spans(scan_text, ctx.shell_fed)`. `ctx.shell_fed` is decided
    once per depth-0 walk by `names_shell` on the outermost text: when a shell
    word appears there, single quotes hide nothing at any depth, and the span
    fed to it is walked. A replay of `ctx.leftovers` keeps that verdict.
    Defaults to `False` so other callers keep the fail-closed extract-everything fallback."""
    tokens, _, scan_text = _tokens_of(text)
    if depth == 0 or not hasattr(ctx, "shell_fed"):
        ctx.shell_fed = names_shell(text)
    if not hasattr(ctx, "deferral_states"):
        ctx.deferral_states = {}
    # Function definitions in this text: `name(){ …` or `function name`, at
    # command position. A call to one writes tracked names the walk does not
    # see, so it joins eval/source/. in the voiding set below.
    functions = set()
    for f_i, f_tok in enumerate(tokens):
        if isinstance(f_tok, _Op) or not _IDENT_RE.match(f_tok):
            continue
        if f_i and not isinstance(tokens[f_i - 1], _Op):
            continue
        if tokens[f_i + 1 : f_i + 3] == [_Op("("), _Op(")")]:
            functions.add(f_tok)
        elif f_tok == "function" and f_i + 1 < len(tokens) \
                and not isinstance(tokens[f_i + 1], _Op) \
                and _IDENT_RE.match(tokens[f_i + 1]):
            functions.add(tokens[f_i + 1])
    void_names = functions | _VOIDING_NAMES
    entry_snapshots = {_anchor_snapshot(state)}
    anchored_word = {}
    piece_records = []
    if skip_single_quoted_spans:
        sq_regions = single_quoted_regions(scan_text)
        pending = []
        for s, e, _ in substitution_span_offsets(scan_text):
            if scan_text[s - 1] == "`":
                opener = s - 1
            elif scan_text[s - 2 : s] == "$(":
                opener = s - 2
            else:
                # An unclassified opener is kept (walked), which fails closed; do not "fix" into a skip.
                opener = -1
            if opener >= 0 and any(o < opener < c - 1 for o, c in sq_regions):
                continue
            pending.append(scan_text[s:e])
    else:
        pending = list(executed_spans(scan_text, ctx.shell_fed))
    heredoc_spans = set()
    if scan_text != text:
        # `pending` order is the replay order (push-tree's record follows it),
        # so extend with the producer's ordered list; the set is for `in` only.
        hd = heredoc_body_spans(text)
        heredoc_spans = set(hd)
        pending.extend(hd)
    merged = []
    t_idx = 0
    while t_idx < len(tokens):
        tok = tokens[t_idx]
        if (
            tokens[t_idx : t_idx + 6]
            == ["$", _Op("("), "git", "rev-parse", "--show-toplevel", _Op(")")]
        ):
            merged.append("$(git rev-parse --show-toplevel)")
            t_idx += 6
        elif tokens[t_idx : t_idx + 4] == ["$", _Op("("), "pwd", _Op(")")]:
            merged.append("$(pwd)")
            t_idx += 4
        elif (
            tokens[t_idx : t_idx + 3] == ["git", "rev-parse", "--show-toplevel"]
            and "git rev-parse --show-toplevel" in pending
            and merged
            and merged[-1] in ("cd", "pushd", "--")
        ):
            merged.append("`git rev-parse --show-toplevel`")
            t_idx += 3
        elif (
            isinstance(tok, _Op)
            and tok == "&"
            and merged
            and isinstance(merged[-1], _Op)
            and merged[-1] == ";;"
        ):
            merged[-1] = _Op(";;&")
            t_idx += 1
        else:
            merged.append(tok)
            t_idx += 1

    pieces = []
    cur = []
    for tok in merged:
        if isinstance(tok, _Op) and tok not in _PIPE_OPS:
            pieces.append((cur, tok))
            cur = []
        else:
            cur.append(tok)
    if cur:
        pieces.append((cur, _Op(";")))

    worlds = [state.copy()]
    list_entry = [w.copy() for w in worlds]
    S = [w.copy() for w in worlds]
    F = []
    list_op = None
    else_entries = []
    frames = []

    def _pop_frame(kinds):
        for idx in range(len(frames) - 1, -1, -1):
            if frames[idx][0] in kinds:
                return frames.pop(idx)[1]
        return None

    def _top_frame(kinds):
        for idx in range(len(frames) - 1, -1, -1):
            if frames[idx][0] in kinds:
                return frames[idx][1]
        return None

    def _run_one(argv, w, matched_spans):
        for span in matched_spans:
            walk(
                span,
                depth + 1,
                w.copy(),
                ctx,
                run_command,
                skip_single_quoted_spans=skip_single_quoted_spans,
            )
        before = w.copy()
        w.uncertain = False
        ctx.visited.add(w.snapshot())
        _track_vars(argv, w)
        run_command(argv, w, ctx)
        ctx.visited.add(w.snapshot())
        unwrapped, _ = unwrap_runners(argv)
        if unwrapped and unwrapped[0] in ("exit", "return"):
            return [], []
        if unwrapped and unwrapped[0].rsplit("/", 1)[-1] in void_names:
            # eval/source/. and a same-text function call write tracked names
            # the walk does not see (an eval walks a copy; sourced scripts are
            # never read): void every tracked name rather than trust a stale
            # value. Merging the eval'd copy's writes was considered and not
            # taken — the copy's writes are judged where they ran, never
            # merged back into the outer state.
            for k in w.vars:
                w.vars[k] = None
            # The tracked-env surface the consumers read from state.env
            # (TRACKED_ENV: GH_REPO, GIT_DIR, GIT_WORK_TREE) voids the same
            # way, spelled "$" — the unreadable-value marker — rather than
            # None, which would read as unset and let the consumer fall back
            # to the remotes.
            for k in w.env:
                if k in TRACKED_ENV:
                    w.env[k] = "$"
        if w._key() == before._key():
            return [w], [w.copy()]
        if not w.uncertain:
            return [w], []
        return [w], [before]

    def _take_matched(argv, in_worlds):
        """The pending substitution spans this command's words spell (`$(span)`
        or `` `span` ``), removed from `pending` and returned in its order. At
        `MAX_WRAPPER_DEPTH`, spans stay in `pending` for replay and `in_worlds`
        are recorded as their deferral anchor."""
        matched = []
        if pending:
            joined = " ".join(argv)
            for span in list(pending):
                if span in heredoc_spans:
                    # A heredoc body has no legitimate argv spelling; a match here
                    # is the same coincidence the ladder was, so it always defers
                    # to the union replay. (An argv substitution sharing the span's
                    # exact text defers too — fail-closed: it is judged in the
                    # union's worlds instead of inline.)
                    continue
                forms = (f"$({span})", f"`{span}`")
                if any(f in w for f in forms for w in argv + [joined]):
                    if depth < MAX_WRAPPER_DEPTH:
                        pending.remove(span)
                        matched.append(span)
                    elif in_worlds:
                        anchored_word.setdefault(span, set()).update(
                            _anchor_snapshot(w) for w in in_worlds
                        )
        return matched

    def _run_pipeline(stages, in_worlds):
        if len(stages) == 1:
            argv = stages[0]
            matched = _take_matched(argv, in_worlds)
            p_s, p_f = [], []
            for w in in_worlds:
                s1, f1 = _run_one(argv, w.copy(), matched)
                p_s.extend(s1)
                p_f.extend(f1)
            p_s, p_f = _dedup(p_s), _dedup(p_f)
            if depth < MAX_WRAPPER_DEPTH:
                joined = shlex.join(argv)
                wrap_worlds = _dedup(p_f + p_s) or [w.copy() for w in in_worlds]
                for inner in wrapped_command_strings(joined):
                    for w in wrap_worlds:
                        walk(
                            inner,
                            depth + 1,
                            w.copy(),
                            ctx,
                            run_command,
                            skip_single_quoted_spans=skip_single_quoted_spans,
                        )
            return p_s, p_f

        acc = [w.copy() for w in in_worlds]
        for argv in stages:
            matched = _take_matched(argv, acc)
            stage_s, stage_f = [], []
            for w in acc:
                s1, f1 = _run_one(argv, w.copy(), matched)
                stage_s.extend(s1)
                stage_f.extend(f1)
            acc = _dedup(acc + stage_f + stage_s)
        if depth < MAX_WRAPPER_DEPTH:
            joined = " | ".join(shlex.join(a) for a in stages)
            for inner in wrapped_command_strings(joined):
                for w in acc:
                    walk(
                        inner,
                        depth + 1,
                        w.copy(),
                        ctx,
                        run_command,
                        skip_single_quoted_spans=skip_single_quoted_spans,
                    )
        return [w.copy() for w in acc], [w.copy() for w in acc]

    for p_idx, (piece, op) in enumerate(pieces):
        idx = 0
        while idx < len(piece) and not isinstance(piece[idx], _Op):
            w = piece[idx]
            if w in ("!", "then", "do"):
                idx += 1
                continue
            if w == "time":
                idx += 1
                if idx < len(piece) and piece[idx] == "-p":
                    idx += 1
                if idx < len(piece) and piece[idx] == "--":
                    idx += 1
                continue
            if w == "if":
                cur = _dedup(F + S) if list_op else worlds
                frames.append((w, [st.copy() for st in cur]))
                idx += 1
                continue
            if w in ("while", "until"):
                # bash reruns the body per iteration; the walk runs it once,
                # so every name the body reassigns starts the body's entry
                # None (see _loop_rebinds).
                for st in worlds + S + F + list_entry:
                    for n in _loop_rebinds(pieces, p_idx, idx, pending, heredoc_spans):
                        st.vars[n] = None
                cur = _dedup(F + S) if list_op else worlds
                frames.append((w, [st.copy() for st in cur]))
                idx += 1
                continue
            if w == "case":
                cur = _dedup(F + S) if list_op else worlds
                frames.append(("case", [st.copy() for st in cur]))
                break
            if w in ("for", "select"):
                vname = None
                items = None
                if idx + 1 < len(piece) and not isinstance(piece[idx + 1], _Op):
                    vname = piece[idx + 1]
                    if w == "for" and idx + 2 < len(piece) and piece[idx + 2] == "in":
                        cand = piece[idx + 3:]
                        if cand and all(isinstance(t, str) and t
                                        and not unresolvable_for_item(t) for t in cand):
                            items = cand
                    for st in worlds + S + F + list_entry:
                        st.vars[vname] = None
                        if w == "select":  # select also rewrites REPLY
                            st.vars["REPLY"] = None
                cur = _dedup(F + S) if list_op else worlds
                # On a `||` entry the per-item worlds also grow from the left
                # side's success worlds, where bash never enters the loop:
                # over-judging, safe for this guard, named for fail-open
                # consumers.
                frames.append(("for", [st.copy() for st in cur]))
                # bash reruns the body per iteration; the walk runs it once,
                # so every name the body reassigns starts the body's entry
                # None, the loop variable excluded (bash resets it per item).
                rebinds = _loop_rebinds(pieces, p_idx, idx, pending, heredoc_spans)
                rebinds.discard(vname)
                if w == "select":
                    rebinds.discard("REPLY")
                for st in worlds + S + F + list_entry:
                    for n in rebinds:
                        st.vars[n] = None
                if items and len(cur) * len(items) <= MAX_WORLDS:
                    # bash runs the body once per item: one world per (entry
                    # world, literal item). Past the worlds cap the None
                    # marking above stays: unresolvable, fail-closed. Items
                    # keep their order in the world list, so the
                    # first-63-plus-last truncation keeps the first and last
                    # items' worlds — the invariant the TASK-599 truncation
                    # residual rests on.
                    per = []
                    for st in cur:
                        for it in items:
                            c = st.copy()
                            c.vars[vname] = it
                            per.append(c)
                    S = _dedup(per)
                break
            if w == "{":
                cur = _dedup(F + S) if list_op else worlds
                frames.append(("{", [st.copy() for st in cur]))
                idx += 1
                continue
            if w in ("else", "elif"):
                entry = _top_frame(("if",))
                if entry is not None:
                    worlds = _dedup(worlds + [st.copy() for st in entry])
                    S = [st.copy() for st in worlds]
                    if list_op is None:
                        list_entry = [st.copy() for st in worlds]
                    if w == "else":
                        else_entries.append([st.copy() for st in entry])
                idx += 1
                continue
            if w in ("fi", "done", "esac"):
                kinds = (
                    ("if",)
                    if w == "fi"
                    else (("case",) if w == "esac" else ("while", "until", "for"))
                )
                entry = _pop_frame(kinds)
                if entry is not None:
                    worlds = _dedup([st.copy() for st in entry] + worlds)
                    S = [st.copy() for st in worlds]
                    if list_op is None:
                        list_entry = [st.copy() for st in worlds]
                idx += 1
                continue
            if w == "}":
                entry = _pop_frame(("{",))
                nxt = piece[idx + 1] if idx + 1 < len(piece) else op
                if entry is not None and isinstance(nxt, _Op) and nxt in ("|", "|&", "&"):
                    worlds = _dedup([st.copy() for st in entry] + worlds)
                    S = [st.copy() for st in worlds]
                    if list_op is None:
                        list_entry = [st.copy() for st in worlds]
                idx += 1
                continue
            break

        stages = [argv for p in _pipelines(piece) for argv in p]
        if stages:
            if list_op is None or list_op == "&&":
                piece_worlds = [_anchor_snapshot(st) for st in S]
                p_s, p_f = _run_pipeline(stages, S)
                S = p_s
                F = _dedup(F + p_f)
            else:
                if F:
                    piece_worlds = [_anchor_snapshot(st) for st in F]
                    p_s, p_f = _run_pipeline(stages, F)
                    S = _dedup(S + p_s)
                    F = p_f
                else:
                    piece_worlds = [_anchor_snapshot(st) for st in list_entry]
                    _run_pipeline(stages, [st.copy() for st in list_entry])
        else:
            piece_worlds = [_anchor_snapshot(st) for st in (S or list_entry or worlds)]
        piece_records.append((piece, op, piece_worlds))

        if op in ("&&", "||"):
            list_op = str(op)
        else:
            if stages or list_op is not None:
                combined = _dedup(F + S)
                if not combined:
                    combined = [st.copy() for st in list_entry]
                worlds = combined
            if op == "&":
                worlds = _dedup([st.copy() for st in list_entry] + worlds)
            if else_entries:
                for entry in else_entries:
                    worlds = _dedup(worlds + [st.copy() for st in entry])
                else_entries = []
            if op in (";;", ";&", ";;&"):
                entry = _top_frame(("case",))
                if entry is not None:
                    worlds = _dedup([st.copy() for st in entry] + worlds)
            elif op == "(":
                frames.append(("(", [st.copy() for st in worlds]))
            elif op == ")":
                if frames and frames[-1][0] == "(":
                    entry = frames.pop()[1]
                    worlds = _dedup([st.copy() for st in entry] + worlds)
            list_entry = [st.copy() for st in worlds]
            S = [st.copy() for st in worlds]
            F = []
            list_op = None

    if worlds:
        last = worlds[-1]
        state.cwd = last.cwd
        state.oldpwd = last.oldpwd
        state.stack = list(last.stack)
        state.env = dict(last.env)
        state.vars = dict(last.vars)
        state.unknown = last.unknown
        state.uncertain = last.uncertain
    for span in pending:
        if span in heredoc_spans:
            # A heredoc body's containment match is coincidence (its text is in no
            # argv), so only the union is sound; word-spelled cap-depth spans keep
            # _take_matched and argv-spelled unplaced spans keep the ladder.
            anchors = set(entry_snapshots)
            for _piece, _op, p_worlds in piece_records:
                anchors.update(p_worlds)
        else:
            anchors = anchored_word.get(span) or _unplaced_anchor(
                span, piece_records, entry_snapshots
            )
        # Identical span text deferred at the same depth shares one anchor set
        # across positions; disagreeing pushes of such spans drop as ambiguous
        # (commits stay fail-closed unknown-tree).
        ctx.deferral_states.setdefault((span, depth + 1), set()).update(anchors)
        ctx.leftovers.append((span, depth + 1))
