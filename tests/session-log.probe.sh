#!/bin/bash
# Fixture check for bin/session-log against a synthetic projects root and ledger.
# Usage: tests/session-log.probe.sh   (from anywhere)
# Fixture clock: TZ=America/New_York (EDT, UTC-4), so local 2026-09-24 starts at 04:00Z.

set -uo pipefail
SL="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/plugins/seyag/bin/session-log"
T=$(mktemp -d); trap 'chmod -R u+rwx "$T" 2>/dev/null || true; rm -rf "$T"' EXIT
# HOME is pinned to $T so cleanup_window reads ~/.claude/settings.json under the temp root (when CLAUDE_CONFIG_DIR is unset), never the runner's real home.
export TZ=America/New_York HOME="$T" CLAUDE_PROJECTS_DIR="$T/projects" SESSION_LEDGER="$T/ledger.tsv" CLAUDE_SESSION_ARCHIVE="$T/archive" PYTHONDONTWRITEBYTECODE=1 SYG_CONFIG=0
unset CLAUDE_CONFIG_DIR SYG_AGY_BRAIN_DIR SYG_AGY_SUMMARIES_DB ANTIGRAVITY_APP_DATA_DIR XDG_CONFIG_HOME SYG_SESSION_LOG_EXPECTED_EXITS
# grep's two extra sources (prompt history, mined corpus) are off for every case below except the ones run through xrun, so the final line keeps its two-source-free form.
export SYG_SESSION_LOG_HISTORY=off SYG_SESSION_LOG_CORPUS=off
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }
ALL="$T/all.out"   # every stdout+stderr, for the id-leak check
run() { "$SL" "$@" > "$T/out" 2> "$T/err"; rc=$?; cat "$T/out" "$T/err" >> "$ALL"; return $rc; }
# xrun [VAR=value ...] -- ARGS: like run, with both extra sources back to their defaults unless a VAR=value says otherwise.
xrun() {
  local envs=(-u SYG_SESSION_LOG_HISTORY -u SYG_SESSION_LOG_CORPUS)
  while [ "$1" != -- ]; do envs+=("$1"); shift; done
  shift
  env "${envs[@]}" "$SL" "$@" > "$T/out" 2> "$T/err"; rc=$?; cat "$T/out" "$T/err" >> "$ALL"; return $rc
}

