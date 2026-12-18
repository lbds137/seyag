"""pr-merge-review-check's verdict logic as an event-bundle python member.

Reads the Bash tool payload, extracts every `gh pr merge` invocation with
the same span scanner the fork wrapper embeds (the module body below IS
that scanner, moved verbatim), and returns the same verdicts: the five
compound-merge refusals, the delete-branch worktree conflict, the
ack-state and review-fetch fail-closed surfaces, the default-branch
reminder, the review inject banner, and the exit-2 block with its ack
writes. The fork wrapper keeps only the cheap prefilters (tool_name, the
merge substring) and delegates here, so python stays off the non-merge
path in fork mode; bundle mode runs this check() directly.

Fail-open/fail-closed surfaces are the wrapper header's list, unchanged:
gh lookups that cannot run fail open, except the review fetch and an
unscoped repository lookup, which refuse on failure; a missing
shell_quotes/outbound lib falls back to the legacy scan (the old
import-failure path, byte for byte); the ack-state READ fails closed (an
unusable state file is treated as not-acked, with the fault named in the
banner); the ack-state WRITE on a healthy state file fails closed with
the SYG_DISABLE=guards-pr escape named; the release reminder's ack write
fails open (exit-0 return, banner lost).

The wrapper's late lib import runs here at module load, inside
try/except with a flag, instead of inside check(): the extraction helpers
below resolve shell_quotes and outbound names as globals at CALL time, so
a function-scoped import would not bind them; the flag selects the same
legacy fallback the old except branch took. The wrapper set SYG_LIB_DIR
itself; here hooks/lib is already on sys.path (both loaders insert it),
so the plain import resolves to the same files, and
SYG_PR_MERGE_LIB_DIR, when set, is inserted first and wins, as before
(and is removed again after the import, so a sibling member's stdlib
imports cannot see it). Fork mode only (#785 low 4): the module loads
once per bundle process, so a later member's override is a no-op there —
sys.modules is not reset between members.

Only Python stdlib is imported at the top (plus lib/json_fields.py,
which the loaders put on sys.path, and the guarded lib imports above), so
-I -B writes zero bytecode.
"""

import json
import os
import re
import subprocess
import sys

import json_fields

# The late import (lib/shell_quotes.py + lib/outbound.py), kept late and
# guarded: an import-time failure must fall back to the legacy scan rather
# than fail the check armed-nothing. The helpers below only touch these
# names at CALL time, so defining them first is safe; _SYG_LIBS_LOADED
# tells check() which path to take. See the docstring for why this lives
# at module level rather than inside check().
_SYG_LIBS_LOADED = False
_lib_dir = os.environ.get("SYG_PR_MERGE_LIB_DIR") or ""
if _lib_dir:
    sys.path.insert(0, _lib_dir)
try:
    from outbound import git_parts  # noqa: E402
    from shell_quotes import (  # noqa: E402
        MAX_WRAPPER_DEPTH,
        QUOTED_SPAN,
        _backtick_unescape,
        _command_pipelines,
        _lexer_regions,
        _pipelines_context,
        _reads_script_from_stdin,
        _strip_heredoc,
        _tokens,
        _wrapped_strings,
        heredoc_openers,
        inline_command_count,
        resolve_placeholders,
        simple_commands,
        simple_commands_context,
        strip_heredoc_bodies,
        strip_quoted,
        strip_quoted_indexed,
        strip_redirections,
        substitution_span_offsets,
        unwrap_runners,
        wrapped_command_strings,
    )
    _SYG_LIBS_LOADED = True
except Exception:
    _SYG_LIBS_LOADED = False
finally:
    if _lib_dir:
        try:
            sys.path.remove(_lib_dir)
        except ValueError:
            pass


# `str.isdigit()` is true for superscripts and Arabic-Indic digits; the
# number scan wants the strictly-ASCII kind gh accepts.
ASCII_DIGITS = re.compile(r"[0-9]+")

# A GitHub PR URL selector: gh resolves it against the URL's OWN repository,
# overriding even a -R on the same command. Prefix-match (no end anchor) so a
# trailing /files or anchor still names the PR; scheme and www. optional
# because gh accepts the bare host form too.
PR_URL_RE = re.compile(
    r"^(?:https?://)?(?:www\.)?github\.com/([^/\s]+)/([^/\s]+)/pull/[0-9]+",
    re.IGNORECASE,
)

# GH_REPO= scopes every gh call like -R does. Read from the command's PREFIX
# (before the gh word) or from an earlier same-shell command (child-context
# subshells `(...)`, command substitutions `$(...)`/backticks, and process
# substitutions `<(...)`/`>(...)` are ignored for a top-level merge because
# their exports never reach the parent shell; if the armed merge ITSELF runs
# in a child context after an earlier child-context GH_REPO export/declare -x,
# the command is refused as unresolvable): `export GH_REPO=val`,
# `declare`/`typeset`/`readonly` with `-x` effective (no -n/-u/-p), and
# bare-assignment linkage (`export GH_REPO=a && GH_REPO=b`, or
# `GH_REPO=b && export GH_REPO`). A standalone `GH_REPO=x` with no export in
# this command stays unexported; a bare `export GH_REPO` / `declare -x GH_REPO`
# with no prior assignment in this command (or a non-literal
# `$()`/backtick/`<()`/`$VAR` winning scope) is refused as unresolvable. Not
# covered (same cross-call class as `cd` in an earlier Bash tool call):
# `GH_REPO` exported in an earlier Bash call and reassigned by a bare
# `GH_REPO=b` here.
GH_REPO_ASSIGN = re.compile(r"^GH_REPO=(.+)$")

_CHDIR_CMDS = ("cd", "pushd", "popd")
_CMD_SEPARATORS = ("&&", "||", ";;", "|&", "|", "&", ";")
# Words that OPEN a command position themselves: after `{`, `then`, `do`,
# `else`, `!` (and the other flow keywords, plus the `command`/`builtin`
# prefixes) the NEXT word is a command again — `{ cd x; …` and
# `if cd x; then …` run a real cd that a separator-only model missed.
_CMD_OPENERS = ("{", "}", "then", "else", "elif", "do", "!", "if", "while",
                "until", "time", "coproc", "command", "builtin")
# A separator GLUED into a whitespace word (`status;`, `repo;gh`, `dir&&gh`)
# still separates in bash, so every word is split on its separator
# boundaries before the walk. Longest first, or `&&` reads as two `&`.
_WORD_SEPARATORS = re.compile(r"(&&|\|\||;;|\|&|[|;&])")

def chdir_affects_merge(text):
    """Whether a directory change REALLY precedes a merge in `text` — the
    refinement that keeps the scope-moved refusal off subshell shapes.

    FAIL-TOWARD-REFUSING: the refinement may clear the refusal only on
    positive proof — a modeled `gh pr merge` (gh matched by BASENAME, a
    quoted command word resolved back to its value) and every
    cd/pushd/popd that precedes it accounted for. A cd in a comment, inside
    quotes as DATA (an argument), or in another command's arguments cannot
    move the merge's directory, and neither can a cd AFTER the merge or at
    a SHALLOWER paren depth than it (a child scope's directory change
    cannot leak up); a cd at the merge's depth or ANY DEEPER one can,
    because subshells and command substitutions inherit the moved
    directory. Anything the
    scan cannot model — an unterminated quote, a view that will not
    resolve, a merge its levels cannot see at all (the caller's walk found
    one, but no scanned level shows it: a cd at wrapper level 1 with the
    merge at level 2, a heredoc body fed to a stdin shell), or a top-level
    cd with the merge inside a wrapper string (the wrapper's shell INHERITS
    the moved directory, and neither level shows both events) — returns
    True and the refusal stands. Wrapper strings are judged in their own
    right, because what runs inside `bash -c`/`eval` is that string's own
    shell; heredoc bodies are neutralized first (data, not commands)."""
    def scan(view, values):
        """One shell level: (real merge seen, depth-0 cd seen, cd before a
        real merge at the same depth)."""
        events = []  # (order, depth, kind) — kind "cd" | "gh" | "merge"
        order = 0
        depth = 0
        ph = 0  # quoted-span values consumed so far: resolution runs in
        #         view order, so every part (skipped ones included) counts.
        for line in view.split("\n"):
            cmd_pos = True
            words = line.split()
            stop = False
            for wi, word in enumerate(words):
                parts = _WORD_SEPARATORS.split(word)
                for pi, part in enumerate(parts):
                    if not part:
                        continue
                    if part in _CMD_SEPARATORS:
                        cmd_pos = True
                        continue
                    if part.startswith("#"):
                        # Comment: the rest of the line is not commands, but
                        # its placeholders still count toward resolution.
                        ph += " ".join(
                            parts[pi:] + words[wi + 1:]).count(QUOTED_SPAN)
                        stop = True
                        break
                    # `part and` is load-bearing: `<<<` strips to "" and
                    # `""[:1] in "$<>"` is True, so without the guard this
                    # loop never terminates — the hook hangs into the
                    # harness timeout and degrades to a silent stand-down.
                    while part and part[0] in "$<>":
                        part = part[1:]
                    opens = 0
                    while part.startswith("("):
                        opens += 1
                        part = part[1:]
                    closes = 0
                    while part.endswith(")"):
                        closes += 1
                        part = part[:-1]
                    depth += opens
                    if opens:
                        cmd_pos = True
                    if part:
                        resolved, ph = resolve_placeholders(part, values, ph)
                        # A backtick-span interior keeps its opening delimiter
                        # glued to the first word (`cd`, `gh`), while the view
                        # here does not strip backtick spans — bash's own argv
                        # has no backtick, so strip it before the basename.
                        base = os.path.basename(resolved).lstrip("`")
                        if cmd_pos and base in _CHDIR_CMDS:
                            events.append((order, depth, "cd"))
                            order += 1
                        elif base == "gh":
                            events.append((order, depth, "gh"))
                            order += 1
                        elif resolved == "merge":
                            events.append((order, depth, "merge"))
                            order += 1
                        else:
                            order += 1
                        cmd_pos = part in _CMD_SEPARATORS \
                            or part in _CMD_OPENERS
                    if closes:
                        depth -= closes
                        cmd_pos = True
                if stop:
                    break
        merges = [i for i, e in enumerate(events) if e[2] == "merge"]
        ghs = [i for i, e in enumerate(events) if e[2] == "gh"]
        # Only a `merge` two words after a `gh` (`gh pr merge`; the middle
        # word records no event) is a merge invocation; a stray `merge`
        # word pairs with nothing.
        real_merges = [m for m in merges
                       if any(events[m][0] - events[g][0] == 2
                              for g in ghs)]
        # Depth is one-directional: a cd at depth D affects every LATER
        # merge at depth >= D, because a subshell or command substitution
        # inherits the moved directory. Only a merge at a SHALLOWER depth
        # is out of reach — a child's directory change cannot leak up.
        affects = any(e[2] == "cd" and e[1] <= events[m][1]
                      for i, e in enumerate(events)
                      if e[2] == "cd"
                      for m in real_merges
                      if m > i)
        top_cd = any(e[2] == "cd" and e[1] == 0 for e in events)
        return bool(real_merges), top_cd, affects

    def level(s):
        indexed = strip_quoted_indexed(strip_heredoc_bodies(s))
        if indexed is None:
            return None
        return scan(indexed[0], indexed[1])

    top = level(text)
    if top is None or top[2]:
        return True
    try:
        wrappers = wrapped_command_strings(text)
    except Exception:
        return True
    wrapper_merge = False
    for s in wrappers:
        w = level(s)
        if w is None or w[2]:
            return True
        wrapper_merge = wrapper_merge or w[0]
    # MODEL-COVERAGE MISMATCH: the caller's walk armed this refinement on a
    # merge it saw, yet NO scanned level (top + wrappers) shows a real
    # merge — the merge hides where this scan has no eyes: a cd at wrapper
    # level 1 with the merge at level 2, a heredoc BODY fed to a stdin
    # shell (bodies are data at every level), a nesting the wrapper walk
    # does not descend into. Blind means refuse: clearing here would let a
    # merge the scan cannot see run from a directory it did not check.
    if not top[0] and not wrapper_merge:
        return True
    # A top-level cd with the merge inside a wrapper: the wrapper's shell
    # starts where the parent left it, so the cd DOES move that merge. The
    # reverse (wrapper cd, top merge) cannot reach the caller's chdir flag
    # (the splitter lists a wrapper's commands after the top level), so
    # this is the only cross-level pairing the refinement owes an answer
    # to — and refusing is the safe direction.
    return bool(top[1] and wrapper_merge)

