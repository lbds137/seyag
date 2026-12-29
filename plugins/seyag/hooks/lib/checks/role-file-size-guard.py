"""role-file-size-guard check module (TASK-609).

Refuses direct Edit/Write/MultiEdit and shell writes (redirects >, >>, >|, &>,
&>>, tee, sed -i, cp, mv, install, cat) that would push a role file under
$SYG_ROLE_DIR over its session-start rendered UTF-16 limit ($SYG_ROLE_SIZE_LIMIT,
default 10000; 0/off disables).

Measures identically to `claude-role --size` by importing
`plugins/seyag/lib/role_head.py` and `plugins/seyag/lib/role_text.py` via a
temporary sys.path entry removed immediately after import.

Rules:
- Only direct `.md` children of `$SYG_ROLE_DIR` (excluding subdirectories such
  as `archive/` and dated archive filenames `*-archive-YYYY-MM-DD.md`) with a
  non-empty `role:` frontmatter value in either the existing file or the
  prospective content are judged.
- Allow if `after <= limit`, or if the existing file is already over `limit` and
  `after < before` (strict shrink). Block otherwise.
- Unverifiable writes targeting an existing role file block (exit 2).
- Fail open (exit 0) on malformed JSON, missing payload fields, unmatched Edit
  old_string, disabled limit, or internal errors.
"""

import json
import os
import posixpath
import re
import shutil
import subprocess
import sys

import json_fields
from shell_quotes import masked_view
from shell_state import State, apply_dir_builtin, expand_home
from written_files import heredoc_bodies

_PLUGIN_LIB = os.path.normpath(
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "lib")
)
_ADDED_LIB = _PLUGIN_LIB not in sys.path
if _ADDED_LIB:
    sys.path.insert(0, _PLUGIN_LIB)
try:
    import role_head
    import role_text
finally:
    if _ADDED_LIB:
        try:
            sys.path.remove(_PLUGIN_LIB)
        except ValueError:
            pass

allow = (0, "", "")
DEFAULT_LIMIT = 10000
_POS_INT_RE = re.compile(r"\d+")
_ARCHIVE_NAME_RE = re.compile(r"-archive-\d{4}-\d{2}-\d{2}\.md$")
_VAR_NAME_RE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
_ASSIGN_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$", re.S)
_BASH_PREFILTER_RE = re.compile(
    r">|\b(?:tee|sed|cp|mv|install|cat|bash|sh|zsh|dash|ksh|eval)\b"
)
_SHELL_RUNNERS = frozenset({"bash", "sh", "zsh", "dash", "ksh"})
_PREFIX_RUNNERS = frozenset({"command", "builtin", "nohup", "exec", "time", "nice"})
_SED_VALUE_OPTS = frozenset({"e", "f", "l"})
_MAX_WRAPPER_DEPTH = 6


def _size_limit():
    raw = os.environ.get("SYG_ROLE_SIZE_LIMIT", "")
    val = raw.strip()
    if not val:
        return DEFAULT_LIMIT
    if val == "0" or val.lower() == "off":
        return None
    if _POS_INT_RE.fullmatch(val):
        n = int(val)
        return n if n > 0 else None
    return DEFAULT_LIMIT


def _role_dirs():
    raw = os.environ.get("SYG_ROLE_DIR", "").strip()
    if not raw:
        xdg = os.environ.get("XDG_DATA_HOME", "").strip()
        if not xdg:
            home = os.environ.get("HOME", "")
            if not home:
                return ()
            xdg = os.path.join(home, ".local", "share")
        raw = os.path.join(xdg, "seyag", "roles")
    raw = os.path.expanduser(raw)
    abs_d = os.path.abspath(os.path.normpath(raw))
    real_d = os.path.realpath(abs_d)
    return (abs_d, real_d) if real_d != abs_d else (abs_d,)


def _is_role_candidate(path, role_dirs):
    if not path or not role_dirs:
        return False
    base = os.path.basename(path)
    if not base.endswith(".md") or _ARCHIVE_NAME_RE.search(base):
        return False
    abs_p = os.path.abspath(os.path.normpath(path))
    real_p = os.path.realpath(abs_p)
    return (os.path.dirname(abs_p) in role_dirs) or (
        os.path.dirname(real_p) in role_dirs
    )


def _canon_key(path):
    return os.path.realpath(os.path.abspath(os.path.normpath(path)))


def _read_virtual(path, vfiles):
    key = _canon_key(path)
    if key in vfiles:
        return vfiles[key], True
    try:
        with open(path, "rb") as fh:
            return fh.read(), True
    except FileNotFoundError:
        if os.path.lexists(path):
            return None, False
        return None, True
    except OSError:
        return None, False


def _role_from_bytes(raw_bytes):
    if raw_bytes is None:
        return ""
    text = raw_bytes.decode("utf-8", "replace")
    lines = text.split("\n")
    first = lines[0][:-1] if lines and lines[0].endswith("\r") else (lines[0] if lines else "")
    if first != "---":
        return ""
    close_idx = None
    for i in range(1, len(lines)):
        ln = lines[i][:-1] if lines[i].endswith("\r") else lines[i]
        if ln == "---":
            close_idx = i
            break
    if close_idx is None:
        return ""
    _, _, role_val = role_text.frontmatter_role_info(lines[1:close_idx])
    return role_val


