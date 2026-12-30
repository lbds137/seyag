#!/bin/bash
# Fixture check for context-size-reminder.sh — run after ANY edit to the hook.
#
# The hook decides from two inputs: the last assistant entry's usage total in
# the transcript tail, and a per-session throttle stamp. Each case builds a
# fixture transcript, invokes the hook with a crafted UserPromptSubmit
# envelope, and asserts fire/silent — plus the stamp where it is the subject.
# The hard tier's arm branch (SYG_CONTEXT_BLOCK, and its contract with
# context-block-gate) is pinned by tests/context-block.probe.sh; this file
# pins the soft tier.
#
# Threshold boundary cases pin 299_999 (silent) vs 300_001 (fires) so a drift
# in the constant or the summation reddens a specific assertion, not a vague
# one. Session ids are unique per case; stamps and fixtures are removed on
# exit.
#
# Usage: hooks/context-size-reminder.probe.sh   (from repo root)

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/context-size-reminder.sh"

# The defaults are pinned below; an ambient override must not skew them.
unset SYG_CONTEXT_THRESHOLD SYG_CONTEXT_THRESHOLD_FABLE SYG_CONTEXT_COOLDOWN_MIN
unset SYG_CONTEXT_BLOCK SYG_CONTEXT_BLOCK_CMDS SYG_CONTEXT_BLOCK_PATHS SYG_STATE_DIR
unset CLAUDE_CODE_ENTRYPOINT SYG_ROLE_HEADLESS

command -v jq >/dev/null 2>&1 || {
    echo "FATAL: jq is required — the hook parses its stdin envelope with it" >&2
    exit 1
}

TMPDIR_PROBE=$(mktemp -d)
STATE_DIR="/tmp/claude-$(id -u)"
SESSION_PREFIX="probe-ctx-$$"

cleanup() {
    rm -rf "$TMPDIR_PROBE"
    rm -f "$STATE_DIR/context-reminder-$SESSION_PREFIX"-* 2>/dev/null
}
trap cleanup EXIT

fail=0
OUT=""
RC=0

stamp_file() { # $1 = session suffix
    printf '%s/context-reminder-%s-%s' "$STATE_DIR" "$SESSION_PREFIX" "$1"
}

# One assistant transcript line whose usage sums to the given parts.
# $1 input_tokens, $2 cache_read, $3 cache_creation
assistant_line() {
    jq -nc --argjson i "$1" --argjson r "$2" --argjson c "$3" \
        '{type: "assistant", message: {usage: {input_tokens: $i, cache_read_input_tokens: $r, cache_creation_input_tokens: $c, output_tokens: 100}}}'
}

user_line() {
    jq -nc '{type: "user", message: {content: "hello"}}'
}

# The entry Claude Code writes when a compaction lands — observed in real
# session transcripts as `{"type":"system","subtype":"compact_boundary"}`,
# not inferred from docs.
compact_line() {
    jq -nc '{type: "system", subtype: "compact_boundary"}'
}

# Run the hook. $1 = session suffix, $2 = transcript path ("" omits the field).
run_hook() {
    local session="$SESSION_PREFIX-$1" json
    if [ -z "$2" ]; then
        json=$(jq -nc --arg s "$session" '{prompt: "next", session_id: $s}')
    else
        json=$(jq -nc --arg s "$session" --arg t "$2" \
            '{prompt: "next", session_id: $s, transcript_path: $t}')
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
        echo "ok: $1"
    fi
}

assert_fires() { # $1 = label, $2 = required substring
    if [ "$RC" != 0 ] || [[ "$OUT" != *"CONTEXT SIZE"* ]] || [[ "$OUT" != *"$2"* ]]; then
        echo "FAIL [exit=$RC want=0 | banner=$([[ "$OUT" == *"CONTEXT SIZE"* ]] && echo yes || echo no) | substr($2)=$([[ "$OUT" == *"$2"* ]] && echo yes || echo no)]: $1"
        [ -n "$OUT" ] && printf '     got: %s\n' "$OUT"
        fail=1
    else
        echo "ok: $1"
    fi
}

# ---- Case 1: below threshold (299,999 total) → silent -----------------------
T="$TMPDIR_PROBE/below.jsonl"
{
    user_line
    assistant_line 99999 100000 100000 # sums to 299,999
} >"$T"
run_hook below "$T"
assert_silent "299,999 total stays silent (boundary, below)"

# ---- Case 2: above threshold (300,001) → fires with the ~k figure ----------
T="$TMPDIR_PROBE/above.jsonl"
{
    user_line
    assistant_line 1 200000 100000 # sums to 300,001
} >"$T"
run_hook above "$T"
assert_fires "300,001 total fires" "~300k tokens"
[ -f "$(stamp_file above)" ] && echo "ok: firing created the throttle stamp" || {
    echo "FAIL: no throttle stamp after firing"
    fail=1
}

