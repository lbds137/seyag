#!/bin/bash
# PostToolUse hook (matcher: Bash) — after a `git push` or `gh pr create`,
# reminds the session to watch the portable `pr-ci-wait` gate (a Monitor
# where the toolset has one, a background `pr-ci-wait` otherwise) instead
# of sleep-polling `gh`. Ported from the source project's
# .claude/hooks/pr-monitor-reminder.sh, with two load-bearing fixes:
#
# 1. DELIVERY. The source project's copy printed its banner to plain stdout, and its own
#    header records that non-blocking PostToolUse stdout never reaches the
#    agent (probed and confirmed there). Per the Claude Code hooks reference
#    (https://code.claude.com/docs/en/hooks.md, "Add context for Claude" /
#    "PostToolUse decision control"), the field that DOES reach Claude for
#    PostToolUse is `hookSpecificOutput.additionalContext` — the same
#    mechanism this plugin's session-start.sh already uses for SessionStart.
#    RUNTIME-VERIFIED: a live session log recorded the banner as a
#    PostToolUse:Bash hook_additional_context attachment (Night House,
#    PR #72, 2026-09-27).
#
# 2. EFFECTIVE DIRECTORY. A push on this machine routinely runs from a
#    directory other than the one this hook process inherits: `git -C
#    <worktree> push …`, `cd <worktree> && git push …`, or a persistent shell
#    whose cwd differs from wherever the hook happens to execute. Every git/gh
#    call this hook makes (branch, PR lookup, dedup SHA, the printed Monitor
#    command) has to run against THAT directory, not a bare `git`/`gh` in
#    whatever cwd the hook process itself has. Resolved in priority order:
#      1. `git -C <dir>` on the matched push itself (composed left-to-right if
#         repeated, matching git's own semantics).
#      2. The last literal `cd <dir>` earlier in the same command chain
#         (a target holding `$`, a backtick, or `~`, or a `cd` with flags/
#         multiple words, gives up on `cd` entirely — no further, earlier `cd`
#         is tried either).
#      3. The payload's `.cwd` (the persistent shell's actual cwd for this
#         call — this is the field the pre-fix version of this hook never
#         read at all, and is therefore right MOST of the time even with no
#         `-C`/`cd` in sight).
#      4. This hook process's own cwd, as a last resort.
#    A relative `-C`/`cd` target resolves against the payload `.cwd` (never
#    against this hook process's own cwd). Structural parsing (finding the
#    matched push, an anchoring `-C`, and any earlier `cd`) uses the shared
#    quote-aware word splitter in lib/shell_quotes.py, not a regex over the
#    raw string — a `-C` value or commit message can itself contain the text
#    "push" or "cd " without being one.
#
#    Within that directory:
#    - Push refspec: an explicit single literal refspec on `git push` names
#      the branch when its destination is a branch name (not `HEAD`/`@` or
#      another `refs/...` namespace): the PR lookup (`gh pr list --head`)
#      uses its destination.
#    - Trailing create: a `gh pr create` immediately after the push (same
#      directory and repo, no `--head`) already supplies the checked-out
#      branch's PR URL on stdout; that URL is used only when the push's
#      destination is the checked-out branch or the push has no usable
#      destination (then lookup and rev fall back to that branch too), while
#      any other destination falls back to the `gh pr list --head` lookup;
#      the create is also not accepted after an earlier segment that sets
#      GH_REPO (see Standalone create).
#    - Local rev: the local rev (for the dedup SHA and printed `--sha`) uses
#      its source when that resolves to a commit (`refs/heads/<src>` if that
#      local branch exists, or its commit SHA for a full `refs/...` ref, tag,
#      or rev expression, resolved by the hook), staying silent when an
#      explicit source does not resolve.
#    - Standalone create: a standalone `gh pr create` with `--head`/`-H`
#      (`[owner:]branch`) pins that branch the same way, and stays silent on
#      `--repo`/`-R`, `GH_REPO=`, a no-PR flag (`--help`/`-h`, `--dry-run`,
#      `--web`/`-w`), or a non-literal or unresolvable head. An earlier
#      segment of the same command that sets GH_REPO (`export GH_REPO=…`,
#      `declare`/`typeset`/`readonly` (no `+x` before the assignment), or a
#      bare `GH_REPO=…` assignment) is a repo override too: a standalone
#      create stays silent, and a trailing create is not accepted (the push
#      falls back to its own lookup, as with `-R`).
#      Not covered: a GH_REPO exported in an EARLIER Bash tool call (the
#      persistent shell) is invisible to this hook; wrapped forms (`command
#      export`, `builtin export`, `local -x`) are not recognized either, and
#      an `export -n`, an empty value or a later `unset` still counts as an
#      override (quiet direction).
#    - Fallbacks: with no usable refspec or `--head` (none, multiple, delete,
#      or a `HEAD`/`@` destination) — or for the local rev alone when the
#      source is `HEAD`/`@` — it falls back to the checked-out branch
#      (detached HEAD -> HEAD).
#
# Fires only after a Bash tool call whose command contains a `git push`
# (optionally `-C`-anchored) or `gh pr create` (ignoring a plain `--tags`
# push, which has no PR association). PostToolUse fires only after the tool
# call itself succeeded — a nonzero-exit `git push`/`gh pr create` routes to
# PostToolUseFailure instead and never reaches this script, so no separate
# error check is needed here.
#
# Dedup per (repo toplevel, PR, head SHA) in a seen-file under
# ${XDG_RUNTIME_DIR:-/tmp} (override SYG_PR_MONITOR_SEEN_FILE for the
# probe), so one push prints once — and two different repos sharing a PR
# number don't collide.
#
# Stays silent in a project that ships its own
# .claude/hooks/pr-monitor-reminder.sh (the source project today): run.sh, the seyag
# plugin's hook dispatcher, already yields to that project-local copy before this
# script ever runs — no extra check needed here. This is how the twin is
# retired later: once the source project deletes its copy, the plugin's copy takes over
# automatically at the next /reload-plugins.
#
# Fail-open everywhere: missing jq/python3, an unreadable command (unterminated
# quote), no open PR, an unresolvable branch, or an unwritable seen-file all
# fall through to silence (exit 0) rather than blocking or erroring.
#
# TASK-438 port: everything past the bash fast-path prefilters below — the
# structural scan, the effective-directory resolution, the git/gh/timeout
# forks, the seen-file dedup and the reminder JSON — lives in
# lib/checks/pr-monitor-reminder.py. This wrapper execs it (via
# lib/cli_runner.py) with the raw payload; the module reads its own fields
# with the jq-parity helpers in lib/json_fields.py and keeps the git / gh /
# timeout calls subprocess-shaped with identical argv.

set -uo pipefail

command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

INPUT=$(cat)
TOOL_NAME=$(jq -r '.tool_name // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ "$TOOL_NAME" = "Bash" ] || exit 0

COMMAND=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ -n "$COMMAND" ] || exit 0

# Cheap pre-filter before spawning python: only a command mentioning `git` or
# `gh` at all can match either trigger shape.
if ! grep -qE '(^|[[:space:]&|;(`])(git|gh)([[:space:]]|$)' <<<"$COMMAND"; then
  exit 0
fi

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/pr-monitor-reminder <<<"$INPUT"
