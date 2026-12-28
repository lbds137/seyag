#!/usr/bin/env bash
# Stop and PreToolUse hook: a first-person admission of not having checked
# something ("I haven't checked …", "Not verified: …", "I'm not sure whether …")
# blocks, so the agent checks it and rewrites with the result. Stop: the
# second stop passes unjudged. PreToolUse: an identical retry passes, a
# reworded admission is judged again.
#
#   - Stop judges the turn's closing message; `stop_hook_active` lets the
#     second stop through.
#   - PreToolUse judges AskUserQuestion, SendMessage and PushNotification text;
#     each blocked sentence set is recorded per session under
#     ${XDG_STATE_HOME:-$HOME/.local/state}/seyag/unchecked-admission-gate/,
#     so an identical retry passes. No session_id or unwritable state passes.
#
# Fire status: PreToolUse firing on SendMessage has not been observed at runtime.
#
# What exempts a sentence (same sentence only): a named blocker before the
# admission or after its object (a blocker inside the object does not count), a
# condition word with no clause-joiner or punctuation before the admission
# ("if I haven't checked …"), or a past-tense resolution anywhere in the
# sentence ("now checked"). Code, blockquotes and quoted spans are not read.
# The regexes live in lib/unchecked_admission.py.
#
# Every external failure (no jq, no python3, unreadable transcript) exits 0.
# Pinned by unchecked-admission-gate.probe.sh.
#
# The seyag rules (rules/core.md) § "Don't present speculation as fact".

set -uo pipefail

INPUT=$(cat)

EVENT=$(jq -r '.hook_event_name // empty' <<<"$INPUT" 2>/dev/null) || exit 0
case "$EVENT" in
  Stop)
    ACTIVE=$(jq -r '.stop_hook_active // false' <<<"$INPUT" 2>/dev/null || echo "false")
    [ "$ACTIVE" = "true" ] && exit 0
    MODE=stop
    RETRY="The next stop passes; check before you stop again."
    ;;
  PreToolUse)
    MODE=pretool
    RETRY="An identical retry passes; a reworded admission is judged again."
    ;;
  *) exit 0 ;;
esac

HOOKS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

SENTENCE=$(python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/unchecked_admission.py" "$MODE" <<<"$INPUT" 2>/dev/null) || exit 0
[ -n "$SENTENCE" ] || exit 0

{
  cat << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
UNCHECKED ADMISSION — this text admits something was not checked
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
  printf '"%s"\n\n' "$SENTENCE"
  cat << 'MSG'
Check it now and rewrite with the result. Deleting the sentence without
checking is worse than leaving it.
If a real blocker stops you, name it in the same sentence.
MSG
  printf '%s\n' "$RETRY"
  cat << 'MSG'
(the seyag rules, rules/core.md § "Don't present speculation as fact")
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
} >&2
exit 2
