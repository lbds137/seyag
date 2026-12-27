#!/usr/bin/env bash
# shellcheck disable=SC2034  # want_sha, out, PREFAIL, PREMATCH are read inside the eval'd check strings
# Hermetic probe for .claude/hooks/cloud-guard.sh (vendored byte-identical from the canonical upstream; re-vendor = re-copy plus update `want_sha` below in the same PR) and its three settings.json registrations:
# a stub gate (CLOUD_GUARD_GATE_CMD), a throwaway state dir, hook input JSON on stdin. Nothing is fetched.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
G="$ROOT/.claude/hooks/cloud-guard.sh"
T=$(mktemp -d); trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
pass=0; fail=0
ok() { pass=$((pass + 1)); echo "ok:   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL: $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
want_sha=f4ad6c1b8815eaa86642c3752fcbe8b7be5593e24f8359167078b7da15a4888f
check "vendored body is byte-identical to the canonical (sha256 pinned)" '[ "$(sha256sum <"$G" | cut -d" " -f1)" = "$want_sha" ]'
# Bounded wait for the gate stub to have started (it logs its argv on entry): 200 × 0.05 s, then FAIL.
waitgate() { local i=0; until [ -s "$GATE_LOG" ] || [ $i -ge 200 ]; do sleep 0.05; i=$((i + 1)); done; [ -s "$GATE_LOG" ] || bad "the gate never started: $GATE_LOG empty after 200 waits"; }

mkdir -p "$T/stub" "$T/proj"
# Gate stub: logs its argv (one line per call), prints and exits per GATE_MODE.
cat >"$T/stub/gate" <<'S'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$GATE_LOG"
case "${GATE_MODE:-go}" in
  go) echo "cloud-gate: go week=10% gate 75% (reading 1 min old)" ;;
  stop) echo "cloud-gate: stop: week=77% gate 75% (reading 1 min old)"; exit 1 ;;
  stopcreds) echo "cloud-gate: stop: origin fetch failed: https://user:secret@example.invalid/x.git Bearer abcdef123456 BEARER ab+cd/tailone= bearer ab~tailtwo Bearer 42|tailthree Bearer id:tailfour%2B glpat-1234567890abcd xoxb-1234567890abcd"; exit 1 ;;
  goexit1) echo "cloud-gate: go week=10%"; exit 1 ;;
  silent0) exit 0 ;;
  slow) sleep 2; echo "cloud-gate: go week=10% (slow)" ;;
  slow5) sleep 11; echo "cloud-gate: go week=10% gate 75% (slow5)" ;;
  slowstop) sleep 11; echo "cloud-gate: stop: week=77% gate 75% (slowstop)"; exit 1 ;;
  gone) echo "cloud-gate: gone" ;;
  errgo) echo "cloud-gate: go week=10%" >&2 ;;
  noisego) echo "warning: noise" >&2; echo "cloud-gate: go week=10%" ;;
  tabgo) printf 'cloud-gate: go week=10%%\tx\n' ;;
  hang) sleep 30 >/dev/null 2>&1; echo "cloud-gate: go week=10% (late)" ;;
esac
S
chmod +x "$T/stub/gate"
export GATE_LOG="$T/gate.log" CLOUD_GUARD_GATE_CMD="$T/stub/gate" CLAUDE_PROJECT_DIR="$T/proj"

n=0
fresh() { n=$((n + 1)); export CLOUD_GUARD_STATE="$T/state$n"; : >"$GATE_LOG"; }
hin() { printf '{"session_id":"%s","hook_event_name":"%s","tool_name":"Bash"%s}' "$1" "$2" "${3:-}"; }
pre() { hin "$1" PreToolUse | CLAUDE_CODE_REMOTE=true bash "$G" --pre-tool-use; }
calls() { wc -l <"$GATE_LOG" | tr -d ' '; }

# --- off the VM: nothing at all
fresh
out=$(hin s1 PreToolUse | env -u CLAUDE_CODE_REMOTE bash "$G" --pre-tool-use); rc=$?
check "not remote: exit 0, no output, gate not run, no state" '[ $rc -eq 0 ] && [ -z "$out" ] && [ "$(calls)" = 0 ] && [ ! -e "$CLOUD_GUARD_STATE" ]'

# --- go: first call judges and allows silently; later calls reuse the record
fresh
out=$(pre s1); rc=$?
check "go: exit 0 with no output (normal permission flow)" '[ $rc -eq 0 ] && [ -z "$out" ]'
check "go: allow recorded" 'grep -q "^allow	" "$CLOUD_GUARD_STATE/s1.decision"'
check "go: no launch class = implementation (strict)" '[ "$(cat "$GATE_LOG")" = "--class implementation" ]'
pre s1 >/dev/null
check "go: second call reuses the record (gate ran once)" '[ "$(calls)" = 1 ]'
check "guard copies itself and cloud-gate into the state dir" 'cmp -s "$G" "$CLOUD_GUARD_STATE/cloud-guard" && cmp -s "$ROOT/.claude/hooks/cloud-gate.sh" "$CLOUD_GUARD_STATE/cloud-gate"'
check "a new state dir is created mode 700" '[ "$(stat -c %a "$CLOUD_GUARD_STATE")" = 700 ]'
# A state dir under a missing parent: the parent is made, the state dir itself still 700.
export CLOUD_GUARD_STATE="$T/deep/a/state"; : >"$GATE_LOG"
out=$(pre s1n); rc=$?
check "state dir under a missing parent: created, mode 700, allowed" '[ $rc -eq 0 ] && [ "$(stat -c %a "$CLOUD_GUARD_STATE")" = 700 ] && grep -q "^allow	" "$CLOUD_GUARD_STATE/s1n.decision"'
# An existing state dir keeps its mode (creation-only, as before).
fresh; mkdir -m 755 "$CLOUD_GUARD_STATE"
pre s1e >/dev/null; rc=$?
check "existing state dir: mode untouched, allowed" '[ $rc -eq 0 ] && [ "$(stat -c %a "$CLOUD_GUARD_STATE")" = 755 ]'

# A deny is the blocking exit: 2, with the reason on stderr and nothing on stdout.
denied() { [ "$rc" -eq 2 ] && [ -z "$so" ] && grep -q '^cloud-guard: deny: ' <<<"$se"; }
run_pre() { so=$(pre "$1" 2>"$T/se"); rc=$?; se=$(cat "$T/se"); }

# --- stop: a deny quoting the gate line, cached
fresh
GATE_MODE=stop run_pre s2
check "stop: exit 2, deny reason on stderr, stdout empty" denied
check "stop: reason quotes the gate line and says push nothing" 'printf "%s" "$se" | grep -q "cloud-gate: stop: week=77%" && printf "%s" "$se" | grep -q "push nothing"'
GATE_MODE=go run_pre s2
check "stop: deny is cached (a later go reading does not unlock the session)" 'denied && [ "$(calls)" = 1 ]'

