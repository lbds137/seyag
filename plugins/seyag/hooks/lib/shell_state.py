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
scripts, and same-text function calls are not tracked in the outer state.
After `eval`, `source`, `.`, or a same-text function call (including via
`builtin`/`command` or a tracked variable, or an unresolvable command word
when `TRACKED_ENV` is already set), tracked `state.vars` are nulled and
already-tracked `TRACKED_ENV` entries in `state.env` are marked `"$"`
(unverifiable); `TRACKED_ENV` exports observed inside an `eval`/`source`/`.`
inner walk propagate back as `"$"`; loop bodies containing a voiding command
or `TRACKED_ENV` export/unset void `TRACKED_ENV` at loop entry. Pinned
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
    TRACKED_ENV,
    _ASSIGN_RE,
    _BUILTIN_RUNNERS,
    _CMD_POS_WORDS,
    _VOIDING_NAMES,
    _anchor_snapshot,
    _apply_loop_entry,
    _collect_functions,
    _is_valid_func_name,
    _next_after_redirs,
    _resolve_func_env,
    _scan_env_writes,
    _subseq_indices,
    _unplaced_anchor,
    _void_tracked,
)
from open_quote import heredoc_scan_text, neutralize_unbalanced_bodies
from prose_skip import executed_spans, names_shell

GLOB_CHARS = set("*?[")
MAX_WORLDS = 64

CD_OPTION_RE = re.compile(r"^-[LPe@]+$")
VAR_REF_RE = re.compile(r"\$(?:([A-Za-z_][A-Za-z0-9_]*)|\{([A-Za-z_][A-Za-z0-9_]*)\})")
_IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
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


def expand_vars(word, state):
    """Replace `$NAME` and `${NAME}` in `word` from `state` (`PWD`, `OLDPWD`,
    `state.vars`, else `os.environ`). A name with no value, a `vars` entry of
    None, or any other `$` form leaves `$` in the word so it stays
    unresolvable. A name in `_BASH_SET_NAMES` always stays unresolved, even
    when `state.vars` or the environment holds a value for it. When
    `state.vars_disabled` is True (after a `declare`/`typeset`/`local -n`
    nameref), no variable is expanded and `word` is returned unchanged so
    `$PWD`, `$OLDPWD`, `state.vars`, and `os.environ` all stay unresolvable."""
    if word is None or "$" not in word:
        return word
    if state.vars_disabled:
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
        else:
            val = os.environ.get(name)
        return val if val else m.group(0)

    return VAR_REF_RE.sub(_sub, word)


def expand_or_none(word, state):
    """`expand_vars(word, state)`, or None when a `$` or a backtick survives
    in the result: the word is unresolvable, and a caller whose verdict
    depends on it fails closed instead of judging the raw text."""
    w = expand_vars(word, state)
    return None if "$" in w or "`" in w else w


def _ifs_bearing(raw, val):
    """True when a RAW word holding `$` expands to a value with IFS
    whitespace: bash may split it into several words, so the walk binds it
    unknown — the rule expand_judged_word and _loop_item_value share."""
    return "$" in raw and any(c in val for c in " \t\n")


def expand_judged_word(word, state):
    """`expand_or_none(word, state)`, or None when the RAW word contains `$`
    and the resolution holds IFS whitespace (space, tab, newline): the rule
    `_loop_item_value` binds loop items by. The walk has already removed
    quotes, so `"$s"` and `$s` reach a guard as the same word, and a
    whitespace-bearing value may be one quoted word or several split ones;
    a guard cannot say which bash runs, so the conservative reading is
    unresolvable (never split). A literal word without `$` that holds a tab
    or space stays resolvable."""
    w = expand_or_none(word, state)
    if w is None or _ifs_bearing(word, w):
        return None
    return w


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


def _assign_word(m, state):
    name, plus, val = m.group(1), m.group(2), m.group(3)
    if plus or state.vars_disabled:
        state.vars[name] = None
        return
    val = expand_vars(val, state)
    if not val or unresolvable_cd_target(val):
        state.vars[name] = None
    else:
        state.vars[name] = val