def _banner_over(path, after_n, limit, fixed, dues, file_chars, source_desc):
    return (
        f"role-file-size-guard: BLOCKED ({source_desc}) — {path} would render to "
        f"{after_n}/{limit} UTF-16 chars at session start "
        f"(over by {after_n - limit}; fixed {fixed}, due lines {dues}, file {file_chars}).\n"
        f"Why: session-start output over the limit is truncated to a preview.\n"
        f"Fix: shrink the file (or use `claude-role --note` / `--set --handoff FILE`, "
        f"which auto-archive old notes and enforce the cap).\n"
        f"Config: SYG_ROLE_SIZE_LIMIT (default 10000; 0/off disables) | "
        f"SYG_DISABLE=role-file-size\n"
    )


def _banner_unverifiable(path, limit, source_desc):
    return (
        f"role-file-size-guard: BLOCKED ({source_desc}) — unverifiable write to role file "
        f"{path} (cannot confirm rendered size stays <= {limit} UTF-16 chars).\n"
        f"Why: dynamic or unreadable writes can silently push a role file past the "
        f"session-start preview cap.\n"
        f"Fix: write static content whose size can be verified, or use `claude-role` "
        f"(--note / --next / --set --handoff FILE).\n"
        f"Config: SYG_ROLE_SIZE_LIMIT (default 10000; 0/off disables) | "
        f"SYG_DISABLE=role-file-size\n"
    )


def _judge_write(path, after_bytes, limit, vfiles, source_desc):
    before_bytes, ok = _read_virtual(path, vfiles)
    before_role = _role_from_bytes(before_bytes) if (ok and before_bytes is not None) else ""
    if after_bytes is None:
        if before_role:
            return _banner_unverifiable(path, limit, source_desc)
        return None
    after_role = _role_from_bytes(after_bytes)
    role = after_role or before_role
    if not role:
        vfiles[_canon_key(path)] = after_bytes
        return None
    ctx = role_head.context_prefix()
    tpl = role_head.load_template()
    after_n, fixed, dues, file_chars = role_head.measure_bytes(
        after_bytes, path, role, ctx=ctx, tpl=tpl
    )
    if after_n <= limit:
        vfiles[_canon_key(path)] = after_bytes
        return None
    if before_bytes is not None and before_role:
        before_n, _, _, _ = role_head.measure_bytes(
            before_bytes, path, before_role, ctx=ctx, tpl=tpl
        )
        if after_n < before_n:
            vfiles[_canon_key(path)] = after_bytes
            return None
    return _banner_over(path, after_n, limit, fixed, dues, file_chars, source_desc)


def _resolve_abs(path, cwd):
    if not path:
        return ""
    if os.path.isabs(path):
        return os.path.normpath(path)
    base = cwd if cwd else os.getcwd()
    return os.path.normpath(posixpath.join(base, path))


def _fields(payload_text):
    try:
        payload = json.loads(payload_text)
    except ValueError:
        return None
    if not isinstance(payload, dict):
        return None
    payload = json_fields.normalize_surrogates(payload)
    tin = payload.get("tool_input")
    if tin is not None and not isinstance(tin, dict):
        return None
    if not isinstance(tin, dict):
        tin = {}
    return (
        json_fields.s(payload.get("tool_name")),
        tin,
        json_fields.s(payload.get("cwd")),
    )


def _apply_edit(cur_text, old_s, new_s, replace_all):
    """Apply one Edit replacement preserving line endings. Returns (new_text, matched)."""
    if old_s == "":
        return new_s, cur_text == ""
    if old_s in cur_text:
        out = cur_text.replace(old_s, new_s) if replace_all else cur_text.replace(old_s, new_s, 1)
        return out, True
    if "\r\n" in cur_text and "\r\n" not in old_s:
        old_crlf = old_s.replace("\n", "\r\n")
        if old_crlf in cur_text:
            new_crlf = new_s.replace("\r\n", "\n").replace("\n", "\r\n")
            out = (
                cur_text.replace(old_crlf, new_crlf)
                if replace_all
                else cur_text.replace(old_crlf, new_crlf, 1)
            )
            return out, True
    return cur_text, False


def _check_edit_tool(tool_name, tin, cwd, role_dirs, limit):
    if tool_name == "NotebookEdit":
        return allow
    file_path = json_fields.s(tin.get("file_path"))
    if not file_path:
        return allow
    abs_path = _resolve_abs(file_path, cwd)
    if not _is_role_candidate(abs_path, role_dirs):
        return allow
    vfiles = {}
    if tool_name == "Write":
        content = tin.get("content")
        if not isinstance(content, str):
            return allow
        after_bytes = content.encode("utf-8", "surrogateescape")
        msg = _judge_write(abs_path, after_bytes, limit, vfiles, "Write")
        return (2, "", msg) if msg else allow

    before_bytes, ok = _read_virtual(abs_path, vfiles)
    if not ok or before_bytes is None:
        return allow
    cur_text = before_bytes.decode("utf-8", "surrogateescape")
    if tool_name == "Edit":
        old_s = tin.get("old_string")
        new_s = tin.get("new_string")
        if not isinstance(old_s, str) or not isinstance(new_s, str):
            return allow
        replace_all = tin.get("replace_all") is True
        after_text, matched = _apply_edit(cur_text, old_s, new_s, replace_all)
        if not matched:
            return allow
        after_bytes = after_text.encode("utf-8", "surrogateescape")
        msg = _judge_write(abs_path, after_bytes, limit, vfiles, "Edit")
        return (2, "", msg) if msg else allow

    if tool_name == "MultiEdit":
        edits = tin.get("edits")
        if not isinstance(edits, list) or not edits:
            return allow
        for e in edits:
            if not isinstance(e, dict):
                return allow
            old_s = e.get("old_string")
            new_s = e.get("new_string")
            if not isinstance(old_s, str) or not isinstance(new_s, str):
                return allow
            replace_all = e.get("replace_all") is True
            cur_text, matched = _apply_edit(cur_text, old_s, new_s, replace_all)
            if not matched:
                return allow
        after_bytes = cur_text.encode("utf-8", "surrogateescape")
        msg = _judge_write(abs_path, after_bytes, limit, vfiles, "MultiEdit")
        return (2, "", msg) if msg else allow

    return allow


