#!/bin/bash
# Component probe for the hard context tier (SYG_CONTEXT_BLOCK): the arm side
# in context-size-reminder.sh (UserPromptSubmit) and its end-to-end contract
# with context-block-gate.sh (PreToolUse). The gate's own payload-by-payload
# behaviour is pinned by plugins/seyag/hooks/context-block-gate.probe.sh; this
# file pins what writes and rewrites the marker pair the gate reads.
#
# Each reminder case builds a fixture transcript and invokes the hook with a
# crafted UserPromptSubmit envelope; each integration case then replays the
# armed state through the gate. Session ids are unique per run; markers are
# removed on exit.
#
# Usage: tests/context-block.probe.sh   (from repo root)

set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK="$REPO/plugins/seyag/hooks/context-size-reminder.sh"
GATE="$REPO/plugins/seyag/hooks/context-block-gate.sh"

# An ambient override must not skew the rows. The soft threshold is set here, not
# left at its default (context-size-reminder.probe.sh pins that): the rows need a
# 300k session over the 250k hard tier and under the soft one.
export SYG_CONTEXT_THRESHOLD=500000
unset SYG_CONTEXT_THRESHOLD_FABLE SYG_CONTEXT_COOLDOWN_MIN
unset SYG_CONTEXT_BLOCK SYG_CONTEXT_BLOCK_CMDS SYG_CONTEXT_BLOCK_PATHS SYG_STATE_DIR
unset SYG_CONTEXT_BLOCK_STOP SYG_PICK_CMD SYG_CONTEXT_BLOCK_SIZE_HINT
unset CLAUDE_CODE_ENTRYPOINT SYG_ROLE_HEADLESS

command -v jq >/dev/null 2>&1 || {
    echo "FATAL: jq is required — the hooks parse their stdin payloads with it" >&2
    exit 1
}

TMPDIR_PROBE=$(mktemp -d)
# A temp state dir, exported for the whole run: the real /tmp/claude-<uid>
# would make live sessions pay the gate's jq path while the suite runs, and a
# killed probe would leak markers there until the prune.
STATE_DIR="$TMPDIR_PROBE/state"
mkdir -m 700 "$STATE_DIR"
export SYG_STATE_DIR="$STATE_DIR"
SESSION_PREFIX="probe-ctxblk-$$"

PATHS_LIST='*/handoff-notes/*'
CMDS_LIST='handoff-write --note:handoff-write --set'

cleanup() {
    rm -rf "$TMPDIR_PROBE"
    rm -f "$STATE_DIR/context-reminder-$SESSION_PREFIX"-* 2>/dev/null
    rm -f "$STATE_DIR/context-block-$SESSION_PREFIX"-* 2>/dev/null
    rm -f "$STATE_DIR/context-block-done-$SESSION_PREFIX"-* 2>/dev/null
    rm -f "$STATE_DIR/context-block-note-$SESSION_PREFIX"-* 2>/dev/null
}
trap cleanup EXIT

fail=0
OUT=""
ERR=""
RC=0

armed_file() { # $1 = session suffix
    printf '%s/context-block-%s-%s' "$STATE_DIR" "$SESSION_PREFIX" "$1"
}

done_file() { # $1 = session suffix
    printf '%s/context-block-done-%s-%s' "$STATE_DIR" "$SESSION_PREFIX" "$1"
}

stamp_file() { # $1 = session suffix
    printf '%s/context-reminder-%s-%s' "$STATE_DIR" "$SESSION_PREFIX" "$1"
}

# One assistant transcript line whose usage sums to the given cache_read
# (input 1, creation 0) — the model defaults to a non-Fable one.
assistant_line() { # $1 cache_read
    jq -nc --argjson r "$1" \
        '{type: "assistant", message: {model: "claude-opus-5-5", usage: {input_tokens: 1, cache_read_input_tokens: $r, cache_creation_input_tokens: 0, output_tokens: 100}}}'
}

user_line() {
    jq -nc '{type: "user", message: {content: "hello"}}'
}

# The entry Claude Code writes when a compaction lands (observed in real
# session transcripts, same shape as the reminder probe's fixture).
compact_line() {
    jq -nc '{type: "system", subtype: "compact_boundary"}'
}

transcript_at() { # $1 = cache_read total → echoes the transcript path
    local t="$TMPDIR_PROBE/t-$1.jsonl"
    [ -f "$t" ] || { user_line; assistant_line "$1"; } >"$t"
    printf '%s' "$t"
}

