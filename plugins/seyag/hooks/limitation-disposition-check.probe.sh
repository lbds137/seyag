#!/usr/bin/env bash
# Probe for limitation-disposition-check.sh.
# Exercises the block-once decision on a bare limitation, same-line
# disposition suppression (task id, non-negated "ruled out", quoted tool
# output carrying an id), the negation guard, case-insensitive markers,
# CRLF closings, once-per-turn pass (stop_hook_active), blank/missing/
# non-string closings, word-boundary matching, SYG_LIMITATION_MARKERS
# extension without dropping defaults, invalid-regex fallback to defaults,
# and malformed-input fail-open. A production-path section runs the real
# run.sh --event Stop merge with the component isolated (SYG_PROFILE=none),
# asserting the on-arm block (exit 2, reason on stderr) and the off-arm
# silence.

set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK="$HERE/limitation-disposition-check.sh"
RUNSH="$HERE/run.sh"
EXPECTED_REASON='LIMITATION DISPOSITION: the closing message names a capability limitation without a disposition. File it (with the task id), rule it out (with the reason), or cite the id it is already tracked as — a workaround note is not a disposition. (rules/core.md § Everything not done gets a disposition when you decide; fires once per turn; component limitation-disposition, enable with SYG_ENABLE.)'

pass=0
fail=0

run_hook() {
  local payload="$1" extra_markers="${2:-}"
  if [ -n "$extra_markers" ]; then
    printf '%s' "$payload" | env -i PATH="$PATH" HOME="$HOME" SYG_LIMITATION_MARKERS="$extra_markers" bash "$HOOK" 2>&1
  else
    printf '%s' "$payload" | env -i PATH="$PATH" HOME="$HOME" bash "$HOOK" 2>&1
  fi
}

expect_silent() {
  local label="$1" payload="$2" extra="${3:-}" out rc
  out=$(run_hook "$payload" "$extra")
  rc=$?
  if [ "$rc" -eq 0 ] && [ -z "$out" ]; then
    pass=$((pass + 1))
    echo "ok: $label"
  else
    echo "FAIL [$label]: expected exit 0 + silent, got rc=$rc out=$out" >&2
    fail=$((fail + 1))
  fi
}

expect_block() {
  local label="$1" payload="$2" extra="${3:-}" out rc decision reason
  out=$(run_hook "$payload" "$extra")
  rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "FAIL [$label]: expected exit 0, got rc=$rc" >&2
    fail=$((fail + 1))
    return
  fi
  decision=$(printf '%s' "$out" | jq -r '.decision // empty' 2>/dev/null)
  reason=$(printf '%s' "$out" | jq -r '.reason // empty' 2>/dev/null)
  if [ "$decision" = "block" ] && [ "$reason" = "$EXPECTED_REASON" ]; then
    pass=$((pass + 1))
    echo "ok: $label"
  else
    echo "FAIL [$label]: expected {decision:block, reason:EXPECTED}, got: $out" >&2
    fail=$((fail + 1))
  fi
}

payload() {
  jq -nc --arg m "$1" '{stop_hook_active: false, last_assistant_message: $m}'
}

# --- Bare limitation blocks once with the pinned reason ---
expect_block "positive-nudge fires" \
  '{"stop_hook_active":false,"last_assistant_message":"Partial answers are not supported by this relay, so I stopped there."}'

# --- Same-line disposition evidence keeps it silent ---
expect_silent "task-id-same-line-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Streaming output is not supported by this endpoint (TASK-204); noted on the card."}'

expect_silent "ruled-out-same-line-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Batch exports are refused - ruled out after measuring the API quota."}'

expect_silent "quoted-refuses-with-id-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Quoted tool log: \"upstream refuses chunked reads\" (TASK-517)."}'

expect_silent "filed-as-with-id-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Offline sign-in cannot do silent renewal, filed as TASK-230."}'

expect_silent "hash-id-same-line-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Partial answers are refused (#204); recorded."}'

# --- Bare filed/tracked phrases without an id no longer count ---
expect_block "tracked-in-phrase-no-id-fires" \
  '{"stop_hook_active":false,"last_assistant_message":"The CLI has no way to seed the cache; it is tracked in the backlog."}'

