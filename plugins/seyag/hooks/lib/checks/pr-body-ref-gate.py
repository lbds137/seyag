r"""pr-body-ref-gate check module (TASK-438 cohort 3).

`check(payload_text)` reproduces, byte for byte, what
hooks/pr-body-ref-gate.sh decided after its bash raw pre-filters: the field
reads (the old one-jq reads' semantics), the PR-write family detection (the
PATCH/POST `gh api` shapes and the `gh … pr create|edit` family ERE, still
forked greps with identical argv), the body extraction ladder
(find_body_file_flag on shell_quotes.masked_view, resolve_body_word's
quote-piecing and $NAME expansion, read_body_path, the `--body-file -` /
`cat PATH |` / `body=@` / command-substitution / inline / heredoc ladders —
every `\K` pattern stays a forked `grep -zoP`/`-oP`, since python re has no
`\K`), rule 1's tracker-reference resolution (the REF_PATTERN spans, the
per-kind `git ls-tree` listings, and the drained `/<id>([^0-9]|$)` boundary
greps) and rule 2's claim-shape scan (the shared vocabulary in
lib/claim-shapes.sh, sourced by ONE bash fork, the fence stripper, the
Acceptance-heading narrowing, and the ack-once-per-UTC-day state), plus the
three block banners (the old wrapper's stderr heredocs, assembled here).

The bash `-F`/`-b` short-flag helpers moved in whole: has_gh_pr_short_flag
keeps its masked-view grep. Unexpected errors out of `_find_body_file_flag`,
`_command_view`, and `_has_gh_pr_short_flag` propagate to the check runner
and fail closed under `run.sh` (`lib/fail_closed.py`).

This file is ALSO exec'd directly by the wrapper's `--check <body-file>`
preflight (`python3 -I -B checks/pr-body-ref-gate.py --check`, body text on
stdin): that mode reads no payload, never reads or writes ack state, and
exits 0/2. The wrapper keeps the argv validation and the cannot-read
messages. The raw pre-filters run BOTH sides: in the wrapper (ahead of the
jq fork, as before) and in check() (ahead of _fields, for bundle mode, which
never runs the wrapper's bash side). The Preflight hint line names the
`pr-body-check` command by name, with no path (a home path on the command
line can be blocked by a private-terms list).

Fail-open everywhere the wrapper failed open: bad JSON, a non-Bash tool, an
empty command, no PR-write family, no body flag, an unextractable body, a
grep dialect failure (extract rc 3), an empty listing, or a missing
claim-shapes vocabulary -> (0, "", ""). The git reads run against the
payload's cwd when it carries one (the session cwd, which is also where the
old wrapper's process ran) and the process cwd otherwise.
"""

import json
import os
import posixpath
import re
import shutil
import subprocess
import sys
import tempfile
from collections import namedtuple

_LIB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _LIB not in sys.path:
    sys.path.append(_LIB)

import json_fields
from shell_quotes import (
    MASK_FILL,
    MAX_WRAPPER_DEPTH,
    masked_view,
    simple_commands,
    unwrap_runners,
    wrapped_command_strings,
)
from shell_state import VAR_REF_RE

_SEP = "━" * 67

# Moved here whole from the wrapper: the module is now their only consumer.
# One shell word as a --body-file / -F path (`\x27` is the single quote in
# PCRE and in Python's re, which find_body_file_flag compiles it with).
BODY_WORD_RE = (
    r"""(?:(?:"[^"]*"|\x27[^\x27]*\x27)(?:[^\s\x27"&|;()<>]+|"[^"]*"|\x27[^\x27]*\x27)*"""
    r"""|[^\s\x27"&|;()<>]+)"""
)
# Simple-command prefix anchoring `-b` and `-F` to the `gh … pr create|edit`
# simple command (kept as grep-dialect text: every consumer is a forked grep).
GH_PR_CMD_PREFIX = r"gh[^\n;&|]*\bpr[[:space:]]+(?:create|edit)\b[^\n;&|]*?[[:space:]]"

# Rule 1: claim-verb spans (horizontal whitespace only, so the pattern never
# spans a newline) and the tracker ids inside them.
REF_PATTERN = (
    r"(?<![A-Za-z-])(?:(?:filed as|tracked in|closes|completes|finishes):?"
    r"(?:[ \t]+[^ \t]+){0,3}|(?:close[d]?|fix(?:es|ed)?|resolve[sd]?):?)"
    r"[ \t]+[\x60*_(\[]*(?<![A-Za-z-])(TASK-[0-9]+|doc-[0-9]+)"
    r"([\x60*_)\]]*[ \t]*[,;]?[ \t]*(and[ \t]+)?[\x60*_(\[]*"
    r"(?<![A-Za-z-])(TASK-[0-9]+|doc-[0-9]+))*"
)
_ID_RE = r"(?<![A-Za-z-])(TASK-[0-9]+|doc-[0-9]+)"

# Rule 2's helper patterns.
_ACCEPTANCE_RE = r"^[[:space:]]*##+[[:space:]]*Acceptance"
_QUOTE_LINE_RE = r"^[[:space:]]*>"
_HEADING_LINE_RE = r"^[[:space:]]*#{1,6}[[:space:]]"

# PR-write family detection.
_PATCH_API_RE = r"gh[[:space:]]+api"
_PATCH_METHOD_RE = r"(-X|--method)[[:space:]=]*PATCH"
_PATCH_PULLS_RE = r"pulls/[0-9]+"
_POST_API_RE = (
    r"""\bgh[[:space:]]+api\b(?=[^\n;&|]*\bpulls(?:[[:space:]"\x27?]|$))"""
    r"""(?=[^\n;&|]*(?:-f|-F|--field|--raw-field)[[:space:]]+body=)"""
    r"""(?![^\n;&|]*(?:-X|--method)[[:space:]=]*GET\b)"""
)
_BASE_CMD_FAMILY_RE = (
    r"gh([[:space:]]+[^[:space:]]+)*[[:space:]]+pr[[:space:]]+(create|edit)"
)
_REQUIRE_BODY_RE = r"--body(-file)?\b|(-f|-F|--field|--raw-field)[[:space:]]+body="
# Raw-JSON pre-filter matching tabs, multi-space, or line continuations between
# `pr`+`create|edit` and `gh`+`api` (`\\t` and `\\\\\\n` are JSON-escaped tab and
# backslash-newline); `re.I` mirrors `_BASE_CMD_FAMILY_RE`'s `-iE`.
_PR_WRITE_RAW_RE = re.compile(
    r"pr(?:\\t|\\\\\\n|\s|\\\n)+?(?:create|edit)|gh(?:\\t|\\\\\\n|\s|\\\n)+?api",
    re.I,
)

