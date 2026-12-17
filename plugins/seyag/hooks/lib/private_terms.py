"""The private-terms list: loading, matching and masking. One copy, shared by
hooks/private-term-guard.sh (the text guard) and git-hooks/pre-push (the
enforcement on the bytes git sends).

The terms file (`SYG_PRIVATE_TERMS_FILE`) holds one Python regex per line
(a UTF-8 byte order mark at its start is ignored), trailing whitespace (and a
CR) stripped; blank lines and lines whose first
non-space character is `#` are ignored. Terms match case-INSENSITIVELY; a
`(?-i:...)` term is case-sensitive. A term is named by its number `#N`: its
1-based index among the term lines, comments and blanks not counted. Masking
replaces every match with `[private term #N]`, so no part of a match survives.
The time box on matching is `SYG_PRIVATE_TERMS_MATCH_SECONDS` (`match_seconds`).
private-term-guard also bounds its whole check (collection included) by the
hook's own time limit less a headroom (`hook_limit_seconds`,
`hook_budget_seconds`). `scrub_home_path_wrappers` replaces the `$HOME` prefix
of command-position `cd` and global `git -C` directory arguments with `~`
(outside quotes, heredoc bodies, comments, and command substitutions; failing
closed on unterminated quotes) so a private term in `$HOME` does not block
clean repo navigation.

No top-level side effects: importing this module runs nothing.
"""

import math
import os
import re

PLACEHOLDER = "[private term #"
MATCH_SECONDS_DEFAULT = 5
MATCH_SECONDS_MAX = 3600
# The `timeout` set on private-term-guard in hooks/hooks.json (the probe pins they agree).
HOOK_TIMEOUT_SECONDS = 600
# bash/jq work before python starts, and the block's print/exit after.
HOOK_HEADROOM_SECONDS = 3


def match_seconds():
    """Seconds term matching may run before the caller's time box fires:
    SYG_PRIVATE_TERMS_MATCH_SECONDS when it parses as a finite number in
    (0, 3600], else MATCH_SECONDS_DEFAULT. Probes shorten it; a slow machine
    or a big push may lengthen it."""
    try:
        value = float(os.environ.get("SYG_PRIVATE_TERMS_MATCH_SECONDS", ""))
    except ValueError:
        return MATCH_SECONDS_DEFAULT
    if math.isfinite(value) and 0 < value <= MATCH_SECONDS_MAX:
        return value
    return MATCH_SECONDS_DEFAULT


def hook_limit_seconds():
    """The hook's own time limit in seconds (private-term-guard.sh's; session-url-gate.sh
    reuses it, its hooks.json entry having no timeout of its own, so the
    harness default applies, assumed to be 600 s). run.sh sets
    SYG_HOOK_TIMEOUT_SECONDS only when a timeout binary runs the hook (fork
    mode to the per-hook timeout, event mode to the clamped bundle budget and
    per-member deadline; it unsets an inherited value otherwise); when the
    var parses as a finite number > 0 the limit is the smaller of
    it and HOOK_TIMEOUT_SECONDS. The min is there because event mode's own
    dispatcher runs under the harness timeout, assumed to be the 600 s default.
    Otherwise HOOK_TIMEOUT_SECONDS."""
    try:
        value = float(os.environ.get("SYG_HOOK_TIMEOUT_SECONDS", ""))
    except ValueError:
        return HOOK_TIMEOUT_SECONDS
    if math.isfinite(value) and value > 0:
        return min(value, HOOK_TIMEOUT_SECONDS)
    return HOOK_TIMEOUT_SECONDS


def hook_budget_seconds(limit):
    """Seconds the hook's check may run: `limit` less HOOK_HEADROOM_SECONDS.
    May be <= 0 (a limit at or under the headroom leaves no budget)."""
    return limit - HOOK_HEADROOM_SECONDS


def seconds_text(seconds):
    """`5` for 5, `0.5` for 0.5, `0.00001` for 0.00001: the number as a
    message prints it, plain decimal to six places; scientific notation (`:g`)
    appears only for a positive number the six-place form rounds to zero, i.e.
    at or below 5e-7 (5e-7 prints as 5e-07; 0.0000008 prints as `0.000001`)."""
    text = f"{seconds:.6f}".rstrip("0").rstrip(".")
    if seconds > 0 and text in ("0", ""):
        return f"{seconds:g}"
    return text


