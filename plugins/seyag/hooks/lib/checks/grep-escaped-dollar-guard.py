"""grep-escaped-dollar-guard check module (TASK-438 event bundle).

`check(payload_text)` reproduces, byte for byte, what
hooks/grep-escaped-dollar-guard.sh decided after its bash prefilters: the
field reads (json.loads with the old one-jq read's semantics), the bypass
literal, the shared heredoc-body strip (lib/shell_quotes's
strip_heredoc_bodies — the wrapper's only python spawn, fed on fd 3 there,
in-process here), the segment split (the old sed's operator set, `&&` before
the single `&`), and the three PCRE checks — command position, fixed-strings
flag, eaten backslash-dollar — translated to python re under re.ASCII. The
translation is direct: none of the three patterns uses a construct python re
lacks (no possessive quantifiers, fixed-width lookarounds only), and
re.ASCII pins the LC_ALL=C grep -P meanings of \\s, \\S and \\b.

Fail-open everywhere the wrapper failed open: a parse failure or a failed
strip keeps the RAW text (the conservative direction — the strip only ever
removes text, so the scan sees more, never less), and any other internal
error returns (0, "", "") via the check runners.
"""

import json
import re

import json_fields

_BANNER = """\
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
GREP ESCAPED-DOLLAR GUARD — the shell eats the backslash before grep sees it
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Inside double quotes the shell reduces `\\$` to a bare `$`, so grep never
receives the backslash you typed. An engine that anchors a mid-pattern `$`
then matches nothing and exits 1 — and that empty result reads as a genuine
absence rather than as a broken pattern.

Single-quote the pattern, or search for it literally:

  grep -rn '\\$extends' <path>
  grep -rnF '$extends' <path>

Deliberate double-quoted use: prefix the command with
SYG_ALLOW_GREP_DOLLAR=1 to pass this gate.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
"""

# Anchored to an assignment position (start of string, or after whitespace,
# `;`, `&`, `|`) and followed by whitespace — a quote- or punctuation-adjacent
# mention of the literal cannot bypass. A prose mention with whitespace on both
# sides still can; flat-string matching cannot close that, only narrow it.
_BYPASS_RE = re.compile(
    r"(^|[ \t\r\n\f\v;&|])(SYG|TZUROT)_ALLOW_GREP_DOLLAR=1[ \t\r\n\f\v]",
    re.ASCII)

# (a) grep-family at command position, past any leading NAME=value assignments.
#     The git alternative allows git's own global options between `git` and
#     `grep`; each intervening token must be option-shaped with at most one
#     non-dash value, so a plain subcommand word does not qualify. The optional
#     `[({` + backtick class steps over ONE opening group character (subshell,
#     brace group) or the closing backtick an emptied assignment-span line
#     leaves at the head of the line.
_CMDPOS_RE = re.compile(
    r"^\s*[({`]?\s*(?:[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*"
    r"(?:grep|egrep|rg|git(?:\s+-\S+(?:\s+[^\s-]\S*)?)*\s+grep)\b",
    re.ASCII)

# (b) a fixed-strings flag anywhere on the segment; combined short flags such
#     as `-rnF` count. The prefix is the same quoted-run walk check (c) uses,
#     so a flag counts only where it sits OUTSIDE every quoted run, and a real
#     flag written AFTER the pattern is still reached because the walk consumes
#     the pattern's quoted run whole. `(?<![^\s])` states `(^|\s)` as a
#     zero-width assertion.
_FIXED_RE = re.compile(
    r"^(?:[^'\"]|'[^']*'|\"(?:[^\"\\]|\\.)*\")*?(?<![^\s])"
    r"(?:-[A-Za-z]*F[A-Za-z]*(?=\s|$)|--fixed-strings(?=\s|=|$))",
    re.ASCII)

# (c) the failing shape: from the start of the segment, consume non-quote
#     characters and complete quoted runs of BOTH kinds (lazily), open a double
#     quote, consume non-quote characters with escaped pairs eaten as pairs,
#     then require a backslash NOT preceded by a backslash, a dollar, and an
#     identifier character. The lookbehind is what keeps the correct
#     three-backslash form silent.
_EATEN_RE = re.compile(
    r"^(?:[^'\"]|'[^']*'|\"(?:[^\"\\]|\\.)*\")*?\"(?:[^\"\\]|\\.)*?"
    r"(?<!\\)\\\$[A-Za-z_{]",
    re.ASCII)

# The segment split: `&&`, `||`, `;`, `|`, a single `&` — `&&` listed before
# the single `&` so a chained pair splits once — and newlines (the caller's
# split below). The old sed alternation's same set and order.
_SPLIT_RE = re.compile(r"&&|\|\||[;|&]")


def _fields(payload_text):
    """(tool_name, command), or None wherever the old jq read exited
    non-zero (invalid JSON, a top-level non-object, a non-null non-object
    tool_input) — check() fails open on None. `// empty` maps null and false
    to ""."""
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
    return json_fields.s(tool_name), json_fields.s(command)


def check(payload_text):
    allow = (0, "", "")
    fields = _fields(payload_text)
    if fields is None:
        return allow
    tool_name, cmd = fields
    if tool_name != "Bash" or not cmd:
        return allow
    if _BYPASS_RE.search(cmd):
        return allow

    # A heredoc BODY is inert DATA and comes off the WHOLE command before the
    # segment split. Only the body goes; a real grep after the terminator is
    # still reached. On ANY strip failure the RAW text is kept — the
    # conservative direction: the strip only ever removes text, so falling
    # back to the unstripped text can only make the scan see MORE, which
    # preserves the pre-existing blocking behaviour instead of opening a hole.
    stripped = cmd
    if "<<" in cmd:
        try:
            from shell_quotes import strip_heredoc_bodies
            stripped = strip_heredoc_bodies(cmd)
        except Exception:
            stripped = cmd

    segments = _SPLIT_RE.sub("\n", stripped).split("\n")
    for segment in segments:
        if not segment:
            continue
        if not _CMDPOS_RE.search(segment):
            continue
        if _FIXED_RE.search(segment):
            continue
        if not _EATEN_RE.search(segment):
            continue
        return (2, "", _BANNER)
    return allow
