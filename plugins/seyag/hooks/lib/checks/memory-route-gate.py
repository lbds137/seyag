"""memory-route-gate check module (TASK-73).

Blocks Write calls and Bash writes (redirections including <>, tee, cp, mv,
install, touch) that create a new `.md` file (other than `MEMORY.md`) directly
inside a Claude memory directory without a YAML frontmatter `why-memory:` line
of 3+ words. Renaming an existing memory `.md` file with `mv` is exempted.
Fail-open on malformed JSON, non-dict payloads, unresolved targets, or errors.
"""

import json
import os
import posixpath
import re
import stat

import json_fields
from bash_content_walk import (
    ASSIGN_RE,
    MAX_WRAPPER_DEPTH,
    SHELL_RUNNERS,
    SKIP_KEYWORDS,
    Word,
    eval_echo_pairs,
    eval_printf_pairs,
    extract_redirs,
    is_unq,
    lhs_var,
    parse_copy_cmd,
    quote_for_wrap,
    resolve_word,
    rich_tokens,
    split_assignments,
)
from shell_quotes import (
    _Op,
    _PIPE_OPS,
    _pipelines,
    substitution_span_offsets,
    unwrap_runners,
    wrapped_command_strings,
)
from shell_state import State, apply_dir_builtin, effective_state, expand_vars
from written_files import _HEREDOC_WORD_RE, rename_heredocs

allow = (0, "", "")
_DELETED = object()
_UNRESOLVED_SENTINEL = "\x00UNRESOLVED\x00"
_MAX_READ_BYTES = 65536
_WHY_MEMORY_RE = re.compile(r"^\s*why-memory:\s*(.*)$")
_BASH_PREFILTER_RE = re.compile(r">|\b(?:tee|cp|mv|install|touch)\b")
_HEREDOC_ESC_RE = re.compile(r"\\([$`\\\n])")
_HEREDOC_DYN_RE = re.compile(
    r"`[^`]*`|\$\([^)]*\)|\$\{[^}]*\}|\$(?:[A-Za-z_][A-Za-z0-9_]*|[0-9@*#?$!-]|\(|\{)|`"
)
_BUILTIN_NAMES = frozenset(
    {"cd", "pushd", "popd", "export", "declare", "typeset", "local", "unset"}
)
_FLOCK_VALUE_LONG = frozenset({"--timeout", "--wait", "--conflict-exit-code"})
_FLOCK_VALUE_SHORT_RE = re.compile(r"^-[^wE]*[wE]$")
_FLOCK_CMD_SHORT_RE = re.compile(r"^-[A-Za-z]*c$")


def _norm(path):
    return os.path.realpath(os.path.abspath(path)).rstrip("/") or "/"


def _resolve_abs(path, cwd):
    if not path:
        return ""
    if path.startswith("/"):
        return posixpath.normpath(path)
    return posixpath.normpath(posixpath.join(cwd or os.getcwd(), path))


def _resolve_word(word, state):
    return resolve_word(word, state, require_home=True)


def _memory_dir_ctx(cwd):
    home = os.environ.get("HOME", "")
    conf = os.environ.get("CLAUDE_CONFIG_DIR") or (os.path.join(home, ".claude") if home else "")
    cands = [
        os.path.join(cwd, ".claude", "settings.local.json"),
        os.path.join(cwd, ".claude", "settings.json"),
    ]
    if conf:
        cands.append(os.path.join(conf, "settings.json"))
    auto_raw = ""
    for path in cands:
        try:
            with open(path, "r", encoding="utf-8") as fh:
                data = json.loads(fh.read())
        except (OSError, ValueError, RecursionError):
            continue
        if (
            isinstance(data, dict)
            and isinstance(data.get("autoMemoryDirectory"), str)
            and data["autoMemoryDirectory"]
        ):
            auto_raw = data["autoMemoryDirectory"]
            break
    if auto_raw == "~":
        auto_raw = home
    elif auto_raw.startswith("~/"):
        auto_raw = os.path.join(home, auto_raw[2:]) if home else ""
    auto_dir = _norm(auto_raw) if auto_raw.startswith("/") else ""
    proj_dir = _norm(os.path.join(conf, "projects")) if conf else ""
    return auto_dir, proj_dir


