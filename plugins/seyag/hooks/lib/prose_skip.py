"""The prose-skip gate: whether `shell_state.walk` may drop single-quoted spans as prose.
Moved out of shell_quotes.py to keep that module under its line ceiling; it only reads its scanner.
It also decides, once per outermost text, whether a shell runs the text (`names_shell`),
and which spans of a text to judge (`executed_spans`)."""
import re

from shell_quotes import (
    _extract_spans,
    _scan,
    _SHELL_WORD,
    _SKIP_UNSAFE_TEXT,
    single_quoted_regions,
    substitution_span_offsets,
    substitution_spans,
)


_BACKLOG_ZONE = re.compile(
    r"(?:^|(?<=[\s;&|(]))(?:npx\s+)?(?:\S*/)?(?:backlog|\$\{?[A-Za-z_][A-Za-z0-9_]*\}?)"
    r"\s+(?:task\s+(?:create|edit)|draft\s+promote)\b"
)
_ZONE_END = re.compile(r"[;&|\n)]")
_FUNC_OR_ALIAS = re.compile(
    r"\(\s*\)|(?<![\w.-])(?:function|alias)(?![\w.-])"
)
# Deliberate fail-closed reads on the raw text (`$_` expands inside `"…"` and
# `$(…)`): `$_` carries the previous command's last argument (a discounted
# backlog-title word), `${!x}` can read `_` indirectly, and `$0`, `$BASH` and
# `$SHELL` expand to a shell. Over-blocking `'$_'` only restores pre-TASK-191.
_SHELL_VALUE_READ = re.compile(
    r"\$\{?(?:_|0|BASH|SHELL)(?![A-Za-z0-9_])|\$\{!"
)


def _quoted_regions(text):
    """Return `(open, close)` offsets of every single- or double-quoted region
    `_scan(text)` emits (ANSI-C `$'…'` and `$"…"` excluded), with `close` taken
    from the next event's `pos` (or `len(text)`), or `None` if any region does
    not end on its opening quote character."""
    events = list(_scan(text))
    regions = []
    for idx, (kind, _payload, pos, _ctx) in enumerate(events):
        quote = text[pos]
        if (
            kind != "quoted"
            or quote not in "'\""
            or (pos > 0 and text[pos - 1] == "$")
        ):
            continue
        close = events[idx + 1][2] if idx + 1 < len(events) else len(text)
        if text[close - 1] != quote:
            return None
        regions.append((pos, close))
    return regions


def prose_skip_safe(text):
    """Gate for `shell_state.walk`'s `skip_single_quoted_spans` drop; any
    exception or unexpected scanner shape returns False (fail closed).

    A shell word or `<<` inside a quoted argument of a `backlog … task create|edit` or
    `draft promote` command (the command running up to the next unquoted `;`, `&`, `|`, `)` or
    newline) no longer sends the scan to extract-everything; every other occurrence is honoured
    as before. A command that defines a function or alias, or reads `$_`, `$0`, `$BASH`,
    `$SHELL` (any form, even as literal text inside single quotes) or a `${!…}` indirection, keeps the old
    behaviour. A shell word outside a backlog argument still catches what it caught before;
    one inside a backlog argument no longer arms the catch for a wrapper the scanner does not
    know (`source`, `flock -c`; an accepted gap in the guard's header)."""
    try:
        regions = _quoted_regions(text)
        if regions is None:
            return False
        if _SHELL_VALUE_READ.search(text):
            return False
        fully = list(text)
        for o, c in regions:
            for i in range(o, c):
                fully[i] = " "
        fully = "".join(fully)
        if _FUNC_OR_ALIAS.search(fully):
            return False
        zones = []
        for m in _BACKLOG_ZONE.finditer(fully):
            e = _ZONE_END.search(fully, m.end())
            zones.append((m.start(), e.start() if e else len(text)))
        sq_regions = single_quoted_regions(text)
        blanked = list(text)
        for o, c in regions:
            if any(zs <= o < ze for zs, ze in zones):
                for i in range(o, c):
                    blanked[i] = " "
        for start, end, _ in substitution_span_offsets(text):
            # A wrong opener only fails to restore the span, so the gate over-arms (the safe direction).
            opener = start - 1 if text[start - 1] == "`" else start - 2
            if any(o < opener < c - 1 for o, c in sq_regions):
                continue
            stop = len(text) if end is None else end + 1
            for i in range(max(opener, 0), stop):
                if i < len(text):
                    blanked[i] = text[i]
        return not _SKIP_UNSAFE_TEXT.search("".join(blanked))
    except Exception:
        return False


def names_shell(text):
    """True when a shell word (`bash`, `sh`, ... or `eval`) appears anywhere in `text`."""
    return _SHELL_WORD.search(text) is not None


def executed_spans(text, shell_fed):
    """The spans of `text` to judge. With `shell_fed` (an enclosing text names a shell, see
    `names_shell`) single quotes hide nothing: a shell may run what this text prints. A recursion
    decides `shell_fed` once, on its outermost text, since a span's own text no longer shows
    the shell around it. Otherwise this is `substitution_spans`."""
    if shell_fed:
        return [text[s:e] for s, e, _ in _extract_spans(text, skip_single_quoted=False)]
    return substitution_spans(text)
