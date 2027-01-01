#!/bin/bash
# Fixture check for plugins/seyag/bin/claude-usage --ok / --wait against a fake usage cache: the
# week gate stops sessions at 75% (fleet wind-down; the rest is reserved for the owner and
# claude-review), --wait blocks instead of returning at once, and while a session is routed to
# z.ai the gate reads z.ai's quota instead of the plan's (OpenRouter passes). Also pins that
# claude-usage classifies the base-URL host exactly as the statusline does (the Console-key lane
# differs on purpose: CC_ROUTE_PRESET here, a non-empty ANTHROPIC_API_KEY there), and that
# usage-sweep --points consumes the readings log it writes. Also: the caller's model read from its
# session transcript, and --json's scoped string escaping. Also: --all's three lane lines and their
# degrades, --json's lane fields and as_of/source, OpenRouter dollars read-only from the statusline's credits cache,
# per-deployment z.ai week reserve overrides (CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD / _WEEK_RESERVE)
# and the plan-week ones (CLAUDE_USAGE_WEEK_RESERVE_CMD / _WEEK_RESERVE, integer 1-99),
# the extra-usage budget stop (SYG_EXTRA_USAGE_BUDGET_CMD / SYG_EXTRA_USAGE_BUDGET_USD), the
# gate's cache-age / missing-weekly-figure stop (meter=cache) and passed-reset rows, the per-call
# gates file (an executable whose KEY=VALUE stdout overrides the week gate env vars for one call,
# default ${XDG_CONFIG_HOME:-$HOME/.config}/claude-usage/gates, its path settable only in
# config.toml as claude_usage_gates_file: the env var is dropped, inherited envs go stale; the
# file must be owned by the caller and not group- or world-writable — a symlink is judged by its
# target's mode — or it is skipped with one note. The check guards the file's own ownership and
# mode, not replaceable path components, so keep its directory trusted. A file-set _CMD that
# fails falls back to the file's own static when the file prints one, else the
# default, never the env's static) and
# CLAUDE_USAGE_WEEK_STOP_CMD (a dynamic stop for --posture, wins the slot in success and failure)
# and the pre-tap burn pair (CLAUDE_USAGE_PRE_TAP_BURN_LANE / _UNTIL: while a live zai entry
# stands the z.ai 5h gate waives onto a pass line with the burn token, the week-reserve leg
# never does, an expired or malformed entry is ignored with one stderr note, and the plan
# branch and every other mode stay byte-identical).
# Usage: tests/claude-usage.probe.sh   (from anywhere; never touches the real cache, settings or API)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CU=${CLAUDE_USAGE_BIN:-"$REPO/plugins/seyag/bin/claude-usage"} # override: test another build
SL="$REPO/plugins/seyag/bin/statusline"
US="$REPO/plugins/seyag/bin/usage-sweep"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/claude-statusline" "$tmp/.claude" "$tmp/.local/bin"
# Hermetic: a routed session exports its base URL, key and route marker, and the script prefers
# them; drop every ambient var this probe's tools read so any session can run it.
# shellcheck disable=SC2046 # word-splitting the variable-name list is the point
unset $(compgen -v | grep -E '^(ANTHROPIC_|CC_ROUTE_|SYG_|ZAI_SPEND_|CLAUDE_USAGE_|XDG_)') \
    CLAUDE_CODE_SESSION_ID CLAUDE_PLUGIN_REGISTRY OPENROUTER_CREDITS_URL CLAUDE_PROJECT_DIR
# Keep XDG_CONFIG_HOME unset so $HOME/.config/seyag/config.toml resolves inside $tmp.
export HOME="$tmp"
# HOME points the script's routing check at a fixture settings.json, never the real routing.
route_url()       { jq -n --arg u "$1" '{env: {ANTHROPIC_BASE_URL: $u}}' > "$tmp/.claude/settings.json"; }
route_anthropic() { route_url https://api.anthropic.com; }
route_zai()       { route_url https://api.z.ai/api/anthropic; }
route_anthropic
# Every run logs its reading: keep the fixtures out of the real ~/.local/state log.
export XDG_STATE_HOME="$tmp/state"
# api-credit: a fixture stub, never the real ledger. It answers only `balance --json` (the plain
# text is not the shape claude-usage reads); "fail" exits 2 like api-credit without a ledger.
credit_stub() { # credit_stub <balance json | fail>
    if [ "$1" = fail ]; then
        printf '#!/bin/sh\necho "api-credit: SYG_CREDIT_LEDGER is not set" >&2\nexit 2\n' > "$tmp/api-credit"
    else
        printf '#!/bin/sh\n[ "$1 $2" = "balance --json" ] && { echo %s; exit 0; }\necho "api plain text"\n' "'$1'" > "$tmp/api-credit"
    fi
    chmod +x "$tmp/api-credit"
}
credit_stub fail
export CLAUDE_USAGE_API_CREDIT="$tmp/api-credit"
log="$tmp/state/claude-usage/readings.jsonl"

# fixture <5h %> <week %> <fable %>: a fresh cache (mtime now), so the script never refreshes.
fixture() {
    # an optional 4th arg is the weekly resets_at as JSON (a quoted string, or null); default 2099
    local wr_json='"2099-01-07T00:00:00.000000+00:00"'
    [ -z "${4:-}" ] || wr_json=$4
    jq -n --argjson f "$1" --argjson w "$2" --argjson m "$3" --argjson wr "$wr_json" '{
        five_hour: {utilization: $f, resets_at: "2099-01-01T00:00:00.000000+00:00"},
        seven_day: {utilization: $w, resets_at: $wr},
        limits: [{kind: "weekly_scoped", percent: $m, scope: {model: {display_name: "Fable"}}}]}' \
        > "$tmp/claude-statusline/usage.json"
}
# fixture_extra <5h %> <week %> <fable %> <is_enabled> <spend_limit_reached|omit for an absent key> <disabled_reason|null> [<spend.used json>]
fixture_extra() {
    fixture "$1" "$2" "$3"
    jq --argjson en "$4" --argjson lim "$5" --arg dr "${6:-null}" --argjson su "${7:-null}" \
        '. + {extra_usage: ({is_enabled: $en, disabled_reason: (if $dr == "null" or $dr == "" then null else $dr end)}
             + (if $lim == "omit" then {} else {spend_limit_reached: $lim} end))}
         + (if $su == null then {} else {spend: {used: $su}} end)' \
        "$tmp/claude-statusline/usage.json" > "$tmp/claude-statusline/usage.json.tmp"
    mv "$tmp/claude-statusline/usage.json.tmp" "$tmp/claude-statusline/usage.json"
}
run() { HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" "$@"; }

# normalize_spans: collapse the two now-derived spans the bin renders
# ("in <N>h <M>m" and "in <N>d <H>h", plugins/seyag/bin/claude-usage reset_in and plan_line)
# to a stable token, so two renders taken across a minute boundary still
# compare equal (TASK-405 flake 1). Everything else compares byte-exact.
# The two forms get distinct tokens (SPAN_HM, SPAN_DH), so a render that swaps the 5h form for
# the week form no longer compares equal. A render cannot cross from one form to the other between
# two compared runs: the fixtures' resets are decades away, so the form is fixed for each fixture.
normalize_spans() {
    sed -E -e 's/in [0-9]+h [0-9]+m/in SPAN_HM/g' -e 's/in [0-9]+d [0-9]+h/in SPAN_DH/g'
}

# normalize_spans self-tests (TASK-405): pin the helper against silent regex rot. Placed here,
# before S3, so a helper regression reddens before the mode-equivalence rows that depend on it.
t=$(printf 'x (resets 03:00, in 1h 59m) y (resets Mon Jan 7 00:00, in 26543d 4h) z' | normalize_spans)
u=$(printf 'x (resets 03:00, in 2h 3m) y (resets Mon Jan 7 00:00, in 26544d 5h) z' | normalize_spans)
[ "$t" = 'x (resets 03:00, in SPAN_HM) y (resets Mon Jan 7 00:00, in SPAN_DH) z' ] && [ "$t" = "$u" ] \
    && ok "normalize_spans strips the two ticking span forms (TASK-405)" \
    || bad "normalize_spans strips the two ticking span forms (TASK-405): got [$t] / [$u]"
t=$(printf 'x in 1h 59m' | normalize_spans); u=$(printf 'x in 1d 5h' | normalize_spans)
[ "$t" != "$u" ] && ok "normalize_spans keeps the two span forms apart" \
    || bad "normalize_spans keeps the two span forms apart: got [$t] / [$u]"
t=$(printf 'claude-usage: 5h 10%% (resets 03:00) week 50%% in 2026-12-11T19:00Z, in the end' | normalize_spans)
[ "$t" = 'claude-usage: 5h 10% (resets 03:00) week 50% in 2026-12-11T19:00Z, in the end' ] \
    && ok "normalize_spans passes span-free text through unchanged (TASK-405)" \
    || bad "normalize_spans passes span-free text through unchanged (TASK-405): got [$t]"

fixture 10 50 0
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=50%<75% source=api" ] \
    && ok "week 50%: --ok passes with stderr verdict line" || bad "week 50%: rc=$rc out=[$out] err=[$err]"
fixture 10 74 0
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=74%<75% source=api" ] \
    && ok "week 74%: --ok passes with stderr verdict line" || bad "week 74%: rc=$rc out=[$out] err=[$err]"
fixture 10 75 0
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=75%>=75% source=api" ] \
    && ok "week 75%: --ok fails (wind-down, week binding verdict)" || bad "week 75%: rc=$rc out=[$out] err=[$err]"
fixture 10 99 0
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=99%>=75% source=api" ] \
    && ok "week 99%: --ok fails (week binding verdict)" || bad "week 99%: rc=$rc out=[$out] err=[$err]"
fixture 95 10 0
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=5h 5h=95%>=90% week=10%<75% source=api" ] \
    && ok "5h 95%: --ok fails (5h binding verdict)" || bad "5h 95%: rc=$rc out=[$out] err=[$err]"
# The week reserve is overridable; a non-integer override keeps the default (and doesn't crash).
fixture 10 80 0
CLAUDE_USAGE_WEEK_RESERVE=85 run --ok 90 2>/dev/null; [ $? = 0 ] && ok "week 80% with CLAUDE_USAGE_WEEK_RESERVE=85: passes" || bad "week reserve override: --ok should pass"
CLAUDE_USAGE_WEEK_RESERVE=lots run --ok 90 2>/dev/null; [ $? = 1 ] && ok "week 80% with a non-integer reserve: default 75 gates" || bad "week reserve 'lots': --ok should fail"
# The plan week's reserve can follow a deployment command: CLAUDE_USAGE_WEEK_RESERVE_CMD (trimmed
# integer 1-99 under a 5 s timeout, wins in success and failure; the static CLAUDE_USAGE_WEEK_RESERVE
# is only the fallback it names). Scoped to the plan --ok branch: non-gate runs never fork it.
wr_note() { printf 'claude-usage: CLAUDE_USAGE_WEEK_RESERVE_CMD gave no usable reserve (exit %s); plan week reserve falls back to week_reserve (%s)\n%s' "$1" "$2" "$3"; }
wr_ignored() { printf 'claude-usage: CLAUDE_USAGE_WEEK_RESERVE=%s ignored: not an integer 1-99; using the default 75\n%s' "$1" "$2"; }
fixture 10 85 0
out=$(run --ok 90 2>/dev/null); [ $? = 1 ] && ok "week 85% with no CMD and no static: default 75 gates" || bad "week 85% base shape: --ok should fail"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD='echo 99' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=85%<99% source=api" ] \
    && ok "week 85% with CLAUDE_USAGE_WEEK_RESERVE_CMD='echo 99': passes with 99% verdict" \
    || bad "plan CMD 99 pass: rc=$rc out=[$out] err=[$err]"
plan_fail75="claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=85%>=75% source=api"
for bad_plan_cmd in 'echo x' 'true' 'echo 0' 'echo 100'; do
    out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$bad_plan_cmd" run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$(wr_note 0 75 "$plan_fail75")" ] \
        && ok "plan CMD invalid ($bad_plan_cmd): notes exit 0 and falls back to week_reserve (75)" \
        || bad "plan CMD invalid ($bad_plan_cmd): rc=$rc out=[$out] err=[$err]"
done
# A digit string longer than the static clamps accept (8 chars) is unusable too — and must be
# rejected by the length guard, not by the [-ge] comparison, which would print "integer
# expected" on this script's stderr ahead of the note.
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD='printf "123456789012345678901234567890\n"' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$(wr_note 0 75 "$plan_fail75")" ] \
    && ok "plan CMD prints 30 digits: over-length, notes (exit 0) and falls back to week_reserve (75)" \
    || bad "plan CMD 30 digits: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="printf '99\n'; exit 3" run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$(wr_note 3 75 "$plan_fail75")" ] \
    && ok "plan CMD exit 3 with output 99: notes (exit 3), falls back to week_reserve (75)" \
    || bad "plan CMD exit 3: rc=$rc out=[$out] err=[$err]"
