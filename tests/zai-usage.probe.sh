#!/bin/bash
# Fixture check for plugins/seyag/bin/zai-usage: the quota-API path (source=api, rounded pcts, the
# "5h: N% (→HH:MM) wk: N%" line), which key reaches z.ai (key file, then a z.ai-routed env, then a
# z.ai-routed settings.json; a key routed elsewhere never), the local-estimate fallback, the state
# format bump that keeps console anchors, --calibrate (and its wait on the sweep lock), --models,
# the transcript scan's model buckets, and the default peak window read in UTC+8.
# Quota fixtures are file:// URLs; the key cases need to see the Authorization header, so they use a
# loopback http.server that logs it.
# Usage: tests/zai-usage.probe.sh   (from anywhere; never touches the real key file, settings, API or ~/.claude)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ZS=${ZAI_SPEND_BIN:-"$REPO/plugins/seyag/bin/zai-usage"} # override: test another build
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }
# shellcheck source=tests/pid-gone.sh
. "$REPO/tests/pid-gone.sh"
# shellcheck source=tests/deep-line-row.sh
. "$REPO/tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }

tmp=$(mktemp -d)
SRV_PID=""
cleanup() { [ -n "$SRV_PID" ] && kill "$SRV_PID" 2>/dev/null; rm -rf "$tmp"; }
trap cleanup EXIT
# Hermetic: drop every ambient var zai-usage reads, so a routed session can run this probe.
# shellcheck disable=SC2046 # word-splitting the variable-name list is the point
unset $(compgen -v | grep -E '^(ANTHROPIC_|CC_ROUTE_|SYG_|ZAI_SPEND_|XDG_)') CLAUDE_PROJECT_DIR
export TZ=UTC NO_PROXY=127.0.0.1,localhost no_proxy=127.0.0.1,localhost
mkdir -p "$tmp/home/.claude" "$tmp/xdg" "$tmp/empty" "$tmp/projects/slugA"
export XDG_CONFIG_HOME="$tmp/xdg" HOME="$tmp/home"
nokeys="$tmp/no-such-keys.env"

# Quota fixture: a 5h entry (number 5), a weekly entry (unit 6), and a non-token limit to skip.
now=$(date +%s)
jq -n --argjson r5 "$(( (now + 3600) * 1000 ))" --argjson rw "$(( (now + 86400) * 1000 ))" '{success: true, data: {limits: [
    {type: "TIME_LIMIT", number: 5, unit: 6, percentage: 99},
    {type: "TOKENS_LIMIT", number: 5, unit: 3, percentage: 42.6, nextResetTime: $r5},
    {type: "TOKENS_LIMIT", number: 1, unit: 6, percentage: 17.4, nextResetTime: $rw}]}}' > "$tmp/quota.json"
QOK="file://$tmp/quota.json"
QDOWN="file://$tmp/no-such-quota.json"

# zs <case dir> [VAR=value ...] -- <args>: one run with its own cache and state under $tmp/<case dir>.
zs() {
    local d=$tmp/$1; shift
    local vars=()
    while [ "$1" != -- ]; do vars+=("$1"); shift; done
    shift
    env HOME="$tmp/home" XDG_CACHE_HOME="$d/cache" XDG_STATE_HOME="$d/state" \
        ZAI_SPEND_PROJECTS="$tmp/empty" CC_ROUTE_KEYS="$nokeys" SEYAG_KEYS_BIN="$tmp/no-keys-bin" "${vars[@]}" "$ZS" "$@"
}
cache() { cat "$tmp/$1/cache/claude-statusline/zai-usage.json" 2>/dev/null; }
state() { cat "$tmp/$1/state/zai-spend/state.json" 2>/dev/null; }
settings() { # settings <base url> <token>
    jq -n --arg u "$1" --arg t "$2" '{env: {ANTHROPIC_BASE_URL: $u, ANTHROPIC_AUTH_TOKEN: $t}}' > "$tmp/home/.claude/settings.json"
}
printf 'ZAI_AUTH_TOKEN="fixture-keyfile"\n' > "$tmp/keys.env"

# 1. API path: source=api, rounded pcts (42.6 -> 43, 17.4 -> 17), TIME_LIMIT ignored; --line shape.
zs c1 ZAI_SPEND_QUOTA_URL="$QOK" CC_ROUTE_KEYS="$tmp/keys.env" -- --sweep; rc=$?
j=$(cache c1)
[ $rc = 0 ] && jq -e '.source == "api" and .five_hour_pct == 43 and .week_pct == 17 and .five_hour_reset_at > 0 and .week_reset_at > 0' <<< "$j" >/dev/null \
    && ok "api: --sweep caches source=api with rounded pcts" || bad "api cache (rc $rc): $j"
out=$(zs c1 ZAI_SPEND_QUOTA_URL="$QOK" CC_ROUTE_KEYS="$tmp/keys.env" -- --json)
jq -e '.source == "api" and .five_hour_pct == 43 and .week_pct == 17' <<< "$out" >/dev/null \
    && ok "api: --json prints the cache" || bad "api --json: $out"
# TASK-408: write_json's mkstemp residue (prefix .zai-usage., suffix .tmp) never
# survives a completed refresh — the cache dir holds only the cache itself.
cachedir=$tmp/c1/cache/claude-statusline
residue=$(find "$cachedir" -maxdepth 1 \( -name 'tmp*' -o -name '.zai-usage.*' \))
[ -z "$residue" ] && [ -d "$cachedir" ] \
  && ok "--json: cache dir holds no mkstemp residue" \
  || bad "--json: cache dir missing or left tmp residue: $residue"
out=$(zs c1 ZAI_SPEND_QUOTA_URL="$QOK" CC_ROUTE_KEYS="$tmp/keys.env" -- --line)
grep -qE '^5h: 43% \(→[0-9]{2}:[0-9]{2}\) wk: 17% \(→[A-Z][a-z]{2} [0-9]{2}:[0-9]{2}\)$' <<< "$out" \
    && ok "api: --line prints '5h: N% (→HH:MM) wk: N% (→Ddd HH:MM)'" || bad "api --line: $out"
# The old name stays a committed alias (callers outside this repo run zai-spend by PATH name).
alias_bin="$REPO/plugins/seyag/bin/zai-spend"
alias_out=$(env HOME="$tmp/home" XDG_CACHE_HOME="$tmp/c1/cache" XDG_STATE_HOME="$tmp/c1/state" \
    ZAI_SPEND_PROJECTS="$tmp/empty" CC_ROUTE_KEYS="$tmp/keys.env" ZAI_SPEND_QUOTA_URL="$QOK" "$alias_bin" --line)
[ -L "$alias_bin" ] && [ "$(readlink "$alias_bin")" = zai-usage ] && [ "$alias_out" = "$out" ] \
    && ok "alias: bin/zai-spend is a relative symlink to zai-usage and prints the same --line" \
    || bad "alias: $(readlink "$alias_bin" 2>&1) -> $alias_out"

# 2. Key precedence, observed at a loopback server that logs each request's Authorization header.
cat > "$tmp/srv.py" <<'PY'
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
log, body, portfile = sys.argv[1:4]
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        with open(log, "a") as f:
            f.write(f"{self.path}\t{self.headers.get('Authorization', '-')}\n")
        data = open(body, "rb").read()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def log_message(self, *a):
        pass
s = HTTPServer(("127.0.0.1", 0), H)
with open(portfile + ".tmp", "w") as f:
    f.write(str(s.server_port))