# Run the reminder hook. $1 = session suffix, $2 = transcript path ("" omits
# the field). SYG_CONTEXT_BLOCK* env for the run is set by the caller as a
# prefix to this call.
run_reminder() {
    local session="$SESSION_PREFIX-$1" json
    if [ -z "$2" ]; then
        json=$(jq -nc --arg s "$session" '{prompt: "next", session_id: $s}')
    else
        json=$(jq -nc --arg s "$session" --arg t "$2" \
            '{prompt: "next", session_id: $s, transcript_path: $t}')
    fi
    OUT=$(printf '%s' "$json" | "$HOOK" 2>"$TMPDIR_PROBE/err")
    RC=$?
    ERR=$(cat "$TMPDIR_PROBE/err")
}

context_of() { # additionalContext of the last run's JSON stdout ("" if none)
    printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null
}

assert_eq() { # $1 got, $2 want, $3 label
    if [ "$1" = "$2" ]; then
        echo "ok: $3"
    else
        echo "FAIL: $3"
        printf '     got:  %s\n     want: %s\n' "$1" "$2"
        fail=1
    fi
}

assert_silent_stdout() { # $1 = label
    if [ "$RC" = 0 ] && [ -z "$OUT" ]; then
        echo "ok: $1"
    else
        echo "FAIL [exit=$RC | stdout=$([ -n "$OUT" ] && echo present || echo empty) want=empty]: $1"
        [ -n "$OUT" ] && printf '     got: %s\n' "$OUT"
        fail=1
    fi
}

# The rendered form of a colon-separated list: entries joined with ", " —
# the raw config syntax is never printed.
join_list() { # $1 = colon-separated list
    local out="" e
    local IFS=:
    read -r -a JE <<<"$1"
    for e in "${JE[@]+"${JE[@]}"}"; do
        [ -n "$e" ] || continue
        out="${out:+$out, }$e"
    done
    printf '%s' "$out"
}

# The pinned instruction, with <KTOK>, the machine-config line and optional hint substituted.
expected_instruction() { # $1 = ktok, $2 = paths list ("" omit), $3 = cmds list, [$4 = hint]
    local live="" short="Keep the handoff short so the first write fits."
    [ -z "${4:-}" ] || short="Keep the handoff short ($4) so the first write fits."
    [ -z "$2" ] || live="handoff file paths: $(join_list "$2")"
    [ -z "$3" ] || live="${live:+$live; }handoff commands: $(join_list "$3")"
    local txt
    read -r -d '' txt <<EOF || true
CONTEXT BLOCK: this session is over the hard context limit (~$1k tokens).
Your next tool calls are blocked except the handoff write itself and read-only
tools. Write your session handoff now: update your handoff notes (via your
configured handoff command or a file write to a SYG_CONTEXT_BLOCK_PATHS path).
$short
After one handoff write, the block lifts for the rest of the session.
EOF
    [ -z "$live" ] || txt="$txt
Machine config: $live"
    printf '%s' "$txt"
}

# ---- Case 1: arm fires at the hard threshold ---------------------------------
T=$(transcript_at 300000)
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder arm "$T"
assert_eq "$RC" 0 "arm branch exits 0"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "$CMDS_LIST")" \
    "instruction text is pinned (6 lines + machine-config line)"
case "$OUT" in
    *'CONTEXT SIZE'*) echo "FAIL: hard tier stacked the soft banner"; fail=1 ;;
    *) echo "ok: hard tier replaces the soft banner" ;;
esac
[ -f "$(armed_file arm)" ] && echo "ok: arm created the armed marker" || {
    echo "FAIL: no armed marker after arm"
    fail=1
}
case "$(cat "$(armed_file arm)" 2>/dev/null)" in
    # assistant_line sums input 1 + cache 300000 + output 100 = 300101: the
    # hard total counts the last turn's output (deliberate change from 300001,
    # the input-only total the soft tier still uses).
    '300101 '*) echo "ok: armed marker content starts with the total" ;;
    *) echo "FAIL: armed marker content is not 'TOTAL epoch'"; fail=1 ;;
esac
[ -e "$(done_file arm)" ] && echo "FAIL: arm created a done marker" && fail=1

