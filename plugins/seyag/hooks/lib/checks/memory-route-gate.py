"""memory-route-gate check module (TASK-73).

Blocks Write calls and Bash writes (redirections, tee, cp, mv, install) that
create a new `.md` file (other than `MEMORY.md`) directly inside a Claude
memory directory without a YAML frontmatter `why-memory:` line of 3+ words.
Fail-open on malformed JSON, non-dict payloads, unresolved targets, or errors.
"""

import json, os, posixpath, re, stat

import json_fields
from shell_quotes import (
    _Op, _PIPE_OPS, _pipelines, _scan, masked_view, strip_heredoc_bodies,
    substitution_span_offsets, unwrap_runners, wrapped_command_strings,
)
from shell_state import State, apply_dir_builtin, effective_state, expand_home, expand_vars
from written_files import _HEREDOC_WORD_RE, rename_heredocs

allow = (0, "", "")
_DELETED = object()
_UNRESOLVED_SENTINEL = "\x00UNRESOLVED\x00"
_MAX_READ_BYTES = 65536
_MAX_WRAPPER_DEPTH = 6
_WHY_MEMORY_RE, _BASH_PREFILTER_RE = re.compile(r"^\s*why-memory:\s*(.*)$"), re.compile(r">|\b(?:tee|cp|mv|install)\b")
_VAR_NAME_RE, _ASSIGN_RE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*"), re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$", re.S)
_UNRESOLVED_DOLLAR_RE, _BRACE_RE = re.compile(r"\$(?:[A-Za-z0-9_@*#?$!-]|\{|\()"), re.compile(r"\{[^{}]*(?:,|\.\.)[^{}]*\}")
_FD_DUP_RE, _REDIR_PREFIX_RE = re.compile(r"^(?:\d+|-|\d+-)$"), re.compile(r"^(\d*|&)(<<<|<<-?|<>|>>|>&|&>>?|&>|<|>)(.*)$")
_HEREDOC_ESC_RE = re.compile(r"\\[\$`\\\n]")
_HEREDOC_DYN_RE = re.compile(r"`[^`]*`|\$\([^)]*\)|\$\{[^}]*\}|\$(?:[A-Za-z_][A-Za-z0-9_]*|[0-9@*#?$!-]|\(|\{)|`")
_ESC_RE = re.compile(r"\\(?:([abefnrtv\\c])|x([0-9a-fA-F]{1,2})|([0-7]{1,3})|(.))", re.S)
_PRINTF_TOK_RE = re.compile(r"\\(?:[abefnrtv\\c]|x[0-9a-fA-F]{1,2}|[0-7]{1,3}|.)|\\|%[%sb]|%|[^%\\]+", re.S)
_GLOB_CHARS, _SHELL_RUNNERS = frozenset("*?["), frozenset({"bash", "sh", "zsh", "dash", "ksh"})
_SKIP_KEYWORDS, _WORD_SEPS = frozenset({"!", "then", "do", "else", "elif", "if", "while", "until"}), frozenset(";\n|&()")
_SIMPLE_ESCAPES = {"a": 7, "b": 8, "e": 27, "E": 27, "f": 12, "n": 10, "r": 13, "t": 9, "v": 11, "\\": 92}


class _Word(str):
    __slots__ = ("parts",)

    def __new__(cls, text, parts):
        merged = []
        for kind, val in parts:
            if kind == "unq" and merged and merged[-1][0] == "unq":
                merged[-1] = ("unq", merged[-1][1] + val)
            else:
                merged.append((kind, val))
        obj = super().__new__(cls, text)
        obj.parts = tuple(merged)
        return obj

_norm = lambda path: os.path.realpath(os.path.abspath(path)).rstrip("/") or "/"
_resolve_abs = lambda path, cwd: "" if not path else posixpath.normpath(path if path.startswith("/") else posixpath.join(cwd or os.getcwd(), path))
_is_unq = lambda word, text: isinstance(word, _Word) and word == text and all(k == "unq" for k, _ in word.parts)

