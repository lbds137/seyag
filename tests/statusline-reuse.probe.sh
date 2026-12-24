#!/bin/bash
# Reuse check of plugins/seyag/bin/statusline (TASK-546 part A): an unchanged
# redraw prints the line the last full render saved for this session, after one
# process start (the stat over the saved input paths). Hermetic: env -i with a
# fixture HOME, cache and repo; stand-ins on PATH log every external start and exec
# the real tool, except curl, which is canned (no network). Every key row is a
# triple: full, then unchanged (reused), then the change (full); each row has its
# own session id so its first render is a miss.
# Usage: tests/statusline-reuse.probe.sh   (STATUSLINE_BIN overrides the script)

set -uo pipefail
export TZ=UTC LC_ALL=C
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SL="${STATUSLINE_BIN:-$REPO/plugins/seyag/bin/statusline}"
[ -f "$SL" ] || { echo "statusline-reuse.probe: no statusline at $SL"; exit 2; }
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }
# The starts one full plan-lane redraw logs (measured): readlink, jq twice, stat, git, mv.
FULL_MAX=6
# A saved line whose key still matches but whose files changed: the reuse check's own stat
# comes on top. A changed key misses before that stat, so it stays at FULL_MAX.
MISS_MAX=7
# The subshells of that redraw (measured): one per command substitution that starts
# readlink, jq (twice), stat and git. The mv is a plain child.
SUB_MAX=5

h=$(mktemp -d)
trap 'rm -rf "$h"' EXIT
CACHE="$h/home/cache/claude-statusline"
USAGE="$CACHE/usage.json"
mkdir -p "$h/home/.claude/plugins" "$CACHE" "$h/home/cfg/seyag" "$h/manifest" "$h/credit" \
    "$h/run" "$h/stand" "$h/work"
STARTS="$h/starts.log"
: > "$STARTS"
cp -R "$(cd "$(dirname "$SL")/.." && pwd)" "$h/tree"

# Stand-ins: each external the script can start logs its name, then execs the real one.
STAND="$h/stand"
for n in awk cat date dirname find git grep head jq ls mkdir mv readlink rm sed setsid sort stat tail touch tr; do
    real=$(command -v "$n" 2>/dev/null) || continue
    printf '#!/bin/bash\necho %s >> "$SYG_PROBE_STARTS"\nexec %q "$@"\n' "$n" "$real" > "$STAND/$n"
    chmod +x "$STAND/$n"
