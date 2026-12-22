#!/bin/bash
# Fixture check for queued-message-receipt.sh — run after ANY edit to the hook.
#
# The hook decides from two inputs: a transcript JSONL tail and a per-session
# state file holding the highest delivery (`dequeue`/`remove`) timestamp
# already reported. So each case here builds a fixture transcript, points a
# crafted UserPromptSubmit envelope at it, and asserts BOTH the banner
# (fire/silent) and — where it is the actual subject — the state file's
# contents afterwards.
#
# Session ids are unique per case so the state files cannot collide; they are
# removed on exit along with the fixture directory.
#
# The hook never exits nonzero, so exit code alone cannot distinguish fire from
# silent — every assertion checks stdout too.
#
# Usage: hooks/queued-message-receipt.probe.sh   (from repo root)

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/queued-message-receipt.sh"

command -v jq >/dev/null 2>&1 || {
    echo "FATAL: jq is required — the hook parses its stdin envelope with it" >&2
    exit 1
}

TMPDIR_PROBE=$(mktemp -d)
STATE_DIR="/tmp/claude-$(id -u)"
export SYG_STATE_DIR="$STATE_DIR"
SESSION_PREFIX="probe-queued-$$"

cleanup() {
    rm -rf "$TMPDIR_PROBE"
    rm -f "$STATE_DIR/queued-receipt-state-$SESSION_PREFIX"-* 2>/dev/null
    rm -f "$STATE_DIR/queued-receipt-state-.._.._$SESSION_PREFIX-traversal" 2>/dev/null
}
trap cleanup EXIT

fail=0
OUT=""
RC=0

state_file() { # $1 = session suffix
    printf '%s/queued-receipt-state-%s-%s' "$STATE_DIR" "$SESSION_PREFIX" "$1"
}

# One transcript line for an enqueue. $1 = timestamp, $2 = content.
enqueue_line() {
    jq -nc --arg ts "$1" --arg c "$2" \
        '{type: "queue-operation", operation: "enqueue", timestamp: $ts, content: $c}'
}

# A queue-operation dequeue (FIFO head delivery).
dequeue_line() {
    jq -nc --arg ts "$1" '{type: "queue-operation", operation: "dequeue", timestamp: $ts}'
}

# A queue-operation remove (carries content and delivery reason).
# $1 = timestamp, $2 = content, $3 = optional reason (default: absorbed_mid_turn).
remove_line() {
    jq -nc --arg ts "$1" --arg c "$2" --arg r "${3:-absorbed_mid_turn}" \
        '{type: "queue-operation", operation: "remove", timestamp: $ts, content: $c, reason: $r}'
}

# A queue-operation popAll (user pull-back/cancel to editor, not delivery).
popall_line() {
    jq -nc --arg ts "$1" '{type: "queue-operation", operation: "popAll", timestamp: $ts}'
}

# A content-less enqueue (no .content field; still occupies a FIFO slot).
enqueue_empty_line() {
    jq -nc --arg ts "$1" '{type: "queue-operation", operation: "enqueue", timestamp: $ts}'
}

# Run the hook. $1 = session suffix, $2 = transcript path ("" omits the field),
# $3 = the stdin prompt (defaults to something no fixture's content matches —
# the hook excludes any delivery equal to the current prompt, so a case that
# wants that exclusion passes $3 explicitly).
run_hook() {
    local session="$SESSION_PREFIX-$1" json prompt="${3:-next message}"
    if [ -z "$2" ]; then
        json=$(jq -nc --arg s "$session" --arg p "$prompt" \
            '{prompt: $p, session_id: $s}')
    else
        json=$(jq -nc --arg s "$session" --arg t "$2" --arg p "$prompt" \
            '{prompt: $p, session_id: $s, transcript_path: $t}')
    fi
    OUT=$(printf '%s' "$json" | "$HOOK" 2>/dev/null)
    RC=$?
}

