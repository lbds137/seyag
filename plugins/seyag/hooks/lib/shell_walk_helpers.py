"""Stateless walk helpers extracted from shell_state.py to keep shell_state.py
under its file-size ceiling.

This module imports only stdlib (`re`, `shlex`), `shell_quotes`, and
`loop_rebinds` — never `shell_state` — so there are zero circular imports
(parallel to `loop_rebinds.py`). Callers pass `track_vars`, `var_ref_re`, and
`state_factory` as keyword-only parameters where needed (`_apply_loop_entry`).
`shell_state.py` re-exports every symbol defined here for compatibility.
"""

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
    return (
        bool(tok)
        and tok not in _FUNC_SKIP_WORDS
        and "=" not in tok
        and not tok.endswith("$")
        and not (_REDIRECT_OPERATOR.match(tok) or _REDIRECT_WORD.match(tok))
    )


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
    over the body's commands, applied to every loop-entry state. `body` is
    parsed once and its argvs feed the env scan; `scan_body` is the tokens the
    rebind scan sees (a for/select site slices its header words off — the
    header runs before every iteration, so its expansions are not body uses);
    `skip_names` are the header-bound names that never enter `rebinds` (the
    header re-binds them every iteration, so a body assignment to them never
    reaches the next iteration's use). The env-scan input drops the retained
    compound keywords (for/select/done) at a command position: the retained
    form glues a nested loop's header onto its first body command, which
    would hide that command's env writes. The rebind scanner lives in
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
    # is data like any word. The rebind scan keeps `scan_body` untouched.
    scan_tokens = []
    at_cmd_pos = True
    func_name_pending = False
    for t in body:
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
        body if scan_body is None else scan_body,
        skip_names,
        track_vars=track_vars,
        var_ref_re=var_ref_re,
        builtin_runners=_BUILTIN_RUNNERS,
        state_factory=state_factory,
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
