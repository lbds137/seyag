"""Direct unit cases for plugins/seyag/hooks/lib/shell_quotes.py.

Ported from the source project's packages/tooling/src/dev/shellQuotes.test.ts (same inputs,
same expected values, same labels, so the two suites can be compared line by
line). A case added there should be added here too.

Run through tests/shell_quotes.probe.sh. Plain python3, stdlib only. The
library directory defaults to plugins/seyag/hooks/lib beside this repo; set
SHELL_QUOTES_LIB_DIR to point it at another copy (used for the positive
control that proves these cases can fail).
"""

import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
LIB_DIR = os.environ.get("SHELL_QUOTES_LIB_DIR") or os.path.join(
    HERE, "..", "plugins", "seyag", "hooks", "lib"
)
sys.path.insert(0, LIB_DIR)

from shell_quotes import (  # noqa: E402
    HEREDOC_OPENER,
    MASK_FILL,
    MAX_WRAPPER_DEPTH,
    _command_pipelines,
    executed_segments,
    heredoc_openers,
    inline_command_count,
    masked_view,
    resolve_placeholders,
    single_quoted_regions,
    strip_backtick_glue,
    strip_comments,
    strip_heredoc_bodies,
    strip_quoted,
    strip_quoted_indexed,
    substitution_span_offsets,
    substitution_spans,
    span_overruns_quotes,
    command_pipelines,
    simple_commands,
    simple_commands_context,
    strip_redirections,
    substitution_spans_matching,
    unwrap_runners,
    wrapped_command_strings,
)
from open_quote import before_open_quote, heredoc_scan_text, neutralize_unbalanced_bodies  # noqa: E402
from prose_skip import prose_skip_safe  # noqa: E402

QUOTED_SPAN = "\ue000"
ESCAPED_BLANK = "\ue001"

passed = 0
failed = 0


def report(label, ok, got, want):
    global passed, failed
    if ok:
        passed += 1
        print("ok   " + label)
    else:
        failed += 1
        print("FAIL %s: got %r want %r" % (label, got, want))


def check_equal(label, got, want):
    report(label, got == want, got, want)


def check_all(label, checks):
    """One TS `it` holding several expects: passes only if every expect does.
    `checks` is a list of (ok, got, want); the first failing one is reported."""
    for ok, got, want in checks:
        if not ok:
            report(label, False, got, want)
            return
    report(label, True, None, None)


# ---------------------------------------------------------------------------
# strip_quoted — [label, input, expected]; None means "unterminated".
# ---------------------------------------------------------------------------
CASES = [
    ('leaves an unquoted command alone', 'git status', 'git status'),
    ('replaces a double-quoted span', 'git commit -m "hello"', 'git commit -m S'),
    ('replaces a single-quoted span', "git commit -m 'hello'", 'git commit -m S'),
    (
        'an apostrophe inside double quotes is literal',
        'echo "it\'s" && git commit -m "won\'t"',
        'echo S && git commit -m S',
    ),
    (
        'the mirror: a double quote inside single quotes is literal',
        'echo \'say "hi"\' && git commit -m x',
        'echo S && git commit -m x',
    ),
    (
        'apostrophes straddling an unquoted token do not swallow it',
        'git commit -m "it\'s" && git add packages/x.ts && echo "don\'t"',
        'git commit -m S && git add packages/x.ts && echo S',
    ),
    ('an escaped letter keeps its value', 'git push | t\\ail -5', 'git push | tail -5'),
    ('an escaped quote cannot open a span', 'echo \\"x', 'echo Qx'),
    ('an even backslash run is not an escaped quote', 'echo \\\\"x"', 'echo \\S'),
    ('an escaped pipe is not a pipeline operator', 'git commit -m x\\|tail', 'git commit -m xQtail'),
    ('an escaped semicolon is not a separator', 'echo a\\;b', 'echo aQb'),
    ('a real pipe survives untouched', 'git push | tail -5', 'git push | tail -5'),
    ('no escapes inside single quotes', "echo 'a\\' && git commit", 'echo S && git commit'),
    ('a backslash escapes the closing double quote', 'echo "a\\" still in" && x', 'echo S && x'),
    (
        "an escaped apostrophe in $'...' desyncs to null, not a swallow",
        "echo $'it\\'s' && git commit -m x",
        None,
    ),
    (
        '...also when it straddles the target',
        "echo $'a\\'b' && git commit -m x && echo $'c\\'d'",
        None,
    ),
    ('...also on the pipe form rule 1 protects', "git commit -m $'it\\'s' | tail -5", None),
    (
        "two escapes in one $'...' span still desync to null",
        "echo $'a\\'b\\'c' && git commit -m x",
        None,
    ),
    (
        "two $'...' constructs straddling the target desync to null",
        "echo $'a\\'b' && git commit -m x && echo $'c\\'d'",
        None,
    ),
    (
        "$'...' with no escape behaves like a plain single-quoted span",
        "echo $'plain' && git commit -m x",
        'echo $S && git commit -m x',
    ),
    (
        'the documented tracker shape strips cleanly',
        "pnpm tracker task create 'T' -d $'Why: x\\nFix: y' && git commit -m x",
        'pnpm tracker task create S -d $S && git commit -m x',
    ),
    (
        'a line continuation splices, preserving word adjacency',
        'git \\\n  commit -m "msg"',
        'git   commit -m S',
    ),
    (
        '...and splices words TOGETHER when no space surrounds it',
        'git\\\ncommit -m x',
        'gitcommit -m x',
    ),
    (
        'a continuation inside a double-quoted span stays inside it',
        'git commit -m "line one \\\nline two"',
        'git commit -m S',
    ),
    ('an unterminated double quote strips nothing', 'git commit -m "oops', None),
    ('an unterminated single quote strips nothing', "git commit -m 'oops", None),
    ('a trailing lone backslash is emitted as itself', 'git commit -m x\\', 'git commit -m x\\'),
]

strip_results = [strip_quoted(inp) for _, inp, _ in CASES]
for (label, _inp, want), got in zip(CASES, strip_results):
    check_equal(label, got, want)

check_all(
    'leaves no quote character behind in any successful strip',
    [
        (not ('"' in got or "'" in got), got, '%s: no quote character' % label)
        for (label, _inp, _want), got in zip(CASES, strip_results)
        if got is not None
    ],
)

# ---------------------------------------------------------------------------
# substitution_spans — [label, input, expected spans]
# ---------------------------------------------------------------------------
SPAN_CASES = [
    ('no substitution yields no spans', 'git commit -m "x"', []),
    ('a $( ) span inside double quotes', 'echo "$(git commit -m x)"', ['git commit -m x']),
    ('a backtick span inside double quotes', 'echo "`git commit -m x`"', ['git commit -m x']),
    ('an unquoted $( ) span', 'echo $(git commit)', ['git commit']),
    ('two spans in one command', 'echo $(a) and `b`', ['a', 'b']),
    ('a nested span is returned inside its outer span, verbatim', 'echo $(a $(b))', ['a $(b)']),
    ('an escaped backtick opens nothing', 'echo \\`x\\`', []),
    ('an escaped dollar opens nothing', 'echo \\$(git commit)', []),
    ('an unterminated $( runs to end of text', 'echo "$(git commit', ['git commit']),
    ('an unterminated backtick runs to end of text', 'echo `git commit', ['git commit']),
    ('a span inside single quotes is not extracted', "echo 'run $(git commit)'", []),
    ('a backtick span inside single quotes is not extracted', "echo 'run `git commit`'", []),
    (
        'the same span inside double quotes is still extracted',
        'echo "run $(git commit)"',
        ['git commit'],
    ),
    (
        'a span after a closed single-quoted region is still extracted',
        "echo 'prose' $(git commit)",
        ['git commit'],
    ),
    ("a plain-content $'…' region is skipped", "echo $'run $(git commit)'", []),
    (
        'an apostrophe inside double quotes opens no region',
        "echo \"it's $(git commit)\" 'x'",
        ['git commit'],
    ),
    ('an unterminated single quote skips nothing', "echo 'oops $(git commit)", ['git commit']),
    ('an escaped apostrophe opens no region', "echo it\\'s $(git commit) 'x'", ['git commit']),
    (
        'fallback: a heredoc operator turns the skip off',
        "cat <<EOF\nit's $(git commit) 'x'\nEOF",
        ['git commit'],
    ),
    ('a here-string is not a heredoc operator', "cat <<< 'x' ; echo 'run $(git commit)'", []),
    (
        'fallback: bash -c executes its single-quoted argument',
        "bash -c 'echo $(git commit)'",
        ['git commit'],
    ),
    (
        'fallback: eval executes its single-quoted argument',
        "eval 'echo $(git commit)'",
        ['git commit'],
    ),
    (
        'fallback: single-quoted text piped into a shell is executed',
        "printf %s 'echo $(git commit)' | bash",
        ['git commit'],
    ),
    ('a .sh file name is not a shell word', "./run.sh 'see $(git commit)'", []),
    ('fallback: an unquoted # turns the skip off', "# don't\necho $(git commit) 'x'", ['git commit']),
    (
        "a comment's trailing backslash does not hide the next line's span",
        "true # x\\\necho \"\nit's $(git commit)\" 'z'",
        ['git commit'],
    ),
    ('a # inside single quotes is prose', "echo 'issue #12: $(git commit)'", []),
    (
        "fallback: a $'…' region ending in a backslash",
        "echo $'a\\'' $(git commit) 'x'",
        ['git commit'],
    ),
    (
        'a $$ before a plain region does not hide a span',
        "echo $$'a\\' \"$(git commit)\" 'b'",
        ['git commit'],
    ),
    (
        'fallback: a span with unbalanced inner quotes',
        'echo "$(echo ")")" x "y\' $(git commit) \'z"',
        ['echo "', 'git commit'],
    ),
    (
        'fallback: a span holding a quoted paren',
        'echo "$(echo "(")" )" y\' $(git commit) \'z"',
        ['echo "(")" ', 'git commit'],
    ),
    (
        'fallback: a span carrying a case word',
        'echo "$(case a in a) echo x;; esac)" y\' $(git commit) \'z',
        ['case a in a', 'git commit'],
    ),
    (
        # The `)` inside the comment never closes the span (word-start
        # `#` comment state in the $(…) depth walk); the real close is the
        # next line's `)`, as bash parses it. The `#` desync arm still fires —
        # this span is extracted on the fallback pass, which is the label's
        # subject.
        'fallback: a span carrying a #',
        'echo "$(echo x # )\n)" y\' $(git commit) \'z',
        ['echo x # )\n', 'git commit'],
    ),
    ('a quoted `)` inside a span ends it early', 'echo "$(echo ")" && git commit)"', ['echo "']),
    ('$$( is left to the substitution reading', 'echo $$(git commit)', ['git commit']),
    (
        'an unclosed $( in single quotes swallows later spans on the fallback path (ruled out)',
        "echo 'a $('; echo \"$(rm -rf X)\" # it",
        ["'; echo \"$(rm -rf X)\" # it"],
    ),
]

for label, inp, want in SPAN_CASES:
    check_equal(label, substitution_spans(inp), want)

OFFSET_CASES = [
    (
        'substitution_span_offsets: records interior offsets outside single quotes',
        'echo $(a) and `b`',
        [(7, 8, False), (15, 16, False)],
    ),
    (
        # The $(…) depth walk tracks quotes, and the apostrophe right
        # after the opener (the single-quoted region's closer, unknowable from
        # inside the walk) opens a quote that never closes — so the `# see )`
        # stays gated and the structural `)` at 46 ends the span, the
        # quote-blind behaviour. The pin that matters — in_single=True, so no
        # consumer ever blanks it — is unchanged either way.
        'substitution_span_offsets: flags fallback span opening inside single quotes',
        "git commit -m 'use $(' 2>&1 | tail -5   # see )",
        [(21, 46, True)],
    ),
    (
        'substitution_span_offsets: keeps fallback span outside single quotes unflagged',
        'git push $(: # <<EOF\nx\nEOF\n) | tail -5',
        [(11, 27, False)],
    ),
    (
        'substitution_span_offsets: marks unterminated span end as None',
        'echo "$(git commit',
        [(8, None, False)],
    ),
]
for label, inp, want in OFFSET_CASES:
    check_equal(label, substitution_span_offsets(inp), want)

_OVERRUN_CASES = [
    ('span_overruns_quotes: an unbalanced interior quote overruns', "use $('", True),
    ('span_overruns_quotes: a quoted region holding a paren overruns', "echo 'step (1'", True),
    ('span_overruns_quotes: a comment-heredoc interior is blankable', ': # <<EOF\nx\nEOF\n', False),
    ('span_overruns_quotes: plain text does not overrun', 'echo a', False),
]
for label, inp, want in _OVERRUN_CASES:
    check_equal(label, span_overruns_quotes(inp), want)

_SINGLE_QUOTED_REGION_CASES = [
    (
        'single_quoted_regions: records a plain single-quoted region',
        "echo 'abc' z",
        [(5, 10)],
    ),
    (
        'single_quoted_regions: records both halves of a \'"\'"\' splice',
        'echo \'it\'"\'"\'s\'',
        [(5, 9), (12, 15)],
    ),
    (
        "single_quoted_regions: excludes ANSI-C $'…' regions",
        "echo $'ansi' 'plain'",
        [(13, 20)],
    ),
    (
        'single_quoted_regions: returns no region for an unterminated single quote',
        "echo 'unterminated",
        [],
    ),
    (
        'single_quoted_regions: ignores an apostrophe inside a word-start # comment',
        "# it's a comment\necho 'ok'",
        [(22, 26)],
    ),
]
for label, inp, want in _SINGLE_QUOTED_REGION_CASES:
    check_equal(label, single_quoted_regions(inp), want)