A_ID=aaaaaaaa-1111-4000-8000-000000000001; B_ID=aaaaaaaa-2222-4000-8000-000000000002; C_ID=cccccccc-3333-4000-8000-000000000003
BRIDGE=cse_01AAAAAAAAAAAAAAAAAAAAAA; CLOUD=cse_01ZZZZZZZZZZZZZZZZZZZZZZ
# Two fixture uuids positioned so the grep-snippet's +-100-char window lands 1 char inside each
# (65 filler chars on either side of an 11-char match word = a boundary at offset 1 into the id):
CLIP1=11111111-2222-4000-8000-000000000111; CLIP2=99999999-8888-4000-8000-000000000222
CLIP_DOTS=$(printf '.%.0s' $(seq 1 65))
# uuids of two local mineable entries, duplicated into the archive fixture below so dedup can be checked
U1=aaaaaaaa-a111-4000-8000-0000000000a1; U2=aaaaaaaa-a222-4000-8000-0000000000a2
ARCH_CLOUD=cse_01BBBBBBBBBBBBBBBBBBBBBB   # a cloud-only archive session: no local transcript ever
ALPHA="$T/projects/-home-deck-Projects-alpha"; BETA="$T/projects/-home-deck-Projects-beta"
mkdir -p "$ALPHA/$A_ID/subagents" "$BETA"
cat > "$ALPHA/$A_ID.jsonl" <<EOF
{"type":"bridge-session","sessionId":"$A_ID","bridgeSessionId":"$BRIDGE"}
{"type":"ai-title","aiTitle":"AI Title A"}
{"type":"custom-title","customTitle":"Custom Title A"}
{"type":"user","timestamp":"2026-09-24T03:30:00Z","message":{"content":"early bird"}}
{"parentUuid":null,"type":"user","timestamp":"2026-09-24T04:30:00Z","uuid":"$U1","message":{"content":"please fix the parser"}}
{"type":"assistant","timestamp":"2026-09-24T04:31:00Z","message":{"content":[{"type":"thinking","thinking":"secret fix the parser thoughts"},{"type":"text","text":"On it."},{"type":"tool_use","name":"Bash","input":{"command":"grep -r foo ~"}}]}}
{"type":"user","timestamp":"2026-09-24T04:32:00Z","message":{"content":[{"type":"tool_result","is_error":true,"content":"blocked by broad-walk-guard"},{"type":"text","text":"array-form turn"}]}}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T04:33:00Z","content":"wait, not that folder"}
{"type":"user","timestamp":"2026-09-24T04:34:00Z","message":{"content":"<system-reminder>hiddenword inside</system-reminder> visible text"}}
EOF
# The em dash is stored as the six-character JSON escape (backslash u2014), never as the character:
# printf's format collapses the doubled backslash below to one.
printf '{"type":"user","timestamp":"2026-09-24T04:35:30Z","message":{"content":"the dash \\u2014 phrase"}}\n' >> "$ALPHA/$A_ID.jsonl"
cat >> "$ALPHA/$A_ID.jsonl" <<EOF
{"type":"user","timestamp":"2026-09-24T04:35:45Z","message":{"content":"leaked-marker cse_01AAAAAAAAAAAAAAAAAAAAAA at /tmp/x/aaaaaaaa-1111-4000-8000-000000000001/tasks/y.output done"}}
{"type":"assistant","timestamp":"2026-09-24T04:35:50Z","message":{"content":[{"type":"text","text":"${CLIP1}${CLIP_DOTS}clip-marker${CLIP_DOTS}${CLIP2}"}]}}
{"type":"user","timestamp":"2026-09-24T04:36:00Z","isMeta":true,"message":{"content":"meta noise"}}
{"message":{"content":[{"type":"tool_use","name":"Bash","input":{"events":[{"type":"user","timestamp":"2026-09-24T09:09:00Z","data":"nested"}],"command":"echo nested"}},{"type":"text","text":"nested marker reply"}]},"type":"assistant","timestamp":"2026-09-24T04:31:30Z"}
{not json at all
EOF
D_ID=eeeeeeee-5555-4000-8000-000000000005   # only non-mineable timestamped entries: never a row
cat > "$BETA/$D_ID.jsonl" <<EOF
{"type":"custom-title","customTitle":"System only"}
{"type":"system","timestamp":"2026-09-24T07:00:00Z","content":"turn_duration"}
{"type":"attachment","timestamp":"2026-09-24T07:01:00Z","attachment":{"type":"text"}}
EOF
UNKNOWN=ffffffff-0000-4000-8000-00000000000f
cat > "$ALPHA/$A_ID/subagents/agent-0123456789abcdef0.jsonl" <<EOF
{"type":"user","timestamp":"2026-09-24T04:40:00Z","message":{"content":"subagent only text"}}
EOF
cat > "$ALPHA/$B_ID.jsonl" <<EOF
{"type":"bridge-session","sessionId":"$B_ID","bridgeSessionId":"$BRIDGE"}
{"type":"user","timestamp":"2026-09-24T05:00:00Z","uuid":"$U2","message":{"content":"second transcript turn"}}
{"type":"assistant","timestamp":"2026-09-24T05:01:00Z","message":{"content":[{"type":"text","text":"reply two"}]}}
{"type":"user","timestamp":"2026-09-24T05:02:00Z","message":{"content":"third turn"}}
{"type":"assistant","timestamp":"2026-09-24T05:03:00Z","message":{"content":[{"type":"text","text":"reply three"}]}}
EOF
cat > "$BETA/$C_ID.jsonl" <<EOF
{"type":"custom-title","customTitle":"Session $C_ID wrap-up"}
{"type":"user","timestamp":"2026-09-24T06:00:00Z","message":{"content":"beta project turn"}}
{"type":"assistant","timestamp":"2026-09-24T06:01:00Z","message":{"content":[{"type":"text","text":"jq is nice"},{"type":"tool_use","name":"Read","input":{"file_path":"/x"}}]}}
EOF

# 1. list
run list && ok "list exits 0" || bad "list exit $rc: $(cat "$T/err")"
# The header names the zone in force NOW, so the expected abbreviation follows today's DST state.
_pipe_out=$(head -1 "$T/out") && grep -qxF "# times local ($(date +%Z))" <<<"$_pipe_out" && ok "list header names the local zone" || bad "list header: $(head -1 "$T/out")"
[ "$(tail -1 "$T/out")" = "3 transcripts (1 app sessions, 1 local-only); archive: none ($T/archive)" ] && ok "list summary groups A+B by bridge id; archive dir absent is never silent" || bad "list summary: $(tail -1 "$T/out")"
grep -q "aaaaaaaa  cse_01AAAAAAAA .*Custom Title A *early bird$" "$T/out" \
  && ok "A: later custom-title beats ai-title; first prompt" || bad "A row: $(grep aaaaaaaa "$T/out" | head -1)"
_pipe_out=$(grep "^2026-09-23 23:30  09-24 00:36" "$T/out") && grep -q "aaaaaaaa" <<<"$_pipe_out" && ok "A first/last in local time" || bad "A times: $(grep -m1 aaaaaaaa "$T/out")"
grep -q "cccccccc  local " "$T/out" && ok "C shows app=local" || bad "C row"
grep -q "aaaaaaaa  cse_01AAAAAAAA      6 " "$T/out" && ok "A turn count ignores the nested \"type\":\"user\" inside a tool input" || bad "A turns: $(grep -m1 aaaaaaaa "$T/out")"
grep -q "cccccccc.*Session cccccccc… wrap-up" "$T/out" && ok "list title masks a full uuid embedded in message-derived text" || bad "title mask: $(grep -m1 cccccccc "$T/out")"
grep -q "eeeeeeee" "$T/out" && bad "a transcript with only non-mineable entries got a list row" || ok "non-mineable-only transcript has no list row"
grep -q "aaaaaaaa: 1 unparseable lines skipped" "$T/err" && ok "malformed line warned once, not fatal" || bad "malformed warning: $(cat "$T/err")"

# 2. --since is local midnight; --project
run list --since 2026-09-24 && _pipe_out=$(grep "aaaaaaaa" "$T/out") && grep -q "^2026-09-24 00:30 .* please fix the parser" <<<"$_pipe_out" \
  && ok "--since 2026-09-24 is local midnight (03:30Z out, 04:30Z in)" || bad "--since local: $(grep -m1 aaaaaaaa "$T/out")"
run list --since 2026-09-24T00:31 && grep -q "^2026-09-24 00:31 .*aaaaaaaa" "$T/out" && ! grep -q "please fix" "$T/out" \
  && ok "--since minute precision" || bad "--since minute: $(grep -m1 aaaaaaaa "$T/out")"
run list --until 2026-09-24T01:00 && [ "$(tail -1 "$T/out")" = "2 transcripts (1 app sessions, 0 local-only); archive: none ($T/archive)" ] \
  && ok "--until rounds up through the stated minute (B's 05:00Z entry is in)" || bad "--until: $(tail -1 "$T/out")"
run list --since today && [ "$(tail -1 "$T/out")" = "0 transcripts (0 app sessions, 0 local-only); archive: none ($T/archive)" ] && ok "--since today (fixtures are dated)" || bad "--since today: rc=$rc $(tail -1 "$T/out")"
run list --since yesterday --until yesterday && [ "$(tail -1 "$T/out")" = "0 transcripts (0 app sessions, 0 local-only); archive: none ($T/archive)" ] && ok "--since yesterday --until yesterday" || bad "yesterday: rc=$rc $(tail -1 "$T/out")"
run list --project BETA && [ "$(tail -1 "$T/out")" = "1 transcripts (0 app sessions, 1 local-only); archive: none ($T/archive)" ] \
  && ok "--project substring, case-insensitive" || bad "--project: $(tail -1 "$T/out")"
run list --app cse_01AAAA && [ "$(tail -1 "$T/out")" = "2 transcripts (1 app sessions, 0 local-only); archive: none ($T/archive)" ] \
  && ok "--app prefix" || bad "--app: $(tail -1 "$T/out")"
run list --since 2026-13-01; [ $rc = 2 ] && grep -q "YYYY-MM-DD" "$T/err" && ! grep -q "outside the supported date range" "$T/err" && ok "bad time exits 2 naming the forms" || bad "bad time: rc=$rc $(cat "$T/err")"
# A --since outside the calendar (a day count past the date range; year 1 in a zone west of UTC) is the bad-time usage error, not a traceback.
run list --since 99999999d; rc=$?
if [ "$rc" = 2 ] && grep -q "bad time '99999999d': outside the supported date range (years 1 to 9999)" "$T/err"; then
  ok "a --since outside the calendar says it is outside the supported date range"
else bad "--since 99999999d: rc=$rc err=$(cat "$T/err")"; fi
run list --since 0001-01-01; rc=$?
if [ "$rc" = 2 ] && grep -q "bad time '0001-01-01': outside the supported date range (years 1 to 9999)" "$T/err"; then
  ok "--since 0001-01-01 is outside the supported date range (TZ America/New_York: year 1 leaves the calendar)"
else bad "--since 0001-01-01: rc=$rc err=$(cat "$T/err")"; fi
# --until 9999-12-31: the exclusive end (+1 day) is added to the naive date before any zone conversion, so it leaves the calendar in every zone.
run list --until 9999-12-31; rc=$?
if [ "$rc" = 2 ] && grep -q "bad time '9999-12-31': outside the supported date range (years 1 to 9999)" "$T/err"; then
  ok "--until 9999-12-31 is outside the supported date range (its end-of-day bound leaves the calendar)"
else bad "--until 9999-12-31: rc=$rc err=$(cat "$T/err")"; fi

# 3. grep
run grep 'fix the parser' && grep -q "^2026-09-24 00:30  Projects-alpha  aaaaaaaa  user  please fix the parser$" "$T/out" \
  && [ "$(tail -1 "$T/out")" = "1 hits in 1 transcripts" ] && ok "grep default role finds owner text" || bad "grep user: $(cat "$T/out")"
run grep hiddenword; [ $rc = 1 ] && ok "grep skips <system-reminder> text" || bad "reminder leaked: $(cat "$T/out")"
run grep --raw hiddenword && ok "grep --raw searches reminder text" || bad "--raw"
run grep 'dash — phrase' && ok "grep matches decoded text (— written as \\u2014 on disk)" || bad "decoded match: $(cat "$T/out")"
run grep 'not that folder' && grep -q "aaaaaaaa  user\[mid-turn\]  wait, not that folder" "$T/out" && ok "queue enqueue hit is user[mid-turn]" || bad "mid-turn: $(cat "$T/out")"
run grep --role agent 'On it' && ok "--role agent finds assistant text" || bad "--role agent"
run grep --role agent 'fix the parser'; [ $rc = 1 ] && ok "--role agent skips user text and thinking" || bad "--role agent leaked: $(cat "$T/out")"
run grep --role agent 'nested marker' && grep -q "^2026-09-24 00:31  Projects-alpha  aaaaaaaa  agent  nested marker reply$" "$T/out" \
  && ok "type and timestamp come from the parsed entry, not the first raw token" || bad "nested agent: $(cat "$T/out")"
run grep 'nested marker'; [ $rc = 1 ] && ok "nested \"type\":\"user\" does not make the entry a user turn" || bad "nested user: $(cat "$T/out")"
run grep --max 0 turn; [ $rc = 2 ] && ok "--max 0 exits 2" || bad "--max 0 rc=$rc"
run grep --role tool 'grep -r foo' && grep -q "  tool  Bash {\"command\": \"grep -r foo ~\"}" "$T/out" && ok "--role tool finds a Bash command" || bad "--role tool: $(cat "$T/out")"
run grep --role tool 'broad-walk-guard' && ok "--role tool finds an errored tool result" || bad "tool error"
run grep nonexistentzzz; [ $rc = 1 ] && [ "$(tail -1 "$T/out")" = "0 hits in 0 transcripts" ] && ok "no hits exits 1" || bad "no hits: rc=$rc"
run grep -i 'FIX THE PARSER' && ok "-i ignores case" || bad "-i"
run grep --max 1 'second transcript turn|third turn' && [ "$(sed -n 3p "$T/out")" = "… 1 more hits (raise --max)" ] \
  && [ "$(tail -1 "$T/out")" = "2 hits in 1 transcripts" ] && ok "--max reports the hidden remainder" || bad "--max: $(cat "$T/out")"
run grep 'subagent only'; [ $rc = 1 ] && ok "subagent files skipped by default" || bad "subagent leaked"
run grep --subagents 'subagent only' && grep -q "  Projects-alpha/sub  agent-01  user  subagent only text" "$T/out" && ok "--subagents reads them as project/sub" || bad "--subagents: $(cat "$T/out")"
run grep --subagents --app cse_01AAAA 'subagent only' && ok "subagent hits inherit the parent's bridge id for --app" || bad "--subagents --app: $(cat "$T/out")"
run grep --subagents --app cse_01ZZZZ 'subagent only'; [ $rc = 1 ] && ok "--app still filters subagent hits" || bad "--subagents --app other: $(cat "$T/out")"
run grep --role user --since 2026-09-24T01:00 'turn' && [ "$(tail -1 "$T/out")" = "3 hits in 2 transcripts" ] && ok "grep honours --since" || bad "grep --since: $(cat "$T/out")"
run grep 'leaked-marker' && grep -q "leaked-marker cse_01AAAAAAAA… at /tmp/x/aaaaaaaa…/tasks/y.output done" "$T/out" \
  && ! grep -q -e "$A_ID" -e "$BRIDGE" "$T/out" && ok "grep snippet masks a full bridge id and uuid embedded in message text" \
  || bad "snippet mask: $(grep -m1 leaked-marker "$T/out")"
# The +-100-char window around 'clip-marker' lands 1 char inside each fixture uuid on either side;
# the snippet must widen past the clip so mask() sees (and shortens) the whole id, not almost all of it.
run grep --role agent 'clip-marker' && grep -q "^2026-09-24 00:35  Projects-alpha  aaaaaaaa  agent  11111111….*clip-marker.*99999999…$" "$T/out" \
  && ! grep -qF -- "${CLIP1:8}" "$T/out" && ! grep -qF -- "${CLIP2:8}" "$T/out" \
  && ok "grep snippet widens past a window boundary that lands mid-id" || bad "clip mask: $(grep -m1 clip-marker "$T/out")"

run ledger --project alpha && grep -q "; archive: none ($T/archive)" "$T/out" \
  && ok "ledger appends archive: none too, never silent, before the archive dir exists" || bad "ledger archive none: $(tail -1 "$T/out")"

# 3b. archive: a partial row (BRIDGE, duplicating A's and B's uuids plus two extra events) and a
# cloud-only row (ARCH_CLOUD, no local transcript ever)
mkdir -p "$T/archive"
cat > "$T/archive/$BRIDGE.jsonl" <<EOF
{"type":"user","timestamp":"2026-09-24T04:30:00Z","uuid":"$U1","message":{"content":"please fix the parser"},"_session":"$BRIDGE","_title":"Archive Title A"}
{"type":"user","timestamp":"2026-09-24T05:00:00Z","uuid":"$U2","message":{"content":"second transcript turn"},"_session":"$BRIDGE","_title":"Archive Title A"}
{"type":"user","timestamp":"2026-09-24T04:37:00Z","uuid":"aaaaaaaa-a333-4000-8000-0000000000a3","message":{"content":"extra archive user only"},"_session":"$BRIDGE","_title":"Archive Title A"}
{"type":"assistant","_created_at":"2026-09-24T04:38:00.500000Z","uuid":"aaaaaaaa-a444-4000-8000-0000000000a4","message":{"content":[{"type":"text","text":"extra archive assistant only"}]},"_session":"$BRIDGE","_title":"Archive Title A"}
EOF
cat > "$T/archive/$ARCH_CLOUD.jsonl" <<EOF
{"type":"user","timestamp":"2026-09-24T02:00:00Z","uuid":"bbbbbbbb-b555-4000-8000-0000000000b5","message":{"content":"cloud only owner message"},"_session":"$ARCH_CLOUD","_title":"Cloud Only Session"}
{"type":"assistant","timestamp":"2026-09-24T02:01:00Z","uuid":"bbbbbbbb-b666-4000-8000-0000000000b6","message":{"content":[{"type":"text","text":"cloud only agent reply"}]},"_session":"$ARCH_CLOUD","_title":"Cloud Only Session"}
EOF
# index.tsv covers ARCH_CLOUD only, with a DIFFERENT title than its _title lines: title must always
# come from the file's own _title (spec rule 1; the index can lag a manual rename), never the index's
# title column, so the index title must NOT appear anywhere and the _title must.
printf 'id\ttitle\tevents\tfirst\tlast\n%s\tSTALE INDEX TITLE, must not appear\t2\t2026-09-24T02:00\t2026-09-24T02:01\n' "$ARCH_CLOUD" > "$T/archive/index.tsv"

run list && [ "$(tail -1 "$T/out")" = "3 transcripts (1 app sessions, 1 local-only); archive: 2 rows (1 cloud/aged-out only, 1 partial)" ] \
  && ok "list summary counts a cloud-only and a partial (deduped) archive row" || bad "list archive summary: $(tail -1 "$T/out")"
grep -q "2026-09-24 00:37  09-24 00:38  claude.ai .*cse_01AAAAAAAA  cse_01AAAAAAAA      1 " "$T/out" \
  && ok "partial archive row's entries are exactly the 2 undeduped extras" || bad "partial row: $(grep claude.ai "$T/out")"
grep -q "2026-09-23 22:00  09-23 22:01  claude.ai .*cse_01BBBBBBBB  cse_01BBBBBBBB.*Cloud Only Session " "$T/out" \
  && ok "archive row title is the file's own _title" || bad "title: $(grep cse_01BBBBBBBB "$T/out")"
grep -q "STALE INDEX TITLE" "$T/out" && bad "index.tsv's title leaked: $(grep 'STALE INDEX' "$T/out")" \
  || ok "index.tsv's title column is never shown, even though it has an entry for this cse id"

run grep 'fix the parser' && [ "$(tail -1 "$T/out")" = "1 hits in 1 transcripts" ] \
  && ok "duplicated archive event (same uuid as A's) is dropped: still 1 hit, the local one" || bad "dup dedup: $(cat "$T/out")"
run grep 'second transcript turn' && [ "$(tail -1 "$T/out")" = "1 hits in 1 transcripts" ] \
  && ok "duplicated archive event (same uuid as B's) is dropped too" || bad "dup B dedup: $(cat "$T/out")"
run grep 'extra archive user only' && grep -q "^2026-09-24 00:37  claude.ai  cse_01AAAAAAAA  user  extra archive user only$" "$T/out" \
  && [ "$(tail -1 "$T/out")" = "1 hits in 1 transcripts" ] && ok "grep finds the undeduped archive-only user event" || bad "archive user hit: $(cat "$T/out")"
run grep --role agent 'extra archive assistant only' && grep -q "^2026-09-24 00:38  claude.ai  cse_01AAAAAAAA  agent  extra archive assistant only$" "$T/out" \
  && ok "grep finds the undeduped archive-only assistant event (timestamp from _created_at)" || bad "archive agent hit: $(cat "$T/out")"
run grep --role agent --since 2026-09-24T04:37:30Z 'extra archive assistant only' && ok "an event with only _created_at passes a --since its _created_at satisfies" \
  || bad "created_at --since: rc=$rc $(cat "$T/out" "$T/err")"

run list --no-archive && [ "$(tail -1 "$T/out")" = "3 transcripts (1 app sessions, 1 local-only)" ] \
  && ok "--no-archive: no suffix at all" || bad "list --no-archive: $(tail -1 "$T/out")"
run grep --no-archive 'extra archive user only'; [ $rc = 1 ] && ok "--no-archive: grep excludes archive hits" || bad "grep --no-archive: $(cat "$T/out")"

run list --project claude && [ "$(tail -1 "$T/out")" = "0 transcripts (0 app sessions, 0 local-only); archive: 2 rows (1 cloud/aged-out only, 1 partial)" ] \
  && ok "--project claude keeps archive rows only" || bad "--project claude: $(tail -1 "$T/out")"
# The uuid dedup set must come from ALL local files, not just ones --project would keep: --project
# claude keeps zero local files, so if dedup were scoped to them the partial row would un-drop its
# 2 duplicated entries (turn count 1 -> 3, and "please fix the parser" would resurface).
run list --project claude && grep -q "cse_01AAAAAAAA      1 " "$T/out" && ! grep -q "fix the parser" "$T/out" \
  && ok "--project claude still dedups using the FULL local uuid set, not a project-filtered one" || bad "dedup scope under --project: $(grep claude.ai "$T/out")"
run list --project alpha && [ "$(tail -1 "$T/out")" = "2 transcripts (1 app sessions, 0 local-only); archive: 0 rows (0 cloud/aged-out only, 0 partial)" ] \
  && ok "--project alpha drops archive rows" || bad "--project alpha: $(tail -1 "$T/out")"

# 3c. archive index/timestamp skew: index.tsv's first/last (derived from _created_at) can sit days
# away from the file's own event timestamps (a resumed/backfilled session). The window skip must
# still find this row for a --since/--until that matches its TIMESTAMPS, not its skewed index range.
SKEW=cse_01CCCCCCCCCCCCCCCCCCCCCC
cat > "$T/archive/$SKEW.jsonl" <<EOF
{"type":"user","timestamp":"2026-09-24T15:00:00Z","uuid":"cccccccc-c777-4000-8000-0000000000c7","message":{"content":"skewed session owner turn"},"_session":"$SKEW","_title":"Skewed Session"}
EOF
# index says this session ran 10 days later than its real timestamp (comfortably inside FIRST_SLACK's
# measured-plus-margin bound, but far outside the old 1-minute slack that missed the real bug).
printf '%s\tSkewed Session\t1\t2026-10-04T15:00\t2026-10-04T15:00\n' "$SKEW" >> "$T/archive/index.tsv"
run list --since 2026-09-24 --until 2026-09-25 && grep -q "cse_01CCCCCCCC" "$T/out" \
  && ok "a window matching the real timestamp still finds a row whose index is skewed 10 days later" \
  || bad "skew not found: $(cat "$T/out")"
run list --since 2026-10-03 --until 2026-10-05; grep -q "cse_01CCCCCCCC" "$T/out" \
  && bad "skewed row wrongly shown for a window matching only its skewed index, not its real timestamp" \
  || ok "a window matching only the skewed index (not the real timestamp) correctly excludes it"

# 3d. grep prefilter: the raw-line prefilter must never change the result set. Own projects root (p2) and
# no archive, so no earlier count moves.
G_ID=gggggggg-6666-4000-8000-000000000006
GAMMA="$T/p2/-home-deck-Projects-gamma"; mkdir -p "$GAMMA"
gl() { printf '{"type":"user","timestamp":"%s","message":{"content":"%s"}}\n' "$1" "$2" >> "$GAMMA/$G_ID.jsonl"; }
gl 2026-09-24T10:00:00Z 'please fix the parser now'
gl 2026-09-24T10:01:00Z "$(printf 'dash \\u2014 phrase')"
gl 2026-09-24T10:01:30Z "$(printf 'dash \342\200\224 phrase')"
gl 2026-09-24T10:02:00Z 'foo\nbar'
gl 2026-09-24T10:03:00Z 'alpha  beta'
gl 2026-09-24T10:04:00Z "$(printf '\342\204\252elvin raw')"
gl 2026-09-24T10:05:00Z "$(printf '\\u212aelvin esc')"
gl 2026-09-24T10:06:00Z "$(printf 'r\304\261\305\277k raw')"
gl 2026-09-24T10:07:00Z "$(printf 'r\\u0131\\u017fk esc')"
gl 2026-09-24T10:08:00Z 'joined<system-reminder>x</system-reminder>word'
gl 2026-09-24T10:08:30Z 'multi<system-reminder>a</system-reminder><system-reminder>b</system-reminder>joined'
gl 2026-09-24T10:09:00Z 'xyzdef marker'
gl 2026-09-24T10:10:00Z 'jkl alone'
gl 2026-09-24T10:11:00Z 'mnopqr tail'
gl 2026-09-24T10:12:00Z '<system-reminder>hiddenword inside</system-reminder> visible text'
gl 2026-09-24T10:13:00Z 'say \"quoted\" now'
P2=(CLAUDE_PROJECTS_DIR="$T/p2" CLAUDE_SESSION_ARCHIVE="$T/none")
# eq N PATTERN-ARGS...: N hits, and stdout byte-identical with and without the prefilter.
eq() {
  local n=$1; shift
  xrun "${P2[@]}" -- grep --role all "$@"; local r1=$rc; cp "$T/out" "$T/o1"
  xrun "${P2[@]}" -- grep --role all --no-prefilter "$@"; local r2=$rc
  [ $r1 = 0 ] && [ $r2 = 0 ] && cmp -s "$T/out" "$T/o1" && [ "$(tail -1 "$T/out")" = "$n hits in 1 transcripts, history: not found, corpus: no roots" ] \
    && ok "prefilter equivalence: $* ($n hits)" || bad "prefilter equivalence: $*: rc=$r1/$r2 $(cat "$T/o1" "$T/out")"
}
eq 1 'fix the parser'
eq 1 -i 'FIX THE PARSER'
eq 2 "$(printf 'dash \342\200\224 phrase')"
eq 1 'foo\s+bar'
eq 1 'alpha beta'
eq 2 '(?i)kelvin'
eq 2 -i 'risk'
eq 1 'joinedword'
eq 1 'multijoined'
eq 1 '(?:abc|xyz)def'
eq 1 '(ghi)?jkl'
eq 1 'mno(?=pqr)'
eq 1 'visible text'
eq 1 '"quoted"'
# The default root holds several transcripts plus the archive, so with the threshold at 0 the pool really starts (one task stays in-process).
xrun SYG_SESSION_LOG_POOL_MIN_BYTES=0 -- grep --role all --max 1000 'e'; r1=$rc; cp "$T/out" "$T/o1"
xrun -- grep --role all --max 1000 'e'; r2=$rc
[ $r1 = 0 ] && [ $r2 = 0 ] && [ "$(sed -n 's/^\([0-9]*\) hits in \([0-9]*\) transcripts.*/\2/p' "$T/out")" -ge 2 ] && cmp -s "$T/out" "$T/o1" && ok "pool path (POOL_MIN_BYTES=0) gives the same output as the in-process path" || bad "pool path (POOL_MIN_BYTES=0): rc=$r1/$r2 $(cat "$T/o1" "$T/out")"
xrun "${P2[@]}" -- grep --raw 'joinedword'; [ $rc = 1 ] && ok "--raw keeps the reminder block, so joinedword is not found" || bad "--raw joinedword: rc=$rc $(cat "$T/out")"
fold=$(python3 -I -c 'import re; rx = re.compile("[A-Za-z0-9]", re.I); print(" ".join("%04X" % c for c in range(0x110000) if c >= 128 and rx.fullmatch(chr(c))))')
[ "$fold" = "0130 0131 017F 212A" ] && ok "fold self-check: exactly four non-ASCII codepoints fold onto [A-Za-z0-9] under IGNORECASE" || bad "fold self-check: $fold"

run grep --scan-stats --role all 'fix the parser'; rl=$(sed -n 's/^session-log: scan: \([0-9]*\) lines read, \([0-9]*\) decoded$/\1/p' "$T/err"); dl=$(sed -n 's/^session-log: scan: \([0-9]*\) lines read, \([0-9]*\) decoded$/\2/p' "$T/err")
[ -n "$dl" ] && [ "$dl" -lt "$rl" ] && ok "prefilter: --scan-stats decodes fewer lines ($dl) than it reads ($rl)" || bad "scan-stats: $(cat "$T/err")"
KNOWN='"type": ?"(user|assistant|queue-operation|bridge-session|custom-title|ai-title|agent-name)"'
want_dec=$(( $(cat "$ALPHA"/*.jsonl "$BETA"/*.jsonl "$T"/archive/cse_*.jsonl | grep -cE "$KNOWN") + $(cat "$ALPHA"/*.jsonl "$BETA"/*.jsonl "$T"/archive/cse_*.jsonl | grep -vc '"type":') ))
run grep --scan-stats --no-prefilter --role all 'fix the parser'; nd=$(sed -n 's/^session-log: scan: [0-9]* lines read, \([0-9]*\) decoded$/\1/p' "$T/err")
[ "$nd" = "$want_dec" ] && ok "--no-prefilter decodes every known-type (and untyped) line: $nd" || bad "--no-prefilter decoded $nd, want $want_dec: $(cat "$T/err")"
run grep --app cse_01AAAA 'fix the parser' && [ "$(tail -1 "$T/out")" = "1 hits in 1 transcripts" ] \
  && ok "prefilter keeps the bridge line: --app still finds the hit" || bad "--app with prefilter: rc=$rc $(cat "$T/out")"
run grep --app cse_01ZZZZ 'fix the parser'; [ $rc = 1 ] && ok "--app with another id finds nothing" || bad "--app other: rc=$rc"

# 3e. prompt history (HOME is $T, so the default file is $T/.claude/history.jsonl)
mkdir -p "$T/.claude"
ms() { echo $(( $(date -u -d "$1" +%s) * 1000 + ${2:-0} )); }
hl() { printf '{"display":"%s","pastedContents":%s,"timestamp":%s,"project":"%s","sessionId":"%s"}\n' "$1" "$2" "$3" "$4" "$5" >> "$HIST"; }
HIST="$T/.claude/history.jsonl"
HPROJ=/srv/work/delta/.claude/worktrees/t9
hl 'uniquehistphrase alpha' '{}' "$(ms 2026-09-24T12:00:00Z)" "$HPROJ" hhhhhhhh-7777-4000-8000-000000000007
hl 'plain display' '{"1":{"id":1,"type":"text","content":"pastedonlyphrase beta"},"2":{"contentHash":"abc123"}}' "$(ms 2026-09-24T12:01:00Z)" "$HPROJ" hhhhhhhh-7777-4000-8000-000000000007
hl 'please fix the parser' '{}' "$(ms 2026-09-24T04:30:01Z)" /srv/work/alpha "$A_ID"
hl 'please fix the parser' '{}' "$(ms 2026-09-24T04:30:10Z)" /srv/work/alpha "$A_ID"
hl 'please fix the parser' '{}' "$(ms 2026-09-24T05:00:00Z 500)" /srv/work/alpha "$B_ID"
hl 'please fix the parser' '{}' "$(ms 2026-09-24T04:30:00Z 500)" /srv/work/beta "$C_ID"
printf 'not json\n' >> "$HIST"
xrun -- grep uniquehistphrase && grep -q "^2026-09-24 08:00  -srv-work-delta--claude-worktrees-t9  hhhhhhhh  history  uniquehistphrase alpha$" "$T/out" \
  && [ "$(tail -1 "$T/out")" = "1 hits in 0 transcripts, 1 history prompts, corpus: no roots" ] \
  && ok "history-only phrase is found (default role), role history, project slug maps every non-alnum char to -" || bad "history only: rc=$rc $(cat "$T/out")"
xrun -- grep --no-history uniquehistphrase; [ $rc = 1 ] && ok "--no-history finds nothing" || bad "--no-history: rc=$rc $(cat "$T/out")"
xrun SYG_SESSION_LOG_HISTORY=off -- grep uniquehistphrase; [ $rc = 1 ] && ok "SYG_SESSION_LOG_HISTORY=off finds nothing" || bad "history off: rc=$rc"
printf '{"display":"otherfilephrase gamma","pastedContents":{},"timestamp":%s,"project":"/srv/work/zeta","sessionId":"hhhhhhhh-8888-4000-8000-000000000008"}\n' "$(ms 2026-09-24T13:00:00Z)" > "$T/h2.jsonl"
xrun SYG_SESSION_LOG_HISTORY="$T/h2.jsonl" -- grep otherfilephrase && grep -q "  -srv-work-zeta  hhhhhhhh  history  otherfilephrase gamma$" "$T/out" \
  && ok "SYG_SESSION_LOG_HISTORY reads another file" || bad "history other file: rc=$rc $(cat "$T/out")"
xrun SYG_SESSION_LOG_HISTORY="$T/h2.jsonl" -- grep uniquehistphrase; [ $rc = 1 ] && ok "the knob replaces the default history file" || bad "history knob replaces: rc=$rc"
xrun -- grep pastedonlyphrase && grep -q "  history  pastedonlyphrase beta$" "$T/out" && ok "text only in pastedContents.1.content is found (a contentHash-only entry is skipped)" || bad "pasted: rc=$rc $(cat "$T/out")"
xrun -- grep --role agent uniquehistphrase; [ $rc = 1 ] && ok "history is searched only for --role user or all" || bad "history role agent: rc=$rc"
xrun -- grep --role all uniquehistphrase && ok "--role all searches history" || bad "history role all: rc=$rc"
xrun -- grep --app cse_01AAAA uniquehistphrase; [ $rc = 1 ] && ok "--app excludes history" || bad "history --app: rc=$rc"
xrun -- grep --project delta uniquehistphrase && ok "--project matches the history slug" || bad "history --project: rc=$rc"
xrun -- grep --project nomatch uniquehistphrase; [ $rc = 1 ] && ok "--project filters history" || bad "history --project none: rc=$rc"
xrun -- grep --until 2026-09-23 uniquehistphrase; [ $rc = 1 ] && ok "--until uses the history timestamp" || bad "history --until: rc=$rc"
xrun -- grep 'not json'; grep -q "history: 1 unparseable lines skipped" "$T/err" \
  && ok "an unparseable history line that passes the prefilter is counted and warned" || bad "history bad line: $(cat "$T/err")"
xrun -- grep 'uniquehistphrase'; grep -q "unparseable" "$T/err" \
  && bad "the prefilter should skip the unparseable line without decoding it: $(cat "$T/err")" || ok "an unparseable line the prefilter skips is not counted"
# dedup: the transcript hit is A's 'please fix the parser' at 04:30:00Z
xrun -- grep 'fix the parser'; hist_n=$(grep -c "  history  " "$T/out")
[ "$hist_n" = 3 ] && ! grep -q "04:30:01" "$T/out" && [ "$(tail -1 "$T/out")" = "4 hits in 1 transcripts, 3 history prompts, corpus: no roots" ] \
  && grep -q "^2026-09-24 00:30  Projects-alpha  aaaaaaaa  user  please fix the parser$" "$T/out" \
  && grep -q "^2026-09-24 00:30  -srv-work-alpha  aaaaaaaa  history  please fix the parser$" "$T/out" \
  && grep -q "^2026-09-24 01:00  -srv-work-alpha  aaaaaaaa  history  please fix the parser$" "$T/out" \
  && grep -q "^2026-09-24 00:30  -srv-work-beta  cccccccc  history  please fix the parser$" "$T/out" \
  && ok "history dedup: same session 1 s from a transcript hit is dropped; 10 s away, no transcript hit, or another session is reported" \
  || bad "history dedup: $(cat "$T/out")"
# TASK-96 item 3: only user-role transcript hits suppress nearby history prompts
hl 'On it.' '{}' "$(ms 2026-09-24T04:31:01Z)" /srv/work/alpha "$A_ID"
hl 'wait, not that folder' '{}' "$(ms 2026-09-24T04:33:01Z)" /srv/work/alpha "$A_ID"
xrun -- grep --role all 'On it\.' \
  && grep -q "  agent  On it\.$" "$T/out" \
  && grep -q "  history  On it\.$" "$T/out" \
  && grep -q ", 1 history prompts" "$T/out" \
  && ok "history dedup: agent hit within 2 s under --role all does not hide a history prompt" \
  || bad "history dedup agent: rc=$rc $(cat "$T/out" "$T/err")"
xrun -- grep --role all 'wait, not that folder' \
  && grep -q "  user\[mid-turn\]  wait, not that folder$" "$T/out" \
  && ! grep -q "  history  " "$T/out" \
  && grep -q ", 0 history prompts" "$T/out" \
  && ok "history dedup: user[mid-turn] hit within 2 s still drops the history prompt" \
  || bad "history dedup mid-turn: rc=$rc $(cat "$T/out" "$T/err")"
# TASK-96 item 4: at most one hit per history entry (display preferred over pastedContents)
hl 'doublehistphrase in display' '{"1":{"id":1,"type":"text","content":"doublehistphrase in paste"}}' "$(ms 2026-09-24T12:05:00Z)" "$HPROJ" hhhhhhhh-7777-4000-8000-000000000007
xrun -- grep doublehistphrase \
  && [ "$(grep -c '  history  ' "$T/out")" = 1 ] \
  && grep -q "  history  doublehistphrase in display$" "$T/out" \
  && [ "$(tail -1 "$T/out")" = "1 hits in 0 transcripts, 1 history prompts, corpus: no roots" ] \
  && ok "history entry matching both display and pastedContents emits one hit" \
  || bad "history single hit: rc=$rc $(cat "$T/out" "$T/err")"
# TASK-96 item 2: SYG_SESSION_LOG_HISTORY tilde expansion
xrun SYG_SESSION_LOG_HISTORY='~/h2.jsonl' -- grep otherfilephrase \
  && grep -q "  -srv-work-zeta  hhhhhhhh  history  otherfilephrase gamma$" "$T/out" \
  && ok "SYG_SESSION_LOG_HISTORY expands leading tilde" \
  || bad "history tilde: rc=$rc $(cat "$T/out" "$T/err")"

# 3f. mined corpus: plain text, labelled by root; a project root lives in the p2 projects root
CORP="$T/.claude/mined-corpus"; mkdir -p "$CORP/x" "$GAMMA/mined-corpus"
printf 'first line\nthe corpusonlyphrase here\n' > "$CORP/x/notes.txt"
printf 'binaryphrase\0more\n' > "$CORP/bin.dat"
ln -s "$CORP/x/notes.txt" "$CORP/link.txt"
printf '# heading\nprojectcorpusphrase there\n' > "$GAMMA/mined-corpus/r.md"
touch -d "@$(date -u -d 2026-09-24T16:00:00Z +%s)" "$CORP/x/notes.txt" "$CORP/bin.dat" "$GAMMA/mined-corpus/r.md"
xrun "${P2[@]}" -- grep corpusonlyphrase && grep -q "^2026-09-24 12:00  mined-corpus  x/notes.txt:2  corpus  the corpusonlyphrase here$" "$T/out" \
  && [ "$(tail -1 "$T/out")" = "1 hits in 0 transcripts, 0 history prompts, 1 corpus files" ] \
  && ok "corpus-only phrase found, labelled mined-corpus with <path in root>:<line>; a symlinked file is not followed" || bad "corpus: rc=$rc $(cat "$T/out")"
xrun "${P2[@]}" -- grep projectcorpusphrase && grep -q "^2026-09-24 12:00  Projects-gamma/mined-corpus  r.md:2  corpus  projectcorpusphrase there$" "$T/out" \
  && ok "a per-project mined-corpus root is labelled <project>/mined-corpus" || bad "project corpus: rc=$rc $(cat "$T/out")"
xrun "${P2[@]}" -- grep --role agent corpusonlyphrase && ok "corpus is searched for every --role" || bad "corpus role: rc=$rc"
xrun "${P2[@]}" -- grep --no-corpus corpusonlyphrase; [ $rc = 1 ] && ok "--no-corpus excludes the corpus" || bad "--no-corpus: rc=$rc"
xrun "${P2[@]}" SYG_SESSION_LOG_CORPUS=off -- grep corpusonlyphrase; [ $rc = 1 ] && ok "SYG_SESSION_LOG_CORPUS=off excludes the corpus" || bad "corpus off: rc=$rc"
xrun "${P2[@]}" -- grep --app cse_01AAAA corpusonlyphrase; [ $rc = 1 ] && ok "--app excludes the corpus" || bad "corpus --app: rc=$rc"
xrun "${P2[@]}" -- grep binaryphrase; [ $rc = 1 ] && ok "a corpus file with a NUL byte in its first 8 KB is skipped" || bad "binary: rc=$rc $(cat "$T/out")"
xrun "${P2[@]}" -- grep --project gamma corpusonlyphrase; [ $rc = 1 ] && ok "--project filters corpus roots by label" || bad "corpus --project: rc=$rc"
xrun "${P2[@]}" -- grep --until 2026-09-23 corpusonlyphrase; [ $rc = 1 ] && ok "--until uses the corpus file's mtime" || bad "corpus --until: rc=$rc"
mkdir -p "$T/extra/e1/mined-corpus"; printf 'knobcorpusphrase\n' > "$T/extra/e1/mined-corpus/n.txt"
xrun "${P2[@]}" SYG_SESSION_LOG_CORPUS="$T/extra/*/mined-corpus:$T/nowhere" -- grep knobcorpusphrase && grep -q "  e1/mined-corpus  n.txt:1  corpus  knobcorpusphrase$" "$T/out" \
  && ok "SYG_SESSION_LOG_CORPUS: colon-separated glob entries, labelled by their last two path parts" || bad "corpus knob: rc=$rc $(cat "$T/out")"
xrun "${P2[@]}" SYG_SESSION_LOG_CORPUS="$T/extra/*/mined-corpus" -- grep corpusonlyphrase; [ $rc = 1 ] && ok "the corpus knob replaces the default roots" || bad "corpus knob replaces: rc=$rc"
# TASK-96 item 2: SYG_SESSION_LOG_CORPUS tilde expansion
xrun "${P2[@]}" SYG_SESSION_LOG_CORPUS='~/extra/*/mined-corpus' -- grep knobcorpusphrase \
  && grep -q "  e1/mined-corpus  n.txt:1  corpus  knobcorpusphrase$" "$T/out" \
  && ok "SYG_SESSION_LOG_CORPUS expands leading tilde" \
  || bad "corpus tilde: rc=$rc $(cat "$T/out" "$T/err")"
# TASK-96 item 1: corpus_files and grep_tasks skip and warn on stat OSError
mkdir -p "$T/race-corp/noexec"
printf 'corpusokphrase\n' > "$T/race-corp/ok.txt"
printf 'neverfound\n' > "$T/race-corp/noexec/secret.txt"
if [ "$(id -u)" != 0 ]; then
  chmod 0400 "$T/race-corp/noexec"
  xrun "${P2[@]}" SYG_SESSION_LOG_CORPUS="$T/race-corp" -- grep corpusokphrase
  chmod 0700 "$T/race-corp/noexec"
  [ "$rc" = 0 ] && grep -q "ok.txt:1  corpus  corpusokphrase$" "$T/out" \
    && grep -q "cannot stat" "$T/err" && grep -q "secret.txt" "$T/err" && ! grep -q "Traceback" "$T/err" \
    && ok "corpus_files skips and warns on lstat OSError without crashing" \
    || bad "corpus lstat OSError: rc=$rc out=$(cat "$T/out") err=$(cat "$T/err")"
else
  echo "skip: corpus_files lstat OSError (running as root)"
fi
if python3 -I -B - "$SL" "$T/race-corp" > "$T/out" 2> "$T/err" <<'PY'
import argparse, importlib.machinery, importlib.util, sys
sl, root = sys.argv[1], sys.argv[2]
loader = importlib.machinery.SourceFileLoader("session_log_mod", sl)
spec = importlib.util.spec_from_loader("session_log_mod", loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)
mod.ROOT = mod.Path(root)
mod.ARCHIVE_DIR = mod.Path(root + "/__no_archive__")
mod.corpus_roots = lambda _a: [(root, "race-corp")]
mod.corpus_files = lambda _r: ["vanished.txt", "ok.txt"]
mod.agy_sources = lambda _a, _s: None
a = argparse.Namespace(subagents=False, project=None, no_archive=True, no_history=True, no_corpus=False, no_agy=True, app=None, role="user")
q = {"pattern": "x", "flags": 0, "raw": False, "since": mod.FAR_PAST, "until": mod.FAR_FUTURE, "project": None, "want": set(), "roles": {"user"}, "prefilter": False, "icase": False, "chunks": []}
tasks, _hist, _roots, _agy = mod.grep_tasks(a, q, mod.FAR_PAST, mod.FAR_FUTURE)
assert [t[3]["rel"] for t in tasks if t[0] == "corpus"] == ["ok.txt"], tasks
PY
then
  grep -q "cannot stat" "$T/err" && grep -q "vanished.txt" "$T/err" \
    && ok "grep_tasks skips and warns on corpus os.stat OSError without crashing" \
    || bad "grep_tasks stat OSError missing warning: $(cat "$T/err")"
else
  bad "grep_tasks stat OSError crashed: $(cat "$T/out" "$T/err")"
fi
# TASK-96 item 5: multi-chunk streaming (> 256 KB) with chunk-1 bridge-session + batched pool parity
mkdir -p "$T/bigproj/-home-deck-Projects-big"
python3 -I -B - "$T/bigproj/-home-deck-Projects-big" <<'PY'
import json, os, sys
d = sys.argv[1]
big = os.path.join(d, "99990000-1111-4000-8000-000000000001.jsonl")
with open(big, "w", encoding="utf-8") as fh:
    fh.write(json.dumps({"type": "bridge-session", "sessionId": "99990000-1111-4000-8000-000000000001", "bridgeSessionId": "cse_01BIGCHUNK00000000000000"}) + "\n")
    pad = "x" * 450
    for i in range(620):
        fh.write(json.dumps({"type": "user", "timestamp": "2026-09-24T17:00:00Z", "message": {"content": f"filler line {i} {pad}"}}) + "\n")
    fh.write(json.dumps({"type": "user", "timestamp": "2026-09-24T18:00:00Z", "message": {"content": "found crosschunkphrase after 270kb"}}) + "\n")
for i in range(1, 21):
    p = os.path.join(d, f"99990000-2222-4000-8000-{i:012d}.jsonl")
    with open(p, "w", encoding="utf-8") as fh:
        fh.write(json.dumps({"type": "user", "timestamp": "2026-09-24T17:30:00Z", "message": {"content": f"small transcript {i}"}}) + "\n")
PY
xrun CLAUDE_PROJECTS_DIR="$T/bigproj" -- grep --app cse_01BIGCHUNK00000000000000 --no-archive --no-history --no-corpus crosschunkphrase
big_r1=$rc; cp "$T/out" "$T/big_inproc"
xrun CLAUDE_PROJECTS_DIR="$T/bigproj" SYG_SESSION_LOG_POOL_MIN_BYTES=0 -- grep --app cse_01BIGCHUNK00000000000000 --no-archive --no-history --no-corpus crosschunkphrase
big_r2=$rc
pool_note=""; [ "$(nproc 2>/dev/null)" = 1 ] && pool_note=" (nproc is 1: no pool starts, so both runs were in-process)"
[ "$big_r1" = 0 ] && [ "$big_r2" = 0 ] && grep -q "1 hits in 1 transcripts" "$T/out" \
  && grep -q "crosschunkphrase" "$T/out" && cmp -s "$T/out" "$T/big_inproc" \
  && ok "streaming scan finds hit past 256 KB with chunk-1 bridge-session under both in-process and batched pool$pool_note" \
  || bad "streaming big chunk: rc=$big_r1/$big_r2 $(cat "$T/big_inproc" "$T/out" "$T/err")"
# Bridge order: the first bridge id in file order wins, even when the part holding it is skipped by the prefilter.
# Part 1 holds a hit and no bridge; part 2 (skipped) holds bridge X; part 3 (scanned) holds a hit and bridge Y.
BO_DIR="$T/bridgeorder/-home-deck-Projects-order"; mkdir -p "$BO_DIR"
python3 -I -B - "$BO_DIR/99990000-3333-4000-8000-000000000003.jsonl" <<'PY'
import json, sys
size = 0
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    def put(obj):
        global size
        s = json.dumps(obj) + "\n"
        fh.write(s)
        size += len(s.encode("utf-8"))
    def filler(until):
        i = 0
        while size < until:
            put({"type": "user", "timestamp": "2026-09-24T17:00:00Z", "message": {"content": f"filler {i} " + "f" * 400}})
            i += 1
    put({"type": "user", "timestamp": "2026-09-24T17:00:00Z", "message": {"content": "bridgeorderhit in part one"}})
    filler(300000)
    put({"type": "bridge-session", "sessionId": "99990000-3333-4000-8000-000000000003", "bridgeSessionId": "cse_01ORDERX000000000000000"})
    filler(540000)
    put({"type": "user", "timestamp": "2026-09-24T18:00:00Z", "message": {"content": "bridgeorderhit in part three"}})
    put({"type": "bridge-session", "sessionId": "99990000-3333-4000-8000-000000000003", "bridgeSessionId": "cse_01ORDERY000000000000000"})
    filler(800000)
PY
xrun CLAUDE_PROJECTS_DIR="$T/bridgeorder" -- grep --app cse_01ORDERX000000000000000 --no-archive --no-history --no-corpus bridgeorderhit
order_x_rc=$rc; cp "$T/out" "$T/order_x"
xrun CLAUDE_PROJECTS_DIR="$T/bridgeorder" -- grep --app cse_01ORDERY000000000000000 --no-archive --no-history --no-corpus bridgeorderhit
order_y_rc=$rc
[ "$order_x_rc" = 0 ] && grep -q "2 hits in 1 transcripts" "$T/order_x" && [ "$order_y_rc" = 1 ] \
  && ok "bridge order: first bridge id in file order (X, in a skipped part) wins; --app Y finds nothing" \
  || bad "bridge order: x rc=$order_x_rc y rc=$order_y_rc $(cat "$T/order_x" "$T/out")"
rm -f "$BO_DIR/99990000-3333-4000-8000-000000000003.jsonl" && rmdir "$BO_DIR" "$T/bridgeorder/" 2>/dev/null
# A corpus file past 256 KB: its hit is on a known late line (802), after one line over 600 KB, so the line-pieces loop joins it.
CORP="$T/corp-big"; mkdir -p "$CORP"
python3 -I -B - "$CORP/bigcorpus.txt" <<'PY'
import sys
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    for i in range(1, 801):
        fh.write(f"corpus filler line {i} " + "y" * 400 + "\n")
    fh.write("z" * 650000 + "\n")
    fh.write("the corpuslatehit sits on line 802\n")
    fh.write("tail line\n")
PY
xrun SYG_SESSION_LOG_CORPUS="$CORP" -- grep --no-archive --no-history corpuslatehit
[ $rc = 0 ] && grep -q "bigcorpus.txt:802" "$T/out" \
  && ok "corpus file past 256 KB with a line over 600 KB: hit reported at its late line :802" \
  || bad "corpus big file: rc=$rc $(cat "$T/out" "$T/err")"
rm -f "$CORP/bigcorpus.txt" && rmdir "$CORP"

# 3g. final line: one fragment per enabled source
xrun "${P2[@]}" SYG_SESSION_LOG_HISTORY="$T/none.jsonl" SYG_SESSION_LOG_CORPUS="$T/none-root" -- grep nonexistentzzz; [ $rc = 1 ] && [ "$(tail -1 "$T/out")" = "0 hits in 0 transcripts, history: not found, corpus: no roots" ] \
  && ok "final line: history: not found and corpus: no roots" || bad "final line none: $(tail -1 "$T/out")"
xrun -- grep --no-history --no-corpus 'fix the parser'; [ "$(tail -1 "$T/out")" = "1 hits in 1 transcripts" ] && ok "final line: today's exact form with both sources excluded" || bad "final line excluded: $(tail -1 "$T/out")"
xrun -- grep --no-corpus nonexistentzzz; [ "$(tail -1 "$T/out")" = "0 hits in 0 transcripts, 0 history prompts" ] && ok "final line: an enabled source with no hits reports 0" || bad "final line zero: $(tail -1 "$T/out")"

# 3h. Antigravity (agy) transcripts
AGY_BRAIN="$T/agy-brain"
AGY_DB="$T/agy-summaries.db"
AGY_CID1=77771111-1111-4000-8000-000000000011
AGY_CID2=77772222-2222-4000-8000-000000000022
AGY_SUB1=77773333-3333-4000-8000-000000000033
AGY_SUB2=77774444-4444-4000-8000-000000000044
mkdir -p \
  "$AGY_BRAIN/$AGY_CID1/.system_generated/logs" \
  "$AGY_BRAIN/$AGY_CID2/.system_generated/logs" \
  "$AGY_BRAIN/$AGY_SUB1/.system_generated/logs" \
  "$AGY_BRAIN/$AGY_SUB2/.system_generated/logs"
ln -s "$AGY_BRAIN/$AGY_CID1" "$AGY_BRAIN/symlinked-cid"

python3 -I - "$AGY_DB" "$AGY_CID1" "$AGY_CID2" "$AGY_SUB1" "$AGY_SUB2" <<'PY'
import sqlite3, sys
db, c1, c2, s1, s2 = sys.argv[1:6]
con = sqlite3.connect(db)
con.execute(
    "CREATE TABLE conversation_summaries ("
    "conversation_id TEXT PRIMARY KEY, workspace_uris TEXT, nesting_depth INTEGER, parent_conversation_id TEXT)"
)
con.execute("CREATE TABLE conversation_parents (conversation_id TEXT PRIMARY KEY, parent_id TEXT)")
con.execute(
    "INSERT INTO conversation_summaries VALUES (?, ?, 0, '')",
    (c1, '["file:///srv/work/orbit/.git/","file:///srv/work/orbit/.claude/worktrees/wt1"]'),
)
con.execute(
    "INSERT INTO conversation_summaries VALUES (?, ?, 0, '')",
    (s1, '["file:///srv/work/orbit"]'),
)
con.execute("INSERT INTO conversation_parents VALUES (?, ?)", (s1, c1))
con.execute(
    "INSERT INTO conversation_summaries VALUES (?, ?, 1, ?)",
    (s2, '["/srv/work/nebula"]', c2),
)
con.commit()
con.close()
PY

# CID1 has BOTH transcript_full.jsonl and transcript.jsonl: full must win.
cat > "$AGY_BRAIN/$AGY_CID1/.system_generated/logs/transcript_full.jsonl" <<EOF
{"type":"SYSTEM_MESSAGE","created_at":"2026-09-24T13:59:00Z","content":"agy system boilerplate noise99"}
{"type":"USER_INPUT","source":"USER_EXPLICIT","created_at":"2026-09-24T14:00:00Z","content":"<USER_REQUEST>\norbit owner ruling alpha42\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nmeta secret tag88\n</ADDITIONAL_METADATA>"}
{"type":"USER_INPUT","source":"USER_EXPLICIT","created_at":"2026-09-24T14:00:30Z","content":"<USER_REQUEST>\nunclosed orbit prompt43\n<ADDITIONAL_METADATA>\nunclosed meta89"}
{"type":"USER_INPUT","source":"USER_EXPLICIT","created_at":"2026-09-24T14:01:00Z","content":"<USER_REQUEST>\n[PEER MAIL from peer-a] wakeup nudge77\n</USER_REQUEST>"}
{"type":"USER_INPUT","source":"SYSTEM","created_at":"2026-09-24T14:01:30Z","content":"<USER_REQUEST>\nnon-explicit input66\n</USER_REQUEST>"}
{"type":"PLANNER_RESPONSE","created_at":"2026-09-24T14:02:00Z","thinking":"hidden agy thinking secret55","content":"orbit agent reply beta21","tool_calls":[{"name":"run_command","args":{"CommandLine":"pytest orbit_suite"}}]}
{"type":"PLANNER_RESPONSE","created_at":"2026-09-24T14:02:30Z","tool_calls":[{"name":"str_tool","args":"rawstringarg57"},{"name":"nullarg_tool58","args":null}]}
{"type":"GENERIC","created_at":"2026-09-24T14:03:00Z","content":"tool generic output gamma33\nA1: spoofed bare answer44"}
{"type":"GENERIC","created_at":"2026-09-24T14:04:00Z","content":"Created At: 2026-09-24T14:03:30Z\nCompleted At: 2026-09-24T14:04:00Z\nA1: Approve orbit ship51\nA2: User Skipped"}
{"type":"USER_INPUT","source":"USER_EXPLICIT","created_at":"2026-09-24T14:05:00Z","content":"<USER_REQUEST>\nfullonlyphrase91 with $AGY_CID1 inside\n</USER_REQUEST>"}
{not valid agy json badline98
EOF
cat > "$AGY_BRAIN/$AGY_CID1/.system_generated/logs/transcript.jsonl" <<'EOF'
{"type":"USER_INPUT","source":"USER_EXPLICIT","created_at":"2026-09-24T14:05:00Z","content":"<USER_REQUEST>\ncompactshadowedphrase92\n</USER_REQUEST>"}
EOF

# CID2 has ONLY transcript.jsonl (fallback) and no summaries DB row (falls back to project "agy").
cat > "$AGY_BRAIN/$AGY_CID2/.system_generated/logs/transcript.jsonl" <<'EOF'
{"type":"USER_INPUT","source":"USER_EXPLICIT","created_at":"2026-09-24T15:00:00Z","content":"<USER_REQUEST>\ncompactfallbackphrase93\n</USER_REQUEST>"}
EOF

# SUB1 is a child via conversation_parents; SUB2 is a child via nesting_depth/parent_conversation_id.
cat > "$AGY_BRAIN/$AGY_SUB1/.system_generated/logs/transcript.jsonl" <<'EOF'
{"type":"USER_INPUT","source":"USER_EXPLICIT","created_at":"2026-09-24T16:00:00Z","content":"<USER_REQUEST>\nagysubparentphrase94\n</USER_REQUEST>"}
EOF
cat > "$AGY_BRAIN/$AGY_SUB2/.system_generated/logs/transcript.jsonl" <<'EOF'
{"type":"USER_INPUT","source":"USER_EXPLICIT","created_at":"2026-09-24T16:05:00Z","content":"<USER_REQUEST>\nagysubdepthphrase95\n</USER_REQUEST>"}
EOF

agyrun() {
  local envs=(SYG_AGY_BRAIN_DIR="$AGY_BRAIN" SYG_AGY_SUMMARIES_DB="$AGY_DB")
  while [ "$1" != -- ]; do envs+=("$1"); shift; done
  shift
  env "${envs[@]}" "$SL" "$@" > "$T/out" 2> "$T/err"; rc=$?; cat "$T/out" "$T/err" >> "$ALL"; return $rc
}

# 3h.1: USER_INPUT extraction, tag stripping, PEER MAIL / non-explicit / SYSTEM_MESSAGE / thinking exclusion
agyrun -- grep 'orbit owner ruling alpha42' \
  && grep -q "^2026-09-24 10:00  -srv-work-orbit  77771111  user  orbit owner ruling alpha42$" "$T/out" \
  && [ "$(tail -1 "$T/out")" = "1 hits in 0 transcripts, 1 agy transcripts" ] \
  && ok "agy USER_INPUT matched with --role user, <USER_REQUEST>/<ADDITIONAL_METADATA> stripped, workspace resolved (.git/ and worktree stripped)" \
  || bad "agy user ruling: rc=$rc $(cat "$T/out" "$T/err")"
agyrun -- grep 'unclosed orbit prompt43' \
  && grep -q "^2026-09-24 10:00  -srv-work-orbit  77771111  user  unclosed orbit prompt43$" "$T/out" \
  && ok "agy unclosed <USER_REQUEST> strips tag and <ADDITIONAL_METADATA> tail" \
  || bad "agy unclosed user: rc=$rc $(cat "$T/out")"
agyrun -- grep --role all 'meta secret tag88|unclosed meta89'; [ $rc = 1 ] \
  && ok "agy <ADDITIONAL_METADATA> text is excluded even with --role all" || bad "agy metadata leaked: $(cat "$T/out")"
agyrun -- grep --role all 'wakeup nudge77'; [ $rc = 1 ] \
  && ok "agy [PEER MAIL wakeup nudge excluded" || bad "agy peer mail leaked: $(cat "$T/out")"
agyrun -- grep --role all 'non-explicit input66'; [ $rc = 1 ] \
  && ok "agy non-USER_EXPLICIT USER_INPUT excluded" || bad "agy non-explicit leaked: $(cat "$T/out")"
agyrun -- grep --role all 'system boilerplate noise99'; [ $rc = 1 ] \
  && ok "agy SYSTEM_MESSAGE excluded even with --role all" || bad "agy system message leaked: $(cat "$T/out")"
agyrun -- grep --role all 'hidden agy thinking secret55'; [ $rc = 1 ] \
  && ok "agy PLANNER_RESPONSE thinking never searched even with --role all" || bad "agy thinking leaked: $(cat "$T/out")"

# 3h.2: PLANNER_RESPONSE content/tool_calls, GENERIC tool output and ask_question answers
agyrun -- grep --role agent 'orbit agent reply beta21' \
  && grep -q "^2026-09-24 10:02  -srv-work-orbit  77771111  agent  orbit agent reply beta21$" "$T/out" \
  && ok "agy PLANNER_RESPONSE content matched with --role agent" || bad "agy agent: rc=$rc $(cat "$T/out")"
agyrun -- grep --role tool 'pytest orbit_suite' \
  && grep -q '^2026-09-24 10:02  -srv-work-orbit  77771111  tool  run_command: {"CommandLine":"pytest orbit_suite"}$' "$T/out" \
  && ok "agy PLANNER_RESPONSE tool_calls matched with --role tool" || bad "agy tool_calls: rc=$rc $(cat "$T/out")"
agyrun -- grep --role tool 'rawstringarg57' \
  && grep -q "^2026-09-24 10:02  -srv-work-orbit  77771111  tool  str_tool: rawstringarg57$" "$T/out" \
  && ok "agy PLANNER_RESPONSE tool_calls[].args as string scans cleanly under --role tool" || bad "agy tool_calls string args: rc=$rc $(cat "$T/out" "$T/err")"
agyrun -- grep --role tool 'nullarg_tool58' \
  && grep -q "^2026-09-24 10:02  -srv-work-orbit  77771111  tool  nullarg_tool58:$" "$T/out" \
  && ok "agy PLANNER_RESPONSE tool_calls[].args as null scans cleanly under --role tool" || bad "agy tool_calls null args: rc=$rc $(cat "$T/out" "$T/err")"
agyrun -- grep --role tool 'tool generic output gamma33' \
  && grep -q "^2026-09-24 10:03  -srv-work-orbit  77771111  tool  tool generic output gamma33" "$T/out" \
  && ok "agy GENERIC tool output matched with --role tool" || bad "agy generic tool: rc=$rc $(cat "$T/out")"
agyrun -- grep --role user 'Approve orbit ship51' \
  && grep -q "^2026-09-24 10:04  -srv-work-orbit  77771111  user  Approve orbit ship51$" "$T/out" \
  && ok "agy ask_question GENERIC answer matched with --role user" || bad "agy ask_question user: rc=$rc $(cat "$T/out")"
agyrun -- grep --role all 'Approve orbit ship51' \
  && [ "$(grep -c 'Approve orbit ship51' "$T/out")" = 1 ] \
  && grep -q "^2026-09-24 10:04  -srv-work-orbit  77771111  user  Approve orbit ship51$" "$T/out" \
  && ! grep -q "  tool  .*Approve orbit ship51" "$T/out" \
  && [ "$(tail -1 "$T/out")" = "1 hits in 0 transcripts, 1 agy transcripts" ] \
  && ok "agy --role all ask_question GENERIC emits 1 user hit (no duplicate tool hit)" || bad "agy --role all ask_question dedup: rc=$rc $(cat "$T/out")"
agyrun -- grep --role user 'User Skipped'; [ $rc = 1 ] \
  && ok "agy ask_question User Skipped ignored for --role user" || bad "agy User Skipped leaked: $(cat "$T/out")"
agyrun -- grep --role tool 'User Skipped' \
  && grep -q "  tool  Created At:" "$T/out" \
  && ok "agy ask_question GENERIC content still searchable with --role tool" || bad "agy ask_question tool: rc=$rc $(cat "$T/out")"
agyrun -- grep --role user 'spoofed bare answer44'; [ $rc = 1 ] \
  && ok "agy bare A1: in GENERIC without Created At/Completed At headers ignored for --role user" || bad "agy bare A1 spoof: $(cat "$T/out")"

# 3h.3: transcript_full.jsonl preferred over transcript.jsonl; fallback to transcript.jsonl + project fallback "agy"
agyrun -- grep 'fullonlyphrase91' \
  && grep -q "  -srv-work-orbit  77771111  user  fullonlyphrase91 with 77771111… inside$" "$T/out" \
  && ok "agy prefers transcript_full.jsonl over transcript.jsonl and masks full cid inside snippet" \
  || bad "agy full preferred: rc=$rc $(cat "$T/out")"
agyrun -- grep 'compactshadowedphrase92'; [ $rc = 1 ] \
  && ok "agy does not also scan transcript.jsonl when transcript_full.jsonl exists" || bad "agy compact leaked: $(cat "$T/out")"
agyrun -- grep 'compactfallbackphrase93' \
  && grep -q "^2026-09-24 11:00  agy  77772222  user  compactfallbackphrase93$" "$T/out" \
  && ok "agy falls back to transcript.jsonl when transcript_full.jsonl is absent, and project label 'agy' when DB has no row" \
  || bad "agy fallback: rc=$rc $(cat "$T/out")"

# 3h.4: --project filter, subagent filtering (conversation_parents + nesting_depth), --since/--until, read-only DB (no sidecars), bad JSON line warning, prefilter equivalence
agyrun -- grep --project orbit 'orbit owner ruling alpha42' \
  && [ "$(tail -1 "$T/out")" = "1 hits in 0 transcripts, 1 agy transcripts" ] \
  && ok "agy --project matches resolved workspace label" || bad "agy --project match: rc=$rc $(cat "$T/out")"
agyrun -- grep --project nebula 'orbit owner ruling alpha42'; [ $rc = 1 ] \
  && ok "agy --project filters out non-matching workspace" || bad "agy --project exclude: $(cat "$T/out")"
agyrun -- grep 'agysubparentphrase94|agysubdepthphrase95'; [ $rc = 1 ] \
  && ok "agy subagents (conversation_parents and nesting_depth>0) excluded by default" || bad "agy subagent leaked: $(cat "$T/out")"
agyrun -- grep --subagents 'agysubparentphrase94|agysubdepthphrase95' \
  && grep -q "^2026-09-24 12:00  -srv-work-orbit/sub  77773333  user  agysubparentphrase94$" "$T/out" \
  && grep -q "^2026-09-24 12:05  -srv-work-nebula/sub  77774444  user  agysubdepthphrase95$" "$T/out" \
  && [ "$(tail -1 "$T/out")" = "2 hits in 0 transcripts, 2 agy transcripts" ] \
  && ok "agy --subagents includes child conversations labelled <proj>/sub" || bad "agy --subagents: rc=$rc $(cat "$T/out")"
agyrun -- grep --subagents --project sub 'agysubparentphrase94|agysubdepthphrase95'; [ $rc = 1 ] \
  && ok "agy --subagents --project sub does not match /sub suffix" || bad "agy --project sub matched: $(cat "$T/out")"
agyrun -- grep --subagents --project orbit 'agysubparentphrase94|agysubdepthphrase95' \
  && grep -q "^2026-09-24 12:00  -srv-work-orbit/sub  77773333  user  agysubparentphrase94$" "$T/out" \
  && ! grep -q "agysubdepthphrase95" "$T/out" \
  && ok "agy --subagents --project orbit keeps only matching workspace subagent" || bad "agy --subagents --project orbit: $(cat "$T/out")"
agyrun -- grep --since 2026-09-24T10:30 'orbit owner ruling alpha42'; [ $rc = 1 ] \
  && ok "agy --since excludes earlier agy entries" || bad "agy --since: $(cat "$T/out")"
agyrun -- grep --until 2026-09-24T10:30 'compactfallbackphrase93'; [ $rc = 1 ] \
  && ok "agy --until excludes later agy entries" || bad "agy --until: $(cat "$T/out")"
agyrun -- grep --since 2026-09-24T10:00 --until 2026-09-24T10:00 'orbit owner ruling alpha42' \
  && [ "$(tail -1 "$T/out")" = "1 hits in 0 transcripts, 1 agy transcripts" ] \
  && ok "agy --since/--until window includes matching entry" || bad "agy window: rc=$rc $(cat "$T/out")"
[ ! -e "${AGY_DB}-wal" ] && [ ! -e "${AGY_DB}-shm" ] \
  && ok "agy read-only summaries DB query creates no -wal/-shm sidecars" || bad "agy DB created sidecars"
agyrun -- grep 'badline98'; grep -q "77771111: 1 unparseable lines skipped" "$T/err" \
  && ok "agy unparseable JSON line warns with id8(cid)" || bad "agy bad line warning: $(cat "$T/err")"
agyrun -- grep --role all 'orbit' && cp "$T/out" "$T/agy_pre" && agyrun -- grep --role all --no-prefilter 'orbit' \
  && cmp -s "$T/out" "$T/agy_pre" \
  && ok "agy grep output is byte-identical with and without prefilter" || bad "agy prefilter diff"

# 3h.4b: corrupt DB, minimal-schema DB, and symlinked WAL-only DB (non-empty -wal, no -shm)
printf 'not a sqlite file\n' > "$T/agy-corrupt.db"
agyrun SYG_AGY_SUMMARIES_DB="$T/agy-corrupt.db" -- grep 'orbit owner ruling alpha42' \
  && grep -q "^2026-09-24 10:00  agy  77771111  user  orbit owner ruling alpha42$" "$T/out" \
  && [ ! -s "$T/err" ] \
  && ok "agy corrupt summaries DB falls back cleanly to project 'agy' with no stderr" \
  || bad "agy corrupt DB: rc=$rc out=$(cat "$T/out") err=$(cat "$T/err")"

python3 -I - "$T/agy-minimal.db" "$AGY_CID1" <<'PY'
import sqlite3, sys
con = sqlite3.connect(sys.argv[1])
con.execute("CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, workspace_uris TEXT)")
con.execute("INSERT INTO conversation_summaries VALUES (?, ?)", (sys.argv[2], '["file:///srv/work/minproj"]'))
con.commit()
con.close()
PY
agyrun SYG_AGY_SUMMARIES_DB="$T/agy-minimal.db" -- grep 'orbit owner ruling alpha42' \
  && grep -q "^2026-09-24 10:00  -srv-work-minproj  77771111  user  orbit owner ruling alpha42$" "$T/out" \
  && [ ! -s "$T/err" ] \
  && ok "agy minimal-schema summaries DB (no conversation_parents or nesting_depth) resolves workspace cleanly" \
  || bad "agy minimal DB: rc=$rc out=$(cat "$T/out") err=$(cat "$T/err")"

mkdir -p "$T/wal-src" "$T/wal-only"
python3 -I - "$T/wal-src/s.db" "$T/wal-only/summaries.db" "$AGY_CID2" <<'PY'
import os, shutil, sqlite3, sys
src, dst, cid = sys.argv[1:4]
con = sqlite3.connect(src)
con.execute("PRAGMA journal_mode=WAL")
con.execute("CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, workspace_uris TEXT)")
con.commit()
con.execute("PRAGMA wal_autocheckpoint=0")
con.execute("INSERT INTO conversation_summaries VALUES (?, ?)", (cid, '["file:///srv/work/walproj"]'))
con.commit()
assert os.path.getsize(src + "-wal") > 0, "expected non-empty -wal"
shutil.copyfile(src, dst)
shutil.copyfile(src + "-wal", dst + "-wal")
con.close()
PY
ln -s "$T/wal-only/summaries.db" "$T/wal-only-link.db"
agyrun SYG_AGY_SUMMARIES_DB="$T/wal-only-link.db" -- grep 'compactfallbackphrase93' \
  && grep -q "^2026-09-24 11:00  -srv-work-walproj  77772222  user  compactfallbackphrase93$" "$T/out" \
  && [ ! -e "$T/wal-only/summaries.db-shm" ] && [ ! -e "$T/wal-only-link.db-shm" ] \
  && ok "agy symlinked WAL-only DB (non-empty -wal, no -shm) resolves WAL row without creating -shm sidecar" \
  || bad "agy wal-only DB: rc=$rc out=$(cat "$T/out") err=$(cat "$T/err")"
agyrun SYG_AGY_BRAIN_DIR="$T/no-such-agy-brain" -- grep 'orbit owner ruling alpha42'; [ $rc = 1 ] \
  && [ "$(tail -1 "$T/out")" = "0 hits in 0 transcripts, 0 agy transcripts" ] \
  && ok "missing SYG_AGY_BRAIN_DIR prints ', 0 agy transcripts' in summary" \
  || bad "missing agy brain dir: rc=$rc out=$(cat "$T/out") err=$(cat "$T/err")"
agyrun SYG_AGY_SUMMARIES_DB="$T/wal-only/summaries.db" -- grep --since 2099-01-01 'orbit'; [ $rc = 1 ] \
  && [ "$(tail -1 "$T/out")" = "0 hits in 0 transcripts, 0 agy transcripts" ] \
  && [ ! -e "$T/wal-only/summaries.db-shm" ] && [ ! -s "$T/err" ] \
  && ok "agy --since 2099-01-01 defers DB open with 0 hits and no sidecars" \
  || bad "agy deferred workspace map: rc=$rc out=$(cat "$T/out") err=$(cat "$T/err")"

# 3h.5: --no-agy, SYG_AGY_BRAIN_DIR=off, --app exclude agy and omit agy summary suffix
agyrun -- grep --no-agy 'orbit owner ruling alpha42'; [ $rc = 1 ] \
  && [ "$(tail -1 "$T/out")" = "0 hits in 0 transcripts" ] \
  && ok "--no-agy disables agy source and omits agy suffix" || bad "--no-agy: rc=$rc $(cat "$T/out")"
agyrun SYG_AGY_BRAIN_DIR=off -- grep 'orbit owner ruling alpha42'; [ $rc = 1 ] \
  && [ "$(tail -1 "$T/out")" = "0 hits in 0 transcripts" ] \
  && ok "SYG_AGY_BRAIN_DIR=off disables agy source and omits agy suffix" || bad "SYG_AGY_BRAIN_DIR=off: rc=$rc $(cat "$T/out")"
agyrun -- grep --app cse_01AAAA 'orbit owner ruling alpha42'; [ $rc = 1 ] \
  && [ "$(tail -1 "$T/out")" = "0 hits in 0 transcripts" ] \
  && ok "--app excludes agy source and omits agy suffix" || bad "agy --app: rc=$rc $(cat "$T/out")"

# 3h.6: hermeticity (CLAUDE_PROJECTS_DIR set + SYG_AGY_BRAIN_DIR unset skips default host agy brain and config.toml)
mkdir -p "$T/.gemini/antigravity-cli"
ln -sfn "$AGY_BRAIN" "$T/.gemini/antigravity-cli/brain"
run grep 'orbit owner ruling alpha42'; [ $rc = 1 ] \
  && [ "$(tail -1 "$T/out")" = "0 hits in 0 transcripts" ] \
  && ok "hermeticity: CLAUDE_PROJECTS_DIR set with SYG_AGY_BRAIN_DIR unset skips default agy brain and omits agy suffix" \
  || bad "agy hermeticity: rc=$rc $(cat "$T/out")"
rm -f "$T/.gemini/antigravity-cli/brain"

mkdir -p "$T/agy-xdg/seyag"
printf 'syg_agy_brain_dir = "%s"\nsyg_agy_summaries_db = "%s"\n' "$AGY_BRAIN" "$AGY_DB" > "$T/agy-xdg/seyag/config.toml"
env -u SYG_CONFIG XDG_CONFIG_HOME="$T/agy-xdg" "$SL" grep 'orbit owner ruling alpha42' > "$T/out" 2> "$T/err"; rc=$?; cat "$T/out" "$T/err" >> "$ALL"
[ $rc = 1 ] && [ "$(tail -1 "$T/out")" = "0 hits in 0 transcripts" ] \
  && ok "config.toml hermeticity: with CLAUDE_PROJECTS_DIR set and no caller SYG_AGY_BRAIN_DIR, config.toml syg_agy_brain_dir stays off" \
  || bad "config.toml brain leak: rc=$rc $(cat "$T/out" "$T/err")"
env -u SYG_CONFIG XDG_CONFIG_HOME="$T/agy-xdg" SYG_AGY_BRAIN_DIR="$AGY_BRAIN" "$SL" grep 'orbit owner ruling alpha42' > "$T/out" 2> "$T/err"; rc=$?; cat "$T/out" "$T/err" >> "$ALL"
[ $rc = 0 ] && grep -q "^2026-09-24 10:00  agy  77771111  user  orbit owner ruling alpha42$" "$T/out" \
  && ok "config.toml hermeticity: with CLAUDE_PROJECTS_DIR + caller SYG_AGY_BRAIN_DIR and no caller SYG_AGY_SUMMARIES_DB, config.toml syg_agy_summaries_db is ignored" \
  || bad "config.toml db leak: rc=$rc $(cat "$T/out" "$T/err")"

# 3h.7: default path discovery via ANTIGRAVITY_APP_DATA_DIR when CLAUDE_PROJECTS_DIR is unset
AGY_APPDATA="$T/agy-appdata"
AGY_CID5=77775555-5555-4000-8000-000000000055
mkdir -p "$T/.claude/projects" "$AGY_APPDATA/brain/$AGY_CID5/.system_generated/logs"
cat > "$AGY_APPDATA/brain/$AGY_CID5/.system_generated/logs/transcript.jsonl" <<'EOF'
{"type":"USER_INPUT","source":"USER_EXPLICIT","created_at":"2026-09-24T17:00:00Z","content":"<USER_REQUEST>\nappdatadirphrase96\n</USER_REQUEST>"}
EOF
python3 -I - "$AGY_APPDATA/conversation_summaries.db" "$AGY_CID5" <<'PY'
import sqlite3, sys
con = sqlite3.connect(sys.argv[1])
con.execute("CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, workspace_uris TEXT)")
con.execute("INSERT INTO conversation_summaries VALUES (?, ?)", (sys.argv[2], '["file:///srv/work/appdata-proj"]'))
con.commit()
con.close()
PY
env -u CLAUDE_PROJECTS_DIR -u SYG_AGY_BRAIN_DIR -u SYG_AGY_SUMMARIES_DB ANTIGRAVITY_APP_DATA_DIR="$AGY_APPDATA" "$SL" grep 'appdatadirphrase96' > "$T/out" 2> "$T/err"; rc=$?; cat "$T/out" "$T/err" >> "$ALL"
[ $rc = 0 ] && grep -q "^2026-09-24 13:00  -srv-work-appdata-proj  77775555  user  appdatadirphrase96$" "$T/out" \
  && [ "$(tail -1 "$T/out")" = "1 hits in 0 transcripts, 1 agy transcripts" ] \
  && ok "default discovery via ANTIGRAVITY_APP_DATA_DIR when CLAUDE_PROJECTS_DIR is unset" \
  || bad "ANTIGRAVITY_APP_DATA_DIR discovery: rc=$rc $(cat "$T/out" "$T/err")"

grep -q -e "$AGY_CID1" -e "$AGY_CID2" -e "$AGY_SUB1" -e "$AGY_SUB2" -e "$AGY_CID5" "$ALL" \
  && bad "full agy conversation id leaked into output" || ok "no full agy conversation id in any output"

# 4. mark
run mark --lens owner aaaaaaaa 2026-09-24T00:00 2026-09-24T01:00; [ $rc = 2 ] && [ "$(grep -c "^  aaaaaaaa  Projects-alpha$" "$T/err")" = 2 ] \
  && ok "ambiguous prefix exits 2 listing candidates" || bad "ambiguous: rc=$rc $(cat "$T/err")"
[ -e "$SESSION_LEDGER" ] && bad "ambiguous mark wrote the ledger" || ok "ambiguous mark wrote nothing"
run mark --lens owner cccccccc start end && grep -q "^marked  owner  cccccccc  local  Projects-beta  2026-09-24T06:00Z → 2026-09-24T06:01Z$" "$T/out" \
  && ok "8-char prefix resolves; start/end are the first/last entries" || bad "mark start/end: $(cat "$T/out" "$T/err")"
_pipe_out=$(head -1 "$SESSION_LEDGER") && grep -q "^# marked_at_utc	lens	transcript_id	app_id	slug	from_utc	to_utc	note$" <<<"$_pipe_out" && ok "ledger created with its header" || bad "ledger header: $(head -1 "$SESSION_LEDGER")"
_pipe_out=$(cut -f2-7 "$SESSION_LEDGER") && grep -q "^owner	$C_ID	-	-home-deck-Projects-beta	2026-09-24T06:00:00Z	2026-09-24T06:01:00Z$" <<<"$_pipe_out" && ok "ledger row has full ids and ISO UTC" || bad "ledger row: $(tail -1 "$SESSION_LEDGER")"
run mark --lens owner --note "tab	and
newline" aaaaaaaa-1111 2026-09-24T00:35 2026-09-24T00:35 && ok "minute-precision mark accepted" || bad "minute mark: $(cat "$T/err")"
_pipe_out=$(tail -1 "$SESSION_LEDGER") && grep -q "	tab and newline$" <<<"$_pipe_out" && ok "note tabs/newlines become spaces" || bad "note: $(tail -1 "$SESSION_LEDGER")"
run ledger --lens owner --project alpha && grep -q "^  aaaaaaaa  2026-09-24T03:30Z → 2026-09-24T04:36Z  [0-9]*K  owner: gaps 2026-09-24T03:30Z→2026-09-24T04:34Z, 2026-09-24T04:36Z→2026-09-24T04:36Z$" "$T/out" \
  && ok "minute-precision TO covers the entry at HH:MM:30" || bad "TO round-up: $(grep aaaaaaaa "$T/out")"
grep -q "no local transcript" "$T/out" && bad "C's mark shown as an orphan although C is on disk (filtered by --project): $(grep 'no local' "$T/out")" || ok "a filtered-out on-disk transcript's mark is not an orphan"
run mark --lens owner "$UNKNOWN" start end; [ $rc = 2 ] && grep -q "no transcript matches ffffffff…" "$T/err" && ok "unknown full id exits 2 with id8 only" || bad "unknown full id: rc=$rc $(cat "$T/err")"
run mark --lens owner cse_short 2026-09-24T02:00Z 2026-09-24T03:00Z; [ $rc = 2 ] && grep -q "24 letters or digits" "$T/err" && ok "malformed cse_ id exits 2 naming the shape" || bad "cse_ shape: rc=$rc $(cat "$T/err")"
run mark --lens owner --note "$(printf 'form\ffeed')" cccccccc start end && _pipe_out=$(tail -1 "$SESSION_LEDGER") && grep -q "	form feed$" <<<"$_pipe_out" && ok "note form feed becomes a space" || bad "note \\\\f: $(tail -1 "$SESSION_LEDGER" | od -c | tail -2)"
run mark --lens owner aaaaaaaa-1111 2026-09-24T01:00 2026-09-24T00:00; [ $rc = 2 ] && ok "FROM > TO exits 2" || bad "FROM>TO rc=$rc"
run mark --lens bogus aaaaaaaa-1111 start end; [ $rc = 2 ] && ok "unknown lens exits 2" || bad "bogus lens rc=$rc"
run mark --lens owner aaaaaaaa-1111 start 2026-09-24T00:30Z; [ $rc = 2 ] && ok "mark FROM > TO catches start vs an early TO" || bad "start>TO rc=$rc"
run mark --lens owner "$CLOUD" start end; [ $rc = 2 ] && ok "start/end refused for a cse_ target" || bad "cse start rc=$rc"
run mark --lens owner zzzzzzzz-0000 start end; [ $rc = 2 ] && ok "unknown transcript exits 2" || bad "unknown rc=$rc"
n0=$(grep -vc '^#' "$SESSION_LEDGER")
run mark --lens owner,agent aaaaaaaa-2222 2026-09-24T05:00Z 2026-09-24T05:01Z && [ "$(grep -vc '^#' "$SESSION_LEDGER")" = $((n0 + 2)) ] \
  && [ "$(grep -c '^marked  ' "$T/out")" = 2 ] && ok "--lens owner,agent writes and echoes two rows" || bad "two lenses: $(cat "$T/out")"
run mark --lens procedure "$CLOUD" 2026-09-24T02:00Z 2026-09-24T03:00Z && _pipe_out=$(tail -1 "$SESSION_LEDGER" | cut -f3-5) && grep -q "^-	$CLOUD	-$" <<<"$_pipe_out" \
  && grep -q "^marked  procedure  -  cse_01ZZZZZZZZ  -  2026-09-24T02:00Z → 2026-09-24T03:00Z$" "$T/out" && ok "cse_ target records transcript -" || bad "cse mark: $(tail -1 "$SESSION_LEDGER") / $(cat "$T/out")"

# 5. ledger (fresh ledger: A fully mined for owner, B partially, an aged-out transcript, a cloud mark, a malformed line)
export SESSION_LEDGER="$T/ledger5.tsv"
run mark --lens owner aaaaaaaa-1111 start end >/dev/null || bad "mark A"
run mark --lens owner aaaaaaaa-2222 2026-09-24T05:00Z 2026-09-24T05:01Z || bad "mark B"
run mark --lens agent "$CLOUD" 2026-09-24T02:00Z 2026-09-24T03:00Z || bad "mark cloud"
run mark --lens procedure aaaaaaaa-2222 2026-09-24T05:03Z 2026-09-24T07:00Z || bad "mark B procedure (span reaches past B's entries)"
printf '2026-09-25T00:00:00Z\towner\tdddddddd-4444-4000-8000-000000000004\t-\t-home-deck-Projects-alpha\t2026-09-20T00:00:00Z\t2026-09-20T01:00:00Z\told\n' >> "$SESSION_LEDGER"
printf 'this line is not a ledger row\n' >> "$SESSION_LEDGER"
printf '2026-09-25T00:00:00Z\tprocedure\t%s\t-\t-home-deck-Projects-beta\t2026-09-24T06:00:00Z\t2026-09-24T06:00:00Z\thand\frow\n' "$C_ID" >> "$SESSION_LEDGER"
run ledger && ok "ledger exits 0" || bad "ledger rc=$rc: $(cat "$T/err")"
[ "$(head -1 "$T/out")" = "# times UTC" ] && ok "ledger header says UTC" || bad "ledger header"
grep -q "^  aaaaaaaa  2026-09-24T03:30Z → 2026-09-24T04:36Z  [0-9]*K  owner: mined$" "$T/out" && ok "A owner: mined" || bad "A owner: $(grep '  aaaaaaaa  ' "$T/out")"
grep -q "^  aaaaaaaa  2026-09-24T05:00Z → 2026-09-24T05:03Z  [0-9]*K  owner: gaps 2026-09-24T05:02Z→2026-09-24T05:03Z$" "$T/out" && ok "B owner: gaps with exact entry bounds" || bad "B owner: $(grep '05:00Z' "$T/out")"
[ "$(grep -c "  agent: unmined$" "$T/out")" = 6 ] && ok "A, B, C, and all three archive rows agent: unmined" || bad "agent unmined count: $(grep -c 'agent: unmined' "$T/out")"
grep -q "^app cse_01AAAAAAAA  project Projects-alpha,claude.ai$" "$T/out" && grep -q "^local cccccccc  project Projects-beta$" "$T/out" && ok "groups: app header and local header" || bad "group headers: $(grep -v '^  ' "$T/out")"
grep -q "^  archive cse_01AAAAAAAA  2026-09-24T04:37Z → 2026-09-24T04:38Z  [0-9]*K  owner: unmined$" "$T/out" \
  && ok "BRIDGE's archive row joins A/B's app group, deduped entries only" || bad "archive row in app group: $(grep 'archive cse_01AAAA' "$T/out")"
grep -q "^app cse_01BBBBBBBB  project claude.ai$" "$T/out" \
  && grep -q "^  archive cse_01BBBBBBBB  2026-09-24T02:00Z → 2026-09-24T02:01Z  [0-9]*K  owner: unmined$" "$T/out" \
  && ok "the cloud-only archive row gets its own app group" || bad "cloud-only group: $(grep -A3 'cse_01BBBB' "$T/out")"
grep -q "^  dddddddd  (no local transcript)  owner marked 2026-09-20T00:00Z→2026-09-20T01:00Z$" "$T/out" && ok "aged-out transcript mark shown" || bad "aged-out: $(grep dddddddd "$T/out")"
grep -q "^app cse_01ZZZZZZZZ  project -$" "$T/out" && grep -q "^  -  (no local transcript)  agent marked 2026-09-24T02:00Z→2026-09-24T03:00Z$" "$T/out" && ok "cloud mark shown under its app group" || bad "cloud: $(grep -A1 ZZZZ "$T/out")"
[ "$(grep malformed "$T/err")" = "session-log: ledger line 7 malformed, skipped" ] && ok "malformed ledger line warned, rest rendered; a form feed inside a row does not split it" || bad "malformed ledger: $(cat "$T/err")"
grep -q "^  cccccccc  2026-09-24T06:00Z → 2026-09-24T06:01Z  [0-9]*K  procedure: gaps 2026-09-24T06:01Z→2026-09-24T06:01Z$" "$T/out" && ok "the hand row with a form feed is applied" || bad "hand row: $(grep '  cccccccc  ' "$T/out")"
grep -q "eeeeeeee" "$T/out" && bad "non-mineable-only transcript got a ledger row" || ok "non-mineable-only transcript has no ledger row"
[ "$(tail -1 "$T/out")" = "4 app sessions, 3 transcripts, 3 archive rows; unmined per lens: owner 5, agent 6, procedure 6" ] && ok "ledger summary counts include archive rows (SKEW's own group too)" || bad "ledger summary: $(tail -1 "$T/out")"
run ledger --app cse_01ZZZZ && grep -q "^  -  (no local transcript)  agent marked" "$T/out" && ! grep -q -e aaaaaaaa -e dddddddd -e cccccccc "$T/out" \
  && ok "--app shows the matching cloud mark only" || bad "--app orphan: $(cat "$T/out")"
run ledger --since 2026-09-25 && ! grep -q "no local transcript" "$T/out" && [ "$(tail -1 "$T/out")" = "0 app sessions, 0 transcripts, 0 archive rows; unmined per lens: owner 0, agent 0, procedure 0" ] \
  && ok "--since hides marks that end before the window, and the archive rows too (dated before it)" || bad "--since orphan: $(cat "$T/out")"
run ledger --since 2026-09-24T01:30 && ! grep -q "no local transcript" "$T/out" && [ "$(tail -1 "$T/out")" = "1 app sessions, 1 transcripts, 1 archive rows; unmined per lens: owner 2, agent 2, procedure 2" ] \
  && ok "an on-disk transcript outside the window is not an orphan even when its mark overlaps the window (SKEW's real timestamp is inside this window too)" || bad "window orphan: $(cat "$T/out")"
run ledger --unmined --lens owner && ! grep -q "owner: mined" "$T/out" && grep -q "owner: gaps" "$T/out" && ! grep -q "agent:" "$T/out" \
  && ok "--unmined --lens owner hides A and other lenses" || bad "--unmined: $(cat "$T/out")"
run ledger --project beta && [ "$(tail -1 "$T/out")" = "0 app sessions, 1 transcripts, 0 archive rows; unmined per lens: owner 1, agent 1, procedure 1" ] && ok "ledger honours --project (archive rows excluded too)" || bad "ledger --project: $(tail -1 "$T/out")"
grep -q "aaaaaaaa" "$T/out" && bad "A/B marks shown under --project beta: $(grep aaaaaaaa "$T/out")" || ok "filtered-out on-disk transcripts' marks are not orphans"

# 5b. mark --lens owner on a cse_ id backed by an archive file: start/end resolve, and once
# marked the cse mark is applied as the archive row's coverage instead of shown as an orphan
LEDGER6="$T/ledger6.tsv"
SESSION_LEDGER="$LEDGER6" run ledger --app cse_01BBBBBBBB && grep -q "^app cse_01BBBBBBBB  project claude.ai$" "$T/out" && grep -q "owner: unmined" "$T/out" \
  && ok "cloud-only archive row starts unmined in its own app group" || bad "pre-mark cloud ledger: $(cat "$T/out")"
SESSION_LEDGER="$LEDGER6" run mark --lens owner "$ARCH_CLOUD" start end && grep -q "^marked  owner  -  cse_01BBBBBBBB  -  2026-09-24T02:00Z → 2026-09-24T02:01Z$" "$T/out" \
  && ok "start/end resolve to the archive row's first/last event (after dedup)" || bad "cse start/end mark: $(cat "$T/out" "$T/err")"
SESSION_LEDGER="$LEDGER6" run ledger --app cse_01BBBBBBBB && grep -q "owner: mined" "$T/out" && ! grep -q "no local transcript" "$T/out" \
  && ok "the cse mark is applied as coverage, not shown as an orphan" || bad "post-mark cloud ledger: $(cat "$T/out")"

# 5c. stats and list --paths-to (own projects root, so no earlier count moves)
S_ID=bbbbbbbb-5555-4000-8000-000000000005
LEAKU=deadbeef-1234-4000-8000-000000000077
STATS="$T/stats-projects"; SDIR="$STATS/-home-deck-Projects-statsproj"
mkdir -p "$SDIR/$S_ID/subagents"
U='"usage":{"input_tokens":10,"cache_creation_input_tokens":20,"cache_read_input_tokens":30,"output_tokens":'
cat > "$SDIR/$S_ID.jsonl" <<EOF
{"type":"assistant","timestamp":"2026-10-01T16:00:01Z","requestId":"q1","message":{"id":"msg_o1","model":"claude-opus-5-5",$U 2},"content":[{"type":"tool_use","id":"tu_h1","name":"Bash","input":{"command":"git status"}}]}}
{"type":"user","timestamp":"2026-10-01T16:00:02Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_h1","is_error":true,"content":"PreToolUse:Bash hook error: [bash \"/h/run.sh\" python-heredoc-edit-guard]: blocked"}]}}
{"type":"assistant","timestamp":"2026-10-01T16:00:03Z","requestId":"q2","message":{"id":"msg_o2","model":"claude-opus-5-5",$U 3},"content":[{"type":"tool_use","id":"tu_h1b","name":"Bash","input":{"command":"SYG_ALLOW_RM=1 rm x"}}]}}
{"type":"assistant","timestamp":"2026-10-01T16:00:04Z","requestId":"q3","message":{"id":"msg_g1","model":"glm-5.3-flash",$U 11},"content":[{"type":"tool_use","id":"tu_h2","name":"Edit","input":{"file_path":"a"}}]}}
EOF
cat >> "$SDIR/$S_ID.jsonl" <<'EOF'
{"type":"user","timestamp":"2026-10-01T16:00:05Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_h2","is_error":true,"content":[{"type":"text","text":"PreToolUse:Edit hook error: [cd \"${CLAUDE_PROJECT_DIR:-.}\" && .claude/hooks/pr-body-ref-gate.sh]: no"}]}]}}
EOF
cat >> "$SDIR/$S_ID.jsonl" <<EOF
{"type":"assistant","timestamp":"2026-10-01T16:00:06Z","requestId":"q4","message":{"id":"msg_g2","model":"glm-5.3-flash",$U 2},"content":[{"type":"tool_use","id":"tu_r","name":"Read","input":{}}]}}
{"type":"assistant","timestamp":"2026-10-01T16:00:07Z","requestId":"q5","message":{"id":"msg_o3","model":"claude-opus-5-5",$U 1},"content":[{"type":"tool_use","id":"tu_den","name":"Bash","input":{"command":"x"}},{"type":"tool_use","id":"tu_miss","name":"Edit","input":{"file_path":"b"}},{"type":"tool_use","id":"tu_den2","name":"Read","input":{"file_path":"c"}}]}}
{"type":"assistant","timestamp":"2026-10-01T16:00:08Z","requestId":"q6","message":{"id":"gen-1","model":"z-ai/glm-5.3-flash",$U 5},"content":[{"type":"text","text":"thinking"}]}}
{"type":"assistant","timestamp":"2026-10-01T16:00:09Z","requestId":"q6","message":{"id":"gen-1","model":"z-ai/glm-5.3-flash",$U 40},"content":[{"type":"tool_use","id":"tu_un","name":"Bash","input":{"command":"y"}},{"type":"tool_use","id":"tu_exit","name":"Bash","input":{"command":"z"}}]}}
{"type":"assistant","timestamp":"2026-10-01T16:00:10Z","message":{"id":"synthetic-x","model":"<synthetic>","content":[{"type":"text","text":"No response requested."}]}}
{"type":"user","timestamp":"2026-10-01T16:00:11Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_den","is_error":true,"content":"Permission denied by the Claude Code auto mode classifier. Reason: [Unauthorized Persistence] more"},{"type":"tool_result","tool_use_id":"tu_un","is_error":true,"content":"classifier is temporarily unavailable"},{"type":"tool_result","tool_use_id":"tu_miss","is_error":true,"content":"String to replace not found in file"},{"type":"tool_result","tool_use_id":"tu_den2","is_error":true,"content":"Permission denied by the Claude Code auto mode classifier. Reason: [User deny rule Read(/x/$LEAKU.jsonl)] end"},{"type":"tool_result","tool_use_id":"tu_exit","is_error":true,"content":"Exit code 1\nboom"}]}}
{"type":"user","timestamp":"2026-10-01T16:00:12Z","message":{"content":"please continue"}}
{"type":"user","timestamp":"2026-10-01T16:00:12Z","message":{"content":"<task-notification>auto</task-notification>"}}
{"type":"user","timestamp":"2026-10-01T16:00:12Z","message":{"content":"<command-name>/effort</command-name>"}}
{"type":"assistant","timestamp":"2026-10-01T16:00:13Z","requestId":"q7","message":{"id":"msg_g3","model":"glm-5.3-flash",$U 4},"content":[{"type":"text","text":"ok"}]}}
{"type":"queue-operation","timestamp":"2026-10-01T16:00:14Z","operation":"enqueue","content":"<task-notification>done</task-notification>"}
{"type":"queue-operation","timestamp":"2026-10-01T16:00:15Z","operation":"enqueue","content":"plain note"}
{"type":"assistant","timestamp":"2026-10-01T16:00:16Z","requestId":"q8","message":{"id":"msg_o4","model":"claude-opus-5-5",$U 1},"content":[{"type":"text","text":"back"}]}}
EOF
cat > "$SDIR/$S_ID/subagents/agent-1.jsonl" <<EOF
{"type":"assistant","timestamp":"2026-10-01T16:00:20Z","requestId":"q9","message":{"id":"msg_s1","model":"glm-5.3-flash",$U 6},"content":[{"type":"text","text":"sub"}]}}
{"type":"user","isSidechain":true,"timestamp":"2026-10-01T16:00:19Z","message":{"content":"dispatch prompt from the orchestrator"}}
EOF
S2_ID=cccccccc-6666-4000-8000-000000000006
cat > "$SDIR/$S2_ID.jsonl" <<EOF
{"type":"assistant","timestamp":"2026-09-30T10:00:00Z","requestId":"qa","message":{"id":"mx-1","model":"mystery-1",$U 1},"content":[{"type":"tool_use","id":"tu_pre","name":"Bash","input":{"command":"p"}}]}}
{"type":"assistant","timestamp":"2026-09-30T10:00:01Z","requestId":"qb","message":{"id":"msg_y1","model":"glm-5.3-flash",$U 1},"content":[{"type":"tool_use","name":"Bash","input":{"command":"noid"}}]}}
{"type":"user","timestamp":"2026-10-01T17:00:00Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_pre","is_error":true,"content":"Exit code 2"}]}}
{"type":"user","timestamp":"2026-10-01T17:00:01Z","message":"not a dict"}
{"type":"assistant","timestamp":"2026-10-01T17:00:02Z","requestId":"qc","message":{"id":"mx-2","model":"mystery-1",$U 1},"content":[{"type":"tool_use","id":"tu_w1","name":"Write","input":{}},{"type":"tool_use","id":"tu_w2","name":"Write","input":{}}]}}
{"type":"user","timestamp":"2026-10-01T17:00:03Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_w1","is_error":true,"content":"PreToolUse:Write hook error: [bash \"/h/run.sh\" x-gate]: no"}]}}
{"type":"assistant","timestamp":"2026-10-01T17:00:04Z","requestId":"qd","message":{"id":"mx-3","model":"mystery-1",$U 1},"content":[{"type":"tool_use","id":"tu_rd","name":"Read","input":{}}]}}
{"type":"user","timestamp":"2026-10-01T17:00:05Z","message":{"content":[{"type":"tool_result","is_error":true,"content":"boom2"}]}}
{"type":"assistant","timestamp":"2026-10-05T10:00:00Z","requestId":"qe","message":{"id":"msg_y2","model":"glm-5.3-flash",$U 1},"content":[{"type":"text","text":"after the window"}]}}
EOF
srun() { CLAUDE_PROJECTS_DIR="$STATS" run "$@"; }
srun stats --since 2026-10-01 --until 2026-10-01 --json && python3 -c 'import json,sys; json.load(sys.stdin)' < "$T/out" && ok "stats --json parses" || bad "stats --json: $(head -c 300 "$T/out" "$T/err")"
jq() { python3 -c 'import json,sys; d=json.load(sys.stdin); g={"|".join(x["key"]):x for x in d["groups"]}; print(eval(sys.argv[1]))' "$1" < "$T/out"; }
[ "$(jq 'sorted(g)')" = "['anthropic:claude-opus-5-5', 'openrouter:z-ai/glm-5.3-flash', 'unknown:mystery-1', 'zai:glm-5.3-flash']" ] \
  && ok "four lanes keyed by (model, id prefix); <synthetic> and the subagent file are not groups" || bad "lanes: $(jq 'sorted(g)')"
