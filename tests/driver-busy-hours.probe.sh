#!/bin/bash
# Fixture check for bin/driver-busy-hours: gap counting, the time window, replies per model,
# subagent files left out, and the --slug resolution and usage errors.
# Usage: tests/driver-busy-hours.probe.sh   (from anywhere)

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/deep-line-row.sh
. "$ROOT/tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }
BIN="$ROOT/plugins/seyag/bin/driver-busy-hours"
[ -x "$BIN" ] || { echo "FAIL: $BIN is not executable (chmod +x it)"; exit 1; }
export SYG_CONFIG=0
unset CLAUDE_CONFIG_DIR
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export CLAUDE_PROJECTS_DIR="$tmp/projects"
proj="$CLAUDE_PROJECTS_DIR/-home-user-Projects-demo"
mkdir -p "$proj/s1/subagents" "$CLAUDE_PROJECTS_DIR/-home-user-Projects-demo-two" "$CLAUDE_PROJECTS_DIR/-home-x-two"

line() { # line <type> <utc time> [model]
    jq -cn --arg t "$1" --arg ts "$2" --arg m "${3:-}" \
        '{type: $t, timestamp: $ts} + (if $m == "" then {} else {message: {model: $m}} end)'
}
# s1: 10:00 → 10:02 (120 s) → 10:04 (120 s) busy; 10:30 is a 26-minute gap (idle); 10:31 (60 s);
# a line at 23:00 the day before sits outside the window; one untimed and one unparsable line.
{ line user 2026-10-25T23:00:00Z
  line user 2026-10-26T10:00:00Z
  line assistant 2026-10-26T10:02:00Z claude-sonnet-5-5
  line assistant 2026-10-26T10:04:00Z claude-opus-5-5
  line user 2026-10-26T10:30:00Z
  line assistant 2026-10-26T10:31:00Z claude-sonnet-5-5
  line assistant 2026-10-26T10:31:30Z '<synthetic>'
  echo '{"type":"custom-title","timestamp":null}'
  echo '{"type":"api-request-blob","timestamp":"2026-10-26T10:03:00Z","message":{"id":"mblob","model":"claude-opus-5-5"}}'
  echo '{not json'; } > "$proj/s1.jsonl"
line assistant 2026-10-26T10:00:30Z claude-haiku-5-5 > "$proj/s1/subagents/agent-a.jsonl"
line user 2026-10-24T09:00:00Z > "$proj/s2.jsonl"

out=$("$BIN" --slug=-home-user-Projects-demo --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --json)
[ "$(jq -r .busy_seconds <<< "$out")" = 330 ] && ok "busy = gaps of 300 s or less (120+120+60+30)" || bad "busy_seconds: $(jq -c . <<< "$out")"
[ "$(jq -r '.sessions | length' <<< "$out")" = 1 ] && ok "a session with no events in the window is left out" || bad "sessions: $(jq -c .sessions <<< "$out")"
[ "$(jq -r '.sessions[0].events' <<< "$out")" = 6 ] && ok "only timed lines inside the window count as events" || bad "events: $(jq -c .sessions <<< "$out")"
[ "$(jq -c '.sessions[0].replies_by_model' <<< "$out")" = '{"claude-sonnet-5-5":2,"claude-opus-5-5":1}' ] \
    && ok "replies per model, <synthetic> and subagent files left out" || bad "models: $(jq -c .sessions <<< "$out")"

out=$("$BIN" --slug=-home-user-Projects-demo --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --gap 1800 --json)
[ "$(jq -r .busy_seconds <<< "$out")" = 1890 ] && ok "--gap widens what counts as busy" || bad "gap 1800: $(jq -r .busy_seconds <<< "$out")"

out=$("$BIN" --slug demo --since 2026-10-26T10:03Z --until 2026-10-26T10:31:10Z --json)
[ "$(jq -r .busy_seconds <<< "$out")" = 60 ] && ok "a tail slug resolves; the window clips events" || bad "window: $(jq -c . <<< "$out")"