# ---- Case 1b: the tier respects the context-block component toggle ------------
# With SYG_DISABLE=context-block (or a profile omitting it) the gate does not
# run, so the reminder must not arm the tier either — every prompt would
# otherwise carry "your next tool calls are blocked" with nothing enforcing
# it, and the soft banner suppressed too. Control: Case 1 (enabled → arms).
T1B=$(transcript_at 300000)
SYG_DISABLE=context-block SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder disabled "$T1B"
assert_silent_stdout "SYG_DISABLE=context-block: no hard-tier instruction (300k under soft, silent)"
[ -e "$(armed_file disabled)" ] && echo "FAIL: armed with the context-block component disabled" && fail=1
SYG_PROFILE=none SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder profnone "$T1B"
assert_silent_stdout "SYG_PROFILE=none: no hard-tier instruction (component absent)"
[ -e "$(armed_file profnone)" ] && echo "FAIL: armed under a profile without context-block" && fail=1

# ---- Case 2: re-arm is idempotent and refreshes the marker --------------------
M1=$(stat -c '%Y.%y' "$(armed_file arm)" 2>/dev/null)
sleep 1
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder arm "$T"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "$CMDS_LIST")" \
    "re-arm over threshold re-emits the instruction"
M2=$(stat -c '%Y.%y' "$(armed_file arm)" 2>/dev/null)
[ "$M2" != "$M1" ] && echo "ok: re-arm refreshed the armed marker" || {
    echo "FAIL: armed marker not refreshed on re-arm"
    fail=1
}

# ---- Case 2b: armed-uncleared re-emits BELOW the threshold (compaction) ------
# After a /compact the total drops under SYG_CONTEXT_BLOCK; an armed session
# must still get the instruction (the gate keeps blocking either way), while a
# never-armed session below the threshold keeps today's soft behaviour.
TLOW=$(transcript_at 100000)
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder arm "$TLOW"
assert_eq "$(context_of)" "$(expected_instruction 100 "$PATHS_LIST" "$CMDS_LIST")" \
    "armed session re-emits the instruction below the hard threshold (post-compaction)"
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder lowctl "$TLOW"
assert_silent_stdout "never-armed session below the hard threshold stays silent (100k under soft too)"

# ---- Case 2c: the first post-compaction prompt still gets the instruction ----
# A trailing compact_boundary means no turn has measured the new context; the
# soft tier stays silent there, but an armed-uncleared session still re-sends,
# rendered from the armed marker's stored TOTAL (the gate blocks either way).
T3C="$TMPDIR_PROBE/compact.jsonl"
T3=$(transcript_at 300000)
{ user_line; assistant_line 300000; compact_line; } >"$T3C"
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder compact1 "$T3"
[ -f "$(armed_file compact1)" ] && echo "ok: compaction-case setup armed at 300k" || fail=1
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder compact1 "$T3C"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "$CMDS_LIST")" \
    "trailing compact_boundary + armed: instruction re-sent from the marker's TOTAL"
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder compact2 "$T3C"
assert_silent_stdout "trailing compact_boundary without an armed marker stays silent (soft tier)"

# ---- Case 2d: SYG_STATE_DIR relocates the reminder's marker family -----------
SD="$TMPDIR_PROBE/statedir"
mkdir -m 700 "$SD"
SYG_STATE_DIR="$SD" SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder statedir "$T3"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "$CMDS_LIST")" \
    "reminder arms under SYG_STATE_DIR (instruction unchanged)"
[ -f "$SD/context-block-$SESSION_PREFIX-statedir" ] && echo "ok: armed marker written into SYG_STATE_DIR" || {
    echo "FAIL: no armed marker in SYG_STATE_DIR"
    fail=1
}
[ -e "$(armed_file statedir)" ] && echo "FAIL: armed marker also written to the default state dir" && fail=1

# ---- Case 3: the hard tier ignores the soft cooldown -------------------------
touch "$(stamp_file arm)"
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder arm "$T"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "$CMDS_LIST")" \
    "fresh soft stamp does not throttle the hard tier"
# Control: the same fresh stamp still throttles the soft tier.
T6=$(transcript_at 600000)
touch "$(stamp_file cooldown-ctl)"
run_reminder cooldown-ctl "$T6"
assert_silent_stdout "control: fresh stamp throttles the soft banner (hard tier off)"

