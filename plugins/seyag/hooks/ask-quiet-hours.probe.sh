#!/bin/bash
# Fixture check for ask-quiet-hours.sh and its check module — run after ANY edit
# to either. Asserts the window semantics (unset = off, malformed/zero-length =
# one notice per session then off, in/out/midnight membership via the
# SYG_ASK_QUIET_NOW probe override), the urgent escape (reason required), the
# owner-present bypass (owner prompt, mid-turn enqueue, ask answer; the
# agent-typed / peer / task-notification / isMeta shapes do NOT open it), the
# deny text, and the run.sh wiring (component disable, runner python).
#
# Fixtures are synthetic transcripts in a temp dir whose timestamps are
# generated relative to the REAL now (the override controls window membership
# only; the recency check always compares against real time). Every call sets
# or unsets the full quiet-hours env: SYG_ASK_QUIET_WINDOW, SYG_ASK_QUIET_NOW,
# SYG_ASK_QUIET_OWNER_ACTIVE_MIN, and a temp XDG_STATE_HOME.
#
# Usage: hooks/ask-quiet-hours.probe.sh   (from anywhere)

set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/ask-quiet-hours.sh"
RUN_SH="$SCRIPT_DIR/run.sh"
CLAUDE_PROJECT_DIR=$(cd "$SCRIPT_DIR/../.." && pwd)
export CLAUDE_PROJECT_DIR
export SYG_CONFIG=0
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

export XDG_STATE_HOME="$TMP/state" XDG_CACHE_HOME="$TMP/cache"
unset SYG_ASK_QUIET_WINDOW SYG_ASK_QUIET_NOW SYG_ASK_QUIET_OWNER_ACTIVE_MIN \
  SYG_PROFILE SYG_ENABLE SYG_DISABLE SYG_ROLE_HEADLESS CLAUDE_CODE_ENTRYPOINT

fail=0
NCASE=0

# mkfix OUT KIND AGO_MIN: a synthetic transcript whose record(s) sit AGO_MIN
# minutes before the REAL now. KIND: owner | oldowner | enqueue | answer |
# agent | peer | task | meta | stale_user | stop_feedback | compact_summary |
# transcript_only | sidechain_answer | refused_answer | agent_enqueue.
mkfix() {
  FIX="$1" KIND="$2" AGO="$3" python3 -I -B - << 'PY'
import datetime, json, os
now = datetime.datetime.now(datetime.timezone.utc)
def ts(minutes):
    return (now - datetime.timedelta(minutes=float(minutes))).isoformat(
        timespec="milliseconds").replace("+00:00", "Z")
kind, ago, out = os.environ["KIND"], float(os.environ["AGO"]), os.environ["FIX"]
rows = []
if kind == "owner":
    rows.append({"type": "user", "message": {"content": "go ahead with the plan"},
                 "timestamp": ts(ago)})
elif kind == "oldowner":
    rows.append({"type": "user", "message": {"content": "go ahead with the plan"},
                 "timestamp": ts(ago)})
elif kind == "stale_user":
    rows.append({"type": "user", "message": {"content": "go"},
                 "timestamp": ts(ago)})
elif kind == "enqueue":
    rows.append({"type": "queue-operation", "operation": "enqueue",
                 "content": "ship the fix when the gate is green", "timestamp": ts(ago)})
elif kind == "answer":
    rows.append({"type": "assistant", "timestamp": ts(ago + 1),
                 "message": {"content": [{"type": "tool_use", "name": "AskUserQuestion",
                                          "id": "tu_q1", "input": {}}]}})
    rows.append({"type": "user", "toolUseResult": "picked option 1",
                 "message": {"content": [{"type": "tool_result", "tool_use_id": "tu_q1",
                                          "content": "option 1"}]},
                 "timestamp": ts(ago)})
elif kind == "agent":
    rows.append({"type": "user",
                 "message": {"content": "[agent-typed by fleet-launcher] You are Seyag, run the queue"},
                 "timestamp": ts(ago)})
elif kind == "peer":
    rows.append({"type": "queue-operation", "operation": "enqueue",
                 "content": "<cross-session-message>peer says go</cross-session-message>",
                 "timestamp": ts(ago)})
elif kind == "task":
    rows.append({"type": "user",
                 "message": {"content": "<task-notification>background job finished</task-notification>"},
                 "timestamp": ts(ago)})
elif kind == "meta":
    rows.append({"type": "user", "isMeta": True,
                 "message": {"content": "nightly wake: run the cron checks"},
                 "timestamp": ts(ago)})
elif kind == "stop_feedback":
    rows.append({"type": "user",
                 "message": {"content": "Stop hook feedback:\nblock text"},
                 "timestamp": ts(ago)})
elif kind == "compact_summary":
    rows.append({"type": "user", "isCompactSummary": True,
                 "message": {"content": "This session is being continued from a previous conversation."},
                 "timestamp": ts(ago)})
elif kind == "transcript_only":
    rows.append({"type": "user", "isVisibleInTranscriptOnly": True,
                 "message": {"content": "Auto-injected transcript summary"},
                 "timestamp": ts(ago)})
elif kind == "sidechain_answer":
    rows.append({"type": "assistant", "timestamp": ts(ago + 1),
                 "message": {"content": [{"type": "tool_use", "name": "AskUserQuestion",
                                          "id": "tu_q2", "input": {}}]}})
    rows.append({"type": "user", "isSidechain": True, "toolUseResult": "picked option 1",
                 "message": {"content": [{"type": "tool_result", "tool_use_id": "tu_q2",
                                          "content": "option 1"}]},
                 "timestamp": ts(ago)})
elif kind == "refused_answer":
    rows.append({"type": "assistant", "timestamp": ts(ago + 1),
                 "message": {"content": [{"type": "tool_use", "name": "AskUserQuestion",
                                          "id": "tu_q3", "input": {}}]}})
    rows.append({"type": "user",
                 "message": {"content": [{"type": "tool_result", "tool_use_id": "tu_q3",
                                          "is_error": True,
                                          "content": "QUIET HOURS (ask-quiet-hours, window 22:00-06:00): this question waits until 06:00 local."}]},
                 "timestamp": ts(ago)})
elif kind == "agent_enqueue":
    rows.append({"type": "queue-operation", "operation": "enqueue",
                 "content": "[agent-typed by fleet-launcher] You are the worker, run the queue",
                 "timestamp": ts(ago)})
with open(out, "w") as f:
    for r in rows:
        f.write(json.dumps(r) + "\n")
PY
}

