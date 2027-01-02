"""Shared pure, stateless Bash content-walk helpers (TASK-73).

Tokenization, word resolution, redirection extraction, leading assignment
splitting, C-escape decoding, echo/printf evaluation, and copy/move/install
argument parsing shared by `role-file-size-guard` and `memory-route-gate`.
"""

import os
import re

from shell_quotes import _Op, _scan, masked_view, strip_heredoc_bodies
from shell_state import expand_home, expand_vars

VAR_NAME_RE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
ASSIGN_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$", re.S)
UNRESOLVED_DOLLAR_RE = re.compile(r"\$(?:[A-Za-z0-9_@*#?$!-]|\{|\()")
BRACE_RE = re.compile(r"\{[^{}]*(?:,|\.\.)[^{}]*\}")
GLOB_CHARS = frozenset("*?[")
FD_DUP_RE = re.compile(r"^(?:\d+|-|\d+-)$")
REDIR_PREFIX_RE = re.compile(r"^(\d*|&)(<<<|<<-?|<>|>>|>&|&>>?|&>|<|>)(.*)$")
SIMPLE_ESCAPES = {
    "a": 7,
    "b": 8,
    "e": 27,
    "E": 27,
    "f": 12,
    "n": 10,
    "r": 13,
    "t": 9,
    "v": 11,
    "\\": 92,
}
SKIP_KEYWORDS = frozenset({"!", "then", "do", "else", "elif", "if", "while", "until"})
WORD_SEPS = frozenset(";\n|&()")
SHELL_RUNNERS = frozenset({"bash", "sh", "zsh", "dash", "ksh"})
MAX_WRAPPER_DEPTH = 6


class Word(str):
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


def plain_word(text):
    if isinstance(text, Word):
        return text
    return Word(text, (("sq", text),))


def is_unq(word, text):
    return (
        isinstance(word, Word)
        and word == text
        and all(kind == "unq" for kind, _ in word.parts)
    )


def lhs_var(word):
    """Return leading unquoted `VAR=` name if valid, else empty string."""
    if not isinstance(word, Word) or not word.parts:
        return ""
    kind, val = word.parts[0]
    if kind != "unq" or "=" not in val:
        return ""
    lhs = val.split("=", 1)[0]
    return lhs if VAR_NAME_RE.fullmatch(lhs) else ""


def normalize_clobber(text):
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


def rich_tokens(text):
    """Tokenize via `shell_quotes._scan`, keeping quote/escape parts per word and
    attaching unquoted `$(...)` / backtick spans as `('dyn', ...)` parts."""
    cleaned = normalize_clobber(strip_heredoc_bodies(text))
    events = list(_scan(cleaned))
    tokens = []
    parts = []
    started = False

    def flush():
        nonlocal started, parts
        if started:
            tokens.append(Word("".join(p[1] for p in parts), parts))
            started = False
            parts = []

    def char_at(idx):
        if 0 <= idx < len(events) and events[idx][0] == "char":
            return events[idx][1]
        return None

    k = 0
    n = len(events)
    while k < n:
        kind, payload, pos, ctx_t = events[k]
        ck = ctx_t[0]
        if kind == "char" and payload == "$" and char_at(k + 1) == "(":
            started = True
            depth = 1
            j = k + 2
            while j < n and depth > 0:
                ek, ep, epos, ectx = events[j]
                if ek == "char" and ectx[0] in ("subst", "arith_subst", "arith"):
                    if ep == "(":
                        depth += 1
                    elif ep == ")":
                        depth -= 1
                if depth == 0:
                    parts.append(("dyn", cleaned[pos : epos + 1]))
                    k = j + 1
                    break
                j += 1
            else:
                parts.append(("dyn", cleaned[pos:]))
                k = n
            continue
        if kind == "char" and payload == "`":
            started = True
            j = k + 1
            while j < n:
                if (
                    events[j][0] == "char"
                    and events[j][1] == "`"
                    and events[j][3][0] != "backtick"
                ):
                    parts.append(("dyn", cleaned[pos : events[j][2] + 1]))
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
            opener = cleaned[pos : pos + 2]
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
            prev_ch = char_at(k - 1) or ""
            redirect_amp = payload == "&" and (prev_ch in ("<", ">") or nxt == ">")
            if payload in " \t\r":
                flush()
            elif payload in WORD_SEPS and not redirect_amp:
                flush()
                op = payload
                if (
                    (payload == "|" and nxt in ("|", "&"))
                    or (payload == "&" and nxt == "&")
                    or (payload == ";" and nxt in (";", "&"))
                ):
                    op = payload + nxt
                    k += 1
                tokens.append(_Op(op))
            else:
                started = True
                parts.append(("unq", payload))
        k += 1
    flush()
    return tokens


