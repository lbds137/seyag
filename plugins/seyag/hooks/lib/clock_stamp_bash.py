"""Judge the clock stamps a Bash command carries (clock-stamp-bash-guard.sh).

stdin: the PreToolUse payload. SYG_CLOCK_STAMP_COMMANDS_FILE: one Python regex per line (plus the
optional literal line `redirect-paths`). SYG_CLOCK_STAMP_PATHS_FILE: the glob config the
redirect-paths selector reads. SYG_CLOCK_STAMP_NEAR_SECS: the near-future-today window (default
10800). SYG_CLOCK_STAMP_NOW and SYG_CLOCK_STAMP_HINT as in clock_stamp.py. Exit 2 with the message on
stderr when a judged call carries a stamp that breaks a rule; exit 0 otherwise, and exit 0 on any
internal error (fail open). The stamp grammar, the x-placeholder rule and the code exemption are
clock_stamp.py's; the header of clock-stamp-bash-guard.sh describes the rules.
"""

import fnmatch
import json
import os
import re
import shlex
import sys

import clock_stamp as cs

DEFAULT_NEAR_S = 10800
BANNER = "clock-stamp-bash-guard: BLOCKED. This command adds a clock stamp that was not read from the clock:"
REDIRECT_LINE = "redirect-paths"
HEREDOC_RE = re.compile(r"<<(-?)[ \t]*(?:'([^'\n]*)'|\"([^\"\n]*)\"|\\?([A-Za-z0-9_]+))")


def load_commands(path):
    """(compiled regexes, redirect flag) from the commands file; an invalid regex line is skipped."""
    text = cs.read_text(path) if path else None
    regexes, redirect = [], False
    if text is None:
        return regexes, redirect
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line == REDIRECT_LINE:
            redirect = True
            continue
        try:
            regexes.append(re.compile(line))
        except re.error:
            continue
    return regexes, redirect


def split_commands(text):
    """Simple commands of text as (head, full) pairs, split on newlines, ;, &&, || and | outside
    quotes. full is head plus the bodies of the heredocs the command opens; head alone is what a
    shell lexer can read. Returns None when the split is ambiguous (an unterminated quote)."""
    out = []
    head, body = [], []
    pending = []          # (delimiter, strip_tabs) of heredocs opened on the current line
    quote = None
    i, n = 0, len(text)

    def flush():
        h = "".join(head)
        out.append((h, h + "".join(body)))
        head.clear()
        body.clear()

    while i < n:
        c = text[i]
        if quote:
            head.append(c)
            if c == "\\" and quote == '"' and i + 1 < n:
                head.append(text[i + 1])
                i += 2
                continue
            if c == quote:
                quote = None
            i += 1
            continue
        if c == "\\" and i + 1 < n:
            head.append(text[i:i + 2])
            i += 2
            continue
        if c in "'\"":
            quote = c
            head.append(c)
            i += 1
            continue
        if c == "<" and text.startswith("<<", i) and not text.startswith("<<<", i):
            m = HEREDOC_RE.match(text, i)
            if m:
                pending.append((m.group(2) or m.group(3) or m.group(4) or "", m.group(1) == "-"))
                head.append(m.group(0))
                i = m.end()
                continue
        if c == "\n":
            i += 1
            if pending:
                for delim, strip in pending:
                    while i < n:
                        j = text.find("\n", i)
                        line = text[i:n if j < 0 else j]
                        i = n if j < 0 else j + 1
                        body.append("\n" + line)
                        if (line.lstrip("\t") if strip else line) == delim:
                            break
                pending = []
            flush()
            continue
        if c == ";" or c == "|" or (c == "&" and text.startswith("&&", i)):
            i += 2 if text.startswith(("&&", "||"), i) else 1
            if pending:
                head.append(" ")
                continue
            flush()
            continue
        head.append(c)
        i += 1
    if quote:
        return None
    if head or body:
        flush()
    return out


def redirect_targets(head):
    """Words a simple command writes to: > and >> targets, tee arguments, sed -i operands."""
    try:
        lex = shlex.shlex(head, posix=True, punctuation_chars=True)
        lex.whitespace_split = True
        words = list(lex)
    except ValueError:
        return []
    targets = []
    for k, w in enumerate(words):
        if w in (">", ">>") and k + 1 < len(words):
            targets.append(words[k + 1])
    # tee and sed are looked for at any word (a heredoc head keeps its `| tee f` tail): a match
    # only judges a call whose operand also matches a configured glob, so over-reading is harmless.
    for k, w in enumerate(words):
        base = os.path.basename(w)
        rest = words[k + 1:]
        if base == "tee":
            targets += [a for a in rest if not a.startswith("-")]
        elif base == "sed" and any(a == "--in-place" or a.startswith("--in-place=")
                                   or (a.startswith("-") and not a.startswith("--") and "i" in a)
                                   for a in rest):
            targets += [a for a in rest if not a.startswith("-")]
    return targets


def redirect_hit(heads, cwd, globs, home):
    pats = [p for p in (cs.expand_glob(g, home) for g in globs) if p]
    if not pats:
        return False
    for head in heads:
        for t in redirect_targets(head):
            t = cs.expand_glob(t, home) if t.startswith("~") else t
            if not t:
                continue
            abs_path = os.path.abspath(os.path.join(cwd, t))
            real = os.path.realpath(abs_path)
            if any(fnmatch.fnmatchcase(c, p) for p in pats for c in (abs_path, real)):
                return True
    return False


def judged(command, cwd, regexes, redirect, globs, home):
    parts = split_commands(command)
    if parts is None:
        return True        # ambiguous split: judge the whole text (the file is opt-in)
    for head, full in parts:
        s = full.lstrip()
        if any(r.search(s) for r in regexes):
            return True
    return redirect and redirect_hit([h for h, _ in parts], cwd, globs, home)


def check(payload):
    if not isinstance(payload, dict) or payload.get("tool_name") != "Bash":
        return None
    tin = payload.get("tool_input")
    command = tin.get("command") if isinstance(tin, dict) else None
    if not isinstance(command, str) or not command:
        return None
    regexes, redirect = load_commands(os.environ.get("SYG_CLOCK_STAMP_COMMANDS_FILE", ""))
    if not regexes and not redirect:
        return None
    globs, _ = cs.load_config(os.environ.get("SYG_CLOCK_STAMP_PATHS_FILE", "")) if redirect else ([], set())
    cwd = payload.get("cwd")
    if not isinstance(cwd, str) or not cwd:
        cwd = os.getcwd()
    if not judged(command, cwd, regexes, redirect, globs, os.environ.get("HOME", "")):
        return None
    near = cs.near_secs(os.environ.get("SYG_CLOCK_STAMP_NEAR_SECS")) or DEFAULT_NEAR_S
    now = cs.now_epoch()
    new = cs.Scan(command, mid=True)
    blocks = cs.violations_for(new, cs.Scan(""), now, set(), new.section_above, near, near_only=True)
    return cs.render(blocks, now, BANNER) if blocks else None


def main():
    try:
        msg = check(json.loads(sys.stdin.read()))
    except Exception:
        return 0
    if msg:
        sys.stderr.write(msg)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
