"""pipe-status-guard check module.

`check(payload_text)` returns `(rc, stdout, stderr)`: rc 2 with the block
banner when a Bash command reads `$?` in the statement right after a pipeline
that ends in a filter, with pipefail off; `(0, "", "")` otherwise, and on any
input it cannot read. The rule, its exemptions and its known gaps are in the
header of hooks/pipe-status-guard.sh.

The scan has two steps. `_code` reduces the command to what bash executes as
syntax: heredoc bodies and comments gone, quoted text and substitutions
replaced by placeholders, and each live `$?` by one STATUS character. `_entries`
splits that into pipelines, each with the operator that ended it.
"""

import json
import os
import re
import sys

_LIB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _LIB not in sys.path:
    sys.path.append(_LIB)

import json_fields
from shell_quotes import MASK_FILL, masked_view, strip_heredoc_bodies

STATUS = "\ue010"  # a live read of `$?`
SUBST = "\ue011"  # a command substitution: it replaces `$?` when expanded
ARITH = "\ue012"  # a whole `((…))`: a character, so `_entries` cannot split it

_STATUS_READ = re.compile(r"\$(?:\?|\{\?\})")
_PIPESTATUS_READ = re.compile(r"\$\{?[#!]?PIPESTATUS|(?<![\w])PIPESTATUS\[")
_REDIRECT_OP = re.compile(r"<<<|<<-|<<|<>|<&|<|>>|>&|>\||>")
_REDIRECT_WORD = re.compile(r"^(?:\d*|&)(?:<<<|<<-|<<|<>|<&|<|>>|>&|>\||>)(.*)$", re.S)
_ESAC = re.compile(r"esac(?![\w-])")
_ASSIGNMENT = re.compile(r"^[A-Za-z_]\w*(?:\[[^\]]*\])?\+?=")
_FILTER = re.compile(r"(?:[a-z]*grep|head|tail|sed|awk|sort|wc|tee|cut|uniq|jq|keep-tail)\Z")
# Words that lead a statement but are not its command.
_KEYWORDS = frozenset(("if", "elif", "while", "until", "then", "do", "else", "!", "{", "time"))
_READERS = frozenset(
    ("echo", "printf", "[", "[[", "test", "local", "declare", "typeset", "export", "readonly")
)
# A line holding only these runs nothing that would replace `$?`. `!` and `time`
# alone are commands with a status of their own.
_OPENERS = _KEYWORDS - {"!", "time"}
# grep long options whose value may be the next word.
_GREP_VALUE_OPTIONS = frozenset(
    "--" + name
    for name in (
        "regexp file max-count after-context before-context context label binary-files "
        "devices directories include exclude exclude-from exclude-dir group-separator"
    ).split()
)


def _close_in_quotes(text, start):
    """Index just past the `)` closing the `(` at `start`, skipping quoted
    text; len(text) when there is none."""
    depth, quote, k = 0, None, start
    while k < len(text):
        ch = text[k]
        if ch == "\\" and quote != "'":
            k += 2
            continue
        if quote:
            if ch == quote:
                quote = None
        elif ch in "\"'":
            quote = ch
        elif ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                return k + 1
        k += 1
    return len(text)


def _backtick_end(text, start):
    """Index just past the backtick closing the one at `start`, or None."""
    k = start + 1
    while k < len(text):
        if text[k] == "\\":
            k += 2
            continue
        if text[k] == "`":
            return k + 1
        k += 1
    return None