# ---- Case 4: soft tier unaffected below the hard threshold -------------------
T55=$(transcript_at 550000)
SYG_CONTEXT_BLOCK=600000 run_reminder softonly "$T55"
case "$OUT" in
    *'CONTEXT SIZE'*) echo "ok: below the hard threshold the soft banner fires" ;;
    *) echo "FAIL: soft banner did not fire below the hard threshold"; fail=1 ;;
esac
[ -e "$(armed_file softonly)" ] && echo "FAIL: marker written below hard threshold" && fail=1

# ---- Case 5: hard tier off when SYG_CONTEXT_BLOCK is unset or non-numeric ----
T3=$(transcript_at 300000)
run_reminder off "$T3"
assert_silent_stdout "unset SYG_CONTEXT_BLOCK: 300k below the soft threshold stays silent"
SYG_CONTEXT_BLOCK=abc run_reminder nonnum "$T6"
case "$OUT" in
    *'CONTEXT SIZE'*) echo "ok: non-numeric SYG_CONTEXT_BLOCK falls back to the soft tier" ;;
    *) echo "FAIL: non-numeric SYG_CONTEXT_BLOCK did not fall back to soft"; fail=1 ;;
esac
[ -e "$(armed_file nonnum)" ] && echo "FAIL: non-numeric SYG_CONTEXT_BLOCK armed" && fail=1

# ---- Case 6: both clear lists empty → note, no arm, soft tier only -----------
SYG_CONTEXT_BLOCK=250000 run_reminder emptylists "$T3"
assert_silent_stdout "empty lists: no instruction, soft tier only (300k below soft)"
case "$ERR" in
    *'context-size-reminder: SYG_CONTEXT_BLOCK is set but SYG_CONTEXT_BLOCK_CMDS and SYG_CONTEXT_BLOCK_PATHS are both empty; hard tier not armed (soft reminder only)'*)
        echo "ok: empty lists print the one-line fail-open note on stderr" ;;
    *)
        echo "FAIL: empty-lists note missing from stderr"; fail=1 ;;
esac
[ -e "$(armed_file emptylists)" ] && echo "FAIL: empty lists still armed" && fail=1
# The note is once per session: the second prompt in the same broken state
# stays quiet instead of repeating it on every prompt.
SYG_CONTEXT_BLOCK=250000 run_reminder emptylists "$T3"
assert_silent_stdout "empty lists: second prompt emits nothing"
case "$ERR" in
    *'SYG_CONTEXT_BLOCK is set'*)
        echo "FAIL: empty-lists note repeated on the second prompt"; fail=1 ;;
    *)
        echo "ok: empty-lists note printed once per session" ;;
esac
# One list set is enough to arm.
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" run_reminder one1 "$T3"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "")" \
    "PATHS alone arms (machine line names paths only)"
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" run_reminder one2 "$T3"
assert_eq "$(context_of)" "$(expected_instruction 300 "" "$CMDS_LIST")" \
    "CMDS alone arms (machine line names commands only)"

# ---- Case 7: missing transcript → fail open, no arm ---------------------------
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" run_reminder notrans ""
assert_silent_stdout "missing transcript_path: silent, no arm"
[ -e "$(armed_file notrans)" ] && echo "FAIL: armed without a transcript" && fail=1

# ---- Case 8: cleared session behaves exactly as today -------------------------
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder cleared "$T3"
[ -f "$(armed_file cleared)" ] || { echo "FAIL: setup for cleared case did not arm"; fail=1; }
touch "$(done_file cleared)"
M1=$(stat -c '%y' "$(armed_file cleared)" 2>/dev/null)
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder cleared "$T3"
assert_silent_stdout "cleared (done newer): soft tier again, 300k below soft stays silent"
assert_eq "$(stat -c '%y' "$(armed_file cleared)" 2>/dev/null)" "$M1" \
    "cleared re-run does not rewrite the armed marker"
# NIT 9: cleared + fresh soft stamp + a total over the SOFT threshold →
# throttled silent. Cleared means exactly today's soft semantics: the
# cooldown early-exit applies again, so no soft banner either.
T6x=$(transcript_at 600000)
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder cleared2 "$T6x"
[ -f "$(armed_file cleared2)" ] && echo "ok: NIT-9 setup armed at 600k" || fail=1
touch "$(done_file cleared2)"
touch "$(stamp_file cleared2)"
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder cleared2 "$T6x"
assert_silent_stdout "cleared + fresh stamp + over-soft total is throttled silent"