_PROSE_SKIP_SAFE_CASES = [
    (
        'prose_skip_safe: npx backlog task create with eval in double-quoted title',
        'npx backlog task create "an eval title" --priority low',
        True,
    ),
    (
        'prose_skip_safe: variable-held backlog task edit with bash and <<EOF in quoted args',
        'B=/a/backlog; $B task edit 1 -t "bash title" -d \'see <<EOF and `npx backlog task create foo`\'',
        True,
    ),
    (
        'prose_skip_safe: backlog draft promote with shell word in quoted arg',
        'backlog draft promote 1 -d "mentions bash and sh"',
        True,
    ),
    (
        'prose_skip_safe: real chain with create carrying bash/<<EOF/eval in quoted prose and trailing pipeline',
        'B=/x/node_modules/.bin/backlog; $B task create "under-arms: heredoc inside a substitution, unquoted eval" --priority low -d \'From review: `bash -c "$(cat <<EOF ...)"` with eval\'; ls backlog/tasks | grep -E \'task-1\'',
        True,
    ),
    (
        'prose_skip_safe: shell word in quoted arg outside backlog zone closes the gate',
        "echo 'bash runs'; npx backlog task edit 1 -t 'ok'",
        False,
    ),
    (
        'prose_skip_safe: shell word in variable assignment outside backlog zone closes the gate',
        'c="env bash -c"; $c \'a\'',
        False,
    ),
    (
        'prose_skip_safe: reading $_ after a backlog zone closes the gate',
        'npx backlog task edit 1 -t "bash"; $_ -c \'a\'',
        False,
    ),
    (
        'prose_skip_safe: reading ${_} after a backlog zone closes the gate',
        'npx backlog task edit 1 -t "bash"; ${_} -c \'a\'',
        False,
    ),
    (
        'prose_skip_safe: function definition f(){...} closes the gate',
        'backlog(){ $1 -c "$2"; }; backlog task edit "bash" \'a\'',
        False,
    ),
    (
        'prose_skip_safe: function keyword closes the gate',
        'function f { :; }; npx backlog task edit 1 -t "bash"',
        False,
    ),
    (
        'prose_skip_safe: alias keyword closes the gate',
        'alias b=bash; npx backlog task edit 1 -t "bash"',
        False,
    ),
    (
        'prose_skip_safe: unbalanced quote closes the gate',
        'npx backlog task create "eval title --priority low',
        False,
    ),
    (
        'prose_skip_safe: zone ended by ; then unquoted bash -c closes the gate',
        'npx backlog task edit 1 -t "a"; bash -c \'a\'',
        False,
    ),
    (
        'prose_skip_safe: live command substitution with bash inside backlog zone double quotes closes the gate',
        'npx backlog task edit 1 -t "bash" -d "$(echo \'a\' | bash)"',
        False,
    ),
    (
        'prose_skip_safe: double-quoted "$_" after a backlog zone closes the gate',
        'npx backlog task edit 1 -t "bash"; "$_" -c \'x=$(npx backlog task create foo)\'',
        False,
    ),
    (
        'prose_skip_safe: double-quoted "${_}" after a backlog zone closes the gate',
        'npx backlog task edit 1 -t "bash"; "${_}" -c \'x=$(npx backlog task create foo)\'',
        False,
    ),
    (
        'prose_skip_safe: parameter expansion ${_%} after a backlog zone closes the gate',
        'npx backlog task edit 1 -t "bash"; ${_%} -c \'x=$(npx backlog task create foo)\'',
        False,
    ),
    (
        'prose_skip_safe: parameter expansion ${_:-} after a backlog zone closes the gate',
        'npx backlog task edit 1 -t "bash"; ${_:-} -c \'x=$(npx backlog task create foo)\'',
        False,
    ),
    (
        'prose_skip_safe: command substitution "$(echo $_)" after a backlog zone closes the gate',
        'npx backlog task edit 1 -t "bash"; "$(echo $_)" -c \'x=$(npx backlog task create foo)\'',
        False,
    ),
    (
        'prose_skip_safe: reading "$0" after a backlog zone closes the gate',
        'npx backlog task edit 1 -t "bash"; "$0" -c \'x=$(npx backlog task create foo)\'',
        False,
    ),
    (
        'prose_skip_safe: reading $BASH after a backlog zone closes the gate',
        'npx backlog task edit 1 -t "bash"; $BASH -c \'x=$(npx backlog task create foo)\'',
        False,
    ),
    (
        'prose_skip_safe: reading ${SHELL} after a backlog zone closes the gate',
        'npx backlog task edit 1 -t "bash"; ${SHELL} -c \'x=$(npx backlog task create foo)\'',
        False,
    ),
    (
        'prose_skip_safe: indirect expansion ${!x} after a backlog zone closes the gate',
        'x=_; npx backlog task edit 1 -t "bash"; ${!x} -c \'x=$(npx backlog task create foo)\'',
        False,
    ),
    (
        'prose_skip_safe: $_x and $BASH_VERSION prefix lookalikes stay open',
        'npx backlog task create "costs $_x and $BASH_VERSION" --priority low',
        True,
    ),
    (
        'prose_skip_safe: zone ended by ) then unquoted bash -c closes the gate',
        '(npx backlog task edit 1 -t "a") bash -c \'x\'',
        False,
    ),
    (
        'prose_skip_safe: zone ended by newline then unquoted bash -c closes the gate',
        'npx backlog task edit 1 -t "a"\nbash -c \'x\'',
        False,
    ),
]
for label, inp, want in _PROSE_SKIP_SAFE_CASES:
    check_equal(label, prose_skip_safe(inp), want)

# ---------------------------------------------------------------------------
# strip_heredoc_bodies — [label, input, expected]
# ---------------------------------------------------------------------------
HEREDOC_CASES = [
    ('text with no heredoc is returned unchanged', 'git commit -m x', 'git commit -m x'),
    ("a quoted marker's body is dropped", "cat <<'EOF'\ngit commit\nEOF\n", "cat <<'EOF'\n\n"),
    ("a bare marker's body is dropped", 'cat <<EOF\ngit commit\nEOF\n', 'cat <<EOF\n\n'),
    ('a double-quoted marker works too', 'cat <<"EOF"\ngit commit\nEOF\n', 'cat <<"EOF"\n\n'),
    (
        'the <<- form accepts an indented terminator',
        'cat <<-EOF\n\tgit commit\n\tEOF\n',
        'cat <<-EOF\n\n',
    ),
    (
        'an indented terminator leaves a plain heredoc unterminated; tail kept',
        'cat <<EOF\n\tEOF\ngit commit',
        'cat <<EOF\n\tEOF\ngit commit',
    ),
    (
        'an unterminated heredoc keeps its tail (over-arm, not dropped)',
        'cat <<EOF\ngit commit\n',
        'cat <<EOF\ngit commit\n',
    ),
    (
        'the rest of the opener line survives',
        'cat <<EOF > notes.txt\ngit commit\nEOF\n',
        'cat <<EOF > notes.txt\n\n',
    ),
    (
        'a here-string is not read as an opener',
        'cat <<<marker && git commit',
        'cat <<<marker && git commit',
    ),
    (
        'the canonical commit-message span keeps its skeleton and loses its body',
        "cat <<'EOF'\nfix: stop saying git commit in prose\nEOF\n",
        "cat <<'EOF'\n\n",
    ),
    (
        'two heredoc openers on a line drop both bodies in order',
        'cat <<A <<B\naaa-body\nA\nbbb-body\nB\ntrailer\n',
        'cat <<A <<B\n\ntrailer\n',
    ),
    (
        'a comment-hidden <<x opener leaves the following lines unchanged',
        '# <<x\nenv\nx',
        '# <<x\nenv\nx',
    ),
    (
        'a double-quoted <<x opener leaves the following lines unchanged',
        'echo "a <<x"\nenv\nx',
        'echo "a <<x"\nenv\nx',
    ),
    (
        'a single-quoted <<x opener leaves the following lines unchanged',
        "echo 'a <<x'\nenv\nx",
        "echo 'a <<x'\nenv\nx",
    ),
    (
        'an arithmetic shift $((1<<2)) is not a heredoc opener',
        'echo $((1<<2))\nenv\n2\n',
        'echo $((1<<2))\nenv\n2\n',
    ),
    (
        'a <<y inside ${…} is pattern text, not a heredoc opener',
        'echo ${x/<<y/z}\nenv\ny\n',
        'echo ${x/<<y/z}\nenv\ny\n',
    ),
    (
        "an opener after a quoted 'it''s' arg on the same line is still stripped",
        "cat 'it''s' <<EOF\nbody\nEOF\necho B\n",
        "cat 'it''s' <<EOF\n\necho B\n",
    ),
    (
        'an opener inside "$(…)" strips its body at top level (H1)',
        "git commit -m \"$(cat <<'EOF'\nSupport 27\" monitors\nEOF\n)\"\nenv",
        "git commit -m \"$(cat <<'EOF'\n\n)\"\nenv",
    ),
    (
        'an opener inside $(…) inside ${…} is still stripped (M1)',
        "echo ${x:-$(cat <<A\nit's\nA\n)}\nenv",
        "echo ${x:-$(cat <<A\n\n)}\nenv",
    ),
    (
        'an opener inside backticks is not collected for the outer line (M2)',
        "cat <<A `: <<B`\na\nA\nenv\nB\n",
        "cat <<A `: <<B`\n\nenv\nB\n",
    ),
    (
        "a heredoc inside a backtick span takes its body from the span's own lines",
        "x=`cat <<EOF\nit's\nEOF\n`\nenv",
        "x=`cat <<EOF\n\n`\nenv",
    ),
    (
        'a partially double-quoted <<E"OF" delimiter strips its EOF body',
        'cat <<E"OF"\nrm -rf x\nEOF\n',
        'cat <<E"OF"\n\n',
    ),
    (
        "a partially single-quoted <<'E'OF delimiter strips its EOF body",
        "cat <<'E'OF\nrm -rf x\nEOF\n",
        "cat <<'E'OF\n\n",
    ),
    (
        '<<- strips leading tabs only, not spaces',
        'cat <<-EOF\n  EOF\nbody\n\tEOF\nafter\n',
        'cat <<-EOF\n\nafter\n',
    ),
    (
        'a terminator line with trailing whitespace does not close the heredoc',
        'cat <<EOF\nEOF \nbody\nEOF\nafter\n',
        'cat <<EOF\n\nafter\n',
    ),
    (
        "a single-quoted <<'END-X' delimiter with a non-word char strips its END-X body",
        "cat <<'END-X' > b.md\nline -F x\nEND-X\nafter\n",
        "cat <<'END-X' > b.md\n\nafter\n",
    ),
    (
        'an unquoted <<END-X delimiter strips its END-X body',
        'cat <<END-X\nline -F x\nEND-X\nafter\n',
        'cat <<END-X\n\nafter\n',
    ),
    (
        'a backslash-quoted <<\\EOF delimiter strips its EOF body',
        'cat <<\\EOF > b.md\nbody --body-file x\nEOF\nafter\n',
        'cat <<\\EOF > b.md\n\nafter\n',
    ),
]

for label, inp, want in HEREDOC_CASES:
    check_equal(label, strip_heredoc_bodies(inp), want)

_command = "\n".join(
    [
        "git commit -m \"$(cat <<'EOF'",
        'docs: explain when to git commit',
        'EOF',
        ')"',
    ]
)
_spans = substitution_spans(_command)
_checks = [(len(_spans) == 1, _spans, 'exactly 1 span')]
if len(_spans) == 1:
    _stripped = strip_heredoc_bodies(_spans[0])
    _checks += [
        ('git commit' in _spans[0], _spans[0], "span containing 'git commit'"),
        ('git commit' not in _stripped, _stripped, "stripped span without 'git commit'"),
    ]
check_all('suppresses a commit-shaped message body inside a canonical commit span', _checks)


# ---------------------------------------------------------------------------
# HEREDOC_OPENER exported group contract
# ---------------------------------------------------------------------------
def opener_groups(c):
    m = HEREDOC_OPENER.search(c)
    return None if m is None else [m.group(1), m.group(2), m.group(3)]


_checks = []
for inp, want in [
    ("cat <<-'EOF'", ['-', "'", 'EOF']),
    ('cat <<"EOF"', ['', '"', 'EOF']),
    ('cat <<EOF', ['', '', 'EOF']),
    ("cat <<'END-X'", ['', "'", 'END-X']),
    ('cat <<\\EOF', ['', '', 'EOF']),
]:
    got = opener_groups(inp)
    _checks.append((got == want, got, want))
check_all('numbers its groups indent-flag, quote-char, marker', _checks)
check_equal('does not match a here-string', opener_groups('git commit -F - <<<Fixup'), None)
check_equal(
    'heredoc_openers ignores comment, quote, and arithmetic <<',
    [m.group(3) for m in heredoc_openers('# <<a\necho "<<b" \'<<c\' $((1<<d))\ncat <<E <<F\n1\nE\n2\nF\n')],
    ['E', 'F'],
)
_m4_raw = 'cat <<done\nx\ndone\ngit commit -m $(cat <<B\nb\nB\n) | tail\nfor i in 1; do :\ndone'
check_equal(
    'heredoc_openers(bodies_stripped=True) does not skip openers across a later line matching an earlier marker (M4)',
    [m.group(3) for m in heredoc_openers(strip_heredoc_bodies(_m4_raw), bodies_stripped=True)],
    ['done', 'B'],
)
_bt_stripped = strip_heredoc_bodies("git push `: <<EOF\nx\nEOF\n` | tail -5")
check_equal(
    'heredoc_openers(bodies_stripped=True, include_spans=True) returns an opener inside a backtick span',
    [m.group(3) for m in heredoc_openers(_bt_stripped, bodies_stripped=True, include_spans=True)],
    ['EOF'],
)
check_equal(
    'heredoc_openers(bodies_stripped=True) omits an opener inside a backtick span by default',
    [m.group(3) for m in heredoc_openers(_bt_stripped, bodies_stripped=True)],
    [],
)


# ---------------------------------------------------------------------------
# substitution_spans_matching with the fixed 'git commit' predicate
# ---------------------------------------------------------------------------
def spans_match_git_commit(c):
    return substitution_spans_matching(c, lambda s: 'git commit' in s.lower())


check_equal(
    'matches a target hidden in a real substitution span',
    spans_match_git_commit('echo "$(git commit -m x)"'),
    True,
)
check_equal(
    'matches a target in a $( ) inside an unquoted-delimiter heredoc body',
    spans_match_git_commit("cat <<E\n'$(git commit -m x)'\nE"),
    True,
)
check_equal(
    'does NOT match a target in an inert heredoc body — heredocs are stripped FIRST',
    spans_match_git_commit(
        "\n".join(["cat <<'EOF' > notes.md", 'we fixed the $(git commit -m x) bypass', 'EOF'])
    ),
    False,
)
check_equal(
    'does NOT match a target that is only quoted prose inside a span — strip_quoted runs',
    spans_match_git_commit('echo "$(gh pr comment --body "git commit early")"'),
    False,
)
check_equal(
    'still matches when a real invocation sits beside quoted prose in the span',
    spans_match_git_commit('echo "$(git commit -m "wip")"'),
    True,
)
check_equal(
    'is span-only: a top-level target with no substitution does not match',
    spans_match_git_commit('git commit -m x'),
    False,
)
check_equal(
    'a target after an unterminated heredoc opener still matches (no truncation bypass)',
    spans_match_git_commit("\n".join(['echo "notes: <<EOF"', 'echo "$(git commit -m x)"'])),
    True,
)
# TASK-614: shell-read and executed-span heredoc bodies are scanned.
check_equal(
    't614: matches a target in subst inside bash <<\'EOF\'',
    spans_match_git_commit("bash <<'EOF'\necho \"$(git commit -m x)\"\nEOF\n"),
    True,
)
check_equal(
    't614: matches a target in subst inside cat <<\'EOF\' | sh',
    spans_match_git_commit("cat <<'EOF' | sh\necho \"$(git commit -m x)\"\nEOF\n"),
    True,
)
check_equal(
    't614: matches a target in subst inside echo "$(bash <<\'EOF\' ...)"',
    spans_match_git_commit('echo "$(bash <<\'EOF\'\ngit commit -m x\nEOF\n)"'),
    True,
)
check_equal(
    't614: matches a target inside eval "$(cat <<\'EOF\' ...)"',
    spans_match_git_commit('eval "$(cat <<\'EOF\'\ngit commit -m x\nEOF\n)"'),
    True,
)
check_equal(
    't614: matches an unquoted subst inside eval "$(cat <<\'EOF\' ...)"',
    spans_match_git_commit('eval "$(cat <<\'EOF\'\necho $(git commit -m x)\nEOF\n)"'),
    True,
)
check_equal(
    't614: data heredoc cat <<\'EOF\' does NOT match',
    spans_match_git_commit("cat <<'EOF'\necho \"$(git commit -m x)\"\nEOF\n"),
    False,
)
check_equal(
    't614: data heredoc echo "$(cat <<\'EOF\' ...)" does NOT match',
    spans_match_git_commit('echo "$(cat <<\'EOF\'\ngit commit -m x\nEOF\n)"'),
    False,
)