done
# git stand-in: logs its start like the others; with SYG_PROBE_GIT_FAIL=WORD set, a call
# carrying that word fails (a git that cannot read its status).
real_git=$(command -v git)
printf '#!/bin/bash\necho git >> "$SYG_PROBE_STARTS"\nfor a in "$@"; do\n    if [ -n "${SYG_PROBE_GIT_FAIL:-}" ] && [ "$a" = "$SYG_PROBE_GIT_FAIL" ]; then exit 1; fi\ndone\nexec %q "$@"\n' "$real_git" > "$STAND/git"
chmod +x "$STAND/git"
cat > "$STAND/curl" <<'CURL'
#!/bin/bash
echo curl >> "$SYG_PROBE_STARTS"
out=""
while [ $# -gt 0 ]; do
    if [ "$1" = -o ]; then out=$2; shift; fi
    shift
done
[ -n "$out" ] && printf '{"limits":[]}\n' > "$out"
exit 0
CURL
chmod +x "$STAND/curl"
# z.ai override stub: answers --json and --line without a network.
cat > "$h/zai-stub" <<'ZAI'
#!/bin/bash
echo zai-stub >> "$SYG_PROBE_STARTS"
echo '{"five_hour_pct":10,"week_pct":20,"five_hour_reset_at":0,"week_reset_at":0}'
ZAI
chmod +x "$h/zai-stub"

# Fixture state: a fresh usage cache (its refresh is far in the future), settings,
# registry, manifest, ledger, a git repo for the render's branch.
future() { echo $(( $(date +%s) + 3600 )); }
usage_future() { printf '{"limits":[]}\n' > "$USAGE" && touch -d "@$(future)" "$USAGE"; }
printf '{"modelSettings":{}}\n' > "$h/home/.claude/settings.json"
printf '{"plugins":{}}\n' > "$h/home/.claude/plugins/installed_plugins.json"
printf '{"version":"2.1.0"}\n' > "$h/manifest/plugin.json"
printf '{}\n' > "$h/credit/ledger.jsonl"
usage_future
git init -q -b main "$h/work"
git -C "$h/work" -c user.name=probe -c user.email=probe@example.test commit -q --allow-empty -m init

# run NAME PAYLOAD [VAR=value ...]: one render from the fixture. Output, stderr, rc and
# the starts land in $h/run/NAME.{out,err,rc,starts}; RUN_SL picks another script,
# RUN_DIR another working directory (default $h/work), RUN_TRACE a file that gets a bash -x
# trace whose lines start with +@<process id>@.
RUN_SL=""
run() {
    local name=$1 payload=$2
    shift 2
    local -a cmd=("${RUN_SL:-$SL}")
    [ -z "${RUN_TRACE:-}" ] || cmd=(env PS4='+@$BASHPID@ ' BASH_XTRACEFD=9 bash -x "${cmd[@]}")
    local -a envs=(PATH="$STAND:/usr/bin:/bin" HOME="$h/home" XDG_CACHE_HOME="$h/home/cache"
        XDG_CONFIG_HOME="$h/home/cfg" TZ=UTC LC_ALL=C SYG_PROBE_STARTS="$STARTS"
        CLAUDE_PLUGIN_REGISTRY="$h/home/.claude/plugins/installed_plugins.json"
        SYG_PLUGIN_MANIFEST="$h/manifest/plugin.json" CLAUDE_VERSIONS_DIR="$h/versions"
        SYG_STATUSLINE_WEEK_SOURCE=stdin)
    [ "${PROBE_LOAD_CONFIG:-}" = 1 ] || envs+=(SYG_CONFIG=0)
    : > "$STARTS"
    ( cd "${RUN_DIR:-$h/work}" && printf '%s\n' "$payload" | env -i "${envs[@]}" "$@" "${cmd[@]}" ) \
        > "$h/run/$name.out" 2> "$h/run/$name.err" 9> "${RUN_TRACE:-/dev/null}"
    echo $? > "$h/run/$name.rc"
    cp "$STARTS" "$h/run/$name.starts"
}
nstarts() { awk 'END { print NR + 0 }' "$h/run/$1.starts"; }
# full: more than the one stat; reused: exactly one start, the stat, rc 0, quiet stderr,
# output byte-identical to the render it reuses.
full_ok() { [ "$(nstarts "$1")" -gt 1 ]; }
reused_ok() {
    [ "$(nstarts "$1")" -eq 1 ] && [ "$(cat "$h/run/$1.starts")" = stat ] \
        && [ "$(cat "$h/run/$1.rc")" = 0 ] && [ ! -s "$h/run/$1.err" ] \
        && cmp -s "$h/run/$1.out" "$h/run/$2.out"
}
# payload SID FIVE_HOUR_PCT WEEK_PCT MODEL EFFORT DURATION_MS: the statusline stdin.
payload() {
    printf '{"session_id":"%s","cwd":"%s","version":"2.1.0","model":{"display_name":"%s","id":"claude-opus-5-5"},"effort":{"level":"%s"},"context_window":{"used_percentage":20,"current_usage":{"input_tokens":1000}},"cost":{"total_cost_usd":1.5,"total_duration_ms":%s,"total_lines_added":3,"total_lines_removed":1},"rate_limits":{"five_hour":{"used_percentage":%s,"resets_at":1790790548},"seven_day":{"used_percentage":%s,"resets_at":1791093600}}}\n' \
        "$1" "$h/work" "$4" "$5" "$6" "$2" "$3"
}
# rewrite_field FILE INDEX VALUE: the saved file with one NUL-separated field replaced.
rewrite_field() {
    local -a f
    mapfile -d '' -t f < "$1" || return 1
    f[$2]=$3
    printf '%s\0' "${f[@]}" > "$1.new" && mv -f "$1.new" "$1"
}
# triple ROW BASE_PAYLOAD CHANGED_PAYLOAD [MUTATE_FN]: full, unchanged (reused,
# byte-identical), then the change (full). TB and TC hold the base and changed env.
triple() {
    local r=$1
    run "$r.base" "$2" "${TB[@]}"
    run "$r.same" "$2" "${TB[@]}"
    if full_ok "$r.base" && reused_ok "$r.same" "$r.base"; then
        ok "$r: unchanged redraw reuses the saved line (one start: stat)"
    else
        bad "$r: unchanged redraw not reused (starts: $(tr '\n' ' ' < "$h/run/$r.same.starts"))"
    fi
    [ -n "${4:-}" ] && "$4"
    run "$r.change" "$3" "${TC[@]}"
    if full_ok "$r.change"; then
        ok "$r: changed input redraws in full"
    else
        bad "$r: changed input still reused"
    fi
}
TB=(); TC=()

# Warm-up: creates the writer-sweep marker, so later renders do not sweep.
run warm "$(payload sess-warm 40 56 Opus high 125000)"

# ---- Key rows: triples. ------------------------------------------------------
mut_usage() { printf '{"limits":[],"note":"changed"}\n' > "$USAGE"; touch -d "@$(future)" "$USAGE"; }
mut_settings() { printf '{"modelSettings":{"x":{"effortLevel":"low"}}}\n' > "$h/home/.claude/settings.json"; }
mut_registry() { printf '{"plugins":{"other@x":[]}}\n' > "$h/home/.claude/plugins/installed_plugins.json"; }
mut_manifest() { printf '{"version":"2.2.0","name":"changed"}\n' > "$h/manifest/plugin.json"; }
mut_ledger() { printf '{"a":1}\n' > "$h/credit/ledger.jsonl"; }
mut_config() { printf 'syg_statusline_critical_mark = 0\n' > "$h/home/cfg/seyag/config.toml"; }
mut_head() { git -C "$h/work" checkout -q -b "feat-$RANDOM"; }
mut_script() { printf '# changed\n' >> "$h/tree/bin/statusline"; }
mut_missing() { printf '{}\n' > "$CACHE/or-credits.json"; }
mut_older() { # usage.json replaced by a rename of a file with an older mtime (as another session does)
    printf '{"limits":[],"older":1}\n' > "$USAGE.older" \
        && touch -d "@$(( $(future) - 1800 ))" "$USAGE.older" && mv -f "$USAGE.older" "$USAGE"
}

P=$(payload sess-five 40 56 Opus high 125000)
triple five "$P" "$(payload sess-five 85 56 Opus high 125000)"
grep -qF '85%!' "$h/run/five.change.out" && ok "five: 40 to 85 shows the new figure with its ! mark" \
    || bad "five: 85%! not in the changed line"

triple week "$(payload sess-week 40 79 Opus high 125000)" "$(payload sess-week 40 80 Opus high 125000)"
grep -qF '80%!' "$h/run/week.change.out" && ok "week: 79 to 80 shows the new figure with its ! mark" \
    || bad "week: 80%! not in the changed line"

triple seven "$(payload sess-seven 40 56 Opus high 125000)" "$(payload sess-seven 40 57 Opus high 125000)"
triple model "$(payload sess-model 40 56 Opus high 125000)" "$(payload sess-model 40 56 Haiku high 125000)"
triple effort "$(payload sess-effort 40 56 Opus high 125000)" "$(payload sess-effort 40 56 Opus low 125000)"

TB=(COLUMNS=120); TC=(COLUMNS=100)
triple columns "$(payload sess-cols 40 56 Opus high 125000)" "$(payload sess-cols 40 56 Opus high 125000)"
TB=(); TC=(SYG_STATUSLINE_CRITICAL_MARK=0)
triple setting "$(payload sess-setting 85 56 Opus high 125000)" "$(payload sess-setting 85 56 Opus high 125000)"
grep -qF '85%!' "$h/run/setting.change.out" \
    && bad "setting: the critical mark survived SYG_STATUSLINE_CRITICAL_MARK=0" \
    || ok "setting: SYG_STATUSLINE_CRITICAL_MARK=0 drops the ! mark"

TB=(); TC=()
triple usage "$(payload sess-usage 40 56 Opus high 125000)" "$(payload sess-usage 40 56 Opus high 125000)" mut_usage
triple settings "$(payload sess-settings 40 56 Opus high 125000)" "$(payload sess-settings 40 56 Opus high 125000)" mut_settings
triple registry "$(payload sess-registry 40 56 Opus high 125000)" "$(payload sess-registry 40 56 Opus high 125000)" mut_registry
triple manifest "$(payload sess-manifest 40 56 Opus high 125000)" "$(payload sess-manifest 40 56 Opus high 125000)" mut_manifest
TB=(SYG_CREDIT_LEDGER="$h/credit/ledger.jsonl"); TC=(SYG_CREDIT_LEDGER="$h/credit/ledger.jsonl")
triple ledger "$(payload sess-ledger 40 56 Opus high 125000)" "$(payload sess-ledger 40 56 Opus high 125000)" mut_ledger
TB=(); TC=()
printf 'syg_statusline_critical_mark = 1\n' > "$h/home/cfg/seyag/config.toml"
PROBE_LOAD_CONFIG=1 triple config "$(payload sess-config 85 56 Opus high 125000)" "$(payload sess-config 85 56 Opus high 125000)" mut_config
triple head "$(payload sess-head 40 56 Opus high 125000)" "$(payload sess-head 40 56 Opus high 125000)" mut_head
RUN_SL="$h/tree/bin/statusline"
triple script "$(payload sess-script 40 56 Opus high 125000)" "$(payload sess-script 40 56 Opus high 125000)" mut_script
RUN_SL=""
# ---- Model-name table (SYG_STATUSLINE_MODEL_NAMES): an edit to the table redraws, and a full
# render starts the same processes with the table set as without it.
mkdir -p "$h/names"
printf '%s\n' '{"claude-opus-5-5":"Dawn"}' > "$h/names/model-names.json"
mut_names() { printf '{"claude-opus-5-5":"Changed"}\n' > "$h/names/model-names.json"; }
TB=(SYG_STATUSLINE_MODEL_NAMES="$h/names/model-names.json"); TC=(SYG_STATUSLINE_MODEL_NAMES="$h/names/model-names.json")
triple names "$(payload sess-names 40 56 Opus high 125000)" "$(payload sess-names 40 56 Opus high 125000)" mut_names
names_txt=$(sed 's/\x1b\[[0-9;]*m//g' "$h/run/names.change.out")
grep -qF 'Changed' <<< "$names_txt" && ok "names: an edit to the table shows in the redraw" \
    || bad "names: the edited table is not in the changed line"
TB=(); TC=()
run names-off "$(payload sess-names-off 40 56 Opus high 125000)"
run names-on "$(payload sess-names-on 40 56 Opus high 125000)" SYG_STATUSLINE_MODEL_NAMES="$h/names/model-names.json"
if full_ok names-off && full_ok names-on && cmp -s "$h/run/names-off.starts" "$h/run/names-on.starts"; then
    ok "names: a full render with the table set starts the same processes as without it"
else
    bad "names: starts differ (off: $(tr '\n' ' ' < "$h/run/names-off.starts"); on: $(tr '\n' ' ' < "$h/run/names-on.starts"))"
fi

# The lane lib (TASK-547): a change to it redraws (C1). A copy with no lib, or one cut in the
# middle of a function, shows the vendor lanes as their label alone (C2).
mut_lib() { printf '# changed\n' >> "$h/tree/lib/statusline_lanes.sh"; }
RUN_SL="$h/tree/bin/statusline"
triple lib "$(payload sess-lib 40 56 Opus high 125000)" "$(payload sess-lib 40 56 Opus high 125000)" mut_lib
RUN_SL=""
REPO_PLUGIN="$(cd "$(dirname "$SL")/.." && pwd)"
cp -R "$REPO_PLUGIN" "$h/nolib"
rm -f "$h/nolib/lib/statusline_lanes.sh"
cp -R "$REPO_PLUGIN" "$h/cut"
head -c 3000 "$REPO_PLUGIN/lib/statusline_lanes.sh" > "$h/cut/lib/statusline_lanes.sh"
# lib_row NAME SESSION LABEL [VAR=value ...]: one render; rc 0, empty stderr, the lane's label and CC:.
lib_row() {
    local name=$1 sess=$2 label=$3
    shift 3
    run "$name" "$(payload "$sess" 40 56 Opus high 125000)" "$@"
    if [ "$(cat "$h/run/$name.rc")" = 0 ] && [ ! -s "$h/run/$name.err" ] \
        && grep -qF -- "$label" "$h/run/$name.out" && grep -qF 'CC:' "$h/run/$name.out" \
        && ! grep -qF -e '5h:' -e 'est' "$h/run/$name.out"; then
        ok "$name: lib missing or cut, the lane shows its label alone (rc 0, stderr empty)"
    else
        bad "$name: rc $(cat "$h/run/$name.rc"), stderr '$(tr '\n' ' ' < "$h/run/$name.err")', label '$label' or CC: missing, or more than the label shown"
    fi
}
RUN_SL="$h/nolib/bin/statusline"
lib_row nolib.plan sess-nolib-plan "claude.ai"
lib_row nolib.zai sess-nolib-zai "z.ai" ANTHROPIC_BASE_URL=https://api.z.ai/api/anthropic
lib_row nolib.or sess-nolib-or "openrouter.ai" ANTHROPIC_BASE_URL=https://openrouter.ai/api
lib_row nolib.api sess-nolib-api "platform.claude.com" ANTHROPIC_API_KEY=sk-INVENTED-api
cp "$REPO_PLUGIN/lib/statusline_lanes.sh" "$h/nolib/lib/statusline_lanes.sh"
run nolib.back "$(payload sess-nolib-plan 40 56 Opus high 125000)"
full_ok nolib.back && grep -qF '5h:' "$h/run/nolib.back.out" \
    && ok "nolib: lib put back, the next plan render is full and shows 5h:" \
    || bad "nolib: after the lib came back the plan render was not full with 5h:"
RUN_SL="$h/cut/bin/statusline"
lib_row cut.plan sess-cut-plan "claude.ai"
RUN_SL=""
triple missing "$(payload sess-missing 40 56 Opus high 125000)" "$(payload sess-missing 40 56 Opus high 125000)" mut_missing
triple older "$(payload sess-older 40 56 Opus high 125000)" "$(payload sess-older 40 56 Opus high 125000)" mut_older
usage_future

# Admin key: set, then its value changed. The value is never in the key, so both stay reused.
PA=$(payload sess-admin 40 56 Opus high 125000)
TB=(ANTHROPIC_ADMIN_API_KEY=sk-admin-INVENTED-v1); TC=(ANTHROPIC_ADMIN_API_KEY=sk-admin-INVENTED-v2)
run admin.base "$PA" "${TB[@]}"
run admin.same "$PA" "${TB[@]}"
reused_ok admin.same admin.base && ok "admin: key set, unchanged redraw reuses" || bad "admin: unchanged redraw not reused"
run admin.value "$PA" "${TC[@]}"
reused_ok admin.value admin.base && ok "admin: value changed, redraw still reuses" \
    || bad "admin: a changed admin key value re-rendered (or leaked into the key)"
TB=(); TC=()

# ---- Duration: whole minutes only. ------------------------------------------
PD=$(payload sess-dur 40 56 Opus high 125000)
run dur.base "$PD"
run dur.130 "$(payload sess-dur 40 56 Opus high 130000)"
reused_ok dur.130 dur.base && ok "duration: 125000 to 130000 reused byte-identical" \
    || bad "duration: 130000 not reused (starts: $(tr '\n' ' ' < "$h/run/dur.130.starts"))"
run dur.185 "$(payload sess-dur 40 56 Opus high 185000)"
full_ok dur.185 && grep -qF '3m' "$h/run/dur.185.out" && ok "duration: 125000 to 185000 is full and shows 3m" \
    || bad "duration: 185000 not full or no 3m"

# ---- Expiry. -------------------------------------------------------------------
PE=$(payload sess-exp 40 56 Opus high 125000)
run exp.base "$PE"
EF="$CACHE/line-sess-exp"
now=$(date +%s)
if [ ! -f "$EF" ]; then
    bad "expiry: no saved line to test (the base render saved none)"
else
    rewrite_field "$EF" 2 "$(( now - 1 ))" && run exp.past "$PE"
    full_ok exp.past && ok "expiry: a saved line past its valid-until is full" \
        || bad "expiry: a saved line past valid-until was reused"
    rewrite_field "$EF" 1 "$(( now + 3600 ))" && run exp.future "$PE"
    full_ok exp.future && ok "expiry: a line made in the future is full" \
        || bad "expiry: a line made in the future was reused"
fi

# usage.json aged so its refresh is due in under the maximum age: valid-until is that due time.
PU=$(payload sess-due 40 56 Opus high 125000)
now=$(date +%s)
touch -d "@$(( now - 70 ))" "$USAGE" # due in 50 s: under the 60 s maximum, with room on a loaded machine
run due.base "$PU"
due_mt=$(stat -c %Y "$USAGE")
due_valid=""
if [ -f "$CACHE/line-sess-due" ]; then
    mapfile -d '' -t f < "$CACHE/line-sess-due"
    due_valid=${f[2]:-}
fi
[ "$due_valid" = "$(( due_mt + 120 ))" ] && ok "expiry: valid-until equals usage.json refresh due time" \
    || bad "expiry: valid-until '$due_valid' is not usage mtime+120 ($(( due_mt + 120 )))"
# Past the due time the redraw starts the fetch (canned curl), and the fetch lands by mv.
touch -d "@$(( now - 200 ))" "$USAGE"
printf '{"claudeAiOauth":{"accessToken":"INVENTED-token"}}\n' > "$h/home/.claude/.credentials.json"
run due.fetch "$PU"
waited=0
while ! grep -qx mv "$STARTS" && [ "$waited" -lt 100 ]; do sleep 0.1; waited=$(( waited + 1 )); done
grep -qx curl "$STARTS" && ok "expiry: past the refresh due time the redraw starts the fetch" \
    || bad "expiry: no curl start after the refresh was due"
rm -f "$h/home/.claude/.credentials.json"
usage_future

# ---- Never saved. --------------------------------------------------------------
run nosave.broken '{"session_id":"sess-broken",'
run nosave.max0 "$(payload sess-max0 40 56 Opus high 125000)" SYG_STATUSLINE_REUSE_MAX_AGE=0
run nosave.zai "$(payload sess-zai 40 56 Opus high 125000)" \
    ANTHROPIC_BASE_URL=https://api.z.ai/api/anthropic SYG_STATUSLINE_ZAI_USAGE="$h/zai-stub"
[ ! -e "$CACHE/line-sess-broken" ] && [ ! -e "$CACHE/line-sess-max0" ] && [ ! -e "$CACHE/line-sess-zai" ] \
    && ok "never saved: broken JSON, REUSE_MAX_AGE=0 and the z.ai override write no line" \
    || bad "never saved: a line file was written"
touch "$h/stamp"
run nosave.slash "$(payload 'a/b' 40 56 Opus high 125000)"
run nosave.dots "$(payload '../x' 40 56 Opus high 125000)"
# Only session-keyed files count: the plan lane's own usage cache is written by any render.
[ -z "$(find "$h/home" -newer "$h/stamp" -type f \( -path '*claude-statusline*ctx-*' -o -path '*claude-statusline*line-*' \) -print)" ] \
    && ok "session_id with / or .. creates no ctx or line file under the fixture HOME" \
    || bad "session_id with / or .. created: $(find "$h/home" -newer "$h/stamp" -type f \( -path '*claude-statusline*ctx-*' -o -path '*claude-statusline*line-*' \) -print | tr '\n' ' ')"

# ---- Damaged saved files: full, rc 0, empty stderr, same output. ----------------
PD2=$(payload sess-dam 40 56 Opus high 125000)
run dam.base "$PD2"
DF="$CACHE/line-sess-dam"
[ -f "$DF" ] && ok "damaged: the base render saved its line" || bad "damaged: the base render saved no line"
[ "$(stat -c %a "$DF" 2>/dev/null)" = 600 ] && ok "saved line is mode 600" \
    || bad "saved line mode is $(stat -c %a "$DF" 2>/dev/null), not 600"
head -c 37 "$DF" > "$DF.t" && mv -f "$DF.t" "$DF"
run dam.trunc "$PD2"
full_ok dam.trunc && [ "$(cat "$h/run/dam.trunc.rc")" = 0 ] && [ ! -s "$h/run/dam.trunc.err" ] \
    && cmp -s "$h/run/dam.trunc.out" "$h/run/dam.base.out" \
    && ok "damaged: truncated saved line is a full render, rc 0, empty stderr" \
    || bad "damaged: truncated saved line not a clean full render"
head -c 300 /dev/urandom > "$DF"
run dam.garbage "$PD2"
full_ok dam.garbage && [ "$(cat "$h/run/dam.garbage.rc")" = 0 ] && [ ! -s "$h/run/dam.garbage.err" ] \
    && cmp -s "$h/run/dam.garbage.out" "$h/run/dam.base.out" \
    && ok "damaged: garbage saved line is a full render, rc 0, empty stderr" \
    || bad "damaged: garbage saved line not a clean full render"

# ---- Secrets: the admin key and the base-URL password never reach the cache. ----
run sec.base "$(payload sess-sec 40 56 Opus high 125000)" \
    ANTHROPIC_ADMIN_API_KEY=sk-admin-INVENTED-s1 \
    ANTHROPIC_BASE_URL='https://probe-user:PwINVENTED9@proxy.example.test/v1?key=QINVENTED9'
[ -f "$CACHE/line-sess-sec" ] && ok "secrets: the line was saved (so the check below is not vacuous)" \
    || bad "secrets: no line saved, so the secret check would prove nothing"
[ -z "$(grep -rl INVENTED "$h/home/cache" 2>/dev/null)" ] && ok "secrets: no secret value in the cache directory" \
    || bad "secrets: a secret value reached the cache directory"

# ---- Config file: a reuse window of 0 there turns reuse off (round 2, fix A1). ----
printf 'syg_statusline_reuse_max_age = 0\n' > "$h/home/cfg/seyag/config.toml"
PA0=$(payload sess-cfg0 40 56 Opus high 125000)
PROBE_LOAD_CONFIG=1 run cfg0.base "$PA0"
PROBE_LOAD_CONFIG=1 run cfg0.same "$PA0"
[ ! -e "$CACHE/line-sess-cfg0" ] && ok "config max-age 0: no line is saved" \
    || bad "config max-age 0: a line was saved (the config file's 0 was ignored)"
full_ok cfg0.same && ok "config max-age 0: the second render is full" \
    || bad "config max-age 0: the second render was reused"
printf 'syg_statusline_critical_mark = 1\n' > "$h/home/cfg/seyag/config.toml"

# ---- Project config: read from the payload cwd, so the snapshot must watch it (A2).
mkdir -p "$h/elsewhere" "$h/work/.claude"
mut_pcfg() { printf 'syg_statusline_critical_mark = 0\n' > "$h/work/.claude/seyag.toml"; }
PPC=$(payload sess-pcfg 40 56 Opus high 125000)
RUN_DIR="$h/elsewhere" PROBE_LOAD_CONFIG=1 triple pcfg "$PPC" "$PPC" mut_pcfg
: > "$h/work/.claude/seyag.toml"

# ---- Secrets in URLs: a password in the userinfo or the query never reaches the cache (A3).
run sec2.base "$(payload sess-sec2 40 56 Opus high 125000)" \
    OPENROUTER_CREDITS_URL='https://probe-or:PwINVENTED7@openrouter.example.test/api/v1/credits?key=QINVENTED7' \
    SYG_CREDIT_ADMIN_URL='https://probe-admin:PwINVENTED8@admin.example.test/v1/x?token=QINVENTED8'
[ -f "$CACHE/line-sess-sec2" ] && ok "secret URLs: the line was saved (so the check below is not vacuous)" \
    || bad "secret URLs: no line saved, so the secret check would prove nothing"
[ -z "$(grep -rl INVENTED "$CACHE" 2>/dev/null)" ] && ok "secret URLs: no secret value under the cache directory" \
    || bad "secret URLs: a password or query secret reached the cache directory"

# ---- Secret-looking names: the key holds that they are set, never what they hold. ----
run sec3.base "$(payload sess-sec3 40 56 Opus high 125000)" \
    SYG_PROBE_PASSWORD=PwINVENTED5 SYG_PROBE_PASSPHRASE=PpINVENTED5 SYG_PROBE_CREDENTIAL_X=CrINVENTED5 \
    SYG_PROBE_AUTH=AuINVENTED5 SYG_PROBE_AUTH_HDR=AhINVENTED5 SYG_PROBE_PASS=PaINVENTED5 \
    SYG_PROBE_PASS_X=PxINVENTED5
[ -f "$CACHE/line-sess-sec3" ] && ok "secret names: the line was saved (so the check below is not vacuous)" \
    || bad "secret names: no line saved, so the secret check would prove nothing"
[ -z "$(grep -rl INVENTED "$CACHE" 2>/dev/null)" ] && ok "secret names: no password, passphrase, credential or auth value under the cache directory" \
    || bad "secret names: a masked name's value reached the cache directory: $(grep -aoh 'SYG_PROBE_[A-Z_]*=.*INVENTED5' "$CACHE/line-sess-sec3" | tr '\n' ' ')"
rm -f "$CACHE/line-sess-sec3"
# Masked names (TASK-547 B1): PRIVATE, COOKIE and a name ending in _PWD keep their values out of the key.
run mask.base "$(payload sess-mask 40 56 Opus high 125000)" \
    SYG_PROBE_PRIVATE_X=PrINVENTED6 SYG_PROBE_COOKIE=CoINVENTED6 SYG_PROBE_PWD=PwINVENTED6
[ -f "$CACHE/line-sess-mask" ] && ok "masking: the line was saved (so the checks below are not vacuous)" \
    || bad "masking: no line saved, so the masking checks would prove nothing"
[ -z "$(grep -rl PrINVENTED6 "$CACHE" 2>/dev/null)" ] && ok "masking: SYG_PROBE_PRIVATE_X's value is not in the cache directory" \
    || bad "masking: SYG_PROBE_PRIVATE_X's value reached the cache directory"
[ -z "$(grep -rl CoINVENTED6 "$CACHE" 2>/dev/null)" ] && ok "masking: SYG_PROBE_COOKIE's value is not in the cache directory" \
    || bad "masking: SYG_PROBE_COOKIE's value reached the cache directory"
[ -z "$(grep -rl PwINVENTED6 "$CACHE" 2>/dev/null)" ] && ok "masking: SYG_PROBE_PWD's value is not in the cache directory" \
    || bad "masking: SYG_PROBE_PWD's value reached the cache directory"
# A near miss of *_PWD (XPWD is not _PWD) stays in the key: its change redraws.
TB=(SYG_PROBE_XPWD=1); TC=(SYG_PROBE_XPWD=2)
triple xpwd "$(payload sess-xpwd 40 56 Opus high 125000)" "$(payload sess-xpwd 40 56 Opus high 125000)"
TB=(); TC=()
TB=(SYG_CREDIT_NOW=2026-10-08T00:00:00Z); TC=(SYG_CREDIT_NOW=2026-10-09T00:00:00Z)
triple creditnow "$(payload sess-cnow 40 56 Opus high 125000)" "$(payload sess-cnow 40 56 Opus high 125000)"
TB=(SYG_PROBE_BYPASS=1); TC=(SYG_PROBE_BYPASS=2)
triple bypass "$(payload sess-bypass 40 56 Opus high 125000)" "$(payload sess-bypass 40 56 Opus high 125000)"
TB=(); TC=()

# ---- Git: the folder's repository appears or moves, and the branch forms. ------------
# cwdpay DIR ...: the payload with another cwd.
cwdpay() { local d=$1; shift; payload "$@" | sed "s|\"cwd\":\"$h/work\"|\"cwd\":\"$d\"|"; }
mkdir -p "$h/plain" "$h/repoint" "$h/unreadable"
mut_init() { git init -q -b inited-branch "$h/plain"; }
triple gitinit "$(cwdpay "$h/plain" sess-init 40 56 Opus high 125000)" "$(cwdpay "$h/plain" sess-init 40 56 Opus high 125000)" mut_init
grep -qF '⎇ inited-branch' "$h/run/gitinit.change.out" && ok "gitinit: a git init in a plain folder shows the unborn branch" \
    || bad "gitinit: the new repository's branch is not shown"
git init -q -b other-branch "$h/other"
git -C "$h/other" -c user.name=probe -c user.email=probe@example.test commit -q --allow-empty -m init
printf 'gitdir: %s\n' "$h/work/.git" > "$h/repoint/.git"
mut_repoint() { printf 'gitdir: %s\n' "$h/other/.git" > "$h/repoint/.git"; }
triple repoint "$(cwdpay "$h/repoint" sess-rep 40 56 Opus high 125000)" "$(cwdpay "$h/repoint" sess-rep 40 56 Opus high 125000)" mut_repoint
grep -qF '⎇ other-branch' "$h/run/repoint.change.out" && ok "repoint: a re-pointed .git file shows the new branch" \
    || bad "repoint: the old branch is still shown"
printf 'gitdir: %s\n' "$h/work/.git" > "$h/unreadable/.git"
chmod 000 "$h/unreadable/.git"
run unread.base "$(cwdpay "$h/unreadable" sess-unread 40 56 Opus high 125000)"
[ -s "$h/run/unread.base.out" ] && [ ! -s "$h/run/unread.base.err" ] \
    && ok "an unreadable .git file: the line prints and stderr stays empty" \
    || bad "an unreadable .git file: stderr says $(tr '\n' ' ' < "$h/run/unread.base.err")"
git -C "$h/other" worktree add -q --detach "$h/detached"
run det.base "$(cwdpay "$h/detached" sess-det 40 56 Opus high 125000)"
grep -qF "$h/detached/" "$h/run/det.base.out" && ! grep -qF -e '⎇' -e '(detached)' "$h/run/det.base.out" \
    && [ -e "$CACHE/line-sess-det" ] && ok "detached HEAD: no branch, and the line is saved" \
    || bad "detached HEAD: a branch is shown or no line is saved"

# ---- Git starts (TASK-547 B6): outside any repository the branch is asked after the failed status.
mkdir -p "$h/nogit" "$h/work/sub"
run gitn.nogit "$(cwdpay "$h/nogit" sess-gitn 40 56 Opus high 125000)"
[ "$(grep -cx git "$h/run/gitn.nogit.starts")" = 2 ] \
    && ok "git starts: outside any repository, git starts twice" \
    || bad "git starts: outside any repository, git starts $(grep -cx git "$h/run/gitn.nogit.starts") times"
run gitn.sub "$(cwdpay "$h/work/sub" sess-gits 40 56 Opus high 125000)"
br=$(git -C "$h/work" branch --show-current)
[ "$(grep -cx git "$h/run/gitn.sub.starts")" = 1 ] && grep -qF "⎇ $br" "$h/run/gitn.sub.out" \
    && ok "git starts: in a subfolder of a repository, git starts once and the branch shows" \
    || bad "git starts: in a subfolder git starts $(grep -cx git "$h/run/gitn.sub.starts") times or the branch is missing"

# ---- Linked worktree: .git is a file there, and a failing git must not save a line (A4).
git -C "$h/work" worktree add -q -b lw-branch "$h/linked"
lwpay() { cwdpay "$h/linked" "$@"; }
mut_lw_head() { git -C "$h/linked" checkout -q -b "lw-$RANDOM"; }
RUN_DIR="$h/linked" triple lw "$(lwpay sess-lw 40 56 Opus high 125000)" "$(lwpay sess-lw 40 56 Opus high 125000)" mut_lw_head
: > "$h/linked/untracked"
RUN_DIR="$h/linked" run lwf.dirty "$(lwpay sess-lwd 40 56 Opus high 125000)"
RUN_DIR="$h/linked" run lwf.fail "$(lwpay sess-lwf 40 56 Opus high 125000)" SYG_PROBE_GIT_FAIL=status
grep -qE '⎇ lw-[0-9]+\*' "$h/run/lwf.dirty.out" && ok "linked worktree: an untracked file marks the branch dirty" \
    || bad "linked worktree: the dirty mark is missing (the next row would prove nothing)"
grep -qE '⎇ lw-[0-9]+' "$h/run/lwf.fail.out" && ! grep -qE '⎇ lw-[0-9]+\*' "$h/run/lwf.fail.out" \
    && ok "linked worktree: a failing git status still shows the branch, with no dirty mark" \
    || bad "linked worktree: a failing git status dropped the branch or marked it dirty"
[ ! -e "$CACHE/line-sess-lwf" ] && ok "linked worktree: a failing git status saves no line" \
    || bad "linked worktree: a failing git status saved a line"

# ---- Damaged epoch: 089 is damaged, not octal-parsed: full render, rc 0, empty stderr (A5).
PD3=$(payload sess-089 40 56 Opus high 125000)
run e089.base "$PD3"
D089="$CACHE/line-sess-089"
[ -f "$D089" ] && rewrite_field "$D089" 1 089 || bad "damaged 089: the base render saved no line"
run e089.same "$PD3"
if full_ok e089.same && [ "$(cat "$h/run/e089.same.rc")" = 0 ] && [ ! -s "$h/run/e089.same.err" ] \
    && cmp -s "$h/run/e089.same.out" "$h/run/e089.base.out"; then
    ok "damaged: made epoch 089 is a full render, rc 0, empty stderr"
else
    bad "damaged: made epoch 089 not a clean full render"
fi

# ---- Wrapped two-row line: reused output is byte-identical. ---------------------
PW=$(payload sess-wrap 85 80 Opus high 125000)
run wrap.base "$PW" COLUMNS=60 SYG_STATUSLINE_WRAP_COLUMNS=60
run wrap.same "$PW" COLUMNS=60 SYG_STATUSLINE_WRAP_COLUMNS=60
reused_ok wrap.same wrap.base && [ "$(awk 'END{print NR}' "$h/run/wrap.base.out")" -ge 2 ] \
    && ok "wrapped: two-row line reused byte-identical" \
    || bad "wrapped: two-row line not reused byte-identical"

# ---- Versions: the newest name in the versions folder against the running one. ----
# versions_row NAME RUNNING_VERSION FOLDER_NAME...: one render; the nudge has to show
# exactly when sort -V puts another name above the running version.
versions_row() {
    local name=$1 cur=$2 want got=calm
    shift 2
    mkdir -p "$h/v-$name"
    ( cd "$h/v-$name" && mkdir -- "$@" )
    want=$(printf '%s\n' "$cur" "$@" | sort -V | tail -1)
    [ "$want" = "$cur" ] && want=calm || want=nudge
    run "v.$name" "$(payload "sess-v-$name" 40 56 Opus high 125000 | sed "s|\"version\":\"2.1.0\"|\"version\":\"$cur\"|")" \
        CLAUDE_VERSIONS_DIR="$h/v-$name"
    grep -qF "CC: ${cur}⬆" "$h/run/v.$name.out" && got=nudge
    if [ "$got" = "$want" ] && [ "$want" = "$VWANT" ] && grep -qF 'CC:' "$h/run/v.$name.out"; then
        ok "versions: $cur beside $* is $got, as sort -V orders them"
    else
        bad "versions: $cur beside $* is $got (sort -V says $want, the row expects $VWANT)"
    fi
}
VWANT=nudge versions_row newer 2.1.0 2.1.0 2.1.3
VWANT=nudge versions_row ten 2.1.9 2.1.9 2.1.10
VWANT=calm versions_row nine 2.1.10 2.1.9 2.1.10
VWANT=nudge versions_row odd 2.1.9 2.1.8 2.1.9-rc1
VWANT=calm versions_row oddten 2.1.10 2.1.9-rc1 2.1.10
VWANT=nudge versions_row longer 2.1 2.1 2.1.0

