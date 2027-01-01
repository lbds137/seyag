#!/bin/bash
# PreToolUse hook (matchers: Bash, Edit|Write|MultiEdit|NotebookEdit): block
# branch switches, stashes, commits, history/working-tree mutations, and
# non-ignored file edits inside a live plugin checkout (a directory-source
# checkout whose working tree is the code every session loads).
#
# LIVE ROOTS:
#   (a) the git toplevel of ${CLAUDE_PLUGIN_ROOT:-<hooks dir>/..} when inside a
#       git working tree carrying `.claude-plugin/marketplace.json` at its
#       toplevel, unless SYG_LIVE_CHECKOUT_AUTO=0; plus
#   (b) each colon-separated absolute path in SYG_LIVE_CHECKOUTS resolved to its
#       git toplevel (non-repos and relative entries ignored).
#   Empty set -> exit 0 immediately.
#   Only the MAIN working tree of a live repo is live (--git-dir and
#   --git-common-dir resolve to the same realpath); a linked worktree of the
#   same repo is never live.
#
# DEFAULT BRANCH of a live root:
#   `git symbolic-ref --short refs/remotes/origin/HEAD` with the `origin/`
#   prefix stripped; fallback `main`.
#
# BASH TOOL:
#   Walks the command in execution order via lib/shell_quotes.py and
#   lib/shell_state.py (tracking cd/pushd/popd, GIT_DIR/GIT_WORK_TREE exports
#   and prefix assignments, wrapper strings, and command substitutions) and
#   resolves each git invocation's repository (`--git-dir` / `GIT_DIR` when
#   given, else the directory git starts in after cd/pushd and `git -C <dir>`)
#   plus its work tree (`--work-tree` / `GIT_WORK_TREE` when given). A target
#   equal to or under a path recorded from an earlier `git worktree add` in the
#   same command is treated as a linked worktree (not live) even before the
#   directory exists on disk; any other non-existent or unreadable cd target,
#   or unexpanded `$VAR` / glob in `-C`, `--work-tree`, `--git-dir`, `GIT_DIR`,
#   or `GIT_WORK_TREE`, falls back to the payload cwd (the cwd-drift-guard
#   baseline). Two exceptions resolve to a new repository instead (TASK-561): a
#   `$NAME` assigned once from `mktemp -d` (its parent outside every live root,
#   NAME written nowhere else, every later command one of a small safe set)
#   and a path an earlier `git init` or `git clone` in the same command creates outside every live root. The exception
#   trusts the command to succeed: a same-payload symlink swap or a failed
#   clone leaves the recorded path pointing where it was checked at judge
#   time, not where a mutation later runs — the judge-time checks (outside
#   every live root, not already existing non-empty) are the boundary. The judging code is
#   lib/live_checkout.py, imported (not piped)
#   so its bytecode is cached; its docstring has the contract. When either the
#   repository or the work tree is a live root:
#     BLOCK:
#       - `checkout` / `switch` to anything other than the default branch
#         (including `-b`, `-B`, `-c`, `-C`, `--create`, `--force-create`,
#         `-d`, `--detach`, `--orphan`, `-`, `@{-N}`, a sha, a tag, or a
#         remote-only branch `checkout <branch>` would DWIM-create);
#       - `checkout <ref> [--] <paths>` and `restore --source=<ref>` /
#         `-s <ref>` where <ref> is not the default branch or HEAD;
#       - `stash` except `list` / `show`;
#       - `commit`, `reset`, `rm`, `mv`;
#       - `merge`, `rebase`, `cherry-pick`, `revert`, `am` (except `--abort` or
#         `--quit`);
#       - `read-tree` with `-u` or `-m`;
#       - `update-ref` whose first ref operand is `HEAD` or `refs/heads/*`
#         (including `-d`), or with `--stdin`, and `symbolic-ref HEAD <ref>`
#         or `symbolic-ref -d HEAD`;
#       - `pull` unless the last of `--ff` / `--no-ff` / `--ff-only` is
#         `--ff-only`, or with `--rebase` / `-r` (except `--rebase=false`), or
#         `pull --ff-only` with a remote other than `origin` or a refspec other
#         than the default branch;
#       - `pull` or `merge` (any form, except `-h`/`--help` and `merge --abort`
#         or `--quit`) while a checkout-hold marker is set on the main working
#         tree (`<root>/.git/seyag-checkout-hold`, written by bin/checkout-hold);
#         the banner names the hold and its reason;
#       - `apply` with `--apply` or `--index`, or without `--check` / `--stat` /
#         `--numstat` / `--summary`;
#       - `clean` without `-n` / `--dry-run`;
#       - `sparse-checkout` with `set`, `add`, `reapply`, `init`, or `disable`;
#       - `bisect start`;
#       - any of the subcommands above carrying a `$`-word (TASK-603): each word
#         is read resolved from the walk state, as one word, never split, and one
#         that is unresolvable or holds IFS whitespace denies the command (this
#         judge passes an emptied positional list, so a word is never dropped
#         silently).
#     ALLOW everything else, including — except that a judged subcommand whose
#     `$`-word does not resolve denies regardless of this allow list (the BLOCK
#     rule above):
#       - `checkout [--] <paths>` and plain `restore` (or with `--source` / `-s`
#         naming the default branch or HEAD);
#       - `checkout <default>` / `switch <default>`;
#       - `merge` / `rebase` / `cherry-pick` / `revert` / `am` with `--abort`
#         or `--quit`;
#       - `pull --ff-only` (with no positional, `origin` alone, or `origin`
#         plus the default branch, and no hold set), `fetch`, all read-only
#         subcommands;
#       - `worktree add|list|remove|prune`;
#       - `branch` (creating a branch ref does not move the checkout).
#
# EDIT / WRITE / MULTIEDIT / NOTEBOOKEDIT:
#   Resolves `tool_input.file_path` (`tool_input.notebook_path` for
#   `NotebookEdit`) to an absolute path (relative -> against the payload `cwd`).
#   When it lies under a live root's main working tree (and not inside a linked
#   worktree nested under it), ALLOW when `git -C <root> check-ignore -q <path>`
#   succeeds (exit 0; gitignored scratch such as a dispatch folder stays
#   writable), fail open on exit 128 or any error other than exit 1, and BLOCK
#   only on exit 1 (not ignored). Paths under `<root>/.git/` are blocked too.
#
# BYPASS:
#   `SYG_ALLOW_LIVE_CHECKOUT=1` as an assignment prefix on the git command (or
#   exported earlier in the command), or in the hook's environment (all tools),
#   for an action the owner approved.
#
# KNOWN BOUNDS:
#   - Bash-level file writes into the live checkout (`sed -i`, `>` / `>>`
#     redirects, `tee`, `cp`, `mv`, inline scripts) do not go through `git` or
#     `Edit`/`Write`/`MultiEdit`/`NotebookEdit` and are outside this hook's
#     surface.
#   - A child script or wrapper binary that chdirs into a live checkout and
#     runs git internally without naming it on the command line is not seen.
#   - Unjudged shapes: variable or escaped command names (`$GIT commit`,
#     `g\it`), `eval` of an unexpanded variable, `submodule update`, and
#     `branch -m` of the current branch.
#   - `--git-dir` / `GIT_DIR` naming a NON-live repository with no work tree,
#     run from inside a live root: git uses the cwd as that repository's work
#     tree, so its checkout writes into live files; judged by the repository
#     only, so allowed.
#   - Every unresolvable word of a judged subcommand denies (TASK-603): a
#     loop-carried word of a multi-item `for` list, a path operand after `--`,
#     a command substitution (standalone or through an assignment), or a literal
#     `$` left after quote removal — even where the allow list would admit the
#     resolved form (`checkout -- <paths>`, plain `restore`, `apply --check`).
#     Verbs this hook does not judge, such as `log`, keep their silence with a
#     `$`-word; declared-repos mode (repo-declaration-guard) is unchanged by the
#     rule.
#
# FAIL-OPEN:
#   Malformed JSON, missing jq/python3/git, or any internal error -> exit 0
#   with nothing on stdout.
#
# TASK-438 cohort 3: everything after the fast path below — live-root
# discovery, the judge import, the edit-path walk and the banner — moved to
# lib/checks/live-checkout-guard.py, behind the shared cli_runner. One module
# serves both events.json rows (Bash and Edit|Write|MultiEdit|NotebookEdit);
# the wrapper keeps the env bypass, the one jq fork and the cheap prefilters.
#
# Fixture check: run hooks/live-checkout-guard.probe.sh after ANY edit.