# ---------------------------------------------------------------------------
# executed_segments
# ---------------------------------------------------------------------------
_checks = []
for inp, want in [('git status', ['git status']), ('echo "hello"', ['echo S'])]:
    got = executed_segments(inp)
    _checks.append((got == want, got, want))
check_all('returns the quote-stripped command as the first segment', _checks)

for _label, cmd in [
    ('bash -c', 'bash -c "pnpm tracker task create x"'),
    ('sh -c', "sh -c 'pnpm tracker task create x'"),
    ('zsh -c', 'zsh -c "pnpm tracker task create x"'),
    ('eval', 'eval "pnpm tracker task create x"'),
]:
    got = executed_segments(cmd)
    report(
        'unwraps the argument %s executes' % _label,
        'pnpm tracker task create x' in got,
        got,
        "a list containing 'pnpm tracker task create x'",
    )

check_equal(
    'leaves a non-wrapper argument stripped — echo does not execute its argument',
    executed_segments('echo "pnpm tracker task create x"'),
    ['echo S'],
)
check_equal(
    'recognizes a wrapper only at command position',
    executed_segments('echo bash -c "pnpm tracker task create x"'),
    ['echo bash -c S'],
)
got = executed_segments('ls && bash -c "inner cmd"')
report('recognizes a wrapper after a separator', 'inner cmd' in got, got, "a list containing 'inner cmd'")
got = executed_segments('/bin/sh -lc "inner cmd"')
report(
    'tolerates a path-qualified wrapper and a short-option cluster',
    'inner cmd' in got,
    got,
    "a list containing 'inner cmd'",
)
check_equal(
    'resolves escaped quotes so a nested wrapper unwraps to a real command',
    executed_segments('bash -c "bash -c \\"inner cmd\\""'),
    ['bash -c S', 'bash -c S', 'inner cmd'],
)

_cmd = 'deepest cmd'
for _ in range(5):
    _cmd = 'bash -c ' + json.dumps(_cmd)
got = executed_segments(_cmd)
check_all(
    'stops recursing at the depth cap instead of running away',
    [
        (len(got) == 4, got, 'a list of length 4'),
        ('deepest cmd' not in "\n".join(got), got, "no 'deepest cmd' in the joined result"),
    ],
)
check_equal(
    'falls back to the raw text when a quote is unterminated',
    executed_segments('bash -c "unterminated'),
    ['bash -c "unterminated', '"unterminated'],
)
check_equal(
    'yields no wrapper segment when -c has no following word',
    executed_segments('bash -c'),
    ['bash -c'],
)

# ---------------------------------------------------------------------------
# wrapped_command_strings
# ---------------------------------------------------------------------------
for _label, cmd in [
    ('bash -c', 'bash -c "inner cmd"'),
    ('sh -c', "sh -c 'inner cmd'"),
    ('eval', 'eval "inner cmd"'),
]:
    check_equal(
        'returns the unquoted argument of a %s invocation' % _label,
        wrapped_command_strings(cmd),
        ['inner cmd'],
    )
check_equal(
    'recognizes a wrapper only at command position',
    wrapped_command_strings('echo bash -c "inner cmd"'),
    [],
)
check_equal(
    'does not let a leading env-assignment hide the wrapper behind it',
    wrapped_command_strings('FOO=1 bash -c "inner cmd"'),
    ['inner cmd'],
)
check_equal(
    'skips more than one leading assignment before the wrapper',
    wrapped_command_strings('FOO=1 BAR=2 sh -c "inner cmd"'),
    ['inner cmd'],
)
# trap runs its first argument later, as a command (seyag port only).
for _label, cmd, want in [
    ('returns a trap action', 'trap \'rm -rf "$tmp"\' EXIT; tmp=$(mktemp -d)', ['rm -rf "$tmp"']),
    ('returns a trap action after --', "trap -- 'inner cmd' EXIT INT", ['inner cmd']),
    ('reads trap -p as a listing, not an action', 'trap -p EXIT', []),
    ('reads trap -l as a listing, not an action', 'trap -l', []),
    ('returns the - of a trap reset, which runs nothing', 'trap - EXIT', ['-']),
    ('returns the empty action of an ignored signal', "trap '' INT", ['']),
    ('returns no trap action from a bare trap', 'trap', []),
    ('recognizes trap only at command position', "echo trap 'inner cmd' EXIT", []),
    ('returns a trap action behind builtin', "builtin trap 'rm -rf x' EXIT", ['rm -rf x']),
    ('returns an eval string behind builtin', "builtin eval 'rm -rf x'", ['rm -rf x']),
    # watch without -x/--exec joins its args and runs them via sh -c (seyag port only).
    ('returns a quoted watch command', "watch 'rm -rf /home/example/x'", ['rm -rf /home/example/x']),
    ('returns a watch command after -n', "watch -n 5 'find / -name x'", ['find / -name x']),
    ('joins an unquoted watch command', 'watch -n5 rm -rf x', ['rm -rf x']),
    ('reads watch -x as argv, not a string', "watch -x 'rm -rf x'", []),
    ('reads watch --exec as argv, not a string', "watch --exec 'rm -rf x'", []),
    ('reads watch -tx as argv, not a string', "watch -tx 'rm -rf x'", []),
    # wrapper_shapes: shells named by a variable or glob.
    ('returns a $SHELL -c string', "$SHELL -c 'inner cmd'", ['inner cmd']),
    ('returns a ${BASH} -c string', '"${BASH}" -c \'inner cmd\'', ['inner cmd']),
    ('returns a defaulted ${SHELL} -c string', '"${SHELL:-/bin/sh}" -c \'inner cmd\'', ['inner cmd']),
    ('returns a globbed shell -c string', "/bin/ba?h -c 'inner cmd'", ['inner cmd']),
    ('reads a bare * as no shell', "* -c 'inner cmd'", []),
    ('reads [ as no shell', "[ -c 'inner cmd' ]", []),
    ('reads $SHELLX as no shell', "$SHELLX -c 'inner cmd'", []),
    ('returns nothing for a $SHELL script', '$SHELL script.sh -c', []),
    # source and .
    ('returns a sourced here-string', "source /dev/stdin <<< 'inner cmd'", ['inner cmd']),
    ('returns an echo piped into .', "echo -n 'inner cmd' | . /dev/fd/0", ['inner cmd']),
    ('returns a sourced process substitution', ". <(echo 'inner cmd')", ['inner cmd']),
    ('returns a redirected process substitution',
     "source /proc/self/fd/0 < <(printf 'inner cmd')", ['inner cmd']),
    ('returns nothing for a sourced file', 'source ./env.sh', []),
    ('returns nothing for a sourced file given a here-string', "source ./env.sh <<< 'inner cmd'", []),
    ('returns nothing for a sourced file given a substitution', "source ./env.sh <(echo 'inner cmd')", []),
    ('returns nothing for a sourced non-echo substitution', "source <(completion 'inner cmd')", []),
    ('returns nothing for a sourced substitution pipeline', "source <(echo 'inner cmd' | sed s/a/b/)", []),
    ('reads echo piped to a sourced file as data', "echo 'inner cmd' | source ./env.sh", []),
    # flock
    ('returns a flock -c command', "flock /tmp/l -c 'inner cmd'", ['inner cmd']),
    ('returns a flock --command after -w', "flock -w 5 /tmp/l --command 'inner cmd'", ['inner cmd']),
    ('returns a flock --command= value', "flock --timeout=5 /tmp/l --command='inner cmd'", ['inner cmd']),
    ('returns a flock -c after a valued cluster', "flock -xw 5 /tmp/l -c 'inner cmd'", ['inner cmd']),
    ('returns nothing for the -c of the locked program', "flock /tmp/l grep -c 'inner cmd' f", []),
]:
    check_equal('wrapped_command_strings: ' + _label, wrapped_command_strings(cmd), want)
check_equal(
    'simple_commands: a trap action is split as commands',
    simple_commands("trap 'rm -rf x' EXIT"),
    [['trap', 'rm -rf x', 'EXIT'], ['rm', '-rf', 'x']],
)

# ---------------------------------------------------------------------------
# simple_commands — seyag port only (no source-project counterpart): the shared command
# splitter behind cache-rm-redirect, broad-walk-guard and recursive-rm-guard.
# [label, input, expected argv lists]
# ---------------------------------------------------------------------------
SIMPLE_COMMAND_CASES = [
    ('an unquoted newline ends a command', 'cd /tmp\nrm -rf x', [['cd', '/tmp'], ['rm', '-rf', 'x']]),
    (
        'every chain operator ends a command',
        'a 1; b 2 && c 3 || d 4 | e 5 & f 6',
        [['a', '1'], ['b', '2'], ['c', '3'], ['d', '4'], ['e', '5'], ['f', '6']],
    ),
    ('a subshell paren ends a command', '(cd x && rm -r y)', [['cd', 'x'], ['rm', '-r', 'y']]),
    ('a newline inside quotes does not end a command', 'echo "a\nb" c', [['echo', 'a\nb', 'c']]),
    ('a backslash-newline continues the same command', 'rm -rf \\\nx', [['rm', '-rf', 'x']]),
    ('quotes are removed from word values', 'rm -rf "my dir"', [['rm', '-rf', 'my dir']]),
    (
        'leading reserved words are dropped',
        'if [ -d x ]; then rm -rf x; fi',
        [['[', '-d', 'x', ']'], ['rm', '-rf', 'x'], ['fi']],
    ),
    (
        'a heredoc body fed to cat is data',
        "cat > f <<'EOF'\nrm -rf x\nEOF\nls",
        [['cat', '>', 'f', '<<EOF'], ['ls']],
    ),
    (
        'a heredoc body piped to bash is commands',
        "cat <<'EOF' | bash\nrm -rf x\nEOF",
        [['cat', '<<EOF'], ['bash'], ['rm', '-rf', 'x'], ['EOF']],
    ),
    (
        'a heredoc body redirected into sh is commands',
        "sh <<'EOF'\nrm -rf x\nEOF",
        [['sh', '<<EOF'], ['rm', '-rf', 'x'], ['EOF']],
    ),
    (
        'a heredoc fed to a bash SCRIPT is that script\'s stdin, not commands',
        "bash run.sh <<'EOF'\nrm -rf x\nEOF",
        [['bash', 'run.sh', '<<EOF']],
    ),
    (
        'a bash --rcfile value is not the script: the heredoc body is commands',
        "bash --rcfile /dev/null <<'EOF'\nrm -rf x\nEOF",
        [['bash', '--rcfile', '/dev/null', '<<EOF'], ['rm', '-rf', 'x'], ['EOF']],
    ),
    (
        'a bash --init-file value is not the script: the heredoc body is commands',
        "bash --init-file /dev/null <<'EOF'\nrm -rf x\nEOF",
        [['bash', '--init-file', '/dev/null', '<<EOF'], ['rm', '-rf', 'x'], ['EOF']],
    ),
    (
        'bash --rcfile with a script operand still feeds the heredoc to that script',
        "bash --rcfile rc.sh run.sh <<'EOF'\nrm -rf x\nEOF",
        [['bash', '--rcfile', 'rc.sh', 'run.sh', '<<EOF']],
    ),
    (
        'a bash -c string is split as commands',
        "bash -c 'cd /tmp; rm -rf x'",
        [['bash', '-c', 'cd /tmp; rm -rf x'], ['cd', '/tmp'], ['rm', '-rf', 'x']],
    ),
    ('a quoted command is an argument, not a command', 'echo "rm -rf x"', [['echo', 'rm -rf x']]),
    ('an unterminated quote ends the scan where it opens', 'ls\nrm -rf "x', [['ls'], ['rm', '-rf', '"x']]),
]
SIMPLE_COMMAND_CASES += [
    ('a # starting a word begins a comment', "# it's fine\nrm -rf x", [['rm', '-rf', 'x']]),
    ('a comment after a command', "echo hi # don't\nrm -rf x", [['echo', 'hi'], ['rm', '-rf', 'x']]),
    ('a # mid-word or in $# is not a comment', 'echo a#b $# c', [['echo', 'a#b', '$#', 'c']]),
    ('a quoted # is not a comment', 'echo "#x" y', [['echo', '#x', 'y']]),
    ("$'…' is decoded", "rm $'-rf' $'a\\tb' $'it\\'s'", [['rm', '-rf', 'a\tb', "it's"]]),
    ("an escaped quote in $'…' does not end the string for a later span", "echo $'a \\'b'; echo \"$(rm -rf X)\"; echo 'x'",
     [['echo', "a 'b"], ['echo', '$(rm -rf X)'], ['echo', 'x'], ['rm', '-rf', 'X']]),
    ("$$ before a quote is the PID, not an ANSI-C string", "echo $$'a\\'; rm -rf X; echo 'x'",
     [['echo', '$$a\\'], ['rm', '-rf', 'X'], ['echo', 'x']]),
    ('a $( ) in an unquoted-delimiter heredoc body runs as a command', "cat <<E\n'$(rm -rf X)'\nE",
     [['cat', '<<E'], ['rm', '-rf', 'X']]),
    ('a quoted paren inside $( ) in an unquoted-delimiter heredoc body', "cat <<E\n$(echo ')'; rm -rf X)\nE",
     [['cat', '<<E'], ['echo', ')'], ['rm', '-rf', 'X']]),
    ('a nested $(( )) in an unquoted-delimiter heredoc body', "cat <<E\n$((1+$(rm -rf X)))\nE",
     [['cat', '<<E'], ['rm', '-rf', 'X']]),
    ('$"…" is a double-quoted string', 'rm $"-rf" x', [['rm', '-rf', 'x']]),
    ('the & of a redirection is not a separator', 'rm -rf 2>&1 x &>/dev/null y',
     [['rm', '-rf', '2>&1', 'x', '&>/dev/null', 'y']]),
    ('a background & still ends a command', 'sleep 1 & rm -rf x', [['sleep', '1'], ['rm', '-rf', 'x']]),
    ('a wrapper behind a runner', "sudo bash -c 'rm -rf x'",
     [['sudo', 'bash', '-c', 'rm -rf x'], ['rm', '-rf', 'x']]),
    ('eval joins its arguments', 'eval rm -rf x', [['eval', 'rm', '-rf', 'x'], ['rm', '-rf', 'x']]),
    ('a here-string fed to a shell', 'bash <<< "rm -rf x"',
     [['bash', '<<<', 'rm -rf x'], ['rm', '-rf', 'x']]),
    ('echo piped into a shell', 'echo "rm -rf x" | bash',
     [['echo', 'rm -rf x'], ['bash'], ['rm', '-rf', 'x']]),
    ('echo into a shell running a script is data', 'echo "rm -rf x" | bash run.sh',
     [['echo', 'rm -rf x'], ['bash', 'run.sh']]),
    ('text glued after $(…) is not a new command', 'ls /proc/$(pgrep x)/fd | tail',
     [['ls', '/proc/$'], ['pgrep', 'x'], ['$(…)', '/fd'], ['tail']]),
    ('a subshell paren is still a boundary', '(cd x) && fd y', [['cd', 'x'], ['fd', 'y']]),
    ('a quoted watch command is split as commands', "watch -n 5 'rm -rf x'",
     [['watch', '-n', '5', 'rm -rf x'], ['rm', '-rf', 'x']]),
    ('watch -n 5 ls stays one command', "watch -n 5 'ls -la'",
     [['watch', '-n', '5', 'ls -la'], ['ls', '-la']]),
    ('after $(…), # is literal and does not swallow the next command',
     'echo $(echo A)#; echo B',
     [['echo', '$'], ['echo', 'A'], ['$(…)', '#'], ['echo', 'B']]),
    ('after <(…), # is literal and does not swallow the next command',
     'cat <(echo A)#; echo B',
     [['cat', '<'], ['echo', 'A'], ['#'], ['echo', 'B']]),
    ('after (…), # starts a comment to end of line',
     '(echo A)#; echo B',
     [['echo', 'A']]),
    ('inside ${…}, # does not start a comment',
     'echo ${x:- #}; echo B',
     [['echo', '${x:-', '#}'], ['echo', 'B']]),
    ('inside ${#var}, # does not start a comment',
     'echo ${#var}; echo B',
     [['echo', '${#var}'], ['echo', 'B']]),
    ('a comment inside backticks ends at the closing backtick',
     'echo `echo A #`; echo B',
     [['echo', '`echo', 'A', '`'], ['echo', 'B'], ['echo', 'A']]),
    ('a comment inside $(…) ends at the newline',
     'echo $(echo A # c\n); echo B',
     [['echo', '$'], ['echo', 'A'], ['echo', 'B']]),
    ('arithmetic $((1<<2)) shift and base # literal do not swallow following commands',
     'echo $((1<<2)); echo $((2#101)); echo B',
     [['echo', '$'], ['1<<2'], ['echo', '$'], ['2#101'], ['echo', 'B']]),
    ('two heredoc openers on one line consume both bodies then see the next command',
     'cat <<A <<B\na\nA\nb\nB\necho C',
     [['cat', '<<A', '<<B'], ['echo', 'C']]),
    ('quoted <<x does not consume following commands',
     'echo "a <<x"\necho B\nx',
     [['echo', 'a <<x'], ['echo', 'B'], ['x']]),
    ('single-quoted arg before real <<x opener keeps command after body',
     "echo 'a' <<x\nbody\nx\necho B",
     [['echo', 'a', '<<x'], ['echo', 'B']]),
    ('comment-hidden <<x does not consume following commands',
     '# <<x\nenv\nx',
     [['env'], ['x']]),
    ('H1: stray quote inside "$(cat <<EOF …)" body does not hide following command',
     "git commit -m \"$(cat <<'EOF'\nSupport 27\" monitors\nEOF\n)\"\nenv",
     [['git', 'commit', '-m', "$(cat <<'EOF'\n\n)"], ['env'], ['cat', '<<EOF']]),
    ('H2a: after ((…)), # starts a comment so an apostrophe cannot hide the next command',
     "((1))# it's\nenv",
     [['1'], ['env']]),
    ("H2b: after a case pattern's ), # starts a comment",
     "case x in *)# it's\nenv;; esac",
     [['case', 'x', 'in', '*'], ['env'], ['esac']]),
    ('H3: an escaped backtick inside a backtick comment does not end the backtick span',
     'echo `#\\``#; env',
     [['echo', '``#'], ['env']]),
    ('M1: heredoc opener inside $(…) inside ${…} strips its body so quotes inside do not hide following commands',
     "echo ${x:-$(cat <<A\nit's\nA\n)}\nenv",
     [['echo', '${x:-$'], ['cat', '<<A'], ['$(…)', '}'], ['env']]),
    ('M2: heredoc opener inside backticks does not consume lines after the outer heredoc',
     'cat <<A `: <<B`\na\nA\nenv\nB',
     [['cat', '<<A', '`:', '<<B`'], ['env'], ['B'], [':', '<<B']]),
    ('M3: closing ) inside <(…) does not insert a placeholder before the command word',
     'cat <(case x in *)rm -rf x;; esac)',
     [['cat', '<'], ['case', 'x', 'in', '*'], ['rm', '-rf', 'x'], ['esac']]),
    ('$${ does not open a ${…} parameter expansion',
     "echo $${; # it's\nenv",
     [['echo', '$${'], ['env']]),
    ('partially quoted <<E"OF" delimiter strips body so stray quote inside does not hide next command',
     'cat <<E"OF"\nit\'s\nEOF\nenv',
     [['cat', '<<EOF'], ['env']]),
    ('space-indented line does not terminate <<-EOF early',
     "cat <<-EOF\n  EOF\nit's\nEOF\nenv",
     [['cat', '<<-EOF'], ['env']]),
    ('terminator line with trailing space does not terminate <<EOF early',
     "cat <<EOF\nEOF \nit's\nEOF\nenv",
     [['cat', '<<EOF'], ['env']]),
    ('unterminated quote rewinds and exposes later commands',
     "echo it's\nenv",
     [['echo', "it's"], ['env']]),
]
for label, inp, want in SIMPLE_COMMAND_CASES:
    check_equal('simple_commands: ' + label, simple_commands(inp), want)

