"""The judge behind hooks/owner-command-shape-check.sh: detect fenced multi-line
or heredoc shell commands handed to the owner in a Stop closing message.

Run as a script (`python3 -I owner_command_shape.py`, Stop hook JSON on stdin):
prints one `<reason>\\t<preview>` line per flagged fenced block, else nothing.
Always exits 0 on malformed/missing input (fail-open).

No top-level side effects: importing this module runs nothing.
"""

import json
import os
import re
import string
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
if _HERE not in sys.path:
    sys.path.insert(0, _HERE)

from ask_detect import prose_tokens  # noqa: E402
from shell_quotes import heredoc_openers, strip_heredoc_bodies  # noqa: E402
from turn_scan import closing_text, current_turn, is_signed_empty, load_records  # noqa: E402

SHELL_LANGS = frozenset({"bash", "sh", "zsh", "shell", "console"})
_NEGATION_TOKENS = frozenset({"[", "[[", "test", "("})

_FENCE_OPEN_RE = re.compile(r"^\s{0,3}(`{3,}|~{3,})([^\n]*)$")
_BANG_START_RE = re.compile(r"^\s*!\s+([A-Za-z0-9~./$_\-\[\(][^\s]*)")
_PROMPT_PREFIX_RE = re.compile(r"^\s*(?:!\s+|\$\s+)")
_SENTENCE_SPLIT_RE = re.compile(r"(?<=[.!?])\s+|\n+")
_INLINE_CODE_RE = re.compile(r"`[^`\n]*`")
_SHORT_DOUBLE_QUOTE_RE = re.compile(r'"[^"\n]{0,80}"|“[^”\n]{0,80}”')
_BOLD_RE = re.compile(r"\*\*|__")

_NEGATIVE_INTRO_RE = re.compile(
    r"\b(?:for\s+example|illustrative|example\s+(?:output|snippet|block|usage|command))\b"
    r"|\be\.g\.(?!\w)"
    r"|^\s*(?:[-*+]\s+)?example\s*:"
    r"|\b(?:don['’]?t|do\s+not|never|no\s+need\s+to|not\s+to)\s+(?:run|paste|execute)\b"
    r"|\b(?:log\s+excerpt|quoted\s+excerpt|transcript\s+excerpt|traceback|stack\s*trace|error\s+message)\b"
    r"|(?:^|\b(?:command|expected|actual|raw|full)\s+|\bhere(?:'s|’s|\s+is)\s+(?:the\s+)?)(?:output|stdout|stderr)\b"
    r"|\bwhat\s+(?:it|that|the\s+\w+)\s+(?:printed|returned|output|showed|ran)\b",
    re.I,
)

_POSITIVE_INTRO_RE = re.compile(
    r"\b(?:run|paste|execute|type)\s+(?:this|these|the\s+following(?:\s+commands?)?|this\s+command|it\s+(?:here|now|in\s+(?:a|your)))\b"
    r"|\b(?:run|paste|execute|type)\s+(?:from|in|on)\s+(?:a|your|the)\s+(?:separate\s+)?(?:terminal|shell|host|machine|laptop|session)\b"
    r"|\b(?:please\s+|you\s+can\s+|you(?:'ll|’ll|\s+will|\s+need\s+to|\s+should)\s+(?:need\s+to\s+)?|then\s+|now\s+)?(?:run|paste|execute)\s*:\s*$"
    r"|\bready\s+commands?\b"
    r"|\bhere(?:'s|’s|\s+is|\s+are)\s+(?:the\s+|a\s+)?(?:ready\s+)?(?:one-line\s+)?commands?(?:\s+to\s+run)?\b"
    r"|\bcopy(?:\s+and\s+paste)?\s+(?:this|the\s+following|into\s+(?:a|your)\s+(?:separate\s+)?terminal)\b"
    r"|\bin\s+(?:a|your)\s+(?:separate\s+)?terminal\s*:\s*$",
    re.I,
)


def parse_fenced_blocks(lines):
    """Return `(blocks, fenced_line_idxs)` for closed CommonMark-style fences.

    Each element of `blocks` is `(open_idx, lang, body_lines)`. Unclosed fences
    at EOF are ignored (err toward not blocking).
    """
    blocks = []
    fenced_idxs = set()
    i = 0
    n = len(lines)
    while i < n:
        m = _FENCE_OPEN_RE.match(lines[i])
        if not m:
            i += 1
            continue
        run, info = m.group(1), m.group(2)
        if run[0] == "`" and "`" in info:
            i += 1
            continue
        fence_char = run[0]
        fence_len = len(run)
        close_re = re.compile(rf"^\s{{0,3}}{re.escape(fence_char)}{{{fence_len},}}\s*$")
        lang = info.strip().split()[0].lower() if info.strip() else ""
        j = i + 1
        closed = False
        while j < n:
            if close_re.match(lines[j]):
                closed = True
                break
            j += 1
        if closed:
            blocks.append((i, lang, lines[i + 1 : j]))
            fenced_idxs.update(range(i, j + 1))
            i = j + 1
        else:
            break
    return blocks, fenced_idxs


