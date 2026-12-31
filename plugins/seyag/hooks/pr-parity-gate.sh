#!/bin/bash
# PreToolUse hook (matcher: Bash) — runs the parity-matrix drift check on a PR
# body file BEFORE `gh pr create` / `gh pr edit` sends it, so a missing
# parity-row citation fails here instead of in the PR's CI `parity-drift` job
# (which runs `parity-matrix-lint --diff-base <base> --pr-body <body>`; this
# hook runs the same command with the body file the PR is about to carry and
# the diff base the PR will have).
#
# Scope: a `gh pr create` or `gh pr edit` simple command (found with
# lib/shell_quotes + lib/shell_state, so `cd <repo> && gh pr create …`, wrappers
# and env prefixes resolve to the right repository) that names its body with
# `--body-file F`, `--body-file=F` or `-F F`, in a repo whose toplevel holds
# docs/harness-parity.md. The base is `--base B` / `-B B` / `--base=B`, else the
# default branch from `git symbolic-ref --short refs/remotes/origin/HEAD`, else
# `origin/main`; a bare `B` becomes `origin/B`. A relative F resolves against
# the cwd the walker tracked to that command.
#
# KNOWN GAPS (documented, not fixed here — CI still runs the real check):
#   - an inline body (`-b` / `--body`, or none) is not checked;
#   - `gh pr edit` with a positional PR number, URL or branch is skipped (its
#     head is not this checkout's HEAD), as is any command with `-R`/`--repo`
#     (another repository); `-H`/`--head` naming a branch other than this
#     checkout's HEAD (after any `owner:`, or on a detached HEAD) is skipped
#     with a note (a `-H`/`--head` matching the current branch is checked; the
#     `owner:` part is not compared with any remote);
#   - a body file the command itself writes (`> b.md`, `tee b.md`, `cat > b.md
#     <<EOF`, `sed -i`, `cp`/`mv`) is skipped with a note where
#     `written_files.WriteLog` records the write before the PR create runs (a
#     heredoc with a quoted delimiter is read as the file's text; the skip
#     applies to any write the log records, whatever its text); a write it
#     does not record (a `>|` redirect, a write through a program it does not
#     know, `cp`/`mv` into a directory) is still linted from the file's
#     current contents. A PR create reached only inside text a shell runs (a
#     left-over span) is judged after the whole command has been walked, so a
#     write that comes after it also counts as a skip;
#   - the base is read from the local `origin/*` refs, which may lag the remote:
#     a lagging `origin/<base>` moves the merge-base back, so files changed by
#     already-merged PRs count as impacted and can block (`git fetch origin`
#     fixes it);
#   - combined boolean shorthand such as `-dF b.md` takes `F` as the glued value
#     of `-d`, so the body file is not seen.
#
# BLOCKS (exit 2) when parity-matrix-lint exits 1 (lint or drift violation),
# and when a `--body-file`/`-F`, `--base`/`-B` or `--head`/`-H` value word
# cannot be read from the shell state the walker tracked (a loop item or a
# command's output it could not bind): a value the shell may build as anything
# is blocked, never skipped, in a repo with docs/harness-parity.md.
# FAIL-OPEN (exit 0, one stderr note `pr-parity-gate: skipped (<reason>)`)
# on any other lint result — usage error (2), the time budget (25 s across all
# candidates; test seam SYG_PR_PARITY_BUDGET_S, a positive integer, else the
# default), a missing lint, an unreadable body file, a python failure — because
# CI runs the real check.
# A repo without docs/harness-parity.md is untouched (silent exit 0).
#
# Component: pr-parity (profiles full and guards); SYG_DISABLE=pr-parity turns
# it off. pr-body-ref-gate is a separate hook and is not affected.
#
# Fixture check: run hooks/pr-parity-gate.probe.sh after ANY edit.

set -uo pipefail
command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

INPUT=$(cat)
CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null) || CMD=""
[ -n "$CMD" ] || exit 0

# Fast path: nothing to judge without gh, pr and create|edit in the text.
case "$CMD" in
  *gh*) ;;
  *) exit 0 ;;
esac
case "$CMD" in
  *pr*) ;;
  *) exit 0 ;;
esac
case "$CMD" in
  *create* | *edit*) ;;
  *) exit 0 ;;
esac

# The fast path above keeps python off the fork path for a call that cannot
# hit; lib/checks/pr-parity-gate.py's check() repeats it and holds the rest
# (the candidate walk, the lint loop, skip notes and block text). This wrapper
# delegates the captured payload and exits with its rc. The same check() runs
# in-process in event-bundle mode (run.sh --event with runner: "python",
# lib/event_bundle.py).
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/pr-parity-gate <<<"$INPUT"
