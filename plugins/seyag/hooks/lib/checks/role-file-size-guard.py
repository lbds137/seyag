"""role-file-size-guard check module (TASK-609).

Refuses direct Edit/Write/MultiEdit and shell writes (redirects >, >>, >|, &>,
&>>, >& file, exec >, tee, sed -i, cp, mv, install, cat) that would push a role
file under $SYG_ROLE_DIR over its session-start rendered UTF-16 limit
($SYG_ROLE_SIZE_LIMIT, default 10000; 0/off disables).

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
- Unverifiable writes targeting an existing role file (or an unresolved target
  that may point into `$SYG_ROLE_DIR`) block (exit 2).
- `sed -i` judges its file operands, not its script. An unresolved script word
  is judged too when bash could split it into more arguments.
- A `find` over a role folder or its ancestor allows `-exec cp|mv|gzip|sed`
  when a `-name`/`-iname` suffix rules out `.md`, the tests are a plain AND,
  every argument is resolved, no option or `{}` affix could derive a `.md`
  name, and `sed --sandbox` accepts a `sed` script.
- Fail open (exit 0) on malformed JSON, missing payload fields, unmatched Edit
  old_string, disabled limit, or internal errors.

Not seen: `awk -i inplace`, `dd of=`, dynamic script writes (where `turn_scan`
cannot extract a literal path), scripts fed to a shell or interpreter on stdin,
`ln -sf`, `rsync`, recursive `cp -r dir/. roles/`, and `NotebookEdit`. Literal
targets seen by `turn_scan.command_write_targets` (such as `perl -i` or literal
`open(..., "w")` / `writeFileSync`) block as unverifiable when they name an
existing role file, but only in a command that also passes the shell prefilter
(a redirect or a listed program): a bare Python one-liner is not judged.
"""

import json
import os
import posixpath
import re
import shutil
import stat
import subprocess
import sys

import json_fields
from shell_quotes import (
    _Op, _PIPE_OPS, _pipelines, _scan, masked_view, strip_heredoc_bodies,
    substitution_span_offsets, unwrap_runners, wrapped_command_strings,
)
from shell_state import State, apply_dir_builtin, effective_state, expand_home, expand_vars
from turn_scan import command_write_targets
from written_files import _HEREDOC_WORD_RE, rename_heredocs

_PLUGIN_LIB = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "lib"))
_ADDED_LIB = _PLUGIN_LIB not in sys.path
if _ADDED_LIB:
    sys.path.insert(0, _PLUGIN_LIB)
try:
    import role_head
    import role_text
finally:
    if _ADDED_LIB:
        while _PLUGIN_LIB in sys.path:
            sys.path.remove(_PLUGIN_LIB)

allow = (0, "", "")
DEFAULT_LIMIT = 10000
_TARGET_MAX_BYTES = 2 * 1024 * 1024
_MAX_SRC_CAP = 200_000
_POS_INT_RE = re.compile(r"\d+")
_ARCHIVE_NAME_RE = re.compile(r"-archive-\d{4}-\d{2}-\d{2}\.md$")
_VAR_NAME_RE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
_ASSIGN_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$", re.S)
_UNRESOLVED_DOLLAR_RE = re.compile(r"\$(?:[A-Za-z0-9_@*#?$!-]|\{|\()")
_BRACE_RE = re.compile(r"\{[^{}]*(?:,|\.\.)[^{}]*\}")
_GLOB_CHARS = frozenset("*?[")
_FD_DUP_RE = re.compile(r"^(?:\d+|-|\d+-)$")
_REDIR_PREFIX_RE = re.compile(r"^(\d*|&)(<<<|<<-?|<>|>>|>&|&>>?|&>|<|>)(.*)$")
_QUOTED_REDIR_RE = re.compile(r"^(?:\d+|&)?>>?")
_VAR_REF_RE = re.compile(r"\$(?:([A-Za-z_][A-Za-z0-9_]*)|\{([A-Za-z_][A-Za-z0-9_]*)\})")
_SPLITTING_AT_RE = re.compile(r"\$@|\$\{[^}]*@")
_BASH_PREFILTER_RE = re.compile(r">|\b(?:tee|sed|cp|mv|install|cat|bash|sh|zsh|dash|ksh|eval|xargs|parallel|sudo|doas|timeout|stdbuf|nice|ionice|pkexec|unbuffer|perl)\b|-exec(?:dir)?\b")
_SHELL_RUNNERS = frozenset({"bash", "sh", "zsh", "dash", "ksh"})
_WRITER_PROGS = frozenset({"tee", "sed", "cp", "mv", "install", "perl", "awk", "python", "python3", "node", "ruby"})
_READONLY_PROGS = frozenset({
    "cat", "head", "tail", "grep", "egrep", "fgrep", "rg", "wc", "ls", "stat", "file", "basename",
    "dirname", "echo", "printf", "md5sum", "sha256sum", "realpath", "readlink", "sort", "uniq",
    "cut", "tr", "nl", "diff", "cmp", "true", "false", ":",
})
_SAFE_EXEC_PROGS = _READONLY_PROGS | frozenset({"rm", "unlink", "chmod", "chown", "chgrp", "touch", "mkdir", "rmdir"})
_SIMPLE_ESCAPES = {"a": 7, "b": 8, "e": 27, "E": 27, "f": 12, "n": 10, "r": 13, "t": 9, "v": 11, "\\": 92}
_SKIP_KEYWORDS = frozenset({"!", "then", "do", "else", "elif", "if", "while", "until"})
_WORD_SEPS = frozenset(";\n|&()")
_MAX_WRAPPER_DEPTH = 6


class _Word(str):
    """String subclass preserving quote/escape parts from shell_quotes._scan."""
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


class _Ctx:
    """Shared context threaded across one hook invocation."""
    __slots__ = ("configured_dir", "role_dirs", "limit", "src_cap", "has_roles", "vfiles", "known_roles")

    def __init__(self, configured_dir, role_dirs, limit):
        self.configured_dir = configured_dir
        self.role_dirs = role_dirs
        self.limit = limit
        self.src_cap = min(limit * 4 + 1, _MAX_SRC_CAP)
        self.has_roles = _dir_has_role_files(role_dirs)
        self.vfiles = {}
        self.known_roles = {}


def _plain_word(text):
    return text if isinstance(text, _Word) else _Word(text, (("sq", text),))


def _size_limit():
    val = os.environ.get("SYG_ROLE_SIZE_LIMIT", "").strip()
    if not val:
        return DEFAULT_LIMIT
    if val == "0" or val.lower() == "off":
        return None
    if _POS_INT_RE.fullmatch(val):
        n = int(val)
        return n if n > 0 else None
    return DEFAULT_LIMIT


def _role_dir_info():
    """Return `(configured_dir, match_dirs)` for `$SYG_ROLE_DIR`."""
    raw = os.environ.get("SYG_ROLE_DIR", "").strip()
    if not raw:
        xdg = os.environ.get("XDG_DATA_HOME", "").strip()
        if not xdg:
            home = os.environ.get("HOME", "")
            if not home:
                return "", ()
            xdg = os.path.join(home, ".local", "share")
        raw = os.path.join(xdg, "seyag", "roles")
    configured = os.path.expanduser(raw)
    abs_d = os.path.abspath(os.path.normpath(configured))
    real_d = os.path.realpath(abs_d)
    return configured, ((abs_d, real_d) if real_d != abs_d else (abs_d,))


