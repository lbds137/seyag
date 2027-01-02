#!/bin/bash
# PreToolUse:Bash hook (seyag plugin): block recursive and mass deletes that lack the owner's
# approval.
#
# The File Deletion Protocol (global CLAUDE.md: list what goes, check gitignored, wait for the
# owner's yes; never `rm -rf` without approval) was prose only, and prose did not hold: 119
# recursive rm commands in 7 days of session logs, drivers and workers alike, in every project.
#
# Blocks (exit 2) a Bash command in which any simple command
#   - runs `rm` with a recursive flag: a short cluster holding r or R (-r, -rf, -fr, -Rf, -rvf)
#     or any `--r...` prefix of --recursive, before a `--` terminator (`rm -- -r` deletes a
#     file named -r);
#   - runs `find ... -delete`, or `find ... -exec/-execdir/-ok rm ...` (any rm flags, any path);
#   - runs `xargs rm ...` or `parallel rm ...` (any rm flags: a mass delete).
# A single `rm file` / `rm -f file` is not blocked.
# The analysis is lib/delete_commands.py, shared with cache-rm-redirect. Its commands come from
# the shared splitter (lib/shell_quotes.py): newlines, chains, subshells, comments, `$'...'`
# words, wrapper strings (`bash -c`, `sh -c`, `zsh -c`, `eval`, a `trap` action,
# `su -c`, `sg GROUP -c`, `runuser -c`, `script -c`, `find -exec bash|sh -c`,
# also behind sudo/timeout/env), here-strings and `echo ... |` fed to a shell, and heredoc bodies fed to a
# shell are all read as bash reads them; quoted text (`echo "rm -rf x"`) and heredoc data are
# not commands. Runner prefixes (sudo, doas, pkexec, env, nice, nohup, setsid, stdbuf,
# unbuffer, watch, coproc, command, exec, time, timeout, ionice, xargs, parallel,
# `distrobox enter NAME --`, VAR=val assignments) come off with their option values.
#
# Defers (exit 0) when EVERY delete in the command is a cache delete that cache-rm-redirect
# itself blocks (delete_commands.cache_only), so its more specific safe-clean message wins.
#
# Exempt (owner decision 2026-09-27): a delete whose every target (find: every start path)
# resolves strictly below $CLAUDE_JOB_DIR/tmp, the session's job scratch dir, removed with the
# job. Resolution: a literal $CLAUDE_JOB_DIR / ${CLAUDE_JOB_DIR} prefix, a same-command
# single-assignment literal variable prefix (strictly dominating in execution order, non-empty
# safe literal RHS, no reassignment/append/array/prefix-env/pipeline/loop/eval/mutator/forbidden
# names, nor a mapfile/readarray -C callback), an absolute path, or a relative path against the
# payload's cwd, then realpath (so `..` and symlinks cannot step out). Not exempt: the tmp dir
# itself; an unassigned or mutated variable ($T), a substitution, `~`, a brace expansion, a glob
# whose folder is outside tmp, targets read from stdin; a relative target when the command
# changes directory (cd/pushd/popd, env -C, sudo -D); anything at all when the command runs
# ln/mv/install/`cp -s` or assigns, exports or unsets CLAUDE_JOB_DIR. One target that is not
# exempt blocks the whole command. The job dir comes
# from CLAUDE_JOB_DIR in the hook's environment.
# Globs: only in the LAST path component, which must not start with `.` or `[` (it could match
# `..` or a dotfile); `*/x`, `*/`, `.*` and `[.][.]` are never exempt. Finds are an allowlist:
# only `find PATH... [-name/-iname/-path/-ipath/-type/-mindepth/-maxdepth/-mtime/-mmin/-newer F/
# -empty/-print]... -delete` or `-exec rm [-rRfvdI] {} +|;` is exempt, every path inside; any other
# option, operator or action (-L, -o, !, --, -execdir, ...) blocks. Also never exempt: a command with
# an extglob opener, shopt, `set -o`, or an assignment/declaration of CLAUDE_JOB_DIR or SYG_SCRATCH_ROOT.
# The exemption is a strict gate in front of that analysis (delete_commands.plain_command, which has no
# per-command spans, so it judges the WHOLE command): every token must be a bare word
# (A-Za-z0-9_./*?+,:=@%^- and [] globs), a leading $CLAUDE_JOB_DIR / ${CLAUDE_JOB_DIR} or bound
# single-assignment var word (bare, double-quoted, or `"$VAR..."suffix`), a literal `NAME=RHS`
# assignment, an unquoted safe redirection (`2>/dev/null`, `>/dev/null`, `1>/dev/null`, `2>&1`),
# a `&&` `||` `;` `|` or newline separator (spaced or unspaced), or find's `{}` / `\;`. Single
# quotes, other redirections, $(...), ~ or other backslashes anywhere mean no exemption (an accepted
# over-block); so do CLAUDE_JOB_DIR / SYG_SCRATCH_ROOT mentioned other than as $NAME, env -S/-C,
# parallel :::: / --workdir, ln/mv/install, cp -s, bash -O, and an rm with no target.
# Also exempt (owner decision): the same for the session scratch dir
# $SYG_SCRATCH_ROOT/<session id> (default /tmp/seyag-scratch-<uid>/<id>) that bin/scratch-dir makes.
# The id comes from the hook payload's session_id, never the command text, so one session cannot
# exempt another's dir; the root (absolute) and the dir must each be a real directory (not a
# symlink) owned by the user.
# SYG_SCRATCH_RM_EXEMPT=0 turns this exemption off (the job tmp one is unaffected). Without a job
# dir or a payload session_id plus an existing scratch dir, nothing is exempt.
# Threat model (owner decision): the exemptions guard against a careless delete, not
# a hostile agent; the guard parses text its own way, so crafted shell can still slip past.
#
# Known parser limits (lib/delete_commands.py + lib/shell_quotes.py):
#   - `IFS=` prefix (custom word splitting)
#   - `VAR+=` / `VAR[0]=` prefix assignments hiding `cd`/`rm` from runner unwrapping
#   - Abbreviated runner flags (`sudo --chd=` / `-nD`, `parallel ::::+` / `--workd` / `--arg-f`,
#     `env -iu` / `--un`, `xargs -0a`, `cp --sym`)
#   - `parallel rm` combined with the cache-dir heuristic (`cache_only` / `stdin_cache`)
#   - `sg GROUP 'cmd'` without `-c` (`sg` requires `-c` so `ast-grep`'s `sg scan`/`sg run` never match)
#
# Out of scope: an `rm -r` inside a script FILE the command runs (a `trap` cleanup in foo.sh);
# the hook sees only the Bash tool command. Also not seen: a command inside a QUOTED
# substitution or a backtick span.
#
# When a blocked command's rm target or find root is a .claude/worktrees path (merely naming
# one, e.g. in a cd, is not enough), the message also points at safe-worktree-clean, which judges
# an agent worktree before removing it.
#
# Nudges, never blocks: a command that is not blocked but runs `git worktree remove` with -f or
# --force (also behind git's global options or a runner prefix) passes with one line of
# additionalContext pointing at safe-worktree-clean. Whoever insists simply proceeds.
#
# Bypass: put SYG_ALLOW_RM=1 in front of the deleting command, ONLY for a deletion
# the owner approved in this conversation. The token approves that command alone
# (lib/approval_token.py): the pipeline it prefixes a stage of (`SYG_ALLOW_RM=1 rm -r x`,
# `env SYG_ALLOW_RM=1 rm -r x`, `SYG_ALLOW_RM=1 find ... | xargs rm`) or the wrapper it
# prefixes (`SYG_ALLOW_RM=1 bash -c '...'`). Another delete in the same command still
# blocks, and the token in a comment, a quoted string or an `export` approves nothing.
# Fail-open: no python3/jq, unparsable input or command → exit 0. An error while judging a
# command is not one of these: under run.sh this hook fails closed (events.json "onFailure":
# "block"), so the call is blocked and the message names the error.

set -uo pipefail
command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

INPUT=$(cat)
CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null) || exit 0
[ -n "$CMD" ] || exit 0
# Cheap prefilter, deliberately loose so the word splitter decides: an r followed anywhere later
# by an m (rm, r\m, r''m), a -delete, or an ANSI-C / locale string that could spell either.
case "$CMD" in
  *r*m* | *-delete* | *\$\'* | *\$\"*) ;;
  *) exit 0 ;;
esac

# The read and prefilters above keep python off the fork path for a call that
# cannot hit; lib/checks/recursive-rm-guard.py's check() repeats them (the
# command, cwd and session_id reads included) and holds
# the rest (the delete analysis, the exit-code protocol — rc 10 allows with the
# worktree-removal nudge, 11/12/13 select the block text's hints — and the
# block text). This wrapper delegates the captured payload and exits with its
# rc. The same check() runs in-process in event-bundle mode (run.sh --event
# with runner: "python", lib/event_bundle.py).
HOOK_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/recursive-rm-guard <<<"$INPUT"