assert_silent() { # $1 = label
    if [ "$RC" != 0 ] || [ -n "${OUT//[[:space:]]/}" ]; then
        echo "FAIL [exit=$RC want=0 | output=$([ -n "${OUT//[[:space:]]/}" ] && echo present || echo empty) want=empty]: $1"
        [ -n "$OUT" ] && printf '     got: %s\n' "$OUT"
        fail=1
    else
        echo "ok   [exit=$RC | silent]: $1"
    fi
}

assert_fires() { # $1 = label, rest = substrings that must appear
    local label="$1"
    shift
    local missing=""
    if ! grep -q 'MID-TURN MESSAGES' <<<"$OUT"; then
        missing="banner"
    fi
    local needle
    for needle in "$@"; do
        grep -qF -- "$needle" <<<"$OUT" || missing="$missing [$needle]"
    done
    if [ "$RC" != 0 ] || [ -n "$missing" ]; then
        echo "FAIL [exit=$RC want=0 | missing:$missing]: $label"
        printf '     got: %s\n' "$OUT"
        fail=1
    else
        echo "ok   [exit=$RC | fired]: $label"
    fi
}

assert_absent() { # $1 = label, $2 = substring that must NOT appear
    if grep -qF -- "$2" <<<"$OUT"; then
        echo "FAIL [unexpected substring '$2']: $1"
        printf '     got: %s\n' "$OUT"
        fail=1
    else
        echo "ok   [absent '$2']: $1"
    fi
}

assert_state() { # $1 = label, $2 = session suffix, $3 = expected contents
    local path got
    path=$(state_file "$2")
    if [ ! -f "$path" ]; then
        echo "FAIL [state file missing: $path]: $1"
        fail=1
        return
    fi
    got=$(head -n 1 "$path")
    if [ "$got" != "$3" ]; then
        echo "FAIL [state='$got' want='$3']: $1"
        fail=1
    else
        echo "ok   [state=$got]: $1"
    fi
}

OLD_TS='2026-01-01T00:00:00.000Z'

# --- 1. Fresh session baselines silently -----------------------------------

T1="$TMPDIR_PROBE/case1.jsonl"
{
    enqueue_line '2026-08-01T10:00:00.000Z' 'first queued message'
    dequeue_line '2026-08-01T10:00:01.000Z'
    enqueue_line '2026-08-01T11:00:00.000Z' 'second queued message'
    dequeue_line '2026-08-01T11:00:01.000Z'
} >"$T1"

run_hook 1 "$T1"
assert_silent "fresh session with 2 delivered enqueues stays silent (baseline run)"
assert_state "baseline run records the max delivery timestamp" 1 '2026-08-01T11:00:01.000Z'

# --- 2. Same session, transcript unchanged ----------------------------------

run_hook 1 "$T1"
assert_silent "unchanged transcript on a baselined session stays silent"

# --- 3. Same session, a NEWER delivered enqueue arrives ---------------------

{
    enqueue_line '2026-08-01T12:00:00.000Z' 'can you answer the webhook question first'
    dequeue_line '2026-08-01T12:00:01.000Z'
} >>"$T1"

run_hook 1 "$T1"
assert_fires "newer delivered enqueue fires the banner" \
    'MID-TURN MESSAGES: 1' \
    'can you answer the webhook question first'
assert_state "state advances to the new max delivery timestamp" 1 '2026-08-01T12:00:01.000Z'

# --- 4. Five new delivered enqueues → 3 excerpts + "and 2 more" -------------

T4="$TMPDIR_PROBE/case4.jsonl"
{
    enqueue_line '2026-08-02T10:00:00.000Z' 'message one'
    enqueue_line '2026-08-02T10:00:01.000Z' 'message two'
    enqueue_line '2026-08-02T10:00:02.000Z' 'message three'
    enqueue_line '2026-08-02T10:00:03.000Z' 'message four'
    enqueue_line '2026-08-02T10:00:04.000Z' 'message five'
    dequeue_line '2026-08-02T10:00:10.000Z'
    dequeue_line '2026-08-02T10:00:11.000Z'
    dequeue_line '2026-08-02T10:00:12.000Z'
    dequeue_line '2026-08-02T10:00:13.000Z'
    dequeue_line '2026-08-02T10:00:14.000Z'
} >"$T4"
printf '%s\n' "$OLD_TS" >"$(state_file 4)"

run_hook 4 "$T4"
assert_fires "five new delivered enqueues: count, first three excerpts, overflow line" \
    'MID-TURN MESSAGES: 5' \
    'message one' 'message two' 'message three' \
    '…and 2 more'
assert_absent "the fourth message is not excerpted" 'message four'

# --- 5. Transcript with no queue-operations ---------------------------------

T5="$TMPDIR_PROBE/case5.jsonl"
{
    jq -nc '{type: "user", message: {role: "user", content: "hello"}}'
    jq -nc '{type: "assistant", message: {role: "assistant", content: "hi"}}'
} >"$T5"
printf '%s\n' "$OLD_TS" >"$(state_file 5)"

run_hook 5 "$T5"
assert_silent "transcript with no queue-operations stays silent"
assert_state "state is left untouched when there is nothing to report" 5 "$OLD_TS"

# --- 6/7. Missing and nonexistent transcript --------------------------------

run_hook 6 ""
assert_silent "missing transcript_path exits silently"

run_hook 7 "$TMPDIR_PROBE/does-not-exist.jsonl"
assert_silent "nonexistent transcript path exits silently"

# --- 8. Truncated first line (the `tail -c` byte cut) -----------------------

T8="$TMPDIR_PROBE/case8.jsonl"
{
    printf '%s\n' 'ration":"enqueue","timestamp":"2026-08-03T09:00:00.000Z","content":"half a line"}'
    enqueue_line '2026-08-03T10:00:00.000Z' 'survived the byte cut'
    dequeue_line '2026-08-03T10:00:00.500Z'
    enqueue_line '2026-08-03T10:00:01.000Z' 'and so did this one'
    dequeue_line '2026-08-03T10:00:01.500Z'
} >"$T8"
printf '%s\n' "$OLD_TS" >"$(state_file 8)"

run_hook 8 "$T8"
assert_fires "truncated leading line is skipped, valid delivered enqueues still counted" \
    'MID-TURN MESSAGES: 2' \
    'survived the byte cut' 'and so did this one'

# --- 9. Content longer than 80 characters -----------------------------------

LONG='0123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789 TAIL_MARKER'
T9="$TMPDIR_PROBE/case9.jsonl"
{
    enqueue_line '2026-08-04T10:00:00.000Z' "$LONG"
    dequeue_line '2026-08-04T10:00:01.000Z'
} >"$T9"
printf '%s\n' "$OLD_TS" >"$(state_file 9)"

run_hook 9 "$T9"
assert_fires "over-long content is excerpted with an ellipsis" \
    'MID-TURN MESSAGES: 1' \
    '01234567890123456789012345678901234567890123456789012345678901234567890123456789…'
assert_absent "the excerpt drops everything past the 80-char ceiling" 'TAIL_MARKER'

# --- 10. Orphan dequeues with no prior enqueue ------------------------------

T10="$TMPDIR_PROBE/case10.jsonl"
{
    dequeue_line '2026-08-05T10:00:00.000Z'
    dequeue_line '2026-08-05T10:00:01.000Z'
} >"$T10"
printf '%s\n' "$OLD_TS" >"$(state_file 10)"

run_hook 10 "$T10"
assert_silent "orphan dequeue operations are ignored"
assert_state "orphan dequeues leave state untouched" 10 "$OLD_TS"

# --- 11. Monitor task-notifications are not user messages -------------------
#
# The dominant real-world shape: 57 of 62 queued items in a measured window were
# `<task-notification>` blocks. They carry a string .content like a user
# message does, so only the prefix separates them.

T11="$TMPDIR_PROBE/case11.jsonl"
{
    enqueue_line '2026-08-06T10:00:00.000Z' '<task-notification>
<task-id>abc123</task-id>
<summary>Monitor event: CI checks on PR #1892</summary>
</task-notification>'
    dequeue_line '2026-08-06T10:00:00.100Z'
    enqueue_line '2026-08-06T10:00:01.000Z' '<task-notification>
<task-id>def456</task-id>
</task-notification>'
    dequeue_line '2026-08-06T10:00:01.100Z'
    enqueue_line '2026-08-06T10:00:02.000Z' 'REAL_USER_ASK did you see my earlier question'
    dequeue_line '2026-08-06T10:00:02.100Z'
    enqueue_line '2026-08-06T10:00:03.000Z' '<task-notification>
<task-id>ghi789</task-id>
</task-notification>'
    dequeue_line '2026-08-06T10:00:03.100Z'
} >"$T11"
printf '%s\n' "$OLD_TS" >"$(state_file 11)"

run_hook 11 "$T11"
assert_fires "three task-notifications + one real message: only the real one counts" \
    'MID-TURN MESSAGES: 1' \
    'REAL_USER_ASK did you see my earlier question'
assert_absent "no task-notification markup reaches the banner" 'task-notification'
assert_absent "no Monitor task id reaches the banner" 'abc123'
assert_state "skipped task-notifications still advance the state" 11 '2026-08-06T10:00:03.100Z'

# --- 12. Slash commands need no receipt -------------------------------------

T12="$TMPDIR_PROBE/case12.jsonl"
{
    enqueue_line '2026-08-07T10:00:00.000Z' '/compact'
    dequeue_line '2026-08-07T10:00:00.100Z'
    enqueue_line '2026-08-07T10:00:01.000Z' 'SLASH_SIBLING a genuine ask'
    dequeue_line '2026-08-07T10:00:01.100Z'
} >"$T12"
printf '%s\n' "$OLD_TS" >"$(state_file 12)"

run_hook 12 "$T12"
assert_fires "a slash command alongside a real message: only the real one counts" \
    'MID-TURN MESSAGES: 1' \
    'SLASH_SIBLING a genuine ask'
assert_absent "the slash command is not excerpted" '/compact'

# --- 13. The message being submitted right now ------------------------------
#
# An ordinary, non-mid-turn message is ALSO written as an enqueue + dequeue, so
# whenever that delivery lands before the hook runs the current message would
# otherwise report itself. It is excluded by content — but it must still
# advance the state, or it would be re-evaluated on every subsequent message
# forever.

CURRENT='this is the message I am submitting right now'
T13="$TMPDIR_PROBE/case13.jsonl"
{
    enqueue_line '2026-08-08T10:00:00.000Z' "$CURRENT"
    dequeue_line '2026-08-08T10:00:00.013Z'
} >"$T13"
printf '%s\n' "$OLD_TS" >"$(state_file 13)"

run_hook 13 "$T13" "$CURRENT"
assert_silent "a delivered message equal to the current prompt does not report itself"
assert_state "the current message still advances the state" 13 '2026-08-08T10:00:00.013Z'

# The same content with surrounding whitespace on ONE side only — both sides are
# trimmed by the same expression, so it must still match.
T13B="$TMPDIR_PROBE/case13b.jsonl"
{
    enqueue_line '2026-08-08T11:00:00.000Z' "  $CURRENT  "
    dequeue_line '2026-08-08T11:00:00.013Z'
} >"$T13B"
printf '%s\n' "$OLD_TS" >"$(state_file 14)"

run_hook 14 "$T13B" "$CURRENT"
assert_silent "prompt matching is whitespace-insensitive on both sides"

# A cross-session message relayed by another session carries a hop-chain="…"
# attribute in its ENQUEUE, but the prompt the hook receives doesn't have it.
# Captured live 2026-09-25: the enqueue opened with
# `from="…" hop-chain="c2abd56e9d98b2feadf64e46" from-name=…`, the delivered
# prompt had no hop-chain, so the current message reported itself.
XS_HEAD='<cross-session-message from="uds:/run/user/1000/cc-socks/4036067.sock"'
XS_TAIL='from-name="Docs helper" from-mode="prompting">
Got it: from now on I will open terminals with konsole --new-tab.
</cross-session-message>'
XS_PROMPT="$XS_HEAD $XS_TAIL"
XS_ENQUEUED="$XS_HEAD hop-chain=\"c2abd56e9d98b2feadf64e46\" $XS_TAIL"
T13C="$TMPDIR_PROBE/case13c.jsonl"
{
    enqueue_line '2026-08-08T12:00:00.000Z' "$XS_ENQUEUED"
    dequeue_line '2026-08-08T12:00:00.013Z'
} >"$T13C"
printf '%s\n' "$OLD_TS" >"$(state_file 14c)"

run_hook 14c "$T13C" "$XS_PROMPT"
assert_silent "a cross-session message's hop-chain attribute does not defeat the prompt match"
assert_state "the hop-chain message still advances the state" 14c '2026-08-08T12:00:00.013Z'

# Dropping the attribute must not over-match: a DIFFERENT cross-session message
# queued before the current one still reports, and only it.
XS_OTHER="$XS_HEAD hop-chain=\"c2abd56e9d98b2feadf64e46\" from-name=\"Docs helper\" from-mode=\"prompting\">
A second, genuinely mid-turn message.
</cross-session-message>"
T13D="$TMPDIR_PROBE/case13d.jsonl"
{
    enqueue_line '2026-08-08T12:00:00.000Z' "$XS_OTHER"
    dequeue_line '2026-08-08T12:00:00.500Z'
    enqueue_line '2026-08-08T12:00:01.000Z' "$XS_ENQUEUED"
    dequeue_line '2026-08-08T12:00:01.500Z'
} >"$T13D"
printf '%s\n' "$OLD_TS" >"$(state_file 14d)"

run_hook 14d "$T13D" "$XS_PROMPT"
assert_fires "a different cross-session message still reports" 'MID-TURN MESSAGES: 1 user'

# --- 15. Path-traversal-shaped session id is sanitized ----------------------
#
# The session id reaches a filesystem path; anything outside [A-Za-z0-9._-]
# folds to `_`, so a traversal-shaped id lands as a plain filename INSIDE
# STATE_DIR rather than escaping it. Pins the sanitization as a tested
# property instead of a correct-by-inspection one.

T15="$TMPDIR_PROBE/case15.jsonl"
{
    enqueue_line '2026-08-09T10:00:00.000Z' 'traversal fixture message'
    dequeue_line '2026-08-09T10:00:01.000Z'
} >"$T15"

EVIL_SESSION="../../$SESSION_PREFIX-traversal"
SAFE_NAME="queued-receipt-state-.._.._$SESSION_PREFIX-traversal"
json=$(jq -nc --arg s "$EVIL_SESSION" --arg t "$T15" --arg p 'next message' \
    '{prompt: $p, session_id: $s, transcript_path: $t}')
OUT=$(printf '%s' "$json" | "$HOOK" 2>/dev/null)
RC=$?
assert_silent "a traversal-shaped session id baselines silently"
if [ -f "$STATE_DIR/$SAFE_NAME" ]; then
    echo "ok   [state at sanitized path]: traversal id folds to a filename inside STATE_DIR"
else
    echo "FAIL [no state file at $STATE_DIR/$SAFE_NAME]: traversal id escaped or was dropped"
    fail=1
fi

# --- 16. A VERBATIM captured production transcript line + real-schema remove --
#
# Every other fixture is synthetic JSON this probe authored itself, so a real
# schema drift (a renamed field, a shape change) would sail past them. The
# enqueue line was captured verbatim from a live session transcript
# (Claude-Code-generated task-notification content — no user text), paired here
# with a real-schema `remove` line carrying sessionId, commandUuid, deliveryId,
# and reason. If Claude Code changes the queue-operation shape, this case is
# the one that goes red.

T16="$TMPDIR_PROBE/case16.jsonl"
cat >"$T16" <<'REALLINE'
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-08-01T17:44:16.516Z","sessionId":"0f1e2d3c-4b5a-4000-8000-abcdef012345","content":"<task-notification>\n<task-id>btdowilck</task-id>\n<summary>Monitor event: \"CI checks on PR #1892 (code-span discriminator family)\"</summary>"}
{"type":"queue-operation","operation":"remove","timestamp":"2026-08-01T17:44:17.002Z","sessionId":"0f1e2d3c-4b5a-4000-8000-abcdef012345","commandUuid":"11111111-2222-4333-8444-555555555555","deliveryId":"aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee","reason":"absorbed_mid_turn","content":"<task-notification>\n<task-id>btdowilck</task-id>\n<summary>Monitor event: \"CI checks on PR #1892 (code-span discriminator family)\"</summary>"}
REALLINE
printf '%s\n' "$OLD_TS" >"$(state_file 16)"