# extract_pr_body's ladder, verbatim from the wrapper's grep argv.
_STDIN_HEREDOC_RE = (
    r"""(?m)^(?=[^\n]*\bgh\b[^\n;&|]*\b(?:pr[ \t]+(?:create|edit)|api)\b"""
    r"""[^\n;&|]*?(?:['"\\]*--body-file['"\\]*[= \t]+|['"\\]*-['"\\]*F['"\\]*(?:=|[ \t]*))-(?:[ \t]|$))"""
    r"""[^\n]*?(?<!<)<<(?!<)-?[ \t]*[\x27"]?(\w+)[\x27"]?[^\n]*\n\K(?s:.*?)"""
    r"""(?=\n\t*\1(?:\n|$))"""
)
_STDIN_REDIRECT_RE = (
    r"""\bgh\b[^\n;&|]*\b(?:pr[[:space:]]+(?:create|edit)|api)\b"""
    r"""[^\n;&|]*?(?:['"\\]*--body-file['"\\]*[= \t]+|['"\\]*-['"\\]*F['"\\]*(?:=|[[:space:]]*))-[^\n;&|<>]*?"""
    r"""(?<!<)<(?!<)[[:space:]]*\K[^\s'"<>|$()]+"""
)
_CAT_PIPE_RE = (
    r"""\bcat[[:space:]]+\K[^\s'"<>|$()]+"""
    r"""(?=[ \t]*\|[^\n;&|]*\bgh\b[^\n;&|]*\b(?:pr[[:space:]]+(?:create|edit)|api)\b"""
    r"""[^\n;&|]*?(?:['"\\]*--body-file['"\\]*[= \t]+|['"\\]*-['"\\]*F['"\\]*(?:=|[[:space:]]*))-(?:[[:space:];&|<>]|$))"""
)
_FIELD_FILE_RE = r"""(-F|--field)[[:space:]]+body=@\K[^\s'"]+"""
_SUB_FILE_RE = (
    r"""(?:--body(?:=|[[:space:]]+)"""
    r"""|(?:-f|-F|--field|--raw-field)[[:space:]]+body=)"\$\("""
    r"""(?:cat[[:space:]]+|<[[:space:]]*)\K[^\s'"$()<>]+"""
    r"""(?=[[:space:]]*\)\")"""
)
_SUB_FILE_B_RE = (
    GH_PR_CMD_PREFIX
    + r"""-b(?:=|[[:space:]]*)"\$\("""
    r"""(?:cat[[:space:]]+|<[[:space:]]*)\K[^\s'"$()<>]+"""
    r"""(?=[[:space:]]*\)\")"""
)
_INLINE_HEREDOC_RE = (
    r"""(?:--body(?:=|[[:space:]]+)"""
    r"""|(?:-f|-F|--field|--raw-field)[[:space:]]+body=|"""
    + GH_PR_CMD_PREFIX
    + r"""-b(?:=|[[:space:]]*))"\$\(cat[[:space:]]*<<-?[ \t]*[\x27"]?(\w+)"""
    r"""[\x27"]?[ \t]*\n\K(?s:.*?)(?=\n\1(?:\n|\)|$))"""
)
_INLINE_LADDER_RE = (
    r"""--body="\K[^"]*""",
    r"""--body='\K[^']*""",
    r"""--body[[:space:]]+"\K[^"]*""",
    r"""--body[[:space:]]+'\K[^']*""",
    r"""--body=\K[^[:space:]]+""",
    r"""--body[[:space:]]+\K[^[:space:]"']\S*""",
)
_INLINE_B_LADDER_RE = (
    GH_PR_CMD_PREFIX + r"""-b(?:=|[[:space:]]*)"\K[^"]*""",
    GH_PR_CMD_PREFIX + r"""-b(?:=|[[:space:]]*)'\K[^']*""",
    GH_PR_CMD_PREFIX + r"""-b=\K[^[:space:]]+""",
    GH_PR_CMD_PREFIX + r"""-b[[:space:]]+\K[^[:space:]"']\S*""",
)
_INLINE_FIELD_LADDER_RE = (
    r"""(-f|-F|--field|--raw-field)[[:space:]]+body="\K[^"]*""",
    r"""(-f|-F|--field|--raw-field)[[:space:]]+body='\K[^']*""",
    r"""(-f|-F|--field|--raw-field)[[:space:]]+body=\K\S+""",
)
_FB_SHORT_TEST_RE = GH_PR_CMD_PREFIX + r"-(b|F)"


def _enc(text):
    return text.encode("utf-8", "surrogateescape")


def _grep(argv_tail, data):
    """One forked grep, argv as the wrapper's; (rc, raw stdout bytes)."""
    proc = subprocess.run(
        ["grep"] + argv_tail, input=data,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    )
    return proc.returncode, proc.stdout


def _grep_out(argv_tail, text):
    """`value=$(printf '%s' "$TEXT" | grep …)`: rc plus the captured value —
    grep's stdout with the command substitution's trailing-newline strip."""
    rc, out = _grep(argv_tail, _enc(text))
    return rc, out.decode("utf-8", "surrogateescape").rstrip("\n")


def _grep_z_first(argv_tail, text):
    """`$(printf '%s' "$TEXT" | grep -zoP … | head -zn1 | tr -d '\\0')`: the
    first NUL-terminated record, NUL-stripped, trailing newlines stripped."""
    _rc, out = _grep(argv_tail, _enc(text))
    record = out.split(b"\0", 1)[0].replace(b"\0", b"")
    return record.decode("utf-8", "surrogateescape").rstrip("\n")


# ---------------------------------------------------------------------------
# find_body_file_flag / resolve_body_word / has_gh_pr_short_flag / read path
# ---------------------------------------------------------------------------

