#!/usr/bin/env bash
# PreToolUse hook (matcher: Edit|Write|MultiEdit). Inert (exit 0) until its paths
# file lists a glob. Blocks a write to a configured file that adds a clock stamp
# nobody read from the clock. Two rules:
#   1. placeholder: a stamp-shaped MM-DD HH:MM with an x or X in an hour, minute or
#      second digit (23:3x, 00:xx, 23:30:xx), anywhere in an added line of a matched file;
#   2. future: a line-leading stamp later than now plus 60 seconds.
#
# Config file: SYG_CLOCK_STAMP_PATHS_FILE, default
# ${XDG_CONFIG_HOME:-$HOME/.config}/seyag/clock-stamp-paths. A missing, unreadable
# or glob-less file turns the hook off (exit 0 before python starts: the [ -r ] test
# forks nothing, and the glob check runs one grep). One path glob per line;
# # comments and blank lines are ignored; surrounding whitespace is trimmed; a
# leading ~/ (or a bare ~) expands to $HOME, and a ~ glob is dropped when HOME is
# empty. A line `section: NAME` (NAME case-sensitive, trimmed) adds a section name
# instead of a glob, global to every glob. A line `glob-section: NAME` adds one to
# the nearest glob line above it (blank, comment and section: lines between them
# do not break that); with no glob above it, or an empty name, it is ignored. A
# glob matches when fnmatch.fnmatchcase hits the tool's file_path made absolute (a
# relative path resolves against the event cwd) or its realpath. fnmatch's * also
# matches / (so ~/notes/*.md matches files in nested folders).
#
# Stamp form: a date, MM-DD or YYYY-MM-DD, then one space or T, then HH:MM, an
# optional :SS with an optional .fraction, and an optional zone. The zone is Z (with
# either separator) or +-HH:MM. A +-HH:MM is kept after T, and after a space when the
# stamp has seconds (RFC 3339 style); it must be in the range -12:00 to +14:00. In
# any other case (a space with no seconds, or an out-of-range offset) it is not part
# of the stamp: it is trimmed off and the stamp ends at the minutes, or at the seconds.
# Hour, minute and second digits may be x or X (the placeholder rule; a placeholder
# seconds field is only ever a placeholder); a real stamp needs digit seconds 00-59.
# A future check needs real digits in the date and the time.
# Without a zone the stamp is local time (honouring TZ). Line-leading: after
# optional whitespace, optional markup (runs of "- ", "* ", "+ ", "> ", "#+ ", "**",
# "__", "_"), at most one leading word (\S+ then whitespace), then the stamp. An
# inline code span counts as one word. A task checkbox after the markup (`[ ]`,
# `[x]` or `[X]`) is never line-leading: its time is a schedule, not a log stamp.
# Any other stamp is mid-line: placeholder-checked, never future-checked. An
# impossible date or time (02-30, hour 24, minute 60) is not a stamp; an x-bearing
# time is a stamp only when some fill of its x digits is a valid time.
#
# Future rule: a YYYY- stamp uses its year. An MM-DD stamp takes whichever of last
# year, this year and next year puts it nearest to now, so a late-December stamp
# read in early January is past, and an early-January stamp read in late December
# is next year (ahead, so it blocks if it is more than the grace). A stamp whose
# instant cannot be computed is skipped; the other stamps are still judged.
#
# Multiset rule: only added lines are judged. The key of a stamp is (kind, stamp
# text as written), kind being placeholder or leading. Edit: keys in new_string
# minus keys in old_string, each occurrence judged inside its disk line (the text
# before and after the occurrence on that line wraps both); replace_all judges every
# occurrence, not only the first. An Edit or MultiEdit whose old_string is not in
# the text it applies to (a call the tool itself refuses) is judged on its new text
# alone, and the text does not change. MultiEdit: each edit is judged the same way,
# in order, against the text the earlier edits leave; an empty old_string on a
# missing or empty file creates the text as its new_string. Any blocking edit blocks
# the call. Write: keys in content minus keys in the file on disk (missing or
# unreadable = empty). For a key that survives, every line of the new text that
# carries it is judged, and any violation blocks; a carried-over copy of the same
# text is judged too.
#
# Section scope (future rule only): a glob with glob-section: lines uses exactly
# those names, any other glob the global section: names; `glob-section: *`, or no
# name at all, means the whole file. A file matched by several globs is judged
# whole if any of their scopes is the whole file, else in the union of the names.
# With the whole file the future rule applies anywhere in it; with names, a leading
# stamp is future-checked only when its section is one of them. The Bash hook's
# redirect-paths reads the globs only. The section is the text of the last "## "
# heading (up to three leading spaces, exactly two hashes, a closing hash run
# stripped; ### does not count, nor a heading inside a fenced block) above the
# stamp's line. A heading names section NAME when its text is NAME or starts with
# NAME followed by a space, a tab or "(" (so "## Handoff (rewritten 11-02)" is
# section Handoff, and "## Handoffs" is not). Write: in the new content. Edit and
# MultiEdit: a heading in the new text above the line wins; otherwise the last
# heading before that occurrence of old_string, in the text as earlier edits leave
# it. If no section can be found the stamp is judged. The placeholder rule ignores
# sections.
#
# Code exemption: before any scan, old and new text alike are blanked of inline code
# spans (a backtick run up to the next run of the same length, on one line; the span
# becomes letters, so it still counts as one word) and of fenced blocks (a ``` or
# ~~~ fence line through the matching closing fence within the text being scanned;
# an unclosed fence runs to the end of that text). A backtick fence line whose
# info string holds any backtick is an inline span, not a fence. An Edit or
# MultiEdit occurrence of old_string that sits inside a fenced block (in the text as
# earlier edits leave it) starts its new text inside that fence: the new text is code
# until a closing fence line within it.
# The disk file is read when a Write needs it for the subtraction, when an edit's
# non-empty old_string needs the disk-line and fence context, and for MultiEdit's
# running text (first the disk text, then what its earlier edits leave); the
# section scan is built only when a section lookup needs it.
#
# Near-future today (opt-in knob): with SYG_CLOCK_STAMP_NEAR_SECS set to an integer
# above 60, an added MID-LINE stamp dated today (local) whose time is more than 60
# and at most that many seconds ahead of now is blocked too ("future: today, N s
# ahead of now"); other days and same-day times further ahead pass, and an
# approximation marker after the date (`11-20 ~10:40`) still makes a stamp, judged as a
# mid-line one even at the start of a line (near-future-today only, never the
# any-distance future rule). Unset, empty, non-integer or 60 or less = off, and nothing
# above changes. Only this hook reads the knob; claude-role runs the same checker
# without it. The Bash twin is clock-stamp-bash-guard.sh.
#
# Probe hook: SYG_CLOCK_STAMP_NOW (integer epoch seconds) overrides "now". It exists
# for the probe, and a non-integer value falls back to the real clock.
#
# Hint: SYG_CLOCK_STAMP_HINT, when set and non-empty, is appended to the block
# message on its own line (a project names its own stamping tool there).
#
# Block: exit 2 with one message on stderr naming each stamp, its rule, the current
# local time (YYYY-MM-DD HH:MM:SS TZ) and "Read the time with `date`, or use a tool
# that stamps it.".
#
# FAIL-OPEN: no python3, unparsable JSON, a tool other than Edit, Write or
# MultiEdit, no file_path, or any python exception: exit 0. jq is not needed; the
# python module reads the payload.
#
# KNOWN GAPS (documented, not fixed):
#   - Bash writes (printf >>, sed -i) do not go through Edit or Write. claude-role's
#     own writes are judged too (its verbs run the checker before they write); other
#     Bash writes are judged only when clock-stamp-bash-guard.sh is armed (its
#     commands file lists a regex or `redirect-paths`) and matches the call.
#   - A guess that lands behind the real time passes; all four real misses were ahead.
#   - A time with no date (a bare 23:05) is not judged, here, in claude-role or in the
#     Bash hook, on purpose (TASK-445 AC2): schedules, durations and cron-like text
#     make the false-positive rate unbounded, and a bare time has no date to anchor
#     "today".
#   - One leading word is allowed, so a line that starts with a word and then a
#     scheduled date-time is future-checked: an over-block, escaped with a code span.
#   - fnmatch's * crosses /.
#   - A second stamp joined to the first by a hyphen (11-02 22:10-11-02 2x:30) is
#     not seen.
#   - With replace_all, occurrences sharing one disk line are each judged against
#     that line as it was before any of them was applied, and the line quoted in
#     a block message may never exist on disk.
#   - A ticked checkbox item's stamp (- [x] 11-04 09:00 did) is never
#     future-checked: the checkbox rule reads it as a schedule, and a completed
#     log entry escapes with it.

set -uo pipefail

# Every early exit below runs the builtin drain first. Claude Code writes the payload
# down a pipe that this hook reads; a hook that exits without reading a payload larger
# than the pipe buffer makes the writer fail with SIGPIPE.
CFG=${SYG_CLOCK_STAMP_PATHS_FILE:-${XDG_CONFIG_HOME:-${HOME:-}/.config}/seyag/clock-stamp-paths}
[ -r "$CFG" ] || { IFS= read -r -d '' _ || true; exit 0; }
grep -Evq '^[[:space:]]*(#|section:|glob-section:|$)' -- "$CFG" || { IFS= read -r -d '' _ || true; exit 0; }

command -v python3 >/dev/null 2>&1 || { IFS= read -r -d '' _ || true; exit 0; }
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LIB="$DIR/lib/clock_stamp.py"
[ -r "$LIB" ] || { IFS= read -r -d '' _ || true; exit 0; }

SYG_CLOCK_STAMP_PATHS_FILE="$CFG" python3 "$LIB" --edit-near
RC=$?
[ "$RC" = 2 ] && exit 2
exit 0