import os
os.rename(portfile + ".tmp", portfile)
s.serve_forever()
PY
python3 -I "$tmp/srv.py" "$tmp/req.log" "$tmp/quota.json" "$tmp/port" &
SRV_PID=$!
for _ in $(seq 1 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
[ -s "$tmp/port" ] || { echo "zai-usage.probe: mock server did not start"; exit 2; }
QSRV="http://127.0.0.1:$(cat "$tmp/port")/quota"
ZENV=(ANTHROPIC_BASE_URL=https://api.z.ai/api/anthropic ANTHROPIC_AUTH_TOKEN=fixture-env)
# key_case <name> <want: token | none> [VAR=value ...]: a fresh case dir, then which token arrived.
key_case() {
    local name=$1 want=$2 got src d; shift 2
    d="k$((++kn))"
    : > "$tmp/req.log"
    zs "$d" ZAI_SPEND_QUOTA_URL="$QSRV" "$@" -- --sweep
    got=$(cut -f2 "$tmp/req.log" | sort -u | tr '\n' ' ')
    src=$(cache "$d" | jq -r '.source // empty')
    if [ "$want" = none ]; then
        [ ! -s "$tmp/req.log" ] && [ "$src" = local ] && ok "key: $name -> nothing sent, local fallback" \
            || bad "key: $name: want no request, got '$got' (source '$src')"
    else
        [ "$got" = "Bearer $want " ] && [ "$src" = api ] && ok "key: $name -> $want" \
            || bad "key: $name: want 'Bearer $want', got '$got' (source '$src')"
    fi
}
kn=0
settings https://api.z.ai/api/anthropic fixture-settings
key_case "key file beats a z.ai env and z.ai settings" fixture-keyfile CC_ROUTE_KEYS="$tmp/keys.env" "${ZENV[@]}"
printf 'ZAI_AUTH_TOKEN=PASTE-your-key-here\n' > "$tmp/placeholder.env"
key_case "the template's PASTE- placeholder is skipped" fixture-env CC_ROUTE_KEYS="$tmp/placeholder.env" "${ZENV[@]}"
# The keys store: a stub that answers `get ZAI_AUTH_TOKEN`, and one that fails like a stalled TPM.
printf '#!/bin/sh\n[ "$1 $2" = "get ZAI_AUTH_TOKEN" ] && echo fixture-store && exit 0\nexit 1\n' > "$tmp/keys-ok"
printf '#!/bin/sh\necho "keys: store failed to decrypt" >&2\nexit 1\n' > "$tmp/keys-fail"
chmod +x "$tmp/keys-ok" "$tmp/keys-fail"
key_case "key file beats the keys store" fixture-keyfile CC_ROUTE_KEYS="$tmp/keys.env" SEYAG_KEYS_BIN="$tmp/keys-ok" "${ZENV[@]}"
key_case "no key file: the keys store beats a z.ai env" fixture-store SEYAG_KEYS_BIN="$tmp/keys-ok" "${ZENV[@]}"
key_case "no key file, no env: the keys store beats z.ai settings" fixture-store SEYAG_KEYS_BIN="$tmp/keys-ok"
key_case "a failing keys store falls through to the z.ai env" fixture-env SEYAG_KEYS_BIN="$tmp/keys-fail" "${ZENV[@]}"
printf '#!/bin/sh\nexit 0\n' > "$tmp/keys-empty"
printf '#!/bin/sh\nsleep 5\necho fixture-late\n' > "$tmp/keys-slow"
printf '#!/bin/sh\n[ -n "$SYG_KEYS_LOCK_WAIT_S" ] && [ -n "$SYG_KEYS_TIMEOUT_S" ] && echo fixture-budgeted && exit 0\nexit 1\n' > "$tmp/keys-budget"
printf '#!/bin/sh\ntouch "%s/keys-called"\necho fixture-store\n' "$tmp" > "$tmp/keys-mark"
# Gated keys stores for the --bg rows (2a): each blocks until its release file exists (give up after 60 s),
# then records that it finished, so a row can tell a call that returned while the store was still blocked.
for g in bg bg2; do
    printf '#!/bin/sh\nw=0\nwhile [ ! -e "%s/release-%s" ] && [ "$w" -lt 600 ]; do sleep 0.1; w=$((w + 1)); done\ntouch "%s/keys-gate-%s.done"\necho fixture-late\n' \
        "$tmp" "$g" "$tmp" "$g" > "$tmp/keys-gate-$g"
done
chmod +x "$tmp/keys-empty" "$tmp/keys-slow" "$tmp/keys-budget" "$tmp/keys-mark" "$tmp/keys-gate-bg" "$tmp/keys-gate-bg2"
key_case "a keys store answering exit 0 with nothing falls through" fixture-env SEYAG_KEYS_BIN="$tmp/keys-empty" "${ZENV[@]}"
key_case "a stalled keys store is killed and falls through" fixture-env SEYAG_KEYS_BIN="$tmp/keys-slow" ZAI_USAGE_KEYS_KILL_S=1 "${ZENV[@]}"
# A stalled keys whose own child (systemd-creds stand-in) outlives it: the kill must take the group.
printf '#!/bin/sh\nsleep 30 &\necho $! > "%s/grandchild.pid"\nwait\n' "$tmp" > "$tmp/keys-grandchild"
printf '#!/bin/sh\nprintf "\\377\\376"\n' > "$tmp/keys-binary"
chmod +x "$tmp/keys-grandchild" "$tmp/keys-binary"
key_case "a stalled keys store's grandchild is killed with it" fixture-env SEYAG_KEYS_BIN="$tmp/keys-grandchild" ZAI_USAGE_KEYS_KILL_S=1 "${ZENV[@]}"
gc=$(cat "$tmp/grandchild.pid" 2>/dev/null)
pid_gone "$gc" && ok "key: no grandchild left running after the kill" \
    || { bad "key: grandchild ${gc:-?} still running"; [ -n "$gc" ] && kill "$gc" 2>/dev/null; }
# A descendant that escaped the group (its own session) and keeps the stdout pipe open: the kill
# can't reach it, and zai-usage must not wait on the pipe (a bare communicate() would hang ~60 s).
printf '#!/bin/sh\nsetsid sh -c '"'"'echo $$ > "%s/escaped.pid"; exec sleep 60'"'"' &\nwhile [ ! -s "%s/escaped.pid" ]; do sleep 0.05; done\nsleep 60\n' "$tmp" "$tmp" > "$tmp/keys-escaped"
chmod +x "$tmp/keys-escaped"
t0=$(date +%s%N)
key_case "a grandchild escaping the kill and holding stdout does not hang the lookup" fixture-env \
    SEYAG_KEYS_BIN="$tmp/keys-escaped" ZAI_USAGE_KEYS_KILL_S=1 "${ZENV[@]}"
ms=$(( ($(date +%s%N) - t0) / 1000000 ))
esc=$(cat "$tmp/escaped.pid" 2>/dev/null)
[ -n "$esc" ] && kill -0 "$esc" 2>/dev/null && escaped_alive=1 || escaped_alive=0
[ "$escaped_alive" = 1 ] && [ "$ms" -lt 30000 ] \
    && ok "key: an escaped stdout-holder was alive yet zai-usage finished in ${ms} ms" \
    || bad "key: escaped holder ${esc:-?} alive=$escaped_alive, took ${ms} ms (want alive and under 30000)"
[ -n "$esc" ] && kill "$esc" 2>/dev/null
key_case "a non-UTF-8 keys answer falls through" fixture-env SEYAG_KEYS_BIN="$tmp/keys-binary" "${ZENV[@]}"
key_case "keys gets its own lock-wait and decrypt budgets" fixture-budgeted SEYAG_KEYS_BIN="$tmp/keys-budget"
key_case "a malformed ZAI_USAGE_KEYS_KILL_S keeps the default" fixture-store SEYAG_KEYS_BIN="$tmp/keys-ok" ZAI_USAGE_KEYS_KILL_S=abc
key_case "a nan ZAI_USAGE_KEYS_KILL_S keeps the default" fixture-store SEYAG_KEYS_BIN="$tmp/keys-ok" ZAI_USAGE_KEYS_KILL_S=nan
# keys get prefers an ambient ZAI_AUTH_TOKEN over its store; zai-usage passes its env through, by design.
printf '#!/bin/sh\n[ -n "$ZAI_AUTH_TOKEN" ] && echo "$ZAI_AUTH_TOKEN" && exit 0\necho fixture-store\n' > "$tmp/keys-envpref"
chmod +x "$tmp/keys-envpref"
key_case "an ambient ZAI_AUTH_TOKEN reaches keys get and wins there" fixture-ambient SEYAG_KEYS_BIN="$tmp/keys-envpref" ZAI_AUTH_TOKEN=fixture-ambient
key_case "the PASTE- placeholder key file falls through to the store" fixture-store CC_ROUTE_KEYS="$tmp/placeholder.env" SEYAG_KEYS_BIN="$tmp/keys-ok"
rm -f "$tmp/keys-called"
key_case "key file present: the store is not asked" fixture-keyfile CC_ROUTE_KEYS="$tmp/keys.env" SEYAG_KEYS_BIN="$tmp/keys-mark"
[ ! -e "$tmp/keys-called" ] && ok "key: the key file path never runs keys" || bad "key: keys ran although the key file answered"
# Default resolution: with SEYAG_KEYS_BIN unset, zai-usage runs the `keys` beside its real path,
# also when called through a symlink.
mkdir -p "$tmp/plug/bin" "$tmp/link"; cp -R "$REPO/plugins/seyag/lib" "$tmp/plug/lib" # the plugin layout: bin/ beside lib/
cp "$ZS" "$tmp/plug/bin/zai-usage"; cp "$tmp/keys-ok" "$tmp/plug/bin/keys"; ln -s "$tmp/plug/bin/zai-usage" "$tmp/link/zai-usage"
: > "$tmp/req.log"
env HOME="$tmp/home" XDG_CACHE_HOME="$tmp/kd/cache" XDG_STATE_HOME="$tmp/kd/state" ZAI_SPEND_PROJECTS="$tmp/empty" \
    CC_ROUTE_KEYS="$nokeys" SEYAG_KEYS_BIN="" "ZAI_SPEND_QUOTA_URL=$QSRV" "$tmp/link/zai-usage" --sweep
[ "$(cut -f2 "$tmp/req.log" | sort -u)" = "Bearer fixture-store" ] && ok "key: default keys path resolves beside the real script through a symlink" \
    || bad "key: default keys resolution sent '$(cut -f2 "$tmp/req.log" | sort -u)'"
key_case "no key file: a z.ai-routed env beats settings" fixture-env "${ZENV[@]}"
key_case "no key file, no env: z.ai settings" fixture-settings
key_case "an env token routed to openrouter.ai is not sent; z.ai settings' is" fixture-settings \
    ANTHROPIC_BASE_URL=https://openrouter.ai/api ANTHROPIC_AUTH_TOKEN=fixture-or
settings https://openrouter.ai/api fixture-or-settings
key_case "openrouter.ai env and openrouter.ai settings" none \
    ANTHROPIC_BASE_URL=https://openrouter.ai/api ANTHROPIC_AUTH_TOKEN=fixture-or
key_case "a lookalike z.ai.evil.invalid env" none \
    ANTHROPIC_BASE_URL=https://z.ai.evil.invalid/api ANTHROPIC_AUTH_TOKEN=fixture-or
grep -q 'fixture-or' "$tmp/req.log" && bad "key: an openrouter token reached the server" || ok "key: no openrouter token in the last request log"
echo '{}' > "$tmp/home/.claude/settings.json"
key_case "anthropic-direct (no route env, empty settings): the keys store still answers" fixture-store SEYAG_KEYS_BIN="$tmp/keys-ok"
kill "$SRV_PID" 2>/dev/null; wait "$SRV_PID" 2>/dev/null; SRV_PID=""
echo '{}' > "$tmp/home/.claude/settings.json"

# 2a. --json --bg never waits on the key lookup: with a stale cache and a slow keys store it prints
# the cache at once and refreshes detached; plain --json refreshes in the foreground (the gate and
# --all want fresh numbers), which pins that the --bg speed is caused by --bg.
seed_stale() { # seed_stale <case dir>: an api-source cache aged ten minutes
    mkdir -p "$tmp/$1/cache/claude-statusline"
    echo '{"as_of": 1, "source": "api", "five_hour_pct": 77, "week_pct": 8, "five_hour_reset_at": 1, "week_reset_at": 1}' \
        > "$tmp/$1/cache/claude-statusline/zai-usage.json"
    touch -d '10 minutes ago' "$tmp/$1/cache/claude-statusline/zai-usage.json"
}
seed_stale bg
t0=$(date +%s%N)
out=$(zs bg ZAI_SPEND_QUOTA_URL="$QOK" SEYAG_KEYS_BIN="$tmp/keys-gate-bg" -- --json --bg); rc=$?
ms=$(( ($(date +%s%N) - t0) / 1000000 ))
# The proof: the answer came while the keys store was still blocked (no release file, store not yet finished).
[ $rc = 0 ] && [ ! -e "$tmp/release-bg" ] && [ ! -e "$tmp/keys-gate-bg.done" ] && jq -e '.five_hour_pct == 77' <<< "$out" >/dev/null \
    && ok "--json --bg: a stale cache prints while the keys store is still blocked (${ms} ms)" \
    || bad "--json --bg (rc $rc, ${ms} ms): $out"
# Release the store, then reap the detached sweep (it finishes the keys call, then writes the cache) before $tmp goes.
touch "$tmp/release-bg"
for _ in $(seq 1 100); do [ "$(cache bg | jq -r '.five_hour_pct')" = 43 ] && break; sleep 0.1; done
flock -w 5 "$tmp/bg/state/zai-spend/.sweep.lock" true
[ "$(cache bg | jq -r '.five_hour_pct')" = 43 ] && ok "--json --bg: the detached sweep refreshed the cache after printing" \
    || bad "--json --bg: the detached sweep never refreshed: $(cache bg)"
seed_stale bg2
t0=$(date +%s%N)
out=$(zs bg2 ZAI_SPEND_QUOTA_URL="$QOK" SEYAG_KEYS_BIN="$tmp/keys-gate-bg2" -- --bg --json); rc=$?
ms=$(( ($(date +%s%N) - t0) / 1000000 ))
[ $rc = 0 ] && [ ! -e "$tmp/release-bg2" ] && [ ! -e "$tmp/keys-gate-bg2.done" ] && jq -e '.five_hour_pct == 77' <<< "$out" >/dev/null \
    && ok "--bg --json: the flag works in either order, printed while the keys store was still blocked (${ms} ms)" \
    || bad "--bg --json (rc $rc, ${ms} ms): $out"
touch "$tmp/release-bg2"
for _ in $(seq 1 100); do [ "$(cache bg2 | jq -r '.five_hour_pct')" = 43 ] && break; sleep 0.1; done
flock -w 5 "$tmp/bg2/state/zai-spend/.sweep.lock" true
seed_stale fg
t0=$(date +%s%N)
out=$(zs fg ZAI_SPEND_QUOTA_URL="$QOK" SEYAG_KEYS_BIN="$tmp/keys-slow" ZAI_USAGE_KEYS_KILL_S=2 -- --json); rc=$?
ms=$(( ($(date +%s%N) - t0) / 1000000 ))
[ $rc = 0 ] && [ "$ms" -ge 1500 ] \
    && ok "--json (no --bg): a stale cache refreshes in the foreground (${ms} ms)" \
    || bad "--json foreground (rc $rc, ${ms} ms): $out"

# 2a2. --line and --json --bg print the state from before the refresh, however fast the refresh is:
# the tool is loaded as a module and refresh_detached replaced by one that writes a new cache at once.
out=$(env HOME="$tmp/home" XDG_CACHE_HOME="$tmp/order/cache" XDG_STATE_HOME="$tmp/order/state" \
    python3 -I -B - "$ZS" <<'PY' 2>&1
import contextlib, io, json, os, sys, time
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader

loader = SourceFileLoader("zai_usage", sys.argv[1])
z = module_from_spec(spec_from_loader("zai_usage", loader))
loader.exec_module(z)
calls = []


def cache(pct):
    z.write_json(z.CACHE, {"as_of": int(time.time()), "source": "api", "five_hour_pct": pct, "week_pct": pct,
                           "five_hour_reset_at": 1, "week_reset_at": 1})


def refresh():
    calls.append(1)
    cache(11)


def run(*args):
    del calls[:]
    sys.argv = ["zai-usage", *args]
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        rc = z.main()
    return {"rc": rc, "out": out.getvalue().strip(), "refreshes": len(calls)}


z.refresh_detached = refresh
line = run("--line")  # empty cache
cache(77)
os.utime(z.CACHE, (time.time() - 600,) * 2)
print(json.dumps({"line": line, "bg": run("--json", "--bg")}))
PY
)
jq -e '.line == {rc: 0, out: "…", refreshes: 1}
       and .bg.rc == 0 and (.bg.out | fromjson | .five_hour_pct) == 77 and .bg.refreshes == 1' <<< "$out" >/dev/null 2>&1 \
    && ok "--line, --json --bg: print the state from before the refresh, which runs once" \
    || bad "refresh order: $out"

# 2b. --models: per-model lines and the total line, from the same loopback server on a models body.
jq -n '{success: true, data: {modelSummaryList: [{modelName: "glm-5.3", totalTokens: 12345678},
        {modelName: "glm-5.3-flash", totalTokens: 3400000}],
        totalUsage: {totalTokensUsage: 15745678, totalModelCallCount: 42}}}' > "$tmp/models.json"
