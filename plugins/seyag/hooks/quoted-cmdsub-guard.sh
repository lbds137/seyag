#!/usr/bin/env bash
# PreToolUse hook (matcher: Bash) — blocks unescaped command substitutions
# (backticks or $(...)) inside double-quoted message/prose arguments to
# text-carrying CLI commands, where bash silently executes the inner command
# and mangles or drops the message text.
#
# Built-in targets (matched by command basename, past leading env assignments
# and unwrapped runners: env, timeout, nice, command, nohup, exec, time, sudo;
# out-of-scope wrappers such as bash -c, sh -c, xargs, and stdbuf are not
# unwrapped):
#   - git commit: -m, --message, --message=<val>, -m<val>, short option
#     clusters ending in m (e.g. -am, -sm, -asm, -am<val>), --trailer, and
#     --trailer=<val>
#   - gh (separate, --flag=<val>, attached -f<val>, and short-flag clusters):
#       pr create|edit (-b/--body, -t/--title), pr comment|review (-b/--body),
#       pr merge (-b/--body, -t/--subject), pr close (-c/--comment),
#       issue create|edit (-b/--body, -t/--title), issue comment (-b/--body),
#       issue close (-c/--comment), release create|edit (-n/--notes, -t/--title)
#   - claude-role: --note, --next, --need, --set (separate arg, --flag=<val>,
#     and multi-word key=val arguments following --set)
#   - SYG_QUOTED_CMDSUB_CMDS (whitespace- or comma-separated extra command
#     basenames): every argument containing a double-quoted span
#
# Safe exemptions:
#   - Single-quoted spans ('...' / $'...')
#   - Backslash-escaped backticks or dollar signs inside double quotes
#   - Canonical safe heredocs: "$(cat <<'DELIM' ... DELIM)", <<-'DELIM',
#     <<\DELIM (and unquoted <<DELIM only when its body has no unescaped
#     backticks or $(...))
#   - Static single-quoted bare $(printf ...) with >=1 arg after optional --,
#     no double-quoted args, no unquoted shell/expansion metacharacters
#     (*?[~{}$` etc.), and no -v flag
#   - Read-only bare $(date ...) matching a narrow read-only flag allowlist,
#     with no unquoted expansion metacharacters and no $/backticks
#   - Backticks (`...`) are never exempted
#   - Bypass: SYG_ALLOW_QUOTED_CMDSUB=1 as a single-command prefix assignment
#     (directly or via env), or in the hook environment
#
# Fail-open: missing jq/python3, non-Bash tool, malformed input, or parse
# error exits 0 silently.
#
# The env bypass and the reads/prefilter above keep python off the fork path
# for a call that cannot hit; lib/checks/quoted-cmdsub-guard.py's check()
# repeats them (the env bypass included — bundle mode never runs this
# wrapper) and holds the tokenizer and every verdict. Only Python stdlib is
# imported there (plus lib/json_fields.py, which the loaders put on sys.path),
# so -I -B writes zero bytecode. This wrapper delegates the captured payload
# and exits with its rc. The same check() runs in-process in event-bundle
# mode (run.sh --event with runner: "python", lib/event_bundle.py).
#
# Fixture check: run hooks/quoted-cmdsub-guard.probe.sh after ANY edit here.

set -uo pipefail

syg_drain_stdin() { IFS= read -r -d '' _ || true; }

if [ "${SYG_ALLOW_QUOTED_CMDSUB:-}" = "1" ]; then
  syg_drain_stdin
  exit 0
fi

command -v jq >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }
command -v python3 >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }

INPUT=$(cat)
CMD=$(jq -r 'if ((.tool_name // "") | (. != "" and . != "Bash")) then empty else (.tool_input.command // empty) end' 2>/dev/null <<<"$INPUT" || { syg_drain_stdin; true; })
[ -n "$CMD" ] || exit 0

# Fast prefilter: no backtick and no $( anywhere -> nothing to inspect.
case "$CMD" in
  *'`'* | *'$('* ) ;;
  *) exit 0 ;;
esac

HOOKS_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/quoted-cmdsub-guard <<<"$INPUT"