set -uo pipefail

syg_drain_stdin() { IFS= read -r -d '' _ || true; }

if [ "${SYG_ALLOW_LIVE_CHECKOUT:-}" = "1" ]; then
  syg_drain_stdin
  exit 0
fi

command -v jq >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }
command -v python3 >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }
command -v git >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

TOOL_NAME='' CMD='' FILE_PATH=''
# One jq fork reads every field the guard uses, as @sh assignments it evals.
# Parity with the old $(jq -r ...) reads, which bash $() applied to each field:
# NUL bytes are dropped and every trailing newline is stripped (both in s).
# Missing or null -> empty; a non-string scalar or an object -> its JSON text
# (tostring). FILE_PATH is notebook_path for NotebookEdit, else file_path.
# The payload's cwd is NOT read here: the check module re-extracts it from
# INPUT (lib/checks/live-checkout-guard.py), so no env CWD is consumed.
PAYLOAD_FIELDS=$(jq -r '
  def s: if . == null then "" elif type == "string" then . else tostring end
    | split(([0]|implode)) | join("")
    | ([10]|implode) as $nl | until((endswith($nl)|not); .[:-1]);
  "TOOL_NAME=\(.tool_name | s | @sh) CMD=\(.tool_input.command | s | @sh) FILE_PATH=\(if .tool_name == "NotebookEdit" then (.tool_input.notebook_path | s) else (.tool_input.file_path | s) end | @sh)"
' <<<"$INPUT" 2>/dev/null) || exit 0
eval "$PAYLOAD_FIELDS" || exit 0
case "$TOOL_NAME" in
  Bash | Edit | Write | MultiEdit | NotebookEdit) ;;
  *) exit 0 ;;
esac

if [ "$TOOL_NAME" = "Bash" ]; then
  [ -n "$CMD" ] || exit 0
  # Cheap prefilter: only a command mentioning `git` (case-insensitive) or
  # ANSI-C / locale quoting that could spell it can ever block.
  if ! grep -qE '(^|[^[:alnum:]_.-])[Gg][Ii][Tt]([^[:alnum:]_-]|$)|\$['\''"]' <<<"$CMD"; then
    exit 0
  fi
else
  [ -n "$FILE_PATH" ] || exit 0
fi

# The rest is the check module's (see the TASK-438 note above the fixture
# check). python3 -I ignores PYTHONPYCACHEPREFIX, so run.sh hands the per-user
# cache prefix over as SYG_PY_CACHE_ARG (-Xpycache_prefix=...); a direct run
# falls back to -B. The captured INPUT is re-fed on stdin (the read above
# consumed the payload); the herestring appends one newline, which the JSON
# parser ignores.
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/live-checkout-guard <<<"$INPUT"
