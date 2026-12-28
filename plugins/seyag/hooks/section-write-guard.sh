#!/bin/bash
# PreToolUse hook (matcher: Edit|Write|MultiEdit). Inert (exit 0) until its
# config file lists at least one path glob and at least one `section:` line.
# Enforces single-writer ownership for configured markdown H2 sections: direct
# Edit, Write, or MultiEdit calls that add, remove, rename, or alter content
# inside any configured protected section are blocked (exit 2) and directed to
# the structured CLI's add/done verbs. Edits that leave all protected sections
# unchanged pass untouched.
#
# Config file: SYG_SECTION_GUARD_PATHS_FILE, default
# ${XDG_CONFIG_HOME:-$HOME/.config}/seyag/section-write-guard-paths. A missing,
# unreadable, glob-less, or section-less file turns the hook off (exit 0 before
# python3 starts: the [ -r ] test forks nothing, and the config checks run grep).
# One path glob per line; # comments and blank lines are ignored; surrounding
# whitespace is trimmed; a leading ~/ (or bare ~) expands to $HOME, and a ~ glob
# is dropped when HOME is empty. A line `section: NAME` (NAME case-sensitive,
# trimmed) registers a protected H2 section name. A glob matches when
# fnmatch.fnmatchcase hits the tool's file_path made absolute (a relative path
# resolves against the event cwd) or its realpath.
#
# Protected H2 sections: headings matching `^ {0,3}##[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$`
# outside fenced code blocks (``` or ~~~) where the heading text equals NAME or
# starts with NAME followed by a space, tab, or "(". A section closes only at an
# unfenced line starting "## " or at another protected heading, so it holds at
# least what claude-role reads; H1, indented H2 and H3+ lines stay inside it.
# Trailing whitespace-only
# lines at the end of a section body are ignored so appending an unrelated
# section at EOF does not false-block. Creating a brand-new file with empty
# protected section stubs is allowed.
#
# Hint: SYG_SECTION_GUARD_HINT, when set and non-empty, is appended to the block
# message on its own line (for example naming the CLI add/done command).
#
# Block: exit 2 with a stderr message naming each violated section and change
# kind (added, removed, modified) and directing edits to the structured CLI's
# add/done verbs.
#
# FAIL-OPEN: no python3, unparsable JSON, a tool other than Edit, Write, or
# MultiEdit, no file_path, unreadable existing target file, or any python
# exception: exit 0. jq is not needed; the python module reads the payload.
#
# KNOWN GAPS (documented, not fixed):
#   - Bash writes (printf >>, sed -i, python scripts) do not go through Edit,
#     Write, or MultiEdit.
#   - fnmatch's * crosses / (so ~/docs/*.md matches files in nested folders).

set -uo pipefail

# Every early exit below runs the builtin drain first. The harness writes the
# payload down a pipe that this hook reads; a hook that exits without reading a
# payload larger than the pipe buffer makes the writer fail with SIGPIPE.
CFG=${SYG_SECTION_GUARD_PATHS_FILE:-${XDG_CONFIG_HOME:-${HOME:-}/.config}/seyag/section-write-guard-paths}
[ -r "$CFG" ] || { IFS= read -r -d '' _ || true; exit 0; }
grep -Evq '^[[:space:]]*(#|section:|$)' -- "$CFG" || { IFS= read -r -d '' _ || true; exit 0; }
grep -Eq '^[[:space:]]*section:[[:space:]]*[^[:space:]]' -- "$CFG" || { IFS= read -r -d '' _ || true; exit 0; }

command -v python3 >/dev/null 2>&1 || { IFS= read -r -d '' _ || true; exit 0; }
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LIB="$DIR/lib/section_write_guard.py"
[ -r "$LIB" ] || { IFS= read -r -d '' _ || true; exit 0; }

SYG_SECTION_GUARD_PATHS_FILE="$CFG" python3 "$LIB"
RC=$?
[ "$RC" = 2 ] && exit 2
exit 0
