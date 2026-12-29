# shellcheck shell=bash
# lib/statusline_lanes.sh — the vendor lanes of bin/statusline (sourced, not run).
# Cache writers, prepaid credit, z.ai, OpenRouter, the API-key lane and the plan windows.
# bin/statusline sources this after its helpers, so the functions share its globals: they read
# the colours, sep, base_url, z5h and the rest, and set output, reuse_due and reuse_nosave.
# It defines functions only and runs nothing at load. plan_segment stays last because the
# script checks for it (declare -F) before it uses this file.
# shellcheck disable=SC2034,SC2154
# The globals are the script's, set before this file is sourced: shellcheck cannot see them.
# Clean up an active child process and temp cache file inside a cache-writer
# subshell. Callers set _syg_tmp and _syg_bg_child (subshell-scoped globals so
# EXIT/signal traps still see them after a helper function returns) and install
# EXIT/TERM/INT/HUP traps (INT fires in foreground subshells like credit_balance_json).
_syg_tmp_cleanup() {
    if [ -n "${_syg_bg_child:-}" ]; then
        kill "$_syg_bg_child" 2>/dev/null
        wait "$_syg_bg_child" 2>/dev/null
        _syg_bg_child=""
    fi
    if [ -n "${_syg_tmp:-}" ] && [ -e "$_syg_tmp" ]; then
        rm -f -- "$_syg_tmp" 2>/dev/null
    fi
    _syg_tmp=""
}

# _syg_bg_fetch_cache <dest> <jq_filter> <url> [curl_args...]
# Run inside a backgrounded subshell: fetches <url> into <dest>.tmp.<pid>,
# validates with <jq_filter>, and renames into place. Running curl, jq and mv
# as waited children lets bash deliver TERM/HUP traps immediately instead of
# waiting for a child to exit (non-interactive async subshells ignore SIGINT;
# INT still applies to foreground credit_balance_json); uncatchable SIGKILL
# residue is swept by sweep_writer_litter (>60m).
_syg_bg_fetch_cache() {
    local dest=$1 jq_filter=$2 url=$3 rc
    shift 3
    _syg_tmp="$dest.tmp.${BASHPID:-$$}"
    _syg_bg_child=""
    trap '_syg_tmp_cleanup' EXIT
    trap '_syg_tmp_cleanup; exit 143' TERM
    trap '_syg_tmp_cleanup; exit 130' INT
    trap '_syg_tmp_cleanup; exit 129' HUP

    curl -sf -m 10 "$url" "$@" -o "$_syg_tmp" &
    _syg_bg_child=$!
    wait "$_syg_bg_child"
    rc=$?
    _syg_bg_child=""
    [ "$rc" -eq 0 ] || return "$rc"

    jq -e "$jq_filter" "$_syg_tmp" &>/dev/null &
    _syg_bg_child=$!
    wait "$_syg_bg_child"
    rc=$?
    _syg_bg_child=""
    [ "$rc" -eq 0 ] || return "$rc"

    mv -f -- "$_syg_tmp" "$dest" &
    _syg_bg_child=$!
    wait "$_syg_bg_child"
    rc=$?
    _syg_bg_child=""
    return "$rc"
}