# ---- Case 9: end-to-end with the gate — arm, block, clear, lift ----------------
run_gate() { # $1 = session suffix, $2 = tool_name, $3 = tool_input JSON
    local json
    json=$(jq -nc --arg s "$SESSION_PREFIX-$1" --arg t "$2" --argjson in "$3" \
        '{hook_event_name: "PreToolUse", session_id: $s, tool_name: $t, tool_input: $in}')
    OUT=$(printf '%s' "$json" | SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
        "$GATE" 2>"$TMPDIR_PROBE/err")
    RC=$?
    ERR=$(cat "$TMPDIR_PROBE/err")
}
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder e2e "$T3"
[ -f "$(armed_file e2e)" ] && echo "ok: e2e setup armed via the reminder" || fail=1
run_gate e2e Bash '{"command": "rm -rf /tmp/probe-fixture"}'
assert_eq "$RC" 2 "e2e: the gate blocks rm while armed"
run_gate e2e Write "$(jq -nc --arg p "/tmp/probe-fixture/handoff-notes/role.md" '{file_path: $p}')"
assert_eq "$RC" 0 "e2e: the handoff write itself is allowed"
[ -f "$(done_file e2e)" ] && echo "ok: e2e: the gate wrote the done marker" || {
    echo "FAIL: e2e: no done marker after the handoff write"
    fail=1
}
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder e2e "$T3"
assert_silent_stdout "e2e: after one handoff write the session runs free (no re-arm)"
run_gate e2e Bash '{"command": "rm -rf /tmp/probe-fixture"}'
assert_eq "$RC" 0 "e2e: the gate no longer blocks after the handoff write"

# ---- Case 10: headless sessions suppress the hard tier (silent, no marker) ---
SYG_ROLE_HEADLESS=1 SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder headless-role "$T3"
assert_silent_stdout "SYG_ROLE_HEADLESS=1: hard tier stays silent over threshold"
if [ ! -e "$(armed_file headless-role)" ]; then
    echo "ok: SYG_ROLE_HEADLESS=1 wrote no armed marker"
else
    echo "FAIL: SYG_ROLE_HEADLESS=1 wrote an armed marker"
    fail=1
fi
CLAUDE_CODE_ENTRYPOINT=sdk-cli SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder headless-sdk "$T3"
assert_silent_stdout "CLAUDE_CODE_ENTRYPOINT=sdk-cli: hard tier stays silent over threshold"
if [ ! -e "$(armed_file headless-sdk)" ]; then
    echo "ok: CLAUDE_CODE_ENTRYPOINT=sdk-cli wrote no armed marker"
else
    echo "FAIL: CLAUDE_CODE_ENTRYPOINT=sdk-cli wrote an armed marker"
    fail=1
fi
SYG_ROLE_HEADLESS=0 SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder headless-zero "$T3"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "$CMDS_LIST")" \
    "SYG_ROLE_HEADLESS=0: hard tier arms normally (control)"
[ -f "$(armed_file headless-zero)" ] && echo "ok: SYG_ROLE_HEADLESS=0 created the armed marker" || {
    echo "FAIL: SYG_ROLE_HEADLESS=0 did not create the armed marker"
    fail=1
}

# ---- Case 11: opt-in stop state (SYG_CONTEXT_BLOCK_STOP=1) -------------------
# A stopped session is armed with the done marker newer (stamped out of band
# with `touch -d`: a natural touch can tie the armed marker's mtime) and the
# done epoch as its content — the release rule reads that epoch.
iso_at() { # $1 = epoch offset from now (seconds) → compact_boundary-style timestamp
    date -u -d "@$(($(date +%s) + $1))" +%Y-%m-%dT%H:%M:%S.536Z
}
compact_at() { # $1 = epoch offset → a compact_boundary line carrying a timestamp
    jq -nc --arg ts "$(iso_at "$1")" '{type: "system", subtype: "compact_boundary", timestamp: $ts}'
}
stop_setup() { # $1 = session suffix
    SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
        run_reminder "$1" "$T3"
    [ -f "$(armed_file "$1")" ] || { echo "FAIL: stop setup did not arm $1"; fail=1; }
    printf '%s\n' "$(date +%s)" >"$(done_file "$1")"
    touch -d 'now + 1 hour' "$(done_file "$1")"
}
STOP_PICK_TXT="CONTEXT BLOCK: the handoff is written and this session is stopped for a fresh start. Only read-only tools and handoff writes pass."
stop_setup stop1
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder stop1 "$T3"
assert_eq "$(context_of)" "$STOP_PICK_TXT Run 'session-pick clear' exactly, as your last call with nothing chained, and end your turn." \
    "STOP on + stopped: the stop instruction names the pick"
