#!/bin/bash
# Fixture check for bin/session-extract against a synthetic session file.
# Usage: tests/session-extract.probe.sh   (from anywhere)

set -uo pipefail
SE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/plugins/seyag/bin/session-extract"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

S="$T/abc.jsonl"
cat > "$S" <<'EOF'
{"type":"user","timestamp":"2026-09-01T00:00:00Z","message":{"content":"old turn"}}
{"type":"user","timestamp":"2026-09-24T01:00:00Z","message":{"content":"please fix the parser"}}
{"type":"user","timestamp":"2026-09-24T01:00:01Z","isMeta":true,"message":{"content":"meta noise"}}
{"type":"assistant","timestamp":"2026-09-24T01:00:02Z","message":{"content":[{"type":"thinking","thinking":"secret thoughts"},{"type":"text","text":"On it."},{"type":"tool_use","name":"Bash","input":{"command":"grep -r foo ~"}}]}}
{"type":"user","timestamp":"2026-09-24T01:00:03Z","message":{"content":[{"type":"tool_result","is_error":true,"content":"blocked by broad-walk-guard"},{"type":"text","text":"array-form turn"}]}}
{"type":"user","timestamp":"2026-09-24T01:00:04Z","message":{"content":[{"type":"tool_result","is_error":false,"content":"fine output"}]}}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T01:00:05Z","content":"wait, not that folder"}
EOF
"$SE" --since 2026-09-20T00:00 "$T/out" "$S" > "$T/log"; rc=$?
O="$T/out/abc.txt"; A="$T/out/abc.agent.txt"
[ $rc = 0 ] && ok "exits 0" || bad "exit $rc"
grep -q "please fix the parser" "$O" && grep -q "array-form turn" "$O" && ok "owner lens keeps string and array user turns" || bad "user turns"
grep -q "old turn" "$O" && bad "--since let an old turn through" || ok "--since drops the old turn"
grep -q "meta noise" "$O" && bad "isMeta leaked" || ok "drops isMeta entries"
grep -q "\[mid-turn\] ===" "$O" && grep -q "wait, not that folder" "$O" && ok "unions mid-turn queued messages" || bad "mid-turn"
grep -q "On it." "$A" && grep -q "tool Bash: grep -r foo ~" "$A" && ok "agent lens has text and a tool stub" || bad "agent text/stub"
grep -q "tool-error: blocked by broad-walk-guard" "$A" && ok "agent lens keeps the errored tool result" || bad "tool-error"
grep -q "fine output\|secret thoughts" "$A" && bad "agent lens leaked a clean result or thinking" || ok "drops clean results and thinking"
grep -q "abc…: 2 user blocks, 1 mid-turn, 1 agent blocks, 1 tool calls, 1 tool errors, 0 repeats dropped" "$T/log" && ok "count line" || bad "count line: $(cat "$T/log")"
"$SE" "$T/out" "$T/missing.jsonl" 2>/dev/null; [ $? = 1 ] && ok "missing file exits 1" || bad "missing file"
"$SE" --since 2026-09-24T01:00-04:00 "$T/o2" "$S" 2>/dev/null; [ $? = 2 ] && ok "--since rejects an offset" || bad "--since offset"
"$SE" --since 2026-09-24T01:00Z "$T/o3" "$S" >/dev/null && grep -q "please fix the parser" "$T/o3/abc.txt" \
  && ok "--since with a trailing Z keeps entries inside that minute" || bad "--since Z minute"
out=$("$SE" --help 2>&1); [ $? = 0 ] && grep -q "Usage:" <<< "$out" && grep -q "zero count is shown" <<< "$out" \
  && ok "--help prints the whole usage and exits 0" || bad "--help"
"$SE" "$T/o4" >/dev/null 2>&1; [ $? = 2 ] && ok "too few arguments exits 2" || bad "too few args"

# --since keeps entries strictly after a fractional-second bound (TASK-495): the logs stamp .fff + Z.
F="$T/frac.jsonl"
cat > "$F" <<'EOF'
{"type":"user","timestamp":"2026-09-24T01:00:00.122Z","message":{"content":"turn-one"}}
{"type":"user","timestamp":"2026-09-24T01:00:00.123Z","message":{"content":"turn-two"}}
{"type":"user","timestamp":"2026-09-24T01:00:00.124Z","message":{"content":"turn-three"}}
EOF
"$SE" --since 2026-09-24T01:00:00.123Z "$T/f1" "$F" >/dev/null 2>&1
grep -q "turn-three" "$T/f1/frac.txt" && ! grep -q "turn-one\|turn-two" "$T/f1/frac.txt" \
  && ok "--since with milliseconds keeps only entries strictly after it" || bad "--since milliseconds"