def _quoted_data(span):
    """(placeholder, reads PIPESTATUS) for one masked run: a comment, or one or
    more adjacent quoted spans. Only a double-quoted span can read a status."""
    if span.startswith("#"):
        return " ", False
    out = ["_"]
    pipestatus = False
    quote, k = None, 0
    while k < len(span):
        ch = span[k]
        if quote is None:
            if ch == "$" and span[k + 1 : k + 2] == "'":
                quote, k = "$'", k + 2
                continue
            if ch in "\"'":
                quote = ch
        elif quote in ("'", "$'"):
            if ch == "\\" and quote == "$'":
                k += 2
                continue
            if ch == "'":
                quote = None
        elif ch == "\\" or span.startswith("$$", k):
            k += 2
            continue
        elif ch == '"':
            quote = None
        elif span.startswith("$(", k) and not span.startswith("$((", k):
            end = _close_in_quotes(span, k + 1)
            pipestatus = pipestatus or _PIPESTATUS_READ.search(span, k, end) is not None
            out.append(SUBST)
            k = end
            continue
        elif ch == "`" and _backtick_end(span, k) is not None:
            end = _backtick_end(span, k)
            pipestatus = pipestatus or _PIPESTATUS_READ.search(span, k, end) is not None
            out.append(SUBST)
            k = end
            continue
        else:
            read = _STATUS_READ.match(span, k)
            if read:
                out.append(STATUS)
                k = read.end()
                continue
            if _PIPESTATUS_READ.match(span, k):
                pipestatus = True
        k += 1
    return "".join(out), pipestatus


def _paren_pairs(view):
    """{index of `(`: index of its `)`} over the masked view."""
    pairs, stack, k = {}, [], 0
    while k < len(view):
        if view[k] == "\\":
            k += 2
            continue
        if view[k] == "(":
            stack.append(k)
        elif view[k] == ")" and stack:
            pairs[stack.pop()] = k
        k += 1
    return pairs


def _code(cmd):
    """(code, reads PIPESTATUS) for a command: the text `_entries` splits."""
    text = strip_heredoc_bodies(cmd)
    view = masked_view(text)
    pipestatus = _PIPESTATUS_READ.search(view) is not None
    pairs = _paren_pairs(view)
    out = []
    k, n = 0, len(text)
    while k < n:
        ch = view[k]
        if ch == MASK_FILL:
            end = k
            while end < n and view[end] == MASK_FILL:
                end += 1
            data, reads = _quoted_data(text[k:end])
            pipestatus = pipestatus or reads
            out.append(data)
            k = end
        elif ch == "\\":
            nxt = text[k + 1 : k + 2]
            if nxt != "\n":
                # `\tail` runs tail; an escaped operator or `$` is literal.
                out.append(nxt if nxt.isalnum() else "q")
            k += 2
        elif view.startswith("$$", k):
            out.append("q")
            k += 2
        elif _STATUS_READ.match(view, k):
            out.append(STATUS)
            k = _STATUS_READ.match(view, k).end()
        elif ch == "`" and _backtick_end(text, k) is not None:
            end = _backtick_end(text, k)
            pipestatus = pipestatus or _PIPESTATUS_READ.search(text, k, end) is not None
            out.append(SUBST)
            k = end
        elif ch in "$<>(" and view.startswith("((", k + (ch != "(")):
            # `((…))` / `$((…))`: arithmetic when the inner `(` closes right
            # before the outer one; its `|` and `&&` are not operators.
            outer = k + (ch != "(")
            end = pairs.get(outer)
            if ch in "<>" or end is None or pairs.get(outer + 1) != end - 1:
                out.append(ch)
                k += 1
            else:
                reads = STATUS in _code(text[outer + 2 : end - 1])[0]
                out.append(ARITH + (STATUS if reads else ""))
                k = end + 1
        elif ch in "$<>" and view[k + 1 : k + 2] == "(" and (k + 1) in pairs:
            end = pairs[k + 1] + 1
            pipestatus = pipestatus or _PIPESTATUS_READ.search(text, k, end) is not None
            # A process substitution does not replace `$?`.
            out.append(SUBST if ch == "$" else "q")
            k = end
        elif view.startswith("${", k):
            end = view.find("}", k)
            end = n if end == -1 else end + 1
            body = view[k:end]
            if "|" in body or ";" in body or "&" in body:
                out.append("q")
                k = end
            else:
                out.append("$")
                k += 1
        else:
            out.append(ch)
            k += 1
    return "".join(out), pipestatus


def _pattern_end(code, k):
    """Index just past the `)` closing the case pattern that starts at `k`."""
    depth = 0
    if code.startswith("(", k):
        k += 1
    while k < len(code):
        if code[k] == "(":
            depth += 1
        elif code[k] == ")":
            if depth == 0:
                return k + 1
            depth -= 1
        k += 1
    return k


