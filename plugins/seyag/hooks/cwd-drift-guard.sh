#!/bin/bash
# PreToolUse hook (matcher: Bash): block a bare `git` command whose pathspec
# only makes sense from the repo ROOT while the shell has drifted into a
# subdirectory. Ported from the source project's .claude/hooks/cwd-drift-guard.sh and
# generalized: the original hard-coded the source project's top-level folder names; this
# copy asks the filesystem instead, so it works in any repo with no config.
#
# The shape it catches: `git add docs/x.md` run from inside `pkg/sub` resolves
# to `pkg/sub/docs/x.md` and fails with "did not match any files", often AFTER
# the tests it was gating already passed (or, for a `git checkout -- <path>`
# revert, silently leaves the change it meant to undo).
#
# THE RULE. Every git invocation in the command is judged on its own:
#   - ROOT = `git rev-parse --show-toplevel` from the effective cwd; drift means
#     the effective cwd is strictly below ROOT (`--show-prefix` is non-empty).
#     Not a repo, or no drift → allow.
#   - The git must be bare: `git -C <path>` and `git --git-dir…` are anchored
#     and never block.
#   - For each pathspec token (a non-option word after the subcommand, and every
#     word after `--`), take its first path component C (the text before the
#     first `/`, or the whole token). BLOCK iff C does NOT exist relative to the
#     effective cwd AND C DOES exist relative to ROOT. That is exactly the
#     always-wrong shape: the path only makes sense from the root.
#   - Stray copy: also BLOCK when the whole token exists both relative to the
#     cwd and relative to ROOT, is tracked at ROOT, and is untracked here. That
#     is the leftover of an earlier drifted write (`pkg/sub/docs/x.md` created
#     by mistake): without this, C exists in the cwd, the rule above allows,
#     and `git add docs/x.md` quietly stages the stray.
#   - Linked worktree (warn-once): when the effective cwd belongs to a linked
#     worktree (`--git-dir` differs from `--git-common-dir`), a bare
#     state-changing git subcommand (`commit`, `tag`, `notes`, `merge`,
#     `rebase`, `reset`, `cherry-pick`, `revert`, `stash`, `am`, `checkout`,
#     `switch`, `branch`, `push`) blocks once per effective cwd; its read-only
#     forms do not (bare `branch` or listing flags only, `tag` with no args or
#     `-l`/`--list`/`-n`, `notes` with no args or `list`/`show` next, `stash`
#     with `list` or `show` next, `push` with `-n`/`--dry-run`). A command that
#     opens with `cd <absolute path>` has said where it means to run: it passes,
#     and, only when the same command runs a state-changing git subcommand,
#     that directory is recorded as known. A relative leading `cd` still
#     warns, because where it lands depends on the drifted directory. Known
#     directories are recorded, one per line, in
#     `${XDG_STATE_HOME:-$HOME/.local/state}/seyag/cwd-drift-guard/<session_id>`
#     (or `<session_id>.<agent_id>` when `agent_id` is present): a repeat in
#     any of them in the same session/agent passes, and an unreadable state file
#     or an unwritable state dir fails open (a missing file is simply the first
#     warn). Known bound: a session that drifts back into an already-known
#     worktree passes; the warn-once banner is the mitigation.
#     `--work-tree=`/`GIT_DIR=`-style anchoring from a worktree cwd is likewise
#     treated as bare (one warn). Relative `git -C <dir>` is deliberately not
#     judged: a wrong one normally fails on its own because the directory does
#     not exist.
#   - Nested worktree add: when the effective cwd is in a linked worktree, a
#     bare `git worktree add` whose relative path lands strictly inside that
#     worktree's root blocks every time (with or without a leading `cd`). An
#     absolute path, a path landing outside (`../sibling`), a path the scan
#     cannot read (quoted, `$`, glob, `~`, blank escape) and `git -C` pass.
#     It lives here, not in `worktree-branch-guard`, because this guard already
#     has "linked worktree, its root, its main tree" from its one `rev-parse`;
#     that guard judges branch names, and its target steering is opt-in and
#     about the main checkout's `.claude/worktrees/`.
#     SYG_CWD_DRIFT_WORKTREE=0 disables both linked-worktree rules (any other
#     value or unset = on). Requires git >= 2.5 (--git-common-dir in the shared
#     rev-parse); on older git the whole hook is inert.
#
# Tokens that cannot be judged this way are SKIPPED (allowed): an absolute path;
# one starting with `~`, `-` or `:` (git pathspec magic); one containing a glob
# character `*`, `?` or `[`; one whose first component is `.` or `..`; one
# holding a `$` (unexpanded variable); one that was (partly) quoted, since the
# scan reads the quote-stripped command; a redirection target; and the value of
# `-m`/`--message` (an unquoted one-word commit message is not a path). Before
# `--` a positional word may be a ref rather than a path; it is judged anyway,
# and only blocks when a root entry of that exact name exists and the cwd has
# none.
#
# Deliberately NARROW. `pnpm`/`npm` from a subdir never block; `git status`,
# `git log` with no pathspec never block; for pathspec drift, a linked
# worktree's ROOT is its own toplevel, so it is not drift. (The linked-worktree
# rules above are the deliberate exception: a wrong-tree commit and a worktree
# nested inside another are expensive.) For the pathspec rules, when in doubt
# this hook allows: they may only ever ADD a block on an unambiguous mistake.
#
# COMMAND-TEXT SCOPE ONLY: this guard matches the command text's paths only; a
# wrapper script (or any child process) committing in a different checkout is
# outside its surface — see the delegation skill's wrapper caveat.
#
# EFFECTIVE CWD. A command whose first command is `cd <dir>` (blank and
# comment lines before it do not count) runs its later steps from <dir>, so
# that target (resolved lexically) is judged instead of the payload cwd; the
# lines after it are judged from there. A target this cannot read with
# certainty (a variable, substitution, glob, `~`, quote or backslash) allows
# the whole command. A `cd`/`pushd`/`popd` LATER in the text stops the scan
# there: git steps before it are judged, git steps after it run from a
# directory this hook does not track.
#
# Not ported: the original's refusal of `pnpm tracker` writes from a linked
# worktree, which is source-project-specific. No bypass token (the original has none).
#
# FAIL-SAFE: no cwd in the payload, no python3/git, an unreadable command
# or any internal error → exit 0 (allow). A command with an unclosed quote is
# judged up to the line that opens it.
#
# Fixture check: run hooks/cwd-drift-guard.probe.sh after ANY edit to this hook.

