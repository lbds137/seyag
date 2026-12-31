#!/bin/bash
# Fixture check for plugins/seyag/bin/mining-coverage: full coverage across reports passes; a hole at the start,
# middle or end is named with exit 1; an extract with no ledger line is a whole-file hole; a range
# past the end or an unlisted file exits 2.
# Usage: tests/mining-coverage.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MC="$REPO/plugins/seyag/bin/mining-coverage"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Hermetic config: no user or project seyag config file and no inherited knob reach the bin.
mkdir -p "$tmp/xdg" "$tmp/home"
export XDG_CONFIG_HOME="$tmp/xdg" HOME="$tmp/home"
unset CLAUDE_PROJECT_DIR SYG_CONFIG
seq 1 10 > "$tmp/a.txt"
seq 1 4 > "$tmp/b.txt"
printf '%s\n' "$tmp/a.txt" "$tmp/b.txt" > "$tmp/list"
cov() { printf 'findings\nCOVERED %s %s\n' "$1" "$2" >> "$3"; }
run() { out=$("$MC" --extracts "$tmp/list" "$@" 2>&1); rc=$?; }

cov "$tmp/a.txt" 1-6 "$tmp/r1"; cov "$tmp/a.txt" 5-10 "$tmp/r2"; cov "$tmp/b.txt" 1-4 "$tmp/r2"
run "$tmp/r1" "$tmp/r2"
[ $rc = 0 ] && grep -q '2 extracts, 0 holes' <<< "$out" && ok "full, overlapping coverage across reports passes" || bad "full: rc $rc $out"

cov "$tmp/a.txt" 3-4 "$tmp/r3"; cov "$tmp/a.txt" 7-8 "$tmp/r3"; cov "$tmp/b.txt" 1-4 "$tmp/r3"
run "$tmp/r3"
[ $rc = 1 ] && grep -qx "HOLE $tmp/a.txt 1-2" <<< "$out" && grep -qx "HOLE $tmp/a.txt 5-6" <<< "$out" && grep -qx "HOLE $tmp/a.txt 9-10" <<< "$out" \
  && ok "holes at the start, middle and end are each named, exit 1" || bad "holes: rc $rc $out"

cov "$tmp/a.txt" 1-10 "$tmp/r4"
run "$tmp/r4"
[ $rc = 1 ] && grep -qx "HOLE $tmp/b.txt 1-4" <<< "$out" && ok "an extract with no ledger line is a whole-file hole" || bad "no ledger: rc $rc $out"

cov "$tmp/a.txt" 1-11 "$tmp/r5"
run "$tmp/r5"
[ $rc = 2 ] && grep -q 'bad range 1-11' <<< "$out" && ok "a range past the end exits 2" || bad "past end: rc $rc $out"

cov "$tmp/other.txt" 1-1 "$tmp/r6"
run "$tmp/r6"
[ $rc = 2 ] && grep -q 'not in the list' <<< "$out" && ok "an unlisted file exits 2" || bad "unlisted: rc $rc $out"

: > "$tmp/empty-list"
out=$("$MC" --extracts "$tmp/empty-list" "$tmp/r1" 2>&1); rc=$?
[ $rc = 2 ] && grep -q 'names no extracts' <<< "$out" && ok "an empty list exits 2, never a vacuous pass" || bad "empty list: rc $rc $out"

# --shown: a claimed range whose lines no transcript holds is UNSEEN, exit 1.
printf '%s\n' 'alpha line the miner claims to have read' 'beta line the miner claims to have read' 'gamma line the miner claims to have read' > "$tmp/c.txt"
printf '%s\n' "$tmp/c.txt" > "$tmp/list-c"
cov "$tmp/c.txt" 1-3 "$tmp/r7"
printf '%s\n' '{"message":{"content":[{"type":"tool_result","content":"unrelated text that is long enough to check"}]}}' > "$tmp/t-other.jsonl"
out=$("$MC" --extracts "$tmp/list-c" --shown "$tmp/t-other.jsonl" "$tmp/r7" 2>&1); rc=$?
[ $rc = 1 ] && grep -qx "UNSEEN $tmp/c.txt 1-3 0/3" <<< "$out" && ok "a range no transcript shows is UNSEEN, exit 1" || bad "unseen: rc $rc $out"