[ "$(jq '[g[k]["replies"] for k in sorted(g)]')" = "[4, 1, 2, 3]" ] && ok "replies per lane; the split gen- reply counts once; an assistant entry after --until is not counted" || bad "replies: $(jq '[g[k]["replies"] for k in sorted(g)]')"
[ "$(jq 'g["openrouter:z-ai/glm-5.3-flash"]["output_tokens"]')" = 40 ] && ok "split reply tokens deduped by (id, requestId): out 40, not 45" || bad "dedupe: $(jq 'g["openrouter:z-ai/glm-5.3-flash"]["output_tokens"]')"
[ "$(jq '[g["openrouter:z-ai/glm-5.3-flash"][k] for k in ("input_tokens","cache_read_input_tokens")]')" = "[10, 30]" ] && ok "input and cache fields are per-key maxima, not sums" || bad "input maxima"
[ "$(jq '{k.replace(chr(8230),"~"):v for k,v in g["anthropic:claude-opus-5-5"]["error_classes"].items()}')" = "{'hook:python-heredoc-edit-guard': 1, 'classifier-denied:Unauthorized Persistence': 1, 'edit-miss': 1, 'classifier-denied:User deny rule Read(/x/deadbeef~.jsonl)': 1}" ] \
  && ok "errors follow their tool_use's driver (run.sh-form hook, classifier denial, edit-miss on opus though an openrouter reply came last); a uuid in a classifier reason is masked to 8 chars" || bad "opus classes: $(jq 'g["anthropic:claude-opus-5-5"]["error_classes"]')"