# ---- One damaged file loses only its own fields. ------------------------------------
# A second HOME whose good state shows a week figure from the cache (63%), an effort hint
# (→low), and an update nudge from the registry and the manifest (SYG: 2.0.0⬆).
H2="$h/home2"; C2="$H2/cache/claude-statusline"
mkdir -p "$H2/.claude/plugins" "$C2" "$H2/versions"
dmg_state() {
    printf '{"modelSettings":{"claude-opus-5-5":{"effortLevel":"low"}}}\n' > "$H2/.claude/settings.json"
    printf '{"plugins":{"seyag@m":[{"installPath":"/x/seyag/2.0.0"}]}}\n' > "$H2/.claude/plugins/installed_plugins.json"
    printf '{"limits":[{"kind":"weekly_all","percent":63,"resets_at":"2026-10-04T06:00:00Z"}]}\n' > "$C2/usage.json"
}
# dmg_row NAME WORDS...: render that state; every WORD has to be in the line.
dmg_row() {
    local name=$1 word miss=""
    shift
    run "dmg.$name" "$(payload "sess-dmg-$name" 40 56 Opus high 125000)" HOME="$H2" XDG_CACHE_HOME="$H2/cache" \
        CLAUDE_PLUGIN_REGISTRY="$H2/.claude/plugins/installed_plugins.json" CLAUDE_VERSIONS_DIR="$H2/versions" \
        SYG_STATUSLINE_WEEK_SOURCE=auto
    for word in "$@"; do grep -qF -- "$word" "$h/run/dmg.$name.out" || miss+=" '$word'"; done
    [ -s "$h/run/dmg.$name.err" ] && miss+=" (stderr not empty)"
    [ -z "$miss" ] && ok "damaged input: $name keeps $*" || bad "damaged input: $name lost$miss"
}
dmg_state; dmg_row none 'CC:' 'SYG: 2.0.0⬆' '→low' '63%'
dmg_state; printf '{"limits":[{"kind"' > "$C2/usage.json"; dmg_row usage-cut 'CC:' 'SYG: 2.0.0⬆' '→low' '56%'
dmg_state; printf '{"limits":[{"kind":"weekly_scoped","scope":"x"}]}\n' > "$C2/usage.json"
dmg_row usage-shape 'CC:' 'SYG: 2.0.0⬆' '→low' '56%'
dmg_state; printf '{"plugins":{"seyag@m"' > "$H2/.claude/plugins/installed_plugins.json"; dmg_row registry-cut 'CC:' '→low' '63%'
dmg_state; printf '{"plugins":{"seyag@m":5}}\n' > "$H2/.claude/plugins/installed_plugins.json"
dmg_row registry-shape 'CC:' '→low' '63%'
dmg_state; printf '{"env":{}}\n' > "$H2/.claude/settings.json"; dmg_row settings-no-model-settings 'CC:' 'SYG: 2.0.0⬆' '63%'
dmg_state; printf '{"x":"\036"}\n' > "$H2/.claude/settings.json"; dmg_row settings-raw-separator 'CC:' 'SYG: 2.0.0⬆' '63%'