def read_terms(path):
    """`[(line number in the file, regex source)]` for the term lines of
    `path`, or None when it cannot be read."""
    try:
        with open(path, "rb") as fh:
            # utf-8-sig: a byte order mark (an editor's save) is not part of the first term
            raw = fh.read().decode("utf-8-sig", "replace")
    except OSError:
        return None
    terms = []
    for lineno, line in enumerate(raw.splitlines(), 1):
        line = line.rstrip()
        if not line or line.lstrip().startswith("#"):
            continue
        terms.append((lineno, line))
    return terms


def compile_terms(terms):
    """`(compiled, None)` with `compiled` a list of `(term number, regex)`, or
    `(None, line number)` naming the first term line that does not compile."""
    compiled = []
    for n, (lineno, src) in enumerate(terms, 1):
        try:
            compiled.append((n, re.compile(src, re.IGNORECASE)))
        except Exception:
            return None, lineno
    return compiled, None


def spans(compiled, text):
    """`(start, end, term number)` for every non-empty match in `text`."""
    found = []
    for n, rx in compiled:
        for m in rx.finditer(text):
            if m.end() > m.start():
                found.append((m.start(), m.end(), n))
    return found


def masked(text, found):
    """`text` with every match replaced by its placeholder; overlapping
    matches merge into one span named by the lowest term number, so no part
    of any match survives."""
    merged = []
    for s, e, n in sorted(found):
        if merged and s < merged[-1][1]:
            ps, pe, pn = merged[-1]
            merged[-1] = (ps, max(pe, e), min(pn, n))
        else:
            merged.append((s, e, n))
    out, pos = [], 0
    for s, e, n in merged:
        out.append(text[pos:s])
        out.append(f"{PLACEHOLDER}{n}]")
        pos = e
    out.append(text[pos:])
    return "".join(out)


def context_line(text):
    """The first line of masked `text` holding a placeholder, windowed so the
    placeholder shows."""
    lines = text.split("\n")
    line = next((ln for ln in lines if PLACEHOLDER in ln), lines[0]).strip()
    i = line.find(PLACEHOLDER)
    if i > 60:
        line = "…" + line[i - 40:]
    return line


_SHELL_KEYWORDS = frozenset((
    "if", "then", "elif", "else", "do", "while", "until", "!", "time", "{",
))
_GIT_VAL_GLOBAL = frozenset((
    "-c", "--git-dir", "--work-tree", "--namespace",
    "--config-env", "--super-prefix", "--list-cmds", "--attr-source",
))
_ASSIGN_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*\+?=")


class _Unterminated(Exception):
    """Raised when a quote, parameter expansion, or substitution is unclosed."""


class _Tok:
    __slots__ = ("chars", "spans", "quoted", "has_subst", "starts_quoted",
                 "unescaped_dollars")

    def __init__(self):
        self.chars = []
        self.spans = []
        self.quoted = False
        self.has_subst = False
        self.starts_quoted = False
        self.unescaped_dollars = set()

    def append(self, ch, start, end):
        self.chars.append(ch)
        self.spans.append((start, end))

    @property
    def text(self):
        return "".join(self.chars)


def _peek_after_cont(cmd, j, n):
    while j + 1 < n and cmd[j] == "\\" and cmd[j + 1] == "\n":
        j += 2
    return j


def _skip_backtick(cmd, i, n):
    while i < n:
        ch = cmd[i]
        if ch == "\\":
            i += 2
            continue
        if ch == "`":
            return i + 1
        i += 1
    raise _Unterminated()


def _skip_ansi_c(cmd, i, n):
    while i < n:
        ch = cmd[i]
        if ch == "\\":
            i += 2
            continue
        if ch == "'":
            return i + 1
        i += 1
    raise _Unterminated()