# credit_balance_json VAR: `api-credit statusline --json`, cached so a render does not
# start python every time. Cache file: line 1 the key (ns mtime and size of the
# ledger, the grants file and the anchor file (SYG_CREDIT_ANCHOR, else
# <ledger>.anchor.json), `0 0` when missing, plus the three paths,
# SYG_CREDIT_NOW, whether ANTHROPIC_ADMIN_API_KEY or SYG_CREDIT_ADMIN_KEY_CMD
# is set and SYG_CREDIT_ADMIN_URL), line 2 the JSON. The admin-key fields keep
# a keyed render's provider-exact balance and a keyless render's estimate in
# separate entries. Reused while the key matches and the file is under 60s old
# (so expiry and days_left still move). Cache errors never fail the render; an
# empty answer is not cached.
credit_balance_json() {
    local _cb_cache _cb_key _cb_anchor _cb_k="" _cb_j="" _cb_age _cb_mt _cb_s1 _cb_s2 _cb_s3
    _cb_cache="${XDG_CACHE_HOME:-$HOME/.cache}/claude-statusline/api-credit-balance.json"
    # The anchor file as api-credit resolves it, so a calibrate shows on the next render.
    _cb_anchor=${SYG_CREDIT_ANCHOR:-${SYG_CREDIT_LEDGER:-}.anchor.json}
    # Nanosecond mtimes: two ledger writes within one second can leave the size equal.
    file_stamp _cb_s1 "${SYG_CREDIT_LEDGER:-}"
    file_stamp _cb_s2 "${SYG_CREDIT_GRANTS:-}"
    file_stamp _cb_s3 "$_cb_anchor"
    _cb_key="$_cb_s1 $_cb_s2 $_cb_s3 ${SYG_CREDIT_LEDGER:-} ${SYG_CREDIT_GRANTS:-} $_cb_anchor ${SYG_CREDIT_NOW:-} admin-key=${ANTHROPIC_ADMIN_API_KEY:+set}${SYG_CREDIT_ADMIN_KEY_CMD:+cmd} admin-url=${SYG_CREDIT_ADMIN_URL:-} settle=${SYG_CREDIT_SETTLE_DAYS:-}"
    file_mtime _cb_mt "$_cb_cache" 0
    printf -v _cb_age '%(%s)T' -1
    # The cache's refresh is due 60 s after its mtime; a rewrite below saves no line (TASK-546).
    reuse_due=$(( _cb_mt + 60 ))
    _cb_age=$(( _cb_age - _cb_mt ))
    if [ "$_cb_age" -ge 0 ] && [ "$_cb_age" -lt 60 ] && { IFS= read -r _cb_k && IFS= read -r _cb_j; } 2>/dev/null < "$_cb_cache" \
        && [ "$_cb_k" = "$_cb_key" ] && [ -n "$_cb_j" ]; then
        printf -v "$1" '%s' "$_cb_j"
        return 0
    fi
    _cb_j=$("$_syg_bin/api-credit" statusline --json </dev/null 2>/dev/null)
    [ -n "$_cb_j" ] || return 0
    (
        _syg_tmp="$_cb_cache.tmp.${BASHPID:-$$}"
        _syg_bg_child=""
        trap '_syg_tmp_cleanup' EXIT
        trap '_syg_tmp_cleanup; exit 143' TERM
        trap '_syg_tmp_cleanup; exit 130' INT
        trap '_syg_tmp_cleanup; exit 129' HUP
        if mkdir -p "${_cb_cache%/*}" && printf '%s\n%s\n' "$_cb_key" "$_cb_j" > "$_syg_tmp"; then
            # Run mv as a waited child (matching _syg_bg_fetch_cache) so
            # TERM/INT/HUP traps fire immediately if mv stalls.
            mv -f -- "$_syg_tmp" "$_cb_cache" &
            _syg_bg_child=$!
            wait "$_syg_bg_child"
            _syg_bg_child=""
        fi
    ) 2>/dev/null || true
    # The rewrite changed a file in this render's own snapshot, so its line is not saved.
    reuse_nosave=1
    printf -v "$1" '%s' "$_cb_j"
}