# ---- Case 3: immediate re-run same session → throttled silent ---------------
run_hook above "$T"
assert_silent "second run inside the cooldown is throttled"

# ---- Case 4: stamp older than the cooldown → fires again --------------------
touch -d '45 minutes ago' "$(stamp_file above)" 2>/dev/null ||
    touch -t "$(date -d '45 minutes ago' +%Y%m%d%H%M 2>/dev/null || echo 197001010000)" "$(stamp_file above)"
run_hook above "$T"
assert_fires "aged stamp fires again" "~300k tokens"

# ---- Case 5: missing transcript_path → silent -------------------------------
run_hook nopath ""
assert_silent "missing transcript_path exits silently"

# ---- Case 6: LAST assistant entry rules, not an earlier one -----------------
# Earlier turn above threshold, last turn below (post-compaction shape).
T="$TMPDIR_PROBE/postcompact.jsonl"
{
    assistant_line 1 600000 0
    user_line
    assistant_line 1 50000 0
} >"$T"
run_hook postcompact "$T"
assert_silent "post-compaction (last assistant small) stays silent"

# ---- Case 7: partial trailing line still uses the last complete entry -------
T="$TMPDIR_PROBE/partial.jsonl"
{
    user_line
    assistant_line 1 500000 0
    printf '{"type":"assistant","message":{"usa' # mid-write cut, no newline
} >"$T"
run_hook partial "$T"
assert_fires "partial trailing line falls back to the last complete entry" "~500k tokens"

# ---- Case 8: no assistant entries at all → silent ---------------------------
T="$TMPDIR_PROBE/none.jsonl"
{
    user_line
    user_line
} >"$T"
run_hook none "$T"
assert_silent "transcript with no assistant usage stays silent"

# ---- Case 9: sub-4MB file whose FIRST line is the relevant entry still fires
# (guards against positional first-line dropping: tail -c on a short file
# starts at byte 0, a genuine line boundary — nothing may be discarded).
T="$TMPDIR_PROBE/firstline.jsonl"
{
    assistant_line 1 500000 0
} >"$T"
run_hook firstline "$T"
assert_fires "short file with the entry on line 1 fires" "~500k tokens"

# ---- Case 10: traversal-shaped session id stays inside STATE_DIR ------------
T="$TMPDIR_PROBE/traverse.jsonl"
{
    user_line
    assistant_line 1 500000 0
} >"$T"
json=$(jq -nc --arg s "../../$SESSION_PREFIX-evil" --arg t "$T" \
    '{prompt: "next", session_id: $s, transcript_path: $t}')
OUT=$(printf '%s' "$json" | "$HOOK" 2>/dev/null)
RC=$?
if [ -e "$STATE_DIR/../../$SESSION_PREFIX-evil" ] || [ -e "/tmp/context-reminder-$SESSION_PREFIX-evil" ]; then
    echo "FAIL: traversal session id escaped STATE_DIR"
    fail=1
else
    echo "ok: traversal-shaped session id stays inside STATE_DIR"
fi
rm -f "$STATE_DIR/context-reminder-.._.._$SESSION_PREFIX-evil" 2>/dev/null

# ---- Case 11: a compaction boundary AFTER the last usage entry → silent -----
# The first prompt after /compact runs before any post-compaction assistant
# entry exists. The last usage total then describes the context that was just
# discarded, so reporting it nags for a compaction that already happened.
T="$TMPDIR_PROBE/compacted.jsonl"
{
    user_line
    assistant_line 1 600000 0
    compact_line
} >"$T"
run_hook compacted "$T"
assert_silent "trailing compact_boundary stays silent (pre-compaction total)"

# ---- Case 12: a usage entry AFTER the boundary rules again → fires ----------
# Ordering is the whole decision: once a turn has measured the NEW context, the
# boundary earlier in the file must not keep the hook muted.
T="$TMPDIR_PROBE/postboundary.jsonl"
{
    user_line
    compact_line
    user_line
    assistant_line 1 600000 0
} >"$T"
run_hook postboundary "$T"
assert_fires "usage entry after the boundary fires again" "~600k tokens"

# ---- Case 13: the fired banner asks for the /clear, /compact or keep pick ---
T="$TMPDIR_PROBE/refresh.jsonl"
{
    user_line
    assistant_line 1 600000 0
} >"$T"
run_hook refresh "$T"
assert_fires "banner names the handoff (Handoff/Next)" "Handoff/Next"
assert_fires "banner asks for the pick with its reason" "name the
pick and its reason: /clear (next unit unrelated), /compact (it continues
this thread) or keep (the owner's next message is due within the hour, so
the cache is warm)."
assert_fires "banner states the break-even rule" "repays its rebuilt cache only after about 30-50 more calls"