"$BIN" --slug two --since 2026-10-26 --until 2026-10-26 > /dev/null 2> "$tmp/err"; rc=$?
[ $rc = 2 ] && grep -q '2 folders' "$tmp/err" && ok "an ambiguous tail exits 2 and names the matches" || bad "ambiguous: rc=$rc $(cat "$tmp/err")"
"$BIN" --slug nope --since 2026-10-26 --until 2026-10-26 > /dev/null 2> "$tmp/err"; rc=$?
[ $rc = 2 ] && grep -q 'no folder' "$tmp/err" && ok "an unknown slug exits 2" || bad "unknown: rc=$rc $(cat "$tmp/err")"
"$BIN" --slug demo --since 10/26 --until 2026-10-26 > /dev/null 2> "$tmp/err"; rc=$?
[ $rc = 2 ] && grep -q 'bad time' "$tmp/err" && ! grep -q 'outside the supported date range' "$tmp/err" && ok "a bad time is refused and names the forms" || bad "bad time: rc=$rc $(cat "$tmp/err")"
# A date outside the calendar in a zone west of UTC (year 1 local) is a usage error that says the range, not a traceback.
TZ=America/New_York "$BIN" --slug demo --since 0001-01-01 --until 2026-10-26 > /dev/null 2> "$tmp/err"; rc=$?
[ $rc = 2 ] && grep -q "bad time '0001-01-01': outside the supported date range (years 1 to 9999)" "$tmp/err" && ! grep -q Traceback "$tmp/err" && ok "--since 0001-01-01 is outside the supported date range (New_York)" || bad "year 1 since: rc=$rc $(cat "$tmp/err")"
# --until 9999-12-31: the end-of-day bump leaves the calendar in New_York and in Tokyo alike (measured: both refuse).
TZ=America/New_York "$BIN" --slug demo --since 2026-10-26 --until 9999-12-31 > /dev/null 2> "$tmp/err"; rc=$?
[ $rc = 2 ] && grep -q "bad time '9999-12-31': outside the supported date range (years 1 to 9999)" "$tmp/err" && ! grep -q Traceback "$tmp/err" && ok "--until 9999-12-31 is outside the supported date range (New_York)" || bad "until 9999 NY: rc=$rc $(cat "$tmp/err")"
TZ=Asia/Tokyo "$BIN" --slug demo --since 2026-10-26 --until 9999-12-31 > /dev/null 2> "$tmp/err"; rc=$?
[ $rc = 2 ] && grep -q "bad time '9999-12-31': outside the supported date range (years 1 to 9999)" "$tmp/err" && ! grep -q Traceback "$tmp/err" && ok "--until 9999-12-31 is outside the supported date range (Tokyo: the same bound refuses there too)" || bad "until 9999 Tokyo: rc=$rc $(cat "$tmp/err")"
"$BIN" --slug demo > /dev/null 2>&1; rc=$?
[ $rc = 2 ] && ok "missing --since/--until exits 2" || bad "missing args: rc=$rc"
help=$("$BIN" --help)   # captured first: under pipefail, grep -q exiting early would SIGPIPE the producer
grep -q 'Busy time is the sum' <<< "$help" && ok "--help prints the docstring" || bad "--help"
"$BIN" --slug demo --since 2026-10-27 --until 2026-10-26 > /dev/null 2>&1; rc=$?
[ $rc = 2 ] && ok "--since after --until exits 2" || bad "reversed window: rc=$rc"
CLAUDE_PROJECTS_DIR="$tmp/none" "$BIN" --slug demo --since 2026-10-26 --until 2026-10-26 > /dev/null 2>&1; rc=$?
[ $rc = 2 ] && ok "a missing projects root exits 2" || bad "missing root: rc=$rc"

# Local-time windows: a bare date is the local day through 23:59:59.999999, in any TZ.
loc="$CLAUDE_PROJECTS_DIR/-home-user-Projects-loc"; mkdir -p "$loc"
{ line user 2026-10-26T06:58:00Z; line user 2026-10-26T07:00:00Z     # 23:58, 00:00 in Los Angeles (UTC-7)
  line user 2026-10-26T15:00:00Z; line user 2026-10-26T15:01:00Z     # 00:00, 00:01 in Tokyo (UTC+9)
  line user 2026-10-27T06:59:00Z; line user 2026-10-27T06:59:59.5Z; } > "$loc/s.jsonl"