def _is_in_memory_dir(abs_path, auto_dir, proj_dir):
    parent = _norm(os.path.dirname(abs_path))
    if auto_dir and parent == auto_dir:
        return True
    if proj_dir:
        prefix = "/" if proj_dir == "/" else proj_dir + "/"
        if parent.startswith(prefix) and parent.endswith("/memory"):
            seg = parent[len(prefix) : -len("/memory")]
            return bool(seg) and "/" not in seg
    return False


def _path_exists(abs_path, vfiles):
    key = _norm(abs_path)
    if key in vfiles:
        return vfiles[key] is not _DELETED
    return os.path.exists(abs_path)


def _is_new_memory_file(abs_path, auto_dir, proj_dir, vfiles):
    base = os.path.basename(abs_path) if abs_path else ""
    if not base.endswith(".md") or base == "MEMORY.md":
        return False
    if _path_exists(abs_path, vfiles):
        return False
    return _is_in_memory_dir(abs_path, auto_dir, proj_dir)


def _is_existing_memory_file(abs_path, auto_dir, proj_dir, vfiles):
    base = os.path.basename(abs_path) if abs_path else ""
    if not base.endswith(".md") or base == "MEMORY.md":
        return False
    if not _is_in_memory_dir(abs_path, auto_dir, proj_dir):
        return False
    return _path_exists(abs_path, vfiles)


def _has_valid_why_memory(content):
    if content is None:
        return False
    nl = content.find("\n")
    if nl == -1 or content[:nl].rstrip("\r") != "---":
        return False
    pos = nl + 1
    n = len(content)
    valid = False
    while pos < n:
        nl = content.find("\n", pos)
        if nl == -1:
            line = content[pos:].rstrip("\r")
            pos = n
        else:
            line = content[pos:nl].rstrip("\r")
            pos = nl + 1
        if line == "---":
            return valid
        if not valid:
            m = _WHY_MEMORY_RE.match(line)
            if m and _UNRESOLVED_SENTINEL not in m.group(1):
                val = m.group(1).strip()
                if len(val) >= 2 and val[0] == val[-1] and val[0] in ('"', "'"):
                    val = val[1:-1]
                valid = len(val.split()) >= 3
    return False


def _banner(path):
    return (
        f"MEMORY ROUTE GATE: new memory file {path} has no frontmatter `why-memory:` line of three or more words.\n"
        "Memory is the last resort; route the fact where it loads when needed:\n"
        '  - "always do X" for every session -> a plugin or user rule; for one project -> that project\'s rule\n'
        "  - a multi-step procedure -> a skill step\n"
        "  - a fact someone looks up on purpose -> a doc (env doc, project CLAUDE.md, README)\n"
        "  - session state or a handoff -> the session's own status/role file\n"
        "  - per-person context, a preference that doesn't generalize, a pointer to an external resource -> memory\n"
        "If memory is right, add to the frontmatter one line saying why none of the others fits:\n"
        "  why-memory: <at least three words>\n"
        "(seyag core rules § Fix recurring failures structurally; doc-audit skill's verdict table.)\n"
    )


def _read_virtual_text(path, vfiles):
    key = _norm(path)
    if key in vfiles:
        return None if vfiles[key] is _DELETED else vfiles[key]
    try:
        if stat.S_ISREG(os.stat(path).st_mode):
            with open(path, "rb") as fh:
                return fh.read(_MAX_READ_BYTES).decode("utf-8", "replace")
    except OSError:
        pass
    return None


def _judge_write(abs_path, content, auto_dir, proj_dir, vfiles, append=False):
    key = _norm(abs_path)
    if append and _path_exists(abs_path, vfiles):
        before = _read_virtual_text(abs_path, vfiles)
        if before is not None and content is not None:
            vfiles[key] = before + content
        else:
            vfiles[key] = None
        return None
    if _is_new_memory_file(abs_path, auto_dir, proj_dir, vfiles):
        if not _has_valid_why_memory(content):
            return _banner(abs_path)
    vfiles[key] = content
    return None


def _pick_sentinel(text, tag):
    tok = f"\x00{tag}\x00"
    n = 0
    while tok in text:
        n += 1
        tok = f"\x00{tag}_{n}\x00"
    return tok