# `--delete-branch` and its shorthand. ANCHORED to a whole token, which is
# what scopes it: `--body "remove the -d flag"` is one token carrying spaces,
# so it does not match, and `-delete` from a chained `find . -delete` is a
# different token belonging to a different command entirely.
#
# `-[A-Za-z]*d[A-Za-z]*` covers the cluster form (`-rd`) because pflag packs
# boolean shorthands. It does not match `--delete-branch` itself — after the
# lead `-` the class admits letters only, and the second `-` stops it — so
# the two patterns never double-count.
#
# The cluster pattern accepts any letter run containing a `d`, which is exact
# only while `-d` is the sole `gh pr merge` shorthand containing that letter.
# Read off `gh pr merge --help` (gh 2.65.0, re-verified unchanged on the
# installed 2.101.0): -A -b -F -d -m -r -s -t, plus the inherited -R. Only
# `-d` qualifies today. A future gh adding another `d`-
# bearing shorthand would make this over-arm — the accepted direction here,
# but this list is what a reader should re-check rather than re-derive.
#
# The trailing `(?:=|$)` is load-bearing, not decoration. pflag accepts
# `--flag=value` for BOOLEANS: `--delete-branch=true` is a real invocation
# shape, and anchoring on `$` alone let it through — an UNDER-arm: the merge
# proceeds ungated and deletes the branch, the one direction this file must
# never fail in.
DELETE_FLAG_LONG = re.compile(r"^--delete-branch(?:=|$)")
DELETE_FLAG_OFF = re.compile(r"^--delete-branch=false$")
SHORT_CLUSTER = re.compile(r"^-([A-Za-z]+)$")

# `gh pr merge`'s VALUE-taking shorthands. pflag glues a value onto a short
# flag — `gh pr list -L2` behaves identically to `-L 2` — so in a single-dash
# cluster everything after the first value-taking letter is that value, not
# more flags. Without this, `-bd` (a body of "d") read as carrying `-d` and
# produced a false block on a merge that would never delete anything.
#
# From `gh pr merge --help` (gh 2.65.0, re-verified unchanged on 2.101.0):
# -A author-email, -b body, -F body-file, -t subject, plus the inherited
# -R repo. The booleans are -d, -m, -r, -s.
VALUE_TAKING_SHORTS = set("AbFtR")

# The LONG value-taking flags, same source (`gh pr merge --help`, 2.65.0 and
# 2.101.0): --author-email, --body, --body-file, --match-head-commit,
# --repo, --subject. Everything else on the subcommand is boolean (--admin,
# --auto, --disable-auto, --delete-branch, --help, --merge, --rebase,
# --squash), so only these six can consume the token after them.
LONG_VALUE_FLAGS = {
    "--author-email",
    "--body",
    "--body-file",
    "--match-head-commit",
    "--repo",
    "--subject",
}


def carries_delete_flag(token):
    """Whether one argument token is `--delete-branch` or a cluster holding -d.

    Scans a short cluster left to right and stops at the first value-taking
    letter, because pflag stops treating the rest as flags there. `-rd`
    carries the flag (`r` is boolean); `-bd` does not (`d` is `-b`'s value);
    `-db` does (`d` precedes the value-taker).

    The long form parses pflag's `=value` for the documented boolean:
    `--delete-branch=false` is an explicit opt-out and NOT the flag; `=true`
    and any other value are.

    A value passed as a SEPARATE token (`-t -drafty`, `--body -d`) is not
    this function's to catch: the caller's pending-aware walk skips tokens
    consumed by the previous flag, and only unconsumed tokens reach here.
    """
    if DELETE_FLAG_LONG.match(token):
        return not DELETE_FLAG_OFF.match(token)
    cluster = SHORT_CLUSTER.match(token)
    if cluster is None:
        return False
    for letter in cluster.group(1):
        if letter == "d":
            return True
        if letter in VALUE_TAKING_SHORTS:
            return False
    return False


_GH_REPO_FLAG_RE = r"(?:(?:--repo=\S+|-R\S+|(?:-R|--repo)\s+\S+)\s+)*"


def gh_pr_subcommand_args(argv, sub):
    """Walk `argv[1:]`, collecting `-R V`, `--repo V`, `--repo=V` and `-RV`
    that come before `pr` or between `pr` and `sub`. Any other token in those
    positions returns None. When `pr` then `sub` are found, return the
    collected flag tokens followed by everything after `sub`."""
    collected = []
    saw_pr = False
    i = 1
    n = len(argv)
    while i < n:
        tok = argv[i]
        if not saw_pr and tok == "pr":
            saw_pr = True
            i += 1
            continue
        if saw_pr and tok == sub:
            return collected + argv[i + 1 :]
        if tok in ("-R", "--repo"):
            if i + 1 >= n:
                return None
            collected.append(tok)
            collected.append(argv[i + 1])
            i += 2
            continue
        if tok.startswith("--repo=") or (
            tok.startswith("-R") and len(tok) > 2
        ):
            collected.append(tok)
            i += 1
            continue
        return None
    return None


def gh_pr_merge_args(argv):
    return gh_pr_subcommand_args(argv, "merge")


def root_sub_merge(text, depth=0):
    """True when a command-position `gh pr merge` carries an unquoted or
    double-quoted command substitution in a repo flag before `merge`."""
    if (
        depth > MAX_WRAPPER_DEPTH
        or "gh" not in text
        or (
            "$(" not in text
            and "`" not in text
            and "__SYG_SUBVAL__" not in text
        )
    ):
        return False
    body_free, regions = _strip_heredoc(text)
    if body_free != text and any(
        _reads_script_from_stdin(c)
        for pipeline in _pipelines_context(_tokens(body_free, with_context=True))
        for c, _ in pipeline
    ):
        regions = []
    offsets = substitution_span_offsets(text, regions)
    comments = _lexer_regions(text, offsets, regions)[1]
    pieces = []
    pos = 0
    cr = 0
    for start, end, in_single in offsets:
        if in_single:
            continue
        is_bt = text[start - 1] == "`"
        opener = start - 1 if is_bt else start - 2
        while cr < len(comments) and comments[cr][1] <= opener:
            cr += 1
        if cr < len(comments) and comments[cr][0] <= opener:
            continue
        closer = len(text) if end is None else end + 1
        if opener < pos:
            continue
        if end is not None:
            interior = text[start:end]
            if is_bt:
                interior = _backtick_unescape(interior, False)
            if root_sub_merge(interior, depth + 1):
                return True
        pieces.append(text[pos:opener])
        pieces.append("__SYG_SUBVAL__")
        pos = closer
    pieces.append(text[pos:])
    replaced = "".join(pieces)
    pipelines = _command_pipelines(replaced, MAX_WRAPPER_DEPTH)
    for pipeline in pipelines:
        for raw in pipeline:
            argv, _ = unwrap_runners(raw)
            base0 = os.path.basename(argv[0]).lstrip("`") if argv else ""
            if base0 != "gh" or gh_pr_merge_args(argv) is None:
                continue
            saw_pr = False
            i = 1
            while i < len(argv):
                tok = argv[i]
                if not saw_pr and tok == "pr":
                    saw_pr = True
                    i += 1
                    continue
                if saw_pr and tok == "merge":
                    break
                if tok in ("-R", "--repo"):
                    if "__SYG_SUBVAL__" in argv[i + 1]:
                        return True
                    i += 2
                    continue
                if (
                    tok.startswith("--repo=")
                    or tok.startswith("-R")
                ) and "__SYG_SUBVAL__" in tok:
                    return True
                i += 1
    for inner in _wrapped_strings(pipelines):
        if root_sub_merge(inner, depth + 1):
            return True
    return False


def legacy_scan(text):
    """The permissive raw scan, kept as the fallback for input the splitter
    cannot model.

    Over-arming (the old bug) is recoverable — the agent sees a review for a
    PR it did not ask about and retries. Under-arming is not: the merge just
    proceeds. So when the parse cannot run, take the noisy option.

    Skips the token after a value-taking SHORT flag (a `gh pr merge -t 2026`
    armed PR 2026 here too). Residual gap, deliberate:
    long forms are not known to a raw text scan — `--anything 9 7` can still
    read 9 — because guessing which longs take values is how the number walk
    in scan_invocations earns its exactness; the precise scan knows the set.
    """
    after = re.split(
        rf"gh\s+{_GH_REPO_FLAG_RE}pr\s+{_GH_REPO_FLAG_RE}merge",
        text,
        maxsplit=1,
    )
    if len(after) < 2:
        return "", False, []
    skip_next = False
    for token in after[1].split():
        if skip_next:
            skip_next = False
            continue
        cluster = SHORT_CLUSTER.match(token)
        if cluster is not None and cluster.group(1) and \
                cluster.group(1)[-1] in VALUE_TAKING_SHORTS:
            skip_next = True
            continue
        if ASCII_DIGITS.fullmatch(token):
            return token, False, [token]
    return "", False, []


def token_value_role(token):
    """How one argument token consumes its successor: "value", "repo", or
    "none"; the second element is the GLUED value when one exists (`-Rother`,
    `--repo=other`), else None.

    pflag glues a value onto a short flag (`-t2026` is one argument), so a
    separate token is consumed only when the value-taker is the LAST letter
    of a short cluster or a long flag with no `=`. The short-cluster walk
    mirrors carries_delete_flag's: after the first value-taking letter, the
    rest of the cluster is that letter's value.
    """
    if token.startswith("--"):
        base, sep, val = token.partition("=")
        if base == "--repo":
            return ("repo", val if sep else None)
        if base in LONG_VALUE_FLAGS:
            return ("value", None)
        return ("none", None)
    if not token.startswith("-") or token.startswith("--") or len(token) < 2:
        return ("none", None)
    letters = token[1:]
    for i, letter in enumerate(letters):
        if not (letter.isascii() and letter.isalpha()):
            return ("none", None)
        if letter in VALUE_TAKING_SHORTS:
            last = i == len(letters) - 1
            if letter == "R":
                return (
                    "repo",
                    None if last else letters[i + 1:].removeprefix("="),
                )
            return ("value", None) if last else ("none", None)
    return ("none", None)


