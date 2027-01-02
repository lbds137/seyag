"""Stateless walk helpers extracted from shell_state.py to keep shell_state.py
under its file-size ceiling.

This module imports only stdlib (`os`, `re`, `shlex`), `shell_quotes`, and
`loop_rebinds` — never `shell_state` — so there are zero circular imports
(parallel to `loop_rebinds.py`). It holds variable-expansion and variable-
tracking helpers (`unresolvable_cd_target`, `expand_vars`, `expand_or_none`,
`expand_judged_word`, `bind_loop_header`, `_track_vars`, `_is_voiding_cmd`,
`_is_posix_funcdef_head`, etc.) alongside env-write and loop-entry helpers.
Callers pass `track_vars`, `var_ref_re`, and `state_factory` as keyword-only
parameters where needed (`_apply_loop_entry`). `shell_state.py` re-exports
every symbol defined here for compatibility.
"""

import os
import re
import shlex

from shell_quotes import (
    _Op,
    _REDIRECT_OPERATOR,
    _REDIRECT_WORD,
    _pipelines,
    _tokens,
    strip_redirections,
    unwrap_runners,
    wrapped_command_strings,
)
from loop_rebinds import _CMD_POSITION_WORDS, scan_loop_rebinds

# Exported variables that decide a gh command's target, tracked through the
# command text (export / declare -x / typeset -x set, unset / export -n clear)
# and read from a gh command's own prefix.
TRACKED_ENV = ("GH_REPO", "GIT_DIR", "GIT_WORK_TREE")
_ASSIGN_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)(\+?)=(.*)$", re.S)
_BUILTIN_RUNNERS = {"builtin", "command"}
GLOB_CHARS = set("*?[")
VAR_REF_RE = re.compile(r"\$(?:([A-Za-z_][A-Za-z0-9_]*)|\{([A-Za-z_][A-Za-z0-9_]*)\})")
_IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
# Names bash rewrites itself on every command or match. A tracked value or an
# environment entry of the same name is not what bash expands, so they stay
# unresolved.
_BASH_SET_NAMES = frozenset({
    "_", "BASH_REMATCH", "BASH_COMMAND", "BASH_ARGV", "BASH_ARGV0",
    "BASH_SOURCE", "FUNCNAME", "DIRSTACK",
})

# Commands that run shell text the outer walk cannot merge back into state:
# `eval` walks a copy, `source`/`.` scripts are never read, and same-text
# function calls join them via `_collect_functions`.
_VOIDING_NAMES = frozenset(("eval", "source", "."))
# Differs from loop_rebinds._CMD_POSITION_WORDS: function discovery keeps
# if/while/until transparent and handles `function` explicitly, whereas the
# env-scan filter matches `_loop_body_tokens`'s frame words.
_CMD_POS_WORDS = frozenset(
    ("{", "then", "do", "else", "elif", "if", "while", "until", "!", "time")
)
_FUNC_SKIP_WORDS = _CMD_POS_WORDS | frozenset(
    ("fi", "for", "select", "done", "case", "esac", "in", "}", "function")
)


def _is_valid_func_name(tok):
    """True when `tok` is a valid POSIX function-definition name (shared by
    `_collect_functions` and `shell_state.walk`'s `_is_posix_funcdef_head`)."""
    # Rejecting any `=` is deliberate and stricter than `_ASSIGN_RE` in `_collect_functions` (fail-closed).
    return (
        bool(tok)
        and tok not in _FUNC_SKIP_WORDS
        and "=" not in tok
        and not tok.endswith("$")
        and not (_REDIRECT_OPERATOR.match(tok) or _REDIRECT_WORD.match(tok))
    )


def _is_posix_funcdef_head(piece, idx, op, pieces, piece_index):
    return (
        idx == len(piece) - 1
        and op == "("
        and piece_index + 1 < len(pieces)
        and pieces[piece_index + 1] == ([], _Op(")"))
        and _is_valid_func_name(piece[idx])
    )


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