def _find_flag_py(cmd, gh_write):
    """The wrapper's python helper, whole: (tilde_ok, raw_word) or None."""
    word_re = re.compile(BODY_WORD_RE, re.ASCII)
    long_flag = re.compile(r"--body-file(=|[^\S\n]+)", re.ASCII)
    gh_span = re.compile(r"gh[^\n;&|]*\bpr[^\S\n]+(?:create|edit)\b([^\n;&|]*)",
                         re.ASCII)
    short_flag = re.compile(r"(?<=\s)-F(=|[^\S\n]*)", re.ASCII)

    def search(text):
        view = masked_view(text, join_continuations=True)
        joined = "".join(t if v == MASK_FILL else v for v, t in zip(view, text))
        hits = [(m.start(), m.end(), m.group(1)) for m in long_flag.finditer(view)]
        if gh_write:
            for span in gh_span.finditer(view):
                hits.extend(
                    (m.start(), m.end(), m.group(1))
                    for m in short_flag.finditer(view, span.start(1), span.end(1))
                )
        best = None
        for start, end, sep in hits:
            word = word_re.match(joined, end)
            if word and (best is None or start > best[0]):
                best = (start, "1" if sep[:1] not in ("", "=") else "0",
                        word.group(0))
        return best

    def find(text, depth):
        best = search(text)
        if best is None and depth < MAX_WRAPPER_DEPTH:
            for inner in wrapped_command_strings(text):
                best = find(inner, depth + 1)
                if best is not None:
                    break
        return best

    best = find(cmd, 0)
    if best is None:
        return None
    return (best[1] == "1", best[2])


def _find_body_file_flag(cmd, gh_write):
    """(tilde_ok, raw_word) or None — the bash function's whole contract."""
    if "--body-file" not in cmd:
        if "-F" not in cmd or not gh_write:
            return None
    return _find_flag_py(cmd, gh_write)


_RESOLVE_QUOTED_RE = (
    r"""\\([\\$"`])|\\\n|\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))"""
)
_RESOLVE_BARE_RE = (
    r"""\\([^\n])|\\\n|\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))"""
)


_ABSENT = object()


def _body_word_names(word):
    return [m.group(1) or m.group(2) for m in VAR_REF_RE.finditer(word)]


_View = namedtuple("_View", "names snapshots")

# Words that carry a PR body into a command. For `gh api` the -F/-f/--field/
# --raw-field forms count only when their value starts with body=.
_BODY_WORD_PREFIXES = ("--body", "-b", "-F", "--field", "-f", "--raw-field",
                       "--input")
_API_FIELD_FLAGS = ("-F", "-f", "--field", "--raw-field")
# A word that is a path once one of these prefixes is removed.
_PATH_PREFIXES = ("--body-file=", "-F", "body=@", "-Fbody=@", "--field=body=@",
                  "<", "0<")


def _is_body_word(argv, i, is_api):
    word = argv[i]
    if is_api:
        for flag in _API_FIELD_FLAGS:
            if word == flag:
                value = argv[i + 1] if i + 1 < len(argv) else ""
            elif word.startswith(flag + "="):
                value = word[len(flag) + 1:]
            elif word.startswith(flag):
                value = word[len(flag):]
            else:
                continue
            if value.startswith("body="):
                return True
        return word.startswith("--input")
    return word.startswith(_BODY_WORD_PREFIXES)


def _is_pr_write(argv):
    """True when `argv` is a PR write the gate judges. Two parts, body word
    first: the argv carries a body word (--body*, -b, -F, --field, -f,
    --raw-field, --input; for `gh api` the field forms only with body=), and
    the command is `gh pr …` or `gh api …`, or a command of a family
    registered through SYG_PR_BODY_EXTRA_COMMANDS (matched against the
    space-joined argv). A `gh pr view` or a read with no body word is not one."""
    plain, _ = unwrap_runners(argv)
    at = 1  # the subcommand's index: gh takes -R/--repo before it
    while at < len(plain) and plain[at].startswith("-"):
        at += 2 if plain[at] in ("-R", "--repo") else 1
    sub = plain[at] if at < len(plain) else ""
    if not any(_is_body_word(argv, i, sub == "api") for i in range(len(argv))):
        return False
    if plain and os.path.basename(plain[0]) == "gh" and sub in ("pr", "api"):
        return True
    extra = os.environ.get("SYG_PR_BODY_EXTRA_COMMANDS") or ""
    return bool(extra) and _grep(["-iE", extra], _enc(" ".join(argv)))[0] == 0


def _names_path(words, path):
    for word in words:
        if word == path:
            return True
        for prefix in _PATH_PREFIXES:
            if word.startswith(prefix) and word[len(prefix):] == path:
                return True
    return False


def _snapshots_for(view, path):
    """The snapshots of the PR writes that take `path` as their body. The
    first one that names the path decides which words count: the snapshots
    with the same words as that one (the walk may reach one command in
    several states). When none names it (a body piped in, or a
    `--body "$(cat F)"`), all of them."""
    for snap in view.snapshots:
        if _names_path(snap[3], path):
            return [other for other in view.snapshots if other[3] == snap[3]]
    return list(view.snapshots)


def _body_cwd(view, path, cwd):
    """The one directory the body's PR writes run in, when they agree and
    none lost track of its directory; else the payload cwd."""
    snaps = _snapshots_for(view, path)
    cwds = {snap[0] for snap in snaps}
    if snaps and len(cwds) == 1 and not any(snap[1] for snap in snaps):
        return snaps[0][0]
    return cwd


def _command_view(cmd, cwd):
    """What the PR write(s) of `cmd` read, as the walk reaches them.

    `names`: name -> value for each $NAME a PR write's --body-file / -F word
    names, as the command itself sets it: the walk from cwd records each such
    word's names in every state it runs in. A name no state holds is left out
    (the hook environment decides); a name every state holds as one non-empty
    literal maps to that value; any other name maps to "" (unresolvable).
    `snapshots`: one `(cwd, unknown, written, words)` per PR write, in walk
    order: the directory it runs in, whether the walk lost track of that
    directory, the files the command has written before it
    (`WriteLog.written`), and its argv words with $NAME and ~ expanded in the
    state it runs in. A PR write is a `gh pr`/`gh api` (or extra-family)
    command with a body word (see `_is_pr_write`); a read such as `gh pr
    view` takes no snapshot.

    A walk or import that raises propagates so the runner fails closed under
    `run.sh` (`lib/fail_closed.py`)."""
    recorded = {}
    snapshots = []

    from prose_skip import prose_skip_safe
    from shell_state import State, apply_dir_builtin, expand_home, expand_vars, walk
    from written_files import WriteLog

    log = WriteLog(cmd)

    def run_command(argv, state, ctx):
        if _is_pr_write(argv):
            for i, word in enumerate(argv):
                if not word.startswith(("--body-file", "-F")):
                    continue
                scanned = [word]
                if word in ("--body-file", "-F") and i + 1 < len(argv):
                    scanned.append(argv[i + 1])
                for text in scanned:
                    for name in _body_word_names(text):
                        val = (
                            None
                            if state.vars_disabled
                            else state.vars.get(name, _ABSENT)
                        )
                        recorded.setdefault(name, []).append(val)
            words = tuple(expand_home(expand_vars(w, state)) for w in argv)
            snapshots.append((state.cwd, state.unknown, dict(log.written), words))
        log.record(argv, state)
        apply_dir_builtin(argv, state)

    class _Ctx:
        def __init__(self):
            self.visited = set()
            self.leftovers = []

    walk(log.text, 0, State(cwd, payload_cwd=cwd), _Ctx(), run_command,
         skip_single_quoted_spans=prose_skip_safe(cmd))
    names = {}
    for name, values in recorded.items():
        if all(v is _ABSENT for v in values):
            continue
        first = values[0]
        if isinstance(first, str) and first and all(v == first for v in values):
            if first.startswith("~/"):
                first = expand_home(first)
            names[name] = first
        else:
            names[name] = ""
    return _View(names, snapshots)


