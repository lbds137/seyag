#!/usr/bin/env bash
# PreToolUse hook (matcher: Bash). Inert (exit 0) until its commands file holds a
# line. The Bash twin of clock-stamp-guard.sh: blocks a judged Bash call whose command
# text carries a clock stamp nobody read from the clock. Two rules:
#   1. placeholder: a stamp-shaped MM-DD HH:MM with an x or X in an hour, minute or
#      second digit (23:3x), anywhere in the command text;
#   2. near-future today: a stamp dated today (local) whose time is more than 60
#      seconds and at most SYG_CLOCK_STAMP_NEAR_SECS (default 10800) ahead of now.
#      Other days, and same-day times further ahead, pass.
#
# Commands file: SYG_CLOCK_STAMP_COMMANDS_FILE, default
# ${XDG_CONFIG_HOME:-$HOME/.config}/seyag/clock-stamp-commands. A missing, unreadable
# or line-less file turns the hook off (exit 0 before python starts). One Python
# regex per line (an invalid regex line is skipped); # comments and blank lines are
# ignored; surrounding whitespace is trimmed. A call is judged when any simple command
# of it matches a regex (re.search). Simple commands come from
# shell_quotes.simple_commands (boundaries: newline ; && || | |& & and command
# substitutions). A regex is matched against " ".join(argv) of one segment: the word
# VALUES with quotes removed, redirections dropped, heredoc bodies excluded, so a
# regex containing a quote character never matches. An unterminated quote (outside
# heredoc bodies and comments) judges the whole text. A line `redirect-paths`
# (literal) also judges a call that writes to a path the paths file lists
# (SYG_CLOCK_STAMP_PATHS_FILE and its default, as for clock-stamp-guard.sh): a >
# or >> redirect, tee, or sed -i.
#
# In a judged call every stamp in the WHOLE command text counts, line-leading or
# mid-line (there is no old text to subtract; heredoc bodies are included). Stamp
# form, x placeholders, impossible dates and inline code spans are those of
# clock-stamp-guard.sh (lib/clock_stamp.py is shared). An approximation marker
# between date and time (`11-20 ~10:40`, `11-20 ca. 10:40`) still makes a stamp.
# Only the near-future-today rule judges a real stamp here: a line-leading stamp
# gets no distance-free future check.
#
# Decision: a stamp inside an inline backtick span stays unjudged. In the shell an
# unescaped backtick span is a command, so a time in it is an argument such as
# `date -d "11-20 10:40"`, not a stamp being written; a literal one (single quotes, a
# quoted heredoc) is markdown code, quoted as an example, the same exemption the Edit
# hook has. `$(...)` has no markdown reading and stays judged as text.
#
# A time with no date (a bare 23:25) is NOT judged here, in claude-role or in the Edit
# hook (decision, TASK-445 AC2): schedules, durations and cron-like text ("resets
# 01:00", "at 06:30") make the false-positive rate unbounded, and a bare time has no
# date to anchor "today".
#
# Probe hook: SYG_CLOCK_STAMP_NOW (integer epoch seconds) overrides "now".
# Hint: SYG_CLOCK_STAMP_HINT, when set and non-empty, is appended to the message.
# Block: exit 2 with one message on stderr, as clock-stamp-guard.sh.
#
# FAIL-OPEN: no python3, unparsable JSON, a tool other than Bash, or any python
# exception: exit 0.
#
# KNOWN GAPS (documented, not fixed):
#   - A stamp written by a command that no regex matches, or from a file the command
#     reads (`--file notes.md`), is not seen.
#   - A guess that lands behind the real time passes.
#   - `$(...)` is judged as text.
#   - A stamp written only inside backticks is not seen (the decision above).

set -uo pipefail

# Every early exit below runs the builtin drain first (see clock-stamp-guard.sh).
CFG=${SYG_CLOCK_STAMP_COMMANDS_FILE:-${XDG_CONFIG_HOME:-${HOME:-}/.config}/seyag/clock-stamp-commands}
[ -r "$CFG" ] || { IFS= read -r -d '' _ || true; exit 0; }
grep -Evq '^[[:space:]]*(#|$)' -- "$CFG" || { IFS= read -r -d '' _ || true; exit 0; }

command -v python3 >/dev/null 2>&1 || { IFS= read -r -d '' _ || true; exit 0; }
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LIB="$DIR/lib/clock_stamp_bash.py"
[ -r "$LIB" ] || { IFS= read -r -d '' _ || true; exit 0; }

PATHS=${SYG_CLOCK_STAMP_PATHS_FILE:-${XDG_CONFIG_HOME:-${HOME:-}/.config}/seyag/clock-stamp-paths}
SYG_CLOCK_STAMP_COMMANDS_FILE="$CFG" SYG_CLOCK_STAMP_PATHS_FILE="$PATHS" python3 "$LIB"
RC=$?
[ "$RC" = 2 ] && exit 2
exit 0