# Even with a fresh soft cooldown stamp (the soft early-exit must not swallow it).
touch "$(stamp_file stop1)"
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder stop1 "$T3"
assert_eq "$(context_of)" "$STOP_PICK_TXT Run 'session-pick clear' exactly, as your last call with nothing chained, and end your turn." \
    "STOP on + stopped: a fresh soft cooldown stamp does not swallow the stop instruction"
SYG_CONTEXT_BLOCK_STOP=1 SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder stop1 "$T3"
assert_eq "$(context_of)" "$STOP_PICK_TXT End your turn." \
    "STOP on + stopped, no SYG_PICK_CMD: the stop instruction without the pick"
# Controls: STOP off → the stopped session falls through to today's soft
# behaviour (cooldown-stamped, 300k under soft → silent), no stop text.
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder stop1 "$T3"
assert_silent_stdout "control: STOP off + done newer than armed: no stop instruction"

# Release: a compact_boundary newer than the done epoch → no stop text; an older
# one → still stopped. (On a release the gate, not the reminder, removes the markers.)
stop_setup stop2
TNEW="$TMPDIR_PROBE/stop-new.jsonl"
{ user_line; assistant_line 300000; compact_at 120; } >"$TNEW"
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder stop2 "$TNEW"
assert_silent_stdout "STOP on + stopped + compact_boundary newer than the done epoch: no stop text"
[ -f "$(armed_file stop2)" ] && echo "ok: the reminder left the armed marker alone on release" || {
    echo "FAIL: the reminder removed the armed marker"
    fail=1
}
TOLD="$TMPDIR_PROBE/stop-old.jsonl"
{ user_line; assistant_line 300000; compact_at -3600; } >"$TOLD"
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder stop2 "$TOLD"
assert_eq "$(context_of)" "$STOP_PICK_TXT Run 'session-pick clear' exactly, as your last call with nothing chained, and end your turn." \
    "STOP on + stopped + compact_boundary older than the done epoch: still stopped"

# block_emit with STOP on carries the pick sentence in place of "the block lifts".
expected_stop_instruction() { # $1 = ktok, $2 = pick ("" none)
    local head tail
    head=$(expected_instruction "$1" "$PATHS_LIST" "$CMDS_LIST")
    # Drop the fixed last sentence (line 6) and keep the machine-config line.
    local l1 l2 l3 l4 l5 l7
    l1=$(printf '%s\n' "$head" | sed -n 1p)
    l2=$(printf '%s\n' "$head" | sed -n 2p)
    l3=$(printf '%s\n' "$head" | sed -n 3p)
    l4=$(printf '%s\n' "$head" | sed -n 4p)
    l5=$(printf '%s\n' "$head" | sed -n 5p)
    l7=$(printf '%s\n' "$head" | sed -n 7p)
    if [ -n "$2" ]; then
        tail="After the handoff write, run '$2 clear' exactly, as its own command with nothing chained, and end your turn."
    else
        tail="After the handoff write, end your turn: this session needs a fresh start."
    fi
    printf '%s\n%s\n%s\n%s\n%s\n%s\n%s' "$l1" "$l2" "$l3" "$l4" "$l5" "$tail" "$l7"
}
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder stoparm1 "$T"
assert_eq "$(context_of)" "$(expected_stop_instruction 300 session-pick)" \
    "STOP on: the arm instruction ends with the pick sentence"
SYG_CONTEXT_BLOCK_STOP=1 SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder stoparm2 "$T"
assert_eq "$(context_of)" "$(expected_stop_instruction 300 "")" \
    "STOP on, no SYG_PICK_CMD: the arm instruction ends with the fresh-start sentence"
SYG_CONTEXT_BLOCK_STOP=0 SYG_PICK_CMD='session-pick' SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder stoparm3 "$T"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "$CMDS_LIST")" \
    "STOP off (0) with a pick command: the arm instruction is byte-identical to today's"