[ "$(jq 'g["openrouter:z-ai/glm-5.3-flash"]["error_classes"]')" = "{'classifier-unavailable': 1, 'exit-code': 1}" ] && ok "classifier-unavailable and Exit code land on the openrouter lane" || bad "openrouter classes: $(jq 'g["openrouter:z-ai/glm-5.3-flash"]["error_classes"]')"
[ "$(jq 'g["zai:glm-5.3-flash"]["error_classes"]')" = "{'hook:pr-body-ref-gate': 1}" ] && ok "project-hook-form block names the hook (pr-body-ref-gate) on the zai lane" || bad "zai classes: $(jq 'g["zai:glm-5.3-flash"]["error_classes"]')"
[ "$(jq 'g["unknown:mystery-1"]["error_classes"]')" = "{'exit-code': 1, 'hook:x-gate': 1, 'other': 1}" ] \
  && ok "an error whose tool_use predates --since goes to that tool_use's driver (not the zai reply before it); a result with no tool_use_id is not matched to an id-less tool_use (previous driver)" || bad "mystery classes: $(jq 'g["unknown:mystery-1"]["error_classes"]')"
[ "$(jq 'g["zai:glm-5.3-flash"]["owner_turns"]')" = 2 ] && [ "$(jq 'g["anthropic:claude-opus-5-5"]["owner_turns"]')" = 0 ] && ok "owner turns (text and a <command-name> slash command, not the <task-notification> user entry) count under the next reply's driver (glm)" || bad "owner turn attribution: $(jq 'g["zai:glm-5.3-flash"]["owner_turns"]')"
[ "$(jq '[[g["anthropic:claude-opus-5-5"][k] for k in ("midturn_tagged","midturn_plain")], g["anthropic:claude-opus-5-5"]["midturn_tags"]]')" = "[[1, 1], {'task-notification': 1}]" ] && ok "task-notification enqueue is tagged, plain enqueue is plain" || bad "mid-turn"
[ "$(jq 'g["anthropic:claude-opus-5-5"]["bypass"]')" = "{'SYG_ALLOW_RM': 1}" ] && ok "SYG_ALLOW_RM= prefix counted once under its driver" || bad "bypass: $(jq 'g["anthropic:claude-opus-5-5"]["bypass"]')"
RETRIES="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["retries"])' < "$T/out")"
[ "$RETRIES" = "{'python-heredoc-edit-guard': {'blocks': 1, 'retried': 1, 'moved_on': 0}, 'pr-body-ref-gate': {'blocks': 1, 'retried': 0, 'moved_on': 1}, 'x-gate': {'blocks': 1, 'retried': 0, 'moved_on': 1}}" ] \
  && ok "hook block then the same tool in the next reply = retried; a different tool = moved_on (a same-name sibling call in the blocked message does not count); all three keys always present" || bad "retries: $RETRIES"
# The bin finds its lib modules through its real path, so a symlink to it in another directory works.
LINKBIN="$T/linked-bin"; mkdir -p "$LINKBIN"; ln -s "$SL" "$LINKBIN/session-log"
CLAUDE_PROJECTS_DIR="$STATS" "$LINKBIN/session-log" stats --since 2026-10-01 --until 2026-10-01 --json > "$T/lk.out" 2> "$T/lk.err"; lkrc=$?
LKGREP=$(CLAUDE_PROJECTS_DIR="$STATS" "$LINKBIN/session-log" grep --no-archive --no-history --no-corpus --no-agy "plain note" 2> "$T/lk2.err"; echo "rc=$?")
if [ "$lkrc" = 0 ] && python3 -c 'import json,sys; json.load(sys.stdin)' < "$T/lk.out" && [ ! -s "$T/lk.err" ] \
   && grep -qF 'plain note' <<<"$LKGREP" && grep -qF 'rc=0' <<<"$LKGREP" && [ ! -s "$T/lk2.err" ]; then
    ok "stats and grep run through a symlinked bin in another directory (the lib modules load from the real path)"
else bad "stats and grep through a symlinked bin (stats rc $lkrc: $(cat "$T/lk.err"); grep: $LKGREP / $(cat "$T/lk2.err"))"; fi
srun stats --since 2026-10-01 --until 2026-10-01 --subagents --json && [ "$(jq 'sorted(g)')" = "['anthropic:claude-opus-5-5', 'openrouter:z-ai/glm-5.3-flash', 'unknown:mystery-1', 'zai:glm-5.3-flash', 'zai:glm-5.3-flash/sub']" ] \
  && ok "--subagents adds the subagent file under a /sub key" || bad "subagents: $(jq 'sorted(g)')"
[ "$(jq 'g["zai:glm-5.3-flash/sub"]["owner_turns"]')" = 0 ] && ok "a subagent file's user entries (dispatch prompts) are not owner turns" || bad "sub owner turns: $(jq 'g["zai:glm-5.3-flash/sub"]["owner_turns"]')"
srun stats --since 2026-10-01 --until 2026-10-01 && grep -q "^anthropic:claude-opus-5-5  *4  *5  *4  *80.0  *0  *1/1" "$T/out" \
  && grep -q "^classifier-denied:Unauthorized Persistence  anthropic:claude-opus-5-5=1  total=1$" "$T/out" && grep -q "^python-heredoc-edit-guard  blocks=1 retried=1 moved_on=0$" "$T/out" \
  && [ "$(tail -1 "$T/out")" = "4 groups, 2 transcripts" ] && ok "text table: opus row, a class row, a retry row and the summary" || bad "text table: $(cat "$T/out")"
srun stats --since 2026-10-01 --until 2026-10-01 --by session && grep -q "^bbbbbbbb  *anthropic:claude-opus-5-5  " "$T/out" && ! grep -q "$S_ID" "$T/out" \
  && ok "--by session shows the 8-char id, never the full id" || bad "--by session: $(cat "$T/out")"
srun stats --since 2026-10-01 --until 2026-10-01 --by slug && grep -q "^Projects-statsproj  *anthropic:claude-opus-5-5  " "$T/out" && ok "--by slug groups by project and driver" || bad "--by slug: $(cat "$T/out")"
SHORT="$T/stats-short"; mkdir -p "$SHORT/-home-deck-ab"   # project "ab": shorter than the 7-char "project" header
printf '{"type":"assistant","timestamp":"2026-10-01T16:00:01Z","requestId":"q1","message":{"id":"msg_ab","model":"claude-opus-5-5","content":[]}}\n' > "$SHORT/-home-deck-ab/$S_ID.jsonl"
CLAUDE_PROJECTS_DIR="$SHORT" run stats --since 2026-10-01 --until 2026-10-01 --by slug && hdr=$(sed -n 2p "$T/out") && row=$(sed -n 3p "$T/out") \
  && [ "${row:0:2}" = ab ] && h_pre=${hdr%%driver*} && r_pre=${row%%anthropic:*} && [ ${#h_pre} = ${#r_pre} ] \
  && ok "--by slug with a 2-char project keeps header and data aligned (min width = header word)" || bad "short-project alignment: $(cat "$T/out")"
# A plugin hook block reported as "command hook <N>" is named by its banner title in the body (rule lines skipped);
# a body with no title falls back to the index. Own projects root, so no earlier count moves.
CMDH="$T/stats-cmdhook"; mkdir -p "$CMDH/-home-deck-cmdhook"
cat > "$CMDH/-home-deck-cmdhook/$S_ID.jsonl" <<'EOF'
{"type":"assistant","timestamp":"2026-10-01T16:00:01Z","requestId":"c1","message":{"id":"msg_cmd1","model":"claude-opus-5-5","content":[{"type":"tool_use","id":"tc1","name":"Bash","input":{"command":"a"}},{"type":"tool_use","id":"tc2","name":"Bash","input":{"command":"b"}},{"type":"tool_use","id":"tc3","name":"Bash","input":{"command":"c"}},{"type":"tool_use","id":"tc4","name":"Bash","input":{"command":"d"}},{"type":"tool_use","id":"tc5","name":"Bash","input":{"command":"e"}},{"type":"tool_use","id":"tc6","name":"Bash","input":{"command":"f"}},{"type":"tool_use","id":"tc7","name":"Bash","input":{"command":"g"}},{"type":"tool_use","id":"tc8","name":"Bash","input":{"command":"h"}},{"type":"tool_use","id":"tc9","name":"Bash","input":{"command":"i"}},{"type":"tool_use","id":"tc10","name":"Bash","input":{"command":"j"}},{"type":"tool_use","id":"tc11","name":"Bash","input":{"command":"k"}}]}}
{"type":"user","timestamp":"2026-10-01T16:00:02Z","message":{"content":[{"type":"tool_result","tool_use_id":"tc1","is_error":true,"content":"PreToolUse:Bash hook error: [command hook 11]: ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\nCWD-DRIFT GUARD — linked-worktree command blocked (warn-once)\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"}]}}
{"type":"user","timestamp":"2026-10-01T16:00:03Z","message":{"content":[{"type":"tool_result","tool_use_id":"tc2","is_error":true,"content":"PreToolUse:Bash hook error: [command hook 6]: \n\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\nLOSSY PIPE GUARD — commit/push output filtered\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"}]}}
{"type":"user","timestamp":"2026-10-01T16:00:04Z","message":{"content":[{"type":"tool_result","tool_use_id":"tc3","is_error":true,"content":"PreToolUse:Bash hook error: [command hook 11]: CWD-DRIFT GUARD — linked-worktree command blocked"}]}}
{"type":"user","timestamp":"2026-10-01T16:00:05Z","message":{"content":[{"type":"tool_result","tool_use_id":"tc4","is_error":true,"content":"PreToolUse:Bash hook error: [command hook 7]: ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"}]}}
{"type":"user","timestamp":"2026-10-01T16:00:06Z","message":{"content":[{"type":"tool_result","tool_use_id":"tc5","is_error":true,"content":"PreToolUse:Bash hook error: [command hook 8]: PYTHON-HEREDOC EDIT GUARD — inline script rewrites a file it reads"}]}}
{"type":"user","timestamp":"2026-10-01T16:00:07Z","message":{"content":[{"type":"tool_result","tool_use_id":"tc6","is_error":true,"content":"PreToolUse:Bash hook error: [command hook 9]: EDIT_LOCK: reason text"}]}}
{"type":"user","timestamp":"2026-10-01T16:00:08Z","message":{"content":[{"type":"tool_result","tool_use_id":"tc7","is_error":true,"content":"PreToolUse:Bash hook error: [command hook 10]: PATH - guard body"}]}}
{"type":"user","timestamp":"2026-10-01T16:00:09Z","message":{"content":[{"type":"tool_result","tool_use_id":"tc8","is_error":true,"content":"PreToolUse:Bash hook error: [command hook 12]: === T ==="}]}}
{"type":"user","timestamp":"2026-10-01T16:00:10Z","message":{"content":[{"type":"tool_result","tool_use_id":"tc9","is_error":true,"content":"PreToolUse:Bash hook error: [command hook 13]: A / B guard"}]}}
{"type":"user","timestamp":"2026-10-01T16:00:11Z","message":{"content":[{"type":"tool_result","tool_use_id":"tc10","is_error":true,"content":"PreToolUse:Bash hook error: [command hook 14]: QWERTYUIOPQWERTYUIOPQWERTYUIOPQWERTYUIOPQWERTYUIOPQWERTYUIOPQWERTYUIOPQWERTYUIOPQWERTYUIOPQWERTYUIOPQWERTY"}]}}
{"type":"user","timestamp":"2026-10-01T16:00:12Z","message":{"content":[{"type":"tool_result","tool_use_id":"tc11","is_error":true,"content":"PreToolUse:Bash hook error: [command hook 15]: +++ ---"}]}}
EOF
CLAUDE_PROJECTS_DIR="$CMDH" run stats --since 2026-10-01 --until 2026-10-01 --json \
  && [ "$(jq 'dict(sorted(g["anthropic:claude-opus-5-5"]["error_classes"].items()))')" = "{'hook:15': 1, 'hook:7': 1, 'hook:a-b-guard': 1, 'hook:cwd-drift-guard': 2, 'hook:edit-lock': 1, 'hook:lossy-pipe-guard': 1, 'hook:path': 1, 'hook:python-heredoc-edit-guard': 1, 'hook:qwertyuiopqwertyuiopqwertyuiopqwertyuiopqwertyuiopqwertyuiop': 1, 'hook:t': 1}" ] \
  && ok "command hook <N> blocks are named by banner title (rule lines skipped, em dash, colon and dash cuts, underscores to dashes); a rules-only body falls back to the index" \
  || bad "command hook names: $(jq 'dict(sorted(g["anthropic:claude-opus-5-5"]["error_classes"].items()))') $(cat "$T/out")"
[ "$(python3 -c 'import json,sys; print(sorted(json.load(sys.stdin)["retries"]))' < "$T/out")" = "['15', '7', 'a-b-guard', 'cwd-drift-guard', 'edit-lock', 'lossy-pipe-guard', 'path', 'python-heredoc-edit-guard', 'qwertyuiopqwertyuiopqwertyuiopqwertyuiopqwertyuiopqwertyuiop', 't']" ] \
  && ok "retries keys carry the same names as the error classes" || bad "command hook retries keys: $(python3 -c 'import json,sys; print(sorted(json.load(sys.stdin)["retries"]))' < "$T/out")"
# TASK-484: a block run through the event bundle runner (run.sh --event <Event>) is named by its banner title; a
# named run.sh <hook> keeps its bracket name. Own fixture root, so no earlier count moves.
BUN="$T/stats-bundle"; mkdir -p "$BUN/-home-deck-bundle"
cat > "$BUN/-home-deck-bundle/$S_ID.jsonl" <<'EOF'
{"type":"assistant","timestamp":"2026-10-01T16:00:01Z","requestId":"b1","message":{"id":"msg_bun1","model":"claude-opus-5-5","content":[{"type":"tool_use","id":"tb1","name":"Bash","input":{"command":"a"}},{"type":"tool_use","id":"tb2","name":"Bash","input":{"command":"b"}},{"type":"tool_use","id":"tb3","name":"Bash","input":{"command":"c"}},{"type":"tool_use","id":"tb4","name":"Bash","input":{"command":"d"}}]}}
{"type":"user","timestamp":"2026-10-01T16:00:02Z","message":{"content":[{"type":"tool_result","tool_use_id":"tb1","is_error":true,"content":"PreToolUse:Bash hook error: [bash \"/x/plugin/hooks/run.sh\" --event PreToolUse]: ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\nSAMPLE PIPE GUARD — output filtered\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"}]}}
{"type":"user","timestamp":"2026-10-01T16:00:03Z","message":{"content":[{"type":"tool_result","tool_use_id":"tb2","is_error":true,"content":"PreToolUse:Bash hook error: [bash /x/plugin/hooks/run.sh --event PreToolUse]: SAMPLE EDIT GUARD: reason"}]}}
{"type":"user","timestamp":"2026-10-01T16:00:04Z","message":{"content":[{"type":"tool_result","tool_use_id":"tb3","is_error":true,"content":"PreToolUse:Bash hook error: [bash \"/x/plugin/hooks/run.sh\" --event PreToolUse]: ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"}]}}
{"type":"user","timestamp":"2026-10-01T16:00:05Z","message":{"content":[{"type":"tool_result","tool_use_id":"tb4","is_error":true,"content":"PreToolUse:Bash hook error: [bash \"/x/plugin/hooks/run.sh\" named-guard]: OTHER TITLE — text"}]}}
EOF
CLAUDE_PROJECTS_DIR="$BUN" run stats --since 2026-10-01 --until 2026-10-01 --json
python3 - "$T/out" <<'PY' && ok "event-bundle runner blocks are named by banner title; a rules-only body falls back to the event, a named hook keeps its bracket name" || bad "bundle names: $(cat "$T/out")"
import json, sys
g = json.load(open(sys.argv[1]))
want = {"hook:sample-pipe-guard": 1, "hook:sample-edit-guard": 1, "hook:PreToolUse": 1, "hook:named-guard": 1}
sys.exit(0 if [x["error_classes"] for x in g["groups"] if x["key"] == ["anthropic:claude-opus-5-5"]] == [want] else 1)
PY
# The usage key is (gk(drv), message.id, requestId): one (id, requestId) pair under two drivers stays two entries.
DUP="$T/stats-dup"; mkdir -p "$DUP/-home-deck-dup"
cat > "$DUP/-home-deck-dup/$S_ID.jsonl" <<EOF
{"type":"assistant","timestamp":"2026-10-01T16:00:01Z","requestId":"qdup","message":{"id":"msg_dup","model":"claude-opus-5-5",$U 7},"content":[]}}
{"type":"assistant","timestamp":"2026-10-01T16:00:02Z","requestId":"qdup","message":{"id":"msg_dup","model":"glm-5.3-flash",$U 9},"content":[]}}
EOF
CLAUDE_PROJECTS_DIR="$DUP" run stats --since 2026-10-01 --until 2026-10-01 --json \
  && [ "$(jq '[g.get(k, {}).get("output_tokens") for k in ("anthropic:claude-opus-5-5", "zai:glm-5.3-flash")]')" = "[7, 9]" ] \
  && ok "a shared (message.id, requestId) under two drivers counts each driver's output_tokens separately (7 and 9)" \
  || bad "usage key scoping: $(jq '[g.get(k, {}).get("output_tokens") for k in ("anthropic:claude-opus-5-5", "zai:glm-5.3-flash")]')"