def _canon_key(path):
    return os.path.realpath(os.path.abspath(os.path.normpath(path)))


def _resolve_abs(path, cwd):
    if not path:
        return ""
    if os.path.isabs(path):
        return os.path.normpath(path)
    return os.path.normpath(posixpath.join(cwd or os.getcwd(), path))


def _is_role_candidate(path, role_dirs):
    if not path or not role_dirs:
        return False
    base = os.path.basename(path)
    if not base.endswith(".md") or _ARCHIVE_NAME_RE.search(base):
        return False
    abs_p = os.path.abspath(os.path.normpath(path))
    return (os.path.dirname(abs_p) in role_dirs) or (os.path.dirname(os.path.realpath(abs_p)) in role_dirs)


def _dir_has_role_files(role_dirs):
    for d in role_dirs:
        try:
            for name in os.listdir(d):
                if name.endswith(".md") and not _ARCHIVE_NAME_RE.search(name) and os.path.isfile(os.path.join(d, name)):
                    return True
        except OSError:
            continue
    return False


def _read_virtual(path, vfiles, max_bytes=_TARGET_MAX_BYTES, allow_prefix=False):
    """Read a regular file (or virtual overlay) bounded by `max_bytes`. Never opens devices/FIFOs."""
    key = _canon_key(path)
    if key in vfiles:
        data = vfiles[key]
        if data is not None and max_bytes is not None and len(data) > max_bytes:
            return (data[:max_bytes], False) if allow_prefix else (None, False)
        return data, True
    try:
        st = os.stat(path)
    except FileNotFoundError:
        return (None, False) if os.path.lexists(path) else (None, True)
    except OSError:
        return None, False
    if not stat.S_ISREG(st.st_mode):
        return None, False
    if max_bytes is not None and st.st_size > max_bytes:
        if not allow_prefix:
            return None, False
        try:
            with open(path, "rb") as fh:
                return fh.read(max_bytes), False
        except OSError:
            return None, False
    try:
        with open(path, "rb") as fh:
            data = fh.read(max_bytes + 1) if max_bytes is not None else fh.read()
    except OSError:
        return None, False
    if max_bytes is not None and len(data) > max_bytes:
        return (data[:max_bytes], False) if allow_prefix else (None, False)
    return data, True


def _read_source(path, ctx):
    b, rok = _read_virtual(path, ctx.vfiles, max_bytes=ctx.src_cap, allow_prefix=True)
    if b is None:
        return None
    if rok:
        return b
    # Truncated at src_cap: keep prefix only when len(b) >= limit * 4 + 1 (guaranteed > limit),
    # otherwise return None so _judge_write fails safe as unverifiable.
    return b if len(b) >= ctx.limit * 4 + 1 else None


def _role_from_bytes(raw_bytes):
    if raw_bytes is None:
        return ""
    lines = raw_bytes.decode("utf-8", "replace").split("\n")
    if not lines or lines[0].rstrip("\r") != "---":
        return ""
    close_idx = next((i for i in range(1, len(lines)) if lines[i].rstrip("\r") == "---"), None)
    if close_idx is None:
        return ""
    return role_text.frontmatter_role_info(lines[1:close_idx])[2]


def _banner_over(path, after_n, limit, fixed, dues, file_chars, src):
    return (
        f"role-file-size-guard: BLOCKED ({src}) — {path} would render to {after_n}/{limit} UTF-16 chars at session start "
        f"(over by {after_n - limit}; fixed {fixed}, due lines {dues}, file {file_chars}).\n"
        f"Why: session-start output over the limit is truncated to a preview.\n"
        f"Fix: shrink the file (or use `claude-role --note` / `--set --handoff FILE`, which auto-archive old notes and enforce the cap).\n"
        f"Config: SYG_ROLE_SIZE_LIMIT (default 10000; 0/off disables) | SYG_DISABLE=role-file-size\n"
    )


def _banner_unverifiable(path, limit, src):
    return (
        f"role-file-size-guard: BLOCKED ({src}) — unverifiable write to role file {path} "
        f"(cannot confirm rendered size stays <= {limit} UTF-16 chars).\n"
        f"Why: dynamic or unreadable writes can silently push a role file past the session-start preview cap.\n"
        f"Fix: write static content whose size can be verified, or use `claude-role` (--note / --next / --set --handoff FILE).\n"
        f"Config: SYG_ROLE_SIZE_LIMIT (default 10000; 0/off disables) | SYG_DISABLE=role-file-size\n"
    )


def _judge_write(path, after_bytes, ctx, src):
    key = _canon_key(path)
    before_bytes, ok = _read_virtual(path, ctx.vfiles)
    before_role = (_role_from_bytes(before_bytes) if (ok and before_bytes is not None) else "") or ctx.known_roles.get(key, "")
    if before_role:
        ctx.known_roles[key] = before_role
    if after_bytes is None:
        return _banner_unverifiable(path, ctx.limit, src) if before_role else None
    role = _role_from_bytes(after_bytes) or before_role
    if not role:
        ctx.vfiles[key] = after_bytes
        return None
    ctx.known_roles[key] = role
    mpath = f"{ctx.configured_dir}/{os.path.basename(path)}" if ctx.configured_dir else path
    rctx, tpl = role_head.context_prefix(), role_head.load_template()
    after_n, fixed, dues, file_chars = role_head.measure_bytes(after_bytes, mpath, role, ctx=rctx, tpl=tpl)
    if after_n <= ctx.limit:
        ctx.vfiles[key] = after_bytes
        return None
    if before_bytes is not None and before_role:
        before_n = role_head.measure_bytes(before_bytes, mpath, before_role, ctx=rctx, tpl=tpl)[0]
        if after_n < before_n:
            ctx.vfiles[key] = after_bytes
            return None
    return _banner_over(path, after_n, ctx.limit, fixed, dues, file_chars, src)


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
    return json_fields.s(payload.get("tool_name")), (tin or {}), json_fields.s(payload.get("cwd"))


def _apply_edit(cur_text, old_s, new_s, replace_all):
    if old_s == "":
        return new_s, cur_text == ""
    if old_s in cur_text:
        return (cur_text.replace(old_s, new_s) if replace_all else cur_text.replace(old_s, new_s, 1)), True
    if "\r\n" in cur_text and "\r\n" not in old_s:
        old_crlf = old_s.replace("\n", "\r\n")
        if old_crlf in cur_text:
            new_crlf = new_s.replace("\r\n", "\n").replace("\n", "\r\n")
            return (cur_text.replace(old_crlf, new_crlf) if replace_all else cur_text.replace(old_crlf, new_crlf, 1)), True
    return cur_text, False