def _lhs_var(word):
    lead = word.parts[0][1] if (isinstance(word, _Word) and word.parts and word.parts[0][0] == "unq") else ""
    lhs = lead.split("=", 1)[0] if "=" in lead else ""
    return lhs if _VAR_NAME_RE.fullmatch(lhs) else ""

def _memory_dir_ctx(cwd):
    home = os.environ.get("HOME", "")
    conf = os.environ.get("CLAUDE_CONFIG_DIR") or (os.path.join(home, ".claude") if home else "")
    cands = [os.path.join(cwd, ".claude", "settings.local.json"), os.path.join(cwd, ".claude", "settings.json")]
    if conf:
        cands.append(os.path.join(conf, "settings.json"))
    auto_raw = ""
    for path in cands:
        try:
            with open(path, "r", encoding="utf-8") as fh:
                data = json.loads(fh.read())
        except (OSError, ValueError, RecursionError):
            continue
        if isinstance(data, dict) and isinstance(data.get("autoMemoryDirectory"), str) and data["autoMemoryDirectory"]:
            auto_raw = data["autoMemoryDirectory"]
            break
    if auto_raw == "~":
        auto_raw = home
    elif auto_raw.startswith("~/"):
        auto_raw = os.path.join(home, auto_raw[2:]) if home else ""
    return (_norm(auto_raw) if auto_raw.startswith("/") else ""), (_norm(os.path.join(conf, "projects")) if conf else "")

def _is_new_memory_file(abs_path, auto_dir, proj_dir, vfiles):
    base = os.path.basename(abs_path) if abs_path else ""
    if not base.endswith(".md") or base == "MEMORY.md":
        return False
    key = _norm(abs_path)
    if (vfiles[key] is not _DELETED) if key in vfiles else os.path.lexists(abs_path):
        return False
    parent = _norm(os.path.dirname(abs_path))
    if auto_dir and parent == auto_dir:
        return True
    if proj_dir:
        prefix = "/" if proj_dir == "/" else proj_dir + "/"
        if parent.startswith(prefix) and parent.endswith("/memory"):
            seg = parent[len(prefix):-len("/memory")]
            return bool(seg) and "/" not in seg
    return False

def _has_valid_why_memory(content):
    nl = content.find("\n") if content is not None else -1
    if nl == -1 or content[:nl].rstrip("\r") != "---":
        return False
    pos, n, valid = nl + 1, len(content), False
    while pos < n:
        nl = content.find("\n", pos)
        line, pos = (content[pos:].rstrip("\r"), n) if nl == -1 else (content[pos:nl].rstrip("\r"), nl + 1)
        if line == "---":
            return valid
        m = None if valid else _WHY_MEMORY_RE.match(line)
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
    if append and ((vfiles[key] is not _DELETED) if key in vfiles else os.path.lexists(abs_path)):
        before = _read_virtual_text(abs_path, vfiles)
        vfiles[key] = (before + content) if (before is not None and content is not None) else None
        return None
    if _is_new_memory_file(abs_path, auto_dir, proj_dir, vfiles) and not _has_valid_why_memory(content):
        return _banner(abs_path)
    vfiles[key] = content
    return None

