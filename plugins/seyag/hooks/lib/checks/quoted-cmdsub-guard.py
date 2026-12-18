"""quoted-cmdsub-guard check module (TASK-438 event bundle).

`check(payload_text)` reproduces, byte for byte, what hooks/quoted-cmdsub-
guard.sh printed and exited before its inline python moved here: the jq field
read (a MISSING or empty tool_name proceeds to the command read; a non-empty
non-"Bash" tool_name allows; null and false read as empty), the tokenizer and
its helpers verbatim (Word/_decode_dq_shallow, the _scan_* family, the
heredoc/printf/date safety classes, unwrap_command with its
SYG_ALLOW_QUOTED_CMDSUB=1 command-PREFIX bypass untouched, the
git/gh/claude-role message-argument extractors), and the 8-line verdict under
"QUOTED-CMDSUB GUARD:" returned as stderr bytes, the old wrapper's
`printf '%s\n' "$RESULT" >&2` output. The backtick/`$(` case prefilter stays
in the wrapper AND is reproduced by the tokenizer itself (a command with
neither has nothing to inspect). Only Python stdlib is imported at module
top; json_fields rides the loader (both runners hold hooks/lib on sys.path
around check()).

Fail-open like the old wrapper (`2>/dev/null) || exit 0`): unparsable input
or command, a tokenizer failure, or any internal error -> (0, "", ""). The
SYG_ALLOW_QUOTED_CMDSUB=1 ENV bypass is honored here too (checked at the top
of check(), before parsing), because bundle mode never runs the wrapper's
early exit.

EXTRA_CMDS comes from SYG_QUOTED_CMDSUB_CMDS in the environment (was the
wrapper's argv), read once at module load — the env of a bundle process is
the hook event's env, constant across its members.
"""

import json
import os
import re
import sys

import json_fields

SQ = "\x27"
DQ = "\""

extra_raw = os.environ.get("SYG_QUOTED_CMDSUB_CMDS") or ""
EXTRA_CMDS = {
    os.path.basename(tok)
    for tok in re.split(r"[\s,]+", extra_raw.strip())
    if tok
}

ASSIGN_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$")
RESERVED_OPENERS = frozenset((
    "if", "then", "elif", "else", "fi", "do", "done", "while", "until",
    "!", "{", "}", "time",
))