out=$(TZ=America/Los_Angeles "$BIN" --slug loc --since 2026-10-26 --until 2026-10-26 --json)
[ "$(jq -r .busy_seconds <<< "$out")" = 120 ] && [ "$(jq -r '.sessions[0].events' <<< "$out")" = 5 ] \
    && ok "Los Angeles day: the gap before local midnight is out, the last half-second before the next one is in" \
    || bad "LA window: $(jq -c '{busy_seconds, sessions}' <<< "$out")"
out=$(TZ=Asia/Tokyo "$BIN" --slug loc --since 2026-10-27 --until 2026-10-27 --json)
[ "$(jq -r '.sessions[0].events' <<< "$out")" = 4 ] && ok "Tokyo day starts at 15:00Z" || bad "Tokyo window: $(jq -c .sessions <<< "$out")"

# One reply spans several lines sharing a message id; naive and non-string timestamps; overlap.
odd="$CLAUDE_PROJECTS_DIR/-home-user-Projects-odd"; mkdir -p "$odd"
{ jq -cn '{type: "assistant", timestamp: "2026-10-26T10:00:00Z", message: {id: "m1", model: "claude-opus-5-5"}}'
  jq -cn '{type: "assistant", timestamp: "2026-10-26T10:00:01Z", message: {id: "m1", model: "claude-opus-5-5"}}'
  jq -cn '{type: "assistant", timestamp: "2026-10-26T10:00:02Z", message: {id: "m2", model: "claude-opus-5-5"}}'
  echo '{"type":"user","timestamp":"2026-10-26T10:02:00"}'
  echo '{"type":"user","timestamp":123}'; } > "$odd/a.jsonl"
{ line user 2026-10-26T10:01:00Z; line user 2026-10-26T10:04:00Z; } > "$odd/b.jsonl"
out=$("$BIN" --slug odd --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --json 2> "$tmp/err"); rc=$?
[ $rc = 0 ] && ok "naive and non-string timestamps don't crash" || bad "odd timestamps: rc=$rc $(cat "$tmp/err")"
[ "$(jq -r '.sessions[0].replies_by_model."claude-opus-5-5"' <<< "$out")" = 2 ] && ok "replies count message ids, not lines" || bad "replies: $(jq -c .sessions <<< "$out")"
[ "$(jq -r '.sessions[0].busy_seconds' <<< "$out")" = 120 ] && ok "a naive transcript timestamp is read as UTC" || bad "naive: $(jq -c .sessions <<< "$out")"
[ "$(jq -r .busy_seconds <<< "$out")" = 240 ] && ok "the total is the union of overlapping sessions (10:00-10:04)" || bad "union: $(jq -c . <<< "$out")"
out=$("$BIN" --slug odd --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --session b --json)
[ "$(jq -r '.sessions | map(.session) | join(",")' <<< "$out")" = b ] && [ "$(jq -r .busy_seconds <<< "$out")" = 180 ] \
    && ok "--session keeps only the named sessions" || bad "--session: $(jq -c . <<< "$out")"

# Antigravity (agy) root driver union: merges root agy transcript intervals and excludes child subagents.
agy_db="$tmp/agy.db"
agy_brain="$tmp/agy-brain"
mkdir -p "$agy_brain/agyroot1/.system_generated/logs" "$agy_brain/agychild/.system_generated/logs"
python3 -I - "$agy_db" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("CREATE TABLE conversation_summaries (conversation_id text primary key, workspace_uris text, nesting_depth int, parent_conversation_id text)")
c.execute("INSERT INTO conversation_summaries VALUES ('agyroot1', '[\"file:///home/user/Projects/odd\"]', 0, '')")
c.execute("INSERT INTO conversation_summaries VALUES ('agychild', '[\"file:///home/user/Projects/odd\"]', 1, 'agyroot1')")
c.commit()
PY
cat > "$agy_brain/agyroot1/.system_generated/logs/transcript.jsonl" <<'EOF'
{"type":"USER_INPUT","created_at":"2026-10-26T10:10:00Z"}
{"type":"PLANNER_RESPONSE","created_at":"2026-10-26T10:12:00Z"}
EOF
cat > "$agy_brain/agychild/.system_generated/logs/transcript.jsonl" <<'EOF'
{"type":"USER_INPUT","created_at":"2026-10-26T11:00:00Z"}
{"type":"PLANNER_RESPONSE","created_at":"2026-10-26T11:05:00Z"}
EOF
out_agy=$(SYG_AGY_SUMMARIES_DB="$agy_db" SYG_AGY_BRAIN_DIR="$agy_brain" "$BIN" --slug odd --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --json)
# Claude union was 240s (10:00-10:04); agyroot1 adds 120s (10:10-10:12) -> 360s; agychild (300s) is excluded!
[ "$(jq -r .busy_seconds <<< "$out_agy")" = 360 ] \
  && jq -e '(.sessions | any(.session == "agyroot1" and .busy_seconds == 120 and .replies_by_model.agy == 1)) and ((.sessions | any(.session == "agychild")) | not)' <<< "$out_agy" >/dev/null \
  && ok "agy root driver intervals merge into busy_seconds while child subagents are excluded" \
  || bad "agy busy-hours union: $(jq -c . <<< "$out_agy")"

