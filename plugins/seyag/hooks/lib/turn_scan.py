"""Shared transcript turn-scanning and Bash write-target extraction for Stop hooks.

Extracted from promise-ledger-check.sh (with its behaviour preserved byte-for-byte)
and shared with lesson-claim-check.sh.

Public functions:
    tail_lines(path, n)         the lines (bytes) in the last n bytes of a log
    load_records(path)          tail-bounded JSONL read (TAIL_BYTES = 4_000_000)
    is_genuine_user(entry)      True for a non-meta user record carrying text
    current_turn(records)       slice from the last genuine user record (or [])
    closing_text(records, lam)  LAM when non-blank, else last text after the last tool_use
    is_signed_empty(entry)      True for a thinking-only entry with blank thinking text
    strip_code(text)            strip fenced code blocks, then inline code spans
    tool_uses(turn)             yield assistant tool_use blocks in the turn
    bash_write_targets(cmd)     strict list of paths a Bash command writes
    command_write_targets(argv) paths one walked command (argv, quoting gone) writes
    script_write_targets(text)  paths Python/Node/Perl/Ruby code text writes
    command_argvs(cmd)          argv of each simple command, runners unwrapped
    tail_command_argvs(cmd)     argv of the LAST statement of an ambiguous cmd
    has_tracker_filing(cmd)     True when cmd holds a tracker CLI filing call
"""

import json
import os
import re

from shell_quotes import (
    ESCAPED_BLANK,
    QUOTED_SPAN,
    heredoc_openers,
    simple_commands,
    strip_heredoc_bodies,
    strip_quoted_indexed,
    strip_redirections,
    unwrap_runners,
)

# Read only the tail: a long session's transcript can be hundreds of MB, and Stop
# hooks run at every turn end. Same bound as blocking-question-channel-check.sh.
TAIL_BYTES = 4_000_000

_WRITE_REDIR_OP = re.compile(r"^(?:\d+|&)?>>?$")
_WRITE_REDIR_GLUED = re.compile(r"^(?:\d+|&)?>>?(.+)$")

_PY_OPEN_RE = re.compile(
    r"""\bopen\(\s*(['"])([^'"]+)\1\s*,\s*(?:mode\s*=\s*)?(['"])[wa][^'"]*\3"""
)
_PY_PATH_WRITE_RE = re.compile(
    r"""\bPath\(\s*(['"])([^'"]+)\1\s*\)\s*\.\s*write_(?:text|bytes)\s*\("""
)
_NODE_WRITE_RE = re.compile(
    r"""\b(?:writeFileSync|appendFileSync)\(\s*(['"])([^'"]+)\1"""
)


def is_genuine_user(entry):
    """True when `entry` is a user turn carrying real text, not a tool_result envelope."""
    if entry.get("type") != "user" or entry.get("isMeta"):
        return False
    content = entry.get("message", {}).get("content")
    if isinstance(content, str):
        return len(content.strip()) > 0
    if isinstance(content, list):
        return any(b.get("type") == "text" for b in content)
    return False


def tail_lines(path, tail_bytes=TAIL_BYTES):
    """The lines, as bytes, in the last `tail_bytes` of `path`, without the partial
    first one when the file is longer. Raises OSError."""
    with open(path, "rb") as f:
        size = f.seek(0, os.SEEK_END)
        f.seek(max(0, size - tail_bytes))
        lines = f.read().split(b"\n")
    return lines[1:] if size > tail_bytes else lines


def load_records(path):
    """Read up to TAIL_BYTES from the end of `path` and return parsed JSON records,
    or None on OSError. Skips lines that are not JSON or are nested too deep to parse."""
    try:
        lines = tail_lines(path)
    except OSError:
        return None
    records = []
    for ln in lines:
        ln = ln.decode("utf-8", "replace").strip()
        if not ln:
            continue
        try:
            records.append(json.loads(ln))
        except (ValueError, RecursionError):
            continue
    return records


def current_turn(records):
    """Return the slice of `records` from the last genuine user record onward,
    or `[]` when no genuine user record is present in the window."""
    turn_start = None
    for i in range(len(records) - 1, -1, -1):
        if is_genuine_user(records[i]):
            turn_start = i
            break
    return records[turn_start:] if turn_start is not None else []