def _expand_unquoted_heredoc(bstr, st):
    p_dollar = _pick_sentinel(bstr, "ESC_DOLLAR")
    p_tick = _pick_sentinel(bstr, "ESC_TICK")
    p_bs = _pick_sentinel(bstr, "ESC_BS")

    def repl(match):
        ch = match.group(1)
        if ch == "$":
            return p_dollar
        if ch == "`":
            return p_tick
        if ch == "\\":
            return p_bs
        return ""

    protected = _HEREDOC_ESC_RE.sub(repl, bstr)
    expanded = expand_vars(protected, st)
    marked = _HEREDOC_DYN_RE.sub(_UNRESOLVED_SENTINEL, expanded)
    return marked.replace(p_dollar, "$").replace(p_tick, "`").replace(p_bs, "\\")


def _read_cat(pairs, stdin_text, cwd, vfiles):
    files = []
    skip = False
    for val, ok in pairs:
        if not skip and ok and val == "--":
            skip = True
            continue
        if not skip and ok and val.startswith("-") and val != "-":
            continue
        files.append((val, ok))
    if not files:
        return stdin_text
    parts = []
    total = 0
    for val, ok in files:
        if not ok:
            return None
        if val == "-":
            chunk = stdin_text
        else:
            chunk = _read_virtual_text(_resolve_abs(val, cwd), vfiles)
        if chunk is None:
            return None
        parts.append(chunk)
        total += len(chunk)
        if total >= _MAX_READ_BYTES:
            break
    return "".join(parts)


def _eval_writer(prog, pairs, stdin_text, cwd, auto_dir, proj_dir, vfiles):
    if prog == "tee":
        append_mode = False
        targets = []
        done = False
        for val, ok in pairs:
            if not done and ok and val == "--":
                done = True
                continue
            if not done and ok and val == "--append":
                append_mode = True
                continue
            if not done and ok and val.startswith("--"):
                continue
            if not done and ok and val.startswith("-") and val != "-":
                if "a" in val[1:]:
                    append_mode = True
                continue
            targets.append((val, ok))
        for tval, tok in targets:
            if tok and tval != "-":
                msg = _judge_write(
                    _resolve_abs(tval, cwd),
                    stdin_text,
                    auto_dir,
                    proj_dir,
                    vfiles,
                    append=append_mode,
                )
                if msg:
                    return True, stdin_text, msg
        return True, stdin_text, None

    if prog == "touch":
        no_create = False
        targets = []
        done = False
        j = 0
        while j < len(pairs):
            val, ok = pairs[j]
            j += 1
            if done or not ok or val == "-" or not val.startswith("-"):
                targets.append((val, ok))
                continue
            if val == "--":
                done = True
                continue
            if val == "--no-create":
                no_create = True
                continue
            if val in ("--date", "--reference", "--time"):
                j += 1
                continue
            if val.startswith("--"):
                continue
            for k in range(1, len(val)):
                ch = val[k]
                if ch == "c":
                    no_create = True
                elif ch in "drt":
                    if not val[k + 1 :]:
                        j += 1
                    break
        if not no_create:
            for tval, tok in targets:
                if tok and tval != "-":
                    msg = _judge_write(
                        _resolve_abs(tval, cwd),
                        "",
                        auto_dir,
                        proj_dir,
                        vfiles,
                        append=True,
                    )
                    if msg:
                        return True, None, msg
        return True, None, None

    if prog in ("cp", "mv", "install"):
        for (sval, sok), (dval, dok), is_dir, no_tdir in parse_copy_cmd(prog, pairs):
            abs_s = _resolve_abs(sval, cwd) if sok else ""
            if prog == "mv" and sok and _is_existing_memory_file(abs_s, auto_dir, proj_dir, vfiles):
                moved_text = _read_virtual_text(abs_s, vfiles)
                if dok:
                    abs_d = _resolve_abs(dval, cwd)
                    if is_dir or ((not no_tdir) and os.path.isdir(abs_d)):
                        abs_d = posixpath.normpath(
                            posixpath.join(abs_d, os.path.basename(sval))
                        )
                    if _norm(abs_s) != _norm(abs_d):
                        vfiles[_norm(abs_d)] = moved_text
                        vfiles[_norm(abs_s)] = _DELETED
                else:
                    vfiles[_norm(abs_s)] = _DELETED
                continue
            if dok:
                abs_d = _resolve_abs(dval, cwd)
                if is_dir or ((not no_tdir) and os.path.isdir(abs_d)):
                    if not sok:
                        continue
                    abs_d = posixpath.normpath(
                        posixpath.join(abs_d, os.path.basename(sval))
                    )
                content = _read_virtual_text(abs_s, vfiles) if sok else None
                msg = _judge_write(abs_d, content, auto_dir, proj_dir, vfiles)
                if msg:
                    return True, None, msg
                if prog == "mv" and sok and _norm(abs_s) != _norm(abs_d):
                    vfiles[_norm(abs_s)] = _DELETED
            elif prog == "mv" and sok:
                vfiles[_norm(abs_s)] = _DELETED
        return True, None, None

    return False, None, None