python3 -I "$tmp/srv.py" "$tmp/req.log" "$tmp/models.json" "$tmp/mport" &
SRV_PID=$!
for _ in $(seq 1 50); do [ -s "$tmp/mport" ] && break; sleep 0.1; done
[ -s "$tmp/mport" ] || { echo "zai-usage.probe: models mock server did not start"; exit 2; }
out=$(zs cm ZAI_SPEND_MODELS_URL="http://127.0.0.1:$(cat "$tmp/mport")/models" CC_ROUTE_KEYS="$tmp/keys.env" -- --models); rc=$?
want=$'glm-5.3: 12M tok\nglm-5.3-flash: 3M tok\ntotal: 16M tok, 42 calls (7d, bucket tz UTC+8)'
[ $rc = 0 ] && [ "$out" = "$want" ] && ok "--models: 'name: NM tok' per model, then the total line" || bad "--models (rc $rc): $out"
kill "$SRV_PID" 2>/dev/null; wait "$SRV_PID" 2>/dev/null; SRV_PID=""

# 3. Local fallback: quota URL unreachable, no transcripts, no state -> source=local, "local est", exit 0.
out=$(zs c3 ZAI_SPEND_QUOTA_URL="$QDOWN" CC_ROUTE_KEYS="$tmp/keys.env" -- 2>&1); rc=$?
j=$(cache c3)
[ $rc = 0 ] && jq -e '.source == "local" and .week_inv == 0 and .files == 0' <<< "$j" >/dev/null \
    && ok "local: unreachable API on an empty dir caches source=local" || bad "local cache (rc $rc): $j"
