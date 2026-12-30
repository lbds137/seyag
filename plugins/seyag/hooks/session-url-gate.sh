#!/bin/bash
# PreToolUse hook (matcher: Bash) — a Claude session link
# (`https://claude.ai/code/session_<id>`) is a secret in any shared history:
# it must not enter a commit, tag, note, PR, issue, release or gist, in any
# project. The source project's .husky/commit-msg guards the commit-message path only; this
# hook checks the command text, bodies read from files, the commit MESSAGES of
# a push, and added lines holding a link the same diff does not also remove
# (net-new; per diff on commit, per commit on push) of the commit being made
# and of pushed commits (see KNOWN GAPS for what it does not see).
#
# THE ADDED LAYER: git-hooks/pre-push (opt-in, `seyag-git-hooks install
# --global`) also scans what a push from a public repo sends, however bash
# built it. It adds to this hook and replaces nothing: rules 1-4 below run
# as before in every repo.
#
# PRE-PUSH BYPASSES: where that pre-push is in force (lib/prepush_state.py's
# `enforcing`: a public repo, the seyag hooks dir as its effective
# core.hooksPath, no alias that skips it), the ways past it block (exit 2
# naming the token) before any other check; elsewhere they pass.
# lib/outbound.py's `prepush_bypasses` is the list (`git push --no-verify`
# and its prefixes, a push argument holding `$` or a backtick, `HOME=`/`env
# -i` on a push, a `-c`/`--config-env` or `git config` write of
# core.hooksPath, an include, seyag.* or alias.*, `git config --edit`, a
# core/seyag section removal, `git update-ref refs/remotes/…`, `git
# send-pack`, GIT_CONFIG_* assignments; a `--global|--system` config write
# is judged by the global install, a `--file <f>` one by f's repo). This
# hook needs no private-terms file, so they block without one;
# private-term-guard.sh blocks them too when it is on.
# Waived by this hook's BYPASS in the command's own prefix; a GIT_CONFIG_*
# assignment is waived only inside the prefix of the command carrying it
# when that command runs a program (`SYG_ALLOW_SESSION_URL=1
# GIT_CONFIG_GLOBAL=x git push`), never by a BYPASS on another command or
# by text that only looks like one (quoted, a comment, a heredoc body), and
# not for a command led by a shell keyword or grouping (`{`, `if`, `!`,
# `time`, `for … do`) or one after `env -` (fail closed: move the
# assignment onto a plain command). Not seen:
# `.git/config` edited by a non-git tool, an earlier `export HOME=…`, `git
# update-ref --stdin`.
#
# SECRET PATTERN: `claude.ai/code/session_` followed by an id character
# [A-Za-z0-9] (host part case-insensitive, the rest case-sensitive). Prose
# naming the bare prefix, followed by a space, backtick or quote, passes.
# The pattern and its mask live in lib/session_link.py, shared with
# git-hooks/pre-push.
#
# WHAT BLOCKS (the outbound text comes from lib/outbound.py, whose docstring
# is the full list; commands are found with the shared splitter in lib/, the
# same one publish-gate uses: top-level pipelines, wrapper strings such as
# `bash -c '…'`, and command substitutions):
#   1. `git commit`, `git tag`, `git notes` (global options before the
#      subcommand are skipped; `-C <dir>` is honored), or any non-exempt `gh`
#      command (a read-only `gh` command — the read verbs of
#      pr/issue/run/repo/release/gist in GH_READ_SUBCOMMANDS, `gh api` with a
#      GET method — is skipped only under the closed-text rule: no `VAR=`
#      assignment in its prefix, no `--web`/`--hostname`/`-H` flag; see
#      `gh_text_exempt` in lib/outbound.py),
#      when the WHOLE command text matches the pattern. That covers `-m`, heredoc and
#      here-string bodies, `--body`, `--title` and `gh api -f body=…`. A link
#      anywhere in the same text as such a command is an over-arm on purpose
#      (the recoverable direction).
#   2. A body read from a file, whose CONTENTS are matched: `git commit|tag|
#      notes -F <f>` / `--file <f>` / `--file=<f>` (also inside a short
#      cluster such as `-aF f`); for `gh`: `--body-file <f>`, `--notes-file
#      <f>`, `-F <f>` (not on `gh api`), and on `gh api` a `-F`/`--field`
#      value `key=@<f>` or `--input <f>`; `gh gist create|edit`: every
#      positional file and `edit --add <f>`. `-` means stdin, i.e. the command
#      text, already covered by 1. A path expands `$NAME`/`${NAME}` (`PWD`,
#      `OLDPWD`, simple assignments and the hook process's environment: the
#      session's, as the hook was started, not the live shell's) and `~`, and a
#      relative path resolves against each tracked cwd (`cd`/`pushd`/`popd`
#      across branches, as lib/outbound.py tracks it) and git's `-C`. An
#      unreadable file is not a block.
#   3. `git push`: the messages of the commits being pushed. Sources are the
#      source side of each refspec given (`foo`, `+foo:bar`, `HEAD:refs/…`;
#      a delete `:dst` has none), else HEAD; `--all`/`--mirror` scan every
#      local branch and `--tags` every tag. The scan is
#      `git log <sources> --not --remotes`, so commits already on any remote
#      pass. A refspec with `$`, a backtick or a glob is read as HEAD.
#      `gh repo create … --push` runs the same scan on HEAD in the repo
#      directory (`--source <dir>` if given, else the tracked cwd).
#   4. Added lines holding a link the same diff does not also remove (net-new;
#      per diff on commit, per commit on push) in every file: of the commit
#      being made by `git commit` (staged, plus what a same-command `git add`,
#      `commit -a` or a pathspec commit adds, as lib/commit_diff.py computes
#      it), and of each commit a `git push` or `gh repo create --push` sends
#      (same sources as 3).
#
# MESSAGE: names the path that matched (command text, file <f>, commit
# <sha> <subject>, staged <path>, or commit <sha> <path>), masks the id (`claude.ai/code/session_…`; the full link
# is never echoed), and says to remove the link and, for a commit already
# made, amend it before pushing.
#
# BYPASS: `SYG_ALLOW_SESSION_URL=1` as an assignment in the matched command's
# own prefix (`VAR=… git commit …`, `env VAR=… gh …`); a mention elsewhere in
# the text does not count. Only on the owner's word.
#
# KNOWN GAPS (accepted): a body read through a command substitution or a
# dynamic/unset variable (`-F "$1"`, `--body "$(cat f)"`), a file written
# earlier by another tool call and read by a wrapper script, a `cd` inside a
# subshell kept alongside the outer directory (and state forks past
# `MAX_WORLDS = 64` dropped), a function body's `cd` walked as though the
# function ran at its definition, and
# `git push` of refs that git log cannot resolve (skipped). Stdin redirects:
# `-F - < f`, `--body-file - < f`, `cat f | gh … --body-file -`. Annotated tag
# messages on push (only commit messages are scanned). File CONTENTS inside a
# commit are read only as lib/commit_diff.py approximates them: content written
# earlier in the same command does not exist yet when this PreToolUse hook
# runs, a merge commit's own changes are not read on push (no `-m`), and pushed
# diffs past 4 MiB of log output are not read. A link moved within one commit
# (file move, delete+add) is carried and passes.
#
# GIT THAT DOES NOT ANSWER: a git call under lib/ that times out, cannot start
# or is killed by a signal is recorded (lib/git_unanswered.py), and this hook
# blocks (exit 2, naming the git subcommand words) instead of reading it as "no
# items": a session link must not go out unchecked because git was slow. No
# bypass waives it. This hook ARMS lib/git_unanswered.py (its docstring names
# the hooks that do): each call's limit is then SYG_HOOK_GIT_TIMEOUT_SECONDS
# (positive, at most 600) where set, else its own 5-30 s, and in both cases also
# capped by the time left in the hook's git budget, so a call with no time left
# is recorded and not run; `git log -p` of pushed commits gets a timer of the
# same limit (30 s unset), kills its whole process group, and is killed at once
# when the read is cut short; and once one call has not answered (a circuit
# breaker) the later git calls are skipped, unrecorded. This hook has no alarm
# of its own, so the budget keeps a clean diagnostic block ahead of the outer
# timeout (hooks.json sets "timeout": 600 and "onFailure": "block", and run.sh
# event mode also fails closed on timeout/crash): the hook's limit
# (SYG_HOOK_TIMEOUT_SECONDS when set, else 600 s, as lib/private_terms.py's
# `hook_limit_seconds`) less 3 s; a limit of 3 s or less leaves no budget and
# always blocks. An ordinary error while collecting or matching, with a git
# call already on the record, blocks on it too. A git that answers with an
# error still reads as "not set", as before; `git log -p` stopped at its 4 MiB
# cap is not recorded.
#
# FAIL-OPEN / FAIL-CLOSED: no jq/python3 or unparsable JSON → exit 0. An
# internal python error blocks: lib/checks/session-url-gate.py's check() maps
# every import or judgment failure (other than SyntaxError, which stays
# fail-open per lib/fail_closed.py) to rc 1, and hooks.json "onFailure": "block"
# plus run.sh's fail-closed merge block on it in both modes (and direct wrapper
# calls exit 1). Prefilter, in bash, before python spawns: a `gh`
# word always goes through; a `git` word goes through only with a word-bounded `commit`,
# `tag`, `notes`, `push` or `config`, or `hookspath`, `include`, `alias`,
# `update-ref` or `send-pack` in any case, in the text, so `git status` and
# the like never start python.
#
# The reads, prefilter and TOOL_NAME/CMD checks above keep python off the
# fork path for a call that cannot hit; lib/checks/session-url-gate.py's
# check() repeats them and holds the rest (the budget, the git-unanswered
# arm, the bypass and outbound scans, and every block text). This wrapper
# delegates the captured payload and exits with its rc. The same check() runs
# in-process in event-bundle mode (run.sh --event with runner: "python",
# lib/event_bundle.py).
#
# Fixture check: run hooks/session-url-gate.probe.sh after ANY edit here.