expect_silent "tracked-in-with-id-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"The CLI has no way to seed the cache; tracked in the backlog as TASK-123."}'

# --- Negated rulings do not count as disposition evidence ---
expect_block "cant-be-ruled-out-negation-fires" \
  '{"stop_hook_active":false,"last_assistant_message":"Streaming is not supported; whether to build it can'"'"'t be ruled out yet."}'

expect_block "not-ruled-out-negation-fires" \
  '{"stop_hook_active":false,"last_assistant_message":"Batch mode is refused; it is not ruled out as impossible, just unexamined."}'

expect_silent "ruled-out-with-reason-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Custom auth is refused - ruled out: no consumer for it."}'

# --- Case-insensitive markers ---
expect_block "capitalized-not-supported-fires" \
  '{"stop_hook_active":false,"last_assistant_message":"Partial answers are Not Supported by this relay, so I stopped there."}'

# --- CRLF-terminated closings judge like LF ones ---
expect_block "crlf-bare-limitation-fires" \
  '{"stop_hook_active":false,"last_assistant_message":"Partial answers are not supported by this relay.\r\nNext: the queue."}'

expect_silent "crlf-limitation-with-id-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Partial answers are not supported by this relay (TASK-241).\r\nNext: the queue."}'

# --- Every line covered: a multi-line closing with one uncovered line blocks ---
expect_block "one-undispositioned-line-fires" \
  "$(payload 'Streaming is refused - ruled out after measuring.
Also, batch export cannot do nested filters.')"

expect_silent "all-lines-dispositioned-silent" \
  "$(payload 'Streaming is refused - ruled out after measuring.
Batch export is not supported yet (TASK-221).')"

# --- Once per turn ---
expect_silent "once-per-turn-silent" \
  '{"stop_hook_active":true,"last_assistant_message":"There is no way to disable it; handing it over as is."}'

# --- Blank, missing, non-string, empty ---
expect_silent "blank-message-silent" \
  '{"stop_hook_active":false,"last_assistant_message":""}'
expect_silent "missing-message-silent" \
  '{"stop_hook_active":false}'
expect_silent "non-string-message-silent" \
  '{"stop_hook_active":false,"last_assistant_message":123}'
expect_silent "empty-input-silent" ''
expect_silent "malformed-stdin-fail-open" 'not json {'

# --- No marker, word boundaries ---
expect_silent "no-marker-closing-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Finished the batch; next unit queued."}'
expect_silent "word-boundary-cannot-double-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"I cannot double-check the quota from here."}'

# --- Apostrophe marker still matches ---
expect_block "apostrophe-marker-cant-do-fires" \
  "$(jq -nc --arg m "the CLI can't do nested filters, leaving it here" '{stop_hook_active: false, last_assistant_message: $m}')"

# --- SYG_LIMITATION_MARKERS extends defaults without removing them ---
expect_block "custom-marker-fires-when-SYG_LIMITATION_MARKERS-set" \
  '{"stop_hook_active":false,"last_assistant_message":"The export stalls without progress at 40 percent."}' \
  'stalls without progress'

expect_block "default-marker-still-fires-with-SYG_LIMITATION_MARKERS-set" \
  '{"stop_hook_active":false,"last_assistant_message":"The relay does not support partial answers."}' \
  'stalls without progress'

expect_silent "custom-marker-with-disposition-stays-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Export stalls without progress (TASK-88); filed."}' \
  'stalls without progress'

expect_silent "custom-marker-no-match-stays-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Nothing notable in this run."}' \
  'stalls without progress'

# Note: the coordinator's requested fixture SYG_LIMITATION_MARKERS='N/A (yet)'
# cannot fire by design - the word-bounded alternation appends a trailing \b,
# which never holds after a ')' (grep probe: 0 matches). The same property is
# pinned with a punctuation-bearing multi-word marker ending in a word char.
expect_block "custom-marker-N-A-for-now-fires" \
  '{"stop_hook_active":false,"last_assistant_message":"seeding the cache is N/A for now."}' \
  'N/A for now'

