#!/bin/bash
# Fixture check for plugins/seyag/bin/session-context (context size per running session, flags over the
# threshold, extra harness rows from SYG_SESSION_CONTEXT_EXTRA_CMD). Stub `claude` first on PATH.
# Usage: tests/session-context.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$REPO/plugins/seyag/bin"
[ -x "$BIN/session-context" ] || { echo "FAIL: $BIN/session-context is not executable (chmod +x it)"; exit 1; }
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

TMP=$(mktemp -d)

LOCK_PIDS=()
cleanup() {
    local p
    for p in "${LOCK_PIDS[@]}"; do
        kill "$p" 2>/dev/null || true
    done
    for p in "${LOCK_PIDS[@]}"; do
        wait "$p" 2>/dev/null || true
    done
    rm -rf "$TMP"
}
trap cleanup EXIT
mkdir -p "$TMP/stub" "$TMP/cfg/projects/p1" "$TMP/cfg/projects/p2"
export CLAUDE_CONFIG_DIR="$TMP/cfg"
export PATH="$TMP/stub:$PATH"
unset SYG_CONTEXT_THRESHOLD SYG_CONTEXT_THRESHOLD_FABLE SYG_SESSION_CONTEXT_THRESHOLD SYG_SESSION_CONTEXT_THRESHOLD_FABLE SYG_SESSION_CONTEXT_THRESHOLD_AGY CLAUDE_PROJECTS_DIR SYG_SESSION_CONTEXT_EXTRA_CMD SYG_SESSION_CONTEXT_EXTRA_MODEL SYG_SESSION_CONTEXT_EXTRA_THRESHOLD SYG_AGY_PRESENCE_DIR SYG_AGY_BRAIN_DIR SYG_AGY_SUMMARIES_DB ANTIGRAVITY_APP_DATA_DIR
export SYG_CONFIG=0

reply() {   # reply <model> <input> <cache_read> <cache_write>: one assistant transcript line
    jq -cn --arg m "$1" --argjson i "$2" --argjson r "$3" --argjson w "$4" \
        '{type: "assistant", message: {model: $m, usage: {input_tokens: $i, cache_read_input_tokens: $r,
          cache_creation_input_tokens: $w}}}'
}
# big: Opus, newest real reply 600k (an older, smaller reply must not count); after it, a subagent
# sidechain line with a huge context, which isn't the session's. ~5 MB of older replies make it
# real-sized: tac then dies of SIGPIPE when jq stops early, which must not lose the answer.
{ old=$(reply claude-opus-5-5 10 100000 0); for _ in $(seq 40000); do echo "$old"; done
  echo '{"type":"user"}'; reply claude-opus-5-5 1000 590000 9000
  reply claude-sonnet-5-5 0 900000 0 | jq -c '.isSidechain = true'; } > "$TMP/cfg/projects/p1/s-big.jsonl"
# fable: 250k, over its 200k limit; its newest line is a synthetic error entry with no usage,
# then a malformed line, both skipped.
{ reply claude-fable-5-1 0 250000 0; echo '{"type":"assistant","message":{"model":"<synthetic>"}}'
  echo '{"type":"assistant", broken'; } > "$TMP/cfg/projects/p2/s-fable.jsonl"
# small: Opus 120k, then lines whose .message / .usage have an unexpected shape. none: no transcript.
{ reply claude-opus-5-5 0 120000 0; echo '{"type":"assistant","message":"oops"}'
  echo '{"type":"assistant","message":{"model":"x","usage":"n/a"}}'; } > "$TMP/cfg/projects/p2/s-small.jsonl"
# twin: a second session in big's folder, from a real agent worktree of a repo named big-repo.
reply claude-opus-5-5 0 50000 0 > "$TMP/cfg/projects/p2/s-twin.jsonl"
git init -q "$TMP/repos/big-repo" && git -C "$TMP/repos/big-repo" -c user.name=probe -c user.email=probe@example.invalid commit -q --allow-empty -m init \
    && git -C "$TMP/repos/big-repo" worktree add -q "$TMP/wt/agent-x" 2>/dev/null \
    || bad "fixture: couldn't make the worktree"

cat > "$TMP/stub/claude" <<EOF
#!/bin/sh
[ "\$1" = agents ] || exit 9
[ -f "$TMP/agents-fail" ] && exit 1
cat "$TMP/agents.json"
EOF
chmod +x "$TMP/stub/claude"
four='[{"name":"Big","cwd":"/nowhere/Projects/big-repo","sessionId":"s-big","status":"busy"},
 {"name":"Fab","cwd":"/nowhere/Projects/chats","sessionId":"s-fable","status":"idle"},
 {"name":"Small","cwd":"/nowhere/Projects/small","sessionId":"s-small","status":"busy"},
 {"name":"New","cwd":"/nowhere/Projects/fresh","sessionId":"s-none","status":"idle"}]'
echo "$four" > "$TMP/agents.json"

json=$("$BIN/session-context" --json); rc=$?
[ $rc = 0 ] && ok "--json exits 0" || bad "--json exits 0 (rc $rc)"
get() { jq -c --arg n "$1" ".[] | select(.name == \$n) | $2" <<< "$json"; }
[ "$(get Big .tokens)" = 600000 ] && ok "newest reply's input + cache read + cache write; sidechain skipped" || bad "Big tokens: $(get Big .tokens)"
[ "$(get Big .flagged)" = true ] && ok "Opus over 500k flagged" || bad "Big flagged: $(get Big .flagged)"
[ "$(get Big .folder)" = '"big-repo"' ] && ok "folder = cwd basename outside git" || bad "Big folder: $(get Big .folder)"
[ "$(get Fab .tokens)" = 250000 ] && ok "synthetic + malformed newest lines skipped" || bad "Fab tokens: $(get Fab .tokens)"
[ "$(get Fab '[.flag_at, .flagged]')" = '[200000,true]' ] && ok "Fable flag threshold 200k, flagged at 250k" || bad "Fab: $(get Fab '[.flag_at,.flagged]')"
[ "$(get Fab 'has("limit")')" = false ] && ok "no capacity-looking limit key (a flag threshold is not the window)" || bad "Fab still has a limit key"
[ "$(get Small '[.tokens, .flagged]')" = '[120000,false]' ] && ok "odd-shaped newest lines skipped, row kept" || bad "Small: $(get Small '[.tokens,.flagged]')"
[ "$(get New '[.tokens, .model, .flagged]')" = '[0,"",false]' ] && ok "no transcript: 0 tokens, not flagged" || bad "New: $(get New '[.tokens,.model,.flagged]')"
[ "$(jq -r 'map(.name) | join(",")' <<< "$json")" = "Big,Fab,Small,New" ] && ok "sorted largest first" || bad "order: $json"

out=$("$BIN/session-context" --flagged)
[ "$(wc -l <<< "$out")" = 2 ] && grep -q Big <<< "$out" && grep -q Fab <<< "$out" \
    && ok "--flagged lists only the 2 flagged" || bad "--flagged: $out"
out=$("$BIN/session-context")
grep -qE '^ +Small +small +opus-5-5 +120k +flag@500k +busy' <<< "$out" && ok "table row format" || bad "table: $out"

json=$(SYG_SESSION_CONTEXT_THRESHOLD=100000 SYG_SESSION_CONTEXT_THRESHOLD_FABLE=300000 "$BIN/session-context" --json)
[ "$(jq -c '[.[] | .flagged]' <<< "$json")" = '[true,false,true,false]' ] && ok "limits overridable by SYG_SESSION_CONTEXT_THRESHOLD(_FABLE)" || bad "env limits: $json"