zai_segment() {
    # z.ai segment: same traffic-light colors as the Anthropic one (pct_color), built here from
    # zai-usage's cache so presentation stays in the statusline. Falls back to the plain
    # --line text (gray) when the json lacks percentages (local-est/uncal modes).
    # Default path: read the cache file first (its --json prints exactly these
    # bytes), so no python runs per tick on a warm cache and the render shows
    # the cache as it was before any refresh. A render starts at most one
    # refresh, when the cache is more than 120 s old (the TTL, and the comparison
    # of stale() in bin/zai-usage, which holds to the second: whole seconds here,
    # floats there). Who starts it: if the cache gave percentages,
    # the render starts one detached --json --bg after reading it; if it gave
    # none (missing or pct-less), the --line fallback below starts its own.
    # A set, non-empty SYG_STATUSLINE_ZAI_USAGE keeps the legacy data path
    # instead: the override binary is asked for --json --bg on every tick, and
    # the render never starts the detached one. The override binary may still
    # start refreshes of its own, from both --json --bg and the --line fallback,
    # so the limit of one refresh a render holds on the default path only.
    zai_usage=${SYG_STATUSLINE_ZAI_USAGE:-$_syg_bin/zai-usage}
    zai_age=0 # stays 0 on the override path: no detached refresh there
    if [ -n "${SYG_STATUSLINE_ZAI_USAGE:-}" ]; then
        zai_json=$("$zai_usage" --json --bg 2>/dev/null)
        z5h="" zwk="" z5hr=0 zwkr=0
        [ -n "$zai_json" ] && eval "$(jq -r "$zai_fields" <<< "$zai_json" 2>/dev/null)"
        reuse_nosave=1 # the override's data is not the cache: no saved line (TASK-546)
    else
        file_mtime zai_mt "$reuse_cache_dir/zai-usage.json" 0
        printf -v now_s '%(%s)T' -1
        zai_age=$(( now_s - zai_mt ))
        reuse_due=$(( zai_mt + 121 )) # the refresh starts past this (zai_age > 120)
    fi
    if [ -n "$z5h" ]; then
        render_windows zai_windows "$z5h" "$z5hr" "$zwk" "$zwkr"
        output="$output${sep}${zai_brand}z.ai${reset} ${zai_windows}"
        if [ "$zai_age" -gt 120 ]; then
            setsid "$zai_usage" --json --bg </dev/null >/dev/null 2>&1 &
            disown 2>/dev/null
        fi
    else
        reuse_nosave=1 # the --line fallback is not the cache's reading: no saved line (TASK-546)
        zai=$("$zai_usage" --line 2>/dev/null)
        if [ -n "$zai" ]; then
            output="$output${sep}${zai_brand}z.ai${reset} ${gray}${zai}${reset}"
        else
            # zai-usage absent or silent: the label alone.
            output="$output${sep}${zai_brand}z.ai${reset}"
        fi
    fi
}

openrouter_segment() {
    # OpenRouter segment: brand-yellow label + remaining credits from
    # /api/v1/credits (the token comes from the same env-first read the
    # base_url uses; settings.json is the fallback). Cache-first, 120s TTL,
    # background curl, touch-first — the render itself only ever READS the
    # cache, never awaits the network. Dollars only: the balance autoreloads
    # $10 at a time, so a used-pct would sit at
    # ~98% forever — false urgency (owner ruling). Degrade to the plain gray
    # host label on cold/malformed cache, zero/negative or sub-cent remaining,
    # or a missing/empty token — never fake a balance.
    # The token follows the base_url's rule (the process env is the truth; a
    # --settings overlay puts it there) with one difference: env-set-but-EMPTY
    # falls through to settings.json — an empty key is a gateway-preset
    # artifact, not a routing decision, unlike base_url's meaningful empty.
    or_tok=${ANTHROPIC_AUTH_TOKEN:-$(jq -r '.env.ANTHROPIC_AUTH_TOKEN // empty' "$HOME/.claude/settings.json" 2>/dev/null)}
    or_cache="${XDG_CACHE_HOME:-$HOME/.cache}/claude-statusline/or-credits.json"
    or_ttl=120
    file_mtime or_mt "$or_cache" 0
    printf -v now_s '%(%s)T' -1
    or_age=$(( now_s - or_mt ))
    # The refresh's due time (TASK-546), when this render has a token and curl to refresh with.
    if [ -n "$or_tok" ] && command -v curl &>/dev/null; then reuse_due=$(( or_mt + or_ttl )); fi
    if [ "$or_age" -ge "$or_ttl" ] && [ -n "$or_tok" ] && command -v curl &>/dev/null; then
        mkdir -p "${or_cache%/*}"
        # Touch first so concurrent renders inside the TTL don't stack fetches.
        touch "$or_cache"
        (
            _syg_bg_fetch_cache "$or_cache" \
                '.data | type == "object" and has("total_credits") and has("total_usage")' \
                "${OPENROUTER_CREDITS_URL:-https://openrouter.ai/api/v1/credits}" \
                -H "Authorization: Bearer $or_tok"
        ) </dev/null &>/dev/null &
        disown 2>/dev/null
    fi
    if [ -n "$or_tok" ] && [ -n "$or_remaining" ]; then
        # LC_ALL=C: builtin printf honors LC_NUMERIC — a comma-decimal locale
        # would render the dollars as garbage.
        LC_ALL=C printf -v or_fmt '%.2f' "$or_remaining"
        # A sub-cent balance formats to 0.00 — that is not a balance we can
        # show honestly either (jq may also hand over e-notation); degrade.
        [ "$or_fmt" = "0.00" ] && or_fmt=""
    fi
    if [ -n "$or_fmt" ]; then
        output="$output${sep}${or_brand}openrouter.ai${reset} ${gray}\$${or_fmt}${reset}"
    else
        output="$output${sep}${gray}openrouter.ai${reset}"
    fi
}