[ $rc = 0 ] && grep -q '· local est$' <<< "$out" && ! grep -qi 'traceback' <<< "$out" \
    && ok "local: line tagged 'local est', exit 0" || bad "local line (rc $rc): $out"

# 4. State format bump: an older state with a calW anchor and a stale cache -> v5, calW kept, old files gone.
mkdir -p "$tmp/c4/state/zai-spend" "$tmp/c4/cache/claude-statusline"
jq -n '{v: 3, files: {"/gone/old.jsonl": {offset: 9, glm: true, hours: {"1": {"i": 1}}}},
        calW: {pct: 40, at: 123, winv: 50.0}}' > "$tmp/c4/state/zai-spend/state.json"
echo '{"as_of": 1, "source": "local", "stale_marker": 1}' > "$tmp/c4/cache/claude-statusline/zai-usage.json"
zs c4 ZAI_SPEND_QUOTA_URL="$QDOWN" -- --sweep; rc=$?
jq -e '.v == 5 and .calW.pct == 40 and .calW.winv == 50 and (.files | has("/gone/old.jsonl") | not)' <<< "$(state c4)" >/dev/null \
    && ok "state: v3 -> v5, calW anchor kept, old file entries dropped" || bad "state bump (rc $rc): $(state c4)"
jq -e '(has("stale_marker") | not) and .source == "local" and (has("week_pct") | not) and (.anchors | has("calW") | not) and .stale_anchors == ["calW"]' <<< "$(cache c4)" >/dev/null \
    && ok "state: stale cache rebuilt, the anchor with no weights gives no week_pct and is listed in stale_anchors" || bad "state bump cache: $(cache c4)"
line4=$(zs c4 ZAI_SPEND_QUOTA_URL="$QDOWN" -- --line 2>&1)
[[ "$line4" == *"· local est · weights changed since --calibrate: recalibrate" ]] \
    && ok "state: the local-estimate line ends with the recalibrate hint" || bad "stale anchor --line hint: $line4"
# 4a. The same fresh cache with a stale anchor: an api-source line names no recalibrate (its line has
#    no local estimate to qualify); the local-source cache with the same fields does (positive control).
rst=$(( $(date +%s) + 3600 ))
for src in api local; do
  mkdir -p "$tmp/c8-$src/cache/claude-statusline"
  printf '{"as_of": %s, "source": "%s", "five_hour_pct": 77, "week_pct": 8, "five_hour_reset_at": %s, "week_reset_at": %s, "stale_anchors": ["calW"]}\n' \
    "$(date +%s)" "$src" "$rst" "$rst" > "$tmp/c8-$src/cache/claude-statusline/zai-usage.json"
done
line8a=$(zs c8-api ZAI_SPEND_QUOTA_URL="$QDOWN" -- --line 2>&1); rc8a=$?
line8l=$(zs c8-local ZAI_SPEND_QUOTA_URL="$QDOWN" -- --line 2>&1); rc8l=$?
if [ "$rc8a" = 0 ] && [[ "$line8a" != *recalibrate* ]] && [ "$rc8l" = 0 ] && [[ "$line8l" == *"weights changed since --calibrate: recalibrate" ]]; then
  ok "stale anchor: an api-source --line has no recalibrate hint; the local form has it"
else bad "stale anchor api/local: rc=$rc8a/$rc8l api='$line8a' local='$line8l'"; fi
mkdir -p "$tmp/c4b/state/zai-spend"
jq -n '{v: 4, files: {"/gone/old.jsonl": {offset: 9, glm: true, hours: {"1": {"i5": 1}}}},
        calW: {pct: 40, at: 123, winv: 50.0}}' > "$tmp/c4b/state/zai-spend/state.json"
zs c4b ZAI_SPEND_QUOTA_URL="$QDOWN" -- --sweep; rc=$?
jq -e '.v == 5 and .calW.pct == 40 and .calW.winv == 50 and (.files | has("/gone/old.jsonl") | not)' <<< "$(state c4b)" >/dev/null \
    && ok "state: v4 -> v5, calW anchor kept, old file entries dropped" || bad "state bump from v4 (rc $rc): $(state c4b)"