"$BIN/session-context" --bogus >/dev/null 2>&1; rc=$?
[ $rc = 2 ] && ok "unknown argument exits 2" || bad "unknown argument rc $rc"
touch "$TMP/agents-fail"
err=$("$BIN/session-context" 2>&1 >/dev/null); rc=$?
[ $rc = 1 ] && grep -q "claude agents --json failed" <<< "$err" && ok "agents failure exits 1 and says so" || bad "agents failure: rc $rc, $err"
rm "$TMP/agents-fail"
echo '{"agents": []}' > "$TMP/agents.json"
err=$("$BIN/session-context" 2>&1 >/dev/null); rc=$?
[ $rc = 1 ] && grep -q "didn't return a list" <<< "$err" && ok "a non-list agents reply exits 1, not an empty table" || bad "non-list agents: rc $rc, $err"
# A non-object agents entry is skipped with one warn naming its index; the object beside it keeps its row.
echo '["x", {"name":"Bad","cwd":"/nowhere","sessionId":"s-big","status":"busy"}]' > "$TMP/agents.json"
err=$("$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
[ $rc = 0 ] && [ "$err" = "session-context: skipping agents entry 0: not an object" ] && jq -e 'map(.name) == ["Bad"]' "$TMP/out.json" >/dev/null \
    && ok "a non-object agents entry is skipped with a warn, the object keeps its row" || bad "non-object agents entry: rc $rc, err '$err', out $(cat "$TMP/out.json")"
# [null] is not a phantom 0-token row. Every entry skipped is a format change: the alarm, exit 1, no table.
alarm="session-context: every agents entry was skipped (format changed?)"
echo '[null]' > "$TMP/agents.json"
err=$("$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
[ $rc = 1 ] && grep -qxF "$alarm" <<< "$err" && [ ! -s "$TMP/out.json" ] \
    && ok "[null] agents entry: no phantom row, the all-skipped alarm, exit 1" || bad "[null] agents entry: rc $rc, err '$err', out $(cat "$TMP/out.json")"
echo '[null, "x"]' > "$TMP/agents.json"
err=$("$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
[ $rc = 1 ] && grep -qxF "$alarm" <<< "$err" && [ ! -s "$TMP/out.json" ] \
    && ok "[null, \"x\"] agents (all non-object): the alarm, no table, exit 1" || bad "[null, x] agents: rc $rc, err '$err', out $(cat "$TMP/out.json")"
# An empty agents list is not a format change: an empty report, exit 0.
echo '[]' > "$TMP/agents.json"
out=$("$BIN/session-context" --json 2>"$TMP/err"); rc=$?
[ $rc = 0 ] && [ "$out" = '[]' ] && [ ! -s "$TMP/err" ] \
    && ok "[] agents: empty report, exit 0, no warn" || bad "[] agents: rc $rc, out '$out', err '$(cat "$TMP/err")'"

# Two sessions in one folder, one of them in an agent worktree (named after the main checkout).
jq -c --arg wt "$TMP/wt/agent-x" '. + [{name: "Twin", cwd: $wt, sessionId: "s-twin", status: "busy"}]' \
    <<< "$four" > "$TMP/agents.json"
json=$("$BIN/session-context" --json)
[ "$(get Twin .folder)" = '"big-repo"' ] && ok "worktree cwd counts as its main checkout" || bad "Twin folder: $(get Twin .folder)"

# Extra harness rows: SYG_SESSION_CONTEXT_EXTRA_CMD prints a JSON array; its rows get the
# EXTRA_MODEL label and the EXTRA_THRESHOLD flag line (defaults "other" and 150000).
echo '[{"name":"Small","cwd":"/nowhere/Projects/small","sessionId":"s-small","status":"busy"}]' > "$TMP/agents.json"
json=$("$BIN/session-context" --json)
[ "$(jq -c 'map(.name)' <<< "$json")" = '["Small"]' ] && ok "EXTRA_CMD unset: only the Claude rows" || bad "extra unset: $json"
cat > "$TMP/extra-ok.sh" <<'SH'
#!/bin/sh
printf '[{"name":"Xa","folder":"acme","sessionId":"x-1","status":"busy","tokens":170000},{"sessionId":"x-2","tokens":10000}]\n'
SH
chmod +x "$TMP/extra-ok.sh"
err=$(SYG_SESSION_CONTEXT_EXTRA_CMD="$TMP/extra-ok.sh" "$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
json=$(cat "$TMP/out.json")
[ $rc = 0 ] && [ -z "$err" ] && ok "EXTRA_CMD ok: exit 0, nothing on stderr" || bad "extra ok: rc $rc, $err"
jq -e '(.[] | select(.sessionId == "x-1")) | (.name == "Xa" and .folder == "acme" and .model == "other" and .tokens == 170000 and .flag_at == 150000 and .flagged == true and .status == "busy")' <<< "$json" >/dev/null \
    && ok "extra row: default model other, default flag line 150k, flagged over it" || bad "extra row: $json"
jq -e '(.[] | select(.sessionId == "x-2")) | (.name == "extra" and .status == "idle" and .folder == "" and .flagged == false)' <<< "$json" >/dev/null \
    && ok "extra row with missing fields gets defaults, under the line" || bad "extra defaults: $json"
[ "$(jq -c 'map(.sessionId)' <<< "$json")" = '["x-1","s-small","x-2"]' ] && ok "extra rows sort in with the Claude rows by tokens" || bad "extra order: $json"
json=$(SYG_SESSION_CONTEXT_EXTRA_CMD="$TMP/extra-ok.sh" SYG_SESSION_CONTEXT_EXTRA_MODEL=harness-b SYG_SESSION_CONTEXT_EXTRA_THRESHOLD=5000 "$BIN/session-context" --json)
jq -e '(.[] | select(.sessionId == "x-2")) | (.model == "harness-b" and .flag_at == 5000 and .flagged == true)' <<< "$json" >/dev/null \
    && ok "EXTRA_MODEL and EXTRA_THRESHOLD override the label and the flag line" || bad "extra overrides: $json"
out=$(SYG_SESSION_CONTEXT_EXTRA_CMD="$TMP/extra-ok.sh" "$BIN/session-context" --flagged)
[ "$(wc -l <<< "$out")" = 1 ] && grep -q "^! *Xa" <<< "$out" && ok "--flagged carries a flagged extra row" || bad "extra --flagged: $out"
# the command runs with stdin closed
cat > "$TMP/extra-stdin.sh" <<'SH'
#!/bin/sh
if read -r _l; then echo '[{"name":"HadStdin","tokens":1}]'; else echo '[]'; fi
SH
chmod +x "$TMP/extra-stdin.sh"
printf 'y\ny\n' > "$TMP/stdin-feed"   # a file, not `yes`: its broken-pipe error would land in the capture
json=$(SYG_SESSION_CONTEXT_EXTRA_CMD="$TMP/extra-stdin.sh" "$BIN/session-context" --json 2>&1 < "$TMP/stdin-feed")
jq -e 'all(.name != "HadStdin")' <<< "$json" >/dev/null && ok "EXTRA_CMD stdin is /dev/null" || bad "extra stdin: $json"
# Set but failing: loud on stderr, Claude rows still printed, exit 0.
msg="session-context: SYG_SESSION_CONTEXT_EXTRA_CMD failed; its sessions are missing"
printf '#!/bin/sh\nexit 1\n' > "$TMP/extra-fail.sh"
printf '#!/bin/sh\necho "{}"\n' > "$TMP/extra-obj.sh"
printf '#!/bin/sh\necho "not json"\n' > "$TMP/extra-junk.sh"
printf '#!/bin/sh\necho "[1,2]"\n' > "$TMP/extra-scalars.sh"
chmod +x "$TMP"/extra-*.sh
for c in fail obj junk; do
    err=$(SYG_SESSION_CONTEXT_EXTRA_CMD="$TMP/extra-$c.sh" "$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
    [ $rc = 0 ] && [ "$err" = "$msg" ] && [ "$(jq -c 'map(.name)' "$TMP/out.json")" = '["Small"]' ] \
        && ok "EXTRA_CMD '$c': stderr names the knob, Claude rows kept, exit 0" || bad "extra $c: rc $rc, err '$err', out $(cat "$TMP/out.json")"
done
err=$(SYG_SESSION_CONTEXT_EXTRA_CMD="$TMP/no-such-command" "$BIN/session-context" 2>&1 >/dev/null); rc=$?
[ $rc = 0 ] && grep -qF "$msg" <<< "$err" && ok "EXTRA_CMD naming a missing command fails loudly too" || bad "extra missing: rc $rc, $err"

# Scalar entries ([1,2]) are all non-object: a total format change, so the loud failure line; Claude rows kept.
printf '#!/bin/sh\necho "[1,2]"\n' > "$TMP/extra-scalars.sh"; chmod +x "$TMP/extra-scalars.sh"
err=$(SYG_SESSION_CONTEXT_EXTRA_CMD="$TMP/extra-scalars.sh" "$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
[ $rc = 0 ] && [ "$err" = "$msg" ] && [ "$(jq -c 'map(.name)' "$TMP/out.json")" = '["Small"]' ] \
    && ok "EXTRA_CMD all-scalar entries: failure line, Claude rows kept, exit 0" || bad "extra scalars: rc $rc, err '$err', out $(cat "$TMP/out.json")"
# One object beside a scalar is a partial skip: the warn names the scalar, the object keeps its row, no failure line.
printf '#!/bin/sh\necho '"'"'[1,{"name":"Xp","sessionId":"x-p","tokens":5}]'"'"'\n' > "$TMP/extra-partial.sh"; chmod +x "$TMP/extra-partial.sh"
err=$(SYG_SESSION_CONTEXT_EXTRA_CMD="$TMP/extra-partial.sh" "$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
[ $rc = 0 ] && [ "$err" = "session-context: skipping extra entry 0: not an object" ] && jq -e 'any(.[]; .name == "Xp")' "$TMP/out.json" >/dev/null \
    && ok "EXTRA_CMD partial skip: warn for the scalar, the object keeps its row, exit 0" || bad "extra partial: rc $rc, err '$err', out $(cat "$TMP/out.json")"

# A row whose tokens is present but not a number takes the failure path (null counts as 0).
for tk in '"170000"' 'true' '{"n":1}' '[5]'; do
    printf '#!/bin/sh\necho '"'"'[{"name":"Xs","sessionId":"x-s","tokens":%s}]'"'"'\n' "$tk" > "$TMP/extra-tok.sh"; chmod +x "$TMP/extra-tok.sh"
    err=$(SYG_SESSION_CONTEXT_EXTRA_CMD="$TMP/extra-tok.sh" "$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
    [ $rc = 0 ] && [ "$err" = "$msg" ] && [ "$(jq -c 'map(.name)' "$TMP/out.json")" = '["Small"]' ] \
        && ok "extra row with tokens $tk: failure line, Claude rows kept, exit 0" || bad "extra tokens $tk: rc $rc, err '$err', out $(cat "$TMP/out.json")"
done
printf '#!/bin/sh\necho '"'"'[{"name":"Xn","sessionId":"x-n","tokens":null}]'"'"'\n' > "$TMP/extra-tok.sh"
err=$(SYG_SESSION_CONTEXT_EXTRA_CMD="$TMP/extra-tok.sh" "$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
[ $rc = 0 ] && [ -z "$err" ] && jq -e '.[] | select(.sessionId == "x-n") | .tokens == 0' "$TMP/out.json" >/dev/null \
    && ok "extra row with null tokens counts as 0" || bad "extra null tokens: rc $rc, $err"
# Non-string name, folder, sessionId and status in an extra row take their defaults; no failure line.
printf '#!/bin/sh\necho '"'"'[{"name":7,"folder":[1],"sessionId":null,"status":{},"tokens":10}]'"'"'\n' > "$TMP/extra-odd.sh"; chmod +x "$TMP/extra-odd.sh"
err=$(SYG_SESSION_CONTEXT_EXTRA_CMD="$TMP/extra-odd.sh" "$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
[ $rc = 0 ] && [ -z "$err" ] && jq -e '.[] | select(.tokens == 10) | (.name == "extra" and .folder == "" and .sessionId == "" and .status == "idle")' "$TMP/out.json" >/dev/null \
    && ok "extra row with non-string name, folder, status: defaults, no failure line" || bad "extra odd fields: rc $rc, err '$err', out $(cat "$TMP/out.json")"
# An EXTRA_CMD [null] (all entries non-object): the loud failure line, no phantom row beside the Claude rows.
printf '#!/bin/sh\necho "[null]"\n' > "$TMP/extra-null.sh"; chmod +x "$TMP/extra-null.sh"
err=$(SYG_SESSION_CONTEXT_EXTRA_CMD="$TMP/extra-null.sh" "$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
[ $rc = 0 ] && [ "$err" = "$msg" ] && [ "$(jq -c 'map(.name)' "$TMP/out.json")" = '["Small"]' ] \
    && ok "EXTRA_CMD [null] entry: failure line, no phantom row, exit 0" || bad "extra [null]: rc $rc, err '$err', out $(cat "$TMP/out.json")"

# Thresholds must be whole numbers: a bad one exits 2 with a message, never an empty table.
for knob in SYG_SESSION_CONTEXT_THRESHOLD SYG_SESSION_CONTEXT_THRESHOLD_FABLE SYG_SESSION_CONTEXT_EXTRA_THRESHOLD; do
    for v in 12k -1 5e5 1.5; do
        out=$(env "$knob=$v" "$BIN/session-context" --json 2>"$TMP/err"); rc=$?
        [ $rc = 2 ] && [ -z "$out" ] && [ "$(cat "$TMP/err")" = "session-context: $knob must be a whole number of at most 15 digits, got '$v'" ] \
            && ok "$knob=$v exits 2 with the message" || bad "$knob=$v: rc $rc, out '$out', err $(cat "$TMP/err")"
    done
done
# A 20-digit threshold would overflow the bash arithmetic: refused, not wrapped. 15 digits is the largest accepted.
out=$(SYG_SESSION_CONTEXT_THRESHOLD=99999999999999999999 "$BIN/session-context" --json 2>"$TMP/err"); rc=$?
[ $rc = 2 ] && [ -z "$out" ] && [ "$(cat "$TMP/err")" = "session-context: SYG_SESSION_CONTEXT_THRESHOLD must be a whole number of at most 15 digits, got '99999999999999999999'" ] \
    && ok "a 20-digit threshold exits 2 with the 15-digit message" || bad "20-digit threshold: rc $rc, out '$out', err $(cat "$TMP/err")"
out=$(SYG_SESSION_CONTEXT_THRESHOLD=999999999999999 "$BIN/session-context" --json 2>"$TMP/err"); rc=$?
[ $rc = 0 ] && [ -z "$(cat "$TMP/err")" ] && jq -e '.[0].flag_at == 999999999999999' <<< "$out" >/dev/null \
    && ok "a 15-digit threshold is accepted" || bad "15-digit threshold: rc $rc, err $(cat "$TMP/err"), out $out"
# the in-session reminder's thresholds are a different policy: not read here
json=$(SYG_CONTEXT_THRESHOLD=1000 SYG_CONTEXT_THRESHOLD_FABLE=1000 "$BIN/session-context" --json)
[ "$(jq -c '[.[] | .flag_at]' <<< "$json")" = '[500000]' ] && ok "SYG_CONTEXT_THRESHOLD(_FABLE) are not read (flag_at stays 500000)" || bad "reminder thresholds read: $json"
echo '[{"name":"Fab","cwd":"/nowhere/Projects/chats","sessionId":"s-fable","status":"idle"}]' > "$TMP/agents.json"
json=$(SYG_CONTEXT_THRESHOLD=1000 SYG_CONTEXT_THRESHOLD_FABLE=1000 "$BIN/session-context" --json)
[ "$(jq -c '[.[] | .flag_at]' <<< "$json")" = '[200000]' ] && ok "SYG_CONTEXT_THRESHOLD_FABLE is not read (flag_at stays 200000)" || bad "reminder fable threshold read: $json"
echo '[{"name":"Small","cwd":"/nowhere/Projects/small","sessionId":"s-small","status":"busy"}]' > "$TMP/agents.json"

# Transcript root: CLAUDE_PROJECTS_DIR wins over CLAUDE_CONFIG_DIR/projects (the latter is the default, used above).
mkdir -p "$TMP/alt/p9"
reply claude-opus-5-5 0 777000 0 > "$TMP/alt/p9/s-small.jsonl"
json=$(CLAUDE_PROJECTS_DIR="$TMP/alt" "$BIN/session-context" --json)
[ "$(jq -c '[.[] | .tokens]' <<< "$json")" = '[777000]' ] && ok "CLAUDE_PROJECTS_DIR wins over CLAUDE_CONFIG_DIR/projects" || bad "projects dir: $json"
json=$(CLAUDE_PROJECTS_DIR="" "$BIN/session-context" --json)
[ "$(jq -c '[.[] | .tokens]' <<< "$json")" = '[120000]' ] && ok "an empty CLAUDE_PROJECTS_DIR falls back to CLAUDE_CONFIG_DIR/projects" || bad "empty projects dir: $json"

# Wrong JSON types in a reply: a string token count skips that reply (an older reply counts; a silent 0 would hide a flagged session),
# and a numeric model leaves the model blank rather than failing the scan.
mkdir -p "$TMP/cfg/projects/p3"
{ reply claude-opus-5-5 0 120000 0; echo '{"type":"assistant","message":{"model":"claude-opus-5-5","usage":{"input_tokens":"700000","cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}'; } > "$TMP/cfg/projects/p3/s-strtok.jsonl"
echo '{"type":"assistant","message":{"model":7,"usage":{"input_tokens":900000,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}' > "$TMP/cfg/projects/p3/s-nummodel.jsonl"
echo '[{"name":"Str","cwd":"/nowhere/Projects/str","sessionId":"s-strtok","status":"busy"},{"name":"Num","cwd":"/nowhere/Projects/num","sessionId":"s-nummodel","status":"busy"}]' > "$TMP/agents.json"
err=$("$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
json=$(cat "$TMP/out.json")
[ $rc = 0 ] && [ -z "$err" ] && [ "$(jq -c '[.[] | select(.name == "Str") | .tokens]' <<< "$json")" = '[120000]' ] \
    && ok "a string token count skips that reply; the older reply counts" || bad "string tokens: rc $rc, err '$err', $json"
[ "$(jq -c '[.[] | select(.name == "Num") | [.tokens, .model, .flagged]]' <<< "$json")" = '[[900000,"",true]]' ] \
    && ok "a numeric model is left blank; the row keeps its tokens and flag" || bad "numeric model: $json"
echo '[{"name":"Small","cwd":"/nowhere/Projects/small","sessionId":"s-small","status":"busy"}]' > "$TMP/agents.json"

# A session with no cwd gets an empty folder, even when run from inside a git repo (not the repo's name).
echo '[{"name":"NoCwd","sessionId":"s-small","status":"busy"}]' > "$TMP/agents.json"
json=$(cd "$TMP/repos/big-repo" && "$BIN/session-context" --json)
[ "$(get NoCwd .folder)" = '""' ] && ok "a session with no cwd has an empty folder, even inside a repo" || bad "no-cwd folder: $(get NoCwd .folder)"
# Non-string name, cwd, sessionId and status in the agents list become blanks; the row is kept, the normal row unchanged.
echo '[{"name":5,"cwd":3,"sessionId":{"x":1},"status":true},{"name":"Small","cwd":"/nowhere/Projects/small","sessionId":"s-small","status":"busy"}]' > "$TMP/agents.json"
err=$("$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
json=$(cat "$TMP/out.json")
[ $rc = 0 ] && [ -z "$err" ] && [ "$(jq -c '[.[] | select(.name == "") | [.sessionId, .folder, .status]]' <<< "$json")" = '[["","",""]]' ] \
    && [ "$(get Small '[.tokens, .folder, .status]')" = '[120000,"small","busy"]' ] \
    && ok "non-string agent fields become blanks; the row is kept, the normal row unchanged" || bad "non-string agent fields: rc $rc, err '$err', $json"
echo '[{"name":"Small","cwd":"/nowhere/Projects/small","sessionId":"s-small","status":"busy"}]' > "$TMP/agents.json"

# --help prints the whole header comment, through the extra-knob block
out=$("$BIN/session-context" --help)
grep -q 'SYG_SESSION_CONTEXT_EXTRA_CMD' <<< "$out" && [ "${out##*$'\n'}" = "says so and the Claude rows still print." ] \
    && ok "--help runs through the extra-knob block's last line" || bad "--help tail: ${out##*$'\n'}"
# --help starts with the tool's own name, and the usage error names it
case "$out" in "session-context "*) ok "--help starts with session-context" ;; *) bad "--help first line: ${out%%$'\n'*}" ;; esac
err=$("$BIN/session-context" --bogus 2>&1 >/dev/null)
[ "$err" = "session-context: unknown argument '--bogus' (try --help)" ] && ok "usage error names session-context" || bad "usage error: $err"

# More than one argument is a usage error.
for args in "--json --flagged" "--flagged --json" "--json extra"; do
    err=$("$BIN/session-context" $args 2>&1 >/dev/null); rc=$?
    [ $rc = 2 ] && [ "$err" = "session-context: one mode at most (try --help)" ] && ok "'$args' exits 2: one mode at most" || bad "'$args': rc $rc, $err"
done

# --- Native Antigravity (agy) session discovery & token parsing ---
hold_lock() { # hold_lock <lock_file> [extra_lock_file ...]
    local ready="$TMP/lock-ready.${#LOCK_PIDS[@]}"
    python3 -I -B - "$ready" "$@" <<'PY' &
import fcntl, os, signal, sys, time
ready = sys.argv[1]
fds = []
for p in sys.argv[2:]:
    fd = os.open(p, os.O_CREAT | os.O_RDWR, 0o600)
    fcntl.flock(fd, fcntl.LOCK_EX)
    fds.append(fd)
with open(ready, "w", encoding="utf-8") as fh:
    fh.write("ok\n")
signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
while True:
    time.sleep(60)
PY
    LOCK_PIDS+=("$!")
    local tries=0
    while [ ! -f "$ready" ] && [ "$tries" -lt 100 ]; do
        sleep 0.05
        tries=$((tries + 1))
    done
    [ -f "$ready" ] || bad "fixture: lock holder did not become ready for $*"
}

AGY_ROOT="$TMP/agy"
AGY_PRES="$AGY_ROOT/presence"
AGY_BRAIN="$AGY_ROOT/brain"
AGY_DB="$AGY_ROOT/conversation_summaries.db"
mkdir -p "$AGY_PRES" "$AGY_BRAIN"

mk_agy_tx() { # mk_agy_tx <cid>
    mkdir -p "$AGY_BRAIN/$1/.system_generated/logs"
    cat > "$AGY_BRAIN/$1/.system_generated/logs/transcript.jsonl"
}

# Build summaries DB with root sessions, worktree repo, child rows, conversation_parents, killed row.
python3 -I -B - "$AGY_DB" "$TMP/wt/agent-x" <<'PY'
import json, sqlite3, sys
db_path, wt_path = sys.argv[1], sys.argv[2]
con = sqlite3.connect(db_path)
con.execute("PRAGMA journal_mode=WAL")
con.execute("""CREATE TABLE conversation_summaries (
    conversation_id TEXT PRIMARY KEY,
    workspace_uris TEXT,
    status TEXT,
    parent_conversation_id TEXT,
    nesting_depth INTEGER,
    killed INTEGER
)""")
con.execute("""CREATE TABLE conversation_parents (
    conversation_id TEXT PRIMARY KEY,
    parent_id TEXT
)""")
rows = [
    ("agy-root-hi", json.dumps(["file:///nowhere/Projects/acme-app"]), "CASCADE_RUN_STATUS_IDLE", "", 0, 0),
    ("agy-root-wt", json.dumps(["file://" + wt_path]), "CASCADE_RUN_STATUS_RUNNING", "", 0, 0),
    ("agy-root-cp", json.dumps(["file:///nowhere/Projects/cp-proj"]), "CASCADE_RUN_STATUS_IDLE", "", 0, 0),
    ("agy-root-cponly", json.dumps(["file:///nowhere/Projects/cponly-proj"]), "CASCADE_RUN_STATUS_IDLE", "", 0, 0),
    ("agy-root-badtok", json.dumps(["file:///nowhere/Projects/badtok-proj"]), "CASCADE_RUN_STATUS_IDLE", "", 0, 0),
    ("agy-root-ask", json.dumps(["file:///nowhere/Projects/ask-proj"]), "CASCADE_RUN_STATUS_IDLE", "", 0, 0),
    ("agy-child-depth", json.dumps(["file:///nowhere/Projects/child1"]), "CASCADE_RUN_STATUS_IDLE", "", 1, 0),
    ("agy-child-parent", json.dumps(["file:///nowhere/Projects/child2"]), "CASCADE_RUN_STATUS_IDLE", "agy-root-hi", 0, 0),
    ("agy-child-tbl", json.dumps(["file:///nowhere/Projects/child3"]), "CASCADE_RUN_STATUS_IDLE", "", 0, 0),
    ("agy-killed", json.dumps(["file:///nowhere/Projects/dead"]), "CASCADE_RUN_STATUS_IDLE", "", 0, 1),
    ("agy-stale", json.dumps(["file:///nowhere/Projects/stale"]), "CASCADE_RUN_STATUS_IDLE", "", 0, 0),
]
con.executemany("INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?)", rows)
con.execute("INSERT INTO conversation_parents VALUES (?,?)", ("agy-child-tbl", "agy-root-hi"))
con.commit()
con.close()
PY

# 1) agy-root-hi: 180k tokens (over 150k flag_at), real model, idle
mk_agy_tx agy-root-hi <<'J'
{"type":"USER_INPUT","content":"hello"}
{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":5000,"cache_read_tokens":175000,"status":"DONE"}
J
# 2) agy-root-wt: worktree -> big-repo, 40k tokens (under 150k), status busy from DB
mk_agy_tx agy-root-wt <<'J'
{"type":"PLANNER_RESPONSE","model":"claude-sonnet-4","input_tokens":10000,"cache_read_tokens":30000,"status":"DONE"}
J
# 3) agy-root-cp: CHECKPOINT compaction boundary — pre-checkpoint 900k ignored, post-checkpoint 35k counts
mk_agy_tx agy-root-cp <<'J'
{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":100000,"cache_read_tokens":800000,"status":"DONE"}
{"type":"CHECKPOINT","input_tokens":900000}
{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":5000,"cache_read_tokens":30000,"status":"DONE"}
J
# 4) agy-root-cponly: CHECKPOINT only after high reply -> 0 tokens
mk_agy_tx agy-root-cponly <<'J'
{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":200000,"cache_read_tokens":200000,"status":"DONE"}
{"type":"CHECKPOINT","input_tokens":400000}
J
# 5) agy-root-badtok: string / bool / negative tokens skipped in favor of earlier valid reply
mk_agy_tx agy-root-badtok <<'J'
{"type":"PLANNER_RESPONSE","model":"gemini-3-flash","input_tokens":12000,"cache_read_tokens":50000,"status":"DONE"}
{"type":"PLANNER_RESPONSE","model":"gemini-3-flash","input_tokens":"999999","cache_read_tokens":0,"status":"DONE"}
{"type":"PLANNER_RESPONSE","model":"gemini-3-flash","input_tokens":true,"cache_read_tokens":0,"status":"DONE"}
{"type":"PLANNER_RESPONSE","model":"gemini-3-flash","input_tokens":-5,"cache_read_tokens":1000,"status":"DONE"}
J
# 6) agy-root-ask: pending ask_question tool call -> idle (not busy)
mk_agy_tx agy-root-ask <<'J'
{"type":"USER_INPUT","content":"pick"}
{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":1000,"cache_read_tokens":9000,"tool_calls":[{"name":"ask_question"}],"status":"DONE"}
{"type":"SYSTEM_MESSAGE","content":"meta"}
J
# Child / killed / stale transcripts (must be skipped)
for skip_id in agy-child-depth agy-child-parent agy-child-tbl agy-killed agy-stale agy-unsummarized-child; do
    mk_agy_tx "$skip_id" <<'J'
{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":999000,"cache_read_tokens":0,"status":"DONE"}
J
done

# Hold locks: agy-root-hi shares its PID with agy-unsummarized-child (in-process subagent without DB row)
hold_lock "$AGY_PRES/agy-root-hi.lock" "$AGY_PRES/agy-unsummarized-child.lock"
hold_lock "$AGY_PRES/agy-root-wt.lock"
hold_lock "$AGY_PRES/agy-root-cp.lock"
hold_lock "$AGY_PRES/agy-root-cponly.lock"
hold_lock "$AGY_PRES/agy-root-badtok.lock"
hold_lock "$AGY_PRES/agy-root-ask.lock"
hold_lock "$AGY_PRES/agy-child-depth.lock"
hold_lock "$AGY_PRES/agy-child-parent.lock"
hold_lock "$AGY_PRES/agy-child-tbl.lock"
hold_lock "$AGY_PRES/agy-killed.lock"
hold_lock "$AGY_PRES/..unsafe.lock"
# Unlocked stale lock file (no flock held)
: > "$AGY_PRES/agy-stale.lock"

echo '[{"name":"Small","cwd":"/nowhere/Projects/small","sessionId":"s-small","status":"busy"}]' > "$TMP/agents.json"

json=$(SYG_AGY_PRESENCE_DIR="$AGY_PRES" SYG_AGY_BRAIN_DIR="$AGY_BRAIN" SYG_AGY_SUMMARIES_DB="$AGY_DB" "$BIN/session-context" --json 2>"$TMP/agy.err"); rc=$?
[ "$rc" = 0 ] && [ ! -s "$TMP/agy.err" ] && ok "agy native discovery exits 0 with clean stderr" || bad "agy discovery: rc $rc, err '$(cat "$TMP/agy.err")'"
jq -e '(.[] | select(.sessionId == "agy-root-hi")) | (.name == "agy:acme-app" and .folder == "acme-app" and .model == "gemini-3-pro" and .tokens == 180000 and .flag_at == 150000 and .flagged == true and .status == "idle")' <<< "$json" >/dev/null \
    && ok "agy root session: tokens = input + cache_read, real model, flag_at 150k, flagged true" || bad "agy-root-hi: $json"
jq -e '(.[] | select(.sessionId == "agy-root-wt")) | (.name == "agy:big-repo" and .folder == "big-repo" and .tokens == 40000 and .flagged == false and .status == "busy")' <<< "$json" >/dev/null \
    && ok "agy worktree resolves to main checkout folder and DB RUNNING status -> busy" || bad "agy-root-wt: $json"
jq -e '(.[] | select(.sessionId == "agy-root-cp")) | (.tokens == 35000 and .flagged == false)' <<< "$json" >/dev/null \
    && ok "agy CHECKPOINT ignores pre-checkpoint tokens and keeps post-checkpoint reply" || bad "agy-root-cp: $json"
jq -e '(.[] | select(.sessionId == "agy-root-cponly")) | (.tokens == 0 and .model == "agy" and .flagged == false)' <<< "$json" >/dev/null \
    && ok "agy CHECKPOINT-only yields 0 tokens and default agy model" || bad "agy-root-cponly: $json"
jq -e '(.[] | select(.sessionId == "agy-root-badtok")) | (.tokens == 62000 and .model == "gemini-3-flash")' <<< "$json" >/dev/null \
    && ok "agy malformed token types (string, bool, negative) skipped for earlier valid reply" || bad "agy-root-badtok: $json"
jq -e '(.[] | select(.sessionId == "agy-root-ask")) | (.status == "idle" and .tokens == 10000)' <<< "$json" >/dev/null \
    && ok "agy pending ask_question keeps status idle" || bad "agy-root-ask: $json"
[ "$(jq -c 'map(.sessionId)' <<< "$json")" = '["agy-root-hi","s-small","agy-root-badtok","agy-root-wt","agy-root-cp","agy-root-ask","agy-root-cponly"]' ] \
    && ok "agy rows sort with Claude rows by tokens and skip child/killed/stale/unsafe/in-proc locks" || bad "agy order/filter: $json"

# SYG_SESSION_CONTEXT_THRESHOLD_AGY override and validation (exit 2)
json=$(SYG_AGY_PRESENCE_DIR="$AGY_PRES" SYG_AGY_BRAIN_DIR="$AGY_BRAIN" SYG_AGY_SUMMARIES_DB="$AGY_DB" SYG_SESSION_CONTEXT_THRESHOLD_AGY=50000 "$BIN/session-context" --json)
jq -e '(.[] | select(.sessionId == "agy-root-badtok")) | (.flag_at == 50000 and .flagged == true)' <<< "$json" >/dev/null \
    && jq -e '(.[] | select(.sessionId == "agy-root-wt")) | (.flag_at == 50000 and .flagged == false)' <<< "$json" >/dev/null \
    && ok "SYG_SESSION_CONTEXT_THRESHOLD_AGY overrides agy flag threshold" || bad "agy threshold override: $json"
for v in 12k -1 5e5 1.5; do
    out=$(SYG_SESSION_CONTEXT_THRESHOLD_AGY="$v" "$BIN/session-context" --json 2>"$TMP/err"); rc=$?
    [ "$rc" = 2 ] && [ -z "$out" ] && [ "$(cat "$TMP/err")" = "session-context: SYG_SESSION_CONTEXT_THRESHOLD_AGY must be a whole number of at most 15 digits, got '$v'" ] \
        && ok "SYG_SESSION_CONTEXT_THRESHOLD_AGY=$v exits 2 with message" || bad "agy bad threshold $v: rc $rc, err $(cat "$TMP/err")"
done

# SYG_AGY_PRESENCE_DIR=off and SYG_AGY_BRAIN_DIR=off disable native agy rows
json=$(SYG_AGY_PRESENCE_DIR=off SYG_AGY_BRAIN_DIR="$AGY_BRAIN" SYG_AGY_SUMMARIES_DB="$AGY_DB" "$BIN/session-context" --json)
[ "$(jq -c 'map(.sessionId)' <<< "$json")" = '["s-small"]' ] \
    && ok "SYG_AGY_PRESENCE_DIR=off disables agy rows" || bad "presence off: $json"
json=$(SYG_AGY_PRESENCE_DIR="$AGY_PRES" SYG_AGY_BRAIN_DIR=off SYG_AGY_SUMMARIES_DB="$AGY_DB" "$BIN/session-context" --json)
[ "$(jq -c 'map(.sessionId)' <<< "$json")" = '["s-small"]' ] \
    && ok "SYG_AGY_BRAIN_DIR=off disables agy rows" || bad "brain off: $json"

# Hermeticity: CLAUDE_CONFIG_DIR / CLAUDE_PROJECTS_DIR without caller SYG_AGY_* ignores config.toml SYG_AGY_PRESENCE_DIR
mkdir -p "$TMP/xdg-herm/seyag"
cat > "$TMP/xdg-herm/seyag/config.toml" <<TOML
syg_agy_presence_dir = "$AGY_PRES"
syg_agy_brain_dir = "$AGY_BRAIN"
syg_agy_summaries_db = "$AGY_DB"
TOML
json=$(SYG_CONFIG=1 XDG_CONFIG_HOME="$TMP/xdg-herm" CLAUDE_CONFIG_DIR="$TMP/cfg" "$BIN/session-context" --json)
[ "$(jq -c 'map(.sessionId)' <<< "$json")" = '["s-small"]' ] \
    && ok "hermeticity: CLAUDE_CONFIG_DIR ignores config.toml SYG_AGY_PRESENCE_DIR" || bad "hermetic CLAUDE_CONFIG_DIR: $json"
json=$(SYG_CONFIG=1 XDG_CONFIG_HOME="$TMP/xdg-herm" CLAUDE_PROJECTS_DIR="$TMP/cfg/projects" env -u CLAUDE_CONFIG_DIR "$BIN/session-context" --json)
[ "$(jq -c 'map(.sessionId)' <<< "$json")" = '["s-small"]' ] \
    && ok "hermeticity: CLAUDE_PROJECTS_DIR ignores config.toml SYG_AGY_PRESENCE_DIR" || bad "hermetic CLAUDE_PROJECTS_DIR: $json"
json=$(SYG_CONFIG=1 XDG_CONFIG_HOME="$TMP/xdg-herm" HOME="$TMP/no-claude-home" env -u CLAUDE_CONFIG_DIR -u CLAUDE_PROJECTS_DIR "$BIN/session-context" --json)
jq -e 'any(.[]; .sessionId == "agy-root-hi")' <<< "$json" >/dev/null \
    && ok "config.toml SYG_AGY_PRESENCE_DIR works when CLAUDE_CONFIG_DIR/CLAUDE_PROJECTS_DIR are unset" || bad "config.toml positive control: $json"

# Dedup: EXTRA_CMD row with matching sessionId wins over native agy row (no duplicate)
cat > "$TMP/extra-dedup.sh" <<'SH'
#!/bin/sh
printf '[{"name":"ExtraAgy","folder":"acme-app","sessionId":"agy-root-hi","status":"busy","tokens":222000}]\n'
SH
chmod +x "$TMP/extra-dedup.sh"
json=$(SYG_AGY_PRESENCE_DIR="$AGY_PRES" SYG_AGY_BRAIN_DIR="$AGY_BRAIN" SYG_AGY_SUMMARIES_DB="$AGY_DB" SYG_SESSION_CONTEXT_EXTRA_CMD="$TMP/extra-dedup.sh" "$BIN/session-context" --json)
[ "$(jq '[.[] | select(.sessionId == "agy-root-hi")] | length' <<< "$json")" = 1 ] \
    && jq -e '(.[] | select(.sessionId == "agy-root-hi")) | (.name == "ExtraAgy" and .tokens == 222000)' <<< "$json" >/dev/null \
    && jq -e 'any(.[]; .sessionId == "agy-root-wt")' <<< "$json" >/dev/null \
    && ok "dedup: EXTRA_CMD wins on matching sessionId, no duplicate row" || bad "agy dedup: $json"

# claude absent from PATH: allowed when agy enabled and presence_dir readable; fails exit 1 when agy disabled/missing
mkdir -p "$TMP/noclau-bin"
for tool in bash sh env dirname readlink basename jq awk column git tac grep find python3 cat sed tr; do
    tp=$(command -v "$tool" 2>/dev/null || true)
    [ -n "$tp" ] && ln -sf "$tp" "$TMP/noclau-bin/$tool"
done
json=$(PATH="$TMP/noclau-bin" SYG_AGY_PRESENCE_DIR="$AGY_PRES" SYG_AGY_BRAIN_DIR="$AGY_BRAIN" SYG_AGY_SUMMARIES_DB="$AGY_DB" "$BIN/session-context" --json 2>"$TMP/noclau.err"); rc=$?
[ "$rc" = 0 ] && [ ! -s "$TMP/noclau.err" ] && jq -e 'any(.[]; .sessionId == "agy-root-hi") and all(.[]; .sessionId != "s-small")' <<< "$json" >/dev/null \
    && ok "claude absent on PATH with live agy presence dir exits 0 with agy rows only" || bad "noclau live agy: rc $rc, err '$(cat "$TMP/noclau.err")', json $json"
err=$(PATH="$TMP/noclau-bin" SYG_AGY_PRESENCE_DIR=off "$BIN/session-context" --json 2>&1 >/dev/null); rc=$?
[ "$rc" = 1 ] && grep -q "claude agents --json failed" <<< "$err" \
    && ok "claude absent on PATH with agy off fails exit 1 loudly" || bad "noclau agy off: rc $rc, err '$err'"
err=$(PATH="$TMP/noclau-bin" SYG_AGY_PRESENCE_DIR="$TMP/missing-pres" "$BIN/session-context" --json 2>&1 >/dev/null); rc=$?
[ "$rc" = 1 ] && grep -q "claude agents --json failed" <<< "$err" \
    && ok "claude absent on PATH with missing presence_dir fails exit 1 loudly" || bad "noclau missing pres: rc $rc, err '$err'"

# Unreadable presence_dir / brain_dir (non-root guard)
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$TMP/unreadable-pres"
    chmod 000 "$TMP/unreadable-pres"
    err=$(SYG_AGY_PRESENCE_DIR="$TMP/unreadable-pres" SYG_AGY_BRAIN_DIR="$AGY_BRAIN" "$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
    chmod 755 "$TMP/unreadable-pres"
    [ "$rc" = 0 ] && [ "$err" = "session-context: SYG_AGY_PRESENCE_DIR is unreadable; agy sessions are missing" ] \
        && [ "$(jq -c 'map(.sessionId)' "$TMP/out.json")" = '["s-small"]' ] \
        && ok "unreadable presence_dir warns on stderr, keeps Claude rows, exits 0" || bad "unreadable pres: rc $rc, err '$err', out $(cat "$TMP/out.json")"

    mkdir -p "$TMP/unreadable-brain"
    chmod 000 "$TMP/unreadable-brain"
    err=$(SYG_AGY_PRESENCE_DIR="$AGY_PRES" SYG_AGY_BRAIN_DIR="$TMP/unreadable-brain" SYG_AGY_SUMMARIES_DB="$AGY_DB" "$BIN/session-context" --json 2>&1 >"$TMP/out.json"); rc=$?
    chmod 755 "$TMP/unreadable-brain"
    [ "$rc" = 0 ] && [ "$err" = "session-context: SYG_AGY_BRAIN_DIR is unreadable; agy token counts are 0" ] \
        && jq -e '(.[] | select(.sessionId == "agy-root-hi")) | .tokens == 0' "$TMP/out.json" >/dev/null \
        && ok "unreadable brain_dir warns on stderr, keeps agy rows with 0 tokens, exits 0" || bad "unreadable brain: rc $rc, err '$err', out $(cat "$TMP/out.json")"
fi

# WAL-only summaries_db (non-empty -wal, no -shm): opened read-only without creating -shm beside original
WAL_DIR="$TMP/wal-only"
mkdir -p "$WAL_DIR/presence" "$WAL_DIR/brain/agy-wal/.system_generated/logs"
printf '{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":1000,"cache_read_tokens":20000,"status":"DONE"}\n' \
    > "$WAL_DIR/brain/agy-wal/.system_generated/logs/transcript.jsonl"
python3 -I -B - "$WAL_DIR/conversation_summaries.db" <<'PY'
import json, os, shutil, sqlite3, sys
db = sys.argv[1]
con = sqlite3.connect(db)
con.execute("PRAGMA journal_mode=WAL")
con.execute("PRAGMA wal_autocheckpoint=0")
con.execute("""CREATE TABLE conversation_summaries (
    conversation_id TEXT PRIMARY KEY,
    workspace_uris TEXT,
    status TEXT,
    parent_conversation_id TEXT,
    nesting_depth INTEGER,
    killed INTEGER
)""")
con.commit()
con.execute("INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?)",
            ("agy-wal", json.dumps(["file:///nowhere/Projects/wal-proj"]), "CASCADE_RUN_STATUS_IDLE", "", 0, 0))
con.commit()
# Copy db and non-empty -wal while connection is open so -wal holds the uncommitted checkpoint data,
# then replace original without -shm.
shutil.copyfile(db, db + ".snap")
shutil.copyfile(db + "-wal", db + ".snap-wal")
con.close()
os.replace(db + ".snap", db)
os.replace(db + ".snap-wal", db + "-wal")
if os.path.exists(db + "-shm"):
    os.unlink(db + "-shm")
assert os.path.getsize(db + "-wal") > 0
PY
hold_lock "$WAL_DIR/presence/agy-wal.lock"
json=$(SYG_AGY_PRESENCE_DIR="$WAL_DIR/presence" SYG_AGY_BRAIN_DIR="$WAL_DIR/brain" SYG_AGY_SUMMARIES_DB="$WAL_DIR/conversation_summaries.db" "$BIN/session-context" --json 2>"$TMP/wal.err"); rc=$?
[ "$rc" = 0 ] && [ ! -s "$TMP/wal.err" ] && [ ! -e "$WAL_DIR/conversation_summaries.db-shm" ] \
    && jq -e '(.[] | select(.sessionId == "agy-wal")) | (.name == "agy:wal-proj" and .folder == "wal-proj" and .tokens == 21000)' <<< "$json" >/dev/null \
    && ok "WAL-only summaries_db reads WAL rows without creating -shm beside original" || bad "WAL-only db: rc $rc, shm=$(ls -la "$WAL_DIR"), err '$(cat "$TMP/wal.err")', json $json"

# Regression cases: huge int (10**400), U+2028 in JSON string, and shared LOCK_SH ignored
hold_shared_lock() { # hold_shared_lock <lock_file>
    local ready="$TMP/lock-ready.${#LOCK_PIDS[@]}"
    python3 -I -B - "$ready" "$1" <<'PY' &
import fcntl, os, signal, sys, time
ready, path = sys.argv[1], sys.argv[2]
fd = os.open(path, os.O_CREAT | os.O_RDWR, 0o600)
fcntl.flock(fd, fcntl.LOCK_SH)
with open(ready, "w", encoding="utf-8") as fh:
    fh.write("ok\n")
signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
while True:
    time.sleep(60)
PY
    LOCK_PIDS+=("$!")
    local tries=0
    while [ ! -f "$ready" ] && [ "$tries" -lt 100 ]; do
        sleep 0.05
        tries=$((tries + 1))
    done
    [ -f "$ready" ] || bad "fixture: shared lock holder did not become ready for $1"
}

REG_DIR="$TMP/agy-reg"
mkdir -p "$REG_DIR/presence" \
    "$REG_DIR/brain/agy-huge/.system_generated/logs" \
    "$REG_DIR/brain/agy-sib/.system_generated/logs" \
    "$REG_DIR/brain/agy-u2028/.system_generated/logs" \
    "$REG_DIR/brain/agy-shlock/.system_generated/logs"
python3 -I -B - "$REG_DIR/brain" <<'PY'
import json, os, sys
brain = sys.argv[1]
huge = 10 ** 400
with open(os.path.join(brain, "agy-huge/.system_generated/logs/transcript.jsonl"), "w", encoding="utf-8") as fh:
    fh.write('{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":5000,"cache_read_tokens":20000,"status":"DONE"}\n')
    fh.write(f'{{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":{huge},"cache_read_tokens":0,"status":"DONE"}}\n')
with open(os.path.join(brain, "agy-sib/.system_generated/logs/transcript.jsonl"), "w", encoding="utf-8") as fh:
    fh.write('{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":2000,"cache_read_tokens":10000,"status":"DONE"}\n')
with open(os.path.join(brain, "agy-u2028/.system_generated/logs/transcript.jsonl"), "wb") as fh:
    line = json.dumps({
        "type": "PLANNER_RESPONSE",
        "model": "gemini-3-pro",
        "content": "line1\u2028line2",
        "input_tokens": 33000,
        "cache_read_tokens": 7000,
        "status": "DONE",
    }, ensure_ascii=False)
    fh.write((line + "\n").encode("utf-8"))
with open(os.path.join(brain, "agy-shlock/.system_generated/logs/transcript.jsonl"), "w", encoding="utf-8") as fh:
    fh.write('{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":99000,"cache_read_tokens":0,"status":"DONE"}\n')
PY
hold_lock "$REG_DIR/presence/agy-huge.lock"
hold_lock "$REG_DIR/presence/agy-sib.lock"
hold_lock "$REG_DIR/presence/agy-u2028.lock"
hold_shared_lock "$REG_DIR/presence/agy-shlock.lock"

json=$(SYG_AGY_PRESENCE_DIR="$REG_DIR/presence" SYG_AGY_BRAIN_DIR="$REG_DIR/brain" SYG_AGY_SUMMARIES_DB="$TMP/no-reg.db" "$BIN/session-context" --json 2>"$TMP/reg.err"); rc=$?
[ "$rc" = 0 ] && [ ! -s "$TMP/reg.err" ] \
    && jq -e '(.[] | select(.sessionId == "agy-huge")) | .tokens == 25000' <<< "$json" >/dev/null \
    && jq -e '(.[] | select(.sessionId == "agy-sib")) | .tokens == 12000' <<< "$json" >/dev/null \
    && ok "agy huge int (10**400) skipped without crashing or dropping sibling session" || bad "agy huge int: rc $rc, err '$(cat "$TMP/reg.err")', json $json"
jq -e '(.[] | select(.sessionId == "agy-u2028")) | .tokens == 40000' <<< "$json" >/dev/null \
    && ok "agy U+2028 inside JSON string parses cleanly without splitting line" || bad "agy u2028: $json"
jq -e 'all(.[]; .sessionId != "agy-shlock")' <<< "$json" >/dev/null \
    && ok "agy shared LOCK_SH lock is not listed as a live session" || bad "agy shared lock: $json"

# --- TASK-355: agy_discovery unit probes, headless agy filtering, call-ID ask_question, terminal ERROR/CANCELED ---
if [ -f "$REPO/plugins/seyag/lib/agy_discovery.py" ]; then
    BTRFS_DIR="$TMP/agy-btrfs"
    mkdir -p "$BTRFS_DIR/presence"
    hold_lock "$BTRFS_DIR/presence/agy-btrfs.lock"
    hold_shared_lock "$BTRFS_DIR/presence/agy-btrfs-sh.lock"
    : > "$BTRFS_DIR/presence/agy-btrfs-stale.lock"
    printf '1: FLOCK  ADVISORY  WRITE 999999 ff:ff:1 0 EOF\n' > "$BTRFS_DIR/fake-proc-locks"

    out=$(python3 -I -B - "$REPO/plugins/seyag/lib" "$BTRFS_DIR/presence" "$BTRFS_DIR/fake-proc-locks" "$TMP/no-btrfs.db" <<'PY'
import json, sys
lib_dir, pres_dir, proc_locks_path, db_path = sys.argv[1:5]
sys.path.insert(0, lib_dir)
import agy_discovery
sessions = agy_discovery.discover_agy_sessions(pres_dir, db_path, proc_locks_path=proc_locks_path)
print(json.dumps([{"cid": s["cid"], "pid": s["pid"]} for s in sessions]))
PY
    )
    [ "$out" = '[{"cid": "agy-btrfs", "pid": null}]' ] \
        && ok "agy_discovery: /proc/locks mismatch falls back to flock (LOCK_EX kept with pid=None; LOCK_SH/unlocked skipped)" \
        || bad "agy_discovery /proc/locks mismatch fallback: $out"

    err=$(python3 -I -B - "$REPO/plugins/seyag/lib" "$TMP/fake-proc" <<'PY' 2>&1
import os, sys
lib_dir, proc_root = sys.argv[1:3]
sys.path.insert(0, lib_dir)
import agy_discovery

cases = [
    (101, ["agy", "-p", "hi"], (True, True)),
    (102, ["agy", "--print"], (True, True)),
    (103, ["agy", "--prompt=hi"], (True, True)),
    (104, ["agy", "--model", "gemini", "-p"], (True, True)),
    (105, ["agy", "usage"], (True, True)),
    (106, ["agy", "--model", "usage"], (True, False)),
    (107, ["agy", "--", "-p"], (True, False)),
    (108, ["agy"], (True, False)),
    (109, ["python3", "script.py"], (False, False)),
]
for pid, argv, want in cases:
    pdir = os.path.join(proc_root, str(pid))
    os.makedirs(pdir, exist_ok=True)
    with open(os.path.join(pdir, "cmdline"), "wb") as fh:
        fh.write(b"\x00".join(a.encode("utf-8") for a in argv) + b"\x00")
    got = agy_discovery.inspect_proc(pid, proc_root=proc_root)
    if got != want:
        raise AssertionError(f"pid {pid} {argv}: got {got}, want {want}")
PY
    ); rc=$?
    [ "$rc" = 0 ] && ok "agy_discovery: inspect_proc synthetic /proc fixture classifies headless vs interactive agy" \
        || bad "agy_discovery inspect_proc: rc $rc, $err"
else
    bad "agy_discovery.py missing"
fi

# Live headless agy subcommand filtering: exec -a agy python3 -I -B usage vs live_tui.py
AGY_HEAD="$TMP/agy-headless"
mkdir -p "$AGY_HEAD/presence" "$AGY_HEAD/brain/agy-hd-usage/.system_generated/logs" \
    "$AGY_HEAD/brain/agy-hd-tui/.system_generated/logs" "$AGY_HEAD/scripts"
cat > "$AGY_HEAD/scripts/usage" <<'PY'
import fcntl, os, signal, sys, time
ready, path = sys.argv[1], sys.argv[2]
fd = os.open(path, os.O_CREAT | os.O_RDWR, 0o600)
fcntl.flock(fd, fcntl.LOCK_EX)
with open(ready, "w", encoding="utf-8") as fh:
    fh.write("ok\n")
signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
while True:
    time.sleep(60)
PY
cp "$AGY_HEAD/scripts/usage" "$AGY_HEAD/scripts/live_tui.py"
printf '{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":50000,"cache_read_tokens":0,"status":"DONE"}\n' \
    > "$AGY_HEAD/brain/agy-hd-usage/.system_generated/logs/transcript.jsonl"
printf '{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":45000,"cache_read_tokens":0,"status":"DONE"}\n' \
    > "$AGY_HEAD/brain/agy-hd-tui/.system_generated/logs/transcript.jsonl"

hold_agy_named_lock() { # hold_agy_named_lock <script_name> <lock_file>
    local script_name=$1 lock_file=$2
    local ready="$TMP/lock-ready.${#LOCK_PIDS[@]}"
    (cd "$AGY_HEAD/scripts" && exec -a agy python3 -I -B "$script_name" "$ready" "$lock_file") &
    LOCK_PIDS+=("$!")
    local tries=0
    while [ ! -f "$ready" ] && [ "$tries" -lt 100 ]; do
        sleep 0.05
        tries=$((tries + 1))
    done
    [ -f "$ready" ] || bad "fixture: agy-named lock holder did not become ready for $script_name"
}
hold_agy_named_lock usage "$AGY_HEAD/presence/agy-hd-usage.lock"
hold_agy_named_lock live_tui.py "$AGY_HEAD/presence/agy-hd-tui.lock"

json=$(SYG_AGY_PRESENCE_DIR="$AGY_HEAD/presence" SYG_AGY_BRAIN_DIR="$AGY_HEAD/brain" SYG_AGY_SUMMARIES_DB="$TMP/no-hd.db" "$BIN/session-context" --json 2>"$TMP/hd.err"); rc=$?
[ "$rc" = 0 ] && [ ! -s "$TMP/hd.err" ] \
    && jq -e 'all(.[]; .sessionId != "agy-hd-usage") and any(.[]; .sessionId == "agy-hd-tui" and .tokens == 45000)' <<< "$json" >/dev/null \
    && ok "live headless agy usage lock skipped while interactive agy lock kept" \
    || bad "live headless agy filter: rc $rc, err '$(cat "$TMP/hd.err")', json $json"

# has_pending_ask_question call-ID matching & derive_status terminal ERROR/CANCELED with tool_calls
AGY_STATUS="$TMP/agy-status"
mkdir -p "$AGY_STATUS/presence" \
    "$AGY_STATUS/brain/agy-ask-pend/.system_generated/logs" \
    "$AGY_STATUS/brain/agy-ask-ans/.system_generated/logs" \
    "$AGY_STATUS/brain/agy-pr-err/.system_generated/logs" \
    "$AGY_STATUS/brain/agy-pr-can/.system_generated/logs"
cat > "$AGY_STATUS/brain/agy-ask-pend/.system_generated/logs/transcript.jsonl" <<'J'
{"type":"USER_INPUT","content":"go"}
{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":1000,"cache_read_tokens":4000,"tool_calls":[{"id":"c1","name":"ask_question"},{"id":"c2","name":"read_file"}],"status":"DONE"}
{"type":"GENERIC","call_id":"c2","status":"DONE"}
J
cat > "$AGY_STATUS/brain/agy-ask-ans/.system_generated/logs/transcript.jsonl" <<'J'
{"type":"USER_INPUT","content":"go"}
{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":1000,"cache_read_tokens":4000,"tool_calls":[{"id":"c1","name":"ask_question"},{"id":"c2","name":"read_file"}],"status":"DONE"}
{"type":"GENERIC","call_id":"c1","status":"DONE"}
J
cat > "$AGY_STATUS/brain/agy-pr-err/.system_generated/logs/transcript.jsonl" <<'J'
{"type":"USER_INPUT","content":"go"}
{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":1000,"cache_read_tokens":4000,"tool_calls":[{"name":"run_command"}],"status":"ERROR"}
J
cat > "$AGY_STATUS/brain/agy-pr-can/.system_generated/logs/transcript.jsonl" <<'J'
{"type":"USER_INPUT","content":"go"}
{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":1000,"cache_read_tokens":4000,"tool_calls":[{"name":"run_command"}],"status":"CANCELED"}
J
hold_lock "$AGY_STATUS/presence/agy-ask-pend.lock"
hold_lock "$AGY_STATUS/presence/agy-ask-ans.lock"
hold_lock "$AGY_STATUS/presence/agy-pr-err.lock"
hold_lock "$AGY_STATUS/presence/agy-pr-can.lock"

json=$(SYG_AGY_PRESENCE_DIR="$AGY_STATUS/presence" SYG_AGY_BRAIN_DIR="$AGY_STATUS/brain" SYG_AGY_SUMMARIES_DB="$TMP/no-st.db" "$BIN/session-context" --json 2>"$TMP/st.err"); rc=$?
[ "$rc" = 0 ] && [ ! -s "$TMP/st.err" ] \
    && jq -e '(.[] | select(.sessionId == "agy-ask-pend")) | .status == "idle"' <<< "$json" >/dev/null \
    && ok "ask_question call_id c1 still pending after sibling c2 DONE -> idle" \
    || bad "agy-ask-pend: rc $rc, err '$(cat "$TMP/st.err")', json $json"
jq -e '(.[] | select(.sessionId == "agy-ask-ans")) | .status == "busy"' <<< "$json" >/dev/null \
    && ok "ask_question call_id c1 answered while sibling c2 still running -> busy" \
    || bad "agy-ask-ans: $json"
jq -e '(.[] | select(.sessionId == "agy-pr-err")) | .status == "idle"' <<< "$json" >/dev/null \
    && ok "PLANNER_RESPONSE with tool_calls and status ERROR -> idle" \
    || bad "agy-pr-err: $json"
jq -e '(.[] | select(.sessionId == "agy-pr-can")) | .status == "idle"' <<< "$json" >/dev/null \
    && ok "PLANNER_RESPONSE with tool_calls and status CANCELED -> idle" \
    || bad "agy-pr-can: $json"

# GENERIC rows: a row's own id names the step, not the call; call_id and tool_call_id name the call
AGY_ID="$TMP/agy-ids"
for cid in agy-ask-stepid agy-ask-mixed agy-ask-toolid; do
    mkdir -p "$AGY_ID/brain/$cid/.system_generated/logs"
done
mkdir -p "$AGY_ID/presence"
cat > "$AGY_ID/brain/agy-ask-stepid/.system_generated/logs/transcript.jsonl" <<'J'
{"type":"USER_INPUT","content":"go"}
{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":1000,"cache_read_tokens":4000,"tool_calls":[{"id":"c1","name":"ask_question"},{"id":"c2","name":"read_file"}],"status":"DONE"}
{"type":"GENERIC","id":"s1","status":"DONE"}
{"type":"GENERIC","id":"s2","status":"DONE"}
J
cat > "$AGY_ID/brain/agy-ask-mixed/.system_generated/logs/transcript.jsonl" <<'J'
{"type":"USER_INPUT","content":"go"}
{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":1000,"cache_read_tokens":4000,"tool_calls":[{"id":"c1","name":"ask_question"},{"id":"c2","name":"read_file"}],"status":"DONE"}
{"type":"GENERIC","call_id":"c2","status":"DONE"}
{"type":"GENERIC","status":"DONE"}
J
cat > "$AGY_ID/brain/agy-ask-toolid/.system_generated/logs/transcript.jsonl" <<'J'
{"type":"USER_INPUT","content":"go"}
{"type":"PLANNER_RESPONSE","model":"gemini-3-pro","input_tokens":1000,"cache_read_tokens":4000,"tool_calls":[{"call_id":"c1","name":"ask_question"},{"id":"c2","name":"read_file"}],"status":"DONE"}
{"type":"GENERIC","tool_call_id":"c2","status":"DONE"}
J
hold_lock "$AGY_ID/presence/agy-ask-stepid.lock"
hold_lock "$AGY_ID/presence/agy-ask-mixed.lock"
hold_lock "$AGY_ID/presence/agy-ask-toolid.lock"
idj=$(SYG_AGY_PRESENCE_DIR="$AGY_ID/presence" SYG_AGY_BRAIN_DIR="$AGY_ID/brain" SYG_AGY_SUMMARIES_DB="$TMP/no-ids.db" "$BIN/session-context" --json 2>"$TMP/ids.err"); rc=$?
[ "$rc" = 0 ] && jq -e '(.[] | select(.sessionId == "agy-ask-stepid")) | .status == "busy"' <<< "$idj" >/dev/null \
    && ok "a GENERIC row's own id is not a call id: an answered ask_question -> busy" \
    || bad "agy-ask-stepid: rc $rc, err '$(cat "$TMP/ids.err")', json $idj"
[ "$rc" = 0 ] && jq -e '(.[] | select(.sessionId == "agy-ask-mixed")) | .status == "busy"' <<< "$idj" >/dev/null \
    && ok "mixed GENERIC rows with and without call ids fall back to the count -> busy" \
    || bad "agy-ask-mixed: rc $rc, json $idj"
[ "$rc" = 0 ] && jq -e '(.[] | select(.sessionId == "agy-ask-toolid")) | .status == "idle"' <<< "$idj" >/dev/null \
    && ok "ask_question by call_id with a sibling's tool_call_id DONE -> idle" \
    || bad "agy-ask-toolid: rc $rc, json $idj"

# agy_discovery: a summary row that raises is skipped; the other session stays listed
# How deep is too deep for json.loads follows the stack size, so pin it: with 16 MB the same text parses.
AGY_DEEP="$TMP/agy-deep"
mkdir -p "$AGY_DEEP/presence" "$AGY_DEEP/brain/agy-deep-bad/.system_generated/logs" "$AGY_DEEP/brain/agy-deep-ok/.system_generated/logs"
printf '{"type":"USER_INPUT","content":"go"}\n' > "$AGY_DEEP/brain/agy-deep-bad/.system_generated/logs/transcript.jsonl"
printf '{"type":"USER_INPUT","content":"go"}\n' > "$AGY_DEEP/brain/agy-deep-ok/.system_generated/logs/transcript.jsonl"
python3 -I -B - "$AGY_DEEP/conversation_summaries.db" <<'PY'
import sqlite3, sys
con = sqlite3.connect(sys.argv[1])
con.execute("""CREATE TABLE conversation_summaries (
    conversation_id TEXT PRIMARY KEY,
    workspace_uris TEXT,
    status TEXT,
    parent_conversation_id TEXT,
    nesting_depth INTEGER,
    killed INTEGER
)""")
con.executemany("INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?)", [
    ("agy-deep-bad", "[" * 200000, "CASCADE_RUN_STATUS_IDLE", "", 0, 0),
    ("agy-deep-ok", '["file:///nowhere/Projects/deep-ok"]', "CASCADE_RUN_STATUS_IDLE", "", 0, 0),
])
con.commit()
PY
hold_lock "$AGY_DEEP/presence/agy-deep-bad.lock"
hold_lock "$AGY_DEEP/presence/agy-deep-ok.lock"
deepj=$( (ulimit -Ss 8192; SYG_AGY_PRESENCE_DIR="$AGY_DEEP/presence" SYG_AGY_BRAIN_DIR="$AGY_DEEP/brain" SYG_AGY_SUMMARIES_DB="$AGY_DEEP/conversation_summaries.db" "$BIN/session-context" --json) 2>"$TMP/deep.err"); rc=$?
# A deep workspace_uris row is not a failure: its session is listed with no folder from the row, beside the good one.
[ "$rc" = 0 ] && jq -e 'any(.[]; .sessionId == "agy-deep-ok") and any(.[]; .sessionId == "agy-deep-bad")' <<< "$deepj" >/dev/null \
    && [ ! -s "$TMP/deep.err" ] \
    && ok "agy_discovery: a deep workspace_uris row lists its session beside the good one, with nothing on stderr" \
    || bad "agy deep: rc $rc, err '$(cat "$TMP/deep.err")', json $deepj"

# The per-session skip keeps its own row: the message shows the exception text with control characters as "_".
SKIP_ERR="$TMP/skip.err"
python3 -I -B - "$BIN/../lib/agy_discovery.py" "$AGY_DEEP/presence" "$AGY_DEEP/conversation_summaries.db" 2>"$SKIP_ERR" <<'PY'
import importlib.machinery
import importlib.util
import os
import sys

path, presence, db = sys.argv[1:4]
sys.path.insert(0, os.path.dirname(path))
loader = importlib.machinery.SourceFileLoader("agy_discovery_mod", path)
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)
real_folder_of = mod.folder_of


def folder_of(cwd, cache=None):
    if "deep-ok" in cwd:
        raise RuntimeError("bad\nline\x1bend")
    return real_folder_of(cwd, cache=cache)


mod.folder_of = folder_of
ids = sorted(s["cid"] for s in mod.discover_agy_sessions(presence, db))
assert "agy-deep-ok" not in ids and "agy-deep-bad" in ids, ids
PY
skip_rc=$?
[ "$skip_rc" = 0 ] && [ "$(wc -l < "$SKIP_ERR")" = 1 ] && grep -qxF 'agy_discovery: skipping session agy-deep-ok: bad_line_end' "$SKIP_ERR" \
    && ok "agy_discovery: a skipped session's message has its control characters replaced" \
    || bad "agy skip message: rc $skip_rc err '$(cat "$SKIP_ERR")'"

# U+0085 and U+2028 count as control characters: in a folder name, or in a skipped session's message, each prints as "_".
scrub_run() { # scrub_run folder|raise
python3 -I -B - "$BIN/../lib/agy_discovery.py" "$AGY_DEEP/presence" "$AGY_DEEP/conversation_summaries.db" "$1" <<'PY'
import importlib.machinery
import importlib.util
import os
import sys

path, presence, db, mode = sys.argv[1:5]
sys.path.insert(0, os.path.dirname(path))
loader = importlib.machinery.SourceFileLoader("agy_discovery_mod", path)
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)


def folder_of(cwd, cache=None):
    if mode == "raise":
        if "deep-ok" in cwd:
            raise RuntimeError("bad\u0085line\u2028end")
        return "x"
    if mode == "bidi":
        return "bad\u061c\u200e\u202ename\u2066x"
    return "f\u0085o\u2028o"


mod.folder_of = folder_of
print(sorted({s["folder"] for s in mod.discover_agy_sessions(presence, db)}))
PY
}
scrub_out=$(scrub_run folder 2>"$TMP/scrub.err"); scrub_rc=$?
[ "$scrub_rc" = 0 ] && [ "$scrub_out" = "['f_o_o']" ] && [ ! -s "$TMP/scrub.err" ] \
    && ok "agy_discovery: U+0085 and U+2028 in a folder name print as _" \
    || bad "agy folder scrub: rc $scrub_rc out '$scrub_out' err '$(cat "$TMP/scrub.err")'"
scrub_run raise >/dev/null 2>"$TMP/scrub.err"; scrub_rc=$?
[ "$scrub_rc" = 0 ] && [ "$(cat "$TMP/scrub.err")" = "agy_discovery: skipping session agy-deep-ok: bad_line_end" ] \
    && ok "agy_discovery: U+0085 and U+2028 in a skipped session's message print as _" \
    || bad "agy exception scrub: rc $scrub_rc err '$(cat "$TMP/scrub.err")'"
scrub_out=$(scrub_run bidi 2>"$TMP/scrub.err"); scrub_rc=$?
[ "$scrub_rc" = 0 ] && [ "$scrub_out" = "['bad___name_x']" ] \
    && ok "agy_discovery: a bidi override, an ALM, an LRM and U+2066 in a folder name print as _" \
    || bad "agy bidi folder scrub: rc $scrub_rc out '$scrub_out' err '$(cat "$TMP/scrub.err")'"

[ $fail = 0 ] && echo "all ok" || echo "FAILURES above"
exit $fail