def resolve_word(word, state, *, require_home=False):
    """Resolve a `Word` via `shell_state.expand_vars`/`expand_home`; reject dyn, unresolved `$`, globs, braces."""
    w = plain_word(word)
    if not w.parts:
        return "", True
    out = []
    unq_skel = []
    for idx, (kind, val) in enumerate(w.parts):
        if kind in ("dyn", "qdyn"):
            return "", False
        if kind in ("sq", "esc"):
            out.append(val)
            unq_skel.append("\x01")
        elif kind == "dq":
            exp = expand_vars(val, state)
            if UNRESOLVED_DOLLAR_RE.search(exp):
                return "", False
            out.append(exp)
            unq_skel.append("\x01")
        elif kind == "unq":
            if idx == 0 and val.startswith("~"):
                if val != "~" and not val.startswith("~/"):
                    return "", False
                if require_home and not os.environ.get("HOME", ""):
                    return "", False
                val = expand_home(val)
            exp = expand_vars(val, state)
            if UNRESOLVED_DOLLAR_RE.search(exp) or any(c in GLOB_CHARS for c in val):
                return "", False
            out.append(exp)
            unq_skel.append(val)
        else:
            return "", False
    if BRACE_RE.search("".join(unq_skel)):
        return "", False
    return "".join(out), True


def extract_redirs(argv):
    redirs = []
    cmd_words = []
    i = 0
    n = len(argv)
    while i < n:
        w = plain_word(argv[i])
        lead = w.parts[0][1] if (w.parts and w.parts[0][0] == "unq") else ""
        m = REDIR_PREFIX_RE.match(lead) if lead else None
        if m is None:
            cmd_words.append(w)
            i += 1
            continue
        fd, op, rest = m.groups()
        tail_parts = ([("unq", rest)] if rest else []) + list(w.parts[1:])
        if tail_parts:
            tgt = Word("".join(p[1] for p in tail_parts), tail_parts)
            i += 1
        elif i + 1 < n:
            tgt = plain_word(argv[i + 1])
            i += 2
        else:
            tgt = None
            i += 1
        if op == ">&" and fd == "" and tgt is not None and not FD_DUP_RE.fullmatch(str(tgt)):
            fd = "&"
            op = "&>"
        redirs.append((fd, op, tgt))
    return redirs, cmd_words


def split_assignments(cmd_words, state, *, require_home=False):
    assigns = []
    i = 0
    while i < len(cmd_words):
        w = cmd_words[i]
        lhs = lhs_var(w)
        if not lhs:
            break
        val, ok = resolve_word(w, state, require_home=require_home)
        m = ASSIGN_RE.match(val) if ok else None
        if m:
            assigns.append((m.group(1), m.group(2)))
        else:
            assigns.append((lhs, None))
        i += 1
    return assigns, cmd_words[i:]