def closing_text(records, lam=""):
    """Return `lam` when non-blank, else the last assistant text block written
    after the last assistant `tool_use` in `records` ("" when none follows it).

    Callers pass the current turn (or the whole tail when no boundary was
    found). Text written before a later tool call is mid-turn narration, not
    the closing, so a tool_use resets the candidate: a closing the transcript
    does not carry (see `is_signed_empty`) yields "" rather than older text."""
    if lam and lam.strip():
        return lam
    final_text = ""
    for entry in records:
        if entry.get("type") != "assistant":
            continue
        for block in entry.get("message", {}).get("content", []) or []:
            if not isinstance(block, dict):
                continue
            if block.get("type") == "tool_use":
                final_text = ""
            elif block.get("type") == "text":
                final_text = block.get("text", "")
    return final_text


def is_signed_empty(entry):
    """True for an assistant entry whose content is only thinking blocks with
    blank thinking text: a closing recorded without its prose (an
    Anthropic-lane recording shape, TASK-67). Twin: is_signed_empty in
    tests/replay-stop-hook.sh."""
    if entry.get("type") != "assistant":
        return False
    content = entry.get("message", {}).get("content")
    if not isinstance(content, list) or not content:
        return False
    return all(
        isinstance(b, dict)
        and b.get("type") in ("thinking", "redacted_thinking")
        and not str(b.get("thinking") or "").strip()
        for b in content
    )


def strip_code(text):
    """Strip fenced code blocks first, then single-line inline backtick spans."""
    text = re.sub(r"```.*?```", "", text, flags=re.S)
    return re.sub(r"`[^`\n]*`", "", text)


def tool_uses(turn):
    """Yield every assistant `tool_use` content block in `turn`."""
    for entry in turn:
        if entry.get("type") != "assistant":
            continue
        for block in entry.get("message", {}).get("content", []) or []:
            if block.get("type") == "tool_use":
                yield block


def _extract_script_writes(text, add_target):
    """Extract literal file targets from Python and Node file-write calls in `text`."""
    for m in _PY_OPEN_RE.finditer(text):
        add_target(m.group(2))
    for m in _PY_PATH_WRITE_RE.finditer(text):
        add_target(m.group(2))
    for m in _NODE_WRITE_RE.finditer(text):
        add_target(m.group(2))


class _Sink:
    """Ordered, de-duplicated write targets, returned exactly as written."""

    def __init__(self, items, seen):
        self.items = items
        self.seen = seen

    def add(self, t):
        if not t:
            return
        if t not in self.seen:
            self.seen.add(t)
            self.items.append(t)


# Quoted spans are swapped for one private-use character per span (see `_tagged`),
# so a tag never equals an operator or a program name, and the tag's index
# recovers the span's value. The range sits outside the BMP-private codepoints
# shell_quotes uses, and `_tagged` refuses input that already contains it.
_TAG_BASE = 0xF0000
_INTERPRETER_RE = re.compile(r"^(?:python3(?:\.\d+)?|python|node|perl|ruby)$")


def _tagged(text):
    """`(scan_text, values)`: `text` with each quoted span replaced by a tag that
    indexes `values`. `(text, None)` when `text` cannot be indexed (an unterminated
    quote, or a character already in the tag range); callers then read it raw."""
    if any(ord(c) >= _TAG_BASE for c in text):
        return text, None
    got = strip_quoted_indexed(text)
    if got is None:
        return text, None
    view, values = got
    out = []
    k = 0
    for ch in view:
        if ch == QUOTED_SPAN:
            out.append(chr(_TAG_BASE + k))
            k += 1
        else:
            out.append(ch)
    return "".join(out), values


def _resolve(word, values):
    """`word` with each tag replaced by its quoted value and each escaped blank by a space."""
    if values is None:
        return word
    out = []
    for ch in word:
        o = ord(ch)
        if _TAG_BASE <= o < _TAG_BASE + len(values):
            out.append(values[o - _TAG_BASE])
        elif ch == ESCAPED_BLANK:
            out.append(" ")
        else:
            out.append(ch)
    return "".join(out)


def _interpreter_heredoc_bodies(cmd):
    """Bodies of heredocs whose command word is a Python, Node, Perl or Ruby interpreter."""
    bodies = []
    for m in heredoc_openers(cmd):
        before = simple_commands(cmd[: m.start()])
        if not before or not before[-1]:
            continue
        argv, _ = unwrap_runners(before[-1])
        if not argv or not _INTERPRETER_RE.match(os.path.basename(argv[0])):
            continue
        nl = cmd.find("\n", m.end())
        if nl < 0:
            continue
        strip_tabs = m.group(1) == "-"
        delim = m.group(3)
        lines = []
        for ln in cmd[nl + 1 :].split("\n"):
            if (ln.lstrip("\t") if strip_tabs else ln) == delim:
                break
            lines.append(ln)
        bodies.append("\n".join(lines))
    return bodies