# --- the go line and exit 0 must both hold
fresh
GATE_MODE=goexit1 run_pre s3
check "go line with non-zero exit: deny" denied
fresh
GATE_MODE=silent0 run_pre s3
check "exit 0 with no go line: deny" 'denied && printf "%s" "$se" | grep -q "printed nothing"'
fresh
GATE_MODE=gone run_pre s3
check "a prefix lookalike (cloud-gate: gone): deny" denied
fresh
GATE_MODE=tabgo run_pre s3
check "a go line carrying a tab (matched before display clean-up): deny" denied
fresh
GATE_MODE=errgo run_pre s3
check "go only on stderr, stdout empty: deny, stderr quoted" 'denied && printf "%s" "$se" | grep -q "stderr: cloud-gate: go"'
fresh
GATE_MODE=hang CLOUD_GUARD_GATE_S=1 run_pre s3
check "a gate that outlives its budget: deny (exit 124 recorded)" 'denied && grep -q "(exit 124)" "$CLOUD_GUARD_STATE/s3.decision"'
# The gate budget plus the marker push must fit the hook's 120 s, so the seam caps at 95 (gate 99 + push 25
# already exceeds it); 95 itself is accepted, 96 is not, and a refused seam runs no gate at all.
fresh
out=$(GATE_MODE=go CLOUD_GUARD_GATE_S=95 pre s3d 2>&1); rc=$?
check "CLOUD_GUARD_GATE_S 95 (the cap): accepted, judges" '[ $rc -eq 0 ] && [ -z "$out" ] && [ "$(calls)" = 1 ]'
fresh
GATE_MODE=go CLOUD_GUARD_GATE_S=96 pre s3e >/dev/null 2>"$T/se"; rc=$?
check "CLOUD_GUARD_GATE_S 96 (past the 95 cap): exit 2, gate not run" '[ $rc -eq 2 ] && [ "$(calls)" = 0 ] && grep -q "must be 1 to 95" "$T/se"'
fresh
out=$(GATE_MODE=noisego pre s3); rc=$?
check "stderr noise beside a go on stdout: allow" '[ $rc -eq 0 ] && [ -z "$out" ] && grep -q "^allow	[0-9]*	cloud-gate: go week" "$CLOUD_GUARD_STATE/s3.decision"'
fresh
big=$(head -c 300000 /dev/zero | tr '\0' a)
out=$(printf '{"session_id":"s3b","tool_name":"Write","tool_input":{"content":"%s"}}' "$big" | CLAUDE_CODE_REMOTE=true bash "$G" --pre-tool-use); rc=$?
check "300 KB tool_input (past the argv limit): parsed, allowed" '[ $rc -eq 0 ] && [ -z "$out" ] && grep -q "^allow	" "$CLOUD_GUARD_STATE/s3b.decision"'
printf '["s3c"]' | CLAUDE_CODE_REMOTE=true bash "$G" --pre-tool-use >/dev/null 2>&1; rc=$?
check "JSON that is not an object: exit 2" '[ $rc -eq 2 ]'

# --- class from the launcher prompt (UserPromptSubmit), first prompt only, before any decision
fresh
printf '{"session_id":"s4","hook_event_name":"UserPromptSubmit","prompt":"# Cloud unit: x\\nLaunch class: test-only\\nLaunch class: implementation\\n"}' \
  | CLAUDE_CODE_REMOTE=true bash "$G" --user-prompt-submit; rc=$?
check "UserPromptSubmit: exit 0, first class line recorded" '[ $rc -eq 0 ] && [ "$(cat "$CLOUD_GUARD_STATE/s4.class")" = test-only ]'
pre s4 >/dev/null
check "test-only class reaches the gate" '[ "$(cat "$GATE_LOG")" = "--class test-only" ]'
printf '{"session_id":"s4","prompt":"Launch class: implementation"}' | CLAUDE_CODE_REMOTE=true bash "$G" --user-prompt-submit
check "a later prompt does not change the class" '[ "$(cat "$CLOUD_GUARD_STATE/s4.class")" = test-only ]'
fresh
printf '{"session_id":"s5","prompt":"Launch class: everything"}' | CLAUDE_CODE_REMOTE=true bash "$G" --user-prompt-submit; rc=$?
pre s5 >/dev/null
check "unknown class word: nothing recorded, judged implementation" '[ $rc -eq 0 ] && [ ! -e "$CLOUD_GUARD_STATE/s5.class" ] && [ "$(cat "$GATE_LOG")" = "--class implementation" ]'
fresh
printf 'not json' | CLAUDE_CODE_REMOTE=true bash "$G" --user-prompt-submit >/dev/null 2>&1; rc=$?
check "UserPromptSubmit on bad input: exit 2 (the settings command maps it to || true)" '[ $rc -eq 2 ]'

# --- fail closed: every broken input blocks (exit 2)
fresh
printf 'not json' | CLAUDE_CODE_REMOTE=true bash "$G" --pre-tool-use >/dev/null 2>&1; rc=$?
check "bad JSON: exit 2" '[ $rc -eq 2 ]'
printf '{"hook_event_name":"PreToolUse"}' | CLAUDE_CODE_REMOTE=true bash "$G" --pre-tool-use >/dev/null 2>&1; rc=$?
check "no session_id: exit 2" '[ $rc -eq 2 ]'
hin "../x" PreToolUse | CLAUDE_CODE_REMOTE=true bash "$G" --pre-tool-use >/dev/null 2>&1; rc=$?
check "path-shaped session_id: exit 2" '[ $rc -eq 2 ] && [ ! -e "$T/x.decision" ]'
hin s6 PreToolUse | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR='' bash "$G" --pre-tool-use >/dev/null 2>&1; rc=$?
check "CLAUDE_PROJECT_DIR unset: exit 2, no record" '[ $rc -eq 2 ] && [ ! -e "$CLOUD_GUARD_STATE/s6.decision" ]'
mkdir -p "$T/ro" && chmod 500 "$T/ro"
hin s7 PreToolUse | CLAUDE_CODE_REMOTE=true CLOUD_GUARD_STATE="$T/ro/state" bash "$G" --pre-tool-use >/dev/null 2>&1; rc=$?
[ "$(id -u)" = 0 ] && ok "unwritable state dir: skipped as root" || check "unwritable state dir: exit 2" '[ $rc -eq 2 ]'
fresh
pre s8 >/dev/null; printf 'maybe\t1\tx\n' >"$CLOUD_GUARD_STATE/s8.decision"
pre s8 >/dev/null 2>&1; rc=$?
check "corrupt decision record: exit 2" '[ $rc -eq 2 ]'
fresh
hin s9 PreToolUse | CLAUDE_CODE_REMOTE=true env -u CLOUD_GUARD_GATE_CMD bash -c 'cp "$1" "$2/cloud-guard" && bash "$2/cloud-guard" --pre-tool-use' _ "$G" "$T/proj" >/dev/null 2>&1; rc=$?
check "no cloud-gate beside the guard: exit 2" '[ $rc -eq 2 ] && [ ! -e "$CLOUD_GUARD_STATE/s9.decision" ]'
rm -f "$T/proj/cloud-guard"

# --- parallel calls: one judgment
fresh
( GATE_MODE=slow pre p1 >/dev/null ) & ( GATE_MODE=slow pre p1 >/dev/null ) & ( GATE_MODE=slow pre p1 >/dev/null ) & wait
check "three parallel first calls: gate ran once, all allowed" '[ "$(calls)" = 1 ] && grep -q "^allow	" "$CLOUD_GUARD_STATE/p1.decision"'