def _resolved(path, cwd):
    return path if path.startswith("/") else cwd + "/" + path


def _is_readable_file(path, cwd):
    resolved = _resolved(path, cwd)
    return os.path.isfile(resolved) and os.access(resolved, os.R_OK)


def _written(view, path):
    """(written, text) for the body file `path` as the PR writes that take it
    see it (`_snapshots_for`). `written` is True when a write of this command
    reaches the file before one of them; `text` is what those writes leave in
    it, None when one of them leaves it unknown (the joined distinct texts
    otherwise). A path some of them hold as written and others do not is
    written. The file is judged as it stands when the first PR write that
    names it runs: a later write or a later `gh pr view` changes nothing."""
    texts = []
    for snap_cwd, _unknown, written, _words in _snapshots_for(view, path):
        key = posixpath.normpath(posixpath.join(snap_cwd, path))
        if key not in written:
            continue
        if written[key] is None:
            return (True, None)
        texts.append(written[key])
    if not texts:
        return (False, None)
    return (True, "\n".join(dict.fromkeys(texts)))


def _resolve_body_word(raw, tilde_ok, names):
    """The shell word's path, or None when it names none this hook can read.
    `names` maps the names the command itself sets (see _command_view);
    a name in it resolves there, never from the hook environment."""
    if not any(ch in raw for ch in "$\\\"'") and not raw.startswith("~/"):
        return raw
    pieces = re.findall(r"'[^']*'|\"[^\"]*\"|[^'\"]+", raw)
    if "".join(pieces) != raw:
        return None
    out = []
    for index, piece in enumerate(pieces):
        if piece.startswith("'"):
            out.append(piece[1:-1])
            continue
        quoted = piece.startswith('"')
        text = piece[1:-1] if quoted else piece
        if index == 0 and not quoted and tilde_ok and text.startswith("~/"):
            text = "$HOME/" + text[2:]

        def value(match):
            if match.group(1) is not None:
                return match.group(1)
            name = match.group(2) or match.group(3)
            if name is None:
                return ""
            if name in names:
                found = names[name]
            else:
                found = os.environ.get(name, "")
            if not found:
                raise LookupError
            return found

        try:
            text = re.sub(_RESOLVE_QUOTED_RE if quoted else _RESOLVE_BARE_RE,
                          value, text)
        except LookupError:
            return None
        out.append(text)
    path = "".join(out)
    if not path or any(ch in path for ch in "$`"):
        return None
    return path


def _read_body_path(word, cwd):
    """(read, text): a regular readable file only, cat'd whole. The wrapper's
    BODY_TEXT=$(cat …) strips trailing newlines; that is kept."""
    if not _is_readable_file(word, cwd):
        return (False, "")
    try:
        with open(_resolved(word, cwd), "rb") as f:
            data = f.read()
    except OSError:
        data = b""
    return (True, data.decode("utf-8", "surrogateescape").rstrip("\n"))


def _body_file_result(view, path, cwd, notes):
    """The body a PR write reads from the file `path`, settled here as
    `(rc, text, from_file, unresolved)`, or None to fall through to the next
    form. A file this command writes with a known text is judged by that text,
    not by its old contents on disk. One it writes with an unknown text is
    skipped with a note, as an unreadable file is."""
    written, text = _written(view, path)
    if written and text is not None:
        return (0, text.rstrip("\n"), False, "")
    if written:
        notes.append("pr-body-ref-gate: skipped (body file written in this "
                     "command: %s)" % path)
        return None
    read, text = _read_body_path(path, _body_cwd(view, path, cwd))
    if read:
        return (0, text, True, "")
    return None


_VALUE_FLAGS = frozenset((
    "-a", "--assignee", "--attach", "-B", "--base", "-H", "--head",
    "-l", "--label", "-m", "--milestone", "-p", "--project", "--recover",
    "-r", "--reviewer", "-T", "--template", "-t", "--title", "-R", "--repo",
    "--add-assignee", "--add-label", "--add-project", "--add-reviewer",
    "--remove-assignee", "--remove-label", "--remove-project",
    "--remove-reviewer",
))


def _gh_pr_write_tail(argv):
    """Args after `gh [global flags] pr (create|edit)`, or None."""
    argv, _ = unwrap_runners(argv)
    if not argv or not (argv[0] == "gh" or argv[0].endswith("/gh")):
        return None
    at = 1
    while at < len(argv) and argv[at].startswith("-"):
        at += 2 if argv[at] in ("-R", "--repo") else 1
    if at + 1 < len(argv) and argv[at] == "pr" and argv[at + 1] in ("create", "edit"):
        return argv[at + 2 :]
    return None


def _argv_has_short_flag(argv):
    tail = _gh_pr_write_tail(argv)
    if tail is None:
        return False
    j = 0
    while j < len(tail):
        w = tail[j]
        if w == "--":
            break
        if w in _VALUE_FLAGS:
            j += 2
            continue
        if w.startswith(("-b", "-F")) and not w.startswith("--"):
            return True
        j += 1
    return False


def _argv_gh_body(cmd):
    """Last `(file_val, inline_val)` from `simple_commands(cmd)` for any
    `gh ... pr (create|edit)` command, covering quoted flags and wrappers."""
    file_val = ""
    inline_val = ""
    for argv in simple_commands(cmd):
        tail = _gh_pr_write_tail(argv)
        if tail is None:
            continue
        j = 0
        while j < len(tail):
            w = tail[j]
            if w == "--":
                break
            if w in _VALUE_FLAGS:
                j += 2
                continue
            if w in ("-F", "--body-file") and j + 1 < len(tail):
                file_val = tail[j + 1]
                j += 2
                continue
            if w.startswith("--body-file="):
                file_val = w.split("=", 1)[1]
            elif w.startswith("-F=") and len(w) > 3:
                file_val = w[3:]
            elif w.startswith("-F") and len(w) > 2:
                file_val = w[2:]
            elif w in ("-b", "--body") and j + 1 < len(tail):
                inline_val = tail[j + 1]
                j += 2
                continue
            elif w.startswith("--body="):
                inline_val = w.split("=", 1)[1]
            elif w.startswith("-b=") and len(w) > 3:
                inline_val = w[3:]
            elif w.startswith("-b") and len(w) > 2:
                inline_val = w[2:]
            j += 1
    return file_val, inline_val