# --shown fixtures: result_jsonl FILE SOURCE COUNT writes one transcript whose tool result is the first COUNT
# lines of SOURCE as list text items (source lines hold no quotes); shown_run runs the bin on the c.txt ledger.
result_jsonl() {
  local items="" line
  while IFS= read -r line; do items="$items{\"type\":\"text\",\"text\":\"$line\"},"; done < <(head -n "$3" "$2")
  printf '{"message":{"content":[{"type":"tool_result","content":[%s]}]}}\n' "${items%,}" > "$1"
}
shown_run() { out=$("$MC" --extracts "$tmp/list-c" "$@" "$tmp/r7" 2>"$tmp/err"); rc=$?; }
summary_shown='mining-coverage: 1 range checked against 1 transcript, 0 unseen, 0 with no line long enough to check'

printf '%s\n' '{"message":{"content":[{"type":"tool_result","content":"1\talpha line the miner claims to have read\n2\tbeta line the miner claims to have read\n3\tgamma line the miner claims to have read"}]}}' > "$tmp/t-str.jsonl"
shown_run --shown "$tmp/t-str.jsonl"
[ $rc = 0 ] && grep -qx "$summary_shown" <<< "$out" && ok "a string tool result with an N<tab> line prefix shows the ledger lines, exit 0" || bad "string tab: rc $rc $out"

awk '{printf "%d\\t%s\n", NR, $0}' "$tmp/c.txt" > "$tmp/c-tab.txt"
result_jsonl "$tmp/t-list.jsonl" "$tmp/c-tab.txt" 3
shown_run --shown "$tmp/t-list.jsonl"
[ $rc = 0 ] && grep -qx "$summary_shown" <<< "$out" && ok "list tool result content with a tab prefix, exit 0" || bad "list tab: rc $rc $out"

awk '{print NR "→" $0}' "$tmp/c.txt" > "$tmp/c-arrow.txt"
result_jsonl "$tmp/t-arrow.jsonl" "$tmp/c-arrow.txt" 3
shown_run --shown "$tmp/t-arrow.jsonl"
[ $rc = 0 ] && grep -qx "$summary_shown" <<< "$out" && ok "list tool result content with an arrow prefix, exit 0" || bad "arrow: rc $rc $out"

printf '%s\n' '{"message":{"role":"assistant","content":[{"type":"text","text":"alpha line the miner claims to have read"},{"type":"text","text":"beta line the miner claims to have read"},{"type":"text","text":"gamma line the miner claims to have read"}]}}' > "$tmp/t-asst.jsonl"
shown_run --shown "$tmp/t-asst.jsonl" --shown "$tmp/t-other.jsonl"
[ $rc = 1 ] && grep -qx "UNSEEN $tmp/c.txt 1-3 0/3" <<< "$out" && ok "text only in an assistant message does not count as shown" || bad "assistant text: rc $rc $out"

for i in $(seq -w 1 20); do printf 'checkable line %s of the extract under test\n' "$i"; done > "$tmp/d.txt"
printf '%s\n' "$tmp/d.txt" > "$tmp/list-d"
cov "$tmp/d.txt" 1-20 "$tmp/r9"
head -n 19 "$tmp/d.txt" > "$tmp/d19.txt"; result_jsonl "$tmp/t19.jsonl" "$tmp/d19.txt" 19
head -n 18 "$tmp/d.txt" > "$tmp/d18.txt"; result_jsonl "$tmp/t18.jsonl" "$tmp/d18.txt" 18
out=$("$MC" --extracts "$tmp/list-d" --shown "$tmp/t19.jsonl" "$tmp/r9" 2>"$tmp/err"); rc=$?
[ $rc = 0 ] && ok "19 of 20 checkable lines shown passes" || bad "19 of 20: rc $rc $out"
out=$("$MC" --extracts "$tmp/list-d" --shown "$tmp/t18.jsonl" "$tmp/r9" 2>"$tmp/err"); rc=$?
[ $rc = 1 ] && grep -qx "UNSEEN $tmp/d.txt 1-20 18/20" <<< "$out" && ok "18 of 20 checkable lines shown does not pass" || bad "18 of 20: rc $rc $out"