def _rich_tokens(text):
    cleaned = strip_heredoc_bodies(text)
    if ">|" in cleaned:
        mv, chars = masked_view(cleaned), list(cleaned)
        for i in range(len(mv) - 1):
            if mv[i] == ">" and mv[i + 1] == "|":
                chars[i + 1] = " "
        cleaned = "".join(chars)
    events = list(_scan(cleaned))
    tokens, parts, started, k, n = [], [], False, 0, len(events)
    ch_at = lambda idx: events[idx][1] if 0 <= idx < n and events[idx][0] == "char" else None

    def flush():
        nonlocal started, parts
        if started:
            tokens.append(_Word("".join(p[1] for p in parts), parts)); started, parts = False, []

    while k < n:
        kind, payload, pos, ctx_t = events[k]
        ck = ctx_t[0]
        if kind == "char" and payload == "$" and ch_at(k + 1) == "(":
            started, depth, j = True, 1, k + 2
            while j < n and depth > 0:
                if events[j][0] == "char" and events[j][3][0] in ("subst", "arith_subst", "arith"):
                    depth += 1 if events[j][1] == "(" else (-1 if events[j][1] == ")" else 0)
                j += 1
            parts.append(("dyn", cleaned[pos:events[j - 1][2] + 1] if depth == 0 else cleaned[pos:]))
            k = j; continue
        if kind == "char" and payload == "`":
            started, j = True, k + 1
            while j < n and not (events[j][0] == "char" and events[j][1] == "`" and events[j][3][0] != "backtick"):
                j += 1
            parts.append(("dyn", cleaned[pos:events[j][2] + 1] if j < n else cleaned[pos:]))
            k = j + 1 if j < n else n; continue
        if ck == "backtick":
            started = True; parts.append(("dyn", payload))
        elif kind == "quoted":
            started, opener = True, cleaned[pos:pos + 2]
            pk = "qdyn" if ck in ("dq_subst", "dq_arith_subst") else ("dyn" if payload == "" and k > 0 and events[k - 1][3][0] == "backtick" else ("sq" if opener.startswith("'") or opener == "$'" else "dq"))
            parts.append((pk, payload))
        elif kind in ("escape", "run"):
            started = True; parts.append(("esc" if kind == "escape" else "unq", payload))
        elif kind == "char":
            nxt = ch_at(k + 1)
            if payload in " \t\r":
                flush()
            elif payload in _WORD_SEPS and not (payload == "&" and ((ch_at(k - 1) or "") in ("<", ">") or nxt == ">")):
                flush()
                op = payload + nxt if (payload == "|" and nxt in ("|", "&")) or (payload == "&" and nxt == "&") or (payload == ";" and nxt in (";", "&")) else payload
                k += len(op) - 1; tokens.append(_Op(op))
            else:
                started = True; parts.append(("unq", payload))
        k += 1
    flush()
    return tokens

def _resolve_word(word, state):
    w = word if isinstance(word, _Word) else _Word(word, (("sq", word),))
    out, skel = [], []
    for idx, (kind, val) in enumerate(w.parts):
        if kind in ("dyn", "qdyn"):
            return "", False
        if kind in ("sq", "esc"):
            out.append(val); skel.append("\x01")
        elif kind in ("dq", "unq"):
            if kind == "unq" and idx == 0 and val.startswith("~"):
                if (val != "~" and not val.startswith("~/")) or not os.environ.get("HOME", ""):
                    return "", False
                val = expand_home(val)
            exp = expand_vars(val, state)
            if _UNRESOLVED_DOLLAR_RE.search(exp) or (kind == "unq" and any(c in _GLOB_CHARS for c in val)):
                return "", False
            out.append(exp); skel.append("\x01" if kind == "dq" else val)
        else:
            return "", False
    return ("", False) if _BRACE_RE.search("".join(skel)) else ("".join(out), True)

def _extract_redirs(argv):
    redirs, cmd_words, i, n = [], [], 0, len(argv)
    while i < n:
        w = argv[i] if isinstance(argv[i], _Word) else _Word(argv[i], (("sq", argv[i]),))
        lead = w.parts[0][1] if (w.parts and w.parts[0][0] == "unq") else ""
        m = _REDIR_PREFIX_RE.match(lead) if lead else None
        if m is None:
            cmd_words.append(w); i += 1; continue
        fd, op, rest = m.groups()
        tail = ([("unq", rest)] if rest else []) + list(w.parts[1:])
        if tail:
            tgt, i = _Word("".join(p[1] for p in tail), tail), i + 1
        else:
            nxt = argv[i + 1] if i + 1 < n else None
            tgt, i = (nxt if (nxt is None or isinstance(nxt, _Word)) else _Word(nxt, (("sq", nxt),))), i + (2 if nxt is not None else 1)
        if op == ">&" and fd == "" and tgt is not None and not _FD_DUP_RE.fullmatch(str(tgt)):
            fd, op = "&", "&>"
        redirs.append((fd, op, tgt))
    return redirs, cmd_words