GIT_VAL_GLOBAL = frozenset((
    "-C", "-c", "--git-dir", "--work-tree", "--namespace",
    "--super-prefix", "--config-env", "--attr-source",
))
GIT_COMMIT_VAL_LONG = frozenset((
    "--file", "--reuse-message", "--reedit-message", "--fixup",
    "--squash", "--author", "--date", "--template", "--cleanup",
    "--pathspec-from-file",
))
GH_SPECS = {
    ("pr", "create"): (
        frozenset(("b", "t")),
        frozenset(("--body", "--title")),
        frozenset((
            "-R", "--repo", "-F", "--body-file", "-B", "--base", "-H", "--head",
            "-T", "--template", "-a", "--assignee", "-l", "--label", "-m", "--milestone",
            "-p", "--project", "-r", "--reviewer", "--attach", "--recover",
        )),
    ),
    ("pr", "new"): (
        frozenset(("b", "t")),
        frozenset(("--body", "--title")),
        frozenset((
            "-R", "--repo", "-F", "--body-file", "-B", "--base", "-H", "--head",
            "-T", "--template", "-a", "--assignee", "-l", "--label", "-m", "--milestone",
            "-p", "--project", "-r", "--reviewer", "--attach", "--recover",
        )),
    ),
    ("pr", "edit"): (
        frozenset(("b", "t")),
        frozenset(("--body", "--title")),
        frozenset((
            "-R", "--repo", "-F", "--body-file", "-B", "--base", "-m", "--milestone",
            "--attach", "--add-assignee", "--add-label", "--add-project", "--add-reviewer",
            "--remove-assignee", "--remove-label", "--remove-project", "--remove-reviewer",
        )),
    ),
    ("pr", "comment"): (
        frozenset(("b",)),
        frozenset(("--body",)),
        frozenset(("-R", "--repo", "-F", "--body-file", "--attach")),
    ),
    ("pr", "review"): (
        frozenset(("b",)),
        frozenset(("--body",)),
        frozenset(("-R", "--repo", "-F", "--body-file")),
    ),
    ("pr", "merge"): (
        frozenset(("b", "t")),
        frozenset(("--body", "--subject")),
        frozenset((
            "-R", "--repo", "-F", "--body-file", "-A", "--author-email",
            "--match-head-commit",
        )),
    ),
    ("pr", "close"): (
        frozenset(("c",)),
        frozenset(("--comment",)),
        frozenset(("-R", "--repo")),
    ),
    ("issue", "create"): (
        frozenset(("b", "t")),
        frozenset(("--body", "--title")),
        frozenset((
            "-R", "--repo", "-F", "--body-file", "-T", "--template", "-a", "--assignee",
            "-l", "--label", "-m", "--milestone", "-p", "--project", "--attach",
            "--blocked-by", "--blocking", "--parent", "--recover", "--type",
        )),
    ),
    ("issue", "new"): (
        frozenset(("b", "t")),
        frozenset(("--body", "--title")),
        frozenset((
            "-R", "--repo", "-F", "--body-file", "-T", "--template", "-a", "--assignee",
            "-l", "--label", "-m", "--milestone", "-p", "--project", "--attach",
            "--blocked-by", "--blocking", "--parent", "--recover", "--type",
        )),
    ),
    ("issue", "edit"): (
        frozenset(("b", "t")),
        frozenset(("--body", "--title")),
        frozenset((
            "-R", "--repo", "-F", "--body-file", "-m", "--milestone", "--attach",
            "--parent", "--type", "--add-assignee", "--add-blocked-by", "--add-blocking",
            "--add-label", "--add-project", "--add-sub-issue", "--remove-assignee",
            "--remove-blocked-by", "--remove-blocking", "--remove-label",
            "--remove-project", "--remove-sub-issue",
        )),
    ),
    ("issue", "comment"): (
        frozenset(("b",)),
        frozenset(("--body",)),
        frozenset(("-R", "--repo", "-F", "--body-file", "--attach")),
    ),
    ("issue", "close"): (
        frozenset(("c",)),
        frozenset(("--comment",)),
        frozenset(("-R", "--repo", "--duplicate-of", "-r", "--reason")),
    ),
    ("release", "create"): (
        frozenset(("n", "t")),
        frozenset(("--notes", "--title")),
        frozenset((
            "-R", "--repo", "-F", "--notes-file", "--discussion-category",
            "--notes-start-tag", "--target",
        )),
    ),
    ("release", "new"): (
        frozenset(("n", "t")),
        frozenset(("--notes", "--title")),
        frozenset((
            "-R", "--repo", "-F", "--notes-file", "--discussion-category",
            "--notes-start-tag", "--target",
        )),
    ),
    ("release", "edit"): (
        frozenset(("n", "t")),
        frozenset(("--notes", "--title")),
        frozenset((
            "-R", "--repo", "-F", "--notes-file", "--discussion-category",
            "--tag", "--target",
        )),
    ),
}
CLAUDE_ROLE_MSG_FLAGS = frozenset(("--note", "--next", "--need", "--set"))


class Word:
    __slots__ = ("parts", "decoded")

    def __init__(self, parts):
        self.parts = parts
        out = []
        for kind, text in parts:
            if kind == "dq":
                out.append(_decode_dq_shallow(text))
            else:
                out.append(text)
        self.decoded = "".join(out)


def _decode_dq_shallow(raw):
    out = []
    i = 0
    n = len(raw)
    while i < n:
        ch = raw[i]
        if ch == "\\" and i + 1 < n:
            nxt = raw[i + 1]
            if nxt == "\n":
                i += 2
                continue
            if nxt in "$`\"\\":
                out.append(nxt)
                i += 2
                continue
        out.append(ch)
        i += 1
    return "".join(out)


def _parse_heredoc_delim(text, pos, end):
    while pos < end and text[pos] in " \t":
        pos += 1
    if pos >= end:
        return None
    delim = []
    quoted = False
    i = pos
    while i < end:
        ch = text[i]
        if ch in " \t\n;&|()<>":
            break
        if ch == SQ:
            quoted = True
            close = text.find(SQ, i + 1, end)
            if close == -1:
                return None
            delim.append(text[i + 1 : close])
            i = close + 1
        elif ch == DQ:
            quoted = True
            i += 1
            while i < end and text[i] != DQ:
                if text[i] == "\\" and i + 1 < end and text[i + 1] in "\"\\":
                    delim.append(text[i + 1])
                    i += 2
                else:
                    delim.append(text[i])
                    i += 1
            if i >= end:
                return None
            i += 1
        elif ch == "\\" and i + 1 < end:
            quoted = True
            delim.append(text[i + 1])
            i += 2
        else:
            delim.append(ch)
            i += 1
    val = "".join(delim)
    if not val:
        return None
    return val, quoted, i


def _consume_heredocs(text, pos, end, pending):
    for delim, strip_tabs in pending:
        while pos < end:
            nl = text.find("\n", pos, end)
            line = text[pos : end if nl == -1 else nl]
            pos = end if nl == -1 else nl + 1
            cmp_line = line.lstrip("\t") if strip_tabs else line
            if cmp_line == delim:
                break
    return pos