def _skip_param(cmd, i, n, in_dq):
    has_subst = False
    while i < n:
        ch = cmd[i]
        if ch == "\\":
            if i + 1 >= n:
                raise _Unterminated()
            i += 2
            continue
        if ch == "}":
            return i + 1, has_subst
        if ch == '"':
            i, sub = _scan_dquote(cmd, i + 1, n, None)
            if sub:
                has_subst = True
            continue
        if ch == "'" and not in_dq:
            end = cmd.find("'", i + 1, n)
            if end == -1:
                raise _Unterminated()
            i = end + 1
            continue
        if ch == "`":
            has_subst = True
            i = _skip_backtick(cmd, i + 1, n)
            continue
        if ch == "$":
            k = _peek_after_cont(cmd, i + 1, n)
            if k < n and cmd[k] == "(":
                has_subst = True
                k2 = _peek_after_cont(cmd, k + 1, n)
                if k2 < n and cmd[k2] == "(":
                    i = _skip_arith(cmd, k2 + 1, n)
                else:
                    _, i = _scan_script(cmd, k + 1, n, True, False)
                continue
            if k < n and cmd[k] == "{":
                i, sub = _skip_param(cmd, k + 1, n, in_dq=in_dq)
                if sub:
                    has_subst = True
                continue
            if not in_dq and k < n and cmd[k] == "'":
                has_subst = True
                i = _skip_ansi_c(cmd, k + 1, n)
                continue
        i += 1
    raise _Unterminated()


def _skip_arith(cmd, i, n):
    depth = 0
    while i < n:
        ch = cmd[i]
        if ch == "\\":
            if i + 1 >= n:
                raise _Unterminated()
            i += 2
            continue
        if ch == "'":
            end = cmd.find("'", i + 1, n)
            if end == -1:
                raise _Unterminated()
            i = end + 1
            continue
        if ch == '"':
            i, _ = _scan_dquote(cmd, i + 1, n, None)
            continue
        if ch == "`":
            i = _skip_backtick(cmd, i + 1, n)
            continue
        if ch == "$":
            k = _peek_after_cont(cmd, i + 1, n)
            if k < n and cmd[k] == "(":
                k2 = _peek_after_cont(cmd, k + 1, n)
                if k2 < n and cmd[k2] == "(":
                    i = _skip_arith(cmd, k2 + 1, n)
                else:
                    _, i = _scan_script(cmd, k + 1, n, True, False)
                continue
            if k < n and cmd[k] == "{":
                i, _ = _skip_param(cmd, k + 1, n, in_dq=False)
                continue
            if k < n and cmd[k] == "'":
                i = _skip_ansi_c(cmd, k + 1, n)
                continue
        if ch == "(":
            depth += 1
            i += 1
            continue
        if ch == ")":
            if depth > 0:
                depth -= 1
                i += 1
                continue
            if i + 1 < n and cmd[i + 1] == ")":
                return i + 2
            raise _Unterminated()
        i += 1
    raise _Unterminated()


def _scan_dquote(cmd, i, n, tok):
    saw_subst = False
    while i < n:
        ch = cmd[i]
        if ch == '"':
            return i + 1, saw_subst
        if ch == "\\":
            if i + 1 >= n:
                raise _Unterminated()
            nxt = cmd[i + 1]
            if nxt == "\n":
                i += 2
                continue
            if nxt in '$`"\\':
                if tok is not None:
                    tok.append(nxt, i, i + 2)
            else:
                if tok is not None:
                    tok.append(ch, i, i + 1)
                    tok.append(nxt, i + 1, i + 2)
            i += 2
            continue
        if ch == "`":
            saw_subst = True
            if tok is not None:
                tok.has_subst = True
            i = _skip_backtick(cmd, i + 1, n)
            continue
        if ch == "$":
            k = _peek_after_cont(cmd, i + 1, n)
            if k < n and cmd[k] == "(":
                saw_subst = True
                if tok is not None:
                    tok.has_subst = True
                k2 = _peek_after_cont(cmd, k + 1, n)
                if k2 < n and cmd[k2] == "(":
                    i = _skip_arith(cmd, k2 + 1, n)
                else:
                    _, i = _scan_script(cmd, k + 1, n, True, False)
                continue
            if k < n and cmd[k] == "{":
                start = i
                i, sub = _skip_param(cmd, k + 1, n, in_dq=True)
                if sub:
                    saw_subst = True
                    if tok is not None:
                        tok.has_subst = True
                elif tok is not None:
                    tok.unescaped_dollars.add(len(tok.chars))
                    for m in range(start, i):
                        tok.append(cmd[m], m, m + 1)
                continue
            if tok is not None:
                tok.unescaped_dollars.add(len(tok.chars))
                tok.append(ch, i, i + 1)
            i += 1
            continue
        if tok is not None:
            tok.append(ch, i, i + 1)
        i += 1
    raise _Unterminated()