def _parse_mapfile_opts(args, state=None):
    """Parse `mapfile`/`readarray` option words, returning `(arg_idx, has_callback)`.
    When `state` is provided, words are expanded via `expand_vars` first.
    `has_callback` is True when `-C` appears as an option (separate, attached, or
    clustered with other short options before `--` or the first literal non-option
    word), or when an option-position word or a value-taking option's argument
    (attached or separate) contains an unresolvable `$`/`` ` `` or IFS-splitting
    expansion (which bash may split to expose `-C`, or — in stateless scans where
    `state is None` — may expand to `-C` at runtime)."""
    i = 0
    has_callback = False
    while i < len(args):
        raw = args[i]
        opt = expand_vars(raw, state) if state is not None else raw
        if "$" in opt or "`" in opt or _ifs_bearing(raw, opt):
            has_callback = True
            i += 1
            break
        if not (opt.startswith("-") and len(opt) > 1):
            break
        i += 1
        if opt == "--":
            break
        for j, ch in enumerate(opt[1:], 1):
            if ch == "C":
                has_callback = True
                if j == len(opt) - 1:
                    i += 1
                break
            if ch in "dnOsuc":
                if j == len(opt) - 1:
                    if i < len(args):
                        raw_val = args[i]
                        val = expand_vars(raw_val, state) if state is not None else raw_val
                        if "$" in val or "`" in val or _ifs_bearing(raw_val, val):
                            has_callback = True
                        i += 1
                break
    return i, has_callback


def _is_mapfile_callback_argv(unwrapped, state=None):
    """True when `unwrapped` invokes `mapfile`/`readarray` with a `-C` callback
    (or an unresolvable / IFS-splitting option flag)."""
    if not unwrapped:
        return False
    cmd = expand_vars(unwrapped[0], state) if state is not None else unwrapped[0]
    if cmd not in ("mapfile", "readarray"):
        return False
    return _parse_mapfile_opts(strip_redirections(unwrapped[1:]), state)[1]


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
        i, has_cb = _parse_mapfile_opts(args, state)
        if has_cb:
            for tok in args[i:]:
                v = tok.split("[", 1)[0]
                if _IDENT_RE.match(v):
                    state.vars[v] = None
        else:
            raw_v = args[i] if i < len(args) else "MAPFILE"
            v = expand_vars(raw_v, state).split("[", 1)[0]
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
    """True when `argv` invokes a voiding builtin/function or `mapfile`/`readarray -C`
    callback (directly, via `builtin`/`command`, or via a tracked variable), or runs
    an unresolvable command word while a `TRACKED_ENV` key is already present."""
    unwrapped, info = unwrap_runners(argv)
    if not unwrapped or not (set(info["runners"]) <= _BUILTIN_RUNNERS):
        return False
    cmd = expand_vars(unwrapped[0], state)
    if cmd in void_names or _is_mapfile_callback_argv(unwrapped, state):
        return True
    if ("$" in cmd or "`" in cmd) and any(k in state.env for k in TRACKED_ENV):
        return True
    return False


def _collect_functions(tokens):
    """Return function names defined in command position within `tokens`
    (`name(){ ... }` or `function name`)."""
    functions = set()
    at_cmd = True
    in_time = False
    for i, tok in enumerate(tokens):
        if isinstance(tok, _Op):
            at_cmd = True
            in_time = False
            continue
        if in_time and tok in ("-p", "--"):
            if tok == "--":
                in_time = False
            continue
        in_time = False
        if not at_cmd:
            continue
        if tok == "time":
            in_time = True
            continue
        if tok in _CMD_POS_WORDS:
            continue
        if tok == "function":
            if i + 1 < len(tokens) and not isinstance(tokens[i + 1], _Op) and tokens[i + 1]:
                functions.add(tokens[i + 1])
            at_cmd = False
            continue
        if _is_valid_func_name(tok) and tokens[i + 1 : i + 3] == [_Op("("), _Op(")")]:
            functions.add(tok)
        at_cmd = False
    return functions


def _void_tracked(state):
    """Null tracked `state.vars` and mark present `TRACKED_ENV` entries `"$"`."""
    for k in state.vars:
        state.vars[k] = None
    for k in state.env:
        if k in TRACKED_ENV:
            state.env[k] = "$"