# Expected non-zero Bash exits bucket + SYG_SESSION_LOG_EXPECTED_EXITS (separate fixture dir so earlier stats counts stay fixed).
EXP="$T/stats-expected"; EXP_DIR="$EXP/-srv-work-expproj"
EXP_ID=dddddddd-7777-4000-8000-000000000007
EXP2_ID=dddddddd-8888-4000-8000-000000000008
mkdir -p "$EXP_DIR"
cat > "$EXP_DIR/$EXP_ID.jsonl" <<'EOF'
{"type":"assistant","timestamp":"2026-10-01T16:00:01Z","requestId":"e1","message":{"id":"msg_e1","model":"claude-opus-5-5","content":[{"type":"tool_use","id":"te1","name":"Bash","input":{"command":"grep -q foo bar"}},{"type":"tool_use","id":"te2","name":"Bash","input":{"command":"grep -qF foo bar"}},{"type":"tool_use","id":"te3","name":"Bash","input":{"command":"LC_ALL=C /usr/bin/grep -c foo bar"}},{"type":"tool_use","id":"te4","name":"Bash","input":{"command":"git status | grep -q clean"}},{"type":"tool_use","id":"te5","name":"Bash","input":{"command":"diff -u a b"}},{"type":"tool_use","id":"te6","name":"Bash","input":{"command":"test -f x"}},{"type":"tool_use","id":"te7","name":"Bash","input":{"command":"[ -f x ]"}},{"type":"tool_use","id":"te8","name":"Bash","input":{"command":"grep -i -q foo bar"}},{"type":"tool_use","id":"te9","name":"Bash","input":{"command":"grep -e pat -q bar"}},{"type":"tool_use","id":"tf1","name":"Bash","input":{"command":"grep foo bar"}},{"type":"tool_use","id":"tf2","name":"Bash","input":{"command":"grep -q foo bar"}},{"type":"tool_use","id":"tf3","name":"Bash","input":{"command":"diff a b"}},{"type":"tool_use","id":"tf4","name":"Bash","input":{"command":"false && grep -q foo bar"}},{"type":"tool_use","id":"tf5","name":"Bash","input":{"command":"set -e\ngrep -q foo bar"}},{"type":"tool_use","id":"tf6","name":"Read","input":{"file_path":"/tmp/x"}},{"type":"tool_use","id":"tf7","name":"Bash","input":{"command":"grep -ecount file"}},{"type":"tool_use","id":"tf8","name":"Bash","input":{"command":"grep -fqueries.txt x"}},{"type":"tool_use","id":"tf9","name":"Bash","input":{"command":"grep -e -q file"}},{"type":"tool_use","id":"tf10","name":"Bash","input":{"command":"grep -- -q file"}},{"type":"tool_use","id":"tf11","name":"Bash","input":{"command":"grep -q foo |& cat"}},{"type":"tool_use","id":"tc1","name":"Bash","input":{"command":"job-runner wait --poll job1"}},{"type":"tool_use","id":"tc2","name":"Bash","input":{"command":"job-runner wait --poll job1"}},{"type":"tool_use","id":"tc3","name":"Bash","input":{"command":"rg -q needle src"}}]}}
{"type":"user","timestamp":"2026-10-01T16:00:02Z","message":{"content":[{"type":"tool_result","tool_use_id":"te1","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"te2","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"te3","is_error":true,"content":"Exit code 1\n0"},{"type":"tool_result","tool_use_id":"te4","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"te5","is_error":true,"content":"Exit code 1\n--- a\n+++ b"},{"type":"tool_result","tool_use_id":"te6","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"te7","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"te8","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"te9","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"tf1","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"tf2","is_error":true,"content":"Exit code 2\ngrep: bar: No such file"},{"type":"tool_result","tool_use_id":"tf3","is_error":true,"content":"Exit code 2\ndiff: b: No such file"},{"type":"tool_result","tool_use_id":"tf4","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"tf5","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"tf6","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"tf7","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"tf8","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"tf9","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"tf10","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"tf11","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"tc1","is_error":true,"content":"Exit code 4"},{"type":"tool_result","tool_use_id":"tc2","is_error":true,"content":"Exit code 1"},{"type":"tool_result","tool_use_id":"tc3","is_error":true,"content":"Exit code 1"}]}}
EOF
cat > "$EXP_DIR/$EXP2_ID.jsonl" <<'EOF'
{"type":"assistant","timestamp":"2026-10-01T16:05:01Z","requestId":"e2","message":{"id":"msg_e2","model":"claude-opus-5-5","content":[]}}
EOF
CLAUDE_PROJECTS_DIR="$EXP" run stats --since 2026-10-01 --until 2026-10-01 --json \
  && [ "$(jq '[g["anthropic:claude-opus-5-5"][k] for k in ("tool_calls","tool_errors","expected_nonzero")]')" = "[23, 14, 9]" ] \
  && [ "$(jq 'g["anthropic:claude-opus-5-5"]["error_classes"]')" = "{'exit-code': 14}" ] \
  && [ "$(jq 'dict(sorted(g["anthropic:claude-opus-5-5"]["expected_nonzero_classes"].items()))')" = "{'[=1': 1, 'diff=1': 1, 'grep -c=1': 1, 'grep -q=1': 5, 'test=1': 1}" ] \
  && ok "stats default expected non-zero exits (grep -q/-qF/-i -q/-e pat -q/-c, pipeline grep -q, diff, test, [) excluded from tool_errors; bare grep, attached/separate value-arg flags, --, |&, exit 2, compound, multiline, non-Bash stay in exit-code" \
  || bad "stats default expected non-zero: $(cat "$T/out" "$T/err")"
CLAUDE_PROJECTS_DIR="$EXP" run stats --since 2026-10-01 --until 2026-10-01 \
  && grep -q "^anthropic:claude-opus-5-5  *2  *23  *14  *60.9" "$T/out" \
  && grep -q "^## expected non-zero$" "$T/out" \
  && grep -q "^grep -q=1  anthropic:claude-opus-5-5=5  total=5$" "$T/out" \
  && grep -q "^exit-code  anthropic:claude-opus-5-5=14  total=14$" "$T/out" \
  && ok "stats text table err% excludes expected non-zero and prints ## expected non-zero section" \
  || bad "stats text expected non-zero: $(cat "$T/out" "$T/err")"
CLAUDE_PROJECTS_DIR="$EXP" SYG_SESSION_LOG_EXPECTED_EXITS="job-runner wait --poll=4, rg -q=1" run stats --since 2026-10-01 --until 2026-10-01 --json \
  && [ "$(jq '[g["anthropic:claude-opus-5-5"][k] for k in ("tool_errors","expected_nonzero")]')" = "[12, 11]" ] \
  && [ "$(jq 'g["anthropic:claude-opus-5-5"]["error_classes"]')" = "{'exit-code': 12}" ] \
  && [ "$(jq 'dict(sorted(g["anthropic:claude-opus-5-5"]["expected_nonzero_classes"].items()))')" = "{'[=1': 1, 'diff=1': 1, 'grep -c=1': 1, 'grep -q=1': 5, 'job-runner wait --poll=4': 1, 'rg -q=1': 1, 'test=1': 1}" ] \
  && [ ! -s "$T/err" ] \
  && ok "SYG_SESSION_LOG_EXPECTED_EXITS env extends defaults (job-runner wait --poll=4 and rg -q=1 bucketed; exit 1 stays in exit-code)" \
  || bad "stats env SYG_SESSION_LOG_EXPECTED_EXITS: $(cat "$T/out" "$T/err")"
mkdir -p "$T/exp-xdg/seyag"
printf 'syg_session_log_expected_exits = "job-runner wait --poll=4, rg -q=1"\n' > "$T/exp-xdg/seyag/config.toml"
env -u SYG_CONFIG -u SYG_SESSION_LOG_EXPECTED_EXITS XDG_CONFIG_HOME="$T/exp-xdg" CLAUDE_PROJECTS_DIR="$EXP" "$SL" stats --since 2026-10-01 --until 2026-10-01 --json > "$T/out" 2> "$T/err"; rc=$?; cat "$T/out" "$T/err" >> "$ALL"
[ $rc = 0 ] \
  && [ "$(jq '[g["anthropic:claude-opus-5-5"][k] for k in ("tool_errors","expected_nonzero")]')" = "[12, 11]" ] \
  && [ "$(jq 'g["anthropic:claude-opus-5-5"]["expected_nonzero_classes"].get("job-runner wait --poll=4")')" = 1 ] \
  && [ "$(jq 'g["anthropic:claude-opus-5-5"]["expected_nonzero_classes"].get("rg -q=1")')" = 1 ] \
  && [ ! -s "$T/err" ] \
  && ok "SYG_SESSION_LOG_EXPECTED_EXITS works from user config.toml" \
  || bad "stats config.toml SYG_SESSION_LOG_EXPECTED_EXITS: rc=$rc $(cat "$T/out" "$T/err")"
CLAUDE_PROJECTS_DIR="$EXP" SYG_SESSION_LOG_EXPECTED_EXITS=off run stats --since 2026-10-01 --until 2026-10-01 --json \
  && [ "$(jq '[g["anthropic:claude-opus-5-5"][k] for k in ("tool_errors","expected_nonzero")]')" = "[23, 0]" ] \
  && [ "$(jq 'g["anthropic:claude-opus-5-5"]["error_classes"]')" = "{'exit-code': 23}" ] \
  && [ "$(jq 'g["anthropic:claude-opus-5-5"]["expected_nonzero_classes"]')" = "{}" ] \
  && ok "SYG_SESSION_LOG_EXPECTED_EXITS=off disables expected non-zero bucketing" \
  || bad "stats SYG_SESSION_LOG_EXPECTED_EXITS=off: $(cat "$T/out" "$T/err")"
CLAUDE_PROJECTS_DIR="$EXP" SYG_SESSION_LOG_EXPECTED_EXITS="bogus, job-runner wait=999, rg -q=1" run stats --since 2026-10-01 --until 2026-10-01 --json \
  && [ "$(jq '[g["anthropic:claude-opus-5-5"][k] for k in ("tool_errors","expected_nonzero")]')" = "[13, 10]" ] \
  && [ "$(jq 'g["anthropic:claude-opus-5-5"]["expected_nonzero_classes"].get("rg -q=1")')" = 1 ] \
  && [ "$(grep -c 'SYG_SESSION_LOG_EXPECTED_EXITS' "$T/err")" = 2 ] \
  && grep -q "bogus" "$T/err" && grep -q "job-runner wait=999" "$T/err" \
  && ok "malformed SYG_SESSION_LOG_EXPECTED_EXITS entries warn once per invocation and valid entries still apply" \
  || bad "stats malformed SYG_SESSION_LOG_EXPECTED_EXITS: $(cat "$T/out" "$T/err")"
srun stats --since 2026-09-01 --until 2026-09-02; [ $rc = 1 ] && [ "$(tail -1 "$T/out")" = "0 groups, 0 transcripts" ] && ok "an empty window exits 1 with 0 groups, 0 transcripts" || bad "empty window rc=$rc: $(cat "$T/out")"
srun list --since 2026-10-01 --until 2026-10-01 --paths-to "$T/paths.txt" --no-archive && [ "$(tail -1 "$T/out")" = "paths: 2 written to $T/paths.txt" ] && [ "$(cat "$T/paths.txt")" = "$(printf '%s\n%s' "$SDIR/$S_ID.jsonl" "$SDIR/$S2_ID.jsonl")" ] \
  && grep -q "^2 transcripts" "$T/out" && ok "list --paths-to writes the full paths, and prints the paths: line after the summary" || bad "paths-to: $(cat "$T/out" "$T/paths.txt")"
run list --paths-to "$T/paths2.txt" && n=$(grep -o "^[0-9]* transcripts" "$T/out" | cut -d' ' -f1) && [ "$(wc -l < "$T/paths2.txt")" = "$n" ] && [ "$n" -ge 1 ] \
  && [ "$(grep -c 'archive' "$T/paths2.txt")" = 0 ] && ok "paths count matches the summary's transcript count (archive rows excluded)" || bad "paths count: $n / $(wc -l < "$T/paths2.txt")"
run list --paths-to "$T/no-such-dir/p.txt"; [ $rc = 2 ] && [ "$(grep -c '^session-log: cannot write ' "$T/err")" = 1 ] && ! grep -q Traceback "$T/err" && ok "an unwritable --paths-to exits 2 with a one-line message, no traceback" || bad "unwritable paths-to rc=$rc: $(cat "$T/err")"
grep -q -e "$S_ID" -e "$S2_ID" -e "$EXP_ID" -e "$EXP2_ID" -e "msg_o1" -e "deadbeef-" "$ALL" && bad "stats leaked a full id, a message id or a partial uuid: $(grep -m1 -e "$S_ID" -e "$S2_ID" -e "$EXP_ID" -e "$EXP2_ID" -e msg_o1 -e deadbeef- "$ALL")" || ok "no full transcript id, message id or uuid fragment past id8 in any stats output"
grep -q "deadbeef…" "$ALL" && ok "(leak check positive control: the masked uuid does appear)" || bad "masked-uuid positive control"

# 5d. ledger --extract-due
run ledger && cp "$T/out" "$T/ledger.before" || bad "ledger baseline before extract-due"
run ledger --extract-due && [ "$(cat "$T/out")" = "# extract-due  window 30d (default)" ] \
  && ok "extract-due: default 30d window, fresh mtimes exit 0 with header only" || bad "extract-due fresh: rc=$rc $(cat "$T/out")"
touch -d "-25 days" "$BETA/$C_ID.jsonl" "$BETA/$D_ID.jsonl"
run ledger --extract-due; [ $rc = 1 ] \
  && grep -q "^Projects-beta  cccccccc  25d  due-in 5d  owner  missing$" "$T/out" \
  && grep -q "^Projects-beta  cccccccc  25d  due-in 5d  agent  missing$" "$T/out" \
  && [ "$(wc -l < "$T/out")" = 3 ] \
  && ! grep -q -e procedure -e claude.ai -e eeeeeeee -e "beta project turn" "$T/out" \
  && ok "extract-due: transcript at age >= window-7 with no extract exits 1 with owner+agent missing rows only" \
  || bad "extract-due missing: rc=$rc $(cat "$T/out")"
touch -d "-10 days" "$BETA/$C_ID.jsonl"
run ledger --extract-due && [ "$(wc -l < "$T/out")" = 1 ] \
  && ok "extract-due purpose canary: same transcript mutated to age < window-7 exits 0 printing no rows" \
  || bad "extract-due <window-7: rc=$rc $(cat "$T/out")"
run ledger --extract-due --within 20; [ $rc = 1 ] \
  && grep -q "^Projects-beta  cccccccc  10d  due-in 20d  owner  missing$" "$T/out" \
  && ok "extract-due --within N widens the edge" || bad "extract-due --within: rc=$rc $(cat "$T/out")"
run ledger --extract-due --within -1; [ $rc = 2 ] && ok "extract-due --within < 0 exits 2" || bad "extract-due --within -1: rc=$rc"
touch -d "-25 days" "$BETA/$C_ID.jsonl"
mkdir -p "$T/.claude" && printf '{"cleanupPeriodDays": 45}\n' > "$T/.claude/settings.json"
run ledger --extract-due && [ "$(cat "$T/out")" = "# extract-due  window 45d (settings)" ] \
  && ok "extract-due reads cleanupPeriodDays from settings.json (25d < 45-7 exits 0)" \
  || bad "extract-due settings 25d: rc=$rc $(cat "$T/out")"
touch -d "-40 days" "$BETA/$C_ID.jsonl"
run ledger --extract-due; [ $rc = 1 ] && _pipe_out=$(head -1 "$T/out") && grep -q "window 45d (settings)" <<<"$_pipe_out" \
  && grep -q "^Projects-beta  cccccccc  40d  due-in 5d  owner  missing$" "$T/out" \
  && ok "extract-due with settings window 45d prints row at 40d" || bad "extract-due settings 40d: rc=$rc $(cat "$T/out")"
mkdir -p "$T/cfg" && printf '{"cleanupPeriodDays": 50}\n' > "$T/cfg/settings.json"
CLAUDE_CONFIG_DIR="$T/cfg" run ledger --extract-due && [ "$(cat "$T/out")" = "# extract-due  window 50d (settings)" ] \
  && ok "extract-due honors CLAUDE_CONFIG_DIR over HOME/.claude (40d < 50-7 exits 0)" \
  || bad "extract-due CLAUDE_CONFIG_DIR: rc=$rc $(cat "$T/out")"
touch -d "-25 days" "$BETA/$C_ID.jsonl"
for bad_days in true false 0 -5; do
  printf '{"cleanupPeriodDays": %s}\n' "$bad_days" > "$T/.claude/settings.json"
  run ledger --extract-due; [ $rc = 1 ] && [ "$(head -1 "$T/out")" = "# extract-due  window 30d (default)" ] \
    && ok "extract-due cleanupPeriodDays=$bad_days falls back to window 30d (default)" \
    || bad "extract-due cleanupPeriodDays=$bad_days: rc=$rc $(cat "$T/out")"
done
rm -f "$T/.claude/settings.json"
mkdir -p "$BETA/mined-corpus/corpus"
printf '=== 2026-09-24T06:00:00Z ===\nowner turn\n' > "$BETA/mined-corpus/corpus/$C_ID.txt"
printf '=== 2026-09-22T06:01:00Z [agent] ===\nold reply\n' > "$BETA/mined-corpus/corpus/$C_ID.agent.txt"
run ledger --extract-due; [ $rc = 1 ] \
  && [ "$(sed -n 2p "$T/out")" = "Projects-beta  cccccccc  25d  due-in 5d  agent  stale by 2d" ] \
  && [ "$(wc -l < "$T/out")" = 2 ] \
  && ok "extract-due hides fresh owner (<1h gap) and reports stale agent (stale by 2d)" \
  || bad "extract-due stale: rc=$rc $(cat "$T/out")"
printf '=== 2026-09-24T01:01:00Z [agent] ===\nfive hours old\n' > "$BETA/mined-corpus/corpus/$C_ID.agent.txt"
run ledger --extract-due; [ $rc = 1 ] \
  && [ "$(sed -n 2p "$T/out")" = "Projects-beta  cccccccc  25d  due-in 5d  agent  stale by 5h" ] \
  && [ "$(wc -l < "$T/out")" = 2 ] \
  && ok "extract-due reports hours when gap is in [1h, 24h) (stale by 5h)" \
  || bad "extract-due stale hours: rc=$rc $(cat "$T/out")"
printf '=== 2026-09-24T06:01:00Z [agent] ===\nfresh reply\n' > "$BETA/mined-corpus/corpus/$C_ID.agent.txt"
run ledger --extract-due && [ "$(wc -l < "$T/out")" = 1 ] \
  && ok "extract-due exits 0 when both extracts are fresh" || bad "extract-due both fresh: rc=$rc $(cat "$T/out")"
touch -d "-26 days" "$ALPHA/$B_ID.jsonl" && rm -f "$BETA/mined-corpus/corpus/$C_ID.agent.txt"
run ledger --extract-due; [ $rc = 1 ] \
  && [ "$(sed -n 2p "$T/out")" = "Projects-alpha  aaaaaaaa  26d  due-in 4d  owner  missing" ] \
  && [ "$(sed -n 3p "$T/out")" = "Projects-alpha  aaaaaaaa  26d  due-in 4d  agent  missing" ] \
  && [ "$(sed -n 4p "$T/out")" = "Projects-beta  cccccccc  25d  due-in 5d  agent  missing" ] \
  && ok "extract-due groups rows by slug" || bad "extract-due slug order: $(cat "$T/out")"
run ledger --extract-due --lens owner; [ $rc = 1 ] && [ "$(wc -l < "$T/out")" = 2 ] && grep -q "owner  missing$" "$T/out" && ! grep -q "  agent  " "$T/out" \
  && ok "extract-due --lens owner filters to owner" || bad "extract-due --lens: $(cat "$T/out")"
run ledger --extract-due --since 1d; [ $rc = 2 ] && grep -q "does not combine with --since/--until" "$T/err" \
  && ok "extract-due --since exits 2" || bad "extract-due --since: rc=$rc $(cat "$T/err")"
run ledger --extract-due --until 2026-09-25; [ $rc = 2 ] && grep -q "does not combine with --since/--until" "$T/err" \
  && ok "extract-due --until exits 2" || bad "extract-due --until: rc=$rc $(cat "$T/err")"
run ledger --extract-due --unmined; [ $rc = 2 ] && grep -q "does not combine with --unmined" "$T/err" \
  && ok "extract-due --unmined exits 2" || bad "extract-due --unmined: rc=$rc $(cat "$T/err")"
run ledger --within 5; [ $rc = 2 ] && grep -q -- "--within requires --extract-due" "$T/err" \
  && ok "ledger --within without --extract-due exits 2" || bad "ledger --within: rc=$rc $(cat "$T/err")"
run ledger --extract-due --lens procedure; [ $rc = 2 ] && grep -q "supports lenses: owner, agent" "$T/err" \
  && ok "extract-due --lens procedure exits 2" || bad "extract-due --lens procedure: rc=$rc $(cat "$T/err")"
printf '{"type":"assistant","timestamp":"2026-09-24T06:00:00Z","message":{"content":[{"type":"text","text":"reply only"}]}}\n' > "$BETA/$UNKNOWN.jsonl"
touch -d "-25 days" "$BETA/$UNKNOWN.jsonl"
run ledger --extract-due --project beta; [ $rc = 1 ] \
  && grep -q "^Projects-beta  ffffffff  25d  due-in 5d  agent  missing$" "$T/out" \
  && ! grep -q "ffffffff.*owner" "$T/out" \
  && ok "extract-due skips owner lens when transcript holds only assistant entries" \
  || bad "extract-due assistant-only: $(cat "$T/out")"
cat > "$BETA/$UNKNOWN.jsonl" <<'EOF'
{"type":"user","timestamp":"2026-09-24T01:00:00Z","message":{"content":"last real prompt"}}
{"type":"assistant","timestamp":"2026-09-24T01:01:00Z","message":{"content":[{"type":"tool_use","id":"tu_1","name":"Bash","input":{"command":"ls"}}]}}
{"type":"user","timestamp":"2026-09-24T06:00:00Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_1","content":"file.txt"}]}}
{"type":"assistant","timestamp":"2026-09-24T06:01:00Z","message":{"content":[{"type":"text","text":"agent reply after tool result"}]}}
EOF
touch -d "-25 days" "$BETA/$UNKNOWN.jsonl"
printf '=== 2026-09-24T01:00:00Z ===\nlast real prompt\n' > "$BETA/mined-corpus/corpus/$UNKNOWN.txt"
printf '=== 2026-09-24T01:01:00Z [agent] ===\nearly reply\n' > "$BETA/mined-corpus/corpus/$UNKNOWN.agent.txt"
run ledger --extract-due --project beta; [ $rc = 1 ] \
  && grep -q "^Projects-beta  ffffffff  25d  due-in 5d  agent  stale by 5h$" "$T/out" \
  && ! grep -q "ffffffff.*owner" "$T/out" \
  && ok "extract-due: trailing tool_result user entry does not make owner stale; agent evaluated per its own predicate" \
  || bad "extract-due tool_result tail: $(cat "$T/out")"
printf '{"type":"assistant","timestamp":"2026-09-24T09:00:00Z","message":{"content":[{"type":"tool_use","id":"tu_2","name":"Bash","input":{"command":"true"}}]}}\n' >> "$BETA/$UNKNOWN.jsonl"
touch -d "-25 days" "$BETA/$UNKNOWN.jsonl"
printf '=== 2026-09-24T01:01:00Z [agent] ===\nearly reply\n--- 2026-09-24T09:00:00Z tool Bash: true\n' > "$BETA/mined-corpus/corpus/$UNKNOWN.agent.txt"
run ledger --extract-due --project beta; [ $rc = 1 ] \
  && ! grep -q "ffffffff" "$T/out" \
  && ok "extract-due: tool_use-only assistant tail with --- <ts> stub after last === keeps agent fresh" \
  || bad "extract-due tool_use stub tail: $(cat "$T/out")"
printf 'stray text with no header lines\n' > "$BETA/mined-corpus/corpus/$UNKNOWN.agent.txt"
run ledger --extract-due --project beta; [ $rc = 1 ] \
  && grep -q "^Projects-beta  ffffffff  25d  due-in 5d  agent  missing$" "$T/out" \
  && ! grep -q "ffffffff.*owner" "$T/out" \
  && ok "extract-due: extract file with no === or --- headers is still missing" \
  || bad "extract-due headerless extract: $(cat "$T/out")"
rm -f "$BETA/$UNKNOWN.jsonl" "$BETA/mined-corpus/corpus/$UNKNOWN.txt" "$BETA/mined-corpus/corpus/$UNKNOWN.agent.txt"
# TASK-481: a sweep keeps extracts in a corpus root, deeper than the project's own folder. Transcript $C_ID (beta) is
# 25 days old, its own owner extract is fresh, its own agent extract is absent, its last event is about 06:01Z.
SW="$T/.claude/mined-corpus/sweep-a/extracts/beta"; mkdir -p "$SW"
printf '=== 2026-09-24T06:01:00Z [agent] ===\nsweep reply\n' > "$SW/$C_ID.agent.txt"
xrun -- ledger --extract-due --project beta; [ $rc = 0 ] && [ "$(cat "$T/out")" = "# extract-due  window 30d (default)" ] \
  && ok "extract-due counts a fresh extract in a sweep folder under the config dir's mined-corpus" || bad "extract-due sweep fresh: rc=$rc $(cat "$T/out")"