def _read_heredoc_delim(cmd, i, n):
    while i < n:
        if cmd[i] in " \t":
            i += 1
            continue
        if cmd[i] == "\\" and i + 1 < n and cmd[i + 1] == "\n":
            i += 2
            continue
        break
    parts = []
    saw_any = False
    while i < n:
        ch = cmd[i]
        if ch in " \t\n;&|()<>":
            break
        if ch == "#" and not saw_any:
            break
        if ch == "'":
            saw_any = True
            end = cmd.find("'", i + 1, n)
            if end == -1:
                raise _Unterminated()
            parts.append(cmd[i + 1:end])
            i = end + 1
            continue
        if ch == '"':
            saw_any = True
            i += 1
            closed = False
            while i < n:
                dc = cmd[i]
                if dc == '"':
                    i += 1
                    closed = True
                    break
                if dc == "\\" and i + 1 < n:
                    nxt = cmd[i + 1]
                    if nxt == "\n":
                        i += 2
                        continue
                    if nxt in '"\\':
                        parts.append(nxt)
                    else:
                        parts.append(dc)
                        parts.append(nxt)
                    i += 2
                    continue
                parts.append(dc)
                i += 1
            if not closed:
                raise _Unterminated()
            continue
        if ch == "\\":
            if i + 1 >= n:
                raise _Unterminated()
            if cmd[i + 1] == "\n":
                i += 2
                continue
            saw_any = True
            parts.append(cmd[i + 1])
            i += 2
            continue
        saw_any = True
        parts.append(ch)
        i += 1
    if not saw_any:
        raise _Unterminated()
    return "".join(parts), i


def _consume_heredocs(cmd, i, n, pending_heredocs):
    heredocs = list(pending_heredocs)
    pending_heredocs.clear()
    for delim, strip_tabs in heredocs:
        while i < n:
            nl = cmd.find("\n", i, n)
            if nl == -1:
                line = cmd[i:n]
                next_i = n
            else:
                line = cmd[i:nl]
                next_i = nl + 1
            candidate = line.lstrip("\t") if strip_tabs else line
            i = next_i
            if candidate == delim:
                break
    return i


def _reset_case_pat(case_stack, paren_depth):
    if case_stack and case_stack[-1] == ("case_cmd", paren_depth):
        case_stack[-1] = ("case_pat", paren_depth)