check_equal(
    'command_pipelines: pipes group, list operators split',
    command_pipelines('a | b |& c && d || e; f'),
    [[['a'], ['b'], ['c']], [['d']], [['e']], [['f']]],
)

# With a stdin shell present the raw text is tokenized: a quote inside one
# heredoc body must not pair with a quote outside it (TASK-152).
_MERGE = "gh pr merge 2002 -t 'title'"
_MERGE_ARGV = ['gh', 'pr', 'merge', '2002', '-t', 'title']
_DOC = "cat <<'DOC' >/dev/null\nit's data\nDOC\n"
_NESTED = "bash <<'EOF'\n" + _DOC + _MERGE + "\nEOF\n"
for _label, _inp, _want in (
    ('a data apostrophe nested in a shell body does not swallow the next command',
     _NESTED, _MERGE_ARGV),
    ('a data apostrophe before a shell body does not swallow its commands',
     _DOC + "bash <<'EOF'\n" + _MERGE + "\necho 'x'\nEOF\n", _MERGE_ARGV),
    ('a data apostrophe does not swallow a following rm',
     "bash <<'EOF'\n" + _DOC + "rm -rf /x/y 'z'\nEOF\n", ['rm', '-rf', '/x/y', 'z']),
    ('an apostrophe in a comment leaves a healthy body quoted',
     "bash <<'EOF'\n# it's ready\necho 'a; b'\nEOF\n", ['echo', 'a; b']),
    ('a stray quote leaves the lines before it quoted as written',
     "bash <<'EOF'\nbash -c 'rm -rf x'\necho it's\nEOF\n", ['rm', '-rf', 'x']),
    ('a heredoc piped into bash stays seen',
     "cat <<'EOF' | bash\n" + _MERGE + "\nEOF\n", _MERGE_ARGV),
    ('a heredoc written to a file that bash reads stays seen',
     "cat <<'EOF' >f.sh\n" + _MERGE + "\nEOF\nbash <f.sh\nbash <<'X'\ntrue\nX\n", _MERGE_ARGV),
):
    _flat = [a for p in command_pipelines(_inp) for a in p]
    report('command_pipelines: ' + _label, _want in _flat, _flat, _want)
_flat = [a for p in _command_pipelines(_NESTED, MAX_WRAPPER_DEPTH) for a in p]
report('_command_pipelines at the depth bound: a data apostrophe does not swallow the next command',
       _MERGE_ARGV in _flat, _flat, _MERGE_ARGV)

# The span readers see the same bodies-kept text as the tokenizer (TASK-152).
_SUB_ARGV = ['gh', 'pr', 'merge', '2002']
for _label, _doc, _line in (
    ('a backtick span after a data apostrophe', _DOC, 'x=`gh pr merge 2002`'),
    ('a quoted $( ) after a data apostrophe', _DOC, 'echo "$(gh pr merge 2002)"'),
    ('a quoted $( ) after an unbalanced double quote in a data body',
     "cat <<'DOC' >/dev/null\nsay \"it data\nDOC\n", 'echo "$(gh pr merge 2002)"'),
    ('a backtick span after an unquoted-delimiter data body',
     "cat <<DOC >/dev/null\nit's data\nDOC\n", 'x=`gh pr merge 2002`'),
):
    _inp = "bash <<'EOF'\n" + _doc + _line + "\necho 'y'\nEOF\n"
    _flat = [a for p in command_pipelines(_inp) for a in p]
    report('command_pipelines: ' + _label + ' is seen', _SUB_ARGV in _flat, _flat, _SUB_ARGV)

# neutralize_unbalanced_bodies — direct
_RAW = "cat <<'A'\necho 'ok'\nit's \"x\"\nA\necho 'z'\n"
check_equal(
    "neutralize_unbalanced_bodies: quotes go from the open line on; earlier lines, "
    "the terminator and the text outside stay",
    neutralize_unbalanced_bodies(_RAW),
    "cat <<'A'\necho 'ok'\nit_s _x_\nA\necho 'z'\n",
)
check_equal(
    "neutralize_unbalanced_bodies: a terminator that holds a quote is left as written",
    neutralize_unbalanced_bodies("cat <<E\\'\nit's\nE'\necho z\n"),
    "cat <<E\\'\nit_s\nE'\necho z\n",
)
check_equal("neutralize_unbalanced_bodies: the length is unchanged",
            len(neutralize_unbalanced_bodies(_RAW)), len(_RAW))
check_equal("neutralize_unbalanced_bodies: past MAX_WRAPPER_DEPTH the level is unchanged",
            neutralize_unbalanced_bodies(_RAW, MAX_WRAPPER_DEPTH), _RAW)

# Per-opener heredoc attribution (TASK-544): an unrelated stdin shell must not
# turn a data heredoc into commands, while shell-fed shapes stay visible.
_NOTES_RM = "cat > notes.md <<'EOF'\nrm -rf /tmp/foo\nEOF\n"
_flat = [a for p in command_pipelines(_NOTES_RM + "echo hi | bash\n") for a in p]
report("command_pipelines: notes heredoc + unrelated echo|bash drops notes body",
       ['rm', '-rf', '/tmp/foo'] not in _flat, _flat, "no rm -rf /tmp/foo")
_st, _dropped = heredoc_scan_text(_NOTES_RM + "echo hi | bash\n")
report("heredoc_scan_text: notes heredoc + unrelated echo|bash drops notes body",
       "rm -rf /tmp/foo" not in _st and _dropped is True, (_st, _dropped), "dropped")
_flat = [a for p in command_pipelines(_NOTES_RM + "bash <<'RUN'\nrm -rf /tmp/bar\nRUN\n") for a in p]
report("command_pipelines: notes heredoc dropped, shell-fed RUN heredoc kept",
       ['rm', '-rf', '/tmp/foo'] not in _flat and ['rm', '-rf', '/tmp/bar'] in _flat,
       _flat, "bar kept, foo dropped")
_flat = [a for p in command_pipelines("cat <<'A' >notes.md; bash <<'B'\nrm -rf /tmp/a\nA\nrm -rf /tmp/b\nB\n") for a in p]
report("command_pipelines: same-line cat>notes; bash<<B keeps B and drops A",
       ['rm', '-rf', '/tmp/a'] not in _flat and ['rm', '-rf', '/tmp/b'] in _flat,
       _flat, "b kept, a dropped")
for _label, _inp, _want in (
    ("piped compound { cat <<'EOF'; } | bash keeps body",
     "{ cat <<'EOF'; } | bash\nrm -rf /tmp/foo\nEOF\n", ['rm', '-rf', '/tmp/foo']),
    ("piped subshell (cat <<'EOF') | sh keeps body",
     "(cat <<'EOF') | sh\nrm -rf /tmp/foo\nEOF\n", ['rm', '-rf', '/tmp/foo']),
    ("proc subst bash < <(cat <<'EOF') keeps body",
     "bash < <(cat <<'EOF'\nrm -rf /tmp/foo\nEOF\n)\n", ['rm', '-rf', '/tmp/foo']),
    ("proc subst source <(cat <<'EOF') keeps body",
     "source <(cat <<'EOF'\nrm -rf /tmp/foo\nEOF\n)\n", ['rm', '-rf', '/tmp/foo']),
    ("compound brace trailing heredoc { bash; } <<'EOF' keeps body",
     "{ bash; } <<'EOF'\nrm -rf /tmp/foo\nEOF\n", ['rm', '-rf', '/tmp/foo']),
    ("subshell trailing heredoc (bash) <<'EOF' keeps body",
     "(bash) <<'EOF'\nrm -rf /tmp/foo\nEOF\n", ['rm', '-rf', '/tmp/foo']),
    ("if trailing heredoc if true; then bash; fi <<'EOF' keeps body",
     "if true; then bash; fi <<'EOF'\nrm -rf /tmp/foo\nEOF\n", ['rm', '-rf', '/tmp/foo']),
    ("file-redirected heredoc into bash <f.sh keeps body",
     "cat <<'EOF' >f.sh\nrm -rf /tmp/foo\nEOF\nbash <f.sh\n", ['rm', '-rf', '/tmp/foo']),
):
    _flat = [a for p in command_pipelines(_inp) for a in p]
    report("command_pipelines: " + _label, _want in _flat, _flat, _want)
_flat = [a for p in command_pipelines("cat <<'EOF' >notes.md\nrm -rf /tmp/foo\nEOF\nbash <other.sh\n") for a in p]
report("command_pipelines: heredoc >notes.md + bash <other.sh drops notes body",
       ['rm', '-rf', '/tmp/foo'] not in _flat, _flat, "no rm -rf /tmp/foo")
_flat = [a for p in command_pipelines("{ cat <<'EOF' > notes.md; }; echo hi | bash\nrm -rf /tmp/foo\nEOF\n") for a in p]
report("command_pipelines: brace notes heredoc + unrelated echo|bash drops notes body",
       ['rm', '-rf', '/tmp/foo'] not in _flat, _flat, "no rm -rf /tmp/foo")

# Round-2 attribution checks (TASK-544 M1, M2, M3, L6).
_shared_eof = (
    "cat > notes.md <<'EOF'\nrm -rf /tmp/notes\nEOF\n"
    "bash <<'EOF'\necho \"$(rm -rf /tmp/real)\"\nEOF\n"
)
_st, _dropped = heredoc_scan_text(_shared_eof)
report("heredoc_scan_text: shared EOF keeps first terminator so second body survives",
       _dropped is False and "rm -rf /tmp/real" in _st and "rm -rf /tmp/notes" not in _st
       and "EOF\nbash <<'EOF'" in _st,
       _st, "notes dropped, EOF terminator kept, bash <<'EOF' body intact")