run_hook 16 "$T16"
assert_silent "a verbatim real transcript enqueue + remove parses and classifies (task-notification → skip)"
assert_state "the real delivery timestamp advances the state (schema fields all read)" 16 '2026-08-01T17:44:17.002Z'

# --- 17. Undelivered user message stays silent when peer remove fires --------
#
# User message M1 (>80 chars with END_OF_ASK tail marker) is still queued (not
# yet dequeued) when a peer message P1 is enqueued and immediately absorbed via
# `remove` (reason: absorbed_mid_turn), triggering UserPromptSubmit with
# prompt=P1. M1 MUST NOT leak a truncated excerpt while still pending, and
# state MUST NOT advance past M1's future dequeue. Once M1 is later dequeued,
# the next unrelated prompt reports ONLY M1 with its 80-char excerpt.

M1_LONG='PENDING_USER_M1 please check the deployment logs and verify every rollout metric across regions END_OF_ASK'
PEER_P1_HEAD='<cross-session-message from="uds:/run/user/1000/cc-socks/999001.sock"'
PEER_P1_TAIL='from-name="Peer worker" from-mode="prompting">
Build finished cleanly.
</cross-session-message>'
PEER_P1="$PEER_P1_HEAD $PEER_P1_TAIL"
PEER_P1_ENQUEUED="$PEER_P1_HEAD hop-chain=\"a1b2c3d4e5f6a1b2c3d4e5f6\" $PEER_P1_TAIL"
T17="$TMPDIR_PROBE/case17.jsonl"
{
    enqueue_line '2026-08-10T10:00:00.000Z' "$M1_LONG"
    enqueue_line '2026-08-10T10:00:01.000Z' "$PEER_P1_ENQUEUED"
    remove_line '2026-08-10T10:00:02.000Z' "$PEER_P1" 'absorbed_mid_turn'
} >"$T17"
printf '%s\n' "$OLD_TS" >"$(state_file 17)"