mkdir -p "$tmp/tdir"
echo "not a transcript" > "$tmp/tdir/notes.txt"
head -n 2 "$tmp/c.txt" > "$tmp/c12.txt"; result_jsonl "$tmp/tdir/t1.jsonl" "$tmp/c12.txt" 2
tail -n 1 "$tmp/c.txt" > "$tmp/c3.txt"; result_jsonl "$tmp/tdir/t2.jsonl" "$tmp/c3.txt" 1
result_jsonl "$tmp/t12.jsonl" "$tmp/c12.txt" 2
result_jsonl "$tmp/t3.jsonl" "$tmp/c3.txt" 1
shown_run --shown "$tmp/tdir"
[ $rc = 0 ] && grep -qx 'mining-coverage: 1 range checked against 2 transcripts, 0 unseen, 0 with no line long enough to check' <<< "$out" && ok "a directory PATH reads its *.jsonl files only" || bad "directory: rc $rc $out"
shown_run --shown "$tmp/t12.jsonl" --shown "$tmp/t3.jsonl"
[ $rc = 0 ] && grep -qx 'mining-coverage: 1 range checked against 2 transcripts, 0 unseen, 0 with no line long enough to check' <<< "$out" && ok "two --shown flags together, exit 0" || bad "two flags: rc $rc $out"

mkdir -p "$tmp/empty-dir"
shown_run --shown "$tmp/empty-dir"
[ $rc = 2 ] && grep -qF "$tmp/empty-dir" "$tmp/err" && ok "a directory with no transcripts exits 2 naming the path" || bad "empty dir: rc $rc $(cat "$tmp/err")"
shown_run --shown "$tmp/missing.jsonl"
[ $rc = 2 ] && grep -qF "$tmp/missing.jsonl" "$tmp/err" && ok "a missing PATH exits 2 naming the path" || bad "missing: rc $rc $(cat "$tmp/err")"
printf '%s\n' '{"message":{"role":"assistant","content":[{"type":"text","text":"no tool result here"}]}}' > "$tmp/t-noresult.jsonl"
shown_run --shown "$tmp/t-noresult.jsonl"
[ $rc = 2 ] && grep -qF "$tmp/t-noresult.jsonl" "$tmp/err" && ok "a transcript with no tool result exits 2 naming the path" || bad "no result: rc $rc $(cat "$tmp/err")"

printf '%s\n' 'ok' 'a short one' > "$tmp/s.txt"
printf '%s\n' "$tmp/s.txt" > "$tmp/list-s"
cov "$tmp/s.txt" 1-2 "$tmp/r10"
out=$("$MC" --extracts "$tmp/list-s" --shown "$tmp/t-other.jsonl" "$tmp/r10" 2>"$tmp/err"); rc=$?
[ $rc = 0 ] && grep -qx 'mining-coverage: 1 range checked against 1 transcript, 0 unseen, 1 with no line long enough to check' <<< "$out" && ok "a range of only short lines is not checkable, exit 0" || bad "short lines: rc $rc $out"

printf '%s\n' 'not json at all' '{"message":[1,2]}' '{"message":{"content":5}}' '{"message":{"content":["a plain string block"]}}' '{"message":{"content":[{"type":"tool_result","content":5}]}}' '{"message":{"content":[{"type":"tool_result","content":[{"type":"text","text":null}]}]}}' '42' > "$tmp/t-bad.jsonl"
cat "$tmp/t-str.jsonl" >> "$tmp/t-bad.jsonl"
shown_run --shown "$tmp/t-bad.jsonl"
[ $rc = 0 ] && [ ! -s "$tmp/err" ] && ok "malformed entries beside good ones are skipped, no stderr" || bad "malformed: rc $rc err $(cat "$tmp/err") $out"