_flat = [a for p in command_pipelines(_shared_eof) for a in p]
report("command_pipelines: shared EOF drops notes and keeps shell-fed body",
       ['rm', '-rf', '/tmp/notes'] not in _flat and ['rm', '-rf', '/tmp/real'] in _flat,
       _flat, "real kept, notes dropped")
from shell_quotes import substitution_spans_matching
report("substitution_spans_matching: shared EOF matches real and not notes",
       substitution_spans_matching(_shared_eof, lambda s: "rm -rf /tmp/real" in s)
       and not substitution_spans_matching(_shared_eof, lambda s: "rm -rf /tmp/notes" in s),
       _shared_eof, "real matched, notes not matched")
for _label, _inp, _want, _keep in (
    ("M2 cat /tmp/s.sh | bash keeps body",
     "cat <<'EOF' > /tmp/s.sh\nrm -rf /tmp/foo\nEOF\ncat /tmp/s.sh | bash\n",
     ['rm', '-rf', '/tmp/foo'], True),
    ("M2 cat /tmp/s.sh | tee /dev/null | sh -s keeps body",
     "cat <<'EOF' > /tmp/s.sh\nrm -rf /tmp/foo\nEOF\ncat /tmp/s.sh | tee /dev/null | sh -s\n",
     ['rm', '-rf', '/tmp/foo'], True),
    ("M2 < /tmp/s.sh bash keeps body",
     "cat <<'EOF' > /tmp/s.sh\nrm -rf /tmp/foo\nEOF\n< /tmp/s.sh bash\n",
     ['rm', '-rf', '/tmp/foo'], True),
    ("M2 cat /tmp/other.sh | bash drops notes body",
     "cat <<'EOF' > /tmp/notes.md\nrm -rf /tmp/foo\nEOF\ncat /tmp/other.sh | bash\n",
     ['rm', '-rf', '/tmp/foo'], False),
    ("M3 diff <(...) bash drops body",
     "diff <(cat <<'EOF'\nrm -rf /tmp/foo\nEOF\n) bash\n",
     ['rm', '-rf', '/tmp/foo'], False),
    ("M3 tee 2>/dev/null /tmp/s.sh keeps body",
     "cat <<'EOF' | tee 2>/dev/null /tmp/s.sh\nrm -rf /tmp/foo\nEOF\nbash </tmp/s.sh\n",
     ['rm', '-rf', '/tmp/foo'], True),
    ("M3 cat>/tmp/s.sh mid-word redirect keeps body",
     "cat <<'EOF' | cat>/tmp/s.sh\nrm -rf /tmp/foo\nEOF\nbash </tmp/s.sh\n",
     ['rm', '-rf', '/tmp/foo'], True),
    ("L6 env source <(cat <<'EOF') keeps body",
     "env source <(cat <<'EOF'\nrm -rf /tmp/foo\nEOF\n)\n",
     ['rm', '-rf', '/tmp/foo'], True),
):
    _flat = [a for p in command_pipelines(_inp) for a in p]
    report("command_pipelines: " + _label, (_want in _flat) is _keep, _flat, f"keep={_keep} {_want}")

# M3 parity check: _tokenize_with_spans tokens match shell_quotes._tokens once
# `$(` and `<(` compound ops are split back into their two chars.
from open_quote import _tokenize_with_spans
from shell_quotes import _tokens as _sq_tokens
for _p_inp in (
    "echo $(ls)",
    "diff <(cat a) b",
    "a | b && c",
    "{ x; } | y",
    "echo hi 2>/dev/null",
):
    _got = []
    for _k, _v, _s, _e in _tokenize_with_spans(_p_inp):
        if _k == "op" and _v in ("$(", "<("):
            _got.append(_v[0])
            _got.append("(")
        else:
            _got.append(_v)
    _want_t = _sq_tokens(_p_inp)
    check_equal("tokenize_with_spans parity: " + _p_inp, _got, _want_t)

# Round-3 attribution checks (TASK-544 M1, L1): $(...) inside a downstream stage
# and pipeline-grouping parity against shell_quotes._pipelines_context.
for _label, _inp, _want, _keep in (
    ("R3 M1 cat | sudo -u $(whoami) bash keeps body",
     "cat <<'EOF' | sudo -u \"$(whoami)\" bash\nrm -rf /tmp/foo\nEOF\n",
     ['rm', '-rf', '/tmp/foo'], True),
    ("R3 M1 cat | env X=$(pwd) quoted sh keeps body",
     "cat <<'EOF' | env X=\"$(pwd)\" sh\nrm -rf /tmp/foo\nEOF\n",
     ['rm', '-rf', '/tmp/foo'], True),
    ("R3 M1 cat | env X=$(pwd) unquoted sh keeps body",
     "cat <<'EOF' | env X=$(pwd) sh\nrm -rf /tmp/foo\nEOF\n",
     ['rm', '-rf', '/tmp/foo'], True),
    ("R3 M1 cat | timeout $(cfg) bash keeps body",
     "cat <<'EOF' | timeout \"$(cfg)\" bash\nrm -rf /tmp/foo\nEOF\n",
     ['rm', '-rf', '/tmp/foo'], True),
    ("R3 M1 sudo -u $(whoami) bash <<'EOF' keeps body",
     "sudo -u \"$(whoami)\" bash <<'EOF'\nrm -rf /tmp/foo\nEOF\n",
     ['rm', '-rf', '/tmp/foo'], True),
    ("R3 M1 echo $(cat <<'EOF') | bash keeps body",
     "echo \"$(cat <<'EOF'\nrm -rf /tmp/foo\nEOF\n)\" | bash\n",
     ['rm', '-rf', '/tmp/foo'], True),
    ("R3 M1 git commit -m $(cat <<'EOF'); echo hi | bash drops body",
     "git commit -m \"$(cat <<'EOF'\nrm -rf /tmp/foo\nEOF\n)\"; echo hi | bash\n",
     ['rm', '-rf', '/tmp/foo'], False),
    ("R3 L1 X=$(pwd) cat <<'EOF' | grep x; echo hi | bash drops body",
     "X=$(pwd) cat <<'EOF' | grep x; echo hi | bash\nrm -rf /tmp/foo\nEOF\n",
     ['rm', '-rf', '/tmp/foo'], False),
):
    _flat = [a for p in command_pipelines(_inp) for a in p]
    report("command_pipelines: " + _label, (_want in _flat) is _keep, _flat, f"keep={_keep} {_want}")

import re as _re
from open_quote import _group_pipelines as _oq_group_pipelines
from shell_quotes import _pipelines_context as _sq_pipes_ctx
def _norm_subst(arg):
    return _re.sub(r"\$\([^)]*\)", "$(…)", arg)
for _gp_inp in (
    "a | b && c",
    "{ x; } | y",
    "echo hi 2>/dev/null",
    "cat <<'EOF' | sudo -u \"$(whoami)\" bash",
    "cat <<'EOF' | env X=\"$(pwd)\" sh",
    "cat <<'EOF' | timeout \"$(cfg)\" bash",
):
    _pipes, _pe, _psc, _sc = _oq_group_pipelines(_gp_inp)
    _child_ids = {c for cs in _psc.values() for c in cs} | {c for ps in _sc.values() for _, c in ps}
    _got_gp = [[[ _norm_subst(w) for w in st["argv"] ] for st in p] for i, p in enumerate(_pipes) if i not in _child_ids]
    _want_gp = [[[ _norm_subst(w) for w in argv ] for argv, _ in p] for p in _sq_pipes_ctx(_sq_tokens(_gp_inp, with_context=True))]
    check_equal("group_pipelines parity: " + _gp_inp, _got_gp, _want_gp)
for _single_inp, _expect in (
    ("cat <<'EOF' | env X=$(pwd) sh", [[['cat', '<<EOF'], ['env', 'X=$(…)', 'sh']]]),
    ("X=$(pwd) cat <<'EOF' | grep x", [[['X=$(…)', 'cat', '<<EOF'], ['grep', 'x']]]),
):
    _pipes, _pe, _psc, _sc = _oq_group_pipelines(_single_inp)
    _child_ids = {c for cs in _psc.values() for c in cs} | {c for ps in _sc.values() for _, c in ps}
    _got_gp = [[st["argv"] for st in p] for i, p in enumerate(_pipes) if i not in _child_ids]
    check_equal("group_pipelines single-stage: " + _single_inp, _got_gp, _expect)

# TASK-544 wrappers: su, sg, runuser, script, find -exec <shell> -c.
for _label, _inp, _want in (
    ("su -c", "su -c 'rm -rf /x'", ['rm -rf /x']),
    ("su root -c", "su root -c 'rm -rf /x'", ['rm -rf /x']),
    ("su - root -lc", "su - root -lc 'rm -rf /x'", ['rm -rf /x']),
    ("su --command=", "su --command='rm -rf /x'", ['rm -rf /x']),
    ("su --session-command=", "su --session-command='rm -rf /x'", ['rm -rf /x']),
    ("sg docker -c", "sg docker -c 'rm -rf /x'", ['rm -rf /x']),
    ("sg - docker -c", "sg - docker -c 'rm -rf /x'", ['rm -rf /x']),
    ("sg scan (ast-grep negative)", "sg scan foo", []),
    ("runuser -c", "runuser -c 'rm -rf /x'", ['rm -rf /x']),
    ("runuser -l alice -c", "runuser -l alice -c 'rm -rf /x'", ['rm -rf /x']),
    ("runuser -u alice -c", "runuser -u alice -c 'rm -rf /x'", ['rm -rf /x']),
    ("script -q -c", "script -q -c 'rm -rf /x' /dev/null", ['rm -rf /x']),
    ("script -qfec", "script -qfec 'rm -rf /x' /dev/null", ['rm -rf /x']),
    ("script --command=", "script --command='rm -rf /x' /dev/null", ['rm -rf /x']),
    ("script /dev/null -c", "script /dev/null -c 'rm -rf /x'", ['rm -rf /x']),
    ("find -exec bash -c", r"find . -exec bash -c 'rm -rf /x' _ {} \;", ['rm -rf /x']),
    ("find -execdir sh -c", r"find . -execdir sh -c 'rm -rf {}' +", ['rm -rf {}']),
    ("find -ok env zsh -lc", r"find . -ok env zsh -lc 'rm -rf /x' \;", ['rm -rf /x']),
    ("find -name -exec (negative)", "find . -name -exec -print", []),
    ("find -exec rm (not wrapped)", r"find . -exec rm -rf {} +", []),
):
    check_equal("wrapped_command_strings: " + _label, wrapped_command_strings(_inp), _want)

# unwrap_runners — [label, argv, expected argv, expected info subset]
UNWRAP_CASES = [
    ('runuser -u alice --', ['runuser', '-u', 'alice', '--', 'rm', '-rf', '/x'], ['rm', '-rf', '/x'],
     {'runners': ['runuser']}),
    ('runuser -u alice without --', ['runuser', '-u', 'alice', 'rm', '-rf', '/x'], ['rm', '-rf', '/x'],
     {'runners': ['runuser']}),
    ('assignments and sudo with a value', ['FOO=1', 'sudo', '-u', 'root', 'rm', 'x'], ['rm', 'x'], {}),
    ('timeout duration', ['timeout', '-s', 'KILL', '60', 'rm', 'x'], ['rm', 'x'], {}),
    ('nice -n value', ['nice', '-n', '5', 'rm', 'x'], ['rm', 'x'], {}),
    ('xargs short value', ['xargs', '-n', '1', 'rm', '-rf'], ['rm', '-rf'], {'stdin': True, 'fanout': True}),
    ('xargs long value', ['xargs', '--max-args', '1', 'rm'], ['rm'], {'stdin': True}),
    ('xargs unknown long option consumes a value', ['xargs', '--future', 'v', 'rm'], ['rm'], {}),
    ('xargs known no-value long option', ['xargs', '--null', 'rm'], ['rm'], {}),
    ('xargs -a is an arg file', ['xargs', '-a', 'list', 'rm'], ['rm'], {'arg_file': True}),
    ('env -C changes directory', ['env', '-C', '/x', 'rm', 'y'], ['rm', 'y'], {'chdir': True}),
    ('env -C captures its directory', ['env', '-C', '/x', 'rm', 'y'], ['rm', 'y'],
     {'chdir': True, 'chdir_dir': '/x'}),
    ('env --chdir= captures its directory', ['env', '--chdir=/x', 'rm', 'y'], ['rm', 'y'],
     {'chdir': True, 'chdir_dir': '/x'}),
    ('env -CDIR glued captures its directory', ['env', '-C/x', 'rm', 'y'], ['rm', 'y'],
     {'chdir': True, 'chdir_dir': '/x'}),
    ('sudo -D captures its directory', ['sudo', '-D', '/x', 'rm', 'y'], ['rm', 'y'],
     {'chdir': True, 'chdir_dir': '/x'}),
    ('sudo --chdir= changes directory', ['sudo', '--chdir=/x', 'rm', 'y'], ['rm', 'y'], {'chdir': True}),
    ('env -S splits its string', ['env', '-S', 'rm -rf x'], ['rm', '-rf', 'x'], {}),
    ('stdbuf value', ['stdbuf', '-o', 'L', 'rm', 'x'], ['rm', 'x'], {}),
    ('setsid and coproc', ['setsid', 'coproc', 'rm', 'x'], ['rm', 'x'], {}),
    ('distrobox enter NAME --', ['distrobox', 'enter', 'tools', '--', 'rm', 'x'], ['rm', 'x'], {}),
    ('parallel inputs after :::', ['parallel', '-j', '4', 'rm', ':::', 'a', 'b'], ['rm', 'a', 'b'],
     {'stdin': False, 'fanout': True}),
    ('watch -n value', ['watch', '-n', '5', '-d', 'rm', 'x'], ['rm', 'x'], {}),
    ('watch --interval value', ['watch', '--interval', '5', 'rm', 'x'], ['rm', 'x'], {}),
    ('watch -q value', ['watch', '-q', '3', 'rm', 'x'], ['rm', 'x'], {}),
    ('watch --equexit value', ['watch', '--equexit', '3', 'rm', 'x'], ['rm', 'x'], {}),
    ('watch without -x joins a string', ['watch', '-n5', 'rm', 'x'], ['rm', 'x'], {'watch_exec': False}),
    ('watch -x runs argv', ['watch', '-x', 'rm', 'x'], ['rm', 'x'], {'watch_exec': True}),
    ('watch --exec runs argv', ['watch', '--exec', 'rm', 'x'], ['rm', 'x'], {'watch_exec': True}),
    ('builtin prefix', ['builtin', 'eval', 'rm -rf x'], ['eval', 'rm -rf x'], {'runners': ['builtin']}),
    ('pkexec --user value', ['pkexec', '--user', 'root', 'rm', 'x'], ['rm', 'x'], {}),
    ('unbuffer flag', ['unbuffer', '-p', 'rm', 'x'], ['rm', 'x'], {}),
    ('not a runner', ['git', 'rm', '-r', 'x'], ['git', 'rm', '-r', 'x'], {}),
]
for label, argv, want_argv, want_info in UNWRAP_CASES:
    got_argv, info = unwrap_runners(argv)
    got_info = {k: info[k] for k in want_info}
    check_equal('unwrap_runners: ' + label, (got_argv, got_info), (want_argv, want_info))