run_hook 17 "$T17" "$PEER_P1"
assert_silent "Case 17a: undelivered user M1 stays silent when absorbed peer P1 triggers hook"
assert_state "Case 17a: state records P1 delivery ts (before M1 future dequeue)" 17 '2026-08-10T10:00:02.000Z'

dequeue_line '2026-08-10T10:00:05.000Z' >>"$T17"
run_hook 17 "$T17" 'unrelated follow-up prompt'
assert_fires "Case 17b: once M1 is dequeued, next prompt reports M1 with 80-char excerpt" \
    'MID-TURN MESSAGES: 1' \
    'PENDING_USER_M1 please check the deployment logs and verify every rollout metric…'
assert_absent "Case 17b: excerpt drops tail marker past 80-char ceiling" 'END_OF_ASK'
assert_absent "Case 17b: previously absorbed peer P1 is not re-reported" 'Build finished cleanly.'
assert_state "Case 17b: state advances to M1 dequeue timestamp" 17 '2026-08-10T10:00:05.000Z'

# --- 18. Peer inject before remove flushes stays silent, state unchanged ----

PEER_P2='<cross-session-message from="uds:/run/user/1000/cc-socks/999002.sock" from-name="Peer worker" from-mode="prompting">
Sync check ready.
</cross-session-message>'
T18="$TMPDIR_PROBE/case18.jsonl"
{
    enqueue_line '2026-08-11T10:00:00.000Z' 'UNDELIVERED_USER_MSG hold until dequeued'
    enqueue_line '2026-08-11T10:00:01.000Z' "$PEER_P2"
} >"$T18"
printf '%s\n' "$OLD_TS" >"$(state_file 18)"