# The pre-SYG_ names are not read: with them set (and CLAUDE_PROJECTS_DIR explicit) no agy rows join.
out_old=$(AGY_SUMMARIES_DB="$agy_db" AGY_BRAIN_DIR="$agy_brain" "$BIN" --slug odd --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --json)
[ "$(jq -r .busy_seconds <<< "$out_old")" = 240 ] && jq -e '.sessions | any(.session == "agyroot1") | not' <<< "$out_old" >/dev/null \
  && ok "old AGY_SUMMARIES_DB / AGY_BRAIN_DIR names are ignored" \
  || bad "old agy names honoured: $(jq -c . <<< "$out_old")"

# Project driven exclusively in agy (no folder in CLAUDE_PROJECTS_DIR): resolves via agy workspace_uris!
mkdir -p "$agy_brain/agyonly1/.system_generated/logs"
python3 -I - "$agy_db" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("INSERT INTO conversation_summaries VALUES ('agyonly1', '[\"file:///home/user/Projects/pure-agy\"]', 0, '')")
c.commit()
PY
cat > "$agy_brain/agyonly1/.system_generated/logs/transcript.jsonl" <<'EOF'
{"type":"USER_INPUT","created_at":"2026-10-26T14:00:00Z"}
{"type":"PLANNER_RESPONSE","created_at":"2026-10-26T14:03:00Z"}
EOF
out_pure=$(SYG_AGY_SUMMARIES_DB="$agy_db" SYG_AGY_BRAIN_DIR="$agy_brain" "$BIN" --slug pure-agy --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --json); rc_pure=$?
[ "$rc_pure" = 0 ] && [ "$(jq -r .busy_seconds <<< "$out_pure")" = 180 ] && [ "$(jq -r .folder <<< "$out_pure")" = "-home-user-Projects-pure-agy" ] \
  && ok "agy-only project with no Claude folder resolves cleanly" \
  || bad "agy-only project: rc=$rc_pure out=$out_pure"


# Without CLAUDE_PROJECTS_DIR the root is CLAUDE_CONFIG_DIR/projects (HOME is a fixture: no real agy data).
mkdir -p "$tmp/cfg" "$tmp/nohome"; ln -s "$CLAUDE_PROJECTS_DIR" "$tmp/cfg/projects"
out=$(env -u CLAUDE_PROJECTS_DIR HOME="$tmp/nohome" CLAUDE_CONFIG_DIR="$tmp/cfg" "$BIN" --slug=-home-user-Projects-demo --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --json)
[ "$(jq -r .busy_seconds <<< "$out")" = 330 ] && ok "default root is CLAUDE_CONFIG_DIR/projects" || bad "config dir root: $out"
out=$(HOME="$tmp/nohome" CLAUDE_CONFIG_DIR="$tmp/nope" "$BIN" --slug=-home-user-Projects-demo --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --json)
[ "$(jq -r .busy_seconds <<< "$out")" = 330 ] && ok "CLAUDE_PROJECTS_DIR wins over CLAUDE_CONFIG_DIR" || bad "projects dir root: $out"

