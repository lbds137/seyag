#!/bin/bash
# Fixture check for plugins/seyag/bin/week-burn-window, the reference helper for
# CLAUDE_USAGE_WEEK_RESERVE_CMD: it prints 99 once the time to the weekly reset fits inside the
# burn window (rate from the readings log's slope, every computed rate floored at the 1 %/h
# capacity default, plus a margin), and the hold reserve — CLAUDE_USAGE_WEEK_RESERVE when that
# is an integer 1-99, else 75 — on every other decided path (far reset, no log, unparsable or
# stale readings with no fresh .last fetch record, a future-dated latest row, out-of-range
# floats like 1e999 or a NaN weekly_pct, no usable rate, past or missing reset, week >= 100),
# quietly and with exit 0. A set-but-invalid SYG_WEEK_BURN_* override — including one too long
# to do arithmetic on — is
# crash-class: exit 1, nothing on stdout. Fixture readings live under a probe-local
# XDG_STATE_HOME and the clock is pinned with SYG_WEEK_BURN_NOW, so the real state log and the
# real time are never touched (the .last fixtures are content writes carrying the fetch epoch,
# the same way); host-set SYG_WEEK_BURN_NOW / SYG_WEEK_BURN_RATE / SYG_WEEK_BURN_MARGIN_MIN /
# CLAUDE_USAGE_WEEK_RESERVE are cleared, since rows that need them set their own.
# Caller mode (any arguments: `lane` rows, the last block): the caller's own --ceiling, --rate,
# --week, --reset, --read-at, --cap, --margin-min, --stale-min and --times, checked at the test
# clock T against the burn-state rules: exit 0 with "CAP STATE [START LIFT]", exit 2 with the
# reason on stderr for a bad value, and no log-mode knob applied. The Python function
# burn_state (plugins/seyag/lib/week_burn.py) is compared with the command on a grid of values.
# Usage: tests/week-burn-window.probe.sh   (from anywhere)

set -uo pipefail
export SYG_CONFIG=0
# Hermetic against the host: machine deployments legitimately set these knobs (a capacity
# floor or rate override while a slope fix ships, a NOW for a paused clock), so clear what the
# rows don't set themselves — a host-exported NOW would also redden the crash-class rows with
# the wrong stderr message (the binary validates NOW first).
unset SYG_WEEK_BURN_NOW SYG_WEEK_BURN_RATE SYG_WEEK_BURN_MARGIN_MIN CLAUDE_USAGE_WEEK_RESERVE
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/deep-line-row.sh
. "$REPO/tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }
WW=${WW_BIN:-"$REPO/plugins/seyag/bin/week-burn-window"}
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/state/claude-usage"
log="$tmp/state/claude-usage/readings.jsonl"
T=1790400000 # fixture clock; every row's epoch and reset are written relative to it

rd() { printf '{"epoch":%s,"five_hour_pct":0,"weekly_pct":%s,"weekly_resets_at":%s,"ts":"fixture"}\n' "$1" "$2" "$3"; }

# ww <stdout want> <label> [VAR=v ...]: run the helper against the fixture state at the test
# clock; every decided path must print exactly one integer and exit 0.
ww() {
    local want=$1 label=$2; shift 2
    out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$@" "$WW"); rc=$?
    [ "$rc" = 0 ] && [ "$out" = "$want" ] && ok "$label (got $out)" || bad "$label: rc=$rc out=[$out] want=[$want]"
}

# burn fixture: week 80->90 over 2 h (slope 5 %/h), reset inside the burn window
# (100-90)/5 h + 30 min = 9000 s for the default margin.
{ rd $((T - 7200)) 80 $((T + 5400)); rd $((T - 3600)) 85 $((T + 5400)); rd "$T" 90 $((T + 5400)); } > "$log"
ww 99 "burn-on: converging week near the reset prints 99"

{ rd $((T - 7200)) 80 $((T + 20000)); rd $((T - 3600)) 85 $((T + 20000)); rd "$T" 90 $((T + 20000)); } > "$log"
ww 75 "hold-when-far: reset 20000s out sits beyond the 9000s window"

rm -f "$log"
ww 75 "no log: holds at the default 75"

: > "$log"
ww 75 "empty log: no parsable rows holds"

{ echo 'not json at all'; echo '{"epoch":"x"}'; echo '[]'; rd $((T - 3600)) 85 $((T + 20000)); echo '{"epoch":1}'; rd "$T" 90 $((T + 20000)); } > "$log"
ww 75 "mixed parsable/unparsable: garbage skipped, parsable rows hold (far reset)"

{ echo 'garbage first'; rd $((T - 7200)) 80 $((T + 5400)); echo '{"weekly_pct":90}'; rd $((T - 3600)) 85 $((T + 5400)); rd "$T" 90 $((T + 5400)); } > "$log"
ww 99 "mixed parsable/unparsable: garbage skipped, parsable rows still burn"