def _resolve_func_env(name, func_env, func_calls=None):
    """Return the transitive set of `TRACKED_ENV` keys written by `name` or
    any function it calls (cycle-safe)."""
    if not func_env:
        return set()
    out = set()
    seen = set()
    stack = [name]
    while stack:
        cur = stack.pop()
        if cur in seen:
            continue
        seen.add(cur)
        if cur in func_env:
            out.update(func_env[cur])
        if func_calls and cur in func_calls:
            stack.extend(func_calls[cur] - seen)
    return out


def _scan_env_writes(argvs, void_names, _depth=0, func_env=None, func_calls=None):
    """Return `(has_void, has_dyn_cmd, exported_keys, unset_keys)` for `argvs`."""
    has_void = False
    has_dyn_cmd = False
    exported_keys = set()
    unset_keys = set()
    for argv in argvs:
        unwrapped, info = unwrap_runners(argv)
        if not unwrapped or not (set(info["runners"]) <= _BUILTIN_RUNNERS):
            continue
        name = unwrapped[0]
        if name in void_names:
            has_void = True
            if func_env:
                exported_keys.update(_resolve_func_env(name, func_env, func_calls))
            if name in _VOIDING_NAMES and _depth == 0:
                for inner in wrapped_command_strings(shlex.join(argv)):
                    inner_argvs = [
                        a for p in _pipelines(_tokens(inner)) for a in p
                    ]
                    _, _, i_exp, i_unset = _scan_env_writes(
                        inner_argvs, void_names, _depth=1, func_env=func_env, func_calls=func_calls
                    )
                    exported_keys.update(i_exp)
                    unset_keys.update(i_unset)
        elif _is_mapfile_callback_argv(unwrapped):
            has_void = True
        elif name in ("export", "declare", "typeset"):
            is_decl = name in ("declare", "typeset")
            exporting = not is_decl
            unexport = False
            skip = False
            args = strip_redirections(unwrapped[1:])
            i = 0
            while i < len(args) and args[i][:1] in ("-", "+") and len(args[i]) > 1:
                opt = args[i]
                i += 1
                if opt == "--":
                    break
                letters = opt[1:]
                if "f" in letters or (is_decl and ("F" in letters or "p" in letters)):
                    skip = True
                    break
                if opt.startswith("+"):
                    if is_decl and "x" in letters:
                        unexport = True
                elif is_decl:
                    if "x" in letters:
                        exporting = True
                elif "n" in letters:
                    unexport = True
            if skip:
                continue
            for w in args[i:]:
                k = w.partition("=")[0]
                if k not in TRACKED_ENV:
                    continue
                if unexport:
                    unset_keys.add(k)
                elif exporting:
                    exported_keys.add(k)
        elif name == "unset":
            args = strip_redirections(unwrapped[1:])
            i = 0
            skip = False
            while i < len(args) and args[i].startswith("-") and len(args[i]) > 1:
                opt = args[i]
                i += 1
                if opt == "--":
                    break
                if "f" in opt[1:]:
                    skip = True
                    break
            if skip:
                continue
            for w in args[i:]:
                if w in TRACKED_ENV:
                    unset_keys.add(w)
        elif "$" in name or "`" in name:
            has_dyn_cmd = True
            if func_env:
                # Adding every `func_env` key on a dynamic command is a deliberate fail-closed choice.
                for keys in func_env.values():
                    exported_keys.update(keys)
    return has_void, has_dyn_cmd, exported_keys, unset_keys


