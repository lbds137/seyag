"""The shell-state machine the guards walk a command line with.

publish-gate.sh, upstream-submission-guard.sh and lib/outbound.py (for
session-url-gate.sh and private-term-guard.sh) judge commands by the directory
and variables they run under, which earlier commands in the same text can
change (cd/pushd/popd, export, VAR=val). This module walks the text in
execution order across a list of possible states ("worlds", capped at
MAX_WORLDS = 64; past it, the first MAX_WORLDS - 1 and the last are kept),
branching at conditional and uncertain directory moves, background lists,
pipelines and compound commands, and tracks the directory (with OLDPWD, the
pushd stack and unknown moves), shell variables for expansion (`expand_vars`;
a one-item `for` list binds its name to the item when the walk can follow
it, other lists and `select` leave it unknown), and exported values; each
caller passes its own `run_command(argv, state, ctx)`.
Known gap: directory moves inside `eval` (walked on a state copy), `source`/`.`
scripts, same-text function calls, and `mapfile`/`readarray -C` callbacks (and
newly exported `TRACKED_ENV` inside `-C` callbacks, which are not walked as
inner commands like `source`/`.`) are not tracked in the outer state.
After `eval`, `source`, `.`, a same-text function call, or `mapfile`/`readarray -C`
(including via `builtin`/`command` or a tracked variable, an unresolvable `$`/`` ` ``
or IFS-splitting option, value-slot, or pre-`--` operand word on
`mapfile`/`readarray` — fail-closed, matching `declare`'s `unresolvable_opt` — or an
unresolvable command word when `TRACKED_ENV` is already set), tracked `state.vars`
are nulled and already-tracked `TRACKED_ENV` entries in `state.env` are marked `"$"`
(unverifiable); `TRACKED_ENV` exports observed inside an `eval`/`source`/`.`
inner walk propagate back as `"$"`; loop bodies containing a voiding command
(including `mapfile`/`readarray -C` or unresolvable/IFS-splitting option, value-slot,
or pre-`--` operand words) or `TRACKED_ENV` export/unset void
`TRACKED_ENV` and loop-entry rebinds at loop entry. Pinned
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
    _executed_span_interiors,
    _pipelines,
    _tokens,
    heredoc_body_spans,
    single_quoted_regions,
    strip_redirections,
    substitution_span_offsets,
    unwrap_runners,
    wrapped_command_strings,
)
from loop_rebinds import (
    _body_after_header,
    _loop_body_tokens,
)
from shell_walk_helpers import (
    GLOB_CHARS,
    TRACKED_ENV,
    VAR_REF_RE,
    _ASSIGN_RE,
    _BASH_SET_NAMES,
    _BUILTIN_RUNNERS,
    _CMD_POS_WORDS,
    _IDENT_RE,
    _VOIDING_NAMES,
    _anchor_snapshot,
    _apply_loop_entry,
    _assign_word,
    _collect_functions,
    _disable_vars,
    _ifs_bearing,
    _is_mapfile_callback_argv,
    _is_posix_funcdef_head,
    _is_valid_func_name,
    _is_voiding_cmd,
    _loop_item_value,
    _next_after_redirs,
    _parse_mapfile_opts,
    _resolve_func_env,
    _scan_env_writes,
    _subseq_indices,
    _track_vars,
    _unplaced_anchor,
    _void_tracked,
    bind_loop_header,
    expand_judged_word,
    expand_or_none,
    expand_vars,
    unresolvable_cd_target,
)
from open_quote import heredoc_scan_text, neutralize_unbalanced_bodies
from prose_skip import executed_spans, names_shell

MAX_WORLDS = 64

CD_OPTION_RE = re.compile(r"^-[LPe@]+$")
_PWD_CD = ("$(pwd)", "`pwd`")
_TOPLEVEL_CD = (
    "$(git rev-parse --show-toplevel)",
    "`git rev-parse --show-toplevel`",
    '"$(git rev-parse --show-toplevel)"',
    '"`git rev-parse --show-toplevel`"',
)
_PWD_PREFIXES = ("$(pwd)/", "`pwd`/")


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
    variables `vars`, `vars_disabled` (set once a `declare`/`typeset`/`local -n`
    nameref is declared, disabling all variable expansion), and the exported
    TRACKED_ENV values. `payload_cwd` is where the text starts, the directory
    an unknown move resets to."""

    def __init__(self, cwd, env=None, payload_cwd=None):
        self.cwd = cwd
        self.oldpwd = None
        self.stack = []
        self.env = dict(env or {})
        self.payload_cwd = payload_cwd
        self.vars = {}
        self.vars_disabled = False
        self.unknown = False
        self.uncertain = False

    def copy(self):
        s = State(self.cwd, self.env, self.payload_cwd)
        s.oldpwd = self.oldpwd
        s.stack = list(self.stack)
        s.vars = dict(self.vars)
        s.vars_disabled = self.vars_disabled
        s.unknown = self.unknown
        s.uncertain = self.uncertain
        return s

    def snapshot(self):
        return (self.cwd, tuple(sorted(self.env.items())))

    def judgment_key(self, argv, *extra):
        """Deduplication key for leftover replay (`ctx.judged`): pairs `argv`
        with this state's directory, `unknown` flag, sorted `TRACKED_ENV`
        items, sorted tracked `vars` items, and `vars_disabled`, plus any
        caller-specific hashable `extra` components (e.g.
        `frozenset(ctx.new_worktrees)`)."""
        return (
            tuple(argv),
            self.cwd,
            self.unknown,
            tuple(sorted(self.env.items())),
            tuple(sorted(self.vars.items())),
            self.vars_disabled,
        ) + extra

    def _key(self):
        return (
            self.cwd,
            self.oldpwd,
            tuple(self.stack),
            tuple(sorted(self.env.items())),
            tuple(sorted(self.vars.items())),
            self.vars_disabled,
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
    target). Under `state.vars_disabled`, `~`, `~/…`, `~+`, and `~-` are
    treated as unresolvable variables (`unknown = True`, reset to
    `payload_cwd`). Sets `state.uncertain = True` when the target is None,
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
    if state.vars_disabled and word is not None:
        if word == "~+":
            word = "$PWD"
        elif word == "~-":
            word = "$OLDPWD"
        elif word == "~" or word.startswith("~/"):
            word = "$HOME"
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