def _check_edit_tool(tool_name, tin, cwd, ctx):
    if tool_name == "NotebookEdit":
        return allow
    file_path = json_fields.s(tin.get("file_path"))
    abs_path = _resolve_abs(file_path, cwd) if file_path else ""
    if not _is_role_candidate(abs_path, ctx.role_dirs):
        return allow
    if tool_name == "Write":
        content = tin.get("content")
        if not isinstance(content, str):
            return allow
        msg = _judge_write(abs_path, content.encode("utf-8", "surrogateescape"), ctx, "Write")
        return (2, "", msg) if msg else allow
    before_bytes, ok = _read_virtual(abs_path, ctx.vfiles)
    if not ok or before_bytes is None:
        return allow
    cur_text = before_bytes.decode("utf-8", "surrogateescape")
    edits = [tin] if tool_name == "Edit" else (tin.get("edits") if tool_name == "MultiEdit" else None)
    if not isinstance(edits, list) or not edits:
        return allow
    for e in edits:
        if not isinstance(e, dict) or not isinstance(e.get("old_string"), str) or not isinstance(e.get("new_string"), str):
            return allow
        cur_text, matched = _apply_edit(cur_text, e["old_string"], e["new_string"], e.get("replace_all") is True)
        if not matched:
            return allow
    msg = _judge_write(abs_path, cur_text.encode("utf-8", "surrogateescape"), ctx, tool_name)
    return (2, "", msg) if msg else allow


# --- Bash tokenization & resolution built on shell_quotes / shell_state ---

def _normalize_clobber(text):
    if ">|" not in text:
        return text
    mv = masked_view(text)
    chars = list(text)
    i = 0
    while i < len(mv) - 1:
        if mv[i] == ">" and mv[i + 1] == "|":
            chars[i + 1] = " "
            i += 2
        else:
            i += 1
    return "".join(chars)


def _rich_tokens(text):
    """Tokenize via `shell_quotes._scan`, keeping quote/escape parts per word and
    attaching unquoted `$(...)` / backtick spans as `('dyn', ...)` parts."""
    cleaned = _normalize_clobber(strip_heredoc_bodies(text))
    events = list(_scan(cleaned))
    tokens, parts, started = [], [], False

    def flush():
        nonlocal started, parts
        if started:
            tokens.append(_Word("".join(p[1] for p in parts), parts))
            started, parts = False, []

    def char_at(idx):
        return events[idx][1] if 0 <= idx < len(events) and events[idx][0] == "char" else None

    k, n = 0, len(events)
    while k < n:
        kind, payload, pos, ctx_t = events[k]
        ck = ctx_t[0]
        if kind == "char" and payload == "$" and char_at(k + 1) == "(":
            started, depth, j = True, 1, k + 2
            while j < n and depth > 0:
                ek, ep, epos, ectx = events[j]
                if ek == "char" and ectx[0] in ("subst", "arith_subst", "arith"):
                    depth += 1 if ep == "(" else (-1 if ep == ")" else 0)
                if depth == 0:
                    parts.append(("dyn", cleaned[pos:epos + 1]))
                    k = j + 1
                    break
                j += 1
            else:
                parts.append(("dyn", cleaned[pos:]))
                k = n
            continue
        if kind == "char" and payload == "`":
            started, j = True, k + 1
            while j < n:
                if events[j][0] == "char" and events[j][1] == "`" and events[j][3][0] != "backtick":
                    parts.append(("dyn", cleaned[pos:events[j][2] + 1]))
                    k = j + 1
                    break
                j += 1
            else:
                parts.append(("dyn", cleaned[pos:]))
                k = n
            continue
        if ck == "backtick":
            started = True
            parts.append(("dyn", payload))
        elif kind == "quoted":
            started = True
            opener = cleaned[pos:pos + 2]
            if ck in ("dq_subst", "dq_arith_subst"):
                parts.append(("qdyn", payload))
            elif payload == "" and k > 0 and events[k - 1][3][0] == "backtick":
                parts.append(("dyn", payload))
            elif opener.startswith("'") or opener == "$'":
                parts.append(("sq", payload))
            else:
                parts.append(("dq", payload))
        elif kind == "escape":
            started = True
            parts.append(("esc", payload))
        elif kind == "run":
            started = True
            parts.append(("unq", payload))
        elif kind == "char":
            nxt = char_at(k + 1)
            redirect_amp = payload == "&" and ((char_at(k - 1) or "") in ("<", ">") or nxt == ">")
            if payload in " \t\r":
                flush()
            elif payload in _WORD_SEPS and not redirect_amp:
                flush()
                op = payload
                if (payload == "|" and nxt in ("|", "&")) or (payload == "&" and nxt == "&") or (payload == ";" and nxt in (";", "&")):
                    op, k = payload + nxt, k + 1
                tokens.append(_Op(op))
            else:
                started = True
                parts.append(("unq", payload))
        k += 1
    flush()
    return tokens


def _resolve_word(word, state):
    """Resolve a `_Word` via `shell_state.expand_vars`/`expand_home`; reject dyn, unresolved `$`, globs, braces."""
    w = _plain_word(word)
    if not w.parts:
        return "", True
    out, unq_skel = [], []
    for idx, (kind, val) in enumerate(w.parts):
        if kind in ("dyn", "qdyn"):
            return "", False
        if kind in ("sq", "esc"):
            out.append(val)
            unq_skel.append("\x01")
        elif kind == "dq":
            exp = expand_vars(val, state)
            if _UNRESOLVED_DOLLAR_RE.search(exp):
                return "", False
            out.append(exp)
            unq_skel.append("\x01")
        elif kind == "unq":
            if idx == 0 and val.startswith("~"):
                if val != "~" and not val.startswith("~/"):
                    return "", False
                val = expand_home(val)
            exp = expand_vars(val, state)
            if _UNRESOLVED_DOLLAR_RE.search(exp) or any(c in _GLOB_CHARS for c in val):
                return "", False
            out.append(exp)
            unq_skel.append(val)
        else:
            return "", False
    if _BRACE_RE.search("".join(unq_skel)):
        return "", False
    return "".join(out), True


def _is_unq(word, text):
    return isinstance(word, _Word) and word == text and all(k == "unq" for k, _ in word.parts)


def _could_target_role(word, state, role_dirs, loop_role_vars):
    raw = str(word)
    if not raw or not role_dirs:
        return False
    partial = expand_home(expand_vars(raw, state))
    last_dyn = max((partial.rfind(c) for c in "$*?[]}`"), default=-1)
    tail = partial[last_dyn + 1:] if last_dyn >= 0 else partial
    tail_base = tail.rsplit("/", 1)[-1]
    if ("." in tail_base and not tail_base.endswith(".md")) or _ARCHIVE_NAME_RE.search(tail_base):
        return False
    first_dyn = min((partial.find(c) for c in "$*?[{}`" if c in partial), default=-1)
    prefix = partial[:first_dyn] if first_dyn >= 0 else partial
    if "/" in prefix:
        dir_prefix = prefix[:prefix.rfind("/") + 1]
        resolved = os.path.abspath(os.path.normpath(_resolve_abs(dir_prefix, state.cwd)))
        resolved_real = os.path.realpath(resolved)
        for d in role_dirs:
            for cand in (resolved, resolved_real):
                base = cand.rstrip("/")
                anc = base + "/" if base else "/"
                if cand == d or d.startswith(anc):
                    return True
        return False
    if any((m.group(1) or m.group(2)) in loop_role_vars for m in _VAR_REF_RE.finditer(raw)):
        return True
    if "ROLE_DIR" in raw or "role_dir" in raw or "/roles/" in raw or raw.startswith("roles/"):
        return True
    cwd_abs = os.path.abspath(os.path.normpath(state.cwd or ""))
    return cwd_abs in role_dirs or os.path.realpath(cwd_abs) in role_dirs