expect_block "invalid-SYG_LIMITATION_MARKERS-falls-back-to-defaults" \
  '{"stop_hook_active":false,"last_assistant_message":"The relay does not support partial answers."}' \
  'foo|['

expect_silent "invalid-SYG_LIMITATION_MARKERS-no-marker-stays-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Nothing notable in this run."}' \
  'foo|['

# --- Two realistic closings from a real review exchange ---
expect_silent "realistic-limitation-with-filing-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"relay single-question mode refuses partial answers; filed TASK-123 to evaluate building it"}'

expect_block "realistic-limitation-without-filing-fires" \
  '{"stop_hook_active":false,"last_assistant_message":"relay single-question mode refuses partial answers"}'

# --- Production path: the real run.sh --event Stop merge ---
# Component isolation: SYG_PROFILE=none enables only the profile-less
# components (session, driver-lines, api-credit, launch-record,
# classifier-ledger per hooks/lib/components.sh and components.tsv), none of
# which wire a judging Stop hook (api-credit-ledger is inert without
# SYG_CREDIT_LEDGER); SYG_ENABLE adds exactly limitation-disposition. So the
# on-arm runs one judging hook and the off-arm runs none.
EVDIR=$(mktemp -d)
trap 'rm -rf "$EVDIR"' EXIT
stop_event() { # $1 enable ("limitation-disposition" or empty), $2 payload -> EVT_OUT/EVT_RC/EVT_ERR
  local enable="$1" payload="$2"
  printf '%s' "$payload" >"$EVDIR/payload"
  if [ -n "$enable" ]; then
    EVT_OUT=$(env -i PATH="$PATH" HOME="$EVDIR/home" XDG_CACHE_HOME="$EVDIR/xdg-cache" XDG_STATE_HOME="$EVDIR/xdg-state" XDG_CONFIG_HOME="$EVDIR/xdg-config" \
      CLAUDE_PROJECT_DIR="$EVDIR/proj" SYG_PROFILE=none SYG_ENABLE="$enable" \
      bash "$RUNSH" --event Stop <"$EVDIR/payload" 2>"$EVDIR/err")
  else
    EVT_OUT=$(env -i PATH="$PATH" HOME="$EVDIR/home" XDG_CACHE_HOME="$EVDIR/xdg-cache" XDG_STATE_HOME="$EVDIR/xdg-state" XDG_CONFIG_HOME="$EVDIR/xdg-config" \
      CLAUDE_PROJECT_DIR="$EVDIR/proj" SYG_PROFILE=none \
      bash "$RUNSH" --event Stop <"$EVDIR/payload" 2>"$EVDIR/err")
  fi
  EVT_RC=$?
  EVT_ERR=$(cat "$EVDIR/err")
}

mkdir -p "$EVDIR/home" "$EVDIR/proj"

stop_event limitation-disposition \
  '{"stop_hook_active":false,"last_assistant_message":"The relay does not support partial answers."}'
if [ "$EVT_RC" -eq 2 ] && [[ "$EVT_ERR" == *"LIMITATION DISPOSITION"* ]]; then
  pass=$((pass + 1))
  echo "ok: production on-arm blocks once with the reason (exit 2, stderr carries it)"
else
  echo "FAIL [production on-arm]: expected exit 2 + LIMITATION DISPOSITION on stderr, got rc=$EVT_RC out=$EVT_OUT err=$EVT_ERR" >&2
  fail=$((fail + 1))
fi

stop_event '' \
  '{"stop_hook_active":false,"last_assistant_message":"The relay does not support partial answers."}'
if [ "$EVT_RC" -eq 0 ] && [[ "$EVT_OUT" != *"LIMITATION DISPOSITION"* ]] && [[ "$EVT_ERR" != *"LIMITATION DISPOSITION"* ]]; then
  pass=$((pass + 1))
  echo "ok: production off-arm stays silent without SYG_ENABLE (exit 0, no reason anywhere)"
else
  echo "FAIL [production off-arm]: expected exit 0 and silence, got rc=$EVT_RC out=$EVT_OUT err=$EVT_ERR" >&2
  fail=$((fail + 1))
fi

[ "$fail" -eq 0 ] || exit 1
echo "PASS: limitation-disposition-check ($pass cases)"