def _has_gh_pr_short_flag(cmd, cmd_joined):
    """True when the masked view (or any simple gh argv, or the CMD_JOINED
    fallback) matches the wrapper's `${GH_PR_CMD_PREFIX}-(b|F)`."""
    if (not re.search(r"(?:^|[\s'\"\\])-['\"\\]*[bF]", cmd, re.ASCII)
            and "$'" not in cmd and '$"' not in cmd):
        return False
    chunks = []

    def emit(text, depth):
        chunks.append(masked_view(text, join_continuations=True) + "\n")
        if depth < MAX_WRAPPER_DEPTH:
            for inner in wrapped_command_strings(text):
                emit(inner, depth + 1)

    emit(cmd, 0)
    if any(_argv_has_short_flag(a) for a in simple_commands(cmd)):
        chunks.append("gh pr create -b\n")
    masked = "".join(chunks)
    rc, _out = _grep(["-P", "--", _FB_SHORT_TEST_RE], _enc(masked))
    return rc == 0


# ---------------------------------------------------------------------------
# extract_pr_body: returns (rc, BODY_TEXT, BODY_FROM_FILE, UNRESOLVED_WORD)
# ---------------------------------------------------------------------------

def _extract_pr_body(cmd, cmd_joined, gh_write, cwd, notes):
    """(rc, BODY_TEXT, BODY_FROM_FILE, UNRESOLVED_WORD). `notes` collects the
    skip notes a body file the command writes with an unknown text adds."""
    body_text = ""
    body_from_file = False
    body_file = ""
    view = _command_view(cmd, cwd)
    found = _find_body_file_flag(cmd, gh_write)
    argv_file = argv_inline = None
    if found is None and gh_write:
        argv_file, argv_inline = _argv_gh_body(cmd)
        if argv_file:
            # Substring quoting/tilde heuristic: if the command mentions the same
            # path twice with different quoting (e.g. `cat '~/b.md'; gh pr create '-F' ~/b.md`),
            # this can misclassify tilde/quote handling and fail open.
            sq = f"'{argv_file}'"
            dq = f'"{argv_file}"'
            if sq in cmd and dq not in cmd:
                found = (False, sq)
            else:
                tilde_ok = (
                    argv_file.startswith("~/")
                    and dq not in cmd
                    and "\\~" not in cmd
                    and f"={argv_file}" not in cmd
                )
                found = (tilde_ok, argv_file)
    if found is not None:
        tilde_ok, raw_word = found
        if raw_word:
            names = {}
            if "$" in raw_word:
                raw_names = set(_body_word_names(raw_word))
                names = {k: v for k, v in view.names.items() if k in raw_names}
            path = _resolve_body_word(raw_word, tilde_ok, names)
            if path is None:
                return (2, "", False, raw_word)
            # A path the command itself names may be written later in the
            # same command, so an unreadable one blocks rather than passing
            # the file unscanned: unless this command writes it with a known
            # text, which is judged as written. A literal path to a missing
            # file still fails open.
            written, text = _written(view, path)
            known_text = written and text is not None
            if names and not known_text and not _is_readable_file(path, _body_cwd(view, path, cwd)):
                return (2, "", False, raw_word)
            body_file = path
    if body_file == "-":
        body = ""
        for stdin_text in (cmd, cmd_joined):
            if body:
                break
            body = _grep_z_first(["-zoP", "--", _STDIN_HEREDOC_RE], stdin_text)
        if body:
            return (0, body, False, "")
        rc, body_file = _grep_out(["-oP", "--", _STDIN_REDIRECT_RE], cmd_joined)
        if rc > 1:
            return (3, "", False, "")
        if not body_file:
            rc, body_file = _grep_out(["-oP", "--", _CAT_PIPE_RE], cmd_joined)
            if rc > 1:
                return (3, "", False, "")
    if not body_file:
        rc, body_file = _grep_out(["-oP", "--", _FIELD_FILE_RE], cmd)
        if rc > 1:
            return (3, "", False, "")
    if body_file:
        settled = _body_file_result(view, body_file, cwd, notes)
        if settled is not None:
            return settled

    rc, sub_file = _grep_out(["-oP", "--", _SUB_FILE_RE], cmd)
    if rc > 1:
        return (3, "", False, "")
    if not sub_file and gh_write:
        rc, sub_file = _grep_out(["-oP", "--", _SUB_FILE_B_RE], cmd_joined)
        if rc > 1:
            return (3, "", False, "")
    if sub_file:
        settled = _body_file_result(view, sub_file, cwd, notes)
        if settled is not None:
            return settled

    body = _grep_z_first(["-zoP", "--", _INLINE_HEREDOC_RE], cmd)
    if body:
        return (0, body, False, "")
    for pattern in _INLINE_LADDER_RE:
        body = _grep_z_first(["-zoP", "--", pattern], cmd)
        if body:
            return (0, body, False, "")
    if gh_write:
        for pattern in _INLINE_B_LADDER_RE:
            body = _grep_z_first(["-zoP", "--", pattern], cmd_joined)
            if body:
                return (0, body, False, "")
    for pattern in _INLINE_FIELD_LADDER_RE:
        body = _grep_z_first(["-zoP", "--", pattern], cmd)
        if body:
            return (0, body, False, "")
    if gh_write and _grep(["-P", "--", _FB_SHORT_TEST_RE], _enc(masked_view(cmd, join_continuations=True)))[0] != 0:
        if argv_inline is None:
            _argv_file, argv_inline = _argv_gh_body(cmd)
        if argv_inline:
            return (0, argv_inline, False, "")
    return (0, "", False, "")


# ---------------------------------------------------------------------------
# lib/claim-shapes.sh — sourced by ONE bash fork, like the wrapper did
# ---------------------------------------------------------------------------

