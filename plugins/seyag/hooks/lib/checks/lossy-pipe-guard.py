"""lossy-pipe-guard check module (TASK-438 cohort 3).

`check(payload_text)` reproduces, byte for byte, what
hooks/lossy-pipe-guard.sh decided after its bash fast-path prefilters (the
wrapper keeps the raw-payload pipe/`;`/newline case, the knob arrays and the
jq field reads; the decoded command short-circuit — a pipe AND
mentions_target, or (when the gate-discard sub-check is on) a `;`/newline
chain AND mentions_gate — is ALSO ported into check() ahead of _scan, because
bundle mode never runs the wrapper's bash side): the structural scan
(`_scan` below, the old
inline heredoc verbatim in shape — the shared quote-scanner helpers, the
per-rule pipelines for git / gh / suite / job / state, and rule 5's gate and
gate-discard sub-checks) returns a verdict token, and the seven block
banners (the old wrapper's stderr heredocs, plus the keep-tail line in four)
ride the rc-2 stderr. With SYG_LOSSY_PIPE_REWRITE=1 a git, gh, suite or job
block may also carry a rewritten tool_input on stdout (`_rewrite` below;
contract in the wrapper's header). The knobs (SYG_LOSSY_PIPE_*,
SYG_LONG_JOB_CMD) are read from the environment inside _scan on every call —
the old fork re-read them per spawn, and the event bundle restores env around
each member, so per-call reads keep both modes faithful.

Fail-open everywhere the wrapper failed open: bad JSON, a non-Bash tool, an
empty command, an unrecognized verdict token, or any internal error (the
check runners catch one from _scan) -> (0, "", ""), which is also what the
old wrapper's `|| exit 0` did when the python spawn failed.
"""

import json
import os
import re
import shutil
import sys

_LIB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _LIB not in sys.path:
    sys.path.append(_LIB)

import json_fields
from shell_quotes import (
    MAX_WRAPPER_DEPTH,
    _strip_heredoc,
    heredoc_openers,
    masked_view,
    span_overruns_quotes,
    heredoc_body_spans,
    strip_heredoc_bodies,
    strip_quoted,
    substitution_span_offsets,
    substitution_spans_matching,
)