def _scan_bt_dq(text, start, end):
    i = start
    while i < end:
        ch = text[i]
        if ch == "\\" and i + 1 < end and text[i + 1] in "$`\"\\":
            i += 2
            continue
        if ch == "`":
            return i
        i += 1
    return -1


def _scan_bt_unquoted(text, start, end):
    i = start
    while i < end:
        ch = text[i]
        if ch == "\\" and i + 1 < end and text[i + 1] in "$`\\":
            i += 2
            continue
        if ch == "`":
            return i
        i += 1
    return -1


def _scan_arith(text, start, end):
    i = start
    depth = 0
    while i < end:
        ch = text[i]
        if ch == "\\" and i + 1 < end:
            i += 2
            continue
        if ch == SQ:
            c = text.find(SQ, i + 1, end)
            if c == -1:
                return -1
            i = c + 1
            continue
        if ch == DQ:
            c = _scan_dq(text, i + 1, end)
            if c == -1:
                return -1
            i = c + 1
            continue
        if ch == "`":
            c = _scan_bt_dq(text, i + 1, end)
            if c == -1:
                return -1
            i = c + 1
            continue
        if ch == "$" and i + 1 < end and text[i + 1] == "(":
            if i + 2 < end and text[i + 2] == "(":
                ac = _scan_arith(text, i + 3, end)
                if ac != -1:
                    i = ac + 1
                    continue
            c = _scan_cmdsub(text, i + 2, end)
            if c == -1:
                return -1
            i = c + 1
            continue
        if ch == "(":
            depth += 1
            i += 1
            continue
        if ch == ")":
            if depth == 0:
                if i + 1 < end and text[i + 1] == ")":
                    return i + 1
                return -1
            depth -= 1
            i += 1
            continue
        i += 1
    return -1


def _scan_dq(text, start, end):
    i = start
    while i < end:
        ch = text[i]
        if ch == "\\" and i + 1 < end:
            i += 2
            continue
        if ch == DQ:
            return i
        if ch == "$" and i + 1 < end and text[i + 1] == "(":
            if i + 2 < end and text[i + 2] == "(":
                ac = _scan_arith(text, i + 3, end)
                if ac != -1:
                    i = ac + 1
                    continue
            c = _scan_cmdsub(text, i + 2, end)
            if c == -1:
                return -1
            i = c + 1
            continue
        if ch == "`":
            c = _scan_bt_dq(text, i + 1, end)
            if c == -1:
                return -1
            i = c + 1
            continue
        i += 1
    return -1


def _scan_cmdsub(text, start, end):
    i = start
    depth = 0
    word_start = True
    pending_heredocs = []
    while i < end:
        ch = text[i]
        if ch == "\\" and i + 1 < end:
            i += 2
            word_start = False
            continue
        if ch == "#" and word_start:
            nl = text.find("\n", i, end)
            if nl == -1:
                return -1
            i = nl
            continue
        if ch == "$" and i + 1 < end and text[i + 1] == SQ:
            _, c = _scan_ansi_sq(text, i + 2, end)
            if c == -1:
                return -1
            i = c + 1
            word_start = False
            continue
        if ch == SQ:
            c = text.find(SQ, i + 1, end)
            if c == -1:
                return -1
            i = c + 1
            word_start = False
            continue
        if ch == DQ:
            c = _scan_dq(text, i + 1, end)
            if c == -1:
                return -1
            i = c + 1
            word_start = False
            continue
        if ch == "`":
            c = _scan_bt_unquoted(text, i + 1, end)
            if c == -1:
                return -1
            i = c + 1
            word_start = False
            continue
        if ch == "<" and i + 1 < end and text[i + 1] == "<":
            if i + 2 < end and text[i + 2] == "<":
                i += 3
                word_start = True
                continue
            j = i + 2
            strip_tabs = False
            if j < end and text[j] == "-":
                strip_tabs = True
                j += 1
            parsed = _parse_heredoc_delim(text, j, end)
            if parsed is not None:
                delim, _quoted, after = parsed
                pending_heredocs.append((delim, strip_tabs))
                i = after
                word_start = False
                continue
            i = j
            word_start = True
            continue
        if ch == "\n":
            i += 1
            if pending_heredocs:
                i = _consume_heredocs(text, i, end, pending_heredocs)
                pending_heredocs.clear()
            word_start = True
            continue
        if ch == "(":
            depth += 1
            i += 1
            word_start = True
            continue
        if ch == ")":
            if depth == 0:
                return i
            depth -= 1
            i += 1
            word_start = False
            continue
        if ch in " \t;&|<>":
            word_start = True
            i += 1
            continue
        word_start = False
        i += 1
    return -1