def _command_writes(raw, values, add):
    """Add to `add` every path the one simple command `raw` writes, in command order.

    `raw` holds the command's words and `values` is the `_tagged` value table of the
    text it came from (None when the words are already unquoted, as `command_write_targets`
    passes them)."""
    if not raw:
        return

    # 1. Output redirections, read from the tagged words: a quoted `>` carries a
    # tag, so it never equals the operator.
    i = 0
    while i < len(raw):
        w = raw[i]
        if _WRITE_REDIR_OP.match(w):
            if i + 1 < len(raw):
                t = _resolve(raw[i + 1], values)
                if t and not t.startswith("&"):
                    add(t)
            i += 2
            continue
        m = _WRITE_REDIR_GLUED.match(w)
        if m:
            # A blank in the target is allowed only when it came from a quoted span
            # (`>'a b.md'`): an unquoted blank would have split the word.
            quoted = values is not None and any(
                _TAG_BASE <= ord(c) < _TAG_BASE + len(values) for c in m.group(1)
            )
            t = _resolve(m.group(1), values)
            if t and not t.startswith("&") and (quoted or not any(c.isspace() for c in t)):
                add(t)
        i += 1

    argv_t, _ = unwrap_runners(raw)
    argv_t = strip_redirections(argv_t)
    if not argv_t:
        return
    argv = [_resolve(w, values) for w in argv_t]
    prog = os.path.basename(argv[0])

    # 2. Inline code of an interpreter: `python3 -c "..."`, `node -e "..."`.
    if _INTERPRETER_RE.match(prog):
        for j in range(1, len(argv) - 1):
            if argv[j] in ("-c", "-e"):
                _extract_script_writes(argv[j + 1], add)

    # 3. `tee`: every non-option operand in the simple command.
    if prog == "tee":
        opts_done = False
        for a in argv[1:]:
            if not opts_done and a == "--":
                opts_done = True
                continue
            if not opts_done and a.startswith("-"):
                continue
            if a:
                add(a)
        return

    # 4. `sed -i` and `perl -i...`: file operands after the script, or all
    # non-option operands when `-e` or `-f` is present.
    if prog in ("sed", "perl"):
        in_place = False
        has_script_opt = False
        operands = []
        opts_done = False
        args = argv[1:]
        j = 0
        while j < len(args):
            a = args[j]
            if opts_done:
                if a:
                    operands.append(a)
                j += 1
                continue
            if a == "--":
                opts_done = True
                j += 1
                continue
            if a.startswith("--") and prog == "sed":
                if a == "--in-place" or a.startswith("--in-place="):
                    in_place = True
                elif a in ("--expression", "--file"):
                    has_script_opt = True
                    j += 2
                    continue
                elif a.startswith(("--expression=", "--file=")):
                    has_script_opt = True
                j += 1
                continue
            if a.startswith("-") and a != "-":
                flags = a[1:]
                if "i" in flags:
                    in_place = True
                    if prog == "sed" and flags == "i" and j + 1 < len(args) and args[j + 1] == "":
                        j += 2
                        continue
                pre_i, sep, post_i = flags.partition("i")
                active_flags = pre_i + ("i" if sep else "")
                if sep and post_i[:1] in ("p", "n", "e", "E", "f", "r", "s", "z", "u"):
                    active_flags += post_i
                script_chars = ("e", "f", "E") if prog == "perl" else ("e", "f")
                if any(c in active_flags for c in script_chars):
                    has_script_opt = True
                    if active_flags[-1:] in script_chars and (
                        not sep or post_i == active_flags[len(pre_i) + 1 :]
                    ):
                        j += 2
                        continue
                j += 1
                continue
            if a:
                operands.append(a)
            j += 1
        if in_place:
            file_ops = operands if has_script_opt else operands[1:]
            for f in file_ops:
                add(f)
        return

    # 5. `cp`, `mv` and `install`: the target is the `-t DIR` / `--target-directory`
    # value when given (the operands are then sources), else the last operand.
    if prog in ("cp", "mv", "install"):
        target_dir = None
        operands = []
        opts_done = False
        args = argv[1:]
        j = 0
        while j < len(args):
            a = args[j]
            j += 1
            if opts_done:
                if a:
                    operands.append(a)
            elif a == "--":
                opts_done = True
            elif a.startswith("--target-directory="):
                target_dir = a.split("=", 1)[1]
            elif a == "--target-directory":
                target_dir = args[j] if j < len(args) else None
                j += 1
            elif a.startswith("--"):
                continue
            elif a.startswith("-") and a != "-":
                # A short cluster: `-t DIR`, `-tDIR`, `-rt DIR`; `-S SUFFIX` takes a value too.
                for k in range(1, len(a)):
                    if a[k] not in "St":
                        continue
                    rest = a[k + 1 :]
                    if rest:
                        value = rest
                    else:
                        value = args[j] if j < len(args) else None
                        j += 1
                    if a[k] == "t":
                        target_dir = value
                    break
            elif a.startswith("-"):
                continue
            elif a:
                operands.append(a)
        if target_dir:
            add(target_dir if target_dir.endswith("/") else target_dir + "/")
            return
        min_ops = 1 if prog == "install" else 2
        if len(operands) >= min_ops:
            add(operands[-1])
        return