def decode_escape_at(s, i, stop_on_c=False):
    """Decode one backslash escape starting at `i` (where `s[i] == '\\\\'`). Return `(bytes, next_i, stopped)`."""
    n = len(s)
    if i + 1 >= n:
        return b"\\", n, False
    nxt = s[i + 1]
    if stop_on_c and nxt == "c":
        return b"", n, True
    if nxt in SIMPLE_ESCAPES:
        return bytes([SIMPLE_ESCAPES[nxt]]), i + 2, False
    if nxt == "x" and i + 2 < n:
        j = i + 2
        while j < min(i + 4, n) and s[j] in "0123456789abcdefABCDEF":
            j += 1
        if j > i + 2:
            return bytes([int(s[i + 2 : j], 16)]), j, False
    if nxt in "01234567":
        j = i + 1
        while j < min(i + 4, n) and s[j] in "01234567":
            j += 1
        return bytes([int(s[i + 1 : j], 8) & 0xFF]), j, False
    return ("\\" + nxt).encode("utf-8", "surrogateescape"), i + 2, False


def decode_c_escapes(s, stop_on_c=False):
    out = bytearray()
    i = 0
    n = len(s)
    while i < n:
        if s[i] == "\\":
            seg, i, stopped = decode_escape_at(s, i, stop_on_c)
            out.extend(seg)
            if stopped:
                return bytes(out), True
        else:
            out.extend(s[i].encode("utf-8", "surrogateescape"))
            i += 1
    return bytes(out), False


def eval_echo(args):
    newline = True
    escapes = False
    i = 0
    while (
        i < len(args)
        and len(args[i]) >= 2
        and args[i][0] == "-"
        and all(c in "neE" for c in args[i][1:])
    ):
        for c in args[i][1:]:
            if c == "n":
                newline = False
            elif c in "eE":
                escapes = c == "e"
        i += 1
    body = " ".join(args[i:])
    if escapes:
        raw, stopped = decode_c_escapes(body, stop_on_c=True)
        if stopped or not newline:
            return raw
        return raw + b"\n"
    suffix = "\n" if newline else ""
    return (body + suffix).encode("utf-8", "surrogateescape")


def eval_echo_pairs(pairs, unresolved_sentinel=None):
    """Evaluate bash `echo` over `(val, ok)` pairs, substituting `unresolved_sentinel` when given."""
    newline = True
    escapes = False
    i = 0
    while i < len(pairs):
        val, ok = pairs[i]
        if not ok or len(val) < 2 or val[0] != "-" or not all(c in "neE" for c in val[1:]):
            break
        for c in val[1:]:
            if c == "n":
                newline = False
            elif c in "eE":
                escapes = c == "e"
        i += 1
    items = []
    for val, ok in pairs[i:]:
        if ok:
            items.append(val)
        elif unresolved_sentinel is not None:
            items.append(unresolved_sentinel)
        else:
            return None
    body = " ".join(items)
    if escapes:
        raw, stopped = decode_c_escapes(body, stop_on_c=True)
        text = raw.decode("utf-8", "replace")
        if stopped or not newline:
            return text
        return text + "\n"
    if newline:
        return body + "\n"
    return body


def eval_printf(args, max_bytes):
    """Evaluate bash `printf`, repeating the format until all arguments are consumed."""
    if not args:
        return b""
    if args[0] == "--":
        args = args[1:]
        if not args:
            return b""
    fmt = args[0]
    rest = list(args[1:])
    if fmt.startswith("-v"):
        return None
    idx = 0
    out = bytearray()
    n = len(fmt)
    while True:
        start_idx = idx
        i = 0
        while i < n:
            if len(out) > max_bytes:
                return bytes(out)
            ch = fmt[i]
            if ch == "\\":
                seg, i, stopped = decode_escape_at(fmt, i, stop_on_c=True)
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
                        seg, stopped = decode_c_escapes(val, stop_on_c=True)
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