api_key_segment() {
    # API-key lane: metered, no plan windows. Label plus (opt-in, SYG_CREDIT_LEDGER)
    # the prepaid credit: api-credit reads its ledger (the api-credit-ledger
    # hook records it from transcripts; the statusline only reads) and answers with
    # the balance as JSON. Label alone when it is unset or prints nothing. An
    # estimate is followed by ` est` inside the figure's color; a provider-exact
    # balance (estimate false, the admin key in the render env) is the bare figure.
    output="$output${sep}${anth_brand}${anth_api_label}${reset}"
    credit_json=""
    if [ -n "${SYG_CREDIT_LEDGER:-}" ]; then
        credit_balance_json credit_json # sets reuse_due as well
    fi
    if [ -n "$credit_json" ]; then
        cr_remaining="" cr_spent=0 cr_over=0 cr_total=0 cr_exp="" cr_days="" cr_est=true
        cr_stale=false cr_fetched="" cr_src=""
        eval "$(jq -r '
            @sh "cr_stale=\(.provider_stale == true)",
            @sh "cr_fetched=\(.provider_fetched_at // "" | strings)",
            @sh "cr_src=\(.source // "" | strings)",
            @sh "cr_remaining=\(.remaining_usd // "")",
            @sh "cr_spent=\(.spent_usd // 0)",
            @sh "cr_over=\(.overage_usd // 0)",
            @sh "cr_total=\(.granted_total_live // 0)",
            @sh "cr_exp=\((.next_expiry // "")[5:10])",
            @sh "cr_days=\(.days_left // "")",
            @sh "cr_est=\(.estimate != false)"
        ' <<< "$credit_json" 2>/dev/null)"
        # Estimate (or no fetch attempted, estimate absent): ` est` after the figure.
        cr_esttag=""
        [ "$cr_est" = false ] || cr_esttag=" est"
        # LC_ALL=C: a comma-decimal locale would make printf reject "1.5" (see the OpenRouter block).
        if [ -z "${cr_remaining:-}" ]; then
            LC_ALL=C printf -v cr_fig '%.2f' "$cr_spent"
            output="$output ${gray}\$${cr_fig} spent${cr_esttag}${reset}"
        elif LC_ALL=C awk -v r="$cr_remaining" 'BEGIN{exit !(r > 0.000001)}'; then
            cr_used=$(LC_ALL=C awk -v r="$cr_remaining" -v t="$cr_total" 'BEGIN{ if (t > 0) printf "%d", 100 - 100*r/t + 0.5; else print 100 }')
            pct_color cr_c "$cr_used"
            LC_ALL=C printf -v cr_fig '%.2f' "$cr_remaining"
            output="$output ${cr_c}\$${cr_fig}${cr_esttag}${reset}"
            if [ -n "$cr_exp" ]; then
                cr_dcolor="$gray"
                [ "${cr_days:-99}" -le 2 ] 2>/dev/null && cr_dcolor="$red"
                output="$output ${gray}(exp ${cr_exp}, ${reset}${cr_dcolor}${cr_days}d${reset}${gray})${reset}"
            fi
        elif LC_ALL=C awk -v o="$cr_over" 'BEGIN{exit !(o > 0.000001)}'; then
            LC_ALL=C printf -v cr_fig '%.2f' "$cr_over"
            output="$output ${magenta}over \$${cr_fig}${cr_esttag}${reset}"
        else
            output="$output ${red}\$0.00${cr_esttag}${reset}"
        fi
        # Age word (SYG_STATUSLINE_CREDIT_STALE_MIN minutes, default 30, 0 = off,
        # non-numeric or over 9 digits = 30; a stamp over 6 days old prints MM-DD).
        # The data's age is read at render time, never from the
        # balance cache: a ledger-derived estimate (keyless, or no provider sum)
        # is as old as the ledger file's mtime; a keyed render serving a stale
        # provider sum is as old as its provider_fetched_at (ISO UTC). A fresh
        # provider sum carries no word. An unparsable or future stamp: no word.
        cr_thr=${SYG_STATUSLINE_CREDIT_STALE_MIN:-30}
        [[ "$cr_thr" =~ ^[0-9]{1,9}$ ]] || cr_thr=30
        cr_thr=$((10#$cr_thr))
        if [ "$cr_thr" -gt 0 ]; then
            cr_ts=""
            if [ "$cr_stale" = true ]; then
                [ -n "$cr_fetched" ] && cr_ts=$(date -d "$cr_fetched" +%s 2>/dev/null)
            elif [ -z "$cr_src" ] || [ "$cr_src" = ledger ]; then
                file_mtime cr_ts "$SYG_CREDIT_LEDGER" ""
            fi
            if [[ "$cr_ts" =~ ^[0-9]+$ ]]; then
                printf -v cr_now '%(%s)T' -1
                if [ $(( cr_now - cr_ts )) -ge $(( cr_thr * 60 )) ]; then
                    printf -v cr_today '%(%F)T' -1
                    printf -v cr_day '%(%F)T' "$cr_ts"
                    if [ "$cr_day" = "$cr_today" ]; then
                        printf -v cr_hm '%(%H:%M)T' "$cr_ts"
                    elif [ $(( cr_now - cr_ts )) -gt 518400 ]; then
                        printf -v cr_hm '%(%m-%d %H:%M)T' "$cr_ts"
                    else
                        printf -v cr_hm '%(%a %H:%M)T' "$cr_ts"
                    fi
                    output="$output ${gray}as of ${cr_hm}${reset}"
                fi
            fi
        fi
    fi
}

plan_segment() {
    # Plan lane: label, then the plan windows.
    # Per-model weekly windows (Fable) are not in the statusline input — only
    # /api/oauth/usage carries them, as limits[] kind=weekly_scoped. Read a
    # cached copy; refresh it in the background so the statusline never waits
    # on the network. The refresh and the cache read come before the windows
    # render because the same cache also carries the current week figure.
    usage_cache="${XDG_CACHE_HOME:-$HOME/.cache}/claude-statusline/usage.json"
    usage_refreshing="$usage_cache.refreshing"
    usage_ttl=120
    file_mtime usage_mt "$usage_cache" 0
    file_mtime refresh_mt "$usage_refreshing" 0
    printf -v now_s '%(%s)T' -1
    cache_age=$(( now_s - usage_mt ))
    # -ge: this TTL is the file's own, no helper to agree with; exactly usage_ttl seconds old is due.
    if [ "$cache_age" -ge "$usage_ttl" ] \
        && [ "$(( now_s - refresh_mt ))" -ge "$usage_ttl" ] \
        && command -v curl &>/dev/null; then
        mkdir -p "${usage_cache%/*}"
        # Debounce on a sidecar marker so concurrent renders inside the TTL don't
        # stack fetches; the marker is left in place and ages out (a stale marker
        # after a failed or killed fetch retries after TTL — the same throttle,
        # deliberate), while a successful fetch's mv freshens usage_cache.
        touch "$usage_refreshing"
        (
            tok=$(jq -r '.claudeAiOauth.accessToken // empty' "$HOME/.claude/.credentials.json" 2>/dev/null)
            if [ -z "$tok" ]; then
                exit 0
            fi
            _syg_bg_fetch_cache "$usage_cache" \
                '.limits' \
                https://api.anthropic.com/api/oauth/usage \
                -H "Authorization: Bearer $tok" -H "anthropic-beta: oauth-2025-04-20"
        ) </dev/null &>/dev/null &
        disown 2>/dev/null
    fi
    # The refresh's due time (TASK-546): the later of the two markers, plus the TTL, read
    # before this render's own touch.
    if command -v curl &>/dev/null; then
        reuse_due=$(( (usage_mt > refresh_mt ? usage_mt : refresh_mt) + usage_ttl ))
    fi
    # Week figure from the fresh usage cache (SYG_STATUSLINE_WEEK_SOURCE: stdin
    # forces the statusline input's figure; unset or auto lets the cache win).
    # The input's rate_limits only change when the harness has a new API
    # response, so an idle pane re-rendering on a timer keeps showing the old
    # week figure; the cache is refreshed from every render at most each
    # usage_ttl seconds. A cache older than SYG_STATUSLINE_WEEK_CACHE_MAX_AGE
    # seconds (default 1800, since a rate-limited usage API can hold the cache
    # past 15 minutes; non-numeric = 1800), missing, or without a numeric
    # weekly_all percent leaves the input's figure alone. The reset follows the
    # entry's resets_at; a parse failure keeps the input's reset.
    wk_max_age=${SYG_STATUSLINE_WEEK_CACHE_MAX_AGE:-1800}
    [[ "$wk_max_age" =~ ^[0-9]{1,9}$ ]] || wk_max_age=1800
    if [ "${SYG_STATUSLINE_WEEK_SOURCE:-auto}" != stdin ] && [ -n "$wk_cache_pct" ] \
        && [ "$cache_age" -ge 0 ] && [ "$cache_age" -le "$wk_max_age" ]; then
        # The week's percent only rises within a week, so the cache replaces the
        # input's figure only when the input has none, the cache is from a later
        # week, or (same week, or a reset missing on a side) it is not behind.
        wk_cache_epoch=$wk_iso_epoch
        [ -z "$wk_cache_epoch" ] && [ -n "$wk_cache_reset" ] && wk_cache_epoch=$(date -d "$wk_cache_reset" +%s 2>/dev/null)
        [[ "$wk_cache_epoch" =~ ^[0-9]+$ ]] || wk_cache_epoch=""
        wk_take=0
        if ! [[ "$rl_7d" =~ ^[0-9]+$ ]]; then
            wk_take=1
        elif [ -n "$wk_cache_epoch" ] && [[ "$rl_7d_reset" =~ ^[0-9]+$ ]]; then
            if [ "$wk_cache_epoch" -gt $((rl_7d_reset + 120)) ]; then wk_take=1
            elif [ "$wk_cache_epoch" -ge $((rl_7d_reset - 120)) ] && [ "$wk_cache_pct" -ge "$rl_7d" ]; then wk_take=1
            fi
        elif [ "$wk_cache_pct" -ge "$rl_7d" ]; then
            wk_take=1
        fi
        if [ "$wk_take" = 1 ]; then
            rl_7d=$wk_cache_pct
            [ -n "$wk_cache_epoch" ] && rl_7d_reset=$wk_cache_epoch
        fi
    fi
    render_windows rl_segment "$rl_5h" "$rl_5h_reset" "$rl_7d" "$rl_7d_reset"
    if [ -n "$rl_fable" ]; then
        pct_color c "$rl_fable"
        crit_mark mf "$rl_fable"
        rl_segment="$rl_segment ${label_c:-$gray}fable: ${reset}${c}${mf:+$bold}${rl_fable}%${mf}${reset}"
    fi
    # Extra usage (the plan's paid overflow) beside the fable cap, from the same
    # cached oauth/usage body. The jq predicates copy claude-usage's
    # extra_usage_field() — its semantic owner; the cache is the shared artifact,
    # and the two readers must not drift. Red "off" at a maxed week for the two
    # shapes the gate (--ok) reports extra=off there: spend_limit_reached, or a
    # disabled_reason while the add-on is not enabled — enabled + reason + under
    # the limit passes the gate, so it shows the balance, not off. The gate also
    # reports extra=off below a maxed week (the 75% reserve) and for disabled
    # without a reason; this display intentionally renders those as absent or
    # money-only. Otherwise shown only while extra usage is on and the week is
    # maxed or anything was spent: dollars left of the budget — SYG_EXTRA_USAGE_TOML
    # (a toml with bought_usd and optional used_usd_at_anchor, re-read on every
    # render) when it parses, else SYG_EXTRA_USAGE_BUDGET_USD — red "over" past
    # it, dollars used without either. A parse
    # failure loses only this segment. Opt-out: SYG_STATUSLINE_EXTRA_USAGE=0
    # never renders it.
    ex_seg=""
    if [ "${SYG_STATUSLINE_EXTRA_USAGE:-}" != 0 ]; then
        ex_week_maxed=0
        [ -n "$rl_7d" ] && [ "$rl_7d" -ge 100 ] 2>/dev/null && ex_week_maxed=1
        if [ "$ex_week_maxed" = 1 ] && { [ "$ex_lim" = true ] || { [ "$ex_enabled" != true ] && [ "$ex_reason" = true ]; }; }; then
            ex_seg="${label_c:-$gray}extra: ${reset}${red}off${reset}"
        elif [ "$ex_enabled" = true ] && [ "$ex_lim_ok" = true ]; then
            # Budget: SYG_EXTRA_USAGE_TOML first — a toml with `bought_usd = N` and
            # optional `used_usd_at_anchor = M`, read fresh on every render because
            # the launch-baked env goes stale when the budget changes under running
            # sessions; the toml is the live figure. Both numbers must match the
            # same LC_ALL=C numeric rule as the env fallback, and a bad one
            # invalidates the source; the first VALID value of each key wins.
            # Anything invalid, or a set-but-missing file,
            # falls through to SYG_EXTRA_USAGE_BUDGET_USD exactly as before. One
            # awk pass, no network: this runs on every prompt tick. The gate in
            # claude-usage also honours SYG_EXTRA_USAGE_BUDGET_CMD, which this render
            # does not run because it fires on every prompt tick.
            ex_budget="" ex_anchor=0 ex_tb="" ex_ta=""
            if [ -n "${SYG_EXTRA_USAGE_TOML:-}" ] && [ -f "$SYG_EXTRA_USAGE_TOML" ]; then
                eval "$(LC_ALL=C awk '
                    /^[[:space:]]*bought_usd[[:space:]]*=/ {
                        v = $0
                        sub(/^[[:space:]]*bought_usd[[:space:]]*=[[:space:]]*/, "", v)
                        sub(/[[:space:]]*#.*$/, "", v)
                        sub(/[[:space:]]+$/, "", v)
                        if (v ~ /^[0-9]+([.][0-9]+)?$/ && ex_tb == "") ex_tb = v
                    }
                    /^[[:space:]]*used_usd_at_anchor[[:space:]]*=/ {
                        v = $0
                        sub(/^[[:space:]]*used_usd_at_anchor[[:space:]]*=[[:space:]]*/, "", v)
                        sub(/[[:space:]]*#.*$/, "", v)
                        sub(/[[:space:]]+$/, "", v)
                        if (v !~ /^[0-9]+([.][0-9]+)?$/) ex_bad = 1
                        else if (ex_ta == "") ex_ta = v
                    }
                    END {
                        if (ex_tb != "" && !ex_bad) {
                            print "ex_tb=" ex_tb
                            if (ex_ta != "") print "ex_ta=" ex_ta
                        }
                    }' "$SYG_EXTRA_USAGE_TOML" 2>/dev/null)"
                # The anchor only ever rides a toml budget: the env has no anchor concept.
                if [ -n "$ex_tb" ]; then
                    ex_budget=$ex_tb
                    [ -n "$ex_ta" ] && ex_anchor=$ex_ta
                fi
            fi
            if [ -z "$ex_budget" ]; then
                # A valid number under LC_ALL=C; anything else counts as unset.
                [ -n "${SYG_EXTRA_USAGE_BUDGET_USD:-}" ] \
                    && LC_ALL=C awk -v b="$SYG_EXTRA_USAGE_BUDGET_USD" 'BEGIN{exit !(b ~ /^[0-9]+([.][0-9]+)?$/)}' \
                    && ex_budget=$SYG_EXTRA_USAGE_BUDGET_USD
            fi
            # A stale anchor — the API reporting less than used_usd_at_anchor —
            # means the toml needs re-anchoring. The file's own consumer refuses
            # in that state rather than compute a nonsense remaining, and so
            # does this render: the budget drops to the used-only shape instead
            # of showing more left than was bought. Only an anchor actually read
            # from the toml can go stale; the env budget has no anchor concept.
            if [ -n "$ex_ta" ] \
                && LC_ALL=C awk -v u="$ex_used" -v a="$ex_anchor" 'BEGIN{exit !(u < a)}'; then
                ex_budget=""
            fi
            # One arithmetic awk for the whole segment: has-spend, and with a budget
            # the shape too — `over <fig>` past it, `left <pct> <fig>` under it; bash
            # parses the fields. With a budget, u is spend since the anchor: the
            # anchor file's own consumer computes remaining as
            # bought_usd - (used - used_usd_at_anchor), so that delta is what the
            # budget math sees (default anchor 0). has-spend stays the raw API
            # figure — spend happened or it did not, whatever the anchor says.
            # Without a budget it only reports spend; the used figure is the
            # printf below.
            ex_hs="" ex_shape="" ex_a="" ex_b=""
            read -r ex_hs ex_shape ex_a ex_b <<< "$(LC_ALL=C awk -v u="$ex_used" -v a="$ex_anchor" -v b="${ex_budget:-}" 'BEGIN{
                hs = (u > 0) ? "spend" : "nospend"
                if (b == "") { print hs; exit }
                u -= a
                if (u > b) printf "%s over %.2f\n", hs, u - b
                else printf "%s left %d %.2f\n", hs, (b > 0) ? u * 100 / b + 0.5 : 0, (b - u > 0) ? b - u : 0
            }')"
            ex_has_spend=0
            [ "$ex_hs" = spend ] && ex_has_spend=1
            if [ "$ex_week_maxed" = 1 ] || [ "$ex_has_spend" = 1 ]; then
                if [ -n "$ex_budget" ] && [ "$ex_shape" = over ]; then
                    ex_seg="${label_c:-$gray}extra: ${reset}${red}over \$${ex_a}${reset}"
                elif [ -n "$ex_budget" ]; then
                    pct_color ex_c "$ex_a"
                    ex_seg="${label_c:-$gray}extra: ${reset}${ex_c}\$${ex_b} left${reset}"
                else
                    LC_ALL=C printf -v ex_fig '%.2f' "$ex_used"
                    ex_seg="${label_c:-$gray}extra: ${reset}${gray}\$${ex_fig} used${reset}"
                fi
            fi
        fi
    fi
    # Prepend, not append: the line truncates on the right on a narrow (phone)
    # render, and the extra figure is what a maxed-week owner is watching — it
    # must survive ahead of the plan windows. ex_seg is empty unless the week is
    # maxed or anything was spent, so quiet days render byte-identically.
    [ -n "$ex_seg" ] && rl_segment="$ex_seg $rl_segment"
    output="$output${sep}${anth_brand}${anth_plan_label}${reset} ${rl_segment}"
}