def scan_invocations(text):
    """Every `gh pr merge` invocation in `text`, as the shared splitter sees
    bash execute it.

    Returns (merges, numberless, first_flag, repo, selector, invoke_count,
    selector_repo, numberless_count, chdir, fanout, unresolvable,
    branchmove):
    - merges: (number, delete_flag) per invocation whose arguments carry a
      bare PR-number token, in the splitter's command order;
    - numberless: True when a real invocation exists whose arguments carry NO
      number token and NO positional selector;
    - first_flag: the delete flag of the first invocation seen — the armed
      one when the numberless path ends up arming;
    - repo: the LAST -R/--repo value seen (gh lets the later flag win); ""
      when the invocation never scopes a repository — except that a GH_REPO=
      assignment scopes the same way and fills in when no -R did (-R wins
      over GH_REPO, gh's own precedence): either the invocation's own PREFIX
      (before the gh word) or an earlier same-shell (`in_child_context` False)
      `export` / `declare -x` / `typeset -x` / `readonly -x` (no -n/-u/-p) or
      bare-assignment linkage (`export GH_REPO=a && GH_REPO=b`, `GH_REPO=b &&
      export GH_REPO`) EARLIER in the text than the armed (first) invocation;
    - selector: the first invocation's positional non-flag, non-value
      argument (a branch, URL or #N — gh accepts all three as the PR
      selector); "" when no invocation carries one;
    - invoke_count: how many `gh pr merge` invocations the precise scan saw
      at all — numbered, selector and numberless alike. The compound refusal
      keys off it: a selector invocation beside any other is a compound too;
    - selector_repo: "<owner>/<repo>" when the selector is a GitHub PR URL
      (the URL carries its own repository); "" for a branch, a #N, or no
      selector;
    - numberless_count: how many of the invocations are numberless — the
      compound refusal prints one clause per numberless invocation;
    - chdir: True when a directory change (cd/pushd/popd, or a chdir runner
      like `env -C` wrapping the merge itself) precedes the merge in the
      same command — the merge's repository is then unresolvable from this
      hook's cwd, and the caller refuses rather than resolve the wrong
      repo's PR. A cd at a DEEPER scope than the merge (a subshell cd
      beside a top-level merge) does not count: a child's directory change
      cannot leak up; a cd at the merge's own depth or shallower does,
      because the merge inherits the moved directory;
    - fanout: True when a merge runs under xargs/parallel — once per input,
      so no single ack cycle can cover it;
    - unresolvable: True when the winning repository scope is an exported
      GH_REPO with no literal value in this command (`export GH_REPO` /
      `declare -x GH_REPO`), an armed merge in a child context preceded by a
      child-context GH_REPO export/declare -x, a non-literal
      -R/--repo/GH_REPO= value (`$(...)`, backticks, `<(...)`, `$VAR`), or
      `heredoc_sub_prefix_merged` (`heredoc_sub_prefix` is command-wide: a
      `GH_REPO=$(…<<…)` split-sub prefix on an earlier command such as
      `gh pr view 1; gh pr merge 7` still refuses the merge unless shadowed
      by a URL `selector_repo` or `-R`/`--repo`);
    - branchmove: True when a branch switch (`git switch`, `git checkout`
      without `--`, or `gh pr checkout`) precedes a numberless merge in
      list order.

    The command word is matched by BASENAME, not literally: `/usr/bin/gh pr
    merge 7` and a mise shim path are real invocations.

    VALUE TOKENS ARE NOT PR NUMBERS: the number walk
    skips the token immediately following a value-taking flag — `-t 2026` is
    a subject, `-b 9 7` merges PR 7, `--subject 2024 2002` merges PR 2002 —
    per VALUE_TAKING_SHORTS and LONG_VALUE_FLAGS via token_value_role.
    Glued forms (`-t2026`) are one argument and never yield a separate token
    to skip.

    Redirections are dropped WITH their targets (strip_redirections), so
    `2>&1` and `> file` never contribute an argument: the `2` in
    `gh pr merge 2>&1` is part of the redirection, not a PR number, and a
    file named `-d` after `>` is a target, not a flag. The delete flag is
    read from THIS invocation's own arguments only — a later merge's, a
    chained command's or quoted prose's flag is irrelevant to it.
    """
    merges = []
    numberless = False
    numberless_count = 0
    first_flag = False
    seen = False
    repo = ""
    selector = ""
    selector_repo = ""
    invoke_count = 0
    chdir = False
    chdir_cd = False
    chdir_runner = False
    fanout = False
    gh_repo_env = ""
    gh_repo_bare = None
    gh_repo_exported = False
    gh_repo_unresolvable = False
    child_gh_repo_exported = False
    first_repo_env = ""
    first_env_unresolvable = False
    first_prefix_repo = ""
    pending_prefix_repo = None
    pending_prefix_target_idx = None
    heredoc_sub_prefix = False
    heredoc_sub_prefix_merged = False
    chdir_seen = False
    branch_moved_seen = False
    branchmove = False
    commands = simple_commands_context(text)

    def _strip_comments_for_view(s):
        out = []
        i = 0
        n = len(s)
        q = None
        while i < n:
            ch = s[i]
            if q is None:
                if ch == "\\" and i + 1 < n:
                    out.append(s[i : i + 2])
                    i += 2
                    continue
                if ch in "\"'":
                    q = ch
                    out.append(ch)
                    i += 1
                    continue
                if ch == "#" and (i == 0 or s[i - 1] in " \t\n;&|()"):
                    nl = s.find("\n", i)
                    if nl == -1:
                        break
                    i = nl
                    continue
            elif q == '"':
                if ch == "\\" and i + 1 < n:
                    out.append(s[i : i + 2])
                    i += 2
                    continue
                if ch == '"':
                    q = None
            else:
                if ch == "'":
                    q = None
            out.append(ch)
            i += 1
        return "".join(out)

    def _quote_stripped_view(s):
        uncommented = _strip_comments_for_view(strip_heredoc_bodies(s))
        indexed = strip_quoted_indexed(uncommented)
        return indexed[0] if indexed is not None else uncommented

    view_parts = [_quote_stripped_view(text)]
    level_strs = [text]
    for _ in range(MAX_WRAPPER_DEPTH):
        nxt_strs = []
        for s in level_strs:
            try:
                for w in wrapped_command_strings(s):
                    view_parts.append(_quote_stripped_view(w))
                    nxt_strs.append(w)
            except Exception:
                pass
        level_strs = nxt_strs
        if not level_strs:
            break
    sub_view = "\n".join(view_parts)
    sub_pos = 0
    _SPLIT_SUB_AT_RE = re.compile(r"GH_REPO=[^\s;&|()]*[\$<>]\(")

    def is_nonliteral_repo(val):
        return bool(
            "$(" in val
            or "`" in val
            or "<(" in val
            or ">(" in val
            or re.search(r"\$[A-Za-z_{0-9*@?#!-]", val)
        )

    def bt_strip(val):
        # A backtick-span interior keeps its closing delimiter glued to the
        # last word, so a captured value can end in a stray `` ` `` that bash
        # never passes (`` gh pr merge 5 -R a/b `` inside a span arrives with
        # the value as `` a/b` ``). Strip it before literalness checks and
        # before the value is stored — the glue is parser artifact, not
        # content; bash's own value has no backtick.
        return val.rstrip("`")

    def normalize_sub_val(idx, val):
        # `_tokens` splits an unquoted `$(...)` or `<(...)` at its `(` op,
        # leaving the trailing `$` or `<` at the end of `commands[idx]` and
        # the interior in `commands[idx + 1]` (`in_child_context` True).
        if (
            val.endswith(("$", "<", ">"))
            and idx + 1 < len(commands)
            and commands[idx + 1][1]
        ):
            return val + "("
        return val

    def parse_x_flags(cmd_base, args):
        exported = cmd_base == "export"
        plus_x = False
        for tok in args:
            if tok == "--" or tok == "GH_REPO" or GH_REPO_ASSIGN.match(tok):
                break
            if (
                tok.startswith("-")
                and not tok.startswith("--")
                and "x" in tok[1:]
            ):
                exported = True
                plus_x = False
            elif tok.startswith("+") and "x" in tok[1:]:
                exported = False
                plus_x = True
        return exported, plus_x

    def consume_split_sub_is_prefix():
        # Distinguish `GH_REPO=$(...) gh pr merge ...` (prefix on the next
        # command after the substitution interior, whether top-level or in a
        # pipeline/background subshell) from `GH_REPO=$(...); gh pr merge ...`
        # (a separate bare-assignment command before a separator), attributing
        # the post-paren check to THIS split-sub assignment's own occurrence
        # in the quote- and comment-stripped view (`strip_quoted_indexed`) and
        # returning `(is_prefix, interior_cmd_count)` so the hand-off lands on
        # the command immediately following the substitution's interior.
        # LIMIT: the cursor assumes `sub_view` (built breadth-first over
        # wrapper levels) lists the occurrences in the same order the command
        # list (depth-first recursion) consumes them. Two NESTED wrappers
        # that each hold a split-sub `GH_REPO=$(…)` can pair a verdict with
        # the wrong occurrence — the misfire is a spurious or missed refusal,
        # never a wrong-repo capture; pinned by the split-sub rows.
        nonlocal sub_pos, heredoc_sub_prefix
        i = sub_pos
        n = len(sub_view)
        in_bt = False
        while i < n:
            ch = sub_view[i]
            if ch == "`":
                in_bt = not in_bt
                i += 1
                continue
            if not in_bt and (
                i == 0 or sub_view[i - 1] in " \t\n;&|()"
            ):
                m_sub = _SPLIT_SUB_AT_RE.match(sub_view, i)
                if m_sub is not None:
                    depth = 1
                    k = m_sub.end()
                    while k < n and depth > 0:
                        if sub_view[k] == "(":
                            depth += 1
                        elif sub_view[k] == ")":
                            depth -= 1
                        k += 1
                    interior = sub_view[m_sub.end() : max(m_sub.end(), k - 1)]
                    sub_pos = m_sub.end()
                    while k < n and sub_view[k] in " \t":
                        k += 1
                    is_prefix = k < n and sub_view[k] not in ";&|\n)'\""
                    if is_prefix and "<<" in interior:
                        heredoc_sub_prefix = True
                    n_interior = (
                        max(1, inline_command_count(interior))
                        if is_prefix
                        else 0
                    )
                    return is_prefix, n_interior
            i += 1
        sub_pos = n
        return False, 0

    def record_split_sub_prefix(idx, assignment_word, split_sub_interior):
        nonlocal pending_prefix_repo, pending_prefix_target_idx
        m = GH_REPO_ASSIGN.match(assignment_word)
        if m and "\n" not in m.group(1):
            val = bt_strip(normalize_sub_val(idx, m.group(1)))
            if val != m.group(1):
                pending_prefix_repo = val
                pending_prefix_target_idx = idx + 1 + split_sub_interior
                return True
        return False

    for idx, (raw, in_child) in enumerate(commands):
        argv, runinfo = unwrap_runners(raw)
        # A backtick-span interior keeps its delimiters glued to the first and
        # last words (argv[0] = `export` or `gh`, last token = --rebase`), so
        # EVERY basename check below strips the leading delimiters — bash's
        # own argv has no backtick; the glue is a splitter artifact. Parens
        # are token separators and never glue; only the backtick shape needs
        # this.
        base0 = os.path.basename(argv[0]).lstrip("`") if argv else ""
        prefix_from_split_sub = None
        if (
            pending_prefix_repo is not None
            and idx == pending_prefix_target_idx
        ):
            prefix_from_split_sub = pending_prefix_repo
            pending_prefix_repo = None
            pending_prefix_target_idx = None
        split_sub_prefix = False
        split_sub_interior = 0
        if raw:
            last_m = GH_REPO_ASSIGN.match(raw[-1])
            if (
                last_m
                and "\n" not in last_m.group(1)
                and normalize_sub_val(idx, last_m.group(1)) != last_m.group(1)
            ):
                split_sub_prefix, split_sub_interior = (
                    consume_split_sub_is_prefix()
                )
        # Earlier simple-command `GH_REPO` tracking (same shell only:
        # `in_child` is True inside `(...)`, `$(...)`, backticks, and
        # `<(...)`/`>(...)`, plus multi-command pipelines and `&`-backgrounded
        # lists/compounds, whose environment changes never leak up to the
        # parent shell).
        # - `export` and `declare`/`typeset`/`readonly` with `-x` effective
        #   (no -n/-u/-p; `-x` sets and `+x` clears export status across flags
        #   before `--` and before the first GH_REPO word) export GH_REPO for
        #   subsequent commands in the same shell.
        # - Bare `GH_REPO=val` (`not argv`, no runner): if GH_REPO is already
        #   exported in this command, bash updates the exported value in
        #   place; otherwise record `gh_repo_bare` in case a later `export
        #   GH_REPO` / `declare -x GH_REPO` promotes it (and `declare +x
        #   GH_REPO=val` likewise records `gh_repo_bare` when unexported). A
        #   split-substitution prefix (`GH_REPO=$(...) cmd`) is recorded in
        #   `pending_prefix_repo` for the command immediately following the
        #   substitution's interior commands (`pending_prefix_target_idx`),
        #   even when `in_child` is True (piped or `&`-backgrounded merges run
        #   with the prefix-resolved GH_REPO inside their subshell).
        # - Bare `export GH_REPO` / `declare -x GH_REPO` with no `=`: promotes
        #   a prior `gh_repo_bare` in this command, or marks the env scope
        #   unresolvable when no prior assignment exists in this command.
        # - When `in_child` is True, a child-context `GH_REPO` export /
        #   `declare -x` is ignored for top-level merges, but recorded in
        #   `child_gh_repo_exported`: if the armed merge ITSELF runs with
        #   `in_child` True after such an export (`(export GH_REPO=other-x;
        #   gh pr merge N)` or a backtick-span sibling), the command is
        #   refused as unresolvable rather than silently gating the cwd repo.
        #   Known over-approximation (accepted): `(export GH_REPO=a);
        #   (gh pr merge N)` across two separate child constructs also refuses
        #   because the flat command list does not distinguish construct
        #   boundaries, and a shared backgrounded list or piped compound
        #   (`export GH_REPO=x && gh pr merge N &`, `if c; then export
        #   GH_REPO=x; gh pr merge N; fi | cat`) likewise refuses as
        #   unresolvable even though bash resolves `x` inside the subshell
        #   (fail-safe over-refusal); the escape (drop the parens/subshell or
        #   pass literal -R) costs one command, same as the chdir refusal's.
        #   Compound-tracker openers not covered: `select … done`,
        #   `function f { … }` (`{` is not at command start after `function f`),
        #   and `coproc { … }` (whose body always runs in a subshell).
        if not in_child:
            if not argv and not runinfo.get("runners") and len(raw) == 1:
                if not (
                    split_sub_prefix
                    and record_split_sub_prefix(
                        idx, raw[0], split_sub_interior
                    )
                ):
                    m = GH_REPO_ASSIGN.match(raw[0])
                    if m and "\n" not in m.group(1):
                        val = bt_strip(normalize_sub_val(idx, m.group(1)))
                        if gh_repo_exported:
                            gh_repo_env = val
                            gh_repo_unresolvable = False
                        else:
                            gh_repo_bare = val
            elif split_sub_prefix and base0 not in (
                "export",
                "declare",
                "typeset",
                "readonly",
            ):
                # Split-sub prefix preceded by earlier assignments or runner
                # words (`FOO=1 GH_REPO=$(...) gh ...`, `env GH_REPO=$(...)
                # gh ...`): the command after the substitution interior still
                # inherits the non-literal GH_REPO (directly or via the runner
                # invoking the merge). Export-family builtins (`export
                # GH_REPO=$(...) FOO=1`) are excluded so they fall through to
                # the export arm below.
                record_split_sub_prefix(idx, raw[-1], split_sub_interior)
            elif argv:
                cmd_base = base0
                if cmd_base == "unset" and "-f" not in argv[1:]:
                    # `unset GH_REPO` removes the variable entirely (unless `-f`
                    # targets a shell function): the
                    # exported scope ends AND a later bare `export GH_REPO`
                    # exports nothing — so the remembered bare assignment is
                    # forgotten too, and a bare `export GH_REPO` afterwards
                    # hits the unresolvable refusal (bash exports nothing, so
                    # that refusal is the fail-safe over-approximation; the
                    # escape is dropping the no-op export, pinned by a row).
                    if any(tok == "GH_REPO" for tok in argv[1:]):
                        gh_repo_env = ""
                        gh_repo_exported = False
                        gh_repo_unresolvable = False
                        gh_repo_bare = None
                elif cmd_base == "export" \
                        and "-n" in argv[1:] \
                        and any(tok == "GH_REPO" for tok in argv[1:]):
                    # `export -n GH_REPO` UN-exports: the shell variable
                    # survives (a later bare `export GH_REPO` re-exports it),
                    # so the remembered bare assignment stays; only the
                    # exported scope clears. bash 5.3 measured (`env -i`:
                    # children see nothing afterwards). `export -n GH_REPO=x`
                    # stays unhandled — its assign-and-unexport combination is
                    # ambiguous and the shape is not covered.
                    # Combined flags like `export -fn GH_REPO` fall to the
                    # general arm (exact-token `-n` does not match); measured
                    # harmless in bash 5.3 (`env -i`): bash errors
                    # `GH_REPO: not a function` and the variable stays
                    # exported, so the capture stands.
                    gh_repo_env = ""
                    gh_repo_exported = False
                    gh_repo_unresolvable = False
                elif cmd_base in ("export", "declare", "typeset", "readonly") \
                        and not any(t in ("-n", "-u", "-p") for t in argv[1:]):
                    # `local -x GH_REPO=…` inside a function body is not
                    # covered (measured, bash 5.3, `env -i`: the local scope
                    # dies at function return, so a merge after the function
                    # sees no GH_REPO; a merge inside the body is not a
                    # one-liner shape this hook reads).
                    exported, plus_x = parse_x_flags(cmd_base, argv[1:])
                    for tok_i, tok in enumerate(argv[1:]):
                        m = GH_REPO_ASSIGN.match(tok)
                        if m and "\n" not in m.group(1):
                            val = (
                                normalize_sub_val(idx, m.group(1))
                                if tok_i == len(argv) - 2
                                else m.group(1)
                            )
                            if exported:
                                gh_repo_env = val
                                gh_repo_exported = True
                                gh_repo_unresolvable = False
                            elif gh_repo_exported and not plus_x:
                                gh_repo_env = val
                                gh_repo_unresolvable = False
                            else:
                                gh_repo_bare = val
                        elif tok == "GH_REPO" and exported:
                            if gh_repo_bare is not None:
                                gh_repo_env = gh_repo_bare
                                gh_repo_exported = True
                                gh_repo_unresolvable = False
                            elif not gh_repo_exported:
                                gh_repo_exported = True
                                gh_repo_unresolvable = True
                        elif tok == "GH_REPO" and plus_x:
                            gh_repo_env = ""
                            gh_repo_exported = False
                            gh_repo_unresolvable = False
        elif not argv and not runinfo.get("runners") and len(raw) == 1:
            if not (
                split_sub_prefix
                and record_split_sub_prefix(idx, raw[0], split_sub_interior)
            ):
                m = GH_REPO_ASSIGN.match(raw[0])
                if m and "\n" not in m.group(1) and gh_repo_exported:
                    child_gh_repo_exported = True
        elif split_sub_prefix and base0 not in (
            "export",
            "declare",
            "typeset",
            "readonly",
        ):
            record_split_sub_prefix(idx, raw[-1], split_sub_interior)
        elif argv:
            cmd_base = base0
            if cmd_base in ("export", "declare", "typeset", "readonly") \
                    and not any(t in ("-n", "-u", "-p") for t in argv[1:]):
                exported, _ = parse_x_flags(cmd_base, argv[1:])
                if exported and any(
                    tok == "GH_REPO"
                    or (
                        (m := GH_REPO_ASSIGN.match(tok)) is not None
                        and "\n" not in m.group(1)
                    )
                    for tok in argv[1:]
                ):
                    child_gh_repo_exported = True
        if argv and base0 in ("cd", "pushd", "popd"):
            # A directory change before the merge (in list order) makes the
            # merge's repository unresolvable from this hook's cwd.
            chdir_seen = True
            continue
        if argv and base0 == "git":
            parts = git_parts(strip_redirections(argv), "")
            if parts is not None:
                sub, sub_args, _ = parts
                if sub == "switch" or (
                    sub == "checkout" and "--" not in sub_args
                ):
                    branch_moved_seen = True
            continue
        if (
            argv
            and base0 == "gh"
            and gh_pr_subcommand_args(argv, "checkout") is not None
        ):
            branch_moved_seen = True
            continue
        merge_args = (
            gh_pr_merge_args(argv) if argv and base0 == "gh" else None
        )
        if merge_args is None:
            continue
        args = strip_redirections(merge_args)
        invoke_count += 1
        if heredoc_sub_prefix:
            heredoc_sub_prefix_merged = True
        # The merge itself under a chdir runner (env -C, sudo -D) is the
        # same unresolvable-scope shape.
        if chdir_seen:
            chdir_cd = True
        if runinfo.get("chdir"):
            chdir_runner = True
        if runinfo.get("fanout") or runinfo.get("stdin"):
            # xargs/parallel run the merge once per input — no ack cycle can
            # cover that.
            fanout = True
        # GH_REPO= scopes gh like -R. PREFIX only (before the gh word), so a
        # --body value shaped like an assignment never scopes anything; a
        # single-line value only, like -R's own capture. Within one
        # invocation the last assignment wins, and -R wins over GH_REPO
        # (gh's own precedence).
        prefix_repo = prefix_from_split_sub or ""
        for tok in raw:
            if os.path.basename(tok) == "gh":
                break
            m = GH_REPO_ASSIGN.match(tok)
            if m and "\n" not in m.group(1):
                prefix_repo = bt_strip(m.group(1))
        first = not seen
        seen = True
        number = None
        sel = None
        pending = ""  # "value" | "repo" while the NEXT token is a flag's value
        flag = False
        for ai, a in enumerate(args):
            if pending:
                if pending == "repo":
                    # SINGLE-LINE values only, the same rule as the selector
                    # capture below: an owner/repo never spans lines, while a
                    # quoted multi-line --repo value does — and a newline on
                    # line 5 of the extraction would shift every line after
                    # it. Such a value assigns nothing, so the lookups scope
                    # to the cwd repo.
                    if "\n" not in a:
                        repo = (
                            bt_strip(
                                normalize_sub_val(idx, a)
                                if ai == len(args) - 1
                                else a
                            )
                        )
                pending = ""
                # A token consumed as the previous flag's VALUE is not a
                # flag itself — `--body -d` arms nothing.
                continue
            if carries_delete_flag(a):
                flag = True
            role, glued = token_value_role(a)
            if role == "repo":
                if glued is not None:
                    if "\n" not in glued:
                        repo = (
                            bt_strip(
                                normalize_sub_val(idx, glued)
                                if ai == len(args) - 1
                                else glued
                            )
                        )
                else:
                    pending = "repo"
                continue
            if role == "value":
                pending = "value"
                continue
            if ASCII_DIGITS.fullmatch(a):
                if number is None:
                    number = a
                # No break: the FIRST number wins, but the walk must reach
                # the end of the invocation — a `-R` after the PR number
                # still scopes the lookups.
                continue
            # A positional non-flag token (a branch, a URL, a #N — an empty
            # argument is not one) is gh's PR selector; it names the PR the
            # same way a bare number does, so the invocation is NOT
            # numberless. SINGLE-LINE tokens only: a real selector (branch
            # name, URL, #N) never spans lines, while a quoted multi-line
            # value of some long flag the walk does not know does — and a
            # newline in the selector would corrupt the line-oriented
            # extraction protocol below. Such a token counts for nothing
            # here, so its invocation stays numberless.
            if a and "\n" not in a and not a.startswith("-") and sel is None:
                sel = a
        if number is None:
            if sel is None:
                numberless = True
                numberless_count += 1
                if branch_moved_seen:
                    branchmove = True
        else:
            merges.append((number, flag))
        if first:
            first_flag = flag
            first_prefix_repo = prefix_repo
            first_repo_env = gh_repo_env
            first_env_unresolvable = gh_repo_unresolvable or (
                in_child and child_gh_repo_exported
            )
        if sel is not None and not selector:
            selector = sel
            url = PR_URL_RE.match(sel)
            if url:
                selector_repo = f"{url.group(1)}/{url.group(2)}"
    if chdir_cd and not chdir_affects_merge(text):
        # Every cd the list order found sits in a subshell, a comment or
        # another command's arguments — none of them can move the merge.
        chdir_cd = False
    chdir = chdir_cd or chdir_runner
    # Precedence (matching gh): URL selector_repo > -R/--repo >
    # heredoc_sub_prefix_merged > prefix GH_REPO= > earlier exported GH_REPO
    # (`heredoc_sub_prefix` is command-wide, so `heredoc_sub_prefix_merged`
    # sits below `selector_repo` and `repo` and above `first_prefix_repo`:
    # `GH_REPO=$(cat <<E\no/r\nE\n) gh pr view 1; gh pr merge 7` refuses).
    # Refuse when the WINNING source is unresolvable or non-literal; a
    # shadowed lower-precedence dynamic source (`GH_REPO=$(calc) gh pr merge
    # 2002 -R other-x`) does not refuse.
    unresolvable = False
    if seen:
        if selector_repo:
            pass
        elif repo:
            if is_nonliteral_repo(repo):
                unresolvable = True
                repo = ""
        elif heredoc_sub_prefix_merged:
            unresolvable = True
        elif first_prefix_repo:
            if is_nonliteral_repo(first_prefix_repo):
                unresolvable = True
            else:
                repo = first_prefix_repo
        elif first_env_unresolvable:
            unresolvable = True
        elif first_repo_env:
            if is_nonliteral_repo(first_repo_env):
                unresolvable = True
            else:
                repo = first_repo_env
    return merges, numberless, first_flag, repo, selector, invoke_count, \
        selector_repo, numberless_count, chdir, fanout, unresolvable, \
        branchmove