expected=$(printf '%s\n' "HOLE $tmp/a.txt 1-2" "HOLE $tmp/a.txt 5-6" "HOLE $tmp/a.txt 9-10" "mining-coverage: 2 extracts, 3 holes")
run "$tmp/r3"
[ $rc = 1 ] && [ "$out" = "$expected" ] && ok "without --shown the output is unchanged" || bad "no --shown output: rc $rc $out"

# grep -n style prefixes: a line that reads "<name>:<N>:<text>" or "<N><tab><name>:<N>:<text>" counts as shown.
awk '{print "c.txt:" NR ":" $0}' "$tmp/c.txt" > "$tmp/c-name.txt"
result_jsonl "$tmp/t-name.jsonl" "$tmp/c-name.txt" 3
shown_run --shown "$tmp/t-name.jsonl"
[ $rc = 0 ] && grep -qx "$summary_shown" <<< "$out" && ok "a name:N:text grep prefix counts as shown, exit 0" || bad "name prefix: rc $rc $out"

awk '{printf "%d\\tc.txt:%d:%s\n", NR, NR, $0}' "$tmp/c.txt" > "$tmp/c-tabname.txt"
result_jsonl "$tmp/t-tabname.jsonl" "$tmp/c-tabname.txt" 3
shown_run --shown "$tmp/t-tabname.jsonl"
[ $rc = 0 ] && grep -qx "$summary_shown" <<< "$out" && ok "an N<tab>name:N:text grep prefix counts as shown, exit 0" || bad "tab name prefix: rc $rc $out"

printf '%s\n' '{"message":{"content":[{"type":"tool_result","content":""}]}}' '{"message":{"content":[{"type":"tool_result","content":[{"type":"text","text":""}]}]}}' > "$tmp/t-empty.jsonl"
shown_run --shown "$tmp/t-empty.jsonl"
[ $rc = 2 ] && grep -qF "$tmp/t-empty.jsonl" "$tmp/err" && ok "transcripts whose tool results are all empty exit 2 naming the path" || bad "empty results: rc $rc $(cat "$tmp/err")"

# A plain word and a space before the text is not a prefix: the line does not count as shown.
printf '%s\n' '{"message":{"content":[{"type":"tool_result","content":"seen alpha line the miner claims to have read\nseen beta line the miner claims to have read\nseen gamma line the miner claims to have read"}]}}' > "$tmp/t-seen.jsonl"
shown_run --shown "$tmp/t-seen.jsonl"
[ $rc = 1 ] && grep -qx "UNSEEN $tmp/c.txt 1-3 0/3" <<< "$out" && ok "a word and a space before the text does not count as shown" || bad "seen word: rc $rc $out"

# A transcript named after a mined session in LIST is refused: its extract copies lines out of it.
printf '%s\n' 'session one line that the sweep printed in full' 'session one second line printed in full' > "$tmp/sess1.txt"
printf '%s\n' 'session two line that the sweep printed in full' 'session two second line printed in full' > "$tmp/sess2.agent.txt"
result_jsonl "$tmp/sess1.jsonl" "$tmp/sess1.txt" 2
result_jsonl "$tmp/sess2.jsonl" "$tmp/sess2.agent.txt" 2
printf '%s\n' "$tmp/sess1.txt" "$tmp/sess2.agent.txt" > "$tmp/list-sess"
out=$("$MC" --extracts "$tmp/list-sess" --shown "$tmp/sess1.jsonl" 2>"$tmp/err"); rc=$?
[ $rc = 2 ] && grep -qF "$tmp/sess1.jsonl" "$tmp/err" && ok "a transcript named after a <session>.txt extract exits 2 naming it" || bad "session txt: rc $rc $(cat "$tmp/err")"
out=$("$MC" --extracts "$tmp/list-sess" --shown "$tmp/sess2.jsonl" 2>"$tmp/err"); rc=$?
[ $rc = 2 ] && grep -qF "$tmp/sess2.jsonl" "$tmp/err" && ok "a transcript named after a <session>.agent.txt extract exits 2 naming it" || bad "session agent: rc $rc $(cat "$tmp/err")"