def _scan_ansi_sq(text, start, end):
    i = start
    out = []
    while i < end:
        ch = text[i]
        if ch == "\\" and i + 1 < end:
            out.append(text[i + 1])
            i += 2
            continue
        if ch == SQ:
            return "".join(out), i
        out.append(ch)
        i += 1
    return None, -1


def _read_word(text, pos, end):
    parts = []
    i = pos
    stop_chars = " \t\n;&|()<>\\" + SQ + DQ + "`$"
    while i < end:
        ch = text[i]
        if ch in " \t\n;&|()<>":
            break
        if ch == "\\" and i + 1 < end:
            nxt = text[i + 1]
            if nxt == "\n":
                i += 2
                continue
            parts.append(("unquoted", nxt))
            i += 2
            continue
        if ch == "$" and i + 1 < end and text[i + 1] == SQ:
            val, close = _scan_ansi_sq(text, i + 2, end)
            if close == -1:
                return None, -1
            parts.append(("sq", val))
            i = close + 1
            continue
        if ch == "$" and i + 1 < end and text[i + 1] == DQ:
            close = _scan_dq(text, i + 2, end)
            if close == -1:
                return None, -1
            parts.append(("dq", text[i + 2 : close]))
            i = close + 1
            continue
        if ch == SQ:
            close = text.find(SQ, i + 1, end)
            if close == -1:
                return None, -1
            parts.append(("sq", text[i + 1 : close]))
            i = close + 1
            continue
        if ch == DQ:
            close = _scan_dq(text, i + 1, end)
            if close == -1:
                return None, -1
            parts.append(("dq", text[i + 1 : close]))
            i = close + 1
            continue
        if ch == "`":
            close = _scan_bt_unquoted(text, i + 1, end)
            if close == -1:
                return None, -1
            parts.append(("unquoted", text[i : close + 1]))
            i = close + 1
            continue
        if ch == "$" and i + 1 < end and text[i + 1] == "(":
            if i + 2 < end and text[i + 2] == "(":
                ac = _scan_arith(text, i + 3, end)
                if ac != -1:
                    parts.append(("unquoted", text[i : ac + 1]))
                    i = ac + 1
                    continue
            close = _scan_cmdsub(text, i + 2, end)
            if close == -1:
                return None, -1
            parts.append(("unquoted", text[i : close + 1]))
            i = close + 1
            continue
        j = i + 1
        while j < end and text[j] not in stop_chars:
            j += 1
        parts.append(("unquoted", text[i:j]))
        i = j
    return Word(parts), i


def tokenize_commands(text):
    commands = []
    cur = []
    pending_heredocs = []
    skip_next_word = False
    i = 0
    n = len(text)

    def flush():
        nonlocal cur, skip_next_word
        if cur:
            commands.append(cur)
            cur = []
        skip_next_word = False

    while i < n:
        ch = text[i]
        if ch in " \t":
            i += 1
            continue
        if ch == "\\" and i + 1 < n and text[i + 1] == "\n":
            i += 2
            continue
        if ch == "#":
            nl = text.find("\n", i, n)
            if nl == -1:
                break
            i = nl
            continue
        if ch == "\n":
            flush()
            i += 1
            if pending_heredocs:
                i = _consume_heredocs(text, i, n, pending_heredocs)
                pending_heredocs.clear()
            continue
        if ch in ";()":
            flush()
            i += 1
            continue
        if ch == "|":
            flush()
            if i + 1 < n and text[i + 1] in "|&":
                i += 2
            else:
                i += 1
            continue
        if ch == "&":
            if i + 1 < n and text[i + 1] == ">":
                i += 2
                if i < n and text[i] == ">":
                    i += 1
                skip_next_word = True
                continue
            flush()
            if i + 1 < n and text[i + 1] == "&":
                i += 2
            else:
                i += 1
            continue
        fd_end = i
        while fd_end < n and text[fd_end].isdigit():
            fd_end += 1
        if fd_end < n and text[fd_end] in "<>":
            op_pos = fd_end
            op = text[op_pos]
            if op == "<" and op_pos + 1 < n and text[op_pos + 1] == "<":
                if op_pos + 2 < n and text[op_pos + 2] == "<":
                    i = op_pos + 3
                    skip_next_word = True
                    continue
                j = op_pos + 2
                strip_tabs = False
                if j < n and text[j] == "-":
                    strip_tabs = True
                    j += 1
                parsed = _parse_heredoc_delim(text, j, n)
                if parsed is not None:
                    delim, _quoted, after = parsed
                    pending_heredocs.append((delim, strip_tabs))
                    i = after
                    continue
                i = j
                skip_next_word = True
                continue
            j = op_pos + 1
            if j < n and text[j] in "<>&|":
                j += 1
            if j - op_pos == 2 and text[op_pos + 1] == "&":
                if j < n and (text[j] == "-" or text[j].isdigit()):
                    while j < n and text[j] not in " \t\n;&|()<>":
                        j += 1
                    i = j
                    continue
            i = j
            skip_next_word = True
            continue
        word, next_i = _read_word(text, i, n)
        if word is None:
            return None
        i = next_i
        if skip_next_word:
            skip_next_word = False
            continue
        if not cur and word.decoded in RESERVED_OPENERS and all(k == "unquoted" for k, _ in word.parts):
            continue
        cur.append(word)
    flush()
    return commands