# ---- API-key lane: a render that rewrites its old balance cache saves no line; the next one does. ----
CR=(ANTHROPIC_API_KEY=sk-INVENTED-api SYG_CREDIT_LEDGER="$h/credit/l2.jsonl" SYG_CREDIT_GRANTS="$h/credit/grants.json"
    SYG_CREDIT_NOW=2026-10-08T00:00:00Z)
printf '{"session_id":"f1","day":"2026-10-07","first_ts":"2026-10-07T10:00:00Z","last_ts":"2026-10-07T10:00:00Z","cost_usd":12.5,"source":"transcript"}\n' > "$h/credit/l2.jsonl"
printf '{"grants":[{"amount":200,"granted":"2026-10-01","expires":"2026-10-15"}]}\n' > "$h/credit/grants.json"
run credit.base "$(payload sess-cr0 40 56 Opus high 125000)" "${CR[@]}"
touch -d "@$(( $(date +%s) - 300 ))" "$CACHE/api-credit-balance.json"
run credit.old "$(payload sess-cr1 40 56 Opus high 125000)" "${CR[@]}"
grep -qF '$187.50 est' "$h/run/credit.old.out" && [ ! -e "$CACHE/line-sess-cr1" ] \
    && ok "credit: a render that rewrites its old balance cache saves no line for its session" \
    || bad "credit: the rewriting render saved a line, or its figure is missing"