def _judge_redirs(redirs, out_s, err_s, st, auto_dir, proj_dir, vfiles):
    has_out = False
    for fd, op, tgt in redirs:
        if op not in (">", ">>", "&>", "&>>", "<>") or tgt is None:
            continue
        if fd in ("", "1", "&") or op in ("&>", "&>>"):
            has_out = True
        tval, tok = _resolve_word(tgt, st)
        if not tok:
            continue
        if op in ("&>", "&>>") or fd == "&":
            if out_s is not None and err_s == "":
                data = out_s
            else:
                data = None
        elif fd == "2":
            data = err_s
        elif fd in ("", "1"):
            data = out_s
        else:
            data = None
        msg = _judge_write(
            _resolve_abs(tval, st.cwd),
            data,
            auto_dir,
            proj_dir,
            vfiles,
            append=(op in (">>", "&>>", "<>")),
        )
        if msg:
            return msg, has_out
    return None, has_out


def _judge_substs(words, state, auto_dir, proj_dir, vfiles, depth):
    for w in words:
        if not isinstance(w, Word):
            continue
        for kind, raw in w.parts:
            if kind not in ("dyn", "qdyn"):
                continue
            for s_i, e_i, in_sq in substitution_span_offsets(raw):
                if in_sq or e_i is None:
                    continue
                inner = raw[s_i:e_i]
                if not _BASH_PREFILTER_RE.search(inner):
                    continue
                irw, ib = rename_heredocs(inner)
                msg = _judge_bash_text(
                    irw, state.copy(), auto_dir, proj_dir, vfiles, ib, depth + 1
                )
                if msg:
                    return msg
    return None


def _apply_builtin(prog, args_words, st, state):
    if prog in ("cd", "pushd", "popd"):
        res_a = [_resolve_word(w, st) for w in args_words]
        if all(ok for _, ok in res_a):
            apply_dir_builtin([prog] + [v for v, _ in res_a], state)
        elif prog == "cd" and args_words:
            state.cwd = state.payload_cwd
            state.unknown = True
        return
    if prog in ("export", "declare", "typeset", "local"):
        for w in args_words:
            v, ok = _resolve_word(w, st)
            if ok and not v.startswith("-"):
                m = ASSIGN_RE.match(v)
                if m:
                    state.vars[m.group(1)] = m.group(2)
            elif not ok:
                name = lhs_var(w)
                if name:
                    state.vars[name] = None
        return
    if prog == "unset":
        for w in args_words:
            v, ok = _resolve_word(w, st)
            if ok and not v.startswith("-"):
                state.vars.pop(v, None)


def _flock_direct_cmd(argv):
    """Return quoted inner command string for `flock [opts] FILE CMD [ARGS...]`."""
    j = 1
    while j < len(argv) and argv[j].startswith("-") and argv[j] != "-":
        flag = argv[j]
        j += 1
        if flag == "--":
            break
        if flag.startswith("--"):
            takes_value = flag in _FLOCK_VALUE_LONG
        else:
            takes_value = _FLOCK_VALUE_SHORT_RE.match(flag) is not None
        if takes_value:
            j += 1
    rest = argv[j + 1 :]
    if not rest:
        return ""
    head = rest[0]
    if head.startswith("--command=") or head == "--command" or _FLOCK_CMD_SHORT_RE.match(head):
        return ""
    return " ".join(quote_for_wrap(x) for x in rest)


