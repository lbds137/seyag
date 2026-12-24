"""Shared AskUserQuestion field walker and `!` command / fenced-block detectors.

Used by:
  - hooks/ask-command-echo-check.sh (Stop)
  - hooks/ask-pretext-guard.sh (PreToolUse:AskUserQuestion)
  - hooks/ask-pretext-reminder.sh (PostToolUse:AskUserQuestion)

No top-level side effects: importing this module runs nothing.
"""

import re
import string

prose_tokens = {"line", "lines", "command", "commands", "prefix", "prefixed"}
# A space after the bang: `!guild_id` is code negation, not a command
# (every real `!` line measured carried one).
cmd_re = re.compile(r"(?:^|(?<=[\s(`]))!\s+([A-Za-z0-9~./$_-][^\s`]*)")


def ask_fields(inp, include_header=False, include_preview=True):
    if not isinstance(inp, dict):
        return
    for q in inp.get("questions") or []:
        if not isinstance(q, dict):
            continue
        if isinstance(q.get("question"), str):
            yield q["question"]
        if include_header and isinstance(q.get("header"), str):
            yield q["header"]
        for opt in q.get("options") or []:
            if not isinstance(opt, dict):
                continue
            keys = ("label", "description", "preview") if include_preview else ("label", "description")
            for k in keys:
                if isinstance(opt.get(k), str):
                    yield opt[k]


def commands_in(text):
    out = []
    for line in text.splitlines():
        pos = 0
        while True:
            m = cmd_re.search(line, pos)
            if not m:
                break
            bang = m.start()
            if bang > 0 and line[bang - 1] == "`":
                close = line.find("`", bang)
                end = len(line) if close == -1 else close
            else:
                end = len(line)
            pos = max(end, m.end())
            first = m.group(1).lower().rstrip(string.punctuation)
            if first in prose_tokens:
                continue
            # A command closing a question or a parenthesis keeps none of it.
            key = re.sub(r"\s+", " ", line[bang + 1:end].lstrip()).rstrip(" .,;:?!)")
            if len(key) >= 2:
                out.append(key)
    return out


def fenced_blocks(text: str) -> list[list[str]]:
    blocks: list[list[str]] = []
    cur: list[str] = []
    in_fence = False
    for ln in text.splitlines():
        s = ln.strip()
        if s.startswith("```") or s.startswith("~~~"):
            if in_fence:
                if cur:
                    blocks.append(cur)
                cur = []
                in_fence = False
            else:
                cur = []
                in_fence = True
            continue
        if in_fence and s:
            cur.append(s)
    return blocks


_BANG_LINE_RE = re.compile(
    r"^\s*(?:(?:[-*+>]|[0-9]+[.)])\s+)*(?:\*\*\s*)?!\s+([A-Za-z0-9~./$_][^\s`*]*)"
)
_BANG_INLINE_RE = re.compile(r"`!\s+([A-Za-z0-9~./$_][^\s`]*)([^`]*)`")
_BANG_BOLD_RE = re.compile(r"\*\*!\s+([A-Za-z0-9~./$_][^\s`*]*)([^*]*)\*\*")
_BANG_PROSE_RE = re.compile(
    r"(?i)\b(?:run|type|execute|use|try)\s*:?\s+!\s+([A-Za-z0-9~./$_][^\s`]*)([^\n`]*)"
)


def bang_handoffs_in(text: str) -> list[str]:
    """Extract `!` shell-escape command handoffs without false-positiving on
    shell/code negation (`if ! grep`, `[ ! -f x ]`, `{ ok: ! flag }`,
    `return ! ready`, `&& ! cmd`). Accepted trade-off: a standalone line-leading
    `! cmd` inside a fenced code block matches line-start (block-once on Stop so
    an illustrative retry passes)."""
    out: list[str] = []
    for line in text.splitlines():
        m = _BANG_LINE_RE.match(line)
        if m:
            first = m.group(1).lower().rstrip(string.punctuation)
            key = re.sub(r"\s+", " ", line[m.start(1):]).rstrip(" .,;:?!)*")
            if first not in prose_tokens and len(key) >= 2:
                out.append(key)
                continue
        covered: list[tuple[int, int]] = []
        for im in _BANG_INLINE_RE.finditer(line):
            covered.append((im.start(), im.end()))
            first = im.group(1).lower().rstrip(string.punctuation)
            if first in prose_tokens:
                continue
            key = re.sub(r"\s+", " ", im.group(1) + im.group(2)).rstrip(" .,;:?!)")
            if len(key) >= 2:
                out.append(key)
        for bm in _BANG_BOLD_RE.finditer(line):
            if any(s <= bm.start(1) < e for s, e in covered):
                continue
            covered.append((bm.start(), bm.end()))
            first = bm.group(1).lower().rstrip(string.punctuation)
            if first in prose_tokens:
                continue
            key = re.sub(r"\s+", " ", bm.group(1) + bm.group(2)).rstrip(" .,;:?!)*")
            if len(key) >= 2:
                out.append(key)
        for pm in _BANG_PROSE_RE.finditer(line):
            if any(s <= pm.start(1) < e for s, e in covered):
                continue
            first = pm.group(1).lower().rstrip(string.punctuation)
            if first in prose_tokens:
                continue
            key = re.sub(r"\s+", " ", pm.group(1) + pm.group(2)).rstrip(" .,;:?!)*")
            if len(key) >= 2:
                out.append(key)
    return out