run credit.same "$(payload sess-cr1 40 56 Opus high 125000)" "${CR[@]}"
full_ok credit.same && [ -e "$CACHE/line-sess-cr1" ] \
    && ok "credit: the next same render is full and saves its line" \
    || bad "credit: the next same render was not a full render that saves"
run credit.third "$(payload sess-cr1 40 56 Opus high 125000)" "${CR[@]}"
reused_ok credit.third credit.same && ok "credit: the third render is reused" \
    || bad "credit: the third render was not reused"

# A symlinked ledger (C5): its age is the link's own mtime, not the target's, so the line says as of.
cp "$h/credit/l2.jsonl" "$h/credit/fresh.jsonl"
ln -sfn "$h/credit/fresh.jsonl" "$h/credit/linked.jsonl"
touch -h -d "@$(( $(date +%s) - 7200 ))" "$h/credit/linked.jsonl"
CRL=(ANTHROPIC_API_KEY=sk-INVENTED-api SYG_CREDIT_GRANTS="$h/credit/grants.json" SYG_CREDIT_NOW=2026-10-08T00:00:00Z)
run cl.link "$(payload sess-cl-link 40 56 Opus high 125000)" "${CRL[@]}" SYG_CREDIT_LEDGER="$h/credit/linked.jsonl"
grep -qF '$187.50 est' "$h/run/cl.link.out" && grep -qF 'as of' "$h/run/cl.link.out" \
    && ok "symlink: a ledger link 2 hours old (target fresh) shows as of" \
    || bad "symlink: the link's line has no as of, or no estimate to test"