def _extract_redirs(argv):
    redirs, cmd_words, i, n = [], [], 0, len(argv)
    while i < n:
        w = _plain_word(argv[i])
        lead = w.parts[0][1] if (w.parts and w.parts[0][0] == "unq") else ""
        m = _REDIR_PREFIX_RE.match(lead) if lead else None
        if m is None:
            cmd_words.append(w)
            i += 1
            continue
        fd, op, rest = m.groups()
        tail_parts = ([("unq", rest)] if rest else []) + list(w.parts[1:])
        if tail_parts:
            tgt, i = _Word("".join(p[1] for p in tail_parts), tail_parts), i + 1
        elif i + 1 < n:
            tgt, i = _plain_word(argv[i + 1]), i + 2
        else:
            tgt, i = None, i + 1
        if op == ">&" and fd == "" and tgt is not None and not _FD_DUP_RE.fullmatch(str(tgt)):
            fd, op = "&", "&>"
        redirs.append((fd, op, tgt))
    return redirs, cmd_words


def _split_assignments(cmd_words, state):
    assigns, i = [], 0
    while i < len(cmd_words):
        w = cmd_words[i]
        lead = w.parts[0][1] if (w.parts and w.parts[0][0] == "unq") else ""
        lhs = lead.split("=", 1)[0] if "=" in lead else ""
        if not _VAR_NAME_RE.fullmatch(lhs):
            break
        val, ok = _resolve_word(w, state)
        m = _ASSIGN_RE.match(val) if ok else None
        assigns.append((m.group(1), m.group(2)) if m else (lhs, None))
        i += 1
    return assigns, cmd_words[i:]


def _decode_escape_at(s, i, stop_on_c=False):
    """Decode one backslash escape starting at `i` (where `s[i] == '\\\\'`). Return `(bytes, next_i, stopped)`."""
    n = len(s)
    if i + 1 >= n:
        return b"\\", n, False
    nxt = s[i + 1]
    if stop_on_c and nxt == "c":
        return b"", n, True
    if nxt in _SIMPLE_ESCAPES:
        return bytes([_SIMPLE_ESCAPES[nxt]]), i + 2, False
    if nxt == "x" and i + 2 < n:
        j = i + 2
        while j < min(i + 4, n) and s[j] in "0123456789abcdefABCDEF":
            j += 1
        if j > i + 2:
            return bytes([int(s[i + 2:j], 16)]), j, False
    if nxt in "01234567":
        j = i + 1
        while j < min(i + 4, n) and s[j] in "01234567":
            j += 1
        return bytes([int(s[i + 1:j], 8) & 0xFF]), j, False
    return ("\\" + nxt).encode("utf-8", "surrogateescape"), i + 2, False


def _decode_c_escapes(s, stop_on_c=False):
    out, i, n = bytearray(), 0, len(s)
    while i < n:
        if s[i] == "\\":
            seg, i, stopped = _decode_escape_at(s, i, stop_on_c)
            out.extend(seg)
            if stopped:
                return bytes(out), True
        else:
            out.extend(s[i].encode("utf-8", "surrogateescape"))
            i += 1
    return bytes(out), False


def _eval_echo(args):
    newline, escapes, i = True, False, 0
    while i < len(args) and len(args[i]) >= 2 and args[i][0] == "-" and all(c in "neE" for c in args[i][1:]):
        for c in args[i][1:]:
            if c == "n":
                newline = False
            elif c in "eE":
                escapes = c == "e"
        i += 1
    body = " ".join(args[i:])
    if escapes:
        raw, stopped = _decode_c_escapes(body, stop_on_c=True)
        return raw if stopped else raw + (b"\n" if newline else b"")
    return (body + ("\n" if newline else "")).encode("utf-8", "surrogateescape")


def _eval_printf(args, max_bytes):
    """Evaluate bash `printf`, repeating the format until all arguments are consumed."""
    if not args:
        return b""
    if args[0] == "--":
        args = args[1:]
        if not args:
            return b""
    fmt, rest = args[0], list(args[1:])
    if fmt.startswith("-v"):
        return None
    idx, out, n = 0, bytearray(), len(fmt)
    while True:
        start_idx, i = idx, 0
        while i < n:
            if len(out) > max_bytes:
                return bytes(out)
            ch = fmt[i]
            if ch == "\\":
                seg, i, stopped = _decode_escape_at(fmt, i, stop_on_c=True)
                out.extend(seg)
                if stopped:
                    return bytes(out)
                continue
            if ch == "%":
                if i + 1 >= n:
                    return None
                nxt = fmt[i + 1]
                if nxt == "%":
                    out.append(ord("%"))
                elif nxt in ("s", "b"):
                    val = rest[idx] if idx < len(rest) else ""
                    idx += 1
                    if nxt == "s":
                        out.extend(val.encode("utf-8", "surrogateescape"))
                    else:
                        seg, stopped = _decode_c_escapes(val, stop_on_c=True)
                        out.extend(seg)
                        if stopped:
                            return bytes(out)
                else:
                    return None
                i += 2
                continue
            out.extend(ch.encode("utf-8", "surrogateescape"))
            i += 1
        if idx >= len(rest) or idx == start_idx:
            break
    return bytes(out)


def _is_one_quoted_word(word):
    """True when bash cannot split `word` into several arguments: every part is quoted and no `@` expansion."""
    w = _plain_word(word)
    return all(kind in ("sq", "dq", "esc", "qdyn") for kind, _ in w.parts) and not _SPLITTING_AT_RE.search(str(w))


def _parse_sed_inplace(args):
    """Return `(in_place, sandbox_args, file_indexes, script_index)`; indexes point into `args`.

    `sandbox_args` is None when any argument is unresolved: it could be an option.
    `script_index` is None when `-e`/`-f` gives the script.
    """
    in_place, has_script, sandbox_args, operands, opts_done, j = False, False, [], [], False, 0
    while j < len(args):
        val, ok = args[j]
        if not ok or opts_done:
            operands.append(j)
            j += 1
            continue
        if val == "--":
            opts_done = True
        elif val == "--in-place" or val.startswith("--in-place="):
            in_place = True
        elif val == "--sandbox":
            pass
        elif val in ("--expression", "--file"):
            has_script = True
            sandbox_args.extend([val, (args[j + 1][0] if args[j + 1][1] else None) if j + 1 < len(args) else None])
            j += 1
        elif val.startswith("--expression=") or val.startswith("--file="):
            has_script = True
            sandbox_args.append(val)
        elif val.startswith("--"):
            sandbox_args.append(val)
        elif val.startswith("-") and val != "-":
            flags, keep, skip_next = val[1:], "", False
            for k, ch in enumerate(flags):
                if ch == "i":
                    in_place = True
                    skip_next = k == len(flags) - 1 and j + 1 < len(args) and args[j + 1] == ("", True)
                    break
                if ch in "efl":
                    has_script = has_script or ch in "ef"
                    rest = flags[k + 1:]
                    keep += ch + rest
                    if not rest:
                        sandbox_args.append("-" + keep)
                        keep = ""
                        if j + 1 < len(args):
                            sandbox_args.append(args[j + 1][0] if args[j + 1][1] else None)
                        skip_next = True
                    break
                keep += ch
            if keep:
                sandbox_args.append("-" + keep)
            j += 1 if skip_next else 0
        else:
            operands.append(j)
        j += 1
    if not in_place:
        return False, [], [], None
    script = None
    if not has_script and operands:
        script, operands = operands[0], operands[1:]
        sandbox_args.append(args[script][0])
    if any(not ok for _, ok in args):
        sandbox_args = None
    return True, sandbox_args, operands, script