run_hook 18 "$T18" "$PEER_P2"
assert_silent "Case 18: peer inject before remove flushes stays silent"
assert_state "Case 18: state stays unchanged when nothing has been delivered yet" 18 "$OLD_TS"

# --- 19. Out-of-order remove delivers M2 while M1 stays pending -------------

T19="$TMPDIR_PROBE/case19.jsonl"
{
    enqueue_line '2026-08-12T10:00:00.000Z' 'OUT_OF_ORDER_M1 stays queued first'
    enqueue_line '2026-08-12T10:00:01.000Z' 'OUT_OF_ORDER_M2 delivered early via remove'
    remove_line '2026-08-12T10:00:02.000Z' 'OUT_OF_ORDER_M2 delivered early via remove' 'delivered_to_agent'
} >"$T19"
printf '%s\n' "$OLD_TS" >"$(state_file 19)"

run_hook 19 "$T19" 'unrelated prompt one'
assert_fires "Case 19a: out-of-order remove delivers ONLY M2 while M1 stays pending" \
    'MID-TURN MESSAGES: 1' \
    'OUT_OF_ORDER_M2 delivered early via remove'
assert_absent "Case 19a: still-pending M1 is not reported" 'OUT_OF_ORDER_M1'
assert_state "Case 19a: state advances to M2 remove timestamp" 19 '2026-08-12T10:00:02.000Z'

dequeue_line '2026-08-12T10:00:05.000Z' >>"$T19"
run_hook 19 "$T19" 'unrelated prompt two'
assert_fires "Case 19b: later dequeue delivers ONLY M1" \
    'MID-TURN MESSAGES: 1' \
    'OUT_OF_ORDER_M1 stays queued first'
assert_absent "Case 19b: already-reported M2 is not re-reported" 'OUT_OF_ORDER_M2'
assert_state "Case 19b: state advances to M1 dequeue timestamp" 19 '2026-08-12T10:00:05.000Z'

# --- 20. popAll clears pending M1 without reporting -------------------------

T20="$TMPDIR_PROBE/case20.jsonl"
{
    enqueue_line '2026-08-13T10:00:00.000Z' 'POPALL_CANCELLED_M1 pulled back to input box'
    popall_line '2026-08-13T10:00:01.000Z'
} >"$T20"
printf '%s\n' "$OLD_TS" >"$(state_file 20)"

run_hook 20 "$T20" 'unrelated prompt one'
assert_silent "Case 20a: popAll clears pending M1 without reporting"
assert_state "Case 20a: popAll leaves state unchanged" 20 "$OLD_TS"

{
    enqueue_line '2026-08-13T10:00:05.000Z' 'POPALL_AFTER_M2 genuine message'
    dequeue_line '2026-08-13T10:00:06.000Z'
} >>"$T20"
run_hook 20 "$T20" 'unrelated prompt two'
assert_fires "Case 20b: subsequent enqueue + dequeue fires ONLY M2" \
    'MID-TURN MESSAGES: 1' \
    'POPALL_AFTER_M2 genuine message'
assert_absent "Case 20b: cancelled M1 is never reported" 'POPALL_CANCELLED_M1'
assert_state "Case 20b: state advances to M2 dequeue timestamp" 20 '2026-08-13T10:00:06.000Z'

# --- 21. Content-less enqueue preserves FIFO alignment ----------------------

T21="$TMPDIR_PROBE/case21.jsonl"
{
    enqueue_empty_line '2026-08-14T10:00:00.000Z'
    enqueue_line '2026-08-14T10:00:01.000Z' 'AFTER_PLACEHOLDER_M1 real user ask'
    dequeue_line '2026-08-14T10:00:02.000Z'
} >"$T21"
printf '%s\n' "$OLD_TS" >"$(state_file 21)"

run_hook 21 "$T21" 'unrelated prompt one'
assert_silent "Case 21a: first dequeue pops content-less placeholder while M1 stays pending"
assert_state "Case 21a: state advances to placeholder dequeue timestamp" 21 '2026-08-14T10:00:02.000Z'

dequeue_line '2026-08-14T10:00:05.000Z' >>"$T21"
run_hook 21 "$T21" 'unrelated prompt two'
assert_fires "Case 21b: second dequeue delivers M1" \
    'MID-TURN MESSAGES: 1' \
    'AFTER_PLACEHOLDER_M1 real user ask'
assert_state "Case 21b: state advances to M1 dequeue timestamp" 21 '2026-08-14T10:00:05.000Z'

# --- 22. Unmatched remove (enqueue scrolled off tail) + subsequent dequeue --

