#!/usr/bin/env bash
# PreToolUse hook (matcher: AskUserQuestion, component: ask-quiet-hours): hold a
# non-urgent AskUserQuestion inside the nightly quiet window, so an unattended
# session cannot put a question in front of the owner at night.
#
# WHY:
#   The owner-approved nightly window (00:00-08:00 local by policy) is quiet
#   time. A blocking question at 02:00 wakes the owner's phone or stalls the session
#   until morning. Inside the window the hook denies the ask and tells the
#   session to write the question down, carry on, and end the turn with a
#   closing line saying so — the Stop gate (blocking-question-channel-check)
#   accepts exactly that closing while the window holds.
#
# THE WINDOW (SYG_ASK_QUIET_WINDOW, "HH:MM-HH:MM" in the machine's LOCAL clock):
#   Unset or empty = the feature is OFF (this wrapper exits before any python
#   fork). A start after the end crosses midnight. A malformed value (wrong
#   shape, out-of-range field, or start == end — a zero-length window would be
#   all-or-nothing) stays off and notices ONCE per session, under
#   ${XDG_STATE_HOME:-$HOME/.local/state}/seyag/ask-quiet-hours/. Parse and
#   membership live in hooks/lib/quiet_window.py; `SYG_ASK_QUIET_NOW` ("HH:MM")
#   overrides the membership clock for probes ONLY (malformed falls back to the
#   real clock; the owner-presence recency check always uses real time).
#
# ESCAPES (judged by lib/checks/ask-quiet-hours.py):
#   - Urgent: `metadata {"source": "urgent: <why>"}` on the ask — a non-empty
#     reason passes; bare `urgent` denies again, naming the missing reason.
#   - Owner present: an owner prompt, an owner mid-turn enqueue, or an ask
#     answer within `SYG_ASK_QUIET_OWNER_ACTIVE_MIN` minutes (default 30; `0`
#     disables the bypass) in the transcript tail (last 4 MB) passes.
#
# KNOWN BOUNDS:
#   - The once-per-session malformed notice is written before the harness shows
#     it, so a notice the harness drops does not come back in that session.
#   - An unmarked scheduled prompt in the transcript reads as an owner prompt
#     (lenient direction: an ask that should have been held goes through).
#   - The window compares LOCAL wall time; transcript timestamps are UTC ISO.
#
# FAIL-OPEN:
#   No python3, malformed JSON, an unreadable transcript, or any internal
#   error -> exit 0, silent allow. A deny is exit 2 with the text on stderr
#   (the run.sh event-mode merge turns that into the block text).
#
# Fixture check: run hooks/ask-quiet-hours.probe.sh after ANY edit.

set -uo pipefail

# Cheap inert path: no window configured, no python fork.
if [ -z "${SYG_ASK_QUIET_WINDOW:-}" ]; then
  syg_drain_stdin() { IFS= read -r -d '' _ || true; }
  syg_drain_stdin
  exit 0
fi
command -v python3 >/dev/null 2>&1 || exit 0

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

# The judge, the once-per-session notice state and the block text live in
# lib/checks/ask-quiet-hours.py's check(); this wrapper delegates the captured
# payload and exits with its rc. The same check() runs in-process in
# event-bundle mode (run.sh --event with runner: "python", lib/event_bundle.py).
HOOKS_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/ask-quiet-hours <<<"$INPUT"