def _collect(cmd, sink):
    """Add to `sink` every path `cmd` writes, in command order."""
    # Heredoc bodies are data here; the interpreter ones are scanned separately.
    scan_text = strip_heredoc_bodies(cmd)
    text, values = _tagged(scan_text)

    for raw in simple_commands(text):
        _command_writes(raw, values, sink.add)
    for body in _interpreter_heredoc_bodies(cmd):
        _extract_script_writes(body, sink.add)


def command_write_targets(argv):
    """The ordered, de-duplicated paths one simple command writes, from its argv.

    `argv` is a command as `shell_state.walk` hands it over: quoting already gone, so a
    quoted `'>x'` argument reads as a write. Redirection words stay in it, as the walk
    keeps them. `[]` for an empty argv. Otherwise the same targets `bash_write_targets`
    reads from the same command's text, with the same recognised shapes."""
    if not argv:
        return []
    sink = _Sink([], set())
    _command_writes(argv, None, sink.add)
    return sink.items


def script_write_targets(text):
    """The literal file targets of Python, Node, Perl or Ruby code `text` writes (the
    `open(..., 'w')`, `Path(...).write_text`, `writeFileSync` shapes `bash_write_targets`
    reads from an interpreter's `-c`/`-e` argument or heredoc body)."""
    sink = _Sink([], set())
    _extract_script_writes(text, sink.add)
    return sink.items


_AMBIGUOUS_HASH = re.compile(r"(?:^|\s)#")


def _ambiguous(cmd):
    """True when `cmd` holds a construct this reader cannot read with certainty:
    an unbalanced quote, a backslash, `$'`, or a `#` that may start a comment.
    Checked on the raw text, conservatively (a quoted backslash or `#` also counts)."""
    if strip_quoted_indexed(cmd) is None:
        return True
    return "\\" in cmd or "$'" in cmd or bool(_AMBIGUOUS_HASH.search(cmd))


def command_argvs(cmd):
    """argv (word values, runner prefixes unwrapped) of each simple command `cmd`
    runs at top level. `[]` for an ambiguous command, as in `bash_write_targets`."""
    if not cmd or not cmd.strip() or _ambiguous(cmd):
        return []
    scan_text, values = _tagged(strip_heredoc_bodies(cmd))
    out = []
    for raw in simple_commands(scan_text):
        argv, _ = unwrap_runners(raw)
        if argv:
            out.append([_resolve(w, values) for w in argv])
    return out


_TRACKER_FILING_RE = re.compile(
    r"\b(?:tracker|backlog(?:\.md)?)\s+task\s+(?:create|edit)\b"
)


def has_tracker_filing(cmd):
    """True when `cmd` holds `tracker|backlog(.md)? task create|edit` outside
    quoted spans and heredoc bodies, so a grep pattern or commit message that
    only mentions a filing does not count. When the quoting cannot be read
    (`strip_quoted_indexed` returns None), the raw `cmd` is searched instead:
    crediting is loose. Not built on `command_argvs`, which refuses any
    backslash and any comment-like `#`, and real multi-line filings carry
    both."""
    stripped = strip_quoted_indexed(strip_heredoc_bodies(cmd))
    view = cmd if stripped is None else stripped[0]
    return bool(_TRACKER_FILING_RE.search(view))


# The tail fallback (tail_command_argvs): statement separators at top level of
# the quote-tagged view, and the constructs whose presence refuses the tail.
_TAIL_SPLIT_RE = re.compile(r";|&&|\|\||\n")
_TAIL_COMMENT_RE = re.compile(r"(?:^|[\s;|&()<>])#")
_TAIL_CMD_REFUSE_SUBSTRINGS = ("$(", "`", "<(", ">(")
_TAIL_REFUSE_SUBSTRINGS = ("\\",)
_TAIL_WRAPPER_BASENAMES = ("bash", "sh", "zsh", "dash", "ksh", "eval")
_TAIL_WRAPPER_RUNNERS = ("xargs", "parallel", "watch")


