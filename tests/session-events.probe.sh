#!/bin/bash
# Fixture check for SYG_EVENT_CMD (run.sh syg_emit_events + lib/session_events.py).
#   1. one JSON line per session event: ask-open, handoff-written, pick-named, idle
#   2. what counts as a handoff or a pick follows the handoff-pick-check gate
#   3. nothing for a blocked Stop, a denied ask, another tool, another harness
#   4. every unblocked exit of event mode emits: hooks all disabled, none selected,
#      the merge itself failing
#   5. rc, stdout and stderr are byte-identical with the knob unset, set, failing and
#      slower than the timeout; run.sh does not wait; a slow command's group is killed
#   6. unset starts no helper process
#   7. SYG_EVENT_CMD is refused from a project file and applies from the user file
# Drives run.sh --event in a temp plugin copy with a small events.json: the real
# handoff-pick-check gate, plus fakes under two registered hook names. One row runs
# the shipped tree and manifest.
#
# Usage: tests/session-events.probe.sh   (from anywhere)

set -uo pipefail

HOOKS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/plugins/seyag/hooks"
TMP=$(mktemp -d)
SLOW_PID=""
cleanup() {
  [ -z "$SLOW_PID" ] || kill -KILL -- "-$SLOW_PID" 2>/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT

P="$TMP/plugin"
mkdir -p "$P/hooks" "$TMP/home" "$TMP/proj/.claude" "$TMP/bin" "$TMP/state"
cp "$HOOKS/run.sh" "$HOOKS/components.tsv" "$HOOKS/handoff-pick-check.sh" "$P/hooks/"
cp -R "$HOOKS/lib" "$P/hooks/lib"
cp -R "$HOOKS/../config" "$P/config"

# The fake Stop hook writes to both streams, and blocks as FAKE_BLOCK says.
cat >"$P/hooks/turn-end-shape-gate.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
echo "fake stderr note" >&2
case "${FAKE_BLOCK:-}" in
  exit2) exit 2 ;;
  json) echo '{"decision":"block","reason":"fake block"}' ;;
  *) echo '{"systemMessage":"fake message"}' ;;
esac
EOF
cat >"$P/hooks/ask-quiet-hours.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
case "${FAKE_BLOCK:-}" in
  exit2) echo "no asks" >&2; exit 2 ;;
  json) echo '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"no asks"}}' ;;
esac
EOF
cat >"$P/hooks/events.json" <<'EOF'
{"hooks":{
 "Stop":[{"hooks":[
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" turn-end-shape-gate"},
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" handoff-pick-check"}]}],
 "PreToolUse":[{"matcher":"AskUserQuestion","hooks":[
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" ask-quiet-hours"}]}]}}
EOF

# PATH shims: python3 logs its arguments (6 below); jq fails only the merge pass,
# and only when FAKE_MERGE_FAIL is set (4 below).
PY=$(command -v python3)
JQ=$(command -v jq)
cat >"$TMP/bin/python3" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >>"$TMP/py.log"
exec "$PY" "\$@"
EOF
cat >"$TMP/bin/jq" <<EOF
#!/bin/bash
[ -z "\${FAKE_MERGE_FAIL:-}" ] || [[ " \$* " != *" --arg harness "* ]] || exit 5
exec "$JQ" "\$@"
EOF
chmod +x "$TMP/bin/python3" "$TMP/bin/jq"

EV="$TMP/events.jsonl"
SINK="cat >>'$EV'"

fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }

# run_event PAYLOAD [NAME=value ...] -- RUN.SH-ARGS: sets RC, OUT and MS; stderr goes to $TMP/err.
# OUT is a pipe, so a helper that kept stdout open would hang the read until it exits.
RUNSH="$P/hooks/run.sh"
run_event() {
  local payload=$1 t0
  local -a set=()
  shift
  while [ "$1" != -- ]; do set+=("$1"); shift; done
  shift
  t0=$(date +%s%N)
  OUT=$(printf '%s' "$payload" | env -i PATH="$TMP/bin:$PATH" HOME="$TMP/home" \
    XDG_CACHE_HOME="$TMP/cache" XDG_CONFIG_HOME="$TMP/no-config" XDG_STATE_HOME="$TMP/state" \
    CLAUDE_PROJECT_DIR="$TMP/no-project" "${set[@]+"${set[@]}"}" bash "$RUNSH" "$@" 2>"$TMP/err")
  RC=$?
  MS=$((($(date +%s%N) - t0) / 1000000))
}

