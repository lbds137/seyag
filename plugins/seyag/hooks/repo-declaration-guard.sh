#!/usr/bin/env bash
# PreToolUse hook (matcher: Bash): block `git commit` and `git push` whose
# target repository is not on the session's declared list of repositories.
#
# OPT-IN: the `repo-declaration` component is off under every profile until
# SYG_ENABLE names it (components.tsv @optin). Even then it is inert until
# SYG_DECLARED_REPOS names at least one usable repository.
#
# CONFIG:
#   SYG_DECLARED_REPOS: colon-separated absolute paths, each any directory inside
#   a git repository. Relative entries, empty entries and entries not inside a
#   git repository are ignored; when no usable entry remains the guard is inert
#   (a typo must not lock every commit).
#
# REPO IDENTITY:
#   `git rev-parse --path-format=absolute --git-common-dir`, realpath'd, so a
#   repository's main working tree and every linked worktree count as one repo.
#   A command's target repository is the one git runs in after the command's
#   cd / pushd / popd, `git -C`, `env -C`, `--git-dir` and GIT_DIR handling —
#   the walker is lib/live_checkout.py, shared with live-checkout-guard (run in
#   its declared-repos mode via lib/live_judge.py; its docstring has the
#   contract).
#
# RULE:
#   BLOCK `commit` and `push` (any flags) whose target repository is not among
#   the declared ones. ALLOW every other git subcommand, every non-git command,
#   `push --dry-run` / `push -n`, `commit --dry-run`, and any target the walker
#   cannot resolve (unexpanded `$VAR` or glob in a cd / -C / --git-dir target,
#   a missing directory, a non-repository): fail open.
#
# BYPASS:
#   `SYG_ALLOW_UNDECLARED_REPO=1` as an assignment prefix on the git command (or
#   exported earlier in the command), or in the hook's environment, for an action
#   the owner approved.
#
# KNOWN BOUNDS:
#   - A child script that runs git internally without naming it on the command
#     line is not seen; unjudged shapes are those live-checkout-guard documents
#     (variable or escaped command names, `eval` of an unexpanded variable).
#   - `GIT_WORK_TREE` / `--work-tree` alone does not change the target: the
#     repository is the one git discovers (or `--git-dir` names).
#   - Dry-run and help detection reads words, not option values: `push` with
#     a short-option cluster holding `n` (so `-o<opt>` push options), and
#     `--dry-run` / `-h` / `--help` as a value of `-m` or `-F`, read as a dry
#     run or help and allow (fail open).
#   - A `commit` / `push` into a directory created by `git worktree add` in the
#     same command is not judged (the directory does not exist yet).
#
# FAIL-OPEN:
#   Malformed JSON, missing jq/python3/git, or any internal error -> exit 0
#   with nothing on stdout.
#
# Fixture check: run hooks/repo-declaration-guard.probe.sh after ANY edit.

set -uo pipefail

syg_drain_stdin() { IFS= read -r -d '' _ || true; }

# Inert without a declaration or when explicitly bypassed: no jq fork.
if [ -z "${SYG_DECLARED_REPOS:-}" ] || [ "${SYG_ALLOW_UNDECLARED_REPO:-}" = "1" ]; then
  syg_drain_stdin
  exit 0
fi

command -v jq >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }
command -v python3 >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }
command -v git >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

TOOL_NAME='' CMD=''
# One jq fork reads both fields as @sh assignments it evals (same parity rules
# as live-checkout-guard.sh: NUL bytes dropped, trailing newlines stripped).
PAYLOAD_FIELDS=$(jq -r '
  def s: if . == null then "" elif type == "string" then . else tostring end
    | split(([0]|implode)) | join("")
    | ([10]|implode) as $nl | until((endswith($nl)|not); .[:-1]);
  "TOOL_NAME=\(.tool_name | s | @sh) CMD=\(.tool_input.command | s | @sh)"
' <<<"$INPUT" 2>/dev/null) || exit 0
eval "$PAYLOAD_FIELDS" || exit 0
[ "$TOOL_NAME" = "Bash" ] || exit 0
[ -n "$CMD" ] || exit 0

# Cheap prefilter: only a command mentioning `git` (case-insensitive) or
# ANSI-C / locale quoting that could spell it can ever block.
if ! grep -qE '(^|[^[:alnum:]_.-])[Gg][Ii][Tt]([^[:alnum:]_-]|$)|\$['\''"]' <<<"$CMD"; then
  exit 0
fi

# The rest is the check module's. python3 -I ignores PYTHONPYCACHEPREFIX, so
# run.sh hands the per-user cache prefix over as SYG_PY_CACHE_ARG; a direct run
# falls back to -B. The captured INPUT is re-fed on stdin.
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/repo-declaration-guard <<<"$INPUT"