# --- Bash parsing & simulation ---

def _prepare_heredocs(cmd):
    """Replace heredoc openers/bodies with unique 1-line placeholders.

    Returns `(rewritten_cmd, bodies_map)` where `bodies_map[name] = (literal, bytes)`.
    """
    bodies = {}
    found = heredoc_bodies(cmd)
    if not found:
        return cmd, bodies
    edits = []
    for n, (match, quoted, start, term, end) in enumerate(found, 1):
        name = f"SYGHEREDOC{n}"
        q = "'" if quoted else ""
        op_prefix = match.group(1)  # "" or "-"
        edits.append((match.start(), match.end(), f"<<{op_prefix}{q}{name}{q}"))
        # Drop body contents while keeping the newline separating opener line and terminator.
        edits.append((start, end, name))
        body = cmd[start:term]
        if op_prefix == "-":
            body = "\n".join(line.lstrip("\t") for line in body.split("\n"))
        literal = quoted or not any(ch in body for ch in "$`\\")
        bodies[name] = (literal, body.encode("utf-8", "surrogateescape"))
    text = cmd
    for lo, hi, new in sorted(edits, reverse=True):
        text = text[:lo] + new + text[hi:]
    return text, bodies


def _normalize_clobber(text):
    """Normalize unquoted `>|` to `> ` using masked_view (preserving exact length)."""
    if ">|" not in text:
        return text
    mv = masked_view(text)
    chars = list(text)
    i = 0
    n = len(mv)
    while i < n - 1:
        if mv[i] == ">" and mv[i + 1] == "|":
            chars[i + 1] = " "
            i += 2
        else:
            i += 1
    return "".join(chars)


