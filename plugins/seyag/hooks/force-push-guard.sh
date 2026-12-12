#!/bin/bash
# PreToolUse hook (matcher: Bash): ask the owner before a hand-typed force push.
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
#     prompt to the owner. Several hits in one command name the first only.
#   - A hit is a `git push` (not `-n`/`--dry-run`) that forces: `-f`, `--force`,
#     `--force-with-lease` (bare or `=...`), a short-flag bundle holding `f`, or
#     any refspec starting with `+`. `--force-if-includes` alone does not force;
#     a `--no-force-with-lease` after the last lease cancels it.
#   - Passes: a repo whose git common dir lies under a temp root (realpath of the
#     temp dir, /tmp, the session scratch roots); every destination branch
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
#   - Option values that look like flags and git aliases are not expanded.
#   - `--mirror` and `--delete` without `-f`/`+` are not treated as forcing.
#   - A push with no refspec is judged by git's own @{push}; when that cannot name one branch (no upstream, push.default matching/nothing, another remote given) the destination is unresolved and asks.
#
# FAIL-OPEN:
#   Malformed JSON, missing jq/python3/git, or any internal error -> exit 0 with
#   nothing on stdout or stderr.
#
# Fixture check: run hooks/force-push-guard.probe.sh after ANY edit.

set -uo pipefail

syg_drain_stdin() { IFS= read -r -d '' _ || true; }

type -P jq python3 git >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }

# The whole check (payload reads, prefilter, ask verdict) is
# lib/checks/force-push-guard.py's check(); this wrapper delegates and exits
# with its rc. The same check() runs in-process in event-bundle mode
# (run.sh --event with runner: "python", lib/event_bundle.py).
HOOKS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/force-push-guard