def _decode_c_escapes(s, stop_on_c=False):
    out, pos = bytearray(), 0
    for m in _ESC_RE.finditer(s):
        out.extend(s[pos:m.start()].encode("utf-8", "replace")); pos = m.end()
        g1, g2, g3, g4 = m.groups()
        if g1 == "c" and stop_on_c:
            return out.decode("utf-8", "replace"), True
        if g1 in _SIMPLE_ESCAPES:
            out.append(_SIMPLE_ESCAPES[g1])
        elif g2 is not None:
            out.append(int(g2, 16))
        elif g3 is not None:
            out.append(int(g3, 8) & 0xFF)
        else:
            out.extend(("\\" + (g1 or g4)).encode("utf-8", "replace"))
    out.extend(s[pos:].encode("utf-8", "replace"))
    return out.decode("utf-8", "replace"), False

def _eval_echo(args):
    nl, esc, i = True, False, 0
    while i < len(args) and len(args[i]) >= 2 and args[i][0] == "-" and all(c in "neE" for c in args[i][1:]):
        for c in args[i][1:]:
            nl, esc = (False if c == "n" else nl), ((c == "e") if c in "eE" else esc)
        i += 1
    body = " ".join(args[i:])
    if not esc:
        return body + ("\n" if nl else "")
    text, stopped = _decode_c_escapes(body, True)
    return text if stopped else text + ("\n" if nl else "")

def _eval_printf(pairs):
    if pairs and pairs[0] == ("--", True):
        pairs = pairs[1:]
    if not pairs:
        return ""
    fmt, fmt_ok = pairs[0]
    if not fmt_ok or fmt.startswith("-v"):
        return None
    rest, toks, idx, out, total = pairs[1:], _PRINTF_TOK_RE.findall(fmt), 0, [], 0
    while True:
        start_idx = idx
        for tok in toks:
            if total > _MAX_READ_BYTES:
                return "".join(out)
            if tok == "%":
                return None
            if tok in ("%s", "%b"):
                val, ok = rest[idx] if idx < len(rest) else ("", True)
                idx += 1 if idx < len(rest) else 0
                piece, stopped = (_UNRESOLVED_SENTINEL, False) if not ok else ((val, False) if tok == "%s" else _decode_c_escapes(val, True))
            else:
                piece, stopped = ("%", False) if tok == "%%" else (_decode_c_escapes(tok, True) if tok.startswith("\\") else (tok, False))
            out.append(piece); total += len(piece)
            if stopped:
                return "".join(out)
        if idx >= len(rest) or idx == start_idx:
            return "".join(out)

def _read_cat(pairs, stdin_text, cwd, vfiles):
    files, skip = [], False
    for v, ok in pairs:
        if not skip and ok and v == "--":
            skip = True
        elif not (not skip and ok and v.startswith("-") and v != "-"):
            files.append((v, ok))
    if not files:
        return stdin_text
    parts, total = [], 0
    for v, ok in files:
        chunk = None if not ok else (stdin_text if v == "-" else _read_virtual_text(_resolve_abs(v, cwd), vfiles))
        if chunk is None:
            return None
        parts.append(chunk); total += len(chunk)
        if total >= _MAX_READ_BYTES:
            break
    return "".join(parts)