# --- SessionStart: a continuing session is not re-judged (cloud-gate's fleet rule); a record that exists stands
fresh
printf '{"session_id":"c1","source":"compact"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start; rc=$?
check "SessionStart compact with no record: allow recorded" '[ $rc -eq 0 ] && grep -q "^allow	.*continuing session (compact)" "$CLOUD_GUARD_STATE/c1.decision"'
out=$(GATE_MODE=stop pre c1); rc=$?
check "continuing session: a stop reading does not deny it (gate not run)" '[ $rc -eq 0 ] && [ -z "$out" ] && [ "$(calls)" = 0 ]'
pre c4 >/dev/null; : >"$GATE_LOG"
printf '{"session_id":"c4","source":"compact"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
out=$(GATE_MODE=stop pre c4); rc=$?
check "compaction after an allow: the allow stands, not re-judged" '[ $rc -eq 0 ] && [ -z "$out" ] && [ "$(calls)" = 0 ]'
printf '{"session_id":"c2","source":"startup"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
check "SessionStart startup: no record (the first tool call judges)" '[ ! -e "$CLOUD_GUARD_STATE/c2.decision" ]'
printf '{"session_id":"c6","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
check "SessionStart clear: needs-judgment sentinel, not an exemption (TASK-514)" 'grep -q "^needs-judgment	" "$CLOUD_GUARD_STATE/c6.decision"'
GATE_MODE=stop pre c6 >/dev/null; rc=$?
check "clear then a stop reading: the first tool call is denied" '[ $rc -ne 0 ] && grep -q "^deny	" "$CLOUD_GUARD_STATE/c6.decision"'
# A clear ends the unit's decision: an earlier record (allow or deny) is replaced by the sentinel and the
# first tool call judges afresh (council review: the same-session-id case). The sentinel is a record, so a
# compact or resume right after the clear cannot write the continuing-session allow into the gap.
pre c7 >/dev/null
printf '{"session_id":"c7","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
check "clear after an allow: the allow no longer stands" 'grep -q "^needs-judgment	" "$CLOUD_GUARD_STATE/c7.decision"'
GATE_MODE=stop pre c7 >/dev/null; rc=$?
check "clear after an allow, a stop reading now: denied afresh" '[ $rc -ne 0 ] && grep -q "^deny	" "$CLOUD_GUARD_STATE/c7.decision"'
GATE_MODE=stop pre c8 >/dev/null
printf '{"session_id":"c8","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
check "clear after a deny: the deny no longer stands" 'grep -q "^needs-judgment	" "$CLOUD_GUARD_STATE/c8.decision"'
pre c8 >/dev/null; rc=$?
check "clear after a deny, a go reading now: allowed afresh" '[ $rc -eq 0 ] && grep -q "^allow	" "$CLOUD_GUARD_STATE/c8.decision"'
for src9 in compact resume; do
  printf '{"session_id":"c9","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
  printf '{"session_id":"c9","source":"%s"}' "$src9" | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
  check "$src9 after a clear: the sentinel stands, no exempt allow" 'grep -q "^needs-judgment	" "$CLOUD_GUARD_STATE/c9.decision"'
  GATE_MODE=stop pre c9 >/dev/null; rc=$?
  check "$src9 after a clear, a stop reading: denied (judged afresh)" '[ $rc -ne 0 ] && grep -q "^deny	" "$CLOUD_GUARD_STATE/c9.decision"'
done
# A clear that can't take the session lock reports exit 2 — but the re-judgment mark was written before the
# lock, so the old allow stands only until the next tool call, which judges afresh (council round 3: exit 2
# reports the failure, the mark does the revoking).
pre c10 >/dev/null
mkdir -p "$CLOUD_GUARD_STATE"; RDY="$T/c10-ready"; rm -f "$RDY"
( flock "$CLOUD_GUARD_STATE/c10.lock" bash -c "echo ready >>'$RDY'; sleep 12" ) & holder=$!
i=0; until [ -e "$RDY" ] || [ $i -ge 100 ]; do sleep 0.05; i=$((i + 1)); done
printf '{"session_id":"c10","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start 2>"$T/c10.err"; rc=$?
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
check "clear with the session lock held: exit 2, naming the mark, which stands" \
  '[ -e "$RDY" ] && [ $rc -eq 2 ] && grep -q "the re-judgment mark stands" "$T/c10.err" && [ -e "$CLOUD_GUARD_STATE/c10.pending" ]'
GATE_MODE=stop pre c10 >/dev/null; rc=$?
check "after a failed clear the next tool call judges afresh: the old allow does not survive" \
  '[ $rc -ne 0 ] && grep -q "^deny	" "$CLOUD_GUARD_STATE/c10.decision" && [ ! -e "$CLOUD_GUARD_STATE/c10.pending" ]'
# --- /clear resets the launch class with the unit (council round 3): the new unit's own prompt line
# --- registers; without one it judges implementation, the strict class — a stale test-only class must not
# --- loosen the new unit's judgment (the TASK-514 motivating failure ran on the wrong class's gate).
fresh
printf '{"session_id":"x1","prompt":"Launch class: test-only"}' | CLAUDE_CODE_REMOTE=true bash "$G" --user-prompt-submit
pre x1 >/dev/null
check "test-only launch: judged test-only" '[ "$(cat "$GATE_LOG")" = "--class test-only" ]'
printf '{"session_id":"x1","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
check "clear resets the launch class with the unit" '[ ! -e "$CLOUD_GUARD_STATE/x1.class" ]'
pre x1 >/dev/null; rc=$?
check "the new unit with no prompt line judges implementation (strict)" '[ $rc -eq 0 ] && [ "$(tail -n1 "$GATE_LOG")" = "--class implementation" ]'
printf '{"session_id":"x2","prompt":"Launch class: test-only"}' | CLAUDE_CODE_REMOTE=true bash "$G" --user-prompt-submit
printf '{"session_id":"x2","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
printf '{"session_id":"x2","prompt":"Launch class: test-only"}' | CLAUDE_CODE_REMOTE=true bash "$G" --user-prompt-submit
check "the new unit's own prompt line registers after the clear" '[ "$(cat "$CLOUD_GUARD_STATE/x2.class")" = test-only ]'
pre x2 >/dev/null
check "the re-registered class reaches the gate" '[ "$(tail -n1 "$GATE_LOG")" = "--class test-only" ]'
# --- parallel first calls after a clear: one fresh judgment, every caller allowed on it
fresh
pre q1 >/dev/null
printf '{"session_id":"q1","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
: >"$GATE_LOG"
( GATE_MODE=slow pre q1 >/dev/null; echo $? >"$T/q1a" ) & ( GATE_MODE=slow pre q1 >/dev/null; echo $? >"$T/q1b" ) & ( GATE_MODE=slow pre q1 >/dev/null; echo $? >"$T/q1c" ) & wait
check "parallel first calls after a clear: gate ran once, every caller allowed" \
  '[ "$(calls)" = 1 ] && [ "$(cat "$T/q1a")" = 0 ] && [ "$(cat "$T/q1b")" = 0 ] && [ "$(cat "$T/q1c")" = 0 ] && grep -q "^allow	" "$CLOUD_GUARD_STATE/q1.decision"'