def _scan(cmd):
    """The structural scan: returns "ok" or a "block:<rule>" token (the old
    heredoc printed the token and raised SystemExit to stop at the first
    verdict)."""
    if not cmd:
        return "ok"
    
    # Kept before the substitutions below: one gh arm has to be decided from the
    # UNSTRIPPED text (see GH_READ_TARGET).
    raw_cmd = cmd
    
    # A heredoc BODY is inert DATA, so it comes off the WHOLE command FIRST —
    # before the quote strip and before the stage split, the same order
    # substitution_spans_matching cleans a span in. The shared stripper is used
    # rather than a local regex because it recognizes the BARE redirect form
    # (`cat <<'TAG' | tail`) as well as the `$(cat <<'EOF' … EOF)` commit-message
    # spelling. A local regex matching only the $(...) form left the bare form
    # untouched, so each body line stayed its own pipeline segment and a line
    # merely QUOTING an example command — a target token, a pipe and a filter
    # together, exactly what an incident-documenting commit message contains
    # — false-blocked. Pinned in both directions by the "prose inside a bare
    # heredoc" and "the same text as a REAL command" cases in the probe.
    cmd = strip_heredoc_bodies(cmd)
    
    # The stripper preserves the opener line and the newlines around the removed
    # body, so a heredoc-fed command stays a MULTI-LINE command and its trailing
    # `) | tail` lands in a later chain segment than the target. Collapse the
    # emptied heredoc back onto its opener line so the target and the truncator
    # stay in one segment — pinned by the "heredoc message + real trailing tail"
    # cases in the probe, which block only if this join happens. `include_spans=True`
    # also returns openers inside backtick substitutions (`git push `: <<EOF …` | tail`),
    # whose bodies `strip_heredoc_bodies` stripped inside the span.
    #
    # The opener half is the SHARED pattern rather than a second spelling of it.
    # Re-typing it here dropped the `(?<!<)` here-string lookbehind the shared one
    # carries, and a here-string followed on the next line by a piped command then
    # joined into one segment and false-blocked — pinned by the "here-string is not
    # a heredoc opener to rejoin" case in the probe, which exits 0 only while the
    # lookbehind is inherited. Composing by string keeps ONE opener definition; the
    # replacement keeps the WHOLE matched opener text (`group(0)`) plus a space,
    # rather than rebuilding it from the pattern's groups: a rebuild from groups
    # 1–3 dropped the rest of a partly quoted delimiter (`<<E"OF"` became `<<E`,
    # `<<'E'OF` became `<<'E'`). Pinned by the `<<E"OF"` rejoin case in the probe.
    #
    # ACCEPTED OVER-BLOCK, and its boundary is wider than the two-heredoc shape that
    # first surfaced it. The trailing `\n+\s*` matches whatever follows the emptied
    # opener line, with no check that the text CONTINUES the same statement — so ANY
    # heredoc whose opener line carries a target is glued onto the next line, and if
    # that next line holds a lossy stage the two read as one pipeline and block,
    # where bash runs them as separate statements and pipes the target into nothing.
    # A single heredoc-fed commit followed by an unrelated filtered command is the
    # base case; two SEQUENTIAL heredocs are one instance of the same class rather
    # than its boundary, because the substitution is global and carries no state
    # tying it to the heredoc just emptied. Pinned by BOTH the "single heredoc
    # rejoins onto an unrelated following statement" and "back-to-back heredocs
    # merge onto one scan line" cases in the probe. Left as-is: it fails toward
    # over-blocking, the direction this file already accepts elsewhere (the
    # `[a-z]*grep` family and the command-wide substitution span both over-match by
    # design), and the cost is one re-run without the pipe against a bypass on the
    # other side. Not free, though: commit-then-check is an ordinary command shape,
    # so the narrowing that would remove the class — fire the rejoin only when the
    # following text continues the statement, which for the `$(cat <<EOF … EOF) |
    # tail` form means a remainder beginning with `)` — is real work with its own
    # canary set, not a nicety.
    _REJOIN_TAIL = re.compile(r"\n+\s*")
    _rejoin_parts = []
    _cursor = 0
    for _m in heredoc_openers(cmd, bodies_stripped=True, include_spans=True):
        _tail = _REJOIN_TAIL.match(cmd, _m.end())
        if _tail:
            _rejoin_parts.append(cmd[_cursor : _m.end()])
            _rejoin_parts.append(" ")
            _cursor = _tail.end()
    if _rejoin_parts:
        _rejoin_parts.append(cmd[_cursor:])
        cmd = "".join(_rejoin_parts)
    
    
    # Blank terminated substitution-span interiors that sit outside single quotes
    # (keep the `$( )`/backtick delimiters, replace interiors with a character
    # that cannot be `|`, `&`, `;`, or a newline) so an inner newline or operator
    # cannot invent a chain segment or stage boundary. Spans flagged inside single
    # quotes (extracted only on `substitution_spans`'s fail-closed fallback path)
    # or left unterminated stay in place so a `'use $(' … | tail # )` shape never
    # erases a real outer pipe. The same protection covers the late-end arms of
    # the quote-desync check: a quoted `(` can end a span late (the fallback
    # re-extracts it terminated at the subshell `)`, outside single quotes), and
    # an unbalanced interior quote means bash's parse continues past it — either
    # way the span may overrun a real pipeline. The `#`/case desync arms are NOT
    # gated on: they fire on a span that ended EARLY, and an early end leaves the
    # remainder unblanked and visible to the stage scan. (A word-start `#` inside
    # a span can no longer end it early at all — the lib's span walk skips
    # comments — but a `case` pattern's `)` still can; that residual is the
    # remaining early-end class.)
    def _blank_spans(text):
        """(text with blankable span interiors replaced by `X`, those interiors).
    
        Interiors are returned for EVERY offset-located span outside single
        quotes, including the ones the gates below leave unblanked (unterminated,
        overlapping, quote-overrunning): the interior scan reads those as
        captured, which can only over-block."""
        parts = []
        interiors = []
        cursor = 0
        for start, end, in_single in substitution_span_offsets(text):
            if in_single or end is None or start < cursor:
                continue
            interiors.append(text[start:end])
            if span_overruns_quotes(text[start:end]):
                continue
            parts.append(text[cursor:start])
            parts.append("X")
            cursor = end
        if parts:
            parts.append(text[cursor:])
            return "".join(parts), interiors
        return text, interiors
    
    
    cmd, _span_interiors = _blank_spans(cmd)
    # A substitution in an unquoted heredoc body runs; its text left with the body.
    _span_interiors += heredoc_body_spans(raw_cmd)
    
    # Quote stripping is a single left-to-right SCAN, not a pair of regex passes:
    # the two-pass version failed on ordinary English (an apostrophe in one
    # argument pairing with one in a later argument, erasing the real pipe
    # between them). Rationale, the measured repros, and the unterminated-quote
    # failure direction all live in hooks/lib/shell_quotes.py.
    # A quoted `"$?"` is a status read the quote strip would erase to the
    # placeholder; unquote that one token first (gate-discard reads it).
    cmd = re.sub(r'"(\$\?|\$\{\?\})"', r"\1", cmd)
    scanned = strip_quoted(cmd)
    if scanned is not None:
        cmd = scanned
    
    # Normalize bash's `|&` shorthand (2>&1 |) so the splitter sees a plain pipe.
    cmd = cmd.replace("|&", "|")
    # A newline right after a pipe continues the pipeline (`git push |\n  tail`):
    # join it, or the chain split below reads the filter as a separate command.
    cmd = re.sub(r"\|[ \t]*\n", "| ", cmd)
    
    # Split into chain segments (&&, ||, ;, newlines), then each segment into
    # pipeline stages. A target stage with a lossy stage ANYWHERE downstream in
    # the same pipeline blocks — `| cat | tail` must not defeat the guard, while
    # pure pass-throughs (cat/tee) on their own stay allowed.
    
    # Rule 1's lossy set: ANY filter. git commit/push output is short when it works
    # and essential when it doesn't, so there is no legitimate reason to select
    # from it.
    # `[a-z]*grep` catches the family — egrep, fgrep, zgrep — which were slipping
    # through as the same tool under another name. It also matches `pgrep`/`rgrep`,
    # which do not filter piped stdin at all, so those over-block. Named here so a
    # future reader debugging that false positive finds the reasoning rather than
    # assuming a bug: over-blocking is the recoverable direction, and enumerating
    # the real family exactly would drift as new spellings appear.
    FILTERS = re.compile(r"(?i)^\s*(tail|head|[a-z]*grep|sed|awk)\b")
    
    # Rule 2's lossy set: TRUNCATORS ONLY — and the difference from FILTERS is the
    # entire design of this rule, not an oversight.
    #
    # head/tail discard by POSITION and cannot report what they dropped: the
    # incident was a red `lint` row sitting at the TOP of a check list that
    # `| tail -30` silently removed. grep/awk/jq select by PREDICATE, so their
    # emptiness is itself an answer — and the CORRECT query for the same command,
    # `gh pr checks N | awk -F'\t' '$2 != "pass"'`, is a filter whose whole purpose
    # is to surface failures. A guard that fires on the correct query gets routed
    # around, and a routed-around guard is worse than none.
    #
    # `sed` is blocked OUTRIGHT here, not only in its `-n` forms. The narrower rule
    # rested on a claim that is simply false: "without -n, sed prints every line".
    # `sed "5q"` quits after line 5 and is exactly `head -5`, with no -n anywhere.
    #
    # It cannot be distinguished by inspection either — the script is QUOTED, so by
    # the time this regex runs the stage reads `sed S` and the program is gone. The
    # choice is therefore block-all-sed or miss the truncating forms, and a
    # substitution piped off a gh read is rare enough that over-blocking it costs
    # one re-run.
    #
    # `awk` is NOT blocked, and that asymmetry is deliberate rather than an
    # oversight. `awk "NR<=5"` truncates identically and is equally invisible — but
    # blocking awk would block `awk -F'\t' '$2 != "pass"'`, the query this rule's
    # own message RECOMMENDS. A guard that fires on the query it tells you to use
    # is a guard people route around, which costs more than the gap. Named in the
    # scope-honesty note in the header rather than papered over.
    #
    # The -n arm is deliberately loose about WHERE and HOW the flag is written.
    # Requiring a standalone `-n` as the first token after `sed` missed every
    # ordinary variant — `sed -ne '5,20p'` and `sed -rn ...` (a `\b` cannot fire
    # mid-token, so the combined forms did not match at all) and `sed --posix -n`
    # (the flag was not first). Those truncate identically, so matching only the
    # tidiest spelling is a gap dressed as a rule.
    #
    # KNOWN OVER-BLOCK, accepted: `tail -n +5` prints from line 5 to the END and is
    # not a positional cut, but TRUNCATORS matches on the command name and does not
    # read arguments. Blocking it costs one re-run; teaching the guard to parse
    # arguments to permit some `tail` invocations adds a bypass surface to buy back
    # a rare convenience. Over-blocking is the recoverable direction.
    TRUNCATORS = re.compile(r"(?i)^\s*(head|tail|sed)\b")
    # Tolerate git global flags between `git` and the subcommand:
    # -C <path>, -c k=v, --no-pager, --git-dir=..., etc.
    # The trailing (?![-\w]) sits OUTSIDE the alternation so it guards both
    # branches: a plain \b would also match the plumbing subcommands
    # `git commit-tree` / `git commit-graph`, because `-` is a non-word
    # character and so a word boundary exists right before it. Piping those
    # through a filter swallows nothing this guard cares about. Guarding the
    # push branch also kills a `git push-all` false positive.
    #
    # Python's \w is Unicode-aware, so an ASCII-only ([^-a-zA-Z0-9_]|$) boundary
    # would agree with it on every real git invocation but not on a non-ASCII
    # suffix (`git commit日本語`). Deliberately NOT re.ASCII: that
    # flag narrows \s in the same pattern too, so a non-breaking space between
    # `git` and `commit` would stop matching and the guard would MISS a real
    # commit — failing open on a pasteable input to close a hypothetical one.
    GIT_TARGET = re.compile(r"(?i)\bgit(?:\s+-+[^-\s]\S*(?:\s+[^-\s]\S*)?)*\s+(commit|push)(?![-\w])")
    
    # BOTH RULES: the target hiding inside a command SUBSTITUTION. A `$(…)` or
    # backtick span nested in a QUOTED argument is erased whole by the quote strip
    # above while bash still executes it, so `echo "$(git commit -m x)" | tail`
    # reached the stage scan as `echo S | tail` and matched no target. The same
    # shape hides a gh READ from rule 2 — `echo "$(gh pr checks 2000)" | tail` — so
    # BOTH targets get the scan, not just git (the gh flag is built with
    # GH_READ_TARGET below, once it exists). The shared helper cleans each span
    # exactly as the top-level scan cleans the command (heredoc bodies off the whole
    # raw command first, then strip_quoted per span), so a quoted argument that
    # merely MENTIONS a target — `$(gh pr comment --body "git push …") | tail` — is
    # inert prose, not a false block. See substitution_spans_matching in
    # lib/shell_quotes.py for the boundaries.
    #
    # COMMAND-WIDE, NOT PER-STAGE, and that is an accepted OVER-BLOCK rather than an
    # oversight: substitution-span interiors are blanked before `strip_quoted` and
    # the chain/stage split (and quoted spans collapse to `S`), while
    # `substitution_spans_matching` scans `raw_cmd` as a whole without tying each
    # span back to the segment or stage that carried it. The consequence is that a
    # command holding BOTH a target-bearing substitution and any filtered pipeline
    # blocks, even when the two are in different segments. Over-blocking costs one
    # re-run without the pipe; the under-arm it replaces is a swallowed commit/push
    # failure or a truncated gh read, which is the whole reason this hook exists.
    # Pinned by the "quoted substitution hides the commit/target from the pipe scan"
    # cases in lossy-pipe-guard.probe.sh.
    #
    # Because offset-located, non-single-quoted span interiors are blanked before
    # segmentation, such a substitution is only ever read for a rule's target and
    # never fed to the chain or pipe splitters — a newline, `;`, `&&`, `||` or
    # `|` inside it belongs to that subshell, not to the outer command, and
    # treating it as a segment or stage boundary would invent boundaries bash
    # never runs. Spans that are unterminated or not locatable outside single
    # quotes remain in place.
    SPAN_CARRIES_GIT_TARGET = substitution_spans_matching(
        raw_cmd, lambda span: GIT_TARGET.search(span) is not None
    )
    
    # Rule 2's targets: gh READ commands whose output has to be seen whole.
    # Global flags may sit between `gh` and its subcommand, exactly as GIT_TARGET
    # already tolerates for git. Without this, `gh --repo owner/name pr checks |
    # tail` slipped past the whole rule — and `--repo`/`-R` is gh's standard way to
    # target another repo, not an exotic spelling.
    # `-+[^-\s]\S*` — any run of dashes followed by a MANDATORY non-dash — is what
    # keeps this pattern from backtracking catastrophically.
    #
    # The blowup came from `-{1,2}`: `--flag` reads as `--`+`flag` or `-`+`-flag`,
    # so a FAILING match re-partitioned every flag in the run, 2^n ways. Measured on
    # `git` plus N double-dash flags that never reach a subcommand: 20 flags 2.7s,
    # 60 flags did not finish inside 20 seconds. On a PreToolUse hook that is a
    # session hang, not a slow command. Requiring a non-dash after the dashes forces
    # the dash count, so there is nothing left to re-partition: 200 flags in 0.24ms,
    # 1000 in 1.3ms, every verdict unchanged.
    #
    # It was NOT the optional VALUE, checked by measuring the shapes separately:
    # single-dash flags WITH values run 0.6ms at 60. The earlier "a value may not
    # start with `-`" restriction was never the fix it was documented as.
    #
    # WHY NOT AN ATOMIC GROUP `(?>...)`, which is the obvious fix and was written
    # first: it needs Python 3.11. On anything older `re.compile` raises, python
    # exits non-zero, and the caller's `|| exit 0` silently ALLOWS the command —
    # a blocking guard disabled by interpreter version, which is this hook's own
    # bug class wearing a different hat. Ubuntu 22.04 still ships 3.10, and CI
    # (3.12) would never have caught it. The deterministic spelling needs no
    # version floor.
    #
    # A negative lookahead forbidding the flag VALUE from being the subcommand sat
    # here too and was REMOVED, because it was inert: it was required only to keep
    # the ATOMIC version from swallowing `commit` as `--no-pager`'s value, and with
    # ordinary backtracking restored it changed no verdict (including
    # `git --x commit`, the shape it literally described) and no timing at any size
    # from 60 to 1000 flags. It survived the atomic group's deletion by inertia and
    # kept a comment claiming a job it no longer did.
    #
    # KNOWN NARROWING, accepted: a bare `--` is no longer read as a flag, so
    # `git -- commit` stops matching. That is not a commit — git answers `unknown
    # option: --` and exits 129 (verified, not assumed) — so the old behaviour was
    # over-detecting a non-command.
    #
    # WHY THIS WENT UNMEASURED for a whole PR, since this comment once claimed the
    # opposite: the timing probe built its flags as `-x0 -x1 …` — SINGLE dash, so
    # `-{1,2}` has exactly one parse and the ambiguity is never reached — and on the
    # gh side placed them after the subcommand, where this group cannot consume them
    # at all. It measured a shape with no ambiguity in it and reported the pattern
    # safe. Both probes now use double-dash flags with values, positioned to reach
    # the group, and each is canaried by reverting the fix.
    GH_FLAGS = r"(?:\s+-+[^-\s]\S*(?:\s+[^-\s]\S*)?)*"
    GH_READ_PARTS = [
        r"\bgh" + GH_FLAGS + r"\s+pr\s+(checks|view)(?![-\w])",
        r"\bgh" + GH_FLAGS + r"\s+run\s+list(?![-\w])",
    ]
    # A project's READ wrappers, opted in through SYG_LOSSY_PIPE_GH_WRAPPERS
    # (see the header), each matched as an exact command token rather than a glob.
    # A `gh:[a-z-]+`-style glob was tried in the original and is too wide: it swept
    # in `gh:pr-edit`, a WRITE command whose output is a confirmation line, not a
    # list anyone must read whole, and blocked `gh:pr-edit --help | tail` for no
    # benefit. Rule 2 exists for reads whose rows can hide a failure; a write
    # command has no rows to lose.
    # DRIFT RISK, named rather than hidden: nothing ties the variable to the
    # project's actual wrapper registry, so a new READ wrapper is unprotected by
    # rule 2 until the project adds it to the list.
    # The boundaries are lookarounds rather than `\b` so a token that starts or
    # ends with a non-word character still anchors on the whole token.
    for _wrapper in os.environ.get("SYG_LOSSY_PIPE_GH_WRAPPERS", "").split():
        GH_READ_PARTS.append(r"(?<![-\w])" + re.escape(_wrapper) + r"(?![-\w])")
    # `gh api` is conditional, and the condition is not squeamishness: an api URL
    # is quoted, so the path segment naming comments/reviews has ALREADY been
    # replaced by the quote-stripping above and cannot be matched here. Deciding
    # this one arm from raw_cmd is what keeps the rule at the approved scope
    # (comment/review fetches) instead of every `gh api` call. It can only
    # over-match — a `--body` mentioning "reviews" alongside a piped `gh api` would
    # block — and over-matching here costs one re-run without the pipe.
    if re.search(r"(?i)\bcomments?\b|\breviews?\b", raw_cmd):
        GH_READ_PARTS.append(r"\bgh" + GH_FLAGS + r"\s+api(?![-\w])")
    GH_READ_TARGET = re.compile("(?i)" + "|".join(GH_READ_PARTS))
    
    # Rule 1's widened targets: the project's state-changing command words
    # (SYG_LOSSY_PIPE_STATE_CMDS, see the header). Same token-boundary shape as
    # the wrapper arms above — lookarounds rather than \b so a token that starts
    # or ends with a non-word character still anchors on the whole token — and
    # compiled only when the list is non-empty: an empty alternation would match
    # everything and block every piped command. The split is restricted to
    # space/tab/newline because the bash pre-filter's `read -a` parses the same
    # value on IFS — python's `.split()` would also divide on Unicode whitespace
    # (NBSP and friends), and a list separated that way would disagree between the
    # layers: python sees two tokens, the fast path sees one dead blob.
    _state_parts = [
        r"(?<![-\w])" + re.escape(_tok) + r"(?![-\w])"
        for _tok in re.split(r"[ \t\n]+", os.environ.get("SYG_LOSSY_PIPE_STATE_CMDS", ""))
        if _tok
    ]
    STATE_TARGET = re.compile("(?i)" + "|".join(_state_parts)) if _state_parts else None
    
    # Rule 3's targets: project check/probe suites and test runners, anchored at an
    # invocation position in the stage (stage start, after [;&|\n(] + whitespace, or
    # after an env/runner prefix) so a token mentioned in argument position (after
    # cat, wc, ls, grep, git log --) never matches. Disabled when
    # SYG_LOSSY_PIPE_SUITES=0 (default on).
    SUITE_RUNNER = (
        r"(?:[A-Za-z_][A-Za-z0-9_]*=\S*"
        r"|env(?![-\w=])(?:\s+-+[^-\s]\S*)*"
        r"|timeout(?![-\w=])\s+\S+"
        r"|time(?![-\w=])"
        r"|(?:bash|sh|python3?|uv|uvx|npx|pnpm|npm|yarn)(?![-\w=])(?:\s+-+[^-\s]\S*)*(?:\s+(?:run|exec)(?![-\w=]))?"
        r")"
    )
    # Runners that answer --help/-h/--version without running tests. A `.probe.sh`
    # script mostly ignores its arguments, so it is a suite target but not one of these.
    # A runner or probe script may sit under a home prefix (`~/`, `$HOME/`, `${HOME}/`)
    # followed by any path, and it is judged the same as a bare runner.
    _SUITE_FLAG_RUNNERS = (
        r"(?:(?:~|\$HOME|\$\{HOME\})/)?(?:[A-Za-z0-9._/-]+/)?(?:run-probes(?:\.sh)?|pytest|vitest|jest)"
        r"|cargo\s+test"
        r"|go\s+test"
    )
    _SUITE_PREFIX = r"(?i)(?:^|[;&|\n(])\s*(?:" + SUITE_RUNNER + r"\s+)*(?<![-\w])(?:"
    SUITE_TARGET = re.compile(
        _SUITE_PREFIX + _SUITE_FLAG_RUNNERS + r"|(?:(?:~|\$HOME|\$\{HOME\})/)?[A-Za-z0-9._/-]*\.probe\.sh" + r")(?![-\w])"
    )
    SUITE_FLAG_RUNNER = re.compile(_SUITE_PREFIX + _SUITE_FLAG_RUNNERS + r")(?![-\w])")
    PROBE_SCRIPT = re.compile(r"(?i)(?<![-\w])[A-Za-z0-9._/-]*\.probe\.sh(?![-\w])")
    SUITES_ENABLED = os.environ.get("SYG_LOSSY_PIPE_SUITES", "1") != "0"
    
    # A help or version read of a suite runs no tests (TASK-103). It counts only
    # when the stage itself names a flag-honouring runner and no probe script: a
    # probe script runs in full whatever its arguments, and a suite carried in by a
    # substitution span is not this stage's read.
    SUITE_INFO_READ = re.compile(r"(?<![-\w])(?:--help|-h|--version)(?![-\w=])")
    
    
    def suite_info_read(stage):
        """True when the stage is a help or version read of a flag-honouring runner."""
        return (
            SUITE_INFO_READ.search(stage) is not None
            and SUITE_FLAG_RUNNER.search(stage) is not None
            and PROBE_SCRIPT.search(stage) is None
        )
    
    # Rule 4's targets: a long-job runner's `run` verb (`run NAME [options] --
    # CMD`), anchored at an invocation position like the suite rule so a token in
    # argument position (`echo long-job run | grep run`) never matches. Runner
    # names are exactly the set lib/long_job_chain.py's runner_names() builds:
    # `long-job` plus the basename of the FIRST word of SYG_LONG_JOB_CMD, so a
    # machine that renames the runner keeps its refusals protected under the new
    # name. Disabled when SYG_LOSSY_PIPE_JOBS=0 (default on); the lossy set is
    # FILTERS (any filter), like the git rule — the runner's output is short when
    # it works and essential when it doesn't.
    _job_names = {"long-job"}
    _job_words = os.environ.get("SYG_LONG_JOB_CMD", "").split()
    if _job_words:
        _job_alias = _job_words[0].rsplit("/", 1)[-1]
        if _job_alias:
            _job_names.add(_job_alias)
    JOB_TARGET = re.compile(
        r"(?i)(?:^|[;&|\n(])\s*(?:" + SUITE_RUNNER + r"\s+)*"
        r"(?<![-\w])(?:(?:~|\$HOME|\$\{HOME\})/)?(?:[A-Za-z0-9._/-]+/)?(?:"
        + "|".join(re.escape(n) for n in sorted(_job_names))
        + r")\s+run(?![-\w])"
    )
    JOBS_ENABLED = os.environ.get("SYG_LOSSY_PIPE_JOBS", "1") != "0"
    
    # The gh and suite halves of the substitution scan (see SPAN_CARRIES_GIT_TARGET
    # above for the full reasoning and the accepted command-wide over-block).
    # Symmetric with git: `echo "$(gh pr checks 2000)" | tail` truncates a gh read
    # exactly as the direct pipe would, and without this the captured read hides
    # from the stage scan. Pinned by "quoted substitution hides the gh read from the
    # pipe scan" in lossy-pipe-guard.probe.sh.
    SPAN_CARRIES_GH_TARGET = substitution_spans_matching(
        raw_cmd, lambda span: GH_READ_TARGET.search(span) is not None
    )
    SPAN_CARRIES_SUITE_TARGET = (
        substitution_spans_matching(
            raw_cmd, lambda span: SUITE_TARGET.search(span) is not None
        )
        if SUITES_ENABLED
        else False
    )
    SPAN_CARRIES_JOB_TARGET = (
        substitution_spans_matching(
            raw_cmd, lambda span: JOB_TARGET.search(span) is not None
        )
        if JOBS_ENABLED
        else False
    )
    SPAN_CARRIES_STATE_TARGET = (
        substitution_spans_matching(
            raw_cmd, lambda span: STATE_TARGET.search(span) is not None
        )
        if STATE_TARGET is not None
        else False
    )
    SPAN_TARGET_HITS = {
        "git": SPAN_CARRIES_GIT_TARGET,
        "gh": SPAN_CARRIES_GH_TARGET,
        "suite": SPAN_CARRIES_SUITE_TARGET,
        "job": SPAN_CARRIES_JOB_TARGET,
        "state": SPAN_CARRIES_STATE_TARGET,
    }
    
    # (target, lossy-stage, rule-name). Different lossy sets and banners are why
    # this is a list of triples rather than one target regex: rule 1 blocks any
    # filter, rules 2 and 3 block only truncation with family-specific remedies.
    RULES = [(GIT_TARGET, FILTERS, "git"), (GH_READ_TARGET, TRUNCATORS, "gh")]
    if SUITES_ENABLED:
        RULES.append((SUITE_TARGET, TRUNCATORS, "suite"))
    if JOBS_ENABLED:
        RULES.append((JOB_TARGET, FILTERS, "job"))
    if STATE_TARGET is not None:
        RULES.append((STATE_TARGET, FILTERS, "state"))
    
    # A leading REDIRECT does not stop a stage from being a filter. `git push |
    # 2>&1 tail -20` is valid bash and identical in effect to putting the redirect
    # before the pipe, but the stage text then starts with `2>&1` and the anchored
    # FILTERS/TRUNCATORS patterns miss it entirely — a bypass of rule 1's "any
    # filter blocks" guarantee. Stripping is the safe direction: it can only make a
    # stage MORE likely to match.
    REDIRECT_PREFIX = re.compile(r"^\s*(?:\d*[<>]{1,2}&?\d*\s*)+")
    
    
    def stage_head(stage):
        """The stage with any leading redirections removed, for command matching."""
        return REDIRECT_PREFIX.sub("", stage, count=1)
    
    
    def pipeline_block(text, outer=False):
        """The rule name a target→lossy-stage pairing in text blocks under, else None.
    
        outer=True additionally credits the command-wide span targets
        (SPAN_TARGET_HITS); an interior scan must not, because a span holding
        another span is that inner subshell's own text.
        """
        # The `|&` shorthand is normalized on the outer command before its split;
        # interior scans need the same treatment or a `|&` stage escapes the lossy
        # match (stage_head strips only < / > redirects).
        text = text.replace("|&", "|")
        for segment in re.split(r"&&|\|\||;|\n", text):
            stages = segment.split("|")
            for i, stage in enumerate(stages[:-1]):
                for target, lossy, name in RULES:
                    hit = target.search(stage) or (outer and SPAN_TARGET_HITS.get(name, False))
                    if hit and name == "suite" and suite_info_read(stage):
                        continue
                    if hit and any(lossy.match(stage_head(later)) for later in stages[i + 1 :]):
                        return name
        return None
    
    
    # Rule 5: gate status piped away. Needs the chain operators KEPT (pipeline_block
    # discards them), so it walks its own split. Outer command only.
    GATES_ENABLED = os.environ.get("SYG_LOSSY_PIPE_GATES", "1") != "0"
    _gate_parts = [
        r"(?<![-\w])" + re.escape(_tok) + r"(?![-\w])"
        for _tok in re.split(
            r"[ \t\n]+",
            os.environ.get("SYG_LOSSY_PIPE_GATE_CMDS", "mem-gate load-gate gate-run claude-usage"),
        )
        if _tok
    ]
    GATE_TARGET = re.compile("(?i)" + "|".join(_gate_parts)) if (GATES_ENABLED and _gate_parts) else None
    # `set` flags ending in `o pipefail` (`set -o pipefail`, `set -euo pipefail`,
    # `set -o errexit -o pipefail`).
    PIPEFAIL_SET = re.compile(r"(?<![-\w])set(?:\s+[^\s;&|]+)*?\s+-[A-Za-z]*o\s+pipefail(?![-\w])")
    # A segment whose first word (after an optional `!`) makes the pipeline a condition,
    # also as the first statement of a block body (`do if gate; then ...`).
    COND_LEAD = re.compile(r"(?i)^\s*(?:(?:then|do|else)\s+)*(?:if|elif|while|until)(?![-\w])")
    # A segment that is only a closing brace: `{ gate | tail -1; } && cmd`.
    BARE_CLOSE_BRACE = re.compile(r"^\s*[})]\s*$")
    # `|| true` / `|| :` right after a gate pipeline swallows its status on
    # purpose (the read is advisory); it is not a consumer.
    NOOP_SEGMENT = re.compile(r"^\s*(?:true|:)\s*$")
    # keep-tail loses no output, so no lossy set lists it, but its exit status
    # hides the gate's as any filter's does.
    KEEP_TAIL = re.compile(r"^\s*(?:\S*/)?keep-tail(?![-\w])")


    def gate_block(text):
        """True when a listed gate is piped into a filter whose status is consumed."""
        if GATE_TARGET is None:
            return False
        text = text.replace("|&", "|")
        parts = re.split(r"(&&|\|\||;|\n)", text)
        before = ""
        for idx in range(0, len(parts), 2):
            segment = parts[idx]
            nxt = parts[idx + 1] if idx + 1 < len(parts) else ""
            stages = segment.split("|")
            lead = segment.lstrip()
            if lead.startswith("!"):
                lead = lead[1:]
            by_operator = nxt in ("&&", "||")
            if nxt == "||" and idx + 2 < len(parts) and NOOP_SEGMENT.match(parts[idx + 2]):
                # `gate | grep -c x || true`: not consumed unless the status then
                # flows on into another `&&`/`||` (`|| true && go`).
                after_noop = parts[idx + 3] if idx + 3 < len(parts) else ""
                by_operator = after_noop in ("&&", "||")
            consumed = by_operator or COND_LEAD.match(lead) is not None
            # `{ gate | tail; } && cmd`: the brace group's closing `}` is its own
            # segment, and the chain operator after it consumes the status.
            if not consumed and nxt in (";", "\n") and idx + 3 < len(parts):
                consumed = BARE_CLOSE_BRACE.match(parts[idx + 2]) is not None and parts[idx + 3] in ("&&", "||")
            if consumed and not PIPEFAIL_SET.search(before):
                for i, stage in enumerate(stages[:-1]):
                    if GATE_TARGET.search(stage) and any(
                        FILTERS.match(stage_head(later)) or KEEP_TAIL.match(stage_head(later))
                        for later in stages[i + 1 :]
                    ):
                        return True
            before += segment + nxt
        return False
    
    
    # Rule 5 sub-check (TASK-439): a gate whose verdict a `;` or newline throws
    # away before a launch. `<gate> | tail -1; <launch>` and `<gate>; <launch>`
    # run the launch whatever the gate said.
    GATE_DISCARDS_ENABLED = os.environ.get("SYG_LOSSY_PIPE_GATE_DISCARDS", "1") != "0"
    # A launch is a suite or long-job target (compiled above, used here whether or
    # not their own family toggles are on), or a command word the machine lists in
    # SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS (unset and set-but-empty both: no extras).
    # A listed word whose next word only reads (`<launch> status RUN`) is no launch.
    _launch_parts = [
        re.escape(_tok)
        for _tok in re.split(r"[ \t\n]+", os.environ.get("SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS", ""))
        if _tok
    ]
    LAUNCH_EXTRA = (
        re.compile(
            r"(?i)(?:^|[;&|\n(])\s*(?:" + SUITE_RUNNER + r"\s+)*(?:[A-Za-z0-9._/-]+/)?(?<![-\w])(?:"
            + "|".join(_launch_parts)
            + r")(?![-\w])(?!\s+(?:status|wait|results|list|show|logs?|help|--help|-h|--version)(?![-\w]))"
        )
        if _launch_parts
        else None
    )
    # A stage whose FIRST word is a gate: after optional `!`, group openers and
    # env assignments, with an optional path prefix (`./bin/mem-gate`).
    GATE_FIRST_WORD_PREFIX = re.compile(r"^\s*(?:!\s*)?(?:[{(]\s*)*(?:[A-Za-z_]\w*=\S*\s+)*(?:\S*/)?")
    # `set` flags that turn errexit on: `-e`, `-eu`, `-euo pipefail`, `-o errexit`.
    ERREXIT_SET = re.compile(
        r"(?<![-\w])set(?:\s+[^\s;&|]+)*?\s+(?:-[A-Za-z]*e[A-Za-z]*|-o\s+errexit)(?![-\w])"
    )
    # A read that captures or tests the gate's status: an assignment (`rc=$?`),
    # or `$?` inside `[ ]`, `[[ ]]`, `test` or `(( ))`. `echo $?` only prints it.
    STATUS_CAPTURE = re.compile(
        r"^\s*(?:(?:(?:local|declare|typeset|export|readonly)\s+(?:-\w+\s+)*)?"
        r"[A-Za-z_]\w*=\$(?:\?|\{\?\})"
        r"|!?\s*(?:\[\[?|test(?![-\w])|\(\()[^;&|]*\$(?:\?|\{\?\}))"
    )
    # PIPESTATUS is the only status read that sees a piped gate's own exit code.
    STATUS_PIPESTATUS = re.compile(r"PIPESTATUS")
    # A segment led by `exit` or `return`: what a `|| exit 1` guard runs.
    EXIT_LEAD = re.compile(r"^\s*(?:exit|return)(?![-\w])")
    # Keywords (and a `!`) that lead a segment but are not its command: the
    # condition or body of an `if`/`while`/`for` block. Stripped before a segment
    # is read for a launch or a status test.
    BLOCK_LEAD = re.compile(r"(?i)^\s*(?:!\s*)?(?:(?:if|elif|while|until|then|do)(?![-\w])\s*)*")
    
    
    def _block_body(segment):
        """The segment without its leading `!` and block keywords."""
        return segment[BLOCK_LEAD.match(segment).end() :]
    
    
    BRACE_OPEN = re.compile(r"^\s*\{(?=\s)")
    
    
    def _group_exits(segs, start):
        """True when segs[start] opens a bare `{ ...; }` group holding an exit or
        return. A `( ... )` subshell never counts: its exit leaves the outer shell
        running. One level only: the walk ends at the first closing brace."""
        if not BRACE_OPEN.match(segs[start][0]):
            return False
        for idx in range(start, len(segs)):
            text = segs[idx][0]
            if idx == start:
                text = BRACE_OPEN.sub("", text, count=1)
            if EXIT_LEAD.match(_block_body(text)):
                return True
            # A group's `}` starts its own statement; `${x}` is not a closer.
            if BARE_CLOSE_BRACE.match(text):
                return False
        return False
    
    
    def _reads_status(segment, piped):
        """True when segment captures or tests the gate's status. After a piped
        gate `$?` is the last stage's status, so only PIPESTATUS counts."""
        if STATUS_PIPESTATUS.search(segment):
            return True
        return not piped and STATUS_CAPTURE.match(segment) is not None
    
    
    def _launch_start(segment):
        """Offset of the launch word in segment, or None when it is not a launch."""
        hits = []
        m = SUITE_TARGET.search(segment)
        if m and not suite_info_read(segment):
            hits.append(m.start())
        m = JOB_TARGET.search(segment)
        if m:
            hits.append(m.start())
        if LAUNCH_EXTRA is not None:
            m = LAUNCH_EXTRA.search(segment)
            if m:
                hits.append(m.start())
        return min(hits) if hits else None
    
    
    def _gate_stage_piped(segment):
        """None when no stage of segment starts with a gate word, else whether the
        first such stage feeds a later stage (a piped gate)."""
        stages = segment.split("|")
        for i, stage in enumerate(stages):
            pre = GATE_FIRST_WORD_PREFIX.match(stage)
            if pre and GATE_TARGET.match(stage, pre.end()):
                return i < len(stages) - 1
        return None
    
    
    def gate_discard_block(text):
        """True when a listed gate's verdict is discarded by `;`/newline before a launch."""
        if GATE_TARGET is None or not GATE_DISCARDS_ENABLED:
            return False
        text = text.replace("|&", "|")
        parts = re.split(r"(&&|\|\||;|\n)", text)
        segs = [(parts[k], parts[k + 1] if k + 1 < len(parts) else "") for k in range(0, len(parts), 2)]
        before = ""
        for i, (segment, term) in enumerate(segs):
            prior = before
            before += segment + term
            # Walk the and-or list the gate heads (segments joined by `&&`/`||`) to
            # its `;`/newline end: that end is where the verdict is dropped.
            end = i
            while segs[end][1] in ("&&", "||") and end + 1 < len(segs):
                end += 1
            if segs[end][1] not in (";", "\n"):
                continue
            lead = segment.lstrip()
            if lead.startswith("!"):
                lead = lead[1:]
            if COND_LEAD.match(lead):
                continue
            # A gate in a `then`/`do` body is read like any other statement.
            piped = _gate_stage_piped(_block_body(segment))
            if piped is None:
                continue
            # The last statement of a bare group whose closer feeds `&&`/`||` is
            # rule 5's consumed case, not a discard.
            if end + 1 < len(segs) and BARE_CLOSE_BRACE.match(segs[end + 1][0]) and segs[end + 1][1] in ("&&", "||"):
                continue
            # errexit does not fire on a failure inside an and-or list (bar its
            # last command), so it covers only a gate that is the whole list.
            # A `!`-negated gate flips the status errexit sees: no exemption.
            negated = segment.lstrip().startswith("!")
            errexit_on = ERREXIT_SET.search(prior) and (not piped or PIPEFAIL_SET.search(prior))
            if end == i and not negated and errexit_on:
                continue
            # The list honours the verdict when a `||` is followed by `exit` or
            # `return`, or when a status read sits inside it. A launch right
            # after a `&&` inside it is guarded too, but launches AFTER the list
            # are still scanned; a launch after `||` runs exactly on a STOP.
            honoured = False
            for k in range(i, end + 1):
                if k > i:
                    body = _block_body(segs[k][0])
                    is_launch = _launch_start(body) is not None
                    if is_launch and segs[k - 1][1] == "||":
                        return True
                    if not is_launch and _reads_status(body, piped):
                        honoured = True
                        break
                if segs[k][1] == "||" and (
                    EXIT_LEAD.match(segs[k + 1][0]) or _group_exits(segs, k + 1)
                ):
                    honoured = True
                    break
            if honoured:
                continue
            for j in range(end + 1, len(segs)):
                later = _block_body(segs[j][0])
                start = _launch_start(later)
                if start is not None:
                    if not _reads_status(later[:start], piped):
                        return True
                    break
                if _reads_status(later, piped):
                    break
        return False
    
    
    # A substitution interior is a pipeline bash actually runs, and blanking hides
    # it from the stage split below (`x=$(git push 2>&1 | tail -5)` used to block
    # because the inner pipe stayed visible). Scan every captured interior with the
    # same rules BEFORE the outer verdict; this also closes the older quoted-form
    # gap (`echo "$(git push | tail)"`), which strip_quoted erased on main too.
    # Each interior is blanked AGAIN before its scan: a span nested inside it
    # carries its own newlines and operators, and pipeline_block's textual chain
    # split would otherwise invent a boundary inside the interior exactly as it
    # once did at the top level (`x=$(git push $(echo a NEWLINE echo b) | tail -5)`).
    # The interiors the blanking removes are queued and scanned in their own
    # right — blanking `$(cat $(git push | tail -5))` down to `cat $(X)` would
    # otherwise erase the pairing it exists to catch. Overrun-skipped interiors
    # are scanned as captured: an over-long interior can only over-block (one
    # re-run without the pipe), never under-block. Quoted text inside an interior
    # is data, not code — strip it exactly like the outer scan does, so a commit
    # message quoting a push pipe stays prose.
    # The queue is DEPTH-CAPPED at the lib's MAX_WRAPPER_DEPTH: every
    # queued interior re-blanks and re-scans its own full text, so `$(`×N nesting
    # was quadratic — N=20000 did not finish inside 120 s, and a hook timeout
    # fails open. Past the cap the interior is scanned UNBLANKED instead, one
    # linear pass over the whole remaining text:
    # blanking there erased the nested spans with no queue left to surface them,
    # which made DEPTH alone decide whether the innermost pipeline is seen. Now
    # it is seen at any depth; only the per-level re-blanking stops.
    # Known residual of that unblanked pass: a nested span inside the
    # past-cap interior keeps its raw newlines, so a multi-line span there can
    # still invent a chain boundary and split a pipeline again —
    # `x=$(a $(b $(c $(d $(e $(git push $(echo a\necho b) | tail -5))))))`
    # separates the push from its tail. Exotic (needs nesting past the cap), and
    # still stronger than no nested scan at all.
    _pending = [(interior, 0) for interior in _span_interiors]
    _i = 0  # index pointer: pop(0) is O(n) per interior on span-dense inputs
    while _i < len(_pending):
        _interior, _depth = _pending[_i]
        _i += 1
        if _depth < MAX_WRAPPER_DEPTH:
            _blanked, _nested_interiors = _blank_spans(_interior)
            _pending.extend((s, _depth + 1) for s in _nested_interiors)
        else:
            _blanked = _interior
        _body = strip_quoted(_blanked)
        if _body is None:
            _body = _blanked
        _inner = pipeline_block(_body)
        if _inner:
            return "block:" + _inner
    
    name = pipeline_block(cmd, outer=True)
    if not name and gate_block(cmd):
        name = "gate"
    elif not name and gate_discard_block(cmd):
        name = "gate-discard"
    if name:
        return "block:" + name
    return "ok"