def _entries(code):
    """[(stages, terminator)] in text order; a stage is a list of words. `(` and
    `)` are their own entries with no words. Case patterns are dropped, so their
    `)` and `|` are not read as a subshell closer or a pipe."""
    entries = []
    stages, words, word = [[]], None, []
    words = stages[0]
    in_test = False
    pattern = False  # a case pattern comes next
    k, n = 0, len(code)

    def flush():
        nonlocal in_test, pattern
        if word:
            text = "".join(word)
            if text == "[[" and all(w in _KEYWORDS for w in words):
                in_test = True
            elif text == "]]":
                in_test = False
            words.append(text)
            word.clear()
            head = _command(words) if text == "in" else []
            if len(head) == 3 and head[0] == "case":
                pattern = True

    def end(term):
        nonlocal stages, words, in_test
        flush()
        if any(stages):
            entries.append((stages, term))
        stages = [[]]
        words = stages[0]
        in_test = False

    while k < n:
        ch = code[k]
        if pattern:
            end("in")
            # `&` here is the tail of `;;&`.
            if ch in " \t\n&":
                k += 1
                continue
            pattern = False
            if not _ESAC.match(code, k):
                k = _pattern_end(code, k)
        elif ch in " \t":
            flush()
            k += 1
        elif in_test and ch in "\n;&|()<>":
            flush()
            k += 1
        elif ch == "&" and code[k + 1 : k + 2] == ">":
            flush()
            word.append("&")
            k += 1
        elif ch in "<>":
            head = "".join(word)
            if head and not (head.isdigit() or head == "&"):
                flush()
            op = _REDIRECT_OP.match(code, k)
            word.append(op.group())
            k = op.end()
        elif ch == "\n":
            flush()
            # A newline after `|` or before any word continues or separates
            # nothing.
            if stages[-1] or len(stages) == 1:
                end("\n")
            k += 1
        elif ch == ";":
            double = code[k + 1 : k + 2] in (";", "&")
            end(";;" if double else ";")
            pattern = double
            k += 2 if double else 1
        elif code.startswith("&&", k) or code.startswith("||", k):
            end(code[k : k + 2])
            k += 2
            while k < n and code[k] in " \t\n":
                k += 1
        elif ch == "|":
            flush()
            stages.append([])
            words = stages[-1]
            k += 2 if code[k + 1 : k + 2] == "&" else 1
        elif ch == "&":
            end("&")
            k += 1
        elif ch in "()":
            end(ch)
            entries.append(([], ch))
            k += 1
        else:
            word.append(ch)
            k += 1
    end(None)
    return entries


def _command(words):
    """`words` without leading keywords."""
    i = 0
    while i < len(words) and words[i] in _KEYWORDS:
        i += 1
    return words[i:]


def _pipefail_after(words, state):
    """The pipefail state after a statement: only a leading `set` changes it."""
    words = _command(words)
    if not words or words[0] != "set":
        return state
    for flag, value in zip(words[1:], words[2:]):
        if value == "pipefail" and re.match(r"[-+][A-Za-z]*o\Z", flag):
            state = flag[0] == "-"
    return state


def _verdict_grep(args):
    """True when grep's arguments hold -c or -q: its status is then the answer."""
    skip = False
    for arg in args:
        if skip:
            skip = False
        elif arg == "--":
            break
        elif arg in ("--count", "--quiet", "--silent"):
            return True
        elif arg in _GREP_VALUE_OPTIONS:
            skip = True
        elif arg.startswith("-") and not arg.startswith("--"):
            for i, letter in enumerate(arg[1:], 1):
                if letter in "cq":
                    return True
                if letter in "efmABCDd":
                    # The rest of the bundle, or the next word, is its value.
                    skip = i == len(arg) - 1
                    break
    return False


def _filter_name(stage):
    """The filter a last stage runs, or None."""
    args = []
    skip = False
    for word in stage:
        redirect = _REDIRECT_WORD.match(word)
        if skip:
            skip = False
        elif redirect:
            skip = not redirect.group(1)
        elif args or not _ASSIGNMENT.match(word):
            args.append(word)
    args = _command(args)
    if not args:
        return None
    name = args[0].rsplit("/", 1)[-1]
    if not _FILTER.match(name):
        return None
    if name.endswith("grep") and _verdict_grep(args[1:]):
        return None
    return name