# Out-of-range floats parse as JSON (1e999 -> inf) but crash int() with OverflowError outside
# the skip/keep tuples: they must degrade like any other untrusted row — hold quietly, exit 0,
# nothing on stderr, never a traceback.
{ printf '{"epoch":1e999,"five_hour_pct":0,"weekly_pct":90,"weekly_resets_at":%s,"ts":"fixture"}\n' "$((T + 5400))"; } > "$log"
out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW" 2>"$tmp/err"); rc=$?
[ $rc = 0 ] && [ "$out" = 75 ] && [ ! -s "$tmp/err" ] \
    && ok "epoch 1e999 (inf): the row is skipped, no parsable rows holds quietly" \
    || bad "epoch 1e999: rc=$rc out=[$out] err=[$(cat "$tmp/err")]"
{ printf '{"epoch":%s,"five_hour_pct":0,"weekly_pct":90,"weekly_resets_at":1e999,"ts":"fixture"}\n' "$T"; } > "$log"
out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW" 2>"$tmp/err"); rc=$?
[ $rc = 0 ] && [ "$out" = 75 ] && [ ! -s "$tmp/err" ] \
    && ok "weekly_resets_at 1e999 (inf): the row is kept with the reset unknown, holds quietly" \
    || bad "weekly_resets_at 1e999: rc=$rc out=[$out] err=[$(cat "$tmp/err")]"
{ printf '{"epoch":%s,"five_hour_pct":0,"weekly_pct":NaN,"weekly_resets_at":%s,"ts":"fixture"}\n' "$T" "$((T + 5400))"; } > "$log"
out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW" 2>"$tmp/err"); rc=$?
[ $rc = 0 ] && [ "$out" = 75 ] && [ ! -s "$tmp/err" ] \
    && ok "weekly_pct NaN on the latest row: non-finite drops the row, holds quietly" \
    || bad "weekly_pct NaN: rc=$rc out=[$out] err=[$(cat "$tmp/err")]"

{ rd $((T - 25200)) 90 $((T + 5400)); } > "$log"
ww 75 "stale latest row (7 h old): holds"
# A latest row dated ahead of the clock is untrusted skew: never burn on it. Both rows sit in
# the slope window (span 13200 s, rate 2.73 %/h, window 15000 s), so absent the future guard
# the reset at 14900 s would burn — the row pins the guard, not the arithmetic.
{ rd $((T - 7200)) 80 $((T + 14900)); rd $((T + 6000)) 90 $((T + 14900)); } > "$log"
ww 75 "future-dated latest row (now + 100 min): untrusted clock skew holds despite the reset inside the slope window"

{ rd $((T - 7200)) 80 $((T + 33000)); rd "$T" 90 $((T + 33000)); } > "$log"
ww 75 "SYG_WEEK_BURN_RATE unset: slope 5 %/h window (9000s) < 33000s to reset, holds"
ww 99 "SYG_WEEK_BURN_RATE=0.1 slows the window past the reset and flips to burn" SYG_WEEK_BURN_RATE=0.1

# The override is taken as given — never floored (the > 100 clamp still applies). This row
# discriminates the property: at 0.5 %/h the window is (100-90)/0.5 h + 30 min = 73800 s, over
# the 50000 s reset (burns), while floored at 1 %/h it would be 37800 s, under it (holds) — the
# 0.1 row above cannot see the floor, since its override burns either way, so dropping the
# rate_ov-is-None guard flips only this row.
{ rd $((T - 7200)) 80 $((T + 50000)); rd "$T" 90 $((T + 50000)); } > "$log"
ww 99 "SYG_WEEK_BURN_RATE=0.5 (sub-floor): override taken as given, never floored — window 73800s covers the reset 50000s out, burns" SYG_WEEK_BURN_RATE=0.5

# The slope needs its window: fewer than 2 rows in it, or fewer than 30 min between the window's
# first and last row, is no usable rate — hold, even with a valid reset already inside where a
# guessed window would fall. (Rows (a)-(c) pin this guard: bypassed, (a)/(c) divide by zero and
# (b) burns on a 600 s span.)
{ rd "$T" 90 $((T + 5400)); } > "$log"
ww 75 "(a) one fresh row, no other row in the 6 h slope window: holds"

{ rd $((T - 600)) 80 $((T + 2000)); rd "$T" 90 $((T + 2000)); } > "$log"
ww 75 "(b) two fresh rows spanning 600 s < 1800 s: holds despite the reset inside a guessed window"

{ rd $((T - 25000)) 80 $((T + 20000)); rd "$T" 90 $((T + 5400)); } > "$log"
ww 75 "(c) latest row fresh but every other row older than 6 h: the slope window holds one row"

{ rd $((T - 7200)) 80 $((T + 7260)); rd $((T - 3600)) 85 $((T + 7260)); rd "$T" 90 $((T + 7260)); } > "$log"
ww 75 "SYG_WEEK_BURN_MARGIN_MIN=0 shrinks the window to 7200s: reset 7260s out holds" SYG_WEEK_BURN_MARGIN_MIN=0
ww 99 "SYG_WEEK_BURN_MARGIN_MIN=30 (default) covers the same reset" SYG_WEEK_BURN_MARGIN_MIN=30

# Boundary: reset exactly at the window (9000 s at week 90, slope 5 %/h, margin 30 min): <= burns.
{ rd $((T - 7200)) 80 $((T + 9000)); rd $((T - 3600)) 85 $((T + 9000)); rd "$T" 90 $((T + 9000)); } > "$log"
ww 99 "boundary: time-to-reset exactly the window burns (<="

# A raw slope above 100 %/h clamps to 100 before the window arithmetic; the >100 branch must
# still decide, never hold. This fixture's raw slope is 110 %/h (week 40->95 over 30 min):
# clamped the window is 1980 s, unclamped it would be ~1964 s — the reset at 1800 s burns under
# BOTH, so the verdict is invariant to the clamp's exact value and the row pins the clamp path
# (a >100 rate decides), not the burn arithmetic.
{ rd $((T - 1800)) 40 $((T + 1800)); rd "$T" 95 $((T + 1800)); } > "$log"
ww 99 "raw slope 110 %/h clamps to 100: reset 1800 s out sits inside both windows, burns"

