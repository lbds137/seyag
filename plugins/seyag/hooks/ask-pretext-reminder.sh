#!/bin/bash
# PostToolUse hook (matcher: AskUserQuestion, component: ask-pretext-reminder):
# advisory reminder after an AskUserQuestion when the assistant wrote text in
# the SAME message before the ask that reaches SYG_ASK_PRETEXT_MIN_CHARS
# (default 200; a non-integer value means 200) or carries a `!` command or a
# fenced code block.
#
# Why it matters: on some clients (observed on a phone client), text written in
# the same message before an AskUserQuestion is hidden behind the ask dialog, so
# the user may have answered without seeing it.
#
# Runtime facts (probed headless and interactive):
#   - At PreToolUse on AskUserQuestion, same-message text is not yet on disk.
#   - At PostToolUse on AskUserQuestion, the current message's text records and
#     its tool_use record ARE on disk, sharing `message.id`.
#   - Non-blocking PostToolUse stdout reaches Claude only through
#     `hookSpecificOutput.additionalContext` (same JSON shape as
#     pr-monitor-reminder.sh).
#
# TASK-438: the judge moved to lib/checks/ask-pretext-reminder.py; this wrapper
# keeps the invocation surface (run.sh ask-pretext-reminder) and the cheap bash
# fast paths, and the tail execs the check module through cli_runner — the
# same check() bundle mode runs in-process. Byte parity with the old inline
# python is pinned by ask-pretext-reminder.probe.sh, unchanged.
#
# Rules:
#   1. Find the payload's `tool_use_id` in the transcript tail (4 MB): the
#      main-lane assistant record whose content has a `tool_use` with that id,
#      and take that record's `message.id` (M).
#   2. Collect the `text` blocks of main-lane assistant records with
#      `message.id == M` that come BEFORE the `tool_use` record (same-message
#      pre-ask text).
#   3. Let N be their total character count. Fires when
#      `N >= SYG_ASK_PRETEXT_MIN_CHARS` (default 200; non-integer -> 200), OR
#      when the text contains a `!` command (`commands_in`) or a fenced code
#      block (`fenced_blocks`) via `lib/ask_detect.py`.
#   4. `tool_use_id` not found, transcript unreadable, or anything else odd ->
#      silent exit 0. No state is needed: PostToolUse fires once per ask by
#      construction.
#
# KNOWN BOUNDS:
#   - Runs at PostToolUse (after the user has answered), so it cannot stop the
#     ask dialog itself; it nudges the model to repeat needed items in its
#     closing reply.
#   - Assistant prose recorded in the transcript as a `thinking` block with an
#     empty `thinking` field and a signature (and no `text` block) is
#     unreadable to any transcript-reading hook (TASK-67).
#
# Fail-open everywhere: always exits 0; missing jq or python3, missing,
# unreadable or unparseable transcript, unknown tool_use_id, or any internal
# exception -> silent exit 0.
#
# Pinned by ask-pretext-reminder.probe.sh.

set -uo pipefail

command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

HOOKS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# Cheap bash fast path: nothing below needs python unless the module decides
# it does; the whole verdict is the module's now (the check emits the
# additionalContext JSON itself, byte-identical to the jq line it replaces).
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/ask-pretext-reminder <<<"$INPUT"
