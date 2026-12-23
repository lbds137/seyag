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
# The starts one full redraw logs (pinned from a measured run of the reuse build).
FULL_MAX=27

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
# RUN_DIR another working directory (default $h/work).
RUN_SL=""
run() {
    local name=$1 payload=$2
    shift 2
    local sl=${RUN_SL:-$SL}
    local -a envs=(PATH="$STAND:/usr/bin:/bin" HOME="$h/home" XDG_CACHE_HOME="$h/home/cache"
        XDG_CONFIG_HOME="$h/home/cfg" TZ=UTC LC_ALL=C SYG_PROBE_STARTS="$STARTS"
        CLAUDE_PLUGIN_REGISTRY="$h/home/.claude/plugins/installed_plugins.json"
        SYG_PLUGIN_MANIFEST="$h/manifest/plugin.json" CLAUDE_VERSIONS_DIR="$h/versions"
        SYG_STATUSLINE_WEEK_SOURCE=stdin)
    [ "${PROBE_LOAD_CONFIG:-}" = 1 ] || envs+=(SYG_CONFIG=0)
    : > "$STARTS"
    ( cd "${RUN_DIR:-$h/work}" && printf '%s\n' "$payload" | env -i "${envs[@]}" "$@" "$sl" ) \
        > "$h/run/$name.out" 2> "$h/run/$name.err"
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

# ---- Linked worktree: .git is a file there, and a failing git must not save a line (A4).
git -C "$h/work" worktree add -q -b lw-branch "$h/linked"
lwpay() { payload "$@" | sed "s|\"cwd\":\"$h/work\"|\"cwd\":\"$h/linked\"|"; }
mut_lw_head() { git -C "$h/linked" checkout -q -b "lw-$RANDOM"; }
RUN_DIR="$h/linked" triple lw "$(lwpay sess-lw 40 56 Opus high 125000)" "$(lwpay sess-lw 40 56 Opus high 125000)" mut_lw_head
RUN_DIR="$h/linked" run lwf.fail "$(lwpay sess-lwf 40 56 Opus high 125000)" SYG_PROBE_GIT_FAIL=status
RUN_DIR="$h/linked" run lwf.revparse "$(lwpay sess-lwr 40 56 Opus high 125000)" SYG_PROBE_GIT_FAIL=--git-dir
grep -qF lw- "$h/run/lwf.revparse.out" && ok "linked worktree: a failing rev-parse still shows the branch" \
    || bad "linked worktree: a failing rev-parse dropped the branch"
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

# ---- Counts and the static shape of the reuse block. ----------------------------
[ "$(cat "$h/run/five.same.starts")" = stat ] && [ "$(nstarts five.same)" -eq 1 ] \
    && ok "count: an unchanged redraw logs exactly one start, stat" \
    || bad "count: unchanged redraw starts: $(tr '\n' ' ' < "$h/run/five.same.starts")"
n_full=$(nstarts five.base)
[ "$n_full" -le "$FULL_MAX" ] && ok "count: a full redraw logs $n_full starts (pinned max $FULL_MAX)" \
    || bad "count: a full redraw logs $n_full starts, over the pinned max $FULL_MAX"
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
