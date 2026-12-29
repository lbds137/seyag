#!/bin/bash
# Fixture check for plugins/seyag/bin/statusline — the plugin's copy (override with
# STATUSLINE_BIN, e.g. to test the deployed ~/.claude/statusline.sh; a copy needs zai-usage
# beside it, or case 45a fails by design; it also needs ../lib/statusline_lanes.sh, else the
# lanes show their label alone). Covers the provider split: routing decides
# the data backend (z.ai quota API vs harness stdin rate_limits), while rendering goes through
# the shared render_windows template — colors, hybrid format, reset arrows and the fable cap.
# Hermetic: HOME, caches, the token, the keys store (a missing binary and key file), both
# z.ai endpoints and zai-usage (stub) are
# fixtures — except case 45a, which runs the real sibling under the fixture HOME
# (file:// quota, missing key file, cache and state under the tmp dir); nothing
# touches the network or the real caches (cases 48a2-48d use a 127.0.0.1-only
# Admin API mock and an invented admin key). ZAI_SPEND_BIN overrides
# the stub to integration-test against the real binary (plugins/seyag/bin/zai-usage).
# Usage: tests/statusline.probe.sh

set -uo pipefail
export SYG_CONFIG=0
# CI parity: the render's date-derived reset arrows follow the host LC_TIME, so a
# Hebrew shell broke the weekday-abbrev regexes in cases 1-2 (reproduced on the
# pre-TASK-545 probe). Pin what CI runs; char_len below still overrides to
# C.UTF-8 locally for its codepoint assertions.
export TZ=UTC LC_ALL=C
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SL="${STATUSLINE_BIN:-$REPO/plugins/seyag/bin/statusline}"
[ -f "$SL" ] || { echo "statusline.probe: no statusline at $SL"; exit 2; }
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }
# The one env scrub: render, lane, nr, grender and drender all expand it (env -u ...).
scrub_env=(-u ANTHROPIC_BASE_URL -u ANTHROPIC_API_KEY -u ANTHROPIC_AUTH_TOKEN -u SYG_CREDIT_LEDGER -u SYG_CREDIT_GRANTS -u SYG_CREDIT_WHEN -u SYG_CREDIT_FORCE -u COLUMNS -u SYG_STATUSLINE_WRAP_COLUMNS -u SYG_STATUSLINE_DEBUG -u SYG_STATUSLINE_FIT_MARGIN -u ANTHROPIC_ADMIN_API_KEY -u SYG_CREDIT_ADMIN_KEY_CMD -u SYG_CREDIT_ADMIN_URL -u SYG_CREDIT_SETTLE_DAYS -u SYG_EXTRA_USAGE_BUDGET_USD -u SYG_EXTRA_USAGE_TOML -u SYG_STATUSLINE_EXTRA_USAGE -u SYG_STATUSLINE_SWEEP -u SYG_STATUSLINE_CREDIT_STALE_MIN -u SYG_STATUSLINE_LABEL_COLOR -u SYG_STATUSLINE_CRITICAL_MARK -u SYG_STATUSLINE_VERSION_MIN_COLUMNS -u SYG_STATUSLINE_WEEK_CACHE_MAX_AGE -u SYG_STATUSLINE_WEEK_SOURCE -u SYG_STATUSLINE_REUSE_MAX_AGE -u SYG_STATUSLINE_MODEL_NAMES -u SYG_STATUSLINE_HOST_LABEL -u SYG_STATUSLINE_HOST_COLOR)
# Requires a C.UTF-8 locale on the host (present on glibc/Ubuntu) so ${#1} counts codepoints.
char_len() { local -x LC_ALL=C.UTF-8; printf '%s' "${#1}"; }
if [ "$(char_len 'é')" != 1 ]; then
  echo "FAIL: C.UTF-8 locale unavailable (required for codepoint length assertions)"
  exit 1
fi

h=$(mktemp -d)
trap 'rm -rf "$h"' EXIT
mkdir -p "$h/.claude" "$h/.local/bin" "$h/cache/claude-statusline" "$h/projects/empty"
# zai-usage: a fixture stub, not the real tool (plugins/seyag/bin/zai-usage, pinned by
# tests/zai-usage.probe.sh), so this probe tests the statusline alone — except
# case 45a, which runs the real sibling under the fixture HOME.
# Models zai-usage's cache contract, not its internals: --json prints the cache
# file's bytes (the non-JSON "no data yet" line, rc 2, when absent), --line
# renders from the same cache, and a stale or missing cache is refreshed from
# the quota fixture ($ZAI_SPEND_QUOTA_URL, file://, unit 3 = 5h window,
# unit 6 = week; an unreadable quota leaves a local-est shape without
# percentages). The refresh lands a beat later, like the real detached sweep:
# the render that found no cache still renders the fallback; the next one sees
# the refreshed bytes.
if [ -n "${ZAI_SPEND_BIN:-}" ]; then
    ln -sf "$(readlink -f "$ZAI_SPEND_BIN")" "$h/.local/bin/zai-usage"
else
    cat > "$h/.local/bin/zai-usage" <<'STUB'
#!/bin/bash
cache="${XDG_CACHE_HOME:-$HOME/.cache}/claude-statusline/zai-usage.json"
refresh() {
    f=${ZAI_SPEND_QUOTA_URL#file://}
    if [ -n "$f" ] && [ -r "$f" ]; then
        jq -c '{five_hour_pct:(.data.limits[]|select(.unit==3).percentage),week_pct:(.data.limits[]|select(.unit==6).percentage),five_hour_reset_at:(.data.limits[]|select(.unit==3).nextResetTime/1000|floor),week_reset_at:(.data.limits[]|select(.unit==6).nextResetTime/1000|floor)}' "$f" > "$cache" 2>/dev/null
    else
        printf '{"as_of":1,"source":"local","five_hour_winv":0.0,"five_hour_inv":0,"five_hour_wtok":0.0,"week_winv":0.0,"week_inv":0,"week_wtok":0.0,"week_reset_at":0}' > "$cache"
    fi
}
sweep_soon() { ( sleep 0.4; refresh ) >/dev/null 2>&1 & }
stale() { [ $(( $(date +%s) - $(stat -c %Y "$cache" 2>/dev/null || echo 0) )) -ge 120 ]; }
case "$1" in
--json)
    old=""
    [ -s "$cache" ] && old=$(cat "$cache")
    { [ -z "$old" ] || stale; } && sweep_soon
    if [ -n "$old" ]; then printf '%s\n' "$old"; else echo "zai-usage: no data yet (run a sweep first)"; exit 2; fi
    ;;
--line)
    if [ ! -s "$cache" ]; then
        sweep_soon
        echo "…"
    else
        stale && sweep_soon
        if jq -e 'has("five_hour_pct") and has("week_pct")' "$cache" >/dev/null 2>&1; then
            jq -r '"\(.five_hour_pct)% / \(.week_pct)%"' "$cache"
        else
            echo "local est (stub: quota unreadable)"
        fi
    fi
    ;;
esac
STUB
    chmod +x "$h/.local/bin/zai-usage"
fi
# The statusline runs its sibling zai-usage by default; the override hands it the stub (and
# replaces any ambient value, so a caller's override can't leak in).
export SYG_STATUSLINE_ZAI_USAGE="$h/.local/bin/zai-usage"
# A missing keys binary and key file: no case, the real-binary integration mode included, ever asks the real TPM store.
export SEYAG_KEYS_BIN="$h/no-keys-bin" CC_ROUTE_KEYS="$h/missing-keys.env"
printf '{"env":{"ANTHROPIC_AUTH_TOKEN":"dummy-probe-token"},"modelSettings":{"glm-5.3":{"effortLevel":"high"},"glm-5.3-flash":{"effortLevel":"max"},"claude-opus-5-5":{"effortLevel":"high"}}}' > "$h/.claude/settings.json"
export HOME="$h" XDG_CACHE_HOME="$h/cache" XDG_STATE_HOME="$h/state" XDG_STATE_HOME="$h/state"
export ZAI_SPEND_PROJECTS="$h/projects/empty" ZAI_SPEND_PEAK_UTC="0-24"
# The API-credit segments read these from the process env; a caller's values must not leak in.
unset SYG_CREDIT_LEDGER SYG_CREDIT_GRANTS SYG_CREDIT_WHEN SYG_CREDIT_FORCE SYG_CREDIT_NOW SYG_CREDIT_ROUTE SYG_CREDIT_ADMIN_URL ANTHROPIC_ADMIN_API_KEY SYG_CREDIT_ADMIN_KEY_CMD SYG_CREDIT_ANCHOR SYG_CREDIT_SETTLE_DAYS

cat > "$h/quota.json" <<'EOF'
{"code":200,"success":true,"data":{"limits":[
 {"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":95,"nextResetTime":1790790548600},
 {"type":"TOKENS_LIMIT","unit":6,"number":1,"percentage":59,"nextResetTime":1791340578979}
],"level":"max"}}
EOF
export ZAI_SPEND_QUOTA_URL="file://$h/quota.json" ZAI_SPEND_MODELS_URL="file://$h/missing.json"

route_zai() { jq '.env.ANTHROPIC_BASE_URL = "https://api.z.ai/api/anthropic"' "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"; }
route_anthropic() { jq '.env.ANTHROPIC_BASE_URL = "https://api.anthropic.com"' "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"; }
route_or() { jq '.env.ANTHROPIC_BASE_URL = "https://openrouter.ai/api/v1"' "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"; }
route_host() { jq --arg u "$1" '.env.ANTHROPIC_BASE_URL = $u' "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"; }
render() {
  local env_args=("${scrub_env[@]}")
  # The week figure follows the stdin by default in the older rows, so a usage
  # cache planted for another case (fable, extra) cannot move their wk: figure;
  # the week-cache rows (F) pass PROBE_WEEK_SOURCE=auto.
  env_args+=("SYG_STATUSLINE_WEEK_SOURCE=${PROBE_WEEK_SOURCE:-stdin}")
  if [ -n "${PROBE_SWEEP:-}" ]; then
    env_args+=("SYG_STATUSLINE_SWEEP=$PROBE_SWEEP")
  fi
  if [ -n "${PROBE_DEBUG:-}" ]; then
    env_args+=("SYG_STATUSLINE_DEBUG=$PROBE_DEBUG")
  fi
  if [ -n "${PROBE_AUTH_TOKEN:-}" ]; then
    env_args+=("ANTHROPIC_AUTH_TOKEN=$PROBE_AUTH_TOKEN")
  fi
  if [ -n "${PROBE_COLUMNS:-}" ]; then
    env_args+=("COLUMNS=$PROBE_COLUMNS")
  fi
  if [ -n "${PROBE_WRAP:-}" ]; then
    env_args+=("SYG_STATUSLINE_WRAP_COLUMNS=$PROBE_WRAP")
  fi
  if [ -n "${PROBE_EXTRA_BUDGET:-}" ]; then
    env_args+=("SYG_EXTRA_USAGE_BUDGET_USD=$PROBE_EXTRA_BUDGET")
  fi
  if [ -n "${PROBE_EXTRA_TOML:-}" ]; then
    env_args+=("SYG_EXTRA_USAGE_TOML=$PROBE_EXTRA_TOML")
  fi
  if [ -n "${PROBE_EXTRA_TOGGLE:-}" ]; then
    env_args+=("SYG_STATUSLINE_EXTRA_USAGE=$PROBE_EXTRA_TOGGLE")
  fi
  printf '%s' "$1" | env "${env_args[@]}" bash "$SL"
}
strip() { sed 's/\x1b\[[0-9;]*m//g'; }

# 1-2. Routed: the z.ai segment comes from the quota API, colored and with reset arrows.
route_zai
# A cold cache refreshes detached and renders the fallback text that once; warm
# makes the cache exist and be fresh so a case starts from known bytes. The real
# binary (ZAI_SPEND_BIN) sweeps synchronously; the stub's refresh is deferred a
# beat, so warm polls (bounded) for the file.
warm() {
    if [ -n "${ZAI_SPEND_BIN:-}" ]; then
        "$SYG_STATUSLINE_ZAI_USAGE" --sweep
    else
        "$SYG_STATUSLINE_ZAI_USAGE" --json --bg >/dev/null 2>&1 || true
        for _w in $(seq 50); do [ -s "$h/cache/claude-statusline/zai-usage.json" ] && return 0; sleep 0.1; done
    fi
}
warm
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM-5.3-Flash"},"cwd":"/tmp"}')
_pipe_out=$(strip <<< "$out") && grep -Eq 'z\.ai 5h: 95%! \(→[0-9:]+\) wk: 59% \(→[^)]+\)' <<<"$_pipe_out" \
    && ok "routed: z.ai segment renders api pcts + reset arrows" || bad "routed text: $(strip <<< "$out" | grep -o 'z.ai.*')"
grep -q $'\x1b\\[31m\x1b\\[1m95%!' <<< "$out" && ok "routed: 5h pct is red at 95" || bad "routed red: $out"
grep -q $'\x1b\\[33m59%' <<< "$out" && ok "routed: wk pct is yellow at 59" || bad "routed yellow: $out"
grep -qF $'\x1b[38;2;16;130;255mz.ai' <<< "$out" \
    && ok "routed: z.ai label wears the brand blue (#0B7FFF)" || bad "routed z.ai brand: $out"

# 3. Routed, API dead: the gray local-est fallback, never silent. Drop the fresh cache first —
# within the 120s TTL the case-1 poll would otherwise be served without a re-poll.
export ZAI_SPEND_QUOTA_URL="file://$h/missing.json"
rm -f "$h/cache/claude-statusline/zai-usage.json"
warm
_pipe_out=$(strip <<< "$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')") \
    && grep -q 'local est' <<<"$_pipe_out" && ok "routed, api dead: local-est fallback renders" || bad "fallback: $out"
export ZAI_SPEND_QUOTA_URL="file://$h/quota.json"
# Drop the cache again: the real zai-usage's failed poll cached its local-estimate zeros (120s TTL),
# which a later z.ai-lane render would otherwise be served. A no-op with the stub.
rm -f "$h/cache/claude-statusline/zai-usage.json"
warm

# 4-5. Unrouted: the Anthropic segment from stdin rate_limits through the SAME template —
# hybrid format, both reset arrows, same traffic lights. Plus the fable cap from a fresh cache.
route_anthropic
printf '{"limits":[{"kind":"weekly_scoped","percent":89,"scope":{"model":{"display_name":"Fable"}}}]}' \
    > "$h/cache/claude-statusline/usage.json"
touch "$h/cache/claude-statusline/usage.json" # fresh mtime: the background curl stays asleep
out=$(render '{"rate_limits":{"five_hour":{"used_percentage":83,"resets_at":1790790548},"seven_day":{"used_percentage":56,"resets_at":1791093600}},"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
_pipe_out=$(strip <<< "$out") && grep -Eq '5h: 83%! \(→[0-9:]+\) wk: 56% \(→[^)]+\)' <<<"$_pipe_out" \
    && ok "unrouted: same template, both reset arrows" || bad "unrouted text: $(strip <<< "$out" | grep -o '5h:.*')"
grep -q $'\x1b\\[31m\x1b\\[1m83%!' <<< "$out" && grep -q $'\x1b\\[33m56%' <<< "$out" \
    && ok "unrouted: same traffic lights (red 83, yellow 56)" || bad "unrouted colors: $out"
_pipe_out=$(strip <<< "$out") && grep -q 'fable: 89%' <<<"$_pipe_out" && ok "unrouted: fable cap from the oauth cache" || bad "fable: $out"

# 6. Unrouted with no rate_limits in the input: no window segment at all (and no crash).
out=$(strip <<< "$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')")
grep -q '5h:' <<< "$out" && bad "no rate_limits: segment should be absent: $out" || ok "no rate_limits: no window segment"

# 7. Sanity: the model name still renders on both paths (the rest of the line is untouched).
_pipe_out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM-5.3-Flash"},"cwd":"/tmp"}' | strip) \
    && grep -q 'GLM-5.3-Flash' <<<"$_pipe_out" && ok "sanity: model name renders" || bad "model name"

# 10-13. Effort: the level is color-coded; "intended" comes from settings.json
# modelSettings (data-driven), red+hint only for drift vs the stored per-model
# intent. Deliberate boosts (xhigh/max) are never drift.
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM","id":"glm-5.3-flash"},"effort":{"level":"max"},"cwd":"/tmp"}')
grep -q '⚡max' <<< "$out" && ! grep -q '→' <<< "$out" \
    && ok "effort: exact modelSettings match renders, no drift hint" || bad "effort match: $out"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM","id":"glm-5.3-flash[1m]"},"effort":{"level":"high"},"cwd":"/tmp"}')
grep -q '→max' <<< "$out" && ! grep -q '→high' <<< "$out" \
    && ok "effort: [1m] variant suffix resolves to base key (glm-5.3-flash, not glm-5.3)" || bad "effort prefix: $out"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"Opus","id":"claude-opus-5-5"},"effort":{"level":"low"},"cwd":"/tmp"}')
grep -q $'\x1b\\[31m⚡low' <<< "$out" && grep -q '→high' <<< "$out" \
    && ok "effort: drift vs stored intent is red with →hint" || bad "effort drift: $out"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"Future","id":"claude-future-9"},"effort":{"level":"high"},"cwd":"/tmp"}')
grep -q '⚡high' <<< "$out" && ! grep -q '→' <<< "$out" \
    && ok "effort: model absent from map = no opinion, plain render" || bad "effort unknown: $out"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM","id":"glm-5.3-flash"},"effort":{"level":"xhigh"},"cwd":"/tmp"}')
grep -q $'\x1b\\[35m⚡xhigh' <<< "$out" && ! grep -q '→' <<< "$out" \
    && ok "effort: xhigh boost renders magenta, never flagged drift" || bad "effort xhigh: $out"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM","id":"glm-5.3-flash-x"},"effort":{"level":"low"},"cwd":"/tmp"}')
grep -q '⚡low' <<< "$out" && ! grep -q '→' <<< "$out" && ! grep -q $'\x1b\\[31m⚡low' <<< "$out" \
    && ok "effort: prefix-only sibling (glm-5.3-flash-x) gets no drift hint from glm-5.3 or glm-5.3-flash" || bad "effort prefix sibling: $out"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM","id":"glm-5.3-flash-x[1m]"},"effort":{"level":"low"},"cwd":"/tmp"}')
grep -q '⚡low' <<< "$out" && ! grep -q '→' <<< "$out" && ! grep -q $'\x1b\\[31m⚡low' <<< "$out" \
    && ok "effort: prefix-only sibling with [1m] (glm-5.3-flash-x[1m]) gets no drift hint" || bad "effort prefix sibling [1m]: $out"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM","id":"glm-5.30"},"effort":{"level":"low"},"cwd":"/tmp"}')
grep -q '⚡low' <<< "$out" && ! grep -q '→' <<< "$out" && ! grep -q $'\x1b\\[31m⚡low' <<< "$out" \
    && ok "effort: non-delimited prefix share (glm-5.30) gets no drift hint from glm-5.3" || bad "effort non-delimited prefix: $out"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM","id":"glm-5.3[]"},"effort":{"level":"low"},"cwd":"/tmp"}')
out2=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM","id":"glm-5.3:123"},"effort":{"level":"low"},"cwd":"/tmp"}')
grep -q '⚡low' <<< "$out" && ! grep -q '→' <<< "$out" && ! grep -q $'\x1b\\[31m⚡low' <<< "$out" \
    && grep -q '⚡low' <<< "$out2" && ! grep -q '→' <<< "$out2" && ! grep -q $'\x1b\\[31m⚡low' <<< "$out2" \
    && ok "effort: malformed bracket/numeric tag (glm-5.3[], glm-5.3:123) gets no drift hint" || bad "effort malformed tag: $out | $out2"
cp "$h/.claude/settings.json" "$h/.claude/settings.json.bak"
jq '.modelSettings += {"claude-opus-5-5[1m]":{"effortLevel":"medium"},"~z-ai/glm-flash-latest":{"effortLevel":"high"},"":{"effortLevel":"max"}}' \
    "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"Opus","id":"claude-opus-5-5[1m]"},"effort":{"level":"low"},"cwd":"/tmp"}')
grep -q $'\x1b\\[31m⚡low' <<< "$out" && grep -q '→medium' <<< "$out" && ! grep -q '→high' <<< "$out" \
    && ok "effort: exact variant key (claude-opus-5-5[1m]) wins over base key (claude-opus-5-5)" || bad "effort exact variant: $out"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM","id":"~z-ai/glm-flash-latest:nitro"},"effort":{"level":"low"},"cwd":"/tmp"}')
out2=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM","id":"~z-ai/glm-flash-latest:nitro[1m]"},"effort":{"level":"low"},"cwd":"/tmp"}')
grep -q $'\x1b\\[31m⚡low' <<< "$out" && grep -q '→high' <<< "$out" \
    && grep -q $'\x1b\\[31m⚡low' <<< "$out2" && grep -q '→high' <<< "$out2" \
    && ok "effort: colon variant suffix (~z-ai/glm-flash-latest:nitro and :nitro[1m]) resolves to base key" || bad "effort colon variant: $out | $out2"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X","id":"[1m]"},"effort":{"level":"low"},"cwd":"/tmp"}')
grep -q '⚡low' <<< "$out" && ! grep -q '→' <<< "$out" && ! grep -q $'\x1b\\[31m⚡low' <<< "$out" \
    && ok "effort: empty key in modelSettings never matches bracket-only id ([1m])" || bad "effort empty key: $out"
mv "$h/.claude/settings.json.bak" "$h/.claude/settings.json"

# 14-15. Cost escalation: plain base, yellow from $50 — and the base is NOT
# bold (bold base made the first colored step look like de-escalation).
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"cost":{"total_cost_usd":60},"model":{"display_name":"X"},"cwd":"/tmp"}')
grep -q $'\x1b\\[33m\$60\.00' <<< "$out" && ok "cost: yellow from \$50 (color on the dollars)" || bad "cost yellow: $out"
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
grep -q 'session \$60\.00' <<<"$strip" && ok "cost: session keyword labeled \$60.00" || bad "cost session keyword (yellow): $strip"
grep -q $'\x1b\\[33msession' <<< "$out" && ok "cost: yellow carries the keyword too" || bad "cost keyword color: $out"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"cost":{"total_cost_usd":3},"model":{"display_name":"X"},"cwd":"/tmp"}')
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
grep -q 'session \$3\.00' <<< "$strip" && ! grep -q $'\x1b\\[1m\$3' <<< "$out" \
    && ok "cost: session keyword present, base renders plain, not bold" || bad "cost base: $strip"

# 16-17. Model gradients: GLM models get their own fades (gold strong lane,
# lime→teal flash), pinned by each fade's opening color.
_pipe_out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM-5.3"},"cwd":"/tmp"}') \
    && grep -q $'\x1b\\[38;2;255;210;100mG' <<<"$_pipe_out" && ok "gradient: glm-5.3 opens gold" || bad "glm gradient: missing"
_pipe_out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM-5.3-Flash"},"cwd":"/tmp"}') \
    && grep -q $'\x1b\\[38;2;215;255;130mG' <<<"$_pipe_out" && ok "gradient: glm flash opens lime" || bad "flash gradient: missing"

# 17b. Other lanes' model families each open their own fade (matched on the
# lowercased display name); an unlisted name keeps the silver fade.
for fam in 'Sonnet 5.5|223;120;90|S' 'Mistral Large|255;112;0|M' 'gemini-2.5-pro|140;180;250|g' \
    'GPT-5|16;163;127|G' 'deepseek-v3|77;107;254|d' 'kimi-k2|120;100;250|k' 'qwen-3|120;100;250|q' \
    'SomeModel|255;255;255|S'; do
    IFS='|' read -r fname frgb fch <<< "$fam"
    _pipe_out=$(render "{\"context_window\":{\"current_usage\":{\"input_tokens\":1000}},\"model\":{\"display_name\":\"$fname\"},\"cwd\":\"/tmp\"}") \
        && grep -q $'\x1b\\[38;2;'"${frgb}m${fch}" <<<"$_pipe_out" && ok "gradient: $fname opens $frgb" || bad "gradient $fname: missing $frgb"