# payload TX SRC: a PreToolUse AskUserQuestion payload; TX empty = no
# transcript_path, SRC empty = no metadata.source.
payload() {
  TX="$1" SRC="$2" SID="${SID:-qh-payload}" python3 -I -B - << 'PY'
import json, os
ti = {"questions": [{"question": "Which suite should we run first?", "options": []}]}
if os.environ["SRC"]:
    ti["metadata"] = {"source": os.environ["SRC"]}
obj = {"tool_name": "AskUserQuestion", "tool_input": ti, "session_id": os.environ["SID"]}
if os.environ["TX"]:
    obj["transcript_path"] = os.environ["TX"]
print(json.dumps(obj))
PY
}

# run_hook TX SRC [ENV=val ...]: the wrapper on a fresh payload; RC/OUT/ERR.
# The quiet-hours knobs come from the caller: either this probe's own exports
# (the probe scrubs the ambient ones with `unset` at the top) or ENV args
# here — a session id travels the same way (SID=x).
run_hook() {
  local tx="$1" src="$2"
  shift 2
  NCASE=$((NCASE + 1))
  OUT=$(payload "$tx" "$src" | env "$@" bash "$HOOK" 2>"$TMP/stderr.out")
  RC=$?
  ERR=$(cat "$TMP/stderr.out")
}

# expect_rc WANT LABEL: the last run_hook's rc; regex arguments must match the
# captured stderr (a "!"-prefixed one must NOT).
expect_rc() {
  local want="$1" label="$2" pat
  shift 2
  if [ "$RC" != "$want" ]; then
    echo "FAIL [$RC≠$want]: $label (stderr: $(tr '\n' ' ' <"$TMP/stderr.out"))"
    fail=1
    return
  fi
  for pat in "$@"; do
    if [ "${pat#!}" != "$pat" ]; then
      if grep -qE -e "${pat#!}" "$TMP/stderr.out"; then
        echo "FAIL [stderr matches /${pat#!}/ but must not]: $label"
        fail=1
        return
      fi
    elif ! grep -qE -e "$pat" "$TMP/stderr.out"; then
      echo "FAIL [stderr misses /$pat/]: $label (stderr: $(tr '\n' ' ' <"$TMP/stderr.out"))"
      fail=1
      return
    fi
  done
  echo "ok   [$RC]: $label"
}

# expect_notice LABEL: rc 0, empty stderr, additionalContext naming the knob.
expect_notice() {
  local label="$1" ctx
  ctx=$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)
  if [ "$RC" = 0 ] && [ -z "$ERR" ] && [ -n "$ctx" ] \
    && jq -e '.hookSpecificOutput | has("permissionDecision") | not' <<<"$OUT" >/dev/null 2>&1 \
    && grep -q "SYG_ASK_QUIET_WINDOW" <<<"$ctx"; then
    echo "ok   [$RC]: $label"
  else
    echo "FAIL [notice]: $label (rc=$RC out='$OUT' err='$ERR')"
    fail=1
  fi
}