set -uo pipefail
command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

INPUT=$(cat)
TOOL_NAME=$(jq -r '.tool_name // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ "$TOOL_NAME" != "Bash" ] && exit 0

CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ -z "$CMD" ] && exit 0

read -r GH_WRAPPER_FIRST _ <<<"${SYG_GH_WRAPPERS:-}"
GH_WRAPPER_FIRST=${GH_WRAPPER_FIRST##*/}
# Fold in the C locale: under tr_TR, ${CMD,,} turns I into a dotless i, and an
# uppercase INCLUDE or ALIAS key would skip every check below.
fold_cmd() { local LC_ALL=C; CMD_LC=${CMD,,}; }
fold_cmd
if [[ "$CMD" =~ (^|[^[:alnum:]_.-])gh([^[:alnum:]_-]|$) ]]; then
  :
elif [ -n "$GH_WRAPPER_FIRST" ] \
  && [[ "$CMD" =~ (^|[^[:alnum:]_.-])"$GH_WRAPPER_FIRST"([^[:alnum:]_-]|$) ]]; then
  :
elif [[ "$CMD" =~ (^|[^[:alnum:]_.-])git([^[:alnum:]_-]|$) ]] \
  && [[ "$CMD" =~ (^|[^[:alnum:]_-])(commit|tag|notes|push)([^[:alnum:]_-]|$) ]]; then
  :
elif [[ "$CMD" =~ (^|[^[:alnum:]_.-])git([^[:alnum:]_-]|$) ]] \
  && [[ "$CMD_LC" =~ hookspath|include|alias|update-ref|send-pack|(^|[^[:alnum:]_-])config([^[:alnum:]_-]|$) ]]; then
  :
else
  exit 0
fi

HOOKS_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/session-url-gate <<<"$INPUT"