def _scan_script(cmd, i, n, stop_paren, collect):
    commands = []
    cur_cmd = []
    cur_tok = None
    expect_redir_target = False
    pending_heredocs = []
    case_stack = []
    paren_depth = 0
    cmd_pos = True

    def finish_tok():
        nonlocal cur_tok, expect_redir_target, cmd_pos
        if cur_tok is None:
            return
        tok = cur_tok
        cur_tok = None
        if expect_redir_target:
            expect_redir_target = False
            return
        w = tok.text if (not tok.quoted and not tok.has_subst) else None
        if case_stack and case_stack[-1][1] == paren_depth:
            state = case_stack[-1][0]
            if state == "case_word":
                case_stack[-1] = ("case_in", paren_depth)
                cmd_pos = False
            elif state == "case_in":
                if w == "in":
                    case_stack[-1] = ("case_pat", paren_depth)
                cmd_pos = False
            elif state == "case_pat":
                if w == "esac":
                    case_stack.pop()
                cmd_pos = False
            elif state == "case_cmd" and cmd_pos:
                if w == "esac":
                    case_stack.pop()
                    cmd_pos = False
                elif w == "case":
                    case_stack.append(("case_word", paren_depth))
                    cmd_pos = False
                else:
                    cmd_pos = (w in _SHELL_KEYWORDS) or _is_assignment(tok)
            else:
                cmd_pos = False
        elif cmd_pos:
            if w == "case":
                case_stack.append(("case_word", paren_depth))
                cmd_pos = False
            elif w in _SHELL_KEYWORDS or _is_assignment(tok):
                cmd_pos = True
            else:
                cmd_pos = False
        if collect:
            cur_cmd.append(tok)

    def finish_cmd():
        nonlocal cur_cmd, expect_redir_target, cmd_pos
        finish_tok()
        expect_redir_target = False
        if collect and cur_cmd:
            commands.append(cur_cmd)
        cur_cmd = []
        cmd_pos = True

    while i < n:
        ch = cmd[i]
        if ch in " \t":
            finish_tok()
            i += 1
            continue
        if ch == "\n":
            finish_cmd()
            i += 1
            if pending_heredocs:
                i = _consume_heredocs(cmd, i, n, pending_heredocs)
            continue
        if ch == "#" and cur_tok is None:
            nl = cmd.find("\n", i + 1, n)
            i = n if nl == -1 else nl
            continue
        if ch == ";":
            if cmd[i:i + 3] == ";;&":
                finish_cmd()
                _reset_case_pat(case_stack, paren_depth)
                i += 3
            elif cmd[i:i + 2] in (";;", ";&"):
                finish_cmd()
                _reset_case_pat(case_stack, paren_depth)
                i += 2
            else:
                finish_cmd()
                i += 1
            continue
        if ch == "&":
            if cmd[i:i + 3] == "&>>":
                finish_tok()
                i += 3
                expect_redir_target = True
            elif cmd[i:i + 2] == "&>":
                finish_tok()
                i += 2
                expect_redir_target = True
            elif cmd[i:i + 2] == "&&":
                finish_cmd()
                i += 2
            else:
                finish_cmd()
                i += 1
            continue
        if ch == "|":
            finish_tok()
            if case_stack and case_stack[-1] == ("case_pat", paren_depth):
                i += 1
            elif cmd[i:i + 2] in ("||", "|&"):
                finish_cmd()
                i += 2
            else:
                finish_cmd()
                i += 1
            continue
        if ch == "(":
            finish_tok()
            if case_stack and case_stack[-1] == ("case_pat", paren_depth):
                i += 1
            else:
                finish_cmd()
                if stop_paren:
                    paren_depth += 1
                i += 1
            continue
        if ch == ")":
            finish_tok()
            if case_stack and case_stack[-1] == ("case_pat", paren_depth):
                finish_cmd()
                case_stack[-1] = ("case_cmd", paren_depth)
                i += 1
            elif stop_paren:
                if paren_depth > 0:
                    finish_cmd()
                    paren_depth -= 1
                    i += 1
                else:
                    if pending_heredocs:
                        raise _Unterminated()
                    finish_cmd()
                    return commands, i + 1
            else:
                finish_cmd()
                i += 1
            continue
        if ch in "<>":
            if i + 1 < n and cmd[i + 1] == "(":
                if cur_tok is None:
                    cur_tok = _Tok()
                cur_tok.has_subst = True
                _, i = _scan_script(cmd, i + 2, n, True, False)
                continue
            if (cur_tok is not None and not cur_tok.quoted
                    and not cur_tok.has_subst and cur_tok.text.isdigit()):
                cur_tok = None
            else:
                finish_tok()
            if cmd[i:i + 3] == "<<<":
                i += 3
                expect_redir_target = True
            elif cmd[i:i + 3] == "<<-":
                delim, i = _read_heredoc_delim(cmd, i + 3, n)
                pending_heredocs.append((delim, True))
            elif cmd[i:i + 2] == "<<":
                delim, i = _read_heredoc_delim(cmd, i + 2, n)
                pending_heredocs.append((delim, False))
            elif cmd[i:i + 2] in (">>", "<>", ">|", "<&", ">&"):
                i += 2
                expect_redir_target = True
            else:
                i += 1
                expect_redir_target = True
            continue
        if ch == "'":
            if cur_tok is None:
                cur_tok = _Tok()
                cur_tok.starts_quoted = True
            cur_tok.quoted = True
            end = cmd.find("'", i + 1, n)
            if end == -1:
                raise _Unterminated()
            if collect:
                for k in range(i + 1, end):
                    cur_tok.append(cmd[k], k, k + 1)
            i = end + 1
            continue
        if ch == '"':
            if cur_tok is None:
                cur_tok = _Tok()
                cur_tok.starts_quoted = True
            cur_tok.quoted = True
            i, _ = _scan_dquote(cmd, i + 1, n, cur_tok if collect else None)
            continue
        if ch == "\\":
            if i + 1 >= n:
                if cur_tok is None:
                    cur_tok = _Tok()
                    cur_tok.starts_quoted = True
                cur_tok.quoted = True
                if collect:
                    cur_tok.append("\\", i, i + 1)
                i += 1
                continue
            if cmd[i + 1] == "\n":
                i += 2
                continue
            if cur_tok is None:
                cur_tok = _Tok()
                cur_tok.starts_quoted = True
            cur_tok.quoted = True
            if collect:
                cur_tok.append(cmd[i + 1], i, i + 2)
            i += 2
            continue
        if ch == "`":
            if cur_tok is None:
                cur_tok = _Tok()
            cur_tok.has_subst = True
            i = _skip_backtick(cmd, i + 1, n)
            continue
        if ch == "$":
            k = _peek_after_cont(cmd, i + 1, n)
            if k < n and cmd[k] == "(":
                if cur_tok is None:
                    cur_tok = _Tok()
                cur_tok.has_subst = True
                k2 = _peek_after_cont(cmd, k + 1, n)
                if k2 < n and cmd[k2] == "(":
                    i = _skip_arith(cmd, k2 + 1, n)
                else:
                    _, i = _scan_script(cmd, k + 1, n, True, False)
                continue
            if k < n and cmd[k] == "{":
                if cur_tok is None:
                    cur_tok = _Tok()
                start = i
                i, sub = _skip_param(cmd, k + 1, n, in_dq=False)
                if sub:
                    cur_tok.has_subst = True
                elif collect:
                    cur_tok.unescaped_dollars.add(len(cur_tok.chars))
                    for m in range(start, i):
                        cur_tok.append(cmd[m], m, m + 1)
                continue
            if k < n and cmd[k] == "'":
                if cur_tok is None:
                    cur_tok = _Tok()
                    cur_tok.starts_quoted = True
                cur_tok.quoted = True
                cur_tok.has_subst = True
                i = _skip_ansi_c(cmd, k + 1, n)
                continue
            if k < n and cmd[k] == '"':
                if cur_tok is None:
                    cur_tok = _Tok()
                    cur_tok.starts_quoted = True
                cur_tok.quoted = True
                cur_tok.has_subst = True
                i, _ = _scan_dquote(cmd, k + 1, n, None)
                continue
            if cur_tok is None:
                cur_tok = _Tok()
            if collect:
                cur_tok.unescaped_dollars.add(len(cur_tok.chars))
                cur_tok.append(ch, i, i + 1)
            i += 1
            continue
        if cur_tok is None:
            cur_tok = _Tok()
        if collect:
            cur_tok.append(ch, i, i + 1)
        elif not cur_tok.quoted and not cur_tok.has_subst and len(cur_tok.chars) < 8:
            cur_tok.chars.append(ch)
        i += 1

    if stop_paren:
        raise _Unterminated()
    finish_cmd()
    return commands, i