"$SE" --since 2026-09-24T01:00:00.123456Z "$T/f2" "$F" >/dev/null 2>&1
grep -q "turn-three" "$T/f2/frac.txt" && ! grep -q "turn-one\|turn-two" "$T/f2/frac.txt" \
  && ok "--since with microseconds is cut to milliseconds" || bad "--since microseconds"
"$SE" --since 2026-09-24T01:00:00.1 "$T/f3" "$F" >/dev/null 2>&1
grep -q "turn-one" "$T/f3/frac.txt" && grep -q "turn-two" "$T/f3/frac.txt" && grep -q "turn-three" "$T/f3/frac.txt" \
  && ok "--since with one fraction digit is zero-padded" || bad "--since one digit"
"$SE" --since 2026-09-24T01:00.5 "$T/f4" "$F" >/dev/null 2>&1; r4=$?
"$SE" --since 2026-09-24T01:00:00.123-04:00 "$T/f5" "$F" >/dev/null 2>&1; r5=$?
[ $r4 = 2 ] && [ $r5 = 2 ] && ok "--since still rejects a fraction without seconds and an offset after a fraction" \
  || bad "--since rejects: $r4 $r5"

# A headless -p prompt is logged as enqueue + dequeue + an identical user entry (TASK-81).
R="$T/rep.jsonl"
cat > "$R" <<'EOF'
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T02:00:00Z","content":"run the probe"}
{"type":"queue-operation","operation":"dequeue","timestamp":"2026-09-24T02:00:00Z"}
{"type":"user","timestamp":"2026-09-24T02:00:00Z","message":{"content":"run the probe"}}
{"type":"assistant","timestamp":"2026-09-24T02:00:01Z","message":{"content":[{"type":"text","text":"Running."}]}}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T02:00:02Z","content":"also check the log"}
{"type":"user","timestamp":"2026-09-24T02:00:03Z","message":{"content":"something else"}}
EOF
"$SE" "$T/r1" "$R" > "$T/rlog"
n=$(grep -c "run the probe" "$T/r1/rep.txt")
[ "$n" = 1 ] && ok "a repeated headless prompt is written once" || bad "repeat count $n"
grep -q "\[mid-turn\] ===" "$T/r1/rep.txt" && grep -q "also check the log" "$T/r1/rep.txt" \
  && ok "a different queued message keeps its mid-turn block" || bad "mid-turn kept"
grep -q "1 repeats dropped$" "$T/rlog" && ok "count line reports the repeat" || bad "repeat count line: $(cat "$T/rlog")"
"$SE" --since 2026-09-24T02:00:01 "$T/r2" "$R" > "$T/rlog2"
n=$(grep -c "run the probe" "$T/r2/rep.txt")
[ "$n" = 0 ] && grep -q "0 repeats dropped$" "$T/rlog2" && ok "--since filters the enqueue before the repeat count" || bad "--since repeat: $n $(cat "$T/rlog2")"

