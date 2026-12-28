#!/usr/bin/env bash
# PreToolUse hook (matcher: AskUserQuestion, component: ask-pretext): block an
# AskUserQuestion that points to text outside the dialog, or that follows
# readable earlier-message `!` commands or fenced code blocks in the current
# turn that the ask itself does not carry.
#
# Why it matters: on some clients (observed on a phone client), assistant text
# written before an AskUserQuestion is hidden behind the ask dialog. If the ask
# says "run the command above" or follows an earlier message's `!` command or
# code block without carrying it inside the question or option text, the user
# cannot see what they are being asked about.
#
# Runtime facts (probed headless and interactive):
#   - At PreToolUse on AskUserQuestion, the transcript on disk holds NO record
#     of the current assistant message (its text block and tool_use are written
#     after the hook runs). Records from EARLIER messages of the turn are on
#     disk.
#   - At PostToolUse on AskUserQuestion, the current message's text records and
#     its tool_use record ARE on disk (covered by ask-pretext-reminder.sh).
#
# Judged fields (scanned one by one, never joined via lib/ask_detect.py):
#   each question's `question` and `header`, and each option's `label`,
#   `description` and `preview` (`ask_fields(inp, include_header=True)`).
#   `preview` is read by rules (a2) and (b), not by rule (a), because it often
#   holds quoted code whose comments say "see above".
#
# Rules:
#   (a) Pointer: any judged field except `preview` matching the calibrated
#       case-insensitive pointer regex blocks EVERY time (exit 2, stderr), with
#       no state. The phrases point at text before the ask. "below" is not one:
#       below a question the dialog shows its own options. "last message" counts
#       only as the author's own ("my last message", "see the last message"),
#       since an ask may be about somebody else's message.
#   (a2) Unsupported `!` shell-escape: when `SYG_HARNESS_SHELL_ESCAPE=0`, any
#       judged field carrying a `!` command handoff (`bang_handoffs_in`) blocks
#       EVERY time (exit 2, stderr), with no state, even when no transcript is
#       present. Unset or any other value keeps `!` supported (behavior
#       unchanged).
#   (b) Readable pre-ask code: tail-reads the transcript (4 MB), finds the
#       strict turn boundary (`is_genuine_user`; a "Stop hook feedback:" user
#       entry is not a boundary), skips sidechain records, and collects every
#       `text` block of main-lane assistant entries since the turn start.
#       Finds `!` commands (`commands_in`) and fenced code blocks
#       (`fenced_blocks`). A command inside an uncarried block is listed once,
#       under the block: one row per command line of it, else its first line.
#       A command is carried when its key appears as a
#       substring of some judged ask field after whitespace normalization
#       (runs collapsed to one space); a fenced block is carried when every one
#       of its content lines appears in some field. Any uncarried item blocks
#       ONCE per turn via
#       `${XDG_STATE_HOME:-$HOME/.local/state}/seyag/ask-pretext-guard/<session key>`,
#       storing `<turn-start record uuid, else its line hash>:<sha1 of sorted uncarried keys>`.
#       If the same line is already recorded, or the state file cannot be
#       written, rule (b) passes (never blocks without state, so retries cannot
#       loop). When (a) and (b) both apply, (a) wins and no (b) state is
#       written.
#
# What the (a) and pre-ask-code block messages say for a command the user needs:
# put the exact line in the question or an option and repeat it fenced in the
# closing message (ask-command-echo-check.sh holds the turn to that repeat); if
# the user must copy it before answering, end the turn with it fenced and no ask.
#
# KNOWN BOUNDS:
#   - Same-message pre-ask text is not yet on disk at PreToolUse and is
#     invisible to this guard; `ask-pretext-reminder.sh` covers it at
#     PostToolUse.
#   - Rule (b) treats all text of earlier messages in the turn as hidden. Text
#     written before an intervening tool call may have been on screen before the
#     ask, so this blocks more than it must, on purpose: the transcript does not
#     say what a client showed, and it blocks once.
#   - Assistant prose recorded in the transcript as a `thinking` block with an
#     empty `thinking` field and a signature (and no `text` block) is
#     unreadable to any transcript-reading hook (TASK-67).
#
# Fail-open everywhere: missing jq or python3, a missing, unreadable or
# unparseable transcript, or any internal exception -> rule (b) passes. Rule (a)
# needs only `tool_input`, so it still runs when the transcript is missing. If
# `tool_input` is unparseable, exit 0.
#
# Pinned by ask-pretext-guard.probe.sh.

set -uo pipefail

command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

# The judge, the state accounting and the block texts live in
# lib/checks/ask-pretext-guard.py's check(); this wrapper delegates the
# captured payload and exits with its rc. The same check() runs in-process in
# event-bundle mode (run.sh --event with runner: "python",
# lib/event_bundle.py).
HOOKS_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/ask-pretext-guard <<<"$INPUT"