# expect_silent LABEL: rc 0, nothing on stdout or stderr.
expect_silent() {
  if [ "$RC" = 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ]; then
    echo "ok   [$RC]: $1"
  else
    echo "FAIL [silent]: $1 (rc=$RC out='$OUT' err='$ERR')"
    fail=1
  fi
}

mkfix "$TMP/stale_user.jsonl" stale_user 120   # a user record too old to open the bypass
mkfix "$TMP/owner.jsonl" owner 10
mkfix "$TMP/oldowner.jsonl" oldowner 45
mkfix "$TMP/enqueue.jsonl" enqueue 5
mkfix "$TMP/answer.jsonl" answer 3
mkfix "$TMP/agent.jsonl" agent 2
mkfix "$TMP/peer.jsonl" peer 2
mkfix "$TMP/task.jsonl" task 2
mkfix "$TMP/meta.jsonl" meta 2
mkfix "$TMP/stop_feedback.jsonl" stop_feedback 2
mkfix "$TMP/compact_summary.jsonl" compact_summary 2
mkfix "$TMP/transcript_only.jsonl" transcript_only 2
mkfix "$TMP/sidechain_answer.jsonl" sidechain_answer 3
mkfix "$TMP/refused_answer.jsonl" refused_answer 1
mkfix "$TMP/agent_enqueue.jsonl" agent_enqueue 2
# The claim canary: the owner-prompt fixture with its content flipped to the
# agent-typed launch shape — the row must flip from pass to deny.
mkfix "$TMP/owner-flipped.jsonl" agent 10

# --- 1. window unset: the feature is off --------------------------------------
run_hook "$TMP/owner.jsonl" ""
expect_rc 0 "unset window: ask passes"

# --- 2. malformed / zero-length window: one notice per session, then off ------
SID=qh-malformed run_hook "$TMP/stale_user.jsonl" "" SYG_ASK_QUIET_WINDOW="bogus"
expect_notice "malformed window: the first call in a session notices"
SID=qh-malformed run_hook "$TMP/stale_user.jsonl" "" SYG_ASK_QUIET_WINDOW="bogus"
expect_silent "malformed window: the second call in the same session is silent"
SID=qh-malformed run_hook "$TMP/stale_user.jsonl" "" SYG_ASK_QUIET_WINDOW="bogus" SYG_ASK_QUIET_NOW="23:30"
expect_silent "malformed window: the feature stays off even in-window"
SID=qh-zero run_hook "$TMP/stale_user.jsonl" "" SYG_ASK_QUIET_WINDOW="08:00-08:00"
expect_notice "zero-length window (start == end) notices as malformed"
SID=qh-other run_hook "$TMP/stale_user.jsonl" "" SYG_ASK_QUIET_WINDOW="bogus"
expect_notice "malformed window: another session notices again"

# HOME and XDG_STATE_HOME unset, or relative XDG_STATE_HOME (state_dir refuses a
# relative value and emits without writing): the malformed-window notice fires
# twice, writes nothing under cwd.
QH_NOHOME="$TMP/qh-no-home-cwd"
mkdir -p "$QH_NOHOME"
QH_PAYLOAD=$(SID=qh-nohome payload "$TMP/stale_user.jsonl" "")
for mode in unset rel; do
  if [ "$mode" = unset ]; then
    extra=()
    label="HOME and XDG_STATE_HOME unset"
  else
    extra=(XDG_STATE_HOME=rel-state)
    label="relative XDG_STATE_HOME"
  fi
  for call in 1 2; do
    OUT=$(
      cd "$QH_NOHOME" || exit 99
      printf '%s' "$QH_PAYLOAD" | env -u HOME -u XDG_STATE_HOME \
        -u SYG_ASK_QUIET_NOW -u SYG_ASK_QUIET_OWNER_ACTIVE_MIN \
        SYG_ASK_QUIET_WINDOW="bogus" ${extra[@]+"${extra[@]}"} bash "$HOOK" 2>"$TMP/stderr.out"
    )
    RC=$?
    ERR=$(cat "$TMP/stderr.out")
    NCASE=$((NCASE + 1))
    expect_notice "malformed window: $label (call $call): notices"
  done
  if [ -z "$(find "$QH_NOHOME" -mindepth 1)" ]; then
    echo "ok   [0]: malformed window: $label wrote nothing under cwd"
  else
    echo "FAIL: malformed window: wrote under cwd: $(find "$QH_NOHOME" -mindepth 1 | tr '\n' ' ')"
    fail=1
  fi