# A flat or falling rate is not spending the tail, so the window is computed at RATE_FLOOR —
# the capacity default, so the parked tail still burns once the reset is close enough. This
# row's slope is -2.5 %/h over 2 h; floored at 1 %/h, the window is 55800 s ((100-85)/1 h +
# 30 min).
{ rd $((T - 7200)) 90 $((T + 1000)); rd "$T" 85 $((T + 1000)); } > "$log"
ww 99 "rate <= 0 (falling week): the floored window (55800s) covers the reset 1000s out, burns"

# The genuinely parked meter: log_reading dedupes identical readings, so an unmoved meter
# writes NO new rows and the fetch record ($log.last) is what keeps moving. The log then holds
# a single old row — fewer than 2 in the 6 h slope window — while the fresh fetch proves the
# meters were just read: a flat reading, and the window is computed at the floor. Week 90
# floors to a 37800 s window ((100-90)/1 h + 30 min); both paired resets (73000 s, 74600 s)
# now sit far beyond it, so the pair pins the DECISION: the .last fetch epoch gets the 7 h-old
# row past the stale check and the < 2-rows floor path answers — floored, a far reset holds
# instead of burning on a stretched window. Drop the .last fix and both rows hold on the stale
# guard instead. These pair rows pin the hold side only; the two rows below pin the two parked
# branches' burn sides (the falling-week row pins the >= 2-rows slope branch, not these).
rm -f "$log.last"
{ rd $((T - 25200)) 90 $((T + 73000)); } > "$log"
printf '%s\n' "$T" > "$log.last"
ww 75 "parked meter: one 7 h-old row, .last fetched now, reset 73000s out beyond the 37800s floored window (floor 1.0), holds"
{ rd $((T - 25200)) 90 $((T + 74600)); } > "$log"
printf '%s\n' "$T" > "$log.last"
ww 75 "parked meter: same shape, reset 74600s out also beyond the 37800s floored window, holds"
# Burn side of the EMPTY-window parked branch: no row at all inside the 6 h slope window (the
# single row is 7 h old), fresh .last fetch — the branch reads flat and the floored window
# (37800 s at week 90) covers the reset 37000 s out — burns. A branch substituted with a hold
# flips this row.
{ rd $((T - 25200)) 90 $((T + 37000)); } > "$log"
printf '%s\n' "$T" > "$log.last"
ww 99 "parked meter, empty slope window: one 7 h-old row, .last fetched now, floored window (37800s) covers the reset 37000s out, burns"
# Burn side of the ONE-in-window-row parked branch: the climb stopped 3 h ago (85->90 then
# nothing), so only the 3 h-old row sits in the slope window and ONLY the fresh .last fetch
# gets it past the stale check — the branch reads flat and the floored window covers the
# 37000 s reset — burns.
{ rd $((T - 25200)) 85 $((T + 37000)); rd $((T - 10800)) 90 $((T + 37000)); } > "$log"
printf '%s\n' "$T" > "$log.last"
ww 99 "parked meter, one row in the slope window: climb stopped 3 h ago, .last fetched now, floored window (37800s) covers the reset 37000s out, burns"
rm -f "$log.last"

# Freshness has a second source: the fetch record .last is rewritten on every refresh, dedupe
# or not, so a parked meter's readings can go quiet while the fetch stays recent. A climb that
# stopped 3 h ago (85->90, then nothing): the latest row is past STALE_MAX_S, so ONLY the .last
# fetch epoch gets it past the stale check, and with the older row 7 h back the slope window
# holds one row, so ONLY the < 2-rows floor path answers it. Floored at 1 %/h the window is
# 37800 s, short of the 73000 s reset — a hold (at the 0.5 floor this same shape burned); drop
# the .last fix and this row holds on the stale guard instead.
{ rd $((T - 25200)) 85 $((T + 73000)); rd $((T - 10800)) 90 $((T + 73000)); } > "$log"
printf '%s\n' "$T" > "$log.last"
ww 75 "latest row 3 h old but .last fetched now: the fetch record keeps the reading decidable, floored window (37800s) short of the 73000s reset, holds"
# The degraded side of the same shape: no fetch record at all (both freshness sources stale) —
# the stale hold, never a guess. Same log as the row above, .last removed: the only difference.
rm -f "$log.last"
ww 75 "latest row 3 h old and .last missing: stale row with no fetch record, holds"
rm -f "$log.last"

# The fresh-endpoint slope: a fresh fetch record substitutes now for the latest row's epoch.
# A climb 80->90 that stopped 30 min ago (rows 5.5 h and 5 h old): pre-fix the slope spanned
# the two rows (1800 s, 20 %/h, window 1 h < the 20000 s reset) and held; post-fix the span
# runs to now (19800 s, ~1.82 %/h, window ~6 h) and the reset fits — burns.
{ rd $((T - 19800)) 80 $((T + 20000)); rd $((T - 18000)) 90 $((T + 20000)); } > "$log"
printf '%s\n' "$T" > "$log.last"
ww 99 "parked-after-climb: fresh fetch makes the slope's endpoint now (span 5.5 h, rate ~1.82 %/h, window ~6 h), reset 20000s out burns"
rm -f "$log.last"

