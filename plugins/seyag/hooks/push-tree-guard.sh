#!/bin/bash
# PreToolUse hook (matcher: Bash): block once a push (`git push`, `gh pr create`)
# that runs in a different worktree of the same repo than the session's last
# `git commit`. Component `push-tree`; `SYG_DISABLE=push-tree` turns it off.
#
# WHY:
#   A shell that an earlier call cd'd into another unit's worktree keeps that
#   directory. A later push or `gh pr create` from it publishes the wrong branch.
#   cwd-drift-guard covers main-vs-linked only; this covers any two worktrees of
#   one repo, the main checkout included.
#
# THE RULE (judged by `hooks/lib/push_tree.py`, walking the command text via
# `lib/shell_state.py`, so `cd` and `git -C` are followed in execution order):
#   - Per session (and agent), the state records the toplevel of the last commit
#     (line 1) and each acknowledged (commit tree, push tree) pair (one tab-
#     separated line each, at most 8, newest last).
#   - `git commit` (not --dry-run) moves the commit toplevel; a commit whose
#     tree is unknown makes it unknown. Acknowledgements are not reset by a
#     commit.
#   - A tree-dependent push (`git push` with no refspec, or a refspec whose
#     source is HEAD or @; `-n`/`--dry-run` is never judged) and `gh pr create`
#     without --head/-H is a hit when its toplevel differs from the commit
#     toplevel, the (commit tree, push tree) pair is not acknowledged, and the
#     two share a git common dir (another repo never blocks). Every hit of one
#     command is recorded as acknowledged, but the record stays where it was,
#     because the command does not run. The first hit exits 2 once; re-running
#     the same command passes.
#   - A git word that is a whole-word `$` expansion (an assignment, a one-item
#     for-list item) is judged as the one word the walk resolves it to, never
#     split; one the walk cannot resolve, or whose value holds IFS whitespace,
#     drops out of the judged words.
#   - A push whose toplevel differs from the payload cwd's toplevel is named by
#     the command itself (`cd`, `pushd`, `git -C`, relative or absolute) and is
#     skipped: not a hit, and nothing is acknowledged, so a later bare push from
#     a drifted shell still blocks. A payload cwd outside any repository counts
#     as different. Exception: when the same command already committed in another
#     tree (`cd A && git commit && cd B && git push`), the push is judged.
#   - A command whose shell may be in more than one directory (a conditional cd)
#     judges each occurrence per directory. Occurrences that disagree make a
#     commit unknown and drop a push.
#   - A push whose refspec names a branch, or that deletes or sends only tags,
#     is not judged.
#   - When `--git-dir`, `--work-tree`, `GIT_DIR`, `GIT_WORK_TREE`, or
#     `GIT_COMMON_DIR` re-points git, a commit records an unknown tree (see
#     KNOWN BOUNDS for re-pointed pushes).
#
# KNOWN BOUNDS:
#   - A refspec or option value that drops out (see THE RULE) leaves the push
#     refless, so it is judged tree-dependent where the literal push naming a
#     branch passes. A loop over a multi-item list (`for b in main HEAD`) binds
#     nothing, so its `$b` drops and the push blocks although
#     `git push origin main feature` passes: one iteration may carry HEAD. A
#     dropped `-o`/`--repo`-style value makes the next word the option's value,
#     so `git push -o $X origin main` with `$X` unset judges refless too.
#   - A push in the payload cwd's own tree is judged even when the command says
#     `cd <that tree> &&` or `git -C <that tree>`: the harness removes a leading
#     `cd` to the directory the shell is already in, so the hook usually cannot
#     see one and does not track it. Re-running the command passes.
#   - The commit is recorded at PreToolUse, so a commit that then fails or has
#     nothing to commit still moves the record.
#   - The acknowledgement is per (commit tree, push tree) pair, not per command:
#     after a commit in the same tree, any later push from an acknowledged tree
#     passes.
#   - Option values that look like flags (`-o --dry-run`), short flag bundles,
#     concurrent calls in one session, and paths containing tabs or newlines are
#     not handled.
#   - Command-text scope only: a wrapper script that pushes is invisible.
#   - `git push` with a remote's push refspec config or `push.default=matching`
#     is judged as tree-dependent when no refspec is given.
#   - Git aliases (`git ci`, `git -c alias.p=push p`) are not expanded, so the
#     aliased commit or push is not judged.
#   - The prefilter matches raw text (`commit`, `push`, `pr` then `create`), so
#     a word split by quoting (`p""ush`) skips the judge.
#   - A bare push in a linked worktree can trip cwd-drift-guard and this guard
#     in the same call, so it may take two re-runs.
#   - A command with an unterminated quote is judged as written, so a git form
#     inside or after the open quote can be flagged although bash would stop at
#     the syntax error; the lines before the open quote do run, which is why
#     the guard judges at all.
#   - A push re-pointed via `--git-dir`, `--work-tree`, `GIT_DIR`,
#     `GIT_WORK_TREE`, or `GIT_COMMON_DIR` is not judged (fail-open), even if an
#     earlier commit ran in a third worktree.
#
# FAIL-OPEN:
#   No session id (or an invalid one), an invalid agent id, unreadable or
#   unwritable state, malformed JSON or missing jq/python3/git -> exit 0 with
#   nothing on stdout or stderr.
#   An error while judging a command is not one of these: under run.sh this hook
#   fails closed (events.json "onFailure": "block"), so the call is blocked and
#   the message names the error. Run directly, the wrapper still exits 0.
#
# Fixture check: run hooks/push-tree-guard.probe.sh after ANY edit.

