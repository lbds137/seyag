#!/bin/bash
# PreToolUse hook (matcher: Bash): deny `git worktree add` commands targeting a
# path under `.claude/worktrees/<x>` (or under an agent root named by
# `SYG_WORKTREE_ROOTS`) when the branch being created fails
# `SYG_WORKTREE_BRANCH_RE` (unset or empty: `^worktree-agent-`), the exact
# extended regex `safe-worktree-clean` and `worktree-transfer` enforce.
# Opt-in `SYG_WORKTREE_STEER=1` also denies any add whose target is outside
# `<main>/.claude/worktrees/` (see STEER below).
#
# WHY:
#   `safe-worktree-clean` holds any worktree under `.claude/worktrees/` whose
#   branch fails `SYG_WORKTREE_BRANCH_RE` (`HOLD:branch-name`), so a routine
#   cleanup of a merged agent worktree needs the owner's approval when the
#   branch was misnamed at creation time.
#
# JUDGED ADDS (`hooks/lib/worktree_branch.py` + `hooks/lib/worktree_add.py`):
#   Walks the command text in execution order via `lib/shell_state.py`
#   (tracking `cd`/`pushd`/`popd`, shell variables, wrapper commands, and
#   command substitutions), parses git global options (`-C <dir>`, etc.) via
#   `lib/commit_diff.py`, and parses `git worktree add` options:
#     - Only paths whose normalized resolution has a `.claude/worktrees`
#       segment pair followed by at least one more segment
#       (`.../.claude/worktrees/<x>`), or that lie strictly under an agent
#       root from `SYG_WORKTREE_ROOTS`, are judged; other worktrees are not
#       gated by the branch rule. The roots are read from one lazy call of
#       `bin/safe-worktree-clean --print-roots --repo <effdir>`, made only when
#       `SYG_WORKTREE_ROOTS` is set and non-empty (unset: no subprocess); a
#       failing or timed-out call (5 s) means no extra roots.
#     - Remote-only name (`git worktree add <path> <name>` where `<name>` resolves
#       to no commit and a remote-tracking ref `refs/remotes/<remote>/<name>`
#       exists; observed on git 2.55.0): git creates local branch `<name>` from
#       that ref and ignores any `-b`/`-B`, so `<name>` is judged (`remote`),
#       ahead of the `-b` rule. Several remotes with the name: judged the same,
#       with the start point printed as `<remote>/<name>`. Tags, commits,
#       `origin/<name>` and existing local branches resolve and stay allowed;
#       `--detach` and `--orphan` with such a name fail in git and are not judged.
#     - Explicit branch (`-b <name>` or `-B <name>`, separate, attached as
#       `-b<name>`, or inside a short cluster such as `-qb <name>` / `-qb<name>`,
#       last flag wins): `<name>` is judged (`explicit`), unless the name is a
#       remote-only name (above).
#     - Detached (`-d` or `--detach`, including `d` in a short cluster):
#       creates no branch; allowed.
#     - No `-b`/`-B`, no `-d`/`--detach`, and a `<commit-ish>` positional is
#       given (`git worktree add <path> <commit-ish>`): checks out an existing
#       branch or detaches at the commit-ish; allowed, unless the commit-ish is
#       a remote-only name (above), which git turns into a new local branch.
#     - Implied branch (`git worktree add <path>` with no `-b`/`-B`, no
#       `-d`/`--detach`, and no `<commit-ish>`, including `--orphan` without
#       `-b`): git names the new branch after `basename(<path>)`. When
#       `git -C <effdir> show-ref --verify -q refs/heads/<basename>` exits 0,
#       that local branch already exists and is skipped; otherwise `<basename>`
#       is judged (`implied`).
#
# REGEX MATCHING (judged by lib/checks/worktree-branch-guard.py's check()):
#   Matched in bash with `[[ $branch =~ $RE ]]` — run in a bash child — so the
#   ERE dialect equals `safe-worktree-clean`'s:
#     - rc 0: allowed.
#     - rc 1: denied (exit 2) with a Fix line suggesting a sanitized git-ref
#       candidate: `worktree-agent-<slug>` when it matches `SYG_WORKTREE_BRANCH_RE`,
#       otherwise `<prefix><slug>` derived from a literal anchored prefix (plain
#       `^<lit>` or first alternative of `^(<lit>|...)`) when that candidate is
#       a valid ref matching `SYG_WORKTREE_BRANCH_RE`, or `use a branch name
#       matching <re>` for non-prefix patterns. Every denied add is listed.
#     - rc 2 (invalid extended regex): allowed (exit 0) with one non-blocking
#       `hookSpecificOutput.additionalContext` warning on stdout noting that
#       `safe-worktree-clean` will HOLD every tree as `branch-name` until fixed.
#
# STEER (`SYG_WORKTREE_STEER=1`, opt-in; unset or any other value: off):
#   Any `git worktree add` (with `-b`, detached, a commit-ish, or implied)
#   whose resolved target is not strictly under `<main>/.claude/worktrees/` is
#   denied (exit 2), even under a `SYG_WORKTREE_ROOTS` root: the roots exist to
#   clean legacy trees, steer is about where new trees go. `<main>` is the main
#   checkout of the repo at the add's effective dir (`git rev-parse
#   --git-common-dir`, its parent when the basename is `.git`; any other shape
#   or a failure: allow). A main checkout under the temp dir
#   (`tempfile.gettempdir()`, honors TMPDIR) is exempt. The Fix line prints the
#   whole corrected command.
#
# REWRITE (`SYG_WORKTREE_BRANCH_REWRITE`, default 1; set to 0 to block instead):
#   When a single top-level `git worktree add` (`explicit` or `implied`, no
#   steer deny) fails `SYG_WORKTREE_BRANCH_RE`, the hook still exits 2 with its
#   banner on stderr AND prints on stdout
#     {"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"...","updatedInput":{...}}}
#   with the branch renamed (preferring `worktree-agent-<rest>` for `worktree-<rest>`
#   when the prefix is `worktree-agent-`, else `<prefix><old>` / sanitized slug)
#   and the whole tool_input preserved. `run.sh`'s event merge forwards both
#   `updatedInput` and `additionalContext` when no other hook blocks, asks or
#   rewrites; direct runs, older `run.sh`, or agy still block. Stays a plain
#   block (empty stdout) on: `SYG_WORKTREE_BRANCH_REWRITE=0`, `SYG_WORKTREE_STEER=1`
#   steer deny, remote-only names, >1 add or >1 `-b`/`-B`, dynamic `-b` values,
#   existing local target branch, compound/wrapper adds, references to the old
#   branch elsewhere in the command chain (after masking multi-segment worktree
#   paths), non-prefix regexes with no candidate, open quotes/heredocs,
#   NUL/lone-surrogate input, length > 100000, or failed self-verification
#   (`hooks/lib/worktree_rewrite.py`).
#
# OFF SWITCH:
#   No per-command bypass env exists by design (the fix is always a branch
#   rename). Disable the component with `SYG_DISABLE=worktree-branch`, set
#   `SYG_WORKTREE_BRANCH_REWRITE=0` to block without rewriting, or set
#   `SYG_WORKTREE_BRANCH_RE` to the pattern your branches use.
#
# KNOWN BOUNDS:
#   - Refs are read before the command runs, so a name that an earlier
#     `git fetch` in the same command brings in is allowed.
#   - A remote whose name holds a `/`, or whose fetch refspec writes outside
#     `refs/remotes/<one segment>/`, is not seen (the ref lookup is
#     `refs/remotes/*/<name>`, where `*` does not cross a slash). Leftover
#     refs under `refs/remotes/` from an unconfigured remote are still seen.
#   - Unexpanded `$VAR`, backticks, or globs in the target path or effective
#     directory after `shell_state` expansion cannot be resolved statically and
#     are allowed.
#   - `env -C <dir>` / `--work-tree` / `GIT_DIR` prefix overrides not handled by
#     `commit_diff.parse_git` resolve relative paths against the shell state's
#     tracked cwd.
#   - A child script or binary that runs `git worktree add` internally is not
#     visible on the Bash command line.
#   - A command with an unterminated quote is judged as written, so a git form
#     inside or after the open quote can be flagged although bash would stop at
#     the syntax error; the lines before the open quote do run, which is why
#     the guard judges at all.
#
# FAIL-OPEN:
#   Malformed JSON, missing jq/python3/git, or any internal error -> exit 0
#   with nothing on stdout.
#
# Fixture check: run hooks/worktree-branch-guard.probe.sh after ANY edit.