def tail_command_argvs(cmd):
    """argv lists (word values, runner prefixes unwrapped) of the LAST top-level
    statement of `cmd`, or `[]` — the fallback for a caller whose strict
    `command_argvs` read returned `[]` because an EARLIER part of the command is
    ambiguous (a backslash, `$'`, a quoted `#`), so a real command chained after
    it would otherwise go unseen. Additive: `command_argvs` and its other callers
    are unchanged.

    Conservative on purpose:
    - `[]` when `strip_quoted_indexed(cmd)` is None (an unbalanced quote — the
      quote structure is unreadable);
    - the scan runs on the quote-tagged view of `strip_heredoc_bodies(cmd)`, so
      a quoted separator never splits, a pick inside a quoted span stays one
      opaque argv word (never a word match), and a heredoc body is unreachable;
    - the tail is everything after the LAST top-level `;`, `&&`, `||` or
      newline in that view, parsed with `simple_commands` + `unwrap_runners`
      exactly as `command_argvs` does;
    - `[]` when the tagged view holds unquoted `$(`, a backtick, `<(` or `>(`
      anywhere, when the last line of the tagged view holds a top-level `#`
      comment opener, or when the tail still holds a raw `\\`;
    - `[]` when the tail's command word is an exec wrapper (`bash`, `sh`, `zsh`,
      `dash`, `ksh`, `eval`) or a runner `unwrap_runners` stripped (`xargs`,
      `parallel`, `watch`): a pick inside a wrapper body must not count in this
      fallback. On unambiguous commands the strict reader already unwraps
      wrappers, and its behaviour there is unchanged.
    """
    if not cmd or not cmd.strip():
        return []
    if strip_quoted_indexed(cmd) is None:
        return []
    text, values = _tagged(strip_heredoc_bodies(cmd))
    if values is None:
        return []
    if any(s in text for s in _TAIL_CMD_REFUSE_SUBSTRINGS):
        return []
    if _TAIL_COMMENT_RE.search(text.rsplit("\n", 1)[-1]):
        return []
    last = None
    for m in _TAIL_SPLIT_RE.finditer(text):
        last = m
    tail = text[last.end():] if last is not None else text
    if any(s in tail for s in _TAIL_REFUSE_SUBSTRINGS):
        return []
    out = []
    for raw in simple_commands(tail):
        if not raw:
            continue
        argv, info = unwrap_runners(raw)
        if not argv:
            continue
        if os.path.basename(argv[0]) in _TAIL_WRAPPER_BASENAMES:
            return []
        if any(r in info["runners"] for r in _TAIL_WRAPPER_RUNNERS):
            return []
        out.append([_resolve(w, values) for w in argv])
    return out


def bash_write_targets(cmd):
    """Return the list of file paths that `cmd` writes, exactly as written.

    An ambiguous command gives no credit (by design): an unbalanced quote, a
    backslash, `$'`, or a `#` that may start a comment returns `[]`. There is no
    `cd` tracking: a relative target is returned as written, and a `cd` in the
    same command is not applied to it. There is no recursion into `bash -c`,
    `$(...)` or backticks: a write inside them is not reported.

    Recognised write shapes:
    - Redirects: `>`, `>>`, `N>`, `N>>`, `&>`, `&>>` followed by a target not
      starting with `&` (`2>&1` and `>&2` are fd duplications, not file writes).
      Only UNQUOTED operators count: a quoted `'>'` is an argument. A quoted
      target (`> 'hooks/x'`) is still a target.
    - `tee`: every non-option operand in the simple command.
    - `sed -i` and `perl -i...`: the file operands (after the script operand, or
      every non-option operand when `-e` or `-f` is present).
    - `cp`, `mv` and `install`: the `-t DIR` / `--target-directory` value when
      given, else the last non-option operand.
    - Python, Node, Perl and Ruby inline writes: the `-c` / `-e` argument of an
      interpreter (`python`, `python3`, `python3.N`, `node`, `perl`, `ruby`), and the
      body of a heredoc whose command word is one of them. Within that code: first
      string literal of `open(..., 'w'|'a'...)`, string literal in
      `Path("...").write_text(` / `.write_bytes(`, and first string literal of
      `writeFileSync(` / `appendFileSync(`.
      Interpreter-shaped text anywhere else (a commit message, a `cat` heredoc) is not scanned.
    """
    if not cmd or not cmd.strip() or _ambiguous(cmd):
        return []
    sink = _Sink([], set())
    _collect(cmd, sink)
    return sink.items
