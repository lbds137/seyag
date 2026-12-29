"""Where bash stops reading a command that never closes a quote.

bash reads a script line by line: with a quote still open at the end, it runs
the lines before the one that opens it and nothing from that line on. A guard
that gives up on such a command misses the lines that did run.
"""

from shell_quotes import (
    MAX_WRAPPER_DEPTH,
    _ScanState,
    _blank_ranges,
    _executed_span_interiors,
    _reads_script_from_stdin,
    _scan,
    _strip_heredoc,
    command_pipelines,
    strip_heredoc_bodies,
    substitution_span_offsets,
)


def _has_executed_heredoc_span(body_free, depth=0):
    if "<<" not in body_free:
        return False
    if _executed_span_interiors(body_free, regions=[]):
        return True
    if depth >= MAX_WRAPPER_DEPTH:
        return False
    for start, end, in_single in substitution_span_offsets(body_free, []):
        if (
            not in_single
            and end is not None
            and "<<" in body_free[start:end]
            and _has_executed_heredoc_span(body_free[start:end], depth + 1)
        ):
            return True
    return False


def heredoc_scan_text(text):
    """Return `(scan_text, bodies_dropped)` for scanning `text`.

    Drops heredoc bodies as inert data unless a command reads a script from
    stdin (`bash <<'EOF'`, `cat <<'EOF' | sh`, including inside substitutions)
    or an executed substitution feeds a heredoc body into code (`eval "$(cat
    <<'E' …)"`, `bash -c "$(cat <<'E' …)"`, `"$(cat <<'E' …)"`). When bodies
    stay, unbalanced body quotes are neutralized via
    `neutralize_unbalanced_bodies`."""
    if "<<" not in text:
        return text, False
    body_free = strip_heredoc_bodies(text)
    if body_free == text:
        return text, False
    if (
        any(
            _reads_script_from_stdin(c)
            for p in command_pipelines(body_free, body_spans=False)
            for c in p
        )
        or _has_executed_heredoc_span(body_free)
    ):
        return neutralize_unbalanced_bodies(text), False
    return body_free, True


def neutralize_unbalanced_bodies(text, depth=0):
    """`text`, same length, with every `'` and `"` replaced by `_` in each
    consumed heredoc body from the line that opens a quote it never closes
    (nested heredocs first, to `MAX_WRAPPER_DEPTH`). For tokenizing raw text
    with the bodies kept, so a data quote cannot pair with one outside its
    body. The lines before stay as written: bash runs them."""
    if depth >= MAX_WRAPPER_DEPTH:
        return text
    pieces = []
    last = 0
    for start, end in _strip_heredoc(text)[1]:
        cut = text.rfind("\n", start, end)  # the terminator line stays as is
        if cut < 0:
            continue
        body = neutralize_unbalanced_bodies(text[start:cut], depth + 1)
        kept = len(before_open_quote(body))
        body = body[:kept] + body[kept:].replace("'", "_").replace('"', "_")
        pieces.append(text[last:start])
        pieces.append(body)
        last = cut
    pieces.append(text[last:])
    return "".join(pieces)


def before_open_quote(text):
    """`text` up to the start of the line that opens an unclosed quote, or all
    of `text` when every quote closes. The bash-words scanner decides, so an
    apostrophe in a comment or a heredoc body, or an escaped one in `$'…'`,
    opens nothing. Pass the raw command: heredoc bodies are found here.

    The line is a logical one, outside any quote, continuation or parenthesis.
    A quote left open inside backticks is ignored, since bash runs the outer
    command. bash also drops the earlier lines of an unfinished `if`, loop,
    `{` or `&&` list; they are kept here, so a guard can block a command that
    bash would only have refused."""
    if "'" not in text and '"' not in text:
        return text
    line = 0
    state = _ScanState(None, len(text))
    blanked = _blank_ranges(text, _strip_heredoc(text)[1])
    for kind, payload, pos, ctx in _scan(blanked, descend_dq=True, state=state):
        # An unclosed quote is the only quote the scanner yields as a `char`.
        if kind != "char" or ctx[1]:
            continue
        if payload == "\n":
            if ctx[0] is None:
                line = pos + 1
        elif payload in ("'", '"'):
            return text[:line]
    return text
