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
#     (another repository) or `-H`/`--head` (another head branch);
#   - a body file the command itself writes (`> b.md`, `tee b.md`, `cat > b.md
#     <<EOF`, `sed -i`, `cp`/`mv`) is skipped with a note where
#     `turn_scan.bash_write_targets` recognises the write; a write it cannot see
#     (ambiguous text, a write inside `bash -c` or `$(...)`) is still linted from
#     the file's current contents;
#   - the base is read from the local `origin/*` refs, which may lag the remote:
#     a lagging `origin/<base>` moves the merge-base back, so files changed by
#     already-merged PRs count as impacted and can block (`git fetch origin`
#     fixes it);
#   - combined boolean shorthand such as `-dF b.md` takes `F` as the glued value
#     of `-d`, so the body file is not seen.
#
# BLOCKS (exit 2) when parity-matrix-lint exits 1 (lint or drift violation).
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

CWD=$(jq -r '.cwd // empty' <<<"$INPUT" 2>/dev/null) || CWD=""
[ -n "$CWD" ] || CWD=$PWD

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LINT="$HOOK_DIR/../bin/parity-matrix-lint"

# Python prints one `cwd<TAB>base<TAB>body-file` line per candidate; a base of
# `-` means "the default" (an empty field would collapse under `read`, tab being
# IFS whitespace). Any python failure allows.
CANDIDATES=$(CWD="$CWD" HOOK_LIB="$HOOK_DIR/lib" python3 -I "${SYG_PY_CACHE_ARG:--B}" - 3<<<"$CMD" <<'PYEOF' 2>/dev/null
import os
import posixpath
import sys

# An import failure exits non-zero, which the caller treats as allow (fail-open).
sys.path.insert(0, os.environ["HOOK_LIB"])
from shell_quotes import prose_skip_safe, strip_redirections, unwrap_runners
from shell_state import State, apply_dir_builtin, walk
from turn_scan import bash_write_targets

cmd = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
payload_cwd = os.environ.get("CWD") or os.getcwd()
# Paths this command writes (empty for an ambiguous command: nothing skipped).
write_targets = bash_write_targets(cmd)

# gh pr create|edit flags that take a value (their value word is not a
# positional); mirrors pr-body-ref-gate's list.
VALUE_FLAGS = frozenset((
    "-a", "--assignee", "--attach", "-B", "--base", "-H", "--head",
    "-l", "--label", "-m", "--milestone", "-p", "--project", "--recover",
    "-r", "--reviewer", "-T", "--template", "-t", "--title", "-R", "--repo",
    "--add-assignee", "--add-label", "--add-project", "--add-reviewer",
    "--remove-assignee", "--remove-label", "--remove-project", "--remove-reviewer",
    "-b", "--body", "-F", "--body-file",
))


class Context:
    def __init__(self):
        self.lines = []
        self.seen = set()
        self.visited = set()
        self.leftovers = []
        self.leftover_mode = False

    def add(self, line):
        if line not in self.seen:
            self.seen.add(line)
            self.lines.append(line)


def written_here(body_file, state):
    # True when the body file is written by this same command: an absolute
    # target as is, a relative one against the payload cwd or the walked cwd.
    for t in write_targets:
        if t.startswith("/"):
            cands = (t,)
        else:
            cands = (posixpath.join(payload_cwd, t), posixpath.join(state.cwd, t))
        if any(posixpath.normpath(c) == body_file for c in cands):
            return True
    return False


def judge(argv, state, ctx):
    stripped = strip_redirections(argv)
    a, _info = unwrap_runners(stripped)
    if len(a) < 3 or posixpath.basename(a[0]) != "gh" or a[1] != "pr" \
            or a[2] not in ("create", "edit"):
        return
    # A non-empty GH_REPO= prefix (bare or under env) targets another repo, like -R.
    prefix = stripped[: len(stripped) - len(a)]
    if any(w.startswith("GH_REPO=") and len(w) > len("GH_REPO=") for w in prefix):
        return
    verb = a[2]
    body_file = None
    base = ""
    positional = False
    other_repo = False
    i = 3
    while i < len(a):
        w = a[i]
        i += 1
        if w == "--":
            positional = positional or i < len(a)
            break
        if not w.startswith("-") or w == "-":
            positional = True
            continue
        flag, eq, val = w.partition("=")
        if w.startswith("--"):
            name = flag
        else:
            # Short flags: `-Fx`, `-F=x`, `-Bmain` carry their value glued on.
            name = w[:2]
            if len(w) > 2:
                eq, val = "=", w[2:].removeprefix("=")
        # -R: another repository; -H/--head: another branch than this
        # checkout's HEAD, which is the head the lint diffs.
        if name in ("-R", "--repo", "-H", "--head"):
            other_repo = True
        if name in VALUE_FLAGS:
            if not eq:
                if i >= len(a):
                    return
                val = a[i]
                i += 1
            if name in ("--body-file", "-F"):
                body_file = val
            elif name in ("--base", "-B"):
                base = val
    if other_repo or (verb == "edit" and positional):
        return
    if not body_file or body_file == "-":
        return
    if not body_file.startswith("/"):
        body_file = posixpath.normpath(posixpath.join(state.cwd, body_file))
    if "\t" in body_file or "\n" in body_file or "\t" in base or "\n" in base \
            or "\t" in state.cwd or "\n" in state.cwd:
        return
    if written_here(body_file, state):
        # `#skip` cannot collide with a real cwd (those start with `/`).
        ctx.add(f"#skip\t-\t{body_file}")
        return
    ctx.add(f"{state.cwd}\t{base or '-'}\t{body_file}")


def run_command(argv, state, ctx):
    if apply_dir_builtin(argv, state):
        return
    judge(list(argv), state, ctx)


ctx = Context()
prose_gate = prose_skip_safe(cmd)
walk(cmd, 0, State(payload_cwd, payload_cwd=payload_cwd), ctx, run_command,
     skip_single_quoted_spans=prose_gate)

# A substitution span the walk could not place at a command is judged against
# every state the text passed through.
ctx.leftover_mode = True
states = sorted(ctx.visited)
done = set()
while ctx.leftovers:
    span, depth = ctx.leftovers.pop(0)
    if (span, depth) in done:
        continue
    done.add((span, depth))
    for cwd, env in states:
        walk(span, depth, State(cwd, dict(env), payload_cwd), ctx, run_command,
             skip_single_quoted_spans=prose_gate)

for line in ctx.lines:
    print(line)
PYEOF
) || exit 0

