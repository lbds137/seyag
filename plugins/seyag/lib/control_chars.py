"""Shared control and bidi-override character class regexes.

Used by:
    plugins/seyag/lib/agy_discovery.py       (SCRUB_RE: replaces all controls incl. \\t and \\n)
    plugins/seyag/hooks/lib/pr_claim_diff.py (VISIBLE_RE: keeps \\t and \\n, marks the rest)

Stdlib only; no top-level side effects. Written with \\x/\\u escapes in source,
never raw control characters.
"""

import re

# DEL, C1 controls, the Arabic letter mark, LRM/RLM marks, embedding/override
# controls, isolate controls, and the line and paragraph separators.
_COMMON = r"\x7f-\x9f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069\u2028\u2029"


def control_re(*, keep_tab_newline=False):
    """Compiled regex matching unsafe control and bidi characters.

    When keep_tab_newline is False (default), all C0 controls (0x00-0x1F) are
    matched (scrub-all variant). When True, tab (0x09) and newline (0x0A) are
    left unmatched so display text keeps its whitespace structure.
    """
    c0 = r"\x00-\x08\x0b-\x1f" if keep_tab_newline else r"\x00-\x1f"
    return re.compile("[" + c0 + _COMMON + "]")


SCRUB_RE = control_re(keep_tab_newline=False)
VISIBLE_RE = control_re(keep_tab_newline=True)