t0=${EPOCHREALTIME/./}
out=$(timeout 25 env CLAUDE_USAGE_WEEK_RESERVE_CMD='sleep 30; echo 99' HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
t1=${EPOCHREALTIME/./}; elapsed=$(( (t1 - t0) / 1000 )) # EPOCHREALTIME carries microseconds
[ $rc = 1 ] && [ "$elapsed" -ge 4500 ] && [ "$elapsed" -le 20000 ] && [ -z "$out" ] && [ "$err" = "$(wr_note 124 75 "$plan_fail75")" ] \
    && ok "plan CMD 'sleep 30': the default 5 s helper timeout cuts it (exit 124), verdict in ${elapsed}ms (4.5-20 s)" \
    || bad "plan CMD timeout: rc=$rc elapsed=${elapsed}ms err=[$err]"
# CLAUDE_USAGE_CMD_TIMEOUT=1 (env-only knob): a helper that ignores TERM survives the TERM, so the -k 1 KILL cuts it (exit 137).
# The helper execs its sleep so the TERM-ignoring process IS the monitored one: whether timeout's KILL also reaches
# the process group varies by coreutils version (a forked, TERM-ignoring grandchild outlived it on a CI runner).
fixture 10 85 0
t0=${EPOCHREALTIME/./}
out=$(CLAUDE_USAGE_CMD_TIMEOUT=1 CLAUDE_USAGE_WEEK_RESERVE_CMD='trap "" TERM; exec sleep 30' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
t1=${EPOCHREALTIME/./}; elapsed=$(( (t1 - t0) / 1000 ))
[ $rc = 1 ] && [ "$elapsed" -le 20000 ] && [ -z "$out" ] && [ "$err" = "$(wr_note 137 75 "$plan_fail75")" ] \
    && ok "plan CMD traps TERM under CLAUDE_USAGE_CMD_TIMEOUT=1: the -k 1 KILL cuts it (exit 137), reserve falls back, in ${elapsed}ms" \
    || bad "plan CMD TERM trap: rc=$rc elapsed=${elapsed}ms err=[$err]"
# The helper timeout's argv: a PATH timeout shim records each call's arguments, then runs the real
# timeout. Each value pins the seconds the bin passes (-k 1 <seconds>); unset, empty, zero, non-integer
# and over-length values keep the 5 s default.
REAL_TIMEOUT=$(command -v timeout)
timeoutstub="$tmp/timeoutstub"; mkdir -p "$timeoutstub"
cat > "$timeoutstub/timeout" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$TIMEOUT_MARK"
exec "$REAL_TIMEOUT" "$@"
EOF
chmod +x "$timeoutstub/timeout"
# timeout_argv_case <knob value | unset> <expected seconds>: the plan CMD's helper runs under the shim;
# the mark must hold the exact line "-k 1 <seconds> bash -c echo 95". unset = the knob is not passed.
timeout_argv_case() {
    local v=$1 want=$2 mark="$tmp/timeout-mark" knob=() label
    rm -f "$mark"
    if [ "$v" = unset ]; then label="unset"; else knob=(CLAUDE_USAGE_CMD_TIMEOUT="$v"); label=$(printf "'%s'" "$v"); fi
    fixture 10 85 0
    env PATH="$timeoutstub:$PATH" TIMEOUT_MARK="$mark" REAL_TIMEOUT="$REAL_TIMEOUT" "${knob[@]}" CLAUDE_USAGE_WEEK_RESERVE_CMD='echo 95' HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --ok 90 >/dev/null 2>&1
    grep -qxF -- "-k 1 $want bash -c echo 95" "$mark" 2>/dev/null \
        && ok "CLAUDE_USAGE_CMD_TIMEOUT=$label: the plan helper runs as timeout -k 1 $want" \
        || bad "CLAUDE_USAGE_CMD_TIMEOUT=$label: expected timeout -k 1 $want, mark=[$(cat "$mark" 2>/dev/null)]"
}
timeout_argv_case unset 5
timeout_argv_case '' 5
timeout_argv_case abc 5
timeout_argv_case 0 5
timeout_argv_case 000 5
timeout_argv_case 00000001 1
timeout_argv_case 000000001 5
timeout_argv_case 7 7
out=$(CLAUDE_USAGE_WEEK_RESERVE=90 CLAUDE_USAGE_WEEK_RESERVE_CMD='echo 99' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=85%<99% source=api" ] \
    && ok "plan CMD wins over static CLAUDE_USAGE_WEEK_RESERVE=90 on success" \
    || bad "plan CMD over static success: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_WEEK_RESERVE=90 CLAUDE_USAGE_WEEK_RESERVE_CMD='echo x' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "$(wr_note 0 90 "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=85%<90% source=api")" ] \
    && ok "plan CMD failure falls back to week_reserve (static 90), the note names it" \
    || bad "plan CMD fallback to static 90: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD='printf " \t099\n "' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=85%<99% source=api" ] \
    && ok "plan CMD trims outer whitespace and base-10 parses 099 (upper bound 99)" \
    || bad "plan CMD pad/099: rc=$rc out=[$out] err=[$err]"
# The plan CMD is consulted in the --ok plan branch only: a plain run and --json never fork it.
rm -f "$tmp/wr-ran"
fixture 10 50 0
CLAUDE_USAGE_WEEK_RESERVE_CMD="touch '$tmp/wr-ran'; echo 90" run >/dev/null 2>&1
CLAUDE_USAGE_WEEK_RESERVE_CMD="touch '$tmp/wr-ran'; echo 90" run --json >/dev/null 2>&1
[ ! -e "$tmp/wr-ran" ] && ok "plain line and --json on the plan lane never run WEEK_RESERVE_CMD" \
    || bad "non-gate plan invocation ran WEEK_RESERVE_CMD"
fixture 10 80 0
for bad_static in 0 100 abc; do
    out=$(CLAUDE_USAGE_WEEK_RESERVE=$bad_static run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$(wr_ignored "$bad_static" "claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=80%>=75% source=api")" ] \
        && ok "static CLAUDE_USAGE_WEEK_RESERVE=$bad_static: ignored with the note, default 75 gates" \
        || bad "static $bad_static: rc=$rc out=[$out] err=[$err]"
done
# The clamp applies on every run, but its note is gate-path only (it prints once at the head
# of the --ok gate branch): a plain run with a bad static stays quiet on stderr.
out=$(CLAUDE_USAGE_WEEK_RESERVE=lots run 2>"$tmp/err"); rc=$?
[ $rc = 0 ] && [ ! -s "$tmp/err" ] \
    && ok "plain run with a bad CLAUDE_USAGE_WEEK_RESERVE: exit 0, stderr empty (note is gate-path only)" \
    || bad "plain run bad static: rc=$rc err=[$(cat "$tmp/err")]"
# The note lives at the gate head, not inside the plan branch's CMD fallback: a bad static with
# a SUCCEEDING CMD still notes (exactly once), and the CMD wins the slot.
fixture 10 85 0
out=$(CLAUDE_USAGE_WEEK_RESERVE=lots CLAUDE_USAGE_WEEK_RESERVE_CMD='echo 99' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "$(wr_ignored lots "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=85%<99% source=api")" ] \
    && ok "plan --ok with a bad static AND a succeeding CMD: the note prints once and the CMD wins the slot (85%<99%)" \
    || bad "plan bad static + CMD: rc=$rc out=[$out] err=[$err]"

# End to end: the real helper wired to the real gate. SYG_WEEK_BURN_NOW rides the run env and
# inherits through the CMD fork; the fixture readings and .last live under the probe's own
# XDG_STATE_HOME. The cache's week reset sits at T+20000 (not the 2099 default) because the
# gate run logs its own reading first: the appended row carries the cache's reset and becomes
# the helper's latest row, so the near reset has to ride the cache for the reset to be 20000 s
# out at all.
T=$(date +%s)
jq -n --arg wr "$(date -u -d "@$((T + 20000))" +%Y-%m-%dT%H:%M:%SZ)" '{
    five_hour: {utilization: 10, resets_at: "2099-01-01T00:00:00.000000+00:00"},
    seven_day: {utilization: 85, resets_at: $wr},
    limits: []}' > "$tmp/claude-statusline/usage.json"
{ printf '{"epoch":%s,"five_hour_pct":0,"weekly_pct":90,"weekly_resets_at":%s,"ts":"fixture"}\n' "$((T - 18000))" "$((T + 20000))"; } > "$log"
printf '%s\n' "$T" > "$log.last"
out=$(SYG_WEEK_BURN_NOW=$T CLAUDE_USAGE_WEEK_RESERVE_CMD="$REPO/plugins/seyag/bin/week-burn-window" run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=85%<99% source=api" ] \
    && ok "end to end: week-burn-window on a fresh fetch answers 99, the gate passes week=85%<99%" \
    || bad "end-to-end fresh: rc=$rc out=[$out] err=[$err] log=[$(cat "$log")]"
# Degraded sibling: the same fixture with the row old enough to be stale and the fetch record
# gone. log_reading recreates .last at the cache mtime (and appends the run's own reading)
# before the helper fork, so staleness is pinned by pushing the test clock past STALE_MAX_S
# from both the row and the recreated fetch record: the helper holds 75 and the gate fails.
{ printf '{"epoch":%s,"five_hour_pct":0,"weekly_pct":90,"weekly_resets_at":%s,"ts":"fixture"}\n' "$((T - 19800))" "$((T + 20000))"; } > "$log"
rm -f "$log.last"
out=$(SYG_WEEK_BURN_NOW=$((T + 12000)) CLAUDE_USAGE_WEEK_RESERVE_CMD="$REPO/plugins/seyag/bin/week-burn-window" run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=85%>=75% source=api" ] \
    && ok "end to end: stale row with no fresh fetch — week-burn-window holds 75, the gate fails week=85%>=75%" \
    || bad "end-to-end degraded: rc=$rc out=[$out] err=[$err] log=[$(cat "$log")]"
rm -f "$log" "$log.last"
# A stale cache whose refresh fails (no credentials in hermetic HOME) discloses its age on the verdict line.
fixture 10 50 0; touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=50%<75% source=api (cache 10m old)" ] \
    && ok "stale cache (10m old, refresh fails): --ok appends (cache 10m old) to verdict" || bad "stale cache verdict: rc=$rc out=[$out] err=[$err]"

# Paid extra usage opt-in (CLAUDE_USAGE_EXTRA_OK=1): lifts only the weekly reserve while extra_usage is enabled, under spend limit, and under budget.
usd0='{"currency":"USD","amount_minor":0,"exponent":2}'
fixture_extra 10 98 0 true false null "$usd0"
out=$(CLAUDE_USAGE_EXTRA_OK=1 SYG_EXTRA_USAGE_BUDGET_USD=100 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=plan 5h=10%<90% week=98%>=75% extra=\$100.00 left of \$100.00 (extra usage bills only at 100%) source=api" ] \
    && ok "extra-usage opted in + on at week 98%: passes with meter=plan and the at-100% note" || bad "extra-usage pass: rc=$rc out=[$out] err=[$err]"
# The meter names the biller: below 100% of the week the pass still bills the plan (meter=plan,
# note); at 100%+ it genuinely bills extra usage (meter=extra-usage, no note).
fixture_extra 10 100 0 true false null "$usd0"
out=$(CLAUDE_USAGE_EXTRA_OK=1 SYG_EXTRA_USAGE_BUDGET_USD=100 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=extra-usage 5h=10%<90% week=100%>=75% extra=\$100.00 left of \$100.00 source=api" ] \
    && ok "extra-usage opted in + on at week exactly 100%: bills extra usage, meter=extra-usage, no note" || bad "extra-usage week=100 pass: rc=$rc out=[$out] err=[$err]"
fixture_extra 10 98 0 false false out_of_credits
out=$(CLAUDE_USAGE_EXTRA_OK=1 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=98%>=75% extra=off (out_of_credits) source=api" ] \
    && ok "extra-usage opted in + off (out_of_credits): fails with extra=off (out_of_credits)" || bad "extra-usage out_of_credits: rc=$rc out=[$out] err=[$err]"
fixture_extra 10 98 0 true true null
out=$(CLAUDE_USAGE_EXTRA_OK=1 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=98%>=75% extra=off (spend_limit_reached) source=api" ] \
    && ok "extra-usage opted in + spend_limit_reached: fails with extra=off (spend_limit_reached)" || bad "extra-usage spend_limit_reached: rc=$rc out=[$out] err=[$err]"
fixture 10 98 0
out=$(CLAUDE_USAGE_EXTRA_OK=1 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=98%>=75% extra=off (disabled) source=api" ] \
    && ok "extra-usage opted in + no extra_usage key: fails with extra=off (disabled)" || bad "extra-usage missing key: rc=$rc out=[$out] err=[$err]"
fixture_extra 10 98 0 true false null
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=98%>=75% source=api" ] \
    && ok "extra-usage on, not opted in: fails with today's exact week line" || bad "extra-usage not opted in: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_EXTRA_OK=yes run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=98%>=75% source=api" ] \
    && ok "CLAUDE_USAGE_EXTRA_OK=yes: fails with today's exact week line" || bad "extra-usage =yes: rc=$rc out=[$out] err=[$err]"
fixture_extra 95 98 0 true false null
out=$(CLAUDE_USAGE_EXTRA_OK=1 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=5h 5h=95%>=90% week=98%>=75% source=api" ] \
    && ok "extra-usage opted in + 5h 95%: fails with meter=5h, no suffix" || bad "extra-usage 5h 95%: rc=$rc out=[$out] err=[$err]"
fixture_extra 10 98 100 true false null "$usd0"
out=$(CLAUDE_USAGE_EXTRA_OK=1 SYG_EXTRA_USAGE_BUDGET_USD=100 CLAUDE_USAGE_MODEL=claude-fable-5-1 HOME="$tmp" XDG_CACHE_HOME="$tmp" "$CU" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=model-cap model=Fable cap=100%>=100% source=api" ] \
    && ok "extra-usage opted in + Fable cap 100% on Fable: fails with model-cap line" || bad "extra-usage Fable cap: rc=$rc out=[$out] err=[$err]"
fixture_extra 10 50 0 true false null
out=$(CLAUDE_USAGE_EXTRA_OK=1 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=50%<75% source=api" ] \
    && ok "extra-usage opted in at week 50%: unchanged normal meter=5h pass line" || bad "extra-usage week 50%: rc=$rc out=[$out] err=[$err]"
# The pass spends money, so it fails closed. extra_raw <5h> <week> <extra_usage JSON> [<spend.used json>]: any shape.
extra_raw() {
    fixture "$1" "$2" 0
    jq --argjson x "$3" --argjson su "${4:-null}" '. + {extra_usage: $x} + (if $su == null then {} else {spend: {used: $su}} end)' "$tmp/claude-statusline/usage.json" > "$tmp/claude-statusline/usage.json.tmp"
    mv "$tmp/claude-statusline/usage.json.tmp" "$tmp/claude-statusline/usage.json"
}
# expect_opt <rc> <stderr line> <label> [extra env ...]: one opted-in --ok 90 run.
expect_opt() {
    local want_rc=$1 want=$2 label=$3; shift 3
    out=$(env CLAUDE_USAGE_EXTRA_OK=1 "$@" HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ "$rc" = "$want_rc" ] && [ -z "$out" ] && [ "$err" = "$want" ] && ok "$label" || bad "$label: rc=$rc out=[$out] err=[$err]"
}
wk98="claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=98%>=75%"
extra_raw 10 98 '{"is_enabled": true}'
expect_opt 1 "$wk98 extra=off (disabled) source=api" "extra-usage: spend_limit_reached missing fails closed"
extra_raw 10 98 '{"is_enabled": true, "spend_limit_reached": null}'
expect_opt 1 "$wk98 extra=off (disabled) source=api" "extra-usage: spend_limit_reached null fails closed"
extra_raw 10 98 '{"is_enabled": true, "spend_limit_reached": "true"}'
expect_opt 1 "$wk98 extra=off (disabled) source=api" "extra-usage: spend_limit_reached \"true\" (string) fails closed"
extra_raw 10 98 '{"is_enabled": "true", "spend_limit_reached": false}'
expect_opt 1 "$wk98 extra=off (disabled) source=api" "extra-usage: is_enabled \"true\" (string) fails closed"
extra_raw 10 98 '"on"'
expect_opt 1 "$wk98 extra=off (disabled) source=api" "extra-usage: extra_usage a string fails closed"
extra_raw 10 98 '[true]'
expect_opt 1 "$wk98 extra=off (disabled) source=api" "extra-usage: extra_usage an array fails closed"
extra_raw 10 98 '{"is_enabled": true, "spend_limit_reached": true, "disabled_reason": "x"}'
expect_opt 1 "$wk98 extra=off (spend_limit_reached) source=api" "extra-usage: spend_limit_reached wins over disabled_reason"
extra_raw 10 98 '{"is_enabled": true, "spend_limit_reached": false, "disabled_reason": "x"}' "$usd0"
expect_opt 0 "claude-usage: --ok pass lane=anthropic meter=plan 5h=10%<90% week=98%>=75% extra=\$100.00 left of \$100.00 (extra usage bills only at 100%) source=api" "extra-usage: on and under the limit passes whatever disabled_reason says" SYG_EXTRA_USAGE_BUDGET_USD=100
extra_raw 10 98 '{"is_enabled": false, "spend_limit_reached": false, "disabled_reason": "a b\nFAKE ok"}'
expect_opt 1 "$wk98 extra=off (a_b_FAKE_ok) source=api" "extra-usage: disabled_reason reduced to [A-Za-z0-9_.-]"
# Boundaries: 5h exactly at the threshold stays a 5h fail; the week exactly at the reserve takes the extra pass.
extra_raw 90 98 '{"is_enabled": true, "spend_limit_reached": false}'
expect_opt 1 "claude-usage: --ok FAIL lane=anthropic meter=5h 5h=90%>=90% week=98%>=75% source=api" "extra-usage: 5h at the threshold still fails on 5h"
extra_raw 10 75 '{"is_enabled": true, "spend_limit_reached": false}' "$usd0"
expect_opt 0 "claude-usage: --ok pass lane=anthropic meter=plan 5h=10%<90% week=75%>=75% extra=\$100.00 left of \$100.00 (extra usage bills only at 100%) source=api" "extra-usage: week at the reserve passes on extra usage" SYG_EXTRA_USAGE_BUDGET_USD=100
# Only exactly 1 opts in.
for v in 0 "" 10 true; do
    extra_raw 10 98 '{"is_enabled": true, "spend_limit_reached": false}'
    out=$(CLAUDE_USAGE_EXTRA_OK="$v" run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 1 ] && [ "$err" = "$wk98 source=api" ] && ok "CLAUDE_USAGE_EXTRA_OK='$v': not opted in" || bad "CLAUDE_USAGE_EXTRA_OK='$v': rc=$rc err=[$err]"
done
# A stale cache (refresh fails in the hermetic HOME) never passes on extra usage: 10m > 2 x 120 s.
extra_raw 10 98 '{"is_enabled": true, "spend_limit_reached": false}'; touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
expect_opt 1 "$wk98 extra=off (stale) source=api (cache 10m old)" "extra-usage: a cache older than two TTLs fails closed"
# Within two TTLs it still passes, with the age disclosed: 3m old with CLAUDE_USAGE_TTL=120 (> 1 TTL, < 2).
extra_raw 10 98 '{"is_enabled": true, "spend_limit_reached": false}' "$usd0"; touch -d "@$(($(date +%s) - 180))" "$tmp/claude-statusline/usage.json"
expect_opt 0 "claude-usage: --ok pass lane=anthropic meter=plan 5h=10%<90% week=98%>=75% extra=\$100.00 left of \$100.00 (extra usage bills only at 100%) source=api (cache 3m old)" "extra-usage: a cache within two TTLs passes and discloses its age" SYG_EXTRA_USAGE_BUDGET_USD=100
# A long TTL doesn't stretch it: with CLAUDE_USAGE_TTL=3600 the ceiling is 10 minutes (11m fails, 9m passes).
extra_raw 10 98 '{"is_enabled": true, "spend_limit_reached": false}'; touch -d "@$(($(date +%s) - 660))" "$tmp/claude-statusline/usage.json"
expect_opt 1 "$wk98 extra=off (stale) source=api" "extra-usage: TTL 3600, an 11m cache fails closed (10-minute ceiling)" CLAUDE_USAGE_TTL=3600
extra_raw 10 98 '{"is_enabled": true, "spend_limit_reached": false}' "$usd0"; touch -d "@$(($(date +%s) - 540))" "$tmp/claude-statusline/usage.json"
expect_opt 0 "claude-usage: --ok pass lane=anthropic meter=plan 5h=10%<90% week=98%>=75% extra=\$100.00 left of \$100.00 (extra usage bills only at 100%) source=api" "extra-usage: TTL 3600, a 9m cache passes" CLAUDE_USAGE_TTL=3600 SYG_EXTRA_USAGE_BUDGET_USD=100
# --wait inherits the opt-in: at week 98% with extra usage on it returns at once.
# "Returns at once" --wait rows run under a 25 s watchdog: a blocked --wait parks in its 120 s retry sleep, so
# 25 s still separates the two, where a 5 s watchdog times out under suite load (rc 124).
extra_raw 10 98 '{"is_enabled": true, "spend_limit_reached": false}' "$usd0"
out=$(timeout 25 env CLAUDE_USAGE_EXTRA_OK=1 SYG_EXTRA_USAGE_BUDGET_USD=100 HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --wait 2>/dev/null); rc=$?
[ $rc = 0 ] && grep -q "week 98%" <<< "$out" && ok "extra-usage: --wait returns at once when opted in" || bad "extra-usage --wait: rc=$rc out=[$out]"

# The balance suffix and budget gate (SYG_EXTRA_USAGE_BUDGET_CMD / SYG_EXTRA_USAGE_BUDGET_USD):
# an extra-usage --ok pass requires a readable spend strictly under the budget and gains ` extra=…`
# after week=; the plain line gains ` · extra …` after the plan windows.
no_budget_hint="no readable budget; set SYG_EXTRA_USAGE_BUDGET_CMD or SYG_EXTRA_USAGE_BUDGET_USD, or re-anchor what the command reads"
fixture_extra 10 98 0 true false null '{"currency":"USD","amount_minor":1234,"exponent":2}'
expect_opt 0 "claude-usage: --ok pass lane=anthropic meter=plan 5h=10%<90% week=98%>=75% extra=\$87.66 left of \$100.00 (extra usage bills only at 100%) source=api" \
    "extra-usage pass with a \$100 budget: gains 'extra=\$87.66 left of \$100.00'" SYG_EXTRA_USAGE_BUDGET_USD=100
expect_opt 1 "$wk98 extra=off (no budget) source=api: $no_budget_hint" \
    "extra-usage without a budget: FAILs with extra=off (no budget) and hint"
fixture_extra 10 98 0 true false null '{"currency":"USD","amount_minor":6000,"exponent":2}'
expect_opt 1 "$wk98 extra=off (over budget) source=api: \$60.00 used of \$50.00; re-anchor the budget source after a purchase" \
    "extra-usage over budget: FAILs with extra=off (over budget) and hint" SYG_EXTRA_USAGE_BUDGET_USD=50
fixture_extra 10 98 0 true false null '{"currency":"USD","amount_minor":1234,"exponent":2}'
expect_opt 1 "$wk98 extra=off (over budget) source=api: \$12.34 used of \$0.00; re-anchor the budget source after a purchase" \
    "extra-usage with budget 0: FAILs with extra=off (over budget) and hint" SYG_EXTRA_USAGE_BUDGET_USD=0
# I5 new rows: command vs env, command failure shapes, timeout, boundaries, missing spend, single-run counter, plain line, --wait block.
fixture_extra 10 98 0 true false null '{"currency":"USD","amount_minor":1234,"exponent":2}'
expect_opt 0 "claude-usage: --ok pass lane=anthropic meter=plan 5h=10%<90% week=98%>=75% extra=\$87.66 left of \$100.00 (extra usage bills only at 100%) source=api" \
    "extra-usage budget: SYG_EXTRA_USAGE_BUDGET_CMD beats SYG_EXTRA_USAGE_BUDGET_USD" SYG_EXTRA_USAGE_BUDGET_USD=50 SYG_EXTRA_USAGE_BUDGET_CMD='printf " \t100\n "'
expect_opt 1 "$wk98 extra=off (no budget) source=api: $no_budget_hint" \
    "extra-usage budget: empty CMD stdout (exit 0) with env set FAILs no budget (no fallback)" SYG_EXTRA_USAGE_BUDGET_USD=100 SYG_EXTRA_USAGE_BUDGET_CMD='true'
expect_opt 1 "$wk98 extra=off (no budget) source=api: $no_budget_hint" \
    "extra-usage budget: non-zero CMD exit with valid stdout FAILs no budget" SYG_EXTRA_USAGE_BUDGET_USD=100 SYG_EXTRA_USAGE_BUDGET_CMD='echo 100; exit 1'
expect_opt 1 "$wk98 extra=off (no budget) source=api: $no_budget_hint" \
    "extra-usage budget: text CMD stdout FAILs no budget" SYG_EXTRA_USAGE_BUDGET_USD=100 SYG_EXTRA_USAGE_BUDGET_CMD='echo nope'
expect_opt 1 "$wk98 extra=off (no budget) source=api: $no_budget_hint" \
    "extra-usage budget: two-line CMD stdout FAILs no budget" SYG_EXTRA_USAGE_BUDGET_USD=100 SYG_EXTRA_USAGE_BUDGET_CMD=$'printf "100\\n200\\n"'
t0_bcmd=$(date +%s)
expect_opt 1 "$wk98 extra=off (no budget) source=api: $no_budget_hint" \
    "extra-usage budget: hanging CMD with TIMEOUT=1 FAILs no budget" SYG_EXTRA_USAGE_BUDGET_USD=100 SYG_EXTRA_USAGE_BUDGET_CMD='sleep 60' SYG_EXTRA_USAGE_BUDGET_CMD_TIMEOUT=1
[ "$(( $(date +%s) - t0_bcmd ))" -lt 30 ] && ok "extra-usage budget: hanging CMD timed out within 30 s" || bad "extra-usage budget timeout took >= 30 s"
t0_bcmd=$(date +%s)
expect_opt 0 "claude-usage: --ok pass lane=anthropic meter=plan 5h=10%<90% week=98%>=75% extra=\$87.66 left of \$100.00 (extra usage bills only at 100%) source=api" \
    "extra-usage budget: CMD with background child ('sleep 60 & echo 100') passes" SYG_EXTRA_USAGE_BUDGET_CMD='sleep 60 & echo 100' SYG_EXTRA_USAGE_BUDGET_CMD_TIMEOUT=1
[ "$(( $(date +%s) - t0_bcmd ))" -lt 30 ] && ok "extra-usage budget: background child ('sleep 60 & echo 100') finished under 30 s" || bad "extra-usage budget background child took >= 30 s"
t0_bcmd=$(date +%s)
out=$( (sleep 60 2>/dev/null &) | env CLAUDE_USAGE_EXTRA_OK=1 SYG_EXTRA_USAGE_BUDGET_CMD='cat; echo 100' SYG_EXTRA_USAGE_BUDGET_CMD_TIMEOUT=1 HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --ok 90 2>"$tmp/err" ); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=plan 5h=10%<90% week=98%>=75% extra=\$87.66 left of \$100.00 (extra usage bills only at 100%) source=api" ] && [ "$(( $(date +%s) - t0_bcmd ))" -lt 30 ] \
    && ok "extra-usage budget: CMD reading stdin ('cat; echo 100') under held-open stdin passes within 30 s" \
    || bad "extra-usage budget stdin CMD: rc=$rc out=[$out] err=[$err]"
fixture_extra 10 98 0 true false null '{"currency":"USD","amount_minor":9999,"exponent":2}'
expect_opt 0 "claude-usage: --ok pass lane=anthropic meter=plan 5h=10%<90% week=98%>=75% extra=\$0.01 left of \$100.00 (extra usage bills only at 100%) source=api" \
    "extra-usage budget: one cent under (\$99.99 of \$100.00) passes" SYG_EXTRA_USAGE_BUDGET_USD=100
fixture_extra 10 98 0 true false null '{"currency":"USD","amount_minor":10000,"exponent":2}'
expect_opt 1 "$wk98 extra=off (over budget) source=api: \$100.00 used of \$100.00; re-anchor the budget source after a purchase" \
    "extra-usage budget: exactly at budget (\$100.00 of \$100.00) FAILs over budget" SYG_EXTRA_USAGE_BUDGET_USD=100
fixture_extra 10 98 0 true false null '{"currency":"USD","amount_minor":50000,"exponent":2}'
expect_opt 1 "$wk98 extra=off (over budget) source=api: \$500.00 used of \$100.00; re-anchor the budget source after a purchase" \
    "extra-usage budget: \$500.00 used of \$100.00 FAILs over budget (audit case)" SYG_EXTRA_USAGE_BUDGET_USD=100
fixture_extra 10 98 0 true false null
expect_opt 1 "$wk98 extra=off (no spend reading) source=api" \
    "extra-usage budget: no spend object FAILs no spend reading with budget set" SYG_EXTRA_USAGE_BUDGET_USD=100
rm -f "$tmp/bcmd-count"
fixture_extra 10 98 0 true false null '{"currency":"USD","amount_minor":1234,"exponent":2}'
expect_opt 0 "claude-usage: --ok pass lane=anthropic meter=plan 5h=10%<90% week=98%>=75% extra=\$87.66 left of \$100.00 (extra usage bills only at 100%) source=api" \
    "extra-usage budget: pass with counter CMD" SYG_EXTRA_USAGE_BUDGET_CMD="echo x >> '$tmp/bcmd-count'; echo 100"
[ -f "$tmp/bcmd-count" ] && [ "$(wc -l < "$tmp/bcmd-count" | tr -d ' ')" = 1 ] \
    && ok "extra-usage budget: CMD runs exactly once on an extra-usage pass" \
    || bad "extra-usage budget counter on pass: $(wc -l < "$tmp/bcmd-count" 2>&1)"
rm -f "$tmp/bcmd-count"
fixture_extra 10 50 0 true false null '{"currency":"USD","amount_minor":1234,"exponent":2}'
CLAUDE_USAGE_EXTRA_OK=1 SYG_EXTRA_USAGE_BUDGET_CMD="echo x >> '$tmp/bcmd-count'; echo 100" run --ok 90 2>/dev/null
SYG_EXTRA_USAGE_BUDGET_CMD="echo x >> '$tmp/bcmd-count'; echo 100" run --json >/dev/null
[ ! -e "$tmp/bcmd-count" ] && ok "extra-usage budget: CMD does not run when week is under reserve or on --json" \
    || bad "extra-usage budget CMD ran when week under reserve or --json"
fixture_extra 10 99 0 true false null '{"currency":"USD","amount_minor":1234,"exponent":2}'
out=$(SYG_EXTRA_USAGE_BUDGET_CMD='echo 100' run)
[[ $out == *' · extra $87.66 left of $100.00' ]] \
    && ok "plain line with SYG_EXTRA_USAGE_BUDGET_CMD: uses the command's figure" || bad "plain line CMD figure: $out"
fixture_extra 10 98 0 true false null '{"currency":"USD","amount_minor":6000,"exponent":2}'
timeout 3 env CLAUDE_USAGE_EXTRA_OK=1 SYG_EXTRA_USAGE_BUDGET_USD=50 HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --wait >/dev/null 2>"$tmp/wait-over.err"; rc=$?
[ $rc = 124 ] && [ ! -s "$tmp/wait-over.err" ] \
    && ok "extra-usage: --wait at over-budget keeps blocking (timeout rc 124)" \
    || bad "extra-usage --wait over-budget: rc=$rc err=[$(cat "$tmp/wait-over.err")]"
fixture_extra 10 99 0 true false null '{"currency":"USD","amount_minor":1234,"exponent":2}'
out=$(SYG_EXTRA_USAGE_BUDGET_USD=100 run)
[[ $out == *' · extra $87.66 left of $100.00' ]] \
    && ok "plain line with a budget: ' · extra \$87.66 left of \$100.00' (week < 100, spend > 0)" \
    || bad "plain line left: $out"
out=$(run)
[[ $out == *' · extra $12.34 used' ]] \
    && ok "plain line without a budget: ' · extra \$12.34 used'" || bad "plain line used-only: $out"
fixture_extra 10 99 0 true false null '{"currency":"USD","amount_minor":6000,"exponent":2}'
out=$(SYG_EXTRA_USAGE_BUDGET_USD=50 run)
[[ $out == *' · extra $60.00 over $50.00' ]] \
    && ok "plain line over budget: ' · extra \$60.00 over \$50.00'" || bad "plain line over: $out"
fixture_extra 10 50 0 false false null
out=$(run)
[[ $out != *'extra'* ]] \
    && ok "plain line hidden: disabled, no spend, week < 100 -> no suffix" || bad "plain line hidden: $out"
# The text line's off shape: a maxed week with the limit reached flips the money
# figure to off, and is_enabled false must not hide it (the gate's extra=off parity).
fixture_extra 10 101 0 true true null '{"currency":"USD","amount_minor":1234,"exponent":2}'
out=$(run)
[[ $out == *' · extra off (limit reached)' ]] \
    && ok "plain line: limit-reached at week >= 100 -> ' · extra off (limit reached)'" \
    || bad "plain line off limit-reached: $out"
# Red-first: the pre-fix code enabled-gated the whole suffix, so it rendered nothing here.
fixture_extra 10 101 0 false false admin_disabled '{"currency":"USD","amount_minor":1234,"exponent":2}'
out=$(run)
[[ $out == *' · extra off (admin_disabled)' ]] \
    && ok "plain line: disabled_reason at week >= 100 -> ' · extra off (admin_disabled)' with is_enabled false" \
    || bad "plain line off disabled: $out"
# Gate parity, the enabled+reason shape: the gate passes enabled + reason + under the
# limit, so the plain line shows the balance, not off. Red-first: the pre-fix code
# rendered ' · extra off (x)' here.
fixture_extra 10 101 0 true false x '{"currency":"USD","amount_minor":1234,"exponent":2}'
out=$(SYG_EXTRA_USAGE_BUDGET_USD=50 run)
[[ $out == *' · extra $37.66 left of $50.00'* ]] && [[ $out != *'extra off'* ]] \
    && ok "plain line: the gate passes enabled+reason under the limit, so the suffix shows the balance, not off" \
    || bad "plain line enabled+reason: $out"

# Any non-flag argument prints the usage block from the script's own header lines.
out=$(run --help); rc=$?
[ $rc = 2 ] && grep -q '^ *claude-usage --ok \[PCT\]' <<< "$out" && grep -q 'prints one verdict line to stderr' <<< "$out" \
    && grep -q '^ *claude-usage --json' <<< "$out" && grep -q '^ *claude-usage --all' <<< "$out" \
    && grep -q 'api_credit_remaining_usd' <<< "$out" && grep -q 'CLAUDE_USAGE_EXTRA_OK=1' <<< "$out" \
    && grep -q 'CLAUDE_USAGE_PRE_TAP_BURN_LANE (only value today: zai)' <<< "$out" \
    && grep -q '(pre-tap burn until' <<< "$out" && grep -q 'Owner decision 2026-12-03' <<< "$out" \
    && grep -q 'always exits 0$' <<< "$out" \
    && [ "$(tail -n 1 <<< "$out")" = "the default — never the environment's static, which the slot rule already dropped." ] \
    && ok "--help: exit 2 with the header's usage block, ending on its last line (the sed range tracks the header)" || bad "--help (rc $rc): $out"

# --wait's retry sleep (the only sleep in the bin) is observed by a PATH stub: it records its PID and
# argument, then runs the real sleep 30 so --wait stays parked until wait_reaches_sleep stops it.
sleepstub="$tmp/sleepstub"; mkdir -p "$sleepstub"
REAL_SLEEP=$(command -v sleep)
cat > "$sleepstub/sleep" <<'EOF'
#!/bin/bash
printf '%s %s\n' "$$" "$*" >> "$SLEEP_MARK"
exec "$REAL_SLEEP" 30
EOF
chmod +x "$sleepstub/sleep"
# wait_reaches_sleep: runs --wait with the stub first on PATH, polls for the mark (0.1 s steps, 20 s
# cap, the real sleep), then kills the stub and --wait by PID. Echoes the mark's argument field, empty
# when no retry sleep was reached. --wait's stderr lands in $tmp/wait-sleep.err.
wait_reaches_sleep() {
    local mark="$tmp/sleep-mark" errf="$tmp/wait-sleep.err" pid spid arg=""
    rm -f "$mark"
    env PATH="$sleepstub:$PATH" SLEEP_MARK="$mark" REAL_SLEEP="$REAL_SLEEP" HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --wait >/dev/null 2>"$errf" &
    pid=$!
    for _ in $(seq 1 200); do
        [ -s "$mark" ] && break
        kill -0 "$pid" 2>/dev/null || break
        "$REAL_SLEEP" 0.1
    done
    # --wait first, then its parked sleep: the other order wakes the loop into a second stub sleep.
    kill "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    if [ -s "$mark" ]; then
        read -r spid arg < "$mark"
        kill "$spid" 2>/dev/null
    fi
    printf '%s' "$arg"
}
# The reported bug: at 95-99% of the week, --wait returned at once. It must block now, and silence inner --ok stderr.
fixture 10 97 0
sleep_arg=$(wait_reaches_sleep)
[ "$sleep_arg" = 120 ] && [ ! -s "$tmp/wait-sleep.err" ] \
    && ok "week 97%: --wait reaches its 120 s retry sleep (blocks) and silences inner --ok stderr" \
    || bad "week 97%: --wait sleep arg [$sleep_arg] (empty = no retry sleep within 20 s), err [$(cat "$tmp/wait-sleep.err")]"
fixture 10 50 0
out=$(timeout 25 env HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --wait 2>"$tmp/wait-wake.err"); rc=$?
[ $rc = 0 ] && grep -q "week 50%" <<< "$out" \
    && [ "$(cat "$tmp/wait-wake.err")" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<50% week=50%<75% source=api" ] \
    && ok "week 50%: --wait returns with the line and one wake verdict on stderr" || bad "week 50%: --wait (rc $rc): out=[$out] err=[$(cat "$tmp/wait-wake.err")]"

# A model's own cap still gates only that model, at 100%.
fixture 10 50 100
out=$(CLAUDE_USAGE_MODEL=claude-fable-5-1 HOME="$tmp" XDG_CACHE_HOME="$tmp" "$CU" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=model-cap model=Fable cap=100%>=100% source=api" ] \
    && ok "Fable cap 100%: Fable session blocked with model-cap verdict" || bad "Fable cap: rc=$rc out=[$out] err=[$err]"
run --ok 90 2>/dev/null; [ $? = 0 ] && ok "Fable cap 100%: Opus session passes" || bad "Fable cap: Opus should pass"
# Under tr_TR the cap-name match folds in the C locale (TASK-374): ${x,,} turned the cap's
# capital I dotless, so a cap named with an I never matched its model and --ok passed (fail-open).
# shellcheck source=tests/tr-locale.sh
. "$REPO/tests/tr-locale.sh"
if syg_tr_locale "$tmp/loc"; then
    fixture 10 50 100
    jq '.limits[0].scope.model.display_name = "MINI"' "$tmp/claude-statusline/usage.json" > "$tmp/claude-statusline/usage.json.tmp" \
        && mv "$tmp/claude-statusline/usage.json.tmp" "$tmp/claude-statusline/usage.json"
    out=$(env "${SYG_TR_ENV[@]}" CLAUDE_USAGE_MODEL=claude-mini-5 HOME="$tmp" XDG_CACHE_HOME="$tmp" "$CU" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=model-cap model=MINI cap=100%>=100% source=api" ] \
        && ok "model cap under tr_TR: a cap named with an I blocks its model" || bad "model cap tr_TR: rc=$rc out=[$out] err=[$err]"
    fixture 10 50 100 # the rows below read the Fable cap
elif syg_tr_required; then
    bad "no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the Turkish-locale model-cap row"
else
    echo "SKIP  model cap under tr_TR: no tr_TR locale on this host"
fi
# No CLAUDE_USAGE_MODEL: the caller's model is the last assistant reply in its session transcript.
mkdir -p "$tmp/.claude/projects/slugA"
{
    jq -cn '{type: "assistant", message: {model: "claude-opus-5-5"}}'
    jq -cn '{type: "user", message: {content: "next"}}'
    jq -cn '{type: "assistant", message: {model: "claude-fable-5-1"}}'
    jq -cn '{type: "user", message: {content: "last"}}'
} > "$tmp/.claude/projects/slugA/probe-session.jsonl"
CLAUDE_CODE_SESSION_ID=probe-session HOME="$tmp" XDG_CACHE_HOME="$tmp" "$CU" --ok 90 2>/dev/null; [ $? = 1 ] \
    && ok "transcript model (Fable), Fable cap 100%: blocked" || bad "transcript model, Fable cap 100%: should block"
fixture 10 50 50
CLAUDE_CODE_SESSION_ID=probe-session HOME="$tmp" XDG_CACHE_HOME="$tmp" "$CU" --ok 90 2>/dev/null; [ $? = 0 ] \
    && ok "transcript model (Fable), Fable cap 50%: passes" || bad "transcript model, Fable cap 50%: should pass"
# A display name with a quote, a backslash and a space round-trips exactly: --json and the plain line.
jq -n '{five_hour: {utilization: 10}, seven_day: {utilization: 50},
        limits: [{kind: "weekly_scoped", percent: 7, scope: {model: {display_name: "Q\"B\\x y"}}}]}' \
    > "$tmp/claude-statusline/usage.json"
want='Q"B\x y 7%'
s=$(run --json | jq -re '.scoped'); rc=$?
[ $rc = 0 ] && [ "$s" = "$want" ] \
    && ok "--json: scoped round-trips a name with \", \\ and a space ($s)" || bad "--json scoped round-trip (rc $rc): got [$s], want [$want]"
line=$(run)
[[ $line == *"· $want of its own weekly cap"* ]] \
    && ok "plain line: the scoped name renders with a single backslash" || bad "plain line scoped name: $line"
jq -n --arg n $'a\\b\nc' '{five_hour: {utilization: 10}, seven_day: {utilization: 50},
        limits: [{kind: "weekly_scoped", percent: 8, scope: {model: {display_name: $n}}}]}' \
    > "$tmp/claude-statusline/usage.json"
want=$'a\\b\nc 8%'
line=$(run)
[[ $line == *"· $want of its own weekly cap"* ]] \
    && ok "plain line: a scoped name with a backslash and a newline prints both unchanged" \
    || bad "plain line scoped name with backslash and newline: $line"
fixture 10 50 0

# Routing: while settings.json points sessions at z.ai, the Anthropic plan's numbers don't gate;
# z.ai's own quota does (a stub zai-usage stands in for the live API), and the line says so.
# Both tools are handed the stub by their override (each defaults to its sibling zai-usage).
zai_stub() { # zai_stub <source> <5h %> <week %> [<5h reset epoch> <week reset epoch>]
    printf '#!/bin/sh\n[ "$1" = --json ] && echo %s || echo "z.ai line"\n' \
        "'{\"source\":\"$1\",\"five_hour_pct\":$2,\"week_pct\":$3${4:+,\"five_hour_reset_at\":$4,\"week_reset_at\":$5}}'" > "$tmp/.local/bin/zai-usage"
    chmod +x "$tmp/.local/bin/zai-usage"
}
export CLAUDE_USAGE_ZAI_USAGE="$tmp/.local/bin/zai-usage" SYG_STATUSLINE_ZAI_USAGE="$tmp/.local/bin/zai-usage"
route_zai
fixture 10 99 100
zai_stub api 10 74
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h 5h=10%<80% week=74%<75% source=api" ] \
    && ok "z.ai week 74% (api): --ok passes with capped-at-80 verdict" || bad "z.ai week 74%: rc=$rc out=[$out] err=[$err]"
# An uppercase vendor host (z.ai, OpenRouter, Anthropic) routes to its lane under tr_TR too: the
# host folds in the C locale once for all vendors (split_host).
if syg_tr_locale "$tmp/loc"; then
    route_url https://API.Z.AI/api/anthropic
    out=$(env "${SYG_TR_ENV[@]}" CLAUDE_USAGE_MODEL=claude-opus-5-5 HOME="$tmp" XDG_CACHE_HOME="$tmp" "$CU" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h 5h=10%<80% week=74%<75% source=api" ] \
        && ok "uppercase z.ai host under tr_TR routes to the zai lane" || bad "uppercase z.ai host tr_TR: rc=$rc out=[$out] err=[$err]"
    route_url https://OPENROUTER.AI/api
    out=$(env "${SYG_TR_ENV[@]}" CLAUDE_USAGE_MODEL=claude-opus-5-5 HOME="$tmp" XDG_CACHE_HOME="$tmp" "$CU" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=or gate=pass-through source=none (provider enforces its own cap)" ] \
        && ok "uppercase OpenRouter host under tr_TR routes to the or lane" || bad "uppercase OpenRouter host tr_TR: rc=$rc out=[$out] err=[$err]"
    route_url https://API.ANTHROPIC.COM
    out=$(env "${SYG_TR_ENV[@]}" CLAUDE_USAGE_MODEL=claude-opus-5-5 HOME="$tmp" XDG_CACHE_HOME="$tmp" "$CU" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 1 ] && [ -z "$out" ] && [[ $err == "claude-usage: --ok FAIL lane=anthropic meter=week"* ]] \
        && ok "uppercase Anthropic host under tr_TR routes to the anthropic lane" || bad "uppercase Anthropic host tr_TR: rc=$rc out=[$out] err=[$err]"
    route_zai
elif syg_tr_required; then
    bad "no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the Turkish-locale uppercase vendor-host rows"
else
    echo "SKIP  uppercase vendor host under tr_TR: no tr_TR locale on this host"
fi
# An uppercase scheme, credentials and a port are stripped before the host is classified, and
# the credentials are never printed.
route_url 'HTTPS://user:pw@API.Z.AI:443/x'
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
all="$out $err $(run 2>&1) $(run --json 2>&1)"
[ $rc = 0 ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h 5h=10%<80% week=74%<75% source=api" ] \
    && [[ $all != *user* ]] && [[ $all != *pw* ]] \
    && ok "base URL with uppercase scheme, credentials and port: zai lane, credentials not printed" \
    || bad "credentialed base URL: rc=$rc all=[$all]"
route_zai
# On an unknown lane the host is printed and the credentials are not.
route_url 'HTTPS://probe-user:PwINVENTED9@proxy.example.test:443/x'
out=$(run --ok 90 2>"$tmp/err"); err=$(cat "$tmp/err")
all="$out $err $(run 2>&1) $(run --json 2>&1)"
[[ $all == *proxy.example.test* ]] && [[ $all != *probe-user* ]] && [[ $all != *PwINVENTED9* ]] \
    && ok "credentialed base URL on an unknown lane: the host is printed, the credentials are not" \
    || bad "credentialed base URL on an unknown lane: all=[$all]"
route_zai
zai_stub api 10 75
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=zai meter=week 5h=10%<80% week=75%>=75% source=api" ] \
    && ok "z.ai week 75% (api): --ok fails (wind-down)" || bad "z.ai week 75%: rc=$rc out=[$out] err=[$err]"
zai_stub api 95 10
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=10%<75% source=api" ] \
    && ok "z.ai 5h 95% (api): --ok fails" || bad "z.ai 5h 95%: rc=$rc out=[$out] err=[$err]"
# z.ai's 5h gate is capped at 80 whatever PCT asks, below the source project's guest cutoff (90)
zai_stub api 82 10
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=82%>=80% week=10%<75% source=api" ] \
    && ok "z.ai 5h 82% with --ok 90: fails (capped at 80)" || bad "z.ai 5h 82%: rc=$rc out=[$out] err=[$err]"
zai_stub api 79 10
run --ok 90 2>/dev/null; [ $? = 0 ] && ok "z.ai 5h 79%: passes" || bad "z.ai 5h 79%: --ok should pass"
run --ok 50 2>/dev/null; [ $? = 1 ] && ok "z.ai 5h 79% with --ok 50: a lower PCT still wins" || bad "z.ai --ok 50: should fail at 79%"
CLAUDE_USAGE_ZAI_FIVE_CAP=70 run --ok 90 2>/dev/null; [ $? = 1 ] && ok "z.ai 5h 79% with CLAUDE_USAGE_ZAI_FIVE_CAP=70: fails" || bad "z.ai cap override 70: --ok should fail at 79%"
CLAUDE_USAGE_ZAI_FIVE_CAP=7x run --ok 90 2>/dev/null; [ $? = 0 ] && ok "z.ai 5h 79% with a non-integer cap: default 80 applies" || bad "z.ai cap '7x': --ok should pass at 79%"
# Per-deployment z.ai week reserve: CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD (1..99, trimmed, under a
# 5 s timeout, wins in success and failure; invalid/non-zero notes and falls back to
# week_reserve) and static CLAUDE_USAGE_ZAI_WEEK_RESERVE (when CMD is unset/empty). Scoped to
# the z.ai --ok branch only.
zwr_note() { printf 'claude-usage: CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD gave no usable reserve (exit %s); z.ai week reserve falls back to week_reserve (%s)\n%s' "$1" "$2" "$3"; }
zai_stub api 10 85
zai_fail75="claude-usage: --ok FAIL lane=zai meter=week 5h=10%<80% week=85%>=75% source=api"
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='echo 98' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h 5h=10%<80% week=85%<98% source=api" ] \
    && ok "z.ai week 85% with CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='echo 98': passes with 98% verdict" \
    || bad "z.ai CMD 98 pass: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE=70 CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='echo 98' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h 5h=10%<80% week=85%<98% source=api" ] \
    && ok "z.ai CMD wins over static CLAUDE_USAGE_ZAI_WEEK_RESERVE=70 on success" \
    || bad "z.ai CMD over static success: rc=$rc out=[$out] err=[$err]"
zai_stub api 10 98
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='echo 98' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=zai meter=week 5h=10%<80% week=98%>=98% source=api" ] \
    && ok "z.ai week 98% with CMD='echo 98': fails with week=98%>=98% verdict" \
    || bad "z.ai CMD 98 fail: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='printf " \t099\n "' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h 5h=10%<80% week=98%<99% source=api" ] \
    && ok "z.ai CMD trims outer whitespace and base-10 parses 099 (upper bound 99)" \
    || bad "z.ai CMD pad/099: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='echo 123456789012345678901234567890' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$(zwr_note 0 75 "claude-usage: --ok FAIL lane=zai meter=week 5h=10%<80% week=98%>=75% source=api")" ] \
    && ok "z.ai CMD 30 digits: length guard rejects it before arithmetic, no stray builtin error" \
    || bad "z.ai CMD 30 digits: rc=$rc out=[$out] err=[$err]"
zai_stub api 10 1
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='echo 1' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=zai meter=week 5h=10%<80% week=1%>=1% source=api" ] \
    && ok "z.ai CMD lower bound 1: week 1% fails with week=1%>=1%" \
    || bad "z.ai CMD 1 bound: rc=$rc out=[$out] err=[$err]"
zai_stub api 10 85
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE=98 CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='echo 98; exit 7' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$(zwr_note 7 75 "$zai_fail75")" ] \
    && ok "z.ai CMD non-zero exit (7): notes exit 7, ignores static=98, falls back to week_reserve (75)" \
    || bad "z.ai CMD exit 7 fallback: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='echo 100' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$(zwr_note 0 75 "$zai_fail75")" ] \
    && ok "z.ai CMD out-of-range 100: notes exit 0 and falls back to week_reserve (75)" \
    || bad "z.ai CMD 100 fallback: rc=$rc out=[$out] err=[$err]"
for bad_cmd in 'true' 'echo 0' 'echo "9 8"' 'echo lots'; do
    out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE=98 CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD="$bad_cmd" run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$(zwr_note 0 75 "$zai_fail75")" ] \
        && ok "z.ai CMD invalid ($bad_cmd): notes exit 0, ignores static, falls back to 75" \
        || bad "z.ai CMD invalid ($bad_cmd): rc=$rc out=[$out] err=[$err]"
done
# The shared static clamp's note rides at the gate head on every lane: a bad shared
# CLAUDE_USAGE_WEEK_RESERVE on the z.ai lane notes once, then the z.ai verdict follows.
out=$(CLAUDE_USAGE_WEEK_RESERVE=7x run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$(wr_ignored 7x "$zai_fail75")" ] \
    && ok "z.ai lane with a bad shared CLAUDE_USAGE_WEEK_RESERVE: the shared note then the z.ai verdict" \
    || bad "z.ai shared static 7x: rc=$rc out=[$out] err=[$err]"
z0=${EPOCHREALTIME/./}
out=$(timeout 25 env CLAUDE_USAGE_CMD_TIMEOUT=1 CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='sleep 3; echo 99' HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --ok 90 2>"$tmp/err"); rc=$?
z1=${EPOCHREALTIME/./}; zelapsed=$(( (z1 - z0) / 1000 )); err=$(cat "$tmp/err") # EPOCHREALTIME carries microseconds
[ $rc = 1 ] && [ "$zelapsed" -ge 900 ] && [ "$zelapsed" -le 20000 ] && [ -z "$out" ] && [ "$err" = "$(zwr_note 124 75 "$zai_fail75")" ] \
    && ok "z.ai CMD 'sleep 3': CLAUDE_USAGE_CMD_TIMEOUT=1 cuts it (exit 124), verdict in ${zelapsed}ms" \
    || bad "z.ai CMD timeout: rc=$rc elapsed=${zelapsed}ms err=[$err]"
out=$(CLAUDE_USAGE_WEEK_RESERVE=90 CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='exit 3' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "$(zwr_note 3 90 "claude-usage: --ok pass lane=zai meter=zai-5h 5h=10%<80% week=85%<90% source=api")" ] \
    && ok "z.ai CMD failure falls back to overridden shared week_reserve (90)" \
    || bad "z.ai CMD fallback to 90: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE=090 CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h 5h=10%<80% week=85%<90% source=api" ] \
    && ok "z.ai static CLAUDE_USAGE_ZAI_WEEK_RESERVE=090 (empty CMD): passes with 90% verdict" \
    || bad "z.ai static 090 pass: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE=80 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=zai meter=week 5h=10%<80% week=85%>=80% source=api" ] \
    && ok "z.ai static CLAUDE_USAGE_ZAI_WEEK_RESERVE=80: fails with week=85%>=80% verdict" \
    || bad "z.ai static 80 fail: rc=$rc out=[$out] err=[$err]"
zwr_ignored() { printf 'claude-usage: CLAUDE_USAGE_ZAI_WEEK_RESERVE=%s ignored: not an integer 1-99; using week_reserve (75)\n%s' "$1" "$2"; }
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE=7x run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$(zwr_ignored 7x "$zai_fail75")" ] \
    && ok "z.ai static non-integer '7x': note + default week_reserve (75) applies" \
    || bad "z.ai static 7x: rc=$rc out=[$out] err=[$err]"
for bad_zai_static in 0 100; do
    out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE=$bad_zai_static run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$(zwr_ignored "$bad_zai_static" "$zai_fail75")" ] \
        && ok "z.ai static CLAUDE_USAGE_ZAI_WEEK_RESERVE=$bad_zai_static: ignored with the note, week_reserve (75) gates" \
        || bad "z.ai static $bad_zai_static: rc=$rc out=[$out] err=[$err]"
done
out=$(timeout 25 env CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='echo 98' HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --wait 2>"$tmp/wait-zai.err"); rc=$?
[ $rc = 0 ] && grep -q "z.ai-routed" <<< "$out" \
    && [ "$(cat "$tmp/wait-zai.err")" = "claude-usage: --ok pass lane=zai meter=zai-5h 5h=10%<50% week=85%<98% source=api" ] \
    && ok "z.ai --wait at week 85% with CMD='echo 98': returns at once with 98% wake verdict" \
    || bad "z.ai --wait CMD 98 (rc $rc): out=[$out] err=[$(cat "$tmp/wait-zai.err")]"
rm -f "$tmp/zwr-ran"
out=$(ANTHROPIC_BASE_URL='' CLAUDE_USAGE_ZAI_WEEK_RESERVE=100 CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD="touch '$tmp/zwr-ran'; echo 99" run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ ! -e "$tmp/zwr-ran" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=99%>=75% source=api" ] \
    && ok "plan lane --ok ignores ZAI_WEEK_RESERVE and never runs ZAI_WEEK_RESERVE_CMD" \
    || bad "plan lane isolation: rc=$rc ran=$([ -e "$tmp/zwr-ran" ] && echo 1 || echo 0) err=[$err]"
CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD="touch '$tmp/zwr-ran'; echo 98" run >/dev/null
CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD="touch '$tmp/zwr-ran'; echo 98" run --json >/dev/null
CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD="touch '$tmp/zwr-ran'; echo 98" run --all >/dev/null
[ ! -e "$tmp/zwr-ran" ] && ok "plain line, --json and --all on z.ai lane never run ZAI_WEEK_RESERVE_CMD" \
    || bad "non-gate invocation ran ZAI_WEEK_RESERVE_CMD"
rm -f "$tmp/zwr-ran"
zai_stub local 10 85
CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD="touch '$tmp/zwr-ran'; echo 98" run --ok 90 >/dev/null 2>&1
[ ! -e "$tmp/zwr-ran" ] && ok "z.ai FAIL-OPEN estimate path never runs ZAI_WEEK_RESERVE_CMD" \
    || bad "FAIL-OPEN path ran ZAI_WEEK_RESERVE_CMD"
zai_stub local 10 308
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h source=estimate FAIL-OPEN: z.ai quota API unavailable, local estimate never blocks; gate passes" ] \
    && ok "z.ai local estimate only: passes with FAIL-OPEN verdict" || bad "z.ai local (rc $rc): out=[$out] err=[$err]"
zai_stub api 10 10
run --ok 90 2>/dev/null; [ $? = 0 ] && ok "z.ai-routed, week 99%: --ok passes" || bad "z.ai-routed, week 99%: --ok should pass"
CLAUDE_USAGE_MODEL=claude-fable-5-1 HOME="$tmp" XDG_CACHE_HOME="$tmp" "$CU" --ok 90 2>/dev/null; [ $? = 0 ] && ok "z.ai-routed, Fable cap 100%: --ok passes" || bad "z.ai-routed, Fable cap: --ok should pass"
out=$(timeout 25 env HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --wait 2>/dev/null); rc=$?
[ $rc = 0 ] && grep -q "z.ai-routed" <<< "$out" && ok "z.ai-routed: --wait returns at once with the note" || bad "z.ai-routed: --wait (rc $rc): $out"
out=$(run); grep -q "z.ai-routed" <<< "$out" && ok "z.ai-routed: plain line carries the note" || bad "z.ai-routed: plain line missing note: $out"
run --json | jq -e '.routed == 1' >/dev/null && ok "z.ai-routed: --json reports routed:1" || bad "z.ai-routed: --json routed flag"
# The process env is the truth even when it sets the base URL to empty: an overlay that clears the
# route puts the session back on the plan lane over a z.ai settings.json, so the plan's 99% gates.
ANTHROPIC_BASE_URL='' run --ok 90 2>/dev/null; [ $? = 1 ] && ok "env set-but-empty over z.ai settings: plan lane, plan 99% gates" || bad "env empty over z.ai: --ok should fail"
# Per-session overlay: settings.json on anthropic, the calling session's env routed to z.ai. The
# session's own route decides: z.ai's quota gates, the plan's 99% doesn't.
route_anthropic
zai_stub api 10 10
ANTHROPIC_BASE_URL=https://api.z.ai/api/anthropic run --ok 90 2>/dev/null; [ $? = 0 ] && ok "session env z.ai over anthropic settings: plan 99% doesn't gate" || bad "session env z.ai: --ok should pass"
zai_stub api 10 80
ANTHROPIC_BASE_URL=https://api.z.ai/api/anthropic run --ok 90 2>/dev/null; [ $? = 1 ] && ok "session env z.ai: z.ai's week 80% gates" || bad "session env z.ai 80%: --ok should fail"
run --ok 90 2>/dev/null; [ $? = 1 ] && ok "no session env: anthropic settings, plan 99% gates" || bad "anthropic settings 99%: --ok should fail"
route_url https://openrouter.ai/api
zai_stub api 10 99
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=or gate=pass-through source=none (provider enforces its own cap)" ] \
    && ok "OpenRouter-routed: --ok passes with pass-through verdict" || bad "OpenRouter: rc=$rc out=[$out] err=[$err]"
out=$(run); grep -q "OpenRouter-routed" <<< "$out" && ! grep -q "z.ai" <<< "$out" && ok "OpenRouter line says OpenRouter, not z.ai" || bad "OpenRouter line: $out"
# A lookalike host is not the plan lane: its gate passes and it never reads plan meters as its own.
route_url https://api.anthropic.com.evil.com
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=unknown gate=pass-through source=none (provider enforces its own cap)" ] \
    && ok "api.anthropic.com.evil.com: not the plan lane, gate passes with pass-through verdict" || bad "lookalike host: rc=$rc out=[$out] err=[$err]"
out=$(run); grep -q '^api\.anthropic\.com\.evil\.com-routed (gate passes' <<< "$out" \
    && ok "lookalike host: line labels the raw host" || bad "lookalike line: $out"
route_anthropic
# A base URL with no host has no label to show (the statusline renders none either): no note at all.
out=$(ANTHROPIC_BASE_URL=https:// run)
[[ $out == "5h "* ]] && ! grep -q -- '-routed' <<< "$out" && ok "hostless env base URL: no empty '-routed' note" || bad "hostless line: $out"
# A Console API key (the anthropic-api route preset) bills credits, not the plan: the plan's 99%
# doesn't gate. The lane is the overlay's CC_ROUTE_PRESET marker, never the key alone.
out=$(CC_ROUTE_PRESET=anthropic-api ANTHROPIC_API_KEY=sk-ant-test run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=console gate=pass-through source=none (provider enforces its own cap)" ] \
    && ok "anthropic-api session: --ok passes (Console credits pass-through verdict)" || bad "anthropic-api session: rc=$rc out=[$out] err=[$err]"
out=$(CC_ROUTE_PRESET=anthropic-api ANTHROPIC_API_KEY=sk-ant-test run); grep -q "Console API key-routed" <<< "$out" && ok "API key line names the lane" || bad "API key line: $out"
ANTHROPIC_API_KEY=sk-ant-test run --ok 90 2>/dev/null; [ $? = 1 ] && ok "a stray exported API key in a plan session still gates" || bad "stray API key: --ok should fail"
CC_ROUTE_PRESET=zai run --ok 90 2>/dev/null; [ $? = 1 ] && ok "another preset's marker on the anthropic base doesn't skip the gate" || bad "zai marker: --ok should fail"
run --ok 90 2>/dev/null; [ $? = 1 ] && ok "back on Anthropic: week 99% fails again" || bad "unrouted week 99%: --ok should fail"
run --json | jq -e '.routed == 0' >/dev/null && ok "anthropic: --json reports routed:0" || bad "anthropic: --json routed flag"
# Routed-lane plain line: the extra suffix rides before the z.ai tail.
route_zai
zai_stub api 10 20
fixture_extra 10 101 0 true false null '{"currency":"USD","amount_minor":1234,"exponent":2}'
out=$(run)
[[ $out == *' · extra $12.34 used · z.ai '* ]] \
    && ok "z.ai-routed plain line: ' · extra \$12.34 used' before the ' · z.ai ' tail" || bad "zai extra tail: $out"
route_anthropic

# Routing equivalence: the same base URL through claude-usage and the statusline lands on the
# same lane. claude-usage's lane is read from its plain line's note; the statusline's from its
# vendor label (rate_limits in the input, so a plan-lane render shows "claude.ai 5h:").
fixture 10 50 0
zai_stub api 10 20
sl_in='{"rate_limits":{"five_hour":{"used_percentage":83,"resets_at":1790790548},"seven_day":{"used_percentage":56,"resets_at":1791093600}},"context_window":{"current_usage":{"input_tokens":1000}},"model":{"display_name":"X"},"cwd":"/tmp"}'
strip() { sed 's/\x1b\[[0-9;]*m//g'; }
cu_lane() { # stdin: claude-usage's plain line -> plan | zai | or | console | unknown:<label>
    local l
    IFS= read -r l
    case "$l" in
        "5h "*) echo plan ;;
        "z.ai-routed "*) echo zai ;;
        "OpenRouter-routed "*) echo or ;;
        "Console API key-routed "*) echo console ;;
        *"-routed (gate passes"*) echo "unknown:${l%%-routed (gate passes*}" ;;
        *) echo "?:$l" ;;
    esac
}
sl_lane() { # $1: the statusline's raw render -> plan | zai | or | unknown:<gray label>
    local s; s=$(strip <<< "$1")
    if grep -q 'claude\.ai 5h:' <<< "$s"; then echo plan
    elif grep -q 'z\.ai 5h:' <<< "$s"; then echo zai
    elif grep -q 'openrouter\.ai' <<< "$s" && ! grep -q '5h:' <<< "$s"; then echo or
    elif ! grep -qE '5h:|wk:' <<< "$s"; then
        # Unknown lane: the vendor label is the first segment that opens gray right after a
        # separator (the statusline's sep, then gray); the model segment before it is bold.
        local after=$'\e[90m · \e[0m\e[90m' g=""
        [[ $1 == *"$after"* ]] && { g=${1#*"$after"}; g=${g%%$'\e[0m'*}; }
        echo "unknown:$g"
    else echo "?"
    fi
}
equiv() { # equiv <name> <want: plan|zai|or|unknown:HOST> <settings base URL, or - for none> [VAR=value ...]
    local name=$1 want=$2 url=$3 cu sl cu_out sl_raw sl_want h
    shift 3
    if [ "$url" = - ]; then echo '{}' > "$tmp/.claude/settings.json"; else route_url "$url"; fi
    cu_out=$(env HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$@" "$CU")
    sl_raw=$(env HOME="$tmp" XDG_CACHE_HOME="$tmp" "$@" bash "$SL" <<< "$sl_in")
    cu=$(cu_lane <<< "$cu_out"); sl=$(sl_lane "$sl_raw")
    # The statusline drops a leading "api." from an unknown host's label; claude-usage keeps it.
    sl_want=$want
    case "$want" in unknown:*) h=${want#unknown:}; sl_want="unknown:${h#api.}" ;; esac
    if [ "$cu" = "$want" ] && [ "$sl" = "$sl_want" ]; then
        ok "equiv: $name -> $want in both tools"
    else
        bad "equiv: $name: claude-usage '$cu', statusline '$sl', want '$want' / '$sl_want' (cu: $cu_out | sl: $(strip <<< "$sl_raw"))"
    fi
    EQ_OUT="$cu_out$sl_raw"
}
equiv "no base URL in settings" plan -
equiv "settings z.ai" zai https://api.z.ai/api/anthropic
equiv "settings openrouter.ai" or https://openrouter.ai/api
equiv "env set-but-empty over z.ai settings" plan https://api.z.ai/api/anthropic ANTHROPIC_BASE_URL=
equiv "https://api.anthropic.com" plan https://api.anthropic.com
equiv "https://api.anthropic.com.evil.com" unknown:api.anthropic.com.evil.com https://api.anthropic.com.evil.com
equiv "https://foo.z.ai" zai https://foo.z.ai
equiv "userinfo on z.ai" zai https://probeuser:s3cr3t-probe@z.ai/x
grep -qE 's3cr3t|probeuser' <<< "$EQ_OUT" && bad "userinfo: a credential reached the output: $(strip <<< "$EQ_OUT")" \
    || ok "userinfo: no credential string in either tool's output"
equiv "env https://openrouter.ai/api/v1 over z.ai settings" or https://api.z.ai/api/anthropic ANTHROPIC_BASE_URL=https://openrouter.ai/api/v1
equiv "https://weird.example.org/v1" unknown:weird.example.org https://weird.example.org/v1
route_url https://weird.example.org/v1
fixture 10 99 0
run --ok 90 2>/dev/null; [ $? = 0 ] && ok "weird.example.org: unknown lane, gate passes" || bad "weird.example.org: --ok should pass"
route_anthropic

# --all: one line per lane (plan, z.ai, api credit), whatever lane the caller is on, exit 0.
fixture 10 50 0
# Resets 2m30s past a whole hour: the countdown floors to "…h2m" for the first 30 s of the run.
nowe=$(date +%s); r5=$((nowe + 3600 + 150)); rw=$((nowe + 30 * 3600 + 150))
zai_stub api 42 17 "$r5" "$rw"
credit_stub '{"remaining_usd":128.557512,"spent_usd":21.44,"next_expiry":"2026-10-21T00:00:00Z","days_left":11}'
out=$(run --all); rc=$?
want_z="z.ai: 5h 42% (resets $(date -d "@$r5" +%H:%M), in 1h 2m) · week 17% (resets $(date -d "@$rw" +%H:%M), in 30h 2m)"
[ $rc = 0 ] && [ "$(wc -l <<< "$out")" = 3 ] \
    && [[ $(sed -n 1p <<< "$out") == "Anthropic plan: 5h 10% (resets "*" · week 50% (resets "*" · Fable 0% of its own weekly cap" ]] \
    && ok "--all: plan line first, composed like the plain line" || bad "--all plan line (rc $rc): $out"
grep -qE 'in [0-9]+d [0-9]+h' <<< "$out" && ok "--all: plan week tail formats countdown as 'in Nd Nh'" \
    || bad "--all plan week tail: $(sed -n 1p <<< "$out")"
grep -qE 'in [0-9]+h [0-9]+m' <<< "$(sed -n 1p <<< "$out")" && ok "--all: plan five tail formats countdown as 'in Nh Nm'" \
    || bad "--all plan five tail: $(sed -n 1p <<< "$out")"
[ "$(sed -n 2p <<< "$out")" = "$want_z" ] && ok "--all: z.ai line from zai-usage --json (api), local reset times + countdowns" \
    || bad "--all z.ai line: got [$(sed -n 2p <<< "$out")], want [$want_z]"
[ "$(sed -n 3p <<< "$out")" = 'api credit: $128.56 est (exp 10-21, 11d)' ] && ok "--all: api credit line from balance --json (estimate: 'est' after the figure)" \
    || bad "--all credit line: $(sed -n 3p <<< "$out")"
# The calling lane doesn't matter: a z.ai-routed caller still sees the plan line.
route_zai
out=$(run --all); rc=$?
[ $rc = 0 ] && grep -q '^Anthropic plan: 5h 10%' <<< "$out" && grep -q '^z\.ai: 5h 42%' <<< "$out" \
    && ok "--all: a z.ai-routed caller sees the plan line too" || bad "--all from z.ai (rc $rc): $out"
route_anthropic
zai_stub api 42 17
[ "$(run --all | sed -n 2p)" = "z.ai: 5h 42% · week 17%" ] && ok "--all: a 0 reset renders without the parenthetical" \
    || bad "--all z.ai no resets: $(run --all | sed -n 2p)"
zai_stub local 10 308
[ "$(run --all | sed -n 2p)" = "z.ai: z.ai line" ] && ok "--all: no live quota -> zai-usage's own --line text" \
    || bad "--all z.ai local: $(run --all | sed -n 2p)"
printf '#!/bin/sh\nexit 0\n' > "$tmp/.local/bin/zai-usage"
[ "$(run --all | sed -n 2p)" = "z.ai: no data" ] && ok "--all: zai-usage silent -> z.ai: no data" \
    || bad "--all z.ai silent: $(run --all | sed -n 2p)"
printf '#!/bin/sh\n[ "$1" = --line ] && echo "…"\nexit 0\n' > "$tmp/.local/bin/zai-usage"
[ "$(run --all | sed -n 2p)" = "z.ai: no data" ] && ok "--all: zai-usage's '…' (no cache yet) -> z.ai: no data" \
    || bad "--all z.ai ellipsis: $(run --all | sed -n 2p)"
credit_stub '{"remaining_usd":null,"spent_usd":3.5,"next_expiry":null,"days_left":null}'
[ "$(run --all | sed -n 3p)" = 'api credit: $3.50 spent est (no live grants)' ] && ok "--all: no grants config -> spent" \
    || bad "--all credit spent: $(run --all | sed -n 3p)"
credit_stub '{"remaining_usd":0,"spent_usd":200,"next_expiry":null,"days_left":null}'
[ "$(run --all | sed -n 3p)" = 'api credit: $0.00 est' ] && ok "--all: remaining 0 -> \$0.00 est" \
    || bad "--all credit zero: $(run --all | sed -n 3p)"
credit_stub '{"remaining_usd":5,"spent_usd":1,"next_expiry":null,"days_left":null}'
[ "$(run --all | sed -n 3p)" = 'api credit: $5.00 est' ] && ok "--all: no expiry -> no parenthetical" \
    || bad "--all credit no expiry: $(run --all | sed -n 3p)"
credit_stub '{"estimate":false,"remaining_usd":83.797,"spent_usd":16.2,"next_expiry":"2026-10-21T00:00:00Z","days_left":11}'
[ "$(run --all | sed -n 3p)" = 'api credit: $83.80 (exp 10-21, 11d)' ] && ok "--all: exact balance (estimate false) -> the bare figure, no est" \
    || bad "--all credit exact: $(run --all | sed -n 3p)"
credit_stub fail
[ "$(run --all | sed -n 3p)" = 'api credit: not configured' ] && ok "--all: api-credit exits 2 -> not configured" \
    || bad "--all credit fail: $(run --all | sed -n 3p)"
# No plan cache and nothing to refresh with: a line of its own, still exit 0 (never the exit 2 path).
mv "$tmp/claude-statusline/usage.json" "$tmp/usage.json.keep"
out=$(run --all 2>&1); rc=$?
[ $rc = 0 ] && [ "$(sed -n 1p <<< "$out")" = "Anthropic plan: no data" ] && [ "$(wc -l <<< "$out")" = 3 ] \
    && ok "--all: no plan cache -> 'Anthropic plan: no data', exit 0" || bad "--all no cache (rc $rc): $out"
mv "$tmp/usage.json.keep" "$tmp/claude-statusline/usage.json"

# --json: the original fields byte-for-byte, then the calling lane and its numbers.
fixture 10 50 0
E_fix=$(stat -c %Y "$tmp/claude-statusline/usage.json")
old_prefix='{"five_hour_pct":10,"five_hour_resets_at":4070908800,"seconds_to_reset":'
j=$(run --json)
[[ $j == "$old_prefix"* ]] && [[ $j == *',"routed":0,"lane":"anthropic","as_of":'"$E_fix"',"source":"api"}' ]] \
    && ok "--json anthropic: original fields unchanged, then lane, then as_of and source, no extra numbers" || bad "--json anthropic: $j"
route_zai
zai_stub api 42 17
j=$(run --json)
jq -e '.lane == "zai" and .zai_five_hour_pct == 42 and .zai_week_pct == 17 and .routed == 1 and .weekly_pct == 50' <<< "$j" >/dev/null \
    && ok "--json z.ai lane: lane + zai_five_hour_pct/zai_week_pct from the live quota" || bad "--json zai: $j"
zai_stub local 10 308
j=$(run --json)
jq -e '.lane == "zai" and .zai_five_hour_pct == null and .zai_week_pct == null and has("zai_week_pct")' <<< "$j" >/dev/null \
    && ok "--json z.ai lane, local estimate only: both null" || bad "--json zai local: $j"
route_anthropic
credit_stub '{"remaining_usd":128.557512,"spent_usd":21.44,"next_expiry":"2026-10-21T00:00:00Z","days_left":11}'
j=$(CC_ROUTE_PRESET=anthropic-api run --json)
jq -e '.lane == "console" and .api_credit_remaining_usd == 128.557512' <<< "$j" >/dev/null \
    && ok "--json Console lane: api_credit_remaining_usd from balance --json" || bad "--json console: $j"
credit_stub '{"remaining_usd":null,"spent_usd":3.5,"next_expiry":null,"days_left":null}'
j=$(CC_ROUTE_PRESET=anthropic-api run --json)
jq -e '.lane == "console" and .api_credit_remaining_usd == null and has("api_credit_remaining_usd")' <<< "$j" >/dev/null \
    && ok "--json Console lane, no grants: null" || bad "--json console null: $j"
credit_stub fail
j=$(CC_ROUTE_PRESET=anthropic-api run --json)
jq -e '.api_credit_remaining_usd == null' <<< "$j" >/dev/null && ok "--json Console lane, api-credit fails: null" || bad "--json console fail: $j"
j=$(ANTHROPIC_BASE_URL=https://weird.example.org/v1 run --json)
jq -e '.lane == "unknown" and (keys | length) == 10 and has("as_of") and has("source")' <<< "$j" >/dev/null && ok "--json unknown lane: lane plus as_of and source (10 keys)" || bad "--json unknown: $j"
fixture 10 50 0
j=$(run --json)
jq -e 'has("extra_usage") == false' <<< "$j" >/dev/null \
    && ok "--json no extra_usage key in cache: has(\"extra_usage\") is false" || bad "--json no extra_usage key: $j"
fixture_extra 10 50 0 true false null '{"amount_minor":1234,"currency":"USD","exponent":2}'
E_x=$(stat -c %Y "$tmp/claude-statusline/usage.json")
j=$(run --json)
[[ $j == "$old_prefix"* ]] && [[ $j == *',"routed":0,"lane":"anthropic","extra_usage":{"enabled":true,"spend_limit_reached":false,"disabled_reason":null,"used_usd":12.34},"as_of":'"$E_x"',"source":"api"}' ]] \
    && jq -e '.extra_usage == {"enabled":true,"spend_limit_reached":false,"disabled_reason":null,"used_usd":12.34}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: enabled + spend.used 12.34 USD, old_prefix first, extra_usage after lane" || bad "--json extra_usage on: $j"
route_zai
zai_stub api 42 17
j=$(run --json)
jq -e '.lane == "zai" and .zai_five_hour_pct == 42 and .extra_usage == {"enabled":true,"spend_limit_reached":false,"disabled_reason":null,"used_usd":12.34}' <<< "$j" >/dev/null \
    && ok "--json extra_usage on z.ai lane: appended after lane fields" || bad "--json extra_usage zai: $j"
route_anthropic
fixture_extra 10 50 0 false false out_of_credits
j=$(run --json)
jq -e '.extra_usage == {"enabled":false,"spend_limit_reached":false,"disabled_reason":"out_of_credits","used_usd":null}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: off, out_of_credits, no spend key -> used_usd null" || bad "--json extra_usage out_of_credits: $j"
fixture_extra 10 50 0 true true null
j=$(run --json)
jq -e '.extra_usage == {"enabled":true,"spend_limit_reached":true,"disabled_reason":null,"used_usd":null}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: spend_limit_reached true" || bad "--json extra_usage spend_limit_reached: $j"
fixture_extra 10 50 0 false false 'bad "reason"'
j=$(run --json)
jq -e '.extra_usage == {"enabled":false,"spend_limit_reached":false,"disabled_reason":"bad__reason_","used_usd":null}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: disabled_reason with space and quote reduced to underscores" || bad "--json extra_usage reason reduction: $j"
fixture_extra 10 50 0 '"true"' false null
j=$(run --json)
jq -e '.extra_usage == {"enabled":false,"spend_limit_reached":false,"disabled_reason":null,"used_usd":null}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: is_enabled string \"true\" -> enabled false" || bad "--json extra_usage string is_enabled: $j"
fixture_extra 10 50 0 true false null '{"amount_minor":1234,"currency":"EUR","exponent":2}'
j=$(run --json)
jq -e '.extra_usage == {"enabled":true,"spend_limit_reached":false,"disabled_reason":null,"used_usd":null}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: spend.used currency EUR -> used_usd null" || bad "--json extra_usage EUR: $j"
fixture_extra 10 50 0 true false null '{"amount_minor":1234,"currency":"USD","exponent":"2"}'
j=$(run --json)
jq -e '.extra_usage == {"enabled":true,"spend_limit_reached":false,"disabled_reason":null,"used_usd":null}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: spend.used string exponent -> used_usd null" || bad "--json extra_usage string exponent: $j"
fixture_extra 10 50 0 true false null '{"amount_minor":1235,"currency":"USD","exponent":3}'
j=$(run --json)
jq -e '.extra_usage == {"enabled":true,"spend_limit_reached":false,"disabled_reason":null,"used_usd":1.24}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: spend.used {1235, USD, 3} rounds to 1.24" || bad "--json extra_usage round 1.24: $j"
fixture_extra 10 50 0 true false null '{"amount_minor":7,"currency":"USD","exponent":0}'
j=$(run --json)
jq -e '.extra_usage == {"enabled":true,"spend_limit_reached":false,"disabled_reason":null,"used_usd":7}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: spend.used exponent 0 {7, USD, 0} -> 7" || bad "--json extra_usage exp 0: $j"
fixture_extra 10 50 0 true false null '{"amount_minor":1500000,"currency":"USD","exponent":6}'
j=$(run --json)
jq -e '.extra_usage == {"enabled":true,"spend_limit_reached":false,"disabled_reason":null,"used_usd":1.5}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: spend.used exponent 6 {1500000, USD, 6} -> 1.5" || bad "--json extra_usage exp 6: $j"
fixture_extra 10 50 0 true false null '{"amount_minor":10000000,"currency":"USD","exponent":7}'
j=$(run --json)
jq -e '.extra_usage == {"enabled":true,"spend_limit_reached":false,"disabled_reason":null,"used_usd":null}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: spend.used exponent 7 -> used_usd null" || bad "--json extra_usage exp 7: $j"
fixture_extra 10 50 0 true false null '{"amount_minor":10,"currency":"USD","exponent":-1}'
j=$(run --json)
jq -e '.extra_usage == {"enabled":true,"spend_limit_reached":false,"disabled_reason":null,"used_usd":null}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: spend.used exponent -1 -> used_usd null" || bad "--json extra_usage exp -1: $j"
fixture_extra 10 50 0 true false null '{"amount_minor":-1,"currency":"USD","exponent":2}'
j=$(run --json)
jq -e '.extra_usage == {"enabled":true,"spend_limit_reached":false,"disabled_reason":null,"used_usd":null}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: spend.used amount_minor -1 -> used_usd null" || bad "--json extra_usage amount_minor -1: $j"
fixture_extra 10 50 0 true false null '{"amount_minor":12.5,"currency":"USD","exponent":2}'
j=$(run --json)
jq -e '.extra_usage == {"enabled":true,"spend_limit_reached":false,"disabled_reason":null,"used_usd":null}' <<< "$j" >/dev/null \
    && ok "--json extra_usage: spend.used amount_minor 12.5 -> used_usd null" || bad "--json extra_usage amount_minor 12.5: $j"
extra_raw 10 50 '"on"'
j=$(run --json); rc=$?
[ $rc = 0 ] && jq -e 'type == "object" and has("extra_usage") == false' <<< "$j" >/dev/null \
    && ok "--json extra_usage: string extra_usage omitted, exits 0 with valid JSON" || bad "--json string extra_usage (rc $rc): $j"
printf '{not json\n' > "$tmp/claude-statusline/usage.json"
E_mal=$(stat -c %Y "$tmp/claude-statusline/usage.json")
# Pins the stdout from before extra_usage: zeroed plan fields, no extra_usage key, then as_of and source (none: no weekly figure). The exit code is
# left unpinned: printf's "invalid number" on the empty fields is rc 1 under bash 5.3 and rc 0 on CI.
j=$(run --json 2>/dev/null); rc=$?
[ "$j" = '{"five_hour_pct":0,"five_hour_resets_at":0,"seconds_to_reset":0,"weekly_pct":0,"weekly_resets_at":0,"scoped":"","routed":0,"lane":"anthropic","as_of":'"$E_mal"',"source":"none"}' ] \
    && ok "--json malformed cache ({not json): zeroed plan fields, no extra_usage key" || bad "--json malformed cache (rc $rc): $j"
fixture 10 50 0

# OpenRouter: the remaining dollars come from the statusline's credits cache, read-only.
orc="$tmp/claude-statusline/or-credits.json"
or_settings() { jq -n '{env: {ANTHROPIC_BASE_URL: "https://openrouter.ai/api", ANTHROPIC_AUTH_TOKEN: "dummy-or-token"}}' > "$tmp/.claude/settings.json"; }
or_settings
echo '{"data":{"total_credits":780,"total_usage":762.456759698}}' > "$orc"
out=$(run)
[[ $out == "OpenRouter-routed (gate passes; Anthropic plan idle) · 5h 10% "*' · $17.54' ]] \
    && ok "OpenRouter line: remaining dollars appended from the credits cache" || bad "OpenRouter dollars: $out"
run --json | jq -e '.lane == "or" and .or_remaining_usd == 17.54' >/dev/null \
    && ok "--json OpenRouter lane: or_remaining_usd" || bad "--json or: $(run --json)"
# A stale cache (a day old) still renders, and nothing refreshes it: no fetch path here.
touch -d '@1000000000' "$orc"; before=$(stat -c '%Y %s' "$orc")
out=$(run)
[[ $out == *' · $17.54' ]] && [ "$(stat -c '%Y %s' "$orc")" = "$before" ] \
    && ok "OpenRouter line: stale cache still renders, left untouched (read-only)" || bad "OpenRouter stale: $out ($(stat -c '%Y %s' "$orc") vs $before)"
echo '{"data":{"total_credits":780,"total_usage":779.999}}' > "$orc"
out=$(run); [[ $out != *'$'* ]] && ok "OpenRouter line: sub-cent balance -> no dollars" || bad "OpenRouter sub-cent: $out"
echo '{"data":{"total_credits":780,"total_usage":762.456759698}}' > "$orc"
out=$(ANTHROPIC_AUTH_TOKEN='' run); route_url https://openrouter.ai/api; out2=$(run)
[[ $out == *' · $17.54' ]] && [[ $out2 != *'$'* ]] \
    && ok "OpenRouter line: no token anywhere -> no dollars (the statusline's degrade)" || bad "OpenRouter token gate: [$out] [$out2]"
run --json | jq -e '.or_remaining_usd == null and has("or_remaining_usd")' >/dev/null \
    && ok "--json OpenRouter lane, no token anywhere: null" || bad "--json or no token: $(run --json)"
or_settings
rm -f "$orc"
out=$(run)
[[ $out == "OpenRouter-routed (gate passes; Anthropic plan idle) · 5h 10% "* ]] && [[ $out != *'$'* ]] && [ ! -e "$orc" ] \
    && ok "OpenRouter line: cold cache -> label without dollars, no cache file created" || bad "OpenRouter cold: $out"
run --json | jq -e '.or_remaining_usd == null and has("or_remaining_usd")' >/dev/null \
    && ok "--json OpenRouter lane, cold cache: null" || bad "--json or cold: $(run --json)"
route_anthropic

# Reading log: one line per distinct reading, raw percentages, scoped caps as an object.
rm -f "$log"
fixture 12.5 40 7
run >/dev/null; run --ok 90 2>/dev/null; run --json >/dev/null
[ "$(wc -l < "$log")" = 1 ] && ok "log: three runs on one reading write one line" || bad "log: want 1 line, got $(wc -l < "$log")"
jq -e '.five_hour_pct == 12.5 and .weekly_pct == 40 and .scoped.Fable == 7 and (.ts | test("Z$")) and (.epoch > 0)' "$log" >/dev/null \
    && ok "log: line holds ts, epoch, raw 5h/week % and scoped caps" || bad "log: line shape: $(cat "$log")"
fixture 13 40 7
run >/dev/null
[ "$(wc -l < "$log")" = 2 ] && [ "$(tail -1 "$log" | jq '.five_hour_pct')" = 13 ] \
    && ok "log: a changed reading appends a line" || bad "log: changed reading not appended: $(cat "$log")"

# --- prev_epoch and CLAUDE_USAGE_TTL ---
# A first-ever reading has no prev_epoch key.
rm -f "$log" "$log.last"
now=$(date +%s)
fixture 10 20 0; touch -d "@$((now - 120))" "$tmp/claude-statusline/usage.json"; run >/dev/null
[ "$(wc -l < "$log")" = 1 ] && jq -e 'has("prev_epoch") | not' "$log" >/dev/null \
    && ok "log: first-ever reading has no prev_epoch key" || bad "log first-ever prev_epoch: $(cat "$log")"

# Two fetches with different mtimes and the SAME numbers, then a third with new numbers:
# the log has 2 lines, and the second line's prev_epoch equals the second fetch's mtime.
rm -f "$log" "$log.last"
t1=$((now - 120))
t2=$((now - 60))
t3=$now
fixture 10 20 0; touch -d "@$t1" "$tmp/claude-statusline/usage.json"; run >/dev/null
fixture 10 20 0; touch -d "@$t2" "$tmp/claude-statusline/usage.json"; run >/dev/null
fixture 11 20 0; touch -d "@$t3" "$tmp/claude-statusline/usage.json"; run >/dev/null
[ "$(wc -l < "$log")" = 2 ] && [ "$(tail -1 "$log" | jq -r '.prev_epoch')" = "$t2" ] \
    && ok "log: prev_epoch records the last unchanged fetch epoch ($t2)" || bad "log prev_epoch: $(cat "$log")"

# CLAUDE_USAGE_TTL=40 with a 50-second-old cache tries a refresh; CLAUDE_USAGE_TTL=10 keeps 120.
fixture 10 20 0; touch -d "@$((now - 50))" "$tmp/claude-statusline/usage.json"
rm -f "$tmp/claude-statusline/usage.json.lock"
CLAUDE_USAGE_TTL=10 run >/dev/null
[ ! -e "$tmp/claude-statusline/usage.json.lock" ] \
    && ok "CLAUDE_USAGE_TTL=10 keeps 120s TTL (50s cache not refreshed)" || bad "TTL=10 refreshed"
CLAUDE_USAGE_TTL=40 run >/dev/null
[ -e "$tmp/claude-statusline/usage.json.lock" ] \
    && ok "CLAUDE_USAGE_TTL=40 refreshes 50s cache (lock created)" || bad "TTL=40 did not refresh"

# Producer -> consumer: two readings written by claude-usage feed usage-sweep --points, which
# also reaches claude-usage --json through PATH (a shim execs this build).
rm -f "$log" "$log.last"
now=$(date +%s)
fixture 20 30 5; touch -d "@$((now - 60))" "$tmp/claude-statusline/usage.json"; run >/dev/null
fixture 25 32 5; touch -d "@$now" "$tmp/claude-statusline/usage.json"; run >/dev/null
mkdir -p "$tmp/shim" "$tmp/projects/slugA"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$CU" > "$tmp/shim/claude-usage"; chmod +x "$tmp/shim/claude-usage"
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
j=$(env -i HOME="$tmp" PATH="$tmp/shim:$PATH" XDG_STATE_HOME="$tmp/state" XDG_CACHE_HOME="$tmp" \
    CLAUDE_PROJECTS_DIR="$tmp/projects" "$US" --since "$(iso $((now - 90)))" --until "$(iso "$now")" --points --json 2>&1); rc=$?
[ $rc = 0 ] && jq -e '.meter.weekly_pct == 32 and .meter.routed == 0' <<< "$j" >/dev/null \
    && ok "consumer: usage-sweep reads claude-usage --json through PATH" || bad "consumer meter (rc $rc): $j"
jq -e '.points.readings_used == 2 and .points.readings_skipped == 0 and .points.weekly_delta == 2
       and .points.five_hour_delta == 5 and .points.five_hour_usable == true' <<< "$j" >/dev/null 2>&1 \
    && ok "consumer: --points prices the producer's two readings (week +2, 5h +5)" \
    || bad "consumer points (rc $rc): $(jq -c '.points' <<< "$j" 2>/dev/null || echo "$j")"

# --- five_hour_resets_at / weekly_resets_at in reading log ---
# A logged line carries five_hour_resets_at and weekly_resets_at rounded to the minute (...:59.7 rounds up)
rm -f "$log" "$log.last"
jq -n '{
    five_hour: {utilization: 15, resets_at: "2026-10-13T06:09:59.700000+00:00"},
    seven_day: {utilization: 25, resets_at: "2026-10-20T06:09:59.700000+00:00"}
}' > "$tmp/claude-statusline/usage.json"
run >/dev/null
[ "$(wc -l < "$log")" = 1 ] \
    && jq -e '.five_hour_resets_at == 1791871800 and .weekly_resets_at == 1792476600' "$log" >/dev/null \
    && ok "log: carries five_hour_resets_at and weekly_resets_at rounded to minute (...:59.7 -> :10:00)" \
    || bad "log resets_at rounded: $(cat "$log")"

# A cache with no resets_at logs null
rm -f "$log" "$log.last"
jq -n '{
    five_hour: {utilization: 15},
    seven_day: {utilization: 25}
}' > "$tmp/claude-statusline/usage.json"
run >/dev/null
[ "$(wc -l < "$log")" = 1 ] \
    && jq -e '.five_hour_resets_at == null and .weekly_resets_at == null' "$log" >/dev/null \
    && ok "log: cache with no resets_at logs null for reset fields" \
    || bad "log resets_at null: $(cat "$log")"

# Two fetches with identical percentages but resets_at 5 h apart log two lines
rm -f "$log" "$log.last"
now=$(date +%s)
jq -n '{
    five_hour: {utilization: 15, resets_at: "2026-10-13T06:00:00.000000+00:00"},
    seven_day: {utilization: 25, resets_at: "2026-10-20T06:00:00.000000+00:00"}
}' > "$tmp/claude-statusline/usage.json"
touch -d "@$((now - 60))" "$tmp/claude-statusline/usage.json"
run >/dev/null
jq -n '{
    five_hour: {utilization: 15, resets_at: "2026-10-13T11:00:00.000000+00:00"},
    seven_day: {utilization: 25, resets_at: "2026-10-20T06:00:00.000000+00:00"}
}' > "$tmp/claude-statusline/usage.json"
touch -d "@$now" "$tmp/claude-statusline/usage.json"
run >/dev/null
[ "$(wc -l < "$log")" = 2 ] \
    && ok "log: two fetches with identical percentages but resets_at 5h apart log two lines" \
    || bad "log identical pct with 5h reset: want 2 lines, got $(wc -l < "$log") ($(cat "$log"))"

# --- retention: CLAUDE_USAGE_READINGS_RETENTION_DAYS caps the log (default 35 days), never below the last 200 lines ---
# Ret_line fixtures mimic the writer's line shape (epoch first, the regex-readable key).
ret_bad() { # ret_bad <label>: shared failure detail for the three retention rows
    bad "$1: $(wc -l < "$log" 2>/dev/null) lines, head_pct=[$(head -1 "$log" 2>/dev/null | jq -r '.five_hour_pct // "unparsable"' 2>/dev/null)] tail_pct=[$(tail -1 "$log" 2>/dev/null | jq -r '.five_hour_pct // "unparsable"' 2>/dev/null)]"
}
# A 2-day-old line among recent ones — one exactly on the 1-day boundary (the age filter keeps
# epoch >= cutoff, so the boundary line survives) and enough of them (204) that the 200-line
# floor is not what keeps them — then a new reading under CLAUDE_USAGE_READINGS_RETENTION_DAYS=1.
rm -f "$log" "$log.last"
now=$(date +%s)
{
    printf '{"epoch":%s,"five_hour_pct":1,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 172800))"
    printf '{"epoch":%s,"five_hour_pct":2,"weekly_pct":2,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 86400))"
    for i in $(seq 3 205); do
        printf '{"epoch":%s,"five_hour_pct":%s,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3600 + i))" "$i"
    done
} > "$log"
fixture 30 30 0; touch -d "@$now" "$tmp/claude-statusline/usage.json"
CLAUDE_USAGE_READINGS_RETENTION_DAYS=1 CLAUDE_USAGE_NOW_EPOCH=$now run >/dev/null
[ "$(wc -l < "$log")" = 205 ] && ! grep -q "\"epoch\":$((now - 172800))," "$log" \
    && [ "$(head -1 "$log" | jq -r '.five_hour_pct')" = 2 ] \
    && [ "$(tail -1 "$log" | jq -r '.five_hour_pct')" = 30 ] \
    && ok "retention prune drops lines older than the window" \
    || ret_bad "retention prune"
# The clock-jump floor: 250 lines all older than the window keep exactly the last 200 lines
# (fixture lines 52..250 plus the run's own appended reading).
rm -f "$log" "$log.last"
now=$(date +%s)
: > "$log"
for i in $(seq 1 250); do
    printf '{"epoch":%s,"five_hour_pct":%s,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 172800 + i))" "$i" >> "$log"
done
fixture 31 31 0; touch -d "@$now" "$tmp/claude-statusline/usage.json"
CLAUDE_USAGE_READINGS_RETENTION_DAYS=1 CLAUDE_USAGE_NOW_EPOCH=$now run >/dev/null
[ "$(wc -l < "$log")" = 200 ] && [ "$(head -1 "$log" | jq -r '.five_hour_pct')" = 52 ] \
    && [ "$(tail -1 "$log" | jq -r '.five_hour_pct')" = 31 ] \
    && ok "retention floor keeps the last 200 lines" \
    || ret_bad "retention floor"
# A non-integer value falls back to the 35-day default: a 36-day-old line (36 > 35) is dropped
# when CLAUDE_USAGE_READINGS_RETENTION_DAYS=abc. The log carries 204 recent lines around it so
# the 200-line floor cannot mask the prune.
rm -f "$log" "$log.last"
now=$(date +%s)
{
    printf '{"epoch":%s,"five_hour_pct":1,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3110400))"
    for i in $(seq 2 205); do
        printf '{"epoch":%s,"five_hour_pct":%s,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3600 + i))" "$i"
    done
} > "$log"
fixture 40 40 0; touch -d "@$now" "$tmp/claude-statusline/usage.json"
CLAUDE_USAGE_READINGS_RETENTION_DAYS=abc CLAUDE_USAGE_NOW_EPOCH=$now run >/dev/null
[ "$(wc -l < "$log")" = 205 ] && ! grep -q "\"epoch\":$((now - 3110400))," "$log" \
    && [ "$(head -1 "$log" | jq -r '.five_hour_pct')" = 2 ] \
    && [ "$(tail -1 "$log" | jq -r '.five_hour_pct')" = 40 ] \
    && ok "invalid retention falls back to 35 days" \
    || ret_bad "retention fallback"
# =0 keeps the default window: 0 is not a positive integer, so 35 applies — the 36-day-old line
# is pruned, the line 60 s inside the 35-day boundary survives, the run appends normally.
rm -f "$log" "$log.last"
now=$(date +%s)
{
    printf '{"epoch":%s,"five_hour_pct":1,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3110400))"
    printf '{"epoch":%s,"five_hour_pct":2,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3023940))"
    for i in $(seq 3 205); do
        printf '{"epoch":%s,"five_hour_pct":%s,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3600 + i))" "$i"
    done
} > "$log"
fixture 41 41 0; touch -d "@$now" "$tmp/claude-statusline/usage.json"
CLAUDE_USAGE_READINGS_RETENTION_DAYS=0 CLAUDE_USAGE_NOW_EPOCH=$now run >/dev/null
[ "$(wc -l < "$log")" = 205 ] && ! grep -q "\"epoch\":$((now - 3110400))," "$log" \
    && grep -q "\"epoch\":$((now - 3023940))," "$log" \
    && [ "$(head -1 "$log" | jq -r '.five_hour_pct')" = 2 ] \
    && [ "$(tail -1 "$log" | jq -r '.five_hour_pct')" = 41 ] \
    && ok "retention =0 keeps the default 35-day window" \
    || ret_bad "retention =0 default"
# =035 parses as decimal 35 (an octal read gives 29 and would prune the 30-day-old line).
rm -f "$log" "$log.last"
now=$(date +%s)
{
    printf '{"epoch":%s,"five_hour_pct":1,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3110400))"
    printf '{"epoch":%s,"five_hour_pct":2,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 2592000))"
    for i in $(seq 3 205); do
        printf '{"epoch":%s,"five_hour_pct":%s,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3600 + i))" "$i"
    done
} > "$log"
fixture 42 42 0; touch -d "@$now" "$tmp/claude-statusline/usage.json"
CLAUDE_USAGE_READINGS_RETENTION_DAYS=035 CLAUDE_USAGE_NOW_EPOCH=$now run >/dev/null
[ "$(wc -l < "$log")" = 205 ] && ! grep -q "\"epoch\":$((now - 3110400))," "$log" \
    && grep -q "\"epoch\":$((now - 2592000))," "$log" \
    && [ "$(head -1 "$log" | jq -r '.five_hour_pct')" = 2 ] \
    && [ "$(tail -1 "$log" | jq -r '.five_hour_pct')" = 42 ] \
    && ok "retention =035 parses decimal (an octal 29-day window would prune the 30-day-old line)" \
    || ret_bad "retention =035 decimal"
# =08 parses as decimal 8 without aborting: the 9-day-old line is pruned, the 7-day-old survives,
# and the run's own reading is the last line (the prune ran, so the parse did not kill the subshell).
rm -f "$log" "$log.last"
now=$(date +%s)
{
    printf '{"epoch":%s,"five_hour_pct":1,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 777600))"
    printf '{"epoch":%s,"five_hour_pct":2,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 604800))"
    for i in $(seq 3 205); do
        printf '{"epoch":%s,"five_hour_pct":%s,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3600 + i))" "$i"
    done
} > "$log"
fixture 43 43 0; touch -d "@$now" "$tmp/claude-statusline/usage.json"
CLAUDE_USAGE_READINGS_RETENTION_DAYS=08 CLAUDE_USAGE_NOW_EPOCH=$now run >/dev/null
[ "$(wc -l < "$log")" = 205 ] && ! grep -q "\"epoch\":$((now - 777600))," "$log" \
    && grep -q "\"epoch\":$((now - 604800))," "$log" \
    && [ "$(head -1 "$log" | jq -r '.five_hour_pct')" = 2 ] \
    && [ "$(tail -1 "$log" | jq -r '.five_hour_pct')" = 43 ] \
    && ok "retention =08 parses without aborting (an octal read would abort the prune)" \
    || ret_bad "retention =08"
# A log under the 200-line floor is rewritten content-unchanged: 5 fixture lines plus the run's
# appended reading, nothing lost.
rm -f "$log" "$log.last"
now=$(date +%s)
for i in $(seq 1 5); do
    printf '{"epoch":%s,"five_hour_pct":%s,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3600 + i))" "$i" >> "$log"
done
fixture 44 44 0; touch -d "@$now" "$tmp/claude-statusline/usage.json"
CLAUDE_USAGE_NOW_EPOCH=$now run >/dev/null
[ "$(wc -l < "$log")" = 6 ] \
    && [ "$(head -1 "$log" | jq -r '.five_hour_pct')" = 1 ] \
    && [ "$(tail -1 "$log" | jq -r '.five_hour_pct')" = 44 ] \
    && ok "short log under the floor is rewritten content-unchanged" \
    || ret_bad "short log"
# An awk failure rewrites nothing: a PATH shim makes awk exit 1 only on the prune's -v cutoff=
# invocation (the bin's other awk call sites pass through to /usr/bin/awk), so the 250-line log
# keeps its ancient lines, gains only the run's appended reading, and leaves no retain-tmp litter.
rm -f "$log" "$log.last"
now=$(date +%s)
{
    for i in $(seq 1 10); do
        printf '{"epoch":%s,"five_hour_pct":%s,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3110400 + i))" "$i"
    done
    for i in $(seq 1 240); do
        printf '{"epoch":%s,"five_hour_pct":%s,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3600 + i))" "$((1000 + i))"
    done
} > "$log"
awk_shim="$tmp/awk-shim"
mkdir -p "$awk_shim"
printf '#!/bin/sh\ncase " $* " in *" -v cutoff="*) exit 1 ;; esac\nexec /usr/bin/awk "$@"\n' > "$awk_shim/awk"
chmod +x "$awk_shim/awk"
fixture 45 45 0; touch -d "@$now" "$tmp/claude-statusline/usage.json"
PATH="$awk_shim:$PATH" CLAUDE_USAGE_READINGS_RETENTION_DAYS=1 CLAUDE_USAGE_NOW_EPOCH=$now run >/dev/null
[ "$(wc -l < "$log")" = 251 ] && grep -q "\"epoch\":$((now - 3110400 + 1))," "$log" \
    && [ "$(head -1 "$log" | jq -r '.five_hour_pct')" = 1 ] \
    && [ "$(tail -1 "$log" | jq -r '.five_hour_pct')" = 45 ] \
    && ! ls "$log".retain.tmp.* >/dev/null 2>&1 \
    && ok "awk failure rewrites nothing (log intact, no retain-tmp litter)" \
    || ret_bad "awk shim"
# The file's mode survives a prune: log and log.last seeded at 600 stay 600 through a run that
# prunes (chmod --reference before each replacing mv).
rm -f "$log" "$log.last"
now=$(date +%s)
{
    printf '{"epoch":%s,"five_hour_pct":1,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3110400))"
    for i in $(seq 2 205); do
        printf '{"epoch":%s,"five_hour_pct":%s,"weekly_pct":1,"weekly_resets_at":0,"ts":"fixture"}\n' "$((now - 3600 + i))" "$i"
    done
} > "$log"
printf '1\n' > "$log.last"
chmod 600 "$log" "$log.last"
fixture 46 46 0; touch -d "@$now" "$tmp/claude-statusline/usage.json"
CLAUDE_USAGE_READINGS_RETENTION_DAYS=1 CLAUDE_USAGE_NOW_EPOCH=$now run >/dev/null
[ "$(stat -c %a "$log")" = 600 ] && [ "$(stat -c %a "$log.last")" = 600 ] \
    && [ "$(wc -l < "$log")" = 205 ] && ! grep -q "\"epoch\":$((now - 3110400))," "$log" \
    && [ "$(tail -1 "$log" | jq -r '.five_hour_pct')" = 46 ] \
    && ok "mode survives a prune (log and log.last stay 600)" \
    || ret_bad "mode"

# --- Cross-reader parity: the plain line's ` · extra …` suffix and the statusline's
# `extra:` segment read the same shared cache, so each shape must classify the same
# way (off / shown / hidden) in both tools. Five shapes cover the gate-parity matrix;
# no colors asserted here.
parity_sl_in() { # the statusline's stdin: the fixture week as seven_day.used_percentage
    jq -cn --argjson w "$1" '{rate_limits:{five_hour:{used_percentage:10,resets_at:1790790548},
        seven_day:{used_percentage:$w,resets_at:1791093600}},
        context_window:{current_usage:{input_tokens:1000}},model:{display_name:"X"},cwd:"/tmp"}'
}
cu_extra_class() { # claude-usage's plain line -> off | shown | hidden
    if [[ $1 == *' · extra off'* ]]; then echo off
    elif [[ $1 == *' · extra $'* ]]; then echo shown
    else echo hidden; fi
}
sl_extra_class() { # the statusline's stripped render -> off | shown | hidden
    if [[ $1 == *'extra: off'* ]]; then echo off
    elif [[ $1 == *'extra: $'* ]]; then echo shown
    else echo hidden; fi
}
parity_case() { # parity_case <name> <fixture_extra args...>; cu_out/sl_out stay global so a
                # case can take a follow-up assertion on its renders
    local name=$1; shift
    fixture_extra "$@"
    local week=$2 c1 c2
    cu_out=$(run)
    sl_out=$(env HOME="$tmp" XDG_CACHE_HOME="$tmp" bash "$SL" <<< "$(parity_sl_in "$week")" | strip)
    c1=$(cu_extra_class "$cu_out"); c2=$(sl_extra_class "$sl_out")
    if [ "$c1" = "$c2" ]; then
        ok "parity $name: claude-usage '$c1' == statusline '$c2'"
    else
        bad "parity $name: claude-usage '$c1' vs statusline '$c2' (cu: $cu_out | sl: $sl_out)"
    fi
}
echo '{}' > "$tmp/.claude/settings.json" # plan lane for both readers
parity_case "enabled+spend, week 101" 10 101 0 true false null '{"currency":"USD","amount_minor":1234,"exponent":2}'
# The figure, not only the class: that shape's $12.34 shows in both readers' renders.
[[ $cu_out == *'extra $12.34'* && $sl_out == *'extra: $12.34'* ]] \
    && ok "parity enabled+spend: the \$12.34 figure shows in both readers" \
    || bad "parity enabled+spend figure: (cu: $cu_out | sl: $sl_out)"
parity_case "enabled+reason, week 101" 10 101 0 true false x '{"currency":"USD","amount_minor":1234,"exponent":2}'
parity_case "disabled+reason, week 101" 10 101 0 false false admin_disabled '{"currency":"USD","amount_minor":1234,"exponent":2}'
parity_case "disabled+no-spend, week 50" 10 50 0 false false null
parity_case "enabled+lim-missing, week 101" 10 101 0 true omit null '{"currency":"USD","amount_minor":1234,"exponent":2}'

# --- Plans with no 5h window (five_hour: null) ---
route_anthropic
mkdir -p "$tmp/curl-bin"
curl_marker="$tmp/curl-ran"
fail_stamp="$tmp/claude-statusline/usage.json.fail"
cat > "$tmp/curl-bin/curl" <<'EOF'
#!/bin/sh
cat >/dev/null
[ -n "${CURL_MARKER:-}" ] && : > "$CURL_MARKER"
out="" hdr=""
while [ $# -gt 0 ]; do
    case "$1" in
        -D) hdr=$2; shift 2 ;;
        -o) out=$2; shift 2 ;;
        *) shift ;;
    esac
done
[ -n "${CURL_HEADERS:-}" ] && [ -n "$hdr" ] && cp "$CURL_HEADERS" "$hdr"
[ "${CURL_FAIL:-0}" = 1 ] && exit 22
[ -n "${CURL_RC:-}" ] && exit "$CURL_RC"
if [ -n "$out" ]; then
    cat "$CURL_BODY" > "$out"
    exit 0
fi
exit 1
EOF
chmod +x "$tmp/curl-bin/curl"
echo '{"claudeAiOauth":{"accessToken":"fake-oauth-token"}}' > "$tmp/.claude/.credentials.json"

fixture 10 90 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
jq -n '{five_hour: null, seven_day: {utilization: 20, resets_at: "2099-01-07T00:00:00.000000+00:00"}, limits: []}' > "$tmp/curl-body.json"
out=$(PATH="$tmp/curl-bin:$PATH" CURL_BODY="$tmp/curl-body.json" run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] \
    && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=week week=20%<75% source=api" ] \
    && jq -e '.five_hour == null and .seven_day.utilization == 20' "$tmp/claude-statusline/usage.json" >/dev/null \
    && ok "refresh: null five_hour + object seven_day replaces stale cache and gate reads new week" \
    || bad "refresh null five_hour: rc=$rc out=[$out] err=[$err] cache=$(cat "$tmp/claude-statusline/usage.json")"

fixture 10 90 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
jq -n '{five_hour: {utilization: 15, resets_at: "2099-01-01T00:00:00.000000+00:00"}, seven_day: {utilization: 20, resets_at: "2099-01-07T00:00:00.000000+00:00"}, limits: []}' > "$tmp/curl-body.json"
PATH="$tmp/curl-bin:$PATH" CURL_BODY="$tmp/curl-body.json" run --ok 90 >/dev/null 2>&1
jq -e '.five_hour.utilization == 15 and .seven_day.utilization == 20' "$tmp/claude-statusline/usage.json" >/dev/null \
    && ok "refresh: normal both-windows reply replaces stale cache" \
    || bad "refresh normal both-windows: $(cat "$tmp/claude-statusline/usage.json")"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
jq -n '{five_hour: {utilization: 18, resets_at: "2099-01-01T00:00:00.000000+00:00"}}' > "$tmp/curl-body.json"
PATH="$tmp/curl-bin:$PATH" CURL_BODY="$tmp/curl-body.json" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
[ -e "$curl_marker" ] && jq -e '.five_hour.utilization == 10 and .seven_day.utilization == 25' "$tmp/claude-statusline/usage.json" >/dev/null \
    && ok "refresh: five_hour-only reply is discarded and old cache kept" \
    || bad "refresh five_hour-only kept: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) $(cat "$tmp/claude-statusline/usage.json")"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
echo '{"error":"x"}' > "$tmp/curl-body.json"
PATH="$tmp/curl-bin:$PATH" CURL_BODY="$tmp/curl-body.json" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
[ -e "$curl_marker" ] && jq -e '.five_hour.utilization == 10 and .seven_day.utilization == 25' "$tmp/claude-statusline/usage.json" >/dev/null \
    && ok "refresh: {\"error\":\"x\"} reply is discarded and old cache kept" \
    || bad "refresh error reply kept: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) $(cat "$tmp/claude-statusline/usage.json")"
[ -e "$fail_stamp" ] \
    && ok "refresh: discarded {\"error\":\"x\"} reply writes .fail backoff stamp" \
    || bad "refresh error reply stamp: .fail missing"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
jq -n '{five_hour: null, seven_day: null, limits: []}' > "$tmp/curl-body.json"
PATH="$tmp/curl-bin:$PATH" CURL_BODY="$tmp/curl-body.json" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
[ -e "$curl_marker" ] && jq -e '.five_hour.utilization == 10 and .seven_day.utilization == 25' "$tmp/claude-statusline/usage.json" >/dev/null \
    && ok "refresh: reply with both windows null is discarded and old cache kept" \
    || bad "refresh both null kept: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) $(cat "$tmp/claude-statusline/usage.json")"

for bad_body in '{"seven_day":{}}' '{"seven_day":{"utilization":null}}' '{"five_hour":{}}'; do
    fixture 10 25 0
    touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
    rm -f "$curl_marker" "$fail_stamp"
    printf '%s\n' "$bad_body" > "$tmp/curl-body.json"
    PATH="$tmp/curl-bin:$PATH" CURL_BODY="$tmp/curl-body.json" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
    [ -e "$curl_marker" ] && jq -e '.five_hour.utilization == 10 and .seven_day.utilization == 25' "$tmp/claude-statusline/usage.json" >/dev/null \
        && ok "refresh: $bad_body reply is discarded and old cache kept" \
        || bad "refresh $bad_body kept: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) $(cat "$tmp/claude-statusline/usage.json")"
done

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
PATH="$tmp/curl-bin:$PATH" CURL_FAIL=1 CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
[ -e "$curl_marker" ] && [ -e "$fail_stamp" ] \
    && ok "refresh backoff: failed curl invokes curl and writes .fail stamp" \
    || bad "refresh backoff first run: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) stamp=$([ -e "$fail_stamp" ] && echo 1 || echo 0)"

rm -f "$curl_marker"
out=$(PATH="$tmp/curl-bin:$PATH" CURL_FAIL=1 CURL_MARKER="$curl_marker" run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ ! -e "$curl_marker" ] && [ $rc = 0 ] && [ -z "$out" ] \
    && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=25%<75% source=api (cache 10m old)" ] \
    && ok "refresh backoff: second run within TTL skips curl and exits by cache" \
    || bad "refresh backoff second run: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) rc=$rc out=[$out] err=[$err]"

rm -f "$curl_marker"
touch -d "@$(($(date +%s) - 10))" "$fail_stamp"
PATH="$tmp/curl-bin:$PATH" CURL_FAIL=1 CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
[ -e "$curl_marker" ] && [ "$delta" -ge 90 ] && [ "$delta" -le 150 ] \
    && ok "refresh backoff: past .fail stamp is expired and runs curl again" \
    || bad "refresh backoff expired stamp: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) delta=$delta"

rm -f "$curl_marker"
touch -d "@$(($(date +%s) - 600))" "$fail_stamp"
jq -n '{five_hour: {utilization: 12, resets_at: "2099-01-01T00:00:00.000000+00:00"}, seven_day: {utilization: 22, resets_at: "2099-01-07T00:00:00.000000+00:00"}, limits: []}' > "$tmp/curl-body.json"
PATH="$tmp/curl-bin:$PATH" CURL_BODY="$tmp/curl-body.json" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
[ -e "$curl_marker" ] && [ ! -e "$fail_stamp" ] && jq -e '.seven_day.utilization == 22' "$tmp/claude-statusline/usage.json" >/dev/null \
    && ok "refresh backoff: successful fetch removes .fail stamp" \
    || bad "refresh backoff success removes stamp: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) stamp=$([ -e "$fail_stamp" ] && echo 1 || echo 0)"

hdr_left=0
fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
printf 'HTTP/1.1 429 Too Many Requests\nRetry-After: 600\n\n' > "$tmp/curl-hdr"
PATH="$tmp/curl-bin:$PATH" CURL_RC=22 CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
first_ran=$([ -e "$curl_marker" ] && echo 1 || echo 0)
delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
rm -f "$curl_marker"
PATH="$tmp/curl-bin:$PATH" CURL_RC=22 CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
[ "$first_ran" = 1 ] && [ "$delta" -ge 570 ] && [ "$delta" -le 630 ] && [ ! -e "$curl_marker" ] \
    && ok "refresh Retry-After: 600 sets .fail stamp ~600s ahead and second run skips curl" \
    || bad "refresh Retry-After 600: first_ran=$first_ran delta=$delta second_ran=$([ -e "$curl_marker" ] && echo 1 || echo 0)"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
printf 'HTTP/1.1 429 Too Many Requests\nRetry-After: 0\n\n' > "$tmp/curl-hdr"
PATH="$tmp/curl-bin:$PATH" CURL_RC=22 CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
[ -e "$curl_marker" ] && [ "$delta" -ge 90 ] && [ "$delta" -le 150 ] \
    && ok "refresh Retry-After: 0 sets .fail stamp ~120s ahead (TTL floor)" \
    || bad "refresh Retry-After 0: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) delta=$delta"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
printf 'HTTP/1.1 429 Too Many Requests\r\nretry-after: 600\r\n\r\n' > "$tmp/curl-hdr"
PATH="$tmp/curl-bin:$PATH" CURL_RC=22 CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
[ -e "$curl_marker" ] && [ "$delta" -ge 570 ] && [ "$delta" -le 630 ] \
    && ok "refresh retry-after: 600 lowercase with CRLF sets .fail stamp ~600s ahead" \
    || bad "refresh retry-after 600 CRLF: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) delta=$delta"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
printf 'HTTP/1.1 429 Too Many Requests\r\nRetry-After: Wed, 01 Jan 2098 07:28:00 GMT\r\n\r\n' > "$tmp/curl-hdr"
PATH="$tmp/curl-bin:$PATH" CURL_RC=22 CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
[ -e "$curl_marker" ] && [ "$delta" -ge 90 ] && [ "$delta" -le 150 ] \
    && ok "refresh Retry-After future HTTP-date sets .fail stamp ~120s ahead (TTL fallback)" \
    || bad "refresh Retry-After HTTP-date: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) delta=$delta"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
printf 'HTTP/1.1 429 Too Many Requests\r\nRetry-After: 99999\r\n\r\n' > "$tmp/curl-hdr"
PATH="$tmp/curl-bin:$PATH" CURL_RC=22 CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
[ -e "$curl_marker" ] && [ "$delta" -ge 870 ] && [ "$delta" -le 930 ] \
    && ok "refresh Retry-After: 99999 caps backoff at 900s (.fail stamp ~900s ahead)" \
    || bad "refresh Retry-After 99999: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) delta=$delta"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
touch -d "@$(($(date +%s) + 7200))" "$fail_stamp"
rm -f "$curl_marker"
PATH="$tmp/curl-bin:$PATH" CURL_FAIL=1 CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
[ -e "$curl_marker" ] && [ "$delta" -ge 90 ] && [ "$delta" -le 150 ] \
    && ok "refresh backoff: stamp 2 hours ahead is ignored and curl runs" \
    || bad "refresh backoff 2h wedge: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) delta=$delta"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
touch -d "@$(($(date +%s) + 60))" "$fail_stamp"
rm -f "$curl_marker"
PATH="$tmp/curl-bin:$PATH" CURL_FAIL=1 CURL_MARKER="$curl_marker" CLAUDE_USAGE_TTL=55 run --ok 90 >/dev/null 2>&1
[ ! -e "$curl_marker" ] \
    && ok "refresh backoff: stamp 60s ahead skips curl for CLAUDE_USAGE_TTL=55 caller" \
    || bad "refresh backoff 60s ahead TTL=55: curl ran"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
printf 'HTTP/1.1 429 Too Many Requests\r\nRetry-After: 600\r\n\r\n' > "$tmp/curl-hdr"
PATH="$tmp/curl-bin:$PATH" CURL_RC=22 CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" CLAUDE_USAGE_TTL=55 run --ok 90 >/dev/null 2>&1
compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
first_ran=$([ -e "$curl_marker" ] && echo 1 || echo 0)
delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
rm -f "$curl_marker"
PATH="$tmp/curl-bin:$PATH" CURL_RC=22 CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
[ "$first_ran" = 1 ] && [ "$delta" -ge 570 ] && [ "$delta" -le 630 ] && [ ! -e "$curl_marker" ] \
    && ok "refresh backoff: stamp written by CLAUDE_USAGE_TTL=55 after Retry-After: 600 skips default-TTL reader" \
    || bad "refresh backoff TTL=55 writer -> default reader: first_ran=$first_ran delta=$delta second_ran=$([ -e "$curl_marker" ] && echo 1 || echo 0)"

fixture 10 25 0
touch -d "@$(($(date +%s) - 4000))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
PATH="$tmp/curl-bin:$PATH" CURL_FAIL=1 CURL_MARKER="$curl_marker" CLAUDE_USAGE_TTL=3600 run --ok 90 >/dev/null 2>&1
first_ran=$([ -e "$curl_marker" ] && echo 1 || echo 0)
delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
rm -f "$curl_marker"
PATH="$tmp/curl-bin:$PATH" CURL_FAIL=1 CURL_MARKER="$curl_marker" CLAUDE_USAGE_TTL=3600 run --ok 90 >/dev/null 2>&1
[ "$first_ran" = 1 ] && [ "$delta" -ge 3570 ] && [ "$delta" -le 3630 ] && [ ! -e "$curl_marker" ] \
    && ok "refresh backoff: CLAUDE_USAGE_TTL=3600 failure sets stamp ~3600s ahead and second call skips" \
    || bad "refresh backoff TTL=3600: first_ran=$first_ran delta=$delta second_ran=$([ -e "$curl_marker" ] && echo 1 || echo 0)"

rm -f "$tmp/claude-statusline/usage.json" "$curl_marker"
touch -d "@$(($(date +%s) + 600))" "$fail_stamp"
jq -n '{five_hour: {utilization: 12, resets_at: "2099-01-01T00:00:00.000000+00:00"}, seven_day: {utilization: 22, resets_at: "2099-01-07T00:00:00.000000+00:00"}, limits: []}' > "$tmp/curl-body.json"
PATH="$tmp/curl-bin:$PATH" CURL_BODY="$tmp/curl-body.json" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1; rc=$?
[ -e "$curl_marker" ] && [ $rc = 0 ] && [ ! -e "$fail_stamp" ] \
    && ok "refresh backoff: cold cache with active .fail stamp still invokes curl" \
    || bad "refresh backoff cold cache: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) rc=$rc stamp=$([ -e "$fail_stamp" ] && echo 1 || echo 0)"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp" "$tmp/.claude/.credentials.json"
PATH="$tmp/curl-bin:$PATH" CURL_FAIL=1 CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
[ ! -e "$curl_marker" ] && [ ! -e "$fail_stamp" ] \
    && ok "refresh backoff: no token writes no .fail stamp" \
    || bad "refresh backoff no token: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) stamp=$([ -e "$fail_stamp" ] && echo 1 || echo 0)"
echo '{"claudeAiOauth":{"accessToken":"fake-oauth-token"}}' > "$tmp/.claude/.credentials.json"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
printf 'HTTP/1.1 302 Found\r\nRetry-After: 600\r\n\r\nHTTP/1.1 503 Service Unavailable\r\nServer: test\r\n\r\n' > "$tmp/curl-hdr"
PATH="$tmp/curl-bin:$PATH" CURL_RC=22 CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
[ -e "$curl_marker" ] && [ "$delta" -ge 90 ] && [ "$delta" -le 150 ] \
    && ok "refresh Retry-After: two header blocks with Retry-After only in first gives ~120s (one TTL)" \
    || bad "refresh Retry-After two header blocks: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) delta=$delta"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
printf 'HTTP/1.1 429 Too Many Requests\r\nRetry-After: 600\r\nRetry-After: 300\r\n\r\n' > "$tmp/curl-hdr"
PATH="$tmp/curl-bin:$PATH" CURL_RC=22 CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
[ -e "$curl_marker" ] && [ "$delta" -ge 270 ] && [ "$delta" -le 330 ] \
    && ok "refresh Retry-After: duplicate headers in final block use last (~300s)" \
    || bad "refresh Retry-After duplicate headers: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) delta=$delta"

for bad_ra in "" "+5"; do
    fixture 10 25 0
    touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
    rm -f "$curl_marker" "$fail_stamp"
    printf 'HTTP/1.1 429 Too Many Requests\r\nRetry-After: %s\r\n\r\n' "$bad_ra" > "$tmp/curl-hdr"
    PATH="$tmp/curl-bin:$PATH" CURL_RC=22 CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
    compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
    delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
    [ -e "$curl_marker" ] && [ "$delta" -ge 90 ] && [ "$delta" -le 150 ] \
        && ok "refresh Retry-After '$bad_ra' gives ~120s (one TTL)" \
        || bad "refresh Retry-After '$bad_ra': marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) delta=$delta"
done

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
printf 'HTTP/1.1 429 Too Many Requests\r\nRetry-After: 9999999999999999999\r\n\r\n' > "$tmp/curl-hdr"
PATH="$tmp/curl-bin:$PATH" CURL_RC=22 CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
[ -e "$curl_marker" ] && [ "$delta" -ge 90 ] && [ "$delta" -le 930 ] \
    && ok "refresh Retry-After huge integer stays within floor and cap" \
    || bad "refresh Retry-After huge integer: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) delta=$delta"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
printf 'HTTP/1.1 429 Too Many Requests\r\nRetry-After: 900\r\n\r\n' > "$tmp/curl-hdr"
PATH="$tmp/curl-bin:$PATH" CURL_RC=22 CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
delta=$(( $(stat -c %Y "$fail_stamp" 2>/dev/null || echo -9999) - $(date +%s) ))
[ -e "$curl_marker" ] && [ "$delta" -ge 870 ] && [ "$delta" -le 930 ] \
    && ok "refresh Retry-After: 900 gives ~900s ahead" \
    || bad "refresh Retry-After 900: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) delta=$delta"

fixture 10 25 0
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$curl_marker" "$fail_stamp"
printf 'HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n' > "$tmp/curl-hdr"
jq -n '{five_hour: {utilization: 12, resets_at: "2099-01-01T00:00:00.000000+00:00"}, seven_day: {utilization: 22, resets_at: "2099-01-07T00:00:00.000000+00:00"}, limits: []}' > "$tmp/curl-body.json"
PATH="$tmp/curl-bin:$PATH" CURL_BODY="$tmp/curl-body.json" CURL_HEADERS="$tmp/curl-hdr" CURL_MARKER="$curl_marker" run --ok 90 >/dev/null 2>&1
compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null && hdr_left=1
[ -e "$curl_marker" ] && ! compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null \
    && ok "refresh success with CURL_HEADERS set leaves no .hdr file" \
    || bad "refresh success .hdr cleanup: marker=$([ -e "$curl_marker" ] && echo 1 || echo 0) hdr=$(compgen -G "$tmp/claude-statusline/*.hdr")"

[ "$hdr_left" = 0 ] && ! compgen -G "$tmp/claude-statusline/*.hdr" >/dev/null \
    && ok "refresh Retry-After: no leftover .hdr file in cache directory after any case" \
    || bad "refresh Retry-After: leftover .hdr file in cache directory"

rm -f "$tmp/.claude/.credentials.json" "$fail_stamp"

fixture_no5h() {
    jq -n --argjson w "$1" --argjson m "$2" '{
        five_hour: null,
        seven_day: {utilization: $w, resets_at: "2099-01-07T00:00:00.000000+00:00"},
        limits: [{kind: "weekly_scoped", percent: $m, scope: {model: {display_name: "Fable"}}}]}' \
        > "$tmp/claude-statusline/usage.json"
}

fixture_no5h 50 7
printf '#!/bin/sh\nexit 0\n' > "$tmp/.local/bin/zai-usage"
out=$(run)
# Outside the reset text: "resets ... in 3d 15h" holds a 5h on some hours.
[[ $out == "week 50% (resets "*" · Fable 7% of its own weekly cap" ]] && [[ ${out//(*)/} != *5h* ]] \
    && ok "no 5h window: plain line has no 5h part" || bad "no 5h plain line: $out"
out_all=$(run --all)
[[ $(sed -n 1p <<< "$out_all") == "Anthropic plan: week 50% (resets "*" · Fable 7% of its own weekly cap" ]] && [[ ${out_all//(*)/} != *5h* ]] \
    && ok "no 5h window: --all plan line has no 5h part" || bad "no 5h --all: $out_all"

fixture_no5h 2 0
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=week week=2%<75% source=api" ] \
    && ok "no 5h window: --ok pass line names meter=week with no 5h=" || bad "no 5h --ok pass: rc=$rc out=[$out] err=[$err]"
out=$(run --ok 0 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=week week=2%<75% source=api" ] \
    && ok "no 5h window: --ok 0 passes under the weekly reserve" || bad "no 5h --ok 0: rc=$rc out=[$out] err=[$err]"

fixture_no5h 80 0
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=week week=80%>=75% source=api" ] \
    && ok "no 5h window: --ok FAIL line names meter=week with no 5h=" || bad "no 5h --ok FAIL: rc=$rc out=[$out] err=[$err]"

fixture_no5h 98 0
jq '. + {extra_usage: {is_enabled: true, spend_limit_reached: false, disabled_reason: null},
         spend: {used: {currency: "USD", amount_minor: 1234, exponent: 2}}}' \
    "$tmp/claude-statusline/usage.json" > "$tmp/claude-statusline/usage.json.tmp"
mv "$tmp/claude-statusline/usage.json.tmp" "$tmp/claude-statusline/usage.json"
out=$(CLAUDE_USAGE_EXTRA_OK=1 SYG_EXTRA_USAGE_BUDGET_USD=100 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] \
    && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=plan week=98%>=75% extra=\$87.66 left of \$100.00 (extra usage bills only at 100%) source=api" ] \
    && ok "no 5h window: week<100 extra-usage pass prints meter=plan without 5h=" \
    || bad "no 5h extra-usage pass: rc=$rc out=[$out] err=[$err]"

fixture_no5h 50 0
E_n5=$(stat -c %Y "$tmp/claude-statusline/usage.json")
j=$(run --json)
[ "$j" = '{"five_hour_pct":0,"five_hour_resets_at":0,"seconds_to_reset":0,"weekly_pct":50,"weekly_resets_at":4071427200,"scoped":"Fable 0%","routed":0,"lane":"anthropic","five_hour_absent":true,"as_of":'"$E_n5"',"source":"api"}' ] \
    && jq -e '(.five_hour_pct | type) == "number" and .five_hour_pct == 0 and .five_hour_absent == true' <<< "$j" >/dev/null \
    && ok "no 5h window: --json has numeric five_hour_pct 0 and five_hour_absent:true" \
    || bad "no 5h --json: $j"

rm -f "$log" "$log.last"
jq -n '{
    five_hour: {utilization: null, resets_at: "2099-01-01T00:00:00.000000+00:00"},
    seven_day: {utilization: 50, resets_at: "2099-01-07T00:00:00.000000+00:00"},
    limits: []
}' > "$tmp/claude-statusline/usage.json"
j=$(run --json)
jq -e '.five_hour_resets_at == 0 and .seconds_to_reset == 0 and .five_hour_absent == true' <<< "$j" >/dev/null \
    && jq -e '.five_hour_resets_at == null' "$log" >/dev/null \
    && ok "no 5h window (null utilization with resets_at): --json shows 0 for both reset fields and log writes null" \
    || bad "null utilization with resets_at: json=$j log=$(cat "$log" 2>/dev/null)"

fixture_no5h 2 0
out=$(run --ok abc 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=pct PCT is not an integer" ] \
    && ok "no 5h window: --ok abc exits 1 with meter=pct" || bad "no 5h --ok abc: rc=$rc out=[$out] err=[$err]"

fixture_no5h 20 100
out=$(CLAUDE_USAGE_MODEL=claude-fable-5-1 HOME="$tmp" XDG_CACHE_HOME="$tmp" "$CU" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=model-cap model=Fable cap=100%>=100% source=api" ] \
    && ok "no 5h window: Fable cap 100% blocks Fable session with meter=model-cap" || bad "no 5h Fable cap: rc=$rc out=[$out] err=[$err]"

fixture 10 50 0
j=$(run --json)
jq -e 'has("five_hour_absent") == false' <<< "$j" >/dev/null \
    && ok "normal fixture: --json has no five_hour_absent key" \
    || bad "normal fixture five_hour_absent: $j"

# --- I4: gate cache age, passed resets, and z.ai as_of age ---
route_anthropic
fixture 10 10 0; touch -d "@$(($(date +%s) - 3 * 86400))" "$tmp/claude-statusline/usage.json"
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=cache cache=4320m>360m source=none: the usage refresh keeps failing" ] \
    && ok "gate max age: 3-day cache at week 10 FAILs meter=cache" || bad "gate max age 3d: rc=$rc out=[$out] err=[$err]"

fixture 10 10 0; touch -d "@$(($(date +%s) - 21540))" "$tmp/claude-statusline/usage.json"
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=10%<75% source=api (cache 359m old)" ] \
    && ok "gate max age: 5h 59m cache passes with (cache 359m old)" || bad "gate max age 5h59m: rc=$rc out=[$out] err=[$err]"

fixture 10 10 0; touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
out=$(CLAUDE_USAGE_GATE_MAX_AGE=300 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=cache cache=10m>5m source=none: the usage refresh keeps failing" ] \
    && ok "gate max age: CLAUDE_USAGE_GATE_MAX_AGE=300 override honoured" || bad "gate max age override: rc=$rc out=[$out] err=[$err]"

no_week_line="claude-usage: --ok FAIL lane=anthropic meter=cache source=none: the usage cache holds no weekly figure"
for nw_pair in 'limits-only:{"limits":[]}' \
    'null-util:{"five_hour":{"utilization":10},"seven_day":{"utilization":null},"limits":[]}' \
    'str-util:{"five_hour":{"utilization":10},"seven_day":{"utilization":"50"},"limits":[]}'; do
    nw_label=${nw_pair%%:*}; nw_body=${nw_pair#*:}
    printf '%s\n' "$nw_body" > "$tmp/claude-statusline/usage.json"
    out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$no_week_line" ] \
        && ok "gate cache no weekly figure ($nw_label): FAILs meter=cache" \
        || bad "gate cache no weekly figure ($nw_label): rc=$rc out=[$out] err=[$err]"
done
# A cache that is not exactly one whole JSON document holds no figure, even when its first
# document alone would pass.
fixture 10 50 0; printf 'garbage\n' >> "$tmp/claude-statusline/usage.json"
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
j=$(run --json 2>/dev/null)
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$no_week_line" ] && [[ $j == *'"source":"none"'* ]] \
    && ok "cache with JSON then a garbage line: --ok FAILs no weekly figure, --json source none" \
    || bad "cache JSON then garbage: rc=$rc out=[$out] err=[$err] json=[$j]"
fixture 10 50 0; doc=$(cat "$tmp/claude-statusline/usage.json")
printf '%s\n%s\n' "$doc" "$doc" > "$tmp/claude-statusline/usage.json"
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$no_week_line" ] \
    && ok "cache with two JSON documents: --ok FAILs no weekly figure" \
    || bad "cache with two JSON documents: rc=$rc out=[$out] err=[$err]"
# A cache the meter reads as no figure is not logged either. The log is cleared first, since the
# dedup would hide a second write of the same reading.
rm -f "$log" "$log.last"
printf '%s\n%s\n' "$doc" "$doc" > "$tmp/claude-statusline/usage.json"
run --ok 90 >/dev/null 2>&1
two_log=$(cat "$log" "$log.last" 2>/dev/null)
printf '%s\n' "$doc" > "$tmp/claude-statusline/usage.json"
run --ok 90 >/dev/null 2>&1
one_lines=$(cat "$log" 2>/dev/null | wc -l)
[ -z "$two_log" ] && [ "$one_lines" = 1 ] \
    && ok "cache with two JSON documents: nothing is logged, and the single document logs one line" \
    || bad "cache with two JSON documents: logged after two docs=[$two_log] lines after one doc=[$one_lines]"
# Each extra read of the cache is a fork on a gate every session runs, so one --ok hands jq the
# cache path exactly twice: the parse and the readings-log line. The row counts path arguments,
# so a read through a redirect or cat is not seen.
REAL_JQ=$(command -v jq)
jqstub="$tmp/jqstub"; mkdir -p "$jqstub"
cat > "$jqstub/jq" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" >> "$JQ_MARK"
exec "$REAL_JQ" "$@"
EOF
chmod +x "$jqstub/jq"
fixture 10 50 0; rm -f "$tmp/jq-mark"
PATH="$jqstub:$PATH" JQ_MARK="$tmp/jq-mark" REAL_JQ="$REAL_JQ" run --ok 90 2>/dev/null; rc=$?
reads=$(grep -cxF -- "$tmp/claude-statusline/usage.json" "$tmp/jq-mark")
[ $rc = 0 ] && [ "$reads" = 2 ] \
    && ok "one --ok passes the cache path to jq exactly twice (parse, readings log)" \
    || bad "jq cache reads per --ok: rc=$rc reads=$reads, want 2"

now_r=$(date +%s)
jq -n --arg wr "$(iso $((now_r - 30)))" '{
    five_hour: {utilization: 10, resets_at: "2099-01-01T00:00:00.000000+00:00"},
    seven_day: {utilization: 90, resets_at: $wr},
    limits: []}' > "$tmp/claude-statusline/usage.json"
touch -d "@$((now_r - 60))" "$tmp/claude-statusline/usage.json"
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=0%<75% source=api (week reset since cache)" ] \
    && [ "$(run --json | jq -r '.weekly_pct')" = 90 ] && [[ $(run) == *"week 90%"* ]] \
    && ok "passed reset: week 90 with resets_at past and older cache passes with (week reset since cache); plain/--json keep 90" \
    || bad "passed week reset: rc=$rc out=[$out] err=[$err]"

jq -n --arg wr "$(iso $((now_r - 60)))" '{
    five_hour: {utilization: 10, resets_at: "2099-01-01T00:00:00.000000+00:00"},
    seven_day: {utilization: 90, resets_at: $wr},
    limits: []}' > "$tmp/claude-statusline/usage.json"
touch -d "@$((now_r - 30))" "$tmp/claude-statusline/usage.json"
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=90%>=75% source=api" ] \
    && ok "passed reset: week 90 with resets_at past and mtime AFTER it still FAILs" \
    || bad "passed week reset mtime after: rc=$rc out=[$out] err=[$err]"

jq -n --arg fr "$(iso $((now_r - 30)))" '{
    five_hour: {utilization: 95, resets_at: $fr},
    seven_day: {utilization: 10, resets_at: "2099-01-07T00:00:00.000000+00:00"},
    limits: []}' > "$tmp/claude-statusline/usage.json"
touch -d "@$((now_r - 60))" "$tmp/claude-statusline/usage.json"
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=0%<90% week=10%<75% source=api (5h reset since cache)" ] \
    && ok "passed reset: 5h 95 with its reset past passes with (5h reset since cache)" \
    || bad "passed 5h reset: rc=$rc out=[$out] err=[$err]"

fixture 10 90 0; touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=anthropic meter=week 5h=10%<90% week=90%>=75% source=api (cache 10m old)" ] \
    && ok "passed reset: week 90 with future reset and old cache still FAILs" \
    || bad "future reset old cache: rc=$rc out=[$out] err=[$err]"

route_zai
printf '#!/bin/sh\necho '\''{"source":"api","as_of":%s,"five_hour_pct":95,"week_pct":96}'\''\n' "$(( $(date +%s) - 1860 ))" > "$tmp/.local/bin/zai-usage"
chmod +x "$tmp/.local/bin/zai-usage"
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h source=estimate FAIL-OPEN: z.ai quota cache 31m old, local estimate never blocks; gate passes" ] \
    && ok "z.ai as_of 31m old at 95/96: FAIL-OPENs rc 0" || bad "z.ai as_of 31m: rc=$rc out=[$out] err=[$err]"

printf '#!/bin/sh\necho '\''{"source":"api","as_of":%s,"five_hour_pct":95,"week_pct":96}'\''\n' "$(( $(date +%s) - 600 ))" > "$tmp/.local/bin/zai-usage"
chmod +x "$tmp/.local/bin/zai-usage"
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=96%>=75% source=api (cache 10m old)" ] \
    && ok "z.ai as_of 10m old at 95/96: FAILs rc 1 with (cache 10m old)" || bad "z.ai as_of 10m: rc=$rc out=[$out] err=[$err]"

zai_stub api 95 96
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=96%>=75% source=api" ] \
    && ok "z.ai with no as_of: unchanged" || bad "z.ai no as_of: rc=$rc out=[$out] err=[$err]"
route_anthropic

# --posture: the configured week thresholds in one stdout line (reserve resolved like --ok, the
# stop reported only), exit 0; the default line and --json never fork the reserve command.
posture_line() { printf '%sweek posture: wind-down %s%% (no new units) · stop %s%% (checkpoint, wake at reset) · now %s' "$1" "$2" "$3" "$4"; }
fixture 10 50 0
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
    && ok "--posture (plan, defaults): wind-down 75, stop 80, now 50" || bad "--posture defaults: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD='echo 60' run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 60 80 50%)" ] \
    && ok "--posture: CLAUDE_USAGE_WEEK_RESERVE_CMD='echo 60' -> wind-down 60" || bad "--posture CMD 60: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_WEEK_RESERVE=70 CLAUDE_USAGE_WEEK_RESERVE_CMD='exit 3' run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 70 80 50%)" ] && [ "$err" = "$(wr_note 3 70 "")" ] \
    && ok "--posture: failing CMD falls back to the static reserve with the gate's note on stderr" || bad "--posture CMD fail: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_WEEK_STOP=85 run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 75 85 50%)" ] \
    && ok "--posture: CLAUDE_USAGE_WEEK_STOP=85 -> stop 85" || bad "--posture stop 85: rc=$rc out=[$out] err=[$err]"
for bad_stop in abc 0 100 123456789012345678901234567890; do
    out=$(CLAUDE_USAGE_WEEK_STOP=$bad_stop run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 0 ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
        && [ "$err" = "claude-usage: CLAUDE_USAGE_WEEK_STOP=$bad_stop ignored: not an integer 1-99; using the default 80" ] \
        && ok "--posture: CLAUDE_USAGE_WEEK_STOP=$bad_stop ignored with one stderr note, stop 80" || bad "--posture stop $bad_stop: rc=$rc out=[$out] err=[$err]"
done
# The extra clause is --ok's extra-usage verdict, not a bare opt-in: "on" only where --ok would pass, else "off (<reason>)".
fixture 10 50 0
out=$(CLAUDE_USAGE_EXTRA_OK=1 run --posture 2>/dev/null)
[ "$out" = "$(posture_line "" 75 80 50%) · extra pass off (disabled)" ] \
    && ok "--posture: CLAUDE_USAGE_EXTRA_OK=1 with no extra_usage key → extra pass off (disabled)" || bad "--posture extra no key: out=[$out]"
fixture_extra 10 98 0 false false out_of_credits
out=$(CLAUDE_USAGE_EXTRA_OK=1 run --posture 2>/dev/null)
[ "$out" = "$(posture_line "" 75 80 98%) · extra pass off (out_of_credits)" ] \
    && ok "--posture: disabled_reason out_of_credits → extra pass off (out_of_credits)" || bad "--posture out_of_credits: out=[$out]"
out=$(CLAUDE_USAGE_EXTRA_OK=1 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "$wk98 extra=off (out_of_credits) source=api" ] \
    && ok "--ok parity: the same out_of_credits cache FAILs with extra=off (out_of_credits)" || bad "--ok out_of_credits parity: rc=$rc out=[$out] err=[$err]"
fixture_extra 10 98 0 true true null
out=$(CLAUDE_USAGE_EXTRA_OK=1 run --posture 2>/dev/null)
[ "$out" = "$(posture_line "" 75 80 98%) · extra pass off (spend_limit_reached)" ] \
    && ok "--posture: spend_limit_reached → extra pass off (spend_limit_reached)" || bad "--posture spend limit: out=[$out]"
fixture_extra 10 98 0 true false null '{"currency":"USD","amount_minor":1234,"exponent":2}'
out=$(CLAUDE_USAGE_EXTRA_OK=1 SYG_EXTRA_USAGE_BUDGET_USD=100 run --posture 2>/dev/null)
[ "$out" = "$(posture_line "" 75 80 98%) · extra pass on (past the wind-down while extra usage is under its limit)" ] \
    && ok "--posture: enabled, under the budget → extra pass on" || bad "--posture under budget: out=[$out]"
fixture_extra 10 98 0 true false null '{"currency":"USD","amount_minor":50000,"exponent":2}'
out=$(CLAUDE_USAGE_EXTRA_OK=1 SYG_EXTRA_USAGE_BUDGET_USD=100 run --posture 2>/dev/null)
[ "$out" = "$(posture_line "" 75 80 98%) · extra pass off (over budget)" ] \
    && ok "--posture: \$500.00 used of \$100.00 → extra pass off (over budget)" || bad "--posture over budget: out=[$out]"
# Stale (10m > 2 x 120 s) reads off (stale) and never forks the budget command.
fixture_extra 10 98 0 true false null "$usd0"; touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
rm -f "$tmp/budget-ran"
out=$(CLAUDE_USAGE_EXTRA_OK=1 SYG_EXTRA_USAGE_BUDGET_CMD="touch $tmp/budget-ran; echo 100" run --posture 2>/dev/null)
[ "$out" = "$(posture_line "" 75 80 '98% (cache 10m old)') · extra pass off (stale)" ] && [ ! -e "$tmp/budget-ran" ] \
    && ok "--posture: a cache past two TTLs → extra pass off (stale), budget command not run" || bad "--posture stale: out=[$out] budget-ran=$([ -e "$tmp/budget-ran" ] && echo yes)"
# Not opted in: an otherwise-on cache prints no clause and forks no budget command.
fixture_extra 10 98 0 true false null "$usd0"
out=$(SYG_EXTRA_USAGE_BUDGET_CMD="touch $tmp/budget-ran; echo 100" run --posture 2>/dev/null)
[ "$out" = "$(posture_line "" 75 80 98%)" ] && [ ! -e "$tmp/budget-ran" ] \
    && ok "--posture without CLAUDE_USAGE_EXTRA_OK: no clause, budget command not run" || bad "--posture opt-out: out=[$out]"
rm -f "$tmp/claude-statusline/usage.json"
out=$(CLAUDE_USAGE_EXTRA_OK=1 run --posture 2>/dev/null); rc=$?
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 75 80 '?') · extra pass off (no cache)" ] \
    && ok "--posture: CLAUDE_USAGE_EXTRA_OK=1 with no cache → now ? and extra pass off (no cache)" || bad "--posture extra no cache: rc=$rc out=[$out]"
# The stop is reported only: no --ok exit code or verdict moves with it.
fixture 10 70 0
CLAUDE_USAGE_WEEK_STOP=5 run --ok 90 2>/dev/null; [ $? = 0 ] && ok "CLAUDE_USAGE_WEEK_STOP=5 does not gate: --ok at week 70% still passes" || bad "WEEK_STOP gated --ok"
rm -f "$tmp/claude-statusline/usage.json"
out=$(run --posture 2>/dev/null); rc=$?
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 75 80 '?')" ] \
    && ok "--posture with no cache: now ?" || bad "--posture no cache: rc=$rc out=[$out]"
fixture 10 50 0
jq '.seven_day.utilization = null' "$tmp/claude-statusline/usage.json" > "$tmp/u.tmp" && mv "$tmp/u.tmp" "$tmp/claude-statusline/usage.json"
out=$(run --posture 2>/dev/null)
[ "$out" = "$(posture_line "" 75 80 '?')" ] \
    && ok "--posture: a fresh cache with null weekly utilization prints now ?" || bad "--posture null weekly: out=[$out]"
# A stale reading is not "now": --posture applies --ok's cache rules (age tag, reset-since-cache,
# the gate's max age).
fixture 10 50 0; touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
out=$(run --posture 2>/dev/null)
[ "$out" = "$(posture_line "" 75 80 '50% (cache 10m old)')" ] \
    && ok "--posture: a cache past the TTL tags (cache 10m old)" || bad "--posture stale tag: out=[$out]"
fixture 10 50 0; touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
out=$(CLAUDE_USAGE_GATE_MAX_AGE=300 run --posture 2>/dev/null)
[ "$out" = "$(posture_line "" 75 80 '? (cache 10m old)')" ] \
    && ok "--posture: a cache past the gate's max age prints now ? with the age tag" || bad "--posture over max age: out=[$out]"
fixture 10 50 0
jq --arg r "$(date -u -d "@$(($(date +%s) - 60))" +%Y-%m-%dT%H:%M:%S.000000+00:00)" '.seven_day.resets_at = $r' \
    "$tmp/claude-statusline/usage.json" > "$tmp/u.tmp" && mv "$tmp/u.tmp" "$tmp/claude-statusline/usage.json"
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
out=$(run --posture 2>/dev/null)
[ "$out" = "$(posture_line "" 75 80 '0% (cache 10m old) (week reset since cache)')" ] \
    && ok "--posture: a cache from before the passed week reset reads now 0% (week reset since cache)" || bad "--posture reset since cache: out=[$out]"
fixture 10 50 0
jq --arg r "$(date -u -d "@$(($(date +%s) - 60))" +%Y-%m-%dT%H:%M:%S.000000+00:00)" '.seven_day.resets_at = $r' \
    "$tmp/claude-statusline/usage.json" > "$tmp/u.tmp" && mv "$tmp/u.tmp" "$tmp/claude-statusline/usage.json"
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
out=$(CLAUDE_USAGE_GATE_MAX_AGE=300 run --posture 2>/dev/null)
[ "$out" = "$(posture_line "" 75 80 '? (cache 10m old)')" ] \
    && ok "--posture: a cache past the gate's max age drops (week reset since cache) beside ?" || bad "--posture over max age after reset: out=[$out]"
fixture 10 50 0
jq --arg r "$(date -u -d "@$(($(date +%s) - 60))" +%Y-%m-%dT%H:%M:%S.000000+00:00)" '.seven_day.resets_at = $r' \
    "$tmp/claude-statusline/usage.json" > "$tmp/u.tmp" && mv "$tmp/u.tmp" "$tmp/claude-statusline/usage.json"
jq '.seven_day.utilization = null' "$tmp/claude-statusline/usage.json" > "$tmp/u.tmp" && mv "$tmp/u.tmp" "$tmp/claude-statusline/usage.json"
touch -d "@$(($(date +%s) - 600))" "$tmp/claude-statusline/usage.json"
out=$(run --posture 2>/dev/null)
[ "$out" = "$(posture_line "" 75 80 '? (cache 10m old)')" ] \
    && ok "--posture: a cache with no weekly figure drops (week reset since cache) beside ?" || bad "--posture null weekly after reset: out=[$out]"
# Routed non-zai lanes have no week gate and never fork the reserve command.
sentinel="$tmp/wr-sentinel"; rm -f "$sentinel"
posture_routed() { # posture_routed <label> <expected>: run --posture under the current route
    out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="touch $sentinel; echo 60" run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$2 posture: no week gate (provider enforces its own cap)" ] && [ ! -e "$sentinel" ] \
        && ok "--posture ($1 lane): no week gate, reserve CMD not forked" || bad "--posture $1: rc=$rc out=[$out] err=[$err] sentinel=$([ -e "$sentinel" ] && echo yes || echo no)"
}
fixture 10 50 0
route_url https://openrouter.ai/api; posture_routed OpenRouter OpenRouter
route_url https://llm.example.test/v1; posture_routed unknown-host llm.example.test
route_anthropic; CC_ROUTE_PRESET=anthropic-api posture_routed Console "Console API key"
route_anthropic
# Non-gate runs never fork the reserve command.
fixture 10 50 0
sentinel="$tmp/wr-sentinel"; rm -f "$sentinel"
CLAUDE_USAGE_WEEK_RESERVE_CMD="touch $sentinel; echo 60" run >/dev/null 2>&1
CLAUDE_USAGE_WEEK_RESERVE_CMD="touch $sentinel; echo 60" run --json >/dev/null 2>&1
[ ! -e "$sentinel" ] && ok "plain run and --json never fork CLAUDE_USAGE_WEEK_RESERVE_CMD" || bad "a non-gate run forked CLAUDE_USAGE_WEEK_RESERVE_CMD"
CLAUDE_USAGE_WEEK_RESERVE_CMD="touch $sentinel; echo 60" run --posture >/dev/null 2>&1
[ -e "$sentinel" ] && ok "--posture does fork it (control for the sentinel row)" || bad "sentinel control: --posture did not run the CMD"

# --- the gates file: a per-call overlay of the week gate env vars ---
# An executable at $tmp/.config/claude-usage/gates (run()'s HOME fixes the default path) whose
# stdout KEY=VALUE lines override the week gate env vars for one gate call: parsed whole before
# anything applies (a malformed line or failed run applies nothing), the slot rule (setting
# either key of a static/_CMD pair drops the env's other key of it), non-gate keys skipped with
# a note that never echoes their value, and a missing file stays silent. The path knob
# CLAUDE_USAGE_GATES_FILE is config-file only (the bin drops the env var before its loader), so
# below it changes only via $tmp/.config/seyag/config.toml.
gates_path="$tmp/.config/claude-usage/gates"
gates_write() { # gates_write <script line...>: an executable gates file running the arguments as its body
    mkdir -p "${gates_path%/*}"
    { printf '#!/bin/bash\n'; printf '%s\n' "$@"; } > "$gates_path"
    chmod 755 "$gates_path"
}
gates_print() { # gates_print <output line...>: a gates file echoing each argument's verbatim text
    mkdir -p "${gates_path%/*}"
    { printf '#!/bin/bash\n'; printf "echo '%s'\n" "$@"; } > "$gates_path"
    chmod 755 "$gates_path"
}
gates_rm() { rm -f "$gates_path"; }
gates_rm

# Fixture repro, three arms: one file pinning both CMD gates beats every stale-arm env shape.
gates_print 'CLAUDE_USAGE_WEEK_RESERVE_CMD=echo 95' 'CLAUDE_USAGE_WEEK_STOP_CMD=echo 98'
fixture 10 50 0
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 95 98 50%)" ] \
    && ok "gates file (no gate env): wind-down 95, stop 98, empty stderr" || bad "gates file plain: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD='echo 75' CLAUDE_USAGE_WEEK_STOP=80 run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 95 98 50%)" ] \
    && ok "gates file beats the stale session's CMD + static (slot rule drops both partners)" || bad "gates file stale CMD: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_WEEK_RESERVE=75 CLAUDE_USAGE_WEEK_STOP=80 run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 95 98 50%)" ] \
    && ok "gates file beats a statics-only env" || bad "gates file statics: rc=$rc out=[$out] err=[$err]"
gates_rm
# Slot rule: a file printing only the static beats an inherited stale _CMD.
gates_print 'CLAUDE_USAGE_WEEK_RESERVE=95'
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD='echo 75' run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 95 80 50%)" ] \
    && ok "gates file printing only the static beats the env's stale _CMD" || bad "gates slot static: rc=$rc out=[$out] err=[$err]"
# A pair the file doesn't mention keeps the env's values.
gates_print 'CLAUDE_USAGE_WEEK_STOP=90'
out=$(CLAUDE_USAGE_WEEK_RESERVE=85 run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 85 90 50%)" ] \
    && ok "gates file touching only the stop keeps the env's reserve (85/90)" || bad "gates untouched pair: rc=$rc out=[$out] err=[$err]"
gates_rm
# Under tr_TR the KEY=VALUE match runs in the C locale (TASK-374): [A-Z] leaves out I there, so a
# key with an I (SYG_INFO here; CLAUDE_USAGE_ZAI_WEEK_RESERVE in real files) made the whole file
# "not KEY=VALUE" and the environment's gates silently applied instead. (tr-locale.sh is
# sourced at the model-cap row.)
if syg_tr_locale "$tmp/loc"; then
    gates_print 'CLAUDE_USAGE_WEEK_RESERVE=95' 'SYG_INFO=1'
    out=$(env "${SYG_TR_ENV[@]}" HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 0 ] && [ "$out" = "$(posture_line "" 95 80 50%)" ] && [[ "$err" == *"SYG_INFO ignored: not a gate key"* ]] && [[ "$err" != *"not KEY=VALUE"* ]] \
        && ok "gates file under tr_TR: a key with an I parses (reserve 95, SYG_INFO skipped as unknown)" || bad "gates file tr_TR: rc=$rc out=[$out] err=[$err]"
    gates_rm
elif syg_tr_required; then
    bad "no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the Turkish-locale gates-file row"
else
    echo "SKIP  gates file under tr_TR: no tr_TR locale on this host"
fi

# --ok follows the file: at week 85% the stale env CMD 'echo 75' fails today; the file's echo 95 passes.
fixture 10 85 0
CLAUDE_USAGE_WEEK_RESERVE_CMD='echo 75' run --ok 90 >/dev/null 2>&1; [ $? = 1 ] \
    && ok "gates file: the stale env CMD 'echo 75' still fails --ok at week 85%" || bad "gates --ok stale base: should fail"
gates_print 'CLAUDE_USAGE_WEEK_RESERVE_CMD=echo 95'
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD='echo 75' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=85%<95% source=api" ] \
    && ok "gates file CMD=echo 95 flips --ok to a pass with week=85%<95%" || bad "gates --ok pass: rc=$rc out=[$out] err=[$err]"
gates_rm
# The routed z.ai --ok follows the file too (its own apply_gates_file call, before the quota
# read): week 85% fails the default reserve 75, the file's ZAI_WEEK_RESERVE=95 flips the verdict.
route_zai
zai_stub api 10 85
gates_print 'CLAUDE_USAGE_ZAI_WEEK_RESERVE=95'
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h 5h=10%<80% week=85%<95% source=api" ] \
    && ok "gates file ZAI_WEEK_RESERVE=95: the z.ai --ok passes with week=85%<95%" || bad "gates z.ai --ok: rc=$rc out=[$out] err=[$err]"
gates_rm
route_anthropic
# Values accepted from the file are exported, so command children see them (week-burn-window
# reads its env's reserve as a fallback): a literal $ in the file's value stays literal, expanded
# only when the _CMD child runs.
gates_print 'CLAUDE_USAGE_WEEK_RESERVE=93' 'CLAUDE_USAGE_WEEK_RESERVE_CMD=echo $CLAUDE_USAGE_WEEK_RESERVE'
fixture 10 50 0
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 93 80 50%)" ] \
    && ok "gates file values are exported: the _CMD child reads WEEK_RESERVE=93 from its env" || bad "gates export: rc=$rc out=[$out] err=[$err]"
# The gates file runs as a plain child with the caller's environment visible.
gates_write 'echo "CLAUDE_USAGE_WEEK_RESERVE=$MY_KEEP"'
out=$(MY_KEEP=88 run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 88 80 50%)" ] \
    && ok "gates file sees the caller's environment (MY_KEEP=88)" || bad "gates env visible: rc=$rc out=[$out] err=[$err]"
# Over the helper timeout (CLAUDE_USAGE_CMD_TIMEOUT=1): one failed note, and the environment's gates keep working.
gates_write 'sleep 3'
out=$(CLAUDE_USAGE_CMD_TIMEOUT=1 CLAUDE_USAGE_WEEK_RESERVE=85 run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 85 80 50%)" ] \
    && grep -q 'gates file .* failed (exit 124)' <<< "$err" \
    && ok "gates file 'sleep 3' under CLAUDE_USAGE_CMD_TIMEOUT=1: exit 124 note, the env's reserve 85 still applies" || bad "gates timeout: rc=$rc out=[$out] err=[$err]"
# The gates file's helper runs under the same knob: CLAUDE_USAGE_CMD_TIMEOUT=2 reaches its timeout argv.
gates_write 'echo CLAUDE_USAGE_WEEK_RESERVE=95'
fixture 10 50 0
rm -f "$tmp/timeout-mark"
env PATH="$timeoutstub:$PATH" TIMEOUT_MARK="$tmp/timeout-mark" REAL_TIMEOUT="$REAL_TIMEOUT" CLAUDE_USAGE_CMD_TIMEOUT=2 HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --posture >/dev/null 2>&1
grep -qxF -- "-k 1 2 $gates_path" "$tmp/timeout-mark" 2>/dev/null \
    && ok "gates file under CLAUDE_USAGE_CMD_TIMEOUT=2: the helper runs as timeout -k 1 2 <gates file>" \
    || bad "gates file timeout argv: mark=[$(cat "$tmp/timeout-mark" 2>/dev/null)]"
gates_rm
# A non-zero exit applies nothing, whatever the file printed.
gates_write 'echo CLAUDE_USAGE_WEEK_RESERVE=95' 'exit 3'
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
    && [ "$err" = "claude-usage: gates file $gates_path failed (exit 3); using the environment's gates" ] \
    && ok "gates file exit 3: the note names it and nothing applied (default 75)" || bad "gates exit 3: rc=$rc out=[$out] err=[$err]"
# A malformed line aborts the whole overlay: nothing applied, defaults.
gates_print 'CLAUDE_USAGE_WEEK_RESERVE=95' 'not a pair'
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
    && [ "$err" = "claude-usage: gates file $gates_path: line 2 is not KEY=VALUE; using the environment's gates" ] \
    && ok "gates file malformed line 2: one note, nothing applied (default 75)" || bad "gates malformed: rc=$rc out=[$out] err=[$err]"
# A key outside the gate list is skipped with a note (value never echoed); the rest still apply.
gates_print 'PATH=/nope' 'CLAUDE_USAGE_WEEK_RESERVE=95'
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 95 80 50%)" ] \
    && [ "$err" = "claude-usage: gates file $gates_path: PATH ignored: not a gate key" ] \
    && ok "gates file PATH: ignored with a note that never echoes the value, the rest applies" || bad "gates PATH: rc=$rc out=[$out] err=[$err]"
# The ignored-key note waits for the whole output to parse: a malformed line after it is the one
# note that prints (nothing applied, defaults).
gates_print 'PATH=/x' 'garbage'
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
    && [ "$err" = "claude-usage: gates file $gates_path: line 2 is not KEY=VALUE; using the environment's gates" ] \
    && ok "gates file PATH then a malformed line: only the malformed-line note prints" || bad "gates buffered notes: rc=$rc out=[$out] err=[$err]"
# Line tolerance: one trailing \r (a CRLF file) and leading spaces before the key both parse.
gates_write "printf 'CLAUDE_USAGE_WEEK_RESERVE=95\r\n'"
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 95 80 50%)" ] \
    && ok "gates file with CRLF output: reserve 95, empty stderr" || bad "gates CRLF: rc=$rc out=[$out] err=[$err]"
gates_print '  CLAUDE_USAGE_WEEK_RESERVE=95'
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 95 80 50%)" ] \
    && ok "gates file line with leading spaces: reserve 95" || bad "gates leading spaces: rc=$rc out=[$out] err=[$err]"
# Comment lines parse, and a duplicate key's last value wins.
gates_print '# comment' 'CLAUDE_USAGE_WEEK_RESERVE=90' 'CLAUDE_USAGE_WEEK_RESERVE=95'
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 95 80 50%)" ] \
    && ok "gates file: a comment line parses and a duplicate key's last value wins (95)" || bad "gates comment/dup: rc=$rc out=[$out] err=[$err]"
# Trailing spaces/tabs on a value are stripped (its leading spaces stay): 'KEY=95 ' applies 95,
# not a dropped env pair plus a failed 1-99 check landing on the default.
gates_print 'CLAUDE_USAGE_WEEK_RESERVE=95 '
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 95 80 50%)" ] \
    && ok "gates file value with a trailing space: stripped, reserve 95, empty stderr" || bad "gates trailing space: rc=$rc out=[$out] err=[$err]"
# A fallback note for a key the file set names the gates file as the value's source.
gates_print 'CLAUDE_USAGE_WEEK_RESERVE=abc'
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
    && [ "$err" = "claude-usage: CLAUDE_USAGE_WEEK_RESERVE=abc ignored: not an integer 1-99; using the default 75 (from the gates file)" ] \
    && ok "gates file with an invalid reserve: the ignored note ends ' (from the gates file)'" || bad "gates invalid reserve note: rc=$rc out=[$out] err=[$err]"
gates_print 'CLAUDE_USAGE_WEEK_STOP_CMD=false'
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
    && [ "$err" = "claude-usage: CLAUDE_USAGE_WEEK_STOP_CMD gave no usable stop (exit 1); week stop falls back to week_stop (80) (from the gates file)" ] \
    && ok "gates file WEEK_STOP_CMD=false: the fallback note ends ' (from the gates file)'" || bad "gates stop CMD note: rc=$rc out=[$out] err=[$err]"
# A file-set _CMD that fails wins its slot in failure (accepted, documented behaviour): the slot
# rule dropped the env's static 88, so the failed 'false' falls back to the DEFAULT 75, not 88.
gates_print 'CLAUDE_USAGE_WEEK_RESERVE_CMD=false'
out=$(CLAUDE_USAGE_WEEK_RESERVE=88 run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
    && [ "$err" = "claude-usage: CLAUDE_USAGE_WEEK_RESERVE_CMD gave no usable reserve (exit 1); plan week reserve falls back to week_reserve (75) (from the gates file)" ] \
    && ok "gates file RESERVE_CMD=false: falls back to the default 75 (the slot rule dropped the env's 88), note names the file" || bad "gates CMD false: rc=$rc out=[$out] err=[$err]"
gates_rm
# Exists but not an executable file: one note, defaults.
mkdir -p "${gates_path%/*}"
printf '#!/bin/bash\necho CLAUDE_USAGE_WEEK_RESERVE=95\n' > "$gates_path"
chmod 644 "$gates_path"
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
    && [ "$err" = "claude-usage: gates file $gates_path is not an executable file; using the environment's gates" ] \
    && ok "gates file mode 644: one note, defaults" || bad "gates not exec: rc=$rc out=[$out] err=[$err]"
# Missing file: the explicit control for the existing empty-stderr posture cases.
gates_rm
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
    && ok "no gates file: stderr stays empty, defaults (explicit)" || bad "gates missing: rc=$rc out=[$out] err=[$err]"
# Off the gate paths the file never runs.
rm -f "$tmp/gates-ran"
gates_write "touch $tmp/gates-ran"
run >/dev/null 2>&1
run --json >/dev/null 2>&1
[ ! -e "$tmp/gates-ran" ] && ok "plain run and --json never run the gates file" || bad "a non-gate run ran the gates file"
run --posture >/dev/null 2>&1
[ -e "$tmp/gates-ran" ] && ok "--posture does run the gates file (control for the row)" || bad "gates control: --posture did not run the file"
# A pass-through lane's gates never run it either (no week gate there): --ok and --posture on an
# OpenRouter-routed session leave the sentinel untouched (cleared first: the control row made it).
rm -f "$tmp/gates-ran"
route_url https://openrouter.ai/api
run --ok 90 >/dev/null 2>&1
run --posture >/dev/null 2>&1
[ ! -e "$tmp/gates-ran" ] && ok "pass-through lane (OpenRouter): --ok and --posture never run the gates file" || bad "a pass-through gate ran the gates file"
route_anthropic
gates_rm
rm -f "$tmp/gates-ran"
# The path knob is config-file only: the env var is dropped by the bin, config.toml is honoured.
gates_rm
mkdir -p "$tmp/.config/seyag"
printf '#!/bin/bash\necho CLAUDE_USAGE_WEEK_RESERVE=95\n' > "$tmp/elsewhere"
chmod +x "$tmp/elsewhere"
out=$(CLAUDE_USAGE_GATES_FILE="$tmp/elsewhere" run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
    && ok "CLAUDE_USAGE_GATES_FILE in the env is ignored (config-file only): defaults" || bad "gates env var: rc=$rc out=[$out] err=[$err]"
printf 'claude_usage_gates_file = "%s"\n' "$tmp/elsewhere" > "$tmp/.config/seyag/config.toml"
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 95 80 50%)" ] \
    && ok "config.toml's claude_usage_gates_file points the gates file (95)" || bad "gates config path: rc=$rc out=[$out] err=[$err]"
# A configured path that doesn't exist says so (once per gate call); the default path missing
# stays silent (the row above the sentinel block).
printf 'claude_usage_gates_file = "%s/missing-gates"\n' "$tmp" > "$tmp/.config/seyag/config.toml"
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
    && [ "$err" = "claude-usage: gates file $tmp/missing-gates (from config) does not exist; using the environment's gates" ] \
    && ok "config.toml pointing at a nonexistent path: one note, the environment's gates (defaults)" || bad "gates config missing: rc=$rc out=[$out] err=[$err]"
rm -f "$tmp/.config/seyag/config.toml" "$tmp/elsewhere"
# A bare-relative config path is honoured end to end, anchored to the caller's cwd: the file at
# that name in the cwd (755, prints RESERVE=95) passes --ok at week 85% with empty stdout and
# stderr exactly the pass verdict (the full-equality asserts — any note would fail it). The cd
# rides the command substitution, so the caller's cwd never matters and nothing leaks outside
# the fixture tree.
printf '#!/bin/bash\necho CLAUDE_USAGE_WEEK_RESERVE=95\n' > "$tmp/relgates"
chmod 755 "$tmp/relgates"
mkdir -p "$tmp/.config/seyag"
printf 'claude_usage_gates_file = "relgates"\n' > "$tmp/.config/seyag/config.toml"
fixture 10 85 0
out=$(cd "$tmp" && run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=85%<95% source=api" ] \
    && ok "bare-relative config path: resolved from the caller's cwd and honoured (95), empty stdout, stderr exactly the pass verdict" \
    || bad "gates bare-relative: rc=$rc out=[$out] err=[$err]"
rm -f "$tmp/.config/seyag/config.toml" "$tmp/relgates"
fixture 10 50 0 # the row's week-85 fixture is its own; the rows below expect the 50% one
# Project scope refuses the path knob (a repo must not aim the machine's gates at its own file):
# the same claude_usage_gates_file key the user-scope config.toml row above honours is refused
# from <project>/.claude/seyag.toml, so the default path (absent here) and the defaults apply.
printf '#!/bin/bash\necho CLAUDE_USAGE_WEEK_RESERVE=95\n' > "$tmp/elsewhere"
chmod +x "$tmp/elsewhere"
mkdir -p "$tmp/proj/.claude"
printf 'claude_usage_gates_file = "%s"\n' "$tmp/elsewhere" > "$tmp/proj/.claude/seyag.toml"
gates_rm
out=$(CLAUDE_PROJECT_DIR="$tmp/proj" run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
    && [ "$err" = "seyag config: $tmp/proj/.claude/seyag.toml: line 1: 'CLAUDE_USAGE_GATES_FILE' cannot be set from project scope (path knob)" ] \
    && ok "project-scope claude_usage_gates_file: refused with the loader's note, defaults apply (75)" || bad "gates project scope: rc=$rc out=[$out] err=[$err]"
# Positive control: the same file at the default path (project config gone) IS honoured (95).
rm -f "$tmp/proj/.claude/seyag.toml"
cp "$tmp/elsewhere" "$gates_path" && chmod +x "$gates_path"
out=$(CLAUDE_PROJECT_DIR="$tmp/proj" run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 95 80 50%)" ] \
    && ok "control: the same gates file at the default path is honoured (95)" || bad "gates default-path control: rc=$rc out=[$out] err=[$err]"
rm -rf "$tmp/proj" "$tmp/elsewhere"
gates_rm
# CLAUDE_USAGE_WEEK_STOP_CMD without a gates file: wins in success and failure.
fixture 10 50 0
out=$(CLAUDE_USAGE_WEEK_STOP_CMD='echo 97' run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "" 75 97 50%)" ] \
    && ok "CLAUDE_USAGE_WEEK_STOP_CMD='echo 97': stop 97" || bad "WEEK_STOP_CMD 97: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_WEEK_STOP_CMD='echo 0' CLAUDE_USAGE_WEEK_STOP=85 run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "" 75 85 50%)" ] \
    && [ "$err" = "claude-usage: CLAUDE_USAGE_WEEK_STOP_CMD gave no usable stop (exit 0); week stop falls back to week_stop (85)" ] \
    && ok "CLAUDE_USAGE_WEEK_STOP_CMD='echo 0': unusable, notes and falls back to the static 85" || bad "WEEK_STOP_CMD 0: rc=$rc out=[$out] err=[$err]"
# CLAUDE_USAGE_CMD_TIMEOUT=1: a stop helper slower than the knob is cut (exit 124); the default stop 80 applies.
fixture 10 50 0
t0=${EPOCHREALTIME/./}
out=$(CLAUDE_USAGE_CMD_TIMEOUT=1 CLAUDE_USAGE_WEEK_STOP_CMD='sleep 3; echo 50' run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
t1=${EPOCHREALTIME/./}; elapsed=$(( (t1 - t0) / 1000 ))
[ $rc = 0 ] && [ "$elapsed" -le 20000 ] && [ "$out" = "$(posture_line "" 75 80 50%)" ] \
    && [ "$err" = "claude-usage: CLAUDE_USAGE_WEEK_STOP_CMD gave no usable stop (exit 124); week stop falls back to week_stop (80)" ] \
    && ok "CLAUDE_USAGE_WEEK_STOP_CMD 'sleep 3' under CLAUDE_USAGE_CMD_TIMEOUT=1: exit 124 note, stop falls back to 80, in ${elapsed}ms" \
    || bad "WEEK_STOP timeout: rc=$rc elapsed=${elapsed}ms out=[$out] err=[$err]"
# Week-gate reuse: a failing _CMD helper reuses its last good value for up to 6 h, within the
# same week, from the same command and lane. The helper reads $tmp/hv (61 for a good run, absent
# for a failing one); each case has its own state folder; the clock is pinned by CLAUDE_USAGE_NOW_EPOCH.
gr_t=1800000000
gr_r=$((gr_t + 604800))
gr_cmd='cat "'"$tmp"'/hv" 2>/dev/null || exit 7'
gr_alt='cat "'"$tmp"'/hv" 2>/dev/null || exit 7 # other'
gr_iso() { printf '"%s"' "$(date -u -d "@$1" '+%Y-%m-%dT%H:%M:%S.000000+00:00')"; }
# gr_plan <case> <clock> <week reset epoch|null> <args...>: one plan run at 65% week, cache pinned to the clock
gr_plan() {
    local c=$1 t=$2 r=$3; shift 3
    if [ "$r" = null ]; then fixture 10 65 0 null; else fixture 10 65 0 "$(gr_iso "$r")"; fi
    touch -d "@$t" "$tmp/claude-statusline/usage.json"
    XDG_STATE_HOME="$tmp/gr-$c" CLAUDE_USAGE_NOW_EPOCH=$t run "$@"
}
gr_fail_note() { printf 'claude-usage: CLAUDE_USAGE_WEEK_RESERVE_CMD gave no usable reserve (exit 7); reusing its value from 12m ago (61)%s' "$1"; }
gr_fall75='claude-usage: CLAUDE_USAGE_WEEK_RESERVE_CMD gave no usable reserve (exit 7); plan week reserve falls back to week_reserve (75)'
# good run saves 61 under the plan's reset; the helper then fails 12 minutes later: 61 is reused
echo 61 > "$tmp/hv"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan a "$gr_t" "$gr_r" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && grep -q 'FAIL lane=anthropic meter=week .*week=65%>=61%' "$tmp/err" \
    && ok "plan reserve good run (61, reset ahead): --ok fails at week 65%" || bad "plan reserve good run: rc=$rc out=[$out] err=[$err]"
rm -f "$tmp/hv"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan a "$((gr_t + 720))" "$gr_r" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && grep -qxF "$(gr_fail_note '')" "$tmp/err" \
    && ok "plan reserve: helper gone 12 m later reuses 61 (still fails at 65%)" || bad "plan reserve reuse 12m: rc=$rc out=[$out] err=[$err]"
# the same, 6 h 1 min later: too old, falls back to the static 75 (passes at 65%)
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan a "$((gr_t + 21660))" "$gr_r" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && grep -qxF "$gr_fall75" "$tmp/err" && ! grep -q 'reusing' "$tmp/err" \
    && ok "plan reserve 6h1m later: falls back to 75 with today's note" || bad "plan reserve 6h1m: rc=$rc out=[$out] err=[$err]"
# the same, saved from a time after the clock (clock moved back): falls back
echo 61 > "$tmp/hv"
CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan b "$((gr_t + 600))" "$gr_r" --ok 90 >/dev/null 2>&1
rm -f "$tmp/hv"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan b "$gr_t" "$gr_r" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && grep -qxF "$gr_fall75" "$tmp/err" && ! grep -q 'reusing' "$tmp/err" \
    && ok "plan reserve: saved value from after the clock (clock moved back) falls back to 75" || bad "plan reserve clock back: rc=$rc out=[$out] err=[$err]"
# another command string that also exits 7 does not reuse the saved value
echo 61 > "$tmp/hv"
CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan c "$gr_t" "$gr_r" --ok 90 >/dev/null 2>&1
rm -f "$tmp/hv"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_alt" gr_plan c "$((gr_t + 720))" "$gr_r" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && grep -qxF "$gr_fall75" "$tmp/err" && ! grep -q 'reusing' "$tmp/err" \
    && ok "plan reserve: another command string that also exits 7 falls back to 75" || bad "plan reserve other command: rc=$rc out=[$out] err=[$err]"
# a weekly reset passed since the save (saved reset ahead of the save, the clock now past it): falls back
echo 61 > "$tmp/hv"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan d "$gr_t" "$((gr_t + 3600))" --ok 90 2>"$tmp/err"); rc=$?
rm -f "$tmp/hv"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan d "$((gr_t + 7200))" "$((gr_t + 608400))" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && grep -qxF "$gr_fall75" "$tmp/err" && ! grep -q 'reusing' "$tmp/err" \
    && ok "plan reserve: a weekly reset passed since the save falls back to 75" || bad "plan reserve reset passed: rc=$rc out=[$out] err=[$err]"
# the same with no reset in the current reading: the saved one has passed, so it falls back; while the
# saved one is still ahead, the value is reused
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan d "$((gr_t + 7200))" null --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && grep -qxF "$gr_fall75" "$tmp/err" && ! grep -q 'reusing' "$tmp/err" \
    && ok "plan reserve: the saved reset has passed and none is known now: falls back to 75" || bad "plan reserve reset passed, none now: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan d "$((gr_t + 720))" null --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && grep -qxF "$(gr_fail_note '')" "$tmp/err" \
    && ok "plan reserve: the saved reset is ahead and none is known now: 61 is reused" || bad "plan reserve reset ahead, none now: rc=$rc out=[$out] err=[$err]"
# the reset moved by a day while the saved one is still ahead: falls back
echo 61 > "$tmp/hv"
CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan e "$gr_t" "$gr_r" --ok 90 >/dev/null 2>&1
rm -f "$tmp/hv"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan e "$((gr_t + 720))" "$((gr_r + 86400))" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && grep -qxF "$gr_fall75" "$tmp/err" && ! grep -q 'reusing' "$tmp/err" \
    && ok "plan reserve: the weekly reset moved by a day falls back to 75" || bad "plan reserve reset moved: rc=$rc out=[$out] err=[$err]"
# no weekly reset in the good reading: nothing is saved, so the later failure falls back
echo 61 > "$tmp/hv"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan f "$gr_t" null --ok 90 2>"$tmp/err"); rc=$?
rm -f "$tmp/hv"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan f "$((gr_t + 720))" "$gr_r" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && grep -qxF "$gr_fall75" "$tmp/err" && ! grep -q 'reusing' "$tmp/err" \
    && ok "plan reserve: no reset in the good reading saves nothing; the later failure falls back" || bad "plan reserve no reset: rc=$rc out=[$out] err=[$err]"
# a damaged saved file falls back, with no other stderr line than the pass line
echo 61 > "$tmp/hv"
CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan g "$gr_t" "$gr_r" --ok 90 >/dev/null 2>&1
for gr_f in "$tmp/gr-g/claude-usage"/gate-*.last; do sed -i 's/^\(v1 [^ ]*\) .*/\1 x y z/' "$gr_f"; done
rm -f "$tmp/hv"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan g "$((gr_t + 720))" "$gr_r" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$(grep -c '' "$tmp/err")" = 2 ] && grep -qxF "$gr_fall75" "$tmp/err" && grep -q '^claude-usage: --ok pass ' "$tmp/err" \
    && ok "plan reserve: a damaged saved file falls back to 75 with no other stderr" || bad "plan reserve damaged file: rc=$rc out=[$out] err=[$err]"
# a state folder that cannot be written (its path is a file): the good run gives 61 and prints nothing extra
echo 61 > "$tmp/hv"
mkdir -p "$tmp/gr-h"; : > "$tmp/gr-h/claude-usage"
out=$(CLAUDE_USAGE_WEEK_RESERVE_CMD="$gr_cmd" gr_plan h "$gr_t" "$gr_r" --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [[ $out == *"wind-down 61%"* ]] && [ -z "$err" ] \
    && ok "plan reserve: an unwritable state folder gives 61 and prints nothing extra" || bad "plan reserve unwritable state: rc=$rc out=[$out] err=[$err]"
rm -f "$tmp/hv"
# z.ai reserve: good run saves 61, the failing run reuses it under the z.ai variable's name
route_zai
echo 61 > "$tmp/hv"
zai_stub api 10 65 0 "$gr_r"
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD="$gr_cmd" XDG_STATE_HOME="$tmp/gr-z" CLAUDE_USAGE_NOW_EPOCH=$gr_t run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
rm -f "$tmp/hv"
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD="$gr_cmd" XDG_STATE_HOME="$tmp/gr-z" CLAUDE_USAGE_NOW_EPOCH=$((gr_t + 720)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && grep -qxF 'claude-usage: CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD gave no usable reserve (exit 7); reusing its value from 12m ago (61)' "$tmp/err" \
    && ok "z.ai reserve: the failing run reuses 61 with the z.ai variable's name in the note" || bad "z.ai reserve reuse: rc=$rc out=[$out] err=[$err]"
route_anthropic
# week stop, --posture: good run saves 61, the failing run reuses it with the stop note
echo 61 > "$tmp/hv"
out=$(CLAUDE_USAGE_WEEK_STOP_CMD="$gr_cmd" gr_plan s "$gr_t" "$gr_r" --posture 2>"$tmp/err"); rc=$?
[[ $out == *"stop 61%"* ]] && ok "week stop good run: stop 61" || bad "week stop good run: rc=$rc out=[$out]"
rm -f "$tmp/hv"
out=$(CLAUDE_USAGE_WEEK_STOP_CMD="$gr_cmd" gr_plan s "$((gr_t + 720))" "$gr_r" --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [[ $out == *"stop 61%"* ]] && grep -qxF 'claude-usage: CLAUDE_USAGE_WEEK_STOP_CMD gave no usable stop (exit 7); reusing its value from 12m ago (61)' "$tmp/err" \
    && ok "week stop failing run reuses 61 with the stop note" || bad "week stop reuse: rc=$rc out=[$out] err=[$err]"
# the stop saved on the plan lane is not reused on the z.ai lane
echo 61 > "$tmp/hv"
CLAUDE_USAGE_WEEK_STOP_CMD="$gr_cmd" gr_plan zx "$gr_t" "$gr_r" --posture >/dev/null 2>&1
rm -f "$tmp/hv"
route_zai
zai_stub api 10 65 0 "$gr_r"
out=$(CLAUDE_USAGE_WEEK_STOP_CMD="$gr_cmd" XDG_STATE_HOME="$tmp/gr-zx" CLAUDE_USAGE_NOW_EPOCH=$((gr_t + 720)) run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [[ $out == *"stop 80%"* ]] && grep -qxF 'claude-usage: CLAUDE_USAGE_WEEK_STOP_CMD gave no usable stop (exit 7); week stop falls back to week_stop (80)' "$tmp/err" \
    && ok "week stop saved on the plan lane is not reused on the z.ai lane" || bad "week stop plan-to-zai: rc=$rc out=[$out] err=[$err]"
route_anthropic
# a helper named in the gates file: the reuse note ends with the gates-file suffix
echo 61 > "$tmp/hv"
gates_print "CLAUDE_USAGE_WEEK_RESERVE_CMD=$gr_cmd"
gr_plan gf "$gr_t" "$gr_r" --ok 90 >/dev/null 2>&1
rm -f "$tmp/hv"
out=$(gr_plan gf "$((gr_t + 720))" "$gr_r" --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && grep -qxF "$(gr_fail_note ' (from the gates file)')" "$tmp/err" \
    && ok "gates-file helper: the reuse note ends with ' (from the gates file)'" || bad "gates-file reuse note: rc=$rc out=[$out] err=[$err]"
gates_rm
# --wait follows the gates file (each inner --ok re-reads it): at week 85%, which fails the
# default 75, the file's reserve 95 lets --wait return at once; without the file it blocks.
fixture 10 85 0
gates_print 'CLAUDE_USAGE_WEEK_RESERVE=95'
out=$(timeout 25 env HOME="$tmp" XDG_CACHE_HOME="$tmp" CLAUDE_USAGE_MODEL=claude-opus-5-5 "$CU" --wait 2>/dev/null); rc=$?
[ $rc = 0 ] && grep -q "week 85%" <<< "$out" \
    && ok "gates file reserve 95: --wait at week 85% returns at once (rc 0)" || bad "gates --wait: rc=$rc out=[$out]"
gates_rm
sleep_arg=$(wait_reaches_sleep)
[ "$sleep_arg" = 120 ] && ok "no gates file (control): --wait at week 85% blocks: reaches the 120 s retry sleep" \
    || bad "gates --wait control: sleep arg [$sleep_arg] (empty = no retry sleep within 20 s)"

# z.ai lane: its own reserve resolver and week figure.
route_zai
zai_stub api 10 61
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE=98 run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "z.ai " 98 80 61%)" ] \
    && ok "--posture (z.ai): z.ai week posture with wind-down 98 and the z.ai week %" || bad "--posture z.ai: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='echo 97' run --posture 2>/dev/null)
[ "$out" = "$(posture_line "z.ai " 97 80 61%)" ] && ok "--posture (z.ai): ZAI_WEEK_RESERVE_CMD wins" || bad "--posture z.ai CMD: out=[$out]"
out=$(CLAUDE_USAGE_ZAI_WEEK_RESERVE_CMD='exit 3' run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$out" = "$(posture_line "z.ai " 75 80 61%)" ] && [ "$err" = "$(zwr_note 3 75 "")" ] \
    && ok "--posture (z.ai): failing ZAI_WEEK_RESERVE_CMD falls back to 75 with the gate's note on stderr" || bad "--posture z.ai CMD fail: rc=$rc out=[$out] err=[$err]"
out=$(CLAUDE_USAGE_EXTRA_OK=1 run --posture 2>/dev/null)
[ "$out" = "$(posture_line "z.ai " 75 80 61%)" ] && ok "--posture (z.ai): CLAUDE_USAGE_EXTRA_OK=1 adds no extra-pass clause" || bad "--posture z.ai extra ok: out=[$out]"
out=$(CLAUDE_USAGE_WEEK_STOP=abc run --posture 2>"$tmp/err"); err=$(cat "$tmp/err")
[ "$out" = "$(posture_line "z.ai " 75 80 61%)" ] && [ "$err" = "claude-usage: CLAUDE_USAGE_WEEK_STOP=abc ignored: not an integer 1-99; using the default 80" ] \
    && ok "--posture (z.ai): a bad CLAUDE_USAGE_WEEK_STOP notes on stderr, stop 80" || bad "--posture z.ai stop: out=[$out] err=[$err]"
zai_stub api 10 61.6
out=$(run --posture 2>/dev/null)
[ "$out" = "$(posture_line "z.ai " 75 80 62%)" ] && ok "--posture (z.ai): a fractional week % is rounded" || bad "--posture z.ai fractional: out=[$out]"
printf '#!/bin/sh\necho '\''{"source":"api","as_of":%s,"five_hour_pct":10,"week_pct":61}'\''\n' "$(( $(date +%s) - 1860 ))" > "$tmp/.local/bin/zai-usage"
out=$(run --posture 2>/dev/null)
[ "$out" = "$(posture_line "z.ai " 75 80 '? (cache 31m old)')" ] && ok "--posture (z.ai): a quota reading over --ok's 30m cutoff prints now ? with the age tag" || bad "--posture z.ai stale as_of: out=[$out]"
printf '#!/bin/sh\necho '\''{"source":"api","as_of":%s,"five_hour_pct":10,"week_pct":61}'\''\n' "$(( $(date +%s) - 600 ))" > "$tmp/.local/bin/zai-usage"
out=$(run --posture 2>/dev/null)
[ "$out" = "$(posture_line "z.ai " 75 80 '61% (cache 10m old)')" ] && ok "--posture (z.ai): a 10m-old quota reading still counts with the age tag" || bad "--posture z.ai 10m as_of: out=[$out]"
printf '#!/bin/sh\necho '\''{"source":"api","as_of":%s,"five_hour_pct":10,"week_pct":61}'\''\n' "$(( $(date +%s) - 30 ))" > "$tmp/.local/bin/zai-usage"
out=$(run --posture 2>/dev/null)
[ "$out" = "$(posture_line "z.ai " 75 80 61%)" ] && ok "--posture (z.ai): a 30s-old quota reading has no age tag" || bad "--posture z.ai 30s as_of: out=[$out]"
zai_stub fail 10 61
out=$(run --posture 2>/dev/null); rc=$?
[ $rc = 0 ] && [ "$out" = "$(posture_line "z.ai " 75 80 '?')" ] \
    && ok "--posture (z.ai, no live quota): now ?" || bad "--posture z.ai unavailable: rc=$rc out=[$out]"
# The gates file overlays the z.ai lane's gates too: its z.ai reserve key and the plan stop CMD.
zai_stub api 10 61
gates_print 'CLAUDE_USAGE_ZAI_WEEK_RESERVE=92' 'CLAUDE_USAGE_WEEK_STOP_CMD=echo 98'
out=$(run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "z.ai " 92 98 61%)" ] \
    && ok "--posture (z.ai): the gates file sets the z.ai reserve and the stop CMD" || bad "--posture z.ai gates: rc=$rc out=[$out] err=[$err]"
gates_rm

# --- pre-tap burn (z.ai --ok only): the CLAUDE_USAGE_PRE_TAP_BURN_LANE / _UNTIL pair ---
# While a live entry (both keys set, lane zai, host clock not past UNTIL — the gates file wins
# per key over the environment) is readable, the z.ai 5h leg waives and the pass line gains
# ' (pre-tap burn until <ISO UTC>'; the week-reserve leg NEVER waives; an expired or malformed
# entry (non-integer, over 12 digits, lane not zai, exactly one of the pair set) is treated as
# absent plus ONE stderr note per gate call; a live entry notes nothing; the plan branch and
# every other mode stay byte-identical.
pt_T=$(date +%s)
pt_iso() { date -u -d "@$1" '+%Y-%m-%dT%H:%MZ'; }
zai_stub api 95 10
# (1) live env entry: the 5h 95%>=80% fail waives into today's pass shape + the burn token.
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h 5h=95%<80% week=10%<75% source=api (pre-tap burn until $(pt_iso $((pt_T + 600))))" ] \
    && ok "pre-tap burn (1) live env entry: the 5h fail waives, pass line gains the burn token" \
    || bad "pre-tap (1) live waive: rc=$rc out=[$out] err=[$err]"
# (2) live entry, week leg binds: it never waives — today's exact FAIL, meter=week, no token.
zai_stub api 10 85
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=zai meter=week 5h=10%<80% week=85%>=75% source=api" ] \
    && ok "pre-tap burn (2) live entry: the week-reserve leg never waives (exact FAIL, meter=week)" \
    || bad "pre-tap (2) week binds: rc=$rc out=[$out] err=[$err]"
# (2b) live entry, both legs bind: the waived 5h leg is not the cause — meter=week, no token.
zai_stub api 95 85
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=zai meter=week 5h=95%>=80% week=85%>=75% source=api" ] \
    && ok "pre-tap burn (2b) live entry, both legs binding: the waived 5h leg is not named — meter=week" \
    || bad "pre-tap (2b) both bind: rc=$rc out=[$out] err=[$err]"
# (3) expired entry: fail-closed to today's 5h FAIL, plus one ignored note.
zai_stub api 95 10
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T - 600)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: pre-tap burn entry ignored (expired (until $((pt_T - 600))))
claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=10%<75% source=api" ] \
    && ok "pre-tap burn (3) expired entry: fail-closed (the 5h 95% gates) with the ignored note" \
    || bad "pre-tap (3) expired: rc=$rc out=[$out] err=[$err]"
# (3b) UNTIL=0 (the accepted lower bound) is always expired: same note shape, verdict unchanged.
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=0 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: pre-tap burn entry ignored (expired (until 0))
claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=10%<75% source=api" ] \
    && ok "pre-tap burn (3b) UNTIL=0: expired note, verdict unchanged" \
    || bad "pre-tap (3b) UNTIL 0: rc=$rc out=[$out] err=[$err]"
# (4) malformed: a non-integer and a 13-digit value both note 'not an integer' and never waive.
for pt_bad in soon 1234567890123; do
    out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$pt_bad run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
    [ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: pre-tap burn entry ignored (not an integer)
claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=10%<75% source=api" ] \
        && ok "pre-tap burn (4) malformed UNTIL ($pt_bad): 'not an integer' note, verdict unchanged" \
        || bad "pre-tap (4) $pt_bad: rc=$rc out=[$out] err=[$err]"
done
# Leading zeros: accepted and parsed base-10 (the 10# guard), the note echoes the raw value.
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=000000000099 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: pre-tap burn entry ignored (expired (until 000000000099))
claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=10%<75% source=api" ] \
    && ok "pre-tap burn leading-zero UNTIL: 12 digits with zeros accepted, raw value echoed in the note" \
    || bad "pre-tap leading zero: rc=$rc out=[$out] err=[$err]"
# (5) lane not zai: noted and ignored, whatever UNTIL says.
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=anthropic CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: pre-tap burn entry ignored (lane anthropic not supported)
claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=10%<75% source=api" ] \
    && ok "pre-tap burn (5) lane anthropic: 'not supported' note, verdict unchanged" \
    || bad "pre-tap (5) lane: rc=$rc out=[$out] err=[$err]"
# (5b) exactly one of the pair (env): 'missing partner key' note, verdict unchanged.
out=$(CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: pre-tap burn entry ignored (missing partner key)
claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=10%<75% source=api" ] \
    && ok "pre-tap burn (5b) env UNTIL alone: 'missing partner key' note, verdict unchanged" \
    || bad "pre-tap (5b) missing partner: rc=$rc out=[$out] err=[$err]"
# Set-but-empty is unset here (the week statics' own culture), as contract: a LANE set to the
# empty string beside a live UNTIL is exactly one of the pair — the missing-partner note.
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE='' CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: pre-tap burn entry ignored (missing partner key)
claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=10%<75% source=api" ] \
    && ok "pre-tap burn set-but-empty LANE: empty=unset, 'missing partner key' note, verdict unchanged" \
    || bad "pre-tap empty LANE: rc=$rc out=[$out] err=[$err]"
# Both keys set-but-empty: no entry at all — verdict byte-identical to no-entry, no note.
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE='' CLAUDE_USAGE_PRE_TAP_BURN_UNTIL='' run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=10%<75% source=api" ] \
    && ok "pre-tap burn both keys set-but-empty: no entry, byte-identical verdict, no note" \
    || bad "pre-tap both empty: rc=$rc out=[$out] err=[$err]"
# (6) gates-file source: a live entry in the file waives too, and the file beats the env per
# key (the env's expired UNTIL loses to the file's live one — pass, no note).
gates_print "CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai" "CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600))"
out=$(CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T - 600)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h 5h=95%<80% week=10%<75% source=api (pre-tap burn until $(pt_iso $((pt_T + 600))))" ] \
    && ok "pre-tap burn (6) file entry beats the env's expired one: live waive from the file, no note" \
    || bad "pre-tap (6) file beats env: rc=$rc out=[$out] err=[$err]"
# A file-sourced ignored note names the gates file: it ends with the same ' (from the gates
# file)' suffix the other gates-file fallback notes carry.
gates_print "CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai" "CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=soon"
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: pre-tap burn entry ignored (not an integer) (from the gates file)
claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=10%<75% source=api" ] \
    && ok "pre-tap burn: a file-sourced malformed entry's note ends ' (from the gates file)'" \
    || bad "pre-tap file note suffix: rc=$rc out=[$out] err=[$err]"
# Slot rule: a file setting only LANE drops the env's partner (they are one pair), which
# leaves exactly one of the pair set — one note naming the file, verdict unchanged.
gates_print "CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai"
out=$(CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: pre-tap burn entry ignored (missing partner key) (from the gates file)
claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=10%<75% source=api" ] \
    && ok "pre-tap burn slot rule: a file LANE-only drops the env UNTIL — 'missing partner key' note naming the file" \
    || bad "pre-tap slot rule: rc=$rc out=[$out] err=[$err]"
# Mirror: a file printing only UNTIL (a valid live value) drops the env's LANE — exactly one
# of the pair set, and the note's ' (from the gates file)' suffix resolves from UNTIL.
gates_print "CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600))"
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: pre-tap burn entry ignored (missing partner key) (from the gates file)
claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=95%>=80% week=10%<75% source=api" ] \
    && ok "pre-tap burn mirror slot rule: a file UNTIL-only drops the env LANE — note suffix resolves from UNTIL" \
    || bad "pre-tap mirror slot: rc=$rc out=[$out] err=[$err]"
gates_rm
# Live entry with 5h already under the cap: the pass line is today's bytes + the token.
zai_stub api 10 10
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h 5h=10%<80% week=10%<75% source=api (pre-tap burn until $(pt_iso $((pt_T + 600))))" ] \
    && ok "pre-tap burn live entry, 5h under the cap: today's pass bytes + the token" \
    || bad "pre-tap live low 5h: rc=$rc out=[$out] err=[$err]"
# A 12-digit UNTIL is accepted (the length bound): live into the far future. The token's
# rendering is host-dependent (some coreutils builds refuse far-future epochs), so the expected
# bytes are computed the same way the bin renders them: ISO, else the raw epoch.
pt_want_iso=$(date -u -d @999999999999 '+%Y-%m-%dT%H:%MZ' 2>/dev/null) || pt_want_iso=999999999999
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=999999999999 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h 5h=10%<80% week=10%<75% source=api (pre-tap burn until $pt_want_iso)" ] \
    && ok "pre-tap burn 12-digit UNTIL: accepted and live (token ISO, or the raw epoch when the host's date refuses it)" \
    || bad "pre-tap 12-digit: rc=$rc out=[$out] err=[$err]"
# A FAIL-OPEN pass never evaluates the 5h leg, so no waive fires there: the FAIL-OPEN line is
# byte-identical with a live entry (no token, no note).
zai_stub local 10 308
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=zai meter=zai-5h source=estimate FAIL-OPEN: z.ai quota API unavailable, local estimate never blocks; gate passes" ] \
    && ok "pre-tap burn live entry on the FAIL-OPEN path: byte-identical FAIL-OPEN line, no token" \
    || bad "pre-tap FAIL-OPEN inert: rc=$rc out=[$out] err=[$err]"
# Expired entry on the FAIL-OPEN path: the ignored note still prints at the gate head and the
# FAIL-OPEN line stays byte-identical, exit 0.
zai_stub local 10 308
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T - 600)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: pre-tap burn entry ignored (expired (until $((pt_T - 600))))
claude-usage: --ok pass lane=zai meter=zai-5h source=estimate FAIL-OPEN: z.ai quota API unavailable, local estimate never blocks; gate passes" ] \
    && ok "pre-tap burn expired entry on the FAIL-OPEN path: ignored note at the gate head, FAIL-OPEN line unchanged" \
    || bad "pre-tap FAIL-OPEN expired: rc=$rc out=[$out] err=[$err]"
# The pair is dead off the z.ai --ok branch: the z.ai --posture, the plan --ok and the plain
# line are byte-identical with a live entry set.
zai_stub api 10 61
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600)) run --posture 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$err" ] && [ "$out" = "$(posture_line "z.ai " 75 80 61%)" ] \
    && ok "pre-tap burn: z.ai --posture ignores the pair (line and stderr unchanged)" \
    || bad "pre-tap posture inert: rc=$rc out=[$out] err=[$err]"
route_anthropic
fixture 10 50 0
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600)) run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=50%<75% source=api" ] \
    && ok "pre-tap burn plan-inert: the plan --ok branch never reads the pair (byte-identical)" \
    || bad "pre-tap plan inert: rc=$rc out=[$out] err=[$err]"
route_zai
zai_stub api 10 10
out=$(CLAUDE_USAGE_PRE_TAP_BURN_LANE=zai CLAUDE_USAGE_PRE_TAP_BURN_UNTIL=$((pt_T + 600)) run 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
grep -q 'z.ai-routed' <<< "$out" && [ ! -s "$tmp/err" ] \
    && ok "pre-tap burn: the plain line ignores the pair" \
    || bad "pre-tap plain inert: rc=$rc out=[$out] err=[$err]"
route_anthropic
# Trust check: the gates file must be owned by the current user and not group- or world-writable
# (fail-closed: a file the check cannot inspect is refused too), or it is skipped with one note
# and the environment's gates apply (here the env is empty, so the default 75 fails --ok at week
# 85% — rc 1 proves the reserve stayed 75).
gates_print 'CLAUDE_USAGE_WEEK_RESERVE=95'
chmod g+w "$gates_path"
fixture 10 85 0
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] \
    && [ "$(grep -cF "claude-usage: gates file $gates_path is not owned by the current user, is group- or world-writable, or could not be checked; using the environment's gates" <<< "$err")" = 1 ] \
    && grep -qF 'week=85%>=75%' <<< "$err" \
    && ok "gates file group-writable: one trust note, the reserve stayed 75 (FAIL verdict at week 85%)" \
    || bad "gates g+w: rc=$rc out=[$out] err=[$err]"
# The o+w row runs on a file that is 755 + o+w only (not g+w too), so it fails if the -o+w arm goes.
chmod 755 "$gates_path"
chmod o+w "$gates_path"
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] \
    && [ "$(grep -cF "claude-usage: gates file $gates_path is not owned by the current user, is group- or world-writable, or could not be checked; using the environment's gates" <<< "$err")" = 1 ] \
    && grep -qF 'week=85%>=75%' <<< "$err" \
    && ok "gates file world-writable: one trust note, the reserve stayed 75 (FAIL verdict at week 85%)" \
    || bad "gates o+w: rc=$rc out=[$out] err=[$err]"
gates_rm
# Skipping preserves the environment: the skipped file's own static never applies. The file prints
# 80 so the three outcomes are distinct — the env's 95 passes at week 85% (a pass needs >= 86),
# while the file's 80 wrongly applied, or the default 75, would each fail: rc 0 plus the note pins
# that the ENV's 95 was the value applied.
gates_print 'CLAUDE_USAGE_WEEK_RESERVE=80'
chmod g+w "$gates_path"
fixture 10 85 0
out=$(CLAUDE_USAGE_WEEK_RESERVE=95 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] \
    && [ "$(grep -cF "claude-usage: gates file $gates_path is not owned by the current user, is group- or world-writable, or could not be checked; using the environment's gates" <<< "$err")" = 1 ] \
    && grep -qF 'week=85%<95%' <<< "$err" \
    && ok "gates file skipped: one trust note and the env's static 95 applies, not the file's own 80 (pass at week 85%)" \
    || bad "gates skip preserves env: rc=$rc out=[$out] err=[$err]"
gates_rm
# A symlink is judged by its target's mode, not the link's own (always 777): a 755 target passes.
printf '#!/bin/bash\necho CLAUDE_USAGE_WEEK_RESERVE=95\n' > "$tmp/gates-real"
chmod 755 "$tmp/gates-real"
ln -sf "$tmp/gates-real" "$gates_path"
fixture 10 50 0
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok pass lane=anthropic meter=5h 5h=10%<90% week=50%<95% source=api" ] \
    && ok "gates file symlink to a 755 target: judged by the target and honoured (95)" || bad "gates symlink pass: rc=$rc out=[$out] err=[$err]"
chmod 774 "$tmp/gates-real"
fixture 10 85 0
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] \
    && [ "$(grep -cF "claude-usage: gates file $gates_path is not owned by the current user, is group- or world-writable, or could not be checked; using the environment's gates" <<< "$err")" = 1 ] \
    && grep -qF 'week=85%>=75%' <<< "$err" \
    && ok "gates file symlink to a group-writable (774) target: judged by the target and refused" \
    || bad "gates symlink 774: rc=$rc out=[$out] err=[$err]"
gates_rm
rm -f "$tmp/gates-real"
# Inspection failure is refused too (the fail-closed arm): the file itself is clean here (755,
# owned), but a scoped find shim answers the bin's exact inspection signature (-L <gates path>)
# with exit 7 and no stdout, passing every other find through to the real one (its path captured
# before the PATH prefix and read from the shim's environment — an `exec find` inside the shim
# would recurse into itself; a hardcoded /usr/bin would not survive a host without it) — the env
# is empty, so rc 1 with the note and the FAIL verdict proves the reserve stayed at the default
# 75. The shim reads the path and its marker location from its own environment (a single-quoted
# heredoc, never interpolated source), and the marker file proves the matched branch actually
# ran: a shim that dies before matching (a stray quote in a fixture path, say) exits nonzero
# too, so without the marker the row would false-pass.
REAL_FIND=$(type -P find)
mkdir -p "$tmp/bin"
cat > "$tmp/bin/find" <<'SH'
#!/bin/bash
if [ "${1-}" = "-L" ] && [ "${2-}" = "$GATES_PROBE_EXPECTED" ]; then : > "$GATES_PROBE_MARKER"; exit 7; fi
exec "${REAL_FIND:?}" "$@"
SH
chmod 755 "$tmp/bin/find"
gates_print 'CLAUDE_USAGE_WEEK_RESERVE=95'
fixture 10 85 0
out=$(PATH="$tmp/bin:$PATH" REAL_FIND="$REAL_FIND" GATES_PROBE_EXPECTED="$gates_path" GATES_PROBE_MARKER="$tmp/bin/matched" run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] \
    && [ -f "$tmp/bin/matched" ] \
    && [ "$(grep -cF "claude-usage: gates file $gates_path is not owned by the current user, is group- or world-writable, or could not be checked; using the environment's gates" <<< "$err")" = 1 ] \
    && grep -qF 'week=85%>=75%' <<< "$err" \
    && ok "gates file whose inspection fails (find exit 7): refused by the fail-closed arm, the reserve stayed 75" \
    || bad "gates inspection failure: rc=$rc out=[$out] err=[$err]"
gates_rm
rm -f "$tmp/bin/find" "$tmp/bin/matched"
# A file-set _CMD that fails falls back to the DEFAULT (75), not the env's static (the slot rule
# dropped it): the env static is 95 here, so rc 1 proves it was dropped — kept, 95 would pass.
gates_print 'CLAUDE_USAGE_WEEK_RESERVE_CMD=exit 7'
fixture 10 85 0
out=$(CLAUDE_USAGE_WEEK_RESERVE=95 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] \
    && [ "$(grep -cF "claude-usage: CLAUDE_USAGE_WEEK_RESERVE_CMD gave no usable reserve (exit 7); plan week reserve falls back to week_reserve (75) (from the gates file)" <<< "$err")" = 1 ] \
    && grep -qF 'week=85%>=75%' <<< "$err" \
    && ok "gates file RESERVE_CMD exit 7: falls back to the default 75, not the env static 95 the slot rule dropped" \
    || bad "gates CMD exit 7: rc=$rc out=[$out] err=[$err]"
# Pairing row: the file prints BOTH the _CMD and its static — the failed CMD falls back to the
# file's own static 95 (the fallback note names it, not the default), and --ok passes at week 85%.
gates_print 'CLAUDE_USAGE_WEEK_RESERVE_CMD=exit 7' 'CLAUDE_USAGE_WEEK_RESERVE=95'
fixture 10 85 0
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] \
    && [ "$(grep -cF "claude-usage: CLAUDE_USAGE_WEEK_RESERVE_CMD gave no usable reserve (exit 7); plan week reserve falls back to week_reserve (95) (from the gates file)" <<< "$err")" = 1 ] \
    && grep -qF 'week=85%<95%' <<< "$err" \
    && ok "gates file pairing (CMD=exit 7 + static 95): the failed CMD falls back to the file's own static, --ok passes" \
    || bad "gates pairing: rc=$rc out=[$out] err=[$err]"
gates_rm
# The z.ai 5h cap (TASK-676): the gates file can set CLAUDE_USAGE_ZAI_FIVE_CAP, it wins per key
# over the environment, an unusable value notes once with the gates-file suffix, and a file-set
# cap never trips the slot-rule loop's unpaired tail.
route_zai
zai_stub api 79 10
gates_print 'CLAUDE_USAGE_ZAI_FIVE_CAP=70'
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=79%>=70% week=10%<75% source=api" ] \
    && ok "gates file CLAUDE_USAGE_ZAI_FIVE_CAP=70: --ok 90 fails at 79, meter=zai-5h" \
    || bad "gates cap 70: rc=$rc out=[$out] err=[$err]"
gates_rm
gates_print 'CLAUDE_USAGE_ZAI_FIVE_CAP=7x'
out=$(run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && [ -z "$out" ] \
    && [ "$(grep -cF "claude-usage: CLAUDE_USAGE_ZAI_FIVE_CAP=7x ignored: not a non-negative integer; using the default 80 (from the gates file)" <<< "$err")" = 1 ] \
    && grep -qF 'claude-usage: --ok pass lane=zai meter=zai-5h 5h=79%<80% week=10%<75% source=api' <<< "$err" \
    && ok "gates file CLAUDE_USAGE_ZAI_FIVE_CAP=7x: default 80 applies, the invalid-value note prints once with the gates-file suffix" \
    || bad "gates cap 7x: rc=$rc out=[$out] err=[$err]"
gates_rm
gates_print 'CLAUDE_USAGE_ZAI_FIVE_CAP=85'
out=$(CLAUDE_USAGE_ZAI_FIVE_CAP=70 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] && grep -qF 'claude-usage: --ok pass lane=zai meter=zai-5h 5h=79%<85% week=10%<75% source=api' <<< "$err" \
    && ok "gates file cap 85 over env cap 70: the file wins, --ok 90 passes at 79" \
    || bad "gates cap over env 70: rc=$rc out=[$out] err=[$err]"
gates_print 'CLAUDE_USAGE_ZAI_FIVE_CAP=70'
out=$(CLAUDE_USAGE_ZAI_FIVE_CAP=85 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 1 ] && grep -qF 'claude-usage: --ok FAIL lane=zai meter=zai-5h 5h=79%>=70% week=10%<75% source=api' <<< "$err" \
    && ok "gates file cap 70 over env cap 85: the file wins the other way, --ok 90 fails at 79" \
    || bad "gates cap over env 85: rc=$rc out=[$out] err=[$err]"
if grep -qF 'bad array subscript' "$tmp/err" || grep -qF 'not a valid identifier' "$tmp/err"; then
    bad "a file-set cap run printed bash subscript noise on stderr"
else
    ok "a file-set cap run prints no 'bad array subscript' and no 'not a valid identifier'"
fi
gates_rm
out=$(CLAUDE_USAGE_ZAI_FIVE_CAP=12345678901234567890 run --ok 90 2>"$tmp/err"); rc=$?; err=$(cat "$tmp/err")
[ $rc = 0 ] \
    && [ "$(grep -cF "claude-usage: CLAUDE_USAGE_ZAI_FIVE_CAP=12345678901234567890 ignored: not a non-negative integer; using the default 80" <<< "$err")" = 1 ] \
    && grep -qF '5h=79%<80%' <<< "$err" \
    && ok "a 20-digit CLAUDE_USAGE_ZAI_FIVE_CAP is ignored with the note (wrap guard), default 80 applies" \
    || bad "20-digit cap: rc=$rc out=[$out] err=[$err]"
route_anthropic

# --json as_of and source (plan cache): as_of is the cache's mtime, source is --ok's verdict on it.
# The cache is only touched, never refreshed: no credentials under this HOME, so refresh is a no-op.
fixture 10 50 0
now_j=$(date +%s)
E_in=$((now_j - 600)) # past the 120 s TTL, inside the 6 h gate max age
touch -d "@$E_in" "$tmp/claude-statusline/usage.json"
j=$(run --json)
jq -e --argjson e "$E_in" '.as_of == $e and .source == "api" and .weekly_pct == 50 and .lane == "anthropic" and .routed == 0 and .five_hour_pct == 10' <<< "$j" >/dev/null \
    && ok "--json as_of/source: cache past the TTL inside the gate max age -> as_of is its mtime, source api, plan keys unchanged" \
    || bad "--json as_of/source past TTL: $j"
E_old=$((now_j - 3600))
touch -d "@$E_old" "$tmp/claude-statusline/usage.json"
j=$(CLAUDE_USAGE_GATE_MAX_AGE=1800 run --json)
jq -e --argjson e "$E_old" '.as_of == $e and .source == "none" and .weekly_pct == 50' <<< "$j" >/dev/null \
    && ok "--json as_of/source: cache older than CLAUDE_USAGE_GATE_MAX_AGE -> as_of is its mtime, source none" \
    || bad "--json as_of/source past gate max age: $j"
printf '{"five_hour":{"utilization":10,"resets_at":"2099-01-01T00:00:00.000000+00:00"}}\n' > "$tmp/claude-statusline/usage.json"
j=$(run --json)
jq -e '.source == "none" and (.as_of | type) == "number"' <<< "$j" >/dev/null \
    && ok "--json as_of/source: fresh cache with no weekly figure -> source none" \
    || bad "--json source no weekly figure: $j"

# --- --session-start under SYG_STABLE_PROMPT: byte-stable SessionStart output (TASK-364) ---
# The curl stub from the refresh cases stands in for the network: a marker proves a fetch ran.
ss_line='claude-usage: live usage withheld at session start (SYG_STABLE_PROMPT=1); run claude-usage for the current line.'
route_anthropic
fixture 10 50 0
out_a=$(SYG_STABLE_PROMPT=1 run --session-start 2>"$tmp/err"); rc_a=$?; err_a=$(cat "$tmp/err")
# A different cache: other week %, other reset epochs, no scoped cap, a stale mtime.
jq -n '{five_hour: {utilization: 77, resets_at: "2031-03-04T05:06:07.000000+00:00"},
        seven_day: {utilization: 63, resets_at: "2031-03-09T10:11:12.000000+00:00"}, limits: []}' \
    > "$tmp/claude-statusline/usage.json"
touch -d "@$(($(date +%s) - 90))" "$tmp/claude-statusline/usage.json"
out_b=$(SYG_STABLE_PROMPT=1 run --session-start 2>"$tmp/err"); rc_b=$?; err_b=$(cat "$tmp/err")
if [ "$rc_a" = 0 ] && [ "$rc_b" = 0 ] && [ -z "$err_a$err_b" ] && [ "$out_a" = "$ss_line" ] \
    && cmp -s <(printf '%s\n' "$out_a") <(printf '%s\n' "$out_b"); then
    ok "--session-start + SYG_STABLE_PROMPT=1: byte-identical fixed line across different caches, rc 0"
else
    bad "--session-start stable (S1): rc=$rc_a/$rc_b out_a=[$out_a] out_b=[$out_b] err=[$err_a$err_b]"
fi

# S2: no cache, routed lane, a fetch would be possible: the fixed line, and neither a fetch,
# a cache file, nor a logged reading happens.
route_zai
rm -f "$tmp/claude-statusline/usage.json" "$curl_marker" "$log"
jq -n '{five_hour: {utilization: 18, resets_at: "2099-01-01T00:00:00.000000+00:00"}, seven_day: {utilization: 20, resets_at: "2099-01-07T00:00:00.000000+00:00"}}' > "$tmp/curl-body.json"
out=$(PATH="$tmp/curl-bin:$PATH" CURL_BODY="$tmp/curl-body.json" CURL_MARKER="$curl_marker" SYG_STABLE_PROMPT=1 run --session-start 2>"$tmp/err"); rc=$?
if [ "$rc" = 0 ] && [ "$out" = "$ss_line" ] && [ ! -e "$curl_marker" ] && [ ! -e "$tmp/claude-statusline/usage.json" ] && [ ! -e "$log" ]; then
    ok "--session-start + SYG_STABLE_PROMPT=1, no cache, routed lane: fixed line, no fetch, no cache file, no log"
else
    bad "--session-start stable no cache (S2): rc=$rc out=[$out] fetch=$([ -e "$curl_marker" ] && echo 1 || echo 0) cache=$([ -e "$tmp/claude-statusline/usage.json" ] && echo 1 || echo 0) log=$([ -e "$log" ] && echo 1 || echo 0)"
fi
route_anthropic

# S3: switch unset or not exactly 1: --session-start equals the bare mode (stdout and rc); the
# positive control is that two different fixtures give different bare lines.
fixture 10 50 0
bare_a=$(run 2>"$tmp/err")
fixture 40 61 20
bare_b=$(run 2>"$tmp/err")
[ "$bare_a" != "$bare_b" ] && [ -n "$bare_a" ] && [ -n "$bare_b" ] \
    && ok "--session-start control: the two fixtures give different bare lines" \
    || bad "--session-start control (S3): bare lines do not vary: [$bare_a] [$bare_b]"
for fx in "10 50 0" "40 61 20"; do
    # shellcheck disable=SC2086 # word-splitting the fixture args is the point
    fixture $fx
    bare_raw=$(run 2>/dev/null); bare_rc=$?
    bare=$(printf '%s\n' "$bare_raw" | normalize_spans)
    for sw in unset 0 true 2; do
        if [ "$sw" = unset ]; then
            got_raw=$(run --session-start 2>/dev/null); got_rc=$?
        else
            got_raw=$(SYG_STABLE_PROMPT=$sw run --session-start 2>/dev/null); got_rc=$?
        fi
        got=$(printf '%s\n' "$got_raw" | normalize_spans)
        if [ "$got" = "$bare" ] && [ "$got_rc" = "$bare_rc" ] && [ "$got_raw" != "$ss_line" ]; then
            ok "--session-start with SYG_STABLE_PROMPT=$sw (fixture $fx): equals bare mode"
        else
            bad "--session-start vs bare (S3, SYG_STABLE_PROMPT=$sw, fixture $fx): bare=[$bare_raw]/$bare_rc got=[$got_raw]/$got_rc"
        fi
    done
done

# S3b: --session-start takes no other arguments (switch on or off): rc 2, a stderr note, no stdout.
for sw in 1 unset; do
    if [ "$sw" = unset ]; then
        out=$(run --session-start --json 2>"$tmp/err"); rc=$?
    else
        out=$(SYG_STABLE_PROMPT=$sw run --session-start --json 2>"$tmp/err"); rc=$?
    fi
    if [ "$rc" = 2 ] && [ -z "$out" ] && grep -qF -- '--session-start takes no other arguments' "$tmp/err"; then
        ok "--session-start --json (SYG_STABLE_PROMPT=$sw): refused with rc 2"
    else
        bad "--session-start extra args (S3b, SYG_STABLE_PROMPT=$sw): rc=$rc out=[$out] err=[$(cat "$tmp/err")]"
    fi
done

# S4: every other mode ignores the switch; bare mode still prints the live line.
fixture 10 50 0
out=$(SYG_STABLE_PROMPT=1 run 2>/dev/null); rc=$?
[ "$rc" = 0 ] && [ "$(printf '%s\n' "$out" | normalize_spans)" = "$(printf '%s\n' "$bare_a" | normalize_spans)" ] && [ "$out" != "$ss_line" ] \
    && ok "bare mode with SYG_STABLE_PROMPT=1 still prints the live line" \
    || bad "bare mode ignores the switch (S4): rc=$rc out=[$out] want=[$bare_a]"
SYG_STABLE_PROMPT=1 run --ok 90 2>/dev/null; rc=$?
j=$(SYG_STABLE_PROMPT=1 run --json 2>/dev/null)
[ "$rc" = 0 ] && jq -e '.weekly_pct == 50' <<< "$j" >/dev/null \
    && ok "--ok and --json with SYG_STABLE_PROMPT=1 still read the live cache" \
    || bad "--ok/--json ignore the switch (S4): rc=$rc json=[$j]"

exit $fail