run ledger --extract-due --project beta; [ $rc = 1 ] && grep -q "^Projects-beta  cccccccc  25d  due-in 5d  agent  missing$" "$T/out" \
  && ok "extract-due with SYG_SESSION_LOG_CORPUS=off reads only the project's own corpus folder" || bad "extract-due corpus off: rc=$rc $(cat "$T/out")"
printf '=== 2026-09-24T01:01:00Z [agent] ===\nfive hours old\n' > "$BETA/mined-corpus/corpus/$C_ID.agent.txt"
xrun -- ledger --extract-due --project beta; [ $rc = 0 ] && [ "$(cat "$T/out")" = "# extract-due  window 30d (default)" ] \
  && ok "extract-due judges by the newest extract when the project's own copy is stale" || bad "extract-due newest: rc=$rc $(cat "$T/out")"
rm -f "$BETA/mined-corpus/corpus/$C_ID.agent.txt"
printf '=== 2026-09-24T01:01:00Z [agent] ===\nstale sweep reply\n' > "$SW/$C_ID.agent.txt"
xrun -- ledger --extract-due --project beta; [ $rc = 1 ] && [ "$(sed -n 2p "$T/out")" = "Projects-beta  cccccccc  25d  due-in 5d  agent  stale by 5h" ] \
  && [ "$(wc -l < "$T/out")" = 2 ] && ok "extract-due reports a stale sweep-folder extract as stale, not missing" \
  || bad "extract-due sweep stale: rc=$rc $(cat "$T/out")"
rm -f "$SW/$C_ID.agent.txt"; EL="$T/elsewhere/s1"; mkdir -p "$EL"
printf '=== 2026-09-24T06:01:00Z [agent] ===\nelsewhere reply\n' > "$EL/$C_ID.agent.txt"
xrun SYG_SESSION_LOG_CORPUS="$T/elsewhere" -- ledger --extract-due --project beta; [ $rc = 0 ] && [ "$(cat "$T/out")" = "# extract-due  window 30d (default)" ] \
  && ok "extract-due looks in the roots SYG_SESSION_LOG_CORPUS names" || bad "extract-due named root: rc=$rc $(cat "$T/out")"
rm -f "$EL/$C_ID.agent.txt" && rmdir "$EL" "$T/elsewhere" "$SW" "$T/.claude/mined-corpus/sweep-a/extracts" "$T/.claude/mined-corpus/sweep-a" "$T/.claude/mined-corpus"
# A transcript too fresh to count is not read: its second bridge id would make summarize warn, so no warning means no read.
FRESH_DIR="$T/projects/-home-deck-Projects-fresh"; FRESH_ID=dddddddd-6666-4000-8000-000000000006; mkdir -p "$FRESH_DIR"
printf '{"type":"bridge-session","sessionId":"%s","bridgeSessionId":"cse_01FRESHONE00000000000000"}\n{"type":"bridge-session","sessionId":"%s","bridgeSessionId":"cse_01FRESHTWO00000000000000"}\n{"type":"user","timestamp":"2026-09-24T04:00:00Z","message":{"content":"fresh prompt"}}\n' "$FRESH_ID" "$FRESH_ID" > "$FRESH_DIR/$FRESH_ID.jsonl"
# Positive control: the same transcript at 25 days old is read, so its warning shows; then its mtime is reset to now.
touch -d '25 days ago' "$FRESH_DIR/$FRESH_ID.jsonl"
run ledger --extract-due --project fresh; grep -q "second bridge id" "$T/err" \
  && ok "extract-due positive control: the same transcript at 25 days old prints the bridge warning on stderr" \
  || bad "extract-due positive control: rc=$rc $(cat "$T/out" "$T/err")"
touch "$FRESH_DIR/$FRESH_ID.jsonl"
run ledger --extract-due --project fresh; [ $rc = 0 ] && ! grep -q "second bridge id" "$T/err" \
  && ok "extract-due does not read a transcript that is too fresh (no bridge warning on stderr)" \
  || bad "extract-due read a fresh transcript: rc=$rc $(cat "$T/out" "$T/err")"
rm -f "$FRESH_DIR/$FRESH_ID.jsonl" && rmdir "$FRESH_DIR"
run ledger && cmp -s "$T/ledger.before" "$T/out" \
  && ok "claim canary: default ledger output is byte-identical" || bad "default ledger drifted"

# 5e. asks (own projects root and archive dir, so earlier counts stay untouched)
ASKS_DIR="$T/asks-projects"; ASKS_ARCH="$T/asks-archive"
A_ALPHA="$ASKS_DIR/-home-deck-Projects-alpha"; A_BETA="$ASKS_DIR/-home-deck-Projects-beta"
mkdir -p "$A_ALPHA/$A_ID/subagents" "$A_BETA" "$ASKS_ARCH"
AUQ1=aaaaaaaa-d001-4000-8000-000000000001
BANG1=aaaaaaaa-d002-4000-8000-000000000002
DENY1=aaaaaaaa-d003-4000-8000-000000000003
PROSE1=aaaaaaaa-d004-4000-8000-000000000004
PROSE2=cccccccc-d005-4000-8000-000000000005
PROSE3=cccccccc-d006-4000-8000-000000000006
AUQ2=aaaaaaaa-d007-4000-8000-000000000007
AUQ_B=aaaaaaaa-d00a-4000-8000-00000000000a
AUQ_ERR=aaaaaaaa-d011-4000-8000-000000000011
AUQ4=aaaaaaaa-d00b-4000-8000-00000000000b
AUQ6=aaaaaaaa-d010-4000-8000-000000000010
DENY_RL=aaaaaaaa-d021-4000-8000-000000000021
PROSE_C1=aaaaaaaa-d022-4000-8000-000000000022
PROSE_C2=aaaaaaaa-d023-4000-8000-000000000023
PAD620=$(printf 'x%.0s' $(seq 1 620))
PAD390=$(printf 'context %.0s' $(seq 1 50))
cat > "$A_ALPHA/$A_ID.jsonl" <<EOF
{"type":"bridge-session","sessionId":"$A_ID","bridgeSessionId":"$BRIDGE"}
{"type":"assistant","timestamp":"2026-09-24T04:30:00Z","uuid":"$AUQ1","message":{"content":[{"type":"thinking","thinking":"! rm -rf /tmp/scratch-thinking\nShould I delete thinking?"},{"type":"tool_use","id":"tu_auq1","name":"AskUserQuestion","input":{"questions":[{"question":"Deploy to production now?"},{"question":"Target railway service?"}]}}]}}
{"type":"user","timestamp":"2026-09-24T04:30:10Z","isMeta":true,"message":{"content":"meta entry"}}
{"type":"user","timestamp":"2026-09-24T04:30:20Z","message":{"content":"<task-notification>worker done</task-notification>"}}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T04:30:25Z","content":"<local-command-stdout>ok</local-command-stdout>"}
{"type":"user","timestamp":"2026-09-24T04:30:30Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_ok","content":"Permission denied by classifier in non-error result"},{"type":"tool_result","tool_use_id":"tu_err_non_deny","is_error":true,"content":"Exit code 1\nnormal failure"}]}}
{"type":"user","timestamp":"2026-09-24T04:31:00Z","message":{"content":"yes, deploy to api"}}
{"type":"assistant","timestamp":"2026-09-24T04:32:00Z","uuid":"$BANG1","message":{"content":[{"type":"text","text":"Run this command:\n\`! safe-worktree-clean --apply-hold plan-1\`\nShould I delete it?"}]}}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T04:32:45Z","content":"ran it, all clean"}
{"type":"user","timestamp":"2026-09-24T04:35:00Z","uuid":"$DENY1","message":{"content":[{"type":"tool_result","tool_use_id":"tu_d1","is_error":true,"content":"<system-reminder>remword</system-reminder>Permission to use Bash was denied by classifier: rm -rf /tmp/scratch/$A_ID/$BRIDGE"}]}}
{"type":"user","timestamp":"2026-09-24T04:35:30Z","uuid":"aaaaaaaa-d03b-4000-8000-00000000003b","message":{"content":[{"type":"tool_result","tool_use_id":"tu_d2","is_error":true,"content":"${PAD620}Permission denied by classifier past 600 chars"}]}}
{"type":"user","timestamp":"2026-09-24T04:36:00Z","uuid":"aaaaaaaa-d00e-4000-8000-00000000000e","message":{"content":[{"type":"tool_result","tool_use_id":"tu_av","is_error":true,"content":"Permission to use Bash was denied: classifier temporarily unavailable (rate-limited), retry"}]}}
{"type":"user","timestamp":"2026-09-24T04:36:30Z","uuid":"aaaaaaaa-d00f-4000-8000-00000000000f","message":{"content":[{"type":"tool_result","tool_use_id":"tu_ec","is_error":true,"content":"Exit code 1\noutput mentioned classifier twice but no denial here"}]}}
{"type":"user","timestamp":"2026-09-25T05:35:00Z","message":{"content":"back the next day"}}
{"type":"assistant","timestamp":"2026-09-25T05:36:00Z","uuid":"$PROSE1","message":{"content":[{"type":"text","text":"Rebase complete. Shall I force-push the branch?"}]}}
{"type":"assistant","timestamp":"2026-09-25T05:37:00Z","uuid":"aaaaaaaa-d00d-4000-8000-00000000000d","message":{"content":[{"type":"text","text":"Shall I reword the paragraph?"}]}}
{"type":"assistant","timestamp":"2026-09-25T05:38:00Z","uuid":"aaaaaaaa-d00c-4000-8000-00000000000c","message":{"content":[{"type":"tool_use","id":"tu_auq5","name":"AskUserQuestion","input":{"question":"Deploy now?"}}]}}
EOF
cat > "$A_ALPHA/$A_ID/subagents/agent-sub1.jsonl" <<EOF
{"type":"assistant","timestamp":"2026-09-24T04:40:00Z","uuid":"aaaaaaaa-d999-4000-8000-000000000999","message":{"content":[{"type":"text","text":"Can I delete the subagent worktree?"}]}}
EOF
cat > "$A_ALPHA/$B_ID.jsonl" <<EOF
{"type":"bridge-session","sessionId":"$B_ID","bridgeSessionId":"$BRIDGE"}
{"type":"assistant","timestamp":"2026-09-25T06:00:00Z","uuid":"$AUQ_B","message":{"content":[{"type":"tool_use","id":"tu_auqb","name":"AskUserQuestion","input":{"questions":[{"question":"Deploy to production now?"},{"question":"Target railway service?"}]}}]}}
{"type":"user","timestamp":"2026-09-25T06:00:40Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_auqb","content":[{"type":"text","text":"api service"}]}]}}
{"type":"user","timestamp":"2026-09-25T06:01:00Z","message":{"content":"continuing in new transcript"}}
{"type":"assistant","timestamp":"2026-09-25T06:05:00Z","uuid":"$AUQ_ERR","message":{"content":[{"type":"tool_use","id":"tu_auqe","name":"AskUserQuestion","input":{"questions":[{"question":"Proceed with the retry?"}]}}]}}
{"type":"user","timestamp":"2026-09-25T06:05:30Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_auqe","is_error":true,"content":"tool errored out"}]}}
EOF
cat > "$A_BETA/$C_ID.jsonl" <<EOF
{"type":"assistant","timestamp":"2026-09-25T07:00:00Z","uuid":"$PROSE2","message":{"content":[{"type":"text","text":"${PAD390}Can I merge the docs update?"}]}}
{"type":"user","timestamp":"2026-09-25T07:02:00Z","message":{"content":"go ahead"}}
{"type":"assistant","timestamp":"2026-09-25T07:05:00Z","uuid":"$PROSE3","message":{"content":[{"type":"text","text":"History rewritten. Ok to force-push now?"}]}}
{"type":"user","timestamp":"2026-09-25T07:05:30Z","message":{"content":"yes"}}
EOF
cat > "$A_ALPHA/aaaaaaaa-d020-4000-8000-000000000020.jsonl" <<EOF
{"type":"user","timestamp":"2026-09-25T23:00:00Z","uuid":"$DENY_RL","message":{"content":[{"type":"tool_result","tool_use_id":"tu_rl","is_error":true,"content":"Permission to use Bash was denied for: gh api /rate-limited-endpoint"}]}}
{"type":"user","timestamp":"2026-09-25T23:05:00Z","message":{"content":"go on"}}
{"type":"assistant","timestamp":"2026-09-25T23:10:00Z","uuid":"$PROSE_C1","message":{"content":[{"type":"text","text":"Shall I clean up the temp dir?"}]}}
{"type":"user","timestamp":"2026-09-25T23:15:00Z","isCompactSummary":true,"message":{"content":"Summary of the session so far for context"}}
{"type":"user","timestamp":"2026-09-25T23:16:00Z","message":{"content":"yes go ahead"}}
{"type":"assistant","timestamp":"2026-09-25T23:20:00Z","uuid":"$PROSE_C2","message":{"content":[{"type":"text","text":"Ok to force-push the fix branch?"}]}}
{"type":"user","timestamp":"2026-09-25T23:25:00Z","isCompactSummary":true,"message":{"content":"Summary after compaction, kept for the record"}}
{"type":"assistant","timestamp":"2026-09-25T23:30:00Z","uuid":"aaaaaaaa-d024-4000-8000-000000000024","message":{"content":[{"type":"text","text":"Can you confirm the plan?"}]}}
{"type":"assistant","timestamp":"2026-09-25T23:31:00Z","uuid":"aaaaaaaa-d025-4000-8000-000000000025","message":{"content":[{"type":"text","text":"Should I perform the migration?"}]}}
{"type":"assistant","timestamp":"2026-09-25T23:32:00Z","uuid":"aaaaaaaa-d026-4000-8000-000000000026","message":{"content":[{"type":"text","text":"Is this an emergency?"}]}}
{"type":"assistant","timestamp":"2026-09-25T23:33:00Z","uuid":"aaaaaaaa-d027-4000-8000-000000000027","message":{"content":[{"type":"text","text":"Want me to inform the team?"}]}}
EOF
cat > "$ASKS_ARCH/$BRIDGE.jsonl" <<EOF
{"type":"assistant","timestamp":"2026-09-24T04:32:00Z","uuid":"$BANG1","message":{"content":[{"type":"text","text":"Run this command:\n\`! safe-worktree-clean --apply-hold plan-1\`\nShould I delete it?"}]},"_session":"$BRIDGE","_title":"Archive Asks"}
{"type":"assistant","_created_at":"2026-09-25T08:00:00Z","uuid":"$AUQ2","message":{"content":[{"type":"tool_use","id":"tu_auq2","name":"AskUserQuestion","input":{"questions":[{"question":"Ship it to prod env?"}]}}]},"_session":"$BRIDGE","_title":"Archive Asks"}
{"type":"user","timestamp":"2026-09-25T08:03:00Z","uuid":"aaaaaaaa-d008-4000-8000-000000000008","message":{"content":"ship it"},"_session":"$BRIDGE","_title":"Archive Asks"}
{"type":"assistant","timestamp":"2026-09-25T10:00:00Z","uuid":"$AUQ6","message":{"content":[{"type":"tool_use","id":"tu_auq6","name":"AskUserQuestion","input":{"questions":[{"question":"Clean the scratch dir?"}]}}]},"_session":"$BRIDGE","_title":"Archive Asks"}
{"type":"user","timestamp":"2026-09-25T10:00:30Z","uuid":"aaaaaaaa-d03b-4000-8000-00000000003b","message":{"content":"done"},"_session":"$BRIDGE","_title":"Archive Asks"}
{"type":"assistant","timestamp":"2026-09-25T11:00:00Z","uuid":"$AUQ4","message":{"content":[{"type":"tool_use","id":"tu_auq4","name":"AskUserQuestion","input":{"questions":[{"question":"Deploy docs now?"}]}}]},"_session":"$BRIDGE","_title":"Archive Asks"}
{"type":"user","_created_at":"2026-09-25T11:00:30Z","message":{"content":"on it"},"_session":"$BRIDGE","_title":"Archive Asks"}
EOF
arun() { CLAUDE_PROJECTS_DIR="$ASKS_DIR" CLAUDE_SESSION_ARCHIVE="$ASKS_ARCH" run "$@"; }

arun asks && [ "$(wc -l < "$T/out")" = 15 ] && ok "asks exits 0 and emits 15 deduped rows across local + archive" || bad "asks rows: rc=$rc $(cat "$T/out" "$T/err")"
arun asks --rows && [ "$(wc -l < "$T/out")" = 15 ] && ok "asks --rows matches default row output" || bad "asks --rows: rc=$rc $(cat "$T/out")"
[ "$(sed -n 1p "$T/out")" = "$(printf 'Projects-alpha\taaaaaaaa\t2026-09-24 00:30\tauq\tprod-deploy\t60\t0\ttext\tDeploy to production now? | Target railway service?')" ] \
  && ok "asks auq row: joins questions with ' | ', classifies prod-deploy, skips non-owner entries for wait_s=60" \
  || bad "asks row 1: $(sed -n 1p "$T/out")"
[ "$(sed -n 2p "$T/out")" = "$(printf 'Projects-alpha\taaaaaaaa\t2026-09-24 00:32\tbang\tworktree-removal\t45\t0\ttext\tRun this command: `! safe-worktree-clean --apply-hold plan-1` Should I delete it?')" ] \
  && ok "asks bang row: bang takes precedence over proseask on same block, pairs with mid-turn enqueue (wait_s=45)" \
  || bad "asks row 2: $(sed -n 2p "$T/out")"
[ "$(sed -n 3p "$T/out")" = "$(printf 'Projects-alpha\taaaaaaaa\t2026-09-24 00:35\tdeny\tscratch-delete\t\t0\ttext\tPermission to use Bash was denied by classifier: rm -rf /tmp/scratch/aaaaaaaa…/cse_01AAAAAAAA…')" ] \
  && ok "asks deny row: strips reminder, masks ids, classifies scratch-delete; a deny is a block event, not a waiting ask - even followed by an owner turn it carries no wait_s and expired=0" \
  || bad "asks row 3: $(sed -n 3p "$T/out")"
[ "$(sed -n 4p "$T/out")" = "$(printf 'Projects-alpha\taaaaaaaa\t2026-09-25 01:36\tproseask\tforce-push\t\t1\ttext\tRebase complete. Shall I force-push the branch?')" ] \
  && ok "asks proseask row: unanswered in same transcript has empty wait_s and expired=1 (no cross-transcript pairing)" \
  || bad "asks row 4: $(sed -n 4p "$T/out")"
[ "$(sed -n 5p "$T/out")" = "$(printf 'Projects-alpha\taaaaaaaa\t2026-09-25 01:38\tauq\tprod-deploy\t\t1\ttext\tDeploy now?')" ] \
  && ok "asks auq row: input.question fallback (no questions list) emits one row with the question text" \
  || bad "asks row 5: $(sed -n 5p "$T/out")"
[ "$(sed -n 6p "$T/out")" = "$(printf 'Projects-alpha\taaaaaaaa\t2026-09-25 02:00\tauq\tprod-deploy\t40\t0\ttext\tDeploy to production now? | Target railway service?')" ] \
  && ok "asks auq row: tool_result answer with the matching tool_use id resolves at the answer (wait_s=40), not the later plain owner turn (would be 60)" \
  || bad "asks row 6: $(sed -n 6p "$T/out")"
[ "$(sed -n 7p "$T/out")" = "$(printf 'Projects-alpha\taaaaaaaa\t2026-09-25 02:05\tauq\tother\t\t1\ttext\tProceed with the retry?')" ] \
  && ok "asks auq row: ERROR tool_result for the same tool_use id does not resolve - the owner never answered (empty wait_s, expired=1)" \
  || bad "asks row 7: $(sed -n 7p "$T/out")"
