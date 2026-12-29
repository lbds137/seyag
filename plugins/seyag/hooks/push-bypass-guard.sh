#!/bin/bash
# PreToolUse hook (matcher: Bash): block the ways a session can skip the seyag
# pre-push hook wherever its direct-push check applies (TASK-470).
# Component `push-bypass`; `SYG_DISABLE=push-bypass` turns it off.
#
# WHY:
#   git-hooks/pre-push refuses a direct push to a branch whose rules require a
#   pull request, in private repos too. `git push --no-verify` or a moved
#   core.hooksPath skips the whole hook. The two outbound guards
#   (session-url-gate, private-term-guard) refuse those only for a public repo.
#
# WHERE IT APPLIES (lib/prepush_state.py's `direct_push_applies`): a git repo
# whose effective core.hooksPath runs the seyag pre-push, with a remote whose
# URL or pushurl is a github.com repo as lib/prepush_direct.py's `github_repo`
# parses it (the direct-push check's own parser: https, http, ssh, git or scp
# form, host in any case), and SYG_DIRECT_PUSH not `0` in the hook's
# environment. Public or private makes no difference. A directory
# outside any work tree is judged by the event's cwd. A `git config
# --global|--system` write (or `--file` of a global config file) is judged by
# the global install alone, whatever the cwd and its remotes; a `--file <f>`
# write by f's repo. Everywhere else every command passes.
#
# THE RULE: these block (exit 2, naming the token, never the user's text).
# lib/outbound.py's `prepush_bypasses` holds the list; this hook asks it for the
# hook-skipping class and the direct-push check's own variables only:
#   - `git push --no-verify` and its prefixes down to `--no-v` (`-n` is
#     `--dry-run` and passes); any `git send-pack`;
#   - `HOME=`, `XDG_CONFIG_HOME=`, `env -i` or `env -u HOME` on a push;
#   - `--no-verify` and those env shapes on any other subcommand that is not a
#     git builtin (an alias, a script, an external one), since it may push. One
#     level of alias is read (`-c alias.<sub>=`, else the config of the
#     command's directory): only a value whose first word is a builtin other
#     than push or send-pack passes, so `git ci --no-verify` (ci = commit)
#     does. A `!` alias, an alias of an alias and an undefined name block;
#   - `git -c`/`--config-env` on any git subcommand, and a `git config` write
#     (unset included), of core.hooksPath, include.path or includeIf.*; `git
#     config --edit`; removing or renaming the core section. A read passes.
#     `-c` blocks on a subcommand other than push too, because git hands it to
#     the git commands it starts (in GIT_CONFIG_PARAMETERS): an alias that
#     pushes would inherit it;
#   - the same writes of alias.* only when the value holds `--no-v`,
#     `hooksPath`, `HOME=`, `GIT_CONFIG` or an `env` with an option; with
#     `--config-env` the value is not visible, so any alias blocks;
#   - a GIT_CONFIG_COUNT/PARAMETERS/GLOBAL/SYSTEM assignment or export only when
#     the same command text also runs a possible push in a repo where the guard
#     applies: `git push`, `git send-pack`, or any subcommand that is not a git
#     builtin (as above, but here no alias is read: the variable can swap the
#     config it is in, so `git co` counts too). The builtins come from `git
#     --list-cmds=builtins`, less the deprecated ones (git lets an alias replace
#     those); when git does not list them, any subcommand counts;
#   - on the same condition, an assignment or export of SYG_DIRECT_PUSH or any
#     SYG_DIRECT_PUSH_*: the hook runs, but its direct-push check is off or
#     judges something else. `SYG_DIRECT_PUSH=1`, quoted or not, passes.
#   What leaves the hook running passes here (the outbound guards judge it in
#   a public repo): a push argument holding `$` or a backtick, the seyag.*
#   keys and section, `git update-ref refs/remotes/…`, any other alias.
#
# WAIVER: `SYG_ALLOW_DIRECT_PUSH=1` in the command's own prefix, only on the
#   owner's word. On another command, or only in the hook's environment, it
#   waives nothing. It covers a GIT_CONFIG_* or SYG_DIRECT_PUSH* assignment in
#   that same prefix; an earlier `export` of one is not covered. The two outbound
#   guards' own waivers do not waive this guard, nor this waiver those guards.
#
# KNOWN BOUNDS:
#   - Command-text scope only: a script or an existing alias whose own text
#     pushes past the hook is invisible, and so are `.git/config` or the user
#     config.toml edited by a non-git tool and an earlier `export HOME=…`.
#   - An alias is read as the config stands before the command, in this hook's
#     own environment: a harmless alias that the same command redefines first,
#     or that a swapped `HOME` defines differently, still reads as harmless.
#   - `${SYG_DIRECT_PUSH:=1}` beside a push blocks (only literal
#     `SYG_DIRECT_PUSH=1` assignments are excluded).
#   - Other variables that change what the direct-push check finds are not
#     counted, such as PATH, BASH_ENV or XDG_CACHE_HOME (its rules cache).
#   - The variable names are matched in the whole command text, so a commit
#     message that holds `SYG_DIRECT_PUSH=0` blocks when the same command also
#     pushes; run the commit and the push as two commands.
#   - A push to a github.com URL from a repo with no github.com remote
#     configured, or whose remote only becomes one through `insteadOf`, is not
#     covered. Nor is a remote behind an SSH host alias (`git@github.com-x:o/r`):
#     the direct-push check does not judge such a push either.
#   - A `cd` whose target cannot be resolved counts as a repo where the guard
#     applies (fail closed), whatever repo it really is.
#   - The prefilter matches raw text, so a word split by quoting (`pu""sh`)
#     skips the judge.
#
# GIT THAT DOES NOT ANSWER: a git call that times out, cannot start or is
#   killed by a signal blocks (exit 2, naming the git subcommand); the waiver
#   on the command still applies, because nothing is asked then. This hook arms
#   lib/git_unanswered.py as session-url-gate does: each call gets
#   SYG_HOOK_GIT_TIMEOUT_SECONDS where set, else 10 s, capped by the time left
#   of the hook's limit (SYG_HOOK_TIMEOUT_SECONDS, else 600 s) less 3 s; a
#   limit of 3 s or less always blocks.
#
# FAIL-OPEN / FAIL-CLOSED: no jq/python3 or unparsable JSON -> exit 0. An
#   internal python error (other than SyntaxError, which stays fail-open per
#   lib/fail_closed.py) exits 1, which run.sh blocks on (events.json
#   "onFailure": "block"). Without jq only this fork path passes: event-bundle
#   mode calls check() in-process, needs no jq and still judges.
#
# Fixture check: run hooks/push-bypass-guard.probe.sh after ANY edit.

set -uo pipefail

syg_drain_stdin() { IFS= read -r -d '' _ || true; }

type -P jq python3 >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }

INPUT=$(cat)
TOOL_NAME=$(jq -r '.tool_name // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ "$TOOL_NAME" = "Bash" ] || exit 0
CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ -n "$CMD" ] || exit 0

# Fold in the C locale: under tr_TR, ${CMD,,} turns I into a dotless i, and an
# uppercase INCLUDE or ALIAS key would skip the check.
fold_cmd() { local LC_ALL=C; CMD_LC=${CMD,,}; }
fold_cmd
[[ "$CMD" =~ (^|[^[:alnum:]_.-])git([^[:alnum:]_-]|$) ]] || exit 0
[[ "$CMD_LC" =~ push|send-pack|hookspath|include|alias|git_config_|--no-v|home=|(^|[^[:alnum:]_-])(config|env)([^[:alnum:]_-]|$) ]] || exit 0

# The reads and prefilter above keep python off the fork path for a call that
# cannot hit; lib/checks/push-bypass-guard.py's check() repeats them and holds
# the rest. The same check() runs in-process in event-bundle mode (run.sh
# --event with runner: "python", lib/event_bundle.py).
HOOKS_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/push-bypass-guard <<<"$INPUT"