def _judge_bash_text(cmd, state, auto_dir, proj_dir, vfiles, bodies, depth):
    if depth > MAX_WRAPPER_DEPTH:
        return None
    pieces = []
    cur = []
    for tok in rich_tokens(cmd):
        if isinstance(tok, _Op) and tok not in _PIPE_OPS:
            pieces.append(cur)
            cur = []
        else:
            cur.append(tok)
    pieces.append(cur)
    group_stack = []

    def push_grp(out_s):
        if out_s is None:
            group_stack[-1][2] = False
        elif group_stack[-1][2]:
            group_stack[-1][0].append(out_s)

    for piece in pieces:
        if not piece:
            continue
        if is_unq(piece[0], "}") and group_stack:
            g_out, g_err, g_ok = group_stack.pop()
            out_s = "".join(g_out) if g_ok else None
            err_s = "".join(g_err) if g_ok else None
            tail_redirs = extract_redirs(piece[1:])[0] if len(piece) > 1 else ()
            msg, has_out = _judge_redirs(
                tail_redirs, out_s, err_s, state, auto_dir, proj_dir, vfiles
            )
            if msg:
                return msg
            if group_stack and not has_out:
                push_grp(out_s)
            continue

        idx = 0
        is_for_header = False
        while idx < len(piece) and not isinstance(piece[idx], _Op):
            w = piece[idx]
            if is_unq(w, "{"):
                group_stack.append([[], [], True])
            elif is_unq(w, "for") or is_unq(w, "select"):
                is_for_header = True
                if idx + 1 < len(piece) and not isinstance(piece[idx + 1], _Op):
                    in_pos = next(
                        (j for j in range(idx + 2, len(piece)) if is_unq(piece[j], "in")),
                        None,
                    )
                    if in_pos is not None:
                        items = [it for it in piece[in_pos + 1 :] if not isinstance(it, _Op)]
                    else:
                        items = []
                    if is_unq(w, "for") and len(items) == 1:
                        val, ok = _resolve_word(items[0], state)
                        state.vars[str(piece[idx + 1])] = val if ok else None
                    else:
                        state.vars[str(piece[idx + 1])] = None
                break
            elif not any(is_unq(w, kw) for kw in SKIP_KEYWORDS):
                break
            idx += 1

        if is_for_header:
            msg = _judge_substs(piece, state, auto_dir, proj_dir, vfiles, depth)
            if msg:
                return msg
            continue

        tail_piece = piece[idx:]
        if not tail_piece:
            continue

        for pipe in _pipelines(tail_piece):
            piped_text = None
            for si, stage in enumerate(pipe):
                msg = _judge_substs(stage, state, auto_dir, proj_dir, vfiles, depth)
                if msg:
                    return msg
                redirs, cmd_words = extract_redirs(stage)
                assigns, rest = split_assignments(cmd_words, state, require_home=True)
                if not rest and not redirs:
                    state.vars.update(assigns)
                    continue
                unwrapped, info = unwrap_runners(rest)
                st = effective_state(state, info)
                if assigns and unwrapped:
                    st = st.copy()
                    st.vars.update(assigns)

                stdin_text = piped_text
                for _fd, op, tgt in redirs:
                    if op in ("<<", "<<-"):
                        m = _HEREDOC_WORD_RE.match(str(tgt)) if tgt is not None else None
                        if m and m.group(1) in bodies:
                            lit, bstr = bodies[m.group(1)]
                            if lit:
                                stdin_text = bstr
                            else:
                                stdin_text = _expand_unquoted_heredoc(bstr, st)
                        else:
                            stdin_text = None
                    elif op == "<<<":
                        if tgt is not None:
                            wval, wok = _resolve_word(tgt, st)
                            stdin_text = (wval + "\n") if wok else None
                        else:
                            stdin_text = None
                    elif op == "<":
                        if tgt is not None:
                            wval, wok = _resolve_word(tgt, st)
                            stdin_text = (
                                _read_virtual_text(_resolve_abs(wval, st.cwd), vfiles)
                                if wok
                                else None
                            )
                        else:
                            stdin_text = None

                if unwrapped:
                    prog_val, prog_ok = _resolve_word(unwrapped[0], st)
                    prog = os.path.basename(prog_val) if prog_ok else ""
                    args_words = unwrapped[1:]
                else:
                    prog_val, prog_ok = "", True
                    prog = ""
                    args_words = []

                if prog_ok and prog in _BUILTIN_NAMES:
                    msg, has_out = _judge_redirs(
                        redirs, "", "", st, auto_dir, proj_dir, vfiles
                    )
                    if msg:
                        return msg
                    if si == len(pipe) - 1 and group_stack and not has_out:
                        push_grp("")
                    _apply_builtin(prog, args_words, st, state)
                    piped_text = ""
                    continue

                pairs = [_resolve_word(w, st) for w in args_words]
                out_s = None
                err_s = None

                if prog_ok and (prog in SHELL_RUNNERS or prog in ("eval", "flock")):
                    wrapped = [prog_val] + [
                        v if ok else str(w) for w, (v, ok) in zip(args_words, pairs)
                    ]
                    qcmd = " ".join(quote_for_wrap(x) for x in wrapped)
                    inners = list(wrapped_command_strings(qcmd))
                    if prog == "flock" and not inners:
                        direct = _flock_direct_cmd(wrapped)
                        if direct:
                            inners.append(direct)
                    for inner in inners:
                        if _BASH_PREFILTER_RE.search(inner):
                            irw, ib = rename_heredocs(inner)
                            inner_state = state if prog == "eval" else st.copy()
                            msg = _judge_bash_text(
                                irw, inner_state, auto_dir, proj_dir, vfiles, ib, depth + 1
                            )
                            if msg:
                                return msg
                elif not unwrapped or (prog_ok and prog in (":", "true", "false")):
                    out_s = ""
                    err_s = ""
                elif prog_ok and prog == "echo":
                    res = eval_echo_pairs(pairs, unresolved_sentinel=_UNRESOLVED_SENTINEL)
                    if res is not None:
                        out_s = res
                        err_s = ""
                elif prog_ok and prog == "printf":
                    res = eval_printf_pairs(pairs, _MAX_READ_BYTES, _UNRESOLVED_SENTINEL)
                    if res is not None:
                        out_s = res
                        err_s = ""
                elif prog_ok and prog == "cat":
                    out_s = _read_cat(pairs, stdin_text, st.cwd, vfiles)
                    err_s = "" if out_s is not None else None
                elif prog_ok:
                    _, out_s, msg = _eval_writer(
                        prog, pairs, stdin_text, st.cwd, auto_dir, proj_dir, vfiles
                    )
                    if msg:
                        return msg
                    err_s = "" if out_s is not None else None

                msg, has_out = _judge_redirs(
                    redirs, out_s, err_s, st, auto_dir, proj_dir, vfiles
                )
                if msg:
                    return msg
                if si == len(pipe) - 1 and group_stack and not has_out:
                    push_grp(out_s)
                piped_text = out_s
    return None


