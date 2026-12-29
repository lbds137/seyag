"""Files a Bash command writes, recorded as `shell_state.walk` reaches each command.

A PreToolUse hook runs before the shell, so a file the judged command itself writes still holds its old contents.
`WriteLog(cmd)` gives the text to walk (`log.text`: `cmd` with each heredoc delimiter made unique, so an argv leads
back to its body) and `log.record(argv, state)`, called from the walk's run_command after the caller has judged the
command. `log.written` maps an absolute path to the text the last write left there, or None when that text cannot be
read from the command: anything but `cat > F` or `tee F` fed by one heredoc bash does not expand.

Not seen: a `>|` redirect, a write through a program this does not know, `cp`/`mv` into a directory. A write in a
branch that may not run counts as run.
"""

import os
import posixpath
import re

from shell_quotes import _QUOTED_DELIMITER, _strip_heredoc, heredoc_openers, strip_redirections, unwrap_runners
from shell_state import expand_home, expand_vars
from turn_scan import _INTERPRETER_RE, command_write_targets, script_write_targets

# The delimiter name `WriteLog` gives each heredoc, as the walk's argv spells it (`<<NAME`, `<<-NAME`).
_HEREDOC_WORD_RE = re.compile(r"^(?:\d*<<-?)?(SYGHEREDOC\d+)$")
# A redirect word: fd prefix, `>` or `>>`, and the target glued to it (empty when the target is the next word).
_REDIRECT_RE = re.compile(r"^(\d*|&)(>>?)(.*)$")


def heredoc_bodies(text):
    """`(match, quoted, start, term, end)` for each terminated heredoc of `text`, in order: the opener match,
    whether its delimiter is quoted (bash expands nothing in the body), the body as `text[start:term]` (its last
    newline included) and the terminator line as `text[term:end]`. [] when any opener has no terminator."""
    openers = heredoc_openers(text)
    regions = _strip_heredoc(text)[1]
    if len(openers) != len(regions):
        return []
    found = []
    for match, (start, end) in zip(openers, regions):
        if text[start - 1] != "\n":
            start += 1  # a later body of one opener line starts at the newline before it
        term = max(text.rfind("\n", start, end) + 1, start)
        found.append((match, bool(_QUOTED_DELIMITER.match(text, match.start())), start, term, end))
    return found


def _path(word, state):
    """The absolute path `word` names when `state` runs it: variables, then `~/`, then the directory."""
    return posixpath.normpath(posixpath.join(state.cwd, expand_home(expand_vars(word, state))))


def _stdout_target(argv):
    """The target word of the one stdout redirect of `argv` when it is `>` or `1>`, else None.

    A dup (`>&2`), an append, `&>` and a second stdout redirect all give None: the text left in the file is
    then not known from the command."""
    stdout = []
    i = 0
    while i < len(argv):
        m = _REDIRECT_RE.match(argv[i])
        if m is None or m.group(1) not in ("", "1", "&"):
            i += 1
            continue
        fd, op, glued = m.groups()
        if glued:
            target = glued
            i += 1
        else:
            target = argv[i + 1] if i + 1 < len(argv) else None
            i += 2
        stdout.append((fd, op, target))
    if len(stdout) != 1:
        return None
    fd, op, target = stdout[0]
    if fd == "&" or op != ">" or target is None or target.startswith("&"):
        return None
    return target


def rename_heredocs(cmd):
    """Return `(rewritten_cmd, bodies)` with each heredoc's opener and terminator
    given a unique name `SYGHEREDOCn`. `bodies` maps `name -> (literal, body_str)`,
    where `literal` is True when bash expands nothing in the body. Returns
    `(cmd, {})` when `cmd` already contains `SYGHEREDOC`."""
    if "SYGHEREDOC" in cmd:
        return cmd, {}
    bodies = {}
    edits = []
    for n, (match, quoted, start, term, end) in enumerate(heredoc_bodies(cmd), 1):
        name = "SYGHEREDOC%d" % n
        q = "'" if quoted else ""
        edits.append((match.start(), match.end(), "<<%s%s%s%s" % (match.group(1), q, name, q)))
        edits.append((term, end, name))
        body = cmd[start:term]
        if match.group(1) == "-":
            body = "\n".join(line.lstrip("\t") for line in body.split("\n"))
        literal = quoted or not any(ch in body for ch in "$`\\")
        bodies[name] = (literal, body)
    text = cmd
    for lo, hi, new in sorted(edits, reverse=True):
        text = text[:lo] + new + text[hi:]
    return text, bodies


class WriteLog:
    def __init__(self, cmd):
        self.written = {}
        self.text, self._bodies = rename_heredocs(cmd)

    def record(self, argv, state):
        """Note the files `argv` writes, run in `state` (after the caller has judged it)."""
        targets = command_write_targets(argv)
        bodies = []
        for word in argv:
            m = _HEREDOC_WORD_RE.match(word)
            if m and m.group(1) in self._bodies:
                bodies.append(self._bodies[m.group(1)])
        plain, _ = unwrap_runners(strip_redirections(argv))
        prog = os.path.basename(plain[0]) if plain else ""
        unknown = []
        if bodies and _INTERPRETER_RE.match(prog):
            for _literal, body in bodies:
                unknown.extend(script_write_targets(body))

        text = None
        text_words = set()
        if len(bodies) == 1 and bodies[0][0]:
            text = bodies[0][1]
            if plain in (["cat"], ["cat", "-"]):
                target = _stdout_target(argv)
                if target is not None:
                    text_words.add(target)
            elif prog == "tee" and not any(w.startswith("-") for w in plain[1:]):
                text_words.update(plain[1:])

        for word in targets + unknown:
            known = word in text_words
            self.written[_path(word, state)] = text if known else None