done
# 17c. Under tr_TR the model name folds in the C locale (TASK-374): ${x,,} would turn
# GEMINI into "gemını", which misses *gemini* and falls to the silver fade.
# shellcheck source=tests/tr-locale.sh
. "$REPO/tests/tr-locale.sh"
if syg_tr_locale "$h/loc"; then
    _pipe_out=$(export "${SYG_TR_ENV[@]}"; render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GEMINI"},"cwd":"/tmp"}') \
        && grep -q $'\x1b\\[38;2;140;180;250mG' <<<"$_pipe_out" && ok "gradient under tr_TR: GEMINI opens 140;180;250" || bad "gradient tr_TR GEMINI: missing 140;180;250"
elif syg_tr_required; then
    bad "no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the Turkish-locale gradient row"
else
    echo "SKIP  gradient under tr_TR: no tr_TR locale on this host"
fi

# 18-20. Seyag-plugin segment: reads the installed registry + the repo
# manifest (both overridable for hermeticity). Yellow ⬆ ONLY when the
# manifest is strictly newer (sort -V); plain gray when equal; the whole
# segment hides when either side is unreadable — no opinion, never a fake
# nudge.
mkdir -p "$h/.claude/plugins"
printf '{"plugins":{"seyag@example-market":[{"installPath":"%s/.claude/plugins/cache/example-market/seyag/0.3.18"}]}}' "$h" \
    > "$h/.claude/plugins/installed_plugins.json"
smanifest="$h/syg-manifest.json"
export SYG_PLUGIN_MANIFEST="$smanifest" CLAUDE_PLUGIN_REGISTRY="$h/.claude/plugins/installed_plugins.json"
printf '{"version":"0.3.19"}' > "$smanifest"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
grep -qF $'\x1b[33mSYG: 0.3.18⬆' <<< "$out" && ok "syg: newer manifest renders yellow ⬆" || bad "syg nudge: $out"
# 20b. The marketplace name is the installer's choice: any registry key
# starting with seyag@ reads identically.
printf '{"plugins":{"seyag@other-market":[{"installPath":"%s/.claude/plugins/cache/other-market/seyag/0.3.21"}]}}' "$h" \
    > "$h/.claude/plugins/installed_plugins.json"
printf '{"version":"0.3.22"}' > "$smanifest"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
grep -qF $'\x1b[33mSYG: 0.3.21⬆' <<< "$out" && ok "syg: any seyag@<marketplace> registry key reads" || bad "syg seyag-key: $out"
# 20b2. A record under a key that is not seyag@... is not this plugin's
# identity: the segment hides.
printf '{"plugins":{"harness@old-market":[{"installPath":"%s/.claude/plugins/cache/old-market/harness/0.3.18"}]}}' "$h" \
    > "$h/.claude/plugins/installed_plugins.json"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
grep -q 'SYG:' <<< "$out" && bad "syg foreign key: segment leaked: $out" \
    || ok "syg: a registry holding only a non-seyag key hides the segment"
printf '{"plugins":{"seyag@example-market":[{"installPath":"%s/.claude/plugins/cache/example-market/seyag/0.3.18"}]}}' "$h" \
    > "$h/.claude/plugins/installed_plugins.json"
printf '{"version":"0.3.18"}' > "$smanifest"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
grep -q 'SYG: 0\.3\.18' <<< "$strip" && ! grep -q '⬆' <<< "$strip" \
    && ok "syg: equal renders plain gray, no nudge" || bad "syg equal: $out"
rm -f "$smanifest"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
grep -q 'SYG: 0\.3\.18' <<< "$out" && bad "syg hidden: segment leaked: $out" \
    || ok "syg: unreadable manifest hides the segment"
# 20c. Directory-marketplace wiring: settings declares a marketplace named
# example-market as a DIRECTORY source whose path contains the manifest.
# The running plugin is then the repo tip, no install record is written,
# and a stale record (0.3.19) must not trip the nudge. Expect plain SYG
# 0.3.21, no arrow. The manifest sits under the marketplace path.
syg_set_dirmarket() {  # $1 = marketplace path
    jq --arg p "$1" '.extraKnownMarketplaces = {"example-market":{"source":{"source":"directory","path":$p}}}' \
        "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"
}
printf '{"plugins":{"seyag@example-market":[{"installPath":"%s/.claude/plugins/cache/example-market/seyag/0.3.19"}]}}' "$h" \
    > "$h/.claude/plugins/installed_plugins.json"
mkdir -p "$h/Projects/plug/plugins/seyag/.claude-plugin"
smanifest="$h/Projects/plug/plugins/seyag/.claude-plugin/plugin.json"
export SYG_PLUGIN_MANIFEST="$smanifest"
printf '{"version":"0.3.21"}' > "$smanifest"
syg_set_dirmarket "$h/Projects/plug"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
grep -q 'SYG: 0\.3\.21' <<< "$strip" && ! grep -q '⬆' <<< "$strip" \
    && ok "syg: directory-marketplace mode renders plain at repo version" || bad "syg dir-mode: $out"
# A trailing slash on the marketplace path compares the same.
syg_set_dirmarket "$h/Projects/plug/"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
grep -q 'SYG: 0\.3\.21' <<< "$strip" && ! grep -q '⬆' <<< "$strip" \
    && ok "syg: directory-marketplace path with a trailing slash still matches" || bad "syg dir-mode slash: $out"
# A string-valued source entry beside a matching directory entry must not
# abort the scan (a github-style marketplace is a plain string here).
jq --arg p "$h/Projects/plug" '.extraKnownMarketplaces = {"y":{"source":"github"},"x":{"source":{"source":"directory","path":$p}}}' \
    "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
grep -q 'SYG: 0\.3\.21' <<< "$strip" && ! grep -q '⬆' <<< "$strip" \
    && ok "syg: a string-valued source entry does not break directory mode" || bad "syg dir-mode string source: $out"
# A symlinked marketplace path resolves to the plug dir.
ln -sfn "$h/Projects/plug" "$h/Projects/plug-link"
syg_set_dirmarket "$h/Projects/plug-link"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
grep -q 'SYG: 0\.3\.21' <<< "$strip" && ! grep -q '⬆' <<< "$strip" \
    && ok "syg: a symlinked marketplace path matches" || bad "syg dir-mode symlink: $out"
# A path with a .. segment that resolves to the plug dir.
mkdir -p "$h/Projects/elsewhere"
syg_set_dirmarket "$h/Projects/elsewhere/../plug"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
grep -q 'SYG: 0\.3\.21' <<< "$strip" && ! grep -q '⬆' <<< "$strip" \
    && ok "syg: a marketplace path with a .. segment matches" || bad "syg dir-mode dotdot: $out"
# 20d. A string prefix without a / boundary (.../pl vs .../plug) is not a
# path prefix: the nudge stays.
syg_set_dirmarket "$h/Projects/pl"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
grep -qF $'\x1b[33mSYG: 0.3.19⬆' <<< "$out" \
    && ok "syg: string-prefix directory marketplace (no / boundary) keeps the nudge" || bad "syg dir-mode boundary: $out"
# 20d2. An unrelated directory marketplace (a sibling dir) keeps the nudge.
syg_set_dirmarket "$h/Projects/elsewhere"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
grep -qF $'\x1b[33mSYG: 0.3.19⬆' <<< "$out" \
    && ok "syg: unrelated directory marketplace keeps the nudge" || bad "syg dir-mode unrelated: $out"
# 20e. No override: the manifest resolves next to the script, so the
# segment renders the repo's real version. The installed record equals it,
# so no arrow; the fixture settings carry no directory marketplace.
unset SYG_PLUGIN_MANIFEST
jq 'del(.extraKnownMarketplaces)' "$h/.claude/settings.json" > "$h/.claude/settings.json.new" \
    && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"
repo_version=$(jq -r '.version' "$REPO/plugins/seyag/.claude-plugin/plugin.json")
printf '{"plugins":{"seyag@example-market":[{"installPath":"%s/.claude/plugins/cache/example-market/seyag/%s"}]}}' "$h" "$repo_version" \
    > "$h/.claude/plugins/installed_plugins.json"
out=$(render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
[ -n "$repo_version" ] && grep -qF "SYG: $repo_version" <<< "$strip" && ! grep -q '⬆' <<< "$strip" \
    && ok "syg: no override resolves the manifest next to the script" || bad "syg script-relative: $out"
# Restore the override, the directory marketplace and the 0.3.19 record
# for the later cases (21-29), which expect the state 20c left behind.
export SYG_PLUGIN_MANIFEST="$smanifest"
syg_set_dirmarket "$h/Projects/plug"
printf '{"plugins":{"seyag@example-market":[{"installPath":"%s/.claude/plugins/cache/example-market/seyag/0.3.19"}]}}' "$h" \
    > "$h/.claude/plugins/installed_plugins.json"

# 21. Claude Code update nudge: a NEWER staged version in the versions dir
# (downloaded, restart-pending) escalates the WHOLE CC block to yellow with
# the arrow attached (owner feedback 10-01: a floating ⬆ between gray blocks
# read as the next block's ornament); running == newest renders the calm
# gray form, no arrow.
mkdir -p "$h/.local/share/claude/versions" && touch "$h/.local/share/claude/versions/2.1.286"
export CLAUDE_VERSIONS_DIR="$h/.local/share/claude/versions"
out=$(render '{"version":"2.1.285","context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
grep -q 'CC: 2\.1\.285⬆' <<< "$strip" && grep -qF $'\x1b[33mCC: 2.1.285⬆' <<< "$out" \
    && ! grep -qF $'\x1b[90m2.1.285' <<< "$out" \
    && ok "cc: newer staged version escalates the whole block, arrow attached" || bad "cc nudge: $out"
out=$(render '{"version":"2.1.286","context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
grep -q 'CC: 2\.1\.286' <<< "$strip" && grep -qF $'\x1b[90m2.1.286' <<< "$out" && ! grep -q '⬆' <<< "$strip" \
    && ok "cc: running newest renders the calm gray form, no arrow" || bad "cc current: $out"

# 22. Context desync guard: a zeroed mid-turn snapshot renders the cached
# last-known-good instead of blipping to 0%; a fresh session (no cache)
# honestly renders 0. (route_zai: an earlier case re-routes the fixture to
# Anthropic and the vendor block must be live for the order case below.)
route_zai
out=$(render '{"context_window":{},"session_id":"s-blip","model":{"display_name":"X"},"cwd":"/tmp"}')
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
grep -q '0% (0)' <<< "$strip" && ok "ctx: fresh session renders honest 0" || bad "ctx fresh: $strip"
mkdir -p "$h/cache/claude-statusline"
printf '42\n84000\n' > "$h/cache/claude-statusline/ctx-s-blip"
out=$(render '{"context_window":{},"session_id":"s-blip","model":{"display_name":"X"},"cwd":"/tmp"}')
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
grep -q '42% (84k)' <<< "$strip" && ok "ctx: desync zero renders cached last-known-good" || bad "ctx cache: $strip"

# 23. Block order (volatility gradient): identity+economy -> work-state ->
# static tail. vendor before cost before SYG, in the stripped line.
route_zai
out=$(render '{"version":"2.1.286","context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
strip=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')
i_zai=${strip%%z.ai*}; i_cost=${strip%%\$0.00*}; i_sym=${strip%%SYG:*}
[ "$i_zai" != "$strip" ] && [ "$i_cost" != "$strip" ] && [ "$i_sym" != "$strip" ] \
    && [ ${#i_zai} -lt ${#i_cost} ] && [ ${#i_cost} -lt ${#i_sym} ] \
    && ok "order: vendor -> cost -> work-state -> SYG tail" || bad "order: $strip"

# 24. OpenRouter, cold cache: the OR segment degrades to the plain gray host
# label — no dollars, no brand color, no z.ai branding, no quota. First-ever
# render is cold; the background fetch populates it for later renders.
route_or
rm -f "$h/cache/claude-statusline/or-credits.json"
raw=$(OPENROUTER_CREDITS_URL="file://$h/missing-credits.json" render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM-5.3-Flash"},"cwd":"/tmp"}')
out=$(strip <<< "$raw")
grep -qF $'\x1b[90mopenrouter.ai' <<< "$raw" && ! grep -Eq 'openrouter\.ai \$' <<< "$out" \
    && ! grep -q 'z\.ai' <<< "$out" && ! grep -q '5h:' <<< "$out" \
    && ok "openrouter cold: plain gray host label, no dollars, no quota" || bad "openrouter cold: $out"

# 25. OpenRouter, warm cache: brand-yellow label + remaining dollars from the
# pinned response shape (730 - 714.767219655 = 15.23), plain gray dollars,
# no pct inside the segment, no traffic light.
printf '{"data":{"total_credits":730,"total_usage":714.767219655}}' > "$h/cache/claude-statusline/or-credits.json"
touch "$h/cache/claude-statusline/or-credits.json" # fresh mtime: the background curl stays asleep
out=$(OPENROUTER_CREDITS_URL="file://$h/missing-credits.json" render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"GLM-5.3-Flash"},"cwd":"/tmp"}')
# OR segment = the stripped line from the label up to the next separator.
or_seg=$(strip <<< "$out" | sed 's/.*openrouter\.ai/openrouter.ai/; s/ · .*//')
grep -qF $'\x1b[38;2;252;187;60mopenrouter.ai' <<< "$out" && grep -qF $'\x1b[90m$15.23' <<< "$out" \
    && ! grep -q '%' <<< "$or_seg" \
    && ok "openrouter warm: brand-yellow label, \$15.23 from the pinned shape, no pct in segment" || bad "openrouter warm: $out"

# 26. OpenRouter, malformed cache: degrade to the plain gray host label.
printf 'not-json' > "$h/cache/claude-statusline/or-credits.json"
touch "$h/cache/claude-statusline/or-credits.json"
raw=$(OPENROUTER_CREDITS_URL="file://$h/missing-credits.json" render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
out=$(strip <<< "$raw")
grep -qF $'\x1b[90mopenrouter.ai' <<< "$raw" && ! grep -Eq 'openrouter\.ai \$' <<< "$out" \
    && ok "openrouter malformed: degrade to the plain gray label" || bad "openrouter malformed: $out"

# 27. OpenRouter, zero remaining: degrade too — never fake a \$0.00 balance.
printf '{"data":{"total_credits":10,"total_usage":10}}' > "$h/cache/claude-statusline/or-credits.json"
touch "$h/cache/claude-statusline/or-credits.json"
raw=$(OPENROUTER_CREDITS_URL="file://$h/missing-credits.json" render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
out=$(strip <<< "$raw")
grep -qF $'\x1b[90mopenrouter.ai' <<< "$raw" && ! grep -Eq 'openrouter\.ai \$' <<< "$out" \
    && ok "openrouter zero: degrade, no fake balance" || bad "openrouter zero: $out"

# 28. OpenRouter, negative remaining: same degrade (jq filter drops it).
printf '{"data":{"total_credits":10,"total_usage":12}}' > "$h/cache/claude-statusline/or-credits.json"
touch "$h/cache/claude-statusline/or-credits.json"
raw=$(OPENROUTER_CREDITS_URL="file://$h/missing-credits.json" render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
out=$(strip <<< "$raw")
grep -qF $'\x1b[90mopenrouter.ai' <<< "$raw" && ! grep -Eq 'openrouter\.ai \$' <<< "$out" \
    && ok "openrouter negative: degrade, no fake balance" || bad "openrouter negative: $out"

# 29. OpenRouter, sub-cent remaining: 0.004 formats to \$0.00 — same degrade,
# the formatted-zero guard.
printf '{"data":{"total_credits":0.004,"total_usage":0}}' > "$h/cache/claude-statusline/or-credits.json"
touch "$h/cache/claude-statusline/or-credits.json"
raw=$(OPENROUTER_CREDITS_URL="file://$h/missing-credits.json" render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
out=$(strip <<< "$raw")
grep -qF $'\x1b[90mopenrouter.ai' <<< "$raw" && ! grep -Eq 'openrouter\.ai \$' <<< "$out" \
    && ok "openrouter sub-cent: degrade, no fake \$0.00" || bad "openrouter sub-cent: $out"

# 30. OpenRouter, token removed: an empty ANTHROPIC_AUTH_TOKEN with a warm
# cache must degrade the same as cold — a stale balance rendered without a
# token is a lie about the lane's currency. (Keep the OR base_url: only the
# token is emptied; own $15 cache: a sub-cent cache degrades with or without a
# token, which made this case vacuous.)
printf '{"env":{"ANTHROPIC_BASE_URL":"https://openrouter.ai/api/v1"}}' > "$h/.claude/settings.json"
printf '{"data":{"total_credits":20,"total_usage":5}}' > "$h/cache/claude-statusline/or-credits.json"
touch "$h/cache/claude-statusline/or-credits.json"
raw=$(OPENROUTER_CREDITS_URL="file://$h/missing-credits.json" render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
out=$(strip <<< "$raw")
grep -qF $'\x1b[90mopenrouter.ai' <<< "$raw" && ! grep -Eq 'openrouter\.ai \$' <<< "$out" \
    && ok "openrouter no-token: warm cache degrades to gray, stale balance hidden" || bad "openrouter no-token: $out"
printf '{"env":{"ANTHROPIC_AUTH_TOKEN":"dummy-probe-token"},"modelSettings":{"glm-5.3":{"effortLevel":"high"},"glm-5.3-flash":{"effortLevel":"max"},"claude-opus-5-5":{"effortLevel":"high"}}}' > "$h/.claude/settings.json"

# 31. Vendor breadth (host end-anchoring): lookalike hosts must land in the
# unknown branch — no borrowed z.ai/Anthropic quota segment. rate_limits is
# in the input so a wrongly-borrowed Anthropic branch WOULD render 5h:.
route_host "https://evil-z.ai.example.com"
out=$(strip <<< "$(OPENROUTER_CREDITS_URL="file://$h/missing-credits.json" render '{"rate_limits":{"five_hour":{"used_percentage":83,"resets_at":1790790548}},"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')")
grep -q 'evil-z\.ai\.example\.com' <<< "$out" && ! grep -q 'z\.ai ' <<< "$out" && ! grep -q '5h:' <<< "$out" \
    && ok "breadth: evil-z.ai.example.com renders the honest host label" || bad "breadth evil-z: $out"
route_host "https://api.anthropic.com.evil.com"
out=$(strip <<< "$(OPENROUTER_CREDITS_URL="file://$h/missing-credits.json" render '{"rate_limits":{"five_hour":{"used_percentage":83,"resets_at":1790790548}},"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')")
grep -q 'anthropic\.com\.evil\.com' <<< "$out" && ! grep -q '5h:' <<< "$out" \
    && ok "breadth: api.anthropic.com.evil.com renders the honest host label" || bad "breadth evil-anthropic: $out"

# 32. Empty base_url: absent override falls through to the Anthropic rl
# branch — the '' host arm must not land in the unknown branch.
route_anthropic
jq 'del(.env.ANTHROPIC_BASE_URL)' "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"
out=$(strip <<< "$(render '{"rate_limits":{"five_hour":{"used_percentage":83,"resets_at":1790790548}},"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')")
grep -q '5h:' <<< "$out" \
    && ok "breadth: empty base_url falls through to the Anthropic windows" || bad "breadth empty-base: $out"
route_anthropic

# 33. Host normalization: :port and userinfo@ are stripped and the host is
# lowercased before the vendor match; a credential never reaches the label.
rl_in='{"rate_limits":{"five_hour":{"used_percentage":83,"resets_at":1790790548}},"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}'
route_host "https://api.anthropic.com:443"
out=$(strip <<< "$(render "$rl_in")")
grep -q '5h:' <<< "$out" && ! grep -q 'anthropic\.com:443' <<< "$out" \
    && ok "host: api.anthropic.com:443 routes to the Anthropic lane, plan segment present" || bad "host port: $out"
route_host "HTTPS://API.Z.AI"
out=$(strip <<< "$(render "$rl_in")")
grep -q 'z\.ai 5h:' <<< "$out" && ! grep -q 'API\.Z\.AI' <<< "$out" \
    && ok "host: HTTPS://API.Z.AI routes to the z.ai lane" || bad "host case: $out"
route_host "https://user:tok@unknown.host"
raw=$(render "$rl_in")
grep -qF $'\x1b[90munknown.host' <<< "$raw" && ! grep -q 'tok' <<< "$raw" && ! grep -q '5h:' <<< "$(strip <<< "$raw")" \
    && ok "host: userinfo stripped, label unknown.host, credential absent" || bad "host userinfo: $(strip <<< "$raw")"
route_anthropic

# 34. cwd tilde: only $HOME itself or a path under $HOME/ shortens; a sibling
# sharing the prefix ($HOME + "2") renders as is.
out=$(strip <<< "$(render "{\"context_window\":{\"current_usage\":{\"input_tokens\":1000}},\"model\":{\"display_name\":\"X\"},\"cwd\":\"${h}2/x\"}")")
grep -qF "${h}2/x/" <<< "$out" && ! grep -q '~' <<< "$out" \
    && ok "cwd: \$HOME-prefixed sibling (\$HOME + 2) keeps its full path, no ~" || bad "cwd sibling: $out"
out=$(strip <<< "$(render "{\"context_window\":{\"current_usage\":{\"input_tokens\":1000}},\"model\":{\"display_name\":\"X\"},\"cwd\":\"$h/x\"}")")
# shellcheck disable=SC2088 # the tilde is literal text in the output under test
grep -qF '~/x/' <<< "$out" && ok "cwd: a path under \$HOME/ shortens to ~/x/" || bad "cwd under home: $out"

# 29. Two-yellow join: CC nudge and SYG nudge both pending — both blocks
# render yellow ⬆ in one line, joined by the single-space separator.
route_anthropic
touch "$h/.local/share/claude/versions/2.1.287"
jq 'del(.extraKnownMarketplaces)' "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"
out=$(render '{"version":"2.1.286","context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
grep -qF $'\x1b[33mCC: 2.1.286⬆\x1b[0m \x1b[33mSYG: 0.3.19⬆' <<< "$out" \
    && ok "join: CC and SYG nudges render yellow ⬆ in one line" || bad "join: $out"

# 30. Read-only git: the statusline never takes index.lock. A fake git first
# on PATH records GIT_OPTIONAL_LOCKS per call; at least one call must be
# recorded and every value must be 0.
mkdir -p "$h/fakebin" "$h/lockcwd"
cat > "$h/fakebin/git" <<'EOF'
#!/bin/bash
echo "${GIT_OPTIONAL_LOCKS-unset}" >> "$GIT_LOCKS_LOG"
exit 0
EOF
chmod +x "$h/fakebin/git"
: > "$h/git-locks.log"
env -u GIT_OPTIONAL_LOCKS GIT_LOCKS_LOG="$h/git-locks.log" PATH="$h/fakebin:$PATH" \
    bash "$SL" <<< "{\"context_window\":{\"current_usage\":{\"input_tokens\":1000}},\"model\":{\"display_name\":\"X\"},\"cwd\":\"$h/lockcwd\"}" >/dev/null 2>&1
git_calls=$(wc -l < "$h/git-locks.log"); git_nonzero=$(grep -vxc '0' "$h/git-locks.log")
[ "$git_calls" -ge 1 ] && [ "$git_nonzero" = 0 ] \
    && ok "git: statusline exports GIT_OPTIONAL_LOCKS=0 ($git_calls git calls recorded)" \
    || bad "git locks: calls=$git_calls non-zero=$git_nonzero: $(tr '\n' ' ' < "$h/git-locks.log")"

# 35-39. API-credit segment (opt-in via SYG_CREDIT_LEDGER; the metered route is read
# from the process env). Fixtures: an invented grants file and a per-case ledger,
# seeded with one entry (the statusline only reads; the hook records).
mkdir -p "$h/credit"
cat > "$h/credit/grants.json" <<'EOF'
{"currency":"USD","grants":[{"amount":200,"granted":"2026-10-01","expires":"2026-10-21"}]}
EOF
cr_render() { # ledger-name now [grants-path [VAR=value ...]]; stdin: the cost of the one ledger entry, dated now
    local cost; cost=$(cat)
    printf '{"session_id":"cr-%s","day":"%s","first_ts":"%s","last_ts":"%s","cost_usd":%s,"source":"transcript"}\n' \
        "$1" "${2:0:10}" "$2" "$2" "$cost" > "$h/credit/$1.jsonl"
    env -u ANTHROPIC_BASE_URL -u SYG_CREDIT_FORCE -u SYG_CREDIT_GRANTS -u ANTHROPIC_ADMIN_API_KEY -u SYG_CREDIT_ADMIN_KEY_CMD -u SYG_CREDIT_ADMIN_URL -u SYG_CREDIT_SETTLE_DAYS ANTHROPIC_API_KEY=sk-probe \
        SYG_CREDIT_LEDGER="$h/credit/$1.jsonl" SYG_CREDIT_NOW="$2" ${3:+SYG_CREDIT_GRANTS="$3"} "${@:4}" \
        bash "$SL" <<< "{\"session_id\":\"cr-$1\",\"cost\":{\"total_cost_usd\":$cost},\"rate_limits\":{\"five_hour\":{\"used_percentage\":83,\"resets_at\":1790790548}},\"context_window\":{\"current_usage\":{\"input_tokens\":1000}},\"model\":{\"id\":\"m\",\"display_name\":\"X\"},\"cwd\":\"/tmp\"}"
}
anth_label=$'\x1b[38;2;217;119;87mplatform.claude.com\x1b[0m'
plan_label=$'\x1b[38;2;217;119;87mclaude.ai\x1b[0m'
# 35. Ledger var unset on the API-key lane: the label alone, no credit text, no ledger, no meters.
raw=$(env -u SYG_CREDIT_LEDGER -u ANTHROPIC_BASE_URL -u SYG_CREDIT_FORCE -u SYG_CREDIT_SETTLE_DAYS ANTHROPIC_API_KEY=sk-probe SYG_CREDIT_GRANTS="$h/credit/grants.json" \
    bash "$SL" <<< '{"session_id":"cr-off","cost":{"total_cost_usd":1},"model":{"display_name":"X"},"cwd":"/tmp"}')
out=$(strip <<< "$raw")
grep -qF "$anth_label" <<< "$raw" && ! grep -qE 'platform\.claude\.com \$|spent|over' <<< "$out" \
    && [ -z "$(find "$h/credit" -type f ! -name grants.json)" ] \
    && ok "api-key lane: SYG_CREDIT_LEDGER unset -> 'platform.claude.com' label alone, no ledger" || bad "api-key lane off: $out"
# 36. Metered with grants: remaining after the session's spend, expiry date and days; no plan meters.
raw=$(cr_render ok 2026-10-08T00:00:00Z "$h/credit/grants.json" <<< 1.00)
out=$(strip <<< "$raw")
grep -qF 'platform.claude.com $199.00 est (exp 10-21, 13d)' <<< "$out" && grep -qF "$anth_label"$' \x1b[32m$199.00 est\x1b[0m' <<< "$raw" \
    && ! grep -qE '5h:|wk:|px|~' <<< "$out" && [ "$(grep -o 'platform\.claude\.com' <<< "$out" | wc -l)" = 1 ] \
    && ok "api-key lane: grants -> coral label, green '\$199.00 est (exp 10-21, 13d)', no px, no meters, one credit figure" || bad "api-key credit: $out"
# 37. Two days or fewer: the Nd part turns red.
raw=$(cr_render soon 2026-10-19T12:00:00Z "$h/credit/grants.json" <<< 1.00)
grep -qF $'\x1b[31m1d\x1b[0m' <<< "$raw" && grep -qF '(exp 10-21, 1d)' <<< "$(strip <<< "$raw")" \
    && ok "api-key lane: <=2 days left -> '1d' in red" || bad "api-key red days: $(strip <<< "$raw")"
# 38. No grants file: spend only.
raw=$(cr_render nogrants 2026-10-08T00:00:00Z <<< 12.30)
grep -qF 'platform.claude.com $12.30 spent est' <<< "$(strip <<< "$raw")" && grep -qF $'\x1b[90m$12.30 spent est\x1b[0m' <<< "$raw" \
    && ok "api-key lane: no grants -> gray 'platform.claude.com \$12.30 spent est'" || bad "api-key spent-only: $(strip <<< "$raw")"
# 39. Overage: magenta.
cat > "$h/credit/small.json" <<'EOF'
{"grants":[{"amount":5,"granted":"2026-10-01"}]}
EOF
raw=$(cr_render over 2026-10-08T00:00:00Z "$h/credit/small.json" <<< 8.00)
grep -qF $'\x1b[35mover $3.00 est\x1b[0m' <<< "$raw" && grep -qF 'platform.claude.com over $3.00 est' <<< "$(strip <<< "$raw")" \
    && ok "api-key lane: spend beyond grants -> magenta 'over \$3.00 est'" || bad "api-key overage: $(strip <<< "$raw")"
# 39b. A grant with no expiry: credit shown, no "(exp" text.
echo '{"grants":[{"amount":50,"granted":"2026-10-01"}]}' > "$h/credit/noexp.json"
raw=$(cr_render noexp 2026-10-08T00:00:00Z "$h/credit/noexp.json" <<< 2.00)
out=$(strip <<< "$raw")
grep -qF 'platform.claude.com $48.00 est' <<< "$out" && ! grep -qF '(exp' <<< "$out" \
    && ok "api-key lane: grant without expiry -> '\$48.00 est', no (exp text" || bad "api-key no-expiry: $out"
# 39c. Mixed: the expiring grant is fully spent, the non-expiring one has credit -> no "(exp".
echo '{"grants":[{"amount":10,"granted":"2026-10-01","expires":"2026-10-21"},{"amount":50,"granted":"2026-10-01"}]}' > "$h/credit/mixed.json"
raw=$(cr_render mixed 2026-10-08T00:00:00Z "$h/credit/mixed.json" <<< 12.00)
out=$(strip <<< "$raw")
grep -qF 'platform.claude.com $48.00 est' <<< "$out" && ! grep -qF '(exp' <<< "$out" \
    && ok "api-key lane: exhausted expiring grant + non-expiring remainder -> no (exp text" || bad "api-key mixed: $out"

# 40-44. Lane routing, each with rate_limits in the input. The process env decides.
lane_in='{"rate_limits":{"five_hour":{"used_percentage":83,"resets_at":1790790548},"seven_day":{"used_percentage":56,"resets_at":1791093600}},"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}'
lane() { # VAR=value ...: render lane_in under exactly these env vars
    local env_args=("${scrub_env[@]}")
    env_args+=("SYG_STATUSLINE_WEEK_SOURCE=${PROBE_WEEK_SOURCE:-stdin}")
    if [ -n "${PROBE_DEBUG:-}" ]; then
        env_args+=("SYG_STATUSLINE_DEBUG=$PROBE_DEBUG")
    fi
    if [ -n "${PROBE_COLUMNS:-}" ]; then
        env_args+=("COLUMNS=$PROBE_COLUMNS")
    fi
    if [ -n "${PROBE_WRAP:-}" ]; then
        env_args+=("SYG_STATUSLINE_WRAP_COLUMNS=$PROBE_WRAP")
    fi
    env "${env_args[@]}" "$@" bash "$SL" <<< "$lane_in"
}
route_anthropic
jq 'del(.env.ANTHROPIC_BASE_URL)' "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"
raw=$(lane ANTHROPIC_API_KEY=sk-probe); out=$(strip <<< "$raw")
grep -qF "$anth_label" <<< "$raw" && ! grep -qE '5h:|wk:' <<< "$out" \
    && ok "lane: API key, no base URL -> coral 'platform.claude.com', no plan meters" || bad "lane api-key: $out"
raw=$(lane); out=$(strip <<< "$raw")
grep -qF "$plan_label 5h:" <<< "$raw" && grep -qF 'claude.ai 5h:' <<< "$out" && ! grep -q 'platform.claude.com' <<< "$out" \
    && ok "lane: no API key -> coral 'claude.ai' label then plan meters" || bad "lane plan: $out"
lane_in_save=$lane_in
lane_in='{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}'
raw=$(lane); out=$(strip <<< "$raw")
lane_in=$lane_in_save
grep -qF "$plan_label" <<< "$raw" && ! grep -qE '5h:|wk:|platform.claude.com' <<< "$out" \
    && ok "lane: plan lane without rate_limits -> the 'claude.ai' label alone" || bad "lane plan no-limits: $out"
raw=$(lane ANTHROPIC_BASE_URL=https://openrouter.ai/api/v1 ANTHROPIC_API_KEY=); out=$(strip <<< "$raw")
grep -q 'openrouter.ai' <<< "$out" && ! grep -qE 'platform.claude.com|claude.ai|5h:|wk:' <<< "$out" \
    && ok "lane: env OpenRouter URL + empty API key -> openrouter label, no Anthropic labels, no meters" || bad "lane or: $out"
route_zai
raw=$(lane ANTHROPIC_BASE_URL=https://openrouter.ai/api/v1 ANTHROPIC_API_KEY=); out=$(strip <<< "$raw")
grep -q 'openrouter.ai' <<< "$out" && ! grep -q 'z.ai' <<< "$out" \
    && ok "lane: process-env base URL (openrouter) wins over settings.json (z.ai)" || bad "lane env-over-settings: $out"
raw=$(lane ANTHROPIC_BASE_URL=https://api.z.ai/api/anthropic ANTHROPIC_API_KEY=sk-probe); out=$(strip <<< "$raw")
grep -q 'z.ai' <<< "$out" && ! grep -qE 'platform.claude.com|claude.ai' <<< "$out" \
    && ok "lane: API key set but env base URL is z.ai -> z.ai lane, no Anthropic label" || bad "lane key+zai: $out"

# 45. z.ai lane with zai-usage silent AND no cache: the label alone (with a
# cache present the render reads it directly and the segment renders from it).
mv "$h/.local/bin/zai-usage" "$h/.local/bin/zai-usage.keep"
printf '#!/bin/bash\nexit 0\n' > "$h/.local/bin/zai-usage"; chmod +x "$h/.local/bin/zai-usage"
route_zai
rm -f "$h/cache/claude-statusline/zai-usage.json"
raw=$(render "$lane_in"); out=$(strip <<< "$raw")
grep -qF $'\x1b[38;2;16;130;255mz.ai\x1b[0m' <<< "$raw" && ! grep -qE '5h:|claude' <<< "$out" \
    && ok "z.ai lane: zai-usage silent -> the z.ai label alone" || bad "zai silent: $out"
mv "$h/.local/bin/zai-usage.keep" "$h/.local/bin/zai-usage"
route_anthropic

# 45a. No override: the statusline runs zai-usage from its own bin dir, never $HOME/.local/bin.
# A decoy sits at the old path; the real sibling runs under the fixture HOME (key file pointed
# at a missing fixture, the keys store pointed at a missing binary so the real TPM store is never
# asked (both set for the whole probe), quota from the file:// fixture, cache and state under $h), so no network.
mv "$h/.local/bin/zai-usage" "$h/.local/bin/zai-usage.keep"
printf '#!/bin/bash\necho HOME-PATH-STUB\n' > "$h/.local/bin/zai-usage"; chmod +x "$h/.local/bin/zai-usage"
rm -f "$h/cache/claude-statusline/zai-usage.json"
unset SYG_STATUSLINE_ZAI_USAGE
route_zai
"$(dirname "$(readlink -f "$SL")")/zai-usage" --sweep # warm the cache: the render's --json --bg never waits on a cold one
raw=$(render "$lane_in"); out=$(strip <<< "$raw")
grep -qF $'\x1b[38;2;16;130;255mz.ai\x1b[0m' <<< "$raw" && grep -q 'z\.ai 5h: 95%.* wk: 59%' <<< "$out" \
    && ! grep -q 'HOME-PATH-STUB' <<< "$out" \
    && ok "z.ai lane, no override: the sibling zai-usage runs, not \$HOME/.local/bin's" || bad "zai sibling default: $out"
export SYG_STATUSLINE_ZAI_USAGE="$h/.local/bin/zai-usage"
rm -f "$h/cache/claude-statusline/zai-usage.json"
mv "$h/.local/bin/zai-usage.keep" "$h/.local/bin/zai-usage"

# 45b. The override decides when set: $HOME/.local/bin has no zai-usage; the
# override's stub writes and answers its own cache (as the real tool's sweep
# does), and the render shows its percentages.
route_zai
mkdir -p "$h/override"
cat > "$h/override/zai-usage" <<'OS'
#!/bin/bash
[ "$1" = --json ] || exit 0
printf '%s\n' '{"five_hour_pct":12,"week_pct":34}' > "${XDG_CACHE_HOME:-$HOME/.cache}/claude-statusline/zai-usage.json"
printf '%s\n' '{"five_hour_pct":12,"week_pct":34}'
OS
chmod +x "$h/override/zai-usage"
mv "$h/.local/bin/zai-usage" "$h/.local/bin/zai-usage.keep"
rm -f "$h/cache/claude-statusline/zai-usage.json"
SYG_STATUSLINE_ZAI_USAGE="$h/override/zai-usage" render "$lane_in" >/dev/null
for _w in $(seq 50); do [ -s "$h/cache/claude-statusline/zai-usage.json" ] && break; sleep 0.1; done
raw=$(SYG_STATUSLINE_ZAI_USAGE="$h/override/zai-usage" render "$lane_in"); out=$(strip <<< "$raw")
grep -q 'z\.ai 5h: 12%.* wk: 34%' <<< "$out" && grep -qF '"five_hour_pct":12' "$h/cache/claude-statusline/zai-usage.json" \
    && ok "z.ai lane: SYG_STATUSLINE_ZAI_USAGE decides which zai-usage refreshes the cache" || bad "zai override: $out"
mv "$h/.local/bin/zai-usage.keep" "$h/.local/bin/zai-usage"

# 45c. Override set = the legacy data path: the override binary is asked for
# --json --bg on EVERY tick (the pre-TASK-545 contract). Override unset (45c2)
# = the default path: the cache file is read directly, so a stalled key lookup
# can neither block nor cost a render. The wrapper logs argv and defers to the
# main stub; section 60 reuses it for the legacy half of its matrix.
mkdir -p "$h/argv-bin"
printf '#!/bin/bash\necho "$*" >> "%s/argv.log"\nexec "%s/.local/bin/zai-usage" "$@"\n' "$h" "$h" > "$h/argv-bin/zai-usage"
chmod +x "$h/argv-bin/zai-usage"
route_zai
warm
: > "$h/argv.log"
SYG_STATUSLINE_ZAI_USAGE="$h/argv-bin/zai-usage" render "$lane_in" >/dev/null
SYG_STATUSLINE_ZAI_USAGE="$h/argv-bin/zai-usage" render "$lane_in" >/dev/null
[ "$(grep -cx -- '--json --bg' "$h/argv.log" 2>/dev/null || true)" = 2 ] \
    && ok "z.ai lane, override set: --json --bg invoked once per render (legacy path)" \
    || bad "zai legacy per-render: $(tr '\n' '|' < "$h/argv.log")"
warm
route_anthropic

# 45c2. Default path (override unset): the real sibling zai-usage runs under
# the fixture HOME (quota from the file:// fixture, key file and keys store
# pointed at missing fixtures, cache and state under $h — as in 45a). Its
# starts are counted by a python3 PATH shim: nothing else on this lane starts
# python, and the sibling's own detached sweep re-execs the real interpreter,
# so the shim sees exactly the render's invocations. Fresh cache: read
# straight from the file — zero python starts, and the quota fixture is never
# consulted. Stale: exactly one detached --json --bg while the render still
# shows the (stale) cache bytes; the follow-up render starts nothing.
mkdir -p "$h/pyshim"
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s/py.log"\nexec "%s" "$@"\n' "$h" "$(command -v python3)" > "$h/pyshim/python3"
chmod +x "$h/pyshim/python3"
zai_py() { grep -c -- 'zai-usage --json --bg' "$h/py.log" 2>/dev/null || true; }
zreal="$(dirname "$(readlink -f "$SL")")/zai-usage"
unset SYG_STATUSLINE_ZAI_USAGE
pysave=$PATH
export PATH="$h/pyshim:$PATH"
route_zai
"$zreal" --sweep 2>/dev/null || true
[ -s "$h/cache/claude-statusline/zai-usage.json" ] || { echo "statusline.probe: real zai-usage sweep failed (45c2)"; exit 2; }
: > "$h/py.log"
out=$(strip <<< "$(render "$lane_in")")
grep -q 'z\.ai 5h: 95%.* wk: 59%' <<< "$out" && [ "$(zai_py)" = 0 ] \
    && ok "z.ai lane, no override: fresh cache read directly, zero zai-usage starts" \
    || bad "zai default fresh: starts=$(zai_py) log=[$(tr '\n' '|' < "$h/py.log")] out=$out"
touch -d '10 minutes ago' "$h/cache/claude-statusline/zai-usage.json"
: > "$h/py.log"
out=$(strip <<< "$(render "$lane_in")")
grep -q 'z\.ai 5h: 95%.* wk: 59%' <<< "$out" \
    && ok "z.ai lane, no override: stale cache bytes still render" || bad "zai default stale render: $out"
for _w in $(seq 100); do [ "$(zai_py)" -ge 1 ] && break; sleep 0.1; done
[ "$(zai_py)" = 1 ] \
    && ok "z.ai lane, no override: stale cache -> exactly one detached --json --bg" \
    || bad "zai default stale spawn: $(zai_py) log=[$(tr '\n' '|' < "$h/py.log")]"
for _w in $(seq 100); do [ $(( $(date +%s) - $(stat -c %Y "$h/cache/claude-statusline/zai-usage.json" 2>/dev/null || echo 0) )) -lt 60 ] && break; sleep 0.1; done
: > "$h/py.log"
render "$lane_in" >/dev/null
[ "$(zai_py)" = 0 ] \
    && ok "z.ai lane, no override: refreshed cache -> no new start on the next render" \
    || bad "zai default follow-up: $(zai_py) log=[$(tr '\n' '|' < "$h/py.log")]"
export SYG_STATUSLINE_ZAI_USAGE="$h/.local/bin/zai-usage"
export PATH="$pysave"
route_anthropic

# 46. SYG_CREDIT_WHEN decides the API-key lane when set: match -> platform.claude.com
# (no key needed); mismatch -> the plan lane even with a non-empty key.
jq 'del(.env.ANTHROPIC_BASE_URL)' "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"
raw=$(lane SYG_CREDIT_WHEN=MY_ROUTE=metered MY_ROUTE=metered); out=$(strip <<< "$raw")
grep -qF "$anth_label" <<< "$raw" && ! grep -qE '5h:|wk:|claude\.ai 5h' <<< "$out" \
    && ok "lane: SYG_CREDIT_WHEN matches -> 'platform.claude.com', no plan meters" || bad "lane WHEN match: $out"
raw=$(lane SYG_CREDIT_WHEN=MY_ROUTE=metered MY_ROUTE=other ANTHROPIC_API_KEY=sk-probe); out=$(strip <<< "$raw")
grep -qF "$plan_label 5h:" <<< "$raw" && ! grep -q 'platform.claude.com' <<< "$out" \
    && ok "lane: SYG_CREDIT_WHEN mismatch with a non-empty key -> plan lane 'claude.ai'" || bad "lane WHEN mismatch: $out"
# Under tr_TR the identifier check runs in the C locale (TASK-374): [A-Za-z] leaves out i and I
# there, so a route variable named with an I never matched and the lane showed as the plan.
# The base-URL host lowercases in the C locale too: tr leaves I unchanged under tr_TR, so
# OpenRouter.AI fell to the unknown lane. (tr-locale.sh is sourced at row 17c.)
if syg_tr_locale "$h/loc"; then
    raw=$(lane "${SYG_TR_ENV[@]}" SYG_CREDIT_WHEN=CI_ROUTE=metered CI_ROUTE=metered); out=$(strip <<< "$raw")
    grep -qF "$anth_label" <<< "$raw" && ! grep -qE '5h:|wk:|claude\.ai 5h' <<< "$out" \
        && ok "lane under tr_TR: SYG_CREDIT_WHEN route variable named with an I matches" || bad "lane WHEN tr_TR: $out"
    raw=$(lane "${SYG_TR_ENV[@]}" ANTHROPIC_BASE_URL=https://OpenRouter.AI/api/v1 ANTHROPIC_API_KEY=); out=$(strip <<< "$raw")
    grep -q 'openrouter.ai' <<< "$out" && ! grep -qE 'platform.claude.com|claude.ai|5h:|wk:' <<< "$out" \
        && ok "lane under tr_TR: base-URL host OpenRouter.AI -> openrouter label" || bad "lane host tr_TR: $out"
elif syg_tr_required; then
    bad "no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the Turkish-locale lane row"
else
    echo "SKIP  lane under tr_TR: no tr_TR locale on this host"
fi

# 47. No prepaid-credit segment outside the API-key lane (TASK-400): a status line shows
# only the credit its own session can spend. Both credit vars set, plan week 80 and a
# grant 7 days from expiry; the API-key render of the same fixture is the positive control.
printf '{"session_id":"f1","day":"2026-10-07","first_ts":"2026-10-07T10:00:00Z","last_ts":"2026-10-07T10:00:00Z","cost_usd":12.5,"source":"transcript"}\n' > "$h/credit/fixed.jsonl"
echo '{"grants":[{"amount":200,"granted":"2026-10-01","expires":"2026-10-15"}]}' > "$h/credit/near7.json"
credit_lane() { # grants-path [VAR=value ...]: render lane_in with a fixed one-entry ledger and these grants
    lane SYG_CREDIT_LEDGER="$h/credit/fixed.jsonl" SYG_CREDIT_GRANTS="$1" SYG_CREDIT_NOW=2026-10-08T00:00:00Z "${@:2}"
}
week_stub() { # percent: stub fresh usage.json with weekly_all=percent (plus Fable weekly_scoped)
    printf '{"limits":[{"kind":"weekly_all","percent":%s},{"kind":"weekly_scoped","percent":89,"scope":{"model":{"display_name":"Fable"}}}]}\n' "$1" \
        > "$h/cache/claude-statusline/usage.json"
    touch "$h/cache/claude-statusline/usage.json"
}
week_stub 80
ctl=$(strip <<< "$(credit_lane "$h/credit/near7.json" ANTHROPIC_API_KEY=sk-probe)")
grep -qF 'platform.claude.com $187.50 est (exp 10-15, 7d)' <<< "$ctl" \
    && ok "credit fixture control: the API-key lane renders '\$187.50 est (exp 10-15, 7d)'" || bad "credit fixture control: $ctl"
out=$(strip <<< "$(credit_lane "$h/credit/near7.json")")
grep -q 'claude.ai 5h:' <<< "$out" && ! grep -qE 'platform\.claude\.com|187\.50| est' <<< "$out" \
    && ok "plan lane: credit vars, week 80, near-expiry grant -> no credit segment" || bad "plan lane credit segment: $out"
route_zai
out=$(strip <<< "$(credit_lane "$h/credit/near7.json")")
grep -q 'z\.ai' <<< "$out" && ! grep -qE 'platform\.claude\.com|187\.50| est' <<< "$out" \
    && ok "z.ai lane: credit vars, week 80, near-expiry grant -> no credit segment" || bad "z.ai lane credit segment: $out"
route_anthropic
# 47b. A failed usage refresh stays debounced inside the TTL (marker persists, 1 curl call
# across 2 renders) and does not freshen the stale cache's mtime.
week_stub 80
touch -d '-180 seconds' "$h/cache/claude-statusline/usage.json"
printf '{"claudeAiOauth":{"accessToken":"probe-oauth-token"}}\n' > "$h/.claude/.credentials.json"
rm -f "$h/cache/claude-statusline/usage.json.refreshing"
mkdir -p "$h/curl-bin"
printf '#!/bin/bash\necho fetch >> "%s/curl-hits.log"\necho "{}"\nexit 0\n' "$h" > "$h/curl-bin/curl"
chmod +x "$h/curl-bin/curl"
: > "$h/curl-hits.log"
lane PATH="$h/curl-bin:$PATH" >/dev/null
for _ in $(seq 1 50); do [ -s "$h/curl-hits.log" ] && break; sleep 0.05; done
sleep 0.05
out=$(strip <<< "$(lane PATH="$h/curl-bin:$PATH")")
sleep 0.1
rm -f "$h/.claude/.credentials.json"
curl_hits=$(wc -l < "$h/curl-hits.log" | tr -d ' ')
usage_age=$(( $(date +%s) - $(stat -c %Y "$h/cache/claude-statusline/usage.json") ))
[ "$curl_hits" = 1 ] && [ "$usage_age" -ge 120 ] && grep -q 'claude.ai 5h:' <<< "$out" \
    && ok "plan lane: failed usage refresh stays debounced (1 curl call across 2 renders inside TTL, cache stays stale)" \
    || bad "usage refresh debounce: hits=$curl_hits age=$usage_age out='$out'"

# 47c. A usage refresh with no credentials file makes no curl call: the refresh stops
# before curl, after it has touched its marker. Same stub and stale usage.json as 47b.
rm -f "$h/cache/claude-statusline/usage.json.refreshing" "$h/.claude/.credentials.json"
: > "$h/curl-hits.log"
touch -d '-180 seconds' "$h/cache/claude-statusline/usage.json"
out=$(strip <<< "$(lane PATH="$h/curl-bin:$PATH")")
for _ in $(seq 1 50); do [ -e "$h/cache/claude-statusline/usage.json.refreshing" ] && break; sleep 0.05; done
# Watch for a curl call for up to 1 s; a hit (a bug) ends the wait early, no hit runs the full second.
for _ in $(seq 1 20); do [ -s "$h/curl-hits.log" ] && break; sleep 0.05; done
curl_hits=$(wc -l < "$h/curl-hits.log" | tr -d ' ')
marker=n; [ -e "$h/cache/claude-statusline/usage.json.refreshing" ] && marker=y
[ "$curl_hits" = 0 ] && [ "$marker" = y ] && grep -q 'claude.ai 5h:' <<< "$out" \
    && ok "plan lane: usage refresh without a credentials file makes no curl call" \
    || bad "usage refresh without credentials: hits=$curl_hits marker=$marker out='$out'"

# 48. Balance cache (API-key lane): a matching key under 60s is reused (a sentinel planted in
# the cache shows); a ledger mtime change or a cache older than 60s is a miss.
jq 'del(.env.ANTHROPIC_BASE_URL)' "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"
apik() { credit_lane "$h/credit/grants.json" ANTHROPIC_API_KEY=sk-probe "$@"; }
cr_cache="$h/cache/claude-statusline/api-credit-balance.json"
plant() { { head -n 1 "$cr_cache"; echo '{"live_grants":1,"remaining_usd":123.45}'; } > "$cr_cache.new" && mv "$cr_cache.new" "$cr_cache"; }
rm -f "$cr_cache"
out1=$(strip <<< "$(apik)")
lines=$(wc -l < "$cr_cache" 2>/dev/null | tr -d ' ')
plant
out2=$(strip <<< "$(apik)")
touch -d '+2 seconds' "$h/credit/fixed.jsonl"
out3=$(strip <<< "$(apik)")
grep -qF 'platform.claude.com $187.50 est' <<< "$out1" && [ "$lines" = 2 ] \
    && grep -qF 'platform.claude.com $123.45 est' <<< "$out2" && grep -qF 'platform.claude.com $187.50 est' <<< "$out3" \
    && ok "balance cache: written on a miss, reused on a key match, missed after the ledger mtime changes" \
    || bad "balance cache: '$out1' / lines=$lines / '$out2' / '$out3'"
plant
touch -d '-120 seconds' "$cr_cache"
out4=$(strip <<< "$(apik)")
grep -qF 'platform.claude.com $187.50 est' <<< "$out4" \
    && ok "balance cache: older than 60s -> recomputed despite a matching key" || bad "balance cache TTL: '$out4'"
# 48e. The anchor file is part of the key: writing one (what calibrate does) shows on the
# next render, inside 60 s. Anchor 77 at 10-07 12:00 with the day's 12.50 before it.
rm -f "$cr_cache"
out1=$(strip <<< "$(apik)")
printf '{"anchors":[{"amount":77,"at":"2026-10-07T12:00:00Z","pre_anchor_day_usd":12.5,"recorded":"2026-10-07T12:00:00Z"}]}\n' > "$h/credit/fixed.jsonl.anchor.json"
out2=$(strip <<< "$(apik)")
rm -f "$h/credit/fixed.jsonl.anchor.json"
out3=$(strip <<< "$(apik)")
grep -qF 'platform.claude.com $187.50 est' <<< "$out1" && grep -qF 'platform.claude.com $77.00 est' <<< "$out2" \
    && grep -qF 'platform.claude.com $187.50 est' <<< "$out3" \
    && ok "balance cache: an anchor file written or removed inside 60 s is a miss ('\$187.50 est' -> '\$77.00 est' -> '\$187.50 est')" \
    || bad "balance cache anchor key: '$out1' / '$out2' / '$out3'"

# 48a2-48d. Provider-exact balance: api-credit reads the Admin API cost_report from a
# loopback mock (SYG_CREDIT_ADMIN_URL) with an invented fixture key. The mock serves
# $h/cr/<mode>.json (mode read from $h/cr/mode per request; "401" answers 401) and
# logs each request path to $h/cr/hits.log. Fixture: one closed-day bucket on
# 2026-10-07 of 929 cents (USD 9.29). An exact balance shows the bare figure: no
# "est", no as-of day; the api-key lane's default-N renders (48c-48c3) are not
# exact — the bucket day 10-07 has no ledger row, an unrecorded settle day — and
# 48c4 pins the lane's N=0 exact render.
mkdir -p "$h/cr"
cat > "$h/cr/srv.py" <<'PY'
import os, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
d = sys.argv[1]
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        with open(os.path.join(d, "hits.log"), "a") as f:
            f.write(self.path + "\n")
        mode = open(os.path.join(d, "mode")).read().strip()
        if mode == "401":
            self.send_response(401); self.send_header("Content-Length", "0"); self.end_headers(); return
        data = open(os.path.join(d, mode + ".json"), "rb").read()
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
echo '{"data":[{"starting_at":"2026-10-07T00:00:00Z","ending_at":"2026-10-08T00:00:00Z","results":[{"currency":"USD","amount":"929"}]}],"has_more":false}' > "$h/cr/ok.json"
echo ok > "$h/cr/mode"
: > "$h/cr/hits.log"
python3 -I -B "$h/cr/srv.py" "$h/cr" &
SRV_PID=$!
trap 'kill "$SRV_PID" 2>/dev/null; rm -rf "$h"' EXIT
for _ in $(seq 1 50); do [ -s "$h/cr/port" ] && break; sleep 0.1; done
[ -s "$h/cr/port" ] || { echo "statusline.probe: mock server did not start"; exit 2; }
CR="http://127.0.0.1:$(cat "$h/cr/port")"
px_key=(ANTHROPIC_ADMIN_API_KEY=fixture-admin-key SYG_CREDIT_ADMIN_URL="$CR")
# 48a2. Keyed, default settle window (SYG_CREDIT_SETTLE_DAYS unset): the ledger's $12.50 wins
# over the $9.29 bucket inside the settle window -> '$187.50 est', and a SYG_CREDIT_SETTLE_DAYS=0
# render immediately before it (provider-exact) does not make this render show '$190.71'.
# SYG_CREDIT_SETTLE_DAYS=0 on the keyed renders in 48a2/48b/48b1: the fixture's ledger ($12.50)
# exceeds the provider bucket ($9.29) on as_of.
apik "${px_key[@]}" SYG_CREDIT_SETTLE_DAYS=0 >/dev/null
raw=$(apik "${px_key[@]}"); out=$(strip <<< "$raw")
grep -qF 'platform.claude.com $187.50 est (exp 10-21, 13d) · session ' <<< "$out" \
    && grep -qF "$anth_label"$' \x1b[32m$187.50 est\x1b[0m' <<< "$raw" && ! grep -qF '$190.71' <<< "$out" \
    && [ "$(wc -l < "$h/cr/hits.log")" -ge 1 ] \
    && ok "api-key lane settle window (default): ledger \$12.50 > provider \$9.29 on as_of -> '\$187.50 est', not cached '\$190.71'" \
    || bad "api-key settle window: $out / hits $(wc -l < "$h/cr/hits.log")"
# 48b. Cache-key separation, seconds after 48a2 cached the provider JSON: keyless ->
# the ledger estimate (not the cached provider figure); keyed again -> provider again.
# Only the key differs (SYG_CREDIT_ADMIN_URL stays), so this pins the key-presence field.
out_nokey=$(strip <<< "$(apik SYG_CREDIT_ADMIN_URL="$CR")")
out_key=$(strip <<< "$(apik "${px_key[@]}" SYG_CREDIT_SETTLE_DAYS=0)")
grep -qF 'platform.claude.com $187.50 est' <<< "$out_nokey" \
    && grep -qF 'platform.claude.com $190.71 (exp 10-21, 13d) · ' <<< "$out_key" && ! grep -qF ' est' <<< "$out_key" \
    && ok "balance cache: keyed and keyless renders keep separate entries (keyless -> '\$187.50 est', keyed -> '\$190.71')" \
    || bad "balance cache key separation: keyless '$out_nokey' / keyed '$out_key'"
# 48b1. SYG_CREDIT_ADMIN_KEY_CMD vs nothing set: different credit cache keys on line 1,
# and a command-keyed render does not reuse the keyless cache entry.
printf '#!/bin/bash\nprintf "fixture-admin-key\\n"\n' > "$h/cr/key-cmd.sh"
chmod +x "$h/cr/key-cmd.sh"
out_nokey2=$(strip <<< "$(apik SYG_CREDIT_ADMIN_URL="$CR")")
k_none=$(head -n 1 "$cr_cache")
out_cmd=$(strip <<< "$(apik SYG_CREDIT_ADMIN_KEY_CMD="$h/cr/key-cmd.sh" SYG_CREDIT_ADMIN_URL="$CR" SYG_CREDIT_SETTLE_DAYS=0)")
k_cmd=$(head -n 1 "$cr_cache")
[ -n "$k_none" ] && [ -n "$k_cmd" ] && [ "$k_none" != "$k_cmd" ] \
    && grep -qF 'platform.claude.com $187.50 est' <<< "$out_nokey2" \
    && grep -qF 'platform.claude.com $190.71 (exp 10-21, 13d) · ' <<< "$out_cmd" && ! grep -qF ' est' <<< "$out_cmd" \
    && ok "balance cache: SYG_CREDIT_ADMIN_KEY_CMD and keyless renders use different cache keys (line 1 differs, '\$187.50 est' vs '\$190.71')" \
    || bad "balance cache cmd key separation: k_none='$k_none' / k_cmd='$k_cmd' / '$out_nokey2' / '$out_cmd'"
# 48b2. Same key, another origin (a closed loopback port, so the fetch fails): its own entry,
# the estimate, not the cached provider figure.
out_origin=$(strip <<< "$(apik ANTHROPIC_ADMIN_API_KEY=fixture-admin-key SYG_CREDIT_ADMIN_URL=http://127.0.0.1:1)")
grep -qF 'platform.claude.com $187.50 est' <<< "$out_origin" \
    && ok "balance cache: another SYG_CREDIT_ADMIN_URL keeps a separate entry" || bad "balance cache origin separation: '$out_origin'"
# 48b3. A FAILING SYG_CREDIT_ADMIN_KEY_CMD: the render shows the ledger estimate (never
#       the cached provider figure), and the entry it caches under its cmd key is the
#       estimate JSON, so the next same-key render inside 60 s serves the estimate; a
#       succeeding command after it (the ledger touched for a fresh key) is provider-exact again.
printf '#!/bin/bash\nexit 1\n' > "$h/cr/key-fail.sh"
chmod +x "$h/cr/key-fail.sh"
out_fail=$(strip <<< "$(apik SYG_CREDIT_ADMIN_KEY_CMD="$h/cr/key-fail.sh" SYG_CREDIT_ADMIN_URL="$CR" SYG_CREDIT_SETTLE_DAYS=1)")
j_fail=$(sed -n 2p "$cr_cache")
out_fail2=$(strip <<< "$(apik SYG_CREDIT_ADMIN_KEY_CMD="$h/cr/key-fail.sh" SYG_CREDIT_ADMIN_URL="$CR" SYG_CREDIT_SETTLE_DAYS=1)")
touch -d '+2 seconds' "$h/credit/fixed.jsonl"
out_ok=$(strip <<< "$(apik SYG_CREDIT_ADMIN_KEY_CMD="$h/cr/key-cmd.sh" SYG_CREDIT_ADMIN_URL="$CR" SYG_CREDIT_SETTLE_DAYS=0)")
grep -qF 'platform.claude.com $187.50 est' <<< "$out_fail" && ! grep -qF '$190.71' <<< "$out_fail" \
    && jq -e '.source=="ledger" and .estimate==true' > /dev/null <<< "$j_fail" \
    && grep -qF 'platform.claude.com $187.50 est' <<< "$out_fail2" && ! grep -qF '$190.71' <<< "$out_fail2" \
    && grep -qF 'platform.claude.com $190.71 (exp 10-21, 13d) · ' <<< "$out_ok" && ! grep -qF ' est' <<< "$out_ok" \
    && ok "balance cache: a failing SYG_CREDIT_ADMIN_KEY_CMD renders the ledger estimate ('\$187.50 est'), caches the estimate JSON, and a succeeding command after it is provider-exact again" \
    || bad "balance cache cmd failure: '$out_fail' / $j_fail / '$out_fail2' / '$out_ok'"
# 48c. API-key lane, keyed: 200 - (9.29 provider + 1.00 bridged from 10-08) -> green
# '$189.71 est (exp 10-21, 13d)', no px. The est is the settle-window
# semantics: the fixture's provider bucket day (10-07) has no ledger row (the
# lane's one entry is dated 10-08, after as_of), so 10-07 is a settle-window day
# whose provider figure ran above the ledger — provider-billed spend the ledger
# never recorded, marked est.
raw=$(cr_render px-ok 2026-10-08T00:00:00Z "$h/credit/grants.json" "${px_key[@]}" <<< 1.00)
out=$(strip <<< "$raw")
grep -qF 'platform.claude.com $189.71 est (exp 10-21, 13d)' <<< "$out" && grep -qF "$anth_label"$' \x1b[32m$189.71 est\x1b[0m' <<< "$raw" \
    && ! grep -qE '~|px' <<< "$out" \
    && ok "api-key lane provider-exact: '\$189.71 est (exp 10-21, 13d)', est on the unrecorded settle day, no px" || bad "api-key provider-exact: $out"
# 48c2. API-key lane, keyed, overage: 5 granted - (9.29 + 8.00 bridged) -> magenta
# 'over $12.29 est' (est: the unrecorded settle day, as 48c).
raw=$(cr_render px-over 2026-10-08T00:00:00Z "$h/credit/small.json" "${px_key[@]}" <<< 8.00)
out=$(strip <<< "$raw")
grep -qF 'platform.claude.com over $12.29 est · ' <<< "$out" && grep -qF $'\x1b[35mover $12.29 est\x1b[0m' <<< "$raw" \
    && ! grep -qE '~|px' <<< "$out" \
    && ok "api-key lane provider-exact overage: magenta 'over \$12.29 est', no px" || bad "api-key provider-exact overage: $out"
# 48c3. API-key lane, keyed, exactly spent: 9.29 granted - (9.29 provider + 0 bridged
# from 10-08) = 0 -> red '$0.00 est', no px (est: as 48c).
echo '{"grants":[{"amount":9.29,"granted":"2026-10-01","expires":"2026-10-21"}]}' > "$h/credit/zero.json"
raw=$(cr_render px-zero 2026-10-08T00:00:00Z "$h/credit/zero.json" "${px_key[@]}" <<< 0)
out=$(strip <<< "$raw")
grep -qF 'platform.claude.com $0.00 est · ' <<< "$out" && grep -qF $'\x1b[31m$0.00 est\x1b[0m' <<< "$raw" \
    && ! grep -qE '~|px' <<< "$out" \
    && ok "api-key lane provider-exact zero: red '\$0.00 est', no px" || bad "api-key provider-exact zero: $out"
# 48c4. API-key lane, keyed, SYG_CREDIT_SETTLE_DAYS=0: the settle check off -> the bare
# '$189.71 (exp 10-21, 13d)', no est (mirrors fleet 48a's N=0 render; the default-N
# rows 48c-48c3 above carry the settle-window est semantics).
raw=$(cr_render px-ok0 2026-10-08T00:00:00Z "$h/credit/grants.json" "${px_key[@]}" SYG_CREDIT_SETTLE_DAYS=0 <<< 1.00)
out=$(strip <<< "$raw")
grep -qF 'platform.claude.com $189.71 (exp 10-21, 13d)' <<< "$out" && grep -qF "$anth_label"$' \x1b[32m$189.71\x1b[0m' <<< "$raw" \
    && ! grep -qE '~|px| est' <<< "$out" \
    && ok "api-key lane provider-exact (SETTLE_DAYS=0): bare '\$189.71 (exp 10-21, 13d)', no est, no px" || bad "api-key provider-exact N=0: $out"
# 48d. Provider failure (the mock answers 401): the estimate shapes return. A fresh
# cache dir, so neither api-credit's live-sum cache nor the balance cache answers.
echo 401 > "$h/cr/mode"
hits0=$(wc -l < "$h/cr/hits.log")
out_c=$(strip <<< "$(cr_render px-fail 2026-10-08T00:00:00Z "$h/credit/grants.json" "${px_key[@]}" XDG_CACHE_HOME="$h/cache-fail" <<< 1.00)")
hits1=$(wc -l < "$h/cr/hits.log")
grep -qF 'platform.claude.com $199.00 est (exp 10-21, 13d)' <<< "$out_c" \
    && [ "$hits1" -gt "$hits0" ] \
    && ok "provider failure: the fetch is attempted and the API-key lane falls back to the estimate ('\$199.00 est (exp 10-21, 13d)')" \
    || bad "provider failure fallback: api-key '$out_c' / hits $hits0 -> $hits1"
echo ok > "$h/cr/mode"

# 70-79. Statusline asks (TASK-520..523): the age word on a stale credit figure (A), the opt-in
# label colour (B), the critical mark (C), the narrow-width version drop (D), the credit-lane
# pin (E) and the week figure from the fresh usage cache (F). `nr JSON VAR=value ...` renders
# JSON with the new knobs scrubbed (the later VAR=value assignments win) and the week figure
# pinned to the stdin unless a row passes SYG_STATUSLINE_WEEK_SOURCE=auto.
jq 'del(.env.ANTHROPIC_BASE_URL)' "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"
rm -f "$h/.claude/.credentials.json"
esc=$'\x1b'
nr() {
    local json=$1; shift
    printf '%s' "$json" | env "${scrub_env[@]}" \
        SYG_STATUSLINE_WEEK_SOURCE=stdin "$@" bash "$SL"
}
plan_in() { # five-hour-pct week-pct [week-reset-epoch] [extra jq filter]
    jq -c --argjson a "$1" --argjson w "$2" --argjson wr "${3:-1791093600}" \
        '{rate_limits:{five_hour:{used_percentage:$a,resets_at:1790790548},seven_day:{used_percentage:$w,resets_at:$wr}},context_window:{current_usage:{input_tokens:1000}},model:{display_name:"X"},cwd:"/tmp"} | '"${4:-.}" <<< null
}
stamp_of() { # epoch: the age word's stamp, HH:MM today else weekday HH:MM (render_windows' convention)
    if [ "$(date -d "@$1" +%F)" = "$(date +%F)" ]; then date -d "@$1" +%H:%M; else date -d "@$1" '+%a %H:%M'; fi
}
# A. Age word. Ledger-estimate rows age by the ledger file's mtime (plain `touch -d`).
cr_old=$(( $(date +%s) - 7200 )); cr_old_stamp=$(stamp_of "$cr_old")
touch "$h/credit/fixed.jsonl"
raw=$(apik); out=$(strip <<< "$raw")
grep -qF 'platform.claude.com $187.50 est (exp 10-21, 13d) · ' <<< "$out" && ! grep -qF 'as of' <<< "$out" \
    && ok "credit age: keyless estimate with a fresh ledger carries no age word" || bad "credit age keyless fresh: $out"
touch -d "@$cr_old" "$h/credit/fixed.jsonl"
raw=$(apik); out=$(strip <<< "$raw")
grep -qF "platform.claude.com \$187.50 est (exp 10-21, 13d) as of $cr_old_stamp · " <<< "$out" \
    && grep -qF "${esc}[90mas of $cr_old_stamp${esc}[0m" <<< "$raw" \
    && ok "credit age: keyless estimate with a 2h-old ledger -> gray 'as of <stamp>' after the whole segment" || bad "credit age keyless stale: $out"
# The other three shapes (spent-only, over, \$0.00) take the same word, as the 2h-old ledger stays.
echo '{"grants":[{"amount":12.5,"granted":"2026-10-01"}]}' > "$h/credit/exact.json"
shape_ok=1
for shape in "nogrants|" "over|$h/credit/small.json" "zero|$h/credit/exact.json"; do
    g=${shape#*|}
    out=$(strip <<< "$(lane ANTHROPIC_API_KEY=sk-probe SYG_CREDIT_LEDGER="$h/credit/fixed.jsonl" SYG_CREDIT_NOW=2026-10-08T00:00:00Z ${g:+SYG_CREDIT_GRANTS="$g"})")
    grep -qF "as of $cr_old_stamp · " <<< "$out" || { shape_ok=0; echo "  shape ${shape%%|*}: $out"; }
done
[ "$shape_ok" = 1 ] \
    && ok "credit age: spent-only, over and \$0.00 shapes carry the age word too" || bad "credit age shapes"
out=$(strip <<< "$(apik SYG_STATUSLINE_CREDIT_STALE_MIN=0)")
grep -qF 'as of' <<< "$out" && bad "credit age knob 0: $out" || ok "credit age: SYG_STATUSLINE_CREDIT_STALE_MIN=0 turns the word off"
out=$(strip <<< "$(apik SYG_STATUSLINE_CREDIT_STALE_MIN=300)")
grep -qF 'as of' <<< "$out" && bad "credit age under threshold: $out" || ok "credit age: a 2h-old ledger under a 300-minute threshold carries no word"
out=$(strip <<< "$(apik SYG_STATUSLINE_CREDIT_STALE_MIN=zzz)")
grep -qF "as of $cr_old_stamp" <<< "$out" && ok "credit age: a non-numeric threshold falls back to 30 minutes" || bad "credit age non-numeric: $out"
# A zero-padded threshold is decimal (030 = 30, not octal 24; 08 is no arithmetic error).
cr_err="$h/credit/thr.err"
touch -d '25 minutes ago' "$h/credit/fixed.jsonl"
out=$(strip <<< "$(apik SYG_STATUSLINE_CREDIT_STALE_MIN=030 2>"$cr_err")")
touch -d '35 minutes ago' "$h/credit/fixed.jsonl"
out2=$(strip <<< "$(apik SYG_STATUSLINE_CREDIT_STALE_MIN=030 2>>"$cr_err")")
! grep -qF 'as of' <<< "$out" && grep -qF 'as of' <<< "$out2" \
    && ok "credit: a zero-padded threshold 030 reads as decimal 30" || bad "credit octal 030: [$out] / [$out2]"
touch -d "@$cr_old" "$h/credit/fixed.jsonl"
out=$(strip <<< "$(apik SYG_STATUSLINE_CREDIT_STALE_MIN=08 2>"$cr_err")")
grep -qF "as of $cr_old_stamp" <<< "$out" && ! grep -qF 'value too great' "$cr_err" \
    && ok "credit: a zero-padded threshold 08 shows the word for a 2h-old ledger with no arithmetic error" || bad "credit octal 08: [$out] $(cat "$cr_err")"
out=$(strip <<< "$(apik SYG_STATUSLINE_CREDIT_STALE_MIN=99999999999999999999 2>"$cr_err")")
grep -qF "as of $cr_old_stamp" <<< "$out" && [ ! -s "$cr_err" ] \
    && ok "credit: an over-long threshold value falls back to 30 minutes" || bad "credit over-long threshold: [$out] $(cat "$cr_err")"
# Age word date form: weekday within 6 days, MM-DD HH:MM beyond.
cr_2d=$(( $(date +%s) - 2*86400 )); touch -d "@$cr_2d" "$h/credit/fixed.jsonl"
out=$(strip <<< "$(apik)")
grep -qF "as of $(date -d "@$cr_2d" '+%a %H:%M') " <<< "$out" \
    && ok "credit age: a 2-day-old ledger keeps the weekday form" || bad "credit age 2d: $out"
cr_10d=$(( $(date +%s) - 10*86400 )); touch -d "@$cr_10d" "$h/credit/fixed.jsonl"
out=$(strip <<< "$(apik)")
grep -qF "as of $(date -d "@$cr_10d" '+%m-%d %H:%M') " <<< "$out" && ! grep -qF "as of $(date -d "@$cr_10d" '+%a %H:%M')" <<< "$out" \
    && ok "credit age: a 10-day-old ledger prints a date, not a weekday" || bad "credit age 10d: $out"
touch -d '+2 days' "$h/credit/fixed.jsonl"
out=$(strip <<< "$(apik)")
grep -qF 'as of' <<< "$out" && bad "credit age future: $out" || ok "credit age: a future ledger mtime renders no word and no error"
touch "$h/credit/fixed.jsonl"
# Keyed: a fresh provider sum carries no word even with an old ledger; a stale-served one ages by provider_fetched_at.
touch -d "@$cr_old" "$h/credit/fixed.jsonl"
out=$(strip <<< "$(apik "${px_key[@]}" SYG_CREDIT_SETTLE_DAYS=0)")
grep -qF 'platform.claude.com $190.71 (exp 10-21, 13d) · ' <<< "$out" && ! grep -qF 'as of' <<< "$out" \
    && ok "credit age: a fresh provider sum carries no word (old ledger ignored)" || bad "credit age keyed fresh: $out"
echo 401 > "$h/cr/mode"
touch "$h/credit/fixed.jsonl"
raw=$(apik "${px_key[@]}" SYG_CREDIT_SETTLE_DAYS=0 SYG_CREDIT_NOW=2026-10-08T00:10:00Z); out=$(strip <<< "$raw")
fetched_stamp=$(date -d 2026-10-08T00:00:00Z '+%m-%d %H:%M')  # months old: the date form
grep -qF "as of $fetched_stamp · " <<< "$out" && grep -qE 'platform\.claude\.com \$190\.71 \(exp 10-21, [0-9]+d\) as of' <<< "$out" \
    && ok "credit age: a stale-served provider sum ages by provider_fetched_at ('as of $fetched_stamp', fresh ledger ignored)" || bad "credit age keyed stale: $out"
echo ok > "$h/cr/mode"
# An unparsable provider_fetched_at (planted in the balance cache under the live key): no word, no error.
apik "${px_key[@]}" SYG_CREDIT_SETTLE_DAYS=0 >/dev/null
{ head -n 1 "$cr_cache"; echo '{"live_grants":1,"remaining_usd":123.45,"estimate":true,"provider_stale":true,"provider_fetched_at":"not-a-date"}'; } > "$cr_cache.new" && mv "$cr_cache.new" "$cr_cache"
out=$(strip <<< "$(apik "${px_key[@]}" SYG_CREDIT_SETTLE_DAYS=0)")
grep -qF 'platform.claude.com $123.45 est' <<< "$out" && ! grep -qF 'as of' <<< "$out" \
    && ok "credit age: an unparsable provider_fetched_at renders no word" || bad "credit age unparsable: $out"
touch "$h/credit/fixed.jsonl"
rm -f "$cr_cache"

# B. Label colour (opt-in).
b_in=$(plan_in 50 56 1791093600 '.effort = {level: "high"}')
raw=$(nr "$b_in"); out_unset=$raw
! grep -qF "${esc}[38;2;208;208;208m" <<< "$raw" && grep -qF "claude.ai${esc}[0m 5h: " <<< "$raw" && grep -qF "${esc}[0m⚡high${esc}[0m" <<< "$raw" \
    && grep -qF "session${esc}[0m \$0.00" <<< "$raw" \
    && ok "label colour: unset leaves the default-colour labels as before" || bad "label colour unset: $raw"
raw=$(nr "$b_in" SYG_STATUSLINE_LABEL_COLOR=d0d0d0)
lc="${esc}[38;2;208;208;208m"
grep -qF "${lc}5h:${esc}[0m ${esc}[33m50%" <<< "$raw" && grep -qF "${lc}wk:${esc}[0m ${esc}[33m56%" <<< "$raw" \
    && grep -qF "${lc}⚡high${esc}[0m" <<< "$raw" && grep -qF "${lc}session${esc}[0m ${lc}\$0.00${esc}[0m" <<< "$raw" \
    && ok "label colour: d0d0d0 colours 5h:, wk:, the effort mark and session; the figures keep their traffic light" || bad "label colour d0d0d0: $raw"
raw=$(nr "$(plan_in 50 56 1791093600 '.effort = {level: "max"} | .cost = {total_cost_usd: 60}')" SYG_STATUSLINE_LABEL_COLOR=D0D0D0)
grep -qF "${esc}[35m⚡max" <<< "$raw" && grep -qF "${esc}[33msession${esc}[0m ${esc}[33m\$60.00" <<< "$raw" && ! grep -qF "${lc}⚡" <<< "$raw" && ! grep -qF "${lc}session" <<< "$raw" \
    && ok "label colour: magenta effort and yellow session cost are not overridden" || bad "label colour states: $raw"
bad_lc=0
for v in 1 zzz d0d0d d0d0d0d '#d0d0d0' ''; do
    raw=$(nr "$b_in" SYG_STATUSLINE_LABEL_COLOR="$v")
    [ "$raw" = "$out_unset" ] || { bad_lc=1; echo "  value [$v] changed the bytes"; }
done
[ "$bad_lc" = 0 ] && ok "label colour: 1, zzz, 5 or 7 digits, a leading # and empty are off (bytes identical to unset)" || bad "label colour invalid values"

# C. Critical mark (default on).
raw=$(nr "$(plan_in 79 87)")
grep -qF "5h: ${esc}[33m79%${esc}[0m" <<< "$raw" && ! grep -qF '79%!' <<< "$raw" \
    && ok "critical mark: 79% stays unmarked" || bad "critical mark 79: $raw"
raw=$(nr "$(plan_in 80 87)"); out=$(strip <<< "$raw")
grep -qF "5h: ${esc}[31m${esc}[1m80%!${esc}[0m" <<< "$raw" && grep -qF "${esc}[0m wk: ${esc}[31m${esc}[1m87%!${esc}[0m" <<< "$raw" && grep -qF '5h: 80%! (→' <<< "$out" \
    && ok "critical mark: 80% renders bold with a bang" || bad "critical mark 80: $raw"
grep -qF "wk: ${esc}[31m${esc}[1m87%!${esc}[0m" <<< "$raw" \
    && ok "critical mark: 87% renders bold with a bang" || bad "critical mark 87: $raw"
raw=$(nr "$(plan_in 80 87)" SYG_STATUSLINE_CRITICAL_MARK=0); out=$(strip <<< "$raw")
grep -qF "wk: ${esc}[31m87%${esc}[0m" <<< "$raw" && ! grep -qF '!' <<< "$out" && ! grep -qF "${esc}[1m87%" <<< "$raw" \
    && ok "critical mark: SYG_STATUSLINE_CRITICAL_MARK=0 turns it off" || bad "critical mark off: $raw"
printf '{"five_hour_pct":95,"week_pct":59,"five_hour_reset_at":1790790548,"week_reset_at":1791340578}' > "$h/cache/claude-statusline/zai-usage.json"
raw=$(nr "$lane_in" ANTHROPIC_BASE_URL=https://api.z.ai/api/anthropic); out=$(strip <<< "$raw")
grep -qF "${esc}[31m${esc}[1m95%!${esc}[0m" <<< "$raw" && grep -qF 'z.ai 5h: 95%! (→' <<< "$out" && grep -qF "wk: ${esc}[33m59%${esc}[0m" <<< "$raw" \
    && ok "critical mark: a z.ai render at 95% is marked, 59% is not" || bad "critical mark z.ai: $raw"
raw=$(nr "$(jq -c '.context_window.used_percentage = 90 | .session_id = "crit-ctx"' <<< "$lane_in")")
grep -qF "${esc}[31m90%${esc}[0m" <<< "$raw" && ! grep -qF '90%!' <<< "$raw" \
    && ok "critical mark: the context percentage is not marked" || bad "critical mark context: $raw"
# The fable cap takes the same mark (shared crit_mark helper, same threshold and off switch).
fb_uc="$h/cache/claude-statusline/usage.json"; cp -p "$fb_uc" "$h/fb-uc.aside" 2>/dev/null || rm -f "$h/fb-uc.aside"
fb_set() { printf '{"limits":[{"kind":"weekly_scoped","percent":%s,"scope":{"model":{"display_name":"Fable"}}}]}' "$1" > "$fb_uc"; touch "$fb_uc"; }
fb_set 79; raw=$(nr "$(plan_in 50 56)")
grep -qF "fable: ${esc}[0m${esc}[33m79%${esc}[0m" <<< "$raw" && ! grep -qF '79%!' <<< "$raw" \
    && ok "critical mark: the fable cap at 79% stays unmarked" || bad "critical mark fable 79: $raw"
fb_set 80; raw=$(nr "$(plan_in 50 56)")
grep -qF "fable: ${esc}[0m${esc}[31m${esc}[1m80%!${esc}[0m" <<< "$raw" \
    && ok "critical mark: the fable cap at 80% or more renders bold with a bang" || bad "critical mark fable 80: $raw"
fb_set 89; raw=$(nr "$(plan_in 50 56)")
grep -qF "fable: ${esc}[0m${esc}[31m${esc}[1m89%!${esc}[0m" <<< "$raw" \
    && ok "critical mark: the fable cap at 89% renders bold with a bang" || bad "critical mark fable 89: $raw"
raw=$(nr "$(plan_in 50 56)" SYG_STATUSLINE_CRITICAL_MARK=0)
grep -qF "fable: ${esc}[0m${esc}[31m89%${esc}[0m" <<< "$raw" && ! grep -qF '89%!' <<< "$raw" \
    && ok "critical mark: SYG_STATUSLINE_CRITICAL_MARK=0 leaves the fable cap unmarked" || bad "critical mark fable off: $raw"
# TASK-602: the fable label takes the opt-in label colour like 5h: and wk:; unset keeps the gray bytes.
fb_set 50
raw=$(nr "$(plan_in 50 56)" SYG_STATUSLINE_LABEL_COLOR=d0d0d0)
grep -qF "${lc}fable: ${esc}[0m${esc}[33m50%${esc}[0m" <<< "$raw" && ! grep -qF "${esc}[90mfable:" <<< "$raw" \
    && ok "label colour: d0d0d0 colours the fable label; its figure keeps the traffic light" || bad "label colour fable set: $raw"
raw=$(nr "$(plan_in 50 56)")
grep -qF "${esc}[90mfable: ${esc}[0m${esc}[33m50%${esc}[0m" <<< "$raw" && ! grep -qF "${lc}fable" <<< "$raw" \
    && ok "label colour: unset leaves the fable label gray" || bad "label colour fable unset: $raw"
if [ -f "$h/fb-uc.aside" ]; then mv "$h/fb-uc.aside" "$fb_uc"; else rm -f "$fb_uc"; fi
rm -f "$h/cache/claude-statusline/zai-usage.json"

# D. Narrow-width version drop (opt-in). A fixture install, manifest and staged-versions dir.
mkdir -p "$h/vd/versions" && touch "$h/vd/versions/2.1.286"
printf '{"plugins":{"seyag@example-market":[{"installPath":"%s/.claude/plugins/cache/example-market/seyag/0.3.18"}]}}' "$h" > "$h/vd/installed.json"
printf '{"version":"0.3.18"}' > "$h/vd/manifest-calm.json"
printf '{"version":"0.3.19"}' > "$h/vd/manifest-nudge.json"
d_in=$(plan_in 50 56 1791093600 '.version = "2.1.286"')
d_env=(CLAUDE_VERSIONS_DIR="$h/vd/versions" CLAUDE_PLUGIN_REGISTRY="$h/vd/installed.json" SYG_PLUGIN_MANIFEST="$h/vd/manifest-calm.json")
out=$(strip <<< "$(nr "$d_in" "${d_env[@]}" COLUMNS=90 SYG_STATUSLINE_VERSION_MIN_COLUMNS=100)")
! grep -qE 'CC:|SYG:' <<< "$out" && grep -qF '▲0/▼0' <<< "$out" \
    && ok "version drop: COLUMNS 90 under a minimum of 100 drops the CC and SYG blocks" || bad "version drop narrow: $out"
out=$(strip <<< "$(nr "$d_in" "${d_env[@]}" COLUMNS=120 SYG_STATUSLINE_VERSION_MIN_COLUMNS=100)")
grep -qF 'CC: 2.1.286 SYG: 0.3.18' <<< "$out" \
    && ok "version drop: COLUMNS 120 over the minimum keeps both blocks" || bad "version drop wide: $out"
out=$(strip <<< "$(nr "$d_in" "${d_env[@]}" COLUMNS=90)")
grep -qF 'CC: 2.1.286 SYG: 0.3.18' <<< "$out" \
    && ok "version drop: the knob unset never drops" || bad "version drop unset: $out"
out=$(strip <<< "$(nr "$d_in" "${d_env[@]}" SYG_STATUSLINE_VERSION_MIN_COLUMNS=100)")
grep -qF 'CC: 2.1.286 SYG: 0.3.18' <<< "$out" && ok "version drop: COLUMNS unset never drops" || bad "version drop no columns: $out"
out=$(strip <<< "$(nr "$d_in" "${d_env[@]}" COLUMNS=abc SYG_STATUSLINE_VERSION_MIN_COLUMNS=100)")
out2=$(strip <<< "$(nr "$d_in" "${d_env[@]}" COLUMNS=90 SYG_STATUSLINE_VERSION_MIN_COLUMNS=abc)")
grep -qF 'CC: 2.1.286 SYG: 0.3.18' <<< "$out" && grep -qF 'CC: 2.1.286 SYG: 0.3.18' <<< "$out2" \
    && ok "version drop: a non-numeric COLUMNS or minimum never drops" || bad "version drop non-numeric: $out / $out2"
vd_err="$h/vd/over.err"
out=$(strip <<< "$(nr "$d_in" "${d_env[@]}" COLUMNS=90 SYG_STATUSLINE_VERSION_MIN_COLUMNS=99999999999999999999 2>"$vd_err")")
grep -qF 'CC: 2.1.286 SYG: 0.3.18' <<< "$out" && [ ! -s "$vd_err" ] \
    && ok "version drop: an over-long minimum never drops and prints no arithmetic error" || bad "version drop over-long: $out $(cat "$vd_err")"
touch "$h/vd/versions/2.1.287"
raw=$(nr "$d_in" "${d_env[@]}" COLUMNS=90 SYG_STATUSLINE_VERSION_MIN_COLUMNS=100); out=$(strip <<< "$raw")
grep -qF "${esc}[33mCC: 2.1.286⬆${esc}[0m" <<< "$raw" && ! grep -qF 'SYG:' <<< "$out" && [[ "$out" == *'▲0/▼0 · CC: 2.1.286⬆' ]] \
    && ok "version drop: a pending CC update nudge survives at COLUMNS 90, the calm SYG block drops, the line is well-formed" || bad "version drop CC nudge: $out"
rm -f "$h/vd/versions/2.1.287"
raw=$(nr "$d_in" "${d_env[@]}" SYG_PLUGIN_MANIFEST="$h/vd/manifest-nudge.json" COLUMNS=90 SYG_STATUSLINE_VERSION_MIN_COLUMNS=100); out=$(strip <<< "$raw")
grep -qF "${esc}[33mSYG: 0.3.18⬆${esc}[0m" <<< "$raw" && ! grep -qF 'CC:' <<< "$out" && [[ "$out" == *'▲0/▼0 · SYG: 0.3.18⬆' ]] \
    && ok "version drop: a pending SYG update nudge survives at COLUMNS 90, the calm CC block drops, the line is well-formed" || bad "version drop SYG nudge: $out"
touch "$h/vd/versions/2.1.287"
out=$(strip <<< "$(nr "$d_in" "${d_env[@]}" SYG_PLUGIN_MANIFEST="$h/vd/manifest-nudge.json" COLUMNS=90 SYG_STATUSLINE_VERSION_MIN_COLUMNS=100)")
[[ "$out" == *'▲0/▼0 · CC: 2.1.286⬆ SYG: 0.3.18⬆' ]] \
    && ok "version drop: both nudges survive at COLUMNS 90, joined by the single space" || bad "version drop both nudges: $out"
rm -f "$h/vd/versions/2.1.287"

# E. Credit lane pin: SYG_CREDIT_WHEN decides the lane; a session that cannot spend the credit omits it.
out=$(strip <<< "$(credit_lane "$h/credit/grants.json" SYG_CREDIT_WHEN=MY_ROUTE=metered MY_ROUTE=metered)")
grep -qF 'platform.claude.com $187.50 est' <<< "$out" \
    && ok "credit: SYG_CREDIT_WHEN match renders the credit figure" || bad "credit WHEN match: $out"
raw=$(credit_lane "$h/credit/grants.json" SYG_CREDIT_WHEN=MY_ROUTE=metered MY_ROUTE=other ANTHROPIC_API_KEY=sk-probe); out=$(strip <<< "$raw")
grep -qF "$plan_label 5h:" <<< "$raw" && ! grep -qE '\$[0-9]+\.[0-9]{2} (est|spent)|187|platform\.claude\.com' <<< "$out" && ! grep -q ' est' <<< "$out" \
    && ok "credit: SYG_CREDIT_WHEN mismatch with a key renders no credit figure" || bad "credit WHEN mismatch: $out"

# F. Week figure from the fresh usage cache (plan lane).
uc="$h/cache/claude-statusline/usage.json"
cp -p "$uc" "$uc.aside" 2>/dev/null || true
wk_cache() { # percent [resets_at] [age-spec for touch -d]
    jq -nc --argjson p "$1" --arg r "${2:-2026-12-24T18:30:00+00:00}" \
        '{limits:[{kind:"weekly_all",percent:$p,resets_at:$r},{kind:"weekly_scoped",percent:89,scope:{model:{display_name:"Fable"}}}]}' > "$uc"
    touch -d "${3:-now}" "$uc"
}
cache_stamp=$(date -d 2026-12-24T18:30:00+00:00 '+%a %H:%M'); stdin_stamp=$(date -d @1791093600 '+%a %H:%M')
f_in=$(plan_in 50 85)
wk_cache 87
out=$(strip <<< "$(nr "$f_in" SYG_STATUSLINE_WEEK_SOURCE=auto)")
grep -qF "wk: 87%! (→$cache_stamp)" <<< "$out" && ! grep -qF '85%' <<< "$out" \
    && ok "week: fresh usage cache wins over stale stdin figure" || bad "week cache wins: $out"
wk_cache 87 2026-12-24T18:30:00+00:00 '20 minutes ago'
out=$(strip <<< "$(nr "$f_in" SYG_STATUSLINE_WEEK_SOURCE=auto)")
grep -qF "wk: 87%! (→$cache_stamp)" <<< "$out" \
    && ok "week: a 20-minute-old cache (a rate-limited refresh) still wins by default" || bad "week 20-minute cache: $out"
wk_cache 87 2026-12-24T18:30:00+00:00 '40 minutes ago'
out=$(strip <<< "$(nr "$f_in" SYG_STATUSLINE_WEEK_SOURCE=auto)")
grep -qF "wk: 85%! (→$stdin_stamp)" <<< "$out" \
    && ok "week: a cache older than the max age leaves the stdin figure" || bad "week old cache: $out"
out=$(strip <<< "$(nr "$f_in" SYG_STATUSLINE_WEEK_SOURCE=auto SYG_STATUSLINE_WEEK_CACHE_MAX_AGE=3600)")
grep -qF "wk: 87%! (→$cache_stamp)" <<< "$out" \
    && ok "week: SYG_STATUSLINE_WEEK_CACHE_MAX_AGE=3600 accepts a 40-minute-old cache" || bad "week max age knob: $out"
wk_cache 87 2026-12-24T18:30:00+00:00 '40 minutes ago'
wk_err="$h/wk-over.err"
out=$(strip <<< "$(nr "$f_in" SYG_STATUSLINE_WEEK_SOURCE=auto SYG_STATUSLINE_WEEK_CACHE_MAX_AGE=99999999999999999999 2>"$wk_err")")
grep -qF "wk: 85%! (→$stdin_stamp)" <<< "$out" && [ ! -s "$wk_err" ] \
    && ok "week: an over-long max age falls back to 1800 seconds" || bad "week over-long max age: $out $(cat "$wk_err")"
wk_cache 87
out=$(strip <<< "$(nr "$f_in" SYG_STATUSLINE_WEEK_SOURCE=stdin)")
grep -qF "wk: 85%! (→$stdin_stamp)" <<< "$out" \
    && ok "week: SYG_STATUSLINE_WEEK_SOURCE=stdin keeps the stdin figure over a fresh cache" || bad "week source stdin: $out"
printf '{"limits":[{"kind":"weekly_scoped","percent":89,"scope":{"model":{"display_name":"Fable"}}}]}' > "$uc"; touch "$uc"
out=$(strip <<< "$(nr "$f_in" SYG_STATUSLINE_WEEK_SOURCE=auto)")
grep -qF "wk: 85%! (→$stdin_stamp)" <<< "$out" && grep -qF 'fable: 89%' <<< "$out" \
    && ok "week: a cache without weekly_all leaves the stdin figure (the fable cap still reads)" || bad "week no weekly_all: $out"
wk_cache 87 garbage
out=$(strip <<< "$(nr "$f_in" SYG_STATUSLINE_WEEK_SOURCE=auto)")
grep -qF "wk: 87%! (→$stdin_stamp)" <<< "$out" \
    && ok "week: an unparsable resets_at keeps the stdin reset arrow" || bad "week bad reset: $out"
wk_cache 87
out=$(strip <<< "$(nr "$f_in" SYG_STATUSLINE_WEEK_SOURCE=auto)")
grep -qF "(→$cache_stamp)" <<< "$out" && ! grep -qF "(→$stdin_stamp)" <<< "$out" \
    && ok "week: the reset arrow follows the cache's resets_at" || bad "week reset arrow: $out"
printf '{"limits":[{"kind":"weekly_all","percent":100,"resets_at":"2026-12-24T18:30:00+00:00"}],"extra_usage":{"is_enabled":true,"spend_limit_reached":true,"disabled_reason":null}}' > "$uc"; touch "$uc"
out=$(strip <<< "$(nr "$f_in" SYG_STATUSLINE_WEEK_SOURCE=auto)")
out2=$(strip <<< "$(nr "$f_in")")
grep -qF 'extra: off' <<< "$out" && ! grep -qF 'extra:' <<< "$out2" \
    && ok "week: the maxed-week extra segment follows the cache figure (stdin 85 alone shows none)" || bad "week extra maxed: [$out] / [$out2]"
# The cache never replaces a newer stdin figure (the week's percent only rises within a week).
wk_cache 85
out=$(strip <<< "$(nr "$(plan_in 50 86 "$(date -d 2026-12-24T18:30:00+00:00 +%s)")" SYG_STATUSLINE_WEEK_SOURCE=auto)")
grep -qF 'wk: 86%!' <<< "$out" && ! grep -qF '85%' <<< "$out" \
    && ok "week: a stale cache behind a newer stdin figure leaves stdin" || bad "week stale cache: $out"
wk_cache 87
out=$(strip <<< "$(nr "$(plan_in 50 85 "$(date -d 2026-12-24T18:30:00+00:00 +%s)")" SYG_STATUSLINE_WEEK_SOURCE=auto)")
grep -qF 'wk: 87%!' <<< "$out" \
    && ok "week: a cache ahead of stdin in the same week wins" || bad "week same-week cache ahead: $out"
wk_cache 2 2026-12-31T18:30:00+00:00
out=$(strip <<< "$(nr "$(plan_in 50 99 "$(date -d 2026-12-24T18:30:00+00:00 +%s)")" SYG_STATUSLINE_WEEK_SOURCE=auto)")
grep -qF 'wk: 2%' <<< "$out" && ! grep -qF '99%' <<< "$out" \
    && ok "week: a later cache reset (new week) wins over a higher stale stdin figure" || bad "week new week: $out"
wk_cache 85 ""
jq -c '.limits[0] |= del(.resets_at)' "$uc" > "$uc.new" && mv "$uc.new" "$uc"
out=$(strip <<< "$(nr "$(plan_in 50 86 null 'del(.rate_limits.seven_day.resets_at)')" SYG_STATUSLINE_WEEK_SOURCE=auto)")
grep -qF 'wk: 86%!' <<< "$out" && ! grep -qF '85%' <<< "$out" \
    && ok "week: with no reset epoch anywhere a cache behind stdin leaves stdin" || bad "week no resets: $out"
wk_cache 40
out=$(strip <<< "$(nr "$(plan_in 50 0 null 'del(.rate_limits.seven_day)')" SYG_STATUSLINE_WEEK_SOURCE=auto)")
grep -qF 'wk: 40%' <<< "$out" \
    && ok "week: an empty stdin week figure takes the cache" || bad "week stdin empty: $out"
wk_cache 87
out=$(strip <<< "$(nr "$(jq -c 'del(.rate_limits)' <<< "$f_in")" SYG_STATUSLINE_WEEK_SOURCE=auto)")
grep -qF 'claude.ai' <<< "$out" && ! grep -qF 'wk:' <<< "$out" && ! grep -qF '87%' <<< "$out" \
    && ok "week source: no rate limits in the input -> the label alone, even with a fresh cache" \
    || bad "week source without rate limits: $out"
rm -f "$uc"; [ -e "$uc.aside" ] && mv "$uc.aside" "$uc"

# 49. Precedence: settings.json says z.ai, the process env says OpenRouter, no
# rate_limits in the input. Both set and conflicting: the env must win.
route_zai
lane_in_save=$lane_in
lane_in='{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}'
raw=$(OPENROUTER_CREDITS_URL="file://$h/missing-credits.json" lane ANTHROPIC_BASE_URL=https://openrouter.ai/api/v1); out=$(strip <<< "$raw")
lane_in=$lane_in_save
grep -q 'openrouter\.ai' <<< "$out" && ! grep -q 'z\.ai' <<< "$out" && ! grep -q '5h:' <<< "$out" \
    && ok "precedence: env OpenRouter URL beats settings.json z.ai with both set, no rate_limits" || bad "precedence: $out"

# 50. Env token: the OpenRouter balance renders from a process-env
# ANTHROPIC_AUTH_TOKEN when settings.json carries none (a --settings overlay
# session). Warm cache, so no network.
printf '{"env":{"ANTHROPIC_BASE_URL":"https://openrouter.ai/api/v1"}}' > "$h/.claude/settings.json"
printf '{"data":{"total_credits":20,"total_usage":5}}' > "$h/cache/claude-statusline/or-credits.json"
touch "$h/cache/claude-statusline/or-credits.json"
raw=$(PROBE_AUTH_TOKEN=dummy-probe-token OPENROUTER_CREDITS_URL="file://$h/missing-credits.json" render '{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}')
out=$(strip <<< "$raw")
grep -Eq 'openrouter\.ai \$15\.00' <<< "$out" \
    && ok "env token: OpenRouter balance renders from the process-env token" || bad "env token: $out"
printf '{"env":{"ANTHROPIC_AUTH_TOKEN":"dummy-probe-token"},"modelSettings":{"glm-5.3":{"effortLevel":"high"},"glm-5.3-flash":{"effortLevel":"max"},"claude-opus-5-5":{"effortLevel":"high"}}}' > "$h/.claude/settings.json"

# 51-56. Narrow-terminal wrap: under SYG_STATUSLINE_WRAP_COLUMNS the line re-flows
# into rows at segment boundaries; wide, unset-setting and unset-width stay one
# line. The width reaches the script only through the PROBE_* variables.
route_anthropic
jq 'del(.env.ANTHROPIC_BASE_URL)' "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"
out=$(strip <<< "$(PROBE_COLUMNS=90 PROBE_WRAP=120 render "$lane_in")")
rest=$(tail -n +2 <<< "$out")
wide=0
while IFS= read -r r; do [ "$(char_len "$r")" -le 90 ] || wide=1; done <<< "$out"
[ "$(wc -l <<< "$out")" -ge 2 ] && grep -Eq '^[0-9]+%' <<< "$(head -n 1 <<< "$out")" \
    && grep -qF '/tmp/' <<< "$rest" && ! grep -q '^$' <<< "$out" && [ "$wide" = 0 ] \
    && ok "wrap W1: COLUMNS under the setting -> rows, context leads row 1, dir on a later row, none empty, rows fit the budget" || bad "wrap W1: $out"
out=$(strip <<< "$(PROBE_COLUMNS=200 PROBE_WRAP=120 render "$lane_in")")
[ "$(wc -l <<< "$out")" = 1 ] && ok "wrap W2: COLUMNS above the setting -> one line" || bad "wrap W2: $out"
out=$(strip <<< "$(PROBE_COLUMNS=110 render "$lane_in")")
[ "$(wc -l <<< "$out")" = 1 ] && ok "wrap W3: setting unset -> one line" || bad "wrap W3: $out"
out=$(strip <<< "$(PROBE_WRAP=120 render "$lane_in")")
[ "$(wc -l <<< "$out")" = 1 ] && ok "wrap W4: width unset -> one line" || bad "wrap W4: $out"
# W5: the fixture line is 120 visible columns (the fable cap carries its bang);
# COLUMNS=127 is under the setting (150) yet above the line, so one line.
out=$(strip <<< "$(PROBE_COLUMNS=127 PROBE_WRAP=150 render "$lane_in")")
[ "$(wc -l <<< "$out")" = 1 ] && ok "wrap W5: width between the line and the setting -> one line" || bad "wrap W5: $out"
# W6: segment widths are 7, 1, 59, 13, 5, 5, 12 (3 per separator), so the
# cumulative row widths are 7, 11, 73, 89, 97, 105, 120. At a fit budget of
# 98 (PROBE_COLUMNS 103 minus the default margin 5) the greedy fill takes
# row 1 through "/tmp/" (97); "▲0/▼0" (would be 105) opens row 2.
out=$(strip <<< "$(PROBE_COLUMNS=103 PROBE_WRAP=120 render "$lane_in")")
row1=$(head -n 1 <<< "$out"); row2=$(tail -n 1 <<< "$out")
[ "$(wc -l <<< "$out")" = 2 ] && [[ "$row1" == *' · /tmp/' ]] && [[ "$row2" == '▲0/▼0'* ]] \
    && [ "$(char_len "$row1")" -le 98 ] && [ "$(char_len "$row2")" -le 98 ] \
    && ok "wrap W6: greedy split at a fit budget of 98 columns" || bad "wrap W6: $out"
# W7: a cwd far wider than the budget keeps its own row, untruncated.
long_dir=a-really-long-directory-name-that-exceeds-any-reasonable-budget
long_cwd_in='{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp/a-really-long-directory-name-that-exceeds-any-reasonable-budget"}'
out=$(strip <<< "$(PROBE_COLUMNS=40 PROBE_WRAP=120 render "$long_cwd_in")")
long_row=$(grep -F -- "$long_dir" <<< "$out" | head -n 1)
[ "$(wc -l <<< "$out")" -ge 2 ] && grep -qF -- "$long_dir" <<< "$out" && [ "$(char_len "$long_row")" -gt 40 ] \
    && ok "wrap W7: a segment wider than the budget keeps its own overflowing row, untruncated" || bad "wrap W7: $out"
# W8-W10: wrap on overflow. COLUMNS 200 is above the setting (160), yet a line wider
# than the fit budget (195) still wraps, so its tail (SYG, the last segment) is not
# cut at the right edge; a short line stays one row; the setting unset never wraps.
wide_in=$(jq -c --arg d "/tmp/a-directory-name-long-enough-to-push-the-whole-statusline-past-two-hundred-visible-columns" '.cwd = $d' <<< "$lane_in")
one=$(strip <<< "$(render "$wide_in")")
out=$(strip <<< "$(PROBE_COLUMNS=200 PROBE_WRAP=160 render "$wide_in")")
wide=0
while IFS= read -r r; do [ "$(char_len "$r")" -le 195 ] || wide=1; done <<< "$out"
one_len=$(char_len "$one")
[ "$(wc -l <<< "$one")" = 1 ] && [ "$one_len" -gt 195 ] && [ "$(wc -l <<< "$out")" -ge 2 ] \
    && [[ "$(tail -n 1 <<< "$out")" == *'SYG: '* ]] && [ "$wide" = 0 ] \
    && ok "wrap W8: a ${one_len}-column line with COLUMNS 200 over the setting 160 -> rows within the 195 budget, SYG on the last row" \
    || bad "wrap W8: width ${one_len}: $out"
out=$(strip <<< "$(PROBE_COLUMNS=200 PROBE_WRAP=160 render "$lane_in")")
[ "$(wc -l <<< "$out")" = 1 ] && ok "wrap W9: a line within the budget, COLUMNS over the setting -> one line" || bad "wrap W9: $out"
out=$(strip <<< "$(PROBE_COLUMNS=200 render "$wide_in")")
[ "$(wc -l <<< "$out")" = 1 ] && ok "wrap W10: setting unset, line over the budget -> one line (opt-in kept)" || bad "wrap W10: $out"
# W11: under a byte locale (LC_ALL=C through env), width still counts codepoints: the
# 120-column fixture fits the 122 budget (COLUMNS 127 over the setting 100) as one row,
# though its multibyte separators and arrows make it far more than 120 bytes.
out=$(strip <<< "$(PROBE_COLUMNS=127 PROBE_WRAP=100 lane LC_ALL=C)")
[ "$(wc -l <<< "$out")" = 1 ] && ok "wrap W11: LC_ALL=C, a fitting line -> one row (codepoints, not bytes)" || bad "wrap W11: $out"

# D1-D3. Debug suffix (SYG_STATUSLINE_DEBUG=1): the wrap gate's two inputs
# on the last row, after layout; off by default.
out=$(strip <<< "$(PROBE_DEBUG=1 render "$lane_in")")
grep -qF 'cols=' <<< "$out" && grep -qF 'wrap=off' <<< "$out" \
    && ok "debug D1: flag on, nothing set -> cols= and wrap=off" || bad "debug D1: $out"
out=$(strip <<< "$(PROBE_DEBUG=1 PROBE_COLUMNS=110 PROBE_WRAP=120 render "$lane_in")")
grep -qF 'cols=110 fit=105 wrap=120' <<< "$out" \
    && ok "debug D2: the suffix reports cols, fit and the setting" || bad "debug D2: $out"
out=$(strip <<< "$(render "$lane_in")")
! grep -qF 'cols=' <<< "$out" \
    && ok "debug D3: flag unset -> no suffix" || bad "debug D3: $out"
printf '{"env":{"ANTHROPIC_AUTH_TOKEN":"dummy-probe-token"},"modelSettings":{"glm-5.3":{"effortLevel":"high"},"glm-5.3-flash":{"effortLevel":"max"},"claude-opus-5-5":{"effortLevel":"high"}}}' > "$h/.claude/settings.json"

# E0-E8. Extra-usage segment (plan lane, beside the fable cap), from the same cached
# oauth/usage body the fable cap reads. The budget, toml-path and toggle vars are
# scrubbed from render()/lane() envs and re-added only through PROBE_EXTRA_BUDGET /
# PROBE_EXTRA_TOML / PROBE_EXTRA_TOGGLE: all three are exported or settable
# machine-side, so an ambient value must not
# leak into renders (an env prefix on render() lands inside the -u list).
route_anthropic
extra_wk='{"rate_limits":{"five_hour":{"used_percentage":83,"resets_at":1790790548},"seven_day":{"used_percentage":101,"resets_at":1791093600}},"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}'
extra_wklow=$(jq -c '.rate_limits.seven_day.used_percentage = 56' <<< "$extra_wk")
extra_cache() { # extra_cache <extra_usage obj> <spend.used obj or null>: plant the oauth cache, fresh
    jq -n --argjson x "$1" --argjson su "${2:-null}" \
        '{limits: [], extra_usage: $x} + (if $su == null then {} else {spend: {used: $su}} end)' \
        > "$h/cache/claude-statusline/usage.json"
    touch "$h/cache/claude-statusline/usage.json"
}
# E0. Opt-out toggle: SYG_STATUSLINE_EXTRA_USAGE=0 never renders the segment; the same
# render without it still shows the segment. Runs first on E1's planted cache shape, so
# the without-toggle half re-uses it before E1 re-plants.
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":null}' '{"currency":"USD","amount_minor":1234,"exponent":2}'
out=$(strip <<< "$(PROBE_EXTRA_BUDGET=50 PROBE_EXTRA_TOGGLE=0 render "$extra_wk")")
grep -q 'claude.ai 5h:' <<< "$out" && ! grep -q 'extra' <<< "$out" \
    && ok "extra: SYG_STATUSLINE_EXTRA_USAGE=0 -> segment absent, plan windows intact" || bad "extra toggle off: $out"
out=$(strip <<< "$(PROBE_EXTRA_BUDGET=50 render "$extra_wk")")
grep -qF 'extra: $37.66 left' <<< "$out" \
    && ok "extra: the same cache without the toggle still renders the segment" || bad "extra toggle unset: $out"
# E1. left: $12.34 spent of a $50 budget -> green '$37.66 left' (25% of the budget).
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":null}' '{"currency":"USD","amount_minor":1234,"exponent":2}'
raw=$(PROBE_EXTRA_BUDGET=50 render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF 'extra: $37.66 left' <<< "$out" && grep -qF $'\x1b[32m$37.66 left' <<< "$raw" \
    && ok "extra: \$12.34 of a \$50 budget -> green 'extra: \$37.66 left'" || bad "extra left: $out"
# E2. over: $60 spent of $50 -> red 'over $10.00', the credit segment's over shape.
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":null}' '{"currency":"USD","amount_minor":6000,"exponent":2}'
raw=$(PROBE_EXTRA_BUDGET=50 render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF 'extra: over $10.00' <<< "$out" && grep -qF $'\x1b[31mover $10.00' <<< "$raw" \
    && ok "extra: \$60 over a \$50 budget -> red 'extra: over \$10.00'" || bad "extra over: $out"
# E3. used-only: no budget -> gray dollars used.
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":null}' '{"currency":"USD","amount_minor":750,"exponent":2}'
raw=$(render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF 'extra: $7.50 used' <<< "$out" && grep -qF $'\x1b[90m$7.50 used' <<< "$raw" \
    && ok "extra: no budget -> gray 'extra: \$7.50 used'" || bad "extra used-only: $out"
# E3b. TASK-602: the extra label takes the opt-in label colour in every shape (left, used-only,
# over, off); unset keeps it gray. The figures and their colours do not change.
xlc=$'\x1b[38;2;208;208;208m'
xrender() { printf '%s' "$extra_wk" | env "${scrub_env[@]}" SYG_STATUSLINE_WEEK_SOURCE=stdin "$@" bash "$SL"; }
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":null}' '{"currency":"USD","amount_minor":750,"exponent":2}'
raw=$(xrender SYG_STATUSLINE_LABEL_COLOR=d0d0d0)
grep -qF "${xlc}extra: ${esc}[0m${esc}[90m\$7.50 used" <<< "$raw" && ! grep -qF "${esc}[90mextra:" <<< "$raw" \
    && ok "label colour: d0d0d0 colours the extra label (used-only); the figure stays gray" || bad "label colour extra used set: $raw"
raw=$(xrender)
grep -qF "${esc}[90mextra: ${esc}[0m${esc}[90m\$7.50 used" <<< "$raw" && ! grep -qF "${xlc}" <<< "$raw" \
    && ok "label colour: unset leaves the extra label gray" || bad "label colour extra used unset: $raw"
raw=$(xrender SYG_STATUSLINE_LABEL_COLOR=d0d0d0 SYG_EXTRA_USAGE_BUDGET_USD=50)
grep -qF "${xlc}extra: ${esc}[0m${esc}[32m\$42.50 left" <<< "$raw" \
    && ok "label colour: the extra label is coloured in the budget-left shape" || bad "label colour extra left set: $raw"
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":null}' '{"currency":"USD","amount_minor":6000,"exponent":2}'
raw=$(xrender SYG_STATUSLINE_LABEL_COLOR=d0d0d0 SYG_EXTRA_USAGE_BUDGET_USD=50)
grep -qF "${xlc}extra: ${esc}[0m${esc}[31mover \$10.00" <<< "$raw" \
    && ok "label colour: the extra label is coloured in the over shape" || bad "label colour extra over set: $raw"
extra_cache '{"is_enabled":true,"spend_limit_reached":true,"disabled_reason":null}' '{"currency":"USD","amount_minor":1234,"exponent":2}'
raw=$(xrender SYG_STATUSLINE_LABEL_COLOR=d0d0d0)
grep -qF "${xlc}extra: ${esc}[0m${esc}[31moff" <<< "$raw" \
    && ok "label colour: the extra label is coloured in the off shape" || bad "label colour extra off set: $raw"
# E4. off: spend_limit_reached wins over any dollar figure at a maxed week.
extra_cache '{"is_enabled":true,"spend_limit_reached":true,"disabled_reason":null}' '{"currency":"USD","amount_minor":1234,"exponent":2}'
raw=$(render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF 'extra: off' <<< "$out" && grep -qF $'\x1b[31moff' <<< "$raw" \
    && ok "extra: spend_limit_reached at week >= 100 -> red 'extra: off'" || bad "extra off: $out"
# E4b. off, the disabled-for-reason shape: is_enabled false must not gate the
# segment (the gate reports this same state as extra=off). Red-first: the
# pre-fix code enabled-gated the whole segment, so it rendered nothing here.
extra_cache '{"is_enabled":false,"spend_limit_reached":false,"disabled_reason":"admin_disabled"}' '{"currency":"USD","amount_minor":1234,"exponent":2}'
raw=$(render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF 'extra: off' <<< "$out" && grep -qF $'\x1b[31moff' <<< "$raw" \
    && ok "extra: disabled_reason at week >= 100 -> red 'extra: off' even with is_enabled false" || bad "extra off disabled-for-reason: $out"
# E4c. Gate parity, the enabled+reason shape: the gate passes enabled + reason + under
# the limit, so the display shows the balance, not off.
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":"x"}' '{"currency":"USD","amount_minor":1234,"exponent":2}'
raw=$(PROBE_EXTRA_BUDGET=50 render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF 'extra: $37.66 left' <<< "$out" && ! grep -qF 'extra: off' <<< "$out" \
    && ok "extra: the gate passes enabled+reason under the limit, so the display shows the balance, not off" || bad "extra gate parity: $out"
# E4d. lim-missing: spend_limit_reached absent fails closed (the gate's off:disabled),
# so the money shapes hide the segment even enabled with spend, at a maxed week.
extra_cache '{"is_enabled":true,"disabled_reason":null}' '{"currency":"USD","amount_minor":1234,"exponent":2}'
raw=$(render "$extra_wk"); out=$(strip <<< "$raw")
grep -q 'claude.ai 5h:' <<< "$out" && ! grep -q 'extra' <<< "$out" \
    && ok "extra: enabled with spend_limit_reached missing -> segment absent (fail-closed)" || bad "extra lim-missing: $out"
# E5. hidden: disabled with no spend -> no segment, the plan windows intact.
extra_cache '{"is_enabled":false,"spend_limit_reached":false,"disabled_reason":null}' null
raw=$(render "$extra_wk"); out=$(strip <<< "$raw")
grep -q 'claude.ai 5h:' <<< "$out" && ! grep -q 'extra' <<< "$out" \
    && ok "extra: disabled with no spend -> segment absent, plan windows intact" || bad "extra hidden: $out"
# E6. malformed budget: the used-only fallback.
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":null}' '{"currency":"USD","amount_minor":500,"exponent":2}'
raw=$(PROBE_EXTRA_BUDGET=not-a-number render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF 'extra: $5.00 used' <<< "$out" \
    && ok "extra: an invalid budget falls back to the used-only shape" || bad "extra bad budget: $out"
# E7. parse error: a malformed cache loses only this segment; exit 0, no stderr.
printf '{not json' > "$h/cache/claude-statusline/usage.json"
touch "$h/cache/claude-statusline/usage.json"
raw=$(render "$extra_wk" 2>"$h/extra.err"); rc=$?; out=$(strip <<< "$raw")
[ $rc = 0 ] && [ ! -s "$h/extra.err" ] && ! grep -q 'extra' <<< "$out" && grep -q 'claude.ai 5h:' <<< "$out" \
    && ok "extra: malformed cache -> segment absent, exit 0, no stderr" \
    || bad "extra parse-error: rc=$rc err=[$(cat "$h/extra.err")] out=$out"
# E8. boundary: enabled with spend at a week below 100 -> shown (the OR arm).
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":null}' '{"currency":"USD","amount_minor":300,"exponent":2}'
raw=$(render "$extra_wklow"); out=$(strip <<< "$raw")
grep -qF 'extra: $3.00 used' <<< "$out" \
    && ok "extra: enabled with spend at week < 100 -> shown (the OR arm)" || bad "extra boundary: $out"
# E9. Order: the extra segment renders BEFORE the plan windows. The line truncates
# on the right on a phone, and the extra figure is the one a maxed-week owner
# watches, so it must survive first. Prefix-length comparison on the stripped
# line (ASCII, so length orders like an offset).
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":null}' '{"currency":"USD","amount_minor":1234,"exponent":2}'
out=$(strip <<< "$(PROBE_EXTRA_BUDGET=50 render "$extra_wk")")
ex_off=${out%%'extra: '*}
wk_off=${out%%'5h: '*}
[ "$ex_off" != "$out" ] && [ "$wk_off" != "$out" ] && [ "${#ex_off}" -lt "${#wk_off}" ] \
    && ok "extra: the segment renders before the plan windows (offset of 'extra:' < offset of '5h:')" \
    || bad "extra order: extra@${#ex_off} 5h@${#wk_off} out=$out"
# E10. The toml is the live budget and wins over a stale launch-baked env:
# bought 200 re-read fresh beats the stale env 150 -> 200 - 12.34 = 187.66, not 137.66.
printf 'bought_usd = 200.0\n' > "$h/extra.toml"
raw=$(PROBE_EXTRA_BUDGET=150 PROBE_EXTRA_TOML="$h/extra.toml" render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF 'extra: $187.66 left' <<< "$out" && ! grep -qF 'extra: $137.66 left' <<< "$out" \
    && ok "extra: a toml budget read fresh wins over the stale env (200 - 12.34, not 150 - 12.34)" \
    || bad "extra toml wins: $out"
# E11. Anchor: bought 200 anchored when 50 had been spent; the API now reports 62.34
# total. The anchor file's consumer computes remaining as
# bought_usd - (used - used_usd_at_anchor) = 200 - (62.34 - 50) = 187.66.
printf 'bought_usd = 200.0\nused_usd_at_anchor = 50\n' > "$h/extra-anchor.toml"
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":null}' '{"currency":"USD","amount_minor":6234,"exponent":2}'
raw=$(PROBE_EXTRA_TOML="$h/extra-anchor.toml" render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF 'extra: $187.66 left' <<< "$out" \
    && ok "extra: used_usd_at_anchor anchors the spend (200 - (62.34 - 50) = 187.66)" \
    || bad "extra anchor: $out"
# E12. Invalid toml falls through to the env budget, not to used-only: a TOML string
# is not a number, so the source is invalid and the stale env renders.
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":null}' '{"currency":"USD","amount_minor":1234,"exponent":2}'
printf 'bought_usd = "200"\n' > "$h/extra-bad.toml"
raw=$(PROBE_EXTRA_BUDGET=150 PROBE_EXTRA_TOML="$h/extra-bad.toml" render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF 'extra: $137.66 left' <<< "$out" \
    && ok "extra: an invalid toml number falls through to the env budget" \
    || bad "extra bad toml: $out"
# E13. A set-but-missing toml path falls back to the env budget, not no-budget
# (on E12's cache shape).
raw=$(PROBE_EXTRA_BUDGET=150 PROBE_EXTRA_TOML="$h/extra-missing.toml" render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF 'extra: $137.66 left' <<< "$out" && ! grep -qF 'extra: $12.34 used' <<< "$out" \
    && ok "extra: a missing toml file falls back to the env budget, not used-only" \
    || bad "extra missing toml: $out"
# E14. A stale anchor refuses: the API reporting less than used_usd_at_anchor
# means the toml needs re-anchoring (its consumer refuses in that state), so the
# budget drops to the used-only shape instead of showing more left than bought
# — and a set env budget is not consulted either (anchor toml: bought 200,
# anchor 50; the API now reports 12.34 total; without the guard it would render
# $237.66 left).
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":null}' '{"currency":"USD","amount_minor":1234,"exponent":2}'
raw=$(PROBE_EXTRA_BUDGET=150 PROBE_EXTRA_TOML="$h/extra-anchor.toml" render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF 'extra: $12.34 used' <<< "$out" && ! grep -qF '$237.66 left' <<< "$out" \
    && ok "extra: used below the anchor drops the budget to used-only, env not consulted (stale toml)" \
    || bad "extra stale anchor: $out"

# Budget 0 and left-shape traffic lights: the over shape wins at b=0, and the
# left shapes' traffic lights (62% yellow, 82% red), all on E1's cache shape.
extra_cache '{"is_enabled":true,"spend_limit_reached":false,"disabled_reason":null}' '{"currency":"USD","amount_minor":1234,"exponent":2}'
raw=$(PROBE_EXTRA_BUDGET=0 render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF 'extra: over $12.34' <<< "$out" && grep -qF $'\x1b[31mover $12.34' <<< "$raw" \
    && ok "extra: budget 0 with spend -> the over shape wins at b=0" || bad "extra budget 0: $out"
raw=$(PROBE_EXTRA_BUDGET=20 render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF $'\x1b[33m$7.66 left' <<< "$raw" \
    && ok "extra: 62% of the budget left-shape renders yellow" || bad "extra yellow left: $out"
raw=$(PROBE_EXTRA_BUDGET=15 render "$extra_wk"); out=$(strip <<< "$raw")
grep -qF $'\x1b[31m$2.66 left' <<< "$raw" \
    && ok "extra: 82% of the budget left-shape renders red" || bad "extra red left: $out"

# Config loader: (a) user config.toml sets syg_statusline_debug=1 (env 0 overrides);
# (b) project .claude/seyag.toml resolves via JSON cwd when CLAUDE_PROJECT_DIR is unset.
mkdir -p "$h/cfg-xdg/seyag" "$h/cfg-empty" "$h/cfg-empty-xdg" "$h/cfg-cwd/.claude"
printf 'syg_statusline_debug = 1\n' > "$h/cfg-xdg/seyag/config.toml"
printf 'syg_statusline_debug = 1\n' > "$h/cfg-cwd/.claude/seyag.toml"
cfg_u=$(printf '%s' '{"model":{"display_name":"Sonnet"},"cwd":"/tmp"}' | env -u SYG_CONFIG -u SYG_STATUSLINE_DEBUG XDG_CONFIG_HOME="$h/cfg-xdg" CLAUDE_PROJECT_DIR="$h/cfg-empty" bash "$SL" | strip)
cfg_e=$(printf '%s' '{"model":{"display_name":"Sonnet"},"cwd":"/tmp"}' | env -u SYG_CONFIG SYG_STATUSLINE_DEBUG=0 XDG_CONFIG_HOME="$h/cfg-xdg" CLAUDE_PROJECT_DIR="$h/cfg-empty" bash "$SL" | strip)
cfg_p=$(cd "$h/cfg-empty" && printf '{"model":{"display_name":"Sonnet"},"cwd":"%s"}' "$h/cfg-cwd" | env -u SYG_CONFIG -u SYG_STATUSLINE_DEBUG -u CLAUDE_PROJECT_DIR XDG_CONFIG_HOME="$h/cfg-empty-xdg" bash "$SL" | strip)
cfg_cpd=$(cd "$h/cfg-empty" && printf '{"model":{"display_name":"Sonnet"},"cwd":"%s"}' "$h/cfg-cwd" | env -u SYG_CONFIG -u SYG_STATUSLINE_DEBUG CLAUDE_PROJECT_DIR="$h/cfg-empty" XDG_CONFIG_HOME="$h/cfg-empty-xdg" bash "$SL" | strip)
grep -qF 'cols=' <<< "$cfg_u" && ! grep -qF 'cols=' <<< "$cfg_e" \
    && ok "config.toml: user syg_statusline_debug=1 shows cols= and env=0 overrides" \
    || bad "config.toml user debug: u=[$cfg_u] e=[$cfg_e]"
grep -qF 'cols=' <<< "$cfg_p" && ! grep -qF 'cols=' <<< "$cfg_cpd" \
    && ok "config.toml: project .claude/seyag.toml resolves via JSON cwd when CLAUDE_PROJECT_DIR is unset (explicit CLAUDE_PROJECT_DIR wins)" \
    || bad "config.toml project cwd debug: p=[$cfg_p] cpd=[$cfg_cpd]"

# 60. Golden identity for the z.ai data path: fresh / stale / missing /
# pct-less zai caches (a stale pct-less one too: its refresh is the one --line
# call) and the Anthropic lane must render byte-identically to
# the pre-change render, on BOTH paths — the legacy one (override set: the
# override binary answers --json --bg per tick, the pre-TASK-545 contract) and
# the default one (override unset: the cache read directly, the real sibling
# zai-usage refreshing a stale cache detached; its cache bytes differ from the
# stub's formatting, the rendered line does not). Goldens live under
# tests/fixtures/statusline-zai-cache/, captured under this section's exact env
# (TZ=UTC, C locale, fixed fixture epochs — the reset arrows must not drift
# with the host). T545_CAPTURE_GOLDENS=1 rewrites the goldens from the current
# tree; run it only against a pre-change checkout, never as part of the suite.
export TZ=UTC LC_ALL=C
gold="${T545_GOLDEN_DIR:-$REPO/tests/fixtures/statusline-zai-cache}"
gcache="$h/g-cache/claude-statusline"
mkdir -p "$gcache"
export XDG_CACHE_HOME="$h/g-cache"
export ZAI_SPEND_QUOTA_URL="file://$h/g-quota.json"
printf '{"code":200,"success":true,"data":{"limits":[{"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":%s,"nextResetTime":%s},{"type":"TOKENS_LIMIT","unit":6,"number":1,"percentage":%s,"nextResetTime":%s}]},"level":"max"}\n' \
    20 1790003600000 40 1790400000000 > "$h/g-quota.json"
gin='{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp","session_id":"t545"}'
ain='{"rate_limits":{"five_hour":{"used_percentage":83,"resets_at":1790790548},"seven_day":{"used_percentage":56,"resets_at":1791093600}},"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp","session_id":"t545a"}'
# Every render here holds a shared lock that every process it starts inherits, so
# gquiet waits on the detached refresh processes themselves, not on the cache's
# mtime: once it returns, no refresh can still write the cache.
# The week source is left unset on purpose (scrub_env drops it), so the goldens are
# rendered with the default, auto.
grender() { # payload: render under the matrix env with the counting wrapper
    ( flock -s 8
      printf '%s' "$1" | env "${scrub_env[@]}" \
          SYG_STATUSLINE_ZAI_USAGE="$h/argv-bin/zai-usage" bash "$SL"
    ) 8>>"$h/render.hold"
}
gquiet() { # bounded wait until every detached refresh has exited
    flock -w 20 "$h/render.hold" true || bad "gquiet: a detached refresh still holds render.hold after 20 s"
}
gcheck() { # name out: compare against the golden (or capture it)
    if [ "${T545_CAPTURE_GOLDENS:-}" = 1 ]; then
        mkdir -p "$gold"
        printf '%s\n' "$2" > "$gold/$1.golden"
        ok "golden captured: $1"
    else
        printf '%s\n' "$2" | cmp -s - "$gold/$1.golden" \
            && ok "golden $1: byte-identical to the pre-change render" \
            || bad "golden $1 differs: $(strip <<< "$2" | grep -o 'z\.ai.*\|claude.ai.*' || true)"
    fi
}
gseed() { # make the zai cache exist, fresh, in the stub's own refresh bytes
    "$h/.local/bin/zai-usage" --json --bg >/dev/null 2>&1 || true
    for _w in $(seq 50); do [ -s "$gcache/zai-usage.json" ] && return 0; sleep 0.1; done
}
route_zai
gseed
# a-d. Legacy matrix, override set (the pre-TASK-545 data path): bytes pinned
# against the same goldens; the per-render --json --bg invocation is 45c's,
# not repeated here.
out=$(grender "$gin")
gcheck zai-fresh "$out"
# b. stale cache: the stale bytes still render (same golden); the detached
# refresh lands and the follow-up render (cache fresh again, same fixture
# values) renders the fresh golden.
gquiet
touch -d '10 minutes ago' "$gcache/zai-usage.json"
out=$(grender "$gin")
gcheck zai-stale "$out"
gquiet
out=$(grender "$gin")
gcheck zai-fresh "$out"
# c. missing cache: the --line fallback on an empty cache (the detached refresh
# lands right after; the next render shows the fresh segment).
gquiet
rm -f "$gcache/zai-usage.json"
out=$(grender "$gin")
gcheck zai-missing "$out"
gquiet
out=$(grender "$gin")
gcheck zai-fresh "$out"
# d. pct-less (local-est) cache: the json eval yields no percentages, the gray
# --line fallback renders.
gquiet
printf '{"as_of":1,"source":"local","five_hour_winv":0.0,"five_hour_inv":0,"five_hour_wtok":0.0,"week_winv":0.0,"week_inv":0,"week_wtok":0.0,"week_reset_at":0}' > "$gcache/zai-usage.json"
out=$(grender "$gin")
gcheck zai-nopct "$out"
# e. Anthropic lane: unchanged bytes (no cross-lane drift).
route_anthropic
printf '{"limits":[{"kind":"weekly_scoped","percent":89,"scope":{"model":{"display_name":"Fable"}}}]}' > "$gcache/usage.json"
touch "$gcache/usage.json"
out=$(grender "$ain")
gcheck anthropic "$out"

# f-i. The same matrix on the DEFAULT path (override unset): the real sibling
# zai-usage supplies the data, its starts counted by 45c2's python shim
# (drender pins the shim onto PATH). Fresh: zero sibling starts and the quota
# fixture untouched. Stale: exactly one detached --json --bg, the cache
# rewritten inside the bounded wait, nothing new on the follow-up render.
# Missing: the --line fallback renders the same "…" bytes while the refresh
# lands. Pct-less: the real --line text renders, no refresh start.
drender() { # payload: default-path render — no override, the counting shim on PATH
    ( flock -s 8
      printf '%s' "$1" | env "${scrub_env[@]}" -u SYG_STATUSLINE_ZAI_USAGE \
          PATH="$h/pyshim:$PATH" bash "$SL"
    ) 8>>"$h/render.hold"
}
unset SYG_STATUSLINE_ZAI_USAGE
route_zai
gseed_real() { "$zreal" --sweep 2>/dev/null || true; }
gquiet
gseed_real
[ -s "$gcache/zai-usage.json" ] || { echo "statusline.probe: real zai-usage sweep failed (60f)"; exit 2; }
quota_touch=$(stat -c %Y "$h/g-quota.json")
: > "$h/py.log"
out=$(drender "$gin")
gcheck zai-fresh "$out"
[ "$(zai_py)" = 0 ] && [ "$(stat -c %Y "$h/g-quota.json")" = "$quota_touch" ] \
    && ok "matrix default zai-fresh: cache read directly — zero sibling starts, quota fixture untouched" \
    || bad "matrix default zai-fresh: starts=$(zai_py) log=[$(tr '\n' '|' < "$h/py.log")]"
gquiet
touch -d '10 minutes ago' "$gcache/zai-usage.json"
: > "$h/py.log"
out=$(drender "$gin")
gcheck zai-stale "$out"
for _w in $(seq 100); do [ "$(zai_py)" -ge 1 ] && break; sleep 0.1; done
[ "$(zai_py)" = 1 ] \
    && ok "matrix default zai-stale: exactly one detached --json --bg, stale bytes still golden" \
    || bad "matrix default zai-stale: starts=$(zai_py) log=[$(tr '\n' '|' < "$h/py.log")]"
gquiet
: > "$h/py.log"
out=$(drender "$gin")
gcheck zai-fresh "$out"
[ "$(zai_py)" = 0 ] && ok "matrix default zai-stale: follow-up render started nothing new" \
    || bad "matrix default follow-up: $(zai_py) log=[$(tr '\n' '|' < "$h/py.log")]"
gquiet
rm -f "$gcache/zai-usage.json"
: > "$h/py.log"
out=$(drender "$gin")
gcheck zai-missing "$out"
gquiet
zai_line=$(grep -c -- 'zai-usage --line' "$h/py.log" 2>/dev/null || true)
[ "$zai_line" = 1 ] && [ "$(zai_py)" = 0 ] \
    && ok "matrix default zai-missing: exactly one --line call, zero --json --bg" \
    || bad "matrix default zai-missing starts: line=$zai_line json-bg=$(zai_py) log=[$(tr '\n' '|' < "$h/py.log")]"
out=$(drender "$gin")
gcheck zai-fresh "$out"
# i. pct-less cache, fresh: the real --line text (uncal / local est) renders
# and no refresh starts; the +Ns staleness suffix is kept off by seeding now.
gquiet
printf '{"as_of":%s,"source":"local","five_hour_winv":0.0,"five_hour_inv":0,"five_hour_wtok":0.0,"week_winv":0.0,"week_inv":0,"week_wtok":0.0,"week_reset_at":0}' "$(date +%s)" > "$gcache/zai-usage.json"
: > "$h/py.log"
out=$(strip <<< "$(drender "$gin")")
grep -q 'uncal' <<< "$out" && grep -q 'local est' <<< "$out" && [ "$(zai_py)" = 0 ] \
    && ok "matrix default zai-nopct: real --line fallback renders, no refresh start" \
    || bad "matrix default zai-nopct: starts=$(zai_py) out=$out"
# i2. stale pct-less cache: the --line fallback renders the same text, and that
# one --line call is the refresh (the cache gave no percentages, so no --json --bg). The
# next render, after the refresh lands, shows the fresh golden.
gquiet
printf '{"as_of":%s,"source":"local","five_hour_winv":0.0,"five_hour_inv":0,"five_hour_wtok":0.0,"week_winv":0.0,"week_inv":0,"week_wtok":0.0,"week_reset_at":0}' "$(date +%s)" > "$gcache/zai-usage.json"
touch -d '10 minutes ago' "$gcache/zai-usage.json"
: > "$h/py.log"
out=$(strip <<< "$(drender "$gin")")
zai_line=$(grep -c -- 'zai-usage --line' "$h/py.log" 2>/dev/null || true)
grep -q 'uncal' <<< "$out" && grep -q 'local est' <<< "$out" && [ "$zai_line" = 1 ] && [ "$(zai_py)" = 0 ] \
    && ok "matrix default zai-nopct stale: one --line call, zero --json --bg" \
    || bad "matrix default zai-nopct stale: line=$zai_line json-bg=$(zai_py) out=$out log=[$(tr '\n' '|' < "$h/py.log")]"
gquiet
out=$(drender "$gin")
gcheck zai-fresh "$out"
# j. stale cache, slow render: the render shows the cache as it was before the
# refresh. The stat shim holds the render's one stat, which comes right before its
# file reads, for up to 2 s waiting for the cache to turn fresh, so a refresh
# started before the stat would show. A passing run waits the full 2 s, because
# the cache stays stale until the read is over; that cost is expected.
mkdir -p "$h/statshim"
real_stat=$(command -v stat)
cat > "$h/statshim/stat" <<SHIM
#!/bin/bash
for a in "\$@"; do
    case "\$a" in *zai-usage.json)
        for _ in \$(seq 20); do
            [ \$(( \$(date +%s) - \$("$real_stat" -c %Y "\$a" 2>/dev/null || echo 0) )) -lt 60 ] && break
            sleep 0.1
        done ;;
    esac
done
exec "$real_stat" "\$@"
SHIM
chmod +x "$h/statshim/stat"
gquiet
printf '{"as_of":%s,"source":"api","five_hour_pct":71,"week_pct":72,"five_hour_reset_at":1790003600,"week_reset_at":1790400000}' "$(date +%s)" > "$gcache/zai-usage.json"
touch -d '10 minutes ago' "$gcache/zai-usage.json"
out=$(strip <<< "$(PATH="$h/statshim:$PATH" drender "$gin")")
grep -q 'z\.ai 5h: 71%.* wk: 72%' <<< "$out" \
    && ok "matrix default zai-stale, slow render: shows the cache from before the refresh" \
    || bad "matrix default zai-stale slow render: $out"
gquiet

# 61. Writer-sweep janitor (TASK-408): the render's daily sweep of this dir's
# dead artifacts, per the retention classes (ctx-*/lock 30d, tmps/refreshing 1h,
# fail 24h past-mtime only — a future mtime is a live backoff; the data caches
# and the marker itself are never deleted). Self-contained: its own cache dir,
# so earlier sections' fixtures are out of reach. THE THROTTLE GOVERNS EVERY
# ROW: a render just freshened the marker, so each sweep-asserting row first
# backdates (or plants) the marker ≥24h in the past, THEN plants artifacts,
# THEN renders, THEN asserts.
sfix="$h/sweep-cache/claude-statusline"
mkdir -p "$sfix"
sweep_render() { # payload: one render into the sweep fixture dir, output discarded
    XDG_CACHE_HOME="$h/sweep-cache" render "$1" >/dev/null
}
sweep_backdate() { touch -d '2 days ago' "$sfix/.writer-swept"; }
sweep_plant() { # file age: plant dead artifact with a backdated mtime
    : > "$sfix/$1" && touch -d "$2" "$sfix/$1"
}
sweep_payload='{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}'

# 1. ctx-*: 30d retention, per-session files only.
sweep_backdate
sweep_plant ctx-old '31 days ago'
sweep_plant ctx-fresh 'now'
sweep_render "$sweep_payload"
[ ! -e "$sfix/ctx-old" ] && [ -e "$sfix/ctx-fresh" ] \
    && ok "--writer-sweep: ctx-* older than 30d removed, fresh ctx-* kept" \
    || bad "--writer-sweep: ctx old-present=$([ -e "$sfix/ctx-old" ] && echo y || echo n) fresh-present=$([ -e "$sfix/ctx-fresh" ] && echo y || echo n)"

# 1b. line-* (TASK-546 saved statusline lines): 30d retention like ctx-*.
sweep_backdate
sweep_plant line-old '31 days ago'
sweep_plant line-fresh 'now'
sweep_render "$sweep_payload"
[ ! -e "$sfix/line-old" ] && [ -e "$sfix/line-fresh" ] \
    && ok "--writer-sweep: line-* older than 30d removed, fresh line-* kept" \
    || bad "--writer-sweep: line-* old-present=$([ -e "$sfix/line-old" ] && echo y || echo n) fresh-present=$([ -e "$sfix/line-fresh" ] && echo y || echo n)"

# 2. tmp families across every writer here, 1h retention.
sweep_backdate
for _f in api-credit-balance.json.tmp.999 or-credits.json.tmp.777 usage.json.tmp.555.hdr \
          .api-credit.aaaa.tmp .api-credit-live.bbbb.tmp .zai-usage.cccc.tmp tmpdddddddd; do
    sweep_plant "$_f" '2 hours ago'
done
sweep_plant usage.json.tmp.fresh1 'now'
sweep_render "$sweep_payload"
_sweep2_bad=""
for _f in api-credit-balance.json.tmp.999 or-credits.json.tmp.777 usage.json.tmp.555.hdr \
          .api-credit.aaaa.tmp .api-credit-live.bbbb.tmp .zai-usage.cccc.tmp tmpdddddddd; do
    [ -e "$sfix/$_f" ] && _sweep2_bad="$_sweep2_bad kept:$_f"
done
[ ! -e "$sfix/usage.json.tmp.fresh1" ] && _sweep2_bad="$_sweep2_bad lost:fresh"
[ -z "$_sweep2_bad" ] \
    && ok "--writer-sweep: 1h+ tmp files removed across families, fresh tmp kept" \
    || bad "--writer-sweep tmp families:$_sweep2_bad"

# 3. usage.json.fail: 24h PAST-mtime only — a future mtime is a live backoff.
sweep_backdate
sweep_plant usage.json.fail '25 hours ago'
sweep_render "$sweep_payload"
_frozen_gone=n; [ ! -e "$sfix/usage.json.fail" ] && _frozen_gone=y
sweep_backdate
sweep_plant usage.json.fail '+2 hours'
sweep_render "$sweep_payload"
_live_kept=n; [ -e "$sfix/usage.json.fail" ] && _live_kept=y
rm -f "$sfix/usage.json.fail"
[ "$_frozen_gone" = y ] && [ "$_live_kept" = y ] \
    && ok "--writer-sweep: frozen fail marker removed, live future backoff kept" \
    || bad "--writer-sweep fail marker: frozen-gone=$_frozen_gone live-kept=$_live_kept"

# 4. refreshing (1h) and lock (30d).
sweep_backdate
sweep_plant usage.json.refreshing '2 hours ago'
sweep_plant usage.json.lock '31 days ago'
sweep_render "$sweep_payload"
_sweep4_gone=n; [ ! -e "$sfix/usage.json.refreshing" ] && [ ! -e "$sfix/usage.json.lock" ] && _sweep4_gone=y
sweep_backdate
sweep_plant usage.json.refreshing 'now'
sweep_plant usage.json.lock 'now'
sweep_render "$sweep_payload"
_sweep4_kept=n; [ -e "$sfix/usage.json.refreshing" ] && [ -e "$sfix/usage.json.lock" ] && _sweep4_kept=y
[ "$_sweep4_gone" = y ] && [ "$_sweep4_kept" = y ] \
    && ok "--writer-sweep: refreshing >1h removed, 30d+ lock removed, fresh of both kept" \
    || bad "--writer-sweep refreshing/lock: gone=$_sweep4_gone kept=$_sweep4_kept"

# 5. The data caches and the marker are never swept, whatever their age.
sweep_backdate
for _f in usage.json api-credit-balance.json or-credits.json api-credit-live.json \
          zai-usage.json .writer-swept; do
    sweep_plant "$_f" '40 days ago'
done
sweep_render "$sweep_payload"
_sweep5_bad=""
for _f in usage.json api-credit-balance.json or-credits.json api-credit-live.json \
          zai-usage.json .writer-swept; do
    [ -e "$sfix/$_f" ] || _sweep5_bad="$_sweep5_bad lost:$_f"
done
[ -z "$_sweep5_bad" ] \
    && ok "--writer-sweep: data caches never swept, whatever their age" \
    || bad "--writer-sweep data caches:$_sweep5_bad"

# 6. The fresh marker throttles: a render just ran, so the stale tmp survives
# until the marker is backdated.
sweep_plant api-credit-balance.json.tmp.throttle '2 hours ago'
sweep_render "$sweep_payload"
_throttled_present=n; [ -e "$sfix/api-credit-balance.json.tmp.throttle" ] && _throttled_present=y
sweep_backdate
sweep_render "$sweep_payload"
_throttled_gone=n; [ ! -e "$sfix/api-credit-balance.json.tmp.throttle" ] && _throttled_gone=y
rm -f "$sfix/api-credit-balance.json.tmp.throttle"
[ "$_throttled_present" = y ] && [ "$_throttled_gone" = y ] \
    && ok "--writer-sweep: fresh marker throttles the sweep" \
    || bad "--writer-sweep throttle: present=$_throttled_present gone=$_throttled_gone"

# 7. SYG_STATUSLINE_SWEEP=0 opts out entirely — no sweep, no marker freshening.
sweep_backdate
_marker_mtime=$(stat -c %Y "$sfix/.writer-swept")
sweep_plant api-credit-balance.json.tmp.nosweep '2 hours ago'
PROBE_SWEEP=0 sweep_render "$sweep_payload"
_optout_present=n; [ -e "$sfix/api-credit-balance.json.tmp.nosweep" ] && _optout_present=y
_optout_marker=n; [ "$(stat -c %Y "$sfix/.writer-swept")" = "$_marker_mtime" ] && _optout_marker=y
rm -f "$sfix/api-credit-balance.json.tmp.nosweep"
[ "$_optout_present" = y ] && [ "$_optout_marker" = y ] \
    && ok "--writer-sweep: SYG_STATUSLINE_SWEEP=0 disables the sweep" \
    || bad "--writer-sweep opt-out: present=$_optout_present marker-untouched=$_optout_marker"

# 8. Ambient SYG_STATUSLINE_SWEEP=0 in the caller env is scrubbed by render() and does NOT suppress the sweep.
sweep_backdate
sweep_plant api-credit-balance.json.tmp.ambient '2 hours ago'
SYG_STATUSLINE_SWEEP=0 sweep_render "$sweep_payload"
_ambient_gone=n; [ ! -e "$sfix/api-credit-balance.json.tmp.ambient" ] && _ambient_gone=y
rm -f "$sfix/api-credit-balance.json.tmp.ambient"
[ "$_ambient_gone" = y ] \
    && ok "--writer-sweep: ambient SYG_STATUSLINE_SWEEP=0 is scrubbed by render() (hermeticity)" \
    || bad "--writer-sweep ambient scrub: gone=$_ambient_gone"

# 62. Cache-write tmp cleanup on interrupt and SIGKILL+janitor (TASK-393).
kfix="$h/kill-tmp"
khome="$kfix/home"
kcache="$kfix/cache/claude-statusline"
kbin="$kfix/bin"
mkdir -p "$khome/.claude" "$kcache" "$kbin" "$kfix/credit" "$kfix/mv-bin"
printf '{"env":{}}\n' > "$khome/.claude/settings.json"
k_plain='{"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}'
k_plan='{"rate_limits":{"five_hour":{"used_percentage":20,"resets_at":1790790548},"seven_day":{"used_percentage":30,"resets_at":1791093600}},"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}'
k_render() {
    local payload=$1
    shift
    local env_args=(
        -u ANTHROPIC_BASE_URL -u ANTHROPIC_API_KEY -u ANTHROPIC_AUTH_TOKEN
        -u SYG_CREDIT_LEDGER -u SYG_CREDIT_GRANTS -u SYG_CREDIT_FORCE
        -u SYG_CREDIT_NOW -u SYG_CREDIT_WHEN -u SYG_CREDIT_ANCHOR
        -u COLUMNS -u SYG_STATUSLINE_WRAP_COLUMNS
        -u SYG_STATUSLINE_DEBUG -u SYG_STATUSLINE_FIT_MARGIN
        -u ANTHROPIC_ADMIN_API_KEY -u SYG_CREDIT_ADMIN_KEY_CMD
        -u SYG_CREDIT_ADMIN_URL -u SYG_CREDIT_SETTLE_DAYS
        -u SYG_EXTRA_USAGE_BUDGET_USD -u SYG_EXTRA_USAGE_TOML
        -u SYG_STATUSLINE_EXTRA_USAGE -u SYG_STATUSLINE_SWEEP
        "HOME=$khome"
        "XDG_CACHE_HOME=$kfix/cache"
        "XDG_STATE_HOME=$kfix/state"
    )
    if [ "$#" -gt 0 ]; then
        env_args+=("$@")
    fi
    printf '%s' "$payload" | env "${env_args[@]}" bash "$SL"
}
_k_write_curl_stub() {
    local body=$1 ready=${2:-}
    cat > "$kbin/curl" <<EOF
#!/bin/bash
EOF
    if [ -n "$ready" ]; then
        cat >> "$kbin/curl" <<EOF
printf '%s %s\n' "\$PPID" "\$\$" >> "$ready.pids"
EOF
    fi
    cat >> "$kbin/curl" <<EOF
out_path=""
while [ "\$#" -gt 0 ]; do
    case "\$1" in
        -o) out_path=\$2; shift 2 ;;
        *) shift ;;
    esac
done
printf '%s\n' '$body' > "\$out_path"
EOF
    if [ -n "$ready" ]; then
        cat >> "$kbin/curl" <<EOF
printf '%s %s %s\n' "\$PPID" "\$out_path" "\$\$" > "$ready.tmp"
mv -f "$ready.tmp" "$ready"
exec sleep 30
EOF
    fi
    chmod +x "$kbin/curl"
}
REAL_MV=$(command -v mv)
_k_write_mv_stub() {
    local target_glob=$1 ready=$2
    cat > "$kfix/mv-bin/mv" <<EOF
#!/bin/bash
src_arg=""
last_arg=""
for a in "\$@"; do
    case "\$a" in
        *.tmp.*) src_arg=\$a ;;
    esac
    last_arg=\$a
done
if [ -n "\$src_arg" ] && [[ "\$last_arg" == $target_glob ]]; then
    printf '%s %s\n' "\$PPID" "\$\$" >> "$ready.pids"
    printf '%s %s %s\n' "\$PPID" "\$src_arg" "\$\$" > "$ready.tmp"
    "$REAL_MV" -f "$ready.tmp" "$ready"
    exec sleep 30
fi
exec "$REAL_MV" "\$@"
EOF
    chmod +x "$kfix/mv-bin/mv"
}
_k_wait_ready() {
    local ready=$1 max_polls=${2:-60} i=0
    while (( i < max_polls )); do
        [ -s "$ready" ] && return 0
        sleep 0.05
        i=$((i + 1))
    done
    return 1
}
_k_pid_alive() {
    local p=${1:-} st
    [[ $p =~ ^[1-9][0-9]*$ ]] || return 1
    kill -0 "$p" 2>/dev/null || return 1
    st=$(awk '/^State:/{print $2; exit}' "/proc/$p/status" 2>/dev/null || true)
    [ "$st" = Z ] && return 1
    return 0
}
# _k_ours PID: true when PID is this run's own process, so the probe may signal it.
# PIDs come from files and a number can be reused, and a stranger must never be
# killed; not killing is the safe side. Ours: a process a render started (it carries
# this run's XDG_CACHE_HOME) or a direct child of this probe. Unreadable is not ours.
_k_ours() {
    local p=${1:-} pp
    [[ $p =~ ^[1-9][0-9]*$ ]] || return 1
    grep -qzxF "XDG_CACHE_HOME=$kfix/cache" "/proc/$p/environ" 2>/dev/null && return 0
    pp=$(awk '/^PPid:/{print $2; exit}' "/proc/$p/status" 2>/dev/null || true)
    [ "$pp" = "$$" ]
}
_k_kill() { # SIG PID...: signal only the PIDs that _k_ours accepts
    local sig=$1 p
    shift
    for p in "$@"; do
        _k_ours "$p" && kill "-$sig" "$p" 2>/dev/null || true
    done
    return 0
}
_k_wait_dead() {
    local p alive
    for _ in $(seq 1 60); do
        alive=0
        for p in "$@"; do
            _k_pid_alive "$p" && _k_ours "$p" && alive=1
        done
        [ "$alive" -eq 0 ] && return 0
        sleep 0.05
    done
    _k_kill KILL "$@"
    return 1
}
_k_cleanup_ready() {
    local ready=$1 _p1 _p2 _p3 p
    shift
    local -a raw=("$@") pids=()
    if [ -r "$ready" ]; then
        while read -r _p1 _ _p3 || [ -n "$_p1" ]; do
            raw+=("$_p1" "$_p3")
        done < "$ready"
    fi
    if [ -r "$ready.pids" ]; then
        while read -r _p1 _p2 || [ -n "$_p1" ]; do
            raw+=("$_p1" "$_p2")
        done < "$ready.pids"
    fi
    if [ "${#raw[@]}" -gt 0 ]; then
        for p in "${raw[@]}"; do
            if [[ $p =~ ^[1-9][0-9]*$ ]] && [ "$p" != "$$" ] && [ "$p" != "$PPID" ]; then
                pids+=("$p")
            fi
        done
    fi
    if [ "${#pids[@]}" -gt 0 ]; then
        _k_kill KILL "${pids[@]}"
        _k_wait_dead "${pids[@]}" || true
    fi
    rm -f "$ready" "$ready.pids"
}
_k_cleanup_all() {
    local f
    for f in "$kfix"/*.ready; do
        [ -e "$f" ] || continue
        _k_cleanup_ready "$f"
    done
    for f in "$kfix"/*.ready.pids; do
        [ -e "$f" ] || continue
        [ -e "${f%.pids}" ] && continue
        _k_cleanup_ready "${f%.pids}"
    done
}
trap '_k_cleanup_all; [ -n "${SRV_PID:-}" ] && kill "$SRV_PID" 2>/dev/null; rm -rf "$h"' EXIT

# 62a. or-credits success path: writes cache and leaves no *.tmp.*
rm -f "$kcache/or-credits.json" "$kcache"/*.tmp.*
_k_write_curl_stub '{"data":{"total_credits":50,"total_usage":10}}'
k_render "$k_plain" PATH="$kbin:$PATH" ANTHROPIC_BASE_URL=https://openrouter.ai/api/v1 ANTHROPIC_AUTH_TOKEN=probe-or-tok >/dev/null
_ok_62a=0
for _ in $(seq 1 50); do
    if jq -e '.data.total_credits == 50' "$kcache/or-credits.json" >/dev/null 2>&1; then
        _ok_62a=1
        break
    fi
    sleep 0.05
done
_left_62a=$(find "$kcache" -maxdepth 1 -name '*.tmp.*' 2>/dev/null)
[ "$_ok_62a" = 1 ] && [ -z "$_left_62a" ] \
    && ok "--cache-tmp: or-credits success writes cache and leaves no *.tmp.*" \
    || bad "--cache-tmp or-credits success: ok=$_ok_62a left=[$_left_62a]"

# 62b. or-credits SIGTERM between temp create and mv: removes *.tmp.*
rm -f "$kcache/or-credits.json" "$kcache"/*.tmp.* "$kfix/or-term.ready" "$kfix/or-term.ready.pids"
_k_write_curl_stub '{"data":{"total_credits":99,"total_usage":1}}' "$kfix/or-term.ready"
k_render "$k_plain" PATH="$kbin:$PATH" ANTHROPIC_BASE_URL=https://openrouter.ai/api/v1 ANTHROPIC_AUTH_TOKEN=probe-or-tok >/dev/null
sub_pid="" tmp_path="" stub_pid="" _seen_62b=n
if _k_wait_ready "$kfix/or-term.ready"; then
    read -r sub_pid tmp_path stub_pid < "$kfix/or-term.ready"
    [ -n "$tmp_path" ] && [ -e "$tmp_path" ] && _seen_62b=y
    _k_kill TERM "$sub_pid"
    _k_wait_dead "$sub_pid" "$stub_pid" || true
    rm -f "$kfix/or-term.ready" "$kfix/or-term.ready.pids"
else
    _k_cleanup_ready "$kfix/or-term.ready"
fi
# The render touches the cache file before it fetches (62b and 62g), so after a kill the file is
# there and empty: a plain `! -e` would be wrong.
_left_62b=$(find "$kcache" -maxdepth 1 -name '*.tmp.*' 2>/dev/null)
[ "$_seen_62b" = y ] && [ ! -e "$tmp_path" ] && [ -z "$_left_62b" ] \
    && [ ! -s "$kcache/or-credits.json" ] \
    && ok "--cache-tmp: or-credits SIGTERM between create and mv removes *.tmp.*" \
    || bad "--cache-tmp or-credits SIGTERM: seen=$_seen_62b tmp=[$tmp_path] left=[$_left_62b]"

# 62c. usage.json SIGTERM between temp create and mv: removes *.tmp.* and preserves old cache
printf '{"claudeAiOauth":{"accessToken":"probe-tok"}}\n' > "$khome/.claude/.credentials.json"
printf '{"limits":[{"kind":"weekly_scoped","percent":11,"scope":{"model":{"display_name":"Fable"}}}]}\n' > "$kcache/usage.json"
touch -d '-180 seconds' "$kcache/usage.json"
rm -f "$kcache/usage.json.refreshing" "$kcache"/*.tmp.* "$kfix/usage-term.ready" "$kfix/usage-term.ready.pids"
_k_write_curl_stub '{"limits":[{"kind":"weekly_scoped","percent":88,"scope":{"model":{"display_name":"Fable"}}}]}' "$kfix/usage-term.ready"
k_render "$k_plan" PATH="$kbin:$PATH" ANTHROPIC_BASE_URL=https://api.anthropic.com >/dev/null
sub_pid="" tmp_path="" stub_pid="" _seen_62c=n
if _k_wait_ready "$kfix/usage-term.ready"; then
    read -r sub_pid tmp_path stub_pid < "$kfix/usage-term.ready"
    [ -n "$tmp_path" ] && [ -e "$tmp_path" ] && _seen_62c=y
    _k_kill TERM "$sub_pid"
    _k_wait_dead "$sub_pid" "$stub_pid" || true
    rm -f "$kfix/usage-term.ready" "$kfix/usage-term.ready.pids"
else
    _k_cleanup_ready "$kfix/usage-term.ready"
fi
rm -f "$khome/.claude/.credentials.json"
_left_62c=$(find "$kcache" -maxdepth 1 -name '*.tmp.*' 2>/dev/null)
[ "$_seen_62c" = y ] && [ ! -e "$tmp_path" ] && [ -z "$_left_62c" ] \
    && jq -e '.limits[0].percent == 11' "$kcache/usage.json" >/dev/null 2>&1 \
    && ok "--cache-tmp: usage.json SIGTERM between create and mv removes *.tmp.*" \
    || bad "--cache-tmp usage.json SIGTERM: seen=$_seen_62c tmp=[$tmp_path] left=[$_left_62c] pct=$(jq -r '.limits[0].percent // empty' "$kcache/usage.json" 2>/dev/null)"

# 62d. credit_balance_json success path: writes 2-line cache, renders dollar figure, no *.tmp.*
printf '{"session_id":"k1","day":"2026-10-02","first_ts":"2026-10-02T00:00:00Z","last_ts":"2026-10-02T00:00:00Z","cost_usd":12.5,"source":"transcript"}\n' > "$kfix/credit/ledger.jsonl"
printf '{"grants":[{"amount":200,"granted":"2026-10-01","expires":"2026-10-21"}]}\n' > "$kfix/credit/grants.json"
rm -f "$kcache/api-credit-balance.json" "$kcache"/*.tmp.*
out_62d=$(strip <<< "$(k_render "$k_plain" ANTHROPIC_BASE_URL=https://api.anthropic.com ANTHROPIC_API_KEY=sk-probe SYG_CREDIT_LEDGER="$kfix/credit/ledger.jsonl" SYG_CREDIT_GRANTS="$kfix/credit/grants.json" SYG_CREDIT_NOW=2026-10-02T00:00:00Z)")
lines_62d=$(wc -l < "$kcache/api-credit-balance.json" 2>/dev/null | tr -d ' ')
_left_62d=$(find "$kcache" -maxdepth 1 -name '*.tmp.*' 2>/dev/null)
[ "$lines_62d" = 2 ] && grep -qF 'platform.claude.com $187.50 est' <<< "$out_62d" && [ -z "$_left_62d" ] \
    && ok "--cache-tmp: credit-balance success writes cache and leaves no *.tmp.*" \
    || bad "--cache-tmp credit-balance success: lines=$lines_62d left=[$_left_62d] out=[$out_62d]"

# 62e. credit_balance_json SIGTERM between temp create and mv: removes *.tmp.* and still renders
rm -f "$kcache/api-credit-balance.json" "$kcache"/*.tmp.* "$kfix/cr-term.ready" "$kfix/cr-term.ready.pids" "$kfix/cr.out"
_k_write_mv_stub '*/api-credit-balance.json' "$kfix/cr-term.ready"
k_render "$k_plain" PATH="$kfix/mv-bin:$PATH" ANTHROPIC_BASE_URL=https://api.anthropic.com ANTHROPIC_API_KEY=sk-probe SYG_CREDIT_LEDGER="$kfix/credit/ledger.jsonl" SYG_CREDIT_GRANTS="$kfix/credit/grants.json" SYG_CREDIT_NOW=2026-10-02T00:00:00Z > "$kfix/cr.out" &
sl_pid=$!
sub_pid="" tmp_path="" stub_pid="" _seen_62e=n
if _k_wait_ready "$kfix/cr-term.ready"; then
    read -r sub_pid tmp_path stub_pid < "$kfix/cr-term.ready"
    [ -n "$tmp_path" ] && [ -e "$tmp_path" ] && _seen_62e=y
    _k_kill TERM "$sub_pid"
    _k_wait_dead "$sub_pid" "$stub_pid" "$sl_pid" || true
    rm -f "$kfix/cr-term.ready" "$kfix/cr-term.ready.pids"
else
    _k_cleanup_ready "$kfix/cr-term.ready" "$sl_pid"
fi
wait "$sl_pid" 2>/dev/null || true
cr_out=""
[ -s "$kfix/cr.out" ] && cr_out=$(strip < "$kfix/cr.out")
_left_62e=$(find "$kcache" -maxdepth 1 -name '*.tmp.*' 2>/dev/null)
[ "$_seen_62e" = y ] && [ ! -e "$tmp_path" ] && [ -z "$_left_62e" ] \
    && [ ! -e "$kcache/api-credit-balance.json" ] \
    && grep -qF 'platform.claude.com $187.50 est' <<< "$cr_out" \
    && ok "--cache-tmp: credit-balance SIGTERM between create and mv removes *.tmp.* and still renders" \
    || bad "--cache-tmp credit-balance SIGTERM: seen=$_seen_62e tmp=[$tmp_path] left=[$_left_62e] out=[$cr_out]"

# 62f. or-credits SIGKILL between temp create and mv -> leftover observed & swept by janitor
rm -f "$kcache/or-credits.json" "$kcache"/*.tmp.* "$kfix/or-kill.ready" "$kfix/or-kill.ready.pids"
_k_write_curl_stub '{"data":{"total_credits":77,"total_usage":1}}' "$kfix/or-kill.ready"
k_render "$k_plain" PATH="$kbin:$PATH" ANTHROPIC_BASE_URL=https://openrouter.ai/api/v1 ANTHROPIC_AUTH_TOKEN=probe-or-tok >/dev/null
sub_pid="" tmp_path="" stub_pid="" _seen_62f=n _leftover_62f=n _swept_62f=n
if _k_wait_ready "$kfix/or-kill.ready"; then
    read -r sub_pid tmp_path stub_pid < "$kfix/or-kill.ready"
    [ -n "$tmp_path" ] && [ -e "$tmp_path" ] && _seen_62f=y
    _k_kill KILL "$sub_pid" "$stub_pid"
    _k_wait_dead "$sub_pid" "$stub_pid" || true
    rm -f "$kfix/or-kill.ready" "$kfix/or-kill.ready.pids"
    [ -n "$tmp_path" ] && [ -e "$tmp_path" ] && _leftover_62f=y
    if [ "$_leftover_62f" = y ]; then
        touch -d '2 hours ago' "$tmp_path"
        touch -d '25 hours ago' "$kcache/.writer-swept"
        k_render "$k_plain" ANTHROPIC_BASE_URL=https://api.anthropic.com >/dev/null
        [ ! -e "$tmp_path" ] && _swept_62f=y
    fi
else
    _k_cleanup_ready "$kfix/or-kill.ready"
fi
[ "$_seen_62f" = y ] && [ "$_leftover_62f" = y ] && [ "$_swept_62f" = y ] \
    && ok "--cache-tmp: SIGKILL between create and mv leaves *.tmp.* which sweep_writer_litter removes" \
    || bad "--cache-tmp SIGKILL+janitor: seen=$_seen_62f leftover=$_leftover_62f swept=$_swept_62f tmp=[$tmp_path]"

# 62g. or-credits SIGTERM during mv: waited background mv lets TERM trap remove *.tmp.* (#733 low 1)
rm -f "$kcache/or-credits.json" "$kcache"/*.tmp.* "$kfix/or-mv-term.ready" "$kfix/or-mv-term.ready.pids"
_k_write_curl_stub '{"data":{"total_credits":66,"total_usage":1}}'
_k_write_mv_stub '*/or-credits.json' "$kfix/or-mv-term.ready"
k_render "$k_plain" PATH="$kbin:$kfix/mv-bin:$PATH" ANTHROPIC_BASE_URL=https://openrouter.ai/api/v1 ANTHROPIC_AUTH_TOKEN=probe-or-tok >/dev/null
sub_pid="" tmp_path="" stub_pid="" _seen_62g=n _dead_62g=n
if _k_wait_ready "$kfix/or-mv-term.ready"; then
    read -r sub_pid tmp_path stub_pid < "$kfix/or-mv-term.ready"
    [ -n "$tmp_path" ] && [ -e "$tmp_path" ] && _seen_62g=y
    _k_kill TERM "$sub_pid"
    _k_wait_dead "$sub_pid" "$stub_pid" && _dead_62g=y
    rm -f "$kfix/or-mv-term.ready" "$kfix/or-mv-term.ready.pids"
else
    _k_cleanup_ready "$kfix/or-mv-term.ready"
fi
_left_62g=$(find "$kcache" -maxdepth 1 -name '*.tmp.*' 2>/dev/null)
[ "$_seen_62g" = y ] && [ "$_dead_62g" = y ] && [ ! -e "$tmp_path" ] && [ -z "$_left_62g" ] \
    && [ ! -s "$kcache/or-credits.json" ] \
    && ok "--cache-tmp: or-credits SIGTERM during mv removes *.tmp.*" \
    || bad "--cache-tmp or-credits SIGTERM during mv: seen=$_seen_62g dead=$_dead_62g tmp=[$tmp_path] left=[$_left_62g]"

# 62h. _k_wait_ready timeout cleanup sweep kills stub processes recorded in *.ready.pids (#733 low 5)
rm -f "$kfix/timeout-sweep.ready" "$kfix/timeout-sweep.ready.pids"
sleep 30 >/dev/null 2>&1 &
_stub_62h=$!
printf '%s %s\n' "$$" "$_stub_62h" > "$kfix/timeout-sweep.ready.pids"
_timed_out_62h=n
_k_wait_ready "$kfix/timeout-sweep.ready" 2 || _timed_out_62h=y
_k_cleanup_ready "$kfix/timeout-sweep.ready"
_alive_62h=n
_k_pid_alive "$_stub_62h" && _alive_62h=y
[ "$_alive_62h" = y ] && kill -KILL "$_stub_62h" 2>/dev/null || true
wait "$_stub_62h" 2>/dev/null || true
[ "$_timed_out_62h" = y ] && [ "$_alive_62h" = n ] \
    && ok "--cache-tmp: _k_wait_ready timeout cleanup kills leaked stub process" \
    || bad "--cache-tmp timeout cleanup: timed_out=$_timed_out_62h alive=$_alive_62h"

# 62i. A PID that is not this run's survives the cleanup: a sleep whose parent is not
# this shell is recorded in a ready.pids file, and _k_cleanup_ready must leave it alone.
rm -f "$kfix/foreign.ready" "$kfix/foreign.ready.pids"
_foreign_62i=$(sleep 30 >/dev/null 2>&1 & echo $!)
printf '%s %s\n' "$_foreign_62i" "$_foreign_62i" > "$kfix/foreign.ready.pids"
_k_cleanup_ready "$kfix/foreign.ready"
_alive_62i=n; _k_pid_alive "$_foreign_62i" && _alive_62i=y
_pids_62i=gone; [ -e "$kfix/foreign.ready.pids" ] && _pids_62i=kept
kill -KILL "$_foreign_62i" 2>/dev/null || true
[ "$_alive_62i" = y ] && [ "$_pids_62i" = gone ] \
    && ok "--cache-tmp: cleanup leaves a PID that is not this run's alone" \
    || bad "--cache-tmp foreign PID: alive=$_alive_62i pids=$_pids_62i"

# 62j. _k_wait_dead on a live PID that is not this run's returns 0, and the process is still
# alive afterwards. No time bound: rc 0 is the foreign-PID answer (its loop never waits on a
# PID that is not ours), while a regression that waits on it ends in rc 1 after 60 polls.
# Started and stopped as 62i does.
_foreign_62j=$(sleep 30 >/dev/null 2>&1 & echo $!)
_k_wait_dead "$_foreign_62j"; _rc_62j=$?
_alive_62j=n; _k_pid_alive "$_foreign_62j" && _alive_62j=y
kill -KILL "$_foreign_62j" 2>/dev/null || true
[ "$_rc_62j" = 0 ] && [ "$_alive_62j" = y ] \
    && ok "--cache-tmp: _k_wait_dead returns 0 for a PID that is not this run's, and leaves it alive" \
    || bad "--cache-tmp _k_wait_dead foreign PID: rc=$_rc_62j alive=$_alive_62j"

# 63. Model-name table (SYG_STATUSLINE_MODEL_NAMES). Invented names and made-up paths only.
mn_dir="$h/names"; mkdir -p "$mn_dir"
MN="SYG_STATUSLINE_MODEL_NAMES=$mn_dir/t.json"
mn_in() { # display-name id [effort]: a payload with the model pair, cwd outside any repo
    jq -cn --arg d "$1" --arg i "$2" --arg e "${3:-}" \
        '{model:{display_name:$d,id:$i},cwd:"/tmp"} | if $e == "" then . else .effort = {level:$e} end'
}
mn_show() { nr "$1" "${@:2}" | sed 's/\x1b\[[0-9;]*m//g'; } # payload [VAR=value ...]: visible text
mn_table() { printf '%s' "$1" > "$mn_dir/t.json"; }

# 63a. A table name shows for the exact id, and for the id with [1m]; the colour is the id's family
# (opus cyan, first letter 95 215 255) even though the name has no family word.
mn_table '{"claude-opus-5-5":"Dawn"}'
p=$(mn_in "Opus 5.5" claude-opus-5-5)
mn_raw=$(nr "$p" "$MN"); txt=$(mn_show "$p" "$MN")
grep -qF 'Dawn' <<< "$txt" && ! grep -qF 'Opus' <<< "$txt" && grep -qF "${esc}[38;2;95;215;255mD" <<< "$mn_raw" \
    && ok "model names: a table name shows for the exact id, in the colour the id gives" || bad "model names exact id: $txt"
p=$(mn_in "Opus 5.5 (1M)" "claude-opus-5-5[1m]")
txt=$(mn_show "$p" "$MN")
grep -qF 'Dawn' <<< "$txt" && ! grep -qF '1M' <<< "$txt" \
    && ok "model names: the id with [1m] shows the table name of its base id" || bad "model names [1m]: $txt"
mn_table '{"claude-opus-5-5[1m]":"Exact","claude-opus-5-5":"Base"}'
txt=$(mn_show "$p" "$MN")
grep -qF 'Exact' <<< "$txt" && ! grep -qF 'Base' <<< "$txt" \
    && ok "model names: the exact id is looked up before the id without its bracket tags" || bad "model names exact-first: $txt"

# 63b. An unlisted ordinary id, and vendor/model, render exactly as without the table.
mn_table '{"claude-opus-5-5":"Dawn"}'
for id in claude-sonnet-5 vendor/model; do
    p=$(mn_in "Shown $id" "$id")
    [ "$(nr "$p" "$MN")" = "$(nr "$p")" ] \
        && ok "model names: unlisted id [$id] renders as before" || bad "model names unlisted [$id] changed"
done

# 63c. Path and hash ids show `local model`; no part of the path or hash reaches the output.
for id in /srv/models/example.gguf '~'/models/example.gguf 'C:\models\example.gguf' 'D:/models/x' \
    'a/b/c' 'sub/example.gguf' 'deadbeef1234' 'sha256:0123456789abcdef'; do
    p=$(mn_in "$id" "$id")
    txt=$(mn_show "$p" "$MN")
    if grep -qF 'local model' <<< "$txt" && ! grep -qF "$id" <<< "$txt" \
        && ! grep -qE 'srv|models|example|deadbeef|0123456789|a/b|sub/|C:|D:|~/' <<< "$txt"; then
        ok "model names: path or hash id [$id] shows local model"
    else
        bad "model names path/hash [$id]: $txt"
    fi
done

# 63d. An 11-digit hex id and a name such as deadbeef-chat are not hashes: they render as before.
for id in 12345678901 deadbeef-chat; do
    p=$(mn_in "Shown $id" "$id")
    [ "$(nr "$p" "$MN")" = "$(nr "$p")" ] && grep -qF "$id" <<< "$(mn_show "$p" "$MN")" \
        && ok "model names: [$id] is not a hash and shows as before" || bad "model names hash boundary [$id]"
done

# 63e. The effort drift hint still follows the exact id when a table name is shown.
mn_table '{"claude-opus-5-5":"Dawn"}'
p=$(mn_in "Opus 5.5" claude-opus-5-5 low)
txt=$(mn_show "$p" "$MN")
grep -qF 'Dawn' <<< "$txt" && grep -qF '⚡low→high' <<< "$txt" \
    && ok "model names: the effort drift hint follows the exact id under a table name" || bad "model names effort hint: $txt"

# 63f. Unset, a missing file, damaged JSON, a JSON list and an object followed by more text:
# byte-identical to the render without the setting, for a path id too (which then shows as before).
p=$(mn_in /srv/models/example.gguf /srv/models/example.gguf)
ref=$(nr "$p")
grep -qF '/srv/models/example.gguf' <<< "$(mn_show "$p")" \
    && ok "model names: a path id shows as before with no table (baseline)" || bad "model names baseline path: $ref"
printf '%s' '{"/srv/models/example.gguf":"X"' > "$mn_dir/damaged.json"
printf '%s' '["claude-opus-5-5"]' > "$mn_dir/list.json"
printf '%s' '{"claude-opus-5-5":"Dawn"} trailing' > "$mn_dir/more.json"
bad_mn=0
for f in "$mn_dir/absent.json" "$mn_dir/damaged.json" "$mn_dir/list.json" "$mn_dir/more.json"; do
    [ "$(nr "$p" "SYG_STATUSLINE_MODEL_NAMES=$f")" = "$ref" ] || { bad_mn=1; echo "  table [$f] changed the bytes"; }
done
[ "$bad_mn" = 0 ] && ok "model names: missing, damaged, list and trailing-text tables change nothing, path id included" \
    || bad "model names no-table bytes"
mn_table '{"claude-opus-5-5":"Dawn"}'
[ "$(nr "$(mn_in "Sonnet 5" claude-sonnet-5)" "$MN")" = "$(nr "$(mn_in "Sonnet 5" claude-sonnet-5)")" ] \
    && ok "model names: a valid table leaves other ids alone" || bad "model names valid table, other id"

# 63g. A table value that is a number, a list or empty counts as not listed.
p=$(mn_in "Opus 5.5" claude-opus-5-5)
ref=$(nr "$p")
bad_mv=0
for v in '{"claude-opus-5-5":5}' '{"claude-opus-5-5":["Dawn"]}' '{"claude-opus-5-5":""}'; do
    mn_table "$v"
    [ "$(nr "$p" "$MN")" = "$ref" ] || { bad_mv=1; echo "  value [$v] changed the bytes"; }
done
[ "$bad_mv" = 0 ] && ok "model names: a number, a list or an empty value counts as not listed" || bad "model names value types"

# 63h. A value that holds $(...), a quote and a control character runs nothing and shows without
# the control character. The made-up file path is what a command would create.
inj="A\$(touch $h/pwned)\"B"$'\001'"C"
jq -cn --arg v "$inj" '{"claude-opus-5-5":$v}' > "$mn_dir/t.json"
p=$(mn_in "Opus 5.5" claude-opus-5-5)
mn_raw=$(nr "$p" "$MN"); txt=$(mn_show "$p" "$MN")
if [ ! -e "$h/pwned" ] && grep -qF "A\$(touch $h/pwned)\"BC" <<< "$txt" && ! grep -q $'\001' <<< "$mn_raw"; then
    ok "model names: a value with \$(...), a quote and a control character runs nothing and drops the control character"
else
    bad "model names value safety: $txt"
fi

# 63i. A backslash in a shown name shows as itself, with the colour codes around it intact.
mn_table '{"claude-opus-5-5":"A\\B\\"}'
txt=$(mn_show "$(mn_in "Opus 5.5" claude-opus-5-5)" "$MN")
grep -qF 'A\B\' <<< "$txt" && ! grep -qF '033[' <<< "$txt" \
    && ok "model names: a backslash in a name shows as itself" || bad "model names backslash: $txt"

# 63j. An ordinary id whose display name is a path shows `local model`: the shown name is checked
# as well as the id, so a path cannot reach the line through the display name.
mn_table '{}'
txt=$(mn_show "$(mn_in /srv/models/example.gguf claude-opus-5-5)" "$MN")
grep -qF 'local model' <<< "$txt" && ! grep -qE 'srv|models|example' <<< "$txt" \
    && ok "model names: an ordinary id with a path display name shows local model" \
    || bad "model names path display name: $txt"

# 63k. A path-like id with no table entry shows `local model`, in the violet of the family word the
# id holds (qwen); the colour follows the id once the name is replaced.
mn_table '{}'
id=/srv/models/qwen-example.gguf
p=$(mn_in "$id" "$id")
mn_raw=$(nr "$p" "$MN"); txt=$(mn_show "$p" "$MN")
grep -qF 'local model' <<< "$txt" && ! grep -qF 'srv' <<< "$txt" \
    && grep -qF "${esc}[38;2;120;100;250ml" <<< "$mn_raw" \
    && ok "model names: a path id with no entry shows local model in the id's family colour" \
    || bad "model names qwen path colour: $txt"

# 63l. C1 and bidi control characters in a table name are dropped, as the control characters are;
# the letters and the e-acute around them show. Built with jq so the escapes are exact.
jq -cn '{"claude-opus-5-5": "Ka\u009bi\u202ed\u2066é"}' > "$mn_dir/t.json"
p=$(mn_in "Opus 5.5" claude-opus-5-5)
mn_raw=$(nr "$p" "$MN"); txt=$(mn_show "$p" "$MN")
if grep -qF 'Kaidé' <<< "$txt" && ! grep -qF $'\xc2\x9b' <<< "$mn_raw" \
    && ! grep -qF $'\xe2\x80\xae' <<< "$mn_raw" && ! grep -qF $'\xe2\x81\xa6' <<< "$mn_raw"; then
    ok "model names: C1 and bidi controls in a table name are dropped, the letters and e-acute show"
else
    bad "model names C1/bidi in a table name: $txt"
fi

# 63m. A hash id with a readable display name shows the display name: the id looking like a hash
# alone never replaces it, and no part of the hash reaches the line.
mn_table '{}'
_hex_63m=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
p=$(mn_in "Qwen 4 35B" "sha256-$_hex_63m")
txt=$(mn_show "$p" "$MN")
if grep -qF 'Qwen 4 35B' <<< "$txt" && ! grep -qF 'local model' <<< "$txt" \
    && ! grep -qF '0123456789ab' <<< "$txt" && ! grep -qF 'cdef01234567' <<< "$txt"; then
    ok "model names: a hash id with a readable display name shows the display name"
else
    bad "model names hash id readable name: $txt"
fi

# 63n. A display name that is itself a listed id shows its entry: the table is keyed by the
# display name too, and the entry replaces the name on the line.
mn_table '{"qwen4-35b":"Qwen 4 35B"}'
p=$(mn_in "qwen4-35b" "sha256-$_hex_63m")
txt=$(mn_show "$p" "$MN")
grep -qF 'Qwen 4 35B' <<< "$txt" && ! grep -qF 'qwen4-35b' <<< "$txt" \
    && ok "model names: a display name that is itself a listed id shows its entry" \
    || bad "model names listed display name: $txt"

# 63o. A listed id wins over a listed display name: both are keyed, the id's entry shows.
mn_table '{"listed-id":"FromId","qwen4-35b":"FromName"}'
p=$(mn_in "qwen4-35b" "listed-id")
txt=$(mn_show "$p" "$MN")
grep -qF 'FromId' <<< "$txt" && ! grep -qF 'FromName' <<< "$txt" \
    && ok "model names: a listed id wins over a listed display name" \
    || bad "model names id beats display name: $txt"

# 63p. A bare-hash id (no sha256- prefix) with a path display name shows local model. Green at
# base too: a regression guard for the readable-name precedence.
mn_table '{}'
_hash_63p=feedface1234beef
p=$(mn_in "/srv/models/qwen-example.gguf" "$_hash_63p")
txt=$(mn_show "$p" "$MN")
grep -qF 'local model' <<< "$txt" && ! grep -qE 'srv|models|qwen-example|feedface' <<< "$txt" \
    && ok "model names: a bare-hash id with a path display name shows local model" \
    || bad "model names bare hash path name: $txt"

# 63q. A path id with a readable display name shows the display name.
mn_table '{}'
p=$(mn_in "Readable Name" "a/b/c")
txt=$(mn_show "$p" "$MN")
grep -qF 'Readable Name' <<< "$txt" && ! grep -qF 'local model' <<< "$txt" && ! grep -qF 'a/b' <<< "$txt" \
    && ok "model names: a path id with a readable display name shows the display name" \
    || bad "model names path id readable name: $txt"

# 63g. Table name with the range ends U+0080, U+009F, U+202A and U+2069: dropped, the letters show.
jq -cn '{"claude-opus-5-5": "\u0080Ka\u009fi\u202ad\u2069"}' > "$mn_dir/t.json"
p=$(mn_in "Opus 5.5" claude-opus-5-5)
mn_raw=$(nr "$p" "$MN"); txt=$(mn_show "$p" "$MN")
if grep -qF 'Kaid' <<< "$txt" && ! grep -qF $'\xc2\x80' <<< "$mn_raw" && ! grep -qF $'\xc2\x9f' <<< "$mn_raw" \
    && ! grep -qF $'\xe2\x80\xaa' <<< "$mn_raw" && ! grep -qF $'\xe2\x81\xa9' <<< "$mn_raw"; then
    ok "model names: range-end controls in a table name are dropped, the letters show"
else
    bad "model names range-end controls in a table name: $txt"
fi

# 63h. Table name with U+061C, U+200E, U+200F, U+2028 and U+2029: dropped, the letters show.
jq -cn '{"claude-opus-5-5": "Ka\u061c\u200ei\u200f\u2028d\u2029"}' > "$mn_dir/t.json"
p=$(mn_in "Opus 5.5" claude-opus-5-5)
mn_raw=$(nr "$p" "$MN"); txt=$(mn_show "$p" "$MN")
if grep -qF 'Kaid' <<< "$txt" && ! grep -qF $'\xd8\x9c' <<< "$mn_raw" && ! grep -qF $'\xe2\x80\x8e' <<< "$mn_raw" \
    && ! grep -qF $'\xe2\x80\x8f' <<< "$mn_raw" && ! grep -qF $'\xe2\x80\xa8' <<< "$mn_raw" \
    && ! grep -qF $'\xe2\x80\xa9' <<< "$mn_raw"; then
    ok "model names: direction marks and line separators in a table name are dropped"
else
    bad "model names direction marks and line separators in a table name: $txt"
fi

# 63i. Stdin display name with U+009B, U+202E and U+200F, and no table: dropped, the letters show.
mn_table '{}'
p=$(jq -cn '{model:{display_name:"Ka\u009bi\u202ed\u200f",id:"claude-opus-5-5"},cwd:"/tmp"}')
mn_raw=$(nr "$p" "$MN"); txt=$(mn_show "$p" "$MN")
if grep -qF 'Kaid' <<< "$txt" && ! grep -qF $'\xc2\x9b' <<< "$mn_raw" && ! grep -qF $'\xe2\x80\xae' <<< "$mn_raw" \
    && ! grep -qF $'\xe2\x80\x8f' <<< "$mn_raw"; then
    ok "model names: control and bidi characters in the stdin name are dropped"
else
    bad "model names control and bidi characters in the stdin name: $txt"
fi

# 63j. Stdin display name of control characters only: the id shows in its place.
p=$(jq -cn '{model:{display_name:"\u0001\u009b\u202e\u200f",id:"claude-opus-5-5"},cwd:"/tmp"}')
mn_raw=$(nr "$p" "$MN"); txt=$(mn_show "$p" "$MN")
if grep -qF 'claude-opus-5-5' <<< "$txt" && ! grep -qF $'\xc2\x9b' <<< "$mn_raw" && ! grep -qF $'\xe2\x80\xae' <<< "$mn_raw"; then
    ok "model names: a stdin name of control characters only shows the id"
else
    bad "model names a stdin name of control characters only: $txt"
fi

# 63k. A numeric display name (5) shows, and the rest of the line still renders.
p=$(jq -cn '{model:{display_name:5,id:"claude-opus-5-5"},cwd:"/tmp"}')
txt=$(mn_show "$p" "$MN")
if grep -qF '· 5 ·' <<< "$txt" && grep -qF 'session' <<< "$txt"; then
    ok "model names: a numeric display name shows, and the rest of the line renders"
else
    bad "model names numeric display name: $txt"
fi

# 63m. Wrap width counts a backslash once. The route is pinned to Anthropic first: earlier rows
# leave a z.ai route whose reset arrows change with the clock. The name has seven backslashes; its
# equal-length control has x in their place, so both are the same width on screen. The width is
# read from the control's own line (WRAP and COLUMNS far above it, so no wrap): with C = that
# width + 8, the fit budget (C less the 5-column fit margin) holds the control with 3 columns to
# spare and falls 4 short of the old count (width + 7), so only the old count wraps.
route_anthropic
mn_table '{"claude-opus-5-5":"Qxwxexrxtxyxuxi"}'
p=$(mn_in "Opus 5.5" claude-opus-5-5)
plain_w=$(char_len "$(nr "$p" "$MN" COLUMNS=500 SYG_STATUSLINE_WRAP_COLUMNS=500 | strip)")
wrap_c=$((plain_w + 8))
plain_rows=$(nr "$p" "$MN" COLUMNS=$wrap_c SYG_STATUSLINE_WRAP_COLUMNS=$wrap_c | grep -c '')
mn_table '{"claude-opus-5-5":"Q\\w\\e\\r\\t\\y\\u\\i"}'
bs_rows=$(nr "$p" "$MN" COLUMNS=$wrap_c SYG_STATUSLINE_WRAP_COLUMNS=$wrap_c | grep -c '')
[ "$bs_rows" = 1 ] && [ "$plain_rows" = 1 ] \
    && ok "model names: a name with backslashes wraps at the same width as one without (1 row each)" \
    || bad "model names wrap width: backslash name $bs_rows rows, plain name $plain_rows rows"

# 63r-63x. The lane-spot host label: an exact loopback host (any port) reads
# localhost, and an explicit SYG_STATUSLINE_HOST_LABEL names an unknown lane's
# host. Detection and quota data keep the raw address; known lanes are never
# relabelled.
out=$(strip <<< "$(lane ANTHROPIC_BASE_URL=http://127.0.0.1:8080)")
grep -qF 'localhost' <<< "$out" && ! grep -qF '127.0.0.1' <<< "$out" \
    && ok "host label: a loopback IPv4 base URL shows localhost" || bad "host label loopback v4: $out"
out=$(strip <<< "$(lane "ANTHROPIC_BASE_URL=http://[::1]:8080")")
grep -qF 'localhost' <<< "$out" && ! grep -qF '[::1]' <<< "$out" \
    && ok "host label: a loopback IPv6 base URL shows localhost" || bad "host label loopback v6: $out"
out=$(strip <<< "$(lane ANTHROPIC_BASE_URL=http://localhost:8080)")
grep -qF 'localhost' <<< "$out" \
    && ok "host label: a localhost base URL shows localhost" || bad "host label localhost: $out"
out=$(strip <<< "$(lane ANTHROPIC_BASE_URL=http://127.0.0.1.example.com:8080)")
grep -qF '127.0.0.1.example.com' <<< "$out" && ! grep -qF 'localhost' <<< "$out" \
    && ok "host label: a loopback lookalike host shows in full" || bad "host label lookalike: $out"
out=$(strip <<< "$(lane SYG_STATUSLINE_HOST_LABEL='Lab Gateway' ANTHROPIC_BASE_URL=http://relay.example.net:8999)")
grep -qF 'Lab Gateway' <<< "$out" && ! grep -qF 'relay.example.net' <<< "$out" \
    && ok "host label: an override label replaces an unknown host" || bad "host label override: $out"
out=$(strip <<< "$(lane SYG_STATUSLINE_HOST_LABEL='Lab Gateway' ANTHROPIC_BASE_URL=https://api.z.ai/api/anthropic)")
grep -q 'z\.ai 5h:' <<< "$out" && ! grep -qF 'Lab Gateway' <<< "$out" \
    && ok "host label: a known lane keeps its name under an override" || bad "host label known lane: $out"
_long_63=$(printf 'x%.0s' {1..100})
_lab_63=$(printf 'Pre\001%s' "$_long_63")
out=$(strip <<< "$(lane SYG_STATUSLINE_HOST_LABEL="$_lab_63" ANTHROPIC_BASE_URL=http://relay.example.net:8999)")
grep -qF "Pre${_long_63:0:61}" <<< "$out" && ! grep -qF $'\001' <<< "$out" \
    && ! grep -qF "Pre${_long_63:0:61}x" <<< "$out" \
    && ok "host label: control characters are stripped and over-length labels capped" \
    || bad "host label cleaning: $out"

# 63y-63aa. Review pins: the nothing-readable fallback under a set table, the override label
# surviving a host-less base URL, and a table name for a path display name beating local model.
mn_table '{"claude-opus-5-5":"Dawn"}'
txt=$(mn_show '{"cwd":"/tmp"}' "$MN")
grep -qF 'local model' <<< "$txt" && ! grep -qF 'unknown' <<< "$txt" \
    && ok "model names: a render with no model in the input shows local model under a table" \
    || bad "model names no model in input: $txt"
out=$(strip <<< "$(lane SYG_STATUSLINE_HOST_LABEL='Lab Gateway' ANTHROPIC_BASE_URL='http://')")
grep -qF 'Lab Gateway' <<< "$out" \
    && ok "host label: a host-less base URL still shows the override label" || bad "host label host-less: $out"
mn_table '{"/srv/m.gguf":"Mine"}'
txt=$(mn_show "$(mn_in "/srv/m.gguf" "feedface1234beef")" "$MN")
grep -qF 'Mine' <<< "$txt" && ! grep -qF 'local model' <<< "$txt" && ! grep -qF '/srv/m.gguf' <<< "$txt" \
    && ok "model names: a table name for a path display name wins over local model" \
    || bad "model names path display name listed: $txt"

# 63ab-63ac. Echo -e would render escape-looking label text as real escapes mid-line (an OSC
# write, a hidden hyperlink, a screen clear, a truncation); the label doubles bare backslashes
# instead, so the bytes show as the text that was set. The line's own marks can hold ESC[31m
# (the ▼ git mark is red unconditionally), so the escape check counts the sequence against a
# no-label render of the same payload: the label must add none.
p=$(mn_in "X" "relay-host")
ref_raw=$(nr "$p" ANTHROPIC_BASE_URL=http://relay.example.net:8999)
out_raw=$(nr "$p" SYG_STATUSLINE_HOST_LABEL='A\e[31mB' ANTHROPIC_BASE_URL=http://relay.example.net:8999)
out=$(strip <<< "$out_raw")
ref_esc=$(grep -o $'\x1b\[31m' <<< "$ref_raw" | wc -l)
out_esc=$(grep -o $'\x1b\[31m' <<< "$out_raw" | wc -l)
[ "$out_esc" = "$ref_esc" ] && grep -qF 'A\e[31mB' <<< "$out" && grep -qF 'SYG:' <<< "$out" \
    && ok "host label: an escape-sequence-looking label renders as literal text" \
    || bad "host label esc text: esc $out_esc vs ref $ref_esc: $out"
out=$(strip <<< "$(nr "$p" SYG_STATUSLINE_HOST_LABEL='X\cY' ANTHROPIC_BASE_URL=http://relay.example.net:8999)")
grep -qF 'X\cY' <<< "$out" && grep -qF 'SYG:' <<< "$out" \
    && ok "host label: a label holding \c does not truncate the line" || bad "host label \\c: $out"

# 80. Host label colour (opt-in, SYG_STATUSLINE_HOST_COLOR): only an unknown
# lane's host label takes it.
relay=http://relay.example.net:8999
hc="${esc}[38;2;18;58;188m"
hraw=$(lane SYG_STATUSLINE_HOST_COLOR=123abc ANTHROPIC_BASE_URL=$relay)
grep -qF "${hc}relay.example.net${esc}[0m" <<< "$hraw" \
    && ok "host colour: set colours an unknown lane's host" || bad "host colour set: $hraw"
hraw=$(lane SYG_STATUSLINE_HOST_COLOR=123abc SYG_STATUSLINE_HOST_LABEL='Lab Gateway' ANTHROPIC_BASE_URL=$relay)
grep -qF "${hc}Lab Gateway${esc}[0m" <<< "$hraw" \
    && ok "host colour: set colours an override label" || bad "host colour override: $hraw"
hraw=$(lane SYG_STATUSLINE_HOST_COLOR=123abc ANTHROPIC_BASE_URL=http://127.0.0.1:8080)
grep -qF "${hc}localhost${esc}[0m" <<< "$hraw" \
    && ok "host colour: set colours the localhost form" || bad "host colour localhost: $hraw"
hraw=$(lane ANTHROPIC_BASE_URL=$relay); hc_unset=$hraw
grep -qF "${esc}[90mrelay.example.net${esc}[0m" <<< "$hraw" \
    && ok "host colour: unset leaves the host gray" || bad "host colour unset: $hraw"
bad_hc=0
for v in 1 zzz 12345 1234567 '#123abc' ''; do
    hraw=$(lane SYG_STATUSLINE_HOST_COLOR="$v" ANTHROPIC_BASE_URL=$relay)
    [ "$hraw" = "$hc_unset" ] || { bad_hc=1; echo "  value [$v] changed the bytes"; }
done
[ "$bad_hc" = 0 ] && ok "host colour: invalid and empty values are off (bytes identical to unset)" || bad "host colour invalid values"
jq 'del(.env.ANTHROPIC_BASE_URL)' "$h/.claude/settings.json" > "$h/.claude/settings.json.new" && mv "$h/.claude/settings.json.new" "$h/.claude/settings.json"
# A known lane's bytes can move between two renders (a reset arrow following the
# clock, a detached quota refresh landing), so a differing pair renders once more.
for _try in 1 2; do
    ref_raw=$(lane ANTHROPIC_BASE_URL=https://api.z.ai/api/anthropic)
    hraw=$(lane SYG_STATUSLINE_HOST_COLOR=123abc ANTHROPIC_BASE_URL=https://api.z.ai/api/anthropic)
    [ "$hraw" = "$ref_raw" ] && break
done
grep -q 'z\.ai 5h:' <<< "$(strip <<< "$hraw")" && [ "$hraw" = "$ref_raw" ] \
    && ok "host colour: the z.ai lane is unchanged" || bad "host colour z.ai lane: $hraw"
for _try in 1 2; do
    ref_raw=$(lane)
    hraw=$(lane SYG_STATUSLINE_HOST_COLOR=123abc)
    [ "$hraw" = "$ref_raw" ] && break
done
grep -qF 'claude.ai' <<< "$hraw" && grep -qF '5h:' <<< "$(strip <<< "$hraw")" && [ "$hraw" = "$ref_raw" ] \
    && ok "host colour: the plan lane is unchanged" || bad "host colour plan lane: $hraw"
# Wrap: a narrow width that wraps, then the width the plain line just fits (less
# the 5-column fit margin), where counted escape bytes would force a second row.
hc_w=$(char_len "$(lane ANTHROPIC_BASE_URL=$relay | strip)")
for wc_case in "30|wraps" "$((hc_w + 5))|just fits"; do
    cols=${wc_case%%|*}
    ref_raw=$(PROBE_COLUMNS=$cols PROBE_WRAP=500 lane ANTHROPIC_BASE_URL=$relay | strip)
    hraw=$(PROBE_COLUMNS=$cols PROBE_WRAP=500 lane SYG_STATUSLINE_HOST_COLOR=123abc ANTHROPIC_BASE_URL=$relay)
    rows=$(grep -c '' <<< "$ref_raw")
    case ${wc_case#*|} in
        wraps) [ "$rows" -ge 2 ] ;;
        *) [ "$rows" = 1 ] ;;
    esac && grep -qF "$hc" <<< "$hraw" && [ "$(strip <<< "$hraw")" = "$ref_raw" ] \
        && ok "host colour: the colour does not count toward width (line ${wc_case#*|})" \
        || bad "host colour wrap, line ${wc_case#*|}: $hraw"
done
hraw=$(lane SYG_STATUSLINE_LABEL_COLOR=d0d0d0 ANTHROPIC_BASE_URL=$relay)
grep -qF "${esc}[90mrelay.example.net${esc}[0m" <<< "$hraw" \
    && ok "host colour: the label colour alone leaves the host gray" || bad "host colour vs label colour: $hraw"

unset TZ LC_ALL

exit $fail