def eval_printf_pairs(pairs, max_bytes, unresolved_sentinel):
    """Evaluate bash `printf` over `(val, ok)` pairs, emitting `unresolved_sentinel` for unresolved args."""
    if pairs and pairs[0] == ("--", True):
        pairs = pairs[1:]
    if not pairs:
        return ""
    fmt, fmt_ok = pairs[0]
    if not fmt_ok or fmt.startswith("-v"):
        return None
    rest = pairs[1:]
    idx = 0
    out = []
    total = 0
    n = len(fmt)
    while True:
        start_idx = idx
        i = 0
        while i < n:
            if total > max_bytes:
                return "".join(out)
            ch = fmt[i]
            if ch == "\\":
                seg, i, stopped = decode_escape_at(fmt, i, stop_on_c=True)
                piece = seg.decode("utf-8", "replace")
                out.append(piece)
                total += len(piece)
                if stopped:
                    return "".join(out)
                continue
            if ch == "%":
                if i + 1 >= n:
                    return None
                nxt = fmt[i + 1]
                if nxt == "%":
                    out.append("%")
                    total += 1
                elif nxt in ("s", "b"):
                    if idx < len(rest):
                        val, ok = rest[idx]
                        idx += 1
                    else:
                        val, ok = "", True
                    if not ok:
                        out.append(unresolved_sentinel)
                        total += len(unresolved_sentinel)
                    elif nxt == "s":
                        out.append(val)
                        total += len(val)
                    else:
                        seg, stopped = decode_c_escapes(val, stop_on_c=True)
                        piece = seg.decode("utf-8", "replace")
                        out.append(piece)
                        total += len(piece)
                        if stopped:
                            return "".join(out)
                else:
                    return None
                i += 2
                continue
            out.append(ch)
            total += 1
            i += 1
        if idx >= len(rest) or idx == start_idx:
            break
    return "".join(out)


def parse_copy_cmd(prog, args):
    """Parse `cp`/`mv`/`install` args into 4-tuples `(src, dst, is_dir_hint, no_tdir)`."""
    target_dir = None
    no_tdir = False
    inst_dir = False
    operands = []
    opts_done = False
    j = 0
    value_flags = "Stmog" if prog == "install" else "St"
    while j < len(args):
        val, ok = args[j]
        j += 1
        if opts_done or not ok or val == "-" or not val.startswith("-"):
            operands.append((val, ok))
            continue
        if val == "--":
            opts_done = True
            continue
        if val.startswith("--target-directory="):
            target_dir = (val.split("=", 1)[1], True)
            continue
        if val == "--target-directory":
            target_dir = args[j] if j < len(args) else ("", False)
            j += 1
            continue
        if val == "--no-target-directory":
            no_tdir = True
            continue
        if prog == "install" and val == "--directory":
            inst_dir = True
            continue
        if val == "--suffix" or (prog == "install" and val in ("--mode", "--owner", "--group")):
            j += 1
            continue
        if val.startswith("--"):
            continue
        for k in range(1, len(val)):
            ch = val[k]
            if ch == "T":
                no_tdir = True
            elif prog == "install" and ch == "d":
                inst_dir = True
            elif ch in value_flags:
                if val[k + 1 :]:
                    flag_val = (val[k + 1 :], True)
                else:
                    flag_val = args[j] if j < len(args) else ("", False)
                    j += 1
                if ch == "t":
                    target_dir = flag_val
                break
    if inst_dir:
        return []
    if target_dir is not None:
        return [(src, target_dir, True, False) for src in operands]
    if len(operands) >= 2:
        dst = operands[-1]
        is_dir = (not no_tdir) and dst[1] and (dst[0].endswith("/") or len(operands) > 2)
        return [(src, dst, is_dir, no_tdir) for src in operands[:-1]]
    return []


def quote_for_wrap(word):
    s = str(word)
    if not s:
        return "''"
    if all(c.isalnum() or c in "-_./:=@" for c in s):
        return s
    return "'" + s.replace("'", "'\\''") + "'"