def _loop_item_value(item, state):
    """The value a one-item `for NAME in ITEM` list binds NAME to, or None
    when the walk cannot say (the name stays unknown). Bash brace-expands
    and word-splits list items, which it does not do to an assignment value,
    so past the `_assign_word` rules (`expand_vars`, then no `$`, backtick
    or glob — unresolvable_cd_target): a RAW item holding `{` is unknown
    (`{1/1,2/8}` runs two iterations; `_tokens` has already dequoted, so a
    quoted `"{a,b}"` lands here too — over-block, the safe side), and a raw
    item holding `$` whose expansion holds IFS whitespace is unknown
    (`D="2/8 1/1"; for s in $D` runs two iterations; IFS is not tracked, and
    a quoted `"$D"` is indistinguishable after dequoting, so it over-blocks
    too). A quoted literal item (no `$`) still binds."""
    if "{" in item:
        return None
    val = expand_vars(item, state)
    if not val or unresolvable_cd_target(val):
        return None
    if _ifs_bearing(item, val):
        return None
    return val


def bind_loop_header(kw, vname, items, st):
    """One for/select header's binding into one world state. A one-item `for`
    list binds the name to its item when the walk can follow it
    (`_loop_item_value`); every other list leaves it unknown. `select` never
    binds — an invalid reply (or EOF) runs the body with the name empty,
    which the walk would misjudge as the item — and it rewrites REPLY to
    None. The name and items are the caller's:
    the walk binds whatever non-operator word follows `for`; scanning callers
    validate the name before calling."""
    bound = None
    if kw == "for" and len(items) == 1:
        bound = _loop_item_value(items[0], st)
    st.vars[vname] = bound
    if kw == "select":  # select also rewrites REPLY
        st.vars["REPLY"] = None


def _disable_vars(state):
    """Mark `state` as having an active nameref: disable variable expansion,
    null tracked `vars`, seed `TRACKED_ENV` keys as None so callers scanning
    `state.vars` for repo-env repointing see it even through an alias, and
    mark already-tracked `state.env` entries unresolvable (`"$"`). A nameref
    deliberately over-blocks across consumers (repointed/elsewhere for every
    repo env; literal `SYG_ALLOW_*` exports become `"$"`)."""
    state.vars_disabled = True
    for k in state.vars:
        state.vars[k] = None
    for k in TRACKED_ENV:
        state.vars[k] = None
        if k in state.env:
            state.env[k] = "$"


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
        is_decl = name in ("declare", "typeset", "local")
        nameref = False
        unresolvable_opt = False
        i = 0
        while i < len(args):
            opt = args[i]
            if opt == "--":
                i += 1
                break
            if opt[:1] in ("-", "+") and len(opt) > 1:
                i += 1
                if is_decl and ("$" in opt or "`" in opt):
                    unresolvable_opt = True
                    break
                if "f" in opt[1:] or (
                    is_decl and ("F" in opt[1:] or "p" in opt[1:])
                ):
                    return
                if is_decl and opt.startswith("-") and "n" in opt[1:]:
                    nameref = True
            elif (
                is_decl
                and ("$" in opt or "`" in opt)
                and not _ASSIGN_RE.match(opt)
            ):
                unresolvable_opt = True
                break
            else:
                break
        if unresolvable_opt or (nameref and args[i:]):
            _disable_vars(state)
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