# ---- Case 14: SYG_CONTEXT_THRESHOLD lowers the threshold ----------------
T="$TMPDIR_PROBE/envthr.jsonl"
{
    user_line
    assistant_line 1 200000 0
} >"$T"
run_hook envthr-default "$T"
assert_silent "200k stays silent at the default threshold"
SYG_CONTEXT_THRESHOLD=150000 run_hook envthr "$T"
assert_fires "SYG_CONTEXT_THRESHOLD=150000 fires at 200k" "threshold 150k"

# ---- Case 15: non-numeric threshold falls back to the default ---------------
SYG_CONTEXT_THRESHOLD=abc run_hook envbad "$T"
assert_silent "non-numeric SYG_CONTEXT_THRESHOLD falls back to 300k"

# ---- Case 16: SYG_CONTEXT_COOLDOWN_MIN is honored -----------------------
# A 45-minute-old stamp is past the default 30 but inside a 60-minute cooldown.
T="$TMPDIR_PROBE/envcool.jsonl"
{
    user_line
    assistant_line 1 600000 0
} >"$T"
touch -d '45 minutes ago' "$(stamp_file envcool)" 2>/dev/null ||
    touch -t "$(date -d '45 minutes ago' +%Y%m%d%H%M 2>/dev/null || echo 197001010000)" "$(stamp_file envcool)"
SYG_CONTEXT_COOLDOWN_MIN=60 run_hook envcool "$T"
assert_silent "SYG_CONTEXT_COOLDOWN_MIN=60 keeps a 45-minute stamp quiet"
run_hook envcool "$T"
assert_fires "default 30-minute cooldown lets the same stamp fire" "~600k tokens"

# ---- Case 17: the threshold follows the LAST assistant entry's model -------
# A model starting with claude-fable uses SYG_CONTEXT_THRESHOLD_FABLE
# (default 200k); any other model keeps SYG_CONTEXT_THRESHOLD (default 300k).
model_line() { # $1 model, $2 cache_read (input 1, creation 0)
    jq -nc --arg m "$1" --argjson r "$2" \
        '{type: "assistant", message: {model: $m, usage: {input_tokens: 1, cache_read_input_tokens: $r, cache_creation_input_tokens: 0, output_tokens: 100}}}'
}
T="$TMPDIR_PROBE/fable250.jsonl"
{ user_line; model_line claude-fable-5-1 250000; } >"$T"
run_hook fable250 "$T"
assert_fires "Fable at 250k fires (Fable default 200k)" "threshold 200k, claude-fable-5-1"
T="$TMPDIR_PROBE/opus250.jsonl"
{ user_line; model_line claude-opus-5-5 250000; } >"$T"
run_hook opus250 "$T"
assert_silent "Opus at 250k stays silent (default 300k)"
T="$TMPDIR_PROBE/opus550.jsonl"
{ user_line; model_line claude-opus-5-5 550000; } >"$T"
run_hook opus550 "$T"
assert_fires "Opus at 550k fires" "threshold 300k, claude-opus-5-5"
T="$TMPDIR_PROBE/fable250env.jsonl"
{ user_line; model_line claude-fable-5-1 250000; } >"$T"
SYG_CONTEXT_THRESHOLD_FABLE=300000 run_hook fable250env "$T"
assert_silent "SYG_CONTEXT_THRESHOLD_FABLE=300000 silences Fable at 250k"
T="$TMPDIR_PROBE/fablelast.jsonl"
{ user_line; model_line claude-fable-5-1 250000; user_line; model_line claude-opus-5-5 250000; } >"$T"
run_hook fablelast "$T"
assert_silent "an earlier Fable entry does not pick the threshold; the last (Opus) one does"

# ---- Case 18: headless sessions stay silent and create no stamp --------------
T="$TMPDIR_PROBE/headless.jsonl"
{
    user_line
    assistant_line 1 600000 0
} >"$T"
CLAUDE_CODE_ENTRYPOINT=sdk-cli run_hook headless-sdk "$T"
assert_silent "CLAUDE_CODE_ENTRYPOINT=sdk-cli stays silent above threshold"
[ ! -e "$(stamp_file headless-sdk)" ] && echo "ok: sdk-cli created no throttle stamp" || {
    echo "FAIL: sdk-cli created a throttle stamp"
    fail=1
}
SYG_ROLE_HEADLESS=1 run_hook headless-role "$T"
assert_silent "SYG_ROLE_HEADLESS=1 stays silent above threshold"
[ ! -e "$(stamp_file headless-role)" ] && echo "ok: SYG_ROLE_HEADLESS=1 created no throttle stamp" || {
    echo "FAIL: SYG_ROLE_HEADLESS=1 created a throttle stamp"
    fail=1
}
SYG_ROLE_HEADLESS=0 run_hook headless-zero "$T"
assert_fires "SYG_ROLE_HEADLESS=0 fires normally (control)" "~600k tokens"