T22="$TMPDIR_PROBE/case22.jsonl"
{
    remove_line '2026-08-15T10:00:00.000Z' 'SCROLLED_OFF_M1 delivered without prior enqueue' 'absorbed_mid_turn'
    enqueue_line '2026-08-15T10:00:01.000Z' 'FOLLOWUP_M2 normal enqueue and dequeue'
    dequeue_line '2026-08-15T10:00:02.000Z'
} >"$T22"
printf '%s\n' "$OLD_TS" >"$(state_file 22)"

run_hook 22 "$T22" 'unrelated prompt'
assert_fires "Case 22: unmatched remove + subsequent enqueue/dequeue both fire" \
    'MID-TURN MESSAGES: 2' \
    'SCROLLED_OFF_M1 delivered without prior enqueue' \
    'FOLLOWUP_M2 normal enqueue and dequeue'
assert_state "Case 22: state advances to final dequeue timestamp" 22 '2026-08-15T10:00:02.000Z'

# --- 23. hop-chain peer enqueued BEFORE user M1, stripped remove splices it --

PEER_H_HEAD='<cross-session-message from="uds:/run/user/1000/cc-socks/999023.sock"'
PEER_H_TAIL='from-name="Peer relay" from-mode="prompting">
PEER_H_BODY relay sync complete.
</cross-session-message>'
PEER_H_PROMPT="$PEER_H_HEAD $PEER_H_TAIL"
PEER_H_ENQUEUED="$PEER_H_HEAD hop-chain=\"deadbeef0123456789abcdef\" $PEER_H_TAIL"
T23="$TMPDIR_PROBE/case23.jsonl"
{
    enqueue_line '2026-08-16T10:00:00.000Z' "$PEER_H_ENQUEUED"
    enqueue_line '2026-08-16T10:00:01.000Z' 'HOP_CHAIN_AFTER_USERM pending behind peer'
    remove_line '2026-08-16T10:00:02.000Z' "$PEER_H_PROMPT" 'absorbed_mid_turn'
} >"$T23"
printf '%s\n' "$OLD_TS" >"$(state_file 23)"

run_hook 23 "$T23" "$PEER_H_PROMPT"
assert_silent "Case 23a: stripped remove matches hop-chain enqueue while user M1 stays pending"
assert_state "Case 23a: state advances to peer remove timestamp" 23 '2026-08-16T10:00:02.000Z'

dequeue_line '2026-08-16T10:00:05.000Z' >>"$T23"
run_hook 23 "$T23" 'unrelated next'
assert_fires "Case 23b: subsequent dequeue pops user M1 (hop-chain peer was spliced out)" \
    'MID-TURN MESSAGES: 1' \
    'HOP_CHAIN_AFTER_USERM pending behind peer'
assert_absent "Case 23b: spliced hop-chain peer text does not leak on dequeue" 'PEER_H_BODY'
assert_state "Case 23b: state advances to user M1 dequeue timestamp" 23 '2026-08-16T10:00:05.000Z'

# --- 24. remove null-placeholder fallback splices content-less enqueue -------

T24="$TMPDIR_PROBE/case24.jsonl"
{
    enqueue_empty_line '2026-08-17T10:00:00.000Z'
    enqueue_line '2026-08-17T10:00:01.000Z' 'NULL_FALLBACK_M1 stays queued behind placeholder'
    remove_line '2026-08-17T10:00:02.000Z' 'PLACEHOLDER_ABSORBED_BODY' 'absorbed_mid_turn'
} >"$T24"
printf '%s\n' "$OLD_TS" >"$(state_file 24)"

run_hook 24 "$T24" 'unrelated prompt one'
assert_fires "Case 24a: remove splices null placeholder and fires absorbed body" \
    'MID-TURN MESSAGES: 1' \
    'PLACEHOLDER_ABSORBED_BODY'
assert_absent "Case 24a: user M1 behind placeholder stays pending" 'NULL_FALLBACK_M1'
assert_state "Case 24a: state advances to remove timestamp" 24 '2026-08-17T10:00:02.000Z'

dequeue_line '2026-08-17T10:00:05.000Z' >>"$T24"
run_hook 24 "$T24" 'unrelated prompt two'
assert_fires "Case 24b: subsequent dequeue delivers M1 (placeholder already spliced)" \
    'MID-TURN MESSAGES: 1' \
    'NULL_FALLBACK_M1 stays queued behind placeholder'
assert_absent "Case 24b: already-reported absorbed body is not re-reported" 'PLACEHOLDER_ABSORBED_BODY'
assert_state "Case 24b: state advances to M1 dequeue timestamp" 24 '2026-08-17T10:00:05.000Z'

# --- 25. content-less remove splices null placeholder and advances watermark -

T25="$TMPDIR_PROBE/case25.jsonl"
{
    enqueue_empty_line '2026-08-18T10:00:00.000Z'
    enqueue_line '2026-08-18T10:00:01.000Z' 'CONTENTLESS_REMOVE_M1 stays queued behind placeholder'
    printf '{"type":"queue-operation","operation":"remove","timestamp":"2026-08-18T10:00:02.000Z"}\n'
} >"$T25"
printf '%s\n' "$OLD_TS" >"$(state_file 25)"

run_hook 25 "$T25" 'unrelated prompt one'
assert_silent "Case 25a: content-less remove stays silent while M1 remains pending"
assert_state "Case 25a: content-less remove advances state watermark" 25 '2026-08-18T10:00:02.000Z'

dequeue_line '2026-08-18T10:00:05.000Z' >>"$T25"
run_hook 25 "$T25" 'unrelated prompt two'
assert_fires "Case 25b: subsequent dequeue delivers M1 after placeholder splice" \
    'MID-TURN MESSAGES: 1' \
    'CONTENTLESS_REMOVE_M1 stays queued behind placeholder'