# An empty CLAUDE_PROJECTS_DIR counts as unset: the agy merge stays on (the Claude root is CLAUDE_CONFIG_DIR/projects).
agyhome="$tmp/agyhome"; mkdir -p "$agyhome/.gemini/antigravity-cli"
ln -sfn "$agy_db" "$agyhome/.gemini/antigravity-cli/conversation_summaries.db"; ln -sfn "$agy_brain" "$agyhome/.gemini/antigravity-cli/brain"
out=$(CLAUDE_PROJECTS_DIR='' HOME="$agyhome" CLAUDE_CONFIG_DIR="$tmp/cfg" "$BIN" --slug odd --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --json)
[ "$(jq -r .busy_seconds <<< "$out")" = 360 ] && jq -e '.sessions | any(.session == "agyroot1")' <<< "$out" >/dev/null \
  && ok "an empty CLAUDE_PROJECTS_DIR is unset: agy root conversations still merge" || bad "empty projects dir: $(jq -c '{busy_seconds, sessions}' <<< "$out")"

# An empty SYG_AGY_SUMMARIES_DB is unset: with SYG_AGY_BRAIN_DIR set, the default DB under HOME is read (the merged total).
out=$(SYG_AGY_SUMMARIES_DB='' SYG_AGY_BRAIN_DIR="$agy_brain" HOME="$agyhome" CLAUDE_PROJECTS_DIR="$CLAUDE_PROJECTS_DIR" "$BIN" --slug odd --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --json)
[ "$(jq -r .busy_seconds <<< "$out")" = 360 ] && jq -e '.sessions | any(.session == "agyroot1")' <<< "$out" >/dev/null \
  && ok "an empty SYG_AGY_SUMMARIES_DB is unset: the default DB under HOME is read" || bad "empty summaries db: $(jq -c '{busy_seconds, sessions}' <<< "$out")"

# Wrong JSON types in a transcript (a non-object message, a non-string model or id): skipped, the valid replies still count, no crash.
wt="$CLAUDE_PROJECTS_DIR/-home-user-Projects-wrongtype"; mkdir -p "$wt"
{ echo '{"type":"assistant","timestamp":"2026-10-26T10:00:00Z","message":"text"}'
  echo '{"type":"assistant","timestamp":"2026-10-26T10:01:00Z","message":{"id":"w1","model":["x"]}}'
  echo '{"type":"assistant","timestamp":"2026-10-26T10:02:00Z","message":{"id":["not-a-string"],"model":"claude-opus-5-5"}}'
  echo '{"type":"assistant","timestamp":"2026-10-26T10:03:00Z","message":{"id":"w2","model":"claude-opus-5-5"}}'; } > "$wt/s.jsonl"
out=$("$BIN" --slug wrongtype --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --json 2> "$tmp/err"); rc=$?
[ $rc = 0 ] && [ "$(jq -r '.sessions[0].busy_seconds' <<< "$out")" = 180 ] && [ "$(jq -c '.sessions[0].replies_by_model' <<< "$out")" = '{"claude-opus-5-5":2}' ] && ! grep -q Traceback "$tmp/err" \
  && ok "non-object message is skipped, a non-string model is skipped, a non-string id counts as no id; no crash" || bad "wrong types: rc=$rc $(cat "$tmp/err") $(jq -c . <<< "$out")"

# A negative --gap is a usage error.
"$BIN" --slug demo --since 2026-10-26 --until 2026-10-26 --gap -5 > /dev/null 2> "$tmp/err"; rc=$?
[ $rc = 2 ] && grep -q -- '--gap must not be negative' "$tmp/err" && ok "a negative --gap exits 2" || bad "negative gap: rc=$rc $(cat "$tmp/err")"
"$BIN" --slug demo --since 2026-10-26 --until 2026-10-26 --gap 0 --json > /dev/null 2>&1; rc=$?
[ $rc = 0 ] && ok "--gap 0 is allowed" || bad "gap 0: rc=$rc"

# A slug names one folder: '/' or '..' is a usage error (exit 2) before any scan. A trailing
# slash used to resolve to folder "" and merge agy sessions that have no workspace.
for s in 'odd/' '-home-user-Projects-odd/' 'a..b' '../odd'; do
  "$BIN" --slug="$s" --since 2026-10-26 --until 2026-10-26 --json > "$tmp/out" 2> "$tmp/err"; rc=$?
  [ $rc = 2 ] && [ ! -s "$tmp/out" ] && grep -q "may not contain '/' or '..'" "$tmp/err" \
    && ok "--slug '$s' is a usage error naming the rule" || bad "--slug '$s': rc=$rc out=$(cat "$tmp/out") err=$(cat "$tmp/err")"
done