run cl.target "$(payload sess-cl-target 40 56 Opus high 125000)" "${CRL[@]}" SYG_CREDIT_LEDGER="$h/credit/fresh.jsonl"
grep -qF '$187.50 est' "$h/run/cl.target.out" && ! grep -qF 'as of' "$h/run/cl.target.out" \
    && ok "symlink: the target path itself (written now) shows no as of" \
    || bad "symlink: the target's line shows as of, or no estimate to test"

# ---- Helpers (TASK-547 B2): a path the snapshot never asked about is stat'ed, not read as missing.
# The two helpers load from the script itself, with empty snapshot arrays.
helper_m="" helper_s="" helper_g="" helper_gs=""
# shellcheck disable=SC2034 # read by the two functions the evals below load
declare -A snap_ns=() snap_size=() snap_asked=()
eval "$(sed -n '/^file_mtime() {/,/^}/p' "$SL")"
eval "$(sed -n '/^file_stamp() {/,/^}/p' "$SL")"
helper_real="$h/helper.txt"
printf 'abc' > "$helper_real" && touch -d "@1700000000" "$helper_real"
file_mtime helper_m "$helper_real" MISSING
file_stamp helper_s "$helper_real"
[ "$helper_m" = 1700000000 ] && [ "$helper_s" = "1700000000.000000000 3" ] \
    && ok "helpers: a real file the snapshot never asked about gives its real mtime and size" \
    || bad "helpers: a real file not in the snapshot gave mtime '$helper_m' and stamp '$helper_s'"