assert_state "Case 25b: state advances to M1 dequeue timestamp" 25 '2026-08-18T10:00:05.000Z'

# --- 25c. content-less remove never splices a real message --------------------

T25C="$TMPDIR_PROBE/case25c.jsonl"
{
    enqueue_line '2026-08-18T11:00:00.000Z' 'REAL_M1_BODY stays queued past a content-less remove'
    printf '{"type":"queue-operation","operation":"remove","timestamp":"2026-08-18T11:00:01.000Z"}\n'
} >"$T25C"
printf '%s\n' "$OLD_TS" >"$(state_file 25c)"

run_hook 25c "$T25C" 'unrelated prompt three'
assert_silent "Case 25c: content-less remove with only a real message queued stays silent"
assert_state "Case 25c: content-less remove advances state watermark" 25c '2026-08-18T11:00:01.000Z'

dequeue_line '2026-08-18T11:00:05.000Z' >>"$T25C"
run_hook 25c "$T25C" 'unrelated prompt four'
assert_fires "Case 25d: dequeue after the content-less remove delivers REAL_M1_BODY" \
    'MID-TURN MESSAGES: 1' \
    'REAL_M1_BODY stays queued past a content-less remove'
assert_state "Case 25d: state advances to the dequeue timestamp" 25c '2026-08-18T11:00:05.000Z'

# --- 26. Peer message carried by its own firing before remove flushes -------

PEER_26_HEAD='<cross-session-message from="uds:/run/user/1000/cc-socks/999026.sock"'
PEER_26_TAIL='from-name="Peer relay" from-mode="prompting">
PEER_26_BODY handoff checkpoint acknowledged.
</cross-session-message>'
PEER_26_PROMPT="$PEER_26_HEAD $PEER_26_TAIL"
PEER_26_ENQUEUED="$PEER_26_HEAD hop-chain=\"feedface0123456789abcdef\" $PEER_26_TAIL"

T26="$TMPDIR_PROBE/case26.jsonl"
{
    enqueue_line '2026-08-19T10:00:00.000Z' "$PEER_26_ENQUEUED"
} >"$T26"
printf '%s\n' "$OLD_TS" >"$(state_file 26)"

run_hook 26 "$T26" "$PEER_26_PROMPT"
assert_silent "Case 26: peer prompt firing before remove flushes stays silent"

remove_line '2026-08-19T10:00:00.044Z' "$PEER_26_PROMPT" 'absorbed_mid_turn' >>"$T26"
run_hook 26 "$T26" 'unrelated follow-up prompt'
assert_silent "Case 26: next firing after lagged peer remove stays silent"
assert_state "Case 26: state line 1 advances to remove timestamp" 26 '2026-08-19T10:00:00.044Z'

# --- 26b. Same flow with a compact_boundary line after the remove -----------

T26B="$TMPDIR_PROBE/case26b.jsonl"
{
    enqueue_line '2026-08-19T11:00:00.000Z' "$PEER_26_ENQUEUED"
} >"$T26B"
printf '%s\n' "$OLD_TS" >"$(state_file 26b)"

run_hook 26b "$T26B" "$PEER_26_PROMPT"
assert_silent "Case 26b: peer prompt firing before remove flushes stays silent"

{
    remove_line '2026-08-19T11:00:00.044Z' "$PEER_26_PROMPT" 'absorbed_mid_turn'
    printf '{"type":"system","subtype":"compact_boundary"}\n'
} >>"$T26B"
run_hook 26b "$T26B" 'unrelated follow-up after compaction'
assert_silent "Case 26b: next firing after remove + compact_boundary stays silent"
assert_state "Case 26b: state line 1 advances to remove timestamp" 26b '2026-08-19T11:00:00.044Z'

# --- 26c. Same flow with no seeded state (baseline run) ---------------------

T26C="$TMPDIR_PROBE/case26c.jsonl"
{
    enqueue_line '2026-08-19T12:00:00.000Z' "$PEER_26_ENQUEUED"
} >"$T26C"

run_hook 26c "$T26C" "$PEER_26_PROMPT"
assert_silent "Case 26c: baseline firing carrying peer prompt stays silent"

remove_line '2026-08-19T12:00:00.044Z' "$PEER_26_PROMPT" 'absorbed_mid_turn' >>"$T26C"
run_hook 26c "$T26C" 'unrelated follow-up after baseline'
assert_silent "Case 26c: next firing after baseline peer remove stays silent"
assert_state "Case 26c: state line 1 advances to remove timestamp" 26c '2026-08-19T12:00:00.044Z'

# --- 26d. Intervening unrelated firing before the remove lands --------------

T26D="$TMPDIR_PROBE/case26d.jsonl"
{
    enqueue_line '2026-08-19T13:00:00.000Z' "$PEER_26_ENQUEUED"
} >"$T26D"
printf '%s\n' "$OLD_TS" >"$(state_file 26d)"

run_hook 26d "$T26D" "$PEER_26_PROMPT"
assert_silent "Case 26d: peer prompt firing before remove flushes stays silent"

run_hook 26d "$T26D" 'unrelated firing before remove lands'
assert_silent "Case 26d: intervening unrelated firing before remove stays silent"

remove_line '2026-08-19T13:00:00.044Z' "$PEER_26_PROMPT" 'absorbed_mid_turn' >>"$T26D"
run_hook 26d "$T26D" 'unrelated firing after remove lands'
assert_silent "Case 26d: firing after remove stays silent across intervening firing"
assert_state "Case 26d: state line 1 advances to remove timestamp" 26d '2026-08-19T13:00:00.044Z'

# --- 27. Same flow with a human message: still reports on second firing -----

HUMAN_27='HUMAN_27_MSG please review the deployment checklist'
T27="$TMPDIR_PROBE/case27.jsonl"
{
    enqueue_line '2026-08-20T10:00:00.000Z' "$HUMAN_27"
} >"$T27"
printf '%s\n' "$OLD_TS" >"$(state_file 27)"