# ---- Case 19: raw and converted agy transcripts (soft tier only, TASK-633) --
agy_planner_line() { # $1 input, $2 cache_read, $3 output, $4 model
    jq -nc --argjson i "$1" --argjson r "$2" --argjson o "$3" --arg m "$4" \
        '{step_index: 1, type: "PLANNER_RESPONSE", source: "MODEL", model: $m, input_tokens: $i, cache_read_tokens: $r, output_tokens: $o}'
}
T="$TMPDIR_PROBE/agy-below.jsonl"
{ agy_planner_line 50000 249999 500 gemini-4-neon-high; } >"$T"
run_hook agy-below "$T"
assert_silent "agy raw PLANNER_RESPONSE at 299,999 stays silent (boundary, below)"

T="$TMPDIR_PROBE/agy-above.jsonl"
{ agy_planner_line 50001 250000 500 gemini-4-neon-high; } >"$T"
run_hook agy-above "$T"
assert_fires "agy raw PLANNER_RESPONSE at 300,001 fires with model" "~300k tokens"
[[ "$OUT" == *"threshold 300k, gemini-4-neon-high"* ]] && echo "ok: agy raw banner names threshold and model" || {
    echo "FAIL: agy raw banner missing 'threshold 300k, gemini-4-neon-high'"
    fail=1
}

T="$TMPDIR_PROBE/agy-cp-tail.jsonl"
{ agy_planner_line 50000 350000 500 gemini-4-neon-high; jq -nc '{step_index: 2, type: "CHECKPOINT", source: "SYSTEM"}'; } >"$T"
run_hook agy-cp-tail "$T"
assert_silent "agy trailing CHECKPOINT stays silent"

T="$TMPDIR_PROBE/agy-cp-after.jsonl"
{ jq -nc '{step_index: 1, type: "CHECKPOINT", source: "SYSTEM"}'; agy_planner_line 50000 300000 500 gemini-4-neon-high; } >"$T"
run_hook agy-cp-after "$T"
assert_fires "agy PLANNER_RESPONSE after CHECKPOINT fires" "~350k tokens"

AGY_STATE="$TMPDIR_PROBE/agy-state"
mkdir -m 700 "$AGY_STATE"
T_RAW="$TMPDIR_PROBE/agy-hard-raw.jsonl"
{ agy_planner_line 50000 300000 500 gemini-4-neon-high; } >"$T_RAW"
SYG_STATE_DIR="$AGY_STATE" SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS='*/handoff/*' \
    run_hook agy-hard-raw "$T_RAW"
assert_fires "agy raw over SYG_CONTEXT_BLOCK emits soft CONTEXT SIZE banner (never hard tier)" "~350k tokens"
[ ! -e "$AGY_STATE/context-block-$SESSION_PREFIX-agy-hard-raw" ] && echo "ok: agy raw did not arm context-block marker" || {
    echo "FAIL: agy raw armed context-block marker"
    fail=1
}
T_CONV="$TMPDIR_PROBE/agy-hard-conv.jsonl"
jq -nc '{type: "assistant", agyStep: 5, message: {model: "gemini-4-neon-high", usage: {input_tokens: 50000, cache_read_input_tokens: 300000, output_tokens: 500}}}' >"$T_CONV"
SYG_STATE_DIR="$AGY_STATE" SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS='*/handoff/*' \
    run_hook agy-hard-conv "$T_CONV"
assert_fires "agy converted (agyStep) over SYG_CONTEXT_BLOCK emits soft banner (never hard tier)" "~350k tokens"
[ ! -e "$AGY_STATE/context-block-$SESSION_PREFIX-agy-hard-conv" ] && echo "ok: agy converted did not arm context-block marker" || {
    echo "FAIL: agy converted armed context-block marker"
    fail=1
}
T_CONV_ID="$TMPDIR_PROBE/agy-hard-conv-id.jsonl"
jq -nc '{type: "assistant", message: {id: "agy-na", model: "gemini-4-neon-high", usage: {input_tokens: 50000, cache_read_input_tokens: 300000, output_tokens: 500}}}' >"$T_CONV_ID"
SYG_STATE_DIR="$AGY_STATE" SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS='*/handoff/*' \
    run_hook agy-hard-conv-id "$T_CONV_ID"
assert_fires "agy converted (agy-na id, no agyStep) over SYG_CONTEXT_BLOCK emits soft banner (never hard tier)" "~350k tokens"
[ ! -e "$AGY_STATE/context-block-$SESSION_PREFIX-agy-hard-conv-id" ] && echo "ok: agy converted (agy-na id) did not arm context-block marker" || {
    echo "FAIL: agy converted (agy-na id) armed context-block marker"
    fail=1
}

exit $fail