def extract_intro_last(lines, open_idx, fenced_idxs):
    """Return the cleaned last sentence of the paragraph right before `open_idx`."""
    i = open_idx - 1
    if i >= 0 and not lines[i].strip():
        i -= 1
    collected = []
    while i >= 0 and len(collected) < 4:
        if i in fenced_idxs:
            break
        ln = lines[i]
        if not ln.strip():
            break
        if ln.lstrip().startswith(">"):
            break
        collected.append(ln)
        i -= 1
    if not collected:
        return ""
    collected.reverse()
    raw = "\n".join(collected)
    cleaned = _INLINE_CODE_RE.sub("", raw)
    cleaned = _SHORT_DOUBLE_QUOTE_RE.sub("", cleaned)
    cleaned = _BOLD_RE.sub("", cleaned)
    parts = [p.strip() for p in _SENTENCE_SPLIT_RE.split(cleaned) if p.strip()]
    # The split cuts after "e.g. " and leaves the marker its own sentence;
    # a dangling e.g. joins the next part so intro_last carries it.
    merged = []
    for part in parts:
        if merged and re.fullmatch(r"e\.g\.", merged[-1], re.I):
            merged[-1] += " " + part
        else:
            merged.append(part)
    return merged[-1] if merged else ""


def _is_bang_handoff(lang, cmd_lines):
    """True when a shell/untagged fence starts with a `! <cmd>` handoff."""
    if lang != "" and lang not in SHELL_LANGS:
        return False
    m = _BANG_START_RE.match(cmd_lines[0])
    if not m:
        return False
    tok = m.group(1)
    if tok in _NEGATION_TOKENS:
        return False
    first = tok.lower().rstrip(string.punctuation)
    if not first or first in prose_tokens:
        return False
    return True


def _has_heredoc(body_lines):
    """True when the fence body contains a live heredoc opener."""
    cleaned = "\n".join(_PROMPT_PREFIX_RE.sub("", ln) for ln in body_lines)
    stripped = strip_heredoc_bodies(cleaned)
    return bool(heredoc_openers(stripped, bodies_stripped=True, include_spans=True))


def find_bad_owner_commands(text):
    """Return a list of `(reason, preview)` pairs for flagged fenced blocks."""
    if not isinstance(text, str) or not text.strip():
        return []
    lines = text.splitlines()
    blocks, fenced_idxs = parse_fenced_blocks(lines)
    findings = []
    for open_idx, lang, body_lines in blocks:
        intro_last = extract_intro_last(lines, open_idx, fenced_idxs)
        if intro_last and _NEGATIVE_INTRO_RE.search(intro_last):
            continue
        cmd_lines = [
            ln for ln in body_lines if ln.strip() and not ln.lstrip().startswith("#")
        ]
        if not cmd_lines:
            continue
        bang = _is_bang_handoff(lang, cmd_lines)
        intro_cmd = (
            lang in SHELL_LANGS
            and bool(intro_last)
            and bool(_POSITIVE_INTRO_RE.search(intro_last))
        )
        if not bang and not intro_cmd:
            continue
        has_hd = _has_heredoc(body_lines)
        is_multi = len(cmd_lines) > 1
        if not has_hd and not is_multi:
            continue
        if has_hd and is_multi:
            reason = f"heredoc + {len(cmd_lines)} command lines"
        elif has_hd:
            reason = "heredoc"
        else:
            reason = f"{len(cmd_lines)} command lines"
        preview = re.sub(r"\s+", " ", cmd_lines[0].strip())[:160]
        findings.append((reason, preview))
    return findings


def closing_from_stop(data):
    """Extract closing text from a Stop hook payload dict, or `""`."""
    if not isinstance(data, dict):
        return ""
    lam = data.get("last_assistant_message")
    if isinstance(lam, str) and lam.strip():
        return lam
    path = data.get("transcript_path")
    if not isinstance(path, str) or not path or not os.path.isfile(path):
        return ""
    records = load_records(path)
    if records is None:
        return ""
    turn = current_turn(records) or records
    assistant_entries = [
        e for e in turn if isinstance(e, dict) and e.get("type") == "assistant"
    ]
    if assistant_entries and is_signed_empty(assistant_entries[-1]):
        return ""
    text = closing_text(turn, "")
    return text if text.strip() else ""


def main():
    try:
        data = json.load(sys.stdin)
    except (ValueError, RecursionError, UnicodeError):
        return
    text = closing_from_stop(data)
    if not text:
        return
    for reason, preview in find_bad_owner_commands(text):
        safe_preview = preview.replace("\t", " ")
        sys.stdout.buffer.write(f"{reason}\t{safe_preview}\n".encode("utf-8", "replace"))


if __name__ == "__main__":
    main()