check_equal(
    'strip_redirections drops operators, their targets and glued forms',
    strip_redirections(['-rf', '2>&1', 'a', '>', 'log', '&>/dev/null', 'b', '<<<', 'x']),
    ['-rf', 'a', 'b'],
)

# ---------------------------------------------------------------------------
# strip_quoted_indexed — [label, input, expected (view, values) or None]
# The library returns a tuple; the TS compares against a JSON array, so the
# expected value here is the tuple form of the same pair.
# ---------------------------------------------------------------------------
INDEXED_CASES = [
    (
        'a double-quoted span becomes one placeholder carrying its value',
        'git commit -m "hello"',
        ('git commit -m ' + QUOTED_SPAN, ['hello']),
    ),
    (
        'a single-quoted span becomes one placeholder carrying its value',
        "git commit -m 'hello'",
        ('git commit -m ' + QUOTED_SPAN, ['hello']),
    ),
    (
        'two spans resolve to values in TEXT order',
        'echo "a" "b"',
        ('echo ' + QUOTED_SPAN + ' ' + QUOTED_SPAN, ['a', 'b']),
    ),
    (
        'a backslash-escaped space outside quotes becomes ESCAPED_BLANK',
        'git\\ commit',
        ('git' + ESCAPED_BLANK + 'commit', []),
    ),
    (
        'an escaped pipe outside quotes is still Q, same as strip_quoted',
        'git commit -m x\\|tail',
        ('git commit -m xQtail', []),
    ),
    ('an unterminated quote returns null, same as strip_quoted', 'git commit -m "oops', None),
    (
        'a literal QUOTED_SPAN codepoint outside quotes returns null',
        'echo ' + QUOTED_SPAN + ' && git add "a b"',
        None,
    ),
    (
        'a literal ESCAPED_BLANK codepoint outside quotes returns null',
        'echo ' + ESCAPED_BLANK + ' && git add "a b"',
        None,
    ),
]

for label, inp, want in INDEXED_CASES:
    check_equal(label, strip_quoted_indexed(inp), want)
check_equal(
    "strip_quoted_indexed, bash words: an escaped quote in $'…' closes",
    strip_quoted_indexed("echo $'it\\'s' b", bash_words=True),
    ("echo " + QUOTED_SPAN + " b", ["it's"]),
)
check_equal(
    "strip_quoted_indexed, bash words: a comment is left out",
    strip_quoted_indexed("# it's\ngit x", bash_words=True),
    ("\ngit x", []),
)
check_equal(
    "strip_quoted_indexed, bash words: an open quote is a plain character",
    strip_quoted_indexed('git x "o', bash_words=True),
    ('git x "o', []),
)
check_equal(
    "strip_quoted_indexed, bash words: a literal placeholder still returns null",
    strip_quoted_indexed("echo " + QUOTED_SPAN, bash_words=True),
    None,
)

# ---------------------------------------------------------------------------
# masked_view — [label, input, join_continuations, expected]; `F` is MASK_FILL.
# Every case is length-preserving, so a regex offset in the view is the raw
# offset in the input.
# ---------------------------------------------------------------------------
F = MASK_FILL
MASKED_VIEW_CASES = [
    (
        'a double-quoted span is filled, quotes included',
        'gh pr create -F a --title "x -F b"',
        False,
        'gh pr create -F a --title ' + F * 8,
    ),
    (
        'an escaped \\" does not end a double-quoted span',
        'gh pr create -F d --title "a \\" -F c \\" b"',
        False,
        'gh pr create -F d --title ' + F * 16,
    ),
    (
        'a multi-line double-quoted span is filled across its newline',
        'gh pr create -F d --body "S\nPass --body-file p"',
        False,
        'gh pr create -F d --body ' + F * 22,
    ),
    (
        'a gh inside a quoted title stays filled',
        'gh pr create -F d --title "how gh pr create -F works"',
        False,
        'gh pr create -F d --title ' + F * 27,
    ),
    (
        'a single-quoted span and a # comment are filled',
        "echo 'x' # it's --body-file y\nz",
        False,
        'echo ' + F * 3 + ' ' + F * 20 + '\nz',
    ),
    (
        'a heredoc body and its terminator are filled; the opener line stays',
        "cat <<'EOF'\n--body-file x\nEOF\ngh",
        False,
        'cat <<' + F * 5 + '\n' + F * 17 + '\ngh',
    ),
    (
        'cat <<A <<B fills both bodies',
        'cat <<A <<B\nbody -F a\nA\nbody -F b\nB\ngh',
        False,
        # The second body's region starts at the first one's end, so the
        # newline between them is inside it (`_strip_heredoc` regions).
        'cat <<A <<B\n' + F * 23 + '\ngh',
    ),
    (
        'a <<\\EOF body is filled',
        'cat <<\\EOF\nbody -F x\nEOF\ngh',
        False,
        'cat <<\\EOF\n' + F * 13 + '\ngh',
    ),
    (
        "a <<'END-X' body is filled",
        "cat <<'END-X'\nbody -F x\nEND-X\ngh",
        False,
        'cat <<' + F * 7 + '\n' + F * 15 + '\ngh',
    ),
    (
        'join_continuations turns a command-text backslash-newline into two spaces',
        'gh pr create --body-file\\\n"p"',
        True,
        'gh pr create --body-file  ' + F * 3,
    ),
    (
        'without join_continuations a backslash-newline is kept as written',
        'gh pr create --body-file\\\np',
        False,
        'gh pr create --body-file\\\np',
    ),
    (
        "a heredoc body's trailing backslash stays inside the filled body while the opener line's continuation joins",
        "gh pr create --body-file - <<'EOF' --title t\\\n --base x\nbody \\\nEOF\n",
        True,
        'gh pr create --body-file - <<' + F * 5 + ' --title t   --base x\n' + F * 10 + '\n',
    ),
    (
        'an unterminated quote is left unfilled, as bash_words reads a stray quote',
        'gh pr create -F a --title "x',
        False,
        'gh pr create -F a --title "x',
    ),
    (
        'a backtick substitution inside a double-quoted span is filled with it',
        'gh --title "x `a -F b` y"',
        False,
        'gh --title ' + F * len('"x `a -F b` y"'),
    ),
    (
        'a $(...) substitution inside a double-quoted span is filled with it',
        'gh --title "x $(a -F b) y"',
        False,
        'gh --title ' + F * len('"x $(a -F b) y"'),
    ),
    (
        'an unquoted $(...) and backtick substitution stay visible',
        'gh --title x$(a -F b)y `c -F d`',
        False,
        'gh --title x$(a -F b)y `c -F d`',
    ),
]

for label, inp, join, want in MASKED_VIEW_CASES:
    got = masked_view(inp, join_continuations=join)
    report(label, got == want and len(got) == len(inp), got, want)

# ---------------------------------------------------------------------------
# resolve_placeholders — [label, token, values, next_index, expected]
# ---------------------------------------------------------------------------
PLACEHOLDER_CASES = [
    (
        'round-trips a token holding TWO placeholders, index advances by two',
        QUOTED_SPAN + ' ' + QUOTED_SPAN,
        ['a', 'b'],
        0,
        ('a b', 2),
    ),
    (
        'a token with no placeholder is returned unchanged, index unchanged',
        'plain',
        ['a'],
        0,
        ('plain', 0),
    ),
    (
        'a surplus placeholder (more than remaining values) is left in place, '
        'index clamped at len(values)',
        QUOTED_SPAN + QUOTED_SPAN,
        ['a'],
        0,
        ('a' + QUOTED_SPAN, 1),
    ),
    ('ESCAPED_BLANK resolves to a real space', 'a' + ESCAPED_BLANK + 'b', [], 0, ('a b', 0)),
]

for label, token, values, next_index, want in PLACEHOLDER_CASES:
    check_equal(label, resolve_placeholders(token, values, next_index), want)

# ---------------------------------------------------------------------------
# Performance bounds (M5)
# CPU time of this process is the pinned property (time.process_time), so other
# processes' load on a shared machine does not count against it. Every timing is
# the MINIMUM of two runs, absorbing the remaining noise; the bounds (2.0s here and
# _PERF_BOUND_S = 2.0s below) catch gross regressions — the discriminating
# linear-vs-quadratic pin is the lossy-pipe 64k rejoin probe.
# ---------------------------------------------------------------------------
_t0 = time.process_time()
_dd_pls = command_pipelines('echo ' + '$${' * 40000 + '; env')
_dd_elapsed = time.process_time() - _t0
_t0 = time.process_time()
command_pipelines('echo ' + '$${' * 40000 + '; env')
_dd_elapsed = min(_dd_elapsed, time.process_time() - _t0)
check_all(
    'perf: command_pipelines on 40k $${ finishes in <2s and yields env',
    [
        (_dd_elapsed < 2.0, _dd_elapsed, '< 2.0s'),
        ([['env']] in _dd_pls, _dd_pls[-1:], [[['env']]]),
    ],
)

_t0 = time.process_time()
_hd_pls = command_pipelines('cat <<A\n' * 16000)
_hd_openers = heredoc_openers('cat <<A\n' * 16000)
_hd_elapsed = time.process_time() - _t0
_t0 = time.process_time()
command_pipelines('cat <<A\n' * 16000)
heredoc_openers('cat <<A\n' * 16000)
_hd_elapsed = min(_hd_elapsed, time.process_time() - _t0)
check_all(
    'perf: command_pipelines and heredoc_openers on 16k unterminated <<A finishes in <2s',
    [
        (_hd_elapsed < 2.0, _hd_elapsed, '< 2.0s'),
        (len(_hd_pls) == 16000, len(_hd_pls), 16000),
        (len(_hd_openers) == 16000, len(_hd_openers), 16000),
    ],
)

# ---------------------------------------------------------------------------
# Backtick span boundaries, `((` lookahead, case inside "$(…)", no stack cap.
# Each input hid `env` from a scanner that bash runs it under; the
# check is that `env` is a command of its own.
# ---------------------------------------------------------------------------
ENV_VISIBLE_CASES = [
    ('BT0: an apostrophe inside a backtick span does not pair past its closing backtick',
     "x=`echo it's`; env; echo \"a'b\""),
    ('BT1: a stray apostrophe in a heredoc body inside backticks stays inside the span',
     "x=`cat <<EOF\nit's\nEOF\n`\nenv; echo 'done'"),
    ('BT2: ...and a stray double quote',
     'x=`cat <<EOF\nsay "hi\nEOF\n`\nenv; echo "done"'),
    ('BT3: a case clause heredoc inside backticks',
     "x=`case a in a) cat <<'EOF'\nit's\nEOF\n;; esac`\nenv; echo 'done'"),
    ('AR1: ((echo a) … is two subshells, so # starts a comment',
     "((echo a) ; echo b # it's\nenv # don't\n)"),
    ('AR2: ...with double quotes in the comments',
     '((echo a) ; echo b # say "hi\nenv # x"\n)'),
    ('((1)+(2)) is subshell syntax, not arithmetic', '((1)+(2))\nenv'),
    ('(( (1) )) is still arithmetic, so # after it starts a comment', "(( (1) ))# it's\nenv"),
    ('CS1: a case pattern ) inside "$(…)" does not close the substitution',
     "x=\"$(case a in a) cat <<'EOF'\nit's 27\" wide\nEOF\n;; esac)\"\nenv; echo \"done\""),
    ('CAP: 256 nested subshells do not skip the "$(" descent',
     '( ' * 256
     + "git commit -m \"$(cat <<'EOF'\nSupport 27\" monitors\nEOF\n)\"\nenv; echo \"done\"\n"
     + ')' * 256),
    ('M2: a heredoc opener inside backticks does not swallow the outer body',
     'cat <<A `: <<B`\na\nA\nenv\nB'),
]
for label, inp in ENV_VISIBLE_CASES:
    got = simple_commands(inp)
    report('simple_commands: ' + label, ['env'] in got, got, "a list containing ['env']")


# ---------------------------------------------------------------------------
# Substitution-span boundaries. Each input let bash execute something
# an earlier reader treated as inert; the guards' probe rows pin the
# verdicts, these pin the lib-level structures under them.
# ---------------------------------------------------------------------------
check_equal(
    'S1: a heredoc body starts after the newline ending the OUTER logical '
    'line, not one inside an open $()',
    strip_heredoc_bodies('cat <<A; echo $(\nenv\n)\nm2\nA'),
    'cat <<A; echo $(\nenv\n)\n',
)
check_equal(
    'S1 control: a single-line $() keeps the body where it always was',
    strip_heredoc_bodies('cat <<A; echo $(x)\nm2\nA'),
    'cat <<A; echo $(x)\n',
)
_s3_got = command_pipelines('find . -name x `: <<EOF\nx\nEOF\n` | xargs echo')
report(
    'S3: a newline inside a backtick span does not cut the pipeline pairing',
    [['find', '.', '-name', 'x', '`:', '<<EOF', '`'], ['xargs', 'echo']] in _s3_got
    and [[':', '<<EOF']] in _s3_got,
    _s3_got,
    "pipelines containing [['find', '.', '-name', 'x', '`:', '<<EOF', '`'], ['xargs', 'echo']] and [[':', '<<EOF']]",
)
check_equal(
    'S6: a ) inside a $() comment never ends the span',
    substitution_spans('git push $(echo # )\n) | tail -5'),
    ['echo # )\n'],
)
check_equal(
    # A newline inside a $()-family span separates the interior's
    # commands — bash parses the span body as its own script, so it runs two
    # echos here, not one. The outer rows and the | tail pairing are
    # unchanged: the `(`/`)` ops already bound the interior as its own group.
    'S7: newlines inside nested substitution spans separate the interior commands',
    command_pipelines('x=$(git push $(echo a\necho b) | tail -5)'),
    [[['x=$']], [['git', 'push', '$']], [['echo', 'a']], [['echo', 'b']], [['tail', '-5']]],
)

# ---------------------------------------------------------------------------
# A newline inside a substitution span separates the interior's commands at
# their own depth, but never cuts an enclosing pipeline. The guards' probes
# carry the verdict-level twins of these rows.
# ---------------------------------------------------------------------------
for _label, _inp, _marker in [
    ('a newline inside $() separates the interior commands (recursive-rm shape)',
     'out=$(cd b\nrm -rf n)', ['rm', '-rf', 'n']),
    ("...and the env dump on the interior's second line (env-print shape)",
     'echo $(true\nenv)', ['env']),
    ('...the backtick twin: later interior lines surface beside the glued word',
     'echo `true\nenv`', ['env']),
]:
    _got = simple_commands(_inp)
    report('simple_commands: ' + _label, _marker in _got, _got,
           "a list containing %r" % (_marker,))