# The same goes for a mined session's subagent transcripts, which sit under <session>/subagents/ and carry
# other names; another session's subagents folder is the miners' own and is read.
mkdir -p "$tmp/sess1/subagents/deep" "$tmp/sweep/subagents"
result_jsonl "$tmp/sess1/subagents/agent-1.jsonl" "$tmp/sess1.txt" 2
result_jsonl "$tmp/sess1/subagents/deep/agent-2.jsonl" "$tmp/sess1.txt" 2
result_jsonl "$tmp/sweep/subagents/agent-3.jsonl" "$tmp/sess1.txt" 2
cov "$tmp/sess1.txt" 1-2 "$tmp/r13"; cov "$tmp/sess2.agent.txt" 1-2 "$tmp/r13"
sub_refused=0
for p in "$tmp/sess1/subagents" "$tmp/sess1/subagents/deep/agent-2.jsonl"; do
  out=$("$MC" --extracts "$tmp/list-sess" --shown "$p" "$tmp/r13" 2>"$tmp/err"); rc=$?
  [ $rc = 2 ] && grep -qF "$p" "$tmp/err" && sub_refused=$((sub_refused + 1))
done
out=$(cd "$tmp/sess1/subagents" && "$MC" --extracts "$tmp/list-sess" --shown . "$tmp/r13" 2>"$tmp/err"); rc=$?
[ $rc = 2 ] && [ $sub_refused = 2 ] && ok "a mined session's subagents folder, a file under it, and it as the working folder exit 2" \
  || bad "mined subagents: refused $sub_refused of 2, relative rc $rc $(cat "$tmp/err")"

# Holes are printed before unseen ranges, then the two summary lines, which count one of a thing in the singular.
out=$("$MC" --extracts "$tmp/list-sess" --shown "$tmp/sweep/subagents" "$tmp/r13" 2>"$tmp/err"); rc=$?
expected=$(printf '%s\n' "UNSEEN $tmp/sess2.agent.txt 1-2 0/2" "mining-coverage: 2 extracts, 0 holes" \
  "mining-coverage: 2 ranges checked against 1 transcript, 1 unseen, 0 with no line long enough to check")
[ $rc = 1 ] && [ "$out" = "$expected" ] && ok "another session's subagents folder is read" || bad "sweep subagents: rc $rc $out $(cat "$tmp/err")"

# --auditing: the sweep's own extract is in LIST. It is skipped by id, and the sweep's miners stay readable.
printf 'a sweep line long enough to be checked by the coverage run\n' > "$tmp/sweep.txt"
printf '%s\n' "$tmp/sess1.txt" "$tmp/sess2.agent.txt" "$tmp/sweep.txt" > "$tmp/list-own"
printf 'COVERED %s 1-1\n' "$tmp/sweep.txt" | cat "$tmp/r13" - > "$tmp/r-own"
own_run() { out=$("$MC" --extracts "$tmp/list-own" "$@" "$tmp/r-own" 2>"$tmp/err"); rc=$?; }
own_run --shown "$tmp/sweep/subagents"
[ $rc = 2 ] && grep -q -- '--auditing' "$tmp/err" && ok "without --auditing the sweep's own extract blocks, and the message names the flag" || bad "own without flag: rc $rc $(cat "$tmp/err")"
own_run --shown "$tmp/sweep/subagents" --auditing sweep
[ $rc = 1 ] && grep -q 'skipped 1 extract of the auditing session sweep, unchecked' <<<"$out" && grep -q '2 extracts, ' <<<"$out" \
  && ! grep -q 'sweep.txt' <<<"$out" && ok "--auditing skips that session's extract and says so" || bad "auditing: rc $rc $out $(cat "$tmp/err")"
