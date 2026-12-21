"""Judge the clock stamps a Bash command carries (clock-stamp-bash-guard.sh).

stdin: the PreToolUse payload. SYG_CLOCK_STAMP_COMMANDS_FILE: one Python regex per line (plus the
optional literal line `redirect-paths`). SYG_CLOCK_STAMP_PATHS_FILE: the glob config the
redirect-paths selector reads. SYG_CLOCK_STAMP_NEAR_SECS: the near-future-today window (default
10800). SYG_CLOCK_STAMP_NOW and SYG_CLOCK_STAMP_HINT as in clock_stamp.py. Exit 2 with the message on
stderr when a judged call carries a stamp that breaks a rule; exit 0 otherwise, and exit 0 on any
internal error (fail open). The stamp grammar, the x-placeholder rule and the code exemption are
clock_stamp.py's; the command splitting, redirections and runner prefixes are shell_quotes.py's; the
header of clock-stamp-bash-guard.sh describes the rules.
"""

import fnmatch
import json
import os
import re
import sys

import clock_stamp as cs
import shell_quotes as sq

DEFAULT_NEAR_S = 10800
BANNER = "clock-stamp-bash-guard: BLOCKED. This command adds a clock stamp that was not read from the clock:"
REDIRECT_LINE = "redirect-paths"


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


def redirect_targets(argv):
    """Words one simple command writes to: > and >> operands, tee arguments, sed -i operands.

    argv is a shell_quotes.simple_commands argv. A redirection stays in it as a word (`>>` then its
    operand, or glued as `>>file`, or mid-word as `hi>file`), and shell_quotes has no helper that
    returns the operand, so the operand is read here. A `>` inside a quoted argument is also seen as
    a redirect: that only over-reads, since a call is judged only when the operand matches a glob.
    """
    targets = []
    for k, w in enumerate(argv):
        if w in (">", ">>", "&>", "&>>") and k + 1 < len(argv):
            targets.append(argv[k + 1])
        elif ">" in w and not w.startswith((">&", "2>&")) and w.rsplit(">", 1)[1]:
            targets.append(w.rsplit(">", 1)[1])
    words = sq.strip_redirections(sq.unwrap_runners(argv)[0])
    if words and os.path.basename(words[0]) == "tee":
        targets += [a for a in words[1:] if not a.startswith("-")]
    elif words and os.path.basename(words[0]) == "sed" and any(
            a == "--in-place" or a.startswith("--in-place=")
            or (a.startswith("-") and not a.startswith("--") and "i" in a) for a in words[1:]):
        targets += [a for a in words[1:] if not a.startswith("-")]
    return targets


def redirect_hit(commands, cwd, globs, home):
    pats = [p for p in (cs.expand_glob(g, home) for g in globs) if p]
    if not pats:
        return False
    for argv in commands:
        for t in redirect_targets(argv):
            if t.startswith("~"):
                t = cs.expand_glob(t, home)
            if not t:
                continue
            abs_path = os.path.abspath(os.path.join(cwd, t))
            real = os.path.realpath(abs_path)
            if any(fnmatch.fnmatchcase(c, p) for p in pats for c in (abs_path, real)):
                return True
    return False


def judged(command, cwd, regexes, redirect, globs, home):
    # The balance check must not see data: a heredoc body (`I don't know`) and a comment (`# it's`,
    # whole-line or trailing) can hold a lone quote that strip_quoted reads as an unterminated one.
    # strip_heredoc_bodies removes the bodies; masked_view blanks the comments (and quoted text).
    if sq.strip_quoted(sq.masked_view(sq.strip_heredoc_bodies(command))) is None:
        return True        # ambiguous split (an unterminated quote): judge the whole text, the file is opt-in
    commands = sq.simple_commands(command)
    for argv in commands:
        # A regex sees the command segment only (its words, redirections dropped, backtick glue
        # removed): a heredoc body is data and is never a segment, so text inside one does not
        # select the call.
        text = " ".join(sq.strip_backtick_glue(sq.strip_redirections(argv)))
        if any(r.search(text) for r in regexes):
            return True
    return redirect and redirect_hit(commands, cwd, globs, home)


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
    # Stamps are scanned over the whole command text, heredoc bodies included.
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