# A line nested too deep (RecursionError, not ValueError) is skipped like a broken line; the stack is
# pinned because how deep is too deep follows the stack size.
deep=$(deep_json)
deepdir="$CLAUDE_PROJECTS_DIR/-home-user-Projects-deepdemo"
mkdir -p "$deepdir"
{ echo '{"type":"assistant","timestamp":"2026-10-26T10:00:00Z","message":{"id":"g1","model":"claude-sonnet-5-5"}}'
  printf '{"type":"assistant","timestamp":"2026-10-26T10:01:00Z","message":{"id":"d1","model":"claude-opus-5-5"},"x":%s}\n' "$deep"
  echo '{"type":"assistant","timestamp":"2026-10-26T10:02:00Z","message":{"id":"g2","model":"claude-sonnet-5-5"}}'; } > "$deepdir/s.jsonl"
out=$( (ulimit -Ss 8192; "$BIN" --slug deepdemo --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --json 2> "$tmp/err") ); rc=$?
[ $rc = 0 ] && ! grep -q Traceback "$tmp/err" && [ "$(jq -r .busy_seconds <<< "$out")" = 120 ] \
  && [ "$(jq -c '.sessions[0].replies_by_model' <<< "$out")" = '{"claude-sonnet-5-5":2}' ] \
  && ok "a Claude transcript line nested too deep is skipped; the replies either side still count" \
  || bad "deep Claude line: rc=$rc err=$(cat "$tmp/err") out=$(jq -c . <<< "$out")"

# Antigravity: a workspace_uris value nested too deep reads as no slug; a file:// URI that urlparse
# refuses (file://[bad) is skipped and the next URI still names the folder; a PLANNER_RESPONSE line
# nested too deep is skipped while the replies either side count.
rb_db="$tmp/agy-robust.db"; rb_brain="$tmp/agy-robust-brain"
rb_uri="$tmp/deep-uri.txt"; printf '%s' "$deep" > "$rb_uri"
mkdir -p "$rb_brain/agydeepuri/.system_generated/logs" "$rb_brain/agybad/.system_generated/logs" "$rb_brain/agyrobust1/.system_generated/logs"
python3 -I - "$rb_db" "$rb_uri" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("CREATE TABLE conversation_summaries (conversation_id text primary key, workspace_uris text, nesting_depth int, parent_conversation_id text)")
rows = [("agydeepuri", open(sys.argv[2]).read()),
        ("agybad", '["file://[bad", "file:///home/user/Projects/robust"]'),
        ("agyrobust1", '["file:///home/user/Projects/robust"]')]
for cid, uris in rows:
    c.execute("INSERT INTO conversation_summaries VALUES (?, ?, 0, '')", (cid, uris))
c.commit()
PY
cat > "$rb_brain/agydeepuri/.system_generated/logs/transcript.jsonl" <<'EOF'
{"type":"PLANNER_RESPONSE","created_at":"2026-10-26T14:00:00Z"}
EOF
cat > "$rb_brain/agybad/.system_generated/logs/transcript.jsonl" <<'EOF'
{"type":"USER_INPUT","created_at":"2026-10-26T13:00:00Z"}
{"type":"PLANNER_RESPONSE","created_at":"2026-10-26T13:02:00Z"}
EOF
{ echo '{"type":"USER_INPUT","created_at":"2026-10-26T10:10:00Z"}'
  printf '{"type":"PLANNER_RESPONSE","created_at":"2026-10-26T10:11:00Z","x":%s}\n' "$deep"
  echo '{"type":"PLANNER_RESPONSE","created_at":"2026-10-26T10:12:00Z"}'; } > "$rb_brain/agyrobust1/.system_generated/logs/transcript.jsonl"
out=$( (ulimit -Ss 8192; SYG_AGY_SUMMARIES_DB="$rb_db" SYG_AGY_BRAIN_DIR="$rb_brain" "$BIN" --slug robust --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --json 2> "$tmp/err") ); rc=$?
[ $rc = 0 ] && ! grep -q Traceback "$tmp/err" && [ "$(jq -r .busy_seconds <<< "$out")" = 240 ] \
  && jq -e '(.sessions | any(.session == "agyrobust1" and .busy_seconds == 120 and .replies_by_model.agy == 1)) and (.sessions | any(.session == "agybad" and .busy_seconds == 120)) and ((.sessions | any(.session == "agydeepuri")) | not)' <<< "$out" >/dev/null \
  && ok "agy: a too-deep workspace_uris, a urlparse-refused URI and a too-deep PLANNER_RESPONSE are skipped; the rest counts" \
  || bad "agy robust rows: rc=$rc err=$(cat "$tmp/err") out=$(jq -c . <<< "$out")"