def _oldpwd_word(state):
    return "$OLDPWD" if state.vars_disabled else state.oldpwd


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
        if state.vars_disabled:
            chdir(state, "$HOME")
        else:
            home = os.environ.get("HOME")  # bare cd: $HOME
            if home:
                chdir(state, home)
            # else: no HOME, bash's cd fails and nothing moves
    elif args[0] == "-":
        chdir(state, _oldpwd_word(state))  # cd -: OLDPWD (unknown at start → reset)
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
    target = _oldpwd_word(state) if args[0] == "-" else args[0]
    if chdir(state, target):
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


def _tokens_of(text, keep_bodies=False):
    """`(tokens, pipelines, scan_text, bodies_dropped)`. With the bodies kept (a
    shell reads stdin, an executed span feeds a heredoc body into code, or the
    caller already established that this span's body executes), `scan_text` is
    the neutralized copy the tokens come from, so no data quote hides a later
    span."""
    if keep_bodies:
        kept = neutralize_unbalanced_bodies(text)
        tokens = _tokens(kept)
        return tokens, _pipelines(tokens), kept, False
    scan_text, bodies_dropped = heredoc_scan_text(text)
    tokens = _tokens(scan_text)
    return tokens, _pipelines(tokens), scan_text, bodies_dropped


def pipelines_of(text):
    """The top-level pipelines of `text`, exactly as `simple_commands` splits
    them (heredoc bodies dropped unless a shell reads its script from stdin),
    WITHOUT its trailing wrapper expansion — the walk below places each
    wrapper's commands right after the pipeline that runs them.
    Also returns the text the walk scans for substitutions: the same
    body-free text, since a heredoc body is data (the lib's convention), and
    `walk` adds the `$( )` spans an unquoted-delimiter body runs
    (`heredoc_body_spans`); or, with the bodies kept, `text` with its
    unbalanced body quotes neutralized."""
    _, pipelines, scan_text, _ = _tokens_of(text)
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