result_jsonl "$tmp/sweep.jsonl" "$tmp/sess1.txt" 2
own_run --shown "$tmp/sweep.jsonl" --auditing sweep
[ $rc = 2 ] && ok "--auditing still refuses the auditing session's main transcript" || bad "own transcript: rc $rc $out"
own_run --shown "$tmp/sess1/subagents" --auditing sweep
[ $rc = 2 ] && ok "--auditing exempts only the named session" || bad "other mined session: rc $rc $out"
own_run --auditing sweep
[ $rc = 2 ] && ok "--auditing without --shown exits 2" || bad "no shown: rc $rc"
cov "$tmp/c.txt" 1-2 "$tmp/r14"
out=$("$MC" --extracts "$tmp/list-c" --shown "$tmp/t-other.jsonl" "$tmp/r14" 2>"$tmp/err"); rc=$?
expected=$(printf '%s\n' "HOLE $tmp/c.txt 3-3" "UNSEEN $tmp/c.txt 1-2 0/2" "mining-coverage: 1 extract, 1 hole" \
  "mining-coverage: 1 range checked against 1 transcript, 1 unseen, 0 with no line long enough to check")
[ $rc = 1 ] && [ "$out" = "$expected" ] && ok "a hole and an unseen range in one run: the hole first, counts of one in the singular" \
  || bad "hole and unseen: rc $rc $out"

# A subfolder of DIR is not read.
mkdir -p "$tmp/tdir2/sub"
printf '%s\n' '{"message":{"content":[{"type":"tool_result","content":"unrelated text that is long enough to check"}]}}' > "$tmp/tdir2/top.jsonl"
result_jsonl "$tmp/tdir2/sub/full.jsonl" "$tmp/c.txt" 3
shown_run --shown "$tmp/tdir2"
[ $rc = 1 ] && grep -qx "UNSEEN $tmp/c.txt 1-3 0/3" <<< "$out" && ok "a jsonl in a subfolder of DIR is not read" || bad "subfolder: rc $rc $out"

# Lines that differ only after character 120 are the same key.
pfx=$(printf 'p%.0s' $(seq 1 120))
printf '%s\n' "${pfx}TAIL-ONE" > "$tmp/long.txt"
printf '%s\n' "${pfx}TAIL-TWO" > "$tmp/long-src.txt"
result_jsonl "$tmp/t-long.jsonl" "$tmp/long-src.txt" 1
printf '%s\n' "$tmp/long.txt" > "$tmp/list-long"
cov "$tmp/long.txt" 1-1 "$tmp/r11"
out=$("$MC" --extracts "$tmp/list-long" --shown "$tmp/t-long.jsonl" "$tmp/r11" 2>"$tmp/err"); rc=$?
[ $rc = 0 ] && ok "lines that differ only after character 120 count as the same" || bad "after 120: rc $rc $out"

# A separator past character 300 is not a candidate; one within the limit is.
p200=$(printf 'a%.0s' $(seq 1 200)); p305=$(printf 'b%.0s' $(seq 1 305))
printf '%s\n' 'alpha line the miner claims to have read' > "$tmp/y.txt"
printf '%s\n' "$tmp/y.txt" > "$tmp/list-y"
cov "$tmp/y.txt" 1-1 "$tmp/r12"
printf '%s\n' "{\"message\":{\"content\":[{\"type\":\"tool_result\",\"content\":\"${p200}:alpha line the miner claims to have read\"}]}}" > "$tmp/t-near.jsonl"
printf '%s\n' "{\"message\":{\"content\":[{\"type\":\"tool_result\",\"content\":\"${p305}:alpha line the miner claims to have read\"}]}}" > "$tmp/t-far.jsonl"
out=$("$MC" --extracts "$tmp/list-y" --shown "$tmp/t-near.jsonl" "$tmp/r12" 2>"$tmp/err"); rc=$?
[ $rc = 0 ] && ok "text after a separator within 300 characters counts as shown" || bad "near separator: rc $rc $out"
out=$("$MC" --extracts "$tmp/list-y" --shown "$tmp/t-far.jsonl" "$tmp/r12" 2>"$tmp/err"); rc=$?
[ $rc = 1 ] && grep -qx "UNSEEN $tmp/y.txt 1-1 0/1" <<< "$out" && ok "text after a separator past 300 characters does not count as shown" || bad "far separator: rc $rc $out"

exit $fail