# Antigravity: a URI that is only a .git folder counts for its parent's slug; a URI naming another host does not count for the local slug.
gd_db="$tmp/agy-gitrow.db"; gd_brain="$tmp/agy-gitrow-brain"
mkdir -p "$gd_brain/agygitrow/.system_generated/logs" "$gd_brain/agyhostrow/.system_generated/logs" "$CLAUDE_PROJECTS_DIR/-home-user-Projects-gitrow"
python3 -I - "$gd_db" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("CREATE TABLE conversation_summaries (conversation_id text primary key, workspace_uris text, nesting_depth int, parent_conversation_id text)")
for cid, uris in (("agygitrow", '["file:///home/user/Projects/gitrow/.git"]'),
                  ("agyhostrow", '["file://otherhost/home/user/Projects/gitrow"]')):
    c.execute("INSERT INTO conversation_summaries VALUES (?, ?, 0, '')", (cid, uris))
c.commit()
PY
printf '%s\n' '{"type":"USER_INPUT","created_at":"2026-10-26T10:00:00Z"}' '{"type":"PLANNER_RESPONSE","created_at":"2026-10-26T10:01:00Z"}' > "$gd_brain/agygitrow/.system_generated/logs/transcript.jsonl"
printf '%s\n' '{"type":"USER_INPUT","created_at":"2026-10-26T11:00:00Z"}' '{"type":"PLANNER_RESPONSE","created_at":"2026-10-26T11:01:00Z"}' > "$gd_brain/agyhostrow/.system_generated/logs/transcript.jsonl"
out=$(SYG_AGY_SUMMARIES_DB="$gd_db" SYG_AGY_BRAIN_DIR="$gd_brain" "$BIN" --slug gitrow --since 2026-10-26T00:00Z --until 2026-10-26T23:59Z --json 2> "$tmp/err"); rc=$?
[ $rc = 0 ] && ! grep -q Traceback "$tmp/err" && jq -e '[.sessions[].session] == ["agygitrow"]' <<< "$out" >/dev/null && [ "$(jq -r .busy_seconds <<< "$out")" = 60 ] \
  && ok "agy: a URI that is only a .git folder counts for its parent's slug; a URI naming another host does not count for the local slug" \
  || bad "agy .git and other-host rows: rc=$rc err=$(cat "$tmp/err") out=$(jq -c . <<< "$out")"

# slug_of_cwd (agy_discovery): a trailing worktree folder is dropped with or without a final slash, a folder
# below the worktree is not dropped, an empty path gives an empty slug, and a path that is only a worktree
# suffix (/.claude/worktrees/feat-x) is dropped whole, so it gives an empty slug too.
want_slugs='["-home-user-Projects-odd", "-home-user-Projects-odd", "-home-user-Projects-odd", "-home-user-Projects-odd--claude-worktrees-feat-x-sub", "", ""]'
got_slugs=$(python3 -I -B -c '
import json, sys
sys.path.insert(0, sys.argv[1])
from agy_discovery import slug_of_cwd
paths = ["/home/user/Projects/odd", "/home/user/Projects/odd/.claude/worktrees/feat-x",
         "/home/user/Projects/odd/.claude/worktrees/feat-x/", "/home/user/Projects/odd/.claude/worktrees/feat-x/sub", "",
         "/.claude/worktrees/feat-x"]
print(json.dumps([slug_of_cwd(p) for p in paths]))' "$ROOT/plugins/seyag/lib" 2> "$tmp/err"); rc=$?
[ $rc = 0 ] && [ "$got_slugs" = "$want_slugs" ] \
  && ok "slug_of_cwd: plain path, worktree with and without a final slash, a deeper folder below a worktree, empty, and a path that is only a worktree suffix (empty slug)" \
  || bad "slug_of_cwd: rc=$rc got=$got_slugs err=$(cat "$tmp/err")"

exit $fail