# shellcheck disable=SC2034 # read by file_mtime and file_stamp
snap_asked[$h/helper-gone.txt]=1
file_mtime helper_g "$h/helper-gone.txt" MISSING
file_stamp helper_gs "$h/helper-gone.txt"
[ "$helper_g" = MISSING ] && [ "$helper_gs" = "0 0" ] \
    && ok "helpers: a path marked asked but absent from the snapshot gives the MISSING value" \
    || bad "helpers: an asked path absent from the snapshot gave '$helper_g' and '$helper_gs'"

# ---- Counts and the static shape of the reuse block. ----------------------------
[ "$(cat "$h/run/five.same.starts")" = stat ] && [ "$(nstarts five.same)" -eq 1 ] \
    && ok "count: an unchanged redraw logs exactly one start, stat" \
    || bad "count: unchanged redraw starts: $(tr '\n' ' ' < "$h/run/five.same.starts")"
n_full=$(nstarts five.base)
[ "$n_full" -le "$FULL_MAX" ] && ok "count: a full redraw logs $n_full starts (pinned max $FULL_MAX)" \
    || bad "count: a full redraw logs $n_full starts, over the pinned max $FULL_MAX"
n_miss=$(nstarts five.change)
[ "$n_miss" -le "$FULL_MAX" ] && ok "count: a changed key after a saved line logs $n_miss starts (pinned max $FULL_MAX: the check misses before its stat)" \
    || bad "count: a changed key after a saved line logs $n_miss starts, over the pinned max $FULL_MAX"