def _first_is_status(words):
    """True when a status read comes before any substitution in `words`: a
    substitution expanded first replaces `$?`."""
    for word in words:
        for ch in word:
            if ch in (STATUS, SUBST):
                return ch == STATUS
    return False


def _reads_status(words):
    """True when the statement starting with `words` reads `$?`."""
    words = _command(words)
    while words and _ASSIGNMENT.match(words[0]):
        if STATUS in words[0] or SUBST in words[0]:
            return _first_is_status(words[:1])
        words = words[1:]
    if not words or not (words[0] in _READERS or words[0].startswith(ARITH)):
        return False
    return _first_is_status(words)


def _braces(stages, braces, pipefail, header):
    """(pipefail, header) after the statement's `{` and `}`. `braces` holds one
    (function body, pipefail at the `{`) per open group; a function body's `}`
    restores that state, since defining a function runs nothing. `header` is
    True between a function's name and its body."""
    for words in stages:
        if words and words[0] == "function":
            header, words = True, words[2:]
        for word in words:
            if word == "{":
                braces.append((header, pipefail))
                header = False
            elif word == "}" and braces:
                function, before = braces.pop()
                if function:
                    pipefail = before
            elif word not in _KEYWORDS:
                header = False
                break
    return pipefail, header


def _next_statement(entries, i):
    """The first stage of the statement after `entries[i]`, past any lines that
    hold only keywords; [] when there is none."""
    for stages, _term in entries[i + 1 :]:
        if not stages:
            return []
        if len(stages) > 1 or not all(word in _OPENERS for word in stages[0]):
            return stages[0]
    return []


def _scan(cmd):
    """The filter whose status a later `$?` read gets, or None."""
    code, pipestatus = _code(cmd)
    if pipestatus:
        return None
    entries = _entries(code)
    pipefail = False
    header = False
    subshells, braces = [], []
    for i, (stages, term) in enumerate(entries):
        if not stages:
            if term == "(":
                subshells.append(pipefail)
                header = False
            else:
                # `name()`: empty parentheses after a word that assigns nothing.
                if i >= 2 and entries[i - 1] == ([], "(") and entries[i - 2][1] == "(":
                    before = entries[i - 2][0]
                    if before and before[-1]:
                        header = not before[-1][-1].endswith("=")
                if subshells:
                    pipefail = subshells.pop()
            continue
        pipefail, header = _braces(stages, braces, pipefail, header)
        if len(stages) == 1:
            words = stages[0]
            if words[0] == "function":
                words = words[2:]
            pipefail = _pipefail_after(words, pipefail)
            continue
        if pipefail or term not in (";", "\n"):
            continue
        name = _filter_name(stages[-1])
        if name and _reads_status(_next_statement(entries, i)):
            return name
    return None


def _banner(name):
    return f"""
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
PIPE STATUS GUARD — $? after a pipeline is the filter's status
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
pipefail is off, so the `$?` read after this pipeline is the exit
status of `{name}`, its last stage, not of the command upstream.

Rewrite it one of two ways:
  - Put `set -o pipefail` before the pipeline:
      set -o pipefail; CMD | {name} ...; echo "rc=$?"
  - Read the stage you mean right after the pipeline:
      CMD | {name} ...; echo "rc=${{PIPESTATUS[0]}}"
    0 is the FIRST stage. Index the stage you mean; that also covers
    a case where the status of `{name}` was the one you wanted.

This block stopped the WHOLE command: nothing in it ran.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
"""


def check(payload_text):
    allow = (0, "", "")
    try:
        payload = json_fields.normalize_surrogates(json.loads(payload_text))
    except ValueError:
        return allow
    if not isinstance(payload, dict) or payload.get("tool_name") != "Bash":
        return allow
    tool_input = payload.get("tool_input")
    cmd = tool_input.get("command") if isinstance(tool_input, dict) else None
    if not isinstance(cmd, str):
        return allow
    # Repeats the wrapper's prefilter: bundle mode never runs the bash side.
    if "|" not in cmd or ("$?" not in cmd and "${?}" not in cmd):
        return allow
    name = _scan(cmd)
    if name is None:
        return allow
    return (2, "", _banner(name))