# A text-less user entry (tool_result only) between an enqueue and its delivered turn must not reset the collapse.
R3="$T/rep3.jsonl"
cat > "$R3" <<'EOF'
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T03:00:00Z","content":"fix the path"}
{"type":"assistant","timestamp":"2026-09-24T03:00:01Z","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]}}
{"type":"user","timestamp":"2026-09-24T03:00:02Z","message":{"content":[{"type":"tool_result","tool_use_id":"x","content":"ok"}]}}
{"type":"user","timestamp":"2026-09-24T03:00:03Z","message":{"content":"fix the path"}}
EOF
"$SE" "$T/r3" "$R3" > "$T/rlog3"
n=$(grep -c "fix the path" "$T/r3/rep3.txt")
[ "$n" = 1 ] && grep -q "1 repeats dropped$" "$T/rlog3" && ok "a tool_result-only user entry does not reset the repeat collapse" || bad "tool_result repeat: $n $(cat "$T/rlog3")"

# A list-content mid-turn message: its enqueue row has no content and its text is in an
# attachment entry (type queued_command, origin human, prompt a list). Invented content.
X="$T/xs.jsonl"
cat > "$X" <<'EOF'
{"type":"user","timestamp":"2026-09-24T05:00:00Z","message":{"content":"start the job"}}
{"type":"assistant","timestamp":"2026-09-24T05:01:00Z","message":{"content":[{"type":"text","text":"Working."}]}}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T05:02:00Z"}
{"type":"attachment","timestamp":"2026-09-24T05:02:00Z","uuid":"xsxsxsxs-0001-4000-8000-000000000001","attachment":{"type":"queued_command","origin":{"kind":"human"},"prompt":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"iVBORw0KGgo="}},{"type":"text","text":"list message to keep"}]}}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T05:03:00Z","content":"string message to keep"}
{"type":"attachment","timestamp":"2026-09-24T05:03:00Z","uuid":"xsxsxsxs-0002-4000-8000-000000000002","attachment":{"type":"queued_command","origin":{"kind":"human"},"prompt":"string message to keep"}}
{"type":"attachment","timestamp":"2026-09-24T05:04:00Z","uuid":"xsxsxsxs-0003-4000-8000-000000000003","attachment":{"type":"queued_command","origin":{"kind":"peer"},"prompt":[{"type":"text","text":"peer list not to write"}]}}
EOF
"$SE" "$T/rx" "$X" > "$T/rlogx"
[ "$(grep -c "list message to keep" "$T/rx/xs.txt")" = 1 ] && grep -q "^=== 2026-09-24T05:02:00Z \[mid-turn\] ===$" "$T/rx/xs.txt" \
  && ok "a list-content mid-turn message is written once as [mid-turn], text from its attachment" || bad "list mid-turn: $(cat "$T/rx/xs.txt")"
[ "$(grep -c "string message to keep" "$T/rx/xs.txt")" = 1 ] && ok "a string message with an enqueue row and an attachment is written once" || bad "string once: $(cat "$T/rx/xs.txt")"
[ "$(grep -c "peer list not to write" "$T/rx/xs.txt")" = 0 ] && ok "a peer attachment with a list prompt is not written" || bad "peer written: $(cat "$T/rx/xs.txt")"

# A bare string beside a text block in a content or prompt list is skipped, not fatal: the
# other entries and blocks are still written, in both output files. Invented content.
Z="$T/bare.jsonl"
cat > "$Z" <<'EOF'
{"type":"user","timestamp":"2026-09-24T06:00:00Z","message":{"content":["BARE_USER_STRING",{"type":"text","text":"USER_TEXT_BLOCK"}]}}
{"type":"attachment","timestamp":"2026-09-24T06:01:00Z","attachment":{"type":"queued_command","origin":{"kind":"human"},"prompt":["BARE_PROMPT_STRING",{"type":"text","text":"ATTACH_TEXT_BLOCK"}]}}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T06:02:00Z","content":"LATER_MID_TURN"}
{"type":"assistant","timestamp":"2026-09-24T06:03:00Z","message":{"content":["BARE_AGENT_STRING",{"type":"text","text":"AGENT_TEXT_BLOCK"}]}}
{"type":"user","timestamp":"2026-09-24T06:04:00Z","message":{"content":["BARE_RESULT_STRING",{"type":"tool_result","is_error":true,"content":["BARE_ERROR_STRING",{"type":"text","text":"TOOL_ERROR_TEXT"}]}]}}
EOF
"$SE" "$T/rz" "$Z" > "$T/rlogz" 2> "$T/rerrz"; rc=$?
[ "$rc" = 0 ] && grep -q "USER_TEXT_BLOCK" "$T/rz/bare.txt" && grep -q "ATTACH_TEXT_BLOCK" "$T/rz/bare.txt" && grep -q "LATER_MID_TURN" "$T/rz/bare.txt" \
  && ok "a bare string beside a text block is skipped; the text blocks and the later message are written" \
  || bad "bare string aborts: rc $rc, $(cat "$T/rlogz") $(cat "$T/rz/bare.txt" 2>/dev/null)"
[ "$rc" = 0 ] && [ ! -s "$T/rerrz" ] && grep -q "AGENT_TEXT_BLOCK" "$T/rz/bare.agent.txt" && grep -q "TOOL_ERROR_TEXT" "$T/rz/bare.agent.txt" \
  && ok "a bare string in an assistant, tool-result or error list is skipped with nothing on stderr" \
  || bad "bare string, agent file: rc $rc, $(cat "$T/rerrz" "$T/rz/bare.agent.txt" 2>/dev/null)"
exit $fail