[ -n "$CANDIDATES" ] || exit 0

skip_note() { echo "pr-parity-gate: skipped ($1)" >&2; }

BLOCKED=""
BUDGET=${SYG_PR_PARITY_BUDGET_S:-25}
case "$BUDGET" in
  '' | *[!0-9]* | 0) BUDGET=25 ;;
esac
SECONDS=0
while IFS=$'\t' read -r dir base file; do
  [ -n "$dir" ] || continue
  if [ "$dir" = "#skip" ]; then
    skip_note "body file written in this command: $file"
    continue
  fi
  [ -d "$dir" ] || continue
  top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || continue
  [ -f "$top/docs/harness-parity.md" ] || continue
  if [ ! -x "$LINT" ]; then
    skip_note "parity-matrix-lint not found"
    continue
  fi
  if [ ! -r "$file" ] || [ -d "$file" ]; then
    skip_note "body file not readable: $file"
    continue
  fi
  if [ -z "$base" ] || [ "$base" = "-" ]; then
    base=$(git -C "$dir" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null) || base=""
    [ -n "$base" ] || base="origin/main"
  fi
  case "$base" in
    origin/*) ;;
    *) base="origin/$base" ;;
  esac
  remaining=$((BUDGET - SECONDS))
  if [ "$remaining" -lt 2 ]; then
    skip_note "time budget spent"
    continue
  fi
  if command -v timeout >/dev/null 2>&1; then
    out=$(timeout "$remaining" "$LINT" --root "$dir" --diff-base "$base" --pr-body "$file" 2>&1)
  else
    out=$("$LINT" --root "$dir" --diff-base "$base" --pr-body "$file" 2>&1)
  fi
  rc=$?
  case "$rc" in
    0) ;;
    1) BLOCKED="${BLOCKED:+$BLOCKED
}$out" ;;
    124) skip_note "parity-matrix-lint timed out (budget $BUDGET s)" ;;
    *) skip_note "parity-matrix-lint exited $rc" ;;
  esac
done <<<"$CANDIDATES"

[ -n "$BLOCKED" ] || exit 0

cat >&2 <<EOF
PR PARITY GATE — parity-matrix-lint failed on this PR (a missing row citation or a matrix error)
$BLOCKED
Fix: cite each missing row ID above in the PR body, or fix the docs/harness-parity.md error it names, then retry.
Off switch: SYG_DISABLE=pr-parity
EOF
exit 2