def _lex_bash(text, known_heredocs):
    """Quote-preserving lexer returning tokens:
      ('op', op_str)
      ('redir', fd_str, op_str, target_parts_or_None)
      ('word', parts)
    where parts is a list of (kind, str): kind in ('lit', 'unq', 'dq', 'dyn').
    """
    tokens = []
    n = len(text)
    i = 0
    at_line_start = True
    pending_heredoc_terms = []

    def skip_ws():
        nonlocal i
        while i < n and text[i] in " \t\r":
            i += 1

    def read_word():
        nonlocal i
        parts = []
        while i < n:
            ch = text[i]
            if ch in " \t\r\n;|&()<>":
                break
            if ch == "\\" and i + 1 < n:
                nxt = text[i + 1]
                if nxt == "\n":
                    i += 2
                    continue
                parts.append(("lit", nxt))
                i += 2
                continue
            if ch == "'":
                j = text.find("'", i + 1)
                if j < 0:
                    parts.append(("dyn", text[i:]))
                    i = n
                    break
                parts.append(("lit", text[i + 1:j]))
                i = j + 1
                continue
            if ch == '"':
                i += 1
                buf = []
                closed = False
                while i < n:
                    c = text[i]
                    if c == "\\" and i + 1 < n:
                        nxt = text[i + 1]
                        if nxt == "\n":
                            i += 2
                            continue
                        if nxt in ('"', "\\", "$", "`"):
                            buf.append(nxt)
                            i += 2
                            continue
                        buf.append("\\" + nxt)
                        i += 2
                        continue
                    if c == '"':
                        i += 1
                        closed = True
                        break
                    if c == "`":
                        parts.append(("dq", "".join(buf)))
                        buf = []
                        parts.append(("dyn", "`"))
                        i += 1
                        j = text.find("`", i)
                        if j < 0:
                            i = n
                            closed = True
                            break
                        i = j + 1
                        continue
                    if c == "$" and i + 1 < n and text[i + 1] == "(":
                        parts.append(("dq", "".join(buf)))
                        buf = []
                        parts.append(("dyn", "$("))
                        # Consume balanced (...) roughly
                        depth = 1
                        i += 2
                        while i < n and depth > 0:
                            if text[i] == "(":
                                depth += 1
                            elif text[i] == ")":
                                depth -= 1
                            i += 1
                        continue
                    buf.append(c)
                    i += 1
                if buf:
                    parts.append(("dq", "".join(buf)))
                if not closed:
                    parts.append(("dyn", '"'))
                continue
            if ch == "$" and i + 1 < n and text[i + 1] == "'":
                # ANSI-C quote $'...'
                i += 2
                buf = []
                while i < n and text[i] != "'":
                    if text[i] == "\\" and i + 1 < n:
                        esc = text[i + 1]
                        mapping = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", "'": "'"}
                        if esc in mapping:
                            buf.append(mapping[esc])
                            i += 2
                            continue
                        parts.append(("dyn", text[i:i + 2]))
                        i += 2
                        continue
                    buf.append(text[i])
                    i += 1
                if i < n:
                    i += 1
                if buf:
                    parts.append(("lit", "".join(buf)))
                continue
            if ch == "$" and i + 1 < n and text[i + 1] == "(":
                parts.append(("dyn", "$("))
                depth = 1
                i += 2
                while i < n and depth > 0:
                    if text[i] == "(":
                        depth += 1
                    elif text[i] == ")":
                        depth -= 1
                    i += 1
                continue
            if ch == "`":
                parts.append(("dyn", "`"))
                i += 1
                j = text.find("`", i)
                i = n if j < 0 else j + 1
                continue
            start = i
            while i < n and text[i] not in " \t\r\n;|&()<>\\'\"`":
                if text[i] == "$" and i + 1 < n and text[i + 1] in ("(", "'"):
                    break
                i += 1
            if i > start:
                parts.append(("unq", text[start:i]))
        return parts

    while i < n:
        skip_ws()
        if i >= n:
            break
        if at_line_start and pending_heredoc_terms:
            nl = text.find("\n", i)
            line = text[i:] if nl < 0 else text[i:nl]
            stripped_line = line.strip()
            if stripped_line == pending_heredoc_terms[0]:
                pending_heredoc_terms.pop(0)
                i = n if nl < 0 else nl + 1
                at_line_start = True
                continue
        at_line_start = False
        ch = text[i]
        if ch == "\n":
            tokens.append(("op", "\n"))
            i += 1
            at_line_start = True
            continue
        if ch == "#":
            # Comment runs to end of line
            nl = text.find("\n", i)
            i = n if nl < 0 else nl
            continue
        if ch == ";":
            tokens.append(("op", ";"))
            i += 1
            continue
        if ch == "&":
            if i + 1 < n and text[i + 1] == "&":
                tokens.append(("op", "&&"))
                i += 2
                continue
            if i + 1 < n and text[i + 1] == ">":
                if i + 2 < n and text[i + 2] == ">":
                    op = "&>>"
                    i += 3
                else:
                    op = "&>"
                    i += 2
                skip_ws()
                tgt = read_word()
                tokens.append(("redir", "&", op, tgt))
                continue
            tokens.append(("op", "&"))
            i += 1
            continue
        if ch == "|":
            if i + 1 < n and text[i + 1] == "|":
                tokens.append(("op", "||"))
                i += 2
                continue
            if i + 1 < n and text[i + 1] == "&":
                tokens.append(("op", "|&"))
                i += 2
                continue
            tokens.append(("op", "|"))
            i += 1
            continue
        if ch in "()":
            tokens.append(("op", ch))
            i += 1
            continue
        # Optional numeric fd prefix immediately before < or >
        fd = ""
        save_i = i
        if ch.isdigit():
            j = i
            while j < n and text[j].isdigit():
                j += 1
            if j < n and text[j] in "<>":
                fd = text[i:j]
                i = j
                ch = text[i]
            else:
                i = save_i
        if ch in "<>":
            if ch == ">":
                if i + 1 < n and text[i + 1] == ">":
                    op = ">>"
                    i += 2
                elif i + 1 < n and text[i + 1] == "&":
                    op = ">&"
                    i += 2
                else:
                    op = ">"
                    i += 1
                skip_ws()
                tgt = read_word()
                tokens.append(("redir", fd, op, tgt))
                continue
            # ch == "<"
            if i + 2 < n and text[i + 1] == "<" and text[i + 2] == "<":
                op = "<<<"
                i += 3
            elif i + 2 < n and text[i + 1] == "<" and text[i + 2] == "-":
                op = "<<-"
                i += 3
            elif i + 1 < n and text[i + 1] == "<":
                op = "<<"
                i += 2
            elif i + 1 < n and text[i + 1] == "&":
                op = "<&"
                i += 2
            elif i + 1 < n and text[i + 1] == ">":
                op = "<>"
                i += 2
            else:
                op = "<"
                i += 1
            skip_ws()
            tgt = read_word()
            if op in ("<<", "<<-"):
                delim = "".join(p[1] for p in tgt if p[0] != "dyn")
                if delim in known_heredocs:
                    pending_heredoc_terms.append(delim)
            tokens.append(("redir", fd, op, tgt))
            continue

        word = read_word()
        if word:
            tokens.append(("word", word))
    return tokens


def _expand_str(text, state, expand_tilde=False):
    """Expand $VAR / ${VAR} in `text` using `state.vars`. Returns (result, ok)."""
    if expand_tilde and (text == "~" or text.startswith("~/")):
        text = expand_home(text)
    if "$" not in text:
        return text, True
    if state.vars_disabled:
        return "", False
    out = []
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if ch != "$":
            out.append(ch)
            i += 1
            continue
        if i + 1 >= n:
            out.append("$")
            i += 1
            continue
        nxt = text[i + 1]
        if nxt == "{":
            close = text.find("}", i + 2)
            if close < 0:
                return "", False
            name = text[i + 2:close]
            if not _VAR_NAME_RE.fullmatch(name):
                return "", False
            if name not in state.vars or state.vars[name] is None:
                return "", False
            out.append(state.vars[name])
            i = close + 1
            continue
        m = _VAR_NAME_RE.match(text, i + 1)
        if m:
            name = m.group(0)
            if name not in state.vars or state.vars[name] is None:
                return "", False
            out.append(state.vars[name])
            i = m.end()
            continue
        return "", False
    return "".join(out), True


def _resolve_word(parts, state):
    """Resolve a lexed word to `(value_str, is_known)`."""
    if not parts:
        return "", True
    out = []
    for idx, (kind, val) in enumerate(parts):
        if kind == "dyn":
            return "", False
        if kind == "lit":
            out.append(val)
        elif kind == "dq":
            exp, ok = _expand_str(val, state, expand_tilde=False)
            if not ok:
                return "", False
            out.append(exp)
        elif kind == "unq":
            exp, ok = _expand_str(val, state, expand_tilde=(idx == 0))
            if not ok:
                return "", False
            out.append(exp)
        else:
            return "", False
    return "".join(out), True


