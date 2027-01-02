#!/bin/bash
# PreToolUse hook (matcher: Bash): ask the owner before a hand-typed force push,
# and block a push whose refspec source can expand to nothing (TASK-454).
# Component `force-push`; `SYG_DISABLE=force-push` turns it off.
#
# WHY:
#   The core rule says to ask before `git push --force`, but nothing enforced it:
#   a force push rewrites remote history and cannot be undone from the session.
#   `fixup-push` is the sanctioned route (it proves the rewrite and pushes with a
#   pinned lease), so a hand-typed force push is the one to put in front of the
#   owner.
#
# THE RULE (judged by `hooks/lib/force_push.py`, walking the command text via
# `lib/shell_state.py`, so `cd` and `git -C` are followed in execution order):
#   - The hook never exits 2. A hit prints one JSON object on stdout,
#     `permissionDecision: "ask"` with the reason, and exits 0: a real permission
#     prompt to the owner (under agy, a deny unless SYG_AGY_ASK=ask). Several hits in
#     one command name the first only.
#   - An empty-source hit prints `permissionDecision: "deny"` and exits 0: a block,
#     not a prompt. A refspec whose source is only shell expansions, none of them
#     guaranteed non-empty (`"$C:refs/heads/b"`), is one: with C empty, git reads
#     `:refs/heads/b` and deletes b on the remote. `${C:?}` and `${C:-word}` with a
#     non-empty literal word pass. A deny wins over an ask anywhere in the command.
#     `-n`/`--dry-run`, `--delete`/`-d` and a temp-root repo are never hits;
#     `SYG_FORCE_PUSH_ALLOW` does not excuse one. A destination that ends in the
#     same parameter expansion after a `/` (`"$B:refs/heads/$B"`) passes, because it
#     empties too; a command substitution does not, because two runs can differ.
#   - A hit is a `git push` (not `-n`/`--dry-run`) that forces: `-f`, `--force`,
#     `--force-with-lease` (bare or `=...`), a short-flag bundle holding `f`, or
#     any refspec starting with `+`. `--force-if-includes` alone does not force;
#     a `--no-force-with-lease` after the last lease cancels it.
#   - Passes: a repo whose git common dir lies under a temp root (realpath of the
#     temp dir, /tmp, the session scratch roots) AND whose push goes to a
#     directory under one: the remote is the positional one, else `--repo`, else
#     the branch's push remote, else origin, and each of its push URLs (config,
#     plus a `remote add`/`set-url` earlier in the same command) must be a local
#     path under a temp root. A clone in a temp dir whose remote is another host
#     is judged like any other repo; so is a push whose target a config override
#     or an unexpanded word hides, or that is re-pointed by `--git-dir`,
#     `--work-tree`, `GIT_DIR`, `GIT_WORK_TREE`, `GIT_COMMON_DIR`, `GIT_CONFIG*`,
#     a swapped `HOME`/`XDG_CONFIG_HOME`, `env -i`/`env -`/`env -u HOME` (bare or
#     path-qualified, including on shell wrappers such as `bash -c` or a shell
#     heredoc), `env -C`/`sudo -D`, or `-c`/`--config-env`/same-command `git config`
#     for `remote.`, `url.`, `branch.`, `include.`, or `includeIf.`. A name that is no remote and no directory
#     reaches nothing and passes. Also passes: every destination branch
#     matching a glob in env `SYG_FORCE_PUSH_ALLOW` (whitespace- or comma-
#     separated) while none is the remote's default branch (`origin/HEAD`, else
#     `main` and `master`); a destination that cannot be resolved never matches.
#     Env `SYG_FORCE_PUSH_ALLOW_MODE` (default `any`; empty = `any`): any other
#     value (use `lease`) narrows that excusal to a lease-only push
#     (`--force-with-lease`, with or without `=<ref>:<sha>`, plus
#     `--force-if-includes`); `-f`, `--force` and a `+refspec` still ask there.
#   - `fixup-push` is not git command text, so it passes by construction.
#
# KNOWN BOUNDS:
#   - Command-text scope only: a wrapper script or alias that pushes is invisible.
#   - Behaviour under bypassPermissions mode is undocumented; a headless `-p` run
#     denies the call, and the worker reads the reason.
#   - The prefilter matches raw `push`, so a word split by quoting (`pu""sh`)
#     skips the judge.
#   - Empty-source check: a value set in the same command from literals passes,
#     because the walk knows it. A variable set in the hook's own environment
#     counts as known too. A value checked some other way (`[ -n "$C" ] &&
#     git push ...`) is still denied, because the guard does not read conditions.
#     A single-quoted or escaped `$C` is judged like an expansion.
#     A shell arithmetic expansion (`$((...))`) counts as a command substitution
#     in the same-tail empty-source check, so it is denied.
#   - Option values that look like flags and git aliases are not expanded.
#   - `--mirror` and `--delete` without `-f`/`+` are not treated as forcing.
#   - A push with no refspec is judged by git's own @{push}; when that cannot name one branch (no upstream, push.default matching/nothing, another remote given) the destination is unresolved and asks.
#   - A command with an unterminated quote is judged as written, so a git form
#     inside or after the open quote can be flagged although bash would stop at
#     the syntax error; the lines before the open quote do run, which is why
#     the guard judges at all.
#   - A repo/config env assignment on a non-`-c` shell wrapper (such as
#     `GIT_DIR=... bash <<'EOF'` or `GIT_DIR=... bash script.sh`) taints
#     `GIT_DIR` in the outer walk state for the rest of the command (fail
#     closed).
#
# FAIL-OPEN:
#   Malformed JSON or missing jq/python3/git -> exit 0 with nothing on stdout or
#   stderr.
#   An error while judging a command is not one of these: under run.sh this hook
#   fails closed (events.json "onFailure": "block"), so the call is blocked and
#   the message names the error. Run directly, the wrapper still exits 0.
#
# Fixture check: run hooks/force-push-guard.probe.sh after ANY edit.

set -uo pipefail

syg_drain_stdin() { IFS= read -r -d '' _ || true; }

type -P jq python3 git >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

TOOL_NAME='' CMD='' CWD=''
# The fourth field (session id) is only for check(); it is read into `_`.
{
  IFS= read -r -d '' TOOL_NAME \
    && IFS= read -r -d '' CMD \
    && IFS= read -r -d '' CWD \
    && IFS= read -r -d '' _
} < <(jq -j '
  def s: if . == null then "" elif type == "string" then . else tostring end
    | split(([0]|implode)) | join("")
    | ([10]|implode) as $nl | until((endswith($nl)|not); .[:-1]);
  "\(.tool_name | s)\u0000\(.tool_input.command | s)\u0000\(.cwd | s)\u0000\(.session_id | s)\u0000"
' <<<"$INPUT" 2>/dev/null) || exit 0
[ "$TOOL_NAME" = "Bash" ] || exit 0
[ -n "$CMD" ] || exit 0
[ -n "$CWD" ] || exit 0

case "$CMD" in
  *push*) ;;
  *) exit 0 ;;
esac

# The reads and prefilter above keep python off the fork path for a call that
# cannot hit; lib/checks/force-push-guard.py's check() repeats them and holds
# the rest (the judge call and ask verdict). This wrapper delegates the
# captured payload and exits with its rc. The same check() runs in-process in
# event-bundle mode (run.sh --event with runner: "python", lib/event_bundle.py).
HOOKS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/force-push-guard <<<"$INPUT"