def _find_heredoc_body_cmdsub(body):
    i = 0
    n = len(body)
    while i < n:
        ch = body[i]
        if ch == "\\" and i + 1 < n and body[i + 1] in "$`\\\n":
            i += 2
            continue
        if ch == "`":
            close = _scan_bt_unquoted(body, i + 1, n)
            if close == -1:
                return None
            return body[i : close + 1]
        if ch == "$" and i + 1 < n and body[i + 1] == "(":
            if i + 2 < n and body[i + 2] == "(":
                ac = _scan_arith(body, i + 3, n)
                if ac != -1:
                    hit = _find_heredoc_body_cmdsub(body[i + 3 : ac - 1])
                    if hit is not None:
                        return hit
                    i = ac + 1
                    continue
            close = _scan_cmdsub(body, i + 2, n)
            if close == -1:
                return None
            return body[i : close + 1]
        i += 1
    return None


def _check_cat_heredoc(inner):
    m = re.match(r"^[ \t\n]*cat[ \t]+<<(-?)[ \t]*", inner)
    if not m:
        return ("other", None)
    strip_tabs = m.group(1) == "-"
    parsed = _parse_heredoc_delim(inner, m.end(), len(inner))
    if parsed is None:
        return ("other", None)
    delim, is_quoted, after_delim = parsed
    nl = inner.find("\n", after_delim)
    if nl == -1:
        return ("other", None)
    if inner[after_delim:nl].strip(" \t") != "":
        return ("other", None)
    pos = nl + 1
    body_start = pos
    found_end = None
    after_end = None
    while pos <= len(inner):
        line_nl = inner.find("\n", pos)
        line = inner[pos:] if line_nl == -1 else inner[pos:line_nl]
        cmp_line = line.lstrip("\t") if strip_tabs else line
        if cmp_line == delim:
            found_end = pos
            after_end = len(inner) if line_nl == -1 else line_nl + 1
            break
        if line_nl == -1:
            break
        pos = line_nl + 1
    if found_end is None:
        return ("other", None)
    if inner[after_end:].strip() != "":
        return ("other", None)
    if is_quoted:
        return ("safe", None)
    body = inner[body_start:found_end]
    hit = _find_heredoc_body_cmdsub(body)
    if hit is not None:
        return ("bad", hit)
    return ("safe", None)


def _scan_simple_words(text):
    words = []
    i = 0
    n = len(text)
    forbidden = ";|&<>()\n#`"
    stop = " \t\\$" + SQ + DQ + forbidden
    while i < n:
        ch = text[i]
        if ch in " \t":
            i += 1
            continue
        if ch in forbidden:
            return None
        parts = []
        while i < n:
            ch = text[i]
            if ch in " \t":
                break
            if ch in forbidden:
                return None
            if ch == "\\":
                if i + 1 >= n or text[i + 1] == "\n":
                    return None
                nxt = text[i + 1]
                if nxt in "$`":
                    return None
                parts.append(("unquoted", nxt))
                i += 2
                continue
            if ch == "$":
                if i + 1 < n and text[i + 1] == SQ:
                    val, close = _scan_ansi_sq(text, i + 2, n)
                    if close == -1:
                        return None
                    parts.append(("sq", val))
                    i = close + 1
                    continue
                return None
            if ch == SQ:
                close = text.find(SQ, i + 1, n)
                if close == -1:
                    return None
                parts.append(("sq", text[i + 1 : close]))
                i = close + 1
                continue
            if ch == DQ:
                close = _scan_dq(text, i + 1, n)
                if close == -1:
                    return None
                parts.append(("dq", text[i + 1 : close]))
                i = close + 1
                continue
            j = i + 1
            while j < n and text[j] not in stop:
                j += 1
            parts.append(("unquoted", text[i:j]))
            i = j
        words.append(Word(parts))
    return words


UNQUOTED_EXPAND_CHARS = "*?[~{}$`"
DATE_ISO_SPECS = frozenset(("date", "hours", "minutes", "seconds", "ns"))
DATE_RFC3339_SPECS = frozenset(("date", "seconds", "ns"))
DATE_LONG_NOARG = frozenset((
    "--utc", "--universal", "--rfc-email", "--rfc-2822", "--rfc-822",
    "--iso-8601", "--resolution", "--debug",
))


