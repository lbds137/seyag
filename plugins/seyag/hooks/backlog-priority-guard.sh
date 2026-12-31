#!/bin/bash
# PreToolUse:Bash hook (seyag plugin): refuse a backlog.md create or promote that
# would leave a To Do / In Progress task without a priority.
#
# WHAT IT BLOCKS (exit 2, message on stderr), per violating command:
#   - `backlog task create …` whose RESULTING status — the -s/--status/--status=
#     value if given, else the store's config.yml default_status, else To Do — is
#     a priority-required status (SYG_BACKLOG_PRIORITY_STATUSES, comma-separated,
#     case-insensitive; default "To Do,In Progress"), when the command passes no
#     --priority/--priority= and no --draft (a --draft create parks the task in
#     drafts/, which this guard never judges);
#   - `backlog task edit ID… [opts]` whose -s/--status/--status= value is a
#     required status, with no --priority, when a positional ID's task file
#     (<store>/backlog/tasks/<prefix>-<N> - *.md, prefix from config.yml
#     task_prefix, default task; matched case-insensitively) has no priority:
#     key with a non-empty value in its YAML frontmatter (between the first two
#     --- lines). An ID with no file is allowed: the CLI errors itself.
#     Positionals are words not starting with - and not consumed as an option's
#     value; every option takes one value word except the value-less flags
#     --plain, --draft, -h, --help, --no-dod-defaults and anything starting
#     --clear- or --no-; a glued -sVALUE is the status. -h/--help on any judged
#     verb is never blocked;
#   - `backlog draft promote ID` (the CLI lands the task in To Do and has no
#     --priority option) when To Do is a required status and the draft file
#     (<store>/backlog/drafts/draft-<N> - *.md; IDs N, DRAFT-N, draft-N) has no
#     priority — set it first with `backlog draft edit <ID> --priority <p>`.
# Everything else (view, list, archive, restore, demote, draft edit/create, task
# edit without a required status) is allowed.
# Judged words are read after resolving whole-word expansions (a one-item for-list
# item, an assignment) that resolve to a single word; one that is unresolvable or
# holds IFS whitespace leaves the command unjudged (lib/shell_state.py
# expand_judged_word, the rule local-suite-guard judges by too).
#
# PROGRAM FORMS judged (basenames, after lib unwrap_runners): `backlog` (or its
# npm package name `backlog.md`, wherever `backlog` is accepted);
# `npx`/`pnpx`/`bunx` [option words; -p/--package take a value] backlog;
# `pnpm`/`yarn` [option words] [exec|run|dlx] backlog. A pnpm/yarn -C DIR/--dir DIR/--dir=DIR re-roots the
# store lookup relative to the command's effective cwd. Observed in 14 days of
# local logs: npx backlog 978, pnpm -s backlog 896, bare backlog 329,
# pnpm exec backlog 35, pnpm backlog 30, npx --no-install backlog 22.
#
# WHERE COMMANDS ARE FOUND: lib/shell_state.walk, the same walker as
# publish-gate — `cd X && backlog …`, newlines, `bash -c '…'` and `$(…)`
# included; the store is looked up per command by walking up from that
# command's effective cwd (state.cwd) to the first directory holding
# backlog/config.yml (stop at /). A `$(…)`/backtick span opening inside single
# quotes is prose and is not walked when `prose_skip.prose_skip_safe` holds,
# decided once per command. When the gate is closed and the command names a
# shell, a create nested in any span at any depth is walked. Its rule: a shell
# word or `<<` inside a quoted argument of a `backlog … task create|edit`
# or `draft promote` command (the
# command running up to the next unquoted `;`, `&`, `|`, `)` or newline) no
# longer sends the scan to extract-everything; every other occurrence is
# honoured as before. A command that defines a function or alias, or
# reads `$_`, `$0`, `$BASH`, `$SHELL` (any form, even as literal text inside single quotes) or a `${!…}`
# indirection, keeps the old behaviour. A shell word outside a backlog argument
# still catches what it caught before; one inside a backlog argument no longer
# arms the catch for a wrapper the scanner does not know (accepted gap below).
# No store, or an unresolvable (None/relative) cwd, allows the command.
# Block if any walked world yields a violation.
#
# ACTIVATION: the session env SYG_TRACKING_SURFACE must equal backlog-md (the
# project's backlog.md opt-in pin in .claude/settings.json env); anything else
# exits 0 before python starts.
#
# BYPASS: prefix a command with SYG_ALLOW_NO_PRIORITY=1 (per-command approval
# via lib/approval_token.py: only that command's pipeline or wrapper is waived).
#
# FAIL-OPEN (exit 0): no jq/python3, unparsable JSON or empty command, lib
# import failure, any python exception. The payload reaches python on the
# delegating exec's stdin, never through the environment (Linux caps one env
# string at 128 KiB).
#
# The walk, the store lookup, the CLI-shape judgment, the violation lines and
# the banner live in lib/checks/backlog-priority-guard.py's check(), which
# returns (rc, stdout, stderr) with the same bytes this file used to print.
# This wrapper keeps only the cheap prefilters (the activation exit and the
# backlog mention) and delegates; bundle mode
# (hooks/run.sh with runner "python") runs check() directly — it repeats the
# activation and prefilter — and never sees this file. Only Python
# stdlib is imported there (plus lib/json_fields.py, which the loaders put on
# sys.path), so -I -B writes zero bytecode.
#
# ACCEPTED GAPS (not fixed here):
#   - frontmatter hand-edited via the Edit/Write tools or sed (only the backlog
#     CLI's own writes are guarded);
#   - `task restore` of an archived priority-less To Do task;
#   - other wrappers: node_modules/.bin/backlog IS covered (basename match),
#     `node path/to/cli.js` is not;
#   - a `task create`/`task edit` with any argument word whose expansion the walk
#     cannot resolve (`"$@"`, `"${args[@]}"`, `$1`, an unset or multi-item-bound
#     name) or whose value holds IFS whitespace (a quoted or multi-word value:
#     `"--priority high"`, `"To Do"`, `"2 --status"` — indistinguishable from the
#     unquoted form once quotes are gone, never split) is never judged: the
#     expansion may carry --priority; a word whose expansion resolves to a single
#     word (a one-item for-list item, an assignment) is judged, and a word merely
#     containing $ later, like "costs $5", is judged raw. A judged name the walk
#     does not track resolves from the hook process's environment
#     (expand_vars' os.environ fallback), which may differ from the Bash tool
#     shell's profile-initialized environment;
#   - a variable-held program (`B=…/backlog; $B task create …`) is never judged
#     (TASK-196);
#   - single-quoted text piped into a shell (`printf %s '…backlog task create…' | bash`)
#     is not judged (TASK-196 notes);
#   - a single-quoted `$(…)` create run by a wrapper the scanner does not know
#     (`su -c`, `ash`/`mksh`/`fish -c`, `ssh host`, `$SHELL` or a globbed shell
#     reading stdin, `bash <(…)` outside the existing catch, `source <(…)` of a
#     command other than echo/printf) is not judged; before TASK-191 it was judged
#     only when a shell word sat elsewhere in the command, and a shell word inside
#     a backlog argument no longer counts (TASK-196 notes);
#   - over-block: a shell word or `<<` outside a backlog argument (`python3 -c
#     '…bash…'`, `echo 'bash runs'`) still makes quoted prose elsewhere in the
#     command judged, as before TASK-191;
#   - the CLI's MCP/browser surfaces.
#
# Fixture check: run hooks/backlog-priority-guard.probe.sh after ANY edit.

set -uo pipefail
command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

# Activation: only a backlog.md project (the settings env pin) runs this guard.
[ "${SYG_TRACKING_SURFACE:-}" = "backlog-md" ] || exit 0

INPUT=$(cat)
CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null) || CMD=""
[ -n "$CMD" ] || exit 0

# Cheap prefilter: nothing to judge without a backlog mention at all.
case "$CMD" in *backlog*) ;; *) exit 0 ;; esac

CWD=$(jq -r '.cwd // empty' <<<"$INPUT" 2>/dev/null) || CWD=""
[ -n "$CWD" ] || CWD=$PWD

HOOKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/backlog-priority-guard <<<"$INPUT"