def _load_claim_shapes():
    """(core, closing, extra, cite), or None when the vocabulary is missing
    (the wrapper's `source … || exit 0`: the whole check fails open)."""
    script = (
        'source "$1" || exit 1\n'
        "printf '%s\\034%s\\034%s\\034%s\\n' \"$CLAIM_SHAPE_CORE_REGEX\" "
        '"$CLAIM_CLOSING_REF_REGEX" "$CLAIM_SHAPE_PR_BODY_EXTRA_REGEX" '
        '"$CLAIM_CITE_EXEMPT_REGEX"\n'
    )
    try:
        proc = subprocess.run(
            ["bash", "-c", script, "bash", os.path.join(_LIB, "claim-shapes.sh")],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        )
    except OSError:
        return None
    if proc.returncode != 0:
        return None
    parts = proc.stdout.decode("utf-8", "surrogateescape").rstrip("\n")
    parts = parts.split("\x1c")
    if len(parts) != 4:
        return None
    return tuple(parts)


# ---------------------------------------------------------------------------
# Rule 1: unresolved tracker reference
# ---------------------------------------------------------------------------

def _run_ref_check(scan_text, cwd, check_mode):
    """(rc, banner): rc 2 carries the block banner, rc 0 allows."""
    rc, ref_spans = _grep_out(["-oPi", REF_PATTERN], scan_text)
    if rc != 0:
        # A dialect failure (rc > 1) and no match (rc 1) both allow.
        return (0, None)
    rc, ids_out = _grep_out(["-oPi", _ID_RE], ref_spans + "\n")
    if rc > 1:
        return (0, None)
    ids = sorted({line.lower() for line in ids_out.split("\n") if line})
    if not ids:
        return (0, None)
    base_ref = os.environ.get("SYG_PR_BODY_BASE_REF") or "origin/main"
    task_paths = (os.environ.get("SYG_PR_BODY_TASK_PATHS")
                  or "tracker/tasks tracker/archive/tasks")
    doc_paths = (os.environ.get("SYG_PR_BODY_DOC_PATHS")
                 or "tracker/docs tracker/archive/docs")
    rule_ref = os.environ.get("SYG_PR_BODY_RULE_REF") or ""
    task_arr = task_paths.split()
    doc_arr = doc_paths.split()

    proc = subprocess.run(["git", "rev-parse", "--show-toplevel"], cwd=cwd,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if proc.returncode != 0:
        return (0, None)
    root = proc.stdout.decode("utf-8", "surrogateescape").rstrip("\n")

    def git_out(args):
        proc = subprocess.run(["git", "-C", root] + args, cwd=cwd,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        return (proc.returncode,
                proc.stdout.decode("utf-8", "surrogateescape"))

    rc, _out = git_out(["rev-parse", "--verify", "--quiet", base_ref])
    if rc != 0:
        return (0, None)
    task_list = ""
    if task_arr:
        rc, out = git_out(["ls-tree", "-r", "--name-only", base_ref, "--"]
                          + task_arr)
        if rc != 0:
            return (0, None)
        task_list = out.rstrip("\n")
    doc_list = ""
    if doc_arr:
        rc, out = git_out(["ls-tree", "-r", "--name-only", base_ref, "--"]
                          + doc_arr)
        if rc != 0:
            return (0, None)
        doc_list = out.rstrip("\n")

    # An empty listing is an infrastructure signal, per-kind: ids of that kind
    # are SKIPPED so the other kind still resolves (the wrapper's comment).
    missing = ""
    for id_ in ids:
        if id_.startswith("task-"):
            if not task_list:
                continue
            rc, _out = _grep(["-iE", "--", "/" + id_ + "([^0-9]|$)"],
                             _enc(task_list + "\n"))
            if rc == 0:
                continue
        elif id_.startswith("doc-"):
            if not doc_list:
                continue
            rc, _out = _grep(["-iE", "--", "/" + id_ + "([^0-9]|$)"],
                             _enc(doc_list + "\n"))
            if rc == 0:
                continue
        else:
            continue
        missing += id_ + "\n"
    if not missing:
        return (0, None)

    banner = (
        _SEP + "\n"
        "PR BODY REF GATE — unresolved tracker reference(s)\n"
        + _SEP + "\n"
        "This PR body claims one or more tracker references that do not\n"
        "resolve on " + base_ref + ":\n"
        + missing + "\n"
        "These do not resolve on " + base_ref + ". A tracker file that exists\n"
        "only in the working tree does not exist from the reviewer's\n"
        "vantage point — not `git log`, not another checkout, not the next\n"
        "session.\n"
        "\n"
        "Verify (one command per unresolved id):\n"
    )
    for miss in missing.split("\n"):
        if not miss:
            continue
        if miss.startswith("task-"):
            verify_dir = task_arr[0] if task_arr else "tracker/tasks"
        else:
            verify_dir = doc_arr[0] if doc_arr else "tracker/docs"
        if verify_dir.endswith("/"):
            verify_dir = verify_dir[:-1]
        banner += ("  git ls-tree -r --name-only %s -- %s/ | "
                   "grep -E '/%s([^0-9]|$)'\n" % (base_ref, verify_dir, miss))
    banner += (
        "\n"
        "Fix: commit and push the tracker file to " + base_ref + " first, or correct\n"
        "the reference.\n"
        "\n"
    )
    if rule_ref:
        banner += "Per %s\n" % rule_ref
    if not check_mode:
        banner += ("Preflight: pr-body-check <body-file> before composing "
                   "the command.\n")
    banner += _SEP + "\n"
    return (2, banner)


# ---------------------------------------------------------------------------
# Rule 2: claim-shaped body line, acked once per body text per UTC day
# ---------------------------------------------------------------------------

def _strip_fenced_lines(text):
    """Drops lines inside triple-backtick / `~~~` fences, keeping everything
    else — the wrapper's fence toggle-state machine. The trailing-newline
    strip of the wrapper's command substitution is applied here."""
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    out = []
    fence_open = 0
    for line in lines:
        stripped = line.lstrip()
        if stripped.startswith("```") or stripped.startswith("~~~"):
            fence_open = 1 - fence_open
            continue
        if fence_open == 1:
            continue
        out.append(line + "\n")
    return "".join(out).rstrip("\n")


def _ack_note(ack_file):
    return ("pr-body-ref-gate (claim scan): could not write ack file %s — "
            "failing open\n" % ack_file)


def _run_claim_scan(body_text, shapes, check_mode):
    """(rc, banner, note): rc 2 carries the block banner, rc 0 allows.

    note, when non-empty, is a fail-open message for the stderr channel
    on an unwritable ack path (the old wrapper echoed it to stderr and
    still allowed).
    """
    if os.environ.get("SYG_PR_BODY_CLAIM_SCAN", "1") == "0":
        return (0, None, "")
    if not body_text:
        return (0, None, "")
    core, closing, extra, cite = shapes

    unfenced = _strip_fenced_lines(body_text)
    rc, _out = _grep(["-iE", _ACCEPTANCE_RE], _enc(unfenced))
    has_acceptance = rc == 0

    flagged_count = 0
    flagged_lines = ""
    lines = unfenced.split("\n") if unfenced else [""]
    for line in lines:
        if _grep(["-E", _QUOTE_LINE_RE], _enc(line))[0] == 0:
            continue
        if _grep(["-E", _HEADING_LINE_RE], _enc(line))[0] == 0:
            continue
        if _grep(["-iE", core + "|" + extra], _enc(line))[0] != 0:
            continue
        if _grep(["-iE", cite], _enc(line))[0] == 0:
            continue
        if has_acceptance and _grep(["-iE", closing], _enc(line))[0] == 0:
            continue
        flagged_count += 1
        if flagged_count <= 20:
            flagged_lines += line + "\n"
    if flagged_count == 0:
        return (0, None, "")

    # Block once per body TEXT PER UTC DAY in gate mode; `--check` never
    # reads or writes ack state. Fail-open on an unwritable ack file.
    ack_state_fault = ""
    if not check_mode:
        sha = shutil.which("sha256sum")
        if sha is None:
            return (0, None, "")
        proc = subprocess.run([sha], input=_enc(body_text),
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        fields_ = proc.stdout.decode("utf-8", "surrogateescape").split()
        body_hash = fields_[0] if fields_ else ""
        if not body_hash:
            return (0, None, "")
        proc = subprocess.run(["date", "-u", "+%F"], stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE)
        today = proc.stdout.decode("utf-8", "surrogateescape").rstrip("\n")
        ack_key = today + ":" + body_hash
        state_base = (os.environ.get("XDG_STATE_HOME")
                      or os.path.expanduser("~/.local/state"))
        ack_file = (os.environ.get("SYG_PR_BODY_ACK_FILE")
                    or state_base + "/seyag/pr-body-claim-ack")
        ack_dir = os.path.dirname(ack_file)

        if os.path.islink(ack_dir):
            ack_state_fault = "symlink at %s (the state directory)" % ack_dir
        elif os.path.exists(ack_dir) and not os.path.isdir(ack_dir):
            ack_state_fault = "%s exists and is not a directory" % ack_dir
        elif os.path.islink(ack_file):
            ack_state_fault = "symlink at %s" % ack_file
        elif os.path.exists(ack_file) and (
                not os.path.isfile(ack_file) or not os.access(ack_file, os.R_OK)):
            ack_state_fault = "%s is not a readable regular file" % ack_file

        if not ack_state_fault:
            acked = False
            if os.path.isfile(ack_file):
                try:
                    with open(ack_file, "r", encoding="utf-8",
                              errors="surrogateescape") as f:
                        for line in f:
                            if line.rstrip("\n") == ack_key:
                                acked = True
                                break
                except OSError:
                    acked = False
            if acked:
                return (0, None, "")

            if not os.path.isdir(ack_dir):
                try:
                    os.makedirs(ack_dir, exist_ok=True)
                    os.chmod(ack_dir, 0o700)
                except OSError:
                    return (0, "", _ack_note(ack_file))
            elif not os.environ.get("SYG_PR_BODY_ACK_FILE"):
                try:
                    os.chmod(ack_dir, 0o700)
                except OSError:
                    pass

            tmp_ack = ""
            if not os.path.exists(ack_file) or os.access(ack_file, os.W_OK):
                try:
                    fd, tmp_ack = tempfile.mkstemp(
                        prefix=".pr-body-claim-ack.", dir=ack_dir)
                except OSError:
                    tmp_ack = ""
            if not tmp_ack:
                return (0, "", _ack_note(ack_file))
            try:
                keep = []
                if os.path.isfile(ack_file):
                    try:
                        with open(ack_file, "r", encoding="utf-8",
                                  errors="surrogateescape") as f:
                            keep = [line for line in f
                                    if line.startswith(today + ":")]
                    except OSError:
                        keep = []
                with os.fdopen(fd, "w", encoding="utf-8",
                               errors="surrogateescape") as f:
                    for line in keep:
                        if not line.endswith("\n"):
                            line += "\n"
                        f.write(line)
                    f.write(ack_key + "\n")
                os.chmod(tmp_ack, 0o600)
                os.replace(tmp_ack, ack_file)
            except OSError:
                try:
                    os.unlink(tmp_ack)
                except OSError:
                    pass
                return (0, "", _ack_note(ack_file))

    rule_ref = os.environ.get("SYG_PR_BODY_RULE_REF") or ""
    banner = (
        _SEP + "\n"
        "PR BODY CLAIM-SHAPE GATE — uncited/unhedged claim line(s)\n"
        + _SEP + "\n"
    )
    if flagged_count > 20:
        banner += ("This PR body carries %d claim-shaped line(s), showing "
                   "the first 20:\n\n" % flagged_count)
    else:
        banner += ("This PR body carries %d claim-shaped line(s):\n\n"
                   % flagged_count)
    banner += flagged_lines
    if flagged_count > 20:
        banner += "+%d more\n" % (flagged_count - 20)
    banner += (
        "\n"
        "Each line needs, on the same line, a cite in backticks that holds a `/` or a\n"
        "`:` (`src/file.ts:42`) or starts with a command (`git log -3`). A cite without\n"
        'backticks does not count. Or hedge it in place ("unverified", "not verified").\n'
    )
    if not check_mode:
        banner += ("A retry proceeds once this body's text is unchanged, "
                   "within the\nsame UTC day.\n")
    else:
        banner += ("--check never acks a body: cite or hedge each line "
                   "above, then\ncheck again.\n")
    banner += "\n"
    if rule_ref:
        banner += "Per %s\n" % rule_ref
    if not check_mode:
        banner += ("Preflight: pr-body-check <body-file> before composing "
                   "the command.\n")
    banner += _SEP + "\n"
    if ack_state_fault:
        banner += ("WARNING: the pr-body claim-ack state is unusable (%s) — "
                   "this block\n" % ack_state_fault)
        banner += ("cannot be acked, so retries will keep blocking until "
                   "the state path is fixed.\n")
        banner += "Nothing was written through it.\n"
    return (2, banner, "")


# ---------------------------------------------------------------------------
# payload fields + check()
# ---------------------------------------------------------------------------

def _fields(payload_text):
    """(tool_name, command, cwd), or None wherever the old jq reads exited
    non-zero (invalid JSON, a top-level non-object, a non-null non-object
    tool_input) — check() fails open on None. `// empty` maps null and false
    to ""; an absent .cwd is "" (the process cwd stands in for it)."""
    try:
        payload = json.loads(payload_text)
    except ValueError:
        return None
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return None
    tool_input = payload.get("tool_input")
    if tool_input is not None and not isinstance(tool_input, dict):
        return None
    command = tool_input.get("command") if isinstance(tool_input, dict) else None
    if command is None or command is False:
        command = ""
    tool_name = payload.get("tool_name")
    if tool_name is None or tool_name is False:
        tool_name = ""
    cwd = payload.get("cwd")
    if cwd is None or cwd is False:
        cwd = ""
    return json_fields.s(tool_name), json_fields.s(command), json_fields.s(cwd)


def check(payload_text):
    allow = (0, "", "")
    # Raw pre-filters ported from the wrapper's bash side, which bundle mode
    # (event_bundle._run_member calling module.check) never runs: they ran on
    # every Bash payload ahead of any jq fork there, so they run here ahead of
    # any _grep/_fields call — the same substring tests on the payload text
    # ($INPUT there), the same env condition, and a failing payload allows
    # immediately, matching the wrapper's allow. Filter #1 admits the four
    # body-flag / command-family token shapes; CLI flags have no case variance,
    # so a case-sensitive substring is not a hole (the wrapper's own reasoning,
    # kept verbatim). Filter #2 narrows to the PR-write families when no extra
    # command family is registered; the PATCH/POST shapes always carry the
    # literal `gh api`, so the cheap test narrows on that.
    has_raw_family = (
        "pr create" in payload_text
        or "pr edit" in payload_text
        or "gh api" in payload_text
        or (
            ("create" in payload_text or "edit" in payload_text or "api" in payload_text)
            and bool(_PR_WRITE_RAW_RE.search(payload_text))
        )
    )
    if ("--body" not in payload_text and "body=" not in payload_text
            and not has_raw_family):
        return allow
    if not (os.environ.get("SYG_PR_BODY_EXTRA_COMMANDS") or ""):
        if not has_raw_family:
            return allow
    fields = _fields(payload_text)
    if fields is None:
        return allow
    tool_name, cmd, payload_cwd = fields
    if tool_name != "Bash" or not cmd:
        return allow
    cmd_joined = cmd.replace("\\\n", " ")
    cwd = payload_cwd or os.getcwd()

    is_patch = False
    if _grep(["-iE", _PATCH_API_RE], _enc(cmd_joined))[0] == 0:
        if _grep(["-iE", "--", _PATCH_METHOD_RE], _enc(cmd))[0] == 0:
            if _grep(["-iE", _PATCH_PULLS_RE], _enc(cmd))[0] == 0:
                is_patch = True
    is_post = _grep(["-iP", "--", _POST_API_RE], _enc(cmd_joined))[0] == 0
    is_gh_write = _grep(["-iE", _BASE_CMD_FAMILY_RE], _enc(cmd_joined))[0] == 0
    family_re = _BASE_CMD_FAMILY_RE
    extra = os.environ.get("SYG_PR_BODY_EXTRA_COMMANDS") or ""
    if extra:
        family_re = "(%s)|(%s)" % (family_re, extra)
    if (not is_gh_write
            and _grep(["-iE", family_re], _enc(cmd_joined))[0] != 0
            and not is_patch
            and not is_post):
        return allow

    if (_grep(["-E", "--", _REQUIRE_BODY_RE], _enc(cmd))[0] != 0
            and not (is_gh_write and _has_gh_pr_short_flag(cmd, cmd_joined))):
        return allow

    shapes = _load_claim_shapes()
    if shapes is None:
        return allow

    notes = []
    rc, body_text, body_from_file, unresolved = _extract_pr_body(
        cmd, cmd_joined, is_gh_write, cwd, notes)
    return _with_notes(
        _verdict(cmd, cwd, rc, body_text, body_from_file, unresolved, shapes),
        notes)


def _with_notes(result, notes):
    """`result` with `notes` first on its stderr, one per line; the verdict and
    the exit code are unchanged."""
    if not notes:
        return result
    rc, out, err = result
    return (rc, out, "".join(note + "\n" for note in notes) + err)


def _verdict(cmd, cwd, rc, body_text, body_from_file, unresolved, shapes):
    """The verdict once the body is extracted: (rc, stdout, stderr)."""
    allow = (0, "", "")
    if rc == 3:
        return allow
    if rc == 2:
        banner = (
            _SEP + "\n"
            "PR BODY REF GATE — --body-file path not resolvable\n"
            + _SEP + "\n"
            "This PR command passes a --body-file / -F path that cannot be\n"
            "resolved before the command runs:\n"
            "  " + unresolved + "\n"
            "\n"
            "This hook reads a literal path, a variable from its environment, or a\n"
            "variable this command sets to a literal path. It does not run command\n"
            "substitutions, and a variable path must name a file that already exists\n"
            "or one this command writes with a heredoc whose text this hook\n"
            "can read.\n"
            "\n"
            "Fix: write the body file in an earlier call, then pass its literal path,\n"
            "or pass the text itself with --body.\n"
            + _SEP + "\n"
        )
        return (2, "", banner)

    # An INLINE body is already present verbatim in the command text, so
    # appending the extracted copy would scan it twice; only a body read from
    # a FILE adds text the command string does not already carry.
    scan_text = cmd
    if body_from_file and body_text:
        scan_text = cmd + "\n" + body_text

    rc, banner = _run_ref_check(scan_text, cwd, False)
    if rc:
        return (2, "", banner)
    rc, banner, note = _run_claim_scan(body_text, shapes, False)
    if rc:
        return (2, "", banner)
    if note:
        # Fail-open path: the old wrapper wrote this note to stderr and
        # still allowed. cli_runner only forwards the returned channels,
        # so the note must ride the stderr return value.
        return (0, "", note)
    return allow


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] == "--check":
        # The wrapper validates argv, reads the body file (its cannot-read
        # messages) and execs this mode with the body text on stdin. Like the
        # wrapper's top-of-file `source … || exit 0`, a missing claim-shapes
        # vocabulary fails open for the whole preflight.
        body_text = os.fsdecode(sys.stdin.buffer.read())
        shapes = _load_claim_shapes()
        if shapes is None:
            sys.exit(0)
        rc, banner = _run_ref_check(body_text, os.getcwd(), True)
        if rc:
            sys.stderr.write(banner)
            sys.exit(2)
        rc, banner, _note = _run_claim_scan(body_text, shapes, True)
        if rc:
            sys.stderr.write(banner)
            sys.exit(2)
        sys.exit(0)
    sys.stderr.write("Usage: checks/pr-body-ref-gate.py --check "
                     "(body text on stdin)\n")
    sys.exit(1)