set -uo pipefail

syg_drain_stdin() { IFS= read -r -d '' _ || true; }

type -P jq python3 git >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

TOOL_NAME='' CMD='' CWD='' SESSION_ID='' AGENT_ID=''
{
  IFS= read -r -d '' TOOL_NAME \
    && IFS= read -r -d '' CMD \
    && IFS= read -r -d '' CWD \
    && IFS= read -r -d '' SESSION_ID \
    && IFS= read -r -d '' AGENT_ID
} < <(jq -j '
  def s: if . == null then "" elif type == "string" then . else tostring end
    | split(([0]|implode)) | join("")
    | ([10]|implode) as $nl | until((endswith($nl)|not); .[:-1]);
  "\(.tool_name | s)\u0000\(.tool_input.command | s)\u0000\(.cwd | s)\u0000\(.session_id | s)\u0000\(.agent_id | s)\u0000"
' <<<"$INPUT" 2>/dev/null) || exit 0
[ "$TOOL_NAME" = "Bash" ] || exit 0
[ -n "$CMD" ] || exit 0
[ -n "$CWD" ] || exit 0

case "$CMD" in
  *commit*|*push*|*pr*create*) ;;
  *) exit 0 ;;
esac

# State key, validated the way cwd-drift-guard validates its own (no state when
# either id is invalid: nothing recorded, nothing blocked). The key itself is
# check()'s to build; this is only the cheap fork-path gate.
[[ "$SESSION_ID" =~ ^[A-Za-z0-9._-]+$ ]] && [ "$SESSION_ID" != "." ] && [ "$SESSION_ID" != ".." ] || exit 0
if [ -n "$AGENT_ID" ]; then
  [[ "$AGENT_ID" =~ ^[A-Za-z0-9._-]+$ ]] && [ "$AGENT_ID" != "." ] && [ "$AGENT_ID" != ".." ] || exit 0
fi

# The reads, prefilter and key validation above keep python off the fork path
# for a call that cannot hit; lib/checks/push-tree-guard.py's check() repeats
# them and holds the rest (the state-file path, the judge call, the verdict
# split and the block text). This wrapper delegates the captured payload and
# exits with its rc. The same check() runs in-process in event-bundle mode
# (run.sh --event with runner: "python", lib/event_bundle.py).
HOOKS_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/push-tree-guard <<<"$INPUT"
