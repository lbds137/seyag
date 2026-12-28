#!/usr/bin/env bash
# PreToolUse:Bash hook (seyag plugin): redirect hand-rolled cache deletion to safe-clean.
#
# Blocks (exit 2) a Bash command that
#   - runs `rm` with a recursive flag on a path named like a regenerable cache
#     (__pycache__, node_modules, .pytest_cache, ...), or
#   - runs `find ... -name <cache> ... -delete` or `-exec rm`, or
#   - pipes `find ... -name <cache>` straight into `xargs rm -r...`,
# and names the safe-clean command to use instead. safe-clean checks each target is inside a git
# repo, isn't a symlink, and holds no tracked file; improvised `rm -rf` checks none of that.
# When a flagged delete's target is a .claude/worktrees path, the message also names
# safe-worktree-clean.
#
# Bypass: put SYG_ALLOW_CACHE_RM=1 in front of the deleting command (the owner
# approved this specific rm). It approves that command alone, as SYG_ALLOW_RM=1
# does for recursive-rm-guard (lib/approval_token.py).
# The analysis (commands, newlines included; runner prefixes; the cache names) is
# lib/delete_commands.py, shared with recursive-rm-guard, which defers to exactly what it flags.
# Fail-open: no python3/jq, unparsable input or command, lib import failure → exit 0.

set -uo pipefail
command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

# The payload is captured once: the prefilter's jq read and the check below
# both need it on stdin.
INPUT=$(cat)
CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null) || exit 0
[ -n "$CMD" ] || exit 0
# Cheap prefilter: nothing to do unless a cache name appears at all.
case "$CMD" in
  *__pycache__* | *node_modules* | *.pytest_cache* | *.ruff_cache* | *.mypy_cache* | *.turbo* | *htmlcov* | *.coverage*) ;;
  *) exit 0 ;;
esac

# The prefilter above keeps python off the fork path for a call that cannot
# hit; lib/checks/cache-rm-redirect.py's check() repeats it and holds the rest
# (analysis, block text). This wrapper delegates and exits with its rc. The
# same check() runs in-process in event-bundle mode (run.sh --event with
# runner: "python", lib/event_bundle.py).
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/cache-rm-redirect <<<"$INPUT"
