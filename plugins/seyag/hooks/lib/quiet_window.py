"""Shared quiet-window parse and membership for the ask-quiet-hours hook family
(TASK-583): the PreToolUse check module `lib/checks/ask-quiet-hours.py` and the
ask-verdict warn in `lib/checks/command-rules-guard.py` import this module.

A window is the `SYG_ASK_QUIET_WINDOW` value, `"HH:MM-HH:MM"` in the machine's
LOCAL clock; a start after the end means the window crosses midnight. Unset or
empty = the feature is off. Malformed — not the four-field shape, an out-of-range
field, or `start == end` (a zero-length window would be all-or-nothing) — parses
to None, and callers treat it as off (the ask hook additionally notices once per
session). Membership is `start <= now < end` when start < end, else
`now >= start OR now < end`. The membership clock is the real local time,
overridable for probes ONLY via `SYG_ASK_QUIET_NOW` (`"HH:MM"` local); a
malformed override falls back to the real clock. The override controls WINDOW
MEMBERSHIP only — the owner-presence recency check in the ask hook always
compares against the real current time.

The Stop hook `blocking-question-channel-check.sh` reads the same knobs inside
its heredoc python (python3 -I: no sys.path tricks, stdlib only), so it carries
its OWN inline parser — the twin of this module. Keep the two in step (the
turn_scan.py / tests-replay precedent); a comment in each names the other.
"""

import os
import re
from datetime import datetime

_WINDOW_RE = re.compile(r"\A(\d{2}):(\d{2})-(\d{2}):(\d{2})\Z")
_NOW_RE = re.compile(r"\A(\d{2}):(\d{2})\Z")


def parse_window(value):
    """`(start_min, end_min, end_str)` for a valid window value, else None.

    `end_str` is the end time exactly as written in the value (its `HH:MM`
    tail), so deny texts and closings can name the same digits the knob holds.
    Unset, empty, malformed and `start == end` all return None."""
    if not isinstance(value, str) or not value:
        return None
    win = value.strip()
    m = _WINDOW_RE.match(win)
    if not m:
        return None
    h1, m1, h2, m2 = (int(g) for g in m.groups())
    if h1 > 23 or h2 > 23 or m1 > 59 or m2 > 59:
        return None
    start, end = h1 * 60 + m1, h2 * 60 + m2
    if start == end:
        return None
    return (start, end, win[6:])


def now_minutes():
    """Window-membership minutes of `now`: `SYG_ASK_QUIET_NOW` (`"HH:MM"`)
    when set and valid, else the real local clock. A malformed override falls
    back to the real clock."""
    override = os.environ.get("SYG_ASK_QUIET_NOW", "")
    if override:
        m = _NOW_RE.match(override.strip())
        if m:
            h, mi = int(m.group(1)), int(m.group(2))
            if h <= 23 and mi <= 59:
                return h * 60 + mi
    t = datetime.now()
    return t.hour * 60 + t.minute


def in_window(start, end, now_min):
    """Membership of minute `now_min` in `[start, end)`, midnight-crossing when
    start > end."""
    if start < end:
        return start <= now_min < end
    return now_min >= start or now_min < end


def active_end_str():
    """The active window's end `HH:MM` as written, or None when
    `SYG_ASK_QUIET_WINDOW` is unset/empty/malformed or `now` sits outside it."""
    window = parse_window(os.environ.get("SYG_ASK_QUIET_WINDOW", ""))
    if window is None:
        return None
    start, end, end_str = window
    return end_str if in_window(start, end, now_minutes()) else None