# group_running PGID: its members that still run. A killed child nothing has reaped yet is a
# zombie: `kill -0` on the group counts it, so read the process states instead.
group_running() {
  ps -A -o pgid=,pid=,stat=,args= | awk -v g="$1" '$1 == g && $3 !~ /^Z/'
}
# group_stopped PGID: 0 once nothing in it runs (up to 3 s, well short of the command's sleep).
group_stopped() {
  local n=0
  while [ -n "$(group_running "$1")" ]; do
    [ "$n" -lt 30 ] || return 1
    sleep 0.1
    n=$((n + 1))
  done
}

# wait_line SESSION KIND: 0 once that line is in $EV (up to 20 s).
wait_line() {
  local n=0
  while [ "$n" -lt 200 ]; do
    if "$JQ" -e -s --arg s "$1" --arg k "$2" 'any(.[]; .session_id == $s and .kind == $k)' "$EV" >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.1
    n=$((n + 1))
  done
  return 1
}

# lines SESSION: that session's events, "kind=detail" joined by "|", in arrival order.
lines() { "$JQ" -rs --arg s "$1" '[.[] | select(.session_id == $s) | "\(.kind)=\(.detail)"] | join("|")' "$EV" 2>/dev/null; }

# want SESSION LAST-KIND WANT LABEL
want() {
  local got
  wait_line "$1" "$2"
  got=$(lines "$1")
  if [ "$got" = "$3" ]; then ok "$4"; else bad "$4: got '$got' want '$3'"; fi
}

# none SESSION LABEL: that session emitted nothing. A later unblocked Stop goes through
# first, so an earlier helper has had the time a real one needs, and the sink works.
CTL=0
none() {
  local got
  CTL=$((CTL + 1))
  run_event "$(stop "ctl$CTL" "$TMP/none.jsonl" 'done')" SYG_EVENT_CMD="$SINK" -- --event Stop
  if ! wait_line "ctl$CTL" idle; then bad "$2: the control Stop never arrived"; return; fi
  sleep 0.5
  got=$(lines "$1")
  if [ -z "$got" ]; then ok "$2"; else bad "$2: got '$got'"; fi
}

stop() { # SESSION TRANSCRIPT CLOSING [ACTIVE]
  "$JQ" -nc --arg s "$1" --arg t "$2" --arg c "$3" --argjson a "${4:-false}" \
    '{session_id:$s,transcript_path:$t,cwd:"/work/demo",hook_event_name:"Stop",stop_hook_active:$a,last_assistant_message:$c}'
}
ask() { # SESSION TOOL QUESTION
  "$JQ" -nc --arg s "$1" --arg n "$2" --arg q "$3" \
    '{session_id:$s,cwd:"/work/demo",hook_event_name:"PreToolUse",tool_name:$n,
      tool_input:{questions:[{question:$q,header:"H",options:[]},{question:"second?",header:"H",options:[]}]}}'
}
user() { "$JQ" -nc '{type:"user",message:{role:"user",content:"go"}}'; }
write_rec() { # FILE
  "$JQ" -nc --arg f "$1" '{type:"assistant",message:{content:[{type:"tool_use",id:"w1",name:"Write",input:{file_path:$f,content:"## Handoff\nx"}}]}}'
}
bash_rec() { # ID COMMAND
  "$JQ" -nc --arg i "$1" --arg c "$2" '{type:"assistant",message:{content:[{type:"tool_use",id:$i,name:"Bash",input:{command:$c}}]}}'
}
result_rec() { # ID IS_ERROR
  "$JQ" -nc --arg i "$1" --argjson e "$2" '{type:"user",message:{content:[{type:"tool_result",tool_use_id:$i,is_error:$e,content:"r"}]}}'
}

{ user; } >"$TMP/plain.jsonl"
{ user; write_rec /work/demo/HANDOFF.md; } >"$TMP/file.jsonl"
{ user; bash_rec b1 'myrole --set token-value'; bash_rec b2 'fake-pick clear'; result_rec b2 true
  bash_rec b3 'fake-pick compact'; result_rec b3 false; } >"$TMP/cmd.jsonl"
{ user; bash_rec b1 'fake-pick clear'; result_rec b1 true; } >"$TMP/errored.jsonl"
{ user; bash_rec b1 'fake-pick clear'; user; } >"$TMP/earlier.jsonl"
{ user; bash_rec b1 'fake-pick clear'; result_rec b1 false
  bash_rec b2 'myrole --set x'; result_rec b2 false; } >"$TMP/early.jsonl"