def _apply_loop_entry(
    body,
    worlds,
    S,
    F,
    list_entry,
    void_names,
    skip_names=frozenset(),
    scan_body=None,
    func_env=None,
    func_calls=None,
    *,
    track_vars,
    var_ref_re,
    state_factory,
):
    """One loop entry's state work, shared by the while/until and for/select
    branches: the env-writes scan (void/dyn/export/unset) and the rebind scan
    over the body's commands, applied to every loop-entry state. `eff_body` is
    `body` when `scan_body` is None, or `scan_body` when provided (a for/select
    site slices its header words off — the header runs before every iteration,
    so its expansions are not body uses, and for positional-less `for NAME do`
    slicing off `NAME do` ensures env writes in the first body command are not
    glued behind `NAME`); both the env-writes scan and `scan_loop_rebinds` run
    over `eff_body`. `skip_names` are the header-bound names that never enter
    `rebinds` (the header re-binds them every iteration, so a body assignment
    to them never reaches the next iteration's use). The env-scan input drops
    the retained compound keywords (for/select/done) at a command position: the
    retained form glues a nested loop's header onto its first body command,
    which would hide that command's env writes. The rebind scanner lives in
    lib/loop_rebinds.py; only unconditional in-body assignments count — an
    `&&`/`||` arm, a subshell, an `if` branch or a function-definition body
    must not hide a later real rebind behind it."""
    # The retained body form keeps nested compound keywords (for/select/done)
    # whose header `;` the scan skipped — at a command position the env scan
    # would read the keyword as the first word of its glued command (`for do
    # export K=v` is one argv) and miss the env write behind it. Drop them at
    # a command position only: the body start, after an operator, or after a
    # frame word — `_CMD_POSITION_WORDS` is the same set `_loop_body_tokens`'
    # `head` rule keeps command position across, so a `{`-adjacent `for`
    # still reads at command position and is dropped, while a mid-argv `do`
    # is data like any word. The rebind scan keeps `eff_body` untouched.
    eff_body = body if scan_body is None else scan_body
    scan_tokens = []
    at_cmd_pos = True
    func_name_pending = False
    for t in eff_body:
        if isinstance(t, _Op):
            at_cmd_pos = True  # an operator opens the next command position
            func_name_pending = False
            scan_tokens.append(t)
            continue
        if func_name_pending:
            func_name_pending = False
            scan_tokens.append(t)
            continue
        if at_cmd_pos and t == "function":
            func_name_pending = True
            scan_tokens.append(t)
            continue
        if t in _CMD_POSITION_WORDS:
            scan_tokens.append(t)  # a frame word keeps the command position
            continue
        if at_cmd_pos and t in ("for", "select", "done"):
            continue  # the retained compound keyword: drop from the env-scan input
        at_cmd_pos = False
        scan_tokens.append(t)
    argvs = [a for p in _pipelines(scan_tokens) for a in p]
    has_void, has_dyn, exp_k, unset_k = _scan_env_writes(
        argvs, void_names, func_env=func_env, func_calls=func_calls
    )
    if has_void or has_dyn or exp_k or unset_k:
        for st in worlds + S + F + list_entry:
            if has_void or (
                has_dyn and any(k in st.env for k in TRACKED_ENV)
            ):
                _void_tracked(st)
            for k in exp_k:
                st.env[k] = "$"
            for k in unset_k:
                if k in st.env:
                    st.env[k] = "$"
    rebinds = scan_loop_rebinds(
        eff_body,
        skip_names,
        track_vars=track_vars,
        var_ref_re=var_ref_re,
        builtin_runners=_BUILTIN_RUNNERS,
        state_factory=state_factory,
        is_eval_like=_is_mapfile_callback_argv,
    )
    # Nulling not-taken and zero-iteration worlds (worlds + S + F + list_entry) is a deliberate fail-closed over-count.
    if rebinds:
        for st in worlds + S + F + list_entry:
            for k in rebinds:
                st.vars[k] = None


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


def _next_after_redirs(piece, idx, op):
    """First token after redirections following `piece[idx]`, or `op`."""
    j = idx + 1
    while j < len(piece) and not isinstance(piece[j], _Op):
        w = piece[j]
        if _REDIRECT_OPERATOR.match(w) or (_REDIRECT_WORD.match(w) and w.endswith((">&", "<&"))):
            j += 2 if j + 1 < len(piece) and not isinstance(piece[j + 1], _Op) else 1
        elif _REDIRECT_WORD.match(w):
            j += 1
        else:
            break
    return piece[j] if j < len(piece) else op