# --- a /clear whose 5 s lock wait loses to a judging call writes its mark and loses nothing: the
# --- judgment that started WITHOUT the mark must not consume it — the next tool call judges afresh.
# --- slow5 holds the lock past the clear's 5 s wait, so the clear times out mid-gate with only its mark.
fresh
( GATE_MODE=slow5 pre w1 >/dev/null ) & wjob=$!
waitgate   # the gate has started: past the mark capture, inside the 11 s gate
printf '{"session_id":"w1","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start 2>/dev/null; crc=$?
wait "$wjob"
check "a clear losing the lock race mid-judgment: exit 2 (its 5 s wait lost to the gate)" '[ "$crc" -eq 2 ]'
check "its mark survives the judgment that never saw it" '[ -e "$CLOUD_GUARD_STATE/w1.pending" ] && grep -q "^allow	" "$CLOUD_GUARD_STATE/w1.decision"'
GATE_MODE=stop pre w1 >/dev/null; rc=$?
check "the next tool call judges afresh on the surviving mark" '[ $rc -ne 0 ] && grep -q "^deny	" "$CLOUD_GUARD_STATE/w1.decision" && [ ! -e "$CLOUD_GUARD_STATE/w1.pending" ]'
# --- a second /clear racing the same judgment: the judgment consumes only the EXACT mark it started
# --- with (identity, not existence). clear A runs with the lock held elsewhere: it writes its mark and
# --- loses the wait. The judgment then starts holding that mark's identity; clear B rewrites the mark
# --- mid-gate. An existence-only capture would rm clear B's mark and let its unit inherit the allow.
fresh
mkdir -p "$CLOUD_GUARD_STATE"; flock "$CLOUD_GUARD_STATE/y1.lock" sleep 12 & yholder=$!
sleep 1
printf '{"session_id":"y1","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start 2>/dev/null; acrc=$?
kill "$yholder" 2>/dev/null; wait "$yholder" 2>/dev/null
check "clear A with the lock held elsewhere: exit 2, mark left standing" '[ "$acrc" -eq 2 ] && [ -e "$CLOUD_GUARD_STATE/y1.pending" ]'
( GATE_MODE=slow5 pre y1 >/dev/null ) & yjob=$!
waitgate   # the judgment holds clear A's mark identity, gate in flight
printf '{"session_id":"y1","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start 2>/dev/null; bcrc=$?
wait "$yjob"
check "clear B mid-gate: exit 2 (its wait lost to the gate), its rewritten mark survives the judgment" \
  '[ "$bcrc" -eq 2 ] && [ -e "$CLOUD_GUARD_STATE/y1.pending" ] && grep -q "^allow	" "$CLOUD_GUARD_STATE/y1.decision"'
GATE_MODE=stop pre y1 >/dev/null; rc=$?
check "the next tool call judges afresh on clear B's mark" '[ $rc -ne 0 ] && grep -q "^deny	" "$CLOUD_GUARD_STATE/y1.decision" && [ ! -e "$CLOUD_GUARD_STATE/y1.pending" ]'
GATE_MODE=stop pre c3 >/dev/null
printf '{"session_id":"c3","source":"resume"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
check "SessionStart resume after a deny: the deny stands" 'grep -q "^deny	" "$CLOUD_GUARD_STATE/c3.decision"'
# A judging call holds the session lock: SessionStart waits, can't take it, and writes nothing (so it can
# never overwrite the deny that call is about to publish).
mkdir -p "$CLOUD_GUARD_STATE"; flock "$CLOUD_GUARD_STATE/c5.lock" sleep 12 & holder=$!
sleep 1
printf '{"session_id":"c5","source":"compact"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start 2>/dev/null; rc=$?
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
check "SessionStart with the session lock held: exit 2, nothing recorded" '[ $rc -eq 2 ] && [ ! -e "$CLOUD_GUARD_STATE/c5.decision" ]'

# --- SessionStart clear: a /clear starts a new unit on the cloud too — the sentinel is recorded, the
# --- launch class resets with it, and the session's next tool call judges afresh
fresh
printf '{"session_id":"k1","prompt":"Launch class: test-only"}' | CLAUDE_CODE_REMOTE=true bash "$G" --user-prompt-submit >/dev/null
printf '{"session_id":"k1","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start >/dev/null; rc=$?
check "SessionStart clear: sentinel recorded, stale launch class reset" \
  '[ $rc -eq 0 ] && grep -q "^needs-judgment	" "$CLOUD_GUARD_STATE/k1.decision" && [ ! -e "$CLOUD_GUARD_STATE/k1.class" ] && [ ! -e "$CLOUD_GUARD_STATE/k1.pending" ]'
pre k1 >/dev/null
check "the next tool call after the clear judges implementation" '[ "$(tail -n1 "$GATE_LOG")" = "--class implementation" ] && grep -q "^allow	" "$CLOUD_GUARD_STATE/k1.decision"'

# --- --status (run by the launcher prompt as an ordinary command)
fresh
out=$(bash "$G" --status); rc=$?
check "status, no state dir: exit 1, says not registered" '[ $rc -eq 1 ] && printf "%s" "$out" | grep -q "registered"'
pre st1 >/dev/null
out=$(bash "$G" --status); rc=$?
check "status after an allow: exit 0, allow line" '[ $rc -eq 0 ] && printf "%s" "$out" | grep -q "^cloud-guard: allow: cloud-gate: go"'
GATE_MODE=stop pre st2 >/dev/null
out=$(bash "$G" --status); rc=$?
check "status, newest record a deny: exit 1" '[ $rc -eq 1 ] && printf "%s" "$out" | grep -q "^cloud-guard: deny:"'
fresh
pre st3 >/dev/null; touch -d '-20 minutes' "$CLOUD_GUARD_STATE/st3.decision"
out=$(bash "$G" --status); rc=$?
check "status, only a stale record (snapshot leftover): exit 1" '[ $rc -eq 1 ]'
touch -d '-5 minutes' "$CLOUD_GUARD_STATE/st3.decision"
out=$(bash "$G" --status); rc=$?
check "status, a 5-minute-old allow (past the 60 s default): exit 1" '[ $rc -eq 1 ]'
pre st3 >/dev/null
out=$(bash "$G" --status); rc=$?
check "an allowed tool call re-touches its record: status exit 0" '[ $rc -eq 0 ]'
fresh
GATE_MODE=stop pre st4 >/dev/null; pre st5 >/dev/null; touch -d '-5 minutes' "$CLOUD_GUARD_STATE/st5.decision"; touch "$CLOUD_GUARD_STATE/st4.decision"
out=$(bash "$G" --status); rc=$?
check "status picks the freshest record, not any allow (old allow + fresh deny): exit 1" '[ $rc -eq 1 ]'
out=$(CLOUD_GUARD_FRESH_S=x bash "$G" --status 2>&1); rc=$?
check "status, bad CLOUD_GUARD_FRESH_S: exit 2" '[ $rc -eq 2 ]'

# --- the registered settings commands, run as the harness runs them (bash -c, hook input on stdin)
cmd() { python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1]))["hooks"]
ev=sys.argv[2]
for g in d[ev]:
    for h in g["hooks"]:
        if "cloud-guard" in h["command"]: print(h["command"]); print(h.get("onFailure","")); print(g.get("matcher","")); raise SystemExit
