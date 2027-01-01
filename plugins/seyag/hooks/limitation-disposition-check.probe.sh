#!/usr/bin/env bash
# Probe for limitation-disposition-check.sh.
# Exercises the advisory nudge on a bare limitation, same-line disposition
# suppression (task id, ruled out, quoted tool output carrying an id),
# once-per-turn pass (stop_hook_active), blank/missing/non-string closings,
# word-boundary marker matching, SYG_LIMITATION_MARKERS extension without
# dropping defaults, invalid-regex fallback to defaults, and malformed-input
# fail-open.

set -uo pipefail

HOOK="$(cd "$(dirname "$0")" && pwd)/limitation-disposition-check.sh"
EXPECTED_CTX='LIMITATION DISPOSITION: the closing message names a capability limitation without a disposition. File it (with the task id), rule it out (with the reason), or cite the id it is already tracked as — a workaround note is not a disposition. (rules/core.md § Everything not done gets a disposition when you decide; advisory; fires once per turn; component limitation-disposition, enable with SYG_ENABLE.)'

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

expect_warn() {
  local label="$1" payload="$2" extra="${3:-}" out rc ctx dec event
  out=$(run_hook "$payload" "$extra")
  rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "FAIL [$label]: expected exit 0, got rc=$rc" >&2
    fail=$((fail + 1))
    return
  fi
  ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null)
  dec=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null)
  event=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.hookEventName // empty' 2>/dev/null)
  if [ "$ctx" = "$EXPECTED_CTX" ] && [ -z "$dec" ] && [ "$event" = "Stop" ]; then
    pass=$((pass + 1))
    echo "ok: $label"
  else
    echo "FAIL [$label]: expected exact additionalContext (Stop event, no permissionDecision), got: $out" >&2
    fail=$((fail + 1))
  fi
}

payload() {
  jq -nc --arg m "$1" '{stop_hook_active: false, last_assistant_message: $m}'
}

# --- Bare limitation fires the advisory nudge ---
expect_warn "positive-nudge fires" \
  '{"stop_hook_active":false,"last_assistant_message":"Partial answers are not supported by this relay, so I stopped there."}'

# --- Same-line disposition evidence keeps it silent ---
expect_silent "task-id-same-line-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Streaming output is not supported by this endpoint (TASK-204); noted on the card."}'

expect_silent "ruled-out-same-line-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Batch exports are refused - ruled out after measuring the API quota."}'

expect_silent "quoted-refuses-with-id-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Quoted tool log: \"upstream refuses chunked reads\" (TASK-517)."}'

expect_silent "filed-as-same-line-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Offline sign-in cannot do silent renewal, filed as TASK-230."}'

expect_silent "tracked-in-same-line-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"The CLI has no way to seed the cache; it is tracked in the backlog."}'

expect_silent "hash-id-same-line-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Partial answers are refused (#204); recorded."}'

# --- Every line covered: a multi-line closing with one undispositioned line fires ---
expect_warn "one-undispositioned-line-fires" \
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
expect_warn "apostrophe-marker-cant-do-fires" \
  "$(jq -nc --arg m "the CLI can't do nested filters, leaving it here" '{stop_hook_active: false, last_assistant_message: $m}')"

# --- SYG_LIMITATION_MARKERS extends defaults without removing them ---
expect_warn "custom-marker-fires-when-SYG_LIMITATION_MARKERS-set" \
  '{"stop_hook_active":false,"last_assistant_message":"The export stalls without progress at 40 percent."}' \
  'stalls without progress'

expect_warn "default-marker-still-fires-with-SYG_LIMITATION_MARKERS-set" \
  '{"stop_hook_active":false,"last_assistant_message":"The relay does not support partial answers."}' \
  'stalls without progress'

expect_silent "custom-marker-with-disposition-stays-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Export stalls without progress (TASK-88); filed."}' \
  'stalls without progress'

expect_silent "custom-marker-no-disposition-needed-on-other-lines" \
  '{"stop_hook_active":false,"last_assistant_message":"Nothing notable in this run."}' \
  'stalls without progress'

expect_warn "invalid-SYG_LIMITATION_MARKERS-falls-back-to-defaults" \
  '{"stop_hook_active":false,"last_assistant_message":"The relay does not support partial answers."}' \
  'foo|['

expect_silent "invalid-SYG_LIMITATION_MARKERS-no-marker-stays-silent" \
  '{"stop_hook_active":false,"last_assistant_message":"Nothing notable in this run."}' \
  'foo|['

[ "$fail" -eq 0 ] || exit 1
echo "PASS: limitation-disposition-check ($pass cases)"