# --- 1/2. the kinds ------------------------------------------------------------------
run_event "$(ask a1 AskUserQuestion 'Ship it?')" SYG_EVENT_CMD="$SINK" -- --event PreToolUse
want a1 ask-open 'ask-open=Ship it?' "ask-open: an allowed ask gives its first question"
if "$JQ" -e -s '.[0] | keys_unsorted == ["ts","session_id","cwd","kind","detail"] and .cwd == "/work/demo"
    and (.ts | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"))' "$EV" >/dev/null 2>&1; then
  ok "the line's keys, cwd and UTC ts"
else
  bad "the line's shape: $(head -c 300 "$EV" 2>/dev/null)"
fi
LONG=$(printf 'q%.0s' {1..600})
run_event "$(ask a2 AskUserQuestion "$LONG")" SYG_EVENT_CMD="$SINK" -- --event PreToolUse
want a2 ask-open "ask-open=${LONG:0:500}" "ask-open: the question is cut at 500 characters"

run_event "$(stop s1 "$TMP/plain.jsonl" 'I will keep the old flag.')" SYG_EVENT_CMD="$SINK" -- --event Stop
want s1 idle 'idle=' "idle: a plain Stop, and an ordinary 'keep' outside a handoff turn is no pick"
run_event "$(stop s2 "$TMP/file.jsonl" 'Pick: /clear, and keep the branch.')" SYG_EVENT_CMD="$SINK" -- --event Stop
want s2 idle 'handoff-written=/work/demo/HANDOFF.md|pick-named=clear|idle=' \
  "handoff-written (file) and pick-named from the closing text; a slash command beats 'keep'"
run_event "$(stop s3 "$TMP/file.jsonl" 'Pick: Keep')" SYG_EVENT_CMD="$SINK" -- --event Stop
want s3 idle 'handoff-written=/work/demo/HANDOFF.md|pick-named=keep|idle=' "pick-named: keep on a handoff turn"
run_event "$(stop s4 "$TMP/cmd.jsonl" 'done')" SYG_EVENT_CMD="$SINK" SYG_PICK_CMD=fake-pick SYG_HANDOFF_CMDS='^myrole --set' -- --event Stop
want s4 idle 'handoff-written=|pick-named=compact|idle=' \
  "handoff-written (command: empty detail) and pick-named from the last SYG_PICK_CMD call"
if grep -q token-value "$EV"; then bad "the handoff command's text leaked"; else ok "no command text in any line"; fi
# The retry Stop: the gate has blocked the first one for this pick.
run_event "$(stop s4b "$TMP/early.jsonl" 'done' true)" SYG_EVENT_CMD="$SINK" SYG_PICK_CMD=fake-pick SYG_HANDOFF_CMDS='^myrole --set' -- --event Stop
want s4b idle 'handoff-written=|idle=' "a pick call before the handoff write is no pick, as for the gate"
run_event "$(stop s5 "$TMP/errored.jsonl" 'Recorded.')" SYG_EVENT_CMD="$SINK" SYG_PICK_CMD=fake-pick -- --event Stop
want s5 idle 'idle=' "an errored pick call is no pick"
run_event "$(stop s6 "$TMP/earlier.jsonl" 'Recorded.')" SYG_EVENT_CMD="$SINK" SYG_PICK_CMD=fake-pick -- --event Stop
want s6 idle 'idle=' "an earlier turn's pick call is not this turn's"
run_event "$(stop s7 "$TMP/none.jsonl" 'done')" SYG_EVENT_CMD="$SINK" -- --event Stop
want s7 idle 'idle=' "a missing transcript still gives idle"
BIG=$(printf '%0200000d' 0)
run_event "$(printf '%s' "$BIG" | "$JQ" -Rc '{session_id:"s8",cwd:"/w",stop_hook_active:false,last_assistant_message:.}')" \
  SYG_EVENT_CMD="$SINK" -- --event Stop
want s8 idle 'idle=' "a 200 KB payload reaches the helper whole"

# --- 3. silence ----------------------------------------------------------------------
run_event "$(stop b1 "$TMP/plain.jsonl" 'done')" SYG_EVENT_CMD="$SINK" FAKE_BLOCK=exit2 -- --event Stop
[ "$RC" = 2 ] || bad "fixture: the exit-2 Stop hook did not block (rc $RC)"
none b1 "a Stop blocked by exit 2 emits nothing"
run_event "$(stop b2 "$TMP/plain.jsonl" 'done')" SYG_EVENT_CMD="$SINK" FAKE_BLOCK=json -- --event Stop
[ "$RC" = 2 ] || bad "fixture: the decision-block Stop hook did not block (rc $RC)"
none b2 "a Stop blocked by a JSON decision emits nothing"
# Its own transcript: the gate judges each handoff write once per transcript name.
cp "$TMP/file.jsonl" "$TMP/gate.jsonl"
run_event "$(stop b3 "$TMP/gate.jsonl" 'All done.')" SYG_EVENT_CMD="$SINK" -- --event Stop
[ "$RC" = 2 ] || bad "fixture: the real gate did not block a handoff without a pick (rc $RC)"
none b3 "a Stop the real handoff-pick-check blocks emits nothing"
run_event "$(stop b3 "$TMP/gate.jsonl" 'Pick: /compact' true)" SYG_EVENT_CMD="$SINK" -- --event Stop
want b3 idle 'handoff-written=/work/demo/HANDOFF.md|pick-named=compact|idle=' "its retry Stop emits each line once"
run_event "$(ask d1 AskUserQuestion 'Ship it?')" SYG_EVENT_CMD="$SINK" FAKE_BLOCK=json -- --event PreToolUse
[ "$RC" = 2 ] || bad "fixture: the denied ask was not blocked (rc $RC)"
none d1 "a denied ask emits nothing"
run_event "$(ask d2 AskUserQuestion 'Ship it?')" SYG_EVENT_CMD="$SINK" FAKE_BLOCK=exit2 -- --event PreToolUse
none d2 "an ask blocked by exit 2 emits nothing"
run_event "$(ask d3 Bash 'Ship it?')" SYG_EVENT_CMD="$SINK" -- --event PreToolUse
none d3 "another tool's PreToolUse emits nothing"
run_event '{"session_id":"g1","hook_event_name":"Stop"}' SYG_EVENT_CMD="$SINK" -- --harness agy --event Stop
none g1 "the agy harness emits nothing"

# --- 4. every unblocked exit ---------------------------------------------------------
run_event "$(stop e1 "$TMP/plain.jsonl" 'done')" SYG_EVENT_CMD="$SINK" SYG_DISABLE=turn-end-shape-gate,handoff-pick-check -- --event Stop
[ -z "$OUT" ] || bad "fixture: a disabled Stop hook still ran ('$OUT')"
want e1 idle 'idle=' "every Stop hook disabled: idle is still emitted"
run_event "$(stop e2 "$TMP/plain.jsonl" 'done')" SYG_EVENT_CMD="$SINK" -- --event Stop --only no-such-hook
want e2 idle 'idle=' "no hook selected: idle is still emitted"
run_event "$(stop e3 "$TMP/plain.jsonl" 'done')" SYG_EVENT_CMD="$SINK" FAKE_MERGE_FAIL=1 -- --event Stop
[ -z "$OUT" ] || bad "fixture: the merge pass did not fail ('$OUT')"
want e3 idle 'idle=' "the merge failing without a block: idle is still emitted"
run_event "$(stop e4 "$TMP/plain.jsonl" 'done')" SYG_EVENT_CMD="$SINK" FAKE_MERGE_FAIL=1 FAKE_BLOCK=exit2 -- --event Stop
[ "$RC" = 2 ] || bad "fixture: the failed merge lost the block (rc $RC)"
none e4 "the merge failing with a block emits nothing"
RUNSH="$HOOKS/run.sh"
run_event "$(stop e5 "$TMP/plain.jsonl" 'done')" SYG_EVENT_CMD="$SINK" -- --event Stop
RUNSH="$P/hooks/run.sh"
want e5 idle 'idle=' "the shipped tree and manifest emit idle (rc $RC)"

# --- 5/6. identical behaviour, promptness, the timeout -------------------------------
same() { # LABEL
  if [ "$RC" = "$RC0" ] && [ "$OUT" = "$OUT0" ] && cmp -s "$TMP/err" "$TMP/err0"; then
    ok "$1: rc, stdout and stderr identical to unset"
  else
    bad "$1: rc $RC/$RC0, stdout '$OUT'/'$OUT0', stderr '$(cat "$TMP/err")'/'$(cat "$TMP/err0")'"
  fi
}
: >"$TMP/py.log"
run_event "$(stop u1 "$TMP/file.jsonl" 'Pick: /clear')" -- --event Stop
RC0=$RC OUT0=$OUT
cp "$TMP/err" "$TMP/err0"
sleep 0.5
if [ ! -s "$TMP/py.log" ]; then
  bad "fixture: the python3 shim saw no call, so the unset row proves nothing"
elif grep -q session_events "$TMP/py.log"; then
  bad "unset: the helper was started"
else
  ok "unset: no helper process is started"
fi
[ -n "$OUT0" ] && [ -s "$TMP/err0" ] || bad "fixture: the unset run is empty on a stream, so identity proves little"
run_event "$(stop u2 "$TMP/file.jsonl" 'Pick: /clear')" SYG_EVENT_CMD='  ' -- --event Stop
sleep 0.5
if grep -q session_events "$TMP/py.log"; then bad "blank value: the helper was started"; else ok "a blank value is unset"; fi

run_event "$(stop i1 "$TMP/file.jsonl" 'Pick: /clear')" SYG_EVENT_CMD="$SINK" -- --event Stop
wait_line i1 idle || bad "i1: no idle line"
if grep -q session_events "$TMP/py.log"; then ok "control: the shim sees the helper when the knob is set"; else bad "the shim missed the helper"; fi
same "working command"
run_event "$(stop i2 "$TMP/file.jsonl" 'Pick: /clear')" SYG_EVENT_CMD="$SINK; echo noise; echo noise >&2; exit 3" -- --event Stop
want i2 idle 'handoff-written=/work/demo/HANDOFF.md|pick-named=clear|idle=' "a failing command still gets every line"
sleep 0.3
same "failing, noisy command"
run_event "$(stop i3 "$TMP/file.jsonl" 'Pick: /clear')" \
  SYG_EVENT_CMD="IFS= read -r l; case \$l in *handoff-written*) echo \$\$ >'$TMP/slow.pid'; sleep 20; echo late >'$TMP/late' ;; *) printf '%s\n' \"\$l\" >>'$EV' ;; esac" \
  -- --event Stop
if [ "$MS" -lt 4000 ]; then ok "slow command: run.sh returns without waiting"; else bad "slow command: run.sh took $MS ms"; fi
want i3 idle 'pick-named=clear|idle=' "slow command: killed at the timeout, the later lines still go out"
same "slow command"
SLOW_PID=$(cat "$TMP/slow.pid" 2>/dev/null)
if [ -z "$SLOW_PID" ]; then
  bad "slow command: it never started"
elif ! group_stopped "$SLOW_PID"; then
  bad "slow command: its process group outlived the timeout: $(group_running "$SLOW_PID" | tr '\n' ';')"
else
  ok "slow command: its whole process group is gone"
  SLOW_PID=""
fi

# --- 7. scope ------------------------------------------------------------------------
printf 'syg_event_cmd = "cat >>%s"\n' "$EV" >"$TMP/proj/.claude/seyag.toml"
run_event "$(stop c1 "$TMP/plain.jsonl" 'done')" CLAUDE_PROJECT_DIR="$TMP/proj" -- --event Stop
WANT="seyag config: $TMP/proj/.claude/seyag.toml: line 1: 'SYG_EVENT_CMD' cannot be set from project scope (command-execution knob)"
if grep -qxF "$WANT" "$TMP/err"; then ok "a project file's SYG_EVENT_CMD is refused by name"; else bad "project refusal: stderr '$(cat "$TMP/err")'"; fi
none c1 "a project file's SYG_EVENT_CMD never runs"
mkdir -p "$TMP/config/seyag"
printf 'syg_event_cmd = "cat >>%s"\n' "$EV" >"$TMP/config/seyag/config.toml"
run_event "$(stop c2 "$TMP/plain.jsonl" 'done')" XDG_CONFIG_HOME="$TMP/config" -- --event Stop
want c2 idle 'idle=' "the user file's SYG_EVENT_CMD applies"
run_event "$(stop c3 "$TMP/plain.jsonl" 'done')" XDG_CONFIG_HOME="$TMP/config" -- --event Stop --only no-such-hook
want c3 idle 'idle=' "the user file applies at the no-hook-selected exit too"

exit $fail