check_equal(
    'a plain ( subshell collects the heredoc body at its own newline',
    strip_heredoc_bodies('cat <<A; (\nA\n:\n)\necho RAN-INTERIOR\nA'),
    'cat <<A; (\n\n:\n)\necho RAN-INTERIOR\nA',
)
report(
    "...so the subshell interior's commands stay visible",
    ['echo', 'RAN-INTERIOR'] in simple_commands('cat <<A; (\nA\n:\n)\necho RAN-INTERIOR\nA'),
    simple_commands('cat <<A; (\nA\n:\n)\necho RAN-INTERIOR\nA'),
    "a list containing ['echo', 'RAN-INTERIOR']",
)
check_equal(
    'a case frame does not defer the heredoc body either',
    strip_heredoc_bodies('cat <<A; case x in\nA\n*) :;; esac\necho RAN-INTERIOR\nA'),
    'cat <<A; case x in\n\n*) :;; esac\necho RAN-INTERIOR\nA',
)
report(
    '...case twin keeps the marker visible',
    ['echo', 'RAN-INTERIOR'] in simple_commands('cat <<A; case x in\nA\n*) :;; esac\necho RAN-INTERIOR\nA'),
    simple_commands('cat <<A; case x in\nA\n*) :;; esac\necho RAN-INTERIOR\nA'),
    "a list containing ['echo', 'RAN-INTERIOR']",
)
_off = substitution_span_offsets('echo "$(git push 2>&1 | grep -v \'a #b\' | tail -5)"')
report(
    'a quoted # inside a $(…) span does not start a comment (span terminates)',
    len(_off) == 1 and _off[0][1] is not None, _off,
    'one span whose end is not None',
)


# The value form is the glue the S3 pin already uses for a span's interior
# text inside an enclosing word: prefix, interior, suffix concatenated.
_dq_bt_got = simple_commands('git commit -m "fix `foo` bug"')
report(
    'a double-quoted word keeps the text before a backtick span',
    ['git', 'commit', '-m', 'fix foo bug'] in _dq_bt_got and ['foo'] in _dq_bt_got,
    _dq_bt_got,
    "a list containing ['git', 'commit', '-m', 'fix foo bug'] and ['foo']",
)
_dq_path_got = simple_commands('rm -rf "build/__pycache__/`x`"')
report(
    '...so a path guard sees the whole target, not the span alone',
    ['rm', '-rf', 'build/__pycache__/x'] in _dq_path_got and ['x'] in _dq_path_got,
    _dq_path_got,
    "a list containing ['rm', '-rf', 'build/__pycache__/x'] and ['x']",
)
check_equal(
    'fenced code inside a heredoc body is not commands',
    simple_commands("cat > README.md <<'EOF'\nClean with:\n```\nrm -rf build\n```\nEOF\n"),
    [['cat', '>', 'README.md', '<<EOF']],
)
report(
    # A newline inside a nested backtick span separates the commands inside
    # it (bash parses the span's interior as its own script); glue plus
    # top-level-only surfacing hid the rm that bash runs.
    'a backtick nested inside $(…) surfaces its later lines again',
    ['rm', '-rf', 'n'] in (_nested_backtick_got := simple_commands('echo $(echo `cd b\nrm -rf n`)')),
    _nested_backtick_got,
    "a list containing ['rm', '-rf', 'n']",
)

# ---------------------------------------------------------------------------
# A span inside a double-quoted word counts as executed only when it OPENS
# the word and that word is code. A raw separator window crossed quoted
# prose, so a newline or `;` inside a quoted `-m` body read as a command
# boundary and the span's heredoc body surfaced as commands.
# ---------------------------------------------------------------------------
_quoted_m_word = 'git commit -m "Subject\n\n$(cat <<EOF\nClean with: rm -rf build\nenv | cat\nEOF\n)"'
report(
    'a span deep inside a quoted -m word is data (env not a command)',
    ['env'] not in (_quoted_m_got := simple_commands(_quoted_m_word)),
    _quoted_m_got,
    "no ['env'] command",
)
report(
    '...and a same-line separator in the quoted prose keeps it data',
    ['rm', '-rf', 'x'] not in (_quoted_m_sep_got := simple_commands('git commit -m "WIP; $(cat <<EOF\nrm -rf x\nEOF\n)"')),
    _quoted_m_sep_got,
    "no ['rm', '-rf', 'x'] command",
)
report(
    'a span opening its quoted word under bash -c stays code',
    ['env'] in (_quoted_m_control_got := simple_commands('bash -c "$(cat <<EOF\ntrue\nenv\nEOF\n)"')),
    _quoted_m_control_got,
    "a list containing ['env']",
)


# The bound is CPU seconds of this process, so other processes' load on a shared machine does not count against it; min-of-two absorbs the remaining noise.
_PERF_BOUND_S = 2.0


def _timed(fn, arg):
    # CPU time, min of two runs: one noisy sample cannot fail the row.
    t0 = time.process_time()
    out = fn(arg)
    elapsed = time.process_time() - t0
    t0 = time.process_time()
    fn(arg)
    return min(elapsed, time.process_time() - t0), out


def _env_pipeline(pipelines):
    return [p for p in pipelines if ['env'] in p][:1]


for label, inp in [
    ("'( ' * 40000 around echo a; env", '( ' * 40000 + 'echo a; env' + ')' * 40000),
    ("'$(' * 40000 around env", '$(' * 40000 + 'env' + ')' * 40000),
]:
    elapsed, pls = _timed(command_pipelines, inp)
    check_all(
        'perf: command_pipelines on %s finishes in <%.1fs and yields env' % (label, _PERF_BOUND_S),
        [
            (elapsed < _PERF_BOUND_S, elapsed, '< %.1fs' % _PERF_BOUND_S),
            (bool(_env_pipeline(pls)), len(pls), "a pipeline holding ['env']"),
        ],
    )

_PERF_INPUTS = [
    ("'\"$(' * 256 + ')' * 256 + 'a' * 130000", '"$(' * 256 + ')' * 256 + 'a' * 130000),
    ("'\"$(' * 20000 + 'a' * 60000", '"$(' * 20000 + 'a' * 60000),
    ("\"'\" + 'a' * 130000", "'" + 'a' * 130000),
    ("'\"' + '$(' * 10000 + 'a' * 100000", '"' + '$(' * 10000 + 'a' * 100000),
    ("'`' + 'a' * 130000", '`' + 'a' * 130000),
    # Double-quoted words mixed with `<<`-bearing spans: the executed-span
    # walk pairs every span with a boundary search over the dq regions.
    ("'echo \"a\" $(cat <<E)\\nE\\n' * 6000", 'echo "a" $(cat <<E)\nE\n' * 6000),
]
# The same inputs with a `<<` appended, so strip_heredoc_bodies really scans
# them (without one it returns at once: no opener can match).
# Bound: _PERF_BOUND_S (2.0s CPU time), min-of-two: absorbs the remaining noise, a real slowdown fails.
_PERF_INPUTS += [(label + " + ' <<E'", inp + ' <<E') for label, inp in _PERF_INPUTS]
for label, inp in _PERF_INPUTS:
    for fn in (strip_heredoc_bodies, command_pipelines):
        elapsed, _out = _timed(fn, inp)
        report(
            'perf: %s on %s finishes in <%.1fs' % (fn.__name__, label, _PERF_BOUND_S),
            elapsed < _PERF_BOUND_S,
            elapsed,
            '< %.1fs' % _PERF_BOUND_S,
        )

report(
    'perf canary: the perf bound stays under 2.5s',
    _PERF_BOUND_S < 2.5,
    _PERF_BOUND_S,
    '< 2.5',
)

# ---------------------------------------------------------------------------
# Heredoc bodies are data to the span walk (a `#` in a body opens no comment
# and its parens count for no depth), and the executed-span decision window
# does not cut through earlier quoted prose. The multi-line inputs were run
# against bash before being pinned.
# ---------------------------------------------------------------------------
report(
    # bash: the backtick substitution runs `rm -rf n` on its second line.
    # A parenthesized issue-reference in the body line used to read as a
    # comment inside the span walk,
    # swallow its `)`, leave the span unterminated and drop every later span.
    'a (#N) commit body does not unterminate the span and drop later spans',
    ['rm', '-rf', 'n'] in (_r4a := simple_commands(
        'git commit -m "$(cat <<EOF\nFix the parser (#149)\nEOF\n)"; echo `cd b\nrm -rf n`')),
    _r4a,
    "a list containing ['rm', '-rf', 'n']",
)
report(
    # The unbalanced-paren twin of the row above (`closes #N)` — the body's
    # `)` has no matching `(`): still data, span still terminated at its
    # real close. Suppressing only the comment rule, but still counting body
    # parens, would end this span early at the body's `)` instead.
    'a (closes #N) commit body keeps the span terminated at its real close',
    ['rm', '-rf', 'n'] in (_r4b := simple_commands(
        'git commit -m "$(cat <<EOF\nFix parser (closes #149)\nEOF\n)"; echo `cd b\nrm -rf n`')),
    _r4b,
    "a list containing ['rm', '-rf', 'n']",
)
report(
    # bash: the eval'd span output with the issue-reference line is itself a
    # syntax error
    # (the commented `)` leaves the subshell open), so nothing runs — the
    # surfaced `env` is the over-arm direction: interior lines of an
    # EXECUTED span are scanned as commands regardless.
    'an eval span over a (#1) body terminates; its interior lines surface (over-arm)',
    ['env'] in (_r4c := simple_commands('eval $(cat <<EOF\n(#1)\nenv\nEOF\n)')),
    _r4c,
    "a list containing ['env']",
)
check_equal(
    # bash: `echo $(cat <<A) $(\nenv\nA\n)\nx\nA` warns `unterminated
    # here-document` and makes the `env` line the first body line of the
    # dead frame's heredoc — the pending body is collected at the NEXT
    # PHYSICAL NEWLINE, even one inside a `$(` opened after the opener's
    # frame died. The depth tag reproduces that; tagging by frame identity
    # (deferring to the outer line) would let env run and diverge from bash.
    "a dead frame's pending heredoc body is collected at the next physical newline",
    strip_heredoc_bodies('echo $(cat <<A) $(\nenv\nA\n)\nx\nA'),
    'echo $(cat <<A) $(\n\n)\nx\nA',
)
report(
    # The window's separator candidates are the ones outside double-quoted
    # regions: a `;` inside `"x; "` used to cut the window mid-quote, the
    # leftover bare quote read as an empty prefix, and this data span's body
    # surfaced as commands (an over-block for every argv guard).
    'a data span after a same-line separator inside quoted prose stays data',
    ['rm', '-rf', 'x'] not in (_r4d := simple_commands('echo "x; " $(cat <<EOF\nrm -rf x\nEOF\n)')),
    _r4d,
    "no ['rm', '-rf', 'x'] command",
)
report(
    # Same rule, pipe-flavoured: the `|` inside `"a|b"` is not a boundary.
    'a data span after a quoted pipe character in an earlier argument stays data',
    ['rm', '-rf', 'x'] not in (_r4e := simple_commands('grep "a|b" $(cat <<EOF\nrm -rf x\nEOF\n)')),
    _r4e,
    "no ['rm', '-rf', 'x'] command",
)
for _label, _inp in [
    # bash runs env in all three (the sudo row was verified without the
    # sudo; the runner unwrap is the lib's own).
    ('a quoted eval of a heredoc span executes the body',
     'eval "$(cat <<EOF\nenv\nEOF\n)"'),
    ('a shell -c script behind a runner',
     'sudo bash -c "$(cat <<EOF\nenv\nEOF\n)"'),
    ('an assignment prefix leaves a command-position backtick span executed',
     'A=1 `cat <<EOF\nenv\nEOF\n`'),
]:
    _got = simple_commands(_inp)
    report('simple_commands: ' + _label, ['env'] in _got, _got,
           "a list containing ['env']")

# Byte-identity rows: `simple_commands` must equal `command_pipelines`
# flattened, including when a wrapper string lives INSIDE a backtick-line or
# executed-span interior — the context reader's wrapper walk descends into
# interiors (built after them, matching `_command_pipelines`' order).
for _label, _inp in [
    ('a wrapper inside a backtick-line interior',
     'echo `true\nbash -c "gh pr merge 5"`'),
    ('a wrapper inside an executed heredoc span',
     'eval "$(cat <<EOF\nbash -c \'gh pr merge 5\'\nEOF\n)"'),
]:
    report('simple_commands == command_pipelines flat: ' + _label,
           simple_commands(_inp)
           == [a for p in command_pipelines(_inp) for a in p],
           simple_commands(_inp),
           "equal to command_pipelines flattened")

# Direct unit rows for `simple_commands_context`'s `in_child` flag across
# child-shell vs current-shell constructs and pipeline/background operators.
for _label, _inp, _want in [
    ('subshell parens (a) -> child True',
     '(a)',
     [(['a'], True)]),
    ('command substitution $(a) -> inner command child True',
     '$(a)',
     [(['$'], False), (['a'], True)]),
    ('backtick command substitution `a` -> child True',
     '`a`',
     [(['`a`'], True)]),
    ('process substitution <(a) -> inner command child True',
     '<(a)',
     [(['<'], False), (['a'], True)]),
    ('double-quoted command substitution "$(a)" -> child True',
     '"$(a)"',
     [(['$(a)'], True), (['a'], True)]),
    ('surfaced double-quoted substitution interior has child True',
     'echo "$(a)"',
     [(['echo', '$(a)'], False), (['a'], True)]),
    ('surfaced non-command-position backtick interior has child True',
     'echo `a`',
     [(['echo', '`a`'], False), (['a'], True)]),
    ('arithmetic expansion $((1)) -> child False',
     '$((1))',
     [(['$'], False), (['1'], False)]),
    ('brace group { a; } -> child False',
     '{ a; }',
     [(['a'], False)]),
    ('case arm case x in y) a;; esac -> child False',
     'case x in y) a;; esac',
     [(['case', 'x', 'in', 'y'], False), (['a'], False), (['esac'], False)]),
    ('multi-command pipeline a | b -> each element child True',
     'a | b',
     [(['a'], True), (['b'], True)]),
    ('backgrounded command a & b -> a child True, b child False',
     'a & b',
     [(['a'], True), (['b'], False)]),
    ('trailing backgrounded command a & -> child True',
     'a &',
     [(['a'], True)]),
    # bash 5.3 measured (`env -i`): `&` backgrounds the whole preceding and-or
    # list (`export V=x && true &`), and backgrounded or piped compounds
    # (`{ export V=x; } &`, `if true; then export V=x; fi | cat`) run their
    # interior commands in a child subshell; bare unpiped, unbackgrounded
    # compounds and foreground and-or lists keep same-shell (`in_child` False)
    # semantics.
    ('backgrounded and-or list a && b & c -> a and b child True, c child False',
     'a && b & c',
     [(['a'], True), (['b'], True), (['c'], False)]),
    ('sequential backgrounded commands a & b & c -> a and b child True, c child False',
     'a & b & c',
     [(['a'], True), (['b'], True), (['c'], False)]),
    ('semicolon before backgrounded command a; b & c -> a child False, b child True, c child False',
     'a; b & c',
     [(['a'], False), (['b'], True), (['c'], False)]),
    ('backgrounded brace group { a; } & b -> a child True, b child False',
     '{ a; } & b',
     [(['a'], True), (['b'], False)]),
    ('piped brace group { a; } | b; c -> a and b child True, c child False',
     '{ a; } | b; c',
     [(['a'], True), (['b'], True), (['c'], False)]),
    ('piped if compound if true; then a; fi | b; c -> compound and pipe child True, c child False',
     'if true; then a; fi | b; c',
     [(['true'], True), (['a'], True), (['fi'], True), (['b'], True), (['c'], False)]),
    ('bare brace group followed by command { a; }; b -> child False',
     '{ a; }; b',
     [(['a'], False), (['b'], False)]),
    ('bare if compound followed by command if true; then a; fi; b -> child False',
     'if true; then a; fi; b',
     [(['true'], False), (['a'], False), (['fi'], False), (['b'], False)]),
    ('foreground and-or list followed by command a && b; c -> child False',
     'a && b; c',
     [(['a'], False), (['b'], False), (['c'], False)]),
    ('bare while compound followed by command while true; do a; break; done; b -> child False',
     'while true; do a; break; done; b',
     [(['true'], False), (['a'], False), (['break'], False), (['done'], False), (['b'], False)]),
    ('bare for compound followed by command for i in 1; do a; done; b -> child False',
     'for i in 1; do a; done; b',
     [(['for', 'i', 'in', '1'], False), (['a'], False), (['done'], False), (['b'], False)]),
    ('bare case compound followed by command case x in x) a;; esac; b -> child False',
     'case x in x) a;; esac; b',
     [(['case', 'x', 'in', 'x'], False), (['a'], False), (['esac'], False), (['b'], False)]),
]:
    _got = simple_commands_context(_inp)
    report('simple_commands_context: ' + _label, _got == _want, _got, _want)