set -uo pipefail
command -v python3 >/dev/null 2>&1 || exit 0
command -v git >/dev/null 2>&1 || exit 0

INPUT=$(cat)
# Raw-JSON prefilter before any python fork: a call that never spells git (in
# any case) or a JSON \u escape cannot block. It must be a SUPERSET of the
# decoded check below. In raw JSON a newline or tab in the command is the two
# characters \n or \t, so a `git` after one has no space or other class
# character before it, and no preceding class can be required here. `\u`
# admits an escaped spelling of a letter of git, such as an escaped g followed
# by it. Fork order: the raw grep of INPUT is the one fork for a payload with
# no git anywhere. Only when it matches, the `cwd` and `transcript_path`
# values are stripped and the stripped copy is grepped again. Those are paths,
# so a `git` in them (~/git/..., github, a digit) cannot make a command block;
# the strip keeps them from costing the fast path. Why the strip is sound:
# inside a JSON string every `"` is escaped, so the pattern `"cwd":"` (real
# quotes around the key) can only match at an actual object key, never inside
# the command value; the payload keys are Claude Code's fixed ones. Stripping
# those two values therefore never removes command text. A sed failure skips
# the second grep and goes on to python: the prefilter must stay a superset,
# so it never exits 0 here.
grep -qE '[Gg][Ii][Tt]|\\u' <<<"$INPUT" || exit 0
if PREFILTER_INPUT=$(sed -E 's/"(cwd|transcript_path)"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"//g' <<<"$INPUT"); then
  grep -qE '[Gg][Ii][Tt]|\\u' <<<"$PREFILTER_INPUT" || exit 0
fi

# The raw-JSON prefilter above keeps python off the fork path for a call that
# never spells git; lib/checks/cwd-drift-guard.py's check() repeats it and
# holds the rest (the decoded prefilter, the leading-cd resolution, the
# repo/worktree detection, the segment scan and the three banners). This wrapper
# delegates the captured payload and exits with its rc. The same check() runs
# in-process in event-bundle mode (run.sh --event with runner: "python",
# lib/event_bundle.py).
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/cwd-drift-guard <<<"$INPUT"