def deep_wrapper_args(text):
    """The wrapper string arguments one level past the splitter's recursion
    cap (MAX_WRAPPER_DEPTH): exactly the strings simple_commands stopped
    unwrapping.

    A merge nested deeper than the cap would otherwise vanish silently — the
    under-arm direction this file refuses — so the caller over-arms on them
    textually instead.
    """
    strings = [text]
    for _ in range(MAX_WRAPPER_DEPTH):
        nxt = []
        for s in strings:
            try:
                nxt.extend(wrapped_command_strings(s))
            except Exception:
                pass
        strings = nxt
        if not strings:
            return []
    deep = []
    for s in strings:
        try:
            deep.extend(wrapped_command_strings(s))
        except Exception:
            pass
    return deep


_INTERPRETER_WORD_RE = re.compile(
    r"(?<![\w.-])"
    r"(?:bash|sh|zsh|dash|ksh|fish|busybox|eval|source|exec|xargs|env|sudo|trap|watch)"
    r"(?![\w.-])"
    r"|(?:^|[;&|({\s])\.(?=\s)"
)


def heredoc_bodies_inert(text):
    """True when no heredoc body in `text` can execute: `strip_heredoc_bodies`
    leaves no interpreter word (after stripping backslashes and quotes so
    backslash- or quote-split words still match), and no unquoted-delimiter
    heredoc body contains `$(` or a backtick after splicing `\\<newline>`
    continuations. Wherever a body COULD execute (or on any error), return
    False so `extract()` runs base's raw `strip_quoted(text)`."""
    try:
        stripped, regions = _strip_heredoc(text)
        if _INTERPRETER_WORD_RE.search(re.sub(r"[\\\\'\"]", "", stripped)):
            return False
        openers = heredoc_openers(text)
        if len(openers) != len(regions):
            return False
        for opener, (start, end) in zip(openers, regions):
            if not any(q in opener.group(0) for q in ("'", '"', "\\")):
                body = text[start:end].replace("\\\n", "")
                if "$(" in body or "`" in body:
                    return False
        return True
    except Exception:
        return False