def _is_assignment(tok):
    if tok.starts_quoted or tok.has_subst:
        return False
    m = _ASSIGN_RE.match(tok.text)
    if not m:
        return False
    if tok.spans:
        end = m.end()
        if tok.spans[end - 1][1] - tok.spans[0][0] != end:
            return False
    return True


def _home_prefix_span(tok, offset, home):
    if tok.has_subst:
        return None
    text = tok.text
    path = text[offset:]
    hlen = len(home)
    if path != home and not path.startswith(home + "/"):
        return None
    if any(idx in tok.unescaped_dollars for idx in range(offset, offset + hlen)):
        return None
    s = tok.spans[offset][0]
    e = tok.spans[offset + hlen - 1][1]
    return (s, e) if s < e else None


def _command_home_spans(tokens, home):
    i = 0
    n = len(tokens)
    while i < n:
        t = tokens[i]
        if not t.quoted and not t.has_subst and t.text in _SHELL_KEYWORDS:
            i += 1
            if (t.text == "time" and i < n and not tokens[i].quoted
                    and not tokens[i].has_subst and tokens[i].text in ("-p", "--")):
                i += 1
            continue
        break
    while i < n and _is_assignment(tokens[i]):
        i += 1
    while i < n:
        t = tokens[i]
        if t.quoted or t.has_subst:
            break
        w = t.text
        if w == "builtin":
            i += 1
            if (i < n and not tokens[i].quoted and not tokens[i].has_subst
                    and tokens[i].text == "--"):
                i += 1
            continue
        if w == "command":
            j = i + 1
            while j < n and not tokens[j].quoted and not tokens[j].has_subst:
                fw = tokens[j].text
                if fw == "--":
                    j += 1
                    break
                if fw == "-p":
                    j += 1
                    continue
                if len(fw) > 1 and fw[0] == "-" and all(c in "pvV" for c in fw[1:]):
                    if "v" in fw or "V" in fw:
                        return []
                    j += 1
                    continue
                break
            i = j
            continue
        if w == "exec":
            j = i + 1
            while j < n and not tokens[j].quoted and not tokens[j].has_subst:
                fw = tokens[j].text
                if fw == "--":
                    j += 1
                    break
                if fw in ("-c", "-l"):
                    j += 1
                    continue
                if fw == "-a":
                    j += 2
                    continue
                break
            i = j
            continue
        break
    if i >= n:
        return []
    prog_tok = tokens[i]
    if prog_tok.quoted or prog_tok.has_subst:
        return []
    prog = prog_tok.text
    out = []
    if prog in ("cd", "pushd"):
        j = i + 1
        while j < n:
            t = tokens[j]
            if t.has_subst:
                return []
            w = t.text
            if w == "--":
                j += 1
                break
            if len(w) > 1 and w[0] == "-" and all(c in "LPe@" for c in w[1:]):
                j += 1
                continue
            if prog == "pushd" and w == "-n":
                j += 1
                continue
            break
        if j < n:
            span = _home_prefix_span(tokens[j], 0, home)
            if span is not None:
                out.append(span)
        return out
    if prog == "git" or prog.rsplit("/", 1)[-1] == "git":
        j = i + 1
        while j < n:
            t = tokens[j]
            if t.has_subst:
                break
            w = t.text
            if w == "--":
                break
            if w == "-C":
                if j + 1 < n:
                    span = _home_prefix_span(tokens[j + 1], 0, home)
                    if span is not None:
                        out.append(span)
                j += 2
                continue
            if w.startswith("-C") and len(w) > 2:
                span = _home_prefix_span(t, 2, home)
                if span is not None:
                    out.append(span)
                j += 1
                continue
            if w in _GIT_VAL_GLOBAL:
                j += 2
                continue
            if w.startswith("-"):
                j += 1
                continue
            break
    return out