# The seven block banners, the old wrapper's stderr heredocs plus the keep-tail lines (the
# `case`/`elif` ladder keyed on the verdict token; anything else allowed).

_BANNERS = {}
_BANNERS["block:git"] = r"""
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — commit/push output filtered
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This command pipes `git commit` or `git push` output through a filter
(tail/head/grep/sed/awk). That shape has repeatedly swallowed hook
rejections (commitlint subject-case, pre-push gates) — the failure
scrolls away, a chained push lands nothing ("Everything up-to-date")
or an empty branch.

Per the seyag rules (rules/core.md § Lossy steps are for known
output shapes):
  - Run `git commit` / `git push` with UNFILTERED output. It is short
    when things work and essential when they don't.
  - Or pipe into `keep-tail N`: prints the last N lines, saves the rest.

This block stopped the WHOLE command: nothing in its && chain ran,
including any `git add` or test step before the commit. Re-run the
full chain with no pipe after any commit/push step.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
"""
_BANNERS["block:suite"] = r"""
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — check-suite output truncated
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This pipes a check/probe or test suite into head/tail/sed — a
positional cut, which drops earlier failing rows and cannot tell you
what it discarded.

Truncation is blocked; SELECTION is not. Pipe into a predicate, or
redirect to a file and read it whole:

  pytest -q | grep -E '^(FAILED|ERROR)'
  pytest -q > "${CLAUDE_JOB_DIR:-/tmp}/suite-$$.out" 2>&1; rc=$?; cat "${CLAUDE_JOB_DIR:-/tmp}/suite-$$.out"; echo "rc=$rc"

Or pipe into `keep-tail N`: prints the last N lines, saves the rest.
Or run the suite unfiltered. A project that does not want this family
sets syg_lossy_pipe_suites = 0 in .claude/seyag.toml
(or SYG_LOSSY_PIPE_SUITES=0 in settings.json env).
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
"""
_BANNERS["block:job"] = r"""
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — long-job runner output filtered
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This pipes a long-job runner's `run` verb (long-job, or the runner
SYG_LONG_JOB_CMD names) through a filter (tail/head/grep/sed/awk).
The runner prints its refusals (a memory gate, a lock, a bad name)
before the job starts; a filter can drop that line, and "no output"
then reads as "running fine".

  - Run it UNFILTERED. Its output is short when it works and
    essential when it doesn't.
  - Or pipe into `keep-tail N`: prints the last N lines, saves the rest.
  - To filter the job's own output, filter inside the job
    (`... run NAME -- bash -c 'CMD | grep X'`) or filter its log
    afterwards.

This block stopped the WHOLE command: nothing in its && chain ran.
A project that does not want this family sets
syg_lossy_pipe_jobs = 0 in .claude/seyag.toml
(or SYG_LOSSY_PIPE_JOBS=0 in settings.json env).
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
"""
_BANNERS["block:gate"] = r"""
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — gate status piped away
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This pipes a LISTED gate (SYG_LOSSY_PIPE_GATE_CMDS) into a filter
(tail/head/grep/sed/awk) whose exit status then feeds `&&`, `||` or an
`if`/`while` condition. Without `pipefail` the `&&` reads the FILTER's
exit code (0), not the gate's, so the next command runs past a gate STOP.

Safe shapes:
  - Run the gate unpiped:   <gate> && <cmd>
  - Capture, then filter:
      out=$(<gate>); rc=$?; printf '%s\n' "$out" | tail -1; [ $rc -eq 0 ] && <cmd>
  - Or run `set -o pipefail;` first in the same command.

A project that does not want this family sets
syg_lossy_pipe_gates = 0 in .claude/seyag.toml
(or SYG_LOSSY_PIPE_GATES=0 in settings.json env); the gate word list is
SYG_LOSSY_PIPE_GATE_CMDS.
This block stopped the WHOLE command: nothing in its && chain ran.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
"""
_BANNERS["block:gate-discard"] = r"""
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — gate verdict discarded before a launch
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
A LISTED gate (SYG_LOSSY_PIPE_GATE_CMDS) is followed by `;` or a
newline and then a launch (a suite, a long-job run, or a word in
SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS). `;` throws the gate's exit code
away, so the launch runs past a gate STOP. A pipe into a filter
(`<gate> | tail -1; <launch>`) discards it the same way.

Safe shapes:
  - Chain on the verdict:   <gate> && <launch>
  - Stop on a STOP:         <gate> || exit 1; <launch>
  - Capture and test it:    <gate>; rc=$?; [ $rc -eq 0 ] && <launch>
      piped: <gate> | tail -1; [ ${PIPESTATUS[0]} -eq 0 ] && <launch>
  - Or run `set -e;` first (plus `set -o pipefail;` when the gate is
    piped) in the same command.

A project that does not want this check sets
syg_lossy_pipe_gate_discards = 0 in .claude/seyag.toml
(or SYG_LOSSY_PIPE_GATE_DISCARDS=0 in settings.json env); extra launch
words go in SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS.
This block stopped the WHOLE command: nothing in it ran.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
"""
_BANNERS["block:state"] = r"""
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — state-changing command output filtered
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This pipes a LISTED state-changing command (SYG_LOSSY_PIPE_STATE_CMDS)
through a filter (tail/head/grep/sed/awk). A state-changing CLI prints
its refusals — a usage error, a gate, a dry-run verdict — into output
that is short when it works and essential when it doesn't; a filter can
turn that failure into "no output", which reads as success.

  - Run it UNFILTERED and read the whole output.
  - A command that is not state-changing does not belong in the list;
    remove its token from SYG_LOSSY_PIPE_STATE_CMDS instead of piping.
  - A token that is only prose here (`echo run db:seed | tail`) is inert
    once quoted: `echo "run db:seed" | tail` passes.

This block stopped the WHOLE command: nothing in its && chain ran.
Re-run the full chain with no pipe after the state-changing step.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
"""
_BANNERS["block:gh"] = r"""
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — gh read output truncated
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This pipes a `gh` READ command into head/tail/sed — a positional
cut, which cannot tell you what it dropped. `gh pr checks N | tail -30`
cut a red `lint` row off the TOP of the list and a FAILING release PR
was reported as green.

Truncation is blocked; SELECTION is not. Use a predicate, whose
emptiness is itself an answer:

  gh pr checks N | awk -F'\t' '$2 != "pass"'     # only non-passing rows
  gh pr checks N | grep -v pass                   # same idea, cruder
  gh api ... --jq '...'                           # select server-side

Or pipe into `keep-tail N`: prints the last N lines, saves the rest.
Or just run it unfiltered and read the whole thing.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
"""