def extract(text):
    """(number, delete_flag, all_numbers, numberless, repo, selector,
    invoke_count, selector_repo, numberless_count, chdir, fanout,
    unresolvable, branchmove) for `text`'s merges.

    Resolution order, each step only when the previous found nothing:
    1. the precise invocation scan;
    2. the permissive raw scan, when a quote left open anywhere in the
       command makes the splitter drop everything after it (over-arm, never
       arm-nothing). A quote inside a heredoc BODY is ignored only when no
       body can execute (no interpreter word, no substitution in an
       unquoted-delimiter body) — otherwise the raw check runs as before —
       so an apostrophe in a `--body-file - <<'EOF'` PR body no longer sends
       the body text to the raw scan, which had read `gh pr merge <N>` there
       and armed a number from later prose;
    3. the raw textual scan over strings past the wrapper-depth cap;
    4. nothing — the caller decides on numberless.

    Steps 2 and 3 resolve at most one number and report NO delete flag,
    NO repo, NO selector, NO invocation count, NO selector repo, NO chdir,
    NO fanout, NO unresolvable and NO branchmove: they exist to OVER-arm, and
    the not-ackable delete-branch guard, the compound refusal, -R scoping,
    selector resolution, the chdir refusal, the fan-out refusal, the
    unresolvable-scope refusal and the branch-moved refusal must never hang
    off an over-arm — a false block with no way out, or a lookup against a
    repo or selector a textual scan guessed at.
    """
    try:
        merges, numberless, first_flag, repo, selector, invoke_count, \
            selector_repo, numberless_count, chdir, fanout, unresolvable, \
            branchmove = scan_invocations(text)
    except Exception:
        return legacy_scan(text) + (
            False, "", "", 0, "", 0, False, False, False, False
        )
    root_hit = False
    try:
        if root_sub_merge(text):
            root_hit = True
            unresolvable = True
            invoke_count = max(invoke_count, 1)
    except Exception:
        pass
    if merges:
        number, flag = merges[0]
        return number, flag, [m[0] for m in merges], numberless, repo, \
            selector, invoke_count, selector_repo, numberless_count, \
            chdir, fanout, unresolvable, branchmove
    if root_hit:
        return "", first_flag, [], numberless, repo, selector, invoke_count, \
            selector_repo, numberless_count, chdir, fanout, True, branchmove
    quote_target = (
        strip_heredoc_bodies(text) if heredoc_bodies_inert(text) else text
    )
    if strip_quoted(quote_target) is None:
        return legacy_scan(text) + (
            False, "", "", 0, "", 0, False, False, False, False
        )
    for s in deep_wrapper_args(text):
        capped = strip_heredoc_bodies(s)
        m = re.search(
            rf"gh\s+{_GH_REPO_FLAG_RE}pr\s+{_GH_REPO_FLAG_RE}merge\s+[\"']*(\d+)",
            capped,
        )
        if m:
            return m.group(1), False, [m.group(1)], False, "", "", 0, "", \
                0, False, False, False, False
    return "", first_flag, [], numberless, repo, selector, invoke_count, \
        selector_repo, numberless_count, chdir, fanout, unresolvable, \
        branchmove


# The review job's conclusion filter. The jq-encoded job name is spliced at
# __SYG_REVIEW_JOB_JSON__ (never a literal job name), so the probe can
# extract this one line verbatim, substitute the marker with "claude-review",
# and run canned rollups through real jq. Kept to ONE source line for that
# extraction.
_JOB_ROLLUP_FILTER = ('[.statusCheckRollup[]? | select(.name == __SYG_REVIEW_JOB_JSON__) | (.conclusion // "")] | ([.[] | select(. != "SKIPPED")] | .[0]) // (if length > 0 then "SKIPPED" else "" end)')


def _bare(value):
    """jq's `// empty` in front of the shared `s` read: null AND false yield
    nothing, everything else reads like `jq -r`."""
    return "" if value is None or value is False else json_fields.s(value)


def _int_or_zero(raw):
    """bash's `[ "$x" -gt n ] 2>/dev/null` on a protocol string: a value the
    test cannot parse makes the condition false, which is what 0 gives."""
    try:
        return int(raw)
    except (TypeError, ValueError):
        return 0


def _legacy_fields(cmd):
    """The old import-failure / extract-exception fallback, as a 13-tuple:
    legacy_scan's three facts, everything else empty — byte-for-byte what
    the old 13-line protocol printed on those paths."""
    number, flag, all_numbers = legacy_scan(cmd)
    return (number, flag, all_numbers, False, "", "", 0, "", 0,
            False, False, False, False)