n_miss=$(nstarts usage.change)
[ "$n_miss" -le "$MISS_MAX" ] && ok "count: a changed file after a saved line logs $n_miss starts (pinned max $MISS_MAX: the check's stat is one more)" \
    || bad "count: a changed file after a saved line logs $n_miss starts, over the pinned max $MISS_MAX"
gone='cat date dirname head ls sed sort tail tr'
used=$(grep -xE "${gone// /|}" "$h/run/five.base.starts" | sort -u | tr '\n' ' ')
[ "$n_full" -gt 0 ] && [ -z "$used" ] && ok "count: a full redraw starts none of $gone" \
    || bad "count: a full redraw starts none of $gone: it started ${used:-nothing at all}"
RUN_TRACE="$h/trace" run sub.base "$(payload sess-sub 40 56 Opus high 125000)"
n_sub=$(sed -nE 's/^\++@([0-9]+)@.*/\1/p' "$h/trace" | sort -u | awk 'END { print NR - 1 }')
[ "$n_sub" -ge 1 ] && [ "$n_sub" -le "$SUB_MAX" ] && ok "count: a full redraw runs $n_sub subshells (pinned max $SUB_MAX)" \
    || bad "count: a full redraw runs $n_sub subshells (pinned max $SUB_MAX)"
blk=$(awk '/# >>> reuse-check/{f=1} f{print} /# <<< reuse-check/{f=0}' "$SL")
if [ -z "$blk" ]; then
    bad "static: no reuse-check markers in the script"
else
    n_sub=$(printf '%s\n' "$blk" | grep -oF '$(' | awk 'END{print NR+0}')
    n_other=$(printf '%s\n' "$blk" | sed -e 's/&&//g' -e 's/||//g' | grep -cF -e '|' -e '&' -e '`' -e '<(' || true)
    if [ "$n_sub" = 1 ] && [ "$n_other" = 0 ]; then
        ok "static: the reuse block has one command substitution and no backtick, pipe, job or <("
    else
        bad "static: reuse block has $n_sub command substitutions and $n_other forbidden tokens"
    fi
fi

[ -z "$(find "$h/home" -name '*.tmp.*' -print)" ] && ok "no .tmp. file is left behind" \
    || bad "a .tmp. file was left behind"

exit $fail