def _split_pipelines(tokens):
    """Split token list into list of pipelines; each pipeline is list of commands.
    Each command is `{'words': [...], 'redirs': [...]}`.
    """
    pipelines = []
    cur_pipe = []
    cur_cmd = {"words": [], "redirs": []}

    def flush_cmd():
        nonlocal cur_cmd
        if cur_cmd["words"] or cur_cmd["redirs"]:
            cur_pipe.append(cur_cmd)
            cur_cmd = {"words": [], "redirs": []}

    def flush_pipe():
        nonlocal cur_pipe
        flush_cmd()
        if cur_pipe:
            pipelines.append(cur_pipe)
            cur_pipe = []

    for tok in tokens:
        if tok[0] == "op":
            op = tok[1]
            if op in ("|", "|&"):
                flush_cmd()
            else:
                flush_pipe()
        elif tok[0] == "redir":
            cur_cmd["redirs"].append((tok[1], tok[2], tok[3]))
        elif tok[0] == "word":
            cur_cmd["words"].append(tok[1])
    flush_pipe()
    return pipelines


def _decode_c_escapes(s, stop_on_c=False):
    """Decode echo -e / printf backslash escapes. Returns (bytes, stopped)."""
    out = bytearray()
    i = 0
    n = len(s)
    simple = {
        "a": 7, "b": 8, "e": 27, "E": 27, "f": 12,
        "n": 10, "r": 13, "t": 9, "v": 11, "\\": 92,
    }
    while i < n:
        ch = s[i]
        if ch == "\\" and i + 1 < n:
            nxt = s[i + 1]
            if stop_on_c and nxt == "c":
                return bytes(out), True
            if nxt in simple:
                out.append(simple[nxt])
                i += 2
                continue
            if nxt == "x" and i + 2 < n:
                j = i + 2
                while j < min(i + 4, n) and s[j] in "0123456789abcdefABCDEF":
                    j += 1
                if j > i + 2:
                    out.append(int(s[i + 2:j], 16))
                    i = j
                    continue
            if nxt in "01234567":
                j = i + 1
                while j < min(i + 4, n) and s[j] in "01234567":
                    j += 1
                out.append(int(s[i + 1:j], 8) & 0xFF)
                i = j
                continue
            out.extend(("\\" + nxt).encode("utf-8", "surrogateescape"))
            i += 2
            continue
        out.extend(ch.encode("utf-8", "surrogateescape"))
        i += 1
    return bytes(out), False


def _eval_echo(args):
    newline = True
    escapes = False
    i = 0
    while i < len(args):
        a = args[i]
        if len(a) >= 2 and a[0] == "-" and all(c in "neE" for c in a[1:]):
            for c in a[1:]:
                if c == "n":
                    newline = False
                elif c == "e":
                    escapes = True
                elif c == "E":
                    escapes = False
            i += 1
        else:
            break
    body = " ".join(args[i:])
    if escapes:
        raw, stopped = _decode_c_escapes(body, stop_on_c=True)
        if stopped:
            return raw
        return raw + (b"\n" if newline else b"")
    return (body + ("\n" if newline else "")).encode("utf-8", "surrogateescape")


def _eval_printf(args):
    if not args:
        return b""
    fmt = args[0]
    if fmt == "--":
        args = args[1:]
        if not args:
            return b""
        fmt = args[0]
    if fmt.startswith("-v"):
        return None
    rest = list(args[1:])
    idx = 0
    out = bytearray()
    i = 0
    n = len(fmt)
    while i < n:
        ch = fmt[i]
        if ch == "\\":
            if i + 1 < n and fmt[i + 1] == "c":
                return bytes(out)
            if i + 1 < n and fmt[i + 1] in "abefnrtv\\":
                seg, _ = _decode_c_escapes(fmt[i:i + 2], stop_on_c=False)
                out.extend(seg)
                i += 2
                continue
            if i + 1 < n and fmt[i + 1] == "x":
                j = i + 2
                while j < min(i + 4, n) and fmt[j] in "0123456789abcdefABCDEF":
                    j += 1
                if j > i + 2:
                    out.append(int(fmt[i + 2:j], 16))
                    i = j
                    continue
            if i + 1 < n and fmt[i + 1] in "01234567":
                j = i + 1
                while j < min(i + 4, n) and fmt[j] in "01234567":
                    j += 1
                out.append(int(fmt[i + 1:j], 8) & 0xFF)
                i = j
                continue
            out.extend(b"\\")
            i += 1
            continue
        if ch == "%":
            if i + 1 >= n:
                return None
            nxt = fmt[i + 1]
            if nxt == "%":
                out.append(ord("%"))
                i += 2
                continue
            if nxt == "s":
                val = rest[idx] if idx < len(rest) else ""
                idx += 1
                out.extend(val.encode("utf-8", "surrogateescape"))
                i += 2
                continue
            if nxt == "b":
                val = rest[idx] if idx < len(rest) else ""
                idx += 1
                seg, stopped = _decode_c_escapes(val, stop_on_c=True)
                out.extend(seg)
                if stopped:
                    return bytes(out)
                i += 2
                continue
            return None
        out.extend(ch.encode("utf-8", "surrogateescape"))
        i += 1
    return bytes(out)


