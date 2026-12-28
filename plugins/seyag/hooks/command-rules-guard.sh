#!/usr/bin/env bash
# PreToolUse hook (matcher: Bash): ask or deny a command that matches a rule in
# the user's own command-rules file. Component `command-rules`;
# `SYG_DISABLE=command-rules` turns it off.
#
# WHY:
#   A harness with its own permission list enforces it; one without a list has
#   nothing. A pattern listed here is asked about (or denied) however the command
#   is spelled: behind sudo, bash -c, a $( ) substitution, a chain, a git -C, an
#   absolute path, a VAR=x prefix, xargs, or before an open quote.
#
# THE FILE (SYG_COMMAND_RULES_FILE; default ${XDG_CONFIG_HOME:-$HOME/.config}/seyag/command-rules):
#   One rule per line: `ask PATTERN` or `deny PATTERN`, optionally followed by
#   a reason. A reason starts at the first whitespace followed by `#`, so a
#   pattern cannot hold that; write `*` in its place. Blank lines and lines
#   starting with `#` are skipped. A bad line (first word not exactly ask or
#   deny, or no pattern) is named in a notice; the good lines still apply.
#   PATTERN: `*` matches any run of characters, newlines included; every other
#   character (`?` and `[` too) is literal. It must match the whole command form,
#   case-sensitively. Runs of whitespace count as one space, in the pattern and
#   in the command; Unicode spaces (a pasted no-break space) are whitespace here,
#   unlike in bash. Example, git only:
#     ask git stash pop* # a pop can conflict with work in progress
#     deny git push --force*
#   Each simple command is judged in two forms: its words with runners unwrapped,
#   redirections stripped and words[0] reduced to its basename, joined by spaces;
#   and, for git, the same with git's global options dropped, so
#   `git -C /x stash pop` meets `git stash pop*`.
#   Any deny match anywhere in the command wins over every ask. Otherwise the
#   first match wins: in command order, then file order.
#   A missing default file is silent. A set knob naming a missing or unreadable
#   file gets a notice and enforces nothing.
#
# THE VERDICT (judged by lib/checks/command-rules-guard.py):
#   deny: exit 2, plain text on stderr. Ask: a permission prompt
#   (permissionDecision "ask") on stdout, exit 0. The text names the matched rule,
#   FILE:LINE and the reason; it never echoes the command.
#   A config problem notice with no match is context only. It shows once per
#   session (and per subagent) for each distinct problem, with a marker under
#   ${XDG_STATE_HOME:-~/.local/state}/seyag/command-rules-guard; without a usable
#   session id or folder it shows every time. A notice on an ask or a deny always
#   shows.
#
# KNOWN BOUNDS:
#   - A command a script file runs is not seen; only the command text is judged.
#   - A variable or alias as the command word is not resolved.
#   - The rules file itself is not protected: a session that can write it can
#     change the rules.
#   - Matching is on the words with quotes removed, so arguments containing
#     spaces run together.
#   - git config keys are matched case-sensitively.
#   - A config problem notice is context, which agy does not show before a tool
#     call.
#   - The once-per-session marker is written before the harness shows the notice,
#     so a notice the harness drops does not come back in that session.
#   - An internal error in the check allows, with a notice; a check that cannot
#     start at all (no python3, a module that does not load) allows silently.
#   - A project's `.claude/settings.json` `env` block can point
#     SYG_COMMAND_RULES_FILE elsewhere or set SYG_DISABLE; the knob's user-only
#     scope covers `config.toml` files.
#
# FAIL-OPEN:
#   Malformed JSON, missing python3, or a check that cannot start -> exit 0 with
#   nothing on stdout or stderr. An internal error in the check -> exit 0 with a
#   notice on stdout (see KNOWN BOUNDS).
#
# Fixture check: run hooks/command-rules-guard.probe.sh after ANY edit.

set -uo pipefail

syg_drain_stdin() { IFS= read -r -d '' _ || true; }

RULES_KNOB="${SYG_COMMAND_RULES_FILE:-}"
CONFIG_HOME="${XDG_CONFIG_HOME:-}"
# ~ and Python's expanduser agree when HOME is unset; $HOME would not.
[ -n "$CONFIG_HOME" ] || CONFIG_HOME=~/.config
DEFAULT_RULES="$CONFIG_HOME/seyag/command-rules"

# Inert without a rules file: no python fork. A set knob always goes on to
# check(), so a missing file gets its notice.
if [ -z "$RULES_KNOB" ] && [ ! -e "$DEFAULT_RULES" ]; then
  syg_drain_stdin
  exit 0
fi
command -v python3 >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

# The rest is the check module's. python3 -I ignores PYTHONPYCACHEPREFIX, so
# run.sh hands the per-user cache prefix over as SYG_PY_CACHE_ARG; a direct run
# falls back to -B. The captured INPUT is re-fed on stdin.
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/command-rules-guard <<<"$INPUT"