# Requires a C.UTF-8 locale on the host (present on glibc/Ubuntu) so ${#1}/${1:399:1} count codepoints.
if [ "$(LC_ALL=C.UTF-8 bash -c 'printf %s "${#1}"' _ 'é')" != 1 ]; then
  bad "asks row 8: C.UTF-8 locale unavailable (required for codepoint length assertions)"
else
  _r8=$(sed -n 8p "$T/out") && _r8_pre=$(printf '%s' "$_r8" | cut -f1-8) && _r8_txt=$(printf '%s' "$_r8" | cut -f9) \
    && _r8_len=$(LC_ALL=C.UTF-8 bash -c 'printf %s "${#1}"' _ "$_r8_txt") \
    && _r8_last=$(LC_ALL=C.UTF-8 bash -c 'printf %s "${1:399:1}"' _ "$_r8_txt") \
    && [ "$_r8_pre" = "$(printf 'Projects-beta\tcccccccc\t2026-09-25 03:00\tproseask\tother\t120\t0\ttext')" ] \
    && [ "$_r8_len" = 400 ] && [ "$_r8_last" = "…" ] \
    && ok "asks other category and 400-char text cut with ellipsis" \
    || bad "asks row 8: pre=$_r8_pre len=${_r8_len:-?}"
fi
[ "$(sed -n 9p "$T/out")" = "$(printf 'Projects-beta\tcccccccc\t2026-09-25 03:05\tproseask\tforce-push\t30\t0\ttext\tHistory rewritten. Ok to force-push now?')" ] \
  && ok "asks second force-push proseask row (wait_s=30)" \
  || bad "asks row 9: $(sed -n 9p "$T/out")"
[ "$(sed -n 10p "$T/out")" = "$(printf 'claude.ai\tcse_01AAAAAAAA\t2026-09-25 04:00\tauq\tprod-deploy\t\t\ttext\tShip it to prod env?')" ] \
  && ok "asks archive row: _created_at-only ask carries no real clock, is unmeasured (empty wait_s, empty expired); archive dup of a local uuid stays suppressed" \
  || bad "asks row 10: $(sed -n 10p "$T/out")"
[ "$(sed -n 11p "$T/out")" = "$(printf 'claude.ai\tcse_01AAAAAAAA\t2026-09-25 06:00\tauq\tscratch-delete\t30\t0\ttext\tClean the scratch dir?')" ] \
  && ok "asks archive row: locally-duplicated owner turn still resolves the ask (wait_s=30) while the duplicate event itself stays suppressed" \
  || bad "asks row 11: $(sed -n 11p "$T/out")"
[ "$(sed -n 12p "$T/out")" = "$(printf 'claude.ai\tcse_01AAAAAAAA\t2026-09-25 07:00\tauq\tprod-deploy\t\t\ttext\tDeploy docs now?')" ] \
  && ok "asks archive row answered by a _created_at-only owner entry: no real clock on the answer, marked unmeasured (empty wait_s, empty expired; not the clock-mixed 30)" \
  || bad "asks row 12: $(sed -n 12p "$T/out")"
[ "$(sed -n 13p "$T/out")" = "$(printf 'Projects-alpha\taaaaaaaa\t2026-09-25 19:00\tdeny\tother\t\t0\ttext\tPermission to use Bash was denied for: gh api /rate-limited-endpoint')" ] \
  && ok "asks deny row: a genuine denial whose text mentions 'rate limited' in the COMMAND still emits (the availability guard needs 'temporarily unavailable' first) and stays wait-less even with an owner turn right after" \
  || bad "asks row 13: $(sed -n 13p "$T/out")"
[ "$(sed -n 14p "$T/out")" = "$(printf 'Projects-alpha\taaaaaaaa\t2026-09-25 19:10\tproseask\tother\t360\t0\ttext\tShall I clean up the temp dir?')" ] \
  && ok "asks proseask row: an isCompactSummary user entry between ask and owner turn is not an owner turn - the wait resolves at the real turn (360), not at the summary (would be 300)" \
  || bad "asks row 14: $(sed -n 14p "$T/out")"
[ "$(sed -n 15p "$T/out")" = "$(printf 'Projects-alpha\taaaaaaaa\t2026-09-25 19:20\tproseask\tforce-push\t\t1\ttext\tOk to force-push the fix branch?')" ] \
  && ok "asks proseask row: an ask followed only by a compaction summary never resolves (empty wait_s, expired=1)" \
  || bad "asks row 15: $(sed -n 15p "$T/out")"
! grep -q -e "scratch-thinking" -e "delete thinking" -e "past 600 chars" -e "subagent worktree" -e "non-error result" "$T/out" \
  && ok "asks ignores thinking blocks, a deny sentence that does not open an error, non-error tool_result, and subagent files" \
  || bad "asks false positive: $(cat "$T/out")"
arun asks && ! grep -q "reword the paragraph" "$T/out" \
  && ok "asks proseask needs a destructive/cleanup/merge keyword: 'Shall I reword the paragraph?' is an ordinary question and emits no row" \
  || bad "asks proseask false positive: $(grep 'reword' "$T/out")"
arun asks && ! grep -q "Can you confirm the plan?" "$T/out" \
  && ok "asks proseask word boundaries: 'Can you confirm the plan?' matches no keyword ('rm' inside 'confirm' has no word boundary) and emits no row" \
  || bad "asks proseask false positive: $(grep 'confirm the plan' "$T/out")"
arun asks && ! grep -q "Should I perform the migration?" "$T/out" \
  && ok "asks proseask word boundaries: 'Should I perform the migration?' matches no keyword ('rm' inside 'perform') and emits no row" \
  || bad "asks proseask false positive: $(grep 'perform the migration' "$T/out")"
arun asks && ! grep -q "Is this an emergency?" "$T/out" \
  && ok "asks proseask word boundaries: 'Is this an emergency?' matches no keyword ('merge' inside 'emergency') and emits no row" \
  || bad "asks proseask false positive: $(grep 'emergency' "$T/out")"
arun asks && ! grep -q "Want me to inform the team?" "$T/out" \
  && ok "asks proseask word boundaries: 'Want me to inform the team?' matches no keyword ('rm' inside 'inform') and emits no row" \
  || bad "asks proseask false positive: $(grep 'inform the team' "$T/out")"
arun asks && ! grep -q -e "temporarily unavailable" -e "mentioned classifier" "$T/out" \
  && ok "asks deny skips classifier-availability retry noise and bare-classifier echo text" \
  || bad "asks deny false positive: $(grep -e 'unavailable' -e 'classifier twice' "$T/out")"

arun asks --raw --kinds deny && grep -q "<system-reminder>remword</system-reminder>Permission" "$T/out" \
  && ok "asks --raw keeps <system-reminder> text while still masking ids" || bad "asks --raw: $(cat "$T/out")"
arun asks --no-text && [ "$(wc -l < "$T/out")" = 15 ] \
  && [ "$(sed -n 1p "$T/out")" = "$(printf 'Projects-alpha\taaaaaaaa\t2026-09-24 00:30\tauq\tprod-deploy\t60\t0\tstructural\t')" ] \
  && [ "$(cut -f8 "$T/out" | sort -u)" = "structural" ] && [ -z "$(cut -f9 "$T/out" | tr -d '\n')" ] \
  && ok "asks --no-text sets privacy=structural, empties text column, preserves categories" \
  || bad "asks --no-text: $(cat "$T/out")"
arun asks --no-archive && [ "$(wc -l < "$T/out")" = 12 ] && ! grep -q "^claude\.ai" "$T/out" \
  && ok "asks --no-archive drops archive rows" || bad "asks --no-archive: $(cat "$T/out")"
arun asks --project claude && [ "$(wc -l < "$T/out")" = 3 ] && grep -q "^claude\.ai	cse_01AAAAAAAA" "$T/out" \
  && ok "asks --project claude keeps archive rows only and still dedups against full local uuid set" \
  || bad "asks --project claude: $(cat "$T/out")"

arun asks --summary && [ "$(wc -l < "$T/out")" = 10 ] \
  && [ "$(sed -n 1p "$T/out")" = "$(printf 'kind\tcategory\tcount\tunanswered\texpired\tunmeasured\tmedian_wait\tmax_wait')" ] \
  && [ "$(sed -n 2p "$T/out")" = "$(printf 'auq\tprod-deploy\t5\t1\t1\t2\t50\t60')" ] \
  && [ "$(sed -n 3p "$T/out")" = "$(printf 'proseask\tforce-push\t3\t2\t2\t0\t30\t30')" ] \
  && [ "$(sed -n 4p "$T/out")" = "$(printf 'proseask\tother\t2\t0\t0\t0\t240\t360')" ] \
  && [ "$(sed -n 5p "$T/out")" = "$(printf 'auq\tother\t1\t1\t1\t0\t\t')" ] \
  && [ "$(sed -n 6p "$T/out")" = "$(printf 'auq\tscratch-delete\t1\t0\t0\t0\t30\t30')" ] \
  && [ "$(sed -n 7p "$T/out")" = "$(printf 'bang\tworktree-removal\t1\t0\t0\t0\t45\t45')" ] \
  && [ "$(sed -n 8p "$T/out")" = "$(printf 'deny\tother\t1\t0\t0\t0\t\t')" ] \
  && [ "$(sed -n 9p "$T/out")" = "$(printf 'deny\tscratch-delete\t1\t0\t0\t0\t\t')" ] \
  && [ "$(sed -n 10p "$T/out")" = "$(printf 'TOTAL\t\t15\t4\t4\t2\t45\t360')" ] \
  && ok "asks --summary prints sorted kind*category aggregate table plus TOTAL instead of rows; deny rows carry no wait so they sit out unanswered/expired/median/max entirely" \
  || bad "asks --summary: $(cat "$T/out")"

arun asks --summary --kinds proseask --category force-push --until 2026-09-25T02:00 \
  && [ "$(sed -n 2p "$T/out")" = "$(printf 'proseask\tforce-push\t1\t1\t1\t0\t\t')" ] \
  && [ "$(sed -n 3p "$T/out")" = "$(printf 'TOTAL\t\t1\t1\t1\t0\t\t')" ] \
  && ok "asks --summary with only unanswered rows leaves median_wait/max_wait empty" \
  || bad "asks --summary unanswered: $(cat "$T/out")"

arun asks --json && python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d["total"] == 15 and len(d["rows"]) == 15 and len(d["summary"]) == 8, d
r0, r2, r3, r9, r11 = d["rows"][0], d["rows"][2], d["rows"][3], d["rows"][9], d["rows"][11]
assert r0["kind"] == "auq" and r0["category"] == "prod-deploy" and r0["wait_s"] == 60 and r0["expired"] == 0 and r0["privacy"] == "text", r0
assert r2["kind"] == "deny" and r2["wait_s"] is None and r2["expired"] == 0, r2
assert r3["kind"] == "proseask" and r3["wait_s"] is None and r3["expired"] == 1, r3
assert r9["expired"] is None and r11["expired"] is None, (r9, r11)
assert all("_nowait" not in r and "_unmeasured" not in r and "_ts" not in r and "_uuid" not in r for r in d["rows"]), "private keys leak"
s0, s1 = d["summary"][0], d["summary"][1]
assert s0 == {"kind": "auq", "category": "prod-deploy", "count": 5, "unanswered": 1, "expired": 1, "unmeasured": 2, "median_wait": 50, "max_wait": 60}, s0
assert s1 == {"kind": "proseask", "category": "force-push", "count": 3, "unanswered": 2, "expired": 2, "unmeasured": 0, "median_wait": 30, "max_wait": 30}, s1
' < "$T/out" && ok "asks --json emits rows, summary and total with null for unknown wait_s" || bad "asks --json: $(cat "$T/out" "$T/err")"

arun asks --json --no-text --kinds proseask --category force-push --until 2026-09-25T02:00 && python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d["total"] == 1 and len(d["rows"]) == 1, d
r = d["rows"][0]
assert r["privacy"] == "structural" and r["text"] is None and r["wait_s"] is None, r
s = d["summary"][0]
assert s["median_wait"] is None and s["max_wait"] is None and s["unanswered"] == 1 and s["unmeasured"] == 0, s
' < "$T/out" && ok "asks --json --no-text sets text=null and unknown median_wait/max_wait=null" || bad "asks --json --no-text: $(cat "$T/out" "$T/err")"

arun asks --kinds auq,bang && [ "$(wc -l < "$T/out")" = 8 ] && ok "asks --kinds filters comma-separated kinds" || bad "asks --kinds: $(cat "$T/out")"
arun asks --category prod-deploy,scratch-delete && [ "$(wc -l < "$T/out")" = 7 ] && ok "asks --category filters comma-separated categories" || bad "asks --category: $(cat "$T/out")"
arun asks --max 2 && [ "$(wc -l < "$T/out")" = 2 ] && [ "$(cat "$T/err")" = "session-log: 13 more suppressed" ] \
  && ok "asks --max caps printed rows and warns 'N more suppressed' to stderr" || bad "asks --max: out=$(wc -l < "$T/out") err=$(cat "$T/err")"
arun asks --max 2 --summary && [ "$(wc -l < "$T/out")" = 10 ] && [ ! -s "$T/err" ] \
  && ok "asks --max never caps --summary and emits no suppression warning" || bad "asks --max --summary: $(cat "$T/out" "$T/err")"
arun asks --max 2 --json && python3 -c '
import json, sys
d = json.load(sys.stdin)
assert len(d["rows"]) == 2 and d["total"] == 15 and len(d["summary"]) == 8, d
' < "$T/out" && [ "$(cat "$T/err")" = "session-log: 13 more suppressed" ] \
  && ok "asks --max --json caps rows only, leaving summary and total uncapped" || bad "asks --max --json: $(cat "$T/out" "$T/err")"

arun asks --since 2026-09-26; [ $rc = 1 ] && [ ! -s "$T/out" ] && ok "asks with no matching rows exits 1" || bad "asks empty: rc=$rc $(cat "$T/out")"
arun asks --kinds bogus; [ $rc = 2 ] && grep -q "unknown kind" "$T/err" && ok "asks unknown --kinds exits 2" || bad "asks bogus kind: rc=$rc $(cat "$T/err")"
arun asks --category bogus; [ $rc = 2 ] && grep -q "unknown category" "$T/err" && ok "asks unknown --category exits 2" || bad "asks bogus category: rc=$rc $(cat "$T/err")"
arun asks --summary --json; [ $rc = 2 ] && [ ! -s "$T/out" ] && grep -q "not allowed with" "$T/err" \
  && ok "asks --summary --json conflict: the output flags are mutually exclusive, exit 2" || bad "asks mutex: rc=$rc $(cat "$T/out" "$T/err")"
arun asks --rows; [ $rc = 0 ] && ok "asks --rows alone stays valid (the explicit default form)" || bad "asks --rows alone: rc=$rc $(cat "$T/out" "$T/err")"
arun asks --max 0; [ $rc = 2 ] && grep -q -- "--max must be at least 1" "$T/err" && ok "asks --max 0 exits 2" || bad "asks --max 0: rc=$rc $(cat "$T/err")"

# 5f. asks follow-ups (TASK-32)
ASKS2_DIR="$T/asks2-projects"; ASKS2_ARCH="$T/asks2-archive"
mkdir -p \
  "$ASKS2_DIR/-home-deck-Projects-proj1" \
  "$ASKS2_DIR/-home-deck-Projects-proj2" \
  "$ASKS2_DIR/-home-deck-Projects-proj3" \
  "$ASKS2_DIR/-home-deck-Projects-proj5" \
  "$ASKS2_DIR/-home-deck-Projects-proj6" \
  "$ASKS2_DIR/-home-deck-Projects-proj7" \
  "$ASKS2_DIR/-home-deck-Projects-proj8" \
  "$ASKS2_DIR/-home-deck-Projects-proj9" \
  "$ASKS2_ARCH"
BRIDGE2_MATCH=cse_02MATCH00000000000000000
BRIDGE2_OTHER=cse_02OTHER00000000000000000
BRIDGE2_ARCH=cse_02ARCH000000000000000000
cat > "$ASKS2_DIR/-home-deck-Projects-proj1/bbbbbbbb-0001-4000-8000-000000000001.jsonl" <<'EOF'
{"type":"assistant","timestamp":"2026-09-26T04:00:00Z","message":{"content":[{"type":"tool_use","id":"tu_rej1","name":"AskUserQuestion","input":{"questions":[{"question":"Deploy service now?"}]}}]}}
{"type":"user","timestamp":"2026-09-26T04:00:30Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_rej1","is_error":true,"content":"The user doesn't want to proceed with this tool use. The tool use was rejected."}]}}
EOF
cat > "$ASKS2_DIR/-home-deck-Projects-proj2/bbbbbbbb-0002-4000-8000-000000000002.jsonl" <<'EOF'
{"type":"assistant","timestamp":"2026-09-26T05:00:00Z","message":{"content":[{"type":"tool_use","id":"tu_rej2","name":"AskUserQuestion","input":{"questions":[{"question":"Clean up old branch?"}]}}]}}
{"type":"user","timestamp":"2026-09-26T05:01:00Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_rej2","is_error":true,"content":"user rejected tool use"},{"type":"text","text":"no, keep it for now"}]}}
EOF
cat > "$ASKS2_DIR/-home-deck-Projects-proj3/bbbbbbbb-0003-4000-8000-000000000003.jsonl" <<'EOF'
{"type":"assistant","timestamp":"2026-09-26T06:00:00Z","message":{"content":[{"type":"tool_use","id":"tu_rej3","name":"AskUserQuestion","input":{"questions":[{"question":"Proceed with step 1?"}]}}]}}
{"type":"user","timestamp":"2026-09-26T06:00:20Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_rej3","is_error":true,"content":"The user doesn't want to proceed"},{"type":"tool_result","tool_use_id":"tu_other_bash","is_error":true,"content":"Permission to use Bash was denied by classifier: rm -rf /tmp/scratch"}]}}
EOF
cat > "$ASKS2_ARCH/$BRIDGE2_ARCH.jsonl" <<EOF
{"type":"assistant","timestamp":"2026-09-26T07:00:00Z","message":{"content":[{"type":"tool_use","id":"tu_arch_cm1","name":"AskUserQuestion","input":{"questions":[{"question":"Deploy docs to prod?"}]}}]},"_session":"$BRIDGE2_ARCH","_title":"Clockless Answer"}
{"type":"user","_created_at":"2026-09-26T07:00:30Z","message":{"content":"yes go ahead"},"_session":"$BRIDGE2_ARCH","_title":"Clockless Answer"}
{"type":"user","timestamp":"2026-09-26T07:05:00Z","message":{"content":"later real-clock turn"},"_session":"$BRIDGE2_ARCH","_title":"Clockless Answer"}
{"type":"assistant","timestamp":"2026-09-26T07:10:00Z","message":{"content":[{"type":"tool_use","id":"tu_arch_cm2","name":"AskUserQuestion","input":{"questions":[{"question":"Deploy archive hotfix?"}]}}]},"_session":"$BRIDGE2_ARCH","_title":"Clockless Answer"}
{"type":"user","_created_at":"2026-09-26T07:10:20Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_arch_cm2","content":"ship it"}]},"_session":"$BRIDGE2_ARCH","_title":"Clockless Answer"}
{"type":"user","timestamp":"2026-09-26T07:15:00Z","message":{"content":"second real-clock turn"},"_session":"$BRIDGE2_ARCH","_title":"Clockless Answer"}
EOF
cat > "$ASKS2_DIR/-home-deck-Projects-proj5/bbbbbbbb-0005-4000-8000-000000000005.jsonl" <<'EOF'
{"type":"user","timestamp":"2026-09-26T08:00:00Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_hb1","is_error":true,"content":"PreToolUse:Bash hook error: [guard.sh]: refusing deploy to prod env"}]}}
EOF
cat > "$ASKS2_DIR/-home-deck-Projects-proj6/bbbbbbbb-0006-4000-8000-000000000006.jsonl" <<'EOF'
{"type":"assistant","timestamp":"2026-09-26T09:00:00Z","message":{"content":[{"type":"text","text":"Should I clean up the file that was blocked by pre-tool hook?"}]}}
EOF
cat > "$ASKS2_DIR/-home-deck-Projects-proj7/bbbbbbbb-0007-4000-8000-000000000007.jsonl" <<EOF
{"type":"user","timestamp":"2026-09-26T10:00:00Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_d600","is_error":true,"content":"Permission to use Bash was denied by classifier: ${PAD620} deploy to production"}]}}
EOF
cat > "$ASKS2_DIR/-home-deck-Projects-proj8/bbbbbbbb-0008-4000-8000-000000000008.jsonl" <<EOF
{"type":"bridge-session","sessionId":"bbbbbbbb-0008-4000-8000-000000000008","bridgeSessionId":"$BRIDGE2_MATCH"}
{"type":"assistant","timestamp":"2026-09-26T11:00:00Z","message":{"content":[{"type":"tool_use","id":"tu_m8","name":"AskUserQuestion","input":{"question":"Deploy matched app?"}}]}}
EOF
cat > "$ASKS2_DIR/-home-deck-Projects-proj8/bbbbbbbb-0009-4000-8000-000000000009.jsonl" <<EOF
{"type":"bridge-session","sessionId":"bbbbbbbb-0009-4000-8000-000000000009","bridgeSessionId":"$BRIDGE2_OTHER"}
{not json at all
{"type":"assistant","timestamp":"2026-09-26T11:05:00Z","message":{"content":[{"type":"tool_use","id":"tu_o8","name":"AskUserQuestion","input":{"question":"Deploy other app?"}}]}}
EOF
cat > "$ASKS2_DIR/-home-deck-Projects-proj9/bbbbbbbb-0010-4000-8000-000000000010.jsonl" <<'EOF'
{"type":"user","timestamp":"2026-09-26T12:00:00Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_hb_cls","is_error":true,"content":"Permission to use Bash was denied by classifier: blocked by firewall. Now run rm -rf /tmp/scratch --hook"}]}}
{"type":"user","timestamp":"2026-09-26T12:01:00Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_hb_err","is_error":true,"content":"error: blocked by upstream. Failed while testing my hook"}]}}
EOF
mkdir -p "$ASKS2_DIR/-home-deck-Projects-proj10"
cat > "$ASKS2_DIR/-home-deck-Projects-proj10/bbbbbbbb-0011-4000-8000-000000000011.jsonl" <<'EOF'
{"type":"user","timestamp":"2026-09-27T08:00:00Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_hb_other","is_error":true,"content":"blocked by pre-tool-use hook: refusing the push"}]}}
EOF
arun2() { CLAUDE_PROJECTS_DIR="$ASKS2_DIR" CLAUDE_SESSION_ARCHIVE="$ASKS2_ARCH" run "$@"; }

arun2 asks --project proj1 && [ "$(wc -l < "$T/out")" = 1 ] \
  && [ "$(sed -n 1p "$T/out")" = "$(printf 'Projects-proj1\tbbbbbbbb\t2026-09-26 00:00\tauq\tprod-deploy\t\t1\ttext\tDeploy service now?')" ] \
  && ok "asks rejected auq does not emit duplicate deny row" \
  || bad "asks rejected auq: $(cat "$T/out" "$T/err")"

arun2 asks --project proj2 && [ "$(wc -l < "$T/out")" = 1 ] \
  && [ "$(sed -n 1p "$T/out")" = "$(printf 'Projects-proj2\tbbbbbbbb\t2026-09-26 01:00\tauq\tother\t60\t0\ttext\tClean up old branch?')" ] \
  && ok "asks rejected auq with owner text does not emit duplicate deny and resolves wait" \
  || bad "asks rejected auq with text: $(cat "$T/out" "$T/err")"

arun2 asks --project proj3 && [ "$(wc -l < "$T/out")" = 2 ] \
  && [ "$(sed -n 1p "$T/out")" = "$(printf 'Projects-proj3\tbbbbbbbb\t2026-09-26 02:00\tauq\tother\t\t1\ttext\tProceed with step 1?')" ] \
  && [ "$(sed -n 2p "$T/out")" = "$(printf 'Projects-proj3\tbbbbbbbb\t2026-09-26 02:00\tdeny\tscratch-delete\t\t0\ttext\tPermission to use Bash was denied by classifier: rm -rf /tmp/scratch')" ] \
  && ok "asks rejected auq skips only its own tool_use_id while sibling deny still emits" \
  || bad "asks sibling deny: $(cat "$T/out" "$T/err")"

arun2 asks --project claude && [ "$(wc -l < "$T/out")" = 2 ] \
  && [ "$(sed -n 1p "$T/out")" = "$(printf 'claude.ai\tcse_02ARCH0000\t2026-09-26 03:00\tauq\tprod-deploy\t\t\ttext\tDeploy docs to prod?')" ] \
  && [ "$(sed -n 2p "$T/out")" = "$(printf 'claude.ai\tcse_02ARCH0000\t2026-09-26 03:10\tauq\tprod-deploy\t\t\ttext\tDeploy archive hotfix?')" ] \
  && arun2 asks --project claude --summary \
  && [ "$(sed -n 2p "$T/out")" = "$(printf 'auq\tprod-deploy\t2\t0\t0\t2\t\t')" ] \
  && ok "asks clockless answer marks ask unmeasured and does not pair with later real-clock turn" \
  || bad "asks clockless answer: $(cat "$T/out" "$T/err")"

arun2 asks --project proj5; [ "$rc" = 1 ] && [ ! -s "$T/out" ] \
  && ok "asks prints no row for a hook block (hook blocks are not asks)" \
  || bad "asks hook block: rc=$rc $(cat "$T/out" "$T/err")"

arun2 asks --category hook-block; [ "$rc" = 2 ] && [ ! -s "$T/out" ] && grep -q "unknown category 'hook-block'" "$T/err" \
  && ok "asks --category hook-block is an unknown category, exit 2" \
  || bad "asks --category hook-block: rc=$rc $(cat "$T/out" "$T/err")"

arun2 stats --since 2026-09-26 --until 2026-09-26 --json && python3 -I -B -c '
import json, sys
d = json.load(sys.stdin)
blocks = sum(g["error_classes"].get("hook:guard", 0) for g in d["groups"])
assert blocks == 1 and d["retries"]["guard"]["blocks"] == 1, d
' < "$T/out" \
  && ok "stats counts the proj5 hook block once under hook:guard (the .sh is stripped)" \
  || bad "stats hook block: rc=$rc $(cat "$T/out" "$T/err")"

arun2 asks --project proj6 && [ "$(wc -l < "$T/out")" = 1 ] \
  && [ "$(sed -n 1p "$T/out")" = "$(printf 'Projects-proj6\tbbbbbbbb\t2026-09-26 05:00\tproseask\tother\t\t1\ttext\tShould I clean up the file that was blocked by pre-tool hook?')" ] \
  && ok "asks non-deny mentioning blocked by hook stays proseask and other" \
  || bad "asks non-deny hook wording: $(cat "$T/out" "$T/err")"

arun2 asks --project proj7 && [ "$(wc -l < "$T/out")" = 1 ] \
  && [ "$(cut -f4,5 "$T/out")" = "$(printf 'deny\tother')" ] \
  && ok "asks deny classifies on first 600 chars only, ignoring keywords past 600" \
  || bad "asks deny 600 cap: $(cat "$T/out" "$T/err")"

arun2 asks --app cse_02MATCH --no-archive && [ "$(wc -l < "$T/out")" = 1 ] \
  && [ ! -s "$T/err" ] \
  && grep -q "Deploy matched app?" "$T/out" \
  && ok "asks --app skips non-matching local transcript without decoding malformed JSON" \
  || bad "asks --app prefilter: rc=$rc out=$(cat "$T/out") err=$(cat "$T/err")"

arun2 asks --project proj9 && [ "$(wc -l < "$T/out")" = 1 ] \
  && [ "$(cut -f4,5 "$T/out")" = "$(printf 'deny\tscratch-delete')" ] \
  && ok "asks classifier denial with a distant hook word stays scratch-delete and ignores non-denial tool error" \
  || bad "asks classifier denial with distant hook word: rc=$rc $(cat "$T/out" "$T/err")"

arun2 asks --project proj10; ask10_rc=$rc; ask10_out=$(cat "$T/out")
arun2 stats --since 2026-09-27 --until 2026-09-27 --json; st10_rc=$rc
if [ "$ask10_rc" = 1 ] && [ -z "$ask10_out" ] && [ "$st10_rc" = 0 ] && python3 -I -B -c '
import json, sys
d = json.load(sys.stdin)
ec = {}
for g in d["groups"]:
    for k, v in g["error_classes"].items():
        ec[k] = ec.get(k, 0) + v
assert ec.get("other") == 1, ec
assert not any(k.startswith("hook:") for k in ec), ec
' < "$T/out"; then
  ok 'a "blocked by ... hook" error outside the hook-error form is no ask, and stats counts it as other'
else bad "blocked-by-hook other: asks rc=$ask10_rc out=[$ask10_out] stats rc=$st10_rc $(cat "$T/out" "$T/err")"; fi

# 5g. every harness wording of a refusal is one deny row; asks and stats agree on classifier denials.
# Own root: the proj1 substring filter and the unscoped asks --json above would see a shared proj11.
DEN_DIR="$T/denials-projects"; DEN_ARCH="$T/denials-archive"
mkdir -p "$DEN_DIR/-home-deck-Projects-proj11" "$DEN_ARCH"
cat > "$DEN_DIR/-home-deck-Projects-proj11/bbbbbbbb-0012-4000-8000-000000000012.jsonl" <<'EOF'
{"type":"assistant","timestamp":"2026-09-28T10:00:00Z","requestId":"rq1","message":{"id":"msg_den1","model":"claude-opus-5-5","usage":{"input_tokens":10,"cache_creation_input_tokens":20,"cache_read_input_tokens":30,"output_tokens":5},"content":[{"type":"tool_use","id":"tu_d1","name":"Bash","input":{"command":"x"}},{"type":"tool_use","id":"tu_d2","name":"Bash","input":{"command":"x"}},{"type":"tool_use","id":"tu_d3","name":"Read","input":{"file_path":"/srv/example/notes.txt"}},{"type":"tool_use","id":"tu_d4","name":"Bash","input":{"command":"x"}},{"type":"tool_use","id":"tu_d5","name":"Read","input":{"file_path":"/srv/example/a.txt"}},{"type":"tool_use","id":"tu_d6","name":"Bash","input":{"command":"x"}},{"type":"tool_use","id":"tu_d7","name":"Bash","input":{"command":"x"}}]}}
{"type":"user","timestamp":"2026-09-28T10:01:00Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_d1","is_error":true,"content":"Permission for this action was denied by the Claude Code auto mode classifier. Reason: No reason provided."}]}}
{"type":"user","timestamp":"2026-09-28T10:01:01Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_d2","is_error":true,"content":"Permission for this command was denied by a built-in Claude Code safety check, not by the user."}]}}
{"type":"user","timestamp":"2026-09-28T10:01:02Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_d3","is_error":true,"content":"Permission to read /srv/example/notes.txt has been denied."}]}}
{"type":"user","timestamp":"2026-09-28T10:01:03Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_d4","is_error":true,"content":"The server-side auto mode classifier gave no verdict for Bash: another call in this response was changed."}]}}
{"type":"user","timestamp":"2026-09-28T10:01:04Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_d5","is_error":true,"content":"Claude requested permissions to read from /srv/example/a.txt, but you haven't granted it yet."}]}}
{"type":"user","timestamp":"2026-09-28T10:01:05Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_d6","is_error":true,"content":"Exit code 1\nPermission for this action was denied by the Claude Code auto mode classifier. Reason: [Quoted]"}]}}
{"type":"user","timestamp":"2026-09-28T10:01:06Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_d7","is_error":true,"content":"Permission for this action was denied by the Claude Code auto mode classifier. Reason: the classifier was temporarily unavailable earlier."}]}}
EOF
denrun() { CLAUDE_PROJECTS_DIR="$DEN_DIR" CLAUDE_SESSION_ARCHIVE="$DEN_ARCH" run "$@"; }
denrun asks --project proj11 --kinds deny; den_rc=$rc; cp "$T/out" "$T/den_asks"
if [ "$den_rc" = 0 ] && [ "$(wc -l < "$T/den_asks")" = 4 ] && python3 -I -B -c '
import sys
rows = open(sys.argv[1], encoding="utf-8").read().splitlines()
for needle in ("Permission for this action was denied by the Claude Code auto mode classifier. Reason: No reason provided.",
               "Permission for this command was denied by a built-in Claude Code safety check",
               "Permission to read /srv/example/notes.txt has been denied.",
               "Reason: the classifier was temporarily unavailable earlier."):
    assert sum(needle in r for r in rows) == 1, (needle, rows)
' "$T/den_asks"; then
  ok "asks lists each current denial wording once"
else bad "asks denial wordings: rc=$den_rc $(cat "$T/den_asks" "$T/err")"; fi

if [ "$den_rc" = 0 ] && [ "$(wc -l < "$T/den_asks")" = 4 ] && python3 -I -B -c '
import sys
rows = open(sys.argv[1], encoding="utf-8").read().splitlines()
for needle in ("gave no verdict", "Claude requested permissions", "Reason: [Quoted]"):
    assert not any(needle in r for r in rows), (needle, rows)
' "$T/den_asks"; then
  ok "asks gives no row for a missing verdict, an ungranted headless request or a quoted denial"
else bad "asks no-row wordings: rc=$den_rc $(cat "$T/den_asks" "$T/err")"; fi

denrun stats --since 2026-09-28 --until 2026-09-28 --json; den_st=$rc
if [ "$den_st" = 0 ] && python3 -I -B -c '
import json, sys
d = json.load(sys.stdin)
ec = {}
for g in d["groups"]:
    for k, v in g["error_classes"].items():
        ec[k] = ec.get(k, 0) + v
cls = sum(v for k, v in ec.items() if k.startswith("classifier-denied:"))
assert cls == 2 and ec.get("classifier-unavailable") == 1 and ec.get("exit-code") == 1 and ec.get("other") == 3, ec
' < "$T/out"; then
  ok "stats counts the same classifier denials as asks"
else bad "stats denial classes: rc=$den_st $(cat "$T/out" "$T/err")"; fi

arun2 asks --json && python3 -I -B -c '
import json, sys
d = json.load(sys.stdin)
rows, summary = d["rows"], {(s["kind"], s["category"]): s for s in d["summary"]}
p5 = [r for r in rows if r["project"] == "Projects-proj5"]
assert p5 == [], p5
assert not any(c == "hook-block" for (_, c) in summary), sorted(summary)
cl = [r for r in rows if r["project"] == "claude.ai"]
assert len(cl) == 2 and all(r["expired"] is None for r in cl), cl
assert summary[("auq", "prod-deploy")]["unmeasured"] == 2, summary[("auq", "prod-deploy")]
' < "$T/out" \
  && ok "asks --json has no hook-block row or summary, null expired on clockless rows, and non-zero unmeasured in summary" \
  || bad "asks --json low 3: rc=$rc $(cat "$T/out" "$T/err")"

# 5g (refusal wording): a refusal with a system-reminder in front is one deny row and a classifier denial
# in stats; a harness opener the DENY list carries is one deny row; a quoted refusal after other text is none.
REF_DIR="$T/refusal-projects"; REF_ARCH="$T/refusal-archive"
mkdir -p "$REF_DIR/-home-deck-Projects-proj12" "$REF_ARCH"
cat > "$REF_DIR/-home-deck-Projects-proj12/cccccccc-0013-4000-8000-000000000013.jsonl" <<'EOF'
{"type":"assistant","timestamp":"2026-09-29T10:00:00Z","requestId":"rq2","message":{"id":"msg_ref1","model":"claude-opus-5-5","usage":{"input_tokens":1,"output_tokens":1},"content":[{"type":"tool_use","id":"tr_1","name":"Bash","input":{"command":"x"}},{"type":"tool_use","id":"tr_2","name":"Bash","input":{"command":"x"}},{"type":"tool_use","id":"tr_3","name":"Bash","input":{"command":"x"}}]}}
{"type":"user","timestamp":"2026-09-29T10:01:00Z","message":{"content":[{"type":"tool_result","tool_use_id":"tr_1","is_error":true,"content":"<system-reminder>remblock</system-reminder>Permission for this action was denied by the Claude Code auto mode classifier. Reason: [Reminder front]"}]}}
{"type":"user","timestamp":"2026-09-29T10:01:01Z","message":{"content":[{"type":"tool_result","tool_use_id":"tr_2","is_error":true,"content":"Permission for this tool use was denied. The tool use was rejected"}]}}
{"type":"user","timestamp":"2026-09-29T10:01:02Z","message":{"content":[{"type":"tool_result","tool_use_id":"tr_3","is_error":true,"content":"Exit code 1\nPermission to use Bash was denied by the classifier, quoted after other text"}]}}
EOF
refrun() { CLAUDE_PROJECTS_DIR="$REF_DIR" CLAUDE_SESSION_ARCHIVE="$REF_ARCH" run "$@"; }
refrun asks --project proj12 --kinds deny; ref_rc=$?; cp "$T/out" "$T/ref_asks"
[ "$ref_rc" = 0 ] && [ "$(awk -F'\t' '$4 == "deny" && $5 == "other"' "$T/ref_asks" | wc -l)" = 2 ] \
  && grep -q 'Reminder front' "$T/ref_asks" && ! grep -q 'quoted after other text' "$T/ref_asks" \
  && ok "a reminder-fronted refusal and a harness opener are one deny row each (category other); a quoted refusal is none" \
  || bad "refusal deny rows: rc=$ref_rc $(cat "$T/ref_asks" "$T/err")"
refrun stats --since 2026-09-29 --until 2026-09-29 --json; ref_st=$?
if [ "$ref_st" = 0 ] && python3 -I -B -c '
import json, sys
d = json.load(sys.stdin)
ec = {}
for g in d["groups"]:
    for k, v in g["error_classes"].items():
        ec[k] = ec.get(k, 0) + v
assert ec.get("classifier-denied:Reminder front") == 1 and ec.get("other") == 1 and ec.get("exit-code") == 1, ec
' < "$T/out"; then
  ok "stats counts the reminder-fronted refusal as classifier-denied, and the quoted one as no denial"
else bad "refusal stats classes: rc=$ref_st $(cat "$T/out" "$T/err")"; fi