def check(payload_text):
    allow = (0, "", "")

    # --- payload ----------------------------------------------------------
    try:
        payload = json.loads(payload_text)
    except Exception:
        return allow
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return allow
    tool_name = _bare(payload.get("tool_name"))
    if tool_name != "Bash":
        return allow
    tool_input = payload.get("tool_input")
    if not isinstance(tool_input, dict):
        return allow
    cmd = _bare(tool_input.get("command"))
    if not cmd:
        return allow

    # Cheap reject FIRST, exactly the wrapper's bash test (and the
    # extraction's own): `merge` after stripping quotes, backslashes and
    # newlines — catches quote-split, backslash-split and
    # line-continuation-split spellings. Documented holes: `$'\x6derge'`,
    # `$M`, `eval "$CMD"`, empty-expansion splits such as `m$()erge`.
    if "merge" not in cmd.translate(str.maketrans("", "", "\"'\\\n")):
        return allow

    # Claim-shapes stand-down (the old `source .../lib/claim-shapes.sh ||
    # exit 0`): a missing lib stands the whole check down — a blocking gate
    # must not die on infrastructure. The lib's presence — and the claim
    # scan that needs it — is pinned by this hook's probe.
    # (#785 low 1) The old code shelled a `bash -c 'source <path>'` here —
    # a second source of the same file per call on the fork path (the
    # wrapper already sourced it) and one extra subprocess on every
    # merge-mentioning call. The source's only observable was its exit
    # status, so a readable-file check stands down on the same inputs
    # (missing or unreadable lib) without the fork. A parse-broken lib used
    # to stand down here; it now degrades to "no claims" in the claim
    # scan's own `source || exit 0` — still never an unset-regex empty
    # pattern match.
    claim_shapes_path = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "claim-shapes.sh")
    if not (os.path.isfile(claim_shapes_path)
            and os.access(claim_shapes_path, os.R_OK)):
        return allow

    # --- extraction -------------------------------------------------------
    try:
        fields = extract(cmd) if _SYG_LIBS_LOADED else None
    except Exception:
        # The whole extraction, not just one stage — the old except branch
        # fell back rather than arming nothing.
        fields = None
    if fields is None:
        fields = _legacy_fields(cmd)
    (number, flag, all_numbers, numberless, repo_arg, selector,
     invoke_count, selector_repo, numberless_count, chdir, fanout,
     unresolvable, branchmove) = fields

    # The old protocol printed these thirteen lines and the bash read them
    # back as strings; stringify the same way so downstream compares are
    # the bash comparisons, byte for byte.
    pr_num = str(number)
    deletes_branch = bool(flag)
    merge_all_prs = " ".join(all_numbers)
    merge_numberless = "numberless" if numberless else ""
    merge_selector = selector
    invoke_count = str(invoke_count)
    numberless_count = str(numberless_count)
    merge_chdir = "chdir" if chdir else ""
    merge_fanout = "fanout" if fanout else ""
    merge_unresolvable = "unresolvable" if unresolvable else ""
    merge_branchmove = "branchmove" if branchmove else ""
    merge_count = len(merge_all_prs.split())
    invoke_count_n = _int_or_zero(invoke_count)
    numberless_count_n = _int_or_zero(numberless_count)

    # A URL selector carries its own repository — the winning scope.
    if selector_repo:
        repo_arg = selector_repo
    repo_scope_args = ["-R", repo_arg] if repo_arg else []

    rule = "━" * 67

    # --- ack state (fail CLOSED on read anomalies) ------------------------
    state_base = os.environ.get("XDG_STATE_HOME") or os.path.join(
        os.environ.get("HOME", ""), ".local", "state")
    seyag_dir = os.path.join(state_base, "seyag")
    state_dir = os.path.join(seyag_dir, "pr-merge-review-check")
    state_file = os.path.join(state_dir, "ack")
    ack_fault = ""

    def ack_state_usable():
        nonlocal ack_fault
        ack_fault = ""
        if os.path.islink(state_dir):
            ack_fault = "symlink at " + state_dir + " (the state directory)"
            return False
        if os.path.islink(seyag_dir):
            ack_fault = ("symlink at " + seyag_dir
                         + " (the seyag state directory)")
            return False
        if os.path.exists(state_dir) and not os.path.isdir(state_dir):
            ack_fault = state_dir + " exists and is not a directory"
            return False
        if os.path.islink(state_file):
            ack_fault = "symlink at " + state_file
            return False
        if os.path.exists(state_file) and (
                not os.path.isfile(state_file)
                or not os.access(state_file, os.R_OK)):
            ack_fault = state_file + " is not a readable regular file"
            return False
        return True

    def ack_state_holds(key):
        # A faulted state never holds anything, so an ack can never be read
        # through an anomaly (grep -qxF: exact-line, fixed-string).
        if not ack_state_usable():
            return False
        try:
            with open(state_file, "r", encoding="utf-8",
                      errors="replace") as fh:
                content = fh.read()
        except OSError:
            return False
        return key in content.split("\n")

    def ack_append(key):
        # Best-effort append; refuses to write when the state is faulted.
        # Directory 700 (parents keep their distro modes), file 600 via
        # umask 077; chmod self-heals a pre-existing wide state dir.
        if not ack_state_usable():
            return False
        try:
            os.makedirs(state_dir, mode=0o700, exist_ok=True)
        except OSError:
            return False
        try:
            os.chmod(state_dir, 0o700)
        except OSError:
            pass
        old_umask = os.umask(0o077)
        try:
            fd = os.open(state_file, os.O_WRONLY | os.O_CREAT | os.O_APPEND,
                         0o600)
        except OSError:
            os.umask(old_umask)
            return False
        try:
            os.write(fd, (key + "\n").encode("utf-8", "surrogateescape"))
            return True
        except OSError:
            return False
        finally:
            os.close(fd)
            os.umask(old_umask)

    # Ack keys: the review gate keys per PR+comment-id, the reminder per PR.
    # The release key carries the repo identity so the same PR number in two
    # repositories cannot ack each other's reminders; an unresolved repo
    # falls back to a shared "unresolved" spelling, which fails open.
    release_repo = "unresolved"
    release_key = ""

    # --- base-branch and head-ref resolution (memoized per call) ---------
    pr_base = ""
    pr_head = ""
    pr_view_resolved = False

    def resolve_pr_view():
        nonlocal pr_view_resolved, pr_base, pr_head
        if pr_view_resolved:
            return
        pr_view_resolved = True
        proc = subprocess.run(
            ["timeout", "10", "gh", "pr", "view", *repo_scope_args, pr_num,
             "--json", "baseRefName,headRefName",
             "--jq", '(.baseRefName // ""), (.headRefName // "")'],
            capture_output=True)
        view = (proc.stdout.decode("utf-8", "replace").rstrip("\n")
                if proc.returncode == 0 else "")
        lines = view.split("\n") if view else []
        pr_base = lines[0] if len(lines) > 0 else ""
        pr_head = lines[1] if len(lines) > 1 else ""

    repo = ""
    default_branch = ""
    repo_resolved = False

    def resolve_repo():
        nonlocal repo_resolved, repo, default_branch, release_repo, release_key
        if repo_resolved:
            return
        repo_resolved = True
        proc = subprocess.run(
            ["timeout", "10", "gh", "repo", "view", *repo_scope_args,
             "--json", "nameWithOwner,defaultBranchRef",
             "--jq", '(.nameWithOwner // ""), (.defaultBranchRef.name // "")'],
            capture_output=True)
        view = (proc.stdout.decode("utf-8", "replace").rstrip("\n")
                if proc.returncode == 0 else "")
        lines = view.split("\n") if view else []
        repo = lines[0] if len(lines) > 0 else ""
        default_branch = lines[1] if len(lines) > 1 else ""
        release_repo = repo or "unresolved"
        release_key = "RELEASE:" + release_repo + ":" + pr_num

    def release_reminder_due():
        # A priming call (pr-ci-wait) surfaces only the review; the reminder
        # and its RELEASE ack stay for the real merge call. The ack check
        # runs FIRST, before any network call.
        if os.environ.get("SYG_MERGE_REVIEW_PRIMING", "") == "1":
            return False
        resolve_repo()
        if ack_state_holds(release_key):
            return False
        resolve_pr_view()
        if not default_branch:
            return False
        return pr_base == default_branch

    # --- delete-branch precondition helpers -------------------------------
    def repo_slug_hoststrip(slug):
        # gh accepts a HOST/OWNER/REPO spelling for -R; drop the leading
        # host component (the only three-part form).
        if slug.count("/") >= 2:
            return slug[slug.index("/") + 1:]
        return slug

    def repo_slug_normalized(slug):
        # GitHub owner/repo is case-insensitive.
        return repo_slug_hoststrip(slug).lower()

    def cwd_repo_slug():
        # The cwd repository's owner/name, parsed LOCALLY from the git
        # remote — no network, no gh. Anything unparseable yields "".
        url = ""
        proc = subprocess.run(["git", "remote", "get-url", "origin"],
                              capture_output=True)
        if proc.returncode == 0:
            url = proc.stdout.decode("utf-8", "replace").rstrip("\n")
        if not url:
            proc = subprocess.run(["git", "remote"], capture_output=True)
            remotes = proc.stdout.decode("utf-8", "replace")
            first = remotes.split("\n")[0] if remotes else ""
            if first:
                proc = subprocess.run(["git", "remote", "get-url", first],
                                      capture_output=True)
                if proc.returncode == 0:
                    url = proc.stdout.decode("utf-8", "replace").rstrip("\n")
        if not url:
            return ""
        for prefix in ("ssh://", "http://", "https://"):
            if url.startswith(prefix):
                url = url[len(prefix):]
        if url.startswith("git@"):
            url = url[4:]
        if ":" in url:
            url = url[url.index(":") + 1:]  # scp form: host rides the colon
        elif "/" in url:
            url = url[url.index("/") + 1:]  # plain form: leading host
        if url.endswith("/"):
            url = url[:-1]
        if url.endswith(".git"):
            url = url[:-4]
        if "/" not in url:
            return ""
        return url[:url.rindex("/")] + "/" + url[url.rindex("/") + 1:]

    # --- reminder block ----------------------------------------------------
    def print_release_block():
        default_reminder = ("This PR merges into the repository's default "
                            "branch — run this project's post-merge steps "
                            "(version bump, release, deploy) before starting "
                            "other work.")
        reminder = (os.environ.get("SYG_MERGE_REVIEW_RELEASE_REMINDER")
                    or default_reminder)
        return (rule + "\n"
                + "DEFAULT-BRANCH MERGE — PR #" + pr_num
                + " merges into the repo's default branch ("
                + (default_branch or "<unresolved>") + ").\n\n"
                + reminder + "\n\n"
                + "Retry the same merge command to proceed.\n"
                + rule + "\n")

    def release_block_then_exit(reason_line, body_first_line=None):
        # Without a review there is nothing to inject, so the review gate
        # itself allows the merge — but a default-branch PR still owes its
        # reminder, and stderr only reaches the agent on the blocking path,
        # so delivering it means blocking once.
        if not release_reminder_due():
            return (0, "", "")
        out = (rule + "\n"
               + "PR MERGE GATE — " + (reason_line or "no usable review")
               + " for PR #" + pr_num + "\n"
               + rule + "\n\n"
               + (body_first_line if body_first_line is not None else
                  "The review gate has nothing to surface, so it is not "
                  "blocking on that.") + "\n"
               + "This block is the default-branch merge reminder, which "
                 "does NOT depend on a\n"
               + "review existing. Retry the same merge command to proceed."
                 "\n\n"
               + print_release_block()
               + rule + "\n")
        if not ack_state_usable():
            # Fail CLOSED on a faulted state path: no write through it, and
            # the merge stays blocked until the path is fixed.
            out += ("WARNING: the merge-review ack state is unusable ("
                    + ack_fault + ") — this reminder\n"
                    + "cannot be acked, so retries will keep blocking until "
                      "the state path is fixed.\n"
                    + "Nothing was written through it.\n")
            return (2, "", out)
        if ack_append(release_key):
            try:
                os.chmod(state_file, 0o600)
            except OSError:
                pass
            return (2, "", out)
        # Healthy state, failed write — fail open rather than block forever.
        # No warning: this is the exit-0 path, where stderr reaches nobody
        # (the header's rule), so both a warning line and the reminder banner
        # printed above are lost for this attempt.
        return (0, "", "")

    # === the five refusals, before any network call =======================
    # COMPOUND: arming on the FIRST merge is right as far as it goes — and
    # observed insufficient: a single call chaining two merges fired the gate
    # for the first PR only. NOT ACKABLE, on purpose: acking would let the
    # identical command through on the retry and reproduce the hole exactly.
    if (merge_count > 1
            or (merge_count >= 1 and merge_numberless == "numberless")
            or (invoke_count_n > 1 and merge_selector)):
        refusal_prs = merge_all_prs
        refusal_total = merge_count
        # One clause per invocation kind, count-derived, so a triple like two
        # bare merges beside a selector merge breaks down honestly.
        numberless_merges = numberless_count_n
        while numberless_merges > 0:
            refusal_prs = (refusal_prs
                           + " + a numberless merge (gh infers the PR from "
                             "the current branch)") if refusal_prs else (
                "+ a numberless merge (gh infers the PR from the current "
                "branch)")
            refusal_total += 1
            numberless_merges -= 1
        if merge_selector:
            # Selector invocations = everything the precise scan saw that is
            # neither numbered nor numberless.
            selector_merges = invoke_count_n - merge_count - numberless_count_n
            while selector_merges > 0:
                refusal_prs = (refusal_prs
                               + " + a merge naming its PR by branch or URL"
                               ) if refusal_prs else (
                    "+ a merge naming its PR by branch or URL")
                refusal_total += 1
                selector_merges -= 1
        banner = (rule + "\n"
                  + "ONE MERGE PER COMMAND — compound merge refused\n"
                  + rule + "\n\n"
                  + "This command invokes `gh pr merge` more than once: "
                    + refusal_prs + "\n\n"
                  + "The review gate arms on the FIRST invocation only, so "
                    "every merge after it\n"
                  + "would run without its own review-ack cycle — the check "
                    "would report green\n"
                  + "having read one review out of " + str(refusal_total)
                    + ".\n\n"
                  + "Run them as separate calls, one PR per command, so each "
                    "merge is gated:\n"
                  + "  gh pr merge <first>    # read its review, then retry\n"
                  + "  gh pr merge <second>\n\n"
                  + "This refusal is not ackable — retrying the same compound "
                    "command reproduces\n"
                  + "the same gap. Nothing was acked, so no state needs "
                    "undoing.\n"
                  + rule + "\n")
        return (2, "", banner)

    # SCOPE-MOVED: a directory change before the merge in the SAME command
    # means this hook cannot know which repository the merge targets.
    # SKIPPED when the invocation already pins its repository.
    if merge_chdir == "chdir" and not repo_arg:
        banner = (rule + "\n"
                  + "MERGE SCOPE MOVED — merge after a directory change "
                    "refused\n"
                  + rule + "\n\n"
                  + "This command changes directory before `gh pr merge`, so "
                    "the PR cannot be\n"
                  + "resolved against the directory the merge will run in. "
                    "Resolving from this\n"
                  + "hook's cwd would surface the WRONG repository's review — "
                    "or none — and let\n"
                  + "the merge through ungated.\n\n"
                  + "Run the merge from the directory it targets, as its own "
                    "command:\n"
                  + "  cd <target-dir>\n"
                  + "  gh pr merge <PR>\n"
                  + "or, without changing directory, name the repository "
                    "explicitly:\n"
                  + "  gh pr merge <PR> -R <owner>/<repo>\n\n"
                  + "This refusal is not ackable — retrying the same shape "
                    "reproduces the same\n"
                  + "wrong-scope risk. Nothing was acked, so no state needs "
                    "undoing.\n"
                  + rule + "\n")
        return (2, "", banner)

    # BRANCH-MOVED: a branch switch before a numberless merge means this hook
    # resolves the PR from the branch checked out before the switch runs.
    if merge_branchmove == "branchmove":
        banner = (rule + "\n"
                  + "MERGE BRANCH MOVED — numberless merge after a branch "
                    "switch refused\n"
                  + rule + "\n\n"
                  + "This command switches branches before a numberless "
                    "`gh pr merge`, so this\n"
                  + "hook would resolve the current branch and read the "
                    "review of the wrong PR.\n\n"
                  + "Pass the PR number explicitly on the merge command:\n"
                  + "  gh pr merge <PR>\n"
                  + "or run the branch switch as its own command first:\n"
                  + "  git switch <branch>\n"
                  + "  gh pr merge\n\n"
                  + "This refusal is not ackable — retrying the same shape "
                    "reproduces the same\n"
                  + "wrong-PR risk. Nothing was acked, so no state needs "
                    "undoing.\n"
                  + rule + "\n")
        return (2, "", banner)

    # FAN-OUT: a merge under xargs/parallel runs once per input line — no
    # single review-ack cycle can cover that.
    if merge_fanout == "fanout":
        banner = (rule + "\n"
                  + "FAN-OUT MERGE REFUSED — one merge per review cycle\n"
                  + rule + "\n\n"
                  + "This command runs `gh pr merge` under xargs/parallel, "
                    "which executes it once\n"
                  + "per input — no single review-ack cycle can cover that, "
                    "and every input after\n"
                  + "the first would merge ungated.\n\n"
                  + "Run the merges as separate calls, one PR per command, so "
                    "each is gated:\n"
                  + "  gh pr merge <first>    # read its review, then retry\n"
                  + "  gh pr merge <second>\n\n"
                  + "This refusal is not ackable — retrying the same shape "
                    "reproduces the same\n"
                  + "gap. Nothing was acked, so no state needs undoing.\n"
                  + rule + "\n")
        return (2, "", banner)

    # UNRESOLVABLE-SCOPE: a dynamic repository scope (exported GH_REPO with
    # no literal value, or a non-literal -R/--repo/GH_REPO= value) cannot be
    # resolved statically — falling back to the cwd repository would fetch
    # the WRONG repo's review, or none.
    if merge_unresolvable == "unresolvable":
        banner = (rule + "\n"
                  + "MERGE SCOPE UNRESOLVABLE — dynamic repository scope "
                    "refused\n"
                  + rule + "\n\n"
                  + "This command scopes `gh pr merge` with a `GH_REPO` or "
                    "`-R`/`--repo` value that\n"
                  + "cannot be resolved statically (an exported `GH_REPO` "
                    "with no literal value in\n"
                  + "this command, or a shell expansion such as `$(...)` or "
                    "`$VAR`). Falling back\n"
                  + "to this hook's cwd would surface the WRONG repository's "
                    "review — or none —\n"
                  + "and let the merge through ungated.\n\n"
                  + "Pass a literal repository slug on the merge command:\n"
                  + "  gh pr merge <PR> -R <owner>/<repo>\n"
                  + "or as a literal prefix assignment:\n"
                  + "  GH_REPO=<owner>/<repo> gh pr merge <PR>\n\n"
                  + "This refusal is not ackable — retrying the same shape "
                    "reproduces the same\n"
                  + "wrong-scope risk. Nothing was acked, so no state needs "
                    "undoing.\n"
                  + rule + "\n")
        return (2, "", banner)

    # --- PR resolution (fail open on every lookup failure) ----------------
    if not pr_num:
        if merge_selector:
            proc = subprocess.run(
                ["timeout", "10", "gh", "pr", "view", merge_selector,
                 *repo_scope_args, "--json", "number", "-q", ".number"],
                capture_output=True)
            pr_num = (proc.stdout.decode("utf-8", "replace").rstrip("\n")
                      if proc.returncode == 0 else "")
        elif merge_numberless == "numberless":
            proc = subprocess.run(
                ["timeout", "10", "gh", "pr", "view", *repo_scope_args,
                 "--json", "number", "-q", ".number"],
                capture_output=True)
            pr_num = (proc.stdout.decode("utf-8", "replace").rstrip("\n")
                      if proc.returncode == 0 else "")
        else:
            return allow
        if not re.fullmatch(r"[0-9]+", pr_num):
            return allow

    # --- delete-branch precondition ---------------------------------------
    # The scope is OTHER worktrees only, and the whole check is skipped when
    # the invocation scopes a DIFFERENT repository. Every step below fails
    # open to "no conflict". Deliberately NOT ackable — a precondition, not a
    # review gate. Do NOT read this hook as branch protection.
    if deletes_branch:
        guard_applies = True
        cwd_slug = cwd_repo_slug()
        if repo_arg and cwd_slug:
            if repo_slug_normalized(repo_arg) != repo_slug_normalized(cwd_slug):
                guard_applies = False
        if guard_applies:
            resolve_pr_view()
            proc = subprocess.run(["git", "rev-parse", "--show-toplevel"],
                                  capture_output=True)
            current_tree = (proc.stdout.decode("utf-8", "replace")
                            .rstrip("\n") if proc.returncode == 0 else "")
            # An empty CURRENT_TREE is checked EXPLICITLY rather than left to
            # fall through — a failure of that one command must not invert
            # the guard into block-everything.
            if pr_head and current_tree:
                proc = subprocess.run(
                    ["git", "worktree", "list", "--porcelain"],
                    capture_output=True)
                # awk's `cur` comes through the ENVIRONMENT, not -v: awk
                # interprets C-style escapes in a -v assignment, and a
                # worktree path may contain a literal backslash. ENVIRON is
                # not escape-processed.
                proc = subprocess.run(
                    ["awk", "-v", "want=branch refs/heads/" + pr_head,
                     "BEGIN { cur = ENVIRON[\"CUR_TREE\"] }\n"
                     "/^worktree / { path = substr($0, 10); next }\n"
                     "$0 == want   { if (path != cur) { print path; exit } }\n"],
                    input=proc.stdout, capture_output=True,
                    env=dict(os.environ, CUR_TREE=current_tree))
                conflict_tree = (proc.stdout.decode("utf-8", "replace")
                                 .rstrip("\n"))
                if conflict_tree:
                    conflict_banner = (rule + "\n"
                        + "PR MERGE BLOCKED — head branch is checked out in "
                          "another worktree\n"
                        + rule + "\n\n"
                        + "PR #" + pr_num + " head branch:  " + pr_head + "\n"
                        + "Held by worktree:    " + conflict_tree + "\n\n"
                        + "With --delete-branch (or -d), gh merges FIRST and "
                          "then deletes the local\n"
                        + "branch. git refuses that delete while another "
                          "worktree holds the branch,\n"
                        + "so the merge lands, the remote branch goes away, "
                          "and the local branch\n"
                        + "survives looking live — while gh exits non-zero as "
                          "if nothing merged.\n\n"
                        + "Fix one of these, then re-run the same command:\n"
                        + "  git worktree remove '" + conflict_tree + "'\n"
                        + "  # refuses on a dirty tree — that means "
                          "uncommitted work lives there.\n"
                        + "  # Look before forcing; the option below needs no "
                          "--force at all.\n"
                        + "  # or, if that worktree is still needed, move it "
                          "off the branch:\n"
                        + "  git -C '" + conflict_tree + "' checkout "
                          "--detach\n\n"
                        + "Retrying without doing one of those will be "
                          "blocked again — this is a\n"
                        + "precondition, not a review gate, so there is "
                          "nothing to acknowledge.\n"
                        + rule + "\n")
                    return (2, "", conflict_banner)

    # --- review fetch (fail CLOSED here) ----------------------------------
    # The reviewer identity is configurable; the login reaches jq as an
    # --arg VALUE — data, not filter text. Capturing gh's output first
    # preserves gh's exit status so a failed fetch refuses rather than
    # reading as no review.
    review_login = os.environ.get("SYG_MERGE_REVIEW_LOGIN") or "claude[bot]"
    resolve_repo()
    repo_for_fetch = repo or repo_slug_hoststrip(repo_arg)
    review_fetch_failed = False
    review_json = ""
    if repo_for_fetch:
        proc = subprocess.run(
            ["timeout", "10", "gh", "api", "--paginate", "--slurp",
             "repos/" + repo_for_fetch + "/issues/" + pr_num
             + "/comments?per_page=100"],
            capture_output=True)
        review_raw = (proc.stdout.decode("utf-8", "replace")
                      if proc.returncode == 0 else "")
        if proc.returncode != 0 or not review_raw:
            review_fetch_failed = True
        else:
            proc = subprocess.run(
                ["jq", "--arg", "login", review_login,
                 "[.[][] | select(.user.login == $login)] | "
                 "sort_by(.created_at) | last"],
                input=review_raw.encode("utf-8", "surrogateescape"),
                capture_output=True)
            if proc.returncode != 0:
                review_fetch_failed = True
            else:
                review_json = (proc.stdout.decode("utf-8", "replace")
                               .rstrip("\n"))
    else:
        review_fetch_failed = True

    if review_fetch_failed:
        banner = (rule + "\n"
                  + "MERGE REVIEW UNREADABLE — the review could not be read\n"
                  + rule + "\n\n"
                  + "The repository lookup or the `gh api` review fetch for "
                    "PR #" + pr_num
                    + " failed, timed out or returned unreadable output.\n"
                  + "Nothing was read, so this merge cannot be judged "
                    "reviewed.\n\n"
                  + "Retry the merge command once `gh` works.\n\n"
                  + "This refusal is not ackable — nothing was read and "
                    "nothing was acked.\n"
                  + rule + "\n")
        return (2, "", banner)

    # --- no review comment on this PR --------------------------------------
    def no_review_reason():
        header = "no review comment found"
        detail = ""
        if not release_reminder_due():
            return header, detail
        # Both facts come from their OWN bounded gh call, made only on this
        # path — never from resolve_pr_view. The workflow/job names reach
        # their jq filters as ENCODED literals, not spliced text.
        review_workflow_path = (os.environ.get("SYG_MERGE_REVIEW_WORKFLOW")
                                or ".github/workflows/claude-code-review.yml")
        review_job_name = (os.environ.get("SYG_MERGE_REVIEW_JOB")
                           or "claude-review")

        def jq_n_encode(value):
            proc = subprocess.run(["jq", "-n", "--arg", "v", value, "$v"],
                                  capture_output=True)
            return (proc.stdout.decode("utf-8", "replace").rstrip("\n")
                    if proc.returncode == 0 else "")

        wf_json = jq_n_encode(review_workflow_path)
        job_json = jq_n_encode(review_job_name)
        proc = subprocess.run(
            ["timeout", "10", "gh", "pr", "view", *repo_scope_args, pr_num,
             "--json", "author,files",
             "--jq", '(.author.login // ""),\n              ([.files[]?.path]'
                     ' | any(. == ' + wf_json + ') | tostring)'],
            capture_output=True)
        facts = (proc.stdout.decode("utf-8", "replace").rstrip("\n")
                 if proc.returncode == 0 else "")
        lines = facts.split("\n") if facts else []
        pr_author = lines[0] if len(lines) > 0 else ""
        pr_edits_review_workflow = lines[1] if len(lines) > 1 else ""
        # A SKIPPED review job has no log, so a log instruction cannot be
        # followed. A separate call on purpose, so a rollup failure cannot
        # blank the author/files facts. A job can appear under more than one
        # entry; a non-SKIPPED entry wins.
        # The review job's conclusion filter: the jq-encoded job name spliced
        # into the template (the same filter text the fork wrapper carried,
        # whose placeholder was ${REVIEW_JOB_JSON} — the probe extracts the
        # module-level template line and substitutes __SYG_REVIEW_JOB_JSON__
        # to run canned rollups through real jq).
        job_filter = _JOB_ROLLUP_FILTER.replace("__SYG_REVIEW_JOB_JSON__",
                                                job_json)
        proc = subprocess.run(
            ["timeout", "10", "gh", "pr", "view", *repo_scope_args, pr_num,
             "--json", "statusCheckRollup", "--jq", job_filter],
            capture_output=True)
        review_job_state = (proc.stdout.decode("utf-8", "replace")
                            .rstrip("\n") if proc.returncode == 0 else "")
        if review_job_state == "SKIPPED":
            header = ("no review comment (the review job was skipped, so no "
                      "log exists)")
            detail = ("The " + review_job_name
                      + " job was skipped for this PR's head commit, so "
                        "there is no\n"
                      + "log to read. A rerun of this same run most likely "
                        "will not post a review; a later\n"
                      + "event on the PR (a new push, or a change to the "
                        "job's own if: condition) can.")
        elif pr_edits_review_workflow == "true":
            header = "no review comment (most likely skipped itself)"
            detail = ("This PR changes " + review_workflow_path
                      + ". A review action commonly skips\n"
                      + "itself when the PR edits its own workflow file; "
                        "confirm in the review job's\n"
                      + "log before rerunning it.")
        elif pr_author in ("app/dependabot", "dependabot[bot]"):
            header = ("no review comment (dependabot PRs are typically "
                      "skipped by the review workflow's author filter)")
            detail = ("This PR is dependabot's, and review workflows "
                      "commonly skip PRs by that\n"
                      + "author, so there is most likely no review to wait "
                        "for or rerun.")
        return header, detail

    if not review_json or review_json == "null":
        header, detail = no_review_reason()
        if detail:
            return release_block_then_exit(header, detail)
        return release_block_then_exit(header)

    # --- review fields ------------------------------------------------------
    proc = subprocess.run(
        ["jq", "-r",
         '(.id // "" | tostring), (.created_at // ""), (.updated_at // "")'],
        input=review_json.encode("utf-8", "surrogateescape"),
        capture_output=True)
    field_lines = proc.stdout.decode("utf-8", "replace").split("\n")
    if field_lines and field_lines[-1] == "":
        field_lines.pop()
    review_id = field_lines[0] if len(field_lines) > 0 else ""
    review_created = field_lines[1] if len(field_lines) > 1 else ""
    review_ts = field_lines[2] if len(field_lines) > 2 else ""
    proc = subprocess.run(["jq", "-r", ".body // empty"],
                          input=review_json.encode("utf-8", "surrogateescape"),
                          capture_output=True)
    review_body = proc.stdout.decode("utf-8", "replace").rstrip("\n")

    if not review_id or not review_body:
        # Malformed response or empty review. Allow the merge rather than
        # block on an unparseable state. The reminder is independent of that
        # and still owed.
        return release_block_then_exit(
            "a review comment was found but did not parse")

    # Origin-language scan: reviews that scope findings as "pre-existing" /
    # "not a regression" invite dismissal-by-origin. Line-count, not boolean,
    # so the warning can say how much of it there is; false positives cost
    # one reminder paragraph, never a block.
    proc = subprocess.run(
        ["grep", "-icE",
         "pre-?existing|pre-?dates|not a regression"
         "|not introduced (by|in) this|existing behavior"
         "|consistent with existing|already (present|existed)"],
        input=(review_body + "\n").encode("utf-8", "surrogateescape"),
        capture_output=True)
    try:
        origin_hits = int(proc.stdout.decode("utf-8", "replace").strip())
    except ValueError:
        origin_hits = 0

    # Per-(PR, comment-id, updated_at) key: a fresh review re-arms, and so
    # does an EDIT of the picked (newest) comment — the moved timestamp
    # re-arms the gate carrying the new body.
    ack_key = pr_num + ":" + review_id + ":" + review_ts

    # Acked-retry path: the review has already been surfaced for this
    # comment-id. A FAULTED state reads as NOT acked here — fail closed.
    if ack_state_holds(ack_key):
        return release_block_then_exit(
            "the review was already acked",
            "The review for this PR was surfaced and acknowledged on an "
            "earlier call.")

    # --- added-comment claim scan -------------------------------------------
    # `gh pr diff <number>` writes the unified diff to stdout; a fetch that
    # fails leaves PR_DIFF empty and the scan silently produces nothing —
    # it must never block a merge nor warn about itself.
    proc = subprocess.run(
        ["timeout", "10", "gh", "pr", "diff", *repo_scope_args, pr_num],
        capture_output=True)
    pr_diff = (proc.stdout.decode("utf-8", "replace").rstrip("\n")
               if proc.returncode == 0 else "")
    # The comment lines this diff ADDS, filtered to claim vocabulary. The
    # vocabulary and its anchoring live in lib/claim-shapes.sh (stand-down
    # already handled above). False positives cost one paragraph, never a
    # block. Count the FULL match set, THEN cap what gets displayed — the
    # banner names the truncation.
    # (#785 low 2) The path reaches bash as a POSITIONAL argument ($1), never
    # spliced into single quotes — a `'` in the plugin path must not break
    # the scan (the worktree-branch ERE helper's pattern).
    claim_script = ("source \"$1\" || exit 0; "
                    "grep -E '^\\+[^+]' | "
                    "grep -E \"^\\+[[:space:]]*(//|\\*|/\\*|#|\\\"\\\"\\\""
                    "|''')\" | "
                    "grep -iE \"$CLAIM_SHAPE_CORE_REGEX\"")
    proc = subprocess.run(["bash", "-c", claim_script, "syg",
                           claim_shapes_path],
                          input=pr_diff.encode("utf-8", "surrogateescape"),
                          capture_output=True)
    claim_all = proc.stdout.decode("utf-8", "replace").rstrip("\n")
    claim_display_cap = 12
    claim_hits = 0
    claim_lines = ""
    if claim_all:
        claim_hits = claim_all.count("\n") + 1
        claim_lines = "\n".join(claim_all.split("\n")[:claim_display_cap])

    # --- first-call path: inject the review FIRST, then ack and exit 2 -----
    # Inject-before-ack ordering matters: if anything interrupts between the
    # two steps, the failure mode under inject-first is "review printed but
    # no ack" → next call re-injects (harmless double-display).
    release_due = release_reminder_due()
    banner = (rule + "\n"
              + "PR MERGE GATE — latest " + review_login + " review for PR #"
                + pr_num + "\n"
              + "Posted: " + review_created + " (updated " + review_ts + ")\n"
              + rule + "\n\n"
              + review_body + "\n\n"
              + rule + "\n"
              + "This review's content is now in your context.\n\n"
              + "  - If the review is LGTM with no actionable items, retry "
                "the same merge\n"
              + "    command — it will proceed (this comment-id is now "
                "acked).\n"
              + "  - If the review surfaced a substantive finding (a review "
                "can differ from\n"
              + "    what an earlier round saw), report it to the user and "
                "ask whether to\n"
              + "    proceed, fix, or backlog.\n\n"
              + "RE-DERIVE THE NUMBERS: before retrying the merge, re-run "
                "the command behind\n"
              + "every count, ratio, and enumeration in the PR body and "
                "commit message and\n"
              + "fix what moved — self-reported numbers are written once at "
                "peak confidence\n"
              + "and never re-read, and reviewers have caught stale ones on "
                "most PRs that\n"
              + "carried them.\n\n")
    if claim_hits > 0:
        if claim_hits > claim_display_cap:
            banner += ("⚠ CLAIM-SHAPED ADDED COMMENTS (showing first "
                       + str(claim_display_cap) + " of " + str(claim_hits)
                       + ").\n")
        else:
            banner += ("⚠ CLAIM-SHAPED ADDED COMMENTS (" + str(claim_hits)
                       + " line(s)).\n")
        banner += claim_lines + "\n\n"
        banner += ("Added comments asserting certainty, provenance, or "
                   "counts are claims the\n"
                   "re-derive step above cannot reach: it re-runs the "
                   "numbers in the PR body\n"
                   "and commit message, not prose committed beside the code, "
                   "which nothing\n"
                   "reads again. Before retrying the merge, verify each line "
                   "above against\n"
                   "the code it describes — grep the assignment or call "
                   "sites — or hedge it\n"
                   "in the comment itself. A permanent comment that a later "
                   "reader falsifies\n"
                   "is the defect class this scan exists for.\n\n"
                   "Verify against the PR HEAD REF, not the working tree. "
                   "This instruction\n"
                   "fires at merge time, when the shell is standing on "
                   "whatever branch was\n"
                   "last checked out while the code these comments describe "
                   "lives on the PR\n"
                   "branch — a working-tree grep has already answered with "
                   "the pre-PR text\n"
                   "for a line this scan flagged. Read it off the ref "
                   "instead:\n\n"
                   "  git show origin/" + (pr_head or "<pr-head-branch>")
                     + ":<path>\n"
                   "  git grep <pattern> origin/"
                     + (pr_head or "<pr-head-branch>") + "\n\n")
    if origin_hits > 0:
        banner += ("⚠ ORIGIN-LANGUAGE DETECTED (" + str(origin_hits)
                   + " matching line(s)). This review scopes at\n"
                   "least one finding as pre-existing / not-a-regression. "
                   "Origin is NOT a\n"
                   "correctness verdict. Before retrying the merge, give "
                   "each such finding a\n"
                   "merits disposition in your user-facing summary: fix now "
                   "/ backlog entry\n"
                   "with promote-when / correct-as-is WITH the technical "
                   "reason. \"Pre-existing\"\n"
                   "may not be the operative reason.\n\n")
    if release_due:
        banner += print_release_block()
    banner += ("Do NOT bypass this gate by editing the ack state. The gate's "
               "purpose is to\n"
               "ensure the latest review is in context at merge time — not an "
               "obstacle to\n"
               "be routed around.\n"
               + rule + "\n")

    # --- ack writes ---------------------------------------------------------
    # A FAULTED state path is refused above all else: the block has printed,
    # the warning says the retry will block too, and nothing is written
    # through the anomaly (fail closed). A failed write on a healthy file
    # also fails closed, with the escape named — the OWNER's, not the
    # agent's: SYG_DISABLE=guards-pr only from the SESSION environment.
    if not ack_state_usable():
        banner += ("WARNING: the merge-review ack state is unusable ("
                   + ack_fault + ") — this block\n"
                   "cannot be acked, so retries will keep blocking until the "
                   "state path is fixed.\n"
                   "Nothing was written through it.\n")
        return (2, "", banner)
    if not ack_append(ack_key):
        banner += ("WARNING: pr-merge-review-check ack write failed ("
                   + state_file + ") — the merge stays blocked\n"
                   "so this review is not lost to a stream nobody sees. "
                   "Report the fault to the session\n"
                   "owner: SYG_DISABLE=guards-pr disables this gate, but "
                   "only from the SESSION\n"
                   "environment (settings/launch) — not from this shell.\n")
        return (2, "", banner)
    # Ack the default-branch reminder too when it was just shown. Best-effort:
    # this exit is already blocking for the review, so a failed reminder
    # append here never adds another block.
    if release_due:
        ack_append(release_key)
    try:
        os.chmod(state_file, 0o600)
    except OSError:
        pass
    return (2, "", banner)