done

# --- 3. window membership ------------------------------------------------------
export SYG_ASK_QUIET_WINDOW="01:00-05:00"
run_hook "$TMP/stale_user.jsonl" "" SYG_ASK_QUIET_NOW="02:00"
expect_rc 2 "in-window non-urgent ask denied (names <END>)" \
  'QUIET HOURS \(ask-quiet-hours, window 01:00-05:00\)' \
  'waits until 05:00 local' \
  'written down until 05:00' \
  'Do NOT substitute PushNotification' \
  'urgent: <why>'
run_hook "$TMP/stale_user.jsonl" "" SYG_ASK_QUIET_NOW="09:00"
expect_rc 0 "out-of-window ask passes"
unset SYG_ASK_QUIET_WINDOW
export SYG_ASK_QUIET_WINDOW="22:00-06:00"
run_hook "$TMP/stale_user.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "midnight-crossing window (22:00-06:00) denies at 23:30 (via SYG_ASK_QUIET_NOW)"
run_hook "$TMP/stale_user.jsonl" "" SYG_ASK_QUIET_NOW="09:00"
expect_rc 0 "midnight-crossing window (22:00-06:00) passes at 09:00 (via SYG_ASK_QUIET_NOW)"
# boundary minutes: start inclusive, end exclusive
run_hook "$TMP/stale_user.jsonl" "" SYG_ASK_QUIET_NOW="22:00"
expect_rc 2 "midnight-crossing window denies at its start minute (22:00)"
run_hook "$TMP/stale_user.jsonl" "" SYG_ASK_QUIET_NOW="06:00"
expect_rc 0 "midnight-crossing window passes at its end minute (06:00)"
# malformed NOW override falls back to the real clock; window 01:00-00:59
# covers every real minute except 00:59, which the probe skips.
run_hook "$TMP/stale_user.jsonl" "" SYG_ASK_QUIET_WINDOW="01:00-00:59" SYG_ASK_QUIET_NOW="bogus"
if [ "$(date +%H:%M)" = "00:59" ]; then
  echo "ok   [skip]: malformed NOW override row skipped at the 00:59 real minute"
else
  expect_rc 2 "malformed SYG_ASK_QUIET_NOW falls back to the real clock"
fi

# --- 4. the urgent escape ------------------------------------------------------
run_hook "$TMP/stale_user.jsonl" "urgent: prod is down" SYG_ASK_QUIET_NOW="23:30"
expect_rc 0 "urgent reason passes"
run_hook "$TMP/stale_user.jsonl" "URGENT: deploy is broken" SYG_ASK_QUIET_NOW="23:30"
expect_rc 0 "urgent reason passes case-insensitively"
run_hook "$TMP/stale_user.jsonl" "urgent" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "urgent without reason denied" \
  'QUIET HOURS \(ask-quiet-hours, window 22:00-06:00\)' \
  'The urgent escape needs the reason'
run_hook "$TMP/stale_user.jsonl" "urgent:" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "urgent with only a colon denied (reason still required)"
run_hook "$TMP/stale_user.jsonl" "not urgent at all" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "a non-urgent source mentioning urgent does not open the escape"
run_hook "$TMP/stale_user.jsonl" "urgently want to know if X" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "word starting with urgent ('urgently ...') does not open the escape" \
  'QUIET HOURS \(ask-quiet-hours, window 22:00-06:00\)' \
  '!The urgent escape needs the reason'