def _check_bash(tin, cwd):
    cmd = json_fields.s(tin.get("command"))
    if not cmd or not _BASH_PREFILTER_RE.search(cmd):
        return allow
    auto_dir, proj_dir = _memory_dir_ctx(cwd)
    if not auto_dir and not proj_dir:
        return allow
    rewritten, bodies = rename_heredocs(cmd)
    msg = _judge_bash_text(rewritten, State(cwd, {}, cwd), auto_dir, proj_dir, {}, bodies, 0)
    return (2, "", msg) if msg else allow


def check(payload_text):
    try:
        try:
            payload = json.loads(payload_text)
        except (ValueError, RecursionError):
            return allow
        if not isinstance(payload, dict):
            return allow
        payload = json_fields.normalize_surrogates(payload)
        tin = payload.get("tool_input")
        if tin is not None and not isinstance(tin, dict):
            return allow
        tin = tin or {}
        tool_name = json_fields.s(payload.get("tool_name"))
        cwd = json_fields.s(payload.get("cwd")) or os.getcwd()
        if tool_name == "Bash":
            return _check_bash(tin, cwd)
        if tool_name != "Write":
            return allow
        file_path = json_fields.s(tin.get("file_path"))
        if not file_path:
            return allow
        auto_dir, proj_dir = _memory_dir_ctx(cwd)
        if not auto_dir and not proj_dir:
            return allow
        abs_path = _resolve_abs(file_path, cwd)
        if not abs_path or not _is_new_memory_file(abs_path, auto_dir, proj_dir, {}):
            return allow
        content = tin.get("content") if isinstance(tin.get("content"), str) else ""
        if _has_valid_why_memory(content):
            return allow
        return (2, "", _banner(abs_path))
    except Exception:
        return allow