def _is_safe_printf(inner):
    words = _scan_simple_words(inner)
    if not words or len(words) < 2:
        return False
    head = words[0]
    if not head.parts or not all(k == "unquoted" for k, _ in head.parts):
        return False
    if head.decoded != "printf":
        return False
    args = words[1:]
    for arg in args:
        if not arg.parts:
            return False
        for kind, text in arg.parts:
            if kind == "dq":
                return False
            if kind == "unquoted" and any(c in UNQUOTED_EXPAND_CHARS for c in text):
                return False
    idx = 0
    while idx < len(args):
        s = args[idx].decoded
        if s == "--":
            idx += 1
            break
        if not s.startswith("-"):
            break
        if s.startswith("-v"):
            return False
        idx += 1
    if idx >= len(args):
        return False
    return True


def _is_safe_date(inner):
    words = _scan_simple_words(inner)
    if not words:
        return False
    head = words[0]
    if not head.parts or not all(k == "unquoted" for k, _ in head.parts):
        return False
    if head.decoded != "date":
        return False
    after_dd = False
    expect_val = None
    for arg in words[1:]:
        if not arg.parts:
            return False
        for kind, text in arg.parts:
            if kind == "unquoted" and any(c in UNQUOTED_EXPAND_CHARS for c in text):
                return False
            if kind == "dq" and ("$" in text or "`" in text):
                return False
        s = arg.decoded
        if expect_val is not None:
            if expect_val == "rfc3339":
                if s not in DATE_RFC3339_SPECS:
                    return False
            elif not s:
                return False
            expect_val = None
            continue
        if after_dd:
            if not s.startswith("+"):
                return False
            continue
        if s == "--":
            after_dd = True
            continue
        if s.startswith("--"):
            if s in DATE_LONG_NOARG:
                continue
            if s.startswith("--iso-8601="):
                if s[len("--iso-8601=") :] not in DATE_ISO_SPECS:
                    return False
                continue
            if s == "--rfc-3339":
                expect_val = "rfc3339"
                continue
            if s.startswith("--rfc-3339="):
                if s[len("--rfc-3339=") :] not in DATE_RFC3339_SPECS:
                    return False
                continue
            if s == "--date":
                expect_val = "any"
                continue
            if s.startswith("--date="):
                continue
            return False
        if s.startswith("-") and len(s) > 1:
            rest = s[1:]
            for idx, ch in enumerate(rest):
                if ch in ("u", "R", "j"):
                    continue
                if ch == "I":
                    rem = rest[idx + 1 :]
                    if rem and rem not in DATE_ISO_SPECS:
                        return False
                    break
                if ch in ("d", "v"):
                    if idx == len(rest) - 1:
                        expect_val = "any"
                    break
                return False
            continue
        if not s.startswith("+"):
            return False
    if expect_val is not None:
        return False
    return True


def find_dq_cmdsub(raw_dq):
    i = 0
    n = len(raw_dq)
    while i < n:
        ch = raw_dq[i]
        if ch == "\\" and i + 1 < n:
            if raw_dq[i + 1] in "$`\"\\\n":
                i += 2
                continue
            i += 1
            continue
        if ch == "`":
            close = _scan_bt_dq(raw_dq, i + 1, n)
            if close == -1:
                return None
            return raw_dq[i : close + 1]
        if ch == "$" and i + 1 < n and raw_dq[i + 1] == "(":
            if i + 2 < n and raw_dq[i + 2] == "(":
                ac = _scan_arith(raw_dq, i + 3, n)
                if ac != -1:
                    hit = find_dq_cmdsub(raw_dq[i + 3 : ac - 1])
                    if hit is not None:
                        return hit
                    i = ac + 1
                    continue
            close = _scan_cmdsub(raw_dq, i + 2, n)
            if close == -1:
                return None
            inner = raw_dq[i + 2 : close]
            status, hit = _check_cat_heredoc(inner)
            if status == "safe":
                i = close + 1
                continue
            if status == "bad":
                return hit
            if _is_safe_printf(inner) or _is_safe_date(inner):
                i = close + 1
                continue
            return raw_dq[i : close + 1]
        i += 1
    return None


def inspect_word(word):
    for kind, text in word.parts:
        if kind == "dq":
            hit = find_dq_cmdsub(text)
            if hit is not None:
                return hit
    return None