# The live failure shape this floor exists for: a meter held under a gate crawls (80->81 over
# ~4 h — the hold suppresses the rate it measures), so the fresh-endpoint decay rate is a tiny
# positive ~0.17 %/h (readings -5.76 h and -1.86 h, mirroring the deck's live example). Nothing
# must burn on that slope: floored at the 1 %/h capacity default the window is 19.5 h, and the
# reset 77 h out (the live case) holds — pre-floor the ~110 h decay window swallowed it and the
# burn printed ~3 days early.
{ rd $((T - 20736)) 80 $((T + 277200)); rd $((T - 6696)) 81 $((T + 277200)); } > "$log"
printf '%s\n' "$T" > "$log.last"
ww 75 "held meter, tiny positive decay rate ~0.17 %/h: floored window 19.5h, reset 77h out holds (the burn-days-early class)"
rm -f "$log.last"

# The freshness read is the record's CONTENT (the fetch epoch), not its mtime. Both rows put
# the reset at 37000 s, 800 s INSIDE the 37800 s floored window, so each leg decides the verdict:
# (a) content says fetched now, mtime a day old — the content leg decides: the reading reaches
# the floor path and the floored window covers the 37000 s reset — burns. A mutant reading
# .last's mtime instead holds 75 on the stale guard.
rm -f "$log.last"
{ rd $((T - 25200)) 90 $((T + 37000)); } > "$log"
printf '%s\n' "$T" > "$log.last"
touch -d "@$((T - 100000))" "$log.last"
ww 99 "content freshness: .last content fetched now but mtime a day old — content leg wins, the floored window (37800s) covers the reset 37000s out, burns"
# (b) content unparsable, mtime fresh — the epoch is unread, so the fetch counts stale and the
# stale row holds; the inverse of (a): the mtime world would burn 99 here on the fresh-mtime
# parked path, so this row is what pins content-over-mtime from the other side.
printf 'garbage\n' > "$log.last"
touch -d "@$T" "$log.last"
ww 75 "unparsable .last content: fresh mtime does not save it — fetch unread, stale row holds (the mtime world would burn on the 37000s reset)"
rm -f "$log.last"

{ rd $((T - 3600)) 99 $((T + 1800)); rd "$T" 100 $((T + 1800)); } > "$log"
ww 75 "week 100: holds even with the reset inside the (empty-tail) window"

{ rd $((T - 7200)) 80 $((T - 100)); rd $((T - 3600)) 85 $((T - 100)); rd "$T" 90 $((T - 100)); } > "$log"
ww 75 "reset already past: holds"

{ printf '{"epoch":%s,"weekly_pct":90}\n' "$T"; } > "$log"
ww 75 "weekly_resets_at missing: holds"

# A null weekly_resets_at keeps the row (usage-sweep's reader convention) with the reset
# unknown. The row's presence matters: drop it and the two earlier rows (span exactly 1800 s,
# slope 30 %/h, window 600 s + 1800 s margin) would burn on the 2400 s reset instead.
{ rd $((T - 3600)) 80 $((T + 2400)); rd $((T - 1800)) 95 $((T + 2400)); \
  printf '{"epoch":%s,"five_hour_pct":0,"weekly_pct":90,"weekly_resets_at":null,"ts":"fixture"}\n' "$T"; } > "$log"
ww 75 "null weekly_resets_at on the latest row: row kept, reset unknown, holds"

{ rd $((T - 7200)) 80 $((T + 20000)); rd $((T - 3600)) 85 $((T + 20000)); rd "$T" 90 $((T + 20000)); } > "$log"
ww 82 "hold value follows CLAUDE_USAGE_WEEK_RESERVE=82" CLAUDE_USAGE_WEEK_RESERVE=82
ww 75 "hold value ignores a non-integer CLAUDE_USAGE_WEEK_RESERVE=abc" CLAUDE_USAGE_WEEK_RESERVE=abc

out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW=abc "$WW" 2>"$tmp/err"); rc=$?
[ $rc = 1 ] && [ -z "$out" ] && grep -q "SYG_WEEK_BURN_NOW='abc' is not an epoch" "$tmp/err" \
    && ok "set-but-invalid SYG_WEEK_BURN_NOW: crash-class exit 1, nothing on stdout" \
    || bad "SYG_WEEK_BURN_NOW=abc: rc=$rc out=[$out] err=[$(cat "$tmp/err")]"
out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" SYG_WEEK_BURN_RATE=lots "$WW" 2>"$tmp/err"); rc=$?
[ $rc = 1 ] && [ -z "$out" ] && grep -q "SYG_WEEK_BURN_RATE='lots' is not a number" "$tmp/err" \
    && ok "set-but-invalid SYG_WEEK_BURN_RATE: crash-class exit 1, nothing on stdout" \
    || bad "SYG_WEEK_BURN_RATE=lots: rc=$rc out=[$out] err=[$(cat "$tmp/err")]"
out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" SYG_WEEK_BURN_RATE=0 "$WW" 2>"$tmp/err"); rc=$?
[ $rc = 1 ] && [ -z "$out" ] && grep -q "SYG_WEEK_BURN_RATE='0' is not > 0" "$tmp/err" \
    && ok "SYG_WEEK_BURN_RATE=0 (numeric, not > 0): crash-class exit 1" \
    || bad "SYG_WEEK_BURN_RATE=0: rc=$rc out=[$out] err=[$(cat "$tmp/err")]"
out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" SYG_WEEK_BURN_MARGIN_MIN=-5 "$WW" 2>"$tmp/err"); rc=$?
[ $rc = 1 ] && [ -z "$out" ] && grep -q "SYG_WEEK_BURN_MARGIN_MIN='-5' is not an integer >= 0" "$tmp/err" \
    && ok "set-but-invalid SYG_WEEK_BURN_MARGIN_MIN: crash-class exit 1" \
    || bad "SYG_WEEK_BURN_MARGIN_MIN=-5: rc=$rc out=[$out] err=[$(cat "$tmp/err")]"