# 4w. An anchor whose weights match the current table still yields week_pct after the format bump.
mkdir -p "$tmp/c4w/state/zai-spend"
jq -n '{v: 4, files: {}, calW: {pct: 40, at: 123, winv: 50.0, weights: {main: [1.0, 3.0], glm54: [0.67, 2.0], flash: [0.4, 1.2]}}}' > "$tmp/c4w/state/zai-spend/state.json"
zs c4w ZAI_SPEND_QUOTA_URL="$QDOWN" -- --sweep; rc=$?
jq -e '.v == 5 and .calW.pct == 40' <<< "$(state c4w)" >/dev/null \
    && jq -e '(.week_pct | type) == "number" and .anchors.calW.pct == 40 and (has("stale_anchors") | not)' <<< "$(cache c4w)" >/dev/null \
    && ok "state: an anchor with the current weights survives the bump and still yields week_pct" \
    || bad "state bump with current weights (rc $rc): state=[$(state c4w)] cache=[$(cache c4w)]"

# Transcript fixture (cases 5 and 6): an hour ago, so inside both windows. glm-5.3 twice (thinking
# above output once: added; below once: not), glm-5.3-flash once (thinking added), a Claude reply
# (ignored), one string prompt after the first glm reply.
ts=$(date -u -d "@$((now - 3600))" +%Y-%m-%dT%H:%M:%S.000Z)
{
    jq -cn --arg t "$ts" '{type: "user", timestamp: $t, message: {content: "before any glm reply"}}'
    jq -cn --arg t "$ts" '{type: "assistant", timestamp: $t, message: {model: "glm-5.3",
        usage: {input_tokens: 100, output_tokens: 50, output_tokens_details: {thinking_tokens: 200}}}}'
    jq -cn --arg t "$ts" '{type: "user", timestamp: $t, message: {content: "a prompt"}}'
    jq -cn --arg t "$ts" '{type: "user", timestamp: $t, message: {content: [{type: "tool_result"}]}}'
    jq -cn --arg t "$ts" '{type: "assistant", timestamp: $t, message: {model: "glm-5.3-flash",
        usage: {input_tokens: 10, output_tokens: 5, output_tokens_details: {thinking_tokens: 20}}}}'
    jq -cn --arg t "$ts" '{type: "assistant", timestamp: $t, message: {model: "glm-5.3",
        usage: {input_tokens: 100, output_tokens: 50, output_tokens_details: {thinking_tokens: 10}}}}'
    jq -cn --arg t "$ts" '{type: "assistant", timestamp: $t, message: {model: "claude-opus-5-5",
        usage: {input_tokens: 999, output_tokens: 999}}}'
} > "$tmp/projects/slugA/sess.jsonl"
TR=(ZAI_SPEND_PROJECTS="$tmp/projects" ZAI_SPEND_QUOTA_URL="$QDOWN")

# 6. Model buckets: glm-5.3 -> main (i5/t5), glm-5.3-flash -> flash (if/tf); weights off-peak and peak.
zs c6 "${TR[@]}" ZAI_SPEND_PEAK_UTC=0-0 -- --sweep
jq -e '[.files[].hours[]] | (map(.i5) | add) == 2 and (map(.if) | add) == 1 and (map(.t5) | add) == 500
       and (map(.tf) | add) == 35 and (map(.p) | add) == 1' <<< "$(state c6)" >/dev/null \
    && ok "scan: glm-5.3 x2 (500 tok) main, glm-5.3-flash x1 (35 tok) flash, 1 prompt, Claude skipped" \
    || bad "scan buckets: $(state c6 | jq -c '.files')"
jq -e '.five_hour_inv == 3 and .five_hour_winv == 2.4 and .week_winv == 2.4 and .five_hour_prompts == 1' <<< "$(cache c6)" >/dev/null \
    && ok "scan: off-peak weights 1.0/0.4 -> 2.4 winv" || bad "scan off-peak: $(cache c6)"
zs c6 "${TR[@]}" ZAI_SPEND_PEAK_UTC=0-24 -- --sweep
jq -e '.five_hour_winv == 7.2' <<< "$(cache c6)" >/dev/null \
    && ok "scan: peak weights 3.0/1.2 -> 7.2 winv" || bad "scan peak: $(cache c6)"

# 6a. glm-5.4 has its own weights: ten replies (winv is rounded to one decimal), off-peak then peak.
mkdir -p "$tmp/g54-projects/slugG"
for _ in $(seq 1 10); do
    jq -cn --arg t "$ts" '{type: "assistant", timestamp: $t, message: {model: "glm-5.4[1m]", usage: {input_tokens: 1}}}'
done > "$tmp/g54-projects/slugG/s.jsonl"
G54=(ZAI_SPEND_PROJECTS="$tmp/g54-projects" ZAI_SPEND_QUOTA_URL="$QDOWN")
zs g54 "${G54[@]}" ZAI_SPEND_PEAK_UTC=0-0 -- --sweep
g_off=$(cache g54)
zs g54 "${G54[@]}" ZAI_SPEND_PEAK_UTC=0-24 -- --sweep
g_peak=$(cache g54)
jq -e '.week_winv == 6.7 and .week_inv == 10' <<< "$g_off" >/dev/null \
    && jq -e '.week_winv == 20 and .week_inv == 10' <<< "$g_peak" >/dev/null \
    && jq -e '[.files[].hours[]] | (map(.i54) | add) == 10 and (map(.i5) | add) == 0' <<< "$(state g54)" >/dev/null \
    && ok "scan: glm-5.4 weights 0.67/2.0 -> 6.7 and 20 winv" \
    || bad "scan glm-5.4: off=$g_off peak=$g_peak state=$(state g54 | jq -c '.files')"

# 6b. The default window (no override, so the weekday gate is live) is Mon-Fri 14-18 in UTC+8: one
# glm-5.3 reply at the latest past Beijing-weekday 14:30 weighs 3.0; one at Beijing 22:00 (14:00
# UTC, inside 14-18 if read as UTC) weighs 1.0. Assessed on week_winv: the instants can be days old.
read -r pk_on pk_off < <(python3 -I -c '
import time
now = int(time.time())
def last(hh, mm):  # the latest past instant whose UTC+8 wall clock is a weekday hh:mm
    t = (now + 8 * 3600) // 86400 * 86400 + hh * 3600 + mm * 60 - 8 * 3600
    while t > now or time.gmtime(t + 8 * 3600).tm_wday >= 5:
        t -= 86400
    return t
print(last(14, 30), last(22, 0))')
peak_case() { # peak_case <case dir> <epoch> <want week_winv> <name>
    mkdir -p "$tmp/$1-projects/slugP"
    jq -cn --arg t "$(date -u -d "@$2" +%Y-%m-%dT%H:%M:%S.000Z)" '{type: "assistant", timestamp: $t,
        message: {model: "glm-5.3", usage: {input_tokens: 1}}}' > "$tmp/$1-projects/slugP/s.jsonl"
    zs "$1" ZAI_SPEND_PROJECTS="$tmp/$1-projects" ZAI_SPEND_QUOTA_URL="$QDOWN" -- --sweep
    jq -e --argjson w "$3" '.week_winv == $w and .week_inv == 1' <<< "$(cache "$1")" >/dev/null \
        && ok "peak: $4 -> $3 winv" || bad "peak: $4 (epoch $2): $(cache "$1")"
}
peak_case p1 "$pk_on" 3 "Beijing weekday 14:30 is peak"
peak_case p2 "$pk_off" 1 "Beijing weekday 22:00 (14:00 UTC) is off-peak"

