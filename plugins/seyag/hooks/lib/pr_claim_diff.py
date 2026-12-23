"""The PR diff the merge gate's added-comment claim scan reads, made safe to print.

`gh pr diff` refuses a diff that holds terminal escape bytes unless it is asked for
with --allow-escape-sequences, so the scan asks for it that way (an older gh has no
such flag and is retried without it). The scan's matched lines are printed in the
banner, so every control or bidi-override byte is shown as a visible marker first:
ESC as <ESC>, any other control as <U+XXXX>, and the same for the C1 range, the bidi
controls and the line and paragraph separators. CRLF becomes LF first; tabs and
newlines stay as they are.

Stdlib only. Written with \\u escapes in the source, never raw control characters.
"""

import re
import subprocess

# C0 controls except \t (0x09) and \n (0x0a), DEL, C1 controls, the Arabic letter mark,
# the LRM/RLM marks, the embedding and override controls, the isolate controls, and
# the line and paragraph separators.
_MARKED = re.compile(
    r"[\x00-\x08\x0b-\x1f\x7f-\x9f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069\u2028\u2029]"
)


def _marker(match):
    ch = match.group(0)
    return "<ESC>" if ch == "\x1b" else "<U+%04X>" % ord(ch)


def visible(text):
    """Return text with CRLF as LF and every marked control or bidi byte shown as a marker."""
    return _MARKED.sub(_marker, text.replace("\r\n", "\n"))


def _gh_pr_diff(args):
    try:
        return subprocess.run(["timeout", "10", "gh", "pr", "diff", *args],
                              capture_output=True)
    except OSError:
        return None


def claim_diff(repo_scope_args, pr_num):
    """The visible text of the PR's diff, or "" when gh cannot give it (never raises for that)."""
    proc = _gh_pr_diff(["--allow-escape-sequences", *repo_scope_args, pr_num])
    if proc is not None and proc.returncode != 0 and b"unknown flag" in proc.stderr:
        proc = _gh_pr_diff([*repo_scope_args, pr_num])  # a gh older than the flag
    if proc is None or proc.returncode != 0:
        return ""
    return visible(proc.stdout.decode("utf-8", errors="replace")).rstrip("\n")