def _parse_copy_cmd(prog, args):
    tdir, no_tdir, inst_dir, ops, done, j = None, False, False, [], False, 0
    vflags = "Stmog" if prog == "install" else "St"
    while j < len(args):
        val, ok = args[j]; j += 1
        if done or not ok or val == "-" or not val.startswith("-"):
            ops.append((val, ok))
        elif val == "--":
            done = True
        elif val.startswith("--target-directory="):
            tdir = (val.split("=", 1)[1], True)
        elif val == "--target-directory":
            tdir, j = (args[j] if j < len(args) else ("", False)), j + 1
        elif val in ("--no-target-directory", "--directory"):
            no_tdir = no_tdir or val == "--no-target-directory"
            inst_dir = inst_dir or (prog == "install" and val == "--directory")
        elif val == "--suffix" or (prog == "install" and val in ("--mode", "--owner", "--group")):
            j += 1
        elif not val.startswith("--"):
            for k, ch in enumerate(val[1:], 1):
                if ch == "T":
                    no_tdir = True
                elif prog == "install" and ch == "d":
                    inst_dir = True
                elif ch in vflags:
                    v = (val[k + 1:], True) if val[k + 1:] else (args[j] if j < len(args) else ("", False))
                    j += 0 if val[k + 1:] else 1
                    tdir = v if ch == "t" else tdir; break
    if inst_dir:
        return []
    if tdir is not None:
        return [(s, tdir, True, False) for s in ops]
    return [(s, ops[-1], (not no_tdir) and ops[-1][1] and (ops[-1][0].endswith("/") or len(ops) > 2), no_tdir) for s in ops[:-1]] if len(ops) >= 2 else []

def _eval_writer(prog, pairs, stdin_text, cwd, auto_dir, proj_dir, vfiles):
    if prog == "tee":
        append_mode, targets, done = False, [], False
        for v, ok in pairs:
            if not done and ok and v == "--":
                done = True
            elif not done and ok and (v == "--append" or (v.startswith("-") and not v.startswith("--") and v != "-")):
                append_mode = append_mode or (v == "--append" or "a" in v[1:])
            elif not (not done and ok and v.startswith("--")):
                targets.append((v, ok))
        for tval, tok in targets:
            if tok and tval != "-":
                msg = _judge_write(_resolve_abs(tval, cwd), stdin_text, auto_dir, proj_dir, vfiles, append=append_mode)
                if msg:
                    return True, stdin_text, msg
        return True, stdin_text, None
    if prog in ("cp", "mv", "install"):
        for (sval, sok), (dval, dok), is_dir, no_tdir in _parse_copy_cmd(prog, pairs):
            abs_s = _resolve_abs(sval, cwd) if sok else ""
            if dok:
                abs_d = _resolve_abs(dval, cwd)
                if is_dir or ((not no_tdir) and os.path.isdir(abs_d)):
                    if not sok:
                        continue
                    abs_d = posixpath.normpath(posixpath.join(abs_d, os.path.basename(sval)))
                msg = _judge_write(abs_d, _read_virtual_text(abs_s, vfiles) if sok else None, auto_dir, proj_dir, vfiles)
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
        if op not in (">", ">>", "&>", "&>>") or tgt is None:
            continue
        has_out = has_out or fd in ("", "1", "&") or op in ("&>", "&>>")
        tval, tok = _resolve_word(tgt, st)
        if not tok:
            continue
        data = err_s if fd == "2" else (out_s if (fd != "&" and op not in ("&>", "&>>")) else (out_s if (out_s is not None and err_s == "") else None))
        msg = _judge_write(_resolve_abs(tval, st.cwd), data, auto_dir, proj_dir, vfiles, append=(op in (">>", "&>>")))
        if msg:
            return msg, has_out
    return None, has_out

def _judge_substs(words, state, auto_dir, proj_dir, vfiles, depth):
    for w in words:
        for kind, raw in (w.parts if isinstance(w, _Word) else ()):
            if kind in ("dyn", "qdyn"):
                for s_i, e_i, in_sq in substitution_span_offsets(raw):
                    if not in_sq and e_i is not None and _BASH_PREFILTER_RE.search(raw[s_i:e_i]):
                        irw, ib = rename_heredocs(raw[s_i:e_i])
                        msg = _judge_bash_text(irw, state.copy(), auto_dir, proj_dir, vfiles, ib, depth + 1)
                        if msg:
                            return msg
    return None