def _run_sed_sandbox(sandbox_args, before_bytes, cwd=None):
    sed_bin = shutil.which("sed") if (sandbox_args is not None and all(a is not None for a in sandbox_args)) else None
    if not sed_bin:
        return None
    try:
        res = subprocess.run(
            [sed_bin, "--sandbox"] + sandbox_args, input=before_bytes, capture_output=True,
            cwd=(cwd if cwd and os.path.isdir(cwd) else None), timeout=5,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    return res.stdout if res.returncode == 0 else None


def _parse_copy_cmd(prog, args):
    target_dir, operands, opts_done, j = None, [], False, 0
    value_flags = {"cp": "St", "mv": "St", "install": "Stmog"}.get(prog, "St")
    while j < len(args):
        val, ok = args[j]
        j += 1
        if opts_done or not ok:
            operands.append((val, ok))
        elif val == "--":
            opts_done = True
        elif val.startswith("--target-directory="):
            target_dir = (val.split("=", 1)[1], True)
        elif val == "--target-directory":
            target_dir = args[j] if j < len(args) else ("", False)
            j += 1
        elif val == "--suffix":
            j += 1
        elif val.startswith("--"):
            continue
        elif val.startswith("-") and val != "-":
            for k in range(1, len(val)):
                if val[k] in value_flags:
                    v = (val[k + 1:], True) if val[k + 1:] else (args[j] if j < len(args) else ("", False))
                    if not val[k + 1:]:
                        j += 1
                    if val[k] == "t":
                        target_dir = v
                    break
        else:
            operands.append((val, ok))
    if target_dir is not None:
        return [(src, target_dir, True) for src in operands]
    if len(operands) >= 2:
        dst = operands[-1]
        return [(src, dst, dst[1] and (dst[0].endswith("/") or len(operands) > 2)) for src in operands[:-1]]
    return []


def _mask_quoted_redirs(words):
    return [
        "__QUOTED__" if (isinstance(w, _Word) and w.parts and w.parts[0][0] != "unq" and _QUOTED_REDIR_RE.match(str(w))) else str(w)
        for w in words
    ]


def _word_hits_role(word, state, ctx, loop_vars):
    wv, wok = _resolve_word(word, state)
    if wok:
        return _is_role_candidate(_resolve_abs(wv, state.cwd), ctx.role_dirs)
    return ctx.has_roles and _could_target_role(word, state, ctx.role_dirs, loop_vars)


def _stage_writes_to_role(stage, state, ctx, loop_vars):
    redirs, cmd_words = _extract_redirs(stage)
    for _fd, op, tgt in redirs:
        if op in (">", ">>", "&>", "&>>") and tgt is not None and _word_hits_role(tgt, state, ctx, loop_vars):
            return True
    _, rest = _split_assignments(cmd_words, state)
    unwrapped, info = unwrap_runners(rest)
    if not unwrapped:
        return False
    if info["fanout"]:
        return True
    pval, pok = _resolve_word(unwrapped[0], state)
    prog = os.path.basename(pval) if pok else ""
    if (not pok) or prog in _WRITER_PROGS or prog in _SHELL_RUNNERS or prog in ("eval", "find", "flock"):
        return True
    return any(
        _is_role_candidate(_resolve_abs(_resolve_word(_plain_word(wt), state)[0], state.cwd), ctx.role_dirs)
        for wt in command_write_targets(_mask_quoted_redirs(rest))
        if _resolve_word(_plain_word(wt), state)[1]
    )


_FIND_WIDENERS = frozenset({"-o", "-or", "!", "-not", ",", "(", ")", "\\(", "\\)"})
_EXEC_PLAIN_FLAG_RES = {
    "cp": re.compile(r"-[finpuv]+"),
    "mv": re.compile(r"-[finuv]+"),
    "gzip": re.compile(r"-[1-9fkqvn]+|--(?:best|fast|keep|force|quiet|verbose|no-name)"),
    "sed": re.compile(r"-[Einrs]+|-[Einrs]*e"),  # a final e takes the next word, which --sandbox judges
}


def _name_excludes_md(word, fold, state):
    """True when a find -name/-iname pattern cannot match a name ending .md."""
    pat, ok = _resolve_word(word, state)
    if not ok or "\\" in pat:
        return False
    tail = pat[max(pat.rfind(c) for c in "*?]") + 1:]
    if fold:
        tail = tail.lower()
    return "." in tail and not tail.endswith(".md") and not ".md".endswith(tail)


def _exec_keeps_names(prog, args, state):
    """True when prog, run on a non-.md match, cannot derive a .md file from its name."""
    flag_re = _EXEC_PLAIN_FLAG_RES.get(prog)
    if flag_re is None:
        return False
    for word in args:
        if str(word) == "{}":
            continue
        val, ok = _resolve_word(word, state)
        # An unknown word, or an unquoted expansion bash can split, may hide an option or a role path.
        if not ok or "{}" in str(word) or ("$" in str(word) and not _is_one_quoted_word(word)):
            return False
        if val.startswith("-") and not flag_re.fullmatch(val):
            return False
    if prog != "sed":
        return True
    # A sed script can write (w), read (r) or run (e); --sandbox rejects all three.
    sandbox_args = _parse_sed_inplace([_resolve_word(w, state) for w in args])[1]
    return _run_sed_sandbox(sandbox_args, b"", state.cwd) is not None


def _check_find_exec(args_words, state, ctx, loop_vars):
    search_paths, i = [], 0
    while i < len(args_words) and str(args_words[i]) not in ("!", "(", ")") and not str(args_words[i]).startswith("-"):
        search_paths.append(args_words[i])
        i += 1
    covers = False
    for sp in (search_paths or [_plain_word(".")]):
        sv, sok = _resolve_word(sp, state)
        if sok:
            norm = os.path.abspath(os.path.normpath(_resolve_abs(sv, state.cwd)))
            real = os.path.realpath(norm)
            covers = covers or any(c == d or d.startswith(c.rstrip("/") + "/") or c.startswith(d + "/") for d in ctx.role_dirs for c in (norm, real))
        elif ctx.has_roles and _could_target_role(sp, state, ctx.role_dirs, loop_vars):
            covers = True
    plain_and = not any(str(w) in _FIND_WIDENERS for w in args_words)
    no_md = False
    while i < len(args_words):
        raw = str(args_words[i])
        i += 1
        if raw in ("-name", "-iname") and i < len(args_words):
            no_md = no_md or (plain_and and _name_excludes_md(args_words[i], raw == "-iname", state))
            i += 1
            continue
        if raw not in ("-exec", "-execdir", "-ok", "-okdir"):
            continue
        sub = []
        while i < len(args_words):
            tok = str(args_words[i])
            i += 1
            if tok in (";", "+"):
                break
            sub.append(args_words[i - 1])
        unsub, _ = unwrap_runners(sub)
        if not unsub:
            continue
        pval, pok = _resolve_word(unsub[0], state)
        prog = os.path.basename(pval) if pok else ""
        if pok and prog in _SAFE_EXEC_PROGS:
            continue
        if pok and prog == "sed" and not _parse_sed_inplace([_resolve_word(w, state) for w in unsub[1:]])[0]:
            continue
        # -execdir runs in the matched folder, where a relative destination is unknown here.
        harmless = no_md and raw in ("-exec", "-ok") and pok and _exec_keeps_names(prog, unsub[1:], state)
        if (covers and not harmless) or any(_word_hits_role(w, state, ctx, loop_vars) for w in unsub[1:]):
            return _banner_unverifiable(f"find {raw} {prog or str(unsub[0])}", ctx.limit, f"find {raw}")
    return None


def _check_xargs(prog, prog_ok, unwrapped, raw_cmd, stdin_data, info, state, ctx, loop_vars, prev_role):
    if prog_ok and prog in _SAFE_EXEC_PROGS:
        return None
    if prog_ok and prog == "sed" and not _parse_sed_inplace([_resolve_word(w, state) for w in unwrapped[1:]])[0]:
        return None
    src = f"xargs {prog or 'cmd'}"
    if stdin_data is not None and not info.get("arg_file"):
        use_nul = any(str(w) in ("-0", "--null") or (str(w).startswith("-") and not str(w).startswith("--") and "0" in str(w)[1:]) for w in raw_cmd)
        text = stdin_data.decode("utf-8", "replace")
        for item in (text.split("\0") if use_nul else text.split()):
            abs_p = _resolve_abs(item, state.cwd) if item else ""
            if _is_role_candidate(abs_p, ctx.role_dirs):
                msg = _judge_write(abs_p, None, ctx, src)
                if msg:
                    return msg
    for w in unwrapped[1:]:
        wv, wok = _resolve_word(w, state)
        if wok and _is_role_candidate(_resolve_abs(wv, state.cwd), ctx.role_dirs):
            msg = _judge_write(_resolve_abs(wv, state.cwd), None, ctx, src)
            if msg:
                return msg
        elif (not wok) and (stdin_data is None or info.get("arg_file")) and ctx.has_roles and _could_target_role(w, state, ctx.role_dirs, loop_vars):
            return _banner_unverifiable(str(w), ctx.limit, src)
    if stdin_data is None or info.get("arg_file"):
        cwd_abs = os.path.abspath(os.path.normpath(state.cwd or ""))
        if prev_role or (ctx.has_roles and (cwd_abs in ctx.role_dirs or os.path.realpath(cwd_abs) in ctx.role_dirs)):
            return _banner_unverifiable(f"xargs {prog or str(unwrapped[0])}", ctx.limit, src)
    return None


def _judge_output_redir(fd, op, tgt, stdout_data, stderr_data, state, ctx, loop_vars):
    if op not in (">", ">>", "&>", "&>>") or tgt is None:
        return None
    tval, tok = _resolve_word(tgt, state)
    if not tok:
        return _banner_unverifiable(str(tgt), ctx.limit, f"redirect {op}") if (ctx.has_roles and _could_target_role(tgt, state, ctx.role_dirs, loop_vars)) else None
    abs_t = _resolve_abs(tval, state.cwd)
    if not _is_role_candidate(abs_t, ctx.role_dirs):
        return None
    data = stderr_data if fd == "2" else (stdout_data if (fd != "&" and op not in ("&>", "&>>")) else (stdout_data if (stdout_data is not None and stderr_data == b"") else None))
    if op in (">>", "&>>") and data is not None:
        before_b, rok = _read_virtual(abs_t, ctx.vfiles)
        if rok and before_b is not None:
            br = _role_from_bytes(before_b)
            if br:
                ctx.known_roles[_canon_key(abs_t)] = br
        after_bytes = (before_b or b"") + data if rok else None
    else:
        after_bytes = data
    return _judge_write(abs_t, after_bytes, ctx, f"redirect {op}")


def _eval_writer(prog, args_words, resolved_pairs, stdin_data, state, ctx, loop_vars):
    """Handle `tee`, `sed -i`, `cp`, `mv`, `install`. Return `(handled, stdout_data, block_msg)`."""
    if prog == "tee":
        append_mode, targets, opts_done = False, [], False
        for idx_a, (v, ok) in enumerate(resolved_pairs):
            if not opts_done and ok and v == "--":
                opts_done = True
            elif not opts_done and ok and v.startswith("-") and v != "-":
                append_mode = append_mode or ("a" in v[1:])
            else:
                targets.append((v, ok, args_words[idx_a]))
        for tval, tok, raw_t in targets:
            if not tok:
                if ctx.has_roles and _could_target_role(raw_t, state, ctx.role_dirs, loop_vars):
                    return True, stdin_data, _banner_unverifiable(str(raw_t), ctx.limit, "tee")
                continue
            abs_t = _resolve_abs(tval, state.cwd)
            if not _is_role_candidate(abs_t, ctx.role_dirs):
                continue
            if stdin_data is None:
                after = None
            elif append_mode:
                before_b, rok = _read_virtual(abs_t, ctx.vfiles)
                after = (before_b or b"") + stdin_data if rok else None
            else:
                after = stdin_data
            msg = _judge_write(abs_t, after, ctx, "tee -a" if append_mode else "tee")
            if msg:
                return True, stdin_data, msg
        return True, stdin_data, None

    if prog == "sed":
        in_place, sandbox_args, files, script = _parse_sed_inplace(resolved_pairs)
        if not in_place:
            return False, None, None
        # An unresolved script that can split may carry a file name with it.
        if script is not None and not resolved_pairs[script][1] and not _is_one_quoted_word(args_words[script]):
            files = [script] + files
        for i in files:
            fval, fok = resolved_pairs[i]
            if not fok:
                if ctx.has_roles and _could_target_role(args_words[i], state, ctx.role_dirs, loop_vars):
                    return True, None, _banner_unverifiable(str(args_words[i]), ctx.limit, "sed -i")
                continue
            abs_f = _resolve_abs(fval, state.cwd)
            if not _is_role_candidate(abs_f, ctx.role_dirs):
                continue
            before_b, rok = _read_virtual(abs_f, ctx.vfiles)
            after_b = _run_sed_sandbox(sandbox_args, before_b, cwd=state.cwd) if (rok and before_b is not None) else None
            msg = _judge_write(abs_f, after_b, ctx, "sed -i")
            if msg:
                return True, None, msg
        return True, None, None

    if prog in ("cp", "mv", "install"):
        for (sval, sok), (dval, dok), is_dir_hint in _parse_copy_cmd(prog, resolved_pairs):
            if not dok:
                continue
            abs_d = _resolve_abs(dval, state.cwd)
            if is_dir_hint or os.path.isdir(abs_d):
                if not sok:
                    if ctx.has_roles and abs_d in ctx.role_dirs:
                        return True, None, _banner_unverifiable(abs_d, ctx.limit, prog)
                    continue
                abs_d = os.path.normpath(os.path.join(abs_d, os.path.basename(sval)))
            if _is_role_candidate(abs_d, ctx.role_dirs):
                after_b = _read_source(_resolve_abs(sval, state.cwd), ctx) if sok else None
                msg = _judge_write(abs_d, after_b, ctx, prog)
                if msg:
                    return True, None, msg
            if prog == "mv" and sok:
                ctx.vfiles[_canon_key(_resolve_abs(sval, state.cwd))] = None
        return True, None, None

    return False, None, None


def _read_cat(resolved_pairs, stdin_data, state, ctx):
    file_args, skip_opts = [], False
    for v, ok in resolved_pairs:
        if not skip_opts and ok and v == "--":
            skip_opts = True
        elif not skip_opts and ok and v.startswith("-") and v != "-":
            continue
        else:
            file_args.append((v, ok))
    if not file_args:
        return stdin_data
    buf = bytearray()
    for v, ok in file_args:
        if not ok:
            return None
        b = stdin_data if v == "-" else _read_source(_resolve_abs(v, state.cwd), ctx)
        if b is None:
            return None
        buf.extend(b)
        if len(buf) >= ctx.src_cap:
            break
    return bytes(buf)


def _quote_for_wrap(word):
    s = str(word)
    if not s:
        return "''"
    return s if all(c.isalnum() or c in "-_./:=@" for c in s) else "'" + s.replace("'", "'\\''") + "'"


def _judge_substitutions(words, state, ctx, depth, loop_vars):
    for w in words:
        if not isinstance(w, _Word):
            continue
        for kind, raw in w.parts:
            if kind not in ("dyn", "qdyn"):
                continue
            for start, end, in_single in substitution_span_offsets(raw):
                if in_single or end is None:
                    continue
                inner = raw[start:end]
                if not _BASH_PREFILTER_RE.search(inner):
                    continue
                inner_rw, inner_bodies = rename_heredocs(inner)
                msg = _judge_bash_text(inner_rw, state.copy(), ctx, inner_bodies, depth + 1, set(loop_vars))
                if msg:
                    return msg
    return None


def _judge_bash_text(cmd, state, ctx, bodies, depth, loop_vars=None):
    if depth > _MAX_WRAPPER_DEPTH:
        return None
    loop_vars = set() if loop_vars is None else loop_vars
    pieces, cur = [], []
    for tok in _rich_tokens(cmd):
        if isinstance(tok, _Op) and tok not in _PIPE_OPS:
            pieces.append(cur)
            cur = []
        else:
            cur.append(tok)
    if cur:
        pieces.append(cur)

    exec_stdout = exec_stderr = None
    group_stack = []
    for piece in pieces:
        if not piece:
            continue
        if _is_unq(piece[0], "}") and group_stack:
            grp_out, grp_err, grp_ok = group_stack.pop()
            for fd, op, tgt in (_extract_redirs(piece[1:])[0] if len(piece) > 1 else ()):
                msg = _judge_output_redir(fd, op, tgt, bytes(grp_out) if grp_ok else None, bytes(grp_err) if grp_ok else None, state, ctx, loop_vars)
                if msg:
                    return msg
            continue

        idx = 0
        while idx < len(piece) and not isinstance(piece[idx], _Op):
            w = piece[idx]
            if _is_unq(w, "{"):
                group_stack.append([bytearray(), bytearray(), True])
            elif _is_unq(w, "for") or _is_unq(w, "select"):
                if idx + 1 < len(piece) and not isinstance(piece[idx + 1], _Op):
                    vname = str(piece[idx + 1])
                    state.vars[vname] = None
                    in_pos = next((j for j in range(idx + 2, len(piece)) if _is_unq(piece[j], "in")), None)
                    if in_pos is not None:
                        if any(_word_hits_role(it, state, ctx, loop_vars) for it in piece[in_pos + 1:] if not isinstance(it, _Op)):
                            loop_vars.add(vname)
                    else:
                        cwd_abs = os.path.abspath(os.path.normpath(state.cwd or ""))
                        if cwd_abs in ctx.role_dirs or os.path.realpath(cwd_abs) in ctx.role_dirs:
                            loop_vars.add(vname)
                break
            elif not any(_is_unq(w, kw) for kw in _SKIP_KEYWORDS):
                break
            idx += 1
        if _is_unq(piece[0], "for") or _is_unq(piece[0], "select"):
            msg = _judge_substitutions(piece, state, ctx, depth, loop_vars)
            if msg:
                return msg
            continue

        for pipe in _pipelines(piece):
            piped_data, pipe_role = None, False
            for si, stage in enumerate(pipe):
                msg = _judge_substitutions(stage, state, ctx, depth, loop_vars)
                if msg:
                    return msg
                redirs, cmd_words = _extract_redirs(stage)
                assigns, rest = _split_assignments(cmd_words, state)
                if not rest and not redirs:
                    for k, v in assigns:
                        state.vars[k] = v
                    continue
                needs_stdout = bool(exec_stdout or group_stack) or any(_stage_writes_to_role(later, state, ctx, loop_vars) for later in pipe[si:])
                pipe_role = pipe_role or any(_word_hits_role(w, state, ctx, loop_vars) for w in rest)
                unwrapped, info = unwrap_runners(rest)
                st = effective_state(state, info)
                if assigns and unwrapped:
                    st = st.copy()
                    for k, v in assigns:
                        st.vars[k] = v

                # Persistent `exec > role.md` redirects.
                if not unwrapped and "exec" in info["runners"] and redirs:
                    for fd, op, tgt in redirs:
                        if op not in (">", ">>", "&>", "&>>") or tgt is None:
                            continue
                        tval, tok = _resolve_word(tgt, st)
                        if not tok:
                            if ctx.has_roles and _could_target_role(tgt, st, ctx.role_dirs, loop_vars):
                                return _banner_unverifiable(str(tgt), ctx.limit, f"exec {op}")
                            continue
                        abs_t = _resolve_abs(tval, st.cwd)
                        if not _is_role_candidate(abs_t, ctx.role_dirs):
                            continue
                        if fd not in ("", "1", "2", "&"):
                            return _banner_unverifiable(abs_t, ctx.limit, f"exec {fd}{op}")
                        key = _canon_key(abs_t)
                        if key not in ctx.known_roles:
                            b, ok = _read_virtual(abs_t, ctx.vfiles)
                            br = _role_from_bytes(b) if (ok and b is not None) else ""
                            if br:
                                ctx.known_roles[key] = br
                        if op in (">", "&>"):
                            msg = _judge_write(abs_t, b"", ctx, f"exec {op}")
                            if msg:
                                return msg
                        if fd in ("", "1", "&") or op in ("&>", "&>>"):
                            exec_stdout = abs_t
                        if fd in ("2", "&") or op in ("&>", "&>>"):
                            exec_stderr = abs_t
                    continue

                stdin_data = piped_data
                for _fd, op, tgt in redirs:
                    if op in ("<<", "<<-"):
                        m = _HEREDOC_WORD_RE.match(str(tgt)) if tgt is not None else None
                        lit, bstr = bodies.get(m.group(1), (False, "")) if m else (False, "")
                        stdin_data = bstr.encode("utf-8", "surrogateescape") if (m and lit) else None
                    elif op == "<<<":
                        wval, wok = _resolve_word(tgt, st) if tgt is not None else ("", False)
                        stdin_data = (wval + "\n").encode("utf-8", "surrogateescape") if wok else None
                    elif op == "<":
                        wval, wok = _resolve_word(tgt, st) if (needs_stdout and tgt is not None) else ("", False)
                        stdin_data = _read_source(_resolve_abs(wval, st.cwd), ctx) if wok else None

                prog_val, prog_ok = _resolve_word(unwrapped[0], st) if unwrapped else ("", True)
                prog = os.path.basename(prog_val) if (unwrapped and prog_ok) else ""
                args_words = unwrapped[1:] if unwrapped else []

                # Unknown wrapped command naming a role file -> unverifiable.
                if info["runners"] and unwrapped and not prog_ok:
                    for w in args_words:
                        if _word_hits_role(w, st, ctx, loop_vars):
                            wv, wok = _resolve_word(w, st)
                            msg = _judge_write(_resolve_abs(wv, st.cwd), None, ctx, "wrapped cmd") if wok else _banner_unverifiable(str(w), ctx.limit, "wrapped cmd")
                            if msg:
                                return msg

                if info["fanout"] and unwrapped:
                    msg = _check_xargs(prog, prog_ok, unwrapped, rest, stdin_data, info, st, ctx, loop_vars, pipe_role)
                    if msg:
                        return msg
                    piped_data = None
                    continue

                if prog_ok and prog in ("cd", "pushd", "popd"):
                    res_a = [_resolve_word(w, st) for w in args_words]
                    if all(ok for _, ok in res_a):
                        apply_dir_builtin([prog] + [v for v, _ in res_a], state)
                    elif prog == "cd" and args_words:
                        state.cwd, state.unknown = state.payload_cwd, True
                    piped_data = b""
                    continue
                if prog_ok and prog in ("export", "declare", "typeset", "local"):
                    for w in args_words:
                        v, ok = _resolve_word(w, st)
                        m = _ASSIGN_RE.match(v) if (ok and not v.startswith("-")) else None
                        if m:
                            state.vars[m.group(1)] = m.group(2)
                    piped_data = b""
                    continue
                if prog_ok and prog == "unset":
                    for w in args_words:
                        v, ok = _resolve_word(w, st)
                        if ok and not v.startswith("-"):
                            state.vars.pop(v, None)
                    piped_data = b""
                    continue

                if prog_ok and (prog in _SHELL_RUNNERS or prog in ("eval", "flock")):
                    for inner in wrapped_command_strings(" ".join(_quote_for_wrap(w) for w in unwrapped)):
                        inner_rw, inner_bodies = rename_heredocs(inner)
                        msg = _judge_bash_text(inner_rw, state if prog == "eval" else st.copy(), ctx, inner_bodies, depth + 1, set(loop_vars))
                        if msg:
                            return msg
                    piped_data = None
                    continue

                if prog_ok and prog == "find":
                    msg = _check_find_exec(args_words, st, ctx, loop_vars)
                    if msg:
                        return msg

                resolved_pairs = [_resolve_word(w, st) for w in args_words]
                stdout_data, stderr_data, handled = None, None, False
                if not unwrapped or (prog_ok and prog in (":", "true", "false")):
                    stdout_data = stderr_data = b""
                elif prog_ok and prog == "echo" and all(ok for _, ok in resolved_pairs):
                    stdout_data, stderr_data = _eval_echo([v for v, _ in resolved_pairs]), b""
                elif prog_ok and prog == "printf" and all(ok for _, ok in resolved_pairs):
                    res = _eval_printf([v for v, _ in resolved_pairs], ctx.src_cap)
                    if res is not None:
                        stdout_data, stderr_data = res, b""
                elif prog_ok and prog == "cat" and needs_stdout:
                    stdout_data = _read_cat(resolved_pairs, stdin_data, st, ctx)
                elif prog_ok:
                    handled, stdout_data, msg = _eval_writer(prog, args_words, resolved_pairs, stdin_data, st, ctx, loop_vars)
                    if msg:
                        return msg

                if not handled and prog not in ("echo", "printf", "cat", "find", ":", "true", "false"):
                    for wt in command_write_targets(_mask_quoted_redirs(rest)):
                        wval, wok = _resolve_word(_plain_word(wt), st)
                        if wok and _is_role_candidate(_resolve_abs(wval, st.cwd), ctx.role_dirs):
                            msg = _judge_write(_resolve_abs(wval, st.cwd), None, ctx, prog or "write")
                            if msg:
                                return msg

                has_out = has_err = False
                for fd, op, tgt in redirs:
                    if op in (">", ">>", "&>", "&>>"):
                        has_out = has_out or fd in ("", "1", "&") or op in ("&>", "&>>")
                        has_err = has_err or fd in ("2", "&") or op in ("&>", "&>>")
                        msg = _judge_output_redir(fd, op, tgt, stdout_data, stderr_data, st, ctx, loop_vars)
                        if msg:
                            return msg

                if si == len(pipe) - 1:
                    if exec_stdout and not has_out:
                        before_b, rok = _read_virtual(exec_stdout, ctx.vfiles)
                        after_b = (before_b or b"") + stdout_data if (rok and stdout_data is not None) else None
                        msg = _judge_write(exec_stdout, after_b, ctx, "exec >")
                        if msg:
                            return msg
                    if exec_stderr and not has_err and exec_stderr != exec_stdout:
                        before_b, rok = _read_virtual(exec_stderr, ctx.vfiles)
                        after_b = (before_b or b"") + stderr_data if (rok and stderr_data is not None) else None
                        msg = _judge_write(exec_stderr, after_b, ctx, "exec 2>")
                        if msg:
                            return msg
                    if group_stack and not has_out:
                        grp = group_stack[-1]
                        if stdout_data is None:
                            grp[2] = False
                        elif grp[2]:
                            grp[0].extend(stdout_data)
                            if len(grp[0]) > ctx.src_cap:
                                grp[2] = False
                piped_data = stdout_data
    return None


def _check_bash(tin, cwd, ctx):
    cmd = json_fields.s(tin.get("command"))
    if not cmd or not _BASH_PREFILTER_RE.search(cmd):
        return allow
    start_cwd = cwd or os.getcwd()
    state = State(start_cwd, {}, start_cwd)
    rewritten, bodies = rename_heredocs(cmd)
    msg = _judge_bash_text(rewritten, state, ctx, bodies, 0)
    return (2, "", msg) if msg else allow


def check(payload_text):
    try:
        limit = _size_limit()
        if limit is None:
            return allow
        configured_dir, role_dirs = _role_dir_info()
        if not role_dirs:
            return allow
        fields = _fields(payload_text)
        if fields is None:
            return allow
        tool_name, tin, cwd = fields
        ctx = _Ctx(configured_dir, role_dirs, limit)
        if tool_name == "Bash":
            return _check_bash(tin, cwd, ctx)
        if tool_name in ("Write", "Edit", "MultiEdit", "NotebookEdit"):
            return _check_edit_tool(tool_name, tin, cwd, ctx)
        return allow
    except Exception:
        return allow