report(
    'a heredoc body inside a surfaced double-quoted span is not a command',
    ['rm', '-rf', 'x'] not in (_surf_hd_dq := simple_commands('git commit -m "$(cat <<\'EOF\'\nrm -rf x\nEOF\n)"'))
    and ['cat', '<<EOF'] in _surf_hd_dq,
    _surf_hd_dq,
    "['cat', '<<EOF'] surfaced without ['rm', '-rf', 'x']",
)
report(
    'a heredoc body inside a surfaced backtick span is not a command',
    ['rm', '-rf', 'x'] not in (_surf_hd_bt := simple_commands('git commit -m "`cat <<\'EOF\'\nrm -rf x\nEOF\n`"'))
    and ['cat', '<<EOF'] in _surf_hd_bt,
    _surf_hd_bt,
    "['cat', '<<EOF'] surfaced without ['rm', '-rf', 'x']",
)
for _label, _t in [
    ('command_pipelines matches strip_heredoc_bodies on double-quoted commit heredoc',
     'git commit -m "$(cat <<EOF\nmsg\nEOF\n)"'),
    ('command_pipelines matches strip_heredoc_bodies on backtick commit heredoc',
     'git commit -m "`cat <<EOF\nmsg\nEOF\n`"'),
]:
    check_equal(_label, command_pipelines(_t), command_pipelines(strip_heredoc_bodies(_t)))
check_equal(
    't614: command_pipelines keeps shell-read heredoc inside x=$(bash <<\'S\' ...)',
    ['gh', 'pr', 'merge', '2002'] in [
        c for p in command_pipelines('x=$(bash <<\'S\'\necho "$(gh pr merge 2002)"\nS\n)') for c in p
    ],
    True,
)
check_equal(
    't614: command_pipelines drops data heredoc inside x=$(cat <<\'S\' ...)',
    ['gh', 'pr', 'merge', '2002'] in [
        c for p in command_pipelines('x=$(cat <<\'S\'\necho "$(gh pr merge 2002)"\nS\n)') for c in p
    ],
    False,
)

for _label, _argv, _want in [
    ("glued single-word backtick", ["`ls`"], ["ls"]),
    ("glued multi-word backtick", ["`rm", "-rf", "X`"], ["rm", "-rf", "X"]),
    ("lone backtick delimiter", ["`"], []),
    ("assignment before glued backtick", ["X=1", "`ls`"], ["ls"]),
]:
    check_equal("unwrap_runners: " + _label, unwrap_runners(_argv)[0], _want)

for _label, _argv, _want in [
    ("glued single-word backtick", ["`env`"], ["env"]),
    ("assignment before glued backtick", ["X=1", "`env`"], ["X=1", "env"]),
    ("plain argv unchanged", ["echo", "x"], ["echo", "x"]),
    ("trailing backtick on last word", ["cut", "-f1`"], ["cut", "-f1"]),
    ("lone backtick delimiter", ["`"], []),
    ("closed backtick span in wrapper string unchanged", ["bash", "-c", "echo `env`"], ["bash", "-c", "echo `env`"]),
    ("lone trailing backtick word dropped", ["rm", "`"], ["rm"]),
    ("trailing backtick on last arg stripped", ["rm", "-rf", "X`"], ["rm", "-rf", "X"]),
]:
    check_equal("strip_backtick_glue: " + _label, strip_backtick_glue(_argv), _want)

for _label, _inp, _want in [
    ("surfaced backtick span not counted inline", "echo `cat r`", 1),
    ("semicolon-separated inline commands counted", "echo hi; echo x", 2),
    ("wrapper string not unwrapped inline", "bash -c 'cat r'", 1),
]:
    check_equal("inline_command_count: " + _label, inline_command_count(_inp), _want)

check_equal(
    "simple_commands: a backtick span inside a comment is not surfaced",
    simple_commands("# `a`\nb"),
    [["b"]],
)
for _label, _inp, _want in [
    ("time -p before a backtick span does not double-count", "time -p `x`", [["`x`"]]),
    ("function header before a backtick span does not double-count", "function f { `x`; }", [["`x`"]]),
    ("case arm before a backtick span does not double-count", "case a in a) `x`;; esac", [["case", "a", "in", "a"], ["`x`"], ["esac"]]),
    ("escaped backslash before ) before a backtick span does not double-count", 'a\\\\) `x`', [["a\\"], ["`x`"]]),
    ("heredoc fed to bash surfaces quoted span inside body", "bash <<'EOF'\necho \"$(rm -rf X)\"\nEOF", [["bash", "<<EOF"], ["echo", "$(rm -rf X)"], ["EOF"], ["rm", "-rf", "X"]]),
]:
    check_equal("simple_commands: " + _label, simple_commands(_inp), _want)

for _label, _inp, _want in [
    ('backtick inside double quotes unescapes \\"', 'echo "`echo \\"y\\"`"', ['echo', 'y']),
    ('backtick unescapes \\$', 'x=`echo \\$HOME`', ['echo', '$HOME']),
]:
    _got = simple_commands(_inp)
    report("simple_commands: " + _label, _want in _got, _got, "a list containing %r" % (_want,))

for _label, _inp in [
    ('multi-line backtick span with \\$ holds later-line merge once', 'x=`echo \\$HOME\ngh pr merge 7`'),
    ('multi-line backtick span with heredoc and \\$ holds later-line merge once', 'x=`cat <<EOF\n\\$HOME\nEOF\ngh pr merge 7`'),
    ('multi-line backtick span with shell heredoc holds merge once', 'x=`bash <<E\ngh pr merge 7\nE\necho hi`'),
    ('multi-line backtick span with nested escaped backtick holds merge once', 'x=`echo \\`gh pr merge 7\\`\nfoo`'),
    ('multi-line backtick span with eval heredoc holds merge once', 'x=`eval "$(cat <<E\ngh pr merge 7\nE\n)"\nfoo`'),
]:
    _got = simple_commands(_inp)
    report(
        "simple_commands: " + _label,
        _got.count(['gh', 'pr', 'merge', '7']) == 1,
        _got,
        "['gh', 'pr', 'merge', '7'] appearing once",
    )

_esc_bt_nl_got = simple_commands("echo `\\`\n\\`bash -c 'gh pr merge 7'`")
report(
    "simple_commands: escaped-backtick pair across newline in backtick span holds merge at least once",
    _esc_bt_nl_got.count(['gh', 'pr', 'merge', '7']) >= 1,
    _esc_bt_nl_got,
    "['gh', 'pr', 'merge', '7'] appearing at least once",
)

_dup_bt_lines_got = simple_commands('x=`a\na`')
report(
    "simple_commands: x=`a\\na` holds ['a'] twice",
    _dup_bt_lines_got.count(['a']) == 2,
    _dup_bt_lines_got,
    "['a'] appearing twice",
)

for _label, _inp in [
    ('two backtick spans keep second span merge when first is in backtick_seen', 'echo `echo a\ngh pr merge 5` `gh pr merge 5`'),
    ('two backtick spans keep second span merge when first has \\$a', 'echo `echo \\$a\ngh pr merge 5` `gh pr merge 5`'),
]:
    _got = simple_commands(_inp)
    report(
        "simple_commands: " + _label,
        _got.count(['gh', 'pr', 'merge', '5']) == 2,
        _got,
        "['gh', 'pr', 'merge', '5'] appearing twice",
    )

# strip_comments: word-start comments go; every other byte and newline stays.
check_equal(
    "strip_comments: drops a comment with an apostrophe and keeps the newline",
    strip_comments("echo a # it's\necho b"),
    "echo a \necho b",
)
check_equal(
    "strip_comments: keeps a mid-word # (echo x#y)",
    strip_comments("echo x#y"),
    "echo x#y",
)
check_equal(
    "strip_comments: keeps # inside single and double quotes",
    strip_comments("echo '# not' \"# nor\""),
    "echo '# not' \"# nor\"",
)
check_equal(
    "strip_comments: keeps a # in $(echo '#x')",
    strip_comments("echo $(echo '#x')"),
    "echo $(echo '#x')",
)
check_equal(
    "strip_comments: text without a comment is unchanged",
    strip_comments("git status && git log -1"),
    "git status && git log -1",
)
check_equal(
    "strip_comments: keeps the # of a ${x#y} prefix removal",
    strip_comments("echo ${x#y} b"),
    "echo ${x#y} b",
)
check_equal(
    "strip_comments: keeps a # in a ${...} default (: ${x:-a #b}; cd /y)",
    strip_comments(": ${x:-a #b}; cd /y"),
    ": ${x:-a #b}; cd /y",
)
check_equal(
    "strip_comments: keeps a # in arithmetic (echo $(( 1 #b )); cd /y)",
    strip_comments("echo $(( 1 #b )); cd /y"),
    "echo $(( 1 #b )); cd /y",
)
check_equal(
    "strip_comments: keeps a # in an ANSI-C quote (echo $'a #b' c)",
    strip_comments("echo $'a #b' c"),
    "echo $'a #b' c",
)
check_equal(
    "strip_comments: drops an apostrophe comment inside backticks",
    strip_comments("echo `echo a # it's` b"),
    "echo `echo a ` b",
)
check_equal(
    "strip_comments: drops an apostrophe comment inside backticks in double quotes",
    strip_comments('echo "`echo a # it\'s` b"'),
    'echo "`echo a ` b"',
)
check_equal(
    "strip_comments: drops an apostrophe comment inside a $() that spans a newline",
    strip_comments('echo "$(echo a # it\'s\n)" b'),
    'echo "$(echo a \n)" b',
)

def _merge_seen(text):
    return any("merge" in argv for argv in simple_commands(text))


check_equal(
    "simple_commands: sees a quoted $(…) behind ${x:-a #b}",
    _merge_seen("echo ${x:-a #b}; echo \"$(gh pr merge 2002)\""),
    True,
)
check_equal(
    "simple_commands: sees a command beside ${x:-a #b} in one $(…)",
    _merge_seen("echo \"$(echo ${x:-a #b}; gh pr merge 2002)\""),
    True,
)
check_equal(
    "simple_commands: sees a command beside $(( 1 #b )) in one $(…)",
    _merge_seen("echo \"$(echo $(( 1 #b )); gh pr merge 2002)\""),
    True,
)
check_equal(
    "simple_commands: a quote in a heredoc body does not hide a # in a string",
    _merge_seen("cat <<'E'\nsay \"\nE\necho \"a #b\"; echo \"$(gh pr merge 2002)\""),
    True,
)
check_equal(
    "simple_commands: a quoted $(…) in a real comment is not run",
    _merge_seen("echo ${x:-a #b} # \"$(gh pr merge 2002)\""),
    False,
)
check_equal(
    "simple_commands: a single-quoted `…` behind ${x:-a #b} is not run",
    _merge_seen("echo ${x:-a #b}; echo '`gh pr merge 2002`'"),
    False,
)
check_equal(
    "simple_commands: a quote in a heredoc body does not hide a real comment",
    _merge_seen("cat <<'E'\nsay \"\nE\necho # \"$(gh pr merge 2002)\""),
    False,
)

# ---------------------------------------------------------------------------
# before_open_quote — [label, input, expected]: the text bash runs before the
# line that opens an unclosed quote; `R` is the first line of the cases below.
R = "echo x"
BEFORE_OPEN_QUOTE_CASES = [
    ("no quote at all", "# a\necho x", "# a\necho x"),
    ("an apostrophe in a comment", "# it's\necho x", "# it's\necho x"),
    ("a later line opens a double quote", 'echo x\necho "open', R + "\n"),
    ("a later line opens a single quote", "echo x\necho 'open", R + "\n"),
    ("the only line opens the quote", 'echo x; echo "open', ""),
    ("the opening line is a continued line", 'echo a\necho x \\\n "open', "echo a\n"),
    (
        "the opening line starts inside a closed quote",
        'echo a\nX="p\nq"; echo "open',
        "echo a\n",
    ),
    ("the quote opens inside a subshell", 'echo a\n(\necho x\necho "open\n)', "echo a\n"),
    ("the quote opens inside $(…)", 'echo a\necho $(echo "x)', "echo a\n"),
    (
        "an escaped quote in $'…'",
        "echo $'it\\'s'\necho x",
        "echo $'it\\'s'\necho x",
    ),
    (
        "an apostrophe in a quoted $(…)",
        "x=\"$(echo \"it's\")\"\necho x",
        "x=\"$(echo \"it's\")\"\necho x",
    ),
    ("a stray quote inside backticks", 'echo `echo "x`\necho x', 'echo `echo "x`\necho x'),
    ("an apostrophe in a heredoc body", "cat <<E\nit's\nE\necho x", "cat <<E\nit's\nE\necho x"),
    (
        "a heredoc body, then an open quote",
        "cat <<E\nit's\nE\necho x\necho \"o",
        "cat <<E\nit's\nE\necho x\n",
    ),
    (
        "an open quote in an if block keeps the lines before it",
        'if true; then\necho x\necho "open\nfi',
        "if true; then\necho x\n",
    ),
]
for label, inp, want in BEFORE_OPEN_QUOTE_CASES:
    check_equal("before_open_quote: " + label, before_open_quote(inp), want)

print("%d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