# --- 5. the owner-present bypass -----------------------------------------------
run_hook "$TMP/owner.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 0 "owner prompt 10 minutes ago passes"
run_hook "$TMP/enqueue.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 0 "owner mid-turn enqueue passes"
run_hook "$TMP/answer.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 0 "ask answer passes"
run_hook "$TMP/agent.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "agent-typed launch record does NOT open the bypass"
run_hook "$TMP/peer.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "peer-wrapped enqueue does NOT open the bypass"
run_hook "$TMP/task.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "task-notification record does NOT open the bypass"
run_hook "$TMP/meta.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "isMeta cron wake record does NOT open the bypass"
run_hook "$TMP/stop_feedback.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "Stop hook feedback record does NOT open the bypass"
run_hook "$TMP/compact_summary.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "isCompactSummary record does NOT open the bypass"
run_hook "$TMP/transcript_only.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "isVisibleInTranscriptOnly record does NOT open the bypass"
run_hook "$TMP/sidechain_answer.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "isSidechain ask answer does NOT open the bypass"
run_hook "$TMP/refused_answer.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "refused ask (is_error tool_result) does NOT open the bypass"
run_hook "$TMP/agent_enqueue.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "agent-typed enqueue does NOT open the bypass"
run_hook "$TMP/owner-flipped.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "claim canary: the owner prompt flipped to [agent-typed flips to deny"
run_hook "$TMP/oldowner.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "owner prompt older than the bypass window denies"
run_hook "$TMP/owner.jsonl" "" SYG_ASK_QUIET_NOW="23:30" SYG_ASK_QUIET_OWNER_ACTIVE_MIN=0
expect_rc 2 "SYG_ASK_QUIET_OWNER_ACTIVE_MIN=0 disables the bypass"
run_hook "$TMP/owner.jsonl" "" SYG_ASK_QUIET_NOW="23:30" SYG_ASK_QUIET_OWNER_ACTIVE_MIN=9
expect_rc 2 "a record older than a shortened bypass window denies"
run_hook "$TMP/owner.jsonl" "" SYG_ASK_QUIET_NOW="23:30" SYG_ASK_QUIET_OWNER_ACTIVE_MIN=bogus
expect_rc 0 "a malformed bypass-minutes value falls back to the default 30"

# agy records (TASK-426): raw step records mean presence is unknown; converted ones judge as usual.
printf '%s\n' '{"step_index":0,"type":"USER_INPUT","source":"USER_EXPLICIT","content":"<USER_REQUEST>go</USER_REQUEST>","created_at":"2000-01-01T00:00:00Z"}' >"$TMP/agy-raw.jsonl"
printf '%s\n' '{"agyStep":0,"type":"user","message":{"role":"user","content":[{"type":"text","text":"go"}]},"timestamp":"2000-01-01T00:00:00Z"}' >"$TMP/agy-conv.jsonl"
run_hook "$TMP/agy-raw.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 0 "raw agy step records leave presence unknown: the ask passes"
run_hook "$TMP/agy-conv.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 2 "converted agy records older than the bypass window deny" "QUIET HOURS"

# --- 6. fail-open ---------------------------------------------------------------
run_hook "" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 0 "no transcript_path: ask passes (fail-open)"
run_hook "$TMP/does-not-exist.jsonl" "" SYG_ASK_QUIET_NOW="23:30"
expect_rc 0 "unreadable transcript: ask passes (fail-open)"
printf 'not json\n' | SYG_ASK_QUIET_WINDOW="22:00-06:00" SYG_ASK_QUIET_NOW="23:30" \
  bash "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" = 0 ]; then
  echo "ok   [0]: unparseable input fails open"
else
  echo "FAIL [$got≠0]: unparseable input should exit 0"
  fail=1
fi

# --- 7. run.sh wiring: component disable and the runner python path -------------
P=$(payload "$TMP/stale_user.jsonl" "")
env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_ROLE_HEADLESS -u CLAUDE_CODE_ENTRYPOINT \
  -u SYG_ASK_QUIET_NOW -u SYG_ASK_QUIET_OWNER_ACTIVE_MIN \
  SYG_ASK_QUIET_WINDOW="22:00-06:00" SYG_ASK_QUIET_NOW="23:30" \
  bash "$RUN_SH" ask-quiet-hours >/dev/null 2>"$TMP/stderr.out" <<EOF
$P
EOF
got=$?
if [ "$got" = 2 ] && grep -q "QUIET HOURS" "$TMP/stderr.out"; then
  echo "ok   [2]: run.sh single-hook denies through the runner python path"
else
  echo "FAIL [$got≠2]: run.sh single-hook should deny (stderr: $(tr '\n' ' ' <"$TMP/stderr.out"))"
  fail=1
fi
env -u SYG_PROFILE -u SYG_ENABLE -u SYG_ROLE_HEADLESS -u CLAUDE_CODE_ENTRYPOINT \
  -u SYG_ASK_QUIET_NOW -u SYG_ASK_QUIET_OWNER_ACTIVE_MIN \
  SYG_DISABLE=ask-quiet-hours SYG_ASK_QUIET_WINDOW="22:00-06:00" SYG_ASK_QUIET_NOW="23:30" \
  bash "$RUN_SH" ask-quiet-hours >/dev/null 2>"$TMP/stderr.out" <<EOF
$P
EOF
got=$?
if [ "$got" = 0 ]; then
  echo "ok   [0]: SYG_DISABLE=ask-quiet-hours turns the component off via run.sh"
else
  echo "FAIL [$got≠0]: SYG_DISABLE=ask-quiet-hours should pass via run.sh"
  fail=1
fi

[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
