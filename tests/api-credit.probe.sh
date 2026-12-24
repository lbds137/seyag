#!/bin/bash
# Fixture check for plugins/seyag/bin/api-credit: the route rule (SYG_CREDIT_WHEN,
# else the metered API-key test), the transcript recorder behind `hook` (streaming
# dedupe, subagent transcripts, UTC day split, pricing incl. 1h vs 5m cache writes,
# unpriced models, idempotence, cross-session dedupe, old-format entries, garbage
# lines, concurrency), the read-only `statusline`, the FIFO-by-expiry balance
# estimate and the daily view, and the provider balance (Admin API cost_report:
# window, pagination, ledger bridge, TTL and failure caching, labeled fallback)
# against a loopback mock server with a fixture admin key (SYG_CREDIT_ADMIN_URL).
# Hermetic: HOME and every SYG_CREDIT_* / ANTHROPIC_* variable are set per call
# (env -i); transcripts are invented fixtures; the price table is a stub script
# (SYG_CREDIT_PRICE_TABLE_CMD); all paths are under one temp dir.
# Usage: tests/api-credit.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AC="${API_CREDIT_BIN:-$REPO/plugins/seyag/bin/api-credit}"
[ -f "$AC" ] || { echo "api-credit.probe: no api-credit at $AC"; exit 2; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }
# shellcheck source=tests/pid-gone.sh
. "$REPO/tests/pid-gone.sh"
# shellcheck source=tests/deep-line-row.sh
. "$REPO/tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }

export PYTHONDONTWRITEBYTECODE=1
G="$T/grants.json"
P="$T/proj"   # the fixture project dir holding transcripts
mkdir -p "$P"

# Price table stub (USD per million tokens). m-b has a row; m-b[1m] resolves to it.
cat > "$T/prices.json" <<'EOF'
{"or_keys":[],"table":{
 "m-a":{"input":1,"output":2,"cacheRead":0.5,"cacheWrite":1.25},
 "m-b":{"input":3,"output":15,"cacheRead":0.3,"cacheWrite":3.75},
 "claude-a":{"input":1,"output":2,"cacheRead":0.5,"cacheWrite":1.25}}}
EOF
# Each call appends a line to pt-calls, so a probe can count price-table runs.
printf '#!/bin/bash\n[ "$1" = --json ] || exit 9\necho x >> %q\ncat %q\n' "$T/pt-calls" "$T/prices.json" > "$T/pt.sh"
printf '#!/bin/bash\nexit 3\n' > "$T/pt-fail.sh"
chmod +x "$T/pt.sh" "$T/pt-fail.sh"

# ac [VAR=value ...] -- args: a clean environment plus the given variables.
ac() {
  local vars=()
  while [ "$1" != "--" ]; do vars+=("$1"); shift; done
  shift
  env -i PATH="$PATH" HOME="$T" SYG_CREDIT_PRICE_TABLE_CMD="$T/pt.sh" "${vars[@]}" python3 -B "$AC" "$@"
}
# uline MSGID REQID MODEL TS IN OUT [CACHE_READ W5M W1H EXTRA]: one assistant usage line.
uline() {
  printf '{"type":"assistant","timestamp":"%s","requestId":"%s","message":{"model":"%s","id":"%s","usage":{"input_tokens":%s,"output_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":%s,"cache_creation":{"ephemeral_5m_input_tokens":%s,"ephemeral_1h_input_tokens":%s}%s}}}\n' \
    "$4" "$2" "$3" "$1" "$5" "$6" "${7:-0}" "$(( ${8:-0} + ${9:-0} ))" "${8:-0}" "${9:-0}" "${10:-}"
}
# payload SESSION: the Stop hook JSON for a session whose transcript is $P/SESSION.jsonl.
payload() { printf '{"session_id":"%s","transcript_path":"%s/%s.jsonl","hook_event_name":"Stop"}' "$1" "$P" "$1"; }
# hk SESSION LEDGER [VAR=value ...]: run the hook for SESSION, force-metered.
hk() {
  local s=$1 l=$2; shift 2
  payload "$s" | ac SYG_CREDIT_FORCE=1 SYG_CREDIT_LEDGER="$l" "$@" -- hook
}
near() { awk -v a="$1" -v b="$2" 'BEGIN{d=a-b; if (d<0) d=-d; exit !(d<0.000001)}'; }
nlines() { wc -l < "$1" | tr -d ' '; }
M=1000000
D1=2026-10-10
D2=2026-10-11

# A plain one-request transcript for the route cases.
uline msg-r req-r m-a ${D1}T10:00:00Z $M 0 > "$P/R.jsonl"
# rt LEDGER-DIR [VAR=value ...]: run the hook for R under exactly these variables (no force).
rt() { local d=$1; shift; payload R | ac SYG_CREDIT_LEDGER="$T/$d/l.jsonl" "$@" -- hook 2>&1; }
entry() { printf '{"session_id":"%s","day":"%s","first_ts":"%s","last_ts":"%s","cost_usd":%s,"raw_last":0}\n' "$1" "$2" "$3" "$3" "$4"; }
bal() { # ledger now [extra env]
  ac SYG_CREDIT_LEDGER="$1" SYG_CREDIT_GRANTS="$G" SYG_CREDIT_NOW="$2" -- balance --json
}
hits() { nlines "$T/cr/hits.log"; }
lv() {
  local c=$1; shift
  local args=()
  while [ $# -gt 0 ] && [[ "$1" != *=* ]]; do args+=("$1"); shift; done
  env -i PATH="$T/cbin:$PATH" HOME="$T" XDG_CACHE_HOME="$T/cache-$c" SYG_CREDIT_PRICE_TABLE_CMD="$T/pt.sh" \
    SYG_CREDIT_LEDGER="$T/lv.jsonl" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_NOW="$LNOW" \
    ANTHROPIC_ADMIN_API_KEY=fixture-admin-key SYG_CREDIT_ADMIN_URL="$CR" "$@" python3 -B "$AC" "${args[@]}"
}
# HMAC ident the live-cache key uses for a raw id on stdin (_CACHE_ID_KEY
# extracted once from the provider module, lib/credit_provider.py beside $AC,
# via ast.parse + ast.literal_eval).
CP="$(dirname "$AC")/../lib/credit_provider.py"
_CACHE_ID_KEY_HEX=$(python3 -I -B - "$CP" <<'PY'
import ast, sys
with open(sys.argv[1], encoding="utf-8") as f:
    tree = ast.parse(f.read(), sys.argv[1])
for node in tree.body:
    if isinstance(node, ast.Assign):
        for target in node.targets:
            if isinstance(target, ast.Name) and target.id == "_CACHE_ID_KEY":
                val = ast.literal_eval(node.value)
                assert isinstance(val, bytes)
                print(val.hex())
                sys.exit(0)
sys.exit(1)
PY
) || { echo "api-credit.probe: failed to extract _CACHE_ID_KEY from $CP"; exit 2; }
[ -n "$_CACHE_ID_KEY_HEX" ] || { echo "api-credit.probe: empty _CACHE_ID_KEY from $CP"; exit 2; }
cache_ident() { python3 -I -B -c 'import hmac,sys; print(hmac.new(bytes.fromhex(sys.argv[1]), sys.stdin.buffer.read(), "sha256").hexdigest())' "$_CACHE_ID_KEY_HEX"; }
fresh() { touch -d "${AD}T23:00:00Z" "$@"; }
ab() { ac SYG_CREDIT_LEDGER="$T/anc/$1.jsonl" SYG_CREDIT_GRANTS="$T/g-abs.json" SYG_CREDIT_NOW="$2" -- "${@:3}"; }
pv() { lv "$1" "${@:2}" SYG_CREDIT_LEDGER="$T/anc/pv.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=$PNOW; }
ce() { ac SYG_CREDIT_LEDGER="$EL" SYG_CREDIT_NOW=${AD}T16:00:00Z -- calibrate "$@" > /dev/null 2>&1; echo $?; }
ck35d() { ac SYG_CREDIT_LEDGER="$L35D" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- calibrate 12 --at "$NOW35" "$@" > /dev/null 2>&1; echo $?; }
anc37() { lv "$1" balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh" SYG_CREDIT_LEDGER="$T/anc/pv.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW="$2"; }

phase_01() {
local unmet
# 1. Route rules.
out=$(rt w1 SYG_CREDIT_WHEN=MY_ROUTE=metered MY_ROUTE=metered)
[ -z "$out" ] && [ -s "$T/w1/l.jsonl" ] && ok "route: SYG_CREDIT_WHEN matches -> ledger written, no output" || bad "WHEN match: '$out'"
out=$(rt w2 SYG_CREDIT_WHEN=MY_ROUTE=metered MY_ROUTE=other ANTHROPIC_API_KEY=sk-probe)
[ -z "$out" ] && [ ! -e "$T/w2/l.jsonl" ] && ok "route: SYG_CREDIT_WHEN mismatch -> nothing, even with an API key" || bad "WHEN mismatch: '$out'"
out=$(rt w3 SYG_CREDIT_WHEN=MY_ROUTE MY_ROUTE=MY_ROUTE ANTHROPIC_API_KEY=sk-probe)
[ -z "$out" ] && [ ! -e "$T/w3/l.jsonl" ] && ok "route: malformed SYG_CREDIT_WHEN (no '=') matches nothing" || bad "WHEN malformed: '$out'"
rt w4 SYG_CREDIT_WHEN=MY_ROUTE= MY_ROUTE= > /dev/null
rt w5 SYG_CREDIT_WHEN=MY_ROUTE= > /dev/null
[ -s "$T/w4/l.jsonl" ] && [ ! -e "$T/w5/l.jsonl" ] \
  && ok "route: 'NAME=' matches a set-but-empty var, not an unset one" || bad "WHEN empty value: w4 $(ls "$T/w4" 2>&1) / w5 $(ls "$T/w5" 2>&1)"
rt w6 ANTHROPIC_API_KEY=sk-probe > /dev/null
rt w7 SYG_CREDIT_WHEN= ANTHROPIC_API_KEY=sk-probe > /dev/null
[ -s "$T/w6/l.jsonl" ] && [ -s "$T/w7/l.jsonl" ] \
  && ok "route: SYG_CREDIT_WHEN unset or empty -> the API-key test (key set: written)" || bad "WHEN unset -> key test"
unmet=""
out=$(rt u1); [ -z "$out" ] && [ ! -e "$T/u1/l.jsonl" ] || unmet="$unmet no-key"
out=$(rt u2 ANTHROPIC_API_KEY=); [ -z "$out" ] && [ ! -e "$T/u2/l.jsonl" ] || unmet="$unmet empty-key"
n=3
for base in https://gateway.example.com/api https://api.anthropic.com.evil.test/v1 https://evilanthropic.com https://openrouter.ai/api/v1; do
  out=$(rt "u$n" ANTHROPIC_API_KEY=sk-probe ANTHROPIC_BASE_URL="$base")
  [ -z "$out" ] && [ ! -e "$T/u$n/l.jsonl" ] || unmet="$unmet $base"
  n=$((n + 1))
done
out=$(payload R | ac ANTHROPIC_API_KEY=sk-probe -- hook 2>&1)
[ -z "$out" ] || unmet="$unmet ledger-unset"
[ -z "$unmet" ] && ok "not metered (no key, empty key, gateway hosts, ledger unset): no ledger, no output" || bad "not metered leaked:$unmet"
n=0
for base in "" https://api.anthropic.com https://user:pw@API.Anthropic.com:443/v1/ https://eu.anthropic.com; do
  rt "m$n" ANTHROPIC_API_KEY=sk-probe ANTHROPIC_BASE_URL="$base" > /dev/null
  [ -s "$T/m$n/l.jsonl" ] && n=$((n + 1))
done
[ "$n" = 4 ] && ok "metered: empty base URL and first-party hosts all record" || bad "metered control: only $n of 4 recorded"

}
phase_01
phase_02() {
# 2. First entry: the documented fields.
e=$(head -n 1 "$T/w1/l.jsonl")
if [ "$(nlines "$T/w1/l.jsonl")" = 1 ] && jq -e --arg d "$D1" --arg tp "$P/R.jsonl" '
    .session_id=="R" and .day==$d and .route=="anthropic-api" and .source=="transcript"
    and .first_ts=="2026-10-10T10:00:00Z" and .last_ts==.first_ts and .cost_usd==1 and .requests==1
    and .request_ids==["req-r"] and .unpriced_models==[] and .transcript_path==$tp and (.updated_ts|type)=="string"
    and (.models|keys)==["m-a"] and .models["m-a"].requests==1 and .models["m-a"].input_tokens==1000000
    and .models["m-a"].cost_usd==1 and (.models["m-a"]|keys|length)==10
    and (has("raw_last")|not) and (has("run")|not)' <<< "$e" > /dev/null; then
  ok "entry: one line, cost 1.00, all documented fields"
else bad "entry fields: $e"; fi

}
phase_02
phase_03() {
# 3. Streaming dedupe: three lines of one reply (output 2, 2, 6) are one request with output 6.
{ uline msg-s req-s m-a ${D1}T10:00:00Z $M 2; uline msg-s req-s m-a ${D1}T10:00:01Z $M 2; uline msg-s req-s m-a ${D1}T10:00:02Z $M 6; } > "$P/S.jsonl"
hk S "$T/s/l.jsonl"
e=$(cat "$T/s/l.jsonl")
if jq -e '.requests==1 and .models["m-a"].output_tokens==6 and .models["m-a"].input_tokens==1000000' <<< "$e" > /dev/null \
  && near "$(jq .cost_usd <<< "$e")" 1.000012; then
  ok "streaming dedupe: 3 lines, output 2/2/6 -> one request, output 6, cost 1.000012"
else bad "streaming dedupe: $e"; fi

}
phase_03
phase_04() {
# 4. Subagent transcripts (nested too) are part of the session.
mkdir -p "$P/SA/subagents/deep"
uline msg-a1 req-a1 m-a ${D1}T10:00:00Z $M 0 > "$P/SA.jsonl"
uline msg-a2 req-a2 m-a ${D1}T10:05:00Z $M 0 > "$P/SA/subagents/agent-1.jsonl"
uline msg-a3 req-a3 m-b ${D1}T10:06:00Z $M 0 > "$P/SA/subagents/deep/agent-2.jsonl"
hk SA "$T/sa/l.jsonl"
e=$(cat "$T/sa/l.jsonl")
if jq -e '.requests==3 and .request_ids==["req-a1","req-a2","req-a3"] and .last_ts=="2026-10-10T10:06:00Z"' <<< "$e" > /dev/null \
  && near "$(jq .cost_usd <<< "$e")" 5; then
  ok "subagent transcripts included: 3 requests, cost 1 + 1 + 3 = 5"
else bad "subagents: $e"; fi

}
phase_04
phase_05() {
# 5. Per-day split by request timestamp (UTC), fractional seconds accepted.
{ uline msg-d1 req-d1 m-a ${D1}T23:59:00.500Z $M 0; uline msg-d2 req-d2 m-a ${D2}T00:01:00.250Z $((2 * M)) 0; } > "$P/D.jsonl"
hk D "$T/d/l.jsonl"
if [ "$(nlines "$T/d/l.jsonl")" = 2 ] \
  && near "$(jq -s --arg d "$D1" '.[]|select(.day==$d)|.cost_usd' "$T/d/l.jsonl")" 1 \
  && near "$(jq -s --arg d "$D2" '.[]|select(.day==$d)|.cost_usd' "$T/d/l.jsonl")" 2 \
  && [ "$(jq -s -r --arg d "$D1" '.[]|select(.day==$d)|.last_ts' "$T/d/l.jsonl")" = 2026-10-10T23:59:00Z ]; then
  ok "day split: one entry per UTC day of the requests (1.00 on $D1, 2.00 on $D2)"
else bad "day split: $(cat "$T/d/l.jsonl")"; fi

}
phase_05
phase_06() {
# 6. Idempotent: a second call leaves the ledger bytes unchanged.
cp "$T/d/l.jsonl" "$T/d-before.jsonl"
hk D "$T/d/l.jsonl" SYG_CREDIT_NOW=2030-01-01T00:00:00Z
cmp -s "$T/d/l.jsonl" "$T/d-before.jsonl" && ok "idempotent: second hook call, ledger bytes unchanged" || bad "second call rewrote: $(cat "$T/d/l.jsonl")"
# A missing transcript never wipes recorded entries.
mv "$P/D.jsonl" "$T/D.jsonl.away"
hk D "$T/d/l.jsonl"
cmp -s "$T/d/l.jsonl" "$T/d-before.jsonl" && ok "missing transcript_path: ledger bytes unchanged (entries kept)" || bad "missing transcript wiped: $(cat "$T/d/l.jsonl")"
mv "$T/D.jsonl.away" "$P/D.jsonl"
# A grown transcript replaces the session's entries (absolute values, not added).
uline msg-d3 req-d3 m-a ${D2}T01:00:00Z $M 0 >> "$P/D.jsonl"
hk D "$T/d/l.jsonl"
if [ "$(nlines "$T/d/l.jsonl")" = 2 ] && near "$(jq -s '[.[].cost_usd]|add' "$T/d/l.jsonl")" 4 \
  && [ "$(jq -s --arg d "$D2" '.[]|select(.day==$d)|.requests' "$T/d/l.jsonl")" = 2 ]; then
  ok "grown transcript: entries recomputed (total 4.00, not added to 3.00)"
else bad "grown transcript: $(cat "$T/d/l.jsonl")"; fi

}
phase_06
phase_07() {
local X
# 7. Cross-session dedupe: B (a resume) repeats one of A's requests; it counts once.
{ uline msg-x1 req-x1 m-a ${D1}T09:00:00Z $M 0; uline msg-x2 req-x2 m-a ${D1}T09:10:00Z $M 0; } > "$P/A.jsonl"
{ uline msg-x1 req-x1 m-a ${D1}T09:00:00Z $M 0; uline msg-y1 req-y1 m-a ${D1}T11:00:00Z $M 0; } > "$P/B.jsonl"
X="$T/x/l.jsonl"
hk A "$X"; hk B "$X"; hk A "$X"
if near "$(jq -s '[.[].cost_usd]|add' "$X")" 3 && [ "$(jq -s '[.[].requests]|add' "$X")" = 3 ] \
  && [ "$(jq -s -c '.[]|select(.session_id=="B")|.request_ids' "$X")" = '["req-y1"]' ] \
  && [ "$(jq -s -c '.[]|select(.session_id=="A")|.request_ids' "$X")" = '["req-x1","req-x2"]' ]; then
  ok "cross-session dedupe: B's copy of A's request skipped; 3 requests, 3.00 total"
else bad "cross-session: $(cat "$X")"; fi

}
phase_07
phase_08() {
# 8. Pricing: 5m writes at cacheWrite, 1h writes at 2x input, no cache_creation object
#    -> all writes 5m; cache reads; an [x]-suffixed id resolves to its base row.
{
  uline msg-p1 req-p1 m-a ${D1}T10:00:00Z 0 0 $M $M 0
  uline msg-p2 req-p2 m-a ${D1}T10:01:00Z 0 0 0 0 $M
  printf '{"type":"assistant","timestamp":"%sT10:02:00Z","requestId":"req-p3","message":{"model":"m-a","id":"msg-p3","usage":{"input_tokens":0,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":%s}}}\n' "$D1" "$M"
  uline msg-p4 req-p4 'm-b[1m]' ${D1}T10:03:00Z $M $M
} > "$P/PR.jsonl"
hk PR "$T/pr/l.jsonl"
e=$(cat "$T/pr/l.jsonl")
if near "$(jq .cost_usd <<< "$e")" 23 && near "$(jq '.models["m-a"].cost_usd' <<< "$e")" 5 \
  && near "$(jq '.models["m-b[1m]"].cost_usd' <<< "$e")" 18 \
  && jq -e '.models["m-a"].cache_write_5m_tokens==2000000 and .models["m-a"].cache_write_1h_tokens==1000000
      and .models["m-a"].cache_read_input_tokens==1000000 and .unpriced_models==[]' <<< "$e" > /dev/null; then
  ok "pricing: 5m write 1.25 + read 0.50 + 1h write 2.00 (2x input) + legacy write 1.25 + m-b[1m] 18.00 = 23.00"
else bad "pricing: $e"; fi

}
phase_08
phase_09() {
# 8b. A trailing -YYYYMMDD date resolves to the base row for Claude ids only, after a
#     [...] strip too: claude-a-20251001 (both forms) is priced as claude-a at $1 each,
#     while m-a-20251001 has no row of its own and stays unpriced beside the m-a row.
{ uline msg-dt1 req-dt1 claude-a-20251001 ${D1}T10:00:00Z $M 0; uline msg-dt2 req-dt2 'claude-a-20251001[1m]' ${D1}T10:01:00Z $M 0
  uline msg-dt3 req-dt3 m-a-20251001 ${D1}T10:02:00Z $M 0; } > "$P/DT.jsonl"
hk DT "$T/dt/l.jsonl"
e=$(cat "$T/dt/l.jsonl")
near "$(jq .cost_usd <<< "$e")" 2 && jq -e '.unpriced_models==["m-a-20251001"] and .models["claude-a-20251001"].cost_usd==1
    and .models["claude-a-20251001[1m]"].cost_usd==1 and .models["m-a-20251001"].cost_usd==null' <<< "$e" > /dev/null \
  && ok "pricing: a dated Claude id prices on its base row; a dated non-Claude id is unpriced" || bad "date suffix: $e"

}
phase_09
phase_10() {
# 8c. Unchanged transcripts: the second call reads nothing and never runs price-table;
#     a changed transcript runs it again.
uline msg-c1 req-c1 m-a ${D1}T10:00:00Z $M 0 > "$P/C.jsonl"
: > "$T/pt-calls"
hk C "$T/c/l.jsonl"; n1=$(nlines "$T/pt-calls")
hk C "$T/c/l.jsonl"; n2=$(nlines "$T/pt-calls")
touch -d '+2 seconds' "$T/pt.sh"
hk C "$T/c/l.jsonl"; n2b=$(nlines "$T/pt-calls")
uline msg-c2 req-c2 m-a ${D1}T10:05:00Z $M 0 >> "$P/C.jsonl"
hk C "$T/c/l.jsonl"; n3=$(nlines "$T/pt-calls")
if [ "$n1" = 1 ] && [ "$n2" = 1 ] && [ "$n2b" = 2 ] && [ "$n3" = 3 ] && near "$(jq .cost_usd "$T/c/l.jsonl")" 2 \
  && jq -e '(.sources_sig|length)==2 and ([.sources_sig[][0]]|sort)==([$tp,$pt]|sort)' --arg tp "$P/C.jsonl" --arg pt "$T/pt.sh" "$T/c/l.jsonl" > /dev/null; then
  ok "sources_sig: unchanged files -> price-table not run (1, 1); price stub touched -> run again (2); after an append -> run again (3), cost 2.00"
else bad "sources_sig: calls $n1/$n2/$n2b/$n3 $(cat "$T/c/l.jsonl")"; fi

}
phase_10
phase_11() {
# 8c2. A multi-token override ("sh SCRIPT"): the script token is watched, not just "sh".
printf '[ "$1" = --json ] || exit 9\necho x >> %q\ncat %q\n' "$T/pt2-calls" "$T/prices.json" > "$T/pt2.sh"
: > "$T/pt2-calls"
uline msg-m1 req-m1 m-a ${D1}T10:00:00Z $M 0 > "$P/MT.jsonl"
hk MT "$T/mt/l.jsonl" SYG_CREDIT_PRICE_TABLE_CMD="sh $T/pt2.sh"; m1=$(nlines "$T/pt2-calls")
hk MT "$T/mt/l.jsonl" SYG_CREDIT_PRICE_TABLE_CMD="sh $T/pt2.sh"; m2=$(nlines "$T/pt2-calls")
touch -d '+2 seconds' "$T/pt2.sh"
hk MT "$T/mt/l.jsonl" SYG_CREDIT_PRICE_TABLE_CMD="sh $T/pt2.sh"; m3=$(nlines "$T/pt2-calls")
if [ "$m1" = 1 ] && [ "$m2" = 1 ] && [ "$m3" = 2 ] \
  && jq -e '[.sources_sig[][0]] | index($pt) != null' --arg pt "$T/pt2.sh" "$T/mt/l.jsonl" > /dev/null; then
  ok "sources_sig: override \"sh SCRIPT\" -> script watched: unchanged -> not run (1, 1); touched -> run again (2)"
else bad "sources_sig multi-token: calls $m1/$m2/$m3 $(cat "$T/mt/l.jsonl")"; fi

}
phase_11
phase_12() {
# 8d. A rewrite keeps the ledger's mode; a new ledger gets 0644 less the umask.
want=$(printf '%o' $(( 0644 & ~0$(umask) )))
got_new=$(stat -c %a "$T/c/l.jsonl")
chmod 640 "$T/c/l.jsonl"
uline msg-c3 req-c3 m-a ${D1}T10:06:00Z $M 0 >> "$P/C.jsonl"
hk C "$T/c/l.jsonl"
[ "$got_new" = "$want" ] && [ "$(stat -c %a "$T/c/l.jsonl")" = 640 ] && near "$(jq .cost_usd "$T/c/l.jsonl")" 3 \
  && ok "ledger mode: new ledger $want (0644 & ~umask); chmod 640 survives a rewrite" || bad "mode: new $got_new (want $want), after $(stat -c %a "$T/c/l.jsonl")"

}
phase_12
phase_13() {
# 9. Unpriced model: tokens recorded, cost not added (null), listed.
{ uline msg-u1 req-u1 m-zzz ${D1}T10:00:00Z 500 700; uline msg-u2 req-u2 m-a ${D1}T10:01:00Z $M 0; } > "$P/U.jsonl"
hk U "$T/un/l.jsonl"
e=$(cat "$T/un/l.jsonl")
if near "$(jq .cost_usd <<< "$e")" 1 && jq -e '.unpriced_models==["m-zzz"] and .models["m-zzz"].input_tokens==500
    and .models["m-zzz"].output_tokens==700 and .models["m-zzz"].cost_usd==null and .requests==2' <<< "$e" > /dev/null; then
  ok "unpriced model: tokens recorded, cost null and not added (1.00), listed in unpriced_models"
else bad "unpriced: $e"; fi

}
phase_13
phase_14() {
# 10. Skipped and counted-only lines: <synthetic>, zero tokens, a half-written line;
#     web search/fetch and fast mode are counts, not priced.
{
  uline msg-q1 req-q1 '<synthetic>' ${D1}T10:00:00Z 5 5
  uline msg-q2 req-q2 m-a ${D1}T10:00:01Z 0 0
  uline msg-q3 req-q3 m-a ${D1}T10:00:02Z $M 0 0 0 0 ',"server_tool_use":{"web_search_requests":2,"web_fetch_requests":1},"speed":"fast"'
  printf '%s\n' '{"type":"assistant","message":{"usage":{"input_tok'
  printf '%s\n' '{"type":"user","message":{"content":"no usage here"}}'
} > "$P/Q.jsonl"
err=$(hk Q "$T/q/l.jsonl" 2>&1)
e=$(cat "$T/q/l.jsonl")
if near "$(jq .cost_usd <<< "$e")" 1 && jq -e '.requests==1 and .request_ids==["req-q3"] and (.models|keys)==["m-a"]
    and .models["m-a"].web_search_requests==2 and .models["m-a"].web_fetch_requests==1 and .models["m-a"].fast_requests==1' <<< "$e" > /dev/null \
  && [ "$err" = "api-credit: skipped 1 unparsable transcript line(s)" ]; then
  ok "synthetic and zero-token requests skipped; unparsable line counted on stderr; search/fetch/fast counted, unpriced"
else bad "skips: $e / '$err'"; fi

}
phase_14
phase_15() {
# 11. A failing price table: no write, one stderr line, exit 0.
err=$(payload R | ac SYG_CREDIT_FORCE=1 SYG_CREDIT_LEDGER="$T/pf/l.jsonl" SYG_CREDIT_PRICE_TABLE_CMD="$T/pt-fail.sh" -- hook 2>&1); rc=$?
[ "$rc" = 0 ] && [ ! -e "$T/pf/l.jsonl" ] && [ "$(wc -l <<< "$err" | tr -d ' ')" = 1 ] && grep -q '^api-credit: hook failed:' <<< "$err" \
  && ok "price table failure: exit 0, one stderr line, no ledger write" || bad "price failure: rc=$rc '$err'"
out=$(printf 'not json' | ac SYG_CREDIT_FORCE=1 SYG_CREDIT_LEDGER="$T/pj/l.jsonl" -- hook 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && [ ! -e "$T/pj/l.jsonl" ] && ok "unparsable hook input: exit 0, silent, no write" || bad "bad input: rc=$rc '$out'"

}
phase_15
phase_16() {
# 12. Old-format entries (rounds 1-3: raw_last/run, no source) and a garbage line are
#     kept through a rewrite and summed by balance and daily.
OLD="$T/old/l.jsonl"; mkdir -p "$T/old"
printf '%s\n' '{"session_id":"OLD","day":"2026-10-05","first_ts":"2026-10-05T10:00:00Z","last_ts":"2026-10-05T11:00:00Z","cost_usd":2.5,"raw_last":2.5,"run":"r1","models":["m-old"],"route":"anthropic-api"}' > "$OLD"
printf '%s\n' '{this is not json, keep me' >> "$OLD"
hk R "$OLD"
b=$(ac SYG_CREDIT_LEDGER="$OLD" -- balance --json)
daily=$(ac SYG_CREDIT_LEDGER="$OLD" -- daily --json)
if grep -qxF '{this is not json, keep me' "$OLD" && [ "$(nlines "$OLD")" = 3 ] \
  && grep -F '"session_id": "OLD"' "$OLD" | jq -e '.raw_last==2.5 and .run=="r1" and .models==["m-old"] and .cost_usd==2.5' > /dev/null \
  && near "$(jq .spent_usd <<< "$b")" 3.5 && near "$(jq .total.cost_usd <<< "$daily")" 3.5 \
  && [ "$(jq -c --arg d "$D1" '.days[]|select(.day==$d)|.models' <<< "$daily")" = '["m-a"]' ]; then
  ok "old-format entry and garbage line kept verbatim; balance and daily sum old + new (3.50)"
else bad "old-format: $(cat "$OLD") / $b / $daily"; fi
_pipe_out=$(ac SYG_CREDIT_LEDGER="$OLD" -- daily) && grep -qE '^2026-10-05  \$2\.50  1 sessions  m-old$' <<<"${_pipe_out%%$'\n'*}" \
  && ok "daily text row format" || bad "daily text: $(ac SYG_CREDIT_LEDGER="$OLD" -- daily)"
ac -- balance > /dev/null 2> "$T/err.txt"; rc=$?
[ "$rc" = 2 ] && grep -q SYG_CREDIT_LEDGER "$T/err.txt" && ok "balance without the ledger var: exit 2 naming it" || bad "balance unset: rc=$rc $(cat "$T/err.txt")"

}
phase_16
phase_17() {
# 13. statusline is read-only: it prints the balance with no route test and never writes.
cp "$OLD" "$T/old-before.jsonl"
out=$(payload R | ac SYG_CREDIT_LEDGER="$OLD" -- statusline --json)
new=$(ac SYG_CREDIT_LEDGER="$T/none/l.jsonl" -- statusline --json < /dev/null)
off=$(ac -- statusline --json < /dev/null)
if near "$(jq .spent_usd <<< "$out")" 3.5 && cmp -s "$OLD" "$T/old-before.jsonl" \
  && [ "$(jq .spent_usd <<< "$new")" = 0 ] && [ ! -e "$T/none/l.jsonl" ] && [ -z "$off" ]; then
  ok "statusline --json: read-only balance without a route test; no write; nothing when the ledger var is unset"
else bad "statusline read-only: '$out' / '$new' / '$off'"; fi

# Ledger fixture writer for the balance cases: entry SESSION DAY LAST_TS COST.
cat > "$G" <<'EOF'
{"currency":"USD","grants":[
 {"amount":10,"granted":"2026-10-01","expires":"2026-10-10","kind":"promotional"},
 {"amount":50,"granted":"2026-10-01","note":"purchased"},
 {"amount":0,"granted":"2026-10-01"},
 {"amount":5,"granted":"2026-10-01","tz":"Not/AZone"},
 {"amount":5}
]}
EOF

# A 400-digit cost_usd is an unreadable row: balance skips it and reports the good row's spend.
local bg_out bg_rc
printf '{"session_id":"big-ok","day":"2026-10-05","first_ts":"2026-10-05T10:00:00Z","last_ts":"2026-10-05T10:00:00Z","cost_usd":1,"raw_last":0}\n{"session_id":"big-bad","day":"2026-10-05","first_ts":"2026-10-05T10:00:00Z","last_ts":"2026-10-05T10:00:00Z","cost_usd":1%0399d,"raw_last":0}\n' 0 > "$T/big-cost.jsonl"
bg_out=$(bal "$T/big-cost.jsonl" 2026-10-06T12:00:00Z); bg_rc=$?
if [ "$bg_rc" = 0 ] && near "$(jq .spent_usd <<< "$bg_out")" 1; then
  ok "balance: a 400-digit cost_usd row is skipped; balance exits 0 with the good row's spend (1.00)"
else bad "balance with a 400-digit cost_usd: rc $bg_rc '$bg_out'"; fi

}
phase_17
phase_18() {
# 14. Drawdown: soonest expiry first, then the rest; unused remainder lapses.
entry a 2026-10-05 2026-10-05T12:00:00Z 12 > "$T/b9.jsonl"
b=$(bal "$T/b9.jsonl" 2026-10-06T00:00:00Z)
if near "$(jq .remaining_usd <<< "$b")" 48 && near "$(jq .lapsed_usd <<< "$b")" 0 \
  && [ "$(jq .live_grants <<< "$b")" = 2 ] && [ "$(jq .estimate <<< "$b")" = true ] \
  && [ "$(jq .next_expiry <<< "$b")" = null ] && [ "$(jq .days_left <<< "$b")" = null ] \
  && near "$(jq .granted_total_live <<< "$b")" 60; then
  ok "balance: 12 spent draws the 10 expiring first, then 2: remaining 48 (invalid grants skipped, exhausted grant has no expiry to warn about)"
else bad "balance 14a: $b"; fi
entry a 2026-10-05 2026-10-05T12:00:00Z 4 > "$T/b9c.jsonl"
b=$(bal "$T/b9c.jsonl" 2026-10-06T18:00:00Z)
if near "$(jq .remaining_usd <<< "$b")" 56 && [ "$(jq -r .next_expiry <<< "$b")" = 2026-10-10T00:00:00Z ] && [ "$(jq .days_left <<< "$b")" = 3 ]; then
  ok "balance: next_expiry is the soonest live grant with credit left; days_left floors (3.25 days -> 3)"
else bad "balance 14c: $b"; fi
}
phase_18
phase_19() {
# 14d. Grants with no expiry (bought credit): no next_expiry, no days_left.
echo '{"grants":[{"amount":50,"granted":"2026-10-01"}]}' > "$T/g-noexp.json"
b=$(ac SYG_CREDIT_LEDGER="$T/b9c.jsonl" SYG_CREDIT_GRANTS="$T/g-noexp.json" SYG_CREDIT_NOW=2026-10-06T00:00:00Z -- balance --json)
if near "$(jq .remaining_usd <<< "$b")" 46 && [ "$(jq .next_expiry <<< "$b")" = null ] && [ "$(jq .days_left <<< "$b")" = null ]; then
  ok "balance: a grant without expiry -> remaining 46, next_expiry and days_left null"
else bad "balance 14d: $b"; fi
{ entry a 2026-10-05 2026-10-05T12:00:00Z 4; entry b 2026-10-10 2026-10-10T12:00:00Z 3; } > "$T/b9b.jsonl"
b=$(bal "$T/b9b.jsonl" 2026-10-11T00:00:00Z)
if near "$(jq .lapsed_usd <<< "$b")" 6 && near "$(jq .remaining_usd <<< "$b")" 47 && [ "$(jq .live_grants <<< "$b")" = 1 ] \
  && [ "$(jq .next_expiry <<< "$b")" = null ]; then
  ok "balance: spend 4 before expiry forfeits 6; later spend 3 leaves 47"
else bad "balance 14b: $b"; fi

}
phase_19
phase_20() {
# 15. Overage.
entry a 2026-10-05 2026-10-05T12:00:00Z 70 > "$T/b10.jsonl"
b=$(bal "$T/b10.jsonl" 2026-10-06T00:00:00Z)
txt=$(ac SYG_CREDIT_LEDGER="$T/b10.jsonl" SYG_CREDIT_GRANTS="$G" SYG_CREDIT_NOW=2026-10-06T00:00:00Z -- statusline < /dev/null)
if near "$(jq .overage_usd <<< "$b")" 10 && near "$(jq .remaining_usd <<< "$b")" 0 && [ "$txt" = 'api credit over $10.00 est' ]; then
  ok "overage: 70 against 60 granted -> overage 10, text 'api credit over \$10.00 est'"
else bad "overage: $b / $txt"; fi

}
phase_20
phase_21() {
# 16. No grants file: spend only, never an invented balance.
txt=$(ac SYG_CREDIT_LEDGER="$T/b9.jsonl" SYG_CREDIT_NOW=2026-10-06T00:00:00Z -- statusline < /dev/null)
b=$(ac SYG_CREDIT_LEDGER="$T/b9.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" -- balance --json)
echo 'not json' > "$T/garbled-grants.json"
b2=$(ac SYG_CREDIT_LEDGER="$T/b9.jsonl" SYG_CREDIT_GRANTS="$T/garbled-grants.json" -- balance --json)
if [ "$txt" = 'api $12.00 spent est' ] && [ "$(jq .remaining_usd <<< "$b")" = null ] && [ "$(jq .remaining_usd <<< "$b2")" = null ]; then
  ok "no usable grants file: 'api \$12.00 spent est', remaining null"
else bad "no grants: '$txt' / $b / $b2"; fi

}
phase_21
phase_22() {
# 17. A date-only expiry lapses at 00:00 of that date in the grant's tz.
cat > "$G" <<'EOF'
{"grants":[{"amount":5,"granted":"2026-10-01","expires":"2026-10-10"}]}
EOF
: > "$T/empty.jsonl"
b=$(bal "$T/empty.jsonl" 2026-10-10T00:00:01Z)
b0=$(bal "$T/empty.jsonl" 2026-10-09T23:59:59Z)
cat > "$G" <<'EOF'
{"grants":[{"amount":5,"granted":"2026-10-01","expires":"2026-10-10","tz":"America/New_York"}]}
EOF
bz=$(bal "$T/empty.jsonl" 2026-10-10T00:00:01Z)
if near "$(jq .lapsed_usd <<< "$b")" 5 && near "$(jq .remaining_usd <<< "$b")" 0 \
  && near "$(jq .remaining_usd <<< "$b0")" 5 && near "$(jq .remaining_usd <<< "$bz")" 5; then
  ok "date-only expiry lapses at 00:00:00 in the grant tz (UTC lapsed, 1s earlier live, New_York still live)"
else bad "expiry: $b / $b0 / $bz"; fi

}
phase_22
phase_23() {
# 18. Concurrency: 20 parallel hook calls for 20 sessions all land.
for i in $(seq 1 20); do
  uline "msg-par$i" "req-par$i" m-a 2026-10-12T00:00:00Z $((i * 1000)) 0 > "$P/PAR$i.jsonl"
done
for i in $(seq 1 20); do
  hk "PAR$i" "$T/par/l.jsonl" &
done
wait
if [ "$(nlines "$T/par/l.jsonl")" = 20 ] && [ "$(jq -c . "$T/par/l.jsonl" | wc -l | tr -d ' ')" = 20 ] \
  && [ "$(jq -s '[.[].session_id]|unique|length' "$T/par/l.jsonl")" = 20 ]; then
  ok "20 parallel hook calls: 20 valid lines, 20 distinct sessions"
else bad "concurrency: $(nlines "$T/par/l.jsonl") lines"; fi
[ -z "$(find "$T" -name '*.tmp')" ] \
  && ok "no stray *.tmp files after the parallel and sequential writes" || bad "stray tmp files: $(find "$T" -name '*.tmp')"

}
phase_23
phase_24() {
# 19. Provider balance: cost_report from a loopback mock (SYG_CREDIT_ADMIN_URL) with a
#     fixture admin key. The mock serves $T/cr/<mode>.json (mode read from $T/cr/mode
#     per request; "401" answers 401; "paged" serves paged1 then, for page=p2, paged2
#     ("upaged" the same with upaged1/2 and usage-upaged1/2; "uexhaust" makes the usage
#     report page forever, each next_page new);
#     "loop" always answers has_more with the same next_page), drops buckets before
#     the request's starting_at, and logs path, x-api-key and anthropic-version.
#     A usage_report path serves usage-<mode>.json, answering 404 when that fixture is
#     absent: the phases without one get the usage fetch's ledger fallback, so today's
#     figure stays on the ledger and the basis text is unchanged.
#     A curl wrapper first on PATH logs each argv, so the key's absence there is checked.
mkdir -p "$T/cr" "$T/cbin"
cat > "$T/cr/srv.py" <<'PY'
import json, os, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlsplit
d = sys.argv[1]
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        with open(os.path.join(d, "hits.log"), "a") as f:
            f.write("%s\t%s\t%s\n" % (self.path, self.headers.get("x-api-key", "-"), self.headers.get("anthropic-version", "-")))
        mode = open(os.path.join(d, "mode")).read().strip()
        if mode == "401":
            self.send_response(401); self.send_header("Content-Length", "0"); self.end_headers(); return
        if mode in ("paged", "upaged"):
            mode += "2" if "page=p2" in self.path else "1"
        name = mode + ".json"
        if self.path.startswith("/v1/organizations/usage_report/"):
            if mode == "uexhaust":   # never-ending usage pages, each next_page new: MAX_PAGES runs out
                with open(os.path.join(d, "hits.log")) as f:
                    n = len(f.readlines())
                data = json.dumps({"data": [], "has_more": True, "next_page": "p%d" % n}).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return
            name = "usage-" + name
            if not os.path.exists(os.path.join(d, name)):
                self.send_response(404); self.send_header("Content-Length", "0"); self.end_headers(); return
        data = open(os.path.join(d, name), "rb").read()
        start = parse_qs(urlsplit(self.path).query).get("starting_at", [""])[0]
        try:
            doc = json.loads(data)
            doc["data"] = [b for b in doc["data"] if b.get("starting_at", "") >= start]
            data = json.dumps(doc).encode()
        except (ValueError, KeyError, TypeError, AttributeError):
            pass   # the malformed fixtures are served verbatim
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def log_message(self, *a):
        pass
s = HTTPServer(("127.0.0.1", 0), H)
with open(os.path.join(d, "port.tmp"), "w") as f:
    f.write(str(s.server_port))
os.rename(os.path.join(d, "port.tmp"), os.path.join(d, "port"))
s.serve_forever()
PY
echo ok > "$T/cr/mode"
python3 -I "$T/cr/srv.py" "$T/cr" &
SRV_PID=$!
trap 'kill "$SRV_PID" 2>/dev/null; rm -rf "$T"' EXIT
for _ in $(seq 1 50); do [ -s "$T/cr/port" ] && break; sleep 0.1; done
[ -s "$T/cr/port" ] || { echo "api-credit.probe: mock server did not start"; exit 2; }
CR="http://127.0.0.1:$(cat "$T/cr/port")"
REAL_CURL=$(command -v curl)
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> %q\nexec %q "$@"\n' "$T/cr/argv.log" "$REAL_CURL" > "$T/cbin/curl"
chmod +x "$T/cbin/curl"
: > "$T/cr/hits.log"; : > "$T/cr/argv.log"
# Closed days 10-05..10-08: USD 370.289 + 1000 cents (= 13.70289), a EUR row ignored,
# a bucket without results and one with a non-list results skipped.
cat > "$T/cr/ok.json" <<'EOF'
{"data":[
 {"starting_at":"2026-10-05T00:00:00Z","ending_at":"2026-10-06T00:00:00Z","results":[{"currency":"USD","amount":"370.289","description":"x"}]},
 {"starting_at":"2026-10-06T00:00:00Z","ending_at":"2026-10-07T00:00:00Z"},
 {"starting_at":"2026-10-07T00:00:00Z","ending_at":"2026-10-08T00:00:00Z","results":"nope"},
 {"starting_at":"2026-10-08T00:00:00Z","ending_at":"2026-10-09T00:00:00Z","results":[{"currency":"USD","amount":"1000"},{"currency":"EUR","amount":"999"}]}
],"has_more":false,"next_page":null}
EOF
echo '{"data":[{"starting_at":"2026-10-08T00:00:00Z","ending_at":"2026-10-09T00:00:00Z","results":[{"currency":"USD","amount":"1000000"}]}]}' > "$T/cr/big.json"
echo 'not json' > "$T/cr/nonjson.json"
echo '{"error":"x"}' > "$T/cr/nodata.json"
echo '{"data":[{"starting_at":"2026-10-08T00:00:00Z","ending_at":"2026-10-09T00:00:00Z","results":[{"currency":"USD","amount":"12abc"}]}]}' > "$T/cr/badamount.json"
echo '{"data":[{"starting_at":"2026-10-05T00:00:00Z","ending_at":"2026-10-06T00:00:00Z","results":[{"currency":"USD","amount":"370.289"}]}],"has_more":true,"next_page":"p2"}' > "$T/cr/paged1.json"
echo '{"data":[{"starting_at":"2026-10-08T00:00:00Z","ending_at":"2026-10-09T00:00:00Z","results":[{"currency":"USD","amount":"1000"}]}],"has_more":false}' > "$T/cr/paged2.json"
echo '{"data":[{"starting_at":"2026-10-05T00:00:00Z","ending_at":"2026-10-06T00:00:00Z","results":[{"currency":"USD","amount":"1"}]}],"has_more":true,"next_page":"same"}' > "$T/cr/loop.json"
echo '{"data":[{"starting_at":"2026-10-05T00:00:00Z","ending_at":"2026-10-06T00:00:00Z","results":[{"currency":"USD","amount":"370.289"}]}],"has_more":true,"next_page":null}' > "$T/cr/truncnull.json"
echo '{"data":[{"starting_at":"2026-10-05T00:00:00Z","ending_at":"2026-10-06T00:00:00Z","results":[{"currency":"USD","amount":"370.289"}]}],"has_more":true,"next_page":""}' > "$T/cr/truncempty.json"
echo '{"data":[{"starting_at":"2026-10-07T00:00:00Z","ending_at":"2026-10-08T00:00:00Z","results":[{"currency":"USD","amount":"1000"}]}],"has_more":false}' > "$T/cr/lag.json"
echo '{"data":[],"has_more":false}' > "$T/cr/nobucket.json"
echo '{"data":[{"starting_at":"2026-10-08T00:00:00Z","results":[{"currency":"USD","amount":"100"}]},{"starting_at":"later","results":[{"currency":"USD","amount":"500"}]}],"has_more":false}' > "$T/cr/nostart.json"
echo '{"data":[{"starting_at":"2026-10-08T00:00:00Z","ending_at":"2026-10-09T00:00:00Z","results":[{"currency":"USD","amount":"1E+400"}]}]}' > "$T/cr/inf.json"
echo '{"grants":[{"amount":100,"granted":"2026-10-05","expires":"2026-10-21"}]}' > "$T/g-live.json"
{ entry a 2026-10-06 2026-10-06T12:00:00Z 5; entry b 2026-10-09 2026-10-09T12:00:00Z 2.5; } > "$T/lv.jsonl"
entry a 2026-10-06 2026-10-06T12:00:00Z 5 > "$T/lv-notoday.jsonl"
LNOW=2026-10-09T15:00:00Z
# lv CACHE-DIR CMD... [VAR=value ...]: balance/statusline with the fixture key against the mock.
# The no-key reference: today's ledger estimate (spent 5 + 2.5, remaining 92.50).
nk=$(ac SYG_CREDIT_LEDGER="$T/lv.jsonl" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_NOW="$LNOW" -- balance --json)
nkt=$(ac SYG_CREDIT_LEDGER="$T/lv.jsonl" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_NOW="$LNOW" -- statusline < /dev/null)
nkb=$(ac SYG_CREDIT_LEDGER="$T/lv.jsonl" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_NOW="$LNOW" -- balance)
nke=$(ac SYG_CREDIT_LEDGER="$T/lv.jsonl" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_NOW="$LNOW" ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_URL="$CR" -- balance --json)
if [ "$nk" = '{"currency": "USD", "days_left": 11, "estimate": true, "granted_total_live": 100.0, "lapsed_usd": 0.0, "live_grants": 1, "next_expiry": "2026-10-21T00:00:00Z", "overage_usd": 0.0, "remaining_by_kind": {"unspecified": 92.5}, "remaining_usd": 92.5, "spent_usd": 7.5}' ] \
  && [ "$nkt" = 'api credit $92.50 est (exp 10-21, 11d)' ] \
  && [ "$nkb" = $'api credit $92.50 est (exp 10-21, 11d)\nspent $7.50, lapsed $0.00, overage $0.00 (estimate)' ] \
  && [ "$nke" = "$nk" ] && [ "$(hits)" = 0 ]; then
  ok "provider: no key (or an empty one) -> today's ledger output byte for byte, no new fields, no request"
else bad "provider no-key: '$nk' / '$nkt' / '$nkb' / '$nke' / hits $(hits)"; fi

}
phase_24
phase_25() {
local cf
# 19a. Live ok: spent and remaining from one family (13.70289 closed days + 2.50 today).
#      estimate=false: lv-exact gives the ledger a row on the as_of day (10-08) that
#      matches the provider bucket, so no settle-window day runs provider-above-ledger.
{ entry a 2026-10-06 2026-10-06T12:00:00Z 5; entry m 2026-10-08 2026-10-08T12:00:00Z 10; entry b 2026-10-09 2026-10-09T12:00:00Z 2.5; } > "$T/lv-exact.jsonl"
b=$(lv ok balance --json SYG_CREDIT_LEDGER="$T/lv-exact.jsonl")
txt=$(lv ok statusline SYG_CREDIT_LEDGER="$T/lv-exact.jsonl" < /dev/null)
if near "$(jq .spent_usd <<< "$b")" 16.20289 && near "$(jq .remaining_usd <<< "$b")" 83.79711 \
  && jq -e '.source=="provider" and .estimate==false and .provider_unrecorded_days==0 and .provider_as_of=="2026-10-08" and .ledger_bridge_days==1
      and .overage_usd==0 and .next_expiry=="2026-10-21T00:00:00Z" and .days_left==11 and .live_grants==1' <<< "$b" > /dev/null; then
  ok "provider: live ok -> spent 16.20289 (13.70289 provider + 2.50 today), remaining 83.79711, source provider, as of 2026-10-08, exact (ledger matches the provider on the settle-window day)"
else bad "provider live ok: $b"; fi
[ "$txt" = 'api credit $83.80 (exp 10-21, 11d)' ] \
  && ok "provider: text 'api credit \$83.80 (exp 10-21, 11d)' (exact: no est, no as-of day)" || bad "provider text: '$txt'"
req=$(head -n 1 "$T/cr/hits.log")
[ "$req" = $'/v1/organizations/cost_report?starting_at=2026-10-05T00:00:00Z&ending_at=2026-10-09T00:00:00Z&group_by[]=description&limit=31\tfixture-admin-key\t2023-06-01' ] \
  && ok "provider: request window [earliest live grant day, start of today), group_by description, x-api-key and anthropic-version headers" || bad "provider request: '$req'"
cf="$T/cache-ok/claude-statusline/api-credit-live.json"
if [ "$(hits)" = 2 ] && ! grep -q fixture-admin-key "$T/cr/argv.log" && ! grep -q fixture-admin-key "$cf" \
  && [ "$(jq -r 'keys[0]' "$cf" | cut -d' ' -f1)" = "$(printf '%s' fixture-admin-key | cache_ident)" ] \
  && { _pipe_out=$(grep -v "http://127.0.0.1:" "$T/cr/argv.log"); [ $? -le 1 ] && ! grep -q . <<<"$_pipe_out"; }; then
  ok "provider: the cost family made one request (the statusline call reused the cache) and the usage family's one request is its 404 fallback; key absent from curl argv and from the cache (cache key holds an HMAC of the id); every URL loopback"
else bad "provider key hygiene: hits $(hits) / argv $(cat "$T/cr/argv.log") / cache $(cat "$cf")"; fi
b=$(lv ok balance SYG_CREDIT_LEDGER="$T/lv-exact.jsonl")
[ "$b" = $'api credit $83.80 (exp 10-21, 11d)\nspent $16.20, lapsed $0.00, overage $0.00 (provider through 2026-10-08; today from the ledger)' ] \
  && ok "provider: balance text second line names the provider basis (no suffix: 0 unrecorded days)" || bad "provider balance text: '$b'"

}
phase_25
phase_25b() {
# 19a2. Direct control for the settle-window predicate: the provider figure equals the
#       ledger on the as_of day (10-08: 10.00 both) and a provider-above-ledger day
#       OUTSIDE the window (10-05: provider 5.00, no ledger row) must not mark ->
#       estimate false, provider_unrecorded_days 0, no basis suffix, no "est". A
#       comparison that drops the EPS (>= on raw figures), compares against the
#       wrong day, or counts outside the window would mark here.
echo '{"data":[{"starting_at":"2026-10-05T00:00:00Z","ending_at":"2026-10-06T00:00:00Z","results":[{"currency":"USD","amount":"500"}]},{"starting_at":"2026-10-08T00:00:00Z","ending_at":"2026-10-09T00:00:00Z","results":[{"currency":"USD","amount":"1000"}]}],"has_more":false}' > "$T/cr/exactctl.json"
{ entry m 2026-10-08 2026-10-08T12:00:00Z 10; } > "$T/lv-exact-ctl.jsonl"
echo exactctl > "$T/cr/mode"; : > "$T/cr/hits.log"
b=$(lv exactctl balance --json SYG_CREDIT_LEDGER="$T/lv-exact-ctl.jsonl")
txt=$(lv exactctl balance SYG_CREDIT_LEDGER="$T/lv-exact-ctl.jsonl")
stxt=$(lv exactctl statusline SYG_CREDIT_LEDGER="$T/lv-exact-ctl.jsonl" < /dev/null)
echo ok > "$T/cr/mode"
if jq -e '.source=="provider" and .estimate==false and .provider_unrecorded_days==0 and .provider_unsettled_days==0 and .provider_as_of=="2026-10-08"' <<< "$b" > /dev/null \
  && near "$(jq .spent_usd <<< "$b")" 15.0 && near "$(jq .remaining_usd <<< "$b")" 85.0 \
  && [ "$(head -n 1 <<< "$txt")" = 'api credit $85.00 (exp 10-21, 11d)' ] \
  && [ "$(sed -n 2p <<< "$txt")" = 'spent $15.00, lapsed $0.00, overage $0.00 (provider through 2026-10-08; today from the ledger)' ] \
  && [ "$stxt" = 'api credit $85.00 (exp 10-21, 11d)' ]; then
  ok "direct control: provider == ledger on the as_of day and a provider>ledger day outside the window -> estimate false, unrecorded 0, no basis suffix, no est"
else bad "direct control: $b / '$(head -n 1 <<< "$txt")' / '$(sed -n 2p <<< "$txt")' / '$stxt'"; fi

}
phase_25b
phase_26() {
# 19b. TTL: inside 300 s no second request; past it, a refetch; a corrupt cache is refetched.
: > "$T/cr/hits.log"
lv ttl balance --json > /dev/null; lv ttl balance --json SYG_CREDIT_NOW=2026-10-09T15:04:59Z > /dev/null; t1=$(hits)
lv ttl balance --json SYG_CREDIT_NOW=2026-10-09T15:05:00Z > /dev/null; t2=$(hits)
echo garbage > "$T/cache-ttl/claude-statusline/api-credit-live.json"
b=$(lv ttl balance --json SYG_CREDIT_NOW=2026-10-09T15:05:00Z); t3=$(hits)
[ "$t1" = 2 ] && [ "$t2" = 4 ] && [ "$t3" = 5 ] && jq -e '.source=="provider"' <<< "$b" > /dev/null \
  && ok "provider TTL: second call at +299 s -> no request (2: cost + usage); at +300 s -> both families refetch (4); corrupt cost cache -> cost refetches (5; the usage cache is a separate file, untouched)" \
  || bad "provider TTL: hits $t1/$t2/$t3 $b"

}
phase_26
phase_26b() {
# 19b3. Migration: a live cache whose only entry is an old-format ident (a bare
#       64-hex key digest, the pre-HMAC shape) with a valid record is a miss:
#       the window refetches and the file gains the HMAC ident key (the stale
#       old-format entry may remain; eviction is not asserted here).
: > "$T/cr/hits.log"; : > "$T/cr/argv.log"
lv legacy balance --json > /dev/null
okf="$T/cache-legacy/claude-statusline/api-credit-live.json"
ck=$(jq -r 'keys[0]' "$okf"); rec=$(jq -c '.[keys[0]]' "$okf")
want_hmac=$(printf '%s' fixture-admin-key | cache_ident)
oldk=$(python3 -I -B -c 'import hashlib; print(hashlib.sha256(b"fixture-admin-key").hexdigest())')" $(cut -d' ' -f2- <<< "$ck")"
jq -c --arg k "$oldk" --argjson r "$rec" '{$k: $r}' "$okf" > "$okf.new" && mv "$okf.new" "$okf"
: > "$T/cr/hits.log"; : > "$T/cr/argv.log"
b=$(lv legacy balance --json); m1=$(hits)
if [ "$m1" = 1 ] && jq -e '.source=="provider"' <<< "$b" > /dev/null \
  && jq -e --arg w "$want_hmac" 'any(keys[]; startswith($w + " "))' "$okf" > /dev/null; then
  ok "live-cache migration: an old-format ident (bare key digest) with a valid record is a miss -> refetch (1) and the HMAC ident key written; stale entry may remain"
else bad "live-cache migration: hits $m1 / $b / cache $(cat "$okf" 2>/dev/null)"; fi

}
phase_26b
phase_27() {
# 19b2. A failure is cached too: a 401, then +60 s -> no request, still the labeled
#       fallback; past 300 s -> refetch, and a success overwrites the failed record.
echo 401 > "$T/cr/mode"; : > "$T/cr/hits.log"
lv neg balance --json > /dev/null; n1=$(hits)
b=$(lv neg balance --json SYG_CREDIT_NOW=2026-10-09T15:01:00Z); n2=$(hits)
txt=$(lv neg statusline SYG_CREDIT_NOW=2026-10-09T15:01:00Z < /dev/null); n3=$(hits)
echo ok > "$T/cr/mode"
b2=$(lv neg balance --json SYG_CREDIT_NOW=2026-10-09T15:05:00Z); n4=$(hits)
lv neg balance --json SYG_CREDIT_NOW=2026-10-09T15:06:00Z > /dev/null; n5=$(hits)
if [ "$n1" = 1 ] && [ "$n2" = 1 ] && [ "$n3" = 1 ] && [ "$n4" = 3 ] && [ "$n5" = 3 ] \
  && [ "$(jq -c 'del(.source, .provider_as_of, .provider_window_start, .ledger_bridge_days, .today_source, .today_spend_usd)' <<< "$b")" = "$(jq -c . <<< "$nk")" ] \
  && jq -e '.source=="ledger" and .estimate==true and .today_source=="ledger" and .today_spend_usd==2.5' <<< "$b" > /dev/null && [ "$txt" = "$nkt" ] \
  && jq -e '.source=="provider" and .today_source=="ledger"' <<< "$b2" > /dev/null; then
  ok "provider failure cache: 401 then +60 s -> no request (hits 1: the failed cost fetch runs no usage fetch), labeled ledger fallback with today_source ledger; +300 s -> cost refetch succeeds and the usage fetch runs once (hits 3: cost + the usage 404 fallback), cost success overwrites, today stays on the ledger"
else bad "provider failure cache: hits $n1/$n2/$n3/$n4/$n5 / $b / '$txt' / $b2"; fi

}
phase_27
phase_28() {
# 19c. Today bridge: without today's ledger entries, spent is the provider sum alone.
b=$(lv nobridge balance --json SYG_CREDIT_LEDGER="$T/lv-notoday.jsonl")
near "$(jq .spent_usd <<< "$b")" 13.70289 && near "$(jq .remaining_usd <<< "$b")" 86.29711 && jq -e '.ledger_bridge_days==0' <<< "$b" > /dev/null \
  && ok "provider bridge: no ledger spend today -> spent 13.70289, bridge days 0 (today's 2.50 is added only when present)" || bad "provider bridge: $b"

}
phase_28
phase_29() {
# 19c2. A lagging provider: every ledger day after the last bucket is bridged.
{ entry a 2026-10-07 2026-10-07T12:00:00Z 4; entry b 2026-10-08 2026-10-08T12:00:00Z 5; entry c 2026-10-09 2026-10-09T12:00:00Z 2.5; } > "$T/lv-lag.jsonl"
echo lag > "$T/cr/mode"
b=$(lv lag balance --json SYG_CREDIT_LEDGER="$T/lv-lag.jsonl")
near "$(jq .spent_usd <<< "$b")" 17.5 && jq -e '.source=="provider" and .provider_as_of=="2026-10-07" and .ledger_bridge_days==2' <<< "$b" > /dev/null \
  && ok "provider bridge: last bucket 10-07 -> spent 10.00 + 10-08's 5.00 + 10-09's 2.50 (10-07's ledger 4.00 not added), bridge days 2" \
  || bad "provider lag bridge: $b"
echo nobucket > "$T/cr/mode"
b=$(lv nobucket balance --json)
near "$(jq .spent_usd <<< "$b")" 7.5 && jq -e '.source=="provider" and .provider_as_of=="2026-10-04" and .ledger_bridge_days==2' <<< "$b" > /dev/null \
  && ok "provider bridge: no dated bucket -> as of 10-04 (the day before the window), the whole window bridged (spent 7.50, bridge days 2)" \
  || bad "provider no-bucket bridge: $b"
echo ok > "$T/cr/mode"

}
phase_29
phase_30() {
# 19c3. The window starts at the earliest LIVE grant (a lapsed one is skipped), floored
#       to 00:00 UTC whatever the grant's tz.
echo '{"grants":[{"amount":50,"granted":"2026-10-01","expires":"2026-10-05"},{"amount":100,"granted":"2026-10-06","expires":"2026-10-21"}]}' > "$T/g-lapse.json"
: > "$T/cr/hits.log"
b=$(lv lapse balance --json SYG_CREDIT_GRANTS="$T/g-lapse.json")
case "$(head -n 1 "$T/cr/hits.log")" in
  *'starting_at=2026-10-06T00:00:00Z&'*) req_ok=1 ;; *) req_ok=0 ;; esac
[ "$req_ok" = 1 ] && near "$(jq .spent_usd <<< "$b")" 12.5 && near "$(jq .remaining_usd <<< "$b")" 87.5 \
  && jq -e '.source=="provider" and .live_grants==1' <<< "$b" > /dev/null \
  && ok "provider window: lapsed 10-01..10-05 grant + live 10-06 grant -> starting_at 10-06, spent 10.00 + 2.50 (no 10-05 bucket), remaining 87.50 of the live 100" \
  || bad "provider lapsed window: $(head -n 1 "$T/cr/hits.log") / $b"
echo '{"grants":[{"amount":100,"granted":"2026-10-05","expires":"2026-10-21","tz":"America/New_York"}]}' > "$T/g-ny.json"
: > "$T/cr/hits.log"
lv ny balance --json SYG_CREDIT_GRANTS="$T/g-ny.json" > /dev/null
case "$(head -n 1 "$T/cr/hits.log")" in
  *'starting_at=2026-10-05T00:00:00Z&'*) ok "provider window: a 2026-10-05 America/New_York grant (04:00Z) -> starting_at floored to 2026-10-05T00:00:00Z" ;;
  *) bad "provider tz floor: $(head -n 1 "$T/cr/hits.log")" ;; esac

}
phase_30
phase_31() {
# 19c4. A key with CR or LF is no usable key: the no-key output, no request.
: > "$T/cr/hits.log"
b=$(lv crlf balance --json ANTHROPIC_ADMIN_API_KEY=$'bad\nkey')
b2=$(lv crlf2 balance --json ANTHROPIC_ADMIN_API_KEY=$'bad\rkey')
[ "$b" = "$nk" ] && [ "$b2" = "$nk" ] && [ "$(hits)" = 0 ] \
  && ok "provider: a key containing LF or CR -> today's no-key output byte for byte, no request" || bad "provider crlf key: $b / $b2 / hits $(hits)"

}
phase_31
phase_32() {
# 19d. Overage on the provider path: one family, clamped remaining.
echo big > "$T/cr/mode"
b=$(lv big balance --json); txt=$(lv big statusline < /dev/null)
near "$(jq .spent_usd <<< "$b")" 10002.5 && near "$(jq .remaining_usd <<< "$b")" 0 && near "$(jq .overage_usd <<< "$b")" 9902.5 \
  && [ "$txt" = 'api credit over $9902.50 est' ] \
  && ok "provider overage: spent 10002.50 against 100 -> remaining 0, overage 9902.50, labeled text (est: unrecorded day)" || bad "provider overage: $b / '$txt'"

}
phase_32
phase_33() {
# 19e. Pages: has_more/next_page followed, both summed.
echo paged > "$T/cr/mode"; : > "$T/cr/hits.log"
b=$(lv paged balance --json)
near "$(jq .spent_usd <<< "$b")" 16.20289 && [ "$(hits)" = 3 ] && grep -q 'page=p2' "$T/cr/hits.log" && jq -e '.provider_as_of=="2026-10-08"' <<< "$b" > /dev/null \
  && ok "provider pages: next_page followed (2 cost requests), sum 13.70289 + 2.50; the usage family's 404 fallback adds 1" || bad "provider pages: $b / $(cat "$T/cr/hits.log")"
echo loop > "$T/cr/mode"; : > "$T/cr/hits.log"
b=$(lv loop balance --json)
[ "$(hits)" -le 3 ] && jq -e '.source=="ledger" and .estimate==true and .spent_usd==7.5' <<< "$b" > /dev/null \
  && ok "provider pages: the same next_page again -> stop after $(hits) requests (not 20), labeled ledger fallback" \
  || bad "provider page loop: hits $(hits) / $b"

}
phase_33
phase_34() {
# 19f. Every failure falls back to the ledger estimate, labeled; never a non-zero exit.
fb=""
for m in 401 nonjson nodata badamount inf nostart; do
  echo "$m" > "$T/cr/mode"
  b=$(lv "fb-$m" balance --json); rc=$?
  txt=$(lv "fb-$m" statusline < /dev/null)
  if [ "$rc" = 0 ] && [ "$(jq -c 'del(.source, .provider_as_of, .provider_window_start, .ledger_bridge_days, .today_source, .today_spend_usd)' <<< "$b")" = "$(jq -c . <<< "$nk")" ] \
    && jq -e '.source=="ledger" and .estimate==true and .provider_as_of==null and .ledger_bridge_days==null and .today_source=="ledger"' <<< "$b" > /dev/null \
    && [ "$txt" = "$nkt" ]; then :; else fb="$fb $m:$b:'$txt'"; fi
done
echo ok > "$T/cr/mode"
b=$(lv fb-down balance --json SYG_CREDIT_ADMIN_URL=http://127.0.0.1:9); rc=$?
[ "$rc" = 0 ] && jq -e '.source=="ledger" and .spent_usd==7.5 and .remaining_usd==92.5' <<< "$b" > /dev/null || fb="$fb refused:$b"
[ -z "$fb" ] && ok "provider fallback: 401, non-JSON, no data array, bad amount, a non-finite sum, a bucket with amounts but no starting_at, refused connection -> ledger estimate (spent 7.50, remaining 92.50), source ledger, exit 0" \
  || bad "provider fallback:$fb"

}
phase_34
# TASK-518 U1-U4 (AC#1-4): today's spend from the Admin hourly usage report.
# Globals from phase_24: LNOW pins the fixture's today,
# g-live.json grant 100 10-05..10-21, lv.jsonl a=10-06 5 / b=10-09 2.5,
# price stub m-a input 1/output 2/cacheRead 0.5/cacheWrite 1.25 per M
# (1h writes 2x input). Each phase: own cache dirs, truncates hits.log at
# start, restores mode ok at end. The usage family is an independent lock+cache:
# each keyed balance gains +1 hit per distinct usage window fetch, failures
# cached with the same TTL discipline (LIVE_TTL 300s) as the cost family.
phase_u1() {
local u1j u1t u1line u1basis h1 rc
# U1 AC#1: today's figure from the usage report; closed days stay on cost_report.
echo uok > "$T/cr/mode"; : > "$T/cr/hits.log"
cp "$T/cr/ok.json" "$T/cr/uok.json"
cat > "$T/cr/usage-uok.json" <<'EOF'
{"data":[{"starting_at":"2026-10-09T00:00:00Z","ending_at":"2026-10-10T00:00:00Z","results":[{"uncached_input_tokens":1000000,"cache_creation":{"ephemeral_5m_input_tokens":1000000,"ephemeral_1h_input_tokens":1000000},"cache_read_input_tokens":2000000,"output_tokens":500000,"server_tool_use":{"web_search_requests":0},"model":"m-a","api_key_id":"k1","workspace_id":"w1","account_id":"a1","service_account_id":null,"service_tier":"standard","context_window":"standard","inference_geo":"global","speed":"standard"}]}],"has_more":false,"next_page":null}
EOF
u1j=$(lv uok balance --json); rc=$?
u1t=$(lv uok balance)
lv uok statusline < /dev/null > /dev/null
h1=$(hits)
u1line=$(sed -n 2p "$T/cr/hits.log")
u1basis=$(sed -n 2p <<< "$u1t")
if [ "$rc" = 0 ] && [ "$(hits)" = 2 ] \
  && [[ "$(sed -n 1p "$T/cr/hits.log")" == *'/v1/organizations/cost_report?'* ]] \
  && [ "$u1line" = $'/v1/organizations/usage_report/messages?starting_at=2026-10-09T00:00:00Z&ending_at=2026-10-10T00:00:00Z&bucket_width=1h&group_by[]=model&limit=24\tfixture-admin-key\t2023-06-01' ] \
  && jq -e '.today_source=="usage_report" and .today_spend_usd==6.25 and .estimate==true and .today_unpriced_models==[]' <<< "$u1j" > /dev/null \
  && near "$(jq .spent_usd <<< "$u1j")" 19.95289 \
  && [ "$u1basis" = 'spent $19.95, lapsed $0.00, overage $0.00 (provider through 2026-10-08; today from the usage report; provider spend without ledger rows on 1 day(s))' ] \
  && [ "$(hits)" = "$h1" ] \
  && [ -s "$T/cache-uok/claude-statusline/api-credit-live-usage.json" ] \
  && [ -s "$T/cache-uok/claude-statusline/api-credit-live.json" ] \
  && jq -e 'to_entries | length == 1 and .[0].value.spent == "6.25"' "$T/cache-uok/claude-statusline/api-credit-live-usage.json" > /dev/null; then
  ok 'U1: today'"'"'s figure from the usage report (1h buckets priced per model: $6.25), closed days stay on cost_report, the basis names today'"'"'s source, the statusline follow-up adds 0 hits, and the usage cache file holds its own record beside the cost one'
else bad "U1: rc=$rc hits=$(hits) line2='$u1line' / $u1j / '$u1basis'"; fi
echo ok > "$T/cr/mode"
}
phase_u1
phase_u2() {
local m j rc txt h1 h2 u2reqs want_reqs want_hits u2basis
# U2 AC#2: any usage fetch failure leaves today'"'"'s figure on the ledger; the
# command never fails; the failure is cached (no re-fetch within TTL). Three
# failure kinds, separate cache dirs: HTTP error, bad shape, repeated next_page.
for m in u404 ubad uloop; do
  echo "$m" > "$T/cr/mode"; : > "$T/cr/hits.log"
  cp "$T/cr/ok.json" "$T/cr/$m.json"
  case "$m" in
    ubad) cat > "$T/cr/usage-ubad.json" <<'EOF'
{"data":[{"starting_at":"2026-10-09T00:00:00Z","ending_at":"2026-10-10T00:00:00Z","results":[{"uncached_input_tokens":"1000","cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0},"cache_read_input_tokens":0,"output_tokens":0,"model":"m-a"}]}],"has_more":false,"next_page":null}
EOF
    ;; uloop) cat > "$T/cr/usage-uloop.json" <<'EOF'
{"data":[{"starting_at":"2026-10-09T00:00:00Z","ending_at":"2026-10-10T00:00:00Z","results":[{"uncached_input_tokens":1000000,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0},"cache_read_input_tokens":0,"output_tokens":0,"model":"m-a"}]}],"has_more":true,"next_page":"same"}
EOF
    ;;
  esac
  # u404: usage-u404.json deliberately absent -> the mock answers 404.
  j=$(lv "$m" balance --json); rc=$?
  txt=$(lv "$m" balance)
  h1=$(hits)
  lv "$m" balance --json > /dev/null   # the failure is cached: no re-fetch
  h2=$(hits)
  u2reqs=$(grep -c 'usage_report' "$T/cr/hits.log")
  case "$m" in uloop) want_reqs=2; want_hits=3;; *) want_reqs=1; want_hits=2;; esac
  u2basis=$(sed -n 2p <<< "$txt")
  if [ "$rc" = 0 ] && [ "$h1" = "$want_hits" ] && [ "$h2" = "$want_hits" ] \
    && [ "$u2reqs" = "$want_reqs" ] \
    && jq -e '.today_source=="ledger" and .today_spend_usd==2.5' <<< "$j" > /dev/null \
    && [ "$u2basis" = 'spent $16.20, lapsed $0.00, overage $0.00 (provider through 2026-10-08; today from the ledger; provider spend without ledger rows on 1 day(s))' ]; then
    ok "U2/$m: usage fetch failure -> today's figure stays on the ledger (\$2.50), exit 0, the basis names the ledger for today, and the failure is cached (second call: 0 new hits)"
  else bad "U2/$m: rc=$rc h=$h1/$h2 reqs=$u2reqs / $j / '$u2basis'"; fi
done
echo ok > "$T/cr/mode"
}
phase_u2
phase_u3() {
local u3j
# U3 AC#3: an unpriced model in the usage report adds no cost, records its
# tokens, and is listed (mirrors the hook's unpriced_models); the estimate
# labeling stays honest (true here via the unrecorded settle day).
echo uunpriced > "$T/cr/mode"; : > "$T/cr/hits.log"
cp "$T/cr/ok.json" "$T/cr/uunpriced.json"
cat > "$T/cr/usage-uunpriced.json" <<'EOF'
{"data":[{"starting_at":"2026-10-09T00:00:00Z","ending_at":"2026-10-10T00:00:00Z","results":[{"uncached_input_tokens":2000000,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0},"cache_read_input_tokens":0,"output_tokens":0,"model":"m-a"},{"uncached_input_tokens":500000,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0},"cache_read_input_tokens":0,"output_tokens":0,"model":"m-z"}]}],"has_more":false,"next_page":null}
EOF
u3j=$(lv uunpriced balance --json)
if jq -e '.today_source=="usage_report" and .today_spend_usd==2 and .today_unpriced_models==["m-z"] and .estimate==true' <<< "$u3j" > /dev/null \
  && near "$(jq .spent_usd <<< "$u3j")" 15.70289; then
  ok 'U3: an unpriced model adds no cost (today_spend_usd is the priced part only), is listed in today_unpriced_models, and the estimate labeling stays honest'
else bad "U3: $u3j"; fi
echo ok > "$T/cr/mode"
}
phase_u3
phase_u4() {
local u4j u4c
# U4 AC#4 (task-459 L162.1): settled_days takes a cent-level tolerance — sub-cent
# rounding noise no longer counts as unsettled/unrecorded; material deltas still
# mark. usettle: provider 10-07 $10.00 / 10-08 $10.0001 vs ledger 10.001 / 10.00
# (the RED-before-fix row: pre-fix unsettled 1 + unrecorded 1, estimate true).
# ucent control: material $0.01 deltas both directions still mark.
echo usettle > "$T/cr/mode"; : > "$T/cr/hits.log"
cat > "$T/cr/usettle.json" <<'EOF'
{"data":[
 {"starting_at":"2026-10-07T00:00:00Z","ending_at":"2026-10-08T00:00:00Z","results":[{"currency":"USD","amount":"1000.0"}]},
 {"starting_at":"2026-10-08T00:00:00Z","ending_at":"2026-10-09T00:00:00Z","results":[{"currency":"USD","amount":"1000.1"}]}
],"has_more":false,"next_page":null}
EOF
{ entry a 2026-10-07 2026-10-07T12:00:00Z 10.001; entry b 2026-10-08 2026-10-08T12:00:00Z 10.00; } > "$T/lv-usettle.jsonl"
u4j=$(lv usettle balance --json SYG_CREDIT_LEDGER="$T/lv-usettle.jsonl")
echo ucent > "$T/cr/mode"
cat > "$T/cr/ucent.json" <<'EOF'
{"data":[
 {"starting_at":"2026-10-07T00:00:00Z","ending_at":"2026-10-08T00:00:00Z","results":[{"currency":"USD","amount":"1000.0"}]},
 {"starting_at":"2026-10-08T00:00:00Z","ending_at":"2026-10-09T00:00:00Z","results":[{"currency":"USD","amount":"1001.0"}]}
],"has_more":false,"next_page":null}
EOF
{ entry a 2026-10-07 2026-10-07T12:00:00Z 10.01; entry b 2026-10-08 2026-10-08T12:00:00Z 10.00; } > "$T/lv-ucent.jsonl"
u4c=$(lv ucent balance --json SYG_CREDIT_LEDGER="$T/lv-ucent.jsonl")
if jq -e '.estimate==false and .provider_unsettled_days==0 and .provider_unrecorded_days==0' <<< "$u4j" > /dev/null \
  && near "$(jq .spent_usd <<< "$u4j")" 20.001 \
  && jq -e '.estimate==true and .provider_unsettled_days==1 and .provider_unrecorded_days==1' <<< "$u4c" > /dev/null \
  && near "$(jq .spent_usd <<< "$u4c")" 20.02; then
  ok 'U4: settled_days cent tolerance — sub-cent provider/ledger deltas no longer mark (estimate false, 0/0), material $0.01 deltas still mark (estimate true, 1/1)'
else bad "U4: settle=$u4j / control=$u4c"; fi
echo ok > "$T/cr/mode"
}
phase_u4
phase_u4b() {
local j
# U4b (L2): a settle-window ledger win that rounds to under one cent keeps the
# provider figure as the day's amount, so the balance replay and the month sum
# agree. usub: provider 10-07 / 10-08 both $10.00; ledger 10-07 $10.004 (+$0.004).
echo usub > "$T/cr/mode"; : > "$T/cr/hits.log"
cat > "$T/cr/usub.json" <<'EOF'
{"data":[
 {"starting_at":"2026-10-07T00:00:00Z","ending_at":"2026-10-08T00:00:00Z","results":[{"currency":"USD","amount":"1000.0"}]},
 {"starting_at":"2026-10-08T00:00:00Z","ending_at":"2026-10-09T00:00:00Z","results":[{"currency":"USD","amount":"1000.0"}]}
],"has_more":false,"next_page":null}
EOF
{ entry a 2026-10-07 2026-10-07T12:00:00Z 10.004; entry b 2026-10-08 2026-10-08T12:00:00Z 10.00; } > "$T/lv-usub.jsonl"
j=$(lv usub balance --month --json SYG_CREDIT_LEDGER="$T/lv-usub.jsonl")
if jq -e '.estimate==false and .provider_unsettled_days==0' <<< "$j" > /dev/null \
  && near "$(jq .spent_usd <<< "$j")" 20 && near "$(jq .month_spend_usd <<< "$j")" 20; then
  ok 'U4b: a sub-cent ledger win on a settle-window day keeps the provider amount (spent_usd 20.00 = month_spend_usd 20.00, not 20.004), estimate false'
else bad "U4b: $j"; fi
echo ok > "$T/cr/mode"
}
phase_u4b
phase_u5() {
local j
# U5: anchored_balance with the anchor on an EARLIER day than today and a usage
# figure: today's ledger entries are replaced by the usage figure (one event at
# now), `used` (ledger_bridge_days) counts only ledger days. Anchor 50 at 10-12
# 12:00 (1.00 of the day's ledger before it); provider 10-12 5.00, 10-13 3.00;
# today 10-14 ledger 1.50, usage $2.00 (1M input + 0.5M output of m-a).
cat > "$T/cr/uanc.json" <<'EOF'
{"data":[{"starting_at":"2026-10-12T00:00:00Z","ending_at":"2026-10-13T00:00:00Z","results":[{"currency":"USD","amount":"500"}]},{"starting_at":"2026-10-13T00:00:00Z","ending_at":"2026-10-14T00:00:00Z","results":[{"currency":"USD","amount":"300"}]}],"has_more":false}
EOF
cat > "$T/cr/usage-uanc.json" <<'EOF'
{"data":[{"starting_at":"2026-10-14T00:00:00Z","ending_at":"2026-10-15T00:00:00Z","results":[{"uncached_input_tokens":1000000,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0},"cache_read_input_tokens":0,"output_tokens":500000,"model":"m-a"}]}],"has_more":false,"next_page":null}
EOF
mkdir -p "$T/anc"
{ entry a 2026-10-12 2026-10-12T10:00:00Z 1; entry b 2026-10-12 2026-10-12T14:00:00Z 2
  entry c 2026-10-13 2026-10-13T12:00:00Z 2.5; entry d 2026-10-14 2026-10-14T12:00:00Z 1.5; } > "$T/anc/u5.jsonl"
ac SYG_CREDIT_LEDGER="$T/anc/u5.jsonl" SYG_CREDIT_NOW=2026-10-14T15:00:00Z -- calibrate 50 --at 2026-10-12T12:00:00Z > /dev/null 2>&1
echo uanc > "$T/cr/mode"; : > "$T/cr/hits.log"
j=$(lv uanc balance --json SYG_CREDIT_LEDGER="$T/anc/u5.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z)
if near "$(jq .spent_usd <<< "$j")" 9 && near "$(jq .remaining_usd <<< "$j")" 41 \
  && jq -e '.source=="provider" and .anchor_usd==50 and .today_source=="usage_report" and .today_spend_usd==2 and .ledger_bridge_days==0 and .provider_as_of=="2026-10-13"' <<< "$j" > /dev/null \
  && [ "$(hits)" = 2 ]; then
  ok 'U5: anchored path, anchor on an earlier day + usage figure: (5.00 - 1.00) + 3.00 + 2.00 usage (not the 1.50 ledger) = 9.00 spent, remaining 41.00, ledger_bridge_days 0 (the usage event is no ledger day)'
else bad "U5: hits=$(hits) / $j"; fi
echo ok > "$T/cr/mode"
}
phase_u5
phase_u7() {
local j
# U7: balance --month with a usage figure: the month's today portion swaps the
# ledger day (2.50) for today_spend_usd (6.25) and month_bridge_days drops it.
cat > "$T/cr/umonth.json" <<'EOF'
{"data":[
 {"starting_at":"2026-10-02T00:00:00Z","ending_at":"2026-10-03T00:00:00Z","results":[{"currency":"USD","amount":"400"}]},
 {"starting_at":"2026-10-05T00:00:00Z","ending_at":"2026-10-06T00:00:00Z","results":[{"currency":"USD","amount":"370.289"}]},
 {"starting_at":"2026-10-08T00:00:00Z","ending_at":"2026-10-09T00:00:00Z","results":[{"currency":"USD","amount":"1000"}]}
],"has_more":false,"next_page":null}
EOF
cp "$T/cr/usage-uok.json" "$T/cr/usage-umonth.json"
{ entry p 2026-09-30 2026-09-30T12:00:00Z 9; entry q 2026-10-03 2026-10-03T12:00:00Z 6
  entry a 2026-10-06 2026-10-06T12:00:00Z 5; entry o 2026-10-08 2026-10-08T12:00:00Z 1
  entry b 2026-10-09 2026-10-09T12:00:00Z 2.5; } > "$T/lv-umonth.jsonl"
echo umonth > "$T/cr/mode"; : > "$T/cr/hits.log"
j=$(lv umonth balance --month --json SYG_CREDIT_LEDGER="$T/lv-umonth.jsonl")
if jq -e '.today_source=="usage_report" and .today_spend_usd==6.25 and .month_source=="provider" and .month_as_of=="2026-10-08" and .month_bridge_days==0' <<< "$j" > /dev/null \
  && near "$(jq .month_spend_usd <<< "$j")" 23.95289; then
  ok 'U7: balance --month with a usage figure: month_spend_usd 23.95289 (17.70289 provider + 6.25 usage, not the 2.50 ledger day), month_bridge_days 0'
else bad "U7: $j"; fi
echo ok > "$T/cr/mode"
}
phase_u7
phase_u8() {
local j rc h1 h2
# U8a: the usage report pages (next_page followed, page sums add up): 1M input
# ($1.00) on page 1, 0.5M output ($1.00) on page 2 -> $2.00, 2 cost + 2 usage requests.
echo upaged > "$T/cr/mode"; : > "$T/cr/hits.log"
cp "$T/cr/paged1.json" "$T/cr/upaged1.json"; cp "$T/cr/paged2.json" "$T/cr/upaged2.json"
cat > "$T/cr/usage-upaged1.json" <<'EOF'
{"data":[{"starting_at":"2026-10-09T00:00:00Z","ending_at":"2026-10-09T01:00:00Z","results":[{"uncached_input_tokens":1000000,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0},"cache_read_input_tokens":0,"output_tokens":0,"model":"m-a"}]}],"has_more":true,"next_page":"p2"}
EOF
cat > "$T/cr/usage-upaged2.json" <<'EOF'
{"data":[{"starting_at":"2026-10-09T01:00:00Z","ending_at":"2026-10-09T02:00:00Z","results":[{"uncached_input_tokens":0,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0},"cache_read_input_tokens":0,"output_tokens":500000,"model":"m-a"}]}],"has_more":false,"next_page":null}
EOF
j=$(lv upaged balance --json)
if jq -e '.today_source=="usage_report" and .today_spend_usd==2' <<< "$j" > /dev/null \
  && [ "$(hits)" = 4 ] && [ "$(grep -c 'usage_report.*page=p2' "$T/cr/hits.log")" = 1 ]; then
  ok 'U8a: usage report over two pages: next_page followed, the page sums add up (today_spend_usd 2.00 = 1.00 + 1.00; 2 cost + 2 usage requests)'
else bad "U8a: hits=$(hits) / $j"; fi
# U8b: MAX_PAGES exhaustion (14 usage pages, each a new next_page): the usage
# fetch fails open to the ledger (exit 0), the failure is cached (no re-fetch).
echo uexhaust > "$T/cr/mode"; : > "$T/cr/hits.log"
cp "$T/cr/ok.json" "$T/cr/uexhaust.json"
j=$(lv uexhaust balance --json); rc=$?
h1=$(hits)
lv uexhaust balance --json > /dev/null
h2=$(hits)
if [ "$rc" = 0 ] && [ "$h1" = 15 ] && [ "$h2" = 15 ] && [ "$(grep -c usage_report "$T/cr/hits.log")" = 14 ] \
  && jq -e '.today_source=="ledger" and .today_spend_usd==2.5 and .source=="provider"' <<< "$j" > /dev/null \
  && jq -e 'to_entries | length == 1 and .[0].value.failed == true' "$T/cache-uexhaust/claude-statusline/api-credit-live-usage.json" > /dev/null; then
  ok 'U8b: usage report past MAX_PAGES (14 pages, each next_page new): today stays on the ledger, exit 0, 1 cost + 14 usage requests, the failure cached (second call 0 new hits)'
else bad "U8b: rc=$rc hits=$h1/$h2 / $j"; fi
echo ok > "$T/cr/mode"
}
phase_u8
phase_u9() {
local j
# U9: a long-card model priced through the usage path with the hook's request_cost
# rule (the 34a fixtures: above 1000 prompt tokens, 1h write at 2x long input):
# prompt 1001 -> long rates 0.02001, prompt 1000 -> base rates 0.002.
echo ulong > "$T/cr/mode"; : > "$T/cr/hits.log"
cp "$T/cr/ok.json" "$T/cr/ulong.json"
cat > "$T/prices-ulong.json" <<'EOF'
{"or_keys":[],"table":{"m-long":{"input":1,"output":2,"cacheRead":0.5,"cacheWrite":1.25}},
 "long":{"m-long":{"above":1000,"input":10,"output":20,"cacheRead":5,"cacheWrite":12.5}}}
EOF
printf '#!/bin/bash\n[ "$1" = --json ] || exit 9\ncat %q\n' "$T/prices-ulong.json" > "$T/pt-ulong.sh"
chmod +x "$T/pt-ulong.sh"
cat > "$T/cr/usage-ulong.json" <<'EOF'
{"data":[{"starting_at":"2026-10-09T00:00:00Z","ending_at":"2026-10-10T00:00:00Z","results":[
 {"uncached_input_tokens":401,"cache_creation":{"ephemeral_5m_input_tokens":200,"ephemeral_1h_input_tokens":100},"cache_read_input_tokens":300,"output_tokens":500,"model":"m-long"},
 {"uncached_input_tokens":400,"cache_creation":{"ephemeral_5m_input_tokens":200,"ephemeral_1h_input_tokens":100},"cache_read_input_tokens":300,"output_tokens":500,"model":"m-long"}
]}],"has_more":false,"next_page":null}
EOF
j=$(lv ulong balance --json SYG_CREDIT_PRICE_TABLE_CMD="$T/pt-ulong.sh")
if jq -e '.today_source=="usage_report" and .today_unpriced_models==[]' <<< "$j" > /dev/null \
  && near "$(jq .today_spend_usd <<< "$j")" 0.02201; then
  ok 'U9: long-card model through the usage path: today_spend_usd 0.02201 = 0.02001 (prompt 1001, long rates) + 0.002 (prompt 1000, base rates)'
else bad "U9: $j"; fi
echo ok > "$T/cr/mode"
}
phase_u9
phase_u10() {
local j
# U10: today's source leaves `estimate` unchanged (the recorded decision): an
# otherwise EXACT fixture (lv-exact: the ledger matches the provider on the
# settle-window day, no clamp, no subday) with an unpriced model in today's
# usage stays estimate false while today_unpriced_models reports it.
echo uexactunp > "$T/cr/mode"; : > "$T/cr/hits.log"
cp "$T/cr/ok.json" "$T/cr/uexactunp.json"
cp "$T/cr/usage-uunpriced.json" "$T/cr/usage-uexactunp.json"
j=$(lv uexactunp balance --json SYG_CREDIT_LEDGER="$T/lv-exact.jsonl")
if jq -e '.estimate==false and .provider_unsettled_days==0 and .provider_unrecorded_days==0 and .provider_clamped==false and .provider_subday==false and .today_source=="usage_report" and .today_unpriced_models==["m-z"]' <<< "$j" > /dev/null; then
  ok 'U10: an unpriced model in today'"'"'s usage report is listed (today_unpriced_models ["m-z"]) and leaves estimate false on an otherwise exact fixture'
else bad "U10: $j"; fi
echo ok > "$T/cr/mode"
}
phase_u10
phase_35() {
# 19g. No fetch: hook and daily never request; no live grant or no closed day -> unchanged output.
: > "$T/cr/hits.log"
payload R | lv hookx hook SYG_CREDIT_FORCE=1 SYG_CREDIT_LEDGER="$T/hookx/l.jsonl" > /dev/null 2>&1
lv dailyx daily --json > /dev/null
echo '{"grants":[{"amount":100,"granted":"2026-10-01","expires":"2026-10-05"}]}' > "$T/g-dead.json"
nd=$(lv nolive balance --json SYG_CREDIT_GRANTS="$T/g-dead.json")
echo '{"grants":[{"amount":100,"granted":"2026-10-09T08:00:00Z"}]}' > "$T/g-today.json"
nt=$(lv notclosed balance --json SYG_CREDIT_GRANTS="$T/g-today.json")
# rc-guarded (the :506 pattern): jq -e exits 1 when the field is absent (the wanted state);
# rc >= 2 (malformed or empty input) must FAIL the check, not pass it vacuously under !
jq -e 'has("source")' <<< "$nd" > /dev/null; rc_nd=$?
jq -e 'has("source")' <<< "$nt" > /dev/null; rc_nt=$?
[ "$(hits)" = 0 ] && [ -s "$T/hookx/l.jsonl" ] && [ "$rc_nd" -eq 1 ] && [ "$rc_nt" -eq 1 ] \
  && ok "provider: hook, daily, no live grant and a grant from today make no request and add no fields" \
  || bad "provider no-fetch: hits $(hits) / nd rc=$rc_nd / nt rc=$rc_nt / $nd / $nt"

}
phase_35
phase_36() {
# 20. calibrate: a mid-day anchor. K's requests at 10:00 ($1) and 14:00 ($2) are in the
#     ledger; the anchor at 12:00 takes the 10:00 one as the same-day spend before it.
#     A 15:00 request ($4) lands later; the balance is 50 - (2 + 4) = 44.
mkdir -p "$T/anc"
AD=2026-10-15
{ uline msg-k1 req-k1 m-a ${AD}T10:00:00Z $M 0; uline msg-k2 req-k2 m-a ${AD}T14:00:00Z $((2 * M)) 0; } > "$P/K.jsonl"
KL="$T/anc/k.jsonl"
# fresh FILE...: an mtime on the fixture day. calibrate reads a transcript only when it
# was modified on or after 00:00 UTC of the anchor's day (an older one cannot hold its
# requests), and the fixture day is later than the wall clock.
hk K "$KL" SYG_CREDIT_NOW=${AD}T14:30:00Z
fresh "$P/K.jsonl"
cal=$(ac SYG_CREDIT_LEDGER="$KL" SYG_CREDIT_NOW=${AD}T16:00:00Z -- calibrate 50 --at ${AD}T12:00:00Z 2> "$T/anc/k.err"); rc=$?
uline msg-k3 req-k3 m-a ${AD}T15:00:00Z $((4 * M)) 0 >> "$P/K.jsonl"
hk K "$KL" SYG_CREDIT_NOW=${AD}T15:30:00Z
fresh "$P/K.jsonl"
b=$(ac SYG_CREDIT_LEDGER="$KL" SYG_CREDIT_NOW=${AD}T16:00:00Z -- balance --json)
txt=$(ac SYG_CREDIT_LEDGER="$KL" SYG_CREDIT_NOW=${AD}T16:00:00Z -- balance 2>&1)
if [ "$rc" = 0 ] && [ "$cal" = $'anchored $50.00 at 2026-10-15T12:00:00Z (same-day spend before it $1.00)\napi credit $48.00 est' ] \
  && grep -qF 'warning: non-zero pre-anchor spend ($1.00 on 2026-10-15)' "$T/anc/k.err" \
  && jq -e '(.anchors|length)==1 and .anchors[0].amount==50 and .anchors[0].at=="2026-10-15T12:00:00Z"
      and .anchors[0].pre_anchor_day_usd==1 and .anchors[0].recorded=="2026-10-15T16:00:00Z"' "$KL.anchor.json" > /dev/null; then
  ok "calibrate: anchor at 12:00 -> same-day spend before it \$1.00 (the 10:00 request only), record appended, balance line 'api credit \$48.00 est', stderr warning"
else bad "calibrate mid-day: rc=$rc '$cal' / err=$(cat "$T/anc/k.err" 2>&1) / $(cat "$KL.anchor.json" 2>&1)"; fi
if near "$(jq .remaining_usd <<< "$b")" 44 && near "$(jq .spent_usd <<< "$b")" 6 \
  && jq -e '.anchor_usd==50 and .anchor_at=="2026-10-15T12:00:00Z" and .estimate==true and .live_grants==1 and .overage_usd==0' <<< "$b" > /dev/null \
  && [ "$txt" = $'api credit $44.00 est\nspent $6.00, lapsed $0.00, overage $0.00 (estimate; anchored $50.00 at 2026-10-15T12:00:00Z)' ]; then
  ok "anchor balance: 50 - (14:00 \$2 + 15:00 \$4) = 44, spent since the anchor 6, basis names the anchor"
else bad "anchor balance: $b / '$txt'"; fi
# SYG_CREDIT_ANCHOR moves the file: an anchor there governs only with the variable set.
ac SYG_CREDIT_LEDGER="$KL" SYG_CREDIT_ANCHOR="$T/anc/custom.json" SYG_CREDIT_NOW=${AD}T16:00:00Z -- calibrate 10 --at ${AD}T15:30:00Z > /dev/null 2>/dev/null
bc=$(ac SYG_CREDIT_LEDGER="$KL" SYG_CREDIT_ANCHOR="$T/anc/custom.json" SYG_CREDIT_NOW=${AD}T16:00:00Z -- balance --json)
bd=$(ac SYG_CREDIT_LEDGER="$KL" SYG_CREDIT_NOW=${AD}T16:00:00Z -- balance --json)
near "$(jq .remaining_usd <<< "$bc")" 10 && near "$(jq .remaining_usd <<< "$bd")" 44 \
  && [ "$(jq '.anchors|length' "$T/anc/custom.json")" = 1 ] && [ "$(jq '.anchors|length' "$KL.anchor.json")" = 1 ] \
  && ok "SYG_CREDIT_ANCHOR: the anchor goes to that path (10 at 15:30, all 7 of the day's spend before it -> 10.00); the default file is untouched" \
  || bad "SYG_CREDIT_ANCHOR: $bc / $bd"

}
phase_36
phase_37() {
local NATL
# 20b. calibrate without --at defaults to now: records anchor at now, balance line.
NATL="$T/anc/noat.jsonl"
{ uline msg-nat1 req-nat1 m-a ${AD}T10:00:00Z $M 0; } > "$P/NAT.jsonl"
hk NAT "$NATL" SYG_CREDIT_NOW=${AD}T10:30:00Z
fresh "$P/NAT.jsonl"
cal=$(ac SYG_CREDIT_LEDGER="$NATL" SYG_CREDIT_NOW=${AD}T12:00:00Z -- calibrate 50 2> "$T/anc/nat.err"); rc=$?
b=$(ac SYG_CREDIT_LEDGER="$NATL" SYG_CREDIT_NOW=${AD}T12:00:00Z -- balance --json)
if [ "$rc" = 0 ] && [ "$cal" = $'anchored $50.00 at 2026-10-15T12:00:00Z (same-day spend before it $1.00)\napi credit $50.00 est' ] \
  && grep -qF 'warning: non-zero pre-anchor spend ($1.00 on 2026-10-15)' "$T/anc/nat.err" \
  && jq -e '(.anchors|length)==1 and .anchors[0].amount==50 and .anchors[0].at=="2026-10-15T12:00:00Z"
      and .anchors[0].pre_anchor_day_usd==1 and .anchors[0].recorded=="2026-10-15T12:00:00Z"' "$NATL.anchor.json" > /dev/null \
  && near "$(jq .remaining_usd <<< "$b")" 50 && near "$(jq .spent_usd <<< "$b")" 0; then
  ok "calibrate without --at: defaults to now (records anchor at now, balance line 'api credit \$50.00 est', stderr warning)"
else bad "calibrate without --at: rc=$rc '$cal' / err=$(cat "$T/anc/nat.err" 2>&1) / $b / $(cat "$NATL.anchor.json" 2>&1)"; fi

}
phase_37
phase_38() {
# 21. A top-up granted after the anchor adds its amount: 44 + 20.
echo '{"grants":[{"amount":20,"granted":"2026-10-15T13:00:00Z"}]}' > "$T/g-topup.json"
b=$(ac SYG_CREDIT_LEDGER="$KL" SYG_CREDIT_GRANTS="$T/g-topup.json" SYG_CREDIT_NOW=${AD}T16:00:00Z -- balance --json)
near "$(jq .remaining_usd <<< "$b")" 64 && near "$(jq .granted_total_live <<< "$b")" 70 \
  && ok "anchor + post-anchor grant: 20 granted at 13:00 adds to 44 -> 64 (live total 50 + 20)" || bad "anchor top-up: $b"

}
phase_38
phase_39() {
# 22. Pre-anchor grants are absorbed: grant 100 (expires 10-17), 20 spent before the
#     anchor day -> replay remainder 80 at the anchor.
echo '{"grants":[{"amount":100,"granted":"2026-10-10","expires":"2026-10-17"}]}' > "$T/g-abs.json"
entry p 2026-10-12 2026-10-12T12:00:00Z 20 > "$T/anc/a30.jsonl"
cp "$T/anc/a30.jsonl" "$T/anc/a120.jsonl"
entry q 2026-10-17 2026-10-17T12:00:00Z 5 >> "$T/anc/a120.jsonl"
ab a30 ${AD}T13:00:00Z calibrate 30 --at ${AD}T12:00:00Z > /dev/null
ab a120 ${AD}T13:00:00Z calibrate 120 --at ${AD}T12:00:00Z > /dev/null
b1=$(ab a30 2026-10-16T00:00:00Z balance --json)
b2=$(ab a30 2026-10-18T00:00:00Z balance --json); t2=$(ab a30 2026-10-18T00:00:00Z statusline < /dev/null)
if near "$(jq .remaining_usd <<< "$b1")" 30 && near "$(jq .granted_total_live <<< "$b1")" 30 \
  && jq -e '.next_expiry=="2026-10-17T00:00:00Z" and .live_grants==2' <<< "$b1" > /dev/null \
  && near "$(jq .remaining_usd <<< "$b2")" 0 && near "$(jq .lapsed_usd <<< "$b2")" 30 && [ "$t2" = 'api credit $0.00 est' ]; then
  ok "anchor absorption: A=30 within remainder 80 -> one pool of 30 expiring 10-17 (cash pool 0); after 10-17 it lapses -> 'api credit \$0.00 est'"
else bad "anchor absorption A=30: $b1 / $b2 / '$t2'"; fi
# Before the expiry: a120's anchor over a30's ledger (the same entries without the 10-17
# spend, which balance() would replay even with now before it).
b1=$(ac SYG_CREDIT_LEDGER="$T/anc/a30.jsonl" SYG_CREDIT_GRANTS="$T/g-abs.json" SYG_CREDIT_NOW=2026-10-16T00:00:00Z \
  SYG_CREDIT_ANCHOR="$T/anc/a120.jsonl.anchor.json" -- balance --json)
b2=$(ab a120 2026-10-18T00:00:00Z balance --json)
if near "$(jq .remaining_usd <<< "$b1")" 120 && [ "$(jq -r .next_expiry <<< "$b1")" = 2026-10-17T00:00:00Z ] \
  && near "$(jq .granted_total_live <<< "$b1")" 120 \
  && near "$(jq .remaining_usd <<< "$b2")" 35 && near "$(jq .lapsed_usd <<< "$b2")" 80 && near "$(jq .granted_total_live <<< "$b2")" 40; then
  ok "anchor absorption: A=120 over remainder 80 -> pool 80 expiring 10-17 + cash 40; the pool lapses, 5 spent after it -> 35"
else bad "anchor absorption A=120: $b1 / $b2"; fi

}
phase_39
phase_40() {
# 23. Provider + anchor: buckets 10-12 (5.00) and 10-13 (3.00); anchor 50 at 10-12 12:00
#     with 1.00 of the day's ledger spend before it; 10-14's ledger 1.50 is bridged.
echo '{"data":[{"starting_at":"2026-10-12T00:00:00Z","ending_at":"2026-10-13T00:00:00Z","results":[{"currency":"USD","amount":"500"}]},{"starting_at":"2026-10-13T00:00:00Z","ending_at":"2026-10-14T00:00:00Z","results":[{"currency":"USD","amount":"300"}]}],"has_more":false}' > "$T/cr/anc.json"
{ entry a 2026-10-12 2026-10-12T10:00:00Z 1; entry b 2026-10-12 2026-10-12T14:00:00Z 2
  entry c 2026-10-13 2026-10-13T12:00:00Z 2.5; entry d 2026-10-14 2026-10-14T12:00:00Z 1.5; } > "$T/anc/pv.jsonl"
PNOW=2026-10-14T15:00:00Z
ac SYG_CREDIT_LEDGER="$T/anc/pv.jsonl" SYG_CREDIT_NOW=$PNOW -- calibrate 50 --at 2026-10-12T12:00:00Z > /dev/null 2>/dev/null
echo anc > "$T/cr/mode"; : > "$T/cr/hits.log"
b=$(pv anc balance --json); txt=$(pv anc statusline < /dev/null)
req=$(head -n 1 "$T/cr/hits.log" | cut -f1)
if near "$(jq .remaining_usd <<< "$b")" 41.5 && near "$(jq .spent_usd <<< "$b")" 8.5 \
  && jq -e '.source=="provider" and .estimate==true and .provider_unrecorded_days==2 and .provider_anchor_pre==true and .provider_as_of=="2026-10-13" and .ledger_bridge_days==1 and .anchor_usd==50' <<< "$b" > /dev/null \
  && [ "$txt" = 'api credit $41.50 est' ] && [[ "$req" == *'starting_at=2026-10-12T00:00:00Z&ending_at=2026-10-14T00:00:00Z&'* ]]; then
  ok "anchor + provider: 50 - (5.00 - 1.00) - 3.00 - 1.50 bridged = 41.50, window from the anchor's day, source provider, text with est (2 unrecorded days)"
else bad "anchor + provider: $b / '$txt' / $req"; fi
t2=$(pv anc balance | sed -n 2p)
[ "$t2" = 'spent $8.50, lapsed $0.00, overage $0.00 (provider through 2026-10-13; today, lapsed and pre-anchor 2026-10-12, from the ledger; provider spend without ledger rows on 2 day(s); anchored $50.00 at 2026-10-12T12:00:00Z)' ] \
  && ok "anchor + provider: basis names today, lapsed and pre-anchor 2026-10-12 as ledger-supplied (+2 unrecorded days)" || bad "anchor + provider basis: '$t2'"
echo 401 > "$T/cr/mode"
b=$(pv anc-fail balance --json); txt=$(pv anc-fail statusline < /dev/null)
near "$(jq .remaining_usd <<< "$b")" 44 && jq -e '.source=="ledger" and .estimate==true and .provider_as_of==null' <<< "$b" > /dev/null \
  && [ "$txt" = 'api credit $44.00 est' ] \
  && ok "anchor + provider failure: the anchored ledger estimate 50 - (3 - 1) - 2.50 - 1.50 = 44, labeled ledger, 'est'" || bad "anchor + provider failure: $b / '$txt'"
# A bucket with amounts but an unparsable starting_at (the mock keeps "later") has no day
# to subtract from: the anchored path falls back too, never reading high.
echo nostart > "$T/cr/mode"
b=$(pv anc-nostart balance --json)
near "$(jq .remaining_usd <<< "$b")" 44 && jq -e '.source=="ledger" and .estimate==true' <<< "$b" > /dev/null \
  && ok "anchor + provider: a dayless bucket with amounts -> labeled ledger fallback (44), not a figure missing its spend" || bad "anchor + provider dayless bucket: $b"
echo ok > "$T/cr/mode"

}
phase_40
phase_41() {
local UL
# 24. calibrate errors: usage (exit 2, nothing written), a straddling session whose
#     transcript is gone (exit 1, file unchanged), an unparsable anchor file.
EL="$T/anc/e.jsonl"
printf '{"session_id":"gone","day":"2026-10-15","first_ts":"2026-10-15T10:00:00Z","last_ts":"2026-10-15T14:00:00Z","cost_usd":3,"transcript_path":"%s/GONE.jsonl"}\n' "$P" > "$EL"
codes="$(ce 10 --at 2026-10-15) $(ce 10 --at 2026-10-15T12:00:00) $(ce 10 --at 2026-10-15T17:00:00Z) $(ce -5) $(ce nan) $(ce inf)"
[ "$codes" = "2 2 2 2 2 2" ] && [ ! -e "$EL.anchor.json" ] \
  && ok "calibrate usage: date-only --at, no offset, future --at, negative, nan, inf AMOUNT -> exit 2, no anchor file" || bad "calibrate usage codes: $codes"
c1=$(ce 10 --at ${AD}T09:00:00Z); sum1=$(cksum < "$EL.anchor.json")
err=$(ac SYG_CREDIT_LEDGER="$EL" SYG_CREDIT_NOW=${AD}T16:00:00Z -- calibrate 10 --at ${AD}T12:00:00Z 2>&1 > /dev/null); rc=$?
[ "$c1" = 0 ] && [ "$rc" = 1 ] && [ "$(cksum < "$EL.anchor.json")" = "$sum1" ] \
  && [ "$err" = "api-credit: cannot split session gone's 2026-10-15 spend at 2026-10-15T12:00:00Z: its transcript is gone; choose --at outside 2026-10-15T10:00:00Z..2026-10-15T14:00:00Z" ] \
  && ok "calibrate: a session with no transcript straddling --at -> exit 1, named on stderr, anchor file unchanged (before it: exit 0)" \
  || bad "calibrate straddle: c1=$c1 rc=$rc '$err'"
chmod 640 "$EL.anchor.json"
c2=$(ce 10 --at ${AD}T15:00:00Z)
[ "$c2" = 0 ] && [ "$(stat -c %a "$EL.anchor.json")" = 640 ] \
  && jq -e '(.anchors|length)==2 and .anchors[0].pre_anchor_day_usd==0 and .anchors[1].pre_anchor_day_usd==3' "$EL.anchor.json" > /dev/null \
  && ok "calibrate: after the session's last request it counts whole (3.00); history kept (2 records); file mode 640 survives the rewrite" \
  || bad "calibrate append: c2=$c2 mode $(stat -c %a "$EL.anchor.json") $(cat "$EL.anchor.json")"
cp "$KL" "$T/anc/pf.jsonl"
err=$(ac SYG_CREDIT_LEDGER="$T/anc/pf.jsonl" SYG_CREDIT_NOW=${AD}T16:00:00Z SYG_CREDIT_PRICE_TABLE_CMD="$T/pt-fail.sh" -- calibrate 10 --at ${AD}T12:00:00Z 2>&1); rc=$?
[ "$rc" = 1 ] && [ ! -e "$T/anc/pf.jsonl.anchor.json" ] && grep -q '^api-credit: calibrate failed:' <<< "$err" \
  && ok "calibrate: a failing price table -> exit 1, nothing written" || bad "calibrate price failure: rc=$rc '$err'"
UL="$T/anc/u.jsonl"
cp "$T/lv.jsonl" "$UL"
echo 'not json' > "$UL.anchor.json"
err=$(ac SYG_CREDIT_LEDGER="$UL" SYG_CREDIT_NOW="$LNOW" -- calibrate 10 2>&1 > /dev/null); rc=$?
ref=$(ac SYG_CREDIT_LEDGER="$UL" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_ANCHOR="$T/anc/none.json" SYG_CREDIT_NOW="$LNOW" -- balance --json)
b=$(ac SYG_CREDIT_LEDGER="$UL" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_NOW="$LNOW" -- balance --json 2> "$T/anc/err.txt")
serr=$(ac SYG_CREDIT_LEDGER="$UL" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_NOW="$LNOW" -- statusline 2>&1 < /dev/null)
[ "$rc" = 1 ] && [ "$(cat "$UL.anchor.json")" = 'not json' ] && grep -q 'unreadable anchor file' <<< "$err" \
  && [ "$b" = "$ref" ] && [ "$b" = "$nk" ] && [ "$(cat "$T/anc/err.txt")" = "api-credit: ignoring unreadable anchor file $UL.anchor.json" ] \
  && [ "$serr" = "$nkt" ] \
  && ok "unparsable anchor file: calibrate refuses (exit 1, file kept); balance ignores it with one stderr line; statusline silent" \
  || bad "unparsable anchor: rc=$rc '$err' / $b / $(cat "$T/anc/err.txt") / '$serr'"

}
phase_41
phase_42() {
local NL OL XL
# 25. The current, unhooked turn: the entry holds r1 (10:00, $1); r2 (11:00, $2) is in
#     the transcript only. Both are before the 12:00 anchor (S = 3); once the hook
#     records r2 it is not counted again as spend after the anchor.
{ uline msg-n1 req-n1 m-a ${AD}T10:00:00Z $M 0; } > "$P/N.jsonl"
NL="$T/anc/n.jsonl"
hk N "$NL" SYG_CREDIT_NOW=${AD}T10:30:00Z
uline msg-n2 req-n2 m-a ${AD}T11:00:00Z $((2 * M)) 0 >> "$P/N.jsonl"
fresh "$P/N.jsonl"
cal=$(ac SYG_CREDIT_LEDGER="$NL" SYG_CREDIT_NOW=${AD}T12:00:00Z -- calibrate 47 --at ${AD}T12:00:00Z 2>/dev/null)
hk N "$NL" SYG_CREDIT_NOW=${AD}T12:30:00Z
b=$(ac SYG_CREDIT_LEDGER="$NL" SYG_CREDIT_NOW=${AD}T13:00:00Z -- balance --json)
[ "$(head -n 1 <<< "$cal")" = 'anchored $47.00 at 2026-10-15T12:00:00Z (same-day spend before it $3.00)' ] \
  && near "$(jq .remaining_usd <<< "$b")" 47 && near "$(jq .spent_usd <<< "$b")" 0 \
  && ok "calibrate: a request the entry does not hold yet (unhooked turn) counts before the anchor (S 3.00); after the hook, remaining 47, spent 0" \
  || bad "calibrate unhooked turn: '$cal' / $b"
# A resumed session copies another session's request: it counts once (as the owner's).
{ uline msg-o1 req-o1 m-a ${AD}T10:00:00Z $M 0; } > "$P/OA.jsonl"
{ uline msg-o1 req-o1 m-a ${AD}T10:00:00Z $M 0; uline msg-o2 req-o2 m-a ${AD}T10:30:00Z $((2 * M)) 0; } > "$P/OB.jsonl"
OL="$T/anc/o.jsonl"
hk OA "$OL" SYG_CREDIT_NOW=${AD}T11:00:00Z; hk OB "$OL" SYG_CREDIT_NOW=${AD}T11:00:00Z
fresh "$P/OA.jsonl" "$P/OB.jsonl"
cal=$(ac SYG_CREDIT_LEDGER="$OL" SYG_CREDIT_NOW=${AD}T12:00:00Z -- calibrate 47 --at ${AD}T12:00:00Z 2>/dev/null | head -n 1)
[ "$cal" = 'anchored $47.00 at 2026-10-15T12:00:00Z (same-day spend before it $3.00)' ] \
  && ok "calibrate: a request another session's entry holds is not counted twice (S 1 + 2 = 3.00, not 4.00)" || bad "calibrate cross-session copy: '$cal'"
# A session crossing UTC midnight: its only entry is on the day before (23:00, $1); its
# next turn (00:30 on the anchor's day, $2) is unhooked at calibrate. S counts it; once
# the hook records it, it is not spend after the anchor: remaining 47.
{ uline msg-x1 req-mx1 m-a 2026-10-14T23:00:00Z $M 0; } > "$P/MX.jsonl"
XL="$T/anc/mx.jsonl"
hk MX "$XL" SYG_CREDIT_NOW=2026-10-14T23:30:00Z
uline msg-x2 req-mx2 m-a ${AD}T00:30:00Z $((2 * M)) 0 >> "$P/MX.jsonl"
fresh "$P/MX.jsonl"
cal=$(ac SYG_CREDIT_LEDGER="$XL" SYG_CREDIT_NOW=${AD}T12:00:00Z -- calibrate 47 --at ${AD}T12:00:00Z 2>/dev/null | head -n 1)
hk MX "$XL" SYG_CREDIT_NOW=${AD}T12:30:00Z
b=$(ac SYG_CREDIT_LEDGER="$XL" SYG_CREDIT_NOW=${AD}T13:00:00Z -- balance --json)
[ "$cal" = 'anchored $47.00 at 2026-10-15T12:00:00Z (same-day spend before it $2.00)' ] \
  && near "$(jq .remaining_usd <<< "$b")" 47 && near "$(jq .spent_usd <<< "$b")" 0 \
  && ok "calibrate: a session whose only entry is the day before -> its unhooked turn on the anchor's day counts (S 2.00); after the hook, remaining 47" \
  || bad "calibrate cross-midnight session: '$cal' / $b"
# A transcript last modified before the anchor's day is not read (it cannot hold that day's requests).
# Unread is observable: no price-table run (pt-calls stays empty), and the day's entry
# takes the whole/zero rule (00:30 is before 13:00: $2.00).
touch -d 2026-10-14T23:59:00Z "$P/MX.jsonl"
: > "$T/pt-calls"
cal=$(ac SYG_CREDIT_LEDGER="$XL" SYG_CREDIT_ANCHOR="$T/anc/mx-old.json" SYG_CREDIT_NOW=${AD}T14:00:00Z -- calibrate 47 --at ${AD}T13:00:00Z 2>/dev/null | head -n 1)
[ "$cal" = 'anchored $47.00 at 2026-10-15T13:00:00Z (same-day spend before it $2.00)' ] && [ ! -s "$T/pt-calls" ] \
  && ok "calibrate: a transcript older than the anchor's day is skipped unread (no price-table run); the day's entry counts whole (\$2.00)" \
  || bad "calibrate stale transcript: '$cal' / price-table runs $(nlines "$T/pt-calls")"

}
phase_42
phase_43() {
# 26. Pools fill latest-expiring first: grants 50 (expires 10-17) and 50 (expires 10-20),
#     nothing spent; A=60 -> pool 50 to 10-20 and 10 to 10-17. After 10-17, 50 remain.
echo '{"grants":[{"amount":50,"granted":"2026-10-10","expires":"2026-10-17"},{"amount":50,"granted":"2026-10-10","expires":"2026-10-20"}]}' > "$T/g-two.json"
: > "$T/anc/two.jsonl"
ac SYG_CREDIT_LEDGER="$T/anc/two.jsonl" SYG_CREDIT_GRANTS="$T/g-two.json" SYG_CREDIT_NOW=${AD}T13:00:00Z -- calibrate 60 --at ${AD}T12:00:00Z > /dev/null
b=$(ac SYG_CREDIT_LEDGER="$T/anc/two.jsonl" SYG_CREDIT_GRANTS="$T/g-two.json" SYG_CREDIT_NOW=2026-10-18T00:00:00Z -- balance --json)
near "$(jq .remaining_usd <<< "$b")" 50 && near "$(jq .lapsed_usd <<< "$b")" 10 && [ "$(jq -r .next_expiry <<< "$b")" = 2026-10-20T00:00:00Z ] \
  && ok "anchor pools: A=60 over 50 (exp 10-17) + 50 (exp 10-20) -> the later grant's pool is filled first; after 10-17: remaining 50, lapsed 10" \
  || bad "anchor pool order: $b"

}
phase_43
phase_44() {
# 27. The governing anchor is the latest "at" no later than now: a backdated record
#     appended later does not govern; a record dated after now is ignored until then.
GL="$T/anc/gov.jsonl"; : > "$GL"
ac SYG_CREDIT_LEDGER="$GL" SYG_CREDIT_NOW=${AD}T13:00:00Z -- calibrate 30 --at ${AD}T12:00:00Z > /dev/null
ac SYG_CREDIT_LEDGER="$GL" SYG_CREDIT_NOW=${AD}T13:00:00Z -- calibrate 99 --at ${AD}T09:00:00Z > /dev/null
jq -c '.anchors += [{"amount":5,"at":"2026-10-20T00:00:00Z","pre_anchor_day_usd":0,"recorded":"2026-10-15T13:00:00Z"}]' "$GL.anchor.json" > "$GL.anchor.new" && mv "$GL.anchor.new" "$GL.anchor.json"
g1=$(ac SYG_CREDIT_LEDGER="$GL" SYG_CREDIT_NOW=${AD}T14:00:00Z -- balance --json)
g2=$(ac SYG_CREDIT_LEDGER="$GL" SYG_CREDIT_NOW=2026-10-20T01:00:00Z -- balance --json)
jq -e '.anchor_usd==30 and .remaining_usd==30' <<< "$g1" > /dev/null && jq -e '.anchor_usd==5 and .remaining_usd==5' <<< "$g2" > /dev/null \
  && ok "governing anchor: the backdated 99 (appended later) and the future 5 lose to 30 at 12:00; once now passes 10-20, the 5 governs" \
  || bad "governing anchor: $g1 / $g2"

}
phase_44
phase_45() {
# 28. calibrate -0 stores and prints 0, never -0.
ZL="$T/anc/z.jsonl"; : > "$ZL"
cal=$(ac SYG_CREDIT_LEDGER="$ZL" SYG_CREDIT_NOW=${AD}T13:00:00Z -- calibrate -0 --at ${AD}T12:00:00Z | head -n 1)
[ "$cal" = 'anchored $0.00 at 2026-10-15T12:00:00Z (same-day spend before it $0.00)' ] && grep -q '"amount": 0.0,' "$ZL.anchor.json" \
  && ok "calibrate -0 -> 'anchored \$0.00', stored 0.0 (no -0)" || bad "calibrate -0: '$cal' / $(cat "$ZL.anchor.json")"

}
phase_45
phase_46() {
local WL
# 29. A day-D entry whose last_ts does not parse is skipped by the anchor's day event
#     (as balance() and pre_anchor_spend skip it): not 100 of spend after the anchor.
WL="$T/anc/w.jsonl"
{ printf '{"session_id":"w","day":"2026-10-15","first_ts":"garbage","last_ts":"garbage","cost_usd":100}\n'; } > "$WL"
ac SYG_CREDIT_LEDGER="$WL" SYG_CREDIT_NOW=${AD}T13:00:00Z -- calibrate 20 --at ${AD}T12:00:00Z > /dev/null
b=$(ac SYG_CREDIT_LEDGER="$WL" SYG_CREDIT_NOW=${AD}T14:00:00Z -- balance --json)
near "$(jq .remaining_usd <<< "$b")" 20 && near "$(jq .overage_usd <<< "$b")" 0 \
  && ok "anchor day event: an entry with an unparsable last_ts is skipped -> remaining 20, no overage" || bad "anchor unparsable last_ts: $b"

}
phase_46
phase_47() {
# 30. Provider FIFO overlap closure: grant A ($100, 10-01..10-04) overlaps
#     live grant B ($100, 10-03..12-01); $30 spent on 10-03 is drawn from A before A lapses,
#     leaving B at 100.00 and 70.00 lapsed, with the request window starting at 10-01 (A's day).
#     Control: B granted 10-05 (no overlap with A) -> window starts at 10-05, remaining 100.00.
echo '{"grants":[{"amount":100,"granted":"2026-10-01","expires":"2026-10-04"},{"amount":100,"granted":"2026-10-03","expires":"2026-12-01"}]}' > "$T/g-f2.json"
echo '{"grants":[{"amount":100,"granted":"2026-10-01","expires":"2026-10-04"},{"amount":100,"granted":"2026-10-05","expires":"2026-12-01"}]}' > "$T/g-f2-ctl.json"
echo '{"data":[{"starting_at":"2026-10-03T00:00:00Z","ending_at":"2026-10-04T00:00:00Z","results":[{"currency":"USD","amount":"3000"}]}],"has_more":false}' > "$T/cr/f2.json"
: > "$T/f2-empty.jsonl"
echo f2 > "$T/cr/mode"; : > "$T/cr/hits.log"
b=$(lv f2 balance --json SYG_CREDIT_LEDGER="$T/f2-empty.jsonl" SYG_CREDIT_GRANTS="$T/g-f2.json" SYG_CREDIT_NOW=2026-10-09T15:00:00Z)
req=$(head -n 1 "$T/cr/hits.log")
if near "$(jq .remaining_usd <<< "$b")" 100 && near "$(jq .lapsed_usd <<< "$b")" 70 && near "$(jq .spent_usd <<< "$b")" 30 \
  && jq -e '.source=="provider" and .estimate==true and .provider_unrecorded_days==1 and .ledger_lapsed_usd==0' <<< "$b" > /dev/null \
  && [[ "$req" == *'starting_at=2026-10-01T00:00:00Z&'* ]]; then
  ok "provider FIFO closure: overlapping lapsed grant A absorbs 10-03's \$30 -> remaining 100.00, lapsed 70.00, window starts 2026-10-01, est (1 unrecorded day)"
else bad "provider FIFO closure: $b / '$req'"; fi
: > "$T/cr/hits.log"
b_ctl=$(lv f2ctl balance --json SYG_CREDIT_LEDGER="$T/f2-empty.jsonl" SYG_CREDIT_GRANTS="$T/g-f2-ctl.json" SYG_CREDIT_NOW=2026-10-09T15:00:00Z)
req_ctl=$(head -n 1 "$T/cr/hits.log")
if near "$(jq .remaining_usd <<< "$b_ctl")" 100 && jq -e '.source=="provider" and .estimate==false' <<< "$b_ctl" > /dev/null \
  && [[ "$req_ctl" == *'starting_at=2026-10-05T00:00:00Z&'* ]]; then
  ok "provider FIFO closure control: non-overlapping grant B (10-05) -> window starts 2026-10-05, remaining 100.00"
else bad "provider FIFO closure control: $b_ctl / '$req_ctl'"; fi
}
phase_47
phase_48() {
# 30b. Non-overlapping prior grant A ($100, 01-01..02-01, $90 ledger spend on 01-15) and live
#      grant B ($100, 03-01, no expiry, $5 provider spend on 03-10): unclamped window starts
#      at 03-01 with no pre-window events -> remaining 95.00, estimate true (1 unrecorded day).
#      lapsed of a grant outside every overlap chain is not provider-backed.
echo '{"grants":[{"amount":100,"granted":"2026-01-01","expires":"2026-02-01"},{"amount":100,"granted":"2026-03-01"}]}' > "$T/g-prelapse.json"
entry a 2026-01-15 2026-01-15T12:00:00Z 90 > "$T/lv-prelapse.jsonl"
echo '{"data":[{"starting_at":"2026-03-10T00:00:00Z","ending_at":"2026-03-11T00:00:00Z","results":[{"currency":"USD","amount":"500"}]}],"has_more":false}' > "$T/cr/prelapse.json"
echo prelapse > "$T/cr/mode"; : > "$T/cr/hits.log"
b_pre=$(lv prelapse balance --json SYG_CREDIT_LEDGER="$T/lv-prelapse.jsonl" SYG_CREDIT_GRANTS="$T/g-prelapse.json" SYG_CREDIT_NOW=2026-04-01T12:00:00Z)
req_pre=$(head -n 1 "$T/cr/hits.log")
if near "$(jq .remaining_usd <<< "$b_pre")" 95 \
  && jq -e '.source=="provider" and .estimate==true and .provider_unrecorded_days==1' <<< "$b_pre" > /dev/null \
  && [[ "$req_pre" == *'starting_at=2026-03-01T00:00:00Z&'* ]]; then
  ok "provider non-overlapping prior grant: window starts 2026-03-01, remaining 95.00, estimate true (1 unrecorded day)"
else bad "provider non-overlapping prior grant: $b_pre / '$req_pre'"; fi
}
phase_48
phase_49() {
# 30c. Spend before every grant: one grant ($100, 09-01..12-01), ledger entry $15 on 08-20,
#      provider bucket $10 on 09-05, now 09-10 -> overage 0, spent 10, remaining 90, estimate true (1 unrecorded day).
echo '{"grants":[{"amount":100,"granted":"2026-09-01","expires":"2026-12-01"}]}' > "$T/g-pregrant.json"
entry a 2026-08-20 2026-08-20T12:00:00Z 15 > "$T/lv-pregrant.jsonl"
echo '{"data":[{"starting_at":"2026-09-05T00:00:00Z","ending_at":"2026-09-06T00:00:00Z","results":[{"currency":"USD","amount":"1000"}]}],"has_more":false}' > "$T/cr/pregrant.json"
echo pregrant > "$T/cr/mode"; : > "$T/cr/hits.log"
b_pg=$(lv pregrant balance --json SYG_CREDIT_LEDGER="$T/lv-pregrant.jsonl" SYG_CREDIT_GRANTS="$T/g-pregrant.json" SYG_CREDIT_NOW=2026-09-10T12:00:00Z)
if near "$(jq .overage_usd <<< "$b_pg")" 0 && near "$(jq .spent_usd <<< "$b_pg")" 10 && near "$(jq .remaining_usd <<< "$b_pg")" 90 \
  && jq -e '.source=="provider" and .estimate==true and .provider_unrecorded_days==1' <<< "$b_pg" > /dev/null; then
  ok "provider unclamped pre-grant ledger entry ignored: overage 0, spent 10.00, remaining 90.00, estimate true (1 unrecorded day)"
else bad "provider pre-grant ledger entry: $b_pg"; fi
}
phase_49
phase_50() {
# 30d. Clamped overlap chain (> 366 days back): 3 chained $100 grants (01-01..01-10,
#      12-01..12-10, 11-01..11-10) at now 12-01, ledger $40 on 06-01 -> request window
#      clamped to now's day minus 366 days, estimate true, source provider, basis names clamp day.
echo '{"grants":[{"amount":100,"granted":"2025-01-01","expires":"2026-01-10"},{"amount":100,"granted":"2025-12-01","expires":"2026-12-10"},{"amount":100,"granted":"2026-11-01","expires":"2027-11-10"}]}' > "$T/g-chain.json"
entry a 2025-06-01 2025-06-01T12:00:00Z 40 > "$T/lv-chain.jsonl"
clamp_day=$(date -u -d '2026-12-01 - 366 days' +%Y-%m-%d)
echo f2 > "$T/cr/mode"; : > "$T/cr/hits.log"
b_ch=$(lv chain balance --json SYG_CREDIT_LEDGER="$T/lv-chain.jsonl" SYG_CREDIT_GRANTS="$T/g-chain.json" SYG_CREDIT_NOW=2026-12-01T12:00:00Z)
txt_ch=$(lv chain balance SYG_CREDIT_LEDGER="$T/lv-chain.jsonl" SYG_CREDIT_GRANTS="$T/g-chain.json" SYG_CREDIT_NOW=2026-12-01T12:00:00Z)
req_ch=$(head -n 1 "$T/cr/hits.log")
if near "$(jq .remaining_usd <<< "$b_ch")" 170 && near "$(jq .lapsed_usd <<< "$b_ch")" 60 && near "$(jq .spent_usd <<< "$b_ch")" 70 \
  && jq -e --arg cd "$clamp_day" '.source=="provider" and .estimate==true and .provider_unrecorded_days==1 and .provider_clamped==true and .provider_subday==false and .ledger_lapsed_usd==0 and .provider_window_start==$cd' <<< "$b_ch" > /dev/null \
  && [[ "$req_ch" == *"starting_at=${clamp_day}T00:00:00Z&"* ]] \
  && [ "$txt_ch" = $'api credit $170.00 est (exp 12-10, 8d)\nspent $70.00, lapsed $60.00, overage $0.00 (provider through 2026-10-03; today and spend before '"$clamp_day"$', from the ledger; provider spend without ledger rows on 1 day(s))' ]; then
  ok "provider clamped closure: window starts at $clamp_day (now - 366d), pre-clamp \$40 replayed (spent 70, lapsed 60, remaining 170), estimate true, basis names $clamp_day"
else bad "provider clamped closure: $b_ch / '$txt_ch' / '$req_ch'"; fi
}
phase_50
phase_51() {
# 30e. Sub-day grant times inside the window: G expires 10-03T06:00:00Z, L granted
#      10-03T12:00:00Z, provider $30 on 10-03, now 10-09 -> estimate true, source provider.
echo '{"grants":[{"amount":100,"granted":"2026-10-01","expires":"2026-10-03T06:00:00Z"},{"amount":100,"granted":"2026-10-03T12:00:00Z","expires":"2026-12-01"}]}' > "$T/g-subday.json"
echo f2 > "$T/cr/mode"; : > "$T/cr/hits.log"
b_sd=$(lv subday balance --json SYG_CREDIT_LEDGER="$T/f2-empty.jsonl" SYG_CREDIT_GRANTS="$T/g-subday.json" SYG_CREDIT_NOW=2026-10-09T15:00:00Z)
txt_sd=$(lv subday balance SYG_CREDIT_LEDGER="$T/f2-empty.jsonl" SYG_CREDIT_GRANTS="$T/g-subday.json" SYG_CREDIT_NOW=2026-10-09T15:00:00Z)
if jq -e '.source=="provider" and .estimate==true and .provider_unrecorded_days==1 and .provider_subday==true and .provider_window_start=="2026-10-03"' <<< "$b_sd" > /dev/null \
  && [[ "$txt_sd" == *'from the ledger; grant times mid-day; provider spend without ledger rows on 1 day(s))' ]]; then
  ok "provider sub-day grant times in window (06:00Z expiry, 12:00Z grant on 10-03) -> source provider, estimate true, provider_subday true, basis names mid-day (+1 unrecorded day)"
else bad "provider sub-day grant times: $b_sd / '$txt_sd'"; fi
}
phase_51
phase_52() {
# 30f. Fetch failure carries provider_window_start alongside provider_as_of null.
echo nodata > "$T/cr/mode"
b_fw=$(lv fb-wstart balance --json)
echo ok > "$T/cr/mode"
if jq -e '.source=="ledger" and .estimate==true and .provider_as_of==null and .provider_window_start=="2026-10-05" and .ledger_bridge_days==null' <<< "$b_fw" > /dev/null; then
  ok "provider fetch failure (nodata): provider_window_start set to 2026-10-05 alongside provider_as_of null"
else bad "provider fetch failure provider_window_start: $b_fw"; fi
}
phase_52
phase_53() {
# 30g. Sub-day expiry trigger only (G 10-01..10-03T06:00:00Z, L granted 10-03 date-only) -> estimate true.
echo '{"grants":[{"amount":100,"granted":"2026-10-01","expires":"2026-10-03T06:00:00Z"},{"amount":100,"granted":"2026-10-03","expires":"2026-12-01"}]}' > "$T/g-subday-exp.json"
echo f2 > "$T/cr/mode"; : > "$T/cr/hits.log"
b_sdg=$(lv subday-exp balance --json SYG_CREDIT_LEDGER="$T/f2-empty.jsonl" SYG_CREDIT_GRANTS="$T/g-subday-exp.json" SYG_CREDIT_NOW=2026-10-09T15:00:00Z)
if jq -e '.source=="provider" and .estimate==true and .provider_subday==true' <<< "$b_sdg" > /dev/null; then
  ok "provider sub-day expiry trigger only (G expires 10-03T06:00:00Z, L date-only) -> estimate true"
else bad "provider sub-day expiry trigger only: $b_sdg"; fi
}
phase_53
phase_54() {
# 30h. Sub-day grant trigger only (G 10-01..10-03 date-only, L granted 10-03T12:00:00Z) -> estimate true.
echo '{"grants":[{"amount":100,"granted":"2026-10-01","expires":"2026-10-03"},{"amount":100,"granted":"2026-10-03T12:00:00Z","expires":"2026-12-01"}]}' > "$T/g-subday-gr.json"
echo f2 > "$T/cr/mode"; : > "$T/cr/hits.log"
b_sdh=$(lv subday-gr balance --json SYG_CREDIT_LEDGER="$T/f2-empty.jsonl" SYG_CREDIT_GRANTS="$T/g-subday-gr.json" SYG_CREDIT_NOW=2026-10-09T15:00:00Z)
if jq -e '.source=="provider" and .estimate==true and .provider_subday==true' <<< "$b_sdh" > /dev/null; then
  ok "provider sub-day grant trigger only (G date-only, L granted 10-03T12:00:00Z) -> estimate true"
else bad "provider sub-day grant trigger only: $b_sdh"; fi
}
phase_54
phase_55() {
# 30i. Sub-day grant time today (L granted <now's day>T09:00:00Z alongside an older date-only
#      live grant, no other sub-day time) -> provider_subday false; estimate true on the
#      unrecorded settle-window day.
echo '{"grants":[{"amount":100,"granted":"2026-10-01","expires":"2026-12-01"},{"amount":50,"granted":"2026-10-09T09:00:00Z","expires":"2026-12-01"}]}' > "$T/g-subday-today.json"
echo f2 > "$T/cr/mode"; : > "$T/cr/hits.log"
b_sdi=$(lv subday-today balance --json SYG_CREDIT_LEDGER="$T/f2-empty.jsonl" SYG_CREDIT_GRANTS="$T/g-subday-today.json" SYG_CREDIT_NOW=2026-10-09T15:00:00Z)
if jq -e '.source=="provider" and .estimate==true and .provider_unrecorded_days==1 and .provider_subday==false' <<< "$b_sdi" > /dev/null; then
  ok "provider sub-day grant time today (10-09T09:00:00Z, after provider_as_of) -> provider_subday false, estimate true (1 unrecorded day)"
else bad "provider sub-day grant time today: $b_sdi"; fi
}
phase_55
phase_56() {
# 30j. Old grant out of the chain (O $50 granted 09-01 expires 09-10, ledger entry $20 on 09-05)
#      plus the case-30 grants -> lapsed_usd = 30 (O, ledger) + 70 (A, provider) = 100,
#      ledger_lapsed_usd == 30, basis names lapses before 10-01.
echo '{"grants":[{"amount":50,"granted":"2026-09-01","expires":"2026-09-10"},{"amount":100,"granted":"2026-10-01","expires":"2026-10-04"},{"amount":100,"granted":"2026-10-03","expires":"2026-12-01"}]}' > "$T/g-30j.json"
entry a 2026-09-05 2026-09-05T12:00:00Z 20 > "$T/lv-30j.jsonl"
echo f2 > "$T/cr/mode"; : > "$T/cr/hits.log"
b_30j=$(lv f2-30j balance --json SYG_CREDIT_LEDGER="$T/lv-30j.jsonl" SYG_CREDIT_GRANTS="$T/g-30j.json" SYG_CREDIT_NOW=2026-10-09T15:00:00Z)
txt_30j=$(lv f2-30j balance SYG_CREDIT_LEDGER="$T/lv-30j.jsonl" SYG_CREDIT_GRANTS="$T/g-30j.json" SYG_CREDIT_NOW=2026-10-09T15:00:00Z)
echo ok > "$T/cr/mode"
if near "$(jq .remaining_usd <<< "$b_30j")" 100 && near "$(jq .lapsed_usd <<< "$b_30j")" 100 \
  && near "$(jq .ledger_lapsed_usd <<< "$b_30j")" 30 && near "$(jq .spent_usd <<< "$b_30j")" 30 \
  && jq -e '.source=="provider" and .estimate==true and .provider_unrecorded_days==1 and .provider_clamped==false and .provider_subday==false' <<< "$b_30j" > /dev/null \
  && [ "$txt_30j" = $'api credit $100.00 est (exp 12-01, 52d)\nspent $30.00, lapsed $100.00, overage $0.00 (provider through 2026-10-03; today and lapses before 2026-10-01, from the ledger; provider spend without ledger rows on 1 day(s))' ]; then
  ok "provider per-grant lapse split: O (30 from ledger) + A (70 from provider) = 100 lapsed, ledger_lapsed_usd 30, basis names lapses before 2026-10-01 (+1 unrecorded day)"
else bad "provider per-grant lapse split: $b_30j / '$txt_30j'"; fi
}
phase_56
phase_57() {
# 30k. Clamped chain with an older out-of-chain lapsed grant (O $50 granted 11-01..12-01
#      before the chain, ledger entry $20 on 11-15) plus the case-30d chained grants
#      and pre-clamp $40 on 06-01 -> lapsed_usd = 30 (O, ledger) + 60 (chain, provider) = 90,
#      ledger_lapsed_usd == 30, provider_chain_start names the chain start, and the basis joins
#      today, lapses before <chain start> and spend before <clamp day>.
echo '{"grants":[{"amount":50,"granted":"2024-11-01","expires":"2024-12-01"},{"amount":100,"granted":"2025-01-01","expires":"2026-01-10"},{"amount":100,"granted":"2025-12-01","expires":"2026-12-10"},{"amount":100,"granted":"2026-11-01","expires":"2027-11-10"}]}' > "$T/g-30k.json"
{ entry o 2024-11-15 2024-11-15T12:00:00Z 20; entry a 2025-06-01 2025-06-01T12:00:00Z 40; } > "$T/lv-30k.jsonl"
echo f2 > "$T/cr/mode"; : > "$T/cr/hits.log"
b_30k=$(lv f2-30k balance --json SYG_CREDIT_LEDGER="$T/lv-30k.jsonl" SYG_CREDIT_GRANTS="$T/g-30k.json" SYG_CREDIT_NOW=2026-12-01T12:00:00Z)
txt_30k=$(lv f2-30k balance SYG_CREDIT_LEDGER="$T/lv-30k.jsonl" SYG_CREDIT_GRANTS="$T/g-30k.json" SYG_CREDIT_NOW=2026-12-01T12:00:00Z)
echo ok > "$T/cr/mode"
if near "$(jq .remaining_usd <<< "$b_30k")" 170 && near "$(jq .lapsed_usd <<< "$b_30k")" 90 \
  && near "$(jq .ledger_lapsed_usd <<< "$b_30k")" 30 && near "$(jq .spent_usd <<< "$b_30k")" 70 \
  && jq -e --arg cd "$clamp_day" '.source=="provider" and .estimate==true and .provider_unrecorded_days==1 and .provider_clamped==true and .provider_subday==false and .provider_chain_start=="2025-01-01" and .provider_window_start==$cd' <<< "$b_30k" > /dev/null \
  && [ "$txt_30k" = $'api credit $170.00 est (exp 12-10, 8d)\nspent $70.00, lapsed $90.00, overage $0.00 (provider through 2026-10-03; today, lapses before 2025-01-01 and spend before '"$clamp_day"$', from the ledger; provider spend without ledger rows on 1 day(s))' ]; then
  ok "provider clamped + pre-chain lapse: lapsed 90 (30 pre-chain + 60 in-chain), provider_chain_start 2025-01-01, three-part basis join"
else bad "provider clamped + pre-chain lapse: $b_30k / '$txt_30k'"; fi

}
phase_57
phase_58() {
local kcf t0
# 31. SYG_CREDIT_ADMIN_KEY_CMD: lazy command key source when ANTHROPIC_ADMIN_API_KEY is empty.
cat > "$T/key-ok.sh" <<EOF
#!/bin/bash
echo x >> "$T/key-calls"
printf 'fixture-admin-key\n'
EOF
cat > "$T/key-arg.sh" <<'EOF'
#!/bin/bash
[ "$1" = "two words" ] && [ "$#" = 1 ] && printf 'fixture-admin-key\n'
EOF
cat > "$T/key-fail.sh" <<EOF
#!/bin/bash
echo x >> "$T/key-fail-calls"
exit 1
EOF
cat > "$T/key-nl.sh" <<'EOF'
#!/bin/bash
printf 'a\nb\n'
EOF
cat > "$T/key-hang.sh" <<'EOF'
#!/bin/bash
sleep 60 &
echo $! > "$(dirname "$0")/key-hang.pid"
sleep 60
EOF
chmod +x "$T/key-ok.sh" "$T/key-arg.sh" "$T/key-fail.sh" "$T/key-nl.sh" "$T/key-hang.sh"
ref_env=$(lv kref balance --json)
: > "$T/key-calls"; : > "$T/cr/hits.log"; : > "$T/cr/argv.log"
b1=$(lv kcmd balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh")
b2=$(lv kcmd balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh" SYG_CREDIT_NOW=2026-10-09T15:01:00Z)
kcf="$T/cache-kcmd/claude-statusline/api-credit-live.json"
want_kid=$(printf 'cmd\0%s' "$T/key-ok.sh" | cache_ident)
if [ "$(jq -c '[.remaining_usd, .source]' <<< "$b1")" = "$(jq -c '[.remaining_usd, .source]' <<< "$ref_env")" ] \
  && [ "$(jq -c '[.remaining_usd, .source]' <<< "$b2")" = "$(jq -c '[.remaining_usd, .source]' <<< "$ref_env")" ] \
  && [ "$(nlines "$T/key-calls")" = 1 ] && [ "$(hits)" = 2 ] \
  && [ "$(jq -r 'keys[0]' "$kcf" | cut -d' ' -f1)" = "$want_kid" ] \
  && ! grep -q fixture-admin-key "$kcf" && [ -s "$T/cr/argv.log" ] && ! grep -q fixture-admin-key "$T/cr/argv.log"; then
  ok "SYG_CREDIT_ADMIN_KEY_CMD: matches env-key provider balance, runs once across TTL cache hit (1 call; 2 hits: cost + the usage 404 fallback), cache keyed by cmd HMAC"
else bad "SYG_CREDIT_ADMIN_KEY_CMD ok/lazy: b1=$b1 / b2=$b2 / calls=$(nlines "$T/key-calls") / hits=$(hits)"; fi
ba=$(lv karg balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-arg.sh 'two words'" SYG_CREDIT_KEY_CMD_TIMEOUT=invalid)
if [ "$(jq -c '[.remaining_usd, .source]' <<< "$ba")" = "$(jq -c '[.remaining_usd, .source]' <<< "$ref_env")" ] \
  && jq -e '.source=="provider" and .estimate==true and .provider_unrecorded_days==1' <<< "$ba" > /dev/null; then
  ok "SYG_CREDIT_ADMIN_KEY_CMD shlex: quoted 'two words' argument passed as one token -> source provider (invalid timeout falls back to 15)"
else bad "SYG_CREDIT_ADMIN_KEY_CMD shlex: $ba"; fi
: > "$T/key-fail-calls"
bf=$(lv kfail balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-fail.sh")
bf59=$(lv kfail balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-fail.sh" SYG_CREDIT_NOW=2026-10-09T15:00:59Z)
kf59=$(nlines "$T/key-fail-calls")
bf61=$(lv kfail balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-fail.sh" SYG_CREDIT_NOW=2026-10-09T15:01:01Z)
kf61=$(nlines "$T/key-fail-calls")
bn=$(lv knl balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-nl.sh")
if jq -e '.source=="ledger" and .estimate==true and .provider_as_of==null and .ledger_bridge_days==null' <<< "$bf" > /dev/null \
  && jq -e '.source=="ledger" and .estimate==true and .provider_as_of==null and .ledger_bridge_days==null' <<< "$bn" > /dev/null; then
  ok "SYG_CREDIT_ADMIN_KEY_CMD failure (exit 1) and embedded newline -> labeled ledger fallback"
else bad "SYG_CREDIT_ADMIN_KEY_CMD fallback: fail=$bf / nl=$bn"; fi
if [ "$kf59" = 1 ] && [ "$kf61" = 2 ] \
  && jq -e '.source=="ledger" and .estimate==true' <<< "$bf59" > /dev/null \
  && jq -e '.source=="ledger" and .estimate==true' <<< "$bf61" > /dev/null; then
  ok "SYG_CREDIT_ADMIN_KEY_CMD failure TTL: cached at +59 s (1 run), retried at +61 s (2 runs, not 300 s)"
else bad "SYG_CREDIT_ADMIN_KEY_CMD failure TTL: kf59=$kf59 kf61=$kf61 / $bf59 / $bf61"; fi
t0=$SECONDS
bh=$(lv khang balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-hang.sh" SYG_CREDIT_KEY_CMD_TIMEOUT=1)
elapsed=$(( SECONDS - t0 ))
if [ "$elapsed" -lt 30 ] && pid_gone "$(cat "$T/key-hang.pid" 2>/dev/null)" && jq -e '.source=="ledger" and .estimate==true and .provider_as_of==null and .ledger_bridge_days==null' <<< "$bh" > /dev/null; then
  ok "SYG_CREDIT_ADMIN_KEY_CMD timeout: background child holding stdout killed with process group (elapsed ${elapsed}s < 30s) -> source ledger"
else bad "SYG_CREDIT_ADMIN_KEY_CMD timeout: elapsed=${elapsed}s / $bh"; fi
: > "$T/key-calls"
be=$(lv kenv balance --json ANTHROPIC_ADMIN_API_KEY=fixture-admin-key SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh")
if [ ! -s "$T/key-calls" ] && jq -e '.source=="provider" and .estimate==true and .provider_unrecorded_days==1' <<< "$be" > /dev/null; then
  ok "SYG_CREDIT_ADMIN_KEY_CMD with ANTHROPIC_ADMIN_API_KEY set: env wins, command never run"
else bad "SYG_CREDIT_ADMIN_KEY_CMD env precedence: calls=$(nlines "$T/key-calls") / $be"; fi
}
phase_58
phase_59() {
# 31b. A CR/LF ANTHROPIC_ADMIN_API_KEY alongside a command: the env key is itself
#      unusable (a CR/LF key could inject a curl -K directive), so the command source
#      wins -> the provider balance, the command run once. Control: the kenv row above
#      (a clean env key short-circuits, the command never runs).
echo ok > "$T/cr/mode"; : > "$T/cr/hits.log"; : > "$T/key-calls"
b=$(lv kcr balance --json ANTHROPIC_ADMIN_API_KEY=$'bad\rkey' SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh")
if [ "$(jq -c '[.remaining_usd, .source, .estimate]' <<< "$b")" = "$(jq -c '[.remaining_usd, .source, .estimate]' <<< "$ref_env")" ] \
  && [ "$(nlines "$T/key-calls")" = 1 ] && [ "$(hits)" = 2 ]; then
  ok "CR/LF env key + command: the command source wins -> provider balance, command run once (2 hits: cost + the usage 404 fallback)"
else bad "CR/LF env key + command: $b / calls=$(nlines "$T/key-calls") / hits=$(hits)"; fi
}
phase_59
phase_60() {
# 31c. Cold-fetch lock: the miss path holds a non-blocking flock beside the live cache;
#      a render finding it held runs neither the key command nor the fetch (the labeled
#      ledger estimate, nothing cached), and a render after the release fetches.
klock_dir="$T/cache-klock/claude-statusline"; mkdir -p "$klock_dir"
: > "$T/key-calls"; : > "$T/cr/hits.log"
( exec 9>"$klock_dir/api-credit-live.json.lock"; flock -x 9; sleep 2 ) & khold=$!
sleep 0.3
b_held=$(lv klock balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh")
wait "$khold"
held_calls=$(nlines "$T/key-calls"); held_hits=$(hits)
b_free=$(lv klock balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh")
if [ "$held_calls" = 0 ] && [ "$held_hits" = 0 ] \
  && jq -e '.source=="ledger" and .estimate==true and .provider_as_of==null' <<< "$b_held" > /dev/null \
  && jq -e '.source=="provider" and .estimate==true and .provider_unrecorded_days==1' <<< "$b_free" > /dev/null; then
  ok "cold-fetch lock: lock held -> no key command, no fetch (cost or usage: no cost figure, no usage fetch), ledger estimate, nothing cached; released -> provider fetch (est)"
else bad "cold-fetch lock: held=$b_held calls=$held_calls hits=$held_hits / free=$b_free"; fi

}
phase_60
phase_60b() {
# 31d. Stale-served sum: a good provider sum of the same UTC day stands in for a fetch
#      that cannot run (lock held) or failed, marked provider_stale / month_stale.
local L0=2026-10-09T15:00:00Z L10=2026-10-09T15:10:00Z khold=
local ck=(ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh")
local fk=(ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-flip.sh")
local dir="$T/cache-stlock/claude-statusline" f ft fb s st sb w h0 k0
printf '#!/bin/bash\n[ -e %q ] && exit 1\necho fixture-admin-key\n' "$T/key-flip.fail" > "$T/key-flip.sh"
chmod +x "$T/key-flip.sh"
echo '{"grants":[{"amount":100,"granted":"2026-09-25","expires":"2026-10-21"}]}' > "$T/g-wide.json"
echo '{"data":[{"starting_at":"2026-09-30T00:00:00Z","results":[{"currency":"USD","amount":"900"}]},{"starting_at":"2026-10-02T00:00:00Z","results":[{"currency":"USD","amount":"400"}]},{"starting_at":"2026-10-05T00:00:00Z","results":[{"currency":"USD","amount":"370.289"}]},{"starting_at":"2026-10-08T00:00:00Z","results":[{"currency":"USD","amount":"1000"}]}],"has_more":false}' > "$T/cr/wide.json"
# isstale JSON: a provider figure marked with the 15:00 fetch.
isstale() { jq -e --arg at "$L0" '.source=="provider" and .provider_stale==true and .provider_fetched_at==$at' <<< "$1" > /dev/null; }
isfresh() { jq -e '.source=="provider" and ([keys[]|select(test("stale|fetched_at"))]|length)==0' <<< "$1" > /dev/null; }
# cached TEXT: balance text as a stale sum prints it (15:00Z is 18:00 in TZ XYZ-3).
cached() { sed '2s/)$/; provider cached 18:00)/' <<< "$1"; }

# Lock held: one plain record (command key) and one wider record (env key) in one cache.
echo ok > "$T/cr/mode"
f=$(lv stlock balance --json "${ck[@]}")
ft=$(lv stlock statusline "${ck[@]}" < /dev/null)
fb=$(lv stlock balance "${ck[@]}" TZ=XYZ-3)
echo wide > "$T/cr/mode"
lv stlock balance --json SYG_CREDIT_GRANTS="$T/g-wide.json" > /dev/null
echo ok > "$T/cr/mode"
cp "$dir/api-credit-live.json" "$T/stlock.before"
h0=$(hits); k0=$(nlines "$T/key-calls")
( exec 9>"$dir/api-credit-live.json.lock"; flock -x 9; : > "$T/stlock.held"; exec sleep 60 ) & khold=$!
for _ in $(seq 1 100); do [ -e "$T/stlock.held" ] && break; sleep 0.1; done
[ -e "$T/stlock.held" ] || bad "stale: lock holder did not start"
s=$(lv stlock balance --json "${ck[@]}" SYG_CREDIT_NOW=$L10)
st=$(lv stlock statusline "${ck[@]}" SYG_CREDIT_NOW=$L10 < /dev/null)
sb=$(lv stlock balance "${ck[@]}" TZ=XYZ-3 SYG_CREDIT_NOW=$L10)
w=$(lv stlock balance --month --json SYG_CREDIT_NOW=$L10)
kill "$khold" 2>/dev/null; wait "$khold" 2>/dev/null
if isfresh "$f" && isstale "$s" && [ "$(jq -c '[.remaining_usd,.spent_usd,.estimate]' <<< "$s")" = "$(jq -c '[.remaining_usd,.spent_usd,.estimate]' <<< "$f")" ] \
  && [ "$st" = "$ft" ] && [ "$sb" = "$(cached "$fb")" ] && [ "$(hits)" = $((h0 + 2)) ] && [ "$(nlines "$T/key-calls")" = $((k0 + 1)) ] \
  && cmp -s "$dir/api-credit-live.json" "$T/stlock.before"; then
  ok "stale: cost lock held + expired good record -> source provider, provider_stale, the record's fetched_at, same figures as fresh, the same status line, the cached time on balance's second line, no cost fetch; the usage family is independent: its cmd-source and env-source failure records both expired at L10 and refetch once each (+2 hits, +1 key-cmd call); a fresh result has no stale keys"
else bad "stale lock held: fresh=$f / held=$s / '$st' vs '$ft' / hits $(hits)/$h0"; fi
if isstale "$w" && jq -e --arg at "$L0" '.provider_window_start=="2026-10-05" and .month_source=="provider" and .month_stale==true and .month_fetched_at==$at' <<< "$w" > /dev/null \
  && near "$(jq .month_spend_usd <<< "$w")" 20.20289 && [ "$(hits)" = $((h0 + 2)) ]; then
  ok "stale: a wider-window stale record is sliced to the window (month 20.20289, 09-30 dropped) and stays marked"
else bad "stale covering slice: $w"; fi

# Failed fetch after a good one, then the cached failure, then a second failure.
f=$(lv stfail balance --json)
echo 401 > "$T/cr/mode"; : > "$T/cr/hits.log"
s=$(lv stfail balance --json SYG_CREDIT_NOW=$L10)
if isstale "$s" && [ "$(hits)" = 2 ] && [ "$(jq .remaining_usd <<< "$s")" = "$(jq .remaining_usd <<< "$f")" ]; then
  ok "stale: a failed cost fetch after a good one -> that same call serves the stale sum (2 hits: the 401 + the usage 404)"
else bad "stale same call: hits $(hits) / $s"; fi
s=$(lv stfail balance --json SYG_CREDIT_NOW=2026-10-09T15:11:00Z)
if isstale "$s" && [ "$(hits)" = 2 ]; then
  ok "stale: the next call (cached failure, no request) serves the stale sum"
else bad "stale cached failure: hits $(hits) / $s"; fi
s=$(lv stfail balance --json SYG_CREDIT_NOW=2026-10-09T15:20:00Z); h0=$(hits)
w=$(lv stfail balance --json SYG_CREDIT_NOW=2026-10-09T15:21:00Z)
if isstale "$s" && isstale "$w" && [ "$h0" = 4 ] && [ "$(hits)" = 4 ]; then
  ok "stale: a second failure carries the good sum forward (the failing call and the cached one after it; 4 hits: both families expired at 15:20 refetch once each)"
else bad "stale second failure: hits $h0/$(hits) / $s / $w"; fi
echo ok > "$T/cr/mode"

# Key-command failure after a good fetch (same command string, so the same ident).
lv stkey balance --json "${fk[@]}" > /dev/null
: > "$T/key-flip.fail"; : > "$T/cr/hits.log"
s=$(lv stkey balance --json "${fk[@]}" SYG_CREDIT_NOW=$L10)
w=$(lv stkey balance --json "${fk[@]}" SYG_CREDIT_NOW=2026-10-09T15:10:30Z)
rm -f "$T/key-flip.fail"
if isstale "$s" && isstale "$w" && [ "$(hits)" = 0 ]; then
  ok "stale: a key-command failure after a good fetch -> stale (the failing call and the cached one)"
else bad "stale key-cmd: hits $(hits) / $s / $w"; fi

# Same-end only: stale on the day itself, the ledger after the UTC rollover.
lv stroll balance --json > /dev/null
echo 401 > "$T/cr/mode"
s=$(lv stroll balance --json SYG_CREDIT_NOW=$L10)
w=$(lv stroll balance --json SYG_CREDIT_NOW=2026-10-10T00:10:00Z)
echo ok > "$T/cr/mode"
if isstale "$s" && jq -e '.source=="ledger" and .provider_as_of==null and ([keys[]|select(test("stale|fetched_at"))]|length)==0' <<< "$w" > /dev/null; then
  ok "stale: served on the same UTC day; after the rollover -> ledger, not yesterday's record"
else bad "stale rollover: $s / $w"; fi

# Anchored path (phase_40's anchor).
local an=(SYG_CREDIT_LEDGER="$T/anc/pv.jsonl" SYG_CREDIT_GRANTS="$T/missing.json")
echo anc > "$T/cr/mode"
f=$(lv stanc balance --json "${an[@]}" SYG_CREDIT_NOW=2026-10-14T15:00:00Z)
echo 401 > "$T/cr/mode"
s=$(lv stanc balance --json "${an[@]}" SYG_CREDIT_NOW=2026-10-14T15:10:00Z)
echo ok > "$T/cr/mode"
if isfresh "$f" && jq -e '.anchor_usd==50 and .source=="provider" and .provider_stale==true and .provider_fetched_at=="2026-10-14T15:00:00Z"' <<< "$s" > /dev/null \
  && [ "$(jq -c '[.remaining_usd,.estimate]' <<< "$s")" = "$(jq -c '[.remaining_usd,.estimate]' <<< "$f")" ]; then
  ok "stale: the anchored path is marked, same figures as fresh"
else bad "stale anchored: fresh=$f / $s"; fi

# balance --month after a failed union fetch.
echo wide > "$T/cr/mode"
f=$(lv stmonth balance --month --json)
ft=$(lv stmonth balance --month TZ=XYZ-3)
echo 401 > "$T/cr/mode"; : > "$T/cr/hits.log"
s=$(lv stmonth balance --month --json SYG_CREDIT_NOW=$L10)
st=$(lv stmonth balance --month TZ=XYZ-3 SYG_CREDIT_NOW=$L10)
echo ok > "$T/cr/mode"
if isfresh "$f" && isstale "$s" && jq -e --arg at "$L0" '.month_source=="provider" and .month_stale==true and .month_fetched_at==$at' <<< "$s" > /dev/null \
  && [ "$(jq -c '[.month_spend_usd,.month_estimate]' <<< "$s")" = "$(jq -c '[.month_spend_usd,.month_estimate]' <<< "$f")" ] \
  && [ "$st" = "$(cached "$ft")" ] && [ "$(hits)" = 2 ]; then
  ok "stale: balance --month after a failed fetch is marked (month_stale, month_fetched_at), same figures as fresh, the cached time on the second line, one cost request (+ the usage 404)"
else bad "stale month: hits $(hits) / fresh=$f / $s / '$st' vs '$ft'"; fi
unset -f cached isstale isfresh
}
phase_60b
phase_61() {
# 32. balance --month: month-to-date spend (provider closed days + ledger bridge, else ledger)
#     and multi-window cache (up to 4 windows; old 2-line cache treated as a miss).
cat > "$T/cr/month.json" <<'EOF'
{"data":[
 {"starting_at":"2026-10-02T00:00:00Z","ending_at":"2026-10-03T00:00:00Z","results":[{"currency":"USD","amount":"400"}]},
 {"starting_at":"2026-10-05T00:00:00Z","ending_at":"2026-10-06T00:00:00Z","results":[{"currency":"USD","amount":"370.289"}]},
 {"starting_at":"2026-10-08T00:00:00Z","ending_at":"2026-10-09T00:00:00Z","results":[{"currency":"USD","amount":"1000"}]}
],"has_more":false,"next_page":null}
EOF
{
  entry p 2026-09-30 2026-09-30T12:00:00Z 9
  entry q 2026-10-03 2026-10-03T12:00:00Z 6
  entry a 2026-10-06 2026-10-06T12:00:00Z 5
  entry o 2026-10-08 2026-10-08T12:00:00Z 1
  entry b 2026-10-09 2026-10-09T12:00:00Z 2.5
} > "$T/lv-month.jsonl"
echo month > "$T/cr/mode"; : > "$T/cr/hits.log"
}
phase_61
phase_62() {
# 32a. Without --month: no month_* keys and no month-window request.
b_nom=$(lv m-off balance --json SYG_CREDIT_LEDGER="$T/lv-month.jsonl")
if [ "$(hits)" = 2 ] && ! grep -q 'cost_report?starting_at=2026-10-01T00:00:00Z' "$T/cr/hits.log" \
  && jq -e '([keys[]|select(startswith("month_"))]|length)==0' <<< "$b_nom" > /dev/null; then
  ok "balance --json without --month: no month_* keys and no month-window request (2 hits: balance window + the usage 404 fallback)"
else bad "balance without --month: hits $(hits) / $(cat "$T/cr/hits.log") / $b_nom"; fi
}
phase_62
phase_63() {
local h_m1 h_m2
# 32b. Mid-month with admin key + single union fetch + covering cache reuse across balance --month and balance.
: > "$T/cr/hits.log"
b_m=$(lv m-on balance --month --json SYG_CREDIT_LEDGER="$T/lv-month.jsonl")
h_m1=$(hits)
b_m2=$(lv m-on balance --json SYG_CREDIT_LEDGER="$T/lv-month.jsonl" SYG_CREDIT_NOW=2026-10-09T15:01:00Z)
txt_m=$(lv m-on balance --month SYG_CREDIT_LEDGER="$T/lv-month.jsonl" SYG_CREDIT_NOW=2026-10-09T15:01:00Z)
h_m2=$(hits)
m_req=$(sed -n 1p "$T/cr/hits.log" | cut -f1)
if [ "$h_m1" = 2 ] && [ "$h_m2" = 2 ] \
  && [[ "$m_req" == *'starting_at=2026-10-01T00:00:00Z&ending_at=2026-10-09T00:00:00Z&'* ]] \
  && near "$(jq .spent_usd <<< "$b_m")" 16.20289 && near "$(jq .month_spend_usd <<< "$b_m")" 20.20289 \
  && jq -e '.provider_window_start=="2026-10-05" and .month_start=="2026-10-01" and .month_as_of=="2026-10-08" and .month_source=="provider" and .month_bridge_days==1 and .month_estimate==true' <<< "$b_m" > /dev/null \
  && jq -e '.provider_window_start=="2026-10-05"' <<< "$b_m2" > /dev/null \
  && near "$(jq .remaining_usd <<< "$b_m2")" 83.79711 \
  && [ "$(head -n 1 <<< "$txt_m")" = 'api credit $83.80 est (exp 10-21, 11d) · month $20.20 est' ]; then
  ok "balance --month mid-month with admin key: single union fetch [2026-10-01, 2026-10-09), provider_window_start 2026-10-05, month_spend_usd 20.20289 (17.70289 provider + 2.50 today), cached across follow-up balance call, text est-marked on both amounts (' · month \$20.20 est')"
else bad "balance --month mid-month: h=$h_m1/$h_m2 req='$m_req' / $b_m / '$txt_m'"; fi
}
phase_63
phase_64() {
# 32c. Mid-month without admin key: ledger-only, month_source ledger, month_as_of null.
: > "$T/cr/hits.log"
b_mnk=$(ac SYG_CREDIT_LEDGER="$T/lv-month.jsonl" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_NOW="$LNOW" -- balance --month --json)
txt_mnk=$(ac SYG_CREDIT_LEDGER="$T/lv-month.jsonl" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_NOW="$LNOW" -- balance --month | head -n 1)
if [ "$(hits)" = 0 ] && near "$(jq .month_spend_usd <<< "$b_mnk")" 14.5 \
  && jq -e '.month_start=="2026-10-01" and .month_source=="ledger" and .month_as_of==null and .month_bridge_days==0' <<< "$b_mnk" > /dev/null \
  && [ "$txt_mnk" = 'api credit $91.50 est (exp 10-21, 11d) · month $14.50 est' ]; then
  ok "balance --month without admin key: ledger-only (6 + 5 + 1 + 2.5 = 14.50, 09-30 excluded; the 10-08 entry sits on the provider as_of day in 32b and must not be double-counted there), month_source ledger, month_as_of null, text appends ' · month \$14.50 est'"
else bad "balance --month no-key: hits $(hits) / $b_mnk / '$txt_mnk'"; fi
}
phase_64
phase_65() {
# 32d. On the 1st of the month: no fetch for the month window, ledger only.
echo '{"grants":[{"amount":100,"granted":"2026-09-25","expires":"2026-10-21"}]}' > "$T/g-sep.json"
{ entry p 2026-09-30 2026-09-30T12:00:00Z 9; entry r 2026-10-01 2026-10-01T08:00:00Z 3; } > "$T/lv-first.jsonl"
: > "$T/cr/hits.log"
b_1st=$(lv m-1st balance --month --json SYG_CREDIT_LEDGER="$T/lv-first.jsonl" SYG_CREDIT_GRANTS="$T/g-sep.json" SYG_CREDIT_NOW=2026-10-01T12:00:00Z)
if [ "$(hits)" = 2 ] && ! grep -q 'cost_report?starting_at=2026-10-01T00:00:00Z' "$T/cr/hits.log" \
  && near "$(jq .month_spend_usd <<< "$b_1st")" 3 \
  && jq -e '.month_start=="2026-10-01" and .month_source=="ledger" and .month_as_of==null and .month_bridge_days==0 and .source=="provider"' <<< "$b_1st" > /dev/null; then
  ok "balance --month on the 1st of the month: no month-window fetch (only the balance window and the usage 404 fallback), month_spend_usd 3.00 from ledger, month_source ledger"
else bad "balance --month 1st: hits $(hits) / $(cat "$T/cr/hits.log") / $b_1st"; fi
}
phase_65
phase_66() {
# 32e. Fetch failure: falls back to ledger, month_source ledger.
echo 401 > "$T/cr/mode"; : > "$T/cr/hits.log"
b_mf=$(lv m-fail balance --month --json SYG_CREDIT_LEDGER="$T/lv-month.jsonl")
txt_mf=$(lv m-fail balance --month SYG_CREDIT_LEDGER="$T/lv-month.jsonl" | head -n 1)
echo ok > "$T/cr/mode"
if near "$(jq .month_spend_usd <<< "$b_mf")" 14.5 \
  && jq -e '.month_start=="2026-10-01" and .month_source=="ledger" and .month_as_of==null and .month_bridge_days==0 and .source=="ledger"' <<< "$b_mf" > /dev/null \
  && [ "$txt_mf" = 'api credit $91.50 est (exp 10-21, 11d) · month $14.50 est' ]; then
  ok "balance --month fetch failure: falls back to ledger (14.50), month_source ledger, month_as_of null"
else bad "balance --month failure: $b_mf / '$txt_mf'"; fi
}
phase_66
phase_67() {
# 32e2. Provider answers with no bucket this month (as_of before month_start): all ledger, labelled ledger.
echo nobucket > "$T/cr/mode"; : > "$T/cr/hits.log"
b_mnb=$(lv m-nob balance --month --json SYG_CREDIT_LEDGER="$T/lv-month.jsonl")
echo ok > "$T/cr/mode"
if near "$(jq .month_spend_usd <<< "$b_mnb")" 14.5 \
  && jq -e '.month_source=="ledger" and .month_as_of==null and .month_bridge_days==0' <<< "$b_mnb" > /dev/null; then
  ok "balance --month with no provider bucket this month: all-ledger 14.50 labelled month_source ledger, month_as_of null"
else bad "balance --month no bucket: $b_mnb"; fi
}
phase_67
phase_68() {
# 32f. Anchored balance with --month: month figure is independent of the anchor.
echo anc > "$T/cr/mode"; : > "$T/cr/hits.log"
b_am=$(pv anc-m balance --month --json)
echo ok > "$T/cr/mode"
if near "$(jq .remaining_usd <<< "$b_am")" 41.5 && near "$(jq .spent_usd <<< "$b_am")" 8.5 && near "$(jq .month_spend_usd <<< "$b_am")" 9.5 \
  && jq -e '.anchor_usd==50 and .month_start=="2026-10-01" and .month_source=="provider" and .month_as_of=="2026-10-13" and .month_bridge_days==1' <<< "$b_am" > /dev/null; then
  ok "balance --month with anchor: remaining 41.50 and spent 8.50 from anchor, month_spend_usd 9.50 (5.00 + 3.00 + 1.50) independent of anchor"
else bad "balance --month with anchor: $b_am"; fi
}
phase_68
phase_69() {
local capf cap_i=1
# 32g. Old 2-line cache format treated as a miss and overwritten; cache caps at 4 windows.
mkdir -p "$T/cache-oldfmt/claude-statusline"
printf 'deadbeef %s 2026-10-05T00:00:00Z 2026-10-09T00:00:00Z\n{"as_of":"2026-10-08","days":{},"fetched_at":"2026-10-09T15:00:00Z","spent":"0"}\n' "$CR" > "$T/cache-oldfmt/claude-statusline/api-credit-live.json"
: > "$T/cr/hits.log"
b_oldc=$(lv oldfmt balance --json)
if [ "$(hits)" = 2 ] && jq -e 'type=="object" and (keys|length)==1' "$T/cache-oldfmt/claude-statusline/api-credit-live.json" > /dev/null \
  && near "$(jq .spent_usd <<< "$b_oldc")" 16.20289; then
  ok "cache: old 2-line format treated as a miss and overwritten with JSON object (2 hits: cost + the usage 404 fallback)"
else bad "cache old format: hits $(hits) / $b_oldc / $(cat "$T/cache-oldfmt/claude-statusline/api-credit-live.json")"; fi
for d in 06 05 04 03 02; do
  echo "{\"grants\":[{\"amount\":100,\"granted\":\"2026-10-$d\",\"expires\":\"2026-10-21\"}]}" > "$T/g-cap-$d.json"
  lv cap4 balance --json SYG_CREDIT_GRANTS="$T/g-cap-$d.json" SYG_CREDIT_NOW="2026-10-09T15:0${cap_i}:00Z" > /dev/null
  cap_i=$((cap_i + 1))
done
capf="$T/cache-cap4/claude-statusline/api-credit-live.json"
if [ "$(jq 'keys|length' "$capf")" = 4 ] && ! jq -e 'any(keys[]; contains("2026-10-06T00:00:00Z"))' "$capf" > /dev/null \
  && jq -e 'any(keys[]; contains("2026-10-02T00:00:00Z"))' "$capf" > /dev/null; then
  ok "cache cap: 5 windows fetched -> at most 4 kept, oldest evicted"
else bad "cache cap: $(cat "$capf")"; fi

}
phase_69
phase_70() {
# 33. Recent provider days settle window (SYG_CREDIT_SETTLE_DAYS, default 2):
#     closed days in [as_of - (N-1), as_of] within the fetch window take max(provider, ledger).
echo ok > "$T/cr/mode"
}
phase_70
phase_71() {
# 33a. ledger > provider on as_of (10-08: ledger 9 + 6 = 15 vs provider 10): ledger amount used,
#      estimate true, provider_unsettled_days 1, statusline text has "est".
{ entry a1 2026-10-08 2026-10-08T10:00:00Z 9; entry a2 2026-10-08 2026-10-08T18:00:00Z 6; entry b 2026-10-09 2026-10-09T12:00:00Z 2.5; } > "$T/lv-s-asof.jsonl"
b_sa=$(lv s-asof balance --json SYG_CREDIT_LEDGER="$T/lv-s-asof.jsonl")
txt_sa=$(lv s-asof statusline SYG_CREDIT_LEDGER="$T/lv-s-asof.jsonl" < /dev/null)
if near "$(jq .spent_usd <<< "$b_sa")" 21.20289 && near "$(jq .remaining_usd <<< "$b_sa")" 78.79711 \
  && jq -e '.source=="provider" and .estimate==true and .provider_unsettled_days==1 and .provider_as_of=="2026-10-08"' <<< "$b_sa" > /dev/null \
  && [ "$txt_sa" = 'api credit $78.80 est (exp 10-21, 11d)' ]; then
  ok "settle window: ledger (15.00) > provider (10.00) on as_of -> spent 21.20289, remaining 78.79711, estimate true, unsettled 1, text has est"
else bad "settle window ledger > provider on as_of: $b_sa / '$txt_sa'"; fi

}
phase_71
phase_72() {
# 33b. provider > ledger on as_of (10-08: provider 10 vs ledger 6): provider amount used,
#      estimate true (1 unrecorded day), provider_unsettled_days 0.
{ entry a 2026-10-08 2026-10-08T12:00:00Z 6; entry b 2026-10-09 2026-10-09T12:00:00Z 2.5; } > "$T/lv-s-prov.jsonl"
b_sp=$(lv s-prov balance --json SYG_CREDIT_LEDGER="$T/lv-s-prov.jsonl")
txt_sp=$(lv s-prov statusline SYG_CREDIT_LEDGER="$T/lv-s-prov.jsonl" < /dev/null)
if near "$(jq .spent_usd <<< "$b_sp")" 16.20289 && near "$(jq .remaining_usd <<< "$b_sp")" 83.79711 \
  && jq -e '.source=="provider" and .estimate==true and .provider_unrecorded_days==1 and .provider_unsettled_days==0' <<< "$b_sp" > /dev/null \
  && [ "$txt_sp" = 'api credit $83.80 est (exp 10-21, 11d)' ]; then
  ok "settle window: provider (10.00) > ledger (6.00) on as_of -> provider amount used, estimate true (1 unrecorded day), unsettled 0"
else bad "settle window provider > ledger: $b_sp / '$txt_sp'"; fi

}
phase_72
phase_73() {
# 33c. Days older than N (10-05 ledger 20 vs provider 3.70289; 10-06 ledger 5 vs provider 0,
#      with as_of 10-08 and N=2 -> settle window is 10-07..10-08): provider amount used.
{ entry o1 2026-10-05 2026-10-05T12:00:00Z 20; entry o2 2026-10-06 2026-10-06T12:00:00Z 5; entry b 2026-10-09 2026-10-09T12:00:00Z 2.5; } > "$T/lv-s-old.jsonl"
b_so=$(lv s-old balance --json SYG_CREDIT_LEDGER="$T/lv-s-old.jsonl")
if near "$(jq .spent_usd <<< "$b_so")" 16.20289 && near "$(jq .remaining_usd <<< "$b_so")" 83.79711 \
  && jq -e '.source=="provider" and .estimate==true and .provider_unrecorded_days==1 and .provider_unsettled_days==0' <<< "$b_so" > /dev/null; then
  ok "settle window: ledger > provider on days older than N (10-05, 10-06 with as_of 10-08, N=2) -> provider amount used (est true: 1 unrecorded day on as_of)"
else bad "settle window older than N: $b_so"; fi

}
phase_73
phase_74() {
# 33d. SYG_CREDIT_SETTLE_DAYS=0: neither direction marks — estimate false, unrecorded 0,
#      unsettled 0; the default N=2 (b_sp, phase_72) marks the provider > ledger day.
b_s0=$(lv s-asof balance --json SYG_CREDIT_LEDGER="$T/lv-s-asof.jsonl" SYG_CREDIT_SETTLE_DAYS=0)
txt_s0=$(lv s-asof statusline SYG_CREDIT_LEDGER="$T/lv-s-asof.jsonl" SYG_CREDIT_SETTLE_DAYS=0 < /dev/null)
if [ "$txt_s0" = 'api credit $83.80 (exp 10-21, 11d)' ] \
  && jq -e '.estimate==false and .provider_unrecorded_days==0 and .provider_unsettled_days==0' <<< "$b_s0" > /dev/null \
  && jq -e '.estimate==true and .provider_unrecorded_days==1' <<< "$b_sp" > /dev/null; then
  ok "SYG_CREDIT_SETTLE_DAYS=0: no marks (est false, unrecorded 0, unsettled 0) vs default N=2 marking the provider>ledger day (est true, unrecorded 1)"
else bad "SYG_CREDIT_SETTLE_DAYS=0: $b_s0 / '$txt_s0' vs $b_sp"; fi

}
phase_74
phase_75() {
# 33e. SYG_CREDIT_SETTLE_DAYS=bogus (and empty or negative): behaves as 2.
{ entry o 2026-10-06 2026-10-06T12:00:00Z 5; entry d1 2026-10-07 2026-10-07T12:00:00Z 4; entry d2 2026-10-08 2026-10-08T12:00:00Z 15; entry b 2026-10-09 2026-10-09T12:00:00Z 2.5; } > "$T/lv-s-2d.jsonl"
b_s2=$(lv s-2d balance --json SYG_CREDIT_LEDGER="$T/lv-s-2d.jsonl")
b_sbog=$(lv s-2d balance --json SYG_CREDIT_LEDGER="$T/lv-s-2d.jsonl" SYG_CREDIT_SETTLE_DAYS=bogus)
b_semp=$(lv s-2d balance --json SYG_CREDIT_LEDGER="$T/lv-s-2d.jsonl" SYG_CREDIT_SETTLE_DAYS=)
b_sneg=$(lv s-2d balance --json SYG_CREDIT_LEDGER="$T/lv-s-2d.jsonl" SYG_CREDIT_SETTLE_DAYS=-1)
b_s1=$(lv s-2d balance --json SYG_CREDIT_LEDGER="$T/lv-s-2d.jsonl" SYG_CREDIT_SETTLE_DAYS=1)
if near "$(jq .spent_usd <<< "$b_s2")" 25.20289 && near "$(jq .remaining_usd <<< "$b_s2")" 74.79711 \
  && jq -e '.estimate==true and .provider_unsettled_days==2' <<< "$b_s2" > /dev/null \
  && [ "$b_sbog" = "$b_s2" ] && [ "$b_semp" = "$b_s2" ] && [ "$b_sneg" = "$b_s2" ] \
  && near "$(jq .spent_usd <<< "$b_s1")" 21.20289 && jq -e '.provider_unsettled_days==1' <<< "$b_s1" > /dev/null; then
  ok "SYG_CREDIT_SETTLE_DAYS=bogus (and empty/-1): behaves as 2 (10-07 +4 and 10-08 +5 settled, 10-06 ignored -> unsettled 2; N=1 -> unsettled 1)"
else bad "SYG_CREDIT_SETTLE_DAYS=bogus: s2=$b_s2 / bog=$b_sbog / s1=$b_s1"; fi

}
phase_75
phase_76() {
# 33f. Anchored path with ledger > provider on the anchor day: max applied before pre-anchor subtraction.
{ entry a 2026-10-12 2026-10-12T10:00:00Z 1; entry b 2026-10-12 2026-10-12T14:00:00Z 7
  entry c 2026-10-13 2026-10-13T12:00:00Z 2.5; entry d 2026-10-14 2026-10-14T12:00:00Z 1.5; } > "$T/anc/pv-settle.jsonl"
ac SYG_CREDIT_LEDGER="$T/anc/pv-settle.jsonl" SYG_CREDIT_NOW="$PNOW" -- calibrate 50 --at 2026-10-12T12:00:00Z > /dev/null
echo anc > "$T/cr/mode"
b_as=$(lv anc-s balance --json SYG_CREDIT_LEDGER="$T/anc/pv-settle.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW="$PNOW")
txt_as=$(lv anc-s statusline SYG_CREDIT_LEDGER="$T/anc/pv-settle.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW="$PNOW" < /dev/null)
if near "$(jq .remaining_usd <<< "$b_as")" 38.5 && near "$(jq .spent_usd <<< "$b_as")" 11.5 \
  && jq -e '.source=="provider" and .estimate==true and .provider_unsettled_days==1 and .provider_as_of=="2026-10-13" and .anchor_usd==50' <<< "$b_as" > /dev/null \
  && [ "$txt_as" = 'api credit $38.50 est' ]; then
  ok "anchor + settle window: 10-12 ledger 8.00 > provider 5.00 -> (8.00 - 1.00 pre) + 3.00 + 1.50 = 11.50 spent, remaining 38.50, estimate true, unsettled 1"
else bad "anchor + settle window: $b_as / '$txt_as'"; fi

}
phase_76
phase_77() {
# 33g. balance --month: settle-window excess added to month_spend_usd, month_estimate true, text has "est".
echo month > "$T/cr/mode"
b_ms=$(lv m-settle balance --month --json SYG_CREDIT_LEDGER="$T/lv-s-2d.jsonl")
txt_ms=$(lv m-settle balance --month SYG_CREDIT_LEDGER="$T/lv-s-2d.jsonl" | head -n 1)
echo ok > "$T/cr/mode"
if near "$(jq .month_spend_usd <<< "$b_ms")" 29.20289 \
  && jq -e '.month_source=="provider" and .month_estimate==true and .month_as_of=="2026-10-08" and .month_bridge_days==1' <<< "$b_ms" > /dev/null \
  && jq -e '.month_estimate==true' <<< "$b_m" > /dev/null \
  && jq -e '.month_estimate==true' <<< "$b_mnk" > /dev/null \
  && [ "$txt_ms" = 'api credit $74.80 est (exp 10-21, 11d) · month $29.20 est' ]; then
  ok "balance --month + settle window: provider 17.70289 + excess 9.00 (10-07 +4, 10-08 +5; 10-06 excluded) + 2.50 today = 29.20289, month_source provider, month_estimate true, text ' · month \$29.20 est'"
else bad "balance --month + settle window: $b_ms / '$txt_ms' / b_m=$b_m"; fi

}
phase_77
phase_78() {
# 34. Per-request long-prompt rate cards (price-table --json .long) and settle-window edge cases.
cat > "$T/prices-long.json" <<'EOF'
{"or_keys":[],"table":{
 "m-long":{"input":1,"output":2,"cacheRead":0.5,"cacheWrite":1.25},
 "m-bad":{"input":1,"output":2,"cacheRead":0.5,"cacheWrite":1.25},
 "claude-long":{"input":1,"output":2,"cacheRead":0.5,"cacheWrite":1.25}
},"long":{
 "m-long":{"above":1000,"input":10,"output":20,"cacheRead":5,"cacheWrite":12.5},
 "claude-long":{"above":1000,"input":10,"output":20,"cacheRead":5,"cacheWrite":12.5},
 "m-orphan":{"above":1000,"input":10,"output":20,"cacheRead":5,"cacheWrite":12.5},
 "m-bad":{"above":1000,"input":10,"output":20,"cacheRead":5}
}}
EOF
printf '#!/bin/bash\n[ "$1" = --json ] || exit 9\ncat %q\n' "$T/prices-long.json" > "$T/pt-long.sh"
chmod +x "$T/pt-long.sh"

}
phase_78
phase_79() {
# 34a. Long card threshold (above: 1000): prompt = input + cache_read + cache_write_5m + cache_write_1h.
#      - L1000: prompt = 400 + 300 + 200 + 100 = 1000 (output 500 excluded from prompt) -> base rates:
#        (400*1 + 500*2 + 300*0.5 + 200*1.25 + 100*2*1) / 1e6 = (400 + 1000 + 150 + 250 + 200) / 1e6 = 0.002
#      - L1001: prompt = 401 + 300 + 200 + 100 = 1001 > 1000 -> long rates (1h write at 2x long input = 20):
#        (401*10 + 500*20 + 300*5 + 200*12.5 + 100*2*10) / 1e6 = (4010 + 10000 + 1500 + 2500 + 2000) / 1e6 = 0.02001
uline msg-l1 req-l1 m-long ${D1}T10:00:00Z 400 500 300 200 100 > "$P/L1000.jsonl"
uline msg-l2 req-l2 m-long ${D1}T10:01:00Z 401 500 300 200 100 > "$P/L1001.jsonl"
hk L1000 "$T/l1000/l.jsonl" SYG_CREDIT_PRICE_TABLE_CMD="$T/pt-long.sh"
hk L1001 "$T/l1001/l.jsonl" SYG_CREDIT_PRICE_TABLE_CMD="$T/pt-long.sh"
e1000=$(cat "$T/l1000/l.jsonl")
e1001=$(cat "$T/l1001/l.jsonl")
if near "$(jq .cost_usd <<< "$e1000")" 0.002 && near "$(jq .cost_usd <<< "$e1001")" 0.02001 \
  && jq -e '.models["m-long"].cost_usd==0.002 and .unpriced_models==[]' <<< "$e1000" > /dev/null \
  && jq -e '.models["m-long"].cost_usd==0.02001 and .unpriced_models==[]' <<< "$e1001" > /dev/null; then
  ok "long card: prompt 1000 (== above) -> base rates (0.002); prompt 1001 (> above) -> long rates incl. 2x long input on 1h write (0.02001)"
else bad "long card 1000 vs 1001: $e1000 / $e1001"; fi

}
phase_79
phase_80() {
# 34b. Orphan long card (m-orphan has no table row) and malformed card (m-bad missing cacheWrite):
#      both ignored without crash; m-bad prices at base rates (1M input -> 1.00), m-orphan stays unpriced.
{ uline msg-lb1 req-lb1 m-bad ${D1}T10:00:00Z $M 0; uline msg-lb2 req-lb2 m-orphan ${D1}T10:01:00Z 2000 0; } > "$P/LBAD.jsonl"
hk LBAD "$T/lbad/l.jsonl" SYG_CREDIT_PRICE_TABLE_CMD="$T/pt-long.sh"
ebad=$(cat "$T/lbad/l.jsonl")
if near "$(jq .cost_usd <<< "$ebad")" 1 \
  && jq -e '.models["m-bad"].cost_usd==1 and .models["m-orphan"].cost_usd==null and .unpriced_models==["m-orphan"]' <<< "$ebad" > /dev/null; then
  ok "long card validation: orphan long card (no table row) and malformed card (missing cacheWrite) ignored -> base pricing 1.00, no crash"
else bad "long card validation: $ebad"; fi

}
phase_80
phase_81() {
# 34c. A price-table stub with no "long" key at all ($T/prices.json) prices as before.
uline msg-lnl req-lnl m-a ${D1}T10:00:00Z $M $((M / 2)) > "$P/LNOLONG.jsonl"
hk LNOLONG "$T/lnolong/l.jsonl"
enolong=$(cat "$T/lnolong/l.jsonl")
if jq -e 'has("long")|not' "$T/prices.json" > /dev/null && near "$(jq .cost_usd <<< "$enolong")" 2 \
  && jq -e '.models["m-a"].cost_usd==2 and .unpriced_models==[]' <<< "$enolong" > /dev/null; then
  ok "long card absent: stub without 'long' key prices m-a (1M in + 0.5M out = 2.00) unchanged"
else bad "long card absent: $enolong"; fi

}
phase_81
phase_82() {
# 34c2. Float above in long card: integral 1000.0 prices prompt 1001 on the long card (0.02001);
#       non-integral 1000.5 is ignored -> base rates (0.002001).
cat > "$T/prices-long-flt.json" <<'EOF'
{"or_keys":[],"table":{
 "m-flt-int":{"input":1,"output":2,"cacheRead":0.5,"cacheWrite":1.25},
 "m-flt-frac":{"input":1,"output":2,"cacheRead":0.5,"cacheWrite":1.25}
},"long":{
 "m-flt-int":{"above":1000.0,"input":10,"output":20,"cacheRead":5,"cacheWrite":12.5},
 "m-flt-frac":{"above":1000.5,"input":10,"output":20,"cacheRead":5,"cacheWrite":12.5}
}}
EOF
printf '#!/bin/bash\n[ "$1" = --json ] || exit 9\ncat %q\n' "$T/prices-long-flt.json" > "$T/pt-long-flt.sh"
chmod +x "$T/pt-long-flt.sh"
uline msg-lf1 req-lf1 m-flt-int ${D1}T10:00:00Z 401 500 300 200 100 > "$P/LFLT1.jsonl"
uline msg-lf2 req-lf2 m-flt-frac ${D1}T10:01:00Z 401 500 300 200 100 > "$P/LFLT2.jsonl"
hk LFLT1 "$T/lflt1/l.jsonl" SYG_CREDIT_PRICE_TABLE_CMD="$T/pt-long-flt.sh"
hk LFLT2 "$T/lflt2/l.jsonl" SYG_CREDIT_PRICE_TABLE_CMD="$T/pt-long-flt.sh"
eflt1=$(cat "$T/lflt1/l.jsonl")
eflt2=$(cat "$T/lflt2/l.jsonl")
if near "$(jq .cost_usd <<< "$eflt1")" 0.02001 && near "$(jq .cost_usd <<< "$eflt2")" 0.002001 \
  && jq -e '.models["m-flt-int"].cost_usd==0.02001 and .unpriced_models==[]' <<< "$eflt1" > /dev/null \
  && jq -e '.models["m-flt-frac"].cost_usd==0.002001 and .unpriced_models==[]' <<< "$eflt2" > /dev/null; then
  ok "long card float above: integral 1000.0 prices prompt 1001 on long card (0.02001); non-integral 1000.5 ignored -> base rates (0.002001)"
else bad "long card float above: $eflt1 / $eflt2"; fi

}
phase_82
phase_83() {
# 34d. Clamped provider window together with the settle window:
#      g-chain.json (3x $100 chained grants) at a "now" over a year past the first grant
#      clamps the window to clamp_day. A pre-clamp ledger entry ($40) draws grant 1 to $60,
#      which then lapses (lapsed 60); on the provider as_of day (f2.json: provider $30) the
#      ledger has $45 -> the settle window takes $45 (unsettled 1); today has $5 bridged
#      -> spent 40 + 45 + 5 = 90, remaining 200 - 50 = 150.
{ entry pre 2025-06-01 2025-06-01T12:00:00Z 40; entry s 2026-10-03 2026-10-03T12:00:00Z 45; entry t 2026-12-01 2026-12-01T08:00:00Z 5; } > "$T/lv-s-clamp.jsonl"
echo f2 > "$T/cr/mode"; : > "$T/cr/hits.log"
b_sc=$(lv s-clamp balance --json SYG_CREDIT_LEDGER="$T/lv-s-clamp.jsonl" SYG_CREDIT_GRANTS="$T/g-chain.json" SYG_CREDIT_NOW=2026-12-01T12:00:00Z)
b_sc0=$(lv s-clamp balance --json SYG_CREDIT_LEDGER="$T/lv-s-clamp.jsonl" SYG_CREDIT_GRANTS="$T/g-chain.json" SYG_CREDIT_NOW=2026-12-01T12:00:00Z SYG_CREDIT_SETTLE_DAYS=0)
echo ok > "$T/cr/mode"
if near "$(jq .spent_usd <<< "$b_sc")" 90 && near "$(jq .remaining_usd <<< "$b_sc")" 150 && near "$(jq .lapsed_usd <<< "$b_sc")" 60 \
  && jq -e --arg cd "$clamp_day" '.source=="provider" and .estimate==true and .provider_clamped==true and .provider_unsettled_days==1 and .provider_window_start==$cd and .provider_as_of=="2026-10-03" and .ledger_bridge_days==1' <<< "$b_sc" > /dev/null \
  && near "$(jq .spent_usd <<< "$b_sc0")" 75 && near "$(jq .remaining_usd <<< "$b_sc0")" 165 \
  && jq -e '.provider_clamped==true and .provider_unsettled_days==0 and .estimate==true' <<< "$b_sc0" > /dev/null; then
  ok "settle window + clamped provider window: pre-clamp 40 + settled 45 (vs 30) + bridged 5 = 90 spent, remaining 150, clamped true, unsettled 1 (N=0 -> 75 spent, unsettled 0)"
else bad "settle window + clamped window: $b_sc / $b_sc0"; fi

}
phase_83
phase_84() {
# 34e. cost_report with no dated bucket (nobucket.json -> as_of is the day before the
#      window start): settle rows empty, provider_unsettled_days 0 even when the ledger
#      has an entry on the as_of day; in-window entries are bridged.
{ entry pre 2026-10-04 2026-10-04T12:00:00Z 99; entry a 2026-10-06 2026-10-06T12:00:00Z 5; entry b 2026-10-09 2026-10-09T12:00:00Z 2.5; } > "$T/lv-s-nobucket.jsonl"
echo nobucket > "$T/cr/mode"
b_snb=$(lv s-nobucket balance --json SYG_CREDIT_LEDGER="$T/lv-s-nobucket.jsonl")
echo ok > "$T/cr/mode"
if near "$(jq .spent_usd <<< "$b_snb")" 7.5 && near "$(jq .remaining_usd <<< "$b_snb")" 92.5 \
  && jq -e '.source=="provider" and .estimate==false and .provider_as_of=="2026-10-04" and .provider_window_start=="2026-10-05" and .provider_unsettled_days==0 and .ledger_bridge_days==2' <<< "$b_snb" > /dev/null; then
  ok "settle window + no dated bucket (as_of 2026-10-04 before window 2026-10-05): settle rows empty, provider_unsettled_days 0, estimate false, in-window 7.50 bridged"
else bad "settle window + no dated bucket: $b_snb"; fi

}
phase_84
# 35. Per-kind remaining credit (remaining_by_kind, "by kind:" line, calibrate --kind).
phase_86() {
# 35a. No anchor: grants A (kind "promo", $10, expires 10-20), B (kind "paid", $5,
#      expires 10-25), C (no kind, $3, no expiry).
#      - Spend $4 on 10-05 draws from soonest-expiring A ("promo"):
#        promo 10 - 4 = 6, paid 5, unspecified 3; remaining_usd = 14.
#        Text third line (draw order: promo exp 10-20, paid exp 10-25, unspecified None):
#        "by kind: promo $6.00, paid $5.00, unspecified $3.00"
#      - Spend $12 on 10-05 exhausts A ($10 -> 0, omitted) and draws $2 from B ("paid"):
#        paid 5 - 2 = 3, unspecified 3; remaining_usd = 6.
#        Text third line: "by kind: paid $3.00, unspecified $3.00"
#      - With a grants file whose grants have no kind (g-live.json): remaining_by_kind has
#        only "unspecified", so balance prints 2 lines (no third line).
#      - Without a usable grants file: remaining_by_kind == {}.
cat > "$T/g-35a.json" <<'EOF'
{"currency":"USD","grants":[
 {"amount":10,"granted":"2026-10-01","expires":"2026-10-20","kind":" promo "},
 {"amount":5,"granted":"2026-10-01","expires":"2026-10-25","kind":"paid"},
 {"amount":3,"granted":"2026-10-01"}
]}
EOF
NOW35=2026-10-15T12:00:00Z
entry s1 2026-10-05 2026-10-05T12:00:00Z 4 > "$T/k35-4.jsonl"
entry s1 2026-10-05 2026-10-05T12:00:00Z 12 > "$T/k35-12.jsonl"
b_35a4=$(ac SYG_CREDIT_LEDGER="$T/k35-4.jsonl" SYG_CREDIT_GRANTS="$T/g-35a.json" SYG_CREDIT_NOW="$NOW35" -- balance --json)
t_35a4=$(ac SYG_CREDIT_LEDGER="$T/k35-4.jsonl" SYG_CREDIT_GRANTS="$T/g-35a.json" SYG_CREDIT_NOW="$NOW35" -- balance)
b_35a12=$(ac SYG_CREDIT_LEDGER="$T/k35-12.jsonl" SYG_CREDIT_GRANTS="$T/g-35a.json" SYG_CREDIT_NOW="$NOW35" -- balance --json)
t_35a12=$(ac SYG_CREDIT_LEDGER="$T/k35-12.jsonl" SYG_CREDIT_GRANTS="$T/g-35a.json" SYG_CREDIT_NOW="$NOW35" -- balance)
t_35anok=$(ac SYG_CREDIT_LEDGER="$T/k35-4.jsonl" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_NOW="$NOW35" -- balance)
b_35anog=$(ac SYG_CREDIT_LEDGER="$T/k35-4.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW="$NOW35" -- balance --json)
if jq -e '.remaining_usd==14 and .remaining_by_kind=={"promo":6,"paid":5,"unspecified":3}' <<< "$b_35a4" > /dev/null \
  && [ "$(sed -n 3p <<< "$t_35a4")" = 'by kind: promo $6.00, paid $5.00, unspecified $3.00' ] \
  && jq -e '.remaining_usd==6 and .remaining_by_kind=={"paid":3,"unspecified":3}' <<< "$b_35a12" > /dev/null \
  && [ "$(wc -l <<< "$t_35a12" | tr -d ' ')" = 3 ] \
  && [ "$(sed -n 3p <<< "$t_35a12")" = 'by kind: paid $3.00, unspecified $3.00' ] \
  && [ "$(wc -l <<< "$t_35anok" | tr -d ' ')" = 2 ] \
  && jq -e '.remaining_by_kind=={}' <<< "$b_35anog" > /dev/null; then
  ok "35a: remaining_by_kind and 'by kind:' line (spend 4 -> promo 6, paid 5, unspecified 3; spend 12 -> promo omitted, paid 3, unspecified 3; no-kind grants -> 2 lines)"
else bad "35a: $b_35a4 / '$t_35a4' / $b_35a12 / '$t_35a12' / '$t_35anok' / $b_35anog"; fi

}
phase_86
phase_87() {
# 35b. Anchor without kinds: calibrate 12 over grants A ("promo", $10, exp 10-20) +
#      B ("paid", $5, exp 10-25), no pre-anchor spend.
#      - Anchor record has no "kinds" key.
#      - Pools fill latest-expiring first, capped at replay remainders (B: 5, A: 10):
#        B ("paid", exp 10-25) takes min(12, 5) = 5; A ("promo", exp 10-20) takes
#        min(12 - 5, 10) = 7; cash pool 0 -> remaining_by_kind == {"promo": 7, "paid": 5}.
cat > "$T/g-35b.json" <<'EOF'
{"currency":"USD","grants":[
 {"amount":10,"granted":"2026-10-01","expires":"2026-10-20","kind":"promo"},
 {"amount":5,"granted":"2026-10-01","expires":"2026-10-25","kind":"paid"}
]}
EOF
L35B="$T/anc/k35b.jsonl"; : > "$L35B"
cal_35b=$(ac SYG_CREDIT_LEDGER="$L35B" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- calibrate 12 --at "$NOW35" | head -n 1)
b_35b=$(ac SYG_CREDIT_LEDGER="$L35B" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- balance --json)
if [ "$cal_35b" = 'anchored $12.00 at 2026-10-15T12:00:00Z (same-day spend before it $0.00)' ] \
  && jq -e '(.anchors[0]|has("kinds"))|not' "$L35B.anchor.json" > /dev/null \
  && jq -e '.remaining_usd==12 and .remaining_by_kind=={"promo":7,"paid":5}' <<< "$b_35b" > /dev/null; then
  ok "35b: calibrate 12 without --kind -> no 'kinds' key in record, pools carry kinds (paid 5 latest-first, promo 7)"
else bad "35b: '$cal_35b' / $(cat "$L35B.anchor.json") / $b_35b"; fi

}
phase_87
phase_88() {
local L35C_PRE
# 35c. Anchor with kinds: calibrate 12 --kind paid=2 over grants A+B.
#      - Record has kinds == {"paid": 2}; first printed line includes "(paid $2.00)".
#      - Stated kind "paid" takes 2 in B (exp 10-25); remaining 12 - 2 = 10 fills unstated
#        A ("promo", exp 10-20, full amount 10) -> remaining_by_kind == {"promo": 10, "paid": 2}.
#      - Then $3 spent after the anchor (on 10-16) draws soonest-expiring promo first:
#        promo 10 - 3 = 7, paid 2.
#      - With $4 pre-anchor spend (on 10-05, leaving promo replay remainder 6, paid 5):
#        * calibrate 12 --kind paid=2 leaves unstated promo uncapped at its full 10:
#          {"promo": 10, "paid": 2};
#        * calibrate 12 --kind promo=9 (stated promo uncapped at 10, unstated paid uncapped
#          at 5 takes 3): {"promo": 9, "paid": 3};
#        * no-kinds counterpart calibrate 12 (no --kind) caps at replay remainders
#          (paid 5, promo 6) and puts the leftover 1 in unspecified:
#          {"promo": 6, "paid": 5, "unspecified": 1}.
L35C="$T/anc/k35c.jsonl"; : > "$L35C"
cal_35c=$(ac SYG_CREDIT_LEDGER="$L35C" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- calibrate 12 --at "$NOW35" --kind paid=2 | head -n 1)
b_35c1=$(ac SYG_CREDIT_LEDGER="$L35C" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- balance --json)
entry post 2026-10-16 2026-10-16T12:00:00Z 3 >> "$L35C"
b_35c2=$(ac SYG_CREDIT_LEDGER="$L35C" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_NOW=2026-10-16T15:00:00Z -- balance --json)
L35C_PRE="$T/anc/k35c-pre.jsonl"
entry pre 2026-10-05 2026-10-05T12:00:00Z 4 > "$L35C_PRE"
ac SYG_CREDIT_LEDGER="$L35C_PRE" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- calibrate 12 --at "$NOW35" --kind paid=2 > /dev/null
b_35c3=$(ac SYG_CREDIT_LEDGER="$L35C_PRE" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- balance --json)
ac SYG_CREDIT_LEDGER="$L35C_PRE" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_ANCHOR="$T/anc/k35c-uncap.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- calibrate 12 --at "$NOW35" --kind promo=9 > /dev/null
b_35c4=$(ac SYG_CREDIT_LEDGER="$L35C_PRE" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_ANCHOR="$T/anc/k35c-uncap.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- balance --json)
ac SYG_CREDIT_LEDGER="$L35C_PRE" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_ANCHOR="$T/anc/k35c-nokind.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- calibrate 12 --at "$NOW35" > /dev/null
b_35c5=$(ac SYG_CREDIT_LEDGER="$L35C_PRE" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_ANCHOR="$T/anc/k35c-nokind.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- balance --json)
if [ "$cal_35c" = 'anchored $12.00 at 2026-10-15T12:00:00Z (paid $2.00) (same-day spend before it $0.00)' ] \
  && jq -e '.anchors[0].kinds=={"paid":2}' "$L35C.anchor.json" > /dev/null \
  && jq -e '.remaining_usd==12 and .remaining_by_kind=={"promo":10,"paid":2}' <<< "$b_35c1" > /dev/null \
  && jq -e '.remaining_usd==9 and .spent_usd==3 and .remaining_by_kind=={"promo":7,"paid":2}' <<< "$b_35c2" > /dev/null \
  && jq -e '.remaining_usd==12 and .remaining_by_kind=={"promo":10,"paid":2}' <<< "$b_35c3" > /dev/null \
  && jq -e '.remaining_usd==12 and .remaining_by_kind=={"promo":9,"paid":3}' <<< "$b_35c4" > /dev/null \
  && jq -e '.remaining_usd==12 and .remaining_by_kind=={"promo":6,"paid":5,"unspecified":1}' <<< "$b_35c5" > /dev/null; then
  ok "35c: calibrate 12 --kind paid=2 -> kinds {\"paid\":2}, promo 10 + paid 2; \$3 post-anchor spend -> promo 7, paid 2; stated + unstated uncapped with --kind, replay-capped without --kind (promo 6, paid 5, unspecified 1)"
else bad "35c: '$cal_35c' / $b_35c1 / $b_35c2 / $b_35c3 / $b_35c4 / $b_35c5"; fi

}
phase_88
phase_89() {
# 35d. calibrate --kind errors, each leaving the anchor file absent (and an existing one unchanged):
#      --kind paid (no =), --kind paid=-1, --kind =1, --kind paid=1 --kind paid=2,
#      --kind paid=20 with AMOUNT 12 -> exit 2; --kind nosuch=1 -> exit 1.
#      Stderr for duplicate kind ("duplicate --kind") and unknown kind ("matches no grant").
L35D="$T/anc/k35d.jsonl"; : > "$L35D"
codes_35d="$(ck35d --kind paid) $(ck35d --kind paid=-1) $(ck35d --kind =1) $(ck35d --kind paid=1 --kind paid=2) $(ck35d --kind paid=20) $(ck35d --kind nosuch=1)"
err_35d_dup=$(ac SYG_CREDIT_LEDGER="$L35D" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- calibrate 12 --at "$NOW35" --kind paid=1 --kind paid=2 2>&1 > /dev/null)
sum_35c=$(cksum < "$L35C.anchor.json")
err_35d_unk=$(ac SYG_CREDIT_LEDGER="$L35C" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- calibrate 12 --at "$NOW35" --kind nosuch=1 2>&1 > /dev/null)
if [ "$codes_35d" = "2 2 2 2 2 1" ] && [ ! -e "$L35D.anchor.json" ] && [ "$(cksum < "$L35C.anchor.json")" = "$sum_35c" ] \
  && [[ "$err_35d_dup" == *'duplicate --kind'* ]] && [[ "$err_35d_unk" == *'matches no grant'* ]]; then
  ok "35d: calibrate --kind errors (no '=', negative, empty kind, duplicate 'duplicate --kind', > AMOUNT -> exit 2; unknown kind 'matches no grant' -> exit 1), anchor file absent/unchanged"
else bad "35d: codes '$codes_35d' / dup='$err_35d_dup' / unk='$err_35d_unk' / exists $(ls "$L35D.anchor.json" 2>&1)"; fi

}
phase_89
phase_90() {
# 35e. Hand-written anchor file with malformed kinds ({"paid":"x"}, and one summing over
#      amount: {"paid":8,"promo":5} > 12): anchor still governs (anchor_usd == 12) and
#      falls back to the no-kinds split ({"promo": 7, "paid": 5}).
printf '{"anchors":[{"amount":12,"at":"2026-10-15T12:00:00Z","pre_anchor_day_usd":0,"recorded":"2026-10-15T13:00:00Z","kinds":{"paid":"x"}}]}\n' > "$T/anc/bad-k1.json"
printf '{"anchors":[{"amount":12,"at":"2026-10-15T12:00:00Z","pre_anchor_day_usd":0,"recorded":"2026-10-15T13:00:00Z","kinds":{"paid":8,"promo":5}}]}\n' > "$T/anc/bad-k2.json"
b_35e1=$(ac SYG_CREDIT_LEDGER="$L35B" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_ANCHOR="$T/anc/bad-k1.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- balance --json)
b_35e2=$(ac SYG_CREDIT_LEDGER="$L35B" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_ANCHOR="$T/anc/bad-k2.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- balance --json)
if jq -e '.anchor_usd==12 and .remaining_usd==12 and .remaining_by_kind=={"promo":7,"paid":5}' <<< "$b_35e1" > /dev/null \
  && jq -e '.anchor_usd==12 and .remaining_usd==12 and .remaining_by_kind=={"promo":7,"paid":5}' <<< "$b_35e2" > /dev/null; then
  ok "35e: malformed anchor kinds ({paid:'x'} and sum > amount) -> anchor still governs (anchor_usd 12) with the no-kinds split (promo 7, paid 5)"
else bad "35e: $b_35e1 / $b_35e2"; fi

}
phase_90
phase_91() {
# 35f. Provider path with kinds on grants: ok.json has closed-day spend 3.70289 (10-05) +
#      10.00 (10-08) = 13.70289; lv.jsonl adds 2.50 bridged today (10-09) = 16.20289 total.
#      Grants: promo $20 (exp 10-15) + paid $80 (exp 10-21) -> promo takes all 16.20289:
#      promo 20 - 16.20289 = 3.79711, paid 80, remaining_usd 83.79711.
cat > "$T/g-35f.json" <<'EOF'
{"grants":[
 {"amount":20,"granted":"2026-10-05","expires":"2026-10-15","kind":"promo"},
 {"amount":80,"granted":"2026-10-05","expires":"2026-10-21","kind":"paid"}
]}
EOF
echo ok > "$T/cr/mode"
b_35f=$(lv k35f balance --json SYG_CREDIT_GRANTS="$T/g-35f.json")
if near "$(jq .remaining_usd <<< "$b_35f")" 83.79711 \
  && near "$(jq '.remaining_by_kind.promo' <<< "$b_35f")" 3.79711 \
  && near "$(jq '.remaining_by_kind.paid' <<< "$b_35f")" 80 \
  && jq -e '.source=="provider" and .estimate==true and .provider_unrecorded_days==1 and (.remaining_by_kind|keys)==["paid","promo"]' <<< "$b_35f" > /dev/null; then
  ok "35f: provider path with kinds -> remaining_by_kind promo 3.79711 (20 - 16.20289), paid 80.00 (est: 1 unrecorded day)"
else bad "35f: $b_35f"; fi

}
phase_91
phase_92() {
# 35h. Stated kind larger than its grants: calibrate 14 --kind paid=7 over g-35b
#      (paid grant $5 exp 10-25, promo grant $10 exp 10-20) -> paid 7 (5 in the grant +
#      2 excess keeping latest paid expiry 10-25), promo 7; after 10-25 (at 10-26) both
#      paid pools (5 + 2 = 7) and promo (7) have lapsed -> paid omitted, remaining 0,
#      lapsed_usd 14 (covering paid's 7 + promo's 7).
L35H="$T/anc/k35h.jsonl"; : > "$L35H"
ac SYG_CREDIT_LEDGER="$L35H" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- calibrate 14 --at "$NOW35" --kind paid=7 > /dev/null
b_35h1=$(ac SYG_CREDIT_LEDGER="$L35H" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- balance --json)
b_35h2=$(ac SYG_CREDIT_LEDGER="$L35H" SYG_CREDIT_GRANTS="$T/g-35b.json" SYG_CREDIT_NOW=2026-10-26T00:00:00Z -- balance --json)
if jq -e '.remaining_usd==14 and .remaining_by_kind=={"promo":7,"paid":7}' <<< "$b_35h1" > /dev/null \
  && jq -e '.remaining_usd==0 and .remaining_by_kind=={} and .lapsed_usd==14' <<< "$b_35h2" > /dev/null; then
  ok "35h: stated kind > grant amount (calibrate 14 --kind paid=7 over \$5 paid grant) -> promo 7, paid 7 (2 excess keeps 10-25 expiry); after 10-25 -> paid omitted, lapsed_usd 14 (covering 7 paid + 7 promo)"
else bad "35h: $b_35h1 / $b_35h2"; fi

}
phase_92
phase_93() {
# 35i. Lapsed-kind refusal: promo grant expired 10-10, paid grant live (exp 10-25);
#      calibrate 5 --at 10-15T12:00:00Z --kind promo=1 -> exit 1, stderr names the kind,
#      anchor file absent.
cat > "$T/g-35i.json" <<'EOF'
{"currency":"USD","grants":[
 {"amount":10,"granted":"2026-10-01","expires":"2026-10-10","kind":"promo"},
 {"amount":5,"granted":"2026-10-01","expires":"2026-10-25","kind":"paid"}
]}
EOF
L35I="$T/anc/k35i.jsonl"; : > "$L35I"
err_35i=$(ac SYG_CREDIT_LEDGER="$L35I" SYG_CREDIT_GRANTS="$T/g-35i.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- calibrate 5 --at 2026-10-15T12:00:00Z --kind promo=1 2>&1 > /dev/null); rc_35i=$?
if [ "$rc_35i" = 1 ] && [ ! -e "$L35I.anchor.json" ] \
  && [[ "$err_35i" == *"'promo'"* && "$err_35i" == *"matches no grant live at 2026-10-15T12:00:00Z"* ]]; then
  ok "35i: lapsed kind refused (calibrate 5 --at 10-15 --kind promo=1 when promo expired 10-10) -> exit 1, stderr names promo, anchor file absent"
else bad "35i: rc=$rc_35i err='$err_35i' / exists $(ls "$L35I.anchor.json" 2>&1)"; fi

}
phase_93
phase_94() {
# 35j. A grant granted after an anchor with kinds enters unchanged with its kind:
#      calibrate 12 --kind paid=2 at 10-15T12:00:00Z over g-35b plus a third grant
#      {"amount":50,"granted":"10-16","kind":"promo"}; balance at 10-16T13:00:00Z ->
#      promo 10 + 50 = 60, paid 2, remaining_usd 62.
cat > "$T/g-35j.json" <<'EOF'
{"currency":"USD","grants":[
 {"amount":10,"granted":"2026-10-01","expires":"2026-10-20","kind":"promo"},
 {"amount":5,"granted":"2026-10-01","expires":"2026-10-25","kind":"paid"},
 {"amount":50,"granted":"2026-10-16","kind":"promo"}
]}
EOF
L35J="$T/anc/k35j.jsonl"; : > "$L35J"
ac SYG_CREDIT_LEDGER="$L35J" SYG_CREDIT_GRANTS="$T/g-35j.json" SYG_CREDIT_NOW=2026-10-15T13:00:00Z -- calibrate 12 --at "$NOW35" --kind paid=2 > /dev/null
b_35j=$(ac SYG_CREDIT_LEDGER="$L35J" SYG_CREDIT_GRANTS="$T/g-35j.json" SYG_CREDIT_NOW=2026-10-16T13:00:00Z -- balance --json)
if jq -e '.remaining_usd==62 and .remaining_by_kind=={"promo":60,"paid":2}' <<< "$b_35j" > /dev/null; then
  ok "35j: grant granted after an anchor with kinds (+50 promo on 10-16) enters unchanged -> promo 60, paid 2"
else bad "35j: $b_35j"; fi

}
phase_94
phase_95() {
# 36. Long-card pricing on suffixed model ids: claude-long-20261006 and m-long[1m] at prompt
#     1001 (401 in + 500 out + 300 read + 200 w5m + 100 w1h, > above 1000) each price
#     on its row's long card (claude-long's equals m-long's) at 0.02001 (as in 34a), total 0.04002.
{
  uline msg-ls1 req-ls1 claude-long-20261006 ${D1}T10:00:00Z 401 500 300 200 100
  uline msg-ls2 req-ls2 'm-long[1m]' ${D1}T10:01:00Z 401 500 300 200 100
} > "$P/LSUF.jsonl"
hk LSUF "$T/lsuf/l.jsonl" SYG_CREDIT_PRICE_TABLE_CMD="$T/pt-long.sh"
elsuf=$(cat "$T/lsuf/l.jsonl")
if near "$(jq .cost_usd <<< "$elsuf")" 0.04002 \
  && jq -e '.models["claude-long-20261006"].cost_usd==0.02001 and .models["m-long[1m]"].cost_usd==0.02001 and .unpriced_models==[]' <<< "$elsuf" > /dev/null; then
  ok "36: suffixed ids claude-long-20261006 and m-long[1m] at prompt 1001 price on their row's long card (0.02001 each)"
else bad "36 long card suffixed ids: $elsuf"; fi

}
phase_95
phase_96() {
# 37. Anchored path with SYG_CREDIT_ADMIN_KEY_CMD (case 23's fixtures, the env key
#     empty): the command key drives the anchored provider pass; the TTL cache keeps
#     the second render to one run.
echo anc > "$T/cr/mode"; : > "$T/cr/hits.log"; : > "$T/key-calls"
b37=$(anc37 anc37 2026-10-14T15:00:00Z)
b37b=$(anc37 anc37 2026-10-14T15:01:00Z)
req37=$(head -n 1 "$T/cr/hits.log" | cut -f1)
if near "$(jq .remaining_usd <<< "$b37")" 41.5 \
  && jq -e '.source=="provider" and .estimate==true and .provider_anchor_pre==true and .provider_as_of=="2026-10-13"' <<< "$b37" > /dev/null \
  && [ "$(jq -c '[.remaining_usd, .source]' <<< "$b37b")" = "$(jq -c '[.remaining_usd, .source]' <<< "$b37")" ] \
  && [ "$(nlines "$T/key-calls")" = 1 ] && [[ "$req37" == *'starting_at=2026-10-12T00:00:00Z&'* ]]; then
  ok "anchored SYG_CREDIT_ADMIN_KEY_CMD: command key -> the 41.50 provider figure, window from the anchor's day, run once across the TTL hit"
else bad "anchored key cmd: $b37 / $b37b / calls=$(nlines "$T/key-calls") / '$req37'"; fi

}
phase_96
phase_97() {
# 38. Anchored provider window clamped: an anchor more than 366 days back fetches from
#     now's day minus 366 days; the anchor's day through the clamp replays from the
#     ledger; estimate true, provider_clamped true, the window starts at the clamp day.
echo '{"anchors":[{"amount":100,"at":"2025-06-01T12:00:00Z","pre_anchor_day_usd":0,"recorded":"2025-06-01T13:00:00Z"}]}' > "$T/anc/old.json"
entry a 2025-09-15 2025-09-15T12:00:00Z 40 > "$T/anc/old.jsonl"
echo '{"data":[{"starting_at":"2026-11-20T00:00:00Z","ending_at":"2026-11-21T00:00:00Z","results":[{"currency":"USD","amount":"3000"}]}],"has_more":false}' > "$T/cr/oldanc.json"
clamp38=$(date -u -d '2026-12-01 - 366 days' +%Y-%m-%d)
echo oldanc > "$T/cr/mode"; : > "$T/cr/hits.log"
b38=$(lv oldanc balance --json SYG_CREDIT_LEDGER="$T/anc/old.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_ANCHOR="$T/anc/old.json" SYG_CREDIT_NOW=2026-12-01T12:00:00Z)
: > "$T/cr/hits.log"
txt38=$(lv oldanc-t balance SYG_CREDIT_LEDGER="$T/anc/old.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_ANCHOR="$T/anc/old.json" SYG_CREDIT_NOW=2026-12-01T12:00:00Z)
req38=$(head -n 1 "$T/cr/hits.log" | cut -f1)
if near "$(jq .remaining_usd <<< "$b38")" 30 && near "$(jq .spent_usd <<< "$b38")" 70 \
  && jq -e --arg cd "$clamp38" '.source=="provider" and .estimate==true and .provider_unrecorded_days==1 and .provider_clamped==true and .provider_subday==false and .provider_anchor_pre==false and .provider_window_start==$cd and .provider_as_of=="2026-11-20"' <<< "$b38" > /dev/null \
  && [[ "$req38" == *"starting_at=${clamp38}T00:00:00Z&"* ]] \
  && [ "$(sed -n 2p <<< "$txt38")" = "spent \$70.00, lapsed \$0.00, overage \$0.00 (provider through 2026-11-20; today, lapsed and spend before $clamp38, from the ledger; provider spend without ledger rows on 1 day(s); anchored \$100.00 at 2025-06-01T12:00:00Z)" ]; then
  ok "anchored clamp: anchor 100 at 2025-06-01 -> window starts $clamp38 (now - 366d), 40 pre-clamp ledger + 30 provider = spent 70, remaining 30, estimate true, basis names the clamp"
else bad "anchored clamp: $b38 / '$txt38' / '$req38'"; fi

}
phase_97
phase_98() {
# 39. Anchored sub-day grant boundary: a grant granted mid-UTC-day on a provider bucket
#     day, after a mid-day anchor whose own instant is exempt (its day's bucket is
#     pre-corrected through pre_anchor_day_usd) -> estimate true, provider_subday true.
echo '{"anchors":[{"amount":50,"at":"2026-10-12T12:00:00Z","pre_anchor_day_usd":0,"recorded":"2026-10-12T13:00:00Z"}]}' > "$T/anc/sub.json"
entry a 2026-10-13 2026-10-13T18:00:00Z 2.5 > "$T/anc/sub.jsonl"
echo '{"grants":[{"amount":100,"granted":"2026-10-13T12:00:00Z","expires":"2026-12-01"}]}' > "$T/anc/sub-grants.json"
echo '{"data":[{"starting_at":"2026-10-13T00:00:00Z","ending_at":"2026-10-14T00:00:00Z","results":[{"currency":"USD","amount":"500"}]}],"has_more":false}' > "$T/cr/subanc.json"
echo subanc > "$T/cr/mode"; : > "$T/cr/hits.log"
b39=$(lv subanc balance --json SYG_CREDIT_LEDGER="$T/anc/sub.jsonl" SYG_CREDIT_GRANTS="$T/anc/sub-grants.json" SYG_CREDIT_ANCHOR="$T/anc/sub.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z)
if jq -e '.source=="provider" and .estimate==true and .provider_subday==true and .provider_clamped==false and .provider_anchor_pre==false' <<< "$b39" > /dev/null \
  && near "$(jq .remaining_usd <<< "$b39")" 145; then
  ok "anchored sub-day grant: a 10-13T12:00 grant on the 10-13 bucket day -> estimate true, provider_subday true (the anchor's own mid-day instant exempt)"
else bad "anchored sub-day: $b39"; fi

}
phase_98
phase_99() {
# 40. Truncated cost_report page (has_more true without a non-empty next_page string) -> labeled ledger fallback.
echo truncnull > "$T/cr/mode"
b=$(lv truncnull balance --json)
jq -e '.source=="ledger" and .estimate==true and .spent_usd==7.5 and .remaining_usd==92.5 and .provider_as_of==null' <<< "$b" > /dev/null \
  && ok "provider pages: has_more true with next_page null -> labeled ledger fallback" \
  || bad "provider pages truncnull: $b"
echo truncempty > "$T/cr/mode"
b=$(lv truncempty balance --json)
jq -e '.source=="ledger" and .estimate==true and .spent_usd==7.5 and .remaining_usd==92.5 and .provider_as_of==null' <<< "$b" > /dev/null \
  && ok "provider pages: has_more true with empty next_page -> labeled ledger fallback" \
  || bad "provider pages truncempty: $b"

}
phase_99
phase_100() {
# 41. Provider-prefixed + dotted Anthropic ids and claude-fable-5-2: normalize
#     anthropic/claude-* and digit.digit -> digit-digit (preserving long cards),
#     without matching unknown ids or silently stripping :batch variants.
cat > "$T/prices-41.json" <<'EOF'
{"or_keys":[],"table":{
 "claude-haiku-5-5":{"input":0.1,"output":0.5,"cacheRead":0.01,"cacheWrite":0.125},
 "claude-fable-5-2":{"input":8,"output":40,"cacheRead":0.2,"cacheWrite":10}
},"long":{
 "claude-haiku-5-5":{"above":100000,"input":0.5,"output":2.5,"cacheRead":0.05,"cacheWrite":0.625}
}}
EOF
printf '#!/bin/bash\n[ "$1" = --json ] || exit 9\ncat %q\n' "$T/prices-41.json" > "$T/pt-41.sh"
chmod +x "$T/pt-41.sh"
{
  uline msg-n1 req-n1 'anthropic/claude-haiku-5.5' "${D1}T10:00:00Z" 10000 2000
  uline msg-n2 req-n2 'anthropic/claude-haiku-5.5' "${D1}T10:01:00Z" 100001 0
  uline msg-n3 req-n3 'anthropic/claude-fable-5.2[1m]' "${D1}T10:02:00Z" 10000 1000
  uline msg-n4 req-n4 'claude-fable-5-2' "${D1}T10:03:00Z" 10000 1000
  uline msg-n5 req-n5 'anthropic/claude-unknown-9.9' "${D1}T10:04:00Z" 1000 500
  uline msg-n6 req-n6 'anthropic/claude-haiku-5.5:batch' "${D1}T10:05:00Z" 1000 500
} > "$P/P41.jsonl"
hk P41 "$T/p41/l.jsonl" SYG_CREDIT_PRICE_TABLE_CMD="$T/pt-41.sh"
e41=$(cat "$T/p41/l.jsonl")
if near "$(jq '.models["anthropic/claude-haiku-5.5"].cost_usd' <<< "$e41")" 0.0520005 \
  && near "$(jq '.models["anthropic/claude-fable-5.2[1m]"].cost_usd' <<< "$e41")" 0.12 \
  && near "$(jq '.models["claude-fable-5-2"].cost_usd' <<< "$e41")" 0.12 \
  && near "$(jq '.cost_usd' <<< "$e41")" 0.2920005 \
  && jq -e '.models["anthropic/claude-unknown-9.9"].cost_usd==null and .models["anthropic/claude-haiku-5.5:batch"].cost_usd==null and .unpriced_models==["anthropic/claude-haiku-5.5:batch","anthropic/claude-unknown-9.9"]' <<< "$e41" > /dev/null; then
  ok "41: anthropic/claude-* dotted ids resolve (incl. >100k long card and [1m]); bare claude-fable-5-2 priced; unknown and :batch unpriced"
else bad "41 anthropic/claude-* normalization: $e41"; fi

}
phase_100
phase_101() {
local cal42a rc42a b42a txt42a t2_42a cal42b rc42b b42b txt42b t2_42b
# 42a. Non-zero pre-anchor spend on provider day: drift shape + stderr warning + est.
echo '{"data":[{"starting_at":"2026-10-12T00:00:00Z","ending_at":"2026-10-13T00:00:00Z","results":[{"currency":"USD","amount":"1000"}]},{"starting_at":"2026-10-13T00:00:00Z","ending_at":"2026-10-14T00:00:00Z","results":[{"currency":"USD","amount":"300"}]}],"has_more":false}' > "$T/cr/anc42.json"
{ entry a 2026-10-12 2026-10-12T10:00:00Z 2; entry b 2026-10-12 2026-10-12T14:00:00Z 4; } > "$T/anc/pv42a.jsonl"
cal42a=$(ac SYG_CREDIT_LEDGER="$T/anc/pv42a.jsonl" SYG_CREDIT_NOW=2026-10-14T15:00:00Z -- calibrate 50 --at 2026-10-12T12:00:00Z 2> "$T/anc/pv42a.err"); rc42a=$?
echo anc42 > "$T/cr/mode"; : > "$T/cr/hits.log"
b42a=$(lv anc42a balance --json SYG_CREDIT_LEDGER="$T/anc/pv42a.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z)
txt42a=$(lv anc42a statusline SYG_CREDIT_LEDGER="$T/anc/pv42a.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z < /dev/null)
t2_42a=$(lv anc42a balance SYG_CREDIT_LEDGER="$T/anc/pv42a.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z | sed -n 2p)
if [ "$rc42a" = 0 ] \
  && [ "$(head -n 1 <<< "$cal42a")" = 'anchored $50.00 at 2026-10-12T12:00:00Z (same-day spend before it $2.00)' ] \
  && grep -qF 'api-credit: warning: non-zero pre-anchor spend ($2.00 on 2026-10-12)' "$T/anc/pv42a.err" \
  && grep -qF 're-anchored on a UTC day with $0 prior spend' "$T/anc/pv42a.err" \
  && near "$(jq .remaining_usd <<< "$b42a")" 39.0 \
  && jq -e '.source=="provider" and .estimate==true and .provider_anchor_pre==true' <<< "$b42a" > /dev/null \
  && [ "$txt42a" = 'api credit $39.00 est' ] \
  && [[ "$t2_42a" == *'today, lapsed and pre-anchor 2026-10-12, from the ledger'* ]]; then
  ok '42a: non-zero pre-anchor spend ($2.00) on provider day warns on stderr (exit 0), marks estimate true and provider_anchor_pre true, and names pre-anchor 2026-10-12 in basis'
else bad "42a: rc=$rc42a '$cal42a' / err=$(cat "$T/anc/pv42a.err" 2>&1) / $b42a / '$txt42a' / '$t2_42a'"; fi

# 42b. Zero pre-anchor spend control: re-anchored at pre == 0 stays silent on stderr,
#      keeps provider_anchor_pre false, and stays exact (estimate false, unrecorded 0):
#      the ledger carries rows matching the provider buckets on the settle-window days
#      {10-12, 10-13} (the 10-12 rows sit after the 12:00 anchor instant, so pre == 0).
{ entry b 2026-10-12 2026-10-12T14:00:00Z 4; entry m 2026-10-12 2026-10-12T13:00:00Z 6; entry n 2026-10-13 2026-10-13T12:00:00Z 3; } > "$T/anc/pv42b.jsonl"
cal42b=$(ac SYG_CREDIT_LEDGER="$T/anc/pv42b.jsonl" SYG_CREDIT_NOW=2026-10-14T15:00:00Z -- calibrate 50 --at 2026-10-12T12:00:00Z 2> "$T/anc/pv42b.err"); rc42b=$?
b42b=$(lv anc42b balance --json SYG_CREDIT_LEDGER="$T/anc/pv42b.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z)
txt42b=$(lv anc42b statusline SYG_CREDIT_LEDGER="$T/anc/pv42b.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z < /dev/null)
t2_42b=$(lv anc42b balance SYG_CREDIT_LEDGER="$T/anc/pv42b.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z | sed -n 2p)
if [ "$rc42b" = 0 ] && [ ! -s "$T/anc/pv42b.err" ] \
  && [ "$(head -n 1 <<< "$cal42b")" = 'anchored $50.00 at 2026-10-12T12:00:00Z (same-day spend before it $0.00)' ] \
  && near "$(jq .remaining_usd <<< "$b42b")" 37.0 \
  && jq -e '.source=="provider" and .estimate==false and .provider_unrecorded_days==0 and .provider_anchor_pre==false' <<< "$b42b" > /dev/null \
  && [ "$txt42b" = 'api credit $37.00' ] \
  && [ "$t2_42b" = 'spent $13.00, lapsed $0.00, overage $0.00 (provider through 2026-10-13; today and lapsed, from the ledger; anchored $50.00 at 2026-10-12T12:00:00Z)' ]; then
  ok '42b: zero pre-anchor spend ($0.00) on provider day is silent on stderr, keeps provider_anchor_pre false; exact (ledger rows match the provider buckets on the settle-window days)'
else bad "42b: rc=$rc42b '$cal42b' / err=$(cat "$T/anc/pv42b.err" 2>&1) / $b42b / '$txt42b' / '$t2_42b'"; fi
echo ok > "$T/cr/mode"

}
phase_101
phase_102() {
local b43a req43a b43b1 c43b1 h43b1 req43b b43b2 c43b2 h43b2 b43c1 c43c1 h43c1 b43c2 c43c2 h43c2 b43d b43e1 c43e1 h43e1 req43e b43e2 c43e2 h43e2 b43f1 c43f1 h43f1 b43f2 c43f2 h43f2
# 43. Covering-window live cache reuse, single-fetch balance --month, and union failure caching.
cat > "$T/cr/month43.json" <<'EOF'
{"data":[
 {"starting_at":"2026-09-28T00:00:00Z","ending_at":"2026-09-29T00:00:00Z","results":[{"currency":"USD","amount":"400"}]},
 {"starting_at":"2026-10-02T00:00:00Z","ending_at":"2026-10-03T00:00:00Z","results":[{"currency":"USD","amount":"400"}]},
 {"starting_at":"2026-10-05T00:00:00Z","ending_at":"2026-10-06T00:00:00Z","results":[{"currency":"USD","amount":"370.289"}]},
 {"starting_at":"2026-10-08T00:00:00Z","ending_at":"2026-10-09T00:00:00Z","results":[{"currency":"USD","amount":"1000"}]}
],"has_more":false,"next_page":null}
EOF
echo '{"grants":[{"amount":100,"granted":"2026-09-25","expires":"2026-10-21"}]}' > "$T/g-43a.json"

# 43a. start_bal < start_month (the covering balance window is sliced for the month): 1 key-cmd call, 2 hits (cost + the usage 404 fallback), sliced month.
echo month43 > "$T/cr/mode"; : > "$T/cr/hits.log"; : > "$T/key-calls"
b43a=$(lv c43a balance --month --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh" SYG_CREDIT_LEDGER="$T/lv-month.jsonl" SYG_CREDIT_GRANTS="$T/g-43a.json")
req43a=$(sed -n 1p "$T/cr/hits.log" | cut -f1)
if [ "$(nlines "$T/key-calls")" = 1 ] && [ "$(hits)" = 2 ] \
  && [[ "$req43a" == *'starting_at=2026-09-25T00:00:00Z&ending_at=2026-10-09T00:00:00Z&'* ]] \
  && near "$(jq .spent_usd <<< "$b43a")" 24.20289 && near "$(jq .month_spend_usd <<< "$b43a")" 20.20289 \
  && jq -e '.source=="provider" and .month_source=="provider" and .month_as_of=="2026-10-08" and .provider_window_start=="2026-09-25"' <<< "$b43a" > /dev/null; then
  ok '43a: cold balance --month (start_bal < start_month) with SYG_CREDIT_ADMIN_KEY_CMD runs key-cmd once (1 call, 2 hits: cost + the usage 404 fallback) and slices month_spend_usd from the covering balance window'
else bad "43a: calls=$(nlines "$T/key-calls") hits=$(hits) req='$req43a' / $b43a"; fi

# 43b. start_month (2026-10-01) < start_bal (2026-10-05): 1 union fetch, provider_window_start kept at 2026-10-05, follow-up balance reuses cache.
: > "$T/cr/hits.log"; : > "$T/key-calls"
b43b1=$(lv c43b balance --month --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh" SYG_CREDIT_LEDGER="$T/lv-month.jsonl")
c43b1=$(nlines "$T/key-calls"); h43b1=$(hits)
req43b=$(sed -n 1p "$T/cr/hits.log" | cut -f1)
b43b2=$(lv c43b balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh" SYG_CREDIT_LEDGER="$T/lv-month.jsonl" SYG_CREDIT_NOW=2026-10-09T15:01:00Z)
c43b2=$(nlines "$T/key-calls"); h43b2=$(hits)
if [ "$c43b1" = 1 ] && [ "$h43b1" = 2 ] && [ "$c43b2" = 1 ] && [ "$h43b2" = 2 ] \
  && [[ "$req43b" == *'starting_at=2026-10-01T00:00:00Z&ending_at=2026-10-09T00:00:00Z&'* ]] \
  && near "$(jq .spent_usd <<< "$b43b1")" 16.20289 && near "$(jq .month_spend_usd <<< "$b43b1")" 20.20289 \
  && jq -e '.source=="provider" and .provider_window_start=="2026-10-05" and .month_source=="provider" and .month_as_of=="2026-10-08"' <<< "$b43b1" > /dev/null \
  && near "$(jq .spent_usd <<< "$b43b2")" 16.20289 \
  && jq -e '.source=="provider" and .provider_window_start=="2026-10-05"' <<< "$b43b2" > /dev/null; then
  ok '43b: cold balance --month (start_month < start_bal) with SYG_CREDIT_ADMIN_KEY_CMD prefetches union window once (1 call, 2 hits: cost + the usage 404 fallback), keeps provider_window_start at balance start, and follow-up balance reuses cache'
else bad "43b: c=$c43b1/$c43b2 h=$h43b1/$h43b2 req='$req43b' / $b43b1 / $b43b2"; fi

# 43c. Cross-process balance then balance --month (start_bal < start_month): 0 extra calls/hits.
: > "$T/cr/hits.log"; : > "$T/key-calls"
b43c1=$(lv c43c balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh" SYG_CREDIT_LEDGER="$T/lv-month.jsonl" SYG_CREDIT_GRANTS="$T/g-43a.json")
c43c1=$(nlines "$T/key-calls"); h43c1=$(hits)
b43c2=$(lv c43c balance --month --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh" SYG_CREDIT_LEDGER="$T/lv-month.jsonl" SYG_CREDIT_GRANTS="$T/g-43a.json" SYG_CREDIT_NOW=2026-10-09T15:01:00Z)
c43c2=$(nlines "$T/key-calls"); h43c2=$(hits)
if [ "$c43c1" = 1 ] && [ "$h43c1" = 2 ] && [ "$c43c2" = 1 ] && [ "$h43c2" = 2 ] \
  && near "$(jq .spent_usd <<< "$b43c1")" 24.20289 && near "$(jq .month_spend_usd <<< "$b43c2")" 20.20289 \
  && jq -e '.source=="provider" and .month_source=="provider" and .month_as_of=="2026-10-08"' <<< "$b43c2" > /dev/null; then
  ok '43c: balance then balance --month (start_bal < start_month) reuses covering cache with 0 extra key-cmd calls and 0 extra HTTP hits'
else bad "43c: c=$c43c1/$c43c2 h=$h43c1/$h43c2 / $b43c1 / $b43c2"; fi

# 43d. Lagging covering cache (2026-09-28 bucket only): month falls back to ledger with month_as_of null.
echo '{"data":[{"starting_at":"2026-09-28T00:00:00Z","ending_at":"2026-09-29T00:00:00Z","results":[{"currency":"USD","amount":"400"}]}],"has_more":false}' > "$T/cr/lagsep.json"
echo lagsep > "$T/cr/mode"; : > "$T/cr/hits.log"; : > "$T/key-calls"
b43d=$(lv c43d balance --month --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh" SYG_CREDIT_LEDGER="$T/lv-month.jsonl" SYG_CREDIT_GRANTS="$T/g-43a.json")
if [ "$(nlines "$T/key-calls")" = 1 ] && [ "$(hits)" = 2 ] \
  && jq -e '.source=="provider" and .provider_as_of=="2026-09-28" and .month_source=="ledger" and .month_as_of==null' <<< "$b43d" > /dev/null \
  && near "$(jq .month_spend_usd <<< "$b43d")" 14.5; then
  ok '43d: lagging covering cache with no buckets in month window yields month_source ledger and month_as_of null in 1 key-cmd call'
else bad "43d: calls=$(nlines "$T/key-calls") hits=$(hits) / $b43d"; fi

# 43e. Failed union fetch on balance --month caches failure under fetch window (0 extra on follow-up).
echo 401 > "$T/cr/mode"; : > "$T/cr/hits.log"; : > "$T/key-calls"
b43e1=$(lv c43e balance --month --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh" SYG_CREDIT_LEDGER="$T/lv-month.jsonl")
c43e1=$(nlines "$T/key-calls"); h43e1=$(hits)
req43e=$(sed -n 1p "$T/cr/hits.log" | cut -f1)
b43e2=$(lv c43e balance --month --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh" SYG_CREDIT_LEDGER="$T/lv-month.jsonl" SYG_CREDIT_NOW=2026-10-09T15:01:00Z)
c43e2=$(nlines "$T/key-calls"); h43e2=$(hits)
echo ok > "$T/cr/mode"
if [ "$c43e1" = 1 ] && [ "$h43e1" = 1 ] && [ "$c43e2" = 1 ] && [ "$h43e2" = 1 ] \
  && [[ "$req43e" == *'starting_at=2026-10-01T00:00:00Z&ending_at=2026-10-09T00:00:00Z&'* ]] \
  && jq -e 'any(keys[]; contains("2026-10-01T00:00:00Z 2026-10-09T00:00:00Z"))' "$T/cache-c43e/claude-statusline/api-credit-live.json" > /dev/null \
  && jq -e '.source=="ledger" and .month_source=="ledger"' <<< "$b43e1" > /dev/null \
  && jq -e '.source=="ledger" and .month_source=="ledger"' <<< "$b43e2" > /dev/null; then
  ok '43e: failed union fetch on balance --month caches failure under fetch window so follow-up balance --month makes 0 extra key-cmd calls or HTTP hits'
else bad "43e: c=$c43e1/$c43e2 h=$h43e1/$h43e2 req='$req43e' / $b43e1 / $b43e2"; fi

# 43f. Failed union fetch on balance --month suppresses follow-up bare balance within TTL (0 extra calls/hits).
echo 401 > "$T/cr/mode"; : > "$T/cr/hits.log"; : > "$T/key-calls"
b43f1=$(lv c43f balance --month --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh" SYG_CREDIT_LEDGER="$T/lv-month.jsonl")
c43f1=$(nlines "$T/key-calls"); h43f1=$(hits)
b43f2=$(lv c43f balance --json ANTHROPIC_ADMIN_API_KEY= SYG_CREDIT_ADMIN_KEY_CMD="$T/key-ok.sh" SYG_CREDIT_LEDGER="$T/lv-month.jsonl" SYG_CREDIT_NOW=2026-10-09T15:01:00Z)
c43f2=$(nlines "$T/key-calls"); h43f2=$(hits)
echo ok > "$T/cr/mode"
if [ "$c43f1" = 1 ] && [ "$h43f1" = 1 ] && [ "$c43f2" = 1 ] && [ "$h43f2" = 1 ] \
  && jq -e '.source=="ledger" and .month_source=="ledger"' <<< "$b43f1" > /dev/null \
  && jq -e '.source=="ledger"' <<< "$b43f2" > /dev/null; then
  ok '43f: failed union fetch on balance --month suppresses follow-up bare balance within TTL with 0 extra key-cmd calls or HTTP hits'
else bad "43f: c=$c43f1/$c43f2 h=$h43f1/$h43f2 / $b43f1 / $b43f2"; fi
}
phase_102
phase_103() {
local cal44a rc44a b44a txt44a cal44a_ctl rc44a_ctl b44a_ctl b44b1 b44b2
# 44a. Sub-cent pre-anchor spend ($0.001 = 1000 input tokens of m-a) omits stderr warning
#      and keeps provider_anchor_pre false; the ledger rows matching the provider buckets
#      on the settle-window days keep estimate false. The $0.01 control warns and flips
#      provider_anchor_pre (estimate true).
uline msg-44a1 req-44a1 m-a 2026-10-12T10:00:00Z 1000 0 > "$P/P44A.jsonl"
hk P44A "$T/anc/pv44a.jsonl" SYG_CREDIT_NOW=2026-10-12T10:30:00Z
# Match the provider buckets on the settle-window days {10-12, 10-13} so the exact path
# is what 44a pins: the hook's sub-cent row ($0.001, 10:00, pre-anchor) plus a row after
# the 12:00 anchor instant bring 10-12 to $10.00; 10-13 gets $3.00.
{ entry x 2026-10-12 2026-10-12T13:00:00Z 9.999; entry y 2026-10-13 2026-10-13T12:00:00Z 3; } >> "$T/anc/pv44a.jsonl"
touch -d 2026-10-12T23:00:00Z "$P/P44A.jsonl"
cal44a=$(ac SYG_CREDIT_LEDGER="$T/anc/pv44a.jsonl" SYG_CREDIT_NOW=2026-10-14T15:00:00Z -- calibrate 50 --at 2026-10-12T12:00:00Z 2> "$T/anc/pv44a.err"); rc44a=$?
echo anc42 > "$T/cr/mode"
b44a=$(lv anc44a balance --json SYG_CREDIT_LEDGER="$T/anc/pv44a.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z)
txt44a=$(lv anc44a statusline SYG_CREDIT_LEDGER="$T/anc/pv44a.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z < /dev/null)

uline msg-44a2 req-44a2 m-a 2026-10-12T10:00:00Z 10000 0 > "$P/P44B.jsonl"
hk P44B "$T/anc/pv44b.jsonl" SYG_CREDIT_NOW=2026-10-12T10:30:00Z
touch -d 2026-10-12T23:00:00Z "$P/P44B.jsonl"
cal44a_ctl=$(ac SYG_CREDIT_LEDGER="$T/anc/pv44b.jsonl" SYG_CREDIT_NOW=2026-10-14T15:00:00Z -- calibrate 50 --at 2026-10-12T12:00:00Z 2> "$T/anc/pv44b.err"); rc44a_ctl=$?
b44a_ctl=$(lv anc44a_ctl balance --json SYG_CREDIT_LEDGER="$T/anc/pv44b.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z)
if [ "$rc44a" = 0 ] && [ ! -s "$T/anc/pv44a.err" ] \
  && [ "$(head -n 1 <<< "$cal44a")" = 'anchored $50.00 at 2026-10-12T12:00:00Z (same-day spend before it $0.00)' ] \
  && jq -e '.source=="provider" and .provider_anchor_pre==false and .estimate==false and .provider_unrecorded_days==0' <<< "$b44a" > /dev/null \
  && [ "$txt44a" = 'api credit $37.00' ] \
  && [ "$rc44a_ctl" = 0 ] && grep -qF '($0.01 on 2026-10-12)' "$T/anc/pv44b.err" \
  && [ "$(head -n 1 <<< "$cal44a_ctl")" = 'anchored $50.00 at 2026-10-12T12:00:00Z (same-day spend before it $0.01)' ] \
  && jq -e '.source=="provider" and .provider_anchor_pre==true and .estimate==true' <<< "$b44a_ctl" > /dev/null; then
  ok '44a: sub-cent pre-anchor spend ($0.001) omits stderr warning, keeps provider_anchor_pre false and estimate false; the $0.01 control warns, sets provider_anchor_pre true and estimate true'
else bad "44a: rc=$rc44a/$rc44a_ctl err_a=$(cat "$T/anc/pv44a.err" 2>&1) err_b=$(cat "$T/anc/pv44b.err" 2>&1) / $b44a / '$txt44a' / $b44a_ctl"; fi

# 44b. day > as_of boundary: anchor on 2026-10-12 with $2.00 pre-anchor spend; with nobucket
#      (as_of 2026-10-11 < 2026-10-12) anchor day is bridged and provider_anchor_pre is false,
#      flipping to true + estimate true once anc42 lands the 2026-10-12 bucket.
{ entry a 2026-10-12 2026-10-12T10:00:00Z 2; entry b 2026-10-12 2026-10-12T14:00:00Z 4; } > "$T/anc/pv44c.jsonl"
ac SYG_CREDIT_LEDGER="$T/anc/pv44c.jsonl" SYG_CREDIT_NOW=2026-10-14T15:00:00Z -- calibrate 50 --at 2026-10-12T12:00:00Z > /dev/null 2>/dev/null
echo nobucket > "$T/cr/mode"
b44b1=$(lv anc44b1 balance --json SYG_CREDIT_LEDGER="$T/anc/pv44c.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z)
echo anc42 > "$T/cr/mode"
b44b2=$(lv anc44b2 balance --json SYG_CREDIT_LEDGER="$T/anc/pv44c.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z)
echo ok > "$T/cr/mode"
if jq -e '.source=="provider" and .provider_as_of=="2026-10-11" and .provider_anchor_pre==false and .ledger_bridge_days==1' <<< "$b44b1" > /dev/null \
  && jq -e '.source=="provider" and .provider_as_of=="2026-10-13" and .provider_anchor_pre==true and .estimate==true' <<< "$b44b2" > /dev/null; then
  ok '44b: day > as_of boundary keeps provider_anchor_pre false while anchor day is bridged, flipping to true once the provider bucket lands'
else bad "44b: $b44b1 / $b44b2"; fi
}
phase_103
phase_104() {
local out45a rc45a err45a ok45a_help ok45a_bad bad_case
local -a args45a
local FORBIDDEN_RE CAL_FORBIDDEN_RE rc45b_help rc45b_hook rc45b_st rc45b_bal rc45b_day rc45b_cal ok45b_imp
local rc45c err45c
# 45a. CLI parser fallback parity: --help (exit 0) and invalid-arg errors (exit 2).
ok45a_help=1
out45a=$(ac -- --help); rc45a=$?
[ "$rc45a" = 0 ] && [[ "$out45a" == *'usage: api-credit'* ]] || ok45a_help=0
out45a=$(ac -- balance --help); rc45a=$?
[ "$rc45a" = 0 ] && [[ "$out45a" == *'usage: api-credit balance'* ]] || ok45a_help=0
out45a=$(ac -- calibrate --help); rc45a=$?
[ "$rc45a" = 0 ] && [[ "$out45a" == *'--kind KIND=AMOUNT'* ]] || ok45a_help=0

ok45a_bad=1
ac -- > /dev/null 2> "$T/p45a.err"; rc45a=$?
err45a=$(cat "$T/p45a.err")
[ "$rc45a" = 2 ] && [[ "$err45a" == *'usage: api-credit'* ]] || ok45a_bad=0
for bad_case in "bogus" "hook extra" "statusline --bogus" "balance --bogus" "daily --bogus" "calibrate" "calibrate --bogus" "calibrate 10 --at" "calibrate 10 20"; do
  read -r -a args45a <<< "$bad_case"
  ac -- "${args45a[@]}" > /dev/null 2> "$T/p45a.err"; rc45a=$?
  err45a=$(cat "$T/p45a.err")
  [ "$rc45a" = 2 ] && [[ "$err45a" == *'usage: api-credit'* ]] || { ok45a_bad=0; break; }
done
if [ "$ok45a_help" = 1 ] && [ "$ok45a_bad" = 1 ]; then
  ok '45a: CLI parser fallback preserves --help (exit 0) and invalid-arg errors (exit 2) across all subcommands'
else bad "45a: help=$ok45a_help bad=$ok45a_bad rc=$rc45a err='$err45a' out='$out45a'"; fi

# 45b. Lazy-import / pre-parser dispatch pin via -X importtime (positive-controlled).
# Scope of 45b: covers default-route hook/statusline/balance/daily/calibrate
# invocations without custom ANTHROPIC_BASE_URL or live provider fetch (host_of
# imports urllib.parse only when a custom base URL is set).
FORBIDDEN_RE='\|[[:space:]]+(argparse|_colorize|tempfile|subprocess|zoneinfo|hmac|urllib\.parse|glob|decimal|shlex|signal|fcntl)$'
CAL_FORBIDDEN_RE='\|[[:space:]]+(argparse|_colorize|subprocess|zoneinfo|hmac|urllib\.parse|glob|decimal|shlex|signal)$'
env -i PATH="$PATH" HOME="$T" python3 -I -B -X importtime "$AC" --help > /dev/null 2> "$T/imp-help.err"
rc45b_help=$?
env -i PATH="$PATH" HOME="$T" SYG_CREDIT_LEDGER="$T/anc/pv42b.jsonl" \
  python3 -I -B -X importtime "$AC" hook < /dev/null > /dev/null 2> "$T/imp-hook.err"
rc45b_hook=$?
env -i PATH="$PATH" HOME="$T" SYG_CREDIT_LEDGER="$T/anc/pv42b.jsonl" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z \
  python3 -I -B -X importtime "$AC" statusline < /dev/null > /dev/null 2> "$T/imp-st.err"
rc45b_st=$?
env -i PATH="$PATH" HOME="$T" SYG_CREDIT_LEDGER="$T/anc/pv42b.jsonl" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z \
  python3 -I -B -X importtime "$AC" balance > /dev/null 2> "$T/imp-bal.err"
rc45b_bal=$?
env -i PATH="$PATH" HOME="$T" SYG_CREDIT_LEDGER="$T/anc/pv42b.jsonl" \
  python3 -I -B -X importtime "$AC" daily > /dev/null 2> "$T/imp-day.err"
rc45b_day=$?
env -i PATH="$PATH" HOME="$T" SYG_CREDIT_LEDGER="$T/imp-cal.jsonl" SYG_CREDIT_GRANTS="$T/g-live.json" SYG_CREDIT_NOW=2026-10-14T15:00:00Z \
  python3 -I -B -X importtime "$AC" calibrate --at 2026-10-12T12:00:00Z 50 > /dev/null 2> "$T/imp-cal.err"
rc45b_cal=$?

ok45b_imp=1
grep -Eq '\|[[:space:]]+argparse$' "$T/imp-help.err" || ok45b_imp=0
! grep -Eq "$FORBIDDEN_RE" "$T/imp-hook.err" || ok45b_imp=0
! grep -Eq "$FORBIDDEN_RE" "$T/imp-st.err" || ok45b_imp=0
! grep -Eq "$FORBIDDEN_RE" "$T/imp-bal.err" || ok45b_imp=0
! grep -Eq "$FORBIDDEN_RE" "$T/imp-day.err" || ok45b_imp=0
! grep -Eq "$CAL_FORBIDDEN_RE" "$T/imp-cal.err" || ok45b_imp=0
if [ "$rc45b_help" = 0 ] && [ "$rc45b_hook" = 0 ] && [ "$rc45b_st" = 0 ] \
  && [ "$rc45b_bal" = 0 ] && [ "$rc45b_day" = 0 ] && [ "$rc45b_cal" = 0 ] \
  && [ "$ok45b_imp" = 1 ]; then
  ok '45b: fast-path subcommands skip argparse/_colorize and lazy-only stdlib imports (positive-controlled via -X importtime)'
else bad "45b: rc=$rc45b_help/$rc45b_hook/$rc45b_st/$rc45b_bal/$rc45b_day/$rc45b_cal imp=$ok45b_imp hook=$(grep -E "$FORBIDDEN_RE" "$T/imp-hook.err" | tr '\n' ';') st=$(grep -E "$FORBIDDEN_RE" "$T/imp-st.err" | tr '\n' ';') bal=$(grep -E "$FORBIDDEN_RE" "$T/imp-bal.err" | tr '\n' ';') day=$(grep -E "$FORBIDDEN_RE" "$T/imp-day.err" | tr '\n' ';') cal=$(grep -E "$CAL_FORBIDDEN_RE" "$T/imp-cal.err" | tr '\n' ';')"; fi

# 45b2. The split modules load on the fast paths, so the forbidden-import result
#       above covers them: credit_common, credit_provider and credit_balance appear
#       in the -X importtime output of statusline, balance and hook (positive control).
ok45b2_imp=1
grep -Eq '\|[[:space:]]+credit_common$' "$T/imp-st.err" || ok45b2_imp=0
grep -Eq '\|[[:space:]]+credit_provider$' "$T/imp-st.err" || ok45b2_imp=0
grep -Eq '\|[[:space:]]+credit_common$' "$T/imp-bal.err" || ok45b2_imp=0
grep -Eq '\|[[:space:]]+credit_provider$' "$T/imp-bal.err" || ok45b2_imp=0
grep -Eq '\|[[:space:]]+credit_common$' "$T/imp-hook.err" || ok45b2_imp=0
grep -Eq '\|[[:space:]]+credit_provider$' "$T/imp-hook.err" || ok45b2_imp=0
grep -Eq '\|[[:space:]]+credit_balance$' "$T/imp-st.err" || ok45b2_imp=0
grep -Eq '\|[[:space:]]+credit_balance$' "$T/imp-bal.err" || ok45b2_imp=0
grep -Eq '\|[[:space:]]+credit_balance$' "$T/imp-hook.err" || ok45b2_imp=0
if [ "$ok45b2_imp" = 1 ]; then
  ok '45b2: statusline, balance and hook load credit_common, credit_provider and credit_balance (-X importtime)'
else bad "45b2: credit modules missing from importtime: st='$(grep -E 'credit_' "$T/imp-st.err" | tr '\n' ';')' bal='$(grep -E 'credit_' "$T/imp-bal.err" | tr '\n' ';')' hook='$(grep -E 'credit_' "$T/imp-hook.err" | tr '\n' ';')'"; fi

# 45s. A symlinked bin resolves its lib/ modules and the sibling price-table through
#      realpath: balance (no SYG_CREDIT_PRICE_TABLE_CMD) and a hook on a priced model
#      with the real price table both succeed, and the hook writes a non-zero cost.
mkdir -p "$T/symdir" "$T/sym"
ln -s "$AC" "$T/symdir/api-credit"
uline msg-sym req-sym claude-haiku-5-5 ${D1}T10:00:00Z $M 0 > "$P/SYM.jsonl"
sym_rc=0
payload SYM | env -i PATH="$PATH" HOME="$T" SYG_CREDIT_FORCE=1 SYG_CREDIT_LEDGER="$T/sym/l.jsonl" python3 -B "$T/symdir/api-credit" hook > /dev/null 2>&1 || sym_rc=2
sym_cost=$(jq -s 'map(.cost_usd) | add // 0' "$T/sym/l.jsonl" 2>/dev/null)
sym_bal=$(env -i PATH="$PATH" HOME="$T" SYG_CREDIT_LEDGER="$T/sym/l.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=${D1}T12:00:00Z python3 -B "$T/symdir/api-credit" balance --json 2>&1) || sym_rc=1
if [ "$sym_rc" = 0 ] && awk -v c="$sym_cost" 'BEGIN{exit !(c > 0)}' \
  && jq -e --argjson c "$sym_cost" '.remaining_usd==null and ((.spent_usd - $c) | fabs) < 0.000001' <<< "$sym_bal" > /dev/null; then
  ok "45s: symlinked api-credit runs balance (no price-table override) and hook with the real price table; hook cost $sym_cost"
else bad "45s: rc=$sym_rc cost='$sym_cost' balance='$sym_bal'"; fi

# 45c. Fast-path parser parity with _parse_args_argparse across all subcommands.
env -i PATH="$PATH" HOME="$T" python3 -I -B - "$AC" <<'PY' > /dev/null 2> "$T/p45c.err"
import argparse
import importlib.machinery
import importlib.util
import sys

ac_path = sys.argv[1]
loader = importlib.machinery.SourceFileLoader("api_credit_mod", ac_path)
spec = importlib.util.spec_from_loader("api_credit_mod", loader)
if spec is None or spec.loader is None:
    raise RuntimeError(f"failed to create module spec for {ac_path!r}")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

cases = [
    ["hook"],
    ["book", "--session", "book:x"],
    ["book", "--session", "book:x", "--kind", "paid"],
    ["book", "--kind", "paid", "--session", "book:x"],
    ["book", "--session", "book:x", "--kind", ""],
    ["statusline"],
    ["statusline", "--json"],
    ["balance"],
    ["balance", "--json"],
    ["balance", "--month"],
    ["balance", "--json", "--month"],
    ["daily"],
    ["daily", "--json"],
    ["calibrate", "50"],
    ["calibrate", "50", "--at", "2026-10-12T12:00:00Z", "--kind", "promo=10", "--kind", "bonus=5"],
    ["calibrate", "--at", "2026-10-12T12:00:00Z", "--kind", "promo=10", "50"],
]

subparsers_actions = []
orig_add_subparsers = argparse.ArgumentParser.add_subparsers


def _capture_subparsers(self, *args, **kwargs):
    action = orig_add_subparsers(self, *args, **kwargs)
    subparsers_actions.append(action)
    return action


argparse.ArgumentParser.add_subparsers = _capture_subparsers
try:
    for argv in cases:
        fast = mod._fast_parse_args(argv)
        if fast is None:
            raise AssertionError(f"_fast_parse_args returned None for {argv!r}")
        fast_cmd, fast_opts = fast
        ap_cmd, ap_opts = mod._parse_args_argparse(argv)
        ap_clean = {k: v for k, v in ap_opts.items() if k != "cmd"}
        if fast_cmd != ap_cmd:
            raise AssertionError(f"cmd mismatch for {argv!r}: fast={fast_cmd!r} argparse={ap_cmd!r}")
        if fast_opts != ap_clean:
            raise AssertionError(f"opts mismatch for {argv!r}: fast={fast_opts!r} argparse={ap_clean!r}")
finally:
    argparse.ArgumentParser.add_subparsers = orig_add_subparsers

if not subparsers_actions:
    raise AssertionError("no subparsers action captured from _parse_args_argparse")
registered = set(subparsers_actions[-1].choices.keys())
tested = {argv[0] for argv in cases}
if registered != tested:
    raise AssertionError(f"subcommand set mismatch: registered={sorted(registered)!r} tested={sorted(tested)!r}")
PY
rc45c=$?
if [ "$rc45c" = 0 ]; then
  ok '45c: _fast_parse_args matches _parse_args_argparse keys and values across all subcommands'
else
  err45c=$(cat "$T/p45c.err")
  bad "45c: rc=$rc45c err='$err45c'"
fi
}
phase_104
phase_105() {
# 46. book: one API response per call into a book: session's (session, UTC day) entry.
local B="$T/bk" L rc out out2 e bad_rcs j unpriced_err
mkdir -p "$B"
L="$B/l.jsonl"
printf '{"currency":"USD","grants":[{"amount":50,"granted":"2026-10-01"}]}\n' > "$B/g.json"
# bk LEDGER SESSION JSON [VAR=value ...]: book one response; prints stdout, rc in $B/rc.
bk() {
  local l=$1 s=$2 j=$3; shift 3
  printf '%s' "$j" | ac SYG_CREDIT_LEDGER="$l" "$@" -- book --session "$s" 2> "$B/err"
  echo $? > "$B/rc"
}
# jq-free field read: jf JSON EXPR (python expression over d).
jf() { python3 -I -c 'import json,sys; d=json.loads(sys.argv[1]); print(eval(sys.argv[2]))' "$1" "$2"; }
row() { python3 -I -c 'import json,sys
for ln in open(sys.argv[1]):
    e=json.loads(ln)
    if e["session_id"]==sys.argv[2] and e["day"]==sys.argv[3]: print(json.dumps(e, sort_keys=True))' "$1" "$2" "$3"; }
U() { printf '{"model":"%s","request_id":"%s","ts":"%s","usage":%s}' "$1" "$2" "$3" "$4"; }

# 46a. A first booking creates the entry: m-a 1000 in + 500 out = $0.002.
out=$(bk "$L" book:clf "$(U m-a r1 2026-10-12T10:00:00Z '{"input_tokens":1000,"output_tokens":500}')")
e=$(row "$L" book:clf 2026-10-12)
if [ "$(cat "$B/rc")" = 0 ] && [ "$(jf "$out" 'd["booked"], d["cost_usd"]')" = "(True, 0.002)" ] \
   && [ "$(jf "$e" 'd["source"], d["requests"], d["cost_usd"], d["request_ids"], "transcript_path" in d, d["route"]')" = "('book', 1, 0.002, ['r1'], False, 'anthropic-api')" ]; then
  ok "46a: book creates a source=book entry with the request priced (\$0.002), no transcript_path"
else bad "46a: rc=$(cat "$B/rc") out=$out entry=$e err=$(cat "$B/err")"; fi

# 46b. A second request the same UTC day adds to the same entry.
bk "$L" book:clf "$(U m-a r2 2026-10-12T11:00:00Z '{"input_tokens":1000,"output_tokens":500}')" > /dev/null
e=$(row "$L" book:clf 2026-10-12)
if [ "$(jf "$e" 'd["requests"], d["cost_usd"], d["request_ids"], d["first_ts"], d["last_ts"], d["models"]["m-a"]["input_tokens"]')" = "(2, 0.004, ['r1', 'r2'], '2026-10-12T10:00:00Z', '2026-10-12T11:00:00Z', 2000)" ] \
   && [ "$(grep -c '"book:clf"' "$L")" = 1 ]; then
  ok "46b: a second same-day request adds to the one entry (2 requests, \$0.004, ts span)"
else bad "46b: entry=$e"; fi

# 46c. A request_id already in the ledger is not counted again; the file is untouched.
cp "$L" "$B/before"
out=$(bk "$L" book:clf "$(U m-a r2 2026-10-12T12:00:00Z '{"input_tokens":1000,"output_tokens":500}')")
if [ "$(cat "$B/rc")" = 0 ] && [ "$(jf "$out" 'd["booked"], d["reason"]')" = "(False, 'request_id already in the ledger')" ] && cmp -s "$L" "$B/before"; then
  ok "46c: a repeated request_id is not booked twice and the ledger is unchanged"
else bad "46c: out=$out"; fi

# 46d. Another UTC day gets its own entry.
bk "$L" book:clf "$(U m-a r3 2026-10-13T00:30:00Z '{"input_tokens":1000}')" > /dev/null
if [ "$(jf "$(row "$L" book:clf 2026-10-13)" 'd["requests"], d["cost_usd"]')" = "(1, 0.001)" ] \
   && [ "$(jf "$(row "$L" book:clf 2026-10-12)" 'd["requests"]')" = 2 ]; then
  ok "46d: a request on the next UTC day books into its own entry"
else bad "46d: $(cat "$L")"; fi

# 46e. The threshold card follows the prompt size (above 1000): 600 in + 600 cache read is
#      1200 -> long rates (600*10 + 600*5)/1e6 = 0.009; 600 in alone stays on the base card.
out=$(bk "$B/long.jsonl" book:clf "$(U m-long r-l1 2026-10-12T10:00:00Z '{"input_tokens":600,"cache_read_input_tokens":600}')" SYG_CREDIT_PRICE_TABLE_CMD="$T/pt-long.sh")
out2=$(bk "$B/long.jsonl" book:clf "$(U m-long r-l2 2026-10-12T10:01:00Z '{"input_tokens":600}')" SYG_CREDIT_PRICE_TABLE_CMD="$T/pt-long.sh")
if [ "$(jf "$out" 'd["cost_usd"]')" = 0.009 ] && [ "$(jf "$out2" 'd["cost_usd"]')" = 0.0006 ]; then
  ok "46e: a 1200-token prompt prices on the long card (\$0.009), a 600-token one on the base card (\$0.0006)"
else bad "46e: out=$out out2=$out2 err=$(cat "$B/err")"; fi

# 46f. Cache writes: 1h at 2x input ($0.002 for 1000 on m-a), 5m at cacheWrite ($0.00125).
out=$(bk "$B/cw.jsonl" book:clf "$(U m-a r-w1 2026-10-12T10:00:00Z '{"cache_creation":{"ephemeral_1h_input_tokens":1000,"ephemeral_5m_input_tokens":0}}')")
out2=$(bk "$B/cw.jsonl" book:clf "$(U m-a r-w2 2026-10-12T10:00:00Z '{"cache_creation_input_tokens":1000}')")
if [ "$(jf "$out" 'd["cost_usd"]')" = 0.002 ] && [ "$(jf "$out2" 'd["cost_usd"]')" = 0.00125 ]; then
  ok "46f: a 1h cache write prices at 2x input, a flat cache_creation count at the 5m rate"
else bad "46f: out=$out out2=$out2"; fi

# 46g. A session without the book: prefix (or the bare prefix) is refused: exit 2, nothing written.
cp "$L" "$B/before"
bk "$L" 0b5e-uuid-like "$(U m-a r9 2026-10-12T10:00:00Z '{"input_tokens":1}')" > /dev/null; rc=$(cat "$B/rc")
bk "$L" book: "$(U m-a r9 2026-10-12T10:00:00Z '{"input_tokens":1}')" > /dev/null
if [ "$rc" = 2 ] && [ "$(cat "$B/rc")" = 2 ] && grep -q 'must start with' "$B/err" && cmp -s "$L" "$B/before"; then
  ok "46g: a session id without book: (or bare book:) exits 2 and writes nothing"
else bad "46g: rc=$rc rc2=$(cat "$B/rc") err=$(cat "$B/err")"; fi

# 46h. Bad input exits 2 and writes nothing: no ledger var, non-JSON, no usage, no model, bad ts.
printf '%s' "$(U m-a r9 2026-10-12T10:00:00Z '{"input_tokens":1}')" | ac -- book --session book:clf > /dev/null 2>&1; rc=$?
bad_rcs=$rc
for j in 'not json' '{"model":"m-a"}' '{"usage":{"input_tokens":1}}' "$(U m-a r9 not-a-time '{"input_tokens":1}')"; do
  bk "$L" book:clf "$j" > /dev/null; bad_rcs="$bad_rcs $(cat "$B/rc")"
done
if [ "$bad_rcs" = "2 2 2 2 2" ] && cmp -s "$L" "$B/before"; then
  ok "46h: unset SYG_CREDIT_LEDGER, non-JSON stdin, no usage, no model and a bad ts each exit 2, ledger unchanged"
else bad "46h: rcs=$bad_rcs"; fi

# 46h2. An out-of-range ts (valid ISO, but before year 1 in UTC) is refused by name: exit 2,
#       the ts message on stderr, nothing written.
cp "$L" "$B/before"
bk "$L" book:clf "$(U m-a r9 0001-01-01T00:00:00+01:00 '{"input_tokens":1}')" > /dev/null
if [ "$(cat "$B/rc")" = 2 ] && grep -q 'ts is not an ISO-8601 time' "$B/err" && cmp -s "$L" "$B/before"; then
  ok "book: an out-of-range ts is refused by name, nothing written"
else bad "book out-of-range ts: rc=$(cat "$B/rc") err=$(cat "$B/err")"; fi

# 46i. A failing price table exits 1 before the ledger exists.
bk "$B/pf.jsonl" book:clf "$(U m-a r9 2026-10-12T10:00:00Z '{"input_tokens":1}')" SYG_CREDIT_PRICE_TABLE_CMD="$T/pt-fail.sh" > /dev/null
if [ "$(cat "$B/rc")" = 1 ] && [ ! -e "$B/pf.jsonl" ]; then
  ok "46i: a failing price table exits 1 and writes nothing"
else bad "46i: rc=$(cat "$B/rc")"; fi

# 46j. An unpriced model is booked with cost null and listed; a zero-token response is not booked.
out=$(bk "$B/up.jsonl" book:clf "$(U m-zzz r-u1 2026-10-12T10:00:00Z '{"input_tokens":5}')")
unpriced_err=$(cat "$B/err")
out2=$(bk "$B/up.jsonl" book:clf "$(U m-a r-u2 2026-10-12T10:00:00Z '{"input_tokens":0}')")
e=$(row "$B/up.jsonl" book:clf 2026-10-12)
bk "$B/up2.jsonl" book:clf "$(U m-a r-u3 2026-10-12T10:00:00Z '{"input_tokens":5}')" > /dev/null
if [ "$(jf "$out" 'd["booked"], d["cost_usd"], d["reason"]')" = "(True, None, 'unpriced model')" ] \
   && [ "$(jf "$out2" 'd["booked"], d["reason"]')" = "(False, 'no tokens')" ] \
   && [ "$(jf "$e" 'd["unpriced_models"], d["requests"], d["cost_usd"]')" = "(['m-zzz'], 1, 0.0)" ] \
   && [ "$unpriced_err" = "api-credit: book: model m-zzz is unpriced, so its cost is not counted" ] \
   && [ ! -s "$B/err" ]; then
  ok "46j: an unpriced model books with cost null (listed in unpriced_models) and says so on stderr; a priced booking prints nothing there; a zero-token response is not booked"
else bad "46j: out=$out out2=$out2 e=$e err='$unpriced_err'"; fi

# 46k. The hook rewriting a transcript session leaves booked entries alone, and balance,
#      daily and statusline count booked spend: transcript $0.001 (1000 in, m-a) + booked $0.005.
uline msg-46 req-46 m-a 2026-10-12T09:00:00Z 1000 0 > "$P/S46.jsonl"
hk S46 "$L" SYG_CREDIT_NOW=2026-10-13T12:00:00Z
local b d s
b=$(ac SYG_CREDIT_LEDGER="$L" SYG_CREDIT_GRANTS="$B/g.json" SYG_CREDIT_NOW=2026-10-13T12:00:00Z -- balance --json)
d=$(ac SYG_CREDIT_LEDGER="$L" -- daily --json)
s=$(ac SYG_CREDIT_LEDGER="$L" SYG_CREDIT_GRANTS="$B/g.json" SYG_CREDIT_NOW=2026-10-13T12:00:00Z -- statusline --json)
if [ "$(jf "$(row "$L" book:clf 2026-10-12)" 'd["requests"]')" = 2 ] \
   && [ "$(jf "$b" 'round(d["spent_usd"], 6)')" = 0.006 ] \
   && [ "$(jf "$d" 'round(d["total"]["cost_usd"], 6), d["total"]["sessions"]')" = "(0.006, 2)" ] \
   && [ "$(jf "$s" 'round(d["spent_usd"], 6)')" = 0.006 ]; then
  ok "46k: the hook keeps booked entries; balance, daily and statusline count booked spend (\$0.006)"
else bad "46k: b=$b d=$d s=$s"; fi

# 46l. Concurrent bookings under the lock all land: 8 parallel distinct requests.
local i pids=()
for i in 1 2 3 4 5 6 7 8; do
  printf '%s' "$(U m-a "r-c$i" 2026-10-12T10:00:0${i}Z '{"input_tokens":1000}')" \
    | ac SYG_CREDIT_LEDGER="$B/cc.jsonl" -- book --session book:clf > /dev/null 2>&1 &
  pids+=($!)
done
wait "${pids[@]}"
if [ "$(jf "$(row "$B/cc.jsonl" book:clf 2026-10-12)" 'd["requests"], d["cost_usd"], len(d["request_ids"])')" = "(8, 0.008, 8)" ]; then
  ok "46l: 8 concurrent bookings all land in one entry (8 requests, \$0.008)"
else bad "46l: $(cat "$B/cc.jsonl")"; fi

# 46m. calibrate splits a booked entry at --at per request (book_requests): $1 at 10:00 and
#      $2 at 14:00 booked on one day; an anchor at 12:00 counts only the $1 before it.
local cal
bk "$B/cal.jsonl" book:clf "$(U m-a r-k1 2026-10-12T10:00:00Z '{"input_tokens":1000000}')" > /dev/null
bk "$B/cal.jsonl" book:clf "$(U m-a r-k2 2026-10-12T14:00:00Z '{"input_tokens":2000000}')" > /dev/null
cal=$(ac SYG_CREDIT_LEDGER="$B/cal.jsonl" SYG_CREDIT_NOW=2026-10-12T16:00:00Z -- calibrate 50 --at 2026-10-12T12:00:00Z 2> "$B/cal.err"); rc=$?
if [ "$rc" = 0 ] && [[ "$cal" == 'anchored $50.00 at 2026-10-12T12:00:00Z (same-day spend before it $1.00)'* ]] \
   && [ "$(jf "$(row "$B/cal.jsonl" book:clf 2026-10-12)" 'd["book_requests"]')" = "[['2026-10-12T10:00:00Z', 1.0], ['2026-10-12T14:00:00Z', 2.0]]" ]; then
  ok "46m: calibrate --at inside a booked day's span splits it per request (\$1.00 before 12:00)"
else bad "46m: rc=$rc cal=$cal err=$(cat "$B/cal.err")"; fi

# 46n. With no request_id the message id is the dedupe key: the same response booked twice
#      lands once.
j='{"model":"m-a","id":"msg-n1","ts":"2026-10-12T10:00:00Z","usage":{"input_tokens":1000}}'
out=$(bk "$B/n.jsonl" book:clf "$j"); out2=$(bk "$B/n.jsonl" book:clf "$j")
if [ "$(jf "$out" 'd["booked"]')" = True ] && [ "$(jf "$out2" 'd["booked"], d["reason"]')" = "(False, 'request_id already in the ledger')" ] \
   && [ "$(jf "$(row "$B/n.jsonl" book:clf 2026-10-12)" 'd["requests"], d["request_ids"]')" = "(1, ['msg-n1'])" ]; then
  ok "46n: with no request_id, a re-booked response (same message id) is not counted twice"
else bad "46n: out=$out out2=$out2"; fi

# 46o. A request_id or id that is present but not a non-empty string exits 2, nothing written.
cp "$L" "$B/before"
bad_rcs=
for j in '{"model":"m-a","request_id":123,"usage":{"input_tokens":1}}' '{"model":"m-a","request_id":"","usage":{"input_tokens":1}}' '{"model":"m-a","id":7,"usage":{"input_tokens":1}}'; do
  bk "$L" book:clf "$j" > /dev/null; bad_rcs="$bad_rcs $(cat "$B/rc")"
done
if [ "$bad_rcs" = " 2 2 2" ] && cmp -s "$L" "$B/before"; then
  ok "46o: a non-string or empty request_id/id exits 2 and writes nothing"
else bad "46o: rcs=$bad_rcs"; fi

# 46p. A model booked while unpriced is not re-priced when its price arrives: the booked
#      request stays uncounted, and the model stays listed as unpriced.
printf '{"or_keys":[],"table":{"m-zzz":{"input":2,"output":2,"cacheRead":0.5,"cacheWrite":1.25}}}\n' > "$B/prz.json"
printf '#!/bin/bash\ncat %q\n' "$B/prz.json" > "$B/pt-zzz.sh"; chmod +x "$B/pt-zzz.sh"
bk "$B/pu.jsonl" book:clf "$(U m-zzz r-p1 2026-10-12T10:00:00Z '{"input_tokens":1000000}')" > /dev/null
bk "$B/pu.jsonl" book:clf "$(U m-zzz r-p2 2026-10-12T11:00:00Z '{"input_tokens":1000000}')" SYG_CREDIT_PRICE_TABLE_CMD="$B/pt-zzz.sh" > /dev/null
e=$(row "$B/pu.jsonl" book:clf 2026-10-12)
if [ "$(jf "$e" 'd["cost_usd"], d["models"]["m-zzz"]["cost_usd"], d["unpriced_models"], d["requests"]')" = "(2.0, 2.0, ['m-zzz'], 2)" ]; then
  ok "46p: a model booked unpriced and then priced: the entry and model cost count only the priced request; the model stays in unpriced_models"
else bad "46p: e=$e"; fi

# 46q. Booking onto a hand-written book: row that holds only session_id, day, last_ts and
#      cost_usd: exit 0, one ledger line for it, the cost added.
printf '%s\n' '{"session_id":"book:hw","day":"2026-10-12","last_ts":"2026-10-12T09:00:00Z","cost_usd":1.5}' > "$B/hw.jsonl"
bk "$B/hw.jsonl" book:hw "$(U m-a r-h1 2026-10-12T10:00:00Z '{"input_tokens":1000000}')"
if [ "$(cat "$B/rc")" = 0 ] && [ "$(nlines "$B/hw.jsonl")" = 1 ] \
   && [ "$(jf "$(row "$B/hw.jsonl" book:hw 2026-10-12)" 'd["cost_usd"], d["requests"]')" = "(2.5, 1)" ]; then
  ok "46q: booking onto a hand-written book: row (session_id, day, last_ts, cost_usd only) exits 0, keeps one ledger line and adds the cost (2.5)"
else bad "46q: rc=$(cat "$B/rc") lines=$(nlines "$B/hw.jsonl") e=$(row "$B/hw.jsonl" book:hw 2026-10-12)"; fi

# 46r. The hook does not count a transcript request whose requestId a booking already holds.
printf '%s\n' \
  '{"type":"assistant","timestamp":"2026-10-12T10:00:00Z","requestId":"req-bk1","message":{"model":"m-a","id":"msg-bk1","usage":{"input_tokens":1000000,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}' \
  '{"type":"assistant","timestamp":"2026-10-12T11:00:00Z","requestId":"req-dup2","message":{"model":"m-a","id":"msg-dup2","usage":{"input_tokens":1000000,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}' > "$P/hkdup.jsonl"
bk "$B/hd.jsonl" book:hb "$(U m-a req-bk1 2026-10-12T10:00:00Z '{"input_tokens":1000000}')" > /dev/null
hk hkdup "$B/hd.jsonl" > /dev/null 2> "$B/hd.err"
if [ "$(jf "$(row "$B/hd.jsonl" hkdup 2026-10-12)" 'd["requests"], d["cost_usd"]')" = "(1, 1.0)" ]; then
  ok "46r: the hook counts only the transcript request its booking does not already hold (requests 1, cost 1.0)"
else bad "46r: e=$(row "$B/hd.jsonl" hkdup 2026-10-12) err=$(cat "$B/hd.err")"; fi

# 46s. A booked ts with an offset lands on its UTC day: 23:30 at -02:00 is 01:30 the next day.
bk "$B/tz.jsonl" book:tz "$(U m-a r-t1 2026-10-12T23:30:00-02:00 '{"input_tokens":1}')" > /dev/null
if [ "$(jf "$(row "$B/tz.jsonl" book:tz 2026-10-13)" 'd["requests"]')" = 1 ] && [ -z "$(row "$B/tz.jsonl" book:tz 2026-10-12)" ]; then
  ok "46s: a booked ts of 2026-10-12T23:30:00-02:00 lands on 2026-10-13"
else bad "46s: $(cat "$B/tz.jsonl")"; fi

# 46t. calibrate --at over a booked entry holding a null-cost request exits 0 and counts only the priced one.
bk "$B/cn.jsonl" book:clf "$(U m-zzz r-n1 2026-10-12T10:00:00Z '{"input_tokens":1000000}')" > /dev/null
bk "$B/cn.jsonl" book:clf "$(U m-a r-n2 2026-10-12T11:00:00Z '{"input_tokens":1000000}')" > /dev/null
cal=$(ac SYG_CREDIT_LEDGER="$B/cn.jsonl" SYG_CREDIT_NOW=2026-10-12T16:00:00Z -- calibrate 50 --at 2026-10-12T12:00:00Z 2> "$B/cn.err"); rc=$?
if [ "$rc" = 0 ] && [[ "$cal" == 'anchored $50.00 at 2026-10-12T12:00:00Z (same-day spend before it $1.00)'* ]]; then
  ok "46t: calibrate --at over a booked entry with a null-cost request exits 0 and counts only the priced request (\$1.00 before 12:00)"
else bad "46t: rc=$rc cal=$cal err=$(cat "$B/cn.err")"; fi

# 46u. A wrong-typed field in the session's existing entry is refused by name: exit 2, ledger bytes unchanged.
# mal_entry LEDGER KEY VALUE_JSON: one valid book:mal entry with the top-level KEY set to VALUE_JSON.
mal_entry() {
  python3 -I -c 'import json,sys
base={"session_id":"book:mal","day":"2026-10-12","last_ts":"2026-10-12T09:00:00Z","first_ts":"2026-10-12T09:00:00Z",
"cost_usd":1.5,"requests":1,"request_ids":["r0"],"unpriced_models":[],"book_requests":[["2026-10-12T09:00:00Z",1.5]],
"models":{"m-a":{"requests":1,"input_tokens":1000000,"cost_usd":1.5}}}
base[sys.argv[2]]=json.loads(sys.argv[3])
open(sys.argv[1],"w").write(json.dumps(base,sort_keys=True)+"\n")' "$1" "$2" "$3"
}
# KEY|VALUE_JSON|FIELD: one row per bad shape.
bad_shapes='models|[]|models
models|{"m-a":[]}|models.m-a
models|{"m-a":{"requests":"1","cost_usd":1.5}}|models.m-a.requests
models|{"m-a":{"requests":1,"input_tokens":true,"cost_usd":1.5}}|models.m-a.input_tokens
models|{"m-a":{"requests":1,"input_tokens":1000000,"cost_usd":"1.5"}}|models.m-a.cost_usd
requests|"1"|requests
request_ids|"r0"|request_ids
request_ids|[1]|request_ids
unpriced_models|{}|unpriced_models
book_requests|[["2026-10-12T09:00:00Z",1.5],"x"]|book_requests
book_requests|[["2026-10-12T09:00:00Z"]]|book_requests
book_requests|[[7,1.5]]|book_requests
first_ts|5|first_ts
first_ts|"0"|first_ts
first_ts|"zzz"|first_ts
last_ts|"zzz"|last_ts'
mal_fail="" mal_n=0 mb="$B/mal"
mkdir -p "$mb"
while IFS='|' read -r key val field; do
  mal_n=$((mal_n+1)); ML="$mb/s$mal_n.jsonl"
  mal_entry "$ML" "$key" "$val"; cp "$ML" "$mb/s$mal_n.before"
  bk "$ML" book:mal "$(U m-a r-new 2026-10-12T10:00:00Z '{"input_tokens":1000000}')"
  if [ "$(cat "$B/rc")" = 2 ] && grep -qF "the ledger entry for book:mal 2026-10-12 has a bad $field; fix that line of the ledger" "$B/err" \
     && cmp -s "$ML" "$mb/s$mal_n.before"; then :; else mal_fail="$mal_fail $field(rc=$(cat "$B/rc"))"; fi
done <<< "$bad_shapes"
if [ -z "$mal_fail" ] && [ "$mal_n" = 16 ]; then
  ok "book: a ledger entry with a wrong-typed field exits 2, names the field and writes nothing"
else bad "46u: $mal_n shapes, failing:$mal_fail (last err: $(cat "$B/err"))"; fi

# 46v. Null forms count as absent: the defaults apply and the booking lands with right sums.
NL="$B/null.jsonl"
printf '%s\n' '{"session_id":"book:mal","day":"2026-10-12","last_ts":"2026-10-12T09:00:00Z","cost_usd":1.5,"requests":null,"request_ids":null,"models":{"m-a":{"requests":null,"input_tokens":null,"cost_usd":null}},"unpriced_models":null,"book_requests":null,"first_ts":null}' > "$NL"
bk "$NL" book:mal "$(U m-a r-nl 2026-10-12T10:00:00Z '{"input_tokens":1000000}')"
e=$(row "$NL" book:mal 2026-10-12)
if [ "$(cat "$B/rc")" = 0 ] && [ "$(jf "$e" 'd["requests"], d["request_ids"], d["models"]["m-a"]["requests"], d["models"]["m-a"]["input_tokens"], d["models"]["m-a"]["cost_usd"], d["cost_usd"], d["unpriced_models"], len(d["book_requests"]), d["first_ts"]')" = "(1, ['r-nl'], 1, 1000000, 1.0, 2.5, [], 1, '2026-10-12T09:00:00Z')" ]; then
  ok "46v: null entry keys and null model fields count as absent: the booking lands (requests 1, m-a \$1.00, entry \$2.50 with the kept \$1.50)"
else bad "46v: rc=$(cat "$B/rc") e=$e err=$(cat "$B/err")"; fi

# 46v2. An existing first_ts with an offset is compared in UTC: 11:00+02:00 is 09:00Z, so a 10:00Z booking keeps first_ts at 09:00Z.
OFF="$B/offset.jsonl"
printf '%s\n' '{"session_id":"book:mal","day":"2026-10-12","last_ts":"2026-10-12T09:00:00Z","cost_usd":1.5,"requests":1,"request_ids":["r0"],"models":{"m-a":{"requests":1,"input_tokens":1000000,"cost_usd":1.5}},"unpriced_models":[],"book_requests":[["2026-10-12T09:00:00Z",1.5]],"first_ts":"2026-10-12T11:00:00+02:00"}' > "$OFF"
bk "$OFF" book:mal "$(U m-a r-off 2026-10-12T10:00:00Z '{"input_tokens":1000000}')"
e=$(row "$OFF" book:mal 2026-10-12)
if [ "$(cat "$B/rc")" = 0 ] && [ "$(jf "$e" 'd["first_ts"]')" = "2026-10-12T09:00:00Z" ]; then
  ok "46v2: an offset first_ts is stored as UTC (11:00+02:00 is 09:00Z), so a 10:00Z booking keeps first_ts 09:00Z"
else bad "46v2: rc=$(cat "$B/rc") e=$e err=$(cat "$B/err")"; fi

# 46w. A model record missing some MODEL_FIELDS is filled with zeros and the sums are right.
PM="$B/partial.jsonl"
printf '%s\n' '{"session_id":"book:mal","day":"2026-10-12","last_ts":"2026-10-12T09:00:00Z","first_ts":"2026-10-12T09:00:00Z","cost_usd":0.5,"requests":2,"request_ids":["r0","r1"],"models":{"m-a":{"requests":2,"cost_usd":0.5}}}' > "$PM"
bk "$PM" book:mal "$(U m-a r-pm 2026-10-12T10:00:00Z '{"input_tokens":1000000}')"
e=$(row "$PM" book:mal 2026-10-12)
if [ "$(cat "$B/rc")" = 0 ] && [ "$(jf "$e" 'd["requests"], d["cost_usd"], d["models"]["m-a"]["requests"], d["models"]["m-a"]["input_tokens"], d["models"]["m-a"]["output_tokens"], d["models"]["m-a"]["cost_usd"]')" = "(3, 1.5, 3, 1000000, 0, 1.5)" ]; then
  ok "46w: a model record lacking MODEL_FIELDS books onto zeros: requests 3, input 1000000, cost \$1.50"
else bad "46w: rc=$(cat "$B/rc") e=$e err=$(cat "$B/err")"; fi

# 46x. Another session's entry on the same day with a null or numeric first_ts does not stop the write, and is kept as it was.
FT="$B/first-ts.jsonl"
printf '%s\n' '{"session_id":"book:other","day":"2026-10-12","last_ts":"2026-10-12T09:00:00Z","first_ts":null,"cost_usd":1.5}' \
  '{"session_id":"book:third","day":"2026-10-12","last_ts":"2026-10-12T09:00:00Z","first_ts":5,"cost_usd":0.5}' > "$FT"
bk "$FT" book:mal "$(U m-a r-ft 2026-10-12T10:00:00Z '{"input_tokens":1000000}')"
if [ "$(cat "$B/rc")" = 0 ] && [ "$(jf "$(row "$FT" book:mal 2026-10-12)" 'd["cost_usd"]')" = 1.0 ] \
   && [ "$(jf "$(row "$FT" book:other 2026-10-12)" 'd["first_ts"], d["cost_usd"]')" = "(None, 1.5)" ] \
   && [ "$(jf "$(row "$FT" book:third 2026-10-12)" 'd["first_ts"], d["cost_usd"]')" = "(5, 0.5)" ]; then
  ok "46x: another entry with a null or numeric first_ts does not stop a booking and keeps its values"
else bad "46x: rc=$(cat "$B/rc") err=$(cat "$B/err") ledger=$(cat "$FT")"; fi

# 46y. A line for the session's day whose cost_usd or last_ts is null or wrong-typed is not a ledger entry: the booking starts a new one and keeps the line as it was.
UL="$B/unusable.jsonl" ul_n=0 ul_fail=""
for f in '"last_ts":"2026-10-12T09:00:00Z","cost_usd":"1.5"' '"last_ts":"2026-10-12T09:00:00Z","cost_usd":true' \
         '"last_ts":"2026-10-12T09:00:00Z","cost_usd":null' '"last_ts":5,"cost_usd":1.5'; do
  ul_n=$((ul_n + 1)); ul_line='{"session_id":"book:mal","day":"2026-10-12",'"$f}"
  printf '%s\n' "$ul_line" > "$UL"
  bk "$UL" book:mal "$(U m-a r-ul 2026-10-12T10:00:00Z '{"input_tokens":1000000}')" > /dev/null
  { [ "$(cat "$B/rc")" = 0 ] && [ "$(wc -l < "$UL")" = 2 ] && [ "$(tail -n 1 "$UL")" = "$ul_line" ] \
    && [ "$(jf "$(head -n 1 "$UL")" 'd["requests"], d["cost_usd"]')" = "(1, 1.0)" ]; } || ul_fail="$ul_fail [$f]"
done
if [ "$ul_n" = 4 ] && [ -z "$ul_fail" ]; then
  ok "46y: a line with an unusable cost_usd or last_ts is kept verbatim and a new entry takes the booking"
else bad "46y: $ul_n shapes, failing:$ul_fail (last err: $(cat "$B/err"))"; fi
}
phase_105
phase_106() {
# 47. book --kind: a kinded request is paid only by grants of that kind.
local B="$T/bkk" NOW=2026-10-15T12:00:00Z t n rc1 rc2 e1 e2 out
mkdir -p "$B"
# Grants: promo $10 (expires first), paid $5.
echo '{"grants":[{"amount":10,"granted":"2026-10-01","expires":"2026-10-20","kind":"promo"},{"amount":5,"granted":"2026-10-01","expires":"2026-10-25","kind":"paid"}]}' > "$B/g.json"
echo '{"grants":[{"amount":10,"granted":"2026-10-01"}]}' > "$B/g-plain.json"
# U USD RID TS: an m-a response costing USD (1M input tokens = $1).
U() { printf '{"model":"m-a","request_id":"%s","ts":"%s","usage":{"input_tokens":%s}}' "$2" "$3" "$(($1 * M))"; }
# kb LEDGER USD RID TS [book args ...]: book one response.
kb() { local l=$1; U "$2" "$3" "$4" | ac SYG_CREDIT_LEDGER="$l" -- book --session book:clf "${@:5}"; }
kbal() { local l=$1 g=$2; shift 2; ac SYG_CREDIT_LEDGER="$l" SYG_CREDIT_GRANTS="$g" SYG_CREDIT_NOW=$NOW -- balance "$@"; }
# no_unc JSON: no uncovered_by_kind key (rc >= 2, malformed output, fails).
no_unc() { jq -e 'has("uncovered_by_kind")' <<< "$1" > /dev/null 2>&1; [ $? = 1 ]; }

# 47a. $2 booked as paid: promo 10, paid 5 - 2 = 3. Without the flag the earlier
#      expiry pays: promo 8, paid 5.
kb "$B/a1.jsonl" 2 a1 2026-10-12T10:00:00Z --kind paid > /dev/null 2>&1
kb "$B/a2.jsonl" 2 a2 2026-10-12T10:00:00Z > /dev/null 2>&1
e1=$(kbal "$B/a1.jsonl" "$B/g.json" --json); e2=$(kbal "$B/a2.jsonl" "$B/g.json" --json)
if jq -e '.remaining_by_kind=={"promo":10,"paid":3}' <<< "$e1" > /dev/null && no_unc "$e1" \
  && jq -e '.remaining_by_kind=={"promo":8,"paid":5}' <<< "$e2" > /dev/null; then
  ok "47a: book --kind paid draws the paid grant (promo 10, paid 3); without the flag the soonest expiry (promo 8, paid 5)"
else bad "47a: $e1 / $e2"; fi

# 47b. $7 as paid against paid $5: paid gone, promo 10, uncovered 2, overage 2. A kind no
#      grant has ($3) is uncovered in full: remaining 15, overage 3. Unlabelled money never
#      pays a kinded booking: $2 of 'paid' over a plain $10 grant leaves it at 10, and the
#      line prints with no "by kind:" line.
kb "$B/b1.jsonl" 7 b1 2026-10-12T10:00:00Z --kind paid > /dev/null 2>&1
kb "$B/b2.jsonl" 3 b2 2026-10-12T10:00:00Z --kind nosuch > /dev/null 2>&1
e1=$(kbal "$B/b1.jsonl" "$B/g.json" --json); t=$(kbal "$B/b1.jsonl" "$B/g.json")
e2=$(kbal "$B/b2.jsonl" "$B/g.json" --json); n=$(kbal "$B/a1.jsonl" "$B/g-plain.json")
if jq -e '.remaining_by_kind=={"promo":10} and .remaining_usd==10 and .uncovered_by_kind=={"paid":2} and .overage_usd==2 and .spent_usd==7' <<< "$e1" > /dev/null \
  && [ "$(sed -n 3p <<< "$t")" = 'by kind: promo $10.00' ] && [ "$(sed -n 4p <<< "$t")" = 'not covered by kind: paid $2.00' ] \
  && jq -e '.remaining_usd==15 and .uncovered_by_kind=={"nosuch":3} and .overage_usd==3' <<< "$e2" > /dev/null \
  && [ "$(sed -n 3p <<< "$n")" = 'not covered by kind: paid $2.00' ] && [ "$(wc -l <<< "$n")" = 3 ]; then
  ok "47b: a kinded booking never draws another kind (or unlabelled money); the rest is uncovered_by_kind, overage and a text line"
else bad "47b: $e1 / '$t' / $e2 / '$n'"; fi

# 47c. One entry, $2 as paid plus $3 with no kind: paid 5 - 2 = 3, promo 10 - 3 = 7.
kb "$B/c.jsonl" 2 c1 2026-10-12T10:00:00Z --kind paid > /dev/null 2>&1
kb "$B/c.jsonl" 3 c2 2026-10-12T11:00:00Z > /dev/null 2>&1
e1=$(kbal "$B/c.jsonl" "$B/g.json" --json)
if [ "$(nlines "$B/c.jsonl")" = 1 ] && jq -e '.remaining_by_kind=={"promo":7,"paid":3}' <<< "$e1" > /dev/null; then
  ok "47c: an entry with a kinded and an unkinded request draws each by its own rule (promo 7, paid 3)"
else bad "47c: $e1 / $(cat "$B/c.jsonl")"; fi

# 47d. Without the flag: two-element items and no "kind" in the line or the printed JSON,
#      and a hand-written line of that older shape reads the same (promo 8, paid 5).
out=$(kb "$B/d.jsonl" 2 d1 2026-10-12T10:00:00Z)
printf '{"session_id":"book:old","day":"2026-10-12","first_ts":"2026-10-12T10:00:00Z","last_ts":"2026-10-12T10:00:00Z","cost_usd":2,"source":"book","book_requests":[["2026-10-12T10:00:00Z",2.0]]}\n' > "$B/d-old.jsonl"
e1=$(kbal "$B/d-old.jsonl" "$B/g.json" --json)
if jq -e '(has("kind")|not) and .booked' <<< "$out" > /dev/null && ! grep -q '"kind"' "$B/d.jsonl" \
  && jq -e '.book_requests==[["2026-10-12T10:00:00Z",2]]' "$B/d.jsonl" > /dev/null \
  && jq -e '.remaining_by_kind=={"promo":8,"paid":5}' <<< "$e1" > /dev/null; then
  ok "47d: without --kind the ledger line and printed JSON have no kind; an older two-element line reads the same"
else bad "47d: $out / $(cat "$B/d.jsonl") / $e1"; fi

# 47d2. With the flag: a third element and "kind" in the printed JSON, whitespace stripped;
#       --kind before --session works.
out=$(U 1 d2 2026-10-12T10:00:00Z | ac SYG_CREDIT_LEDGER="$B/d2.jsonl" -- book --kind ' paid ' --session book:clf 2>&1)
if jq -e '.booked and .kind=="paid"' <<< "$out" > /dev/null 2>&1 \
  && jq -e '.book_requests==[["2026-10-12T10:00:00Z",1,"paid"]]' "$B/d2.jsonl" > /dev/null 2>&1; then
  ok "47d2: --kind before --session: stored as [ts, cost, kind] and printed, whitespace stripped"
else bad "47d2: $out / $(cat "$B/d2.jsonl" 2>&1)"; fi

# 47h. An empty --kind, or one of blanks only, is a booking error: exit 2, file unchanged.
#      'unspecified' (bare or padded) is the unlabelled-money name: also exit 2.
kb "$B/h.jsonl" 1 h0 2026-10-12T10:00:00Z > /dev/null 2>&1
cp "$B/h.jsonl" "$B/h.before"
kb "$B/h.jsonl" 1 h1 2026-10-12T10:00:00Z --kind '' > /dev/null 2> "$B/h1.err"; rc1=$?
kb "$B/h.jsonl" 1 h2 2026-10-12T10:00:00Z --kind '  ' > /dev/null 2> "$B/h2.err"; rc2=$?
kb "$B/h.jsonl" 1 h3 2026-10-12T10:00:00Z --kind unspecified > /dev/null 2> "$B/h3.err"; rc3=$?
kb "$B/h.jsonl" 1 h4 2026-10-12T10:00:00Z --kind ' unspecified ' > /dev/null 2> "$B/h4.err"; rc4=$?
if [ "$rc1 $rc2 $rc3 $rc4" = "2 2 2 2" ] && cmp -s "$B/h.jsonl" "$B/h.before" \
  && grep -q '^api-credit: book: --kind' "$B/h1.err" && grep -q '^api-credit: book: --kind' "$B/h2.err" \
  && grep -q '^api-credit: book: --kind' "$B/h3.err" && grep -q '^api-credit: book: --kind' "$B/h4.err"; then
  ok "47h: --kind '', '  ', 'unspecified' and ' unspecified ' exit 2 from book itself, nothing written"
else bad "47h: rc=$rc1/$rc2/$rc3/$rc4 $(cat "$B/h1.err" "$B/h2.err" "$B/h3.err" "$B/h4.err")"; fi

# 47i. A third element that is a number, null or "" counts as unkinded, and items of other
#      shapes are skipped: the $3 entry draws promo (10 - 3 = 7), no traceback.
printf '{"session_id":"book:x","day":"2026-10-12","last_ts":"2026-10-12T10:00:00Z","cost_usd":3,"book_requests":[["2026-10-12T10:00:00Z",1,5],["2026-10-12T10:00:00Z",1,null],["2026-10-12T10:00:00Z",1,""],7,"abc",[],["x",1,"paid"],[null,1,"paid"],["2026-10-12T10:00:00Z","1","paid"]]}\n' > "$B/i.jsonl"
e1=$(kbal "$B/i.jsonl" "$B/g.json" --json 2> "$B/i.err"); rc1=$?
if [ "$rc1" = 0 ] && [ ! -s "$B/i.err" ] && no_unc "$e1" && jq -e '.remaining_by_kind=={"promo":7,"paid":5}' <<< "$e1" > /dev/null; then
  ok "47i: malformed third elements and items count as unkinded, no traceback"
else bad "47i: rc=$rc1 $e1 / $(cat "$B/i.err")"; fi

# 47l. A hand-written "kinds" key on a ledger row is not the kind split: a dict ({"paid":3})
#      or a string ("paid") both read as an unkinded $3 booking, promo 10 - 3 = 7, paid 5.
for n in l1 l2; do
  v='{"paid":3}'; [ $n = l2 ] && v='"paid"'
  printf '{"session_id":"book:l","day":"2026-10-12","first_ts":"2026-10-12T10:00:00Z","last_ts":"2026-10-12T10:00:00Z","cost_usd":3,"source":"book","kinds":%s}\n' "$v" > "$B/$n.jsonl"
done
e1=$(kbal "$B/l1.jsonl" "$B/g.json" --json 2> "$B/l1.err"); rc1=$?
e2=$(kbal "$B/l2.jsonl" "$B/g.json" --json 2> "$B/l2.err"); rc2=$?
if [ "$rc1 $rc2" = "0 0" ] && [ ! -s "$B/l1.err" ] && [ ! -s "$B/l2.err" ] \
  && jq -e '.remaining_by_kind=={"promo":7,"paid":5}' <<< "$e1" > /dev/null \
  && jq -e '.remaining_by_kind=={"promo":7,"paid":5}' <<< "$e2" > /dev/null; then
  ok "47l: a hand-written kinds key (dict or string) on a ledger row is ignored: an unkinded \$3 (promo 7, paid 5)"
else bad "47l: rc=$rc1/$rc2 $e1 / $e2 / $(cat "$B/l1.err" "$B/l2.err")"; fi

# 47m. A repeated --kind: the last value wins (argparse fallback), so the booking is 'paid'.
out=$(U 1 m1 2026-10-12T10:00:00Z | ac SYG_CREDIT_LEDGER="$B/m.jsonl" -- book --session book:clf --kind a --kind paid 2>&1)
if jq -e '.booked and .kind=="paid"' <<< "$out" > /dev/null 2>&1 \
  && jq -e '.book_requests==[["2026-10-12T10:00:00Z",1,"paid"]]' "$B/m.jsonl" > /dev/null 2>&1; then
  ok "47m: a repeated --kind keeps the last value: stored and printed as paid"
else bad "47m: $out / $(cat "$B/m.jsonl" 2>&1)"; fi

# 47n. A book_requests item with a non-string time ([5,1]) beside a good one ([10:00, $2]):
#      calibrate --at 12:00 counts only the good one: same-day spend before it $2.00.
#      The bad item would add $1 (a $3.00 total) if it counted.
printf '{"session_id":"book:n","day":"2026-10-12","first_ts":"2026-10-12T10:00:00Z","last_ts":"2026-10-12T10:00:00Z","cost_usd":2,"source":"book","book_requests":[["2026-10-12T10:00:00Z",2,"paid"],[5,1]]}\n' > "$B/n.jsonl"
out=$(ac SYG_CREDIT_LEDGER="$B/n.jsonl" SYG_CREDIT_GRANTS="$B/g.json" SYG_CREDIT_NOW=$NOW -- calibrate 12 --at 2026-10-12T12:00:00Z 2>&1); rc=$?
if [ "$rc" = 0 ] && grep -q 'same-day spend before it \$2.00' <<< "$out"; then
  ok "47n: a non-string time in book_requests is skipped: calibrate counts only the good \$2 item (before it \$2.00)"
else bad "47n: rc=$rc $out"; fi

# 47g. calibrate between two paid bookings of one day ($1 at 10:00, $2 at 14:00), no key.
#      g1, no --kind: the pre-anchor $1 leaves paid 4, promo 10; 12 fills paid 4 + promo 8;
#      the later $2 draws paid: promo 8, paid 2, remaining 10.
#      g2, --kind promo=7 --kind paid=5: paid 5 - 2 = 3, promo 7, remaining 10.
for n in g1 g2; do
  kb "$B/$n.jsonl" 1 "$n-1" 2026-10-12T10:00:00Z --kind paid > /dev/null 2>&1
  kb "$B/$n.jsonl" 2 "$n-2" 2026-10-12T14:00:00Z --kind paid > /dev/null 2>&1
done
ac SYG_CREDIT_LEDGER="$B/g1.jsonl" SYG_CREDIT_GRANTS="$B/g.json" SYG_CREDIT_NOW=$NOW -- calibrate 12 --at 2026-10-12T12:00:00Z > /dev/null 2>&1
ac SYG_CREDIT_LEDGER="$B/g2.jsonl" SYG_CREDIT_GRANTS="$B/g.json" SYG_CREDIT_NOW=$NOW -- calibrate 12 --at 2026-10-12T12:00:00Z --kind promo=7 --kind paid=5 > /dev/null 2>&1
e1=$(kbal "$B/g1.jsonl" "$B/g.json" --json); e2=$(kbal "$B/g2.jsonl" "$B/g.json" --json)
if jq -e '.anchor_usd==12 and .remaining_by_kind=={"promo":8,"paid":2} and .remaining_usd==10' <<< "$e1" > /dev/null \
  && jq -e '.anchor_usd==12 and .remaining_by_kind=={"promo":7,"paid":3} and .remaining_usd==10' <<< "$e2" > /dev/null; then
  ok "47g: calibrate --at between two kinded bookings draws only the later one after the anchor (no --kind: promo 8, paid 2; stated: promo 7, paid 3)"
else bad "47g: $e1 / $e2"; fi

# 47k. No grants file: the anchor's money is unlabelled, so a later paid $2 is uncovered.
ac SYG_CREDIT_LEDGER="$B/k.jsonl" SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-12T12:00:00Z -- calibrate 10 > /dev/null 2>&1
kb "$B/k.jsonl" 2 k1 2026-10-12T13:00:00Z --kind paid > /dev/null 2>&1
e1=$(kbal "$B/k.jsonl" "$T/missing.json" --json)
if jq -e '.anchor_usd==10 and .remaining_usd==10 and .uncovered_by_kind=={"paid":2} and .overage_usd==2' <<< "$e1" > /dev/null; then
  ok "47k: anchored with no grants file, a kinded booking is uncovered (remaining 10, paid 2, overage 2)"
else bad "47k: $e1"; fi

# 47o. A hand-written "_kinds" key on a ledger row is not the kind split: the unkinded $3
#      draws the soonest expiry, here paid (paid 5 - 3 = 2), not the promo it names.
echo '{"grants":[{"amount":5,"granted":"2026-10-01","expires":"2026-10-20","kind":"paid"},{"amount":10,"granted":"2026-10-01","expires":"2026-10-25","kind":"promo"}]}' > "$B/g-o.json"
printf '{"session_id":"book:o","day":"2026-10-12","first_ts":"2026-10-12T10:00:00Z","last_ts":"2026-10-12T10:00:00Z","cost_usd":3,"source":"book","_kinds":{"promo":3}}\n' > "$B/o.jsonl"
e1=$(kbal "$B/o.jsonl" "$B/g-o.json" --json 2> "$B/o.err"); rc1=$?
if [ "$rc1" = 0 ] && [ ! -s "$B/o.err" ] && jq -e '.remaining_by_kind=={"paid":2,"promo":10}' <<< "$e1" > /dev/null; then
  ok "47o: a hand-written _kinds key on a ledger row is ignored (paid 2, promo 10)"
else bad "47o: rc=$rc1 $e1 / $(cat "$B/o.err")"; fi

# 47p. A book_requests item whose kind is "unspecified" (bare or padded) has no kind: any
#      grant pays for it (promo 10 - 3 = 7), nothing uncovered.
printf '{"session_id":"book:p","day":"2026-10-12","first_ts":"2026-10-12T10:00:00Z","last_ts":"2026-10-12T10:00:00Z","cost_usd":3,"source":"book","book_requests":[["2026-10-12T10:00:00Z",1,"unspecified"],["2026-10-12T10:00:00Z",2," unspecified "]]}\n' > "$B/p.jsonl"
e1=$(kbal "$B/p.jsonl" "$B/g.json" --json)
if jq -e '.remaining_by_kind=={"promo":7,"paid":5}' <<< "$e1" > /dev/null && no_unc "$e1"; then
  ok '47p: a booked "unspecified" request is paid from any grant (promo 7, paid 5)'
else bad "47p: $e1"; fi

# 47p2. A hand-written padded kind (" paid ") is the paid kind: it draws the paid grant (promo 10, paid 3).
printf '{"session_id":"book:p2","day":"2026-10-12","first_ts":"2026-10-12T10:00:00Z","last_ts":"2026-10-12T10:00:00Z","cost_usd":2,"source":"book","book_requests":[["2026-10-12T10:00:00Z",2," paid "]]}\n' > "$B/p2.jsonl"
e2=$(kbal "$B/p2.jsonl" "$B/g.json" --json)
if jq -e '.remaining_by_kind=={"promo":10,"paid":3}' <<< "$e2" > /dev/null && no_unc "$e2"; then
  ok '47p2: a hand-written padded kind " paid " draws the paid grant (promo 10, paid 3)'
else bad "47p2: $e2"; fi

# 47q. A {} item in book_requests beside a good one: calibrate skips it (before it $2.00).
printf '{"session_id":"book:q","day":"2026-10-12","first_ts":"2026-10-12T10:00:00Z","last_ts":"2026-10-12T10:00:00Z","cost_usd":2,"source":"book","book_requests":[["2026-10-12T10:00:00Z",2,"paid"],{}]}\n' > "$B/q.jsonl"
out=$(ac SYG_CREDIT_LEDGER="$B/q.jsonl" SYG_CREDIT_GRANTS="$B/g.json" SYG_CREDIT_NOW=$NOW -- calibrate 12 --at 2026-10-12T12:00:00Z 2>&1); rc1=$?
if [ "$rc1" = 0 ] && [[ "$out" == *'same-day spend before it $2.00'* ]]; then
  ok "47q: a {} item in book_requests is skipped by calibrate (exit 0, before it \$2.00)"
else bad "47q: rc=$rc1 $out"; fi

# 47r. calibrate --kind unspecified=N is a usage error: exit 2, the anchor file unchanged.
ac SYG_CREDIT_LEDGER="$B/r.jsonl" SYG_CREDIT_GRANTS="$B/g.json" SYG_CREDIT_NOW=$NOW -- calibrate 12 > /dev/null 2>&1
cp "$B/r.jsonl.anchor.json" "$B/r.before"
ac SYG_CREDIT_LEDGER="$B/r.jsonl" SYG_CREDIT_GRANTS="$B/g.json" SYG_CREDIT_NOW=$NOW -- calibrate 12 --kind unspecified=1 > /dev/null 2> "$B/r.err"; rc1=$?
if [ "$rc1" = 2 ] && cmp -s "$B/r.jsonl.anchor.json" "$B/r.before" \
  && grep -q '^api-credit: --kind unspecified: unlabelled money needs no --kind' "$B/r.err"; then
  ok "47r: calibrate --kind unspecified=1 exits 2 and leaves the anchor file unchanged"
else bad "47r: rc=$rc1 $(cat "$B/r.err")"; fi

# 47s. An anchor file that states "unspecified" (an older calibrate could write it) counts
#      it as unlabelled money: it fills the unlabelled grant and keeps that grant's expiry.
echo '{"grants":[{"amount":5,"granted":"2026-10-01","expires":"2026-10-25","kind":"unspecified"}]}' > "$B/g-s.json"
: > "$B/s.jsonl"
echo '{"anchors":[{"amount":5,"at":"2026-10-12T00:00:00Z","pre_anchor_day_usd":0,"kinds":{"unspecified":5}}]}' > "$B/s.jsonl.anchor.json"
e1=$(kbal "$B/s.jsonl" "$B/g-s.json" --json)
if jq -e '.anchor_usd==5 and .remaining_usd==5 and .next_expiry=="2026-10-25T00:00:00Z"' <<< "$e1" > /dev/null; then
  ok "47s: an anchor's \"unspecified\" kind is unlabelled money and keeps the grant's expiry"
else bad "47s: $e1"; fi
unset -f U kb kbal no_unc
}
phase_106
phase_107() {
# 48. book --kind on the provider path: its day totals and usage figure carry no kind,
#     so the split comes from the ledger.
local B="$T/bkp" b l f s ft st t n
mkdir -p "$B"
kb() { printf '{"model":"m-a","request_id":"%s","ts":"%s","usage":{"input_tokens":%s}}' "$3" "$4" "$(($2 * M))" \
  | ac SYG_CREDIT_LEDGER="$1" -- book --session book:clf --kind paid > /dev/null 2>&1; }
no_unc() { jq -e 'has("uncovered_by_kind")' <<< "$1" > /dev/null 2>&1; [ $? = 1 ]; }
# ck LEDGER GRANTS AMOUNT [--kind ...]: calibrate at 10-08 12:00 (it reads only the ledger).
ck() { ac SYG_CREDIT_LEDGER="$1" SYG_CREDIT_GRANTS="$2" SYG_CREDIT_NOW=$LNOW -- calibrate "$3" --at 2026-10-08T12:00:00Z "${@:4}" > /dev/null 2>&1; }
pvk() { local c=$1 l=$2 g=$3; shift 3; lv "$c" balance --json SYG_CREDIT_LEDGER="$l" SYG_CREDIT_GRANTS="$g" "$@"; }
lbal() { ac SYG_CREDIT_LEDGER="$1" SYG_CREDIT_GRANTS="$2" SYG_CREDIT_NOW=$LNOW -- balance --json; }
echo '{"grants":[{"amount":20,"granted":"2026-10-05","expires":"2026-10-15","kind":"promo"},{"amount":80,"granted":"2026-10-05","expires":"2026-10-21","kind":"paid"}]}' > "$B/g.json"
echo '{"grants":[{"amount":20,"granted":"2026-10-05","expires":"2026-10-15","kind":"promo"},{"amount":11,"granted":"2026-10-05","expires":"2026-10-21","kind":"paid"}]}' > "$B/g11.json"
echo ok > "$T/cr/mode"
# 48e. ok.json: 3.70289 (10-05) + 10.00 (10-08). e1: a paid $2 on 10-08 -> paid 78,
#      promo 20 - 3.70289 - 8 = 8.29711. e2 (no settle window, paid $12): capped at the
#      day's 10 -> paid 70, promo 16.29711. e3 (paid grant $11): paid 1, promo 16.29711,
#      nothing uncovered, though the ledger replay alone leaves 1 uncovered. e4: the same
#      on the anchored path (anchor 31 = promo 20 + paid 11 at 12:00, then the paid $12).
kb "$B/e1.jsonl" 2 e1 2026-10-08T14:00:00Z
kb "$B/e2.jsonl" 12 e2 2026-10-08T14:00:00Z
cp "$B/e2.jsonl" "$B/e4.jsonl"
b=$(pvk k48e1 "$B/e1.jsonl" "$B/g.json")
if jq -e '.source=="provider"' <<< "$b" > /dev/null && no_unc "$b" && near "$(jq .remaining_by_kind.paid <<< "$b")" 78 \
  && near "$(jq .remaining_by_kind.promo <<< "$b")" 8.29711; then
  ok "48e1: provider day larger than the kinded booking: the booking draws paid, the rest promo"
else bad "48e1: $b"; fi
b=$(pvk k48e2 "$B/e2.jsonl" "$B/g.json" SYG_CREDIT_SETTLE_DAYS=0)
if jq -e '.source=="provider"' <<< "$b" > /dev/null && no_unc "$b" && near "$(jq .remaining_by_kind.paid <<< "$b")" 70 \
  && near "$(jq .remaining_by_kind.promo <<< "$b")" 16.29711; then
  ok "48e2: provider day smaller than the kinded booking caps it"
else bad "48e2: $b"; fi
l=$(lbal "$B/e2.jsonl" "$B/g11.json")
b=$(pvk k48e3 "$B/e2.jsonl" "$B/g11.json" SYG_CREDIT_SETTLE_DAYS=0)
if jq -e '.uncovered_by_kind=={"paid":1}' <<< "$l" > /dev/null && jq -e '.source=="provider"' <<< "$b" > /dev/null && no_unc "$b" \
  && near "$(jq .remaining_by_kind.paid <<< "$b")" 1 && near "$(jq .remaining_by_kind.promo <<< "$b")" 16.29711; then
  ok "48e3: the ledger replay's uncovered sum does not survive the provider replay"
else bad "48e3: $l / $b"; fi
ck "$B/e4.jsonl" "$B/g11.json" 31 --kind promo=20 --kind paid=11
l=$(lbal "$B/e4.jsonl" "$B/g11.json")
b=$(pvk k48e4 "$B/e4.jsonl" "$B/g11.json" SYG_CREDIT_SETTLE_DAYS=0)
if jq -e '.uncovered_by_kind=={"paid":1}' <<< "$l" > /dev/null && jq -e '.source=="provider" and .anchor_usd==31' <<< "$b" > /dev/null \
  && no_unc "$b" && jq -e '.remaining_by_kind=={"promo":20,"paid":1}' <<< "$b" > /dev/null; then
  ok "48e4: anchored: the ledger replay's uncovered sum does not survive the provider replay"
else bad "48e4: $l / $b"; fi

# 48g3. Anchored with the key: paid $1 at 10:00 and $2 at 14:00, anchor 90 at 12:00 =
#       promo 15 + paid 75. 10-08 is 10 - 1 = 9: the later paid 2 -> 73, promo 15 - 7 = 8.
kb "$B/g3.jsonl" 1 g3a 2026-10-08T10:00:00Z
kb "$B/g3.jsonl" 2 g3b 2026-10-08T14:00:00Z
ck "$B/g3.jsonl" "$B/g.json" 90 --kind promo=15 --kind paid=75
b=$(pvk k48g3 "$B/g3.jsonl" "$B/g.json")
if jq -e '.source=="provider" and .anchor_usd==90 and .remaining_by_kind=={"promo":8,"paid":73} and .remaining_usd==81' <<< "$b" > /dev/null; then
  ok "48g3: anchored provider day: only the booking after the anchor draws its kind (paid 73, promo 8, remaining 81)"
else bad "48g3: $b"; fi

# 48f. Today (10-09) from the usage report, with a paid $2 booked today. f1: usage $5 ->
#      paid 78, promo 20 - 13.70289 - 3 = 3.29711. f2: usage $1 caps the booking -> paid 79,
#      promo 6.29711. f3 (anchored 10-08 12:00, promo 15 + paid 75; usage $5): 10-08 takes 10
#      from promo, today paid 2 and promo 3 -> promo 2, paid 73.
for n in 5 1; do
  cp "$T/cr/ok.json" "$T/cr/kf$n.json"
  printf '{"data":[{"starting_at":"2026-10-09T00:00:00Z","ending_at":"2026-10-10T00:00:00Z","results":[{"uncached_input_tokens":%s,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0},"cache_read_input_tokens":0,"output_tokens":0,"model":"m-a"}]}],"has_more":false,"next_page":null}\n' "$((n * M))" > "$T/cr/usage-kf$n.json"
done
kb "$B/f.jsonl" 2 f1 2026-10-09T10:00:00Z
cp "$B/f.jsonl" "$B/f3.jsonl"
ck "$B/f3.jsonl" "$B/g.json" 90 --kind promo=15 --kind paid=75
echo kf5 > "$T/cr/mode"
b=$(pvk k48f1 "$B/f.jsonl" "$B/g.json")
s=$(pvk k48f3-kf5 "$B/f3.jsonl" "$B/g.json")
echo kf1 > "$T/cr/mode"
f=$(pvk k48f2 "$B/f.jsonl" "$B/g.json")
echo ok > "$T/cr/mode"
if jq -e '.today_source=="usage_report" and .today_spend_usd==5' <<< "$b" > /dev/null && near "$(jq .remaining_by_kind.paid <<< "$b")" 78 \
  && near "$(jq .remaining_by_kind.promo <<< "$b")" 3.29711 && jq -e '.today_spend_usd==1' <<< "$f" > /dev/null \
  && near "$(jq .remaining_by_kind.paid <<< "$f")" 79 && near "$(jq .remaining_by_kind.promo <<< "$f")" 6.29711 \
  && jq -e '.today_source=="usage_report" and .anchor_usd==90 and .remaining_by_kind=={"promo":2,"paid":73}' <<< "$s" > /dev/null; then
  ok "48f: today's usage figure draws today's kinded booking, capped at the figure (plain and anchored)"
else bad "48f: $b / $f / $s"; fi

# 48j. A stale sum: balance's second line names the fetch's local time (TZ XYZ-3 is UTC+3,
#      so 15:00Z is 18:00); the first line and --json are unchanged. j2: only the month sum
#      is stale (no grants, so the balance itself never fetches).
f=$(lv k48j balance TZ=XYZ-3); ft=$(lv k48j balance --json TZ=XYZ-3)
n=$(lv k48j2 balance --month TZ=XYZ-3 SYG_CREDIT_GRANTS="$T/missing.json")
echo 401 > "$T/cr/mode"
s=$(lv k48j balance TZ=XYZ-3 SYG_CREDIT_NOW=2026-10-09T15:10:00Z); st=$(lv k48j balance --json TZ=XYZ-3 SYG_CREDIT_NOW=2026-10-09T15:10:00Z)
t=$(lv k48j2 balance --month TZ=XYZ-3 SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-09T15:10:00Z)
echo ok > "$T/cr/mode"
if [ "$(head -n 1 <<< "$s")" = "$(head -n 1 <<< "$f")" ] && [ "$(wc -l <<< "$s")" = 2 ] && ! grep -q cached <<< "$f$ft$n$st" \
  && [[ "$(sed -n 2p <<< "$f")" == *'(provider through 2026-10-08;'* ]] && [ "$(sed -n 2p <<< "$s")" = "$(sed -n '2s/)$//p' <<< "$f"); provider cached 18:00)" ] \
  && [ "$(jq -cS 'del(.provider_stale,.provider_fetched_at)' <<< "$st")" = "$(jq -cS . <<< "$ft")" ] \
  && [[ "$(sed -n 2p <<< "$t")" == *'(estimate; provider cached 18:00)' ]]; then
  ok "48j: a stale provider or month sum adds '; provider cached HH:MM' (local) to balance's second line only"
else bad "48j: '$f' / '$s' / '$n' / '$t' / $st"; fi

# 48k. Both sums stale, fetched at different times (the month's window at 14:50Z, the
#      balance's narrower one at 15:10Z): both stamps. In TZ XYZ-9 (UTC+9) the current day
#      starts at 15:00Z, so the 14:50Z stamp is from another local date and shows it.
echo ok > "$T/cr/mode"
lv k48k balance --month --json SYG_CREDIT_NOW=2026-10-09T14:50:00Z > /dev/null
lv k48k balance --json SYG_CREDIT_NOW=2026-10-09T15:10:00Z > /dev/null
echo 401 > "$T/cr/mode"
s=$(lv k48k balance --month TZ=XYZ-3 SYG_CREDIT_NOW=2026-10-09T15:20:00Z)
t=$(lv k48k balance --month TZ=XYZ-9 SYG_CREDIT_NOW=2026-10-09T15:20:00Z)
echo ok > "$T/cr/mode"
if [[ "$(sed -n 2p <<< "$s")" == *'; provider cached 18:10; month cached 17:50)' ]]; then
  ok "48k1: both sums stale with different fetch times show both stamps"
else bad "48k1: '$s'"; fi
if [[ "$(sed -n 2p <<< "$t")" == *'; provider cached 00:10; month cached 10-09 23:50)' ]]; then
  ok "48k2: with both stamps, the one from another local date shows the date"
else bad "48k2: '$t'"; fi

# 48l. Only the month sum stale (no grants), fetched on the previous local day: one stamp,
#      with its date.
lv k48l balance --month SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-09T14:50:00Z > /dev/null
echo 401 > "$T/cr/mode"
s=$(lv k48l balance --month TZ=XYZ-9 SYG_CREDIT_GRANTS="$T/missing.json" SYG_CREDIT_NOW=2026-10-09T15:10:00Z)
echo ok > "$T/cr/mode"
if [[ "$(sed -n 2p <<< "$s")" == *'(estimate; provider cached 10-09 23:50)' ]]; then
  ok "48l: a single stale stamp from another local date shows the date"
else bad "48l: '$s'"; fi

# 48m. A stale sum fetched at 0001-01-01T00:00:00Z (parse_ts reads it, so it is served): west of
#      UTC its stamp cannot be shown, and balance still exits 0 with no traceback and no
#      "provider cached" on line 2. The same cache in an east zone shows a stamp (positive control).
local f48 rw48 w48 e48 rc48
echo ok > "$T/cr/mode"
lv k48m balance SYG_CREDIT_NOW=2026-10-09T15:00:00Z > /dev/null
f48="$T/cache-k48m/claude-statusline/api-credit-live.json"
jq -c 'walk(if type == "object" and has("fetched_at") then .fetched_at = "0001-01-01T00:00:00Z" else . end)' "$f48" > "$f48.new" && mv "$f48.new" "$f48" && rw48=1 || rw48=0
echo 401 > "$T/cr/mode"
w48=$(lv k48m balance TZ=XYZ5 SYG_CREDIT_NOW=2026-10-09T15:10:00Z 2>&1); rc48=$?
e48=$(lv k48m balance TZ=XYZ-3 SYG_CREDIT_NOW=2026-10-09T15:10:00Z 2>&1)
echo ok > "$T/cr/mode"
if [ "$rw48" = 1 ] && [ "$rc48" = 0 ] && ! grep -q Traceback <<< "$w48" \
  && [[ "$(sed -n 2p <<< "$w48")" != *'provider cached'* ]] \
  && [[ "$(sed -n 2p <<< "$e48")" == *'; provider cached '* ]]; then
  ok "48m: a stale sum fetched at 0001-01-01 is shown without a stamp west of UTC (exit 0, no traceback); east shows one"
else bad "48m: rewrite $rw48 rc $rc48 west='$w48' east='$e48'"; fi

# 49a. One bad record costs only itself: a line with an out-of-range time is skipped by the hook,
#      the good line is booked at its price, and stderr is empty.
mkdir -p "$T/oor"
uline msg-og1 req-og1 m-a ${D1}T10:00:00Z $M 0 > "$P/OOR.jsonl"
uline msg-og2 req-og2 m-a 0001-01-01T00:00:00+01:00 $M 0 >> "$P/OOR.jsonl"
hk OOR "$T/oor/l.jsonl" 2> "$T/oor/err"; rc49a=$?
if [ "$rc49a" = 0 ] && [ ! -s "$T/oor/err" ] \
  && jq -s -e --arg d "$D1" '([.[]|select(.session_id=="OOR" and .day==$d)|.cost_usd]|add) == 1' "$T/oor/l.jsonl" > /dev/null; then
  ok "hook: a line with an out-of-range time costs only itself"
else bad "hook out-of-range time: rc=$rc49a err=$(cat "$T/oor/err") ledger=$(cat "$T/oor/l.jsonl" 2>/dev/null)"; fi

# 49b. A count of 1e300 tokens reads as 0: the bad line has no usable tokens, so only the good
#      line's cost and its input tokens are booked.
mkdir -p "$T/huge"
uline msg-hg1 req-hg1 m-a ${D1}T10:00:00Z $M 0 > "$P/HUGE.jsonl"
uline msg-hg2 req-hg2 m-a ${D1}T10:05:00Z 1e300 0 >> "$P/HUGE.jsonl"
hk HUGE "$T/huge/l.jsonl" 2> "$T/huge/err"; rc49b=$?
if [ "$rc49b" = 0 ] \
  && jq -s -e --arg d "$D1" '([.[]|select(.session_id=="HUGE" and .day==$d)|.cost_usd]|add) == 1' "$T/huge/l.jsonl" > /dev/null \
  && jq -s -e --arg d "$D1" '([.[]|select(.session_id=="HUGE" and .day==$d)|.models["m-a"].input_tokens]|add) == 1000000' "$T/huge/l.jsonl" > /dev/null; then
  ok "hook: a 1e300 token count reads as 0"
else bad "hook 1e300: rc=$rc49b err=$(cat "$T/huge/err") ledger=$(cat "$T/huge/l.jsonl" 2>/dev/null)"; fi

# 49c. balance skips a ledger row whose last_ts is out of range (it would otherwise raise) and
#      still subtracts the good entry: 10 granted, 3 spent -> 7 remaining; exit 0, no traceback.
printf '{"currency":"USD","grants":[{"amount":10,"granted":"2026-10-01"}]}\n' > "$T/bo-g.json"
{ entry bg 2026-10-10 2026-10-10T10:00:00Z 3
  printf '{"session_id":"bo","day":"2026-10-10","first_ts":"0001-01-01T00:00:00+01:00","last_ts":"0001-01-01T00:00:00+01:00","cost_usd":50,"raw_last":0}\n'
} > "$T/bo.jsonl"
b49c=$(ac SYG_CREDIT_LEDGER="$T/bo.jsonl" SYG_CREDIT_GRANTS="$T/bo-g.json" SYG_CREDIT_NOW=2026-10-12T12:00:00Z -- balance --json 2> "$T/bo.err"); rc49c=$?
if [ "$rc49c" = 0 ] && ! grep -q Traceback "$T/bo.err" && near "$(jq .remaining_usd <<< "$b49c")" 7; then
  ok "balance: a ledger row with an out-of-range last_ts is skipped"
else bad "balance out-of-range last_ts: rc=$rc49c err=$(cat "$T/bo.err") out=$b49c"; fi

# 49d. calibrate --at with an out-of-range time is a usage error: exit 2, the message, no anchor.
rm -f "$T/cal-oor.jsonl.anchor.json"
ac SYG_CREDIT_LEDGER="$T/cal-oor.jsonl" SYG_CREDIT_NOW=2026-10-12T16:00:00Z -- calibrate 10 --at 0001-01-01T00:00:00+01:00 > /dev/null 2> "$T/cal-oor.err"; rc49d=$?
if [ "$rc49d" = 2 ] && grep -q -- '--at needs a full ISO-8601 timestamp with an offset or Z, within years 1 to 9999 in UTC' "$T/cal-oor.err" && [ ! -e "$T/cal-oor.jsonl.anchor.json" ]; then
  ok "calibrate --at with an out-of-range time is a usage error"
else bad "calibrate --at out-of-range: rc=$rc49d err=$(cat "$T/cal-oor.err")"; fi

unset -f kb no_unc ck pvk lbal
}
phase_107

# 50. A line nested too deep (RecursionError, not ValueError) is skipped like a broken line. The stack is
# pinned: how deep is too deep follows the stack size.
deep=$(deep_json)
DL="$T/deep-ledger"; mkdir -p "$DL"
# 50a. The ledger read: a too-deep entry-shaped line (cost 100) between two good entries (1.5 + 2.0) is garbage.
printf '{"session_id":"DEEP","day":"2026-10-05","first_ts":"2026-10-05T11:00:00Z","last_ts":"2026-10-05T11:00:00Z","cost_usd":100,"x":%s}\n' "$deep" > "$DL/deepline.txt"
L="$DL/l.jsonl"
{ entry GOOD1 2026-10-05 2026-10-05T10:00:00Z 1.5; cat "$DL/deepline.txt"; entry GOOD2 2026-10-05 2026-10-05T12:00:00Z 2.0; } > "$L"
b=$( (ulimit -Ss 8192; ac SYG_CREDIT_LEDGER="$L" -- balance --json) 2> "$DL/read.err" ); rcb=$?
if [ "$rcb" = 0 ] && ! grep -q Traceback "$DL/read.err" && near "$(jq .spent_usd <<< "$b")" 3.5; then
  ok "a too-deep ledger line is garbage; the entries either side still sum (3.50)"
else bad "too-deep ledger line: rc=$rcb out=$b err=$(cat "$DL/read.err")"; fi

# 50b. The ledger write: the hook rewrites the ledger; the too-deep line is kept byte for byte.
mkdir -p "$P"; uline m-d1 r-d1 claude-a 2026-10-05T13:00:00Z 100 50 > "$P/DEEPR.jsonl"
(ulimit -Ss 8192; hk DEEPR "$L") > /dev/null 2> "$DL/write.err"; rcw=$?
if [ "$rcw" = 0 ] && ! grep -q 'hook failed' "$DL/write.err" && ! grep -q Traceback "$DL/write.err" \
  && grep -qxF -f "$DL/deepline.txt" "$L" && grep -q '"session_id": "DEEPR"' "$L"; then
  ok "the ledger rewrite keeps the too-deep line byte for byte and books the session beside it"
else bad "too-deep ledger write: rc=$rcw err=$(cat "$DL/write.err") ledger_has_deep=$(grep -cxF -f "$DL/deepline.txt" "$L")"; fi

# 50c. The transcript read: a usage line nested too deep is skipped; the same session with that line
# left out books the same cost.
uline m-x1 r-x1 claude-a 2026-10-05T14:00:00Z 100 50 > "$P/DEEPX.jsonl"
uline m-x2 r-x2 claude-a 2026-10-05T14:10:00Z 200 80 >> "$P/DEEPX.jsonl"
{ uline m-y1 r-y1 claude-a 2026-10-05T14:00:00Z 100 50
  printf '{"type":"assistant","timestamp":"2026-10-05T14:05:00Z","requestId":"r-y2","message":{"id":"m-y2","model":"claude-a","usage":{"input_tokens":999,"output_tokens":999}},"x":%s}\n' "$deep"
  uline m-y3 r-y3 claude-a 2026-10-05T14:10:00Z 200 80; } > "$P/DEEPY.jsonl"
(ulimit -Ss 8192; hk DEEPX "$DL/lx.jsonl") > /dev/null 2> "$DL/x.err"; rcx=$?
(ulimit -Ss 8192; hk DEEPY "$DL/ly.jsonl") > /dev/null 2> "$DL/y.err"; rcy=$?
cx=$(grep -F '"session_id": "DEEPX"' "$DL/lx.jsonl" | jq .cost_usd); cy=$(grep -F '"session_id": "DEEPY"' "$DL/ly.jsonl" | jq .cost_usd)
if [ "$rcx" = 0 ] && [ "$rcy" = 0 ] && ! grep -q 'hook failed' "$DL/y.err" && ! grep -q Traceback "$DL/y.err" \
  && [ -n "$cx" ] && [ "$cx" != 0 ] && [ "$cx" = "$cy" ]; then
  ok "a transcript usage line nested too deep is skipped; the session books the same cost without it"
else bad "too-deep transcript line: rc=$rcx/$rcy cost x=$cx y=$cy err=$(cat "$DL/y.err")"; fi

exit $fail
