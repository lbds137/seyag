"""The private-terms list: loading, matching and masking. One copy, shared by
hooks/private-term-guard.sh (the text guard) and git-hooks/pre-push (the
enforcement on the bytes git sends).

The terms file (`SYG_PRIVATE_TERMS_FILE`) holds one Python regex per line
(a UTF-8 byte order mark at its start is ignored), trailing whitespace (and a
CR) stripped; blank lines and lines whose first
non-space character is `#` are ignored. Terms match case-INSENSITIVELY; a
`(?-i:...)` term is case-sensitive. A term is named by its number `#N`: its
1-based index among the term lines, comments and blanks not counted. Masking
replaces every match with `[private term #N]`, so no part of a match survives.
The time box on matching is `SYG_PRIVATE_TERMS_MATCH_SECONDS` (`match_seconds`).
private-term-guard also bounds its whole check (collection included) by the
hook's own time limit less a headroom (`hook_limit_seconds`,
`hook_budget_seconds`).

No top-level side effects: importing this module runs nothing.
"""

import math
import os
import re

PLACEHOLDER = "[private term #"
MATCH_SECONDS_DEFAULT = 5
MATCH_SECONDS_MAX = 3600
# The `timeout` set on private-term-guard in hooks/hooks.json (the probe pins they agree).
HOOK_TIMEOUT_SECONDS = 600
# bash/jq work before python starts, and the block's print/exit after.
HOOK_HEADROOM_SECONDS = 3


def match_seconds():
    """Seconds term matching may run before the caller's time box fires:
    SYG_PRIVATE_TERMS_MATCH_SECONDS when it parses as a finite number in
    (0, 3600], else MATCH_SECONDS_DEFAULT. Probes shorten it; a slow machine
    or a big push may lengthen it."""
    try:
        value = float(os.environ.get("SYG_PRIVATE_TERMS_MATCH_SECONDS", ""))
    except ValueError:
        return MATCH_SECONDS_DEFAULT
    if math.isfinite(value) and 0 < value <= MATCH_SECONDS_MAX:
        return value
    return MATCH_SECONDS_DEFAULT


def hook_limit_seconds():
    """The hook's own time limit in seconds (private-term-guard.sh's; session-url-gate.sh
    reuses it, its hooks.json entry having no timeout of its own, so the
    harness default applies, assumed to be 600 s). run.sh event
    mode sets SYG_HOOK_TIMEOUT_SECONDS to the per-hook timeout it runs the hook
    under; when that parses as a finite number > 0 the limit is the smaller of
    it and HOOK_TIMEOUT_SECONDS. The min is there because event mode's own
    dispatcher runs under the harness timeout, assumed to be the 600 s default.
    Otherwise HOOK_TIMEOUT_SECONDS."""
    try:
        value = float(os.environ.get("SYG_HOOK_TIMEOUT_SECONDS", ""))
    except ValueError:
        return HOOK_TIMEOUT_SECONDS
    if math.isfinite(value) and value > 0:
        return min(value, HOOK_TIMEOUT_SECONDS)
    return HOOK_TIMEOUT_SECONDS


def hook_budget_seconds(limit):
    """Seconds the hook's check may run: `limit` less HOOK_HEADROOM_SECONDS.
    May be <= 0 (a limit at or under the headroom leaves no budget)."""
    return limit - HOOK_HEADROOM_SECONDS


def seconds_text(seconds):
    """`5` for 5, `0.5` for 0.5, `0.00001` for 0.00001: the number as a
    message prints it, plain decimal to six places; scientific notation (`:g`)
    appears only for a positive number the six-place form rounds to zero, i.e.
    at or below 5e-7 (5e-7 prints as 5e-07; 0.0000008 prints as `0.000001`)."""
    text = f"{seconds:.6f}".rstrip("0").rstrip(".")
    if seconds > 0 and text in ("0", ""):
        return f"{seconds:g}"
    return text


def read_terms(path):
    """`[(line number in the file, regex source)]` for the term lines of
    `path`, or None when it cannot be read."""
    try:
        with open(path, "rb") as fh:
            # utf-8-sig: a byte order mark (an editor's save) is not part of the first term
            raw = fh.read().decode("utf-8-sig", "replace")
    except OSError:
        return None
    terms = []
    for lineno, line in enumerate(raw.splitlines(), 1):
        line = line.rstrip()
        if not line or line.lstrip().startswith("#"):
            continue
        terms.append((lineno, line))
    return terms


def compile_terms(terms):
    """`(compiled, None)` with `compiled` a list of `(term number, regex)`, or
    `(None, line number)` naming the first term line that does not compile."""
    compiled = []
    for n, (lineno, src) in enumerate(terms, 1):
        try:
            compiled.append((n, re.compile(src, re.IGNORECASE)))
        except Exception:
            return None, lineno
    return compiled, None


def spans(compiled, text):
    """`(start, end, term number)` for every non-empty match in `text`."""
    found = []
    for n, rx in compiled:
        for m in rx.finditer(text):
            if m.end() > m.start():
                found.append((m.start(), m.end(), n))
    return found


def masked(text, found):
    """`text` with every match replaced by its placeholder; overlapping
    matches merge into one span named by the lowest term number, so no part
    of any match survives."""
    merged = []
    for s, e, n in sorted(found):
        if merged and s < merged[-1][1]:
            ps, pe, pn = merged[-1]
            merged[-1] = (ps, max(pe, e), min(pn, n))
        else:
            merged.append((s, e, n))
    out, pos = [], 0
    for s, e, n in merged:
        out.append(text[pos:s])
        out.append(f"{PLACEHOLDER}{n}]")
        pos = e
    out.append(text[pos:])
    return "".join(out)


def context_line(text):
    """The first line of masked `text` holding a placeholder, windowed so the
    placeholder shows."""
    lines = text.split("\n")
    line = next((ln for ln in lines if PLACEHOLDER in ln), lines[0]).strip()
    i = line.find(PLACEHOLDER)
    if i > 60:
        line = "…" + line[i - 40:]
    return line
