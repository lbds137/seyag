#!/usr/bin/env bash
# PreToolUse hook (matcher: Bash) — blocks a `git commit` whose ADDED code-
# comment lines carry a temporal marker: a date, a PR/issue number, a review
# round or an epic-phase tag. Those rot the moment they are written; the
# invariant belongs in the comment, the history in the commit message or PR body.
#
# TRIGGER: a command the shared splitter (`lib/shell_quotes.py`) finds running
# `git commit`, global options honored (`git -C <dir>`; the repo dir otherwise
# comes from the event's cwd, tracking a literal `cd`). A command whose text
# lacks `commit` exits before any python spawns.
#
# LINES JUDGED: added lines of the change the commit will carry, as
# `lib/commit_diff.py` computes them (`commit_lines`; its docstring lists the
# sources: staged, a same-command `git add`/`git stage`, `commit -a`, a
# pathspec commit, and the over-approximation accepted).
#
# FILES JUDGED: the extensions in CODE_EXTS below, plus an extensionless file
# whose first line is a bash/sh/python/node shebang (read from the working
# tree). Markdown and other prose are never judged. A file whose first 5 lines
# hold `AUTO-GENERATED FILE` or `@generated` is skipped: a generator's
# `Generated at: <date>` header is a meta-stamp, not authored archaeology.
#
# COMMENT PREFIX, per language (full-line comments only; an inline trailing
# comment is intentionally not judged, since telling it from a string literal
# needs a real lexer): `#` for py/sh/bash/rb and bash/sh/python shebang files
# (plus `"""` / `'''` for python); `//`, `*`, `/*` for the C family, js/ts, go,
# rs, java, kt, cs, swift, prisma and node-shebang files. The split is
# per-language because a combined regex would flag a TS private field such as
# `#count = new Date('2026-…')`. A `#!` line is not a comment line.
#
# PATTERN: TEMPORAL_PATTERN in lib/checks/temporal-marker-guard.py, the one
# copy (the probe extracts it from the module). The date alternative is
# decade-scoped so a spec reference such as
# "RFC 3339 (2002-07-15)" passes. A bare `#NNNN` is bounded to 4-5 digits as
# the hex-colour guard: a CSS hex is 3/4/6/8 characters, so `#123`, `#123456`
# and `#1a2b3c` pass (the one gap is an all-numeric 4-digit RGBA hex). The bare
# `PR N` form is word-bounded on both sides: without the leading bound a word
# ending in `pr` opens the match (`expr 3`), without the trailing one a
# hex-ish token reads as a number (`PR 1a2b3c`). The epic-phase forms (a phase
# number with a letter suffix, the words "epic" or "post" joined to "phase",
# and a phase number followed by a change verb) are epic archaeology; a bare
# phase number with a parenthesised word names an algorithm step and passes.
#
# BLOCK: exit 2, stderr lists `file:` and each offending line (trimmed; at most
# 10 lines in all, then "and N more").
#
# BYPASS: `SYG_ALLOW_TEMPORAL=1` as an assignment in the commit command's own
# prefix (`SYG_ALLOW_TEMPORAL=1 git commit …`, `env SYG_ALLOW_TEMPORAL=1 git
# commit …`); a mention elsewhere in the command text does not count, and an
# earlier `git add`'s prefix is not the commit's.
#
# KNOWN GAPS (accepted): `--git-dir`/`--work-tree` global options are not
# followed; a variable or glob in a `-C`/`cd` path or a pathspec is not
# resolved (git then fails and the hook allows); a subshell's `cd` leaks
# forward in the tracking; a quoted/special-character path in diff headers is
# not unquoted; untracked files over 1 MB are not read; `git commit
# --pathspec-from-file` and `xargs git add` stage paths the hook cannot see;
# content written earlier in the same command (`printf … >> f && git add f &&
# git commit`) does not exist yet when this PreToolUse hook runs; staging by
# `git merge --squash`, `git cherry-pick -n` or `git apply --cached` in the same
# command is likewise invisible. Every `git diff` call pins diff.relative,
# diff.srcPrefix and diff.dstPrefix so a repo's own config cannot move the
# headers the parser reads.
#
# FAIL-OPEN: no jq/python3/git, unparsable JSON or command, or any internal
# python error → exit 0.
#
# Fixture check: run hooks/temporal-marker-guard.probe.sh after ANY edit.

set -uo pipefail
command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

INPUT=$(cat)
TOOL_NAME=$(jq -r '.tool_name // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ "$TOOL_NAME" = "Bash" ] || exit 0

CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ -n "$CMD" ] || exit 0

# Fast path: runs on every Bash call, and only a command mentioning `commit`
# can commit. Python decides the real structure.
[[ "$CMD" == *commit* ]] || exit 0

# The reads and prefilter above keep python off the fork path for a call that
# cannot hit; lib/checks/temporal-marker-guard.py's check() repeats them and
# holds the rest (the pipeline walk, the pattern, the grep subprocess and the
# block text). This wrapper delegates the captured payload and exits with its
# rc. The same check() runs in-process in event-bundle mode (run.sh --event
# with runner: "python", lib/event_bundle.py).
HOOKS_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/temporal-marker-guard <<<"$INPUT"
