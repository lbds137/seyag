"""Where bash stops reading a command that never closes a quote.

bash reads a script line by line: with a quote still open at the end, it runs
the lines before the one that opens it and nothing from that line on. A guard
that gives up on such a command misses the lines that did run.
"""

from shell_quotes import _ScanState, _blank_ranges, _scan, _strip_heredoc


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
