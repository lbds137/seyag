#!/bin/bash
# PreToolUse hook (matcher: Bash) — blocks a grep-family invocation whose
# pattern is a DOUBLE-quoted string containing a backslash-dollar that the
# shell will eat before any program sees it.
#
# The mechanism. Inside double quotes the shell reduces `\$` to a bare `$`, so
# `grep -rn "\$extends" path` reaches grep as the pattern `$extends` — the
# backslash the author typed is gone. What the bare `$` then MEANS is
# engine-dependent: engines that anchor a mid-pattern `$` (ugrep, ripgrep, GNU
# grep under `-E`/`-P`) match nothing and exit 1, and that empty result reads
# as a genuine absence; GNU grep's basic mode and plain `git grep` treat the
# same `$` as a literal and match by accident. So the form is either silently
# wrong or merely lucky depending on which `grep` a PATH resolves to, while
# the single-quoted `'\$extends'` is correct on every engine and mode.
# Measured on ugrep 7.8.4 and GNU grep 3.11; not claimed for engines beyond
# those two.
#
# Because the correction is the same one-character change in every engine, a
# block on a form that only works by an engine accident is intended behaviour
# rather than a false positive. Plain `grep` and plain `git grep` are therefore
# in scope alongside `-E`/`-P` and `rg`.
#
# Three independent checks must ALL match on the SAME command segment for a
# block:
#   (a) the segment is a grep-family invocation at command position — after
#       optional leading NAME=value assignments, the first word is `grep`,
#       `egrep`, `rg`, or `git grep`, where git's own global options
#       (`-C <dir>`, `--no-pager`, `-c k=v`) may sit between `git` and `grep`.
#       Only option-shaped tokens may, so an ordinary subcommand keeps
#       `git commit -m "grep …"` out of scope. A single opening group
#       character — the `(` of a subshell or the `{` of a brace group — is
#       stepped over before that first word is read, so a grep written as the
#       first command inside a group is still seen
#                                         (probe case 11 pins the non-grep
#                                          negative; cases 22, 23 pin the
#                                          option form, case 24 the subcommand;
#                                          cases 29, 30 pin the group openers)
#   (b) the segment carries no fixed-strings flag, combined short flags
#       included. The flag scan walks quoted runs the same way check (c) does,
#       so flag-shaped text inside a quoted PATTERN does not count as a flag
#                                         (probe cases 3, 4 pin the negative;
#                                          case 20 pins the quote scoping,
#                                          case 21 a real flag written after
#                                          the pattern)
#   (c) a double-quoted run contains a backslash-dollar that is NOT itself
#       preceded by a backslash, followed by an identifier character
#                                         (probe case 1 pins the positive)
#
# The lookbehind in (c) is what keeps the CORRECT three-backslash form
# `"\\\$extends"` silent — the shell reduces that to `\$extends`, which grep
# reads as a literal dollar (probe case 7). The quoted-run prefix in (c) walks
# quotes from the start of the segment, consuming COMPLETE runs of BOTH kinds —
# single-quoted and double-quoted, the latter with escaped pairs eaten as pairs
# — before it opens the run it tests. Walking is what stops a CLOSING double
# quote from being mistaken for an opening one, which would otherwise block
# `grep --include="*.ts" '\$extends' .` on the single-quoted pattern that
# follows a quoted flag value (probe case 16). Carrying the double-quoted
# alternative is what lets the walk get PAST an earlier double-quoted argument
# to reach the real pattern: without it, `--include="*.ts"` or a first `-e`
# pattern absorbs the only quote the scan can open, and the failing pattern
# after it is missed entirely (probe cases 18, 19). Laziness preserves both:
# at each `"` the engine first tries opening it as the pattern run, and only on
# failure backtracks to eat it as a complete run.
#
# Scope limits, by decision rather than by accident:
#   - Bare `"$ident"` with no backslash is OUT of scope. `grep "$PATTERN" f` is
#     the correct idiom for a variable pattern, and a hook sees command text
#     rather than the shell environment, so it cannot tell a defined variable
#     from a mistyped literal (probe case 12).
#   - The identifier class after the backslash-dollar is `[A-Za-z_{]`. The
#     brace is IN scope: once the shell has eaten the backslash, `"\${slug}"`
#     leaves a bare `$` that the same engines anchor exactly as they do in the
#     bare form, and brace-form template-literal searches are common in this
#     repo (probe case 25). A DIGIT is still OUT of scope — `"\$1"` is a
#     positional parameter far more often than a pattern.
#   - The `\b` after the program name in check (a) is a word boundary, so a
#     wrapper script named like `grep-secrets.sh` also reads as a grep
#     invocation. Not probed; it is harmless in the blocking direction only
#     when the rest of the shape also matches, and a wrapper invoked with a
#     double-quoted backslash-dollar pattern carries the same bug the hook
#     is named for.
#   - A backslash-dollar with nothing identifier-like after it is out of scope,
#     which leaves an intentional trailing anchor alone (probe cases 5, 6).
#
# Known limit: the segment split is textual. The heredoc instance of that is
# now HANDLED rather than merely stated — the shared stripper removes heredoc
# bodies before the split runs, so a body line that merely QUOTES the failing
# form is gone by the time segments exist (probe case 26), while a real grep
# after the terminator still blocks (probe case 27). What remains is a `|`,
# `;`, `&&`, or `&` INSIDE a quoted string on a SINGLE line, which still
# fragments the segment at a place the shell would not. In every shape the probe
# exercises, the cost of that is a MISS — probe case 15 is the nearest probed
# shape, where a chained non-grep segment is correctly left alone. A false
# BLOCK is also possible and is NOT probed: a fragment that happens to begin
# with a grep word, carries no `-F`, and contains the failing pattern shape
# will block even though the text was never a grep command
# (`echo "run: cat f | grep \"\$x\" later"` is such a fragment). TASK-885
# tracks that residue. It is a stated limit rather than a handled case;
# closing it needs real shell parsing, which this hook deliberately does not
# do.
#
# The three checks run in lib/checks/grep-escaped-dollar-guard.py since the
# TASK-438 event-bundle migration (the same check() runs there in bundle
# mode): the shared heredoc-body strip (lib/shell_quotes, previously this
# wrapper's only python spawn), the segment split, and the three `grep -P`
# checks translated to python re under re.ASCII. Fail-open on every internal
# error, as before — a broken gate must not block real work. The check
# module's docstring carries the pattern-level commentary the old wrapper
# held beside its regex definitions.
#
# Bypass when the double-quoted form is deliberate:
#
#   SYG_ALLOW_GREP_DOLLAR=1 <command>
#
# The older legacy name TZUROT_ALLOW_GREP_DOLLAR=1 is still accepted
# (the source project compatibility).
#
# Fixture check: run hooks/grep-escaped-dollar-guard.probe.sh after
# ANY edit to this hook.

set -uo pipefail

INPUT=$(cat)

TOOL_NAME=$(jq -r '.tool_name // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ "$TOOL_NAME" != "Bash" ] && exit 0

GUARD_CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ -z "$GUARD_CMD" ] && exit 0

# Anchored to an assignment position (start of string, or after whitespace,
# `;`, `&`, `|`) and followed by whitespace — a quote- or punctuation-adjacent
# mention of the literal cannot bypass. A prose mention with whitespace on both
# sides still can; flat-string matching cannot close that, only narrow it.
BYPASS_RE='(^|[[:space:];&|])(SYG|TZUROT)_ALLOW_GREP_DOLLAR=1[[:space:]]'
if [[ "$GUARD_CMD" =~ $BYPASS_RE ]]; then
  exit 0
fi

# Cheap bash-native gate before the python spawn (the old `<<` gate over the
# strip spawn, now gating the whole check): only a literal `\$` in the text
# can match the eaten check — the other two checks alone never block — so a
# command without the two-byte sequence has no verdict to change. The module
# re-checks everything (bundle mode runs no wrapper).
case "$GUARD_CMD" in
  *'\$'*) ;;
  *) exit 0 ;;
esac

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/grep-escaped-dollar-guard <<<"$INPUT"