run_hook 27 "$T27" "$HUMAN_27"
assert_silent "Case 27: human prompt firing before remove flushes stays silent"

remove_line '2026-08-20T10:00:00.044Z' "$HUMAN_27" 'absorbed_mid_turn' >>"$T27"
run_hook 27 "$T27" 'unrelated follow-up prompt'
assert_fires "Case 27: human message still reports on next firing" \
    'MID-TURN MESSAGES: 1' \
    "$HUMAN_27"
assert_state "Case 27: state line 1 advances to remove timestamp" 27 '2026-08-20T10:00:00.044Z'

# --- 28. Identical peer message re-sent later (new timestamps) reports ------

T28="$TMPDIR_PROBE/case28.jsonl"
{
    enqueue_line '2026-08-21T10:00:00.000Z' "$PEER_26_ENQUEUED"
} >"$T28"
printf '%s\n' "$OLD_TS" >"$(state_file 28)"

run_hook 28 "$T28" "$PEER_26_PROMPT"
remove_line '2026-08-21T10:00:00.044Z' "$PEER_26_PROMPT" 'absorbed_mid_turn' >>"$T28"
run_hook 28 "$T28" 'unrelated first follow-up'

{
    enqueue_line '2026-08-21T10:01:00.000Z' "$PEER_26_ENQUEUED"
    remove_line '2026-08-21T10:01:00.044Z' "$PEER_26_PROMPT" 'absorbed_mid_turn'
} >>"$T28"
run_hook 28 "$T28" 'unrelated second follow-up'
assert_fires "Case 28: identical peer message enqueued and removed again reports" \
    'MID-TURN MESSAGES: 1' \
    'from Peer relay: PEER_26_BODY handoff checkpoint acknowledged.'
assert_state "Case 28: state line 1 advances to second remove timestamp" 28 '2026-08-21T10:01:00.044Z'

# --- 29. Reported peer message preview format -------------------------------

PEER_29_HEAD='<cross-session-message from="uds:/run/user/1000/cc-socks/999029.sock"'
PEER_29_TAIL='from-name="Peer relay" from-mode="prompting">

PREVIEW_BODY first line
PREVIEW_BODY second line
</cross-session-message>'
PEER_29_PROMPT="$PEER_29_HEAD $PEER_29_TAIL"
PEER_29_ENQUEUED="$PEER_29_HEAD hop-chain=\"cafebabe0123456789abcdef\" $PEER_29_TAIL"

T29="$TMPDIR_PROBE/case29.jsonl"
{
    enqueue_line '2026-08-22T10:00:00.000Z' "$PEER_29_ENQUEUED"
    remove_line '2026-08-22T10:00:00.044Z' "$PEER_29_PROMPT" 'absorbed_mid_turn'
} >"$T29"
printf '%s\n' "$OLD_TS" >"$(state_file 29)"

run_hook 29 "$T29" 'unrelated follow-up prompt'
assert_fires "Case 29: reported peer message previews as sender and first non-blank body line" \
    'MID-TURN MESSAGES: 1' \
    'from Peer relay: PREVIEW_BODY first line'
assert_absent "Case 29: preview omits opening tag markup" '<cross-session-message'
assert_absent "Case 29: preview omits closing tag and subsequent lines" 'PREVIEW_BODY second line'

PEER_29B_ENQUEUED='<cross-session-message from="uds:/run/user/1000/cc-socks/999029b.sock" hop-chain="1234567890abcdef">
MISSING_NAME_BODY fallback sender check
</cross-session-message>'
PEER_29B_PROMPT='<cross-session-message from="uds:/run/user/1000/cc-socks/999029b.sock">
MISSING_NAME_BODY fallback sender check
</cross-session-message>'
T29B="$TMPDIR_PROBE/case29b.jsonl"
{
    enqueue_line '2026-08-22T11:00:00.000Z' "$PEER_29B_ENQUEUED"
    remove_line '2026-08-22T11:00:00.044Z' "$PEER_29B_PROMPT" 'absorbed_mid_turn'
} >"$T29B"
printf '%s\n' "$OLD_TS" >"$(state_file 29b)"

run_hook 29b "$T29B" 'unrelated follow-up prompt'
assert_fires "Case 29b: missing from-name defaults to peer" \
    'MID-TURN MESSAGES: 1' \
    'from peer: MISSING_NAME_BODY fallback sender check'

PEER_29C_ENQUEUED='<cross-session-message from="uds:/tmp/a>b.sock" hop-chain="abcdef1234567890" from-name="Relay > Two" from-mode="prompting">
GT_ATTR_BODY attribute angle bracket check
</cross-session-message>'
PEER_29C_PROMPT='<cross-session-message from="uds:/tmp/a>b.sock" from-name="Relay > Two" from-mode="prompting">
GT_ATTR_BODY attribute angle bracket check
</cross-session-message>'
T29C="$TMPDIR_PROBE/case29c.jsonl"
{
    enqueue_line '2026-08-22T12:00:00.000Z' "$PEER_29C_ENQUEUED"
    remove_line '2026-08-22T12:00:00.044Z' "$PEER_29C_PROMPT" 'absorbed_mid_turn'
} >"$T29C"
printf '%s\n' "$OLD_TS" >"$(state_file 29c)"

run_hook 29c "$T29C" 'unrelated follow-up prompt'
assert_fires "Case 29c: attribute values containing > parse cleanly" \
    'MID-TURN MESSAGES: 1' \
    'from Relay > Two: GT_ATTR_BODY attribute angle bracket check'

[ "$fail" = 0 ] && echo "ALL PASS" || {
    echo "FAILURES"
    exit 1
}