def _apply_builtin(prog, args_words, st, state):
    if prog in ("cd", "pushd", "popd"):
        res_a = [_resolve_word(w, st) for w in args_words]
        if all(ok for _, ok in res_a):
            apply_dir_builtin([prog] + [v for v, _ in res_a], state)
        elif prog == "cd" and args_words:
            state.cwd, state.unknown = state.payload_cwd, True
    elif prog in ("export", "declare", "typeset", "local"):
        for w in args_words:
            v, ok = _resolve_word(w, st)
            m = _ASSIGN_RE.match(v) if (ok and not v.startswith("-")) else None
            if m:
                state.vars[m.group(1)] = m.group(2)
            elif not ok and _lhs_var(w):
                state.vars[_lhs_var(w)] = None
    elif prog == "unset":
        for w in args_words:
            v, ok = _resolve_word(w, st)
            if ok and not v.startswith("-"):
                state.vars.pop(v, None)
    else:
        return False
    return True

def _judge_bash_text(cmd, state, auto_dir, proj_dir, vfiles, bodies, depth):
    if depth > _MAX_WRAPPER_DEPTH:
        return None
    pieces, cur = [], []
    for tok in _rich_tokens(cmd):
        if isinstance(tok, _Op) and tok not in _PIPE_OPS:
            pieces.append(cur); cur = []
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
        if _is_unq(piece[0], "}") and group_stack:
            g_out, g_err, g_ok = group_stack.pop()
            out_s, err_s = ("".join(g_out) if g_ok else None), ("".join(g_err) if g_ok else None)
            msg, has_out = _judge_redirs(_extract_redirs(piece[1:])[0] if len(piece) > 1 else (), out_s, err_s, state, auto_dir, proj_dir, vfiles)
            if msg:
                return msg
            if group_stack and not has_out:
                push_grp(out_s)
            continue
        idx = 0
        while idx < len(piece) and not isinstance(piece[idx], _Op):
            w = piece[idx]
            if _is_unq(w, "{"):
                group_stack.append([[], [], True])
            elif _is_unq(w, "for") or _is_unq(w, "select"):
                if idx + 1 < len(piece) and not isinstance(piece[idx + 1], _Op):
                    in_pos = next((j for j in range(idx + 2, len(piece)) if _is_unq(piece[j], "in")), None)
                    items = [it for it in piece[in_pos + 1:] if not isinstance(it, _Op)] if in_pos is not None else []
                    val, ok = _resolve_word(items[0], state) if (_is_unq(w, "for") and len(items) == 1) else ("", False)
                    state.vars[str(piece[idx + 1])] = val if ok else None
                break
            elif not any(_is_unq(w, kw) for kw in _SKIP_KEYWORDS):
                break
            idx += 1
        if _is_unq(piece[0], "for") or _is_unq(piece[0], "select"):
            msg = _judge_substs(piece, state, auto_dir, proj_dir, vfiles, depth)
            if msg:
                return msg
            continue
        for pipe in (_pipelines(piece[idx:]) if piece[idx:] else ()):
            piped_text = None
            for si, stage in enumerate(pipe):
                msg = _judge_substs(stage, state, auto_dir, proj_dir, vfiles, depth)
                if msg:
                    return msg
                redirs, cmd_words = _extract_redirs(stage)
                assigns, ai = [], 0
                while ai < len(cmd_words) and _lhs_var(cmd_words[ai]):
                    v, ok = _resolve_word(cmd_words[ai], state)
                    m = _ASSIGN_RE.match(v) if ok else None
                    assigns.append((m.group(1), m.group(2)) if m else (_lhs_var(cmd_words[ai]), None)); ai += 1
                rest = cmd_words[ai:]
                if not rest and not redirs:
                    state.vars.update(assigns); continue
                unwrapped, info = unwrap_runners(rest)
                st = effective_state(state, info)
                if assigns and unwrapped:
                    st = st.copy(); st.vars.update(assigns)
                stdin_text = piped_text
                for _fd, op, tgt in redirs:
                    if op in ("<<", "<<-"):
                        m = _HEREDOC_WORD_RE.match(str(tgt)) if tgt is not None else None
                        lit, bstr = bodies[m.group(1)] if (m and m.group(1) in bodies) else (None, None)
                        stdin_text = None if bstr is None else (bstr if lit else _HEREDOC_DYN_RE.sub(_UNRESOLVED_SENTINEL, expand_vars(_HEREDOC_ESC_RE.sub(_UNRESOLVED_SENTINEL, bstr), st)))
                    elif op in ("<<<", "<"):
                        wval, wok = _resolve_word(tgt, st) if tgt is not None else ("", False)
                        stdin_text = ((wval + "\n") if op == "<<<" else _read_virtual_text(_resolve_abs(wval, st.cwd), vfiles)) if wok else None
                prog_val, prog_ok = _resolve_word(unwrapped[0], st) if unwrapped else ("", True)
                prog, args_words = (os.path.basename(prog_val) if (unwrapped and prog_ok) else ""), (unwrapped[1:] if unwrapped else [])
                if prog_ok and _apply_builtin(prog, args_words, st, state):
                    piped_text = ""; continue
                pairs, out_s, err_s = [_resolve_word(w, st) for w in args_words], None, None
                if prog_ok and (prog in _SHELL_RUNNERS or prog in ("eval", "flock")):
                    wrapped = [prog_val] + [v if ok else str(w) for w, (v, ok) in zip(args_words, pairs)]
                    qcmd = " ".join("''" if not x else (x if all(c.isalnum() or c in "-_./:=@" for c in x) else "'" + x.replace("'", "'\\''") + "'") for x in wrapped)
                    for inner in wrapped_command_strings(qcmd):
                        if _BASH_PREFILTER_RE.search(inner):
                            irw, ib = rename_heredocs(inner)
                            msg = _judge_bash_text(irw, state if prog == "eval" else st.copy(), auto_dir, proj_dir, vfiles, ib, depth + 1)
                            if msg:
                                return msg
                elif not unwrapped or (prog_ok and prog in (":", "true", "false")):
                    out_s, err_s = "", ""
                elif prog_ok and prog == "echo" and all(ok for _, ok in pairs):
                    out_s, err_s = _eval_echo([v for v, _ in pairs]), ""
                elif prog_ok and prog == "printf":
                    res = _eval_printf(pairs)
                    if res is not None:
                        out_s, err_s = res, ""
                elif prog_ok and prog == "cat":
                    out_s = _read_cat(pairs, stdin_text, st.cwd, vfiles)
                    err_s = "" if out_s is not None else None
                elif prog_ok:
                    _, out_s, msg = _eval_writer(prog, pairs, stdin_text, st.cwd, auto_dir, proj_dir, vfiles)
                    if msg:
                        return msg
                    err_s = "" if out_s is not None else None
                msg, has_out = _judge_redirs(redirs, out_s, err_s, st, auto_dir, proj_dir, vfiles)
                if msg:
                    return msg
                if si == len(pipe) - 1 and group_stack and not has_out:
                    push_grp(out_s)
                piped_text = out_s
    return None

def _check_bash(tin, cwd):
    cmd = json_fields.s(tin.get("command"))
    auto_dir, proj_dir = _memory_dir_ctx(cwd) if (cmd and _BASH_PREFILTER_RE.search(cmd)) else ("", "")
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
        tin, tool_name, cwd = (tin or {}), json_fields.s(payload.get("tool_name")), json_fields.s(payload.get("cwd")) or os.getcwd()
        if tool_name == "Bash":
            return _check_bash(tin, cwd)
        if tool_name != "Write":
            return allow
        file_path = json_fields.s(tin.get("file_path"))
        auto_dir, proj_dir = _memory_dir_ctx(cwd) if file_path else ("", "")
        abs_path = _resolve_abs(file_path, cwd) if (auto_dir or proj_dir) else ""
        if not abs_path or not _is_new_memory_file(abs_path, auto_dir, proj_dir, {}):
            return allow
        return allow if _has_valid_why_memory(tin.get("content") if isinstance(tin.get("content"), str) else "") else (2, "", _banner(abs_path))
    except Exception:
        return allow