# 5. --calibrate: anchors take the current winv, so the baked pcts equal the anchored numbers.
zs c5 "${TR[@]}" ZAI_SPEND_PEAK_UTC=0-0 -- --calibrate 40 20 --reset "2099-01-01 00:00" >/dev/null; rc=$?
want_reset=$(date -d "2099-01-01 00:00" +%s)
jq -e --argjson r "$want_reset" '.calW.pct == 40 and .calW.winv == 2.4 and .cal5.pct == 20 and .cal5.winv == 2.4
       and .reset_at == $r' <<< "$(state c5)" >/dev/null \
    && ok "calibrate: calW/cal5 anchor the scan's winv, --reset lands in state" || bad "calibrate state (rc $rc): $(state c5)"
jq -e --argjson r "$want_reset" '.week_pct == 40 and .five_hour_pct == 20 and .week_reset_at == $r and .source == "local"' \
    <<< "$(cache c5)" >/dev/null \
    && ok "calibrate: cache gains week_pct/five_hour_pct derived from winv" || bad "calibrate cache: $(cache c5)"
jq -e '.calW.weights == {main: [1.0, 3.0], glm54: [0.67, 2.0], flash: [0.4, 1.2]} and .cal5.weights == .calW.weights' <<< "$(state c5)" >/dev/null \
    && ok "calibrate: each anchor saves the weight table it was taken under" || bad "calibrate weights: $(state c5)"

# 7. --calibrate waits for the sweep lock before its state write: held externally, no calW lands;
# released, calibrate finishes and calW does. (The holder gives up after 10 s on its own.)
lockf="$tmp/c7/state/zai-spend/.sweep.lock"
mkdir -p "${lockf%/*}"
flock "$lockf" -c "for _ in \$(seq 1 100); do [ -e '$tmp/c7-release' ] && exit 0; sleep 0.1; done" &
HOLD_PID=$!
for _ in $(seq 1 50); do flock -n "$lockf" true || break; sleep 0.1; done
zs c7 "${TR[@]}" ZAI_SPEND_PEAK_UTC=0-0 -- --calibrate 40 >/dev/null &
CAL_PID=$!
held_ok=1
for _ in $(seq 1 20); do grep -q calW <<< "$(state c7)" && held_ok=0; sleep 0.1; done
[ $held_ok = 1 ] && kill -0 "$CAL_PID" 2>/dev/null && ok "calibrate: no calW while another holder has the sweep lock" \
    || bad "calibrate wrote state under a held lock: $(state c7)"
touch "$tmp/c7-release"
wait "$HOLD_PID"
wait "$CAL_PID"; rc=$?
[ $rc = 0 ] && jq -e '.calW.pct == 40' <<< "$(state c7)" >/dev/null \
    && ok "calibrate: lock released -> calibrate completes, calW lands" || bad "calibrate after release (rc $rc): $(state c7)"

# 8. Bad API shapes and keeping the last good reading under 1800 s (I2).
jq -n '{success: true, data: {limits: [
    {type: "TOKENS_LIMIT", number: 5, unit: 3},
    {type: "TOKENS_LIMIT", number: 1, unit: 6, percentage: 17}]}}' > "$tmp/q-nomiss.json"
jq -n '{success: true, data: {limits: [
    {type: "TOKENS_LIMIT", number: 5, unit: 3, percentage: null},
    {type: "TOKENS_LIMIT", number: 1, unit: 6, percentage: 17}]}}' > "$tmp/q-nullpct.json"
jq -n '{success: true, data: {limits: [
    {type: "TOKENS_LIMIT", number: 5, unit: 3, percentage: "42"},
    {type: "TOKENS_LIMIT", number: 1, unit: 6, percentage: 17}]}}' > "$tmp/q-strpct.json"
jq -n '{success: true, data: {limits: [
    {type: "TOKENS_LIMIT", number: 5, unit: 3, percentage: 42, nextResetTime: null},
    {type: "TOKENS_LIMIT", number: 1, unit: 6, percentage: 17, nextResetTime: null}]}}' > "$tmp/q-nullreset.json"
echo '[{"unexpected": true}]' > "$tmp/q-list.json"

for pair in "nomiss:percentage missing" "nullpct:percentage null" "strpct:percentage string" "list:JSON list reply"; do
    tag=${pair%%:*}; label=${pair#*:}
    err=$(zs "bad-$tag" ZAI_SPEND_QUOTA_URL="file://$tmp/q-$tag.json" CC_ROUTE_KEYS="$tmp/keys.env" -- --sweep 2>&1); rc=$?
    [ $rc = 0 ] && [ -z "$err" ] && [ "$(cache "bad-$tag" | jq -r '.source // empty')" = local ] \
        && ok "bad shape ($label): exits 0 with no traceback, no earlier cache falls to local" \
        || bad "bad shape ($label): rc=$rc err=[$err] cache=$(cache "bad-$tag")"
done

err=$(zs bad-nullreset ZAI_SPEND_QUOTA_URL="file://$tmp/q-nullreset.json" CC_ROUTE_KEYS="$tmp/keys.env" -- --sweep 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$err" ] \
    && jq -e '.source == "api" and .five_hour_pct == 42 and .week_pct == 17 and .five_hour_reset_at == 0 and .week_reset_at == 0' <<< "$(cache bad-nullreset)" >/dev/null \
    && ok "bad shape (nextResetTime null): succeeds with source=api and reset 0, no traceback" \
    || bad "bad shape (nextResetTime null): rc=$rc err=[$err] cache=$(cache bad-nullreset)"

jq -n --argjson r5 "$(( (now + 3600) * 1000 ))" --argjson rw "$(( (now + 86400) * 1000 ))" '{success: true, data: {limits: [
    {type: "TOKENS_LIMIT", number: 5, unit: 3, percentage: 95, nextResetTime: $r5},
    {type: "TOKENS_LIMIT", number: 1, unit: 6, percentage: 96, nextResetTime: $rw}]}}' > "$tmp/quota95.json"
zs ckeep ZAI_SPEND_QUOTA_URL="file://$tmp/quota95.json" CC_ROUTE_KEYS="$tmp/keys.env" -- --sweep
old_as=$(( $(date +%s) - 300 ))
jq --argjson a "$old_as" '.as_of = $a' "$tmp/ckeep/cache/claude-statusline/zai-usage.json" > "$tmp/ckeep.tmp" \
    && mv "$tmp/ckeep.tmp" "$tmp/ckeep/cache/claude-statusline/zai-usage.json"
touch -d "@$old_as" "$tmp/ckeep/cache/claude-statusline/zai-usage.json"
zs ckeep ZAI_SPEND_QUOTA_URL="file://$tmp/q-nullpct.json" CC_ROUTE_KEYS="$tmp/keys.env" -- --sweep; rc=$?
new_mtime=$(stat -c %Y "$tmp/ckeep/cache/claude-statusline/zai-usage.json" 2>/dev/null || echo 0)
[ $rc = 0 ] && [ "$new_mtime" -gt "$old_as" ] \
    && jq -e --argjson a "$old_as" '.source == "api" and .five_hour_pct == 95 and .week_pct == 96 and .as_of == $a' <<< "$(cache ckeep)" >/dev/null \
    && ok "bad poll after 95/96: keeps source=api, 95/96 and old as_of, and cache mtime moves" \
    || bad "bad poll keep (rc $rc, mtime $new_mtime vs $old_as): $(cache ckeep)"

old_expired=$(( $(date +%s) - 1805 ))
jq --argjson a "$old_expired" '.as_of = $a' "$tmp/ckeep/cache/claude-statusline/zai-usage.json" > "$tmp/ckeep.tmp" \
    && mv "$tmp/ckeep.tmp" "$tmp/ckeep/cache/claude-statusline/zai-usage.json"