def unwrap_command(words):
    i = 0
    n = len(words)
    allow = None
    while i < n:
        w = words[i].decoded
        m = ASSIGN_RE.match(w)
        if m:
            if m.group(1) == "SYG_ALLOW_QUOTED_CMDSUB":
                allow = m.group(2) == "1"
            i += 1
            continue
        base = os.path.basename(w)
        if base == "env":
            i += 1
            while i < n:
                a = words[i].decoded
                if a == "--":
                    i += 1
                    break
                if a in ("-u", "--unset", "-C", "--chdir", "-S", "--split-string"):
                    i += 2
                    continue
                if a.startswith("-") and a != "-":
                    i += 1
                    continue
                am = ASSIGN_RE.match(a)
                if am:
                    if am.group(1) == "SYG_ALLOW_QUOTED_CMDSUB":
                        allow = am.group(2) == "1"
                    i += 1
                    continue
                break
            continue
        if base == "timeout":
            i += 1
            while i < n and words[i].decoded.startswith("-") and words[i].decoded != "-":
                a = words[i].decoded
                if a == "--":
                    i += 1
                    break
                if a in ("-s", "--signal", "-k", "--kill-after"):
                    i += 2
                else:
                    i += 1
            if i < n:
                i += 1
            continue
        if base == "nice":
            i += 1
            while i < n and words[i].decoded.startswith("-") and words[i].decoded != "-":
                a = words[i].decoded
                if a == "--":
                    i += 1
                    break
                if a in ("-n", "--adjustment"):
                    i += 2
                else:
                    i += 1
            continue
        if base == "command":
            i += 1
            query_only = False
            while i < n and words[i].decoded.startswith("-") and words[i].decoded != "-":
                a = words[i].decoded
                if a == "--":
                    i += 1
                    break
                if "v" in a[1:] or "V" in a[1:]:
                    query_only = True
                i += 1
            if query_only:
                return [], allow
            continue
        if base == "nohup":
            i += 1
            if i < n and words[i].decoded == "--":
                i += 1
            continue
        if base == "exec":
            i += 1
            while i < n and words[i].decoded.startswith("-") and words[i].decoded != "-":
                a = words[i].decoded
                if a == "--":
                    i += 1
                    break
                if a == "-a":
                    i += 2
                else:
                    i += 1
            continue
        if base == "time":
            i += 1
            while i < n and words[i].decoded in ("-p", "--"):
                a = words[i].decoded
                i += 1
                if a == "--":
                    break
            continue
        if base == "sudo":
            i += 1
            while i < n:
                a = words[i].decoded
                if a == "--":
                    i += 1
                    break
                if a in ("-u", "-g", "-C", "-D", "-h", "-p", "-r", "-t", "-T", "-U", "-R"):
                    i += 2
                    continue
                if a.startswith("-") and a != "-":
                    i += 1
                    continue
                if ASSIGN_RE.match(a):
                    i += 1
                    continue
                break
            continue
        break
    return words[i:], allow


def git_commit_args(args):
    i = 0
    n = len(args)
    while i < n:
        a = args[i].decoded
        if a in GIT_VAL_GLOBAL:
            i += 2
            continue
        if a.startswith("-"):
            i += 1
            continue
        if a != "commit":
            return []
        rest = args[i + 1 :]
        targets = []
        j = 0
        m = len(rest)
        while j < m:
            w = rest[j]
            s = w.decoded
            if s == "--":
                break
            if s in ("-m", "--message", "--trailer"):
                if j + 1 < m:
                    targets.append(rest[j + 1])
                j += 2
                continue
            if s.startswith("--message=") or s.startswith("--trailer="):
                targets.append(w)
                j += 1
                continue
            if s in GIT_COMMIT_VAL_LONG:
                j += 2
                continue
            if s.startswith("--"):
                j += 1
                continue
            if s.startswith("-") and len(s) > 1:
                consumed_next = False
                for k, ch in enumerate(s[1:]):
                    if ch == "m":
                        if k == len(s) - 2:
                            if j + 1 < m:
                                targets.append(rest[j + 1])
                            consumed_next = True
                        else:
                            targets.append(w)
                        break
                    if ch in ("F", "c", "C", "t"):
                        if k == len(s) - 2:
                            consumed_next = True
                        break
                    if ch in ("u", "S"):
                        break
                j += 2 if consumed_next else 1
                continue
            j += 1
        return targets
    return []