set -uo pipefail

syg_drain_stdin() { IFS= read -r -d '' _ || true; }

type -P jq python3 git >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

TOOL_NAME='' CMD=''
{
  IFS= read -r -d '' TOOL_NAME \
    && IFS= read -r -d '' CMD
} < <(jq -j '
  def s: if . == null then "" elif type == "string" then . else tostring end
    | split(([0]|implode)) | join("")
    | ([10]|implode) as $nl | until((endswith($nl)|not); .[:-1]);
  "\(.tool_name | s)\u0000\(.tool_input.command | s)\u0000"
' <<<"$INPUT" 2>/dev/null) || exit 0
[ "$TOOL_NAME" = "Bash" ] || exit 0
[ -n "$CMD" ] || exit 0

case "$CMD" in
  *worktree*) ;;
  *) exit 0 ;;
esac
case "$CMD" in
  *add*) ;;
  *) exit 0 ;;
esac

# The reads and prefilters above keep python off the fork path for a call that
# cannot hit; lib/checks/worktree-branch-guard.py's check() repeats them and
# holds the rest (the judge call, the per-add verdict loop, the sanitized-slug
# fix candidates and both block texts). This wrapper delegates the captured
# payload and exits with its rc. The same check() runs in-process in
# event-bundle mode (run.sh --event with runner: "python",
# lib/event_bundle.py).
HOOKS_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/worktree-branch-guard <<<"$INPUT"