touch -d "@$old_expired" "$tmp/ckeep/cache/claude-statusline/zai-usage.json"
zs ckeep ZAI_SPEND_QUOTA_URL="file://$tmp/q-nullpct.json" CC_ROUTE_KEYS="$tmp/keys.env" -- --sweep; rc=$?
[ $rc = 0 ] && [ "$(cache ckeep | jq -r '.source // empty')" = local ] \
    && ok "bad poll with API cache > 1800s old: falls to local" \
    || bad "bad poll > 1800s (rc $rc): $(cache ckeep)"

# Odd numbers from z.ai (R3): 400-digit ints (built with printf '%0400d' so the fixture holds them
# literally) and negative percentages must not raise OverflowError or pass the gate.
big=$(printf '%0400d' 0 | tr 0 9)
printf '{"success":true,"data":{"limits":[{"type":"TOKENS_LIMIT","number":5,"unit":3,"percentage":%s},{"type":"TOKENS_LIMIT","number":1,"unit":6,"percentage":17}]}}\n' "$big" > "$tmp/q-hugepct.json"
err=$(zs bad-hugepct ZAI_SPEND_QUOTA_URL="file://$tmp/q-hugepct.json" CC_ROUTE_KEYS="$tmp/keys.env" -- --sweep 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$err" ] && [ "$(cache bad-hugepct | jq -r '.source // empty')" = local ] \
    && ok "bad shape (400-digit percentage): exits 0 with no traceback, falls to local" \
    || bad "bad shape (400-digit percentage): rc=$rc err=[$err] cache=$(cache bad-hugepct)"

printf '{"success":true,"data":{"limits":[{"type":"TOKENS_LIMIT","number":5,"unit":3,"percentage":42,"nextResetTime":%s},{"type":"TOKENS_LIMIT","number":1,"unit":6,"percentage":17,"nextResetTime":%s}]}}\n' "$big" "$big" > "$tmp/q-hugereset.json"
err=$(zs bad-hugereset ZAI_SPEND_QUOTA_URL="file://$tmp/q-hugereset.json" CC_ROUTE_KEYS="$tmp/keys.env" -- --sweep 2>&1); rc=$?
line_out=$(zs bad-hugereset ZAI_SPEND_QUOTA_URL="file://$tmp/q-hugereset.json" CC_ROUTE_KEYS="$tmp/keys.env" -- --line 2>&1); line_rc=$?
[ $rc = 0 ] && [ -z "$err" ] && [ $line_rc = 0 ] && ! grep -qi 'traceback' <<< "$line_out" \
    && jq -e '.source == "api" and .five_hour_pct == 42 and .week_pct == 17 and .five_hour_reset_at == 0 and .week_reset_at == 0' <<< "$(cache bad-hugereset)" >/dev/null \
    && ok "bad shape (400-digit nextResetTime): source=api, reset 0, and --line exits 0 with no traceback" \
    || bad "bad shape (400-digit nextResetTime): rc=$rc err=[$err] line_rc=$line_rc line=[$line_out] cache=$(cache bad-hugereset)"

printf '{"success":true,"data":{"limits":[{"type":"TOKENS_LIMIT","number":5,"unit":3,"percentage":-5},{"type":"TOKENS_LIMIT","number":1,"unit":6,"percentage":17}]}}\n' > "$tmp/q-negpct.json"
err=$(zs bad-negpct ZAI_SPEND_QUOTA_URL="file://$tmp/q-negpct.json" CC_ROUTE_KEYS="$tmp/keys.env" -- --sweep 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$err" ] && [ "$(cache bad-negpct | jq -r '.source // empty')" = local ] \
    && ok "bad shape (percentage -5): exits 0 with no traceback, falls to local" \
    || bad "bad shape (percentage -5): rc=$rc err=[$err] cache=$(cache bad-negpct)"

mkdir -p "$tmp/bad-hugeasof/cache/claude-statusline"
printf '{"as_of":%s,"source":"api","five_hour_pct":42,"week_pct":17,"five_hour_reset_at":0,"week_reset_at":0}\n' "$big" \
    > "$tmp/bad-hugeasof/cache/claude-statusline/zai-usage.json"
touch -d '10 minutes ago' "$tmp/bad-hugeasof/cache/claude-statusline/zai-usage.json"
err=$(zs bad-hugeasof ZAI_SPEND_QUOTA_URL="$QDOWN" CC_ROUTE_KEYS="$tmp/keys.env" -- --sweep 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$err" ] && [ "$(cache bad-hugeasof | jq -r '.source // empty')" = local ] \
    && ok "bad shape (400-digit as_of in API cache with failing poll): exits 0 with no traceback, falls to local" \
    || bad "bad shape (400-digit as_of): rc=$rc err=[$err] cache=$(cache bad-hugeasof)"

# 9. --calibrate guards (I3).
out=$(zs cal0 "${TR[@]}" -- --calibrate 0 2>&1); rc=$?
[ $rc = 2 ] && grep -q '^usage: zai-usage --calibrate' <<< "$out" && [ -z "$(state cal0)" ] \
    && ok "--calibrate 0: rc 2, usage line, state unwritten" || bad "--calibrate 0 (rc $rc): out=[$out] state=[$(state cal0)]"

cp "$tmp/c5/state/zai-spend/state.json" "$tmp/c5-state.before"
out=$(zs c5 "${TR[@]}" -- --calibrate 40 0 2>&1); rc=$?
[ $rc = 2 ] && grep -q '^usage: zai-usage --calibrate' <<< "$out" \
    && cmp -s "$tmp/c5/state/zai-spend/state.json" "$tmp/c5-state.before" \
    && ok "--calibrate 40 0: rc 2, usage line, existing state unchanged" || bad "--calibrate 40 0 (rc $rc): out=[$out] state=[$(state c5)]"

mkdir -p "$tmp/cal-zero/state/zai-spend"
jq -n '{v: 4, files: {}, calW: {pct: 0, at: 123, winv: 2.4, weights: {main: [1.0, 3.0], glm54: [0.67, 2.0], flash: [0.4, 1.2]}}}' > "$tmp/cal-zero/state/zai-spend/state.json"
err1=$(zs cal-zero "${TR[@]}" -- --sweep 2>&1); rc1=$?
out2=$(zs cal-zero "${TR[@]}" -- --json 2>"$tmp/cal-zero.err"); rc2=$?; err2=$(cat "$tmp/cal-zero.err")
[ $rc1 = 0 ] && [ $rc2 = 0 ] && [ -z "$err1$err2" ] && jq -e '.source == "local" and (has("week_pct") | not)' <<< "$out2" >/dev/null \
    && ok "state with calW.pct 0: --sweep and --json exit 0 without ZeroDivisionError" \
    || bad "state with calW.pct 0: rc1=$rc1 rc2=$rc2 err=[$err1$err2] out=[$out2]"

out=$(zs c5 "${TR[@]}" ZAI_SPEND_PEAK_UTC=0-0 -- --calibrate 40 2>&1); rc=$?
[ $rc = 0 ] && grep -q '^anchored: weekly 40%' <<< "$out" \
    && ok "--calibrate 40 with a prior cal5 in state: exits 0" \
    || bad "--calibrate 40 with prior cal5 (rc $rc): $out"

out=$(zs cal-live ZAI_SPEND_QUOTA_URL="$QOK" CC_ROUTE_KEYS="$tmp/keys.env" -- --calibrate 40 2>&1); rc=$?
[ $rc = 2 ] && [ "$out" = "zai-usage: the live quota API is answering; --calibrate only anchors the local estimate" ] \
    && [ -z "$(state cal-live)" ] \
    && ok "--calibrate 40 with live API answering: rc 2, message printed, state unwritten" \
    || bad "--calibrate 40 live API (rc $rc): out=[$out] state=[$(state cal-live)]"

mkdir -p "$tmp/cal-outage/cache/claude-statusline"
old_cal_as=$(( $(date +%s) - 600 ))
jq -n --argjson a "$old_cal_as" '{as_of: $a, source: "api", five_hour_pct: 43, week_pct: 17, five_hour_reset_at: 1, week_reset_at: 1}' \
    > "$tmp/cal-outage/cache/claude-statusline/zai-usage.json"
touch -d "@$old_cal_as" "$tmp/cal-outage/cache/claude-statusline/zai-usage.json"
out=$(zs cal-outage "${TR[@]}" ZAI_SPEND_PEAK_UTC=0-0 -- --calibrate 40 2>&1); rc=$?
[ $rc = 0 ] && jq -e '(.calW.winv | type) == "number" and .calW.winv == 2.4 and .calW.pct == 40' <<< "$(state cal-outage)" >/dev/null \
    && jq -e '.source == "local" and .week_pct == 40' <<< "$(cache cal-outage)" >/dev/null \
    && ok "--calibrate 40 with 10m-old API cache and failing API: exits 0, calW lands with numeric winv, cache source is local" \
    || bad "--calibrate 40 outage (rc $rc): out=[$out] state=[$(state cal-outage)] cache=[$(cache cal-outage)]"

# 10. write_json exception-path unlink (#700 low 3, #733 low 4): make os.replace
# fail with IsADirectoryError by placing a directory at the cache path, assert
# the failure happened inside os.replace, and assert no .zai-usage.*.tmp survives.
mkdir -p "$tmp/err-replace/cache/claude-statusline/zai-usage.json"
out=$(zs err-replace ZAI_SPEND_QUOTA_URL="$QDOWN" -- --sweep 2>&1); rc=$?
leftover=$(find "$tmp/err-replace/cache/claude-statusline" -maxdepth 1 -name '.zai-usage.*.tmp' 2>/dev/null)
[ "$rc" -ne 0 ] && [ -z "$leftover" ] \
    && grep -qF 'os.replace' <<< "$out" \
    && grep -qF 'IsADirectoryError' <<< "$out" \
    && ok "write_json: failed os.replace unlinks .zai-usage.*.tmp (no residue)" \
    || bad "write_json unlink (rc=$rc): leftover=[$leftover] out=[$out]"

# 11. A line nested too deep (RecursionError, not ValueError) is skipped like a broken line; the good
# lines around it count. How deep is too deep follows the stack size, so the stack is pinned here.
deep=$(deep_json)
mkdir -p "$tmp/deep-projects/slugD"
{
    jq -cn --arg t "$ts" '{type: "assistant", timestamp: $t, message: {model: "glm-5.3", usage: {input_tokens: 100, output_tokens: 50}}}'
    printf '{"type":"assistant","timestamp":"%s","message":{"model":"glm-5.3","usage":{"input_tokens":7,"output_tokens":3}},"x":%s}\n' "$ts" "$deep"
    jq -cn --arg t "$ts" '{type: "assistant", timestamp: $t, message: {model: "glm-5.3", usage: {input_tokens: 100, output_tokens: 50}}}'
} > "$tmp/deep-projects/slugD/s.jsonl"
DEEP=(ZAI_SPEND_PROJECTS="$tmp/deep-projects" ZAI_SPEND_QUOTA_URL="$QDOWN")
out=$( (ulimit -Ss 8192; zs deep "${DEEP[@]}" ZAI_SPEND_PEAK_UTC=0-24 -- --sweep 2>&1) ); rc=$?
[ $rc = 0 ] && ! grep -qF Traceback <<< "$out" \
    && jq -e '[.files[].hours[]] | (map(.i5) | add) == 2 and (map(.t5) | add) == 300' <<< "$(state deep)" >/dev/null \
    && ok "zai-usage: a line nested too deep is skipped; the good lines around it count" \
    || bad "zai-usage deep line (rc $rc): out=[$out] state=[$(state deep)]"

# 12. Wrong-typed lines read as empty or 0 and never raise: a non-object line, a non-object message,
# usage or output_tokens_details, a non-string model, a token value that is no number (a bool too).
mkdir -p "$tmp/types-projects/slugT"
{
    printf '5\n'
    printf '"just a string"\n'
    printf '[1,2]\n'
    jq -cn --arg t "$ts" '{type: "assistant", timestamp: $t, message: "not an object"}'
    jq -cn --arg t "$ts" '{type: "assistant", timestamp: $t, message: {model: 5, usage: {input_tokens: 9}}}'
    jq -cn --arg t "$ts" '{type: "assistant", timestamp: $t, message: {model: "glm-5.3", usage: "not an object"}}'
    jq -cn --arg t "$ts" '{type: "assistant", timestamp: $t, message: {model: "glm-5.3", usage: {input_tokens: "12", output_tokens: true, output_tokens_details: "no"}}}'
    jq -cn --arg t "$ts" '{type: "assistant", timestamp: $t, message: {model: "glm-5.3", usage: {input_tokens: 100, output_tokens: 50}}}'
    jq -cn --arg t "$ts" '{type: "user", timestamp: $t, message: "not an object"}'
} > "$tmp/types-projects/slugT/s.jsonl"
TYP=(ZAI_SPEND_PROJECTS="$tmp/types-projects" ZAI_SPEND_QUOTA_URL="$QDOWN")
out=$(zs types "${TYP[@]}" ZAI_SPEND_PEAK_UTC=0-24 -- --sweep 2>&1); rc=$?
[ $rc = 0 ] && ! grep -qF Traceback <<< "$out" \
    && jq -e '[.files[].hours[]] | (map(.i5) | add) == 3 and (map(.t5) | add) == 150 and (map(.p) | add) == 0' <<< "$(state types)" >/dev/null \
    && ok "zai-usage: wrong-typed lines, messages, usage, models and token values read as empty or 0" \
    || bad "zai-usage wrong types (rc $rc): out=[$out] state=[$(state types)]"

# 13. Token values that are not counts: NaN, Infinity, 1e999 and a negative read as 0; the state file stays valid JSON.
# The raw JSON comes from printf: jq cannot print NaN, and only the tool's own reader has to take it.
mkdir -p "$tmp/nan-projects/slugN"
nan_ts=$(date -u -d "@$((now - 3600))" +%Y-%m-%dT%H:%M:%S.000Z)
{
    printf '{"type":"assistant","timestamp":"%s","message":{"model":"glm-5.3","usage":{"input_tokens":NaN,"output_tokens":Infinity,"cache_read_input_tokens":1e999,"cache_creation_input_tokens":-5}}}\n' "$nan_ts"
    printf '{"type":"assistant","timestamp":"%s","message":{"model":"glm-5.3","usage":{"input_tokens":100,"output_tokens":50}}}\n' "$nan_ts"
} > "$tmp/nan-projects/slugN/s.jsonl"
zs nan ZAI_SPEND_PROJECTS="$tmp/nan-projects" ZAI_SPEND_QUOTA_URL="$QDOWN" -- --sweep; nan_rc=$?
[ $nan_rc = 0 ] && jq -e '[.files[].hours[]] | (map(.i5) | add) == 2 and (map(.t5) | add) == 150' <<< "$(state nan)" >/dev/null \
    && state nan | jq -e . >/dev/null \
    && ok "zai-usage: NaN, Infinity, 1e999 and a negative token value read as 0; the state file stays valid JSON" \
    || bad "zai-usage non-count tokens (rc $nan_rc): state=[$(state nan)]"

exit $fail
