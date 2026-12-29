#!/bin/bash
# PreToolUse:Bash hook (seyag plugin): block filesystem walks rooted at /, the home folder, or
# a configured network-mount directory.
#
# Blocks (exit 2) a Bash command that runs find, du, fd, rg, or grep -r/-R starting at /,
# /home, the home folder, or anything under the configured mount directory. When
# SYG_BROAD_WALK_MOUNT_DIR names a directory (this machine's network mount, rclone-style),
# a walk that reaches it lists the whole share over the network and can wedge the mount
# in uninterruptible I/O; unset, empty, relative or /, no mount is watched (a set
# value that watches nothing is reported at SessionStart). `-prune` doesn't help a walk
# of /: it still crawls every other tree first. Relative paths resolve against the tool
# call's cwd; a walker given no path walks that cwd (except rg fed by a pipe, which reads
# stdin). An in-command `cd` is not followed: `cd <mount>/x && grep -r foo` from elsewhere
# is a known gap. An option's value (`rg -C 3`, `grep -A 3`, `fd -e md`) is not a path;
# `rg --files` takes no pattern, so all its operands are paths; fd's --search-path and
# --base-directory are roots; fd -x/-X's command ends at a `;` word, after which fd reads
# its own args again.
# Allowed: find with -maxdepth 2 or less from roots outside the mount (from / or ~ it
# reaches at most the mount's top level), and find with -maxdepth 1 or 0 from a folder
# below the mount's top level (`<mount>/<x>/…`: one readdir, like ls). Otherwise a find
# rooted in the mount blocks: -maxdepth 2 there lists the share's folders over the network,
# and any depth at the mount root itself does.
#
# Bypass: prefix a command with SYG_ALLOW_BROAD_WALK=1 (per-command approval
# via lib/approval_token.py: only that command's pipeline or wrapper is waived).
# Command boundaries (newlines, comments, wrapper strings such as `sudo bash -c '...'` or
# `eval find ...`) come from the shared splitter, command_pipelines in lib/shell_quotes.py, and
# runner prefixes (sudo, env, timeout, nice, xargs, ...) from its unwrap_runners.
# Fail-open: no python3/jq, unparsable input or command, lib import failure → exit 0.

set -uo pipefail
command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

INPUT=$(cat)
CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null) || exit 0
[ -n "$CMD" ] || exit 0
# Cheap prefilter: nothing to do unless a walking command appears at all.
case "$CMD" in
  *find* | *du* | *grep* | *rg* | *fd*) ;;
  *) exit 0 ;;
esac
# The reads and prefilters above keep python off the fork path for a call that
# cannot hit; lib/checks/broad-walk-guard.py's check() repeats them and holds
# the rest (the walker scan and the block text). This wrapper delegates the
# captured payload and exits with its rc. The same check() runs in-process in
# event-bundle mode (run.sh --event with runner: "python", lib/event_bundle.py).
HOOK_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/broad-walk-guard <<<"$INPUT"
