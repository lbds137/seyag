#!/bin/bash
# PreToolUse hook (matcher: Bash): ask the owner before a git command that can
# discard uncommitted work or move a branch (`git reset --hard`, `git restore`
# of the working tree, `git clean`, `git checkout` of paths). Component
# `discard`; `SYG_DISABLE=discard` turns it off.
#
# WHY:
#   One data-loss miss costs hours of work. TASK-380 counted 5 destructive forms
#   in 7 days of sessions, 2 of them `git -C` into a live plugin checkout. The
#   owner's global rule is to ask before `git restore`, `reset`, `clean` and
#   `checkout .`; this hook makes the rule a real permission prompt instead of
#   a sentence a session has to remember. The owner's ask-to-block decision
#   turns dirty-path checkout/restore and failing step-0 heal tree conditions
#   into hard denies (docs/ask-to-block-audit.md is the record).
#
# THE RULE (judged by `hooks/lib/discard.py`, walking the command text via
# `lib/shell_state.py`, so `cd`, `git -C` and chains are followed in execution
# order). The hook never exits 2: a hit prints one JSON object on stdout,
# `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":
# "ask" or "deny","permissionDecisionReason":"..."}}`, and exits 0. A headless run denies
# the prompt; under agy an ask is a deny unless SYG_AGY_ASK=ask. Only the first hit of
# a command is reported. A hit is a `git`
# occurrence of:
#   - `reset` with `--hard` or `--merge` (`--soft`, `--mixed`, `--keep` and a
#     bare `reset` pass);
#   - `restore` that touches the working tree: no `--staged`/`-S`, or `--staged`
#     together with `--worktree`/`-W` (`restore --staged <path>` only unstages);
#   - `clean` without `-n`/`--dry-run`;
#   - `checkout` with a pathspec (`--` then a word, a first positional `.` or
#     `:/`, two or more positionals, `--pathspec-from-file`, `--ours`/`--theirs`,
#     or a single positional naming an existing path that is not a commit),
#     `-f`/`--force`, or `-p`/`--patch`;
#   - `switch` with `--discard-changes` or `-f`/`--force`.
#   Under `xargs` or `parallel` more words reach git than the text shows (stdin,
#   an arg file, `:::` inputs) and they can be paths: every `checkout` there is
#   the path form, and no checkout or restore passes on its written paths being
#   clean (a dirty written path still denies).
#   `stash drop` and `stash clear` are settings ask rules, not judged here.
#   Passes silently:
#   - the effective dir's git common dir lies under a temp root (realpath of the
#     temp dir, /tmp, the job tmp and session scratch dirs, a harness
#     scratchpad); the common dir decides, so a linked worktree under /tmp of a
#     repo elsewhere is NOT excused. Neither this nor step-0 heal nor a clean
#     named path nor a single-positional absence check applies when git is
#     re-pointed via `--git-dir`, `--work-tree`, `GIT_DIR`, `GIT_WORK_TREE`,
#     `GIT_COMMON_DIR`, `GIT_CONFIG*`, `-c`/`--config-env`/same-command
#     `git config` for `core.worktree`/`include.`/`includeIf.`, or `env -C`/
#     `sudo -D` (including on shell wrappers such as `bash -c` or a shell
#     heredoc); `env -` (bare or path-qualified) no longer hides the git command
#     behind `-`, but does not itself drop the temp-repo excuse. A re-pointed
#     destructive command still asks even from a non-repo cwd. Test seam: env SYG_DISCARD_TEMP_ROOTS_OVERRIDE
#     (newline-separated roots replacing the list; empty means none);
#   - the delegation step-0 heal: `reset --hard` (only that form) in a linked
#     worktree whose branch matches the extended regex SYG_WORKTREE_BRANCH_RE
#     (default `^worktree-agent-`; an invalid regex matches nothing), whose
#     `git status --porcelain --untracked-files=all` is empty at hook time,
#     and whose target tree (when a commit-ish other than HEAD is named) does
#     not overwrite an ignored file or directory on disk (checked by comparing
#     HEAD's tree against the target's tree so untouched ignored dirs such as
#     `node_modules/` stay silent; an unknown target ref fails closed to an
#     ask; a stale ref in a fetch-then-reset chain is judged against the
#     hook-time tree).
#     The delegation skill's shipped step-0 block — the literal
#     `WT='<unit worktree>'` assignment plus `git reset --hard "$REQ"` inside
#     the `&&` chain — is recognized by that literal too: when the raw command
#     carries it AND the quote-stripped text carries the shipped block's
#     structural skeleton around the command's single `reset --hard` — the
#     `if [ -n "$WT" ]; then` header with its quoted span value-checked
#     `$WT` (like the binding) opening before the WT_REAL binding line with
#     the quoted `$WT` variable as the cd argument, the identity gate
#     `{ [ -n "$WT_REAL" ] && [ "$(pwd -P)" = "$WT_REAL" ]; }` immediately
#     followed by its `|| { echo …; exit 1; }` abort arm, and no
#     `cd`/`pushd`/`-C`/`WT_REAL=`/`WT=` token — nor git's own work-tree
#     re-pointers `--work-tree`, `--git-dir`, `GIT_WORK_TREE=`, `GIT_DIR=`
#     (global options must precede the subcommand, and `parse_git` resolves
#     only `-C`) — between the arm and the block's
#     `else` or between the matching `fi` and the end of the command (the
#     `else`…`fi` region is not scanned: the parsed WT is non-empty and the
#     value-checked header proves `[ -n "$WT" ]` is the tested condition, so
#     the else branch never runs) — and the judged reset joins the allowance:
#     its effective tree is the WT path or the payload cwd (the block
#     verifies the cwd via its gate and never navigates, so its own reset
#     judges at the payload cwd; a judged reset in any other tree — e.g.
#     through a re-pointer hidden inside a collapsed wrapper — keeps the
#     ask) — and a full judgment walk of the raw text reaches
#     exactly one `reset-hard` form, the block's own — any spelling whose
#     flags hold `--hard` (`reset -q --hard`, `reset HEAD --hard`) and a
#     reset inside a quoted wrapper (`bash -c`, `eval`) all count, so a
#     second reset of any shape, in any tree, refuses — and names such a
#     worktree (clean,
#     on an agent branch, linked, and of the same repo as the judged reset),
#     the heal's conditions are checked at the WT path and the ask is
#     dropped. This matches the shipped structure only, not a bash
#     simulation: a gate whose failure does not exit, a cwd or WT_REAL
#     re-pointed between the gate and the reset, a second reset, or any
#     other missing or altered skeleton piece keeps the ask. Also fail
#     closed: a non-literal or relative WT value, a second distinct WT
#     value, a non-matching tree, a dirty tree, a wrong branch or a failing
#     git call — a failing tree condition denies, and the deny reason names
#     the failing condition (`Cause: …` sentence before the off switch);
#   - a path-scoped `checkout <ref> -- <paths>` or `restore` whose every path
#     word is a literal — no `$`, backtick, quote, glob char (`*`, `?`, `[`),
#     brace (`{`/`}` anywhere: bash expands `{a,b}` and the unexpanded word
#     matches no pathspec) and no leading `~` (tilde expands at word start;
#     `!` extglob is off by default and history expansion is off in
#     non-interactive shells: documented boundary; and porcelain cannot see
#     skip-worktree or assume-unchanged files (`git ls-files -v` marks
#     them), so an empty status is followed by a `git ls-files -v` check
#     over the named paths, and any such file that differs from git's copy or
#     cannot be compared with it denies — the checkout would overwrite content
#     porcelain never reports) — and whose
#     `git status --porcelain --untracked-files=all` — plus
#     `--ignored=matching` when the source is a ref other than HEAD or the
#     index, which can overwrite an ignored worktree file plain porcelain
#     never shows — is empty at hook time: nothing staged, unstaged,
#     untracked or (for a ref source) ignored under the named paths, and for a
#     non-HEAD/index source no proper ancestor inside the worktree (or the path
#     itself when written with trailing `/`, `/.`, or `/..`, respecting `:/` /
#     `:(top)` magic) exists on disk as a non-directory (regular file, symlink
#     including a symlink to a directory, FIFO, etc.; unsupported magic such as
#     `:(icase)` fails closed to an ask; a clean tracked non-directory ancestor
#     also denies as a fail-safe over-deny, like the ignored-file over-deny),
#     so the command discards nothing. Any dirty named path, a directory pathspec
#     holding one, untracked files under a named path, an ignored file under
#     a named path of a ref source, a non-directory ancestor of a ref-source
#     path, a non-literal path word, a
#     `--pathspec-from-file` form, or a failing git call keeps the ask;
#     branch-moving checkout forms are untouched, and a single positional is
#     still judged as a path — except that a refused word resolving to a
#     commit is a revision and passes (bash brace expansion needs a comma or
#     `..`, so `@{-1}`, `HEAD@{1}` and `X^{}` are literal revisions); an
#     unresolved refused word (the comma brace `e/{a,b}`) still asks;
#   - an effective dir that is not a git repo. An unresolvable `cd`/`-C` target
#     (or an unknown shell state) is judged in the payload cwd's repo instead.
#
# KNOWN BOUNDS:
#   - A single-positional checkout of a glob pathspec (`git checkout '*.py'`) or
#     a path that does not exist yet is not judged; only a word naming an
#     existing path that is not a commit asks.
#   - Command-text only: a wrapper script or alias that runs the git command is
#     invisible, and a `git` option value that looks like a flag is not handled.
#   - What `bypassPermissions` does with an `ask` is undocumented.
#   - A headless run denies the ask, so a headless session cannot run these forms.
#   - live-checkout-guard also blocks reset/restore/clean in live plugin
#     checkouts; its block outranks this ask/deny.
#   - The prefilter matches raw words (`reset`, `restore`, `clean`, `checkout`,
#     `switch`), so a word split by quoting (`re""set`) skips the judge.
#   - `git worktree remove -f` (and `worktree remove` generally) is not judged —
#     the prefilter words are reset/restore/clean/checkout/switch; removing a
#     worktree discards its uncommitted changes unasked.
#   - `rm` of tracked files is not judged here (recursive-rm-guard covers the
#     recursive family; a plain `rm -f <tracked>` discards the working copy
#     unasked).
#   - `checkout -m` without a pathspec passes (not in the judged flag set).
#   - Re-pointers (`--work-tree`, `--git-dir`, `GIT_DIR`, `GIT_WORK_TREE`,
#     `GIT_COMMON_DIR`, `GIT_CONFIG*`, and `core.worktree`/`include.`/`includeIf.`
#     overrides) drop the temp-repo, step-0 heal, single-positional absence, and
#     clean-path excuses (and still ask from a non-repo cwd); the hook does not
#     resolve the re-pointed tree itself, so a dirty path in the target tree
#     asks rather than denying.
#   - A repo/config env assignment on a non-`-c` shell wrapper (such as
#     `GIT_DIR=... bash <<'EOF'` or `GIT_DIR=... bash script.sh`) taints
#     `GIT_DIR` in the outer walk state for the rest of the command (fail
#     closed).
#   - a re-pointer hidden inside a quoted wrapper (an inner `cd`, `-C`, or
#     `GIT_DIR=` assignment the walk judges at the wrapper's base) is not
#     followed by the join check; the allowance validates the WT and
#     payload-cwd trees only.
#   - A command with an unterminated quote is judged as written, so a git form
#     inside or after the open quote can be flagged although bash would stop at
#     the syntax error; the lines before the open quote do run, which is why
#     the guard judges at all.
#   - A destructive flag or subcommand carried in a variable (`V=--hard; git
#     reset $V`, `git $V`) is judged as written, so it passes (TASK-603).
#
# FAIL-OPEN:
#   Malformed JSON, a non-Bash tool, no command or missing jq/python3/git ->
#   exit 0 with nothing on stdout or stderr.
#   An error while judging a command is not one of these: under run.sh this hook
#   fails closed (events.json "onFailure": "block"), so the call is blocked and
#   the message names the error. Run directly, the wrapper still exits 0.
#
# Fixture check: run hooks/discard-guard.probe.sh after ANY edit.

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
  *reset*|*restore*|*clean*|*checkout*|*switch*) ;;
  *) exit 0 ;;
esac

# The reads and prefilter above keep python off the fork path for a call that
# cannot hit; lib/checks/discard-guard.py's check() repeats them and holds the
# rest (the judge call, verdict split and the hookSpecificOutput JSON). This
# wrapper delegates the captured payload and exits with its rc. The same
# check() runs in-process in event-bundle mode (run.sh --event with runner:
# "python", lib/event_bundle.py).
HOOKS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/discard-guard <<<"$INPUT"
