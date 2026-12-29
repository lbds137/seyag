#!/bin/bash
# PreToolUse hook (matchers: Bash, Edit|Write|MultiEdit|NotebookEdit; component:
# role-file-size): refuse direct edit-tool and shell writes that would push a
# role file under $SYG_ROLE_DIR over its session-start rendered size limit,
# measured identically to `claude-role --size` via lib/role_head.py.
#
# LIMIT (SYG_ROLE_SIZE_LIMIT, default 10000):
#   0 or off (case-insensitive) disables the guard (this wrapper exits before
#   any python fork). Positive integer sets the rendered UTF-16 limit. Unset,
#   empty, or invalid falls back to 10000.
#
# SCOPE:
#   Direct .md children of $SYG_ROLE_DIR (default
#   ${XDG_DATA_HOME:-$HOME/.local/share}/seyag/roles), excluding dated archive
#   copies (*-archive-YYYY-MM-DD.md) and subdirectories (archive/), carrying a
#   non-empty `role:` frontmatter value in either the prospective content or the
#   existing file on disk. A write to an already-over-limit file is allowed only
#   when it strictly shrinks the rendered size.
#
# FAIL-OPEN:
#   Missing python3, malformed JSON, non-object payload, unmatched Edit
#   old_string, or internal error -> exit 0, silent allow. A block exits 2
#   with the message on stderr.
#
# Fixture check: run hooks/role-file-size-guard.probe.sh after ANY edit.

set -uo pipefail

syg_drain_stdin() { IFS= read -r -d '' _ || true; }

# Cheap inert path: disabled via SYG_ROLE_SIZE_LIMIT=0|off, no python fork.
_syg_lim=${SYG_ROLE_SIZE_LIMIT:-}
_syg_lim=${_syg_lim#"${_syg_lim%%[![:space:]]*}"}
_syg_lim=${_syg_lim%"${_syg_lim##*[![:space:]]}"}
case "${_syg_lim,,}" in
  0 | off)
    syg_drain_stdin
    exit 0
    ;;
esac
command -v python3 >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

HOOKS_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/role-file-size-guard <<<"$INPUT"