' "$ROOT/.claude/settings.json" "$1"; }
PRE=$(cmd PreToolUse | sed -n 1p); PREFAIL=$(cmd PreToolUse | sed -n 2p); PREMATCH=$(cmd PreToolUse | sed -n 3p)
check "PreToolUse registration: matcher *, onFailure block" '[ -n "$PRE" ] && [ "$PREMATCH" = "*" ] && [ "$PREFAIL" = block ]'
check "UserPromptSubmit and SessionStart registrations present" '[ -n "$(cmd UserPromptSubmit)" ] && [ -n "$(cmd SessionStart)" ]'
# AC #2: off the VM, each registered command starts no guard process (the canary guard touches the mark if it runs).
mkdir -p "$T/canary/.claude/hooks" && printf '#!/bin/bash\ntouch "$CANARY_MARK"; exit 3\n' >"$T/canary/.claude/hooks/cloud-guard.sh"
# The same run with CLAUDE_CODE_REMOTE=true is the positive control: the canary must fire there, so a
# missing or empty registration can't pass the local case vacuously.
for ev in SessionStart UserPromptSubmit PreToolUse; do
  hc=$(cmd "$ev" | sed -n 1p)
  check "the $ev cloud-guard registration exists" '[ -n "$hc" ]'
  out=$(hin k8 "$ev" | env -u CLAUDE_CODE_REMOTE CLAUDE_PROJECT_DIR="$T/canary" CANARY_MARK="$T/mark-$ev" bash -c "$hc" 2>&1); rc=$?
  check "off the VM, the $ev registration starts no guard process" '[ $rc -eq 0 ] && [ -z "$out" ] && [ ! -e "$T/mark-$ev" ]'
  hin k8 "$ev" | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/canary" CANARY_MARK="$T/mark-$ev-vm" bash -c "$hc" >/dev/null 2>&1
  check "positive control: on the VM the $ev registration runs the canary" '[ -e "$T/mark-$ev-vm" ]'