out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW=123456789012345678901234567890 "$WW" 2>"$tmp/err"); rc=$?
[ $rc = 1 ] && [ -z "$out" ] && grep -q "SYG_WEEK_BURN_NOW='123456789012345678901234567890' is not an epoch" "$tmp/err" \
    && ok "30-digit SYG_WEEK_BURN_NOW (past bash arithmetic): crash-class exit 1, nothing on stdout" \
    || bad "30-digit NOW: rc=$rc out=[$out] err=[$(cat "$tmp/err")]"
out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" SYG_WEEK_BURN_MARGIN_MIN=123456789012345678901234567890 "$WW" 2>"$tmp/err"); rc=$?
[ $rc = 1 ] && [ -z "$out" ] && grep -q "SYG_WEEK_BURN_MARGIN_MIN='123456789012345678901234567890' is not an integer >= 0" "$tmp/err" \
    && ok "30-digit SYG_WEEK_BURN_MARGIN_MIN (past bash arithmetic): crash-class exit 1" \
    || bad "30-digit MARGIN: rc=$rc out=[$out] err=[$(cat "$tmp/err")]"

# config.toml sets syg_week_burn_rate=10 and syg_week_burn_margin_min=60:
# slope 20 %/h + default 30m margin gives 3600s window (< 6000s -> 75), while
# rate 10 + margin 60 gives 7200s window (>= 6000s -> 99); env SYG_WEEK_BURN_RATE=20 overrides back to 75.
{ rd $((T - 3600)) 70 $((T + 6000)); rd "$T" 90 $((T + 6000)); } > "$log"
mkdir -p "$tmp/cfg-xdg/seyag" "$tmp/cfg-proj"
printf 'syg_week_burn_rate = 10\nsyg_week_burn_margin_min = 60\n' >"$tmp/cfg-xdg/seyag/config.toml"
cfg_out=$(env -u SYG_CONFIG -u SYG_WEEK_BURN_RATE -u SYG_WEEK_BURN_MARGIN_MIN \
  XDG_CONFIG_HOME="$tmp/cfg-xdg" CLAUDE_PROJECT_DIR="$tmp/cfg-proj" \
  XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW"); cfg_rc=$?
env_out=$(env -u SYG_CONFIG -u SYG_WEEK_BURN_MARGIN_MIN SYG_WEEK_BURN_RATE=20 \
  XDG_CONFIG_HOME="$tmp/cfg-xdg" CLAUDE_PROJECT_DIR="$tmp/cfg-proj" \
  XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW"); env_rc=$?
[ "$cfg_rc" = 0 ] && [ "$cfg_out" = 99 ] && [ "$env_rc" = 0 ] && [ "$env_out" = 75 ] \
    && ok "config.toml sets syg_week_burn_rate=10 and syg_week_burn_margin_min=60 (99) and env rate overrides (75)" \
    || bad "config.toml week-burn-window: cfg(rc=$cfg_rc out=[$cfg_out]) env(rc=$env_rc out=[$env_out])"

# ---- Caller mode (lane). Base lane: ceiling 98, rate 4, margin 30 min, read at T, week 80, cap
# 90: start is reset - 18000 and lift is reset - 9000. Each row is one group; lane_check records
# a mismatch in lane_fail and lane_end prints the row's one line.
lane_fail=0
lane_check() {  # <want stdout> <flags...>: one run at the test clock; a mismatch marks the row
    local want=$1 out rc err
    shift
    out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW" "$@" 2>"$tmp/err"); rc=$?
    err=$(cat "$tmp/err")
    if [ "$rc" = 0 ] && [ "$out" = "$want" ] && [ -z "$err" ]; then return 0; fi
    lane_fail=1
    echo "  detail: [$*] rc=$rc out=[$out] want=[$want] err=[$err]"
}
lane_err() {  # <needle> <flags...>: exit 2, nothing on stdout, the error line (not the usage text, which lists every flag) names the needle
    local needle=$1 out rc
    shift
    out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW" "$@" 2>"$tmp/err"); rc=$?
    if [ "$rc" = 2 ] && [ -z "$out" ] && grep -q -- "^week-burn-window: error:.*$needle" "$tmp/err"; then return 0; fi
    lane_fail=1
    echo "  detail: [$*] rc=$rc out=[$out] needle=[$needle] err=[$(cat "$tmp/err")]"
}
lane_msg() {  # <message> <flags...>: exit 2, nothing on stdout, and stderr holds the line "week-burn-window: error: <message>" whole
    local want=$1 out rc
    shift
    out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW" "$@" 2>"$tmp/err"); rc=$?
    if [ "$rc" = 2 ] && [ -z "$out" ] && grep -qxF -- "week-burn-window: error: $want" "$tmp/err"; then return 0; fi
    lane_fail=1
    echo "  detail: [$*] rc=$rc out=[$out] want=[$want] err=[$(cat "$tmp/err")]"
}
lane_end() {  # <label>: the row's one line
    if [ "$lane_fail" = 0 ]; then ok "$1"; else bad "$1"; fi
    lane_fail=0
}
B=(--ceiling 98 --rate 4 --margin-min 30 --read-at "$T")

lane_check "90 hold $((T+2000)) $((T+11000))" "${B[@]}" --week 80 --cap 90 --reset $((T+20000)) --times
lane_end "lane: before the start the cap holds, and both times are given"

lane_check "90 burning $((T-8000)) $((T+1000))" "${B[@]}" --week 80 --cap 90 --reset $((T+10000)) --times
lane_end "lane: between start and lift it burns under the normal cap"

lane_check "98 burning" "${B[@]}" --week 80 --cap 90 --reset $((T+9000))
lane_check "90 burning" "${B[@]}" --week 80 --cap 90 --reset $((T+9001))
lane_end "lane: the cap gives way to the ceiling at the lift, not a second before"

lane_check "- hold $((T+1)) $((T+1))" "${B[@]}" --week 80 --reset $((T+18001)) --times
lane_check "98 burning" "${B[@]}" --week 80 --reset $((T+18000))
lane_end "lane: with no cap, start and lift are the same time"

lane_check "90 hold $((T+1)) $((T+1))" "${B[@]}" --week 95 --cap 90 --reset $((T+4501)) --times
lane_check "98 burning" "${B[@]}" --week 95 --cap 90 --reset $((T+4500))
lane_end "lane: a week past the cap lifts when it starts"

lane_check "99 burning $((T-17000)) -" "${B[@]}" --week 80 --cap 99 --reset $((T+1000)) --times
lane_end "lane: a cap over the ceiling is never lowered"

lane_check "90 hold - -" "${B[@]}" --week 98 --cap 90 --reset $((T+60)) --times
lane_check "90 hold - -" "${B[@]}" --week 99 --cap 90 --reset $((T+60)) --times
lane_end "lane: a week at or past the ceiling never burns"

lane_check "98 burning" --ceiling 98 --rate 7 --margin-min 0 --read-at "$T" --week 97 --reset $((T+514))
lane_check "- hold" --ceiling 98 --rate 7 --margin-min 0 --read-at "$T" --week 97 --reset $((T+515))
lane_end "lane: a window with a fraction of a second opens on the whole second inside it"

lane_check "90 hold - -" --ceiling 98 --rate 4 --margin-min 30 --week 80 --cap 90 --reset $((T+1000)) --times
lane_check "90 hold - -" --ceiling 98 --rate 4 --margin-min 30 --week 80 --cap 90 --reset $((T+1000)) --read-at $((T-7201)) --times
lane_check "90 hold - -" --ceiling 98 --rate 4 --margin-min 30 --week 80 --cap 90 --reset $((T+1000)) --read-at $((T+301)) --times
lane_check "98 burning" --ceiling 98 --rate 4 --margin-min 30 --week 80 --cap 90 --reset $((T+1000)) --read-at $((T-7200))
lane_check "98 burning" --ceiling 98 --rate 4 --margin-min 30 --week 80 --cap 90 --reset $((T+1000)) --read-at $((T+300))
lane_check "98 burning" --ceiling 98 --rate 4 --margin-min 30 --week 80 --cap 90 --reset $((T+1000)) --read-at $((T-7201)) --stale-min 121
lane_end "lane: a missing, stale or future reading never burns"

L=(--ceiling 98 --rate 4 --margin-min 30 --read-at "$T" --cap 90 --times)
lane_check "90 hold - -" "${L[@]}" --week 80 --reset ""
lane_check "90 hold - -" "${L[@]}" --week 80 --reset -
lane_check "90 hold - -" "${L[@]}" --week 80 --reset 0
lane_check "90 hold - -" "${L[@]}" --week 80 --reset "$T"
lane_check "90 hold - -" "${L[@]}" --week 80 --reset $((T-1))
lane_check "90 hold - -" "${L[@]}" --week 80
lane_check "90 hold - -" "${L[@]}" --week "" --reset $((T+1000))
lane_check "90 hold - -" "${L[@]}" --week - --reset $((T+1000))
lane_check "90 hold - -" --ceiling 98 --rate 4 --margin-min 30 --read-at "$T" --cap 90 --reset $((T+1000)) --times
lane_end "lane: an unknown or past reset, or an unknown week, never burns"

stamp=$(date -u -d @$((T+20000)) +%Y-%m-%dT%H:%M:%SZ)
lane_check "90 hold $((T+2000)) $((T+11000))" "${B[@]}" --week 80 --cap 90 --reset "$stamp" --times
lane_end "lane: a UTC stamp reads the same as its epoch"

out=$(env SYG_WEEK_BURN_RATE=lots SYG_WEEK_BURN_MARGIN_MIN=-5 CLAUDE_USAGE_WEEK_RESERVE=50 \
  XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW" "${B[@]}" --week 80 --cap 90 --reset $((T+9000)) 2>"$tmp/err"); rc=$?
[ "$rc" = 0 ] && [ "$out" = "98 burning" ] && [ ! -s "$tmp/err" ] || { lane_fail=1; echo "  detail: rc=$rc out=[$out] err=[$(cat "$tmp/err")]"; }
out=$(env SYG_WEEK_BURN_RATE=0.1 SYG_WEEK_BURN_MARGIN_MIN=600 \
  XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW" "${B[@]}" --week 80 --cap 90 --reset $((T+20000)) 2>"$tmp/err"); rc=$?
[ "$rc" = 0 ] && [ "$out" = "90 hold" ] && [ ! -s "$tmp/err" ] || { lane_fail=1; echo "  detail: rc=$rc out=[$out] err=[$(cat "$tmp/err")]"; }
lane_end "lane: the log mode's settings neither change nor fail it"

L2=(--read-at "$T" --week 80 --cap 90 --reset $((T+20000)))
lane_err ceiling --ceiling 0 --rate 4 "${L2[@]}"
lane_err ceiling --ceiling 101 --rate 4 "${L2[@]}"
lane_err rate --ceiling 98 --rate 0 "${L2[@]}"
lane_err rate --ceiling 98 --rate -1 "${L2[@]}"
lane_err rate --ceiling 98 --rate nan "${L2[@]}"
lane_err margin --ceiling 98 --rate 4 --margin-min -1 "${L2[@]}"
lane_err --stale-min --ceiling 98 --rate 4 --stale-min -1 "${L2[@]}"
lane_err --stale-min --ceiling 98 --rate 4 --stale-min nan "${L2[@]}"
lane_err cap --ceiling 98 --rate 4 --read-at "$T" --week 80 --cap 101 --reset $((T+20000))
lane_err --week --ceiling 98 --rate 4 --read-at "$T" --week abc --cap 90 --reset $((T+20000))
lane_err --reset --ceiling 98 --rate 4 --read-at "$T" --week 80 --cap 90 --reset soon
lane_err --rate --ceiling 98 "${L2[@]}"
lane_err --bogus --ceiling 98 --rate 4 "${L2[@]}" --bogus
lane_end "lane: a bad value is exit 2, named on stderr, nothing on stdout"

lane_err "--ceiling=" --ceiling 0 --rate 4 "${L2[@]}"
lane_err "--rate=" --ceiling 98 --rate 0 "${L2[@]}"
lane_err "--margin-min=" --ceiling 98 --rate 4 --margin-min -1 "${L2[@]}"
lane_err "--cap=" --ceiling 98 --rate 4 --read-at "$T" --week 80 --cap 101 --reset $((T+20000))
lane_err "--week=" "${B[@]}" --week -1 --cap 90 --reset $((T+20000))
lane_end "lane: a refused value is named by its flag"

lane_msg "--rate='-1' must be a finite number > 0" --ceiling 98 --rate -1 "${L2[@]}"
lane_msg "--cap='101' must be - or empty, or a finite number 0-100" --ceiling 98 --rate 4 --read-at "$T" --week 80 --cap 101 --reset $((T+20000))
lane_msg "--stale-min='1e307' must be a finite number >= 0" --ceiling 98 --rate 4 --stale-min 1e307 "${L2[@]}"
lane_msg "--rate='abc' is not a number" --ceiling 98 --rate abc "${L2[@]}"
lane_msg "--rate='-' is not a number" --ceiling 98 --rate - "${L2[@]}"
lane_msg "--week='-1' must be - or empty, or a finite number >= 0" "${B[@]}" --week -1 --cap 90 --reset $((T+20000))
lane_end "lane: a refused value is echoed as it was typed"

# The function and the command agree on a grid: every decided state from burn_state (imported
# with the lib dir on sys.path, which must print nothing) equals the command's line.
cat > "$tmp/agree.py" <<'PY'
import contextlib
import io
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

lib, ww, T = sys.argv[1], sys.argv[2], int(sys.argv[3])
sys.path.insert(0, lib)
buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    from week_burn import burn_state
if buf.getvalue():
    print("import printed:", repr(buf.getvalue()))
    sys.exit(1)
try:
    burn_state(80, T + 1, T, ceiling=0, rate=4)
    print("a ceiling of 0 did not raise")
    sys.exit(1)
except ValueError:
    pass
except BaseException as e:
    print("a ceiling of 0 raised", type(e).__name__)
    sys.exit(1)


def fmt(v):
    if v is None:
        return "-"
    if isinstance(v, float) and v.is_integer():
        return str(int(v))
    return str(v)


env = dict(os.environ, SYG_WEEK_BURN_NOW=str(T))
cases = []
for week in [0, 80, 90, 97.5, 98]:
    for cap in [None, 0, 90, 99]:
        for reset in [T - 1, T + 500, T + 9000, T + 18000, T + 90000]:
            for read in [None, T]:
                if read is None and cap not in (None, 90):
                    continue
                cases.append((week, cap, reset, read))


def check(case):
    week, cap, reset, read = case
    st = burn_state(week, reset, T, ceiling=98, rate=4, margin_min=30, cap=cap, read_at=read)
    want = f"{fmt(st.cap)} {'burning' if st.burning else 'hold'} {fmt(st.start)} {fmt(st.lift)}"
    args = [ww, "--ceiling", "98", "--rate", "4", "--margin-min", "30",
            "--week", str(week), "--reset", str(reset), "--times"]
    if cap is not None:
        args += ["--cap", str(cap)]
    if read is not None:
        args += ["--read-at", str(read)]
    got = subprocess.run(args, env=env, capture_output=True, text=True)
    if got.returncode != 0 or got.stderr or got.stdout != want + "\n":
        return (args, want, got.returncode, got.stdout, got.stderr)
    return None


# Each case starts the command once; four at a time, since one at a time was over half the probe's run.
with ThreadPoolExecutor(max_workers=4) as pool:
    fails = [f for f in pool.map(check, cases) if f is not None]
n = len(cases)
for f in fails[:5]:
    print("mismatch:", f)
print("agree" if not fails else f"{len(fails)} of {n} disagree")
sys.exit(1 if fails else 0)
PY
agree=$(python3 -I -B "$tmp/agree.py" "$REPO/plugins/seyag/lib" "$WW" "$T" 2>&1); agree_rc=$?
if [ "$agree_rc" = 0 ] && [ "$agree" = agree ]; then ok "lane: the command and burn_state agree"; else bad "lane: the command and burn_state agree: rc=$agree_rc $agree"; fi

lane_check "98 burning" --ceiling 98 --rate 1e-320 --margin-min 30 --read-at "$T" --week 80 --cap 90 --reset $((T+20000))
lane_end "lane: a tiny rate burns without a traceback"

lane_check "98 burning 0 0" --ceiling 98 --rate 1e-320 --margin-min 30 --read-at "$T" --week 80 --cap 90 --reset $((T+20000)) --times
lane_end "lane: a tiny rate prints start 0"

lane_err "--week='-1' must be" "${B[@]}" --week -1 --cap 90 --reset $((T+20000))
lane_check "90 hold - -" "${B[@]}" --week nan --cap 90 --reset $((T+20000)) --times
lane_end "lane: a negative week is refused, an unreadable one holds"

lane_check "90 hold - -" "${B[@]}" --week=-inf --cap 90 --reset $((T+20000)) --times
lane_check "90 hold - -" "${B[@]}" --week=inf --cap 90 --reset $((T+20000)) --times
lane_end "lane: an infinite week holds like nan"

hout=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW" --help 2>"$tmp/err"); hrc=$?
hfold=$(tr -s '[:space:]' ' ' <<< "$hout")
if [ "$hrc" = 0 ] && [[ $hfold == *"a call without --read-at never burns"* ]] && [[ $hfold == *"exit 1 for a failure that is not a flag value"* ]]; then
  ok "lane: --help exits 0 and says a call without --read-at never burns"
else bad "lane --help: rc=$hrc err=$(cat "$tmp/err")"; fi

lane_err "arguments are required" bogus
lane_err "unrecognized arguments: bogus" --ceiling 98 --rate 4 --read-at "$T" bogus
lane_end "lane: a bare word is a usage error"

# A copy of the command alone (no lib beside it) names the missing lib file and exits 1, in both modes.
mkdir -p "$tmp/nolib/bin" && cp "$WW" "$tmp/nolib/bin/week-burn-window"
nl_out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$tmp/nolib/bin/week-burn-window" 2>"$tmp/err"); nl_rc=$?
nl_err=$(cat "$tmp/err")
nlc_out=$(env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$tmp/nolib/bin/week-burn-window" "${B[@]}" --week 80 --reset $((T+20000)) 2>"$tmp/err"); nlc_rc=$?
nlc_err=$(cat "$tmp/err")
if [ "$nl_rc" = 1 ] && [ -z "$nl_out" ] && [[ $nl_err == "week-burn-window: lib file not readable: "*"/nolib/lib/week_burn.py" ]] \
  && [ "$nlc_rc" = 1 ] && [ -z "$nlc_out" ] && [[ $nlc_err == "week-burn-window: lib file not readable: "*"/nolib/lib/week_burn.py" ]]; then
  ok "a missing lib file is exit 1 with a named reason, in both modes"
else bad "missing lib: log rc=$nl_rc out=[$nl_out] err=[$nl_err] caller rc=$nlc_rc out=[$nlc_out] err=[$nlc_err]"; fi

# A PATH holding only date and readlink (what the script runs before its check) has no python3: exit 1 with a named reason, in both modes.
mkdir -p "$tmp/nopy" && ln -sf "$(command -v date)" "$tmp/nopy/date" && ln -sf "$(command -v readlink)" "$tmp/nopy/readlink"
np_out=$(env -i PATH="$tmp/nopy" XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW" 2>"$tmp/err"); np_rc=$?
np_err=$(cat "$tmp/err")
npc_out=$(env -i PATH="$tmp/nopy" XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW" "${B[@]}" --week 80 --reset $((T+20000)) 2>"$tmp/err"); npc_rc=$?
npc_err=$(cat "$tmp/err")
if [ "$np_rc" = 1 ] && [ -z "$np_out" ] && [ "$np_err" = "week-burn-window: python3 not found" ] \
  && [ "$npc_rc" = 1 ] && [ -z "$npc_out" ] && [ "$npc_err" = "week-burn-window: python3 not found" ]; then
  ok "a missing python3 is exit 1 with a named reason, in both modes"
else bad "missing python3: log rc=$np_rc out=[$np_out] err=[$np_err] caller rc=$npc_rc out=[$npc_out] err=[$npc_err]"; fi

# A readings line nested too deep (RecursionError, not ValueError) is skipped like a broken line: the
# burn decision is the one the good rows give. The deep row would be the latest reading (100 %) if it
# were read, which holds; the stack is pinned because how deep is too deep follows the stack size.
deep=$(deep_json)
{ rd $((T - 7200)) 80 $((T + 5400)); rd $((T - 3600)) 85 $((T + 5400))
  printf '{"epoch":%s,"five_hour_pct":0,"weekly_pct":100,"weekly_resets_at":%s,"x":%s}\n' "$((T + 1))" "$((T + 5400))" "$deep"
  rd "$T" 90 $((T + 5400)); } > "$log"
deepw=$( (ulimit -Ss 8192; env XDG_STATE_HOME="$tmp/state" SYG_WEEK_BURN_NOW="$T" "$WW") 2>"$tmp/deep.err" ); rcw=$?
[ "$rcw" = 0 ] && [ "$deepw" = 99 ] && [ ! -s "$tmp/deep.err" ] \
    && ok "a readings line nested too deep is skipped; the good rows still burn (got 99)" \
    || bad "deep readings line: rc=$rcw out=[$deepw] err=$(cat "$tmp/deep.err")"

exit $fail