def _fields(payload_text):
    """(tool_name, command), or None wherever the old jq reads exited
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


def _mentions_gate(text):
    """The wrapper's bash mentions_gate on the decoded command: True when
    SYG_LOSSY_PIPE_GATES is on and the text names a listed gate word. Same
    `-` (not `:-`) default as the wrapper's array, so a set-but-empty knob
    means no gate tokens. Substring, not word-anchored, and case-INSENSITIVE
    (the wrapper's gate match was case-insensitive at the fork boundary via
    its file-global `shopt -s nocasematch`; here it guards _scan, whose
    GATE_TARGET compiles with (?i), so the lowercase compare is what keeps
    False a guarantee that the gate rules cannot fire)."""
    if os.environ.get("SYG_LOSSY_PIPE_GATES", "1") == "0":
        return False
    gates = os.environ.get(
        "SYG_LOSSY_PIPE_GATE_CMDS", "mem-gate load-gate gate-run claude-usage")
    text = text.lower()
    return any(tok and tok in text
               for tok in (t.lower() for t in re.split(r"[ \t\n]+", gates)))


def _mentions_target(text):
    """The wrapper's bash mentions_target on the decoded command: True when
    the text could carry a rule's target. Superset on purpose — every rule
    regex needs its token literal(s) present in this order, so a False here
    guarantees the structural scan allows. Case-INSENSITIVE for the same
    reason as _mentions_gate: the scanner compiles every target with (?i),
    while the wrapper's fast-path globs guarded only the fork boundary and
    ran under its file-global `shopt -s nocasematch` (lossy-pipe-guard.sh:250),
    so the effective match there was case-insensitive too. One deliberate
    widening from the wrapper's glob:
    `cargo test` / `go test` use the scanner's `\\s+` rather than bash's
    literal-space glob, which would have excluded a multi-space spelling the
    scanner still blocks (verdict preservation outranks wrapper fidelity; the
    wrapper keeps its literal form). The knobs (SUITES, JOBS, GATES via
    _mentions_gate, the token lists) are read per call, like _scan's own env
    reads — the event bundle restores env around each member."""
    text = text.lower()
    for first, second in (("git", "commit"), ("git", "push"),
                          ("gh", "pr"), ("gh", "run"), ("gh", "api")):
        at = text.find(first)
        if at != -1 and second in text[at + len(first):]:
            return True
    if os.environ.get("SYG_LOSSY_PIPE_SUITES", "1") != "0":
        for tok in ("run-probes", ".probe.sh", "pytest", "vitest", "jest"):
            if tok in text:
                return True
        if re.search(r"(?:cargo|go)\s+test", text):
            return True
    if os.environ.get("SYG_LOSSY_PIPE_JOBS", "1") != "0":
        if "long-job" in text:
            return True
        words = os.environ.get("SYG_LONG_JOB_CMD", "").split()
        if words:
            alias = words[0].rsplit("/", 1)[-1]
            if alias and alias.lower() in text:
                return True
    for tok in os.environ.get("SYG_LOSSY_PIPE_GH_WRAPPERS", "").split():
        if tok and tok.lower() in text:
            return True
    for tok in re.split(r"[ \t\n]+", os.environ.get("SYG_LOSSY_PIPE_STATE_CMDS", "")):
        if tok and tok.lower() in text:
            return True
    return _mentions_gate(text)


def _prefilter_allows(cmd):
    """The wrapper's decoded-command short-circuit (which bundle mode never
    runs): the structural scan only runs for commands that could possibly be
    guilty — a pipe AND a rule's target, or (only when the gate-discard
    sub-check is enabled) a `;`/newline chain AND a listed gate word. True ->
    check() allows immediately. Exclusion is safe on raw bytes: the quote and
    heredoc strippers inside _scan only mask or remove text, never add a
    pipe, a `;`/newline terminator, or a rule's target token, so a command
    without them cannot reach any block verdict."""
    if "|" in cmd:
        return not _mentions_target(cmd)
    if ";" in cmd or "\n" in cmd:
        return not (os.environ.get("SYG_LOSSY_PIPE_GATE_DISCARDS", "1") != "0"
                    and _mentions_gate(cmd))
    return True


# The rewrite (SYG_LOSSY_PIPE_REWRITE=1): `| tail -5` becomes `| keep-tail 5`
# (bin/keep-tail prints the same lines and saves the rest). Only these rules
# lose OUTPUT, which keep-tail gives back; the gate rules lose an exit status,
# and a listed state command is the project's own call.
_REWRITABLE = ("block:git", "block:gh", "block:suite", "block:job")
# Any of these in command text (quoted text is masked) means a group, a
# substitution, a function or a brace word: the pipe's status or output may
# feed something this reader does not follow.
_REWRITE_GROUPING = re.compile(r"[(){}`]")
_REWRITE_KEYWORD = re.compile(
    r"(?:^|[;&|\n])[ \t]*(?:if|elif|while|until|for|case|select|then|do|else"
    r"|function|coproc|time|!|exec)(?![^\s;&|<>])"
)
# A command that changes PATH may leave the shell unable to find keep-tail,
# which would lose the output. Read on the raw text: `export "PATH=x"` counts.
_REWRITE_PATH = re.compile(r"(?<!\w)PATH\+?=")
_REWRITE_STAGE = re.compile(
    r"(?<![|>])\|&?[ \t]*(?P<words>(?P<name>tail|head)"
    r"(?:[ \t]+(?:-n[ \t]*|--lines=|--lines[ \t]+|-)(?P<count>[1-9][0-9]{0,4}))?)"
    r"[ \t]*(?=\Z|\n|;(?![;&]))"
)
# Each candidate costs one more _scan, and a hook that runs out of time allows.
_REWRITE_MAX_STAGES = 8
_REWRITE_MAX_CHARS = 100000


def _escaped(text, at):
    """True when the character at `at` follows an odd run of backslashes."""
    start = at
    while start > 0 and text[start - 1] == "\\":
        start -= 1
    return (at - start) % 2 == 1


def _rewrite(cmd):
    """`cmd` with one final `tail`/`head` stage swapped for `keep-tail`, every
    other character as it was, or None when no single swap makes _scan pass or
    the command has a shape this reader does not follow (the caller blocks)."""
    if len(cmd) > _REWRITE_MAX_CHARS or _REWRITE_PATH.search(cmd):
        return None
    if "unset" in cmd and re.search(r"(?<!\w)PATH(?!\w)", cmd):
        return None
    view = masked_view(cmd)
    if _REWRITE_GROUPING.search(view) or _REWRITE_KEYWORD.search(view):
        return None
    # A quote or heredoc left open: its text is data, but the view shows it as
    # commands, so an edit could land inside a message.
    if any(ch in "'\"" and not _escaped(view, i) for i, ch in enumerate(view)):
        return None
    if len(_strip_heredoc(cmd)[1]) != len(heredoc_openers(cmd)):
        return None
    stages = [m for m in _REWRITE_STAGE.finditer(view) if not _escaped(view, m.start())]
    if len(stages) > _REWRITE_MAX_STAGES:
        return None
    for m in stages:
        flag = "--head " if m.group("name") == "head" else ""
        swapped = (cmd[: m.start("words")] + "keep-tail " + flag + (m.group("count") or "10")
                   + cmd[m.end("words") :])
        if _scan(swapped) == "ok":
            return swapped
    return None


def _rewrite_output(payload_text):
    """The stdout beside a block: the whole tool_input with only its command
    rewritten, as hookSpecificOutput.updatedInput, or "". run.sh's event merge
    alone turns it into a rewrite; everywhere else exit 2 still blocks. Any
    error here keeps the plain block: raising would let the command run."""
    try:
        # A missing reader closes the pipe and can kill a running push with SIGPIPE; the hook's PATH stands in for the shell's.
        if shutil.which("keep-tail") is None:
            return ""
        tool_input = json.loads(payload_text)["tool_input"]
        command = tool_input["command"]
        # The scan read a normalized copy (NULs, trailing newlines and lone
        # surrogates replaced). Rewrite only a command it saw as written, and
        # only an input that survives the trip through JSON unchanged.
        if (json_fields.normalize_surrogates(tool_input) != tool_input
                or json_fields.s(command) != command.rstrip("\n")):
            return ""
        swapped = _rewrite(command)
        if swapped is None:
            return ""
        return json.dumps({"hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "updatedInput": {**tool_input, "command": swapped},
        }}) + "\n"
    except Exception:
        return ""


def check(payload_text):
    allow = (0, "", "")
    fields = _fields(payload_text)
    if fields is None:
        return allow
    tool_name, cmd = fields
    if tool_name != "Bash" or not cmd:
        return allow
    if _prefilter_allows(cmd):
        return allow
    verdict = _scan(cmd)
    if not verdict.startswith("block:"):
        return allow
    banner = _BANNERS.get(verdict)
    if banner is None:
        return allow
    if verdict in _REWRITABLE and os.environ.get("SYG_LOSSY_PIPE_REWRITE", "0") == "1":
        return (2, _rewrite_output(payload_text), banner)
    return (2, "", banner)