def _is_voiding_cmd(argv, state, void_names):
    """True when `argv` invokes a voiding builtin/function (directly, via
    `builtin`/`command`, or via a tracked variable), or runs an unresolvable
    command word while a `TRACKED_ENV` key is already present."""
    unwrapped, info = unwrap_runners(argv)
    if not unwrapped or not (set(info["runners"]) <= _BUILTIN_RUNNERS):
        return False
    cmd = expand_vars(unwrapped[0], state)
    if cmd in void_names:
        return True
    if ("$" in cmd or "`" in cmd) and any(k in state.env for k in TRACKED_ENV):
        return True
    return False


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

    def _is_posix_funcdef_head(piece, idx, op, pieces, piece_index):
        return (
            idx == len(piece) - 1
            and op == "("
            and piece_index + 1 < len(pieces)
            and pieces[piece_index + 1] == ([], _Op(")"))
            and _is_valid_func_name(piece[idx])
        )

    def _consume_funcdef():
        nonlocal funcdef_pending, worlds, S, else_entries
        func_name = funcdef_pending
        funcdef_pending = None
        if func_name is not None and else_entries:
            for entry in else_entries:
                worlds = _dedup(worlds + [st.copy() for st in entry])
            S = [st.copy() for st in worlds]
            else_entries = []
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

    def _run_one(argv, w, matched_spans, pipe_approved=False, inner_strings=()):
        for span in matched_spans:
            span_approved = _approved or (
                pipe_approved
                and span in sq_spans
                and any(f"$({span})" in ins or f"`{span}`" in ins for ins in inner_strings)
            )
            walk(
                span,
                depth + 1,
                w.copy(),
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
        before = w.copy()
        w.uncertain = False
        ctx.visited.add(w.snapshot())
        _track_vars(argv, w)
        if approve is not None:
            ctx.approved = pipe_approved
        run_command(argv, w, ctx)
        unwrapped_v, info_v = unwrap_runners(argv)
        called_func = (
            expand_vars(unwrapped_v[0], w)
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
        voided = _is_voiding_cmd(argv, w, void_names)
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
                ))
                idx += 1
                continue
            if w == "case":
                saved_list = [st.copy() for st in list_entry]
                arm = _enter_arm()
                func_name = _consume_funcdef()
                frames.append(("case", [st.copy() for st in worlds], saved_list, arm, func_name))
                break
            if w in ("for", "select"):
                saved_list = [st.copy() for st in list_entry]
                arm = _enter_arm()
                func_name = _consume_funcdef()
                pre_loop_entry = [st.copy() for st in worlds]
                if idx + 1 < len(piece) and not isinstance(piece[idx + 1], _Op):
                    vname = piece[idx + 1]
                    # The list items: the piece's plain tokens after `in`, up to
                    # a bare `do` (no `;` before it). Nothing for the positional
                    # form (`for NAME; do`) or the arithmetic form. An item
                    # spelled `do` ends the scan early and leaves the name
                    # unknown (fails safe).
                    items = []
                    if idx + 2 < len(piece) and piece[idx + 2] == "in":
                        for t in piece[idx + 3:]:
                            if t == "do":
                                break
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
                ))
                break
            if w == "{":
                saved_list = [st.copy() for st in list_entry]
                arm = _enter_arm()
                func_name = _consume_funcdef()
                frames.append(("{", [st.copy() for st in worlds], saved_list, arm, func_name))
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
                    entry, saved_list, arm, func_name = popped
                    if func_name is not None:
                        worlds = [st.copy() for st in entry]
                        S = [st.copy() for st in worlds]
                        F = []
                    else:
                        worlds = _dedup([st.copy() for st in entry] + worlds)
                        S = [st.copy() for st in worlds]
                    if arm is not None:
                        _exit_arm(arm, op)
                    list_entry = _dedup([st.copy() for st in saved_list] + [st.copy() for st in worlds])
                idx += 1
                continue
            if w == "}":
                popped = _pop_frame(("{",))
                nxt = _next_after_redirs(piece, idx, op)
                if popped is not None:
                    entry, saved_list, arm, func_name = popped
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
            if else_entries:
                for entry in else_entries:
                    worlds = _dedup(worlds + [st.copy() for st in entry])
                else_entries = []
            piece_records.append((piece, op, [_anchor_snapshot(st) for st in (S or list_entry or worlds)]))
            continue

        stages = [] if function_subshell_head else [argv for p in _pipelines(piece) for argv in p]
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
            if else_entries:
                for entry in else_entries:
                    worlds = _dedup(worlds + [st.copy() for st in entry])
                else_entries = []
            if op in (";;", ";&", ";;&"):
                entry = _top_frame(("case",))
                if entry is not None:
                    worlds = _dedup([st.copy() for st in entry] + worlds)
            elif op == "(":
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
                ))
            elif op == ")":
                if frames and frames[-1][0] in ("(", "(subst"):
                    kind, entry, saved_list, arm, func_name = frames.pop()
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