# 5g. stats over one malformed line per wrong-typed value (ids, model, content, usage, tool ids, names, counts) and one valid line.
STM="$T/stats-malformed"; STM_DIR="$STM/-home-deck-Projects-stmalformed"; STM_ID=ffffffff-1111-4000-8000-000000000011
mkdir -p "$STM_DIR"
cat > "$STM_DIR/$STM_ID.jsonl" <<'EOF'
{"type":"assistant","timestamp":"2026-10-01T16:00:01Z","requestId":"rok","message":{"id":"msg_ok","model":"claude-opus-5-5","usage":{"input_tokens":10,"output_tokens":20},"content":[{"type":"tool_use","id":"tu_ok","name":"Bash","input":{"command":"ls"}}]}}
{"type":"assistant","timestamp":"2026-10-01T16:00:02Z","requestId":"r1","message":{"id":["m1"],"model":"glm-5.3-flash","usage":{"input_tokens":1}},"content":[]}
{"type":"assistant","timestamp":"2026-10-01T16:00:03Z","requestId":"r2","message":{"id":7,"model":"glm-5.3-flash","usage":{"input_tokens":1}},"content":[]}
{"type":"assistant","timestamp":"2026-10-01T16:00:04Z","requestId":{"x":1},"message":{"id":"msg_m3","model":"glm-5.3-flash","usage":{"input_tokens":1}}}
{"type":"assistant","timestamp":"2026-10-01T16:00:05Z","requestId":"r4","message":{"id":"msg_m4","model":["x"],"usage":{"input_tokens":1}}}
{"type":"assistant","timestamp":"2026-10-01T16:00:06Z","requestId":"r5","message":{"id":"msg_m5","model":"glm-5.3-flash","usage":{"input_tokens":1},"content":[{"type":"tool_use","id":["t5"],"name":"Bash","input":{"command":"x"}}]}}
{"type":"user","timestamp":"2026-10-01T16:00:07Z","message":{"content":[{"type":"tool_result","tool_use_id":["t5"],"is_error":true,"content":"Exit code 2"}]}}
{"type":"assistant","timestamp":"2026-10-01T16:00:08Z","requestId":"r6","message":{"id":"msg_m6","model":"glm-5.3-flash","usage":{"input_tokens":1},"content":[{"type":"tool_use","id":"tu_m6","name":["Bash"],"input":{}}]}}
{"type":"assistant","timestamp":"2026-10-01T16:00:09Z","requestId":"r7","message":{"id":"msg_m7","model":"glm-5.3-flash","usage":{"input_tokens":1},"content":5}}
{"type":"assistant","timestamp":"2026-10-01T16:00:10Z","requestId":"r8","message":{"id":"msg_m8","model":"glm-5.3-flash","usage":[1,2],"content":[]}}
{"type":"assistant","timestamp":"2026-10-01T16:00:11Z","requestId":"r9","message":{"id":"msg_m9","model":"glm-5.3-flash","usage":{"input_tokens":true,"output_tokens":-5,"cache_read_input_tokens":"9","cache_creation_input_tokens":1e999},"content":[]}}
EOF
# A 400-digit integer count: a valid JSON int that is past the float range, so it must read as 0 (not crash the text report).
big=$(printf '1%.0s' $(seq 400))
printf '{"type":"assistant","timestamp":"2026-10-01T16:00:12Z","requestId":"r10","message":{"id":"msg_m10","model":"glm-5.3-flash","usage":{"input_tokens":%s}}}\n' "$big" >> "$STM_DIR/$STM_ID.jsonl"
CLAUDE_PROJECTS_DIR="$STM" run stats --since 2026-10-01 --until 2026-10-01 --json; stm_rc=$rc
stm_json=$(cat "$T/out")
CLAUDE_PROJECTS_DIR="$STM" "$SL" stats --since 2026-10-01 --until 2026-10-01 > /dev/null 2>&1; stm_text=$?
[ "$stm_rc" = 0 ] && [ "$(jq 'g["anthropic:claude-opus-5-5"]["replies"], g["anthropic:claude-opus-5-5"]["tool_calls"], g["anthropic:claude-opus-5-5"]["input_tokens"], g["anthropic:claude-opus-5-5"]["output_tokens"]')" = "(1, 1, 10, 20)" ] && [ "$stm_text" = 0 ] \
  && ok "stats: lines with wrong-typed ids, model, content or usage do not stop the report" \
  || bad "5g malformed stats: rc=$stm_rc text=$stm_text json=$stm_json err=$(cat "$T/err")"
[ "$(jq '[g["zai:glm-5.3-flash"][k] for k in ("replies","tool_calls","input_tokens","output_tokens","cache_read_input_tokens","cache_creation_input_tokens")]')" = "[7, 2, 4, 0, 0, 0]" ] \
  && ok "stats: a bool, negative, string or infinite token count reads as 0, and calls with a wrong-typed id or name are counted" \
  || bad "5g malformed counts: $stm_json"

# 5h. A log entry whose time is valid ISO but outside the UTC calendar (before year 1 in UTC) is
#     skipped; the good entry beside it is still listed, and nothing tracebacks.
OOR_P="$T/oor-projects"; OOR_DIR="$OOR_P/-home-deck-Projects-oorlist"; OOR_ID=eeeeeeee-1111-4000-8000-000000000021
mkdir -p "$OOR_DIR"
cat > "$OOR_DIR/$OOR_ID.jsonl" <<'EOF'
{"type":"user","timestamp":"0001-01-01T00:00:00+01:00","message":{"role":"user","content":"stray early line"}}
{"type":"user","timestamp":"2026-10-01T16:00:00Z","message":{"role":"user","content":"good entry kept"}}
EOF
CLAUDE_PROJECTS_DIR="$OOR_P" run list --since 2026-10-01 --until 2026-10-01; oor_rc=$?
if [ "$oor_rc" = 0 ] && ! grep -q Traceback "$T/err" && grep -q "Projects-oorlist .* good entry kept$" "$T/out"; then
  ok "list: an entry with an out-of-range time does not stop the listing"
else bad "list out-of-range entry: rc=$oor_rc out=$(cat "$T/out") err=$(cat "$T/err")"; fi

# Deep lines: json.loads raises RecursionError on text nested too deep. That costs one record, never the run.
# How deep is too deep follows the stack size, so pin it: with 16 MB the same text parses.
OLD_SS=$(ulimit -Ss)  # the deep rows need 8 MB of stack; the old soft limit comes back after the last one
ulimit -Ss 8192 || bad "could not set the stack soft limit to 8192"
[ "$(ulimit -Ss)" = 8192 ] || bad "stack soft limit is $(ulimit -Ss), not 8192"
DEEP_PROJ="$T/deep-projects"; DEEP_ARCH="$T/deep-archive"
mkdir -p "$DEEP_PROJ/-home-deck-Projects-deep" "$DEEP_ARCH"
python3 -I -B - "$DEEP_PROJ/-home-deck-Projects-deep/dddddddd-0014-4000-8000-000000000014.jsonl" <<'PY'
import sys
deep = "[" * 100000 + "]" * 100000
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    fh.write('{"type":"user","timestamp":"2026-09-24T04:00:00Z","message":{"content":"goodline deeprowneedle one"}}\n')
    fh.write('{"type":"user","timestamp":"2026-09-24T04:01:00Z","note":"deeprowneedle","message":' + deep + '}\n')
    fh.write('{"type":"user","timestamp":"2026-09-24T04:02:00Z","message":{"content":"goodline deeprowneedle two"}}\n')
    # one denial, so asks has a row to exit 0 on (asks exits 1 when it finds none)
    fh.write('{"type":"user","timestamp":"2026-09-24T04:03:00Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_deep_deny","is_error":true,"content":"Permission to use Bash was denied by classifier: rm -rf /tmp/deep"}]}}\n')
PY
xrun CLAUDE_PROJECTS_DIR="$DEEP_PROJ" CLAUDE_SESSION_ARCHIVE="$DEEP_ARCH" -- list; r=$?
[ $r = 0 ] && ! grep -q Traceback "$T/err" \
  && ok "list survives a transcript line nested too deep" || bad "list deep line: rc=$r $(cat "$T/err")"
xrun CLAUDE_PROJECTS_DIR="$DEEP_PROJ" CLAUDE_SESSION_ARCHIVE="$DEEP_ARCH" -- stats --json; r=$?
[ $r = 0 ] && ! grep -q Traceback "$T/err" && grep -q '1 unparseable lines skipped' "$T/err" \
  && ok "stats reads past a line nested too deep, and warns that 1 line was skipped" || bad "stats deep line: rc=$r $(cat "$T/err")"
xrun CLAUDE_PROJECTS_DIR="$DEEP_PROJ" CLAUDE_SESSION_ARCHIVE="$DEEP_ARCH" -- asks; r=$?
[ $r = 0 ] && ! grep -q Traceback "$T/err" && grep -q '1 unparseable lines skipped' "$T/err" \
  && ok "asks survives a deep line and warns that 1 line was skipped" || bad "asks deep line: rc=$r $(cat "$T/err")"
CLAUDE_PROJECTS_DIR="$DEEP_PROJ" CLAUDE_SESSION_ARCHIVE="$DEEP_ARCH" run grep deeprowneedle; r=$?
[ $r = 0 ] && [ "$(tail -1 "$T/out")" = "2 hits in 1 transcripts" ] && ! grep -q Traceback "$T/err" && grep -q '1 unparseable lines skipped' "$T/err" \
  && ok "grep finds both good lines past a deep line that holds the needle, and warns that 1 line was skipped" \
  || bad "grep deep line: rc=$r tail '$(tail -1 "$T/out")' $(cat "$T/err")"

# A field of the wrong type costs that line, not the run: each line below holds the needle, and only the last is well formed.
WT_PROJ="$T/wrongtype-projects"; mkdir -p "$WT_PROJ/-home-deck-Projects-wrongtype"
{
  for m in '["x"]' '"x"' 5 '{"content":5}' '{"content":{"a":1}}' '{"content":[5,{"type":"text","text":5},{"type":"text","text":null}]}' '{"content":[{"type":"tool_result","is_error":true,"content":5}]}' '{"content":[{"type":"tool_result","is_error":true,"content":[5,{"text":5}]}]}'; do
    for t in user assistant; do printf '{"type":"%s","timestamp":"2026-09-24T04:00:00Z","note":"wrongtypeneedle","message":%s}\n' "$t" "$m"; done
  done
  printf '%s\n' '{"type":"user","timestamp":"2026-09-24T04:02:00Z","message":{"content":"wrongtypeneedle good"}}'
} > "$WT_PROJ/-home-deck-Projects-wrongtype/eeeeeeee-0015-4000-8000-000000000015.jsonl"
CLAUDE_PROJECTS_DIR="$WT_PROJ" CLAUDE_SESSION_ARCHIVE="$DEEP_ARCH" run grep --role all wrongtypeneedle; r=$?
[ $r = 0 ] && [ "$(tail -1 "$T/out")" = "1 hits in 1 transcripts" ] && ! grep -q Traceback "$T/err" \
  && ok "grep skips 16 lines whose message has a wrong type and finds the good one" \
  || bad "grep wrong types: rc=$r $(cat "$T/out" "$T/err")"

# The archive title is read from the file's tail: a last line that is JSON but no object is passed over.
WT_ARCH="$T/wrongtype-archive"; mkdir -p "$WT_ARCH" "$T/no-projects"
printf '%s\n' '{"type":"user","timestamp":"2026-09-24T04:00:00Z","message":{"content":"archive turn"},"_session":"cse_01DDDDDDDDDDDDDDDDDDDDDD","_title":"Title Before A List"}' '["x"]' > "$WT_ARCH/cse_01DDDDDDDDDDDDDDDDDDDDDD.jsonl"
CLAUDE_PROJECTS_DIR="$T/no-projects" CLAUDE_SESSION_ARCHIVE="$WT_ARCH" run list --since 2026-09-20; r=$?
[ $r = 0 ] && grep -q "Title Before A List" "$T/out" && ! grep -q Traceback "$T/err" \
  && ok "list reads an archive title past a last line that is not an object" \
  || bad "archive title, wrong type: rc=$r $(cat "$T/out" "$T/err")"

# Deep workspace_uris in the agy summaries DB: that row reads as no project and the good row keeps its own.
# A URI urlparse refuses (file://[bad) is skipped the same way, so the good row still keeps its project.
AGY_D_DB="$T/agy-deep.db"; AGY_BAD_DB="$T/agy-baduri.db"; AGY_D_BRAIN="$T/agy-deep-brain"
DEEP_CID=77778888-8888-4000-8000-000000000088; GOOD_CID=77779999-9999-4000-8000-000000000099
mkdir -p "$AGY_D_BRAIN/$DEEP_CID/.system_generated/logs" "$AGY_D_BRAIN/$GOOD_CID/.system_generated/logs"
printf '%s\n' '{"type":"USER_INPUT","source":"USER_EXPLICIT","created_at":"2026-09-24T17:00:00Z","content":"<USER_REQUEST>\nagydeeprowdeep97\n</USER_REQUEST>"}' > "$AGY_D_BRAIN/$DEEP_CID/.system_generated/logs/transcript.jsonl"
printf '%s\n' '{"type":"USER_INPUT","source":"USER_EXPLICIT","created_at":"2026-09-24T17:01:00Z","content":"<USER_REQUEST>\nagydeeprowgood96\n</USER_REQUEST>"}' > "$AGY_D_BRAIN/$GOOD_CID/.system_generated/logs/transcript.jsonl"
python3 -I -B - "$AGY_D_DB" "$AGY_BAD_DB" "$DEEP_CID" "$GOOD_CID" <<'PY'
import sqlite3, sys
deep_db, bad_db, deep_cid, good_cid = sys.argv[1:5]
GOOD = '["file:///srv/work/gamma"]'
for path, uri in ((deep_db, "[" * 100000 + "]" * 100000), (bad_db, '["file://[bad"]')):
    con = sqlite3.connect(path)
    con.execute("CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, workspace_uris TEXT, nesting_depth INTEGER, parent_conversation_id TEXT)")
    con.execute("CREATE TABLE conversation_parents (conversation_id TEXT PRIMARY KEY, parent_id TEXT)")
    con.execute("INSERT INTO conversation_summaries VALUES (?, ?, 0, '')", (deep_cid, uri))
    con.execute("INSERT INTO conversation_summaries VALUES (?, ?, 0, '')", (good_cid, GOOD))
    con.commit()
    con.close()
PY
agyrun SYG_AGY_BRAIN_DIR="$AGY_D_BRAIN" SYG_AGY_SUMMARIES_DB="$AGY_D_DB" -- grep 'agydeeprowgood96|agydeeprowdeep97'; r=$?
[ $r = 0 ] && grep -q 'gamma  77779999  user  agydeeprowgood96$' "$T/out" && grep -q 'agy  77778888  user  agydeeprowdeep97$' "$T/out" \
  && [ "$(tail -1 "$T/out")" = "2 hits in 0 transcripts, 2 agy transcripts" ] && ! grep -q Traceback "$T/err" \
  && ok "agy: a deep workspace_uris row reads as no project; the good row keeps its project" \
  || bad "agy deep uris: rc=$r $(cat "$T/out" "$T/err")"
agyrun SYG_AGY_BRAIN_DIR="$AGY_D_BRAIN" SYG_AGY_SUMMARIES_DB="$AGY_BAD_DB" -- grep 'agydeeprowgood96|agydeeprowdeep97'; r=$?
[ $r = 0 ] && grep -q 'gamma  77779999  user  agydeeprowgood96$' "$T/out" && grep -q 'agy  77778888  user  agydeeprowdeep97$' "$T/out" && ! grep -q Traceback "$T/err" \
  && ok "agy: a workspace_uris URI urlparse refuses is skipped; the good row keeps its project" \
  || bad "agy bad uri: rc=$r $(cat "$T/out" "$T/err")"
ulimit -Ss "$OLD_SS" || bad "could not restore the stack soft limit"

# A URI that is only a .git folder keeps its parent as the project; a URI naming another host names none.
G_AGY_DB="$T/agy-git.db"; G_AGY_BRAIN="$T/agy-git-brain"; G_GIT_CID=77776666-6666-4000-8000-000000000066; G_HOST_CID=77775555-5555-4000-8000-000000000055
mkdir -p "$G_AGY_BRAIN/$G_GIT_CID/.system_generated/logs" "$G_AGY_BRAIN/$G_HOST_CID/.system_generated/logs"
printf '%s\n' '{"type":"USER_INPUT","source":"USER_EXPLICIT","created_at":"2026-09-24T18:00:00Z","content":"<USER_REQUEST>\ngitonlyrowneedle71\n</USER_REQUEST>"}' > "$G_AGY_BRAIN/$G_GIT_CID/.system_generated/logs/transcript.jsonl"
printf '%s\n' '{"type":"USER_INPUT","source":"USER_EXPLICIT","created_at":"2026-09-24T18:01:00Z","content":"<USER_REQUEST>\nhostonlyrowneedle72\n</USER_REQUEST>"}' > "$G_AGY_BRAIN/$G_HOST_CID/.system_generated/logs/transcript.jsonl"
python3 -I -B - "$G_AGY_DB" "$G_GIT_CID" "$G_HOST_CID" <<'PY'
import sqlite3, sys
db, git_cid, host_cid = sys.argv[1:4]
con = sqlite3.connect(db)
con.execute("CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, workspace_uris TEXT, nesting_depth INTEGER, parent_conversation_id TEXT)")
con.execute("INSERT INTO conversation_summaries VALUES (?, ?, 0, '')", (git_cid, '["file:///srv/work/delta/.git"]'))
con.execute("INSERT INTO conversation_summaries VALUES (?, ?, 0, '')", (host_cid, '["file://otherhost/srv/work/eps"]'))
con.commit()
PY
agyrun SYG_AGY_BRAIN_DIR="$G_AGY_BRAIN" SYG_AGY_SUMMARIES_DB="$G_AGY_DB" -- grep 'gitonlyrowneedle71|hostonlyrowneedle72'; r=$?
[ $r = 0 ] && grep -q ' -srv-work-delta  77776666  user  gitonlyrowneedle71$' "$T/out" && ! grep -q Traceback "$T/err" \
  && ok "agy: a session whose only URI is a .git folder keeps its project" \
  || bad "agy .git only URI: rc=$r $(cat "$T/out" "$T/err")"
[ $r = 0 ] && grep -q ' agy  77775555  user  hostonlyrowneedle72$' "$T/out" && ! grep -q 'srv-work-eps' "$T/out" \
  && ok "agy: a URI that names another host gives its session no project" \
  || bad "agy other-host URI: rc=$r $(cat "$T/out" "$T/err")"

# wrong-typed text and content: a text that is a number or null, a content that is a number, cost nothing and never raise
CLAUDE_PROJECTS_DIR="$WT_PROJ" CLAUDE_SESSION_ARCHIVE="$DEEP_ARCH" run list --since 2026-09-24 --until 2026-09-24; r=$?
[ $r = 0 ] && ! grep -q Traceback "$T/err" \
  && ok "list over wrong-typed text and content exits 0 with no traceback" \
  || bad "list wrong types: rc=$r $(cat "$T/err")"
CLAUDE_PROJECTS_DIR="$WT_PROJ" CLAUDE_SESSION_ARCHIVE="$DEEP_ARCH" run stats --since 2026-09-24 --until 2026-09-24; r=$?
[ $r = 0 ] && ! grep -q Traceback "$T/err" \
  && ok "stats over wrong-typed text and content exits 0 with no traceback" \
  || bad "stats wrong types: rc=$r $(cat "$T/err")"
# asks exits 1 here: this fixture holds no ask rows, and asks exits 1 when it finds none (0 when it finds one).
CLAUDE_PROJECTS_DIR="$WT_PROJ" CLAUDE_SESSION_ARCHIVE="$DEEP_ARCH" run asks --since 2026-09-24 --until 2026-09-24; r=$?
[ "$r" = 1 ] && ! grep -q Traceback "$T/err" \
  && ok "asks over wrong-typed tool_result content exits without a traceback" \
  || bad "asks wrong types: rc=$r $(cat "$T/err")"

# A hook error with a reminder block in front is still that hook's error.
RM_P="$T/reminder-projects"; RM_DIR="$RM_P/-home-deck-Projects-remhook"; mkdir -p "$RM_DIR"
cat > "$RM_DIR/eeeeeeee-0016-4000-8000-000000000016.jsonl" <<'EOF'
{"type":"assistant","timestamp":"2026-09-24T19:00:00Z","requestId":"rq1","message":{"id":"msg_rh1","model":"claude-opus-5-5","usage":{"input_tokens":1},"content":[{"type":"tool_use","id":"tu_rh1","name":"Bash","input":{"command":"x"}}]}}
{"type":"user","timestamp":"2026-09-24T19:00:01Z","message":{"content":[{"type":"tool_result","tool_use_id":"tu_rh1","is_error":true,"content":"<system-reminder>reminder block first</system-reminder>PreToolUse:Bash hook error: [bash \"/h/run.sh\" reminder-guard]: blocked"}]}}
EOF
CLAUDE_PROJECTS_DIR="$RM_P" run stats --since 2026-09-24 --until 2026-09-24 --json; r=$?
[ $r = 0 ] && [ "$(jq 'g["anthropic:claude-opus-5-5"]["error_classes"]')" = "{'hook:reminder-guard': 1}" ] \
  && ok "stats: a hook error with a system-reminder block in front is classed hook:<label>" \
  || bad "reminder hook class: rc=$r $(jq 'g["anthropic:claude-opus-5-5"]["error_classes"]' 2>&1) $(cat "$T/err")"

# An error that opens with [Destructive is not a deny; a genuine deny beside it is the only deny row.
DS_P="$T/destructive-projects"; DS_DIR="$DS_P/-home-deck-Projects-destr"; mkdir -p "$DS_DIR"
cat > "$DS_DIR/eeeeeeee-0017-4000-8000-000000000017.jsonl" <<'EOF'
{"type":"user","timestamp":"2026-09-24T20:00:00Z","uuid":"dddddddd-0017-4000-8000-000000000017","message":{"content":[{"type":"tool_result","tool_use_id":"tu_ds1","is_error":true,"content":"[Destructive] rm of the scratch folder was refused by the guard"}]}}
{"type":"user","timestamp":"2026-09-24T20:01:00Z","uuid":"dddddddd-0018-4000-8000-000000000018","message":{"content":[{"type":"tool_result","tool_use_id":"tu_ds2","is_error":true,"content":"Permission to use Bash was denied by the owner"}]}}
EOF
CLAUDE_PROJECTS_DIR="$DS_P" CLAUDE_SESSION_ARCHIVE="$DEEP_ARCH" run asks --kinds deny; r=$?
[ $r = 0 ] && [ "$(wc -l < "$T/out")" = 1 ] && grep -q 'Permission to use Bash was denied' "$T/out" && ! grep -q 'Destructive' "$T/out" \
  && ok "asks: an error opening with [Destructive is not a deny row; the genuine denial is the only one" \
  || bad "asks [Destructive: rc=$r out=$(cat "$T/out") err=$(cat "$T/err")"

# 6. no full ids anywhere
grep -q -e "$A_ID" -e "$B_ID" -e "$C_ID" -e "$D_ID" -e "$UNKNOWN" -e "$BRIDGE" -e "$CLOUD" -e "$ARCH_CLOUD" -e "$SKEW" "$ALL" \
  && bad "a full transcript or bridge id leaked: $(grep -m1 -e "$A_ID" -e "$B_ID" -e "$C_ID" -e "$D_ID" -e "$UNKNOWN" -e "$BRIDGE" -e "$CLOUD" -e "$ARCH_CLOUD" -e "$SKEW" "$ALL")" \
  || ok "no full transcript/bridge/archive id in any output"
grep -q "cse_01AAAAAAAA" "$ALL" && ok "(leak check positive control: the short app id does appear)" || bad "leak check positive control"
grep -q "cse_01BBBBBBBB" "$ALL" && ok "(leak check positive control: the short archive cse id does appear)" || bad "archive leak check positive control"

# 7. help / usage
run --help; [ $rc = 0 ] && grep -q "^Usage:" "$T/out" && grep -q -- "--extract-due" "$T/out" && grep -q "mtime-approximated" "$T/out" && grep -q "session-log asks" "$T/out" \
  && grep -q -- "--rows|--summary|--json" "$T/out" \
  && grep -q "unmeasured" "$T/out" && ! grep -q "hook-block" "$T/out" \
  && grep -q "Hook blocks are corrections to the agent, not asks" "$T/out" \
  && ok "--help exits 0 with Usage, asks and --extract-due notes, mutually exclusive asks output flags, hook-block gone and the hook-blocks sentence present" || bad "--help rc=$rc"
grep -q "blanks the text column (null in --json)" "$T/out" && grep -q "short session id" "$T/out" \
  && ok "asks --help documents --no-text blanking and short session ids" \
  || bad "asks --help --no-text: $(cat "$T/out")"
run grep -h; [ $rc = 0 ] && grep -q "^Usage:" "$T/out" && ok "verb -h exits 0 with Usage" || bad "grep -h rc=$rc"
run bogus; [ $rc = 2 ] && ok "unknown verb exits 2" || bad "unknown verb rc=$rc"
run grep; [ $rc = 2 ] && ok "grep without a pattern exits 2" || bad "grep no pattern rc=$rc"

# ---- list-content mid-turn messages ----
# A message the owner sends mid-turn as a list of blocks has a queue-operation enqueue row with no
# content; its text is in an attachment entry (type queued_command, origin human, prompt a list).
# Its own fixture root, so the counts above stay as they are.
GP="$T/gprojects"; GA="$T/garchive"; GID=gggggggg-1111-4000-8000-000000000001
GPROJ="$GP/-home-deck-Projects-gamma"
mkdir -p "$GPROJ/mined-corpus/corpus"
cat > "$GPROJ/$GID.jsonl" <<'EOF'
{"type":"user","timestamp":"2026-09-24T10:00:00Z","message":{"content":"start the refactor"}}
{"type":"assistant","timestamp":"2026-09-24T10:01:00Z","message":{"id":"msg_g01","model":"claude-opus-5-5","content":[{"type":"text","text":"On it."}]}}
{"type":"assistant","timestamp":"2026-09-24T10:04:00Z","message":{"id":"msg_g01","model":"claude-opus-5-5","content":[{"type":"text","text":"Should I remove the old folder?"}]}}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T10:05:00Z"}
{"type":"attachment","timestamp":"2026-09-24T10:05:00Z","uuid":"gggggggg-a001-4000-8000-000000000001","attachment":{"type":"queued_command","origin":{"kind":"human"},"prompt":[{"type":"text","text":"use the staging folder"}]}}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T10:06:00Z"}
{"type":"attachment","timestamp":"2026-09-24T10:06:00Z","uuid":"gggggggg-a002-4000-8000-000000000002","attachment":{"type":"queued_command","origin":{"kind":"human"},"prompt":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"iVBORw0KGgo="}},{"type":"text","text":"and the diagram too"}]}}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T10:07:00Z"}
{"type":"attachment","timestamp":"2026-09-24T10:07:00Z","uuid":"gggggggg-a003-4000-8000-000000000003","attachment":{"type":"queued_command","origin":{"kind":"human"},"prompt":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"iVBORw0KGgo="}}]}}
{"type":"attachment","timestamp":"2026-09-24T10:08:00Z","uuid":"gggggggg-a004-4000-8000-000000000004","attachment":{"type":"queued_command","origin":{"kind":"peer"},"prompt":[{"type":"text","text":"peer says hello"}]}}
{"type":"attachment","timestamp":"2026-09-24T10:09:00Z","uuid":"gggggggg-a005-4000-8000-000000000005","attachment":{"type":"queued_command","origin":{"kind":"task-notification"},"prompt":[{"type":"text","text":"<task-notification>worker done</task-notification>"}]}}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T10:10:00Z","content":"string prompt queued"}
{"type":"attachment","timestamp":"2026-09-24T10:10:00Z","uuid":"gggggggg-a006-4000-8000-000000000006","attachment":{"type":"queued_command","origin":{"kind":"human"},"prompt":"string prompt queued"}}
{"type":"attachment","timestamp":"2026-09-24T10:11:00Z","isMeta":true,"uuid":"gggggggg-a007-4000-8000-000000000007","attachment":{"type":"queued_command","origin":{"kind":"human"},"prompt":[{"type":"text","text":"meta list prompt"}]}}
{"type":"user","timestamp":"2026-09-24T10:20:00Z","message":{"content":"owner turn after the queue"}}
{"type":"assistant","timestamp":"2026-09-24T10:21:00Z","message":{"id":"msg_g01","model":"claude-opus-5-5","content":[{"type":"text","text":"Done."}]}}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-24T10:30:00Z"}
{"type":"attachment","timestamp":"2026-09-24T10:30:00Z","uuid":"gggggggg-a008-4000-8000-000000000008","attachment":{"type":"queued_command","origin":{"kind":"human"},"prompt":[{"type":"text","text":"last word on the folder"}]}}
EOF
# An owner extract stamped 09:00Z: its state is "stale by 1h" while the owner's last turn is 10:20Z,
# and "stale by 2h" once the 10:30Z list message counts as the owner's last.
printf '%s\n' '=== 2026-09-24T09:00:00Z ===' 'owner extract' > "$GPROJ/mined-corpus/corpus/$GID.txt"
grun() { CLAUDE_PROJECTS_DIR="$GP" CLAUDE_SESSION_ARCHIVE="$GA" run "$@"; }

grun grep 'staging folder' && grep -q "^2026-09-24 06:05  Projects-gamma  gggggggg  user\[mid-turn\]  use the staging folder$" "$T/out" \
  && ok "list message with a contentless enqueue row shows once as user[mid-turn], text read from the attachment" \
  || bad "list message grep: rc=$rc $(cat "$T/out")"
grun grep 'and the diagram too' && grep -q "^2026-09-24 06:06  Projects-gamma  gggggggg  user\[mid-turn\]  and the diagram too$" "$T/out" \
  && ok "list with an image and a text block shows its text block as user[mid-turn]" \
  || bad "image+text list: rc=$rc $(cat "$T/out")"
grun grep 'string prompt queued' && [ "$(grep -c 'string prompt queued' "$T/out")" = 1 ] \
  && ok "string message with both an enqueue row and an attachment shows once" \
  || bad "string both: $(cat "$T/out")"
grun grep 'peer says hello|worker done|meta list prompt'; [ $rc = 1 ] \
  && ok "peer and task-notification attachments with a list prompt, and an isMeta list attachment, show nowhere" \
  || bad "peer/task/meta leaked: rc=$rc $(cat "$T/out")"
grun grep .; [ "$(tail -1 "$T/out")" = "6 hits in 1 transcripts" ] \
  && ok "image-only list shows nowhere: the whole user-hit count is 6 (no image-only row)" \
  || bad "total user hits: $(tail -1 "$T/out")"
grun asks && grep -qxF "$(printf 'Projects-gamma\tgggggggg\t2026-09-24 06:04\tproseask\tother\t60\t0\ttext\tShould I remove the old folder?')" "$T/out" \
  && ok "asks: the list message is the answer that ends the wait (wait_s 60, not the later string answer)" \
  || bad "asks answer: rc=$rc $(cat "$T/out")"
grun stats --json && [ "$(jq 'g["anthropic:claude-opus-5-5"]["midturn_plain"]')" = 4 ] \
  && ok "stats counts the list messages in midturn_plain (3 with text, plus the string message)" \
  || bad "stats midturn_plain: $(jq 'g["anthropic:claude-opus-5-5"]["midturn_plain"]')"
grun ledger --extract-due --within 36500; grep -q "^Projects-gamma  gggggggg  0d  due-in 30d  owner  stale by 2h$" "$T/out" \
  && ok "extract-due counts the list message as the owner's last turn (stale by 2h, not 1h)" \
  || bad "extract-due owner last: $(cat "$T/out")"
grun list && grep -q "^2026-09-24 06:00  09-24 06:30  Projects-gamma  gggggggg" <<<"$(sed -n 2p "$T/out")" \
  && ok "list's last-entry column reads the list message's time" \
  || bad "list last column: $(sed -n 2p "$T/out")"
exit $fail