# ---- Case 11b: SYG_CONTEXT_BLOCK_SIZE_HINT in reminder armed text ------------
SYG_CONTEXT_BLOCK_SIZE_HINT='under 10000 characters' SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder hint1 "$T"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "$CMDS_LIST" "under 10000 characters")" \
    "SIZE_HINT set: reminder instruction includes parenthetical hint"
SYG_CONTEXT_BLOCK_SIZE_HINT='  under 8 KB  ' SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder hint2 "$T"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "$CMDS_LIST" "under 8 KB")" \
    "SIZE_HINT trimmed: reminder instruction strips surrounding blanks"
SYG_CONTEXT_BLOCK_SIZE_HINT='   ' SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder hint3 "$T"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "$CMDS_LIST")" \
    "SIZE_HINT whitespace-only: ignored"
SYG_CONTEXT_BLOCK_SIZE_HINT=$'under 10000\nrm -rf /' SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder hint4 "$T"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "$CMDS_LIST")" \
    "SIZE_HINT multi-line: ignored"
SYG_CONTEXT_BLOCK_SIZE_HINT=$'under 10000\rrm -rf /' SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder hint5 "$T"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "$CMDS_LIST")" \
    "SIZE_HINT CR: ignored"

# ---- Case 12: a refused handoff write is not a handoff -------------------------
# The gate writes "<epoch> <tool_use_id>" on the handoff write; when that call's
# result is an error, the next prompt must ask for the handoff again, even under
# a fresh soft cooldown stamp.
E12=$(($(date +%s) - 30))
result_line() { # $1 = tool_use_id, $2 = is_error (true|false)
    jq -nc --arg id "$1" --argjson e "$2" \
        '{type: "user", message: {content: [{type: "tool_result", tool_use_id: $id, content: "x", is_error: $e}]}}'
}
pending_setup() { # $1 = session suffix, $2 = tool_use_id: armed, handoff write recorded
    printf '300101 %s\n' "$E12" >"$(armed_file "$1")"
    touch -d '1 minute ago' "$(armed_file "$1")"
    printf '%s %s\n' "$E12" "$2" >"$(done_file "$1")"
    touch -d '30 seconds ago' "$(done_file "$1")"
    touch "$(stamp_file "$1")"
}
TBAD="$TMPDIR_PROBE/handoff-refused.jsonl"
{ user_line; assistant_line 300000; result_line toolu_ho true; } >"$TBAD"
TOK="$TMPDIR_PROBE/handoff-landed.jsonl"
{ user_line; assistant_line 300000; result_line toolu_ho false; } >"$TOK"
pending_setup refstop toolu_ho
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder refstop "$TBAD"
assert_eq "$(context_of)" "$(expected_stop_instruction 300 session-pick)" \
    "STOP on, refused handoff write: the prompt asks for the handoff, not 'the handoff is written'"
[ ! -e "$(done_file refstop)" ] && echo "ok: the refused write's done marker is gone" || {
    echo "FAIL: the refused write's done marker is still there"
    fail=1
}
pending_setup reffree toolu_ho
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder reffree "$TBAD"
assert_eq "$(context_of)" "$(expected_instruction 300 "$PATHS_LIST" "$CMDS_LIST")" \
    "STOP off, refused handoff write: the prompt asks for the handoff again"
pending_setup okstop toolu_ho
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder okstop "$TOK"
assert_eq "$(context_of)" "$STOP_PICK_TXT Run 'session-pick clear' exactly, as your last call with nothing chained, and end your turn." \
    "STOP on, landed handoff write: still stopped"
assert_eq "$(cat "$(done_file okstop)" 2>/dev/null)" "$E12" "landed handoff write: the marker is the original epoch alone"
# A symlinked done marker is not trusted: neither it nor its target is touched.
pending_setup reflink toolu_ho
mv "$(done_file reflink)" "$TMPDIR_PROBE/planted"
ln -s "$TMPDIR_PROBE/planted" "$(done_file reflink)"
SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS="$PATHS_LIST" SYG_CONTEXT_BLOCK_CMDS="$CMDS_LIST" \
    run_reminder reflink "$TBAD"
[ -L "$(done_file reflink)" ] && assert_eq "$(cat "$TMPDIR_PROBE/planted")" "$E12 toolu_ho" "a symlinked done marker is left alone" || {
    echo "FAIL: a symlinked done marker was removed"
    fail=1
}

exit $fail