def walk(
    text,
    depth,
    state,
    ctx,
    run_command,
    *,
    skip_single_quoted_spans=False,
    approve=None,
    _approved=False,
    _functions=frozenset(),
    _func_env=None,
    _func_calls=None,
    _same_shell_out=None,
    _keep_bodies=False,
):
    """Walk `text`'s commands in EXECUTION order across possible states
    ("worlds", capped at MAX_WORLDS), updating `state` to the final S-path
    world. A command substitution runs just before the command whose word
    holds it; a wrapper's string (`bash -c`, `eval`, …) runs as the pipeline
    does. Both run in a child shell, so each walks a COPY of the world. At
    MAX_WRAPPER_DEPTH a substitution is not walked inline but left over, so
    the caller's replay still judges it.

    Outputs on `ctx`: `ctx.visited` (all visited `State.snapshot()` values),
    `ctx.leftovers` (`(span, depth + 1)` tuples for deferred spans),
    `ctx.deferral_states` (lazily created on `ctx` if absent, mapping each
    `(span, depth + 1)` in `ctx.leftovers` to the set of
    `(cwd, sorted-env, unknown)` anchor snapshots at deferral time),
    `ctx.keep_bodies_leftovers` (lazily created set of `(span, depth + 1)`
    executed-heredoc spans deferred to replay, cleared on each depth-0 walk),
    and `ctx.shell_fed` (lazily created on `ctx` if absent; `Ctx` classes using
    `__slots__` must declare it).

    With `skip_single_quoted_spans=True` (the caller decides the gate on the
    top-level text, e.g. via `prose_skip_safe`, and `walk` threads the boolean
    unchanged to every recursive walk), a `$(…)` or backtick span whose opener
    sits strictly inside a `single_quoted_regions(scan_text)` region is dropped
    from `pending` as inert prose; otherwise `pending` comes from
    `executed_spans(scan_text, ctx.shell_fed)`. `ctx.shell_fed` is decided
    once per depth-0 walk (or on a fresh `ctx` entered above depth 0) by
    `names_shell` on that text: when a shell word appears there, single quotes
    hide nothing at any depth, and the span fed to it is walked. A replay of
    `ctx.leftovers` keeps that verdict. Defaults to `False` so other callers
    keep the fail-closed extract-everything fallback.

    With `approve(stages)` provided, each pipeline evaluates
    `pipe_approved = _approved or bool(approve(stages))` and threads it to its
    wrapper strings and single-quoted substitution spans carried by those
    wrapper strings; `ctx.approved` is set right before `run_command` only when
    `approve is not None` (so callers whose `ctx` uses `__slots__` are
    untouched), and an already-approved walk suppresses leftover deferral."""
    if not hasattr(ctx, "keep_bodies_leftovers"):
        ctx.keep_bodies_leftovers = set()
    if depth == 0:
        ctx.keep_bodies_leftovers.clear()
    elif not _keep_bodies and (text, depth) in ctx.keep_bodies_leftovers:
        _keep_bodies = True
    tokens, _, scan_text, bodies_dropped = _tokens_of(text, keep_bodies=_keep_bodies)
    exec_interiors = (
        set(_executed_span_interiors(scan_text, regions=[]))
        if not bodies_dropped and "<<" in scan_text
        else ()
    )
    functions = set(_functions) | _collect_functions(tokens)
    void_names = functions | _VOIDING_NAMES
    # Accumulates across redefinitions on purpose (fail-closed over-block).
    func_env = {k: set(v) for k, v in _func_env.items()} if _func_env else {}
    func_calls = {k: set(v) for k, v in _func_calls.items()} if _func_calls else {}
    if depth == 0 or not hasattr(ctx, "shell_fed"):
        ctx.shell_fed = names_shell(text)
    if not hasattr(ctx, "deferral_states"):
        ctx.deferral_states = {}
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
    sq_spans = set()
    if not skip_single_quoted_spans and approve is not None and pending:
        sq_regions = single_quoted_regions(scan_text)
        quoted_spans, unquoted_spans = set(), set()
        for s, e, _ in substitution_span_offsets(scan_text):
            if scan_text[s - 1] == "`":
                opener = s - 1
            elif scan_text[s - 2 : s] == "$(":
                opener = s - 2
            else:
                opener = -1
            if opener >= 0 and any(o < opener < c - 1 for o, c in sq_regions):
                quoted_spans.add(scan_text[s:e])
            else:
                unquoted_spans.add(scan_text[s:e])
        sq_spans = quoted_spans - unquoted_spans
    heredoc_spans = set()
    if bodies_dropped:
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
    funcdef_pending = None  # function name awaiting its compound body opener
    skip_next_rparen = False  # True right after `NAME (` or `function NAME (` whose next piece is `([], ')')`

    def _flush_else_entries(refresh_s=False):
        nonlocal worlds, S, else_entries
        if else_entries:
            for entry in else_entries:
                worlds = _dedup(worlds + [st.copy() for st in entry])
            if refresh_s:
                S = [st.copy() for st in worlds]
            else_entries = []

    def _consume_funcdef():
        nonlocal funcdef_pending
        func_name = funcdef_pending
        funcdef_pending = None
        if func_name is not None:
            _flush_else_entries(refresh_s=True)
        return func_name

    def _pop_frame(kinds):
        for idx in range(len(frames) - 1, -1, -1):
            if frames[idx][0] in kinds:
                return frames.pop(idx)[1:]
        return None

    def _top_frame(kinds):
        for idx in range(len(frames) - 1, -1, -1):
            if frames[idx][0] in kinds:
                return frames[idx][1]
        return None

    def _top_case_frame():
        for idx in range(len(frames) - 1, -1, -1):
            if frames[idx][0] == "case":
                return frames[idx]
        return None

    # Sibling case state machines (keep rules aligned):
    # - `shell_state.walk` (`_classify_case_after_in` + `frames` 6-tuple below)
    # - `loop_rebinds._loop_body_tokens` (`case_stack` + `_advance_case_op`)
    # - `loop_rebinds._body_commands` (`frames` 5-tuple + `_advance_case_op`)
    _CASE_ABORT_OPS = frozenset((";", "&&", "||", "&", ";;", ";&", ";;&"))

    def _classify_case_after_in(tokens, op, *, skip_subject=False):
        """Classify case state after `in` in `tokens` ending at `op`.

        `skip_subject=True` skips the subject word right after `case` so a
        subject spelled `in` is not mistaken for the keyword; when `tokens[0]`
        is the `$(…)` placeholder left by a glued substitution subject, skip
        both placeholder and suffix (`start = 2`). Once `in` is found, checks
        in order: `op == ")"` -> `arm`; `op == "("` with no trailing `$` and
        empty `after_in` -> `pat` with `pat_paren=True`; `after_in == ["esac"]`
        with `op != ")"` -> `(None, False)` (immediately closed); else `pat`."""
        if skip_subject:
            start = 1
        elif tokens and tokens[0] == "$(…)":
            start = 2
        else:
            start = 0
        if start >= len(tokens) or "in" not in tokens[start:]:
            return ["header", False], False
        in_pos = tokens.index("in", start)
        after_in = tokens[in_pos + 1:]
        if op == ")":
            return ["arm", False], False
        if op == "(" and not (tokens and isinstance(tokens[-1], str) and tokens[-1].endswith("$")) and not after_in:
            return ["pat", True], True
        if after_in == ["esac"] and op != ")":
            return None, False
        return ["pat", False], False

    def _close_compound_popped(popped, op):
        nonlocal worlds, S, F, list_entry
        entry, saved_list, arm, func_name, _cs = popped
        if func_name is not None:
            worlds = [st.copy() for st in entry]
            S = [st.copy() for st in worlds]
            F = []
        else:
            worlds = _dedup([st.copy() for st in entry] + worlds)
            S = [st.copy() for st in worlds]
        if arm is not None:
            _exit_arm(arm, op)
        elif func_name is None and op in ("&&", "||"):
            F = [st.copy() for st in worlds]
        list_entry = _dedup([st.copy() for st in saved_list] + [st.copy() for st in worlds])

    def _enter_arm():
        nonlocal worlds, S, F, list_entry, list_op
        if list_op == "&&":
            arm = ("&&", [st.copy() for st in S], [st.copy() for st in F], False)
            arm_in = [st.copy() for st in S]
        elif list_op == "||":
            if F:
                arm = ("||", [st.copy() for st in S], [st.copy() for st in F], False)
                arm_in = [st.copy() for st in F]
            else:
                arm = ("||", [st.copy() for st in S], [], True)
                arm_in = [st.copy() for st in list_entry]
        else:
            return None
        worlds = [st.copy() for st in arm_in]
        S = [st.copy() for st in arm_in]
        F = []
        list_entry = [st.copy() for st in arm_in]
        list_op = None
        return arm

    def _exit_arm(arm, next_op):
        nonlocal worlds, S, F
        arm_op, saved_S, saved_F, throwaway = arm
        if throwaway:
            worlds = [st.copy() for st in saved_S]
            S = [st.copy() for st in saved_S]
            F = []
            return
        if arm_op == "&&":
            S = [st.copy() for st in worlds]
            F = _dedup([st.copy() for st in saved_F] + [st.copy() for st in worlds])
            worlds = _dedup([st.copy() for st in saved_F] + [st.copy() for st in worlds])
        else:
            merged = _dedup([st.copy() for st in saved_S] + [st.copy() for st in worlds])
            F = (
                [st.copy() for st in worlds]
                if isinstance(next_op, _Op) and next_op in ("&&", "||")
                else []
            )
            S = [st.copy() for st in merged]
            worlds = merged

    def _walk_span(span, w_in, span_approved):
        walk(
            span,
            depth + 1,
            w_in.copy(),
            ctx,
            run_command,
            skip_single_quoted_spans=skip_single_quoted_spans,
            approve=approve,
            _approved=span_approved,
            _functions=functions,
            _func_env=func_env,
            _func_calls=func_calls,
            _keep_bodies=(span in exec_interiors),
        )

    def _run_one(argv, w, matched_spans, pipe_approved=False, inner_strings=()):
        for span in matched_spans:
            span_approved = _approved or (
                pipe_approved
                and span in sq_spans
                and any(f"$({span})" in ins or f"`{span}`" in ins for ins in inner_strings)
            )
            _walk_span(span, w, span_approved)
        before = w.copy()
        w.uncertain = False
        ctx.visited.add(w.snapshot())
        _track_vars(argv, w)
        if approve is not None:
            ctx.approved = pipe_approved
        run_command(argv, w, ctx)
        unwrapped_v, info_v = unwrap_runners(argv)
        called_func = (
            expand_vars(unwrapped_v[0], before)
            if unwrapped_v and (set(info_v["runners"]) <= _BUILTIN_RUNNERS)
            else None
        )
        if any(frame[4] is not None for frame in frames):
            _, _, exp_k, _ = _scan_env_writes(
                [argv], void_names, func_env=func_env, func_calls=func_calls
            )
            for k in TRACKED_ENV:
                if k in exp_k or (k in w.env and w.env[k] != before.env.get(k)):
                    for frame in frames:
                        if frame[4] is not None:
                            func_env.setdefault(frame[4], set()).add(k)
            if called_func and "$" not in called_func and "`" not in called_func:
                for frame in frames:
                    if frame[4] is not None:
                        func_calls.setdefault(frame[4], set()).add(called_func)
        voided = _is_voiding_cmd(argv, before, void_names)
        if voided:
            _void_tracked(w)
            if called_func:
                resolved = _resolve_func_env(called_func, func_env, func_calls)
                for k in resolved:
                    w.env[k] = "$"
                for frame in frames:
                    if frame[4] is not None:
                        func_env.setdefault(frame[4], set()).update(resolved)
        ctx.visited.add(w.snapshot())
        if unwrapped_v and unwrapped_v[0] in ("exit", "return"):
            return [], []
        if voided:
            return [w], [w.copy()]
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

    def _walk_header_spans(words, in_worlds):
        # Uses outer _approved deliberately (fail-closed over-block).
        for span in _take_matched(words, in_worlds):
            for w_in in in_worlds:
                _walk_span(span, w_in, _approved)

    def _run_pipeline(stages, in_worlds, inside):
        pipe_approved = _approved or (approve is not None and bool(approve(stages)))
        if len(stages) == 1:
            argv = stages[0]
            unwrapped, info = unwrap_runners(argv)
            inner_strings = ()
            if depth < MAX_WRAPPER_DEPTH:
                joined = shlex.join(argv)
                # `. <(echo …)` runs what the command inside prints; that
                # command is the next piece, so hand the splitter both.
                # Single-stage only: multi-stage pipelines do not receive `inside`.
                if inside and argv[-1] == "<" and unwrapped[:1] in (["."], ["source"]):
                    joined += f" ({shlex.join(inside)})"
                inner_strings = wrapped_command_strings(joined)
            matched = _take_matched(argv, in_worlds)
            p_s, p_f = [], []
            for w in in_worlds:
                s1, f1 = _run_one(
                    argv, w.copy(), matched, pipe_approved=pipe_approved, inner_strings=inner_strings
                )
                p_s.extend(s1)
                p_f.extend(f1)
            p_s, p_f = _dedup(p_s), _dedup(p_f)
            same_shell = (
                bool(unwrapped)
                and set(info["runners"]) <= _BUILTIN_RUNNERS
                and unwrapped[0] in _VOIDING_NAMES
            )
            inner_tracked = set()
            if depth < MAX_WRAPPER_DEPTH:
                wrap_worlds = _dedup(p_f + p_s) or [w.copy() for w in in_worlds]
                same_out = {"functions": set(), "func_env": {}, "func_calls": {}} if same_shell else None
                for inner in inner_strings:
                    for w in wrap_worlds:
                        child = w.copy()
                        walk(
                            inner,
                            depth + 1,
                            child,
                            ctx,
                            run_command,
                            skip_single_quoted_spans=skip_single_quoted_spans,
                            approve=approve,
                            _approved=pipe_approved,
                            _functions=functions,
                            _func_env=func_env,
                            _func_calls=func_calls,
                            _same_shell_out=same_out,
                        )
                        if same_shell:
                            for k in TRACKED_ENV:
                                if k in child.env and k not in w.env:
                                    inner_tracked.add(k)
                if same_out is not None:
                    if same_out["functions"]:
                        functions.update(same_out["functions"])
                        void_names.update(same_out["functions"])
                    for k, vs in same_out["func_env"].items():
                        func_env.setdefault(k, set()).update(vs)
                    for k, vs in same_out["func_calls"].items():
                        func_calls.setdefault(k, set()).update(vs)
            if inner_tracked:
                for w in p_s + p_f:
                    for k in inner_tracked:
                        w.env[k] = "$"
                for frame in frames:
                    if frame[4] is not None:
                        func_env.setdefault(frame[4], set()).update(inner_tracked)
                p_s, p_f = _dedup(p_s), _dedup(p_f)
            return p_s, p_f

        inner_strings = ()
        if depth < MAX_WRAPPER_DEPTH:
            joined = " | ".join(shlex.join(a) for a in stages)
            inner_strings = wrapped_command_strings(joined)
        acc = [w.copy() for w in in_worlds]
        for argv in stages:
            matched = _take_matched(argv, acc)
            stage_s, stage_f = [], []
            for w in acc:
                s1, f1 = _run_one(
                    argv, w.copy(), matched, pipe_approved=pipe_approved, inner_strings=inner_strings
                )
                stage_s.extend(s1)
                stage_f.extend(f1)
            acc = _dedup(acc + stage_f + stage_s)
        if depth < MAX_WRAPPER_DEPTH:
            for inner in inner_strings:
                for w in acc:
                    walk(
                        inner,
                        depth + 1,
                        w.copy(),
                        ctx,
                        run_command,
                        skip_single_quoted_spans=skip_single_quoted_spans,
                        approve=approve,
                        _approved=pipe_approved,
                        _functions=functions,
                        _func_env=func_env,
                        _func_calls=func_calls,
                    )
        return [w.copy() for w in acc], [w.copy() for w in acc]

    for piece_index, (piece, op) in enumerate(pieces):
        if skip_next_rparen:
            skip_next_rparen = False
            piece_records.append((piece, op, [_anchor_snapshot(st) for st in (S or list_entry or worlds)]))
            continue
        if not piece and op == "\n" and funcdef_pending is not None:
            piece_records.append((piece, op, [_anchor_snapshot(st) for st in (S or list_entry or worlds)]))
            continue
        # The words a `(` opens onto, when one command closes it again.
        following = pieces[piece_index + 1 : piece_index + 2] if op == "(" else []
        inside = following[0][0] if following and following[0][1] == ")" else []
        idx = 0
        skip_piece = False
        function_subshell_head = False
        case_pat_paren_op = False
        if (
            frames
            and frames[-1][0] == "case"
            and frames[-1][5] is not None
            and frames[-1][5][0] in ("header", "pat")
        ):
            cs = frames[-1][5]
            if cs[0] == "header":
                _walk_header_spans([t for t in piece if not isinstance(t, _Op)], worlds)
                if "in" in piece:
                    new_cs, case_pat_paren_op = _classify_case_after_in(piece, op)
                    if new_cs is None:
                        popped = _pop_frame(("case",))
                        if popped is not None:
                            _close_compound_popped(popped, op)
                    else:
                        cs[:] = new_cs
                        if cs[0] in ("header", "pat") and op in _CASE_ABORT_OPS:
                            case_pat_paren_op = False
                            popped = _pop_frame(("case",))
                            if popped is not None:
                                _close_compound_popped(popped, op)
                elif op in _CASE_ABORT_OPS:
                    popped = _pop_frame(("case",))
                    if popped is not None:
                        _close_compound_popped(popped, op)
                idx = len(piece)
            elif not (not cs[1] and piece and piece[0] == "esac" and op != ")"):
                if op in _CASE_ABORT_OPS:
                    # Fail closed: an unclosed/stuck case pattern ending at a list
                    # terminator pops the frame and falls through to normal stage
                    # emission so trailing commands are never silently dropped.
                    popped = _pop_frame(("case",))
                    if popped is not None:
                        _close_compound_popped(popped, op)
                else:
                    _walk_header_spans([t for t in piece if not isinstance(t, _Op)], worlds)
                    if not piece and op == "(" and not cs[1]:
                        cs[1] = True
                        case_pat_paren_op = True
                    elif op == ")":
                        cs[0] = "arm"
                        cs[1] = False
                    idx = len(piece)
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
            if (
                w == "function"
                and idx + 1 < len(piece)
                and not isinstance(piece[idx + 1], _Op)
                and piece[idx + 1]
            ):
                funcdef_pending = piece[idx + 1]
                idx += 2
                if idx == len(piece):
                    if (
                        op == "("
                        and piece_index + 1 < len(pieces)
                        and pieces[piece_index + 1] == ([], _Op(")"))
                    ):
                        skip_next_rparen = True
                        skip_piece = True
                        break
                    if op == "\n":
                        skip_piece = True
                        break
                    if op == "(":
                        function_subshell_head = True
                        break
                continue
            if w in ("if", "while", "until"):
                saved_list = [st.copy() for st in list_entry]
                arm = _enter_arm()
                func_name = _consume_funcdef()
                pre_loop_entry = [st.copy() for st in worlds]
                if w in ("while", "until"):
                    body = _loop_body_tokens(pieces, piece_index, idx)
                    if body:
                        _apply_loop_entry(
                            body, worlds, S, F, list_entry, void_names,
                            func_env=func_env, func_calls=func_calls,
                            track_vars=_track_vars, var_ref_re=VAR_REF_RE, state_factory=State,
                        )
                frames.append((
                    w,
                    pre_loop_entry if func_name is not None else [st.copy() for st in worlds],
                    saved_list,
                    arm,
                    func_name,
                    None,
                ))
                idx += 1
                continue
            if w == "case":
                saved_list = [st.copy() for st in list_entry]
                arm = _enter_arm()
                func_name = _consume_funcdef()
                _walk_header_spans([t for t in piece[idx:] if not isinstance(t, _Op)], worlds)
                cs, case_pat_paren_op = _classify_case_after_in(piece[idx + 1:], op, skip_subject=True)
                if cs is not None and cs[0] in ("header", "pat") and op in _CASE_ABORT_OPS:
                    cs = None
                    case_pat_paren_op = False
                if cs is None:
                    _close_compound_popped(
                        ([st.copy() for st in worlds], saved_list, arm, func_name, None),
                        op,
                    )
                else:
                    frames.append(("case", [st.copy() for st in worlds], saved_list, arm, func_name, cs))
                idx = len(piece)
                break
            if w in ("for", "select"):
                saved_list = [st.copy() for st in list_entry]
                arm = _enter_arm()
                func_name = _consume_funcdef()
                positional_do = (
                    idx + 2 < len(piece)
                    and not isinstance(piece[idx + 1], _Op)
                    and piece[idx + 2] == "do"
                )
                pre_loop_entry = [st.copy() for st in worlds]
                if not positional_do:
                    _walk_header_spans([t for t in piece[idx:] if not isinstance(t, _Op)], pre_loop_entry)
                if idx + 1 < len(piece) and not isinstance(piece[idx + 1], _Op):
                    vname = piece[idx + 1]
                    # The list items: the piece's plain tokens after `in` (in
                    # bash grammar expects `;` or `\n` before
                    # `do`, so a `do` in the same piece is a literal list item).
                    # Nothing for positional (`for NAME; do`, `for NAME do`) or
                    # arithmetic forms.
                    items = []
                    if not positional_do and idx + 2 < len(piece) and piece[idx + 2] == "in":
                        for t in piece[idx + 3:]:
                            if not isinstance(t, _Op):
                                items.append(t)
                    for st in worlds + S + F + list_entry:
                        bind_loop_header(w, vname, items, st)
                body = _loop_body_tokens(pieces, piece_index, idx)
                if body:
                    # The header-bound names never enter `rebinds`: the header
                    # re-binds them every iteration (select also rewrites
                    # REPLY), so a body assignment to them never reaches the
                    # next iteration's use.
                    skip = set()
                    if idx + 1 < len(piece) and not isinstance(piece[idx + 1], _Op):
                        skip.add(piece[idx + 1])
                        if w == "select":
                            skip.add("REPLY")
                    _apply_loop_entry(
                        body, worlds, S, F, list_entry, void_names,
                        skip_names=skip, scan_body=_body_after_header(body),
                        func_env=func_env, func_calls=func_calls,
                        track_vars=_track_vars, var_ref_re=VAR_REF_RE, state_factory=State,
                    )
                frames.append((
                    "for",
                    pre_loop_entry if func_name is not None else [st.copy() for st in worlds],
                    saved_list,
                    arm,
                    func_name,
                    None,
                ))
                if positional_do:
                    idx += 3
                    continue
                idx = len(piece)
                break
            if w == "{":
                saved_list = [st.copy() for st in list_entry]
                arm = _enter_arm()
                func_name = _consume_funcdef()
                frames.append(("{", [st.copy() for st in worlds], saved_list, arm, func_name, None))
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
                    ("if",) if w == "fi"
                    else ("case",) if w == "esac"
                    else ("while", "until", "for")
                )
                popped = _pop_frame(kinds)
                if popped is not None:
                    _close_compound_popped(popped, op)
                idx += 1
                continue
            if w == "}":
                popped = _pop_frame(("{",))
                nxt = _next_after_redirs(piece, idx, op)
                if popped is not None:
                    entry, saved_list, arm, func_name, _cs = popped
                    if func_name is not None:
                        worlds = [st.copy() for st in entry]
                        S = [st.copy() for st in worlds]
                        F = []
                    elif isinstance(nxt, _Op) and nxt in ("|", "|&", "&"):
                        worlds = _dedup([st.copy() for st in entry] + worlds)
                        S = [st.copy() for st in worlds]
                    if arm is not None:
                        _exit_arm(arm, op)
                    list_entry = _dedup([st.copy() for st in saved_list] + [st.copy() for st in worlds])
                idx += 1
                continue
            if _is_posix_funcdef_head(piece, idx, op, pieces, piece_index):
                funcdef_pending = w
                skip_next_rparen = True
                skip_piece = True
                break
            break

        if skip_piece:
            # Leaves S intact while list_op may still be active before the function body's opener.
            _flush_else_entries(refresh_s=False)
            piece_records.append((piece, op, [_anchor_snapshot(st) for st in (S or list_entry or worlds)]))
            continue

        stages = [] if function_subshell_head else [argv for p in _pipelines(piece[idx:]) for argv in p]
        if stages:
            if list_op is None or list_op == "&&":
                piece_worlds = [_anchor_snapshot(st) for st in S]
                p_s, p_f = _run_pipeline(stages, S, inside)
                S = p_s
                F = _dedup(F + p_f)
            else:
                if F:
                    piece_worlds = [_anchor_snapshot(st) for st in F]
                    p_s, p_f = _run_pipeline(stages, F, inside)
                    S = _dedup(S + p_s)
                    F = p_f
                else:
                    piece_worlds = [_anchor_snapshot(st) for st in list_entry]
                    _run_pipeline(stages, [st.copy() for st in list_entry], inside)
        else:
            piece_worlds = [_anchor_snapshot(st) for st in (S or list_entry or worlds)]
        piece_records.append((piece, op, piece_worlds))

        if op in ("&&", "||"):
            list_op = str(op)
            funcdef_pending = None
        else:
            restored_arm = False
            sub_arm = None
            sub_saved_list = None
            sub_func = None
            if (
                op == "("
                and not case_pat_paren_op
                and not stages
                and not (piece and piece[-1].endswith("$"))
            ):
                sub_func = funcdef_pending
                funcdef_pending = None
                if list_op in ("&&", "||"):
                    sub_saved_list = [st.copy() for st in list_entry]
                    sub_arm = _enter_arm()
            else:
                funcdef_pending = None
            restored_list_entry = False
            if stages or list_op is not None:
                combined = _dedup(F + S)
                if not combined:
                    combined = [st.copy() for st in list_entry]
                worlds = combined
            if op == "&":
                worlds = _dedup([st.copy() for st in list_entry] + worlds)
            _flush_else_entries(refresh_s=False)
            if op in (";;", ";&", ";;&"):
                cf = _top_case_frame()
                if cf is not None:
                    worlds = _dedup([st.copy() for st in cf[1]] + worlds)
                    if cf[5] is not None:
                        cf[5][0] = "pat"
                        cf[5][1] = False
            elif op == "(" and not case_pat_paren_op:
                # Only a `$(...)-opener piece marks "(subst": `<(...)` and
                # `>(...)` process substitutions also run in child shells but
                # keep the entry+after merge — conservative, can only
                # over-block, never miss.
                frames.append((
                    "(subst" if piece and piece[-1].endswith("$") else "(",
                    [st.copy() for st in worlds],
                    sub_saved_list if sub_arm is not None else [st.copy() for st in list_entry],
                    sub_arm,
                    sub_func,
                    None,
                ))
            elif op == ")":
                if frames and frames[-1][0] in ("(", "(subst"):
                    kind, entry, saved_list, arm, func_name, _cs = frames.pop()
                    if kind == "(subst" or func_name is not None:
                        # An unquoted $(...) interior or function-definition subshell body
                        # does not leak its after-worlds past ')'. Interior states are
                        # already judged during the interior walk.
                        worlds = [st.copy() for st in entry]
                        if func_name is not None:
                            S = [st.copy() for st in worlds]
                            F = []
                    else:
                        worlds = _dedup([st.copy() for st in entry] + worlds)
                    if arm is not None:
                        next_op = pieces[piece_index + 1][1] if piece_index + 1 < len(pieces) else _Op(";")
                        _exit_arm(arm, next_op)
                        restored_arm = True
                    list_entry = _dedup([st.copy() for st in saved_list] + [st.copy() for st in worlds])
                    restored_list_entry = True
            if not restored_list_entry:
                list_entry = [st.copy() for st in worlds]
            if not restored_arm:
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
        state.vars_disabled = last.vars_disabled
        state.unknown = last.unknown
        state.uncertain = last.uncertain
    if _same_shell_out is not None:
        _same_shell_out["functions"].update(functions)
        for k, vs in func_env.items():
            _same_shell_out["func_env"].setdefault(k, set()).update(vs)
        for k, vs in func_calls.items():
            _same_shell_out["func_calls"].setdefault(k, set()).update(vs)
    if not _approved:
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
            if span in exec_interiors:
                ctx.keep_bodies_leftovers.add((span, depth + 1))
            ctx.leftovers.append((span, depth + 1))
