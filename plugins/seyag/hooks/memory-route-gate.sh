#!/bin/bash
# PreToolUse hook (matchers: Bash, Edit|Write|MultiEdit|NotebookEdit; component:
# memory-route). Write-time memory routing: blocks a Write or Bash write
# (redirections >, >>, >|, &>, &>>, <>, 1>, 1>>, 2>, 2>>, >&file; tee; cp; mv;
# install; touch) that creates a new memory file until its frontmatter says why
# no rule, skill or doc fits, so routing happens when the fact is written
# instead of in a later audit.
#
# Gated, only when ALL hold:
#   - the tool is Write or Bash (Edit, MultiEdit and NotebookEdit are never gated);
#   - the target file does not exist yet (an update is never gated; renaming an
#     existing memory .md file via mv inside or from a memory dir is exempted);
#   - its basename ends in .md and is not MEMORY.md;
#   - its parent directory is a memory directory (direct children only: a
#     subdirectory such as roles/ is never gated). Relative paths resolve
#     against the event cwd (tracking cd/pushd/popd for Bash).
#
# Memory directories (either counts), as plugins/seyag/bin/context-audit finds them:
#   a. autoMemoryDirectory from the first of <cwd>/.claude/settings.local.json,
#      <cwd>/.claude/settings.json, ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json
#      that sets it non-empty; a leading ~/ expands to $HOME; trailing slashes are
#      ignored;
#   b. the default per-project dir: ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<one
#      path segment>/memory.
#
# Pass: the content opens with a --- frontmatter block (first line exactly ---, closed
# by a later line exactly ---) holding a line `why-memory: <value>` (top level or
# indented, e.g. under metadata:) whose value, trimmed and with one pair of matching
# quotes removed, has at least three whitespace-separated words.
#
# Block: exit 2 with the routing table on stderr.
#
# FAIL-OPEN: missing python3, unparsable JSON, non-object payload, a tool other
# than Write/Bash, no file_path, unresolved dynamic target path, or an
# unresolvable HOME/config dir: exit 0.
#
# KNOWN GAPS (documented, not fixed):
#   - Unresolved dynamic Bash target paths (e.g. `echo hi > "$OUT"`) fail open.
#   - `truncate`, `dd of=`, `ln`, `rsync`, and recursive `cp -r`/`mv` of a
#     directory are not tracked.
#   - Interpreter file APIs (e.g. python/node inline file writes) and persistent
#     `exec > file` redirects are not tracked.
#   - Only the shape of the `why-memory:` line is checked, not whether the reason is true.
#   - A symlinked memory dir is matched through realpath when it exists, else
#     lexically.
#
# Fixture check: run hooks/memory-route-gate.probe.sh after ANY edit.

set -uo pipefail

syg_drain_stdin() { IFS= read -r -d '' _ || true; }

command -v python3 >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

HOOKS_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/memory-route-gate <<<"$INPUT"