def gh_msg_args(args):
    i = 0
    n = len(args)
    while i < n:
        a = args[i].decoded
        if a in ("-R", "--repo"):
            i += 2
            continue
        if a.startswith("-"):
            i += 1
            continue
        break
    if i >= n:
        return None, []
    sub = args[i].decoded
    i += 1
    while i < n:
        a = args[i].decoded
        if a in ("-R", "--repo"):
            i += 2
            continue
        if a.startswith("-"):
            i += 1
            continue
        break
    if i >= n:
        return None, []
    verb = args[i].decoded
    spec = GH_SPECS.get((sub, verb))
    if spec is None:
        return None, []
    msg_shorts, msg_longs, non_msg_val_flags = spec
    rest = args[i + 1 :]
    targets = []
    i = 0
    n = len(rest)
    while i < n:
        w = rest[i]
        s = w.decoded
        if s == "--":
            break
        if s in msg_longs:
            if i + 1 < n:
                targets.append(rest[i + 1])
            i += 2
            continue
        if any(s.startswith(f + "=") for f in msg_longs):
            targets.append(w)
            i += 1
            continue
        if s in non_msg_val_flags:
            i += 2
            continue
        if s.startswith("--"):
            i += 1
            continue
        if s.startswith("-") and len(s) > 1:
            consumed_next = False
            for k, ch in enumerate(s[1:]):
                if ch in msg_shorts:
                    if k == len(s) - 2:
                        if i + 1 < n:
                            targets.append(rest[i + 1])
                        consumed_next = True
                    else:
                        targets.append(w)
                    break
                if ("-" + ch) in non_msg_val_flags:
                    if k == len(s) - 2:
                        consumed_next = True
                    break
            i += 2 if consumed_next else 1
            continue
        i += 1
    return f"gh {sub} {verb}", targets


def claude_role_msg_args(args):
    targets = []
    i = 0
    n = len(args)
    while i < n:
        w = args[i]
        s = w.decoded
        if s == "--":
            break
        if s == "--set":
            i += 1
            while i < n and not args[i].decoded.startswith("-"):
                targets.append(args[i])
                i += 1
            continue
        if s in ("--note", "--next", "--need"):
            if i + 1 < n:
                targets.append(args[i + 1])
            i += 2
            continue
        if any(s.startswith(f + "=") for f in CLAUDE_ROLE_MSG_FLAGS):
            targets.append(w)
            i += 1
            continue
        i += 1
    return targets


def format_snippet(snippet, limit=80):
    one_line = snippet.replace("\n", "\\n")
    if len(one_line) > limit:
        return one_line[: limit - 3] + "..."
    return one_line


def _bare(value):
    """jq's `// empty` in front of the shared `s` read: null AND false yield
    nothing, everything else reads like `jq -r`."""
    return "" if value is None or value is False else json_fields.s(value)


def check(payload_text):
    allow = (0, "", "")
    # The ENV bypass: bundle mode never runs the wrapper's early exit, so the
    # module honors it too. The command-PREFIX bypass lives in
    # unwrap_command (above), untouched.
    if os.environ.get("SYG_ALLOW_QUOTED_CMDSUB") == "1":
        return allow
    try:
        payload = json.loads(payload_text)
    except Exception:
        return allow
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return allow
    tool_input = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
    # The old jq read's arms: a MISSING or empty tool_name proceeds to the
    # command read; a non-empty non-"Bash" tool_name allows.
    if _bare(payload.get("tool_name")) not in ("", "Bash"):
        return allow
    cmd = _bare(tool_input.get("command"))
    if not cmd:
        return allow

    try:
        commands = tokenize_commands(cmd)
        if commands is None:
            return allow

        for raw_words in commands:
            unwrapped, local_allow = unwrap_command(raw_words)
            if not unwrapped:
                continue
            if local_allow is True:
                continue
            head = unwrapped[0].decoded
            base = os.path.basename(head)

            label = None
            targets = []
            if base == "git":
                t = git_commit_args(unwrapped[1:])
                if t:
                    label = "git commit"
                    targets = t
            elif base == "gh":
                lbl, t = gh_msg_args(unwrapped[1:])
                if t:
                    label = lbl
                    targets = t
            elif base == "claude-role":
                t = claude_role_msg_args(unwrapped[1:])
                if t:
                    label = "claude-role"
                    targets = t

            if base in EXTRA_CMDS:
                label = label or base
                targets = unwrapped[1:]

            for w in targets:
                hit = inspect_word(w)
                if hit is not None:
                    lines = [
                        f"QUOTED-CMDSUB GUARD: unescaped command substitution in double-quoted argument to `{label}`:",
                        f"  matched: {format_snippet(hit)}",
                        "Bash executes backticks (`...`) and $(...) inside double quotes, mangling or dropping the message text.",
                        "Safe alternatives:",
                        f"  - single-quote the text: {SQ}...{SQ}",
                        f"  - use a single-quoted heredoc: \"$(cat <<{SQ}EOF{SQ} ... EOF)\"",
                        "  - pass the message via --file / - via stdin",
                        "If dynamic expansion is intentional, prefix the command with SYG_ALLOW_QUOTED_CMDSUB=1.",
                    ]
                    # printf '%s\n' "$RESULT" >&2: the collected prints plus
                    # one trailing newline.
                    return (2, "", "\n".join(lines) + "\n")
    except Exception:
        return allow  # the old `2>/dev/null) || exit 0`
    return allow