def _strip_prefix_assignments_and_runners(raw_words, state):
    """Strip leading VAR=val assignments and prefix runners (env/command/builtin/...).

    Returns `(assignments, prog_words)` where `prog_words` are `(val, ok)` pairs.
    """
    assignments = []
    i = 0
    while i < len(raw_words):
        val, ok = _resolve_word(raw_words[i], state)
        if not ok:
            # Check if LHS is a valid assignment name
            first_text = raw_words[i][0][1] if raw_words[i] else ""
            if "=" in first_text:
                lhs = first_text.split("=", 1)[0]
                if _VAR_NAME_RE.fullmatch(lhs):
                    assignments.append((lhs, None))
                    i += 1
                    continue
            break
        m = _ASSIGN_RE.match(val)
        if m:
            assignments.append((m.group(1), m.group(2)))
            i += 1
            continue
        break
    # Strip simple prefix runners
    while i < len(raw_words):
        val, ok = _resolve_word(raw_words[i], state)
        if not ok:
            break
        base = os.path.basename(val)
        if base in _PREFIX_RUNNERS:
            i += 1
            while i < len(raw_words):
                ov, ook = _resolve_word(raw_words[i], state)
                if ook and ov == "--":
                    i += 1
                    break
                if ook and ov.startswith("-") and ov != "-":
                    i += 1
                    continue
                break
            continue
        if base == "env":
            i += 1
            while i < len(raw_words):
                ov, ook = _resolve_word(raw_words[i], state)
                if not ook:
                    break
                if ov == "--":
                    i += 1
                    break
                m = _ASSIGN_RE.match(ov)
                if m:
                    assignments.append((m.group(1), m.group(2)))
                    i += 1
                    continue
                if ov.startswith("-") and ov != "-":
                    i += 1
                    continue
                break
            continue
        break
    resolved = [_resolve_word(w, state) for w in raw_words[i:]]
    return assignments, resolved


def _parse_sed_inplace(args):
    """Parse sed argv (excluding 'sed').

    Returns `(is_inplace, sandbox_args, file_operands)` or `(False, [], [])`.
    """
    in_place = False
    has_script_opt = False
    sandbox_args = []
    operands = []
    opts_done = False
    j = 0
    while j < len(args):
        val, ok = args[j]
        if not ok:
            if in_place:
                return True, None, [a for a in args[j:]]
            # Continue conservatively in case -i appears later
            operands.append((val, ok))
            j += 1
            continue
        if opts_done:
            operands.append((val, ok))
            j += 1
            continue
        if val == "--":
            opts_done = True
            j += 1
            continue
        if val == "--in-place" or val.startswith("--in-place="):
            in_place = True
            j += 1
            continue
        if val == "--sandbox":
            j += 1
            continue
        if val in ("--expression", "--file"):
            has_script_opt = True
            sandbox_args.append(val)
            if j + 1 < len(args):
                sandbox_args.append(args[j + 1][0] if args[j + 1][1] else None)
            j += 2
            continue
        if val.startswith("--expression=") or val.startswith("--file="):
            has_script_opt = True
            sandbox_args.append(val)
            j += 1
            continue
        if val.startswith("--"):
            sandbox_args.append(val)
            j += 1
            continue
        if val.startswith("-") and val != "-":
            flags = val[1:]
            k = 0
            keep_flags = ""
            skip_next = False
            while k < len(flags):
                ch = flags[k]
                if ch == "i":
                    in_place = True
                    # Attached suffix consumes rest of this flag word
                    if k == len(flags) - 1 and j + 1 < len(args) and args[j + 1] == ("", True):
                        skip_next = True
                    break
                if ch in _SED_VALUE_OPTS:
                    if ch in ("e", "f"):
                        has_script_opt = True
                    rest = flags[k + 1:]
                    keep_flags += ch + rest
                    if not rest:
                        if keep_flags:
                            sandbox_args.append("-" + keep_flags)
                            keep_flags = ""
                        if j + 1 < len(args):
                            sandbox_args.append(args[j + 1][0] if args[j + 1][1] else None)
                        skip_next = True
                    break
                keep_flags += ch
                k += 1
            if keep_flags:
                sandbox_args.append("-" + keep_flags)
            j += 2 if skip_next else 1
            continue
        operands.append((val, ok))
        j += 1
    if not in_place:
        return False, [], []
    if has_script_opt:
        files = operands
    else:
        if operands:
            sandbox_args.append(operands[0][0] if operands[0][1] else None)
            files = operands[1:]
        else:
            files = []
    return True, sandbox_args, files