def scrub_home_path_wrappers(cmd, home=None):
    """Replace the exact `$HOME` prefix (at a path boundary) inside the
    directory argument of command-position `cd`/`pushd` and global `git -C`
    wrappers with `~`, leaving the rest of the path and every other token
    intact.

    Quote-aware, comment-aware, and heredoc-body-aware: never scrubs inside
    quotes, heredoc bodies, comments, `$(...)`/backtick substitutions, `VAR=`
    assignments, redirections, or `git` subcommand arguments. Fails closed
    (returns `cmd` unchanged) on unterminated quotes/substitutions, heredocs
    left pending across a closing `)` of `$(...)`/`<(...)`/`>(...)`, excessive
    nesting (`RecursionError`), or when `home` is not an absolute path with at
    least two `/` characters.

    In-place `~` substitution requires exact character spans in the raw
    command string so the rest of `cmd` stays byte-for-byte intact for regex
    matching and masked context lines."""
    if home is None:
        home = os.environ.get("HOME", "")
    home = home.rstrip("/")
    if not home or not home.startswith("/") or home.count("/") < 2 or home not in cmd:
        return cmd
    try:
        commands, _ = _scan_script(cmd, 0, len(cmd), False, True)
    except (_Unterminated, RecursionError):
        return cmd
    replacements = []
    for tokens in commands:
        replacements.extend(_command_home_spans(tokens, home))
    if not replacements:
        return cmd
    replacements.sort()
    parts = []
    pos = 0
    for s, e in replacements:
        if s < pos:
            continue
        parts.append(cmd[pos:s])
        parts.append("~")
        pos = e
    parts.append(cmd[pos:])
    return "".join(parts)