done
mkdir -p "$T/p2/.claude/hooks"
fresh
out=$(hin k1 PreToolUse | env -u CLAUDE_CODE_REMOTE CLAUDE_PROJECT_DIR="$T/p2" bash -c "$PRE" 2>&1); rc=$?
check "settings PreToolUse, local session, guard missing: exit 0 (no-op off the VM)" '[ $rc -eq 0 ] && [ -z "$out" ]'
out=$(hin k1 PreToolUse | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p2" bash -c "$PRE" 2>&1); rc=$?
check "settings PreToolUse, VM, no guard and no state copy: exit 2 (blocks)" '[ $rc -eq 2 ] && printf "%s" "$out" | grep -q "every tool call is blocked"'
cp "$G" "$T/p2/.claude/hooks/cloud-guard.sh"
so=$(hin k2 PreToolUse | GATE_MODE=stop CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p2" bash -c "$PRE" 2>"$T/se"); rc=$?; se=$(cat "$T/se")
check "settings PreToolUse, VM, stop: the deny's exit 2 passes through, reason on stderr" denied
out=$(hin k3 PreToolUse | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p2" bash -c "$PRE" 2>/dev/null); rc=$?
check "settings PreToolUse, VM, go: exit 0 silent" '[ $rc -eq 0 ] && [ -z "$out" ]'
rm -f "$T/p2/.claude/hooks/cloud-guard.sh"
out=$(hin k3 PreToolUse | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p2" bash -c "$PRE" 2>/dev/null); rc=$?
check "settings PreToolUse, checkout dropped .claude/hooks/cloud-guard.sh: the state copy keeps the admitted session going" '[ $rc -eq 0 ] && [ -z "$out" ]'
out=$(hin k4 PreToolUse | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p2" env -u CLOUD_GUARD_GATE_CMD bash -c "$PRE" 2>/dev/null); rc=$?
check "settings PreToolUse, state copy only, new session: blocks (no cloud-gate beside the copy)" '[ $rc -eq 2 ]'
mkdir -p "$T/p3/.claude/hooks" && cp "$G" "$T/p3/.claude/hooks/cloud-guard.sh" && cp "$T/stub/gate" "$T/p3/.claude/hooks/cloud-gate.sh"
fresh
out=$(hin k6 PreToolUse | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p3" env -u CLOUD_GUARD_GATE_CMD bash -c "$PRE" 2>/dev/null); rc=$?
check "settings PreToolUse, seam unset: judges through .claude/hooks/cloud-gate.sh (go)" '[ $rc -eq 0 ] && [ -z "$out" ] && [ "$(calls)" = 1 ]'
rm -f "$T/p3/.claude/hooks/cloud-guard.sh" "$T/p3/.claude/hooks/cloud-gate.sh"
so=$(hin k7 PreToolUse | GATE_MODE=stop CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p3" env -u CLOUD_GUARD_GATE_CMD bash -c "$PRE" 2>"$T/se"); rc=$?; se=$(cat "$T/se")
check ".claude/hooks dropped, new session: the state bundle judges through its own cloud-gate (stop denies)" 'denied && [ "$(calls)" = 2 ] && grep -q "^deny	" "$CLOUD_GUARD_STATE/k7.decision"'
# --- a refused test-only run is reported on its run branch by the hook itself
mr=$T/mrepo; git init -q --bare "$T/morigin.git"; git init -q "$mr"
(cd "$mr" && echo a >a && mkdir -p .git/hooks && printf '#!/bin/sh\nexit 1\n' >.git/hooks/pre-push && chmod +x .git/hooks/pre-push \
  && git add a && git -c user.name=p -c user.email=p@x commit -q -m a && git remote add origin "$T/morigin.git") >/dev/null 2>&1
msha=$(git -C "$mr" rev-parse HEAD); mrun=lbl-0123456789-20261223T000000Z
mprompt() { printf '{"session_id":"%s","prompt":"# Cloud unit: x\\nLaunch class: %s\\nRefusal marker: %s %s\\n"}' "$1" "$2" "$3" "$msha" | CLAUDE_CODE_REMOTE=true bash "$G" --user-prompt-submit; }
mpre() { so=$(hin "$1" PreToolUse | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$mr" bash "$G" --pre-tool-use 2>"$T/se"); rc=$?; se=$(cat "$T/se"); }
mrefs() { git -C "$T/morigin.git" for-each-ref --format='%(refname)' | wc -l; }
fresh; mprompt m1 test-only "cloud-test/$mrun"; GATE_MODE=stop mpre m1
mt=$(git -C "$T/morigin.git" show "cloud-test/$mrun:cloud-results/$mrun/refused.txt" 2>&1)
check "refused test-only: denied, and the marker is on the run branch with the gate line" \
  'denied && grep -q "refusal marker pushed to cloud-test/$mrun" <<<"$se" && grep -q "^cloud-gate: stop: week=77%" <<<"$mt"'
check "the marker commit adds that one file to the base, and leaves the checkout alone" \
  '[ "$(git -C "$T/morigin.git" rev-parse "cloud-test/$mrun^")" = "$msha" ] && [ "$(git -C "$T/morigin.git" diff --name-only "$msha" "cloud-test/$mrun")" = "cloud-results/$mrun/refused.txt" ] && [ -z "$(git -C "$mr" status --porcelain)" ] && [ "$(git -C "$mr" rev-parse HEAD)" = "$msha" ]'
tip=$(git -C "$T/morigin.git" rev-parse "cloud-test/$mrun"); GATE_MODE=stop mpre m1
check "the next denied call pushes nothing more" 'denied && [ "$(git -C "$T/morigin.git" rev-parse "cloud-test/$mrun")" = "$tip" ] && ! grep -q "refusal marker" <<<"$se"'
n0=$(mrefs)
fresh; mprompt m2 implementation "cloud-test/$mrun-b"; GATE_MODE=stop mpre m2
check "a refused implementation unit pushes no marker" 'denied && [ "$(mrefs)" = "$n0" ]'
fresh; mprompt m3 test-only main; GATE_MODE=stop mpre m3
check "a marker line naming any branch outside cloud-test/ is ignored" 'denied && [ "$(mrefs)" = "$n0" ] && [ ! -e "$CLOUD_GUARD_STATE/m3.marker" ]'
fresh; mprompt m4 test-only "cloud-test/$mrun-d"; GATE_MODE=go mpre m4
check "an admitted run pushes no marker" '[ $rc -eq 0 ] && [ "$(mrefs)" = "$n0" ]'
fresh; mprompt m5 test-only "cloud-test/$mrun-e"; git -C "$mr" remote set-url origin "$T/gone.git"; GATE_MODE=stop mpre m5
check "a marker that can't be pushed still denies, and says so" 'denied && grep -q "refusal marker NOT pushed (exit" <<<"$se"'
git -C "$mr" remote set-url origin "$T/morigin.git"   # the rows below push again: undo the broken origin above
fresh; mprompt m6 test-only "cloud-test/$mrun-f"; hin m6 SessionStart ',"source":"clear"' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
check "a /clear drops the marker with the class" '[ ! -e "$CLOUD_GUARD_STATE/m6.marker" ] && [ ! -e "$CLOUD_GUARD_STATE/m6.class" ]'
# The pushed refused.txt carries none of the shared credential shapes (strip_creds, lib/cloud-refusal-store.sh):
# a glpat-, an xox- and a Bearer value in the gate's own stop line never reach the run branch.
fresh; mprompt m7 test-only "cloud-test/$mrun-g"; GATE_MODE=stopcreds mpre m7
mt=$(git -C "$T/morigin.git" show "cloud-test/$mrun-g:cloud-results/$mrun-g/refused.txt" 2>&1)
check "the pushed refused.txt strips glpat-, xox- and Bearer shapes (and URL userinfo)" \
  'denied && grep -q "refusal marker pushed to" <<<"$se" && grep -q "\[stripped\]" <<<"$mt" \
   && ! grep -qE "glpat-1234567890abcd|xoxb-1234567890abcd|Bearer abcdef123456|tail(one|two|three|four)|user:secret@|user:secret" <<<"$mt"'
# A marker line naming a branch git itself refuses (the regex accepts it, the push would fail) is not recorded:
# why on stderr, the prompt still exits 0.
fresh
printf '{"session_id":"m8","prompt":"# Cloud unit: x\\nLaunch class: test-only\\nRefusal marker: cloud-test/%s-a..b %s\\n"}' "$mrun" "$msha" \
  | CLAUDE_CODE_REMOTE=true bash "$G" --user-prompt-submit 2>"$T/m8.err"; rc=$?
check "a marker branch git refuses (a..b) is not recorded, why on stderr, never blocking" \
  '[ $rc -eq 0 ] && [ ! -e "$CLOUD_GUARD_STATE/m8.marker" ] && [ "$(cat "$CLOUD_GUARD_STATE/m8.class")" = test-only ] && grep -q "not a valid git branch name" "$T/m8.err"'
printf '{"session_id":"m9","prompt":"# Cloud unit: x\\nLaunch class: test-only\\nRefusal marker: cloud-test/%s-a.lock %s\\n"}' "$mrun" "$msha" \
  | CLAUDE_CODE_REMOTE=true bash "$G" --user-prompt-submit >/dev/null 2>"$T/m9.err"; rc=$?
check "a marker branch git refuses (.lock) is not recorded either" \
  '[ $rc -eq 0 ] && [ ! -e "$CLOUD_GUARD_STATE/m9.marker" ] && grep -q "not a valid git branch name" "$T/m9.err"'
# A /clear mid-judgment must not swap another unit's marker into the deny path: the marker (like the class)
# is captured at judgment start, under the lock. The judgment holds the lock through the 11 s slow5 gate; the
# clear rm -f's the marker before its lock wait, the new unit's prompt hook records its own branch, and the
# deny must still push to the branch the judged unit recorded — not the new unit's.
nrun1=lbl-0123456789-20261223T000001Z
nrun2=lbl-0123456789-20261223T000002Z
fresh; mprompt n1 test-only "cloud-test/$nrun1"
# mpre in the background: its stderr lands in $T/se (read after the wait below); GATE_MODE prefixes the
# whole function, so both pipeline segments see it (a prefix on hin alone would not reach the guard).
( GATE_MODE=slowstop mpre n1 ) & njob=$!
waitgate   # the gate has started: past the marker capture, inside the 11 s gate
printf '{"session_id":"n1","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start 2>/dev/null; ncr=$?
mprompt n1 test-only "cloud-test/$nrun2"   # the same session id: a /clear keeps it, the new unit's prompt re-registers
wait "$njob"
check "clear mid-judgment: exit 2 (its 5 s wait lost), a fresh marker for the new unit stands, the mark not consumed" \
  '[ "$ncr" -eq 2 ] && [ "$(cat "$CLOUD_GUARD_STATE/n1.marker")" = "cloud-test/$nrun2 $msha" ] && [ -e "$CLOUD_GUARD_STATE/n1.pending" ]'
check "the mid-flight judgment pushes the OLD unit's captured marker branch, not the new one" \
  'grep -q "^deny	" "$CLOUD_GUARD_STATE/n1.decision" && grep -q "refusal marker pushed to cloud-test/$nrun1" <<<"$(cat "$T/se")" \
   && git -C "$T/morigin.git" rev-parse --verify -q "refs/heads/cloud-test/$nrun1" >/dev/null \
   && [ -z "$(git -C "$T/morigin.git" for-each-ref "refs/heads/cloud-test/$nrun2")" ]'

# --- the vendor layout under a fresh tree
mkdir -p "$T/p4/.claude/hooks" && cp "$G" "$T/p4/.claude/hooks/cloud-guard.sh" && cp "$T/stub/gate" "$T/p4/.claude/hooks/cloud-gate.sh"
V="$T/p4/.claude/hooks/cloud-guard.sh"
fresh
out=$(hin v1 PreToolUse | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p4" env -u CLOUD_GUARD_GATE_CMD bash "$V" --pre-tool-use 2>&1); rc=$?
check "vendor layout (.sh names): judges through cloud-gate.sh (go)" '[ $rc -eq 0 ] && [ -z "$out" ] && [ "$(calls)" = 1 ] && grep -q "^allow	" "$CLOUD_GUARD_STATE/v1.decision"'
check "vendor layout: the state bundle takes the unsuffixed names" 'cmp -s "$G" "$CLOUD_GUARD_STATE/cloud-guard" && cmp -s "$T/stub/gate" "$CLOUD_GUARD_STATE/cloud-gate"'
so=$(hin v2 PreToolUse | GATE_MODE=stop CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p4" env -u CLOUD_GUARD_GATE_CMD bash "$V" --pre-tool-use 2>"$T/se"); rc=$?; se=$(cat "$T/se")
check "vendor layout, stop: denies" 'denied && [ "$(calls)" = 2 ]'
so=$(hin v3 PreToolUse | GATE_MODE=stop CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p4" env -u CLOUD_GUARD_GATE_CMD bash "$CLOUD_GUARD_STATE/cloud-guard" --pre-tool-use 2>"$T/se"); rc=$?; se=$(cat "$T/se")
check "vendor layout, hooks dropped: the state fallback judges through its cloud-gate (stop denies)" 'denied && [ "$(calls)" = 3 ]'
# The vendor layout carries no lib/: the in-step strip_creds fallback serves, and the pushed refused.txt
# is stripped by the shared list's shapes all the same. (Placed after the state-fallback row above: the
# fresh and the prompt hook here reset what that row's gate count is pinned to.)
# A program called strip_creds on PATH (this one strips nothing) must not stand in for it.
mkdir -p "$T/scbin"; printf '#!/bin/sh\nexec cat\n' >"$T/scbin/strip_creds"; chmod +x "$T/scbin/strip_creds"
fresh; mprompt v8 test-only "cloud-test/$mrun-h"
so=$(hin v8 PreToolUse | PATH="$T/scbin:$PATH" GATE_MODE=stopcreds CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$mr" env -u CLOUD_GUARD_GATE_CMD bash "$V" --pre-tool-use 2>"$T/se"); rc=$?; se=$(cat "$T/se")
mt=$(git -C "$T/morigin.git" show "cloud-test/$mrun-h:cloud-results/$mrun-h/refused.txt" 2>&1)
check "vendor layout: the strip_creds fallback strips the pushed refused.txt too" \
  'denied && grep -q "refusal marker pushed to" <<<"$se" && grep -q "\[stripped\]" <<<"$mt" \
   && ! grep -qE "glpat-1234567890abcd|xoxb-1234567890abcd|Bearer abcdef123456|tail(one|two|three|four)" <<<"$mt"'
# Both names beside a .sh guard: the .sh gate judges; a directory under the first name is skipped.
printf '#!/usr/bin/env bash\necho "cloud-gate: stop: wrong gate"; exit 1\n' >"$T/p4/.claude/hooks/cloud-gate"
fresh
out=$(hin v5 PreToolUse | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p4" env -u CLOUD_GUARD_GATE_CMD bash "$V" --pre-tool-use 2>&1); rc=$?
check "both gate names beside cloud-guard.sh: cloud-gate.sh judges (go)" '[ $rc -eq 0 ] && [ -z "$out" ] && [ "$(calls)" = 1 ]'
rm -f "$T/p4/.claude/hooks/cloud-gate"; mv "$T/p4/.claude/hooks/cloud-gate.sh" "$T/p4/.claude/hooks/cloud-gate"
mkdir "$T/p4/.claude/hooks/cloud-gate.sh"
fresh
out=$(hin v6 PreToolUse | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p4" env -u CLOUD_GUARD_GATE_CMD bash "$V" --pre-tool-use 2>&1); rc=$?
check "a directory named cloud-gate.sh is skipped for the file cloud-gate (go)" '[ $rc -eq 0 ] && [ -z "$out" ] && [ "$(calls)" = 1 ]'
rmdir "$T/p4/.claude/hooks/cloud-gate.sh"; rm -f "$T/p4/.claude/hooks/cloud-gate"
fresh
hin v4 PreToolUse | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p4" env -u CLOUD_GUARD_GATE_CMD bash "$V" --pre-tool-use >/dev/null 2>"$T/se"; rc=$?
check "vendor layout, no cloud-gate.sh: exit 2, names both names" '[ $rc -eq 2 ] && grep -q "no cloud-gate (or cloud-gate.sh) beside" "$T/se" && [ ! -e "$CLOUD_GUARD_STATE/v4.decision" ]'
printf '#!/bin/sh\nexit 3\n' >"$T/p2/.claude/hooks/cloud-guard.sh"
hin k5 PreToolUse | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p2" bash -c "$PRE" >/dev/null 2>&1; rc=$?
check "settings PreToolUse, guard exits 3: mapped to exit 2" '[ $rc -eq 2 ]'
UPS=$(cmd UserPromptSubmit | sed -n 1p)
printf 'not json' | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$T/p2" bash -c "$UPS" >/dev/null 2>&1; rc=$?
check "settings UserPromptSubmit never blocks a prompt" '[ $rc -eq 0 ]'

# --- strip_creds: the vendor layout ships no lib/, so the guard's inline fallback is the list in use. It is
# --- cut out of the guard and run by itself; a lib/ planted in the state dir's parent is never sourced.
awk '/^\tstrip_creds\(\) \{/{p=1} p; p && /^\t\}$/{exit}' "$G" >"$T/strip.sh"
check "the inline strip_creds is cut out of the guard whole" 'grep -q "xox" "$T/strip.sh" && bash -n "$T/strip.sh"'
while IFS= read -r l; do
  o=$(printf '%s\n' "$l" | bash -c '. "$1"; strip_creds' _ "$T/strip.sh")
  check "strip_creds: $l" '[[ $o == *"[stripped]"* && $o != *dG9rZW4* ]]'
done <<'S'
Authorization: Basic dG9rZW4=
authorization:Basic dG9rZW4=
AUTHORIZATION: Basic dG9rZW4=
Proxy-Authorization : Basic dG9rZW4=
{"Authorization": "Basic dG9rZW4="}
{\"authorization\":\"Basic dG9rZW4=\"}
headers={'Authorization': 'token dG9rZW4='}
Authorization=Basic dG9rZW4=
Authorization => Basic dG9rZW4=
S
o=$(echo "authorization failed for origin" | bash -c '. "$1"; strip_creds' _ "$T/strip.sh")
check "strip_creds: the plain word authorization stays" '[ "$o" = "authorization failed for origin" ]'
mkdir -p "$T/plant/lib" "$T/plant/state"
printf 'touch "%s/plant/marker"\n' "$T" >"$T/plant/lib/cloud-refusal-store.sh"
( export CLOUD_GUARD_STATE="$T/plant/state"; pre fb1 >/dev/null 2>&1 )
( export CLOUD_GUARD_STATE="$T/plant/state"; hin fb1 PreToolUse | CLAUDE_CODE_REMOTE=true bash "$CLOUD_GUARD_STATE/cloud-guard" --pre-tool-use >/dev/null 2>&1 )
check "state-bundle copy: a lib/ planted in the state dir's parent is never sourced" '[ ! -e "$T/plant/marker" ]'

# --- a /clear whose mark rebuild fails leaves the standing mark standing and reports (the mktemp+mv build,
# --- the same atomic shape record() uses): the standing allow does NOT survive the clear — the next tool
# --- call judges afresh. The recreate is failed hermetically with a PATH-shimmed mv (the disk-full shape);
# --- an rm-then-recreate would have deleted the mark before any failure could occur.
mkdir -p "$T/mvbin" && realmv=$(command -v mv)
printf '#!/bin/bash\np=${@: -1}\ncase $p in *.pending) exit 1 ;; esac\nexec %q "$@"\n' "$realmv" >"$T/mvbin/mv" && chmod +x "$T/mvbin/mv"
fresh
pre z1 >/dev/null   # the standing allow
: >"$CLOUD_GUARD_STATE/z1.pending"   # a standing mark: this clear must replace it, or leave it standing
printf '{"session_id":"z1","source":"clear"}' | CLAUDE_CODE_REMOTE=true PATH="$T/mvbin:$PATH" bash "$G" --session-start 2>"$T/z1.err"; zrc=$?
check "a /clear whose mark rebuild fails: exit 2 naming the mark, and the standing mark still stands" \
  '[ $zrc -eq 2 ] && grep -q "can.t write the re-judgment mark" "$T/z1.err" && [ -e "$CLOUD_GUARD_STATE/z1.pending" ]'
GATE_MODE=stop pre z1 >/dev/null; rc=$?
check "with the standing mark, the allow does not survive the failed clear: the next call judges afresh" \
  '[ $rc -ne 0 ] && grep -q "^deny	" "$CLOUD_GUARD_STATE/z1.decision" && [ ! -e "$CLOUD_GUARD_STATE/z1.pending" ]'
# The same failure with no mark standing: nothing new can be written, so the old allow, class and marker go instead.
fresh
pre z2 >/dev/null
echo test-only >"$CLOUD_GUARD_STATE/z2.class"; echo "x y" >"$CLOUD_GUARD_STATE/z2.marker"
printf '{"session_id":"z2","source":"clear"}' | CLAUDE_CODE_REMOTE=true PATH="$T/mvbin:$PATH" bash "$G" --session-start 2>"$T/z2.err"; zrc=$?
check "a /clear that can't write its first mark: exit 2, and the old class and marker are gone" \
  '[ $zrc -eq 2 ] && grep -q "can.t write the re-judgment mark" "$T/z2.err" && [ ! -e "$CLOUD_GUARD_STATE/z2.class" ] && [ ! -e "$CLOUD_GUARD_STATE/z2.marker" ]'
out=$(bash "$G" --status); rc=$?
check "... --status calls the emptied record a pending /clear, not an unreadable one" '[ $rc -eq 1 ] && [[ $out == *"/clear is pending"* ]]'
printf '{"session_id":"z2","source":"compact"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
GATE_MODE=stop pre z2 >/dev/null; rc=$?
check "... and the next call judges afresh, a compact in between grants nothing" \
  '[ $rc -ne 0 ] && grep -q "^deny	" "$CLOUD_GUARD_STATE/z2.decision"'
# A session with no record yet: the failed clear leaves one, so the compact has no gap to fill.
fresh; mkdir -p "$CLOUD_GUARD_STATE"
printf '{"session_id":"z3","source":"clear"}' | CLAUDE_CODE_REMOTE=true PATH="$T/mvbin:$PATH" bash "$G" --session-start 2>/dev/null
printf '{"session_id":"z3","source":"compact"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start
GATE_MODE=stop pre z3 >/dev/null; rc=$?
check "a failed /clear before any judgment: a compact grants nothing" '[ $rc -ne 0 ] && grep -q "^deny	" "$CLOUD_GUARD_STATE/z3.decision"'
# The failed clear loses its 5 s lock wait to a running gate: that gate's go must not come back as the new unit's allow.
# One session has no mark, the other an older one; both gates run at once.
fresh; mkdir -p "$CLOUD_GUARD_STATE"; : >"$CLOUD_GUARD_STATE/z5.pending"; zjobs=()
for z in z4 z5; do
  ( GATE_MODE=slow5 pre $z >/dev/null 2>"$T/$z.err" ) & zjobs+=($!)
done
i=0; until [ "$(calls)" = 2 ] || [ $i -ge 200 ]; do sleep 0.05; i=$((i + 1)); done
for z in z4 z5; do
  ( printf '{"session_id":"%s","source":"clear"}' $z | CLAUDE_CODE_REMOTE=true PATH="$T/mvbin:$PATH" bash "$G" --session-start 2>/dev/null ) & zjobs+=($!)
done
wait "${zjobs[@]}"
for z in z4 z5; do
  GATE_MODE=stop pre $z >/dev/null; rc=$?
  check "$z: a failed /clear during a slow gate: that call is blocked, and the next one judges afresh" \
    'grep -q "^deny	" "$CLOUD_GUARD_STATE/$z.decision" && grep -q "/clear landed" "$T/$z.err" && [ ! -e "$CLOUD_GUARD_STATE/$z.pending" ]'
done
# A marker left by a prompt hook that was killed before its class is not the next prompt's.
fresh; mkdir -p "$CLOUD_GUARD_STATE"; echo "old marker" >"$CLOUD_GUARD_STATE/o3.marker"
printf '{"session_id":"o3","prompt":"# Cloud unit: x\\nLaunch class: test-only\\n"}' | CLAUDE_CODE_REMOTE=true bash "$G" --user-prompt-submit
check "a prompt without a marker line drops a leftover marker" '[ -e "$CLOUD_GUARD_STATE/o3.class" ] && [ ! -e "$CLOUD_GUARD_STATE/o3.marker" ]'
# Without git no marker is recorded: the message names git, not the branch, and the class still is.
mkdir -p "$T/nogit"; ln -s /usr/bin/* "$T/nogit/" 2>/dev/null; rm -f "$T/nogit/git"
fresh; PATH="$T/nogit" mprompt o4 test-only "cloud-test/$mrun-o" 2>"$T/o4.err"; rc=$?
check "a prompt with no git on PATH: says so, records the class, never blocks" \
  '[ $rc -eq 0 ] && grep -q "no git on PATH" "$T/o4.err" && [ -e "$CLOUD_GUARD_STATE/o4.class" ] && [ ! -e "$CLOUD_GUARD_STATE/o4.marker" ]'
# The marker is in place before the class: a judgment that sees the class sees its marker too.
printf '#!/bin/bash\np=${@: -1}\ncase $p in *.class) ls "${p%%.class}.marker" >"%s/order" 2>&1; [ -z "$FAILCLS" ] || exit 1 ;; esac\nexec %q "$@"\n' "$T" "$realmv" >"$T/mvbin/mv"
fresh; PATH="$T/mvbin:$PATH" mprompt o1 test-only "cloud-test/$mrun-o"
check "the refusal marker is written before the class" 'grep -qx "$CLOUD_GUARD_STATE/o1.marker" "$T/order" && [ -e "$CLOUD_GUARD_STATE/o1.class" ]'
fresh; FAILCLS=1 PATH="$T/mvbin:$PATH" mprompt o2 test-only "cloud-test/$mrun-o"
check "a class that can't be written leaves no marker behind" 'grep -qx "$CLOUD_GUARD_STATE/o2.marker" "$T/order" && [ ! -e "$CLOUD_GUARD_STATE/o2.class" ] && [ ! -e "$CLOUD_GUARD_STATE/o2.marker" ]'

# --- a /clear that lands between the unlocked needs_judging and the final record read:
# --- the call is blocked in words that say what happened, and the session's next tool call judges afresh.
# --- The window is driven on a copy of the guard with a sleep before that read — the real window is a race.
fresh
pre e1 >/dev/null   # an allow record, no pending mark: the unlocked check sees a decision
awk '{ if (!d && $0 ~ /read -r dec _ line <"\$rec"/) { print "sleep 3"; d=1 } print }' "$G" >"$T/stub/guard-e"
check "the e1 stub carries the sleep 3 insertion (the window this row drives)" 'grep -q "^sleep 3$" "$T/stub/guard-e"'
( sleep 1; printf '{"session_id":"e1","source":"clear"}' | CLAUDE_CODE_REMOTE=true bash "$G" --session-start ) & ejob=$!
so=$(hin e1 PreToolUse | CLAUDE_CODE_REMOTE=true bash "$T/stub/guard-e" --pre-tool-use 2>"$T/e1.err"); rc=$?
wait "$ejob"
check "a /clear landing mid-call (unlocked check to read): blocked, in words that say what happened" \
  '[ $rc -eq 2 ] && [ -z "$so" ] && grep -q "a /clear landed during this call" "$T/e1.err" && grep -q "judges afresh" "$T/e1.err"'
GATE_MODE=stop pre e1 >/dev/null; rc=$?
check "after the mid-call /clear the next tool call judges afresh" \
  '[ $rc -ne 0 ] && grep -q "^deny	" "$CLOUD_GUARD_STATE/e1.decision"'

echo "cloud-guard probe: $pass ok, $fail failed"
[ "$fail" -eq 0 ]