def _run_sed_sandbox(sandbox_args, before_bytes):
    if sandbox_args is None or any(a is None for a in sandbox_args):
        return None
    sed_bin = shutil.which("sed")
    if not sed_bin:
        return None
    try:
        res = subprocess.run(
            [sed_bin, "--sandbox"] + sandbox_args,
            input=before_bytes,
            capture_output=True,
            timeout=5,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if res.returncode != 0:
        return None
    return res.stdout


def _parse_copy_cmd(prog, args):
    """Parse cp/mv/install into `(target_dir, pairs)` where pairs is `[(src_pair, dst_pair)]`.
    `target_dir` is `(val, ok)` or None.
    """
    target_dir = None
    operands = []
    opts_done = False
    value_flags = {
        "cp": "St",
        "mv": "St",
        "install": "Stmog",
    }.get(prog, "St")
    j = 0
    while j < len(args):
        val, ok = args[j]
        j += 1
        if opts_done:
            operands.append((val, ok))
            continue
        if not ok:
            operands.append((val, ok))
            continue
        if val == "--":
            opts_done = True
            continue
        if val.startswith("--target-directory="):
            target_dir = (val.split("=", 1)[1], True)
            continue
        if val == "--target-directory":
            if j < len(args):
                target_dir = args[j]
                j += 1
            continue
        if val.startswith("--suffix=") or val in ("--suffix",):
            if val == "--suffix" and j < len(args):
                j += 1
            continue
        if val.startswith("--"):
            continue
        if val.startswith("-") and val != "-":
            for k in range(1, len(val)):
                ch = val[k]
                if ch in value_flags:
                    rest = val[k + 1:]
                    if rest:
                        v = (rest, True)
                    else:
                        v = args[j] if j < len(args) else ("", False)
                        j += 1
                    if ch == "t":
                        target_dir = v
                    break
            continue
        operands.append((val, ok))
    pairs = []
    if target_dir is not None:
        if target_dir[1]:
            for src in operands:
                pairs.append((src, target_dir, True))
        return pairs
    if len(operands) >= 2:
        dst = operands[-1]
        for src in operands[:-1]:
            is_dir_hint = dst[1] and (
                dst[0].endswith("/")
                or (len(operands) > 2)
            )
            pairs.append((src, dst, is_dir_hint))
    return pairs


def _judge_bash_text(cmd, state, bodies, role_dirs, limit, vfiles, depth):
    if depth > _MAX_WRAPPER_DEPTH:
        return None
    normalized = _normalize_clobber(cmd)
    tokens = _lex_bash(normalized, set(bodies.keys()))
    pipelines = _split_pipelines(tokens)
    for pipe in pipelines:
        piped_data = None
        for stage in pipe:
            raw_words = stage["words"]
            redirs = stage["redirs"]
            assignments, prog_words = _strip_prefix_assignments_and_runners(raw_words, state)
            is_standalone_assign = not prog_words and not redirs
            if is_standalone_assign:
                for k, v in assignments:
                    state.vars[k] = v
                continue

            # Resolve stdin data from heredocs or input redirect
            stdin_data = piped_data
            for fd, op, tgt_parts in redirs:
                if op in ("<<", "<<-"):
                    delim = "".join(p[1] for p in tgt_parts if p[0] != "dyn")
                    if delim in bodies:
                        lit, b = bodies[delim]
                        stdin_data = b if lit else None
                    else:
                        stdin_data = None
                elif op == "<<<":
                    wval, wok = _resolve_word(tgt_parts, state)
                    stdin_data = (wval + "\n").encode("utf-8", "surrogateescape") if wok else None
                elif op == "<":
                    wval, wok = _resolve_word(tgt_parts, state)
                    if not wok:
                        stdin_data = None
                    else:
                        in_path = _resolve_abs(wval, state.cwd)
                        b, ok = _read_virtual(in_path, vfiles)
                        stdin_data = b if (ok and b is not None) else None

            prog = ""
            prog_ok = True
            args = []
            if prog_words:
                prog_val, prog_ok = prog_words[0]
                prog = os.path.basename(prog_val) if prog_ok else ""
                args = prog_words[1:]

            # Directory & variable builtins
            if prog_ok and prog in ("cd", "pushd", "popd") and all(ok for _, ok in args):
                apply_dir_builtin([prog] + [v for v, _ in args], state)
                piped_data = b""
                continue
            if prog_ok and prog in ("export", "declare", "typeset", "local"):
                for v, ok in args:
                    if not ok:
                        continue
                    if v.startswith("-"):
                        continue
                    m = _ASSIGN_RE.match(v)
                    if m:
                        state.vars[m.group(1)] = m.group(2)
                piped_data = b""
                continue
            if prog_ok and prog == "unset":
                for v, ok in args:
                    if ok and not v.startswith("-"):
                        state.vars.pop(v, None)
                piped_data = b""
                continue

            # Wrapped shell execution: bash -c / sh -c / eval
            if prog_ok and prog in _SHELL_RUNNERS:
                for idx_a, (aval, aok) in enumerate(args):
                    if aok and aval == "-c" and idx_a + 1 < len(args):
                        inner_s, inner_ok = args[idx_a + 1]
                        if inner_ok:
                            inner_state = state.copy()
                            for k, v in assignments:
                                inner_state.vars[k] = v
                            inner_rewritten, inner_bodies = _prepare_heredocs(inner_s)
                            merged_bodies = dict(bodies)
                            merged_bodies.update(inner_bodies)
                            msg = _judge_bash_text(
                                inner_rewritten, inner_state, merged_bodies,
                                role_dirs, limit, vfiles, depth + 1,
                            )
                            if msg:
                                return msg
                        break
                piped_data = None
                continue
            if prog_ok and prog == "eval":
                if all(ok for _, ok in args):
                    inner_s = " ".join(v for v, _ in args)
                    inner_rewritten, inner_bodies = _prepare_heredocs(inner_s)
                    merged_bodies = dict(bodies)
                    merged_bodies.update(inner_bodies)
                    msg = _judge_bash_text(
                        inner_rewritten, state, merged_bodies,
                        role_dirs, limit, vfiles, depth + 1,
                    )
                    if msg:
                        return msg
                piped_data = None
                continue

            # Determine stdout / stderr data produced by this stage
            stdout_data = None
            stderr_data = None
            if not prog_words or (prog_ok and prog in (":", "true", "false")):
                stdout_data = b""
                stderr_data = b""
            elif prog_ok and prog == "echo":
                if all(ok for _, ok in args):
                    stdout_data = _eval_echo([v for v, _ in args])
                    stderr_data = b""
            elif prog_ok and prog == "printf":
                if all(ok for _, ok in args):
                    res = _eval_printf([v for v, _ in args])
                    if res is not None:
                        stdout_data = res
                        stderr_data = b""
            elif prog_ok and prog == "cat":
                file_args = []
                skip_opts = False
                for v, ok in args:
                    if not skip_opts and ok and v == "--":
                        skip_opts = True
                        continue
                    if not skip_opts and ok and v.startswith("-") and v != "-":
                        continue
                    file_args.append((v, ok))
                if not file_args:
                    stdout_data = stdin_data
                else:
                    buf = bytearray()
                    all_ok = True
                    for v, ok in file_args:
                        if not ok:
                            all_ok = False
                            break
                        if v == "-":
                            if stdin_data is None:
                                all_ok = False
                                break
                            buf.extend(stdin_data)
                            continue
                        fp = _resolve_abs(v, state.cwd)
                        b, rok = _read_virtual(fp, vfiles)
                        if not rok or b is None:
                            all_ok = False
                            break
                        buf.extend(b)
                    stdout_data = bytes(buf) if all_ok else None
            elif prog_ok and prog == "tee":
                append_mode = False
                targets = []
                opts_done = False
                for v, ok in args:
                    if not opts_done and ok and v == "--":
                        opts_done = True
                        continue
                    if not opts_done and ok and v.startswith("-") and v != "-":
                        if "a" in v[1:]:
                            append_mode = True
                        continue
                    targets.append((v, ok))
                for tval, tok in targets:
                    if not tok:
                        continue
                    abs_t = _resolve_abs(tval, state.cwd)
                    if not _is_role_candidate(abs_t, role_dirs):
                        continue
                    if stdin_data is None:
                        after_bytes = None
                    elif append_mode:
                        before_b, rok = _read_virtual(abs_t, vfiles)
                        after_bytes = (before_b or b"") + stdin_data if rok else None
                    else:
                        after_bytes = stdin_data
                    desc = "tee -a" if append_mode else "tee"
                    msg = _judge_write(abs_t, after_bytes, limit, vfiles, desc)
                    if msg:
                        return msg
                stdout_data = stdin_data
            elif prog_ok and prog == "sed":
                in_place, sandbox_args, files = _parse_sed_inplace(args)
                if in_place:
                    for fval, fok in files:
                        if not fok:
                            continue
                        abs_f = _resolve_abs(fval, state.cwd)
                        if not _is_role_candidate(abs_f, role_dirs):
                            continue
                        before_b, rok = _read_virtual(abs_f, vfiles)
                        if not rok or before_b is None:
                            msg = _judge_write(abs_f, None, limit, vfiles, "sed -i")
                            if msg:
                                return msg
                            continue
                        after_b = _run_sed_sandbox(sandbox_args, before_b)
                        msg = _judge_write(abs_f, after_b, limit, vfiles, "sed -i")
                        if msg:
                            return msg
            elif prog_ok and prog in ("cp", "mv", "install"):
                pairs = _parse_copy_cmd(prog, args)
                for (sval, sok), (dval, dok), is_dir_hint in pairs:
                    if not dok:
                        continue
                    abs_d = _resolve_abs(dval, state.cwd)
                    if is_dir_hint or os.path.isdir(abs_d):
                        if not sok:
                            continue
                        abs_d = os.path.normpath(os.path.join(abs_d, os.path.basename(sval)))
                    if _is_role_candidate(abs_d, role_dirs):
                        if not sok:
                            msg = _judge_write(abs_d, None, limit, vfiles, prog)
                            if msg:
                                return msg
                            continue
                        abs_s = _resolve_abs(sval, state.cwd)
                        src_b, rok = _read_virtual(abs_s, vfiles)
                        after_b = src_b if (rok and src_b is not None) else None
                        msg = _judge_write(abs_d, after_b, limit, vfiles, prog)
                        if msg:
                            return msg
                    if prog == "mv" and sok:
                        abs_s = _resolve_abs(sval, state.cwd)
                        vfiles[_canon_key(abs_s)] = None

            # Judge output redirections on this stage
            for fd, op, tgt_parts in redirs:
                if op not in (">", ">>", "&>", "&>>"):
                    continue
                tval, tok = _resolve_word(tgt_parts, state)
                if not tok:
                    continue
                abs_t = _resolve_abs(tval, state.cwd)
                if not _is_role_candidate(abs_t, role_dirs):
                    continue
                if fd == "2":
                    data = stderr_data
                elif fd == "&" or op in ("&>", "&>>"):
                    data = stdout_data if (stdout_data is not None and stderr_data == b"") else None
                else:
                    data = stdout_data
                if op in (">>", "&>>") and data is not None:
                    before_b, rok = _read_virtual(abs_t, vfiles)
                    after_bytes = (before_b or b"") + data if rok else None
                else:
                    after_bytes = data
                msg = _judge_write(abs_t, after_bytes, limit, vfiles, f"redirect {op}")
                if msg:
                    return msg

            piped_data = stdout_data
    return None


def _check_bash(tin, cwd, role_dirs, limit):
    cmd = json_fields.s(tin.get("command"))
    if not cmd or not _BASH_PREFILTER_RE.search(cmd):
        return allow
    start_cwd = cwd if cwd else os.getcwd()
    state = State(start_cwd, {}, start_cwd)
    rewritten, bodies = _prepare_heredocs(cmd)
    vfiles = {}
    msg = _judge_bash_text(rewritten, state, bodies, role_dirs, limit, vfiles, 0)
    return (2, "", msg) if msg else allow


def check(payload_text):
    try:
        limit = _size_limit()
        if limit is None:
            return allow
        role_dirs = _role_dirs()
        if not role_dirs:
            return allow
        fields = _fields(payload_text)
        if fields is None:
            return allow
        tool_name, tin, cwd = fields
        if tool_name == "Bash":
            return _check_bash(tin, cwd, role_dirs, limit)
        if tool_name in ("Write", "Edit", "MultiEdit", "NotebookEdit"):
            return _check_edit_tool(tool_name, tin, cwd, role_dirs, limit)
        return allow
    except Exception:
        return allow
