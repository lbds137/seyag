#!/bin/bash
# Fixture check for bin/usage-sweep against a throwaway projects dir.
# Usage: tests/usage-sweep.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/deep-line-row.sh
. "$REPO/tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }
US="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/plugins/seyag/bin/usage-sweep"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

line() { # id ts in out cache_read [block] [model]
  printf '{"type":"assistant","timestamp":"%s","requestId":"r-%s","message":{"id":"%s","model":"%s","content":[{"type":"%s"}],"usage":{"input_tokens":%s,"output_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":0}}}\n' \
    "$2" "$1" "$1" "${7:-claude-sonnet-4-6}" "${6:-text}" "$3" "$4" "$5"
}
P="$T/projects"; mkdir -p "$P/slugA/s1/subagents" "$P/slugA/mined-corpus" "$P/slugB"
{ line m0 2026-01-01T00:00:00Z 999 0 0     # before the window
  line m1 2026-09-24T02:00:00Z 10 2 100 thinking   # output_tokens grows as the reply streams:
  line m1 2026-09-24T02:00:00Z 10 2 100 text       # the reply counts once, at its largest (6)
  line m1 2026-09-24T02:00:00Z 10 6 100 tool_use
  printf '{"type":"assistant","timestamp":"2026-09-24T03:00:00Z","message":{"usage"\n'  # half-written tail
} > "$P/slugA/s1.jsonl"
line m2 2026-09-24T02:05:00Z 0 1 0 > "$P/slugA/s1/subagents/agent-x.jsonl"
mkdir -p "$P/slugA/s0/subagents"   # the same agent file carried into a second session: counted once
line m2 2026-09-24T02:05:00Z 0 1 0 > "$P/slugA/s0/subagents/agent-x.jsonl"
mkdir -p "$P/-dash-slug"; line m5 2026-09-24T04:00:00Z 7 0 0 > "$P/-dash-slug/s.jsonl"
line m3 2026-09-24T02:05:00Z 5000 0 0 > "$P/slugA/mined-corpus/copy.jsonl"
line m4 2026-09-24T04:00:00Z 100 0 0 > "$P/slugB/s2.jsonl"

run() { env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$P" "$US" "$@"; }
j=$(run --since 2026-09-24T01:15Z --json)
total=$(jq .total_weighted <<<"$j")
# 162 = m1 at its largest output (50) + m2 once across both files (5) + m4 (100) + m5 (7).
# First-seen usage would give 142; per-file dedupe 167.
[ "$total" = 162 ] && ok "one count per reply at its largest output, across files; skips mined-corpus and pre-window (162)" || bad "total $total, want 162"
[ "$(jq '[.main_weighted,.subagent_weighted]|join(",")' -r <<<"$j")" = "157,5" ] && ok "splits main vs subagent" || bad "split $(jq -c '[.main_weighted,.subagent_weighted]' <<<"$j")"
[ "$(jq .unparseable_lines <<<"$j")" = 1 ] && ok "counts the half-written line" || bad "unparseable"
[ "$(jq .meter <<<"$j")" = null ] && ok "runs without claude-usage on PATH" || bad "meter"
n=$(run --since 2026-09-24T01:15Z --json --no-dedupe | jq .total_weighted)
[ "$n" = 227 ] && ok "--no-dedupe counts every line (227)" || bad "no-dedupe $n"
b=$(run --since 2026-09-24T01:15Z --json --slug slugB | jq .total_weighted)
[ "$b" = 100 ] && ok "--slug scopes to one folder" || bad "slug $b"
d=$(run --since 2026-09-24T01:15Z --json --slug -dash-slug | jq .total_weighted)
[ "$d" = 7 ] && ok "--slug takes a dash-leading slug as a separate argument" || bad "dash slug $d"
run --since 2026-09-24T01:15Z --slug nope >/dev/null 2>&1; [ $? != 0 ] && ok "rejects an unknown slug" || bad "unknown slug"
run >/dev/null 2>&1; [ $? != 0 ] && ok "refuses to guess a window with no meter and no --since" || bad "no-window"
_pipe_out=$(run --since 2026-09-24T01:15Z) && grep -q "TOTAL weighted 0.0M" <<<"$_pipe_out" && ok "text output renders" || bad "text output"

# --- meter points (--points, --until, --by-session) ---
# Fixture extension (after every assertion above has run: m7 shifts the totals).
line m7 2026-09-24T02:06:00Z 0 1 0 > "$P/slugA/s1/subagents/agent-y.jsonl"
# claude-usage's readings log, at the XDG_STATE_HOME default that run()'s env -i leaves unset.
# Key order differs from the real log's lines on purpose; epochs are UTC unix seconds.
RLOG="$T/.local/state/claude-usage/readings.jsonl"; mkdir -p "$(dirname "$RLOG")"
rd() { printf '{"weekly_pct":%s,"epoch":%s,"five_hour_pct":%s,"ts":"2026-09-24"}\n' "$1" "$2" "$3"; }
{ rd 40.0 1790208000 30.0   # 00:00 — last reading at/before the window start (01:15)
  rd 40.0 1790215200 55.0   # 02:00
  rd  5.0 1790218800 80.0   # 03:00 — a weekly reset happened between 02:00 and 03:00
  rd 65.0 1790226000 40.0   # 05:00 — a five-hour reset happened before this
  rd 65.0 1790229600 70.0   # 06:00 — first reading at/after the window end (05:30)
} > "$RLOG"

j=$(run --since 2026-09-24T01:15Z --until 2026-09-24T05:30Z --points --json)
[ "$(jq '.points.weekly_delta == 60' <<<"$j")" = true ] && ok "weekly delta segment-sums to 60, reset segments contribute 0" || bad "weekly delta $(jq .points.weekly_delta <<<"$j")"
[ "$(jq .points.resets_inside.weekly <<<"$j")" = 1 ] && ok "counts the weekly reset inside the window" || bad "weekly resets $(jq -c .points.resets_inside <<<"$j")"
[ "$(jq '.points.five_hour_delta == 80' <<<"$j")" = true ] && ok "five-hour delta 80, its reset segment contributing 0" || bad "5h delta"
[ "$(jq .points.five_hour_usable <<<"$j")" = false ] && ok "marks the 5h figure unusable with a reset inside" || bad "5h usable"
[ "$(jq .points.readings_used <<<"$j")" = 5 ] && [ "$(jq .points.readings_skipped <<<"$j")" = 0 ] && ok "uses all 5 readings, skips none" || bad "readings used/skipped"
printf '{"epoch":"not-a-number","weekly_pct":40.0,"five_hour_pct":1.0}\n' >> "$RLOG"   # JSON-valid, wrong-typed
j2=$(run --since 2026-09-24T01:15Z --until 2026-09-24T05:30Z --points --json)
[ "$?" = 0 ] && [ "$(jq .points.readings_skipped <<<"$j2")" = 1 ] \
  && [ "$(jq '.points.weekly_delta == 60' <<<"$j2")" = true ] \
  && ok "a wrong-typed reading is skipped and the good ones still price" || bad "wrong-typed reading: $(jq -c '.points | {readings_skipped, weekly_delta}' <<<"$j2")"
[ "$(jq -r '.points.edge_left | [.epoch, .distance_s, .extrapolated] | @tsv' <<<"$j")" = "$(printf '1790208000\t4500\tfalse')" ] && ok "edge_left: last reading at/before the start, 4500s away" || bad "edge_left $(jq -c .points.edge_left <<<"$j")"
[ "$(jq -r '.points.edge_right | [.epoch, .distance_s, .extrapolated] | @tsv' <<<"$j")" = "$(printf '1790229600\t1800\tfalse')" ] && ok "edge_right: first reading at/after the end, 1800s away" || bad "edge_right $(jq -c .points.edge_right <<<"$j")"
# With m7 (weight 5) the swept total is 167: slugA 60, slugB 100, -dash-slug 7.
read -r sa sb ds sum <<<"$(jq -r '[.points.by_slug["slugA"], .points.by_slug["slugB"], .points.by_slug["-dash-slug"], ([.points.by_slug[]] | add)] | join(" ")' <<<"$j")"
awk -v a="$sa" -v b="$sb" -v d="$ds" -v s="$sum" 'BEGIN { exit !(a == 21.56 && b == 35.93 && d == 2.51 && s > 59.95 && s < 60.05) }' \
  && ok "per-slug points = share x weekly delta (21.56 / 35.93 / 2.51, sum ~ 60)" || bad "points split $sa $sb $ds $sum"
b=$(run --since 2026-09-24T01:15Z --until 2026-09-24T05:30Z --points --slug slugB --json | jq '.points.by_slug.slugB == 60')
[ "$b" = true ] && ok "--slug shares are of the swept set: the one swept folder takes the full delta" || bad "swept share $b"
[ "$(jq -e '([.points.by_model[]] | add) - .points.weekly_delta | if . < 0 then -. else . end < 0.05' <<<"$j")" = true ] \
  && ok "--points JSON has by_model summing to weekly_delta" || bad "--points by_model $(jq -c .points.by_model <<<"$j")"
run --since 2026-09-24T01:15Z --json | jq -e 'has("points") | not' >/dev/null && ok "without --points no points key (the log is never read)" || bad "points key without --points"
jq -e '.points | has("by_session") | not' <<<"$j" >/dev/null && ok "by_session appears only with --by-session" || bad "by_session without the flag"
j=$(run --since 2026-09-23T00:00Z --until 2026-09-24T02:30Z --points --json)
[ "$(jq -r '.points.edge_left | [.epoch, .distance_s, .extrapolated] | @tsv' <<<"$j")" = "$(printf '1790208000\t86400\ttrue')" ] \
  && ok "no reading at/before the start: first reading stands in, extrapolated, 86400s away" || bad "edge fallback $(jq -c .points.edge_left <<<"$j")"
[ "$(jq .points.readings_used <<<"$j")" = 3 ] && ok "the points window clips to the readings inside it (3)" || bad "clipped readings"
_pipe_out=$(run --since 2026-09-23T00:00Z --until 2026-09-24T02:30Z --points) && grep -q "points are approximate" <<<"$_pipe_out" && ok "warns when the nearest reading sits far from the window edge" || bad "approximate warning"
j=$(run --since 2026-09-24T01:15Z --until 2026-09-24T05:30Z --points --by-session --json)
# m1 (s1.jsonl, 50) and every slugA subagent file (5 or 10 with m2) land on a parent
# session key, never their own. m2 exists identically in s0/ and s1/ subagents and the
# dedupe is first-wins, so which of slugA/s0 or slugA/s1 gets it follows scan order —
# only the slugA total (60 of 167 weighted = 21.56 of the delta) is pinned, plus every
# slugA key being a parent session.
[ "$(jq '([.points.by_session | to_entries[] | select(.key | startswith("slugA/")) | .value] | add) - 21.56 | if . < 0 then -. else . end < 0.01' <<<"$j")" = true ] \
  && [ "$(jq '[.points.by_session | to_entries[] | select(.key | startswith("slugA/")) | .key] | all(test("^slugA/s[01]$"))' <<<"$j")" = true ] \
  && ok "--by-session: subagent files attach to their parent session's key, never their own" || bad "by-session $(jq -c .points.by_session <<<"$j")"
u=$(run --since 2026-09-24T01:15Z --until 2026-09-24T02:03Z --json | jq .total_weighted)
[ "$u" = 50 ] && ok "--until bounds the sweep without --points: usage after the cutoff excluded (50)" || bad "until $u"
_pipe_out=$(run --since 2026-09-24T01:15Z --until 2026-09-24T05:30Z --points) && grep -q "meter points: weekly +60.0 pts" <<<"$_pipe_out" && ok "text output renders the meter-points block" || bad "text points"
mv "$RLOG" "$T/readings.saved"
run --since 2026-09-24T01:15Z --points >/dev/null 2>"$T/err"
[ $? != 0 ] && grep -q "no usable readings in $RLOG" "$T/err" \
  && ok "missing readings log + --points: exits non-zero, names the path" || bad "missing log: $(cat "$T/err")"

# --- --fit, --probe, per-model points ---
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
PF="$T/fit-projects"
RLOG_FIT="$T/fit-state/claude-usage/readings.jsonl"
mkdir -p "$PF/slugA" "$PF/slugB" "$(dirname "$RLOG_FIT")"
run_fit() { env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$PF" XDG_STATE_HOME="$T/fit-state" "$US" "$@"; }

# Synthetic truth: opus rate 0.5 pts/M, haiku rate 0.1 pts/M.
# 8 intervals with integer point deltas:
# iv1: opus 2M + glm-x 1M (unbilled) -> 1 pt
# iv2: haiku 10M -> 1 pt
# iv3: opus 1M + haiku 5M -> 1 pt
# iv4: opus 4M + haiku 10M -> 3 pts
# iv5: opus 2M + haiku 10M -> 2 pts
# iv6: opus 6M -> 3 pts
# iv7: haiku 20M -> 2 pts
# iv8: opus 3M + haiku 5M -> 2 pts
# Total: 15 pts over 8 intervals.
rd_fit() {
  printf '{"epoch":%s,"five_hour_pct":%s,"weekly_pct":%s%s%s%s,"ts":"%s"}\n' \
    "$2" "$1" "$3" \
    "${4:+,\"prev_epoch\":$4}" \
    "${5:+,\"five_hour_resets_at\":$5}" \
    "${6:+,\"weekly_resets_at\":$6}" \
    "$(iso "$2")"
}

{ rd_fit 10.0 1790300000 10.0
  rd_fit 11.0 1790300300 11.0 1790300240
  rd_fit 12.0 1790300600 12.0 1790300540
  rd_fit 13.0 1790300900 13.0 1790300840
  rd_fit 14.0 1790301200 14.0 1790301140
  rd_fit 17.0 1790301500 17.0 1790301440
  rd_fit 19.0 1790301800 19.0 1790301740
  rd_fit 22.0 1790302100 22.0 1790302040
  rd_fit 24.0 1790302400 24.0 1790302340
  rd_fit 26.0 1790302700 26.0 1790302640
} > "$RLOG_FIT"

{ line o1 "$(iso 1790300400)" 2000000 0 0 text claude-opus-4-6
  line h2 "$(iso 1790300700)" 10000000 0 0 text claude-haiku-4
  line o3 "$(iso 1790301000)" 1000000 0 0 text claude-opus-4-6
  line o4 "$(iso 1790301300)" 4000000 0 0 text claude-opus-4-6
  line h5 "$(iso 1790301600)" 10000000 0 0 text claude-haiku-4
  line o8 "$(iso 1790302500)" 3000000 0 0 text claude-opus-4-6
  line h8 "$(iso 1790302500)" 5000000 0 0 text claude-haiku-4
} > "$PF/slugA/s.jsonl"

{ line g1 "$(iso 1790300400)" 1000000 0 0 text glm-x
  line h3 "$(iso 1790301000)" 5000000 0 0 text claude-haiku-4
  line h4 "$(iso 1790301300)" 10000000 0 0 text claude-haiku-4
  line o5 "$(iso 1790301600)" 2000000 0 0 text claude-opus-4-6
  line o6 "$(iso 1790301900)" 6000000 0 0 text claude-opus-4-6
  line h7 "$(iso 1790302200)" 20000000 0 0 text claude-haiku-4
} > "$PF/slugB/s.jsonl"

START_WIN="$(iso 1790300000)"
END_WIN="$(iso 1790303000)"

jf=$(run_fit --since "$START_WIN" --until "$END_WIN" --fit --json)
opus_rate=$(jq -r '.fit.by_family.opus.pts_per_M' <<<"$jf")
haiku_rate=$(jq -r '.fit.by_family.haiku.pts_per_M' <<<"$jf")
intervals=$(jq -r '.fit.intervals' <<<"$jf")
unbilled=$(jq -r '.fit.unbilled_M' <<<"$jf")
r2=$(jq -r '.fit.r2' <<<"$jf")

awk -v o="$opus_rate" -v h="$haiku_rate" -v iv="$intervals" -v ub="$unbilled" -v r="$r2" \
  'BEGIN { exit !(o >= 0.45 && o <= 0.55 && h >= 0.09 && h <= 0.11 && iv == 8 && ub == 1.0 && r > 0.99) }' \
  && ok "--fit synthetic truth: opus ~0.5, haiku ~0.1, 8 intervals, unbilled_M 1.0, r2 > 0.99" \
  || bad "--fit synthetic truth failed (opus $opus_rate, haiku $haiku_rate, intervals $intervals, unbilled $unbilled, r2 $r2)"
[ "$(jq -r '.fit.thin' <<<"$jf")" = false ] \
  && ok "--fit synthetic truth has thin: false (8 intervals, 2 families)" \
  || bad "synthetic truth thin failed: $(jq -r '.fit.thin' <<<"$jf")"

# --slug X --fit prints note and gives same fit
out_slug=$(run_fit --since "$START_WIN" --until "$END_WIN" --slug slugA --fit)
grep -q "note: --fit uses all project folders (ignoring --slug for the fit)" <<<"$out_slug" \
  && ok "--slug with --fit prints the note" || bad "missing note in --slug --fit: $out_slug"

jf_slug=$(run_fit --since "$START_WIN" --until "$END_WIN" --slug slugA --fit --json)
[ "$(jq -S '.fit.by_family' <<<"$jf")" = "$(jq -S '.fit.by_family' <<<"$jf_slug")" ] \
  && ok "--slug with --fit gives the same fit as without --slug" || bad "--slug fit mismatch"

# --probe START END --slug S: observed equals ticks in span, run estimate ≈ slug spend × true rates
P_START="$(iso 1790300300)"
P_END="$(iso 1790301500)"
jp=$(run_fit --since "$START_WIN" --until "$END_WIN" --probe "$P_START" "$P_END" --slug slugA --json)
obs=$(jq -r '.probe.observed' <<<"$jp")
run_est=$(jq -r '.probe.run.estimate_total' <<<"$jp")
awk -v o="$obs" -v e="$run_est" 'BEGIN { exit !(o == 6 && e >= 4.05 && e <= 4.95) }' \
  && ok "--probe: observed equals 6 ticks, run estimate ~4.5 pts" || bad "--probe failed (obs $obs, run_est $run_est)"

# --probe with START before --since: replies in span counted (non-zero all.estimate_total), total_weighted unchanged
j_np=$(run_fit --since "$(iso 1790300600)" --until "$END_WIN" --fit --json)
tw_np=$(jq .total_weighted <<<"$j_np")
j_p=$(run_fit --since "$(iso 1790300600)" --until "$END_WIN" --probe "$(iso 1790300300)" "$(iso 1790301500)" --json)
tw_p=$(jq .total_weighted <<<"$j_p")
est_all=$(jq -r '.probe.all.estimate_total' <<<"$j_p")
[ "$tw_p" = "$tw_np" ] && awk -v e="$est_all" 'BEGIN { exit !(e > 0) }' \
  && ok "--probe with START before --since: probe counts replies (est > 0), total_weighted unchanged" \
  || bad "--probe START before --since failed: tw_p=$tw_p, tw_np=$tw_np, est_all=$est_all"

# Ticks outside the window are not counted in ticks_total
j_win=$(run_fit --since "$(iso 1790300800)" --until "$(iso 1790302000)" --fit --json)
[ "$(jq -r '.fit.ticks_total' <<<"$j_win")" = 4 ] \
  && ok "ticks outside window not counted in ticks_total (4 in window vs 9 in log)" \
  || bad "ticks_total window filter failed: $(jq -c '.fit | {ticks_total, ticks_precise}' <<<"$j_win")"

# --slug A --fit vs --slug A: identical report fields with cross-folder deduped reply
mkdir -p "$T/cross-dedupe-state/claude-usage" "$T/cross-dedupe-projects/slugA" "$T/cross-dedupe-projects/slugB"
{ rd_fit 10.0 1000 10.0
  rd_fit 11.0 1300 11.0 1240
  rd_fit 12.0 1600 12.0 1540
  rd_fit 13.0 1900 13.0 1840
  rd_fit 14.0 2200 14.0 2140
} > "$T/cross-dedupe-state/claude-usage/readings.jsonl"
{ line shared "$(iso 1100)" 10 10 0 text claude-opus-4-6
  line onlyA "$(iso 1400)" 20 0 0 text claude-haiku-4
  line onlyA2 "$(iso 2000)" 20 0 0 text claude-haiku-4
} > "$T/cross-dedupe-projects/slugA/s.jsonl"
{ line shared "$(iso 1100)" 10 100 0 text claude-opus-4-6
  line onlyB "$(iso 1700)" 30 0 0 text claude-haiku-4
} > "$T/cross-dedupe-projects/slugB/s.jsonl"

run_cross() { env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/cross-dedupe-projects" \
                   XDG_STATE_HOME="$T/cross-dedupe-state" "$US" "$@"; }
j_cross_slug=$(run_cross --since "$(iso 900)" --until "$(iso 2300)" --slug slugA --json)
j_cross_fit=$(run_cross --since "$(iso 900)" --until "$(iso 2300)" --slug slugA --fit --json)

[ "$(jq -S '.total_weighted' <<<"$j_cross_slug")" = "$(jq -S '.total_weighted' <<<"$j_cross_fit")" ] \
  && [ "$(jq -S '.by_slug' <<<"$j_cross_slug")" = "$(jq -S '.by_slug' <<<"$j_cross_fit")" ] \
  && [ "$(jq -S '.by_model' <<<"$j_cross_slug")" = "$(jq -S '.by_model' <<<"$j_cross_fit")" ] \
  && [ "$(jq -S '.files' <<<"$j_cross_slug")" = "$(jq -S '.files' <<<"$j_cross_fit")" ] \
  && [ "$(jq -S '.usage_lines' <<<"$j_cross_slug")" = "$(jq -S '.usage_lines' <<<"$j_cross_fit")" ] \
  && ok "--slug A --fit vs --slug A: report fields (.total_weighted, .by_slug, .by_model, .files, .usage_lines) identical" \
  || bad "--slug A --fit vs --slug A mismatch: $(jq -c '{slug: {tw: .total_weighted, lines: .usage_lines}}' <<<"$j_cross_slug") vs $(jq -c '{fit: {tw: .total_weighted, lines: .usage_lines}}' <<<"$j_cross_fit")"

# An imprecise tick (prev_epoch missing, 1-hour gap) is merged over; ticks_precise < ticks_total, fit succeeds
mkdir -p "$T/imprecise-state/claude-usage" "$T/imprecise-projects/slugA" "$T/imprecise-projects/slugB"
{ line o1 "$(iso 1790300400)" 2000000 0 0 text claude-opus-4-6
  line h2 "$(iso 1790300700)" 10000000 0 0 text claude-haiku-4
  line o3 "$(iso 1790301000)" 1000000 0 0 text claude-opus-4-6
  line o4 "$(iso 1790301300)" 4000000 0 0 text claude-opus-4-6
  line h5 "$(iso 1790301600)" 10000000 0 0 text claude-haiku-4
  line o8 "$(iso 1790306100)" 3000000 0 0 text claude-opus-4-6
  line h8 "$(iso 1790306100)" 5000000 0 0 text claude-haiku-4
} > "$T/imprecise-projects/slugA/s.jsonl"
cp "$PF/slugB/s.jsonl" "$T/imprecise-projects/slugB/"
head -n 9 "$RLOG_FIT" > "$T/imprecise-state/claude-usage/readings.jsonl"
# Insert reading with 1h gap (3600s) and no prev_epoch
rd_fit 25.0 1790306000 25.0 >> "$T/imprecise-state/claude-usage/readings.jsonl"
# Followed by reading 9 at 1790306300 with prev_epoch
rd_fit 26.0 1790306300 26.0 1790306240 >> "$T/imprecise-state/claude-usage/readings.jsonl"
ji=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/imprecise-projects" \
     XDG_STATE_HOME="$T/imprecise-state" "$US" --since "$START_WIN" --until "$(iso 1790307000)" --fit --json)
[ "$(jq -r '.fit.ticks_precise < .fit.ticks_total and .fit.intervals == 8' <<<"$ji")" = true ] \
  && ok "imprecise tick: ticks_precise < ticks_total, intervals merged over it, fit succeeds" \
  || bad "imprecise tick failed: $(jq -c '.fit | {ticks_total, ticks_precise, intervals}' <<<"$ji")"

# Reset detection: reset to higher value 13 with different five_hour_resets_at (> 600 s apart).
# Assert no interval spans the reset (spend placed across reset is outside intervals),
# right interval count with --fit, and spend_M vs window_spend_M.
mkdir -p "$T/reset-state/claude-usage" "$T/reset-projects/slugA"
{ rd_fit  9.0  700  9.0 ""   18000
  rd_fit 10.0 1000 10.0 940  18000
  rd_fit 11.0 1300 11.0 1240 18000
  rd_fit 12.0 1600 12.0 1540 18000
  rd_fit 13.0 1900 13.0 1840 36000
  rd_fit 14.0 2200 14.0 2140 36000
  rd_fit 15.0 2500 15.0 2440 36000
} > "$T/reset-state/claude-usage/readings.jsonl"
{ line o1 "$(iso 1100)" 2000000 0 0 text claude-opus-4-6
  line o2 "$(iso 1400)" 2000000 0 0 text claude-opus-4-6
  line o3 "$(iso 1800)" 2000000 0 0 text claude-opus-4-6
  line o4 "$(iso 2300)" 2000000 0 0 text claude-opus-4-6
} > "$T/reset-projects/slugA/s.jsonl"
j_reset=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/reset-projects" \
               XDG_STATE_HOME="$T/reset-state" "$US" --since "$(iso 600)" --until "$(iso 2700)" --fit --json)
[ "$(jq -r '.fit.intervals' <<<"$j_reset")" = 3 ] \
  && [ "$(jq -r '.fit.by_family.opus.pts_per_M' <<<"$j_reset")" = "0.5" ] \
  && [ "$(jq -r '.fit.by_family.opus.spend_M' <<<"$j_reset")" = "6.0" ] \
  && [ "$(jq -r '.fit.by_family.opus.window_spend_M' <<<"$j_reset")" = "8.0" ] \
  && ok "reset detection: reset to higher value 13 splits chain (3 intervals, rate 0.5, no straddling interval)" \
  || bad "reset detection failed: $(jq -c '.fit' <<<"$j_reset")"

[ "$(jq -r '.fit.by_family.opus.window_spend_M > .fit.by_family.opus.spend_M' <<<"$j_reset")" = true ] \
  && ok "spend_M vs window_spend_M: family spend outside intervals gives window_spend_M > spend_M (8.0 > 6.0)" \
  || bad "spend_M vs window_spend_M failed: $(jq -c '.fit.by_family.opus' <<<"$j_reset")"

# Positive control: the same fixture WITHOUT the resets_at change yields a straddling interval (4 intervals)
mkdir -p "$T/pos-state/claude-usage"
{ rd_fit  9.0  700  9.0 ""   18000
  rd_fit 10.0 1000 10.0 940  18000
  rd_fit 11.0 1300 11.0 1240 18000
  rd_fit 12.0 1600 12.0 1540 18000
  rd_fit 13.0 1900 13.0 1840 18000
  rd_fit 14.0 2200 14.0 2140 18000
  rd_fit 15.0 2500 15.0 2440 18000
} > "$T/pos-state/claude-usage/readings.jsonl"
j_pos=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/reset-projects" \
             XDG_STATE_HOME="$T/pos-state" "$US" --since "$(iso 600)" --until "$(iso 2700)" --fit --json)
[ "$(jq -r '.fit.intervals' <<<"$j_pos")" = 4 ] \
  && ok "positive control: without resets_at change, straddling interval is formed (4 intervals vs 3)" \
  || bad "positive control failed (intervals $(jq -r '.fit.intervals' <<<"$j_pos"))"

# Separate small case for <3 intervals exit message
mkdir -p "$T/small-state/claude-usage" "$T/small-projects/slugA"
{ rd_fit 10.0 1000 10.0
  rd_fit 11.0 1300 11.0 1240
  rd_fit 12.0 1600 12.0 1540
  rd_fit  5.0 1900  5.0
  rd_fit  6.0 2200  6.0 2140
  rd_fit  7.0 2500  7.0 2440
} > "$T/small-state/claude-usage/readings.jsonl"
{ line o1 "$(iso 1400)" 2000000 0 0 text claude-opus-4-6
  line o2 "$(iso 2300)" 2000000 0 0 text claude-opus-4-6
} > "$T/small-projects/slugA/s.jsonl"
err_out=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/small-projects" \
          XDG_STATE_HOME="$T/small-state" "$US" --since "$(iso 900)" --until "$(iso 3000)" --fit 2>&1); rc=$?
[ $rc = 1 ] && grep -q "usage-sweep: --fit needs at least 3 tick intervals, found 2" <<<"$err_out" \
  && ok "<3 intervals exits 1 with message" \
  || bad "<3 intervals exit message failed (rc $rc): $err_out"

# --- Underdetermined fit: 3 intervals, 3 families (m <= k) exits 1 with message naming families ---
mkdir -p "$T/under-state/claude-usage" "$T/under-projects/slugA"
{ rd_fit 10.0 1000 10.0
  rd_fit 11.0 1300 11.0 1240
  rd_fit 12.0 1600 12.0 1540
  rd_fit 13.0 1900 13.0 1840
  rd_fit 14.0 2200 14.0 2140
} > "$T/under-state/claude-usage/readings.jsonl"
# The first reading is a baseline, not a tick: 4 ticks (midpoints 1270/1570/1870/2170) give 3 intervals.
{ line o1 "$(iso 1400)" 1000000 0 0 text claude-opus-4-6
  line s1 "$(iso 1450)" 1000000 0 0 text claude-sonnet-4-6
  line h1 "$(iso 1500)" 1000000 0 0 text claude-haiku-4
  line o2 "$(iso 1700)" 1000000 0 0 text claude-opus-4-6
  line s2 "$(iso 1750)" 1000000 0 0 text claude-sonnet-4-6
  line h2 "$(iso 1800)" 1000000 0 0 text claude-haiku-4
  line o3 "$(iso 2000)" 1000000 0 0 text claude-opus-4-6
  line s3 "$(iso 2050)" 1000000 0 0 text claude-sonnet-4-6
  line h3 "$(iso 2100)" 1000000 0 0 text claude-haiku-4
} > "$T/under-projects/slugA/s.jsonl"
err_under=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/under-projects" \
                  XDG_STATE_HOME="$T/under-state" "$US" --since "$(iso 900)" --until "$(iso 2300)" --fit 2>&1); rc=$?
[ $rc = 1 ] && grep -q "usage-sweep: --fit needs more tick intervals than active model families (found 3 intervals, 3 families: opus, sonnet, haiku); widen --since or poll the meter more densely" <<<"$err_under" \
  && ok "underdetermined fit (3 intervals, 3 families) exits 1 with message naming families" \
  || bad "underdetermined fit failed (rc $rc): $err_under"

# --- Thin fit: 4 intervals, 2 families (4 < 6) succeeds with thin: true and note ---
mkdir -p "$T/thin-state/claude-usage" "$T/thin-projects/slugA"
{ rd_fit 10.0 1000 10.0
  rd_fit 11.0 1300 11.0 1240
  rd_fit 12.0 1600 12.0 1540
  rd_fit 13.0 1900 13.0 1840
  rd_fit 14.0 2200 14.0 2140
  rd_fit 15.0 2500 15.0 2440
} > "$T/thin-state/claude-usage/readings.jsonl"
# 5 ticks after the baseline reading give 4 intervals (midpoints 1270 ... 2470).
{ line o1 "$(iso 1400)" 2000000 0 0 text claude-opus-4-6
  line h1 "$(iso 1700)" 10000000 0 0 text claude-haiku-4
  line o2 "$(iso 2000)" 2000000 0 0 text claude-opus-4-6
  line h2 "$(iso 2300)" 10000000 0 0 text claude-haiku-4
} > "$T/thin-projects/slugA/s.jsonl"
j_thin=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/thin-projects" \
               XDG_STATE_HOME="$T/thin-state" "$US" --since "$(iso 900)" --until "$(iso 2600)" --fit --json)
[ "$(jq -r '.fit.intervals == 4 and .fit.thin == true and .fit.families == 2' <<<"$j_thin")" = true ] \
  && ok "thin fit: 4 intervals, 2 families has thin: true, families: 2 (4 < 6)" \
  || bad "thin fit failed: $(jq -c '.fit | {intervals, thin, families}' <<<"$j_thin")"

out_thin=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/thin-projects" \
                 XDG_STATE_HOME="$T/thin-state" "$US" --since "$(iso 900)" --until "$(iso 2600)" --fit)
grep -q "note: only 4 intervals for 2 families; rates and ranges are rough" <<<"$out_thin" \
  && ok "thin fit text output prints rough warning note" \
  || bad "thin fit missing rough warning note: $out_thin"

# --- --meter week fixture: precise weekly ticks, flat 5h meter, reset splits chain without spanning interval ---
mkdir -p "$T/week-state/claude-usage" "$T/week-projects/slugA" "$T/week-pos-state/claude-usage"
{ rd_fit 10.0  700  9.0 ""   "" 100000
  rd_fit 10.0 1000 10.0  940 "" 100000
  rd_fit 10.0 1300 11.0 1240 "" 100000
  rd_fit 10.0 1600 12.0 1540 "" 100000
  rd_fit 10.0 1900 13.0 1840 "" 200000
  rd_fit 10.0 2200 14.0 2140 "" 200000
  rd_fit 10.0 2500 15.0 2440 "" 200000
} > "$T/week-state/claude-usage/readings.jsonl"
{ line o1 "$(iso 1100)" 2000000 0 0 text claude-opus-4-6
  line o2 "$(iso 1400)" 2000000 0 0 text claude-opus-4-6
  line o3 "$(iso 1800)" 2000000 0 0 text claude-opus-4-6
  line o4 "$(iso 2300)" 2000000 0 0 text claude-opus-4-6
} > "$T/week-projects/slugA/s.jsonl"

j_week=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/week-projects" \
              XDG_STATE_HOME="$T/week-state" "$US" --since "$(iso 600)" --until "$(iso 2700)" --meter week --fit --json)
opus_wk=$(jq -r '.fit.by_family.opus.pts_per_M' <<<"$j_week")
iv_wk=$(jq -r '.fit.intervals' <<<"$j_week")
sp_wk=$(jq -r '.fit.by_family.opus.spend_M' <<<"$j_week")
wsp_wk=$(jq -r '.fit.by_family.opus.window_spend_M' <<<"$j_week")

awk -v o="$opus_wk" -v iv="$iv_wk" -v sp="$sp_wk" -v wsp="$wsp_wk" \
  'BEGIN { exit !(o >= 0.45 && o <= 0.55 && iv == 3 && sp == 6.0 && wsp == 8.0) }' \
  && ok "--meter week: recovers known rate ~0.5, 3 intervals, reset splits chain without spanning interval" \
  || bad "--meter week failed (opus $opus_wk, intervals $iv_wk, spend $sp_wk, window $wsp_wk)"

# 5h fit of the same fixture finds < 3 intervals (five_hour_pct is flat)
err_5h=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/week-projects" \
              XDG_STATE_HOME="$T/week-state" "$US" --since "$(iso 600)" --until "$(iso 2700)" --fit 2>&1); rc=$?
[ $rc = 1 ] && grep -q "usage-sweep: --fit needs at least 3 tick intervals, found 0" <<<"$err_5h" \
  && ok "--meter week fixture: flat 5h meter finds < 3 intervals (exits 1)" \
  || bad "flat 5h meter check failed (rc $rc): $err_5h"

# Positive control: same fixture without weekly_resets_at change gives one more interval (4 intervals vs 3)
{ rd_fit 10.0  700  9.0 ""   "" 100000
  rd_fit 10.0 1000 10.0  940 "" 100000
  rd_fit 10.0 1300 11.0 1240 "" 100000
  rd_fit 10.0 1600 12.0 1540 "" 100000
  rd_fit 10.0 1900 13.0 1840 "" 100000
  rd_fit 10.0 2200 14.0 2140 "" 100000
  rd_fit 10.0 2500 15.0 2440 "" 100000
} > "$T/week-pos-state/claude-usage/readings.jsonl"
j_week_pos=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/week-projects" \
                  XDG_STATE_HOME="$T/week-pos-state" "$US" --since "$(iso 600)" --until "$(iso 2700)" --meter week --fit --json)
[ "$(jq -r '.fit.intervals' <<<"$j_week_pos")" = 4 ] \
  && ok "--meter week positive control: without resets_at change, straddling interval forms (4 intervals vs 3)" \
  || bad "--meter week positive control failed: $(jq -r '.fit.intervals' <<<"$j_week_pos")"

# --- --boot 0 exits non-zero with error message on stderr ---
err_boot0=$(run --since 2026-09-24T01:15Z --boot 0 2>&1); rc=$?
[ $rc != 0 ] && grep -q "usage-sweep: --boot must be at least 1" <<<"$err_boot0" \
  && ok "--boot 0 exits non-zero with 'usage-sweep: --boot must be at least 1'" \
  || bad "--boot 0 failed (rc $rc): $err_boot0"

# --- --max-gap override ---
mkdir -p "$T/gap-state/claude-usage" "$T/gap-projects/slugA"
{ rd_fit 10.0 1000 10.0
  rd_fit 11.0 1300 11.0 1180
  rd_fit 12.0 1600 12.0 1480
  rd_fit 13.0 1900 13.0 1780
  rd_fit 14.0 2200 14.0 2080
} > "$T/gap-state/claude-usage/readings.jsonl"
{ line o1 "$(iso 1400)" 2000000 0 0 text claude-opus-4-6
  line o2 "$(iso 1700)" 2000000 0 0 text claude-opus-4-6
  line o3 "$(iso 2000)" 2000000 0 0 text claude-opus-4-6
} > "$T/gap-projects/slugA/s.jsonl"

j_gap_def=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/gap-projects" \
                 XDG_STATE_HOME="$T/gap-state" "$US" --since "$(iso 900)" --until "$(iso 2300)" --fit --json)
[ "$(jq -r '.fit.ticks_precise == 4 and .fit.intervals == 3' <<<"$j_gap_def")" = true ] \
  && ok "--max-gap default (180): 120s brackets counted precise (4 ticks, 3 intervals)" \
  || bad "--max-gap default failed: $(jq -c '.fit | {ticks_precise, intervals}' <<<"$j_gap_def")"

err_gap60=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/gap-projects" \
                 XDG_STATE_HOME="$T/gap-state" "$US" --since "$(iso 900)" --until "$(iso 2300)" --max-gap 60 --fit 2>&1); rc=$?
[ $rc = 1 ] && grep -q "usage-sweep: --fit needs at least 3 tick intervals, found 0" <<<"$err_gap60" \
  && ok "--max-gap 60: 120s brackets not precise, 0 intervals, exits 1" \
  || bad "--max-gap 60 failed (rc $rc): $err_gap60"

# --- --max-span override ---
mkdir -p "$T/span-state/claude-usage" "$T/span-projects/slugA"
{ rd_fit 10.0 10000 10.0
  rd_fit 11.0 17200 11.0 17140
  rd_fit 12.0 24400 12.0 24340
  rd_fit 13.0 31600 13.0 31540
  rd_fit 14.0 38800 14.0 38740
} > "$T/span-state/claude-usage/readings.jsonl"
{ line o1 "$(iso 20000)" 2000000 0 0 text claude-opus-4-6
  line o2 "$(iso 28000)" 2000000 0 0 text claude-opus-4-6
  line o3 "$(iso 35000)" 2000000 0 0 text claude-opus-4-6
} > "$T/span-projects/slugA/s.jsonl"

j_span_def=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/span-projects" \
                  XDG_STATE_HOME="$T/span-state" "$US" --since "$(iso 9000)" --until "$(iso 40000)" --fit --json)
[ "$(jq -r '.fit.intervals == 3' <<<"$j_span_def")" = true ] \
  && ok "--max-span default (18000): ~2h intervals fitted (3 intervals)" \
  || bad "--max-span default failed: $(jq -c '.fit | {intervals}' <<<"$j_span_def")"

err_span3600=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/span-projects" \
                   XDG_STATE_HOME="$T/span-state" "$US" --since "$(iso 9000)" --until "$(iso 40000)" --max-span 3600 --fit 2>&1); rc=$?
[ $rc = 1 ] && grep -q "usage-sweep: --fit needs at least 3 tick intervals, found 0" <<<"$err_span3600" \
  && ok "--max-span 3600: drops ~2h intervals, exits 1 for <3 intervals" \
  || bad "--max-span 3600 failed (rc $rc): $err_span3600"

# --- advisor_message iterations in message.usage.iterations[] ---
mkdir -p "$T/advisor-projects/slugA"
line_adv() { # id ts exec_in exec_out adv_in adv_out adv_cr adv_cw
  printf '{"type":"assistant","timestamp":"%s","requestId":"r-%s","message":{"id":"%s","model":"claude-sonnet-4-6","content":[{"type":"text"}],"usage":{"input_tokens":%s,"output_tokens":%s,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"iterations":[{"type":"advisor_message","model":"claude-opus-4-6","input_tokens":%s,"output_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":%s},{"type":"tool_use","model":"claude-haiku-4","input_tokens":9000,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}]}}}\n' \
    "$2" "$1" "$1" "$3" "$4" "$5" "$6" "$7" "$8"
}
{ line_adv m_adv 2026-09-24T02:00:00Z 100 10 200 20 1000 80
  line_adv m_adv 2026-09-24T02:00:00Z 100 20 200 40 1000 80
} > "$T/advisor-projects/slugA/s1.jsonl"
j_adv=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/advisor-projects" "$US" --since 2026-09-24T01:15Z --json)
# Executor sonnet: 100*1 + 20*5 = 200. Advisor opus at max output (40): 200*1 + 40*5 + 1000*0.1 + 80*1.25 = 600.
[ "$(jq -r '[.by_model["claude-opus-4-6"].weighted, .by_model["claude-sonnet-4-6"].weighted] | join(",")' <<<"$j_adv")" = "600,200" ] \
  && ok "advisor_message iteration tokens land under the advisor model (opus 600), not the executor (sonnet 200)" \
  || bad "advisor model attribution: $(jq -c .by_model <<<"$j_adv")"
[ "$(jq -r '[(.by_model | keys | join(",")), .total_weighted] | join(" ")' <<<"$j_adv")" = "claude-opus-4-6,claude-sonnet-4-6 800" ] \
  && ok "non-advisor_message iteration entries are ignored (only opus+sonnet counted, total 800)" \
  || bad "non-advisor iteration filter: $(jq -c '{models: (.by_model | keys), total: .total_weighted}' <<<"$j_adv")"
[ "$(jq -r '[.messages_counted, .by_model["claude-opus-4-6"].msgs, .by_model["claude-opus-4-6"].output, .by_model["claude-sonnet-4-6"].output] | join(",")' <<<"$j_adv")" = "2,1,40,20" ] \
  && ok "streaming duplicate with grown advisor iteration is counted once at max output_tokens (opus 40, sonnet 20)" \
  || bad "advisor streaming dedupe: $(jq -c '{messages_counted, by_model}' <<<"$j_adv")"

# Placement pin: executor FLAT across snapshots (20 -> 20, the strict > keep-max skips the
# parent re-store) while the advisor grows (20 -> 40). If the advisor loop were nested inside
# the parent's keep-max `if`, the grown advisor row would be skipped and opus would cap at 500.
mkdir -p "$T/advisor-flat-projects/slugA"
{ line_adv m_flat 2026-09-24T02:00:00Z 100 20 200 20 1000 80
  line_adv m_flat 2026-09-24T02:00:00Z 100 20 200 40 1000 80
} > "$T/advisor-flat-projects/slugA/s1.jsonl"
j_flat=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/advisor-flat-projects" "$US" --since 2026-09-24T01:15Z --json)
[ "$(jq -r '.by_model["claude-opus-4-6"].weighted' <<<"$j_flat")" = "600" ] \
  && ok "advisor rows re-store even when the parent's keep-max skips (executor flat 20->20, advisor 20->40: opus 600, not 500)" \
  || bad "advisor placement (parent-skipped snapshot): $(jq -c .by_model <<<"$j_flat")"

# --- positive control: real advisor record shape (invented ids) ---
# One real reply: the same usage block repeats on 6 transcript records (same message id +
# requestId); executor iterations carry type "message" with model:null and must stay
# uncounted; usage carries top-level keys the sweep never reads; content carries
# server_tool_use + advisor_tool_result blocks.
mkdir -p "$T/advisor-ctl-projects/slugA"
ctl_line() { # $1 = file
  for _ in 1 2 3 4 5 6; do
    printf '{"type":"assistant","timestamp":"2026-09-24T03:00:00Z","requestId":"r-ctl","message":{"id":"msg_ctl","model":"claude-sonnet-5-5","content":[{"type":"server_tool_use","name":"advisor"},{"type":"advisor_tool_result","content":{"type":"advisor_redacted_result","encrypted_content":"x"}}],"usage":{"input_tokens":10,"output_tokens":200,"cache_read_input_tokens":150000,"cache_creation_input_tokens":1500,"server_tool_use":{"web_search_requests":1},"fallback_credit":true,"iterations":[{"type":"message","model":null,"input_tokens":2,"output_tokens":124,"cache_read_input_tokens":157618,"cache_creation_input_tokens":1796},{"type":"advisor_message","model":"claude-opus-5-5","input_tokens":160048,"output_tokens":4747,"cache_read_input_tokens":0,"cache_creation_input_tokens":0},{"type":"message","model":null,"input_tokens":2,"output_tokens":523,"cache_read_input_tokens":159414,"cache_creation_input_tokens":1102}]}}}\n'
  done > "$1"
}
ctl_line "$T/advisor-ctl-projects/slugA/s1.jsonl"
j_ctl=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/advisor-ctl-projects" "$US" --since 2026-09-24T02:15Z --json)
[ "$(jq -r '[.by_model["claude-opus-5-5"].output, .by_model["claude-opus-5-5"].msgs] | join(",")' <<<"$j_ctl")" = "4747,1" ] \
  && ok "real-shape control: advisor opus 4747 counted once across the 6-record repeat" \
  || bad "real-shape advisor dedupe: $(jq -c .by_model <<<"$j_ctl")"
[ "$(jq -r '[([.by_model | keys[]] | sort | join(",")), .messages_counted, .by_model["claude-sonnet-5-5"].output] | join(" ")' <<<"$j_ctl")" = "claude-opus-5-5,claude-sonnet-5-5 2 200" ] \
  && ok "real-shape control: executor sonnet 200 from top-level only; null-model iterations uncounted; odd usage keys ignored" \
  || bad "real-shape executor/null-iterations: $(jq -c '{messages_counted, by_model}' <<<"$j_ctl")"

# --- --points excludes unbilled-family weight from meter split ---
mkdir -p "$T/unbilled-pts-state/claude-usage" "$T/unbilled-pts-projects/slugBilled" "$T/unbilled-pts-projects/slugUnbilled"
{ rd 10.0 1790208000 10.0
  rd 30.0 1790229600 30.0
} > "$T/unbilled-pts-state/claude-usage/readings.jsonl"
line ub_opus 2026-09-24T02:00:00Z 1000 0 0 text claude-opus-4-6 > "$T/unbilled-pts-projects/slugBilled/s1.jsonl"
line ub_glm  2026-09-24T02:05:00Z 1000 0 0 text glm-5 > "$T/unbilled-pts-projects/slugUnbilled/s1.jsonl"
j_ub=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/unbilled-pts-projects" \
            XDG_STATE_HOME="$T/unbilled-pts-state" "$US" \
            --since 2026-09-24T01:15Z --until 2026-09-24T05:30Z --points --json 2>"$T/ub.err")
[ "$(jq -r '.points.by_slug.slugBilled == 20 and .points.by_slug.slugUnbilled == 0 and .points.by_model["claude-opus-4-6"] == 20 and .points.by_model["glm-5"] == 0' <<<"$j_ub")" = true ] \
  && grep -q "unbilled-family or unknown-model tokens, excluded" "$T/ub.err" \
  && ok "--points excludes unbilled-family weight from meter split (billed slug 20, unbilled slug 0, warns on stderr)" \
  || bad "--points unbilled exclusion: $(jq -c .points <<<"$j_ub") err=$(cat "$T/ub.err")"
j_ub_sess=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/unbilled-pts-projects" \
                 XDG_STATE_HOME="$T/unbilled-pts-state" "$US" \
                 --since 2026-09-24T01:15Z --until 2026-09-24T05:30Z --points --by-session --json 2>/dev/null)
[ "$(jq -r '.points.by_session["slugBilled/s1"] == 20 and .points.by_session["slugUnbilled/s1"] == 0 and ([.points.by_session | to_entries[] | select(.value > 0) | .key] == ["slugBilled/s1"])' <<<"$j_ub_sess")" = true ] \
  && ok "--points --by-session: billed session bucket carries the share (20), no unbilled/unknown bucket has points" \
  || bad "--points --by-session unbilled exclusion: $(jq -c .points.by_session <<<"$j_ub_sess")"
ub_txt_line=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/unbilled-pts-projects" \
                   XDG_STATE_HOME="$T/unbilled-pts-state" "$US" \
                   --since 2026-09-24T01:15Z --until 2026-09-24T05:30Z --points 2>/dev/null \
              | grep -E '^  slugBilled .* pts$')
grep -q '100\.0% /  20\.00 pts' <<<"$ub_txt_line" \
  && ok "--points text mode: billed slug share is 100.0% of billed_total" \
  || bad "--points text-mode share: $ub_txt_line"

# --- All-null five_hour_pct readings: auto-meter falls back to week, explicit --meter 5h warns, --points notes no 5h readings ---
mkdir -p "$T/no5h-state/claude-usage"
{ rd_fit null  700  9.0 ""   "" 100000
  rd_fit null 1000 10.0  940 "" 100000
  rd_fit null 1300 11.0 1240 "" 100000
  rd_fit null 1600 12.0 1540 "" 100000
  rd_fit null 1900 13.0 1840 "" 200000
  rd_fit null 2200 14.0 2140 "" 200000
  rd_fit null 2500 15.0 2440 "" 200000
} > "$T/no5h-state/claude-usage/readings.jsonl"

j_no5h=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/week-projects" \
              XDG_STATE_HOME="$T/no5h-state" "$US" --since "$(iso 600)" --until "$(iso 2700)" --fit --json 2>"$T/no5h-auto.err")
opus_no5h=$(jq -r '.fit.by_family.opus.pts_per_M' <<<"$j_no5h")
iv_no5h=$(jq -r '.fit.intervals' <<<"$j_no5h")
m_no5h=$(jq -r '.fit.meter' <<<"$j_no5h")
awk -v o="$opus_no5h" -v iv="$iv_no5h" -v m="$m_no5h" \
  'BEGIN { exit !(m == "week" && o >= 0.45 && o <= 0.55 && iv == 3) }' \
  && ok "all-null five_hour readings: bare --fit auto-selects meter week (3 intervals, opus ~0.5)" \
  || bad "all-null five_hour bare --fit failed (meter $m_no5h, opus $opus_no5h, intervals $iv_no5h)"

err_no5h_5h=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/week-projects" \
                   XDG_STATE_HOME="$T/no5h-state" "$US" --since "$(iso 600)" --until "$(iso 2700)" --meter 5h --fit 2>&1); rc=$?
[ $rc = 1 ] \
  && grep -qF "usage-sweep: the newest reading has no 5h window; only older readings can fit this meter (--meter week fits the weekly meter)" <<<"$err_no5h_5h" \
  && grep -qF "usage-sweep: --fit needs at least 3 tick intervals, found 0" <<<"$err_no5h_5h" \
  && ok "all-null five_hour readings: explicit --meter 5h prints stderr note and exits 1" \
  || bad "all-null five_hour explicit --meter 5h failed (rc $rc): $err_no5h_5h"

err_has5h=$(run_fit --since "$START_WIN" --until "$END_WIN" --meter 5h --fit --json 2>&1 >/dev/null); rc=$?
[ $rc = 0 ] && [ -z "$err_has5h" ] \
  && ok "explicit --meter 5h when newest reading has 5h figure: no stderr note" \
  || bad "explicit --meter 5h with 5h figure stderr (rc $rc): $err_has5h"

err_no5h_wk=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/week-projects" \
                   XDG_STATE_HOME="$T/no5h-state" "$US" --since "$(iso 600)" --until "$(iso 2700)" --meter week --fit --json 2>&1 >/dev/null); rc=$?
[ $rc = 0 ] && [ -z "$err_no5h_wk" ] \
  && ok "all-null five_hour readings with --meter week: no stderr note" \
  || bad "all-null five_hour --meter week stderr (rc $rc): $err_no5h_wk"

err_auto_has5h=$(run_fit --since "$START_WIN" --until "$END_WIN" --fit --json 2>&1 >/dev/null); rc_has5h=$?
[ "$(cat "$T/no5h-auto.err")" = "usage-sweep: the newest reading has no 5h window; fitting the weekly meter (--meter 5h overrides)" ] \
  && [ -z "$err_no5h_wk" ] && [ $rc_has5h = 0 ] && [ -z "$err_auto_has5h" ] \
  && ok "null-newest five_hour readings: bare --fit prints auto-week stderr note (absent with --meter week or when newest has 5h)" \
  || bad "auto-week stderr note: no5h=[$(cat "$T/no5h-auto.err")] wk=[$err_no5h_wk] has5h=[$err_auto_has5h]"

out_pts_no5h=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/week-projects" \
                    XDG_STATE_HOME="$T/no5h-state" "$US" --since "$(iso 600)" --until "$(iso 2700)" --points)
grep -qF "note: no 5h readings in the window" <<<"$out_pts_no5h" \
  && ! grep -q "0 reset(s) inside the window" <<<"$out_pts_no5h" \
  && ok "all-null five_hour readings: --points prints 'note: no 5h readings in the window' and not the 0 reset(s) note" \
  || bad "all-null five_hour --points note failed: $out_pts_no5h"

# --- Report meter line with stub claude-usage first on PATH ---
mkdir -p "$T/cu-bin"
cat > "$T/cu-bin/claude-usage" <<'EOF'
#!/bin/sh
[ "$1" = --json ] && printf '%s\n' "$STUB_CU_JSON"
EOF
chmod +x "$T/cu-bin/claude-usage"
meter_absent=$(env -i HOME="$T" PATH="$T/cu-bin:/usr/bin:/bin" CLAUDE_PROJECTS_DIR="$P" \
  STUB_CU_JSON='{"five_hour_pct":0,"five_hour_resets_at":0,"seconds_to_reset":0,"weekly_pct":20,"weekly_resets_at":1790800000,"scoped":"","routed":0,"lane":"anthropic","five_hour_absent":true}' \
  "$US" --since 2026-09-24T01:15Z | grep '^meter:')
[ "$meter_absent" = "meter: weekly 20% · no per-model cap" ] && [[ $meter_absent != *5h* ]] \
  && ok "report meter line: five_hour_absent:true has no 5h" \
  || bad "report meter line (five_hour_absent): [$meter_absent]"

meter_present=$(env -i HOME="$T" PATH="$T/cu-bin:/usr/bin:/bin" CLAUDE_PROJECTS_DIR="$P" \
  STUB_CU_JSON='{"five_hour_pct":3,"five_hour_resets_at":1790300000,"seconds_to_reset":3600,"weekly_pct":20,"weekly_resets_at":1790800000,"scoped":"","routed":0,"lane":"anthropic"}' \
  "$US" --since 2026-09-24T01:15Z | grep '^meter:')
[ "$meter_present" = "meter: weekly 20% · no per-model cap · 5h 3%" ] \
  && ok "report meter line: normal meter has ' · 5h 3%'" \
  || bad "report meter line (5h present): [$meter_present]"

# --- Mixed window (older 5h readings, newest null) and one-reading null window ---
mkdir -p "$T/mixed-state/claude-usage"
{ rd_fit  9.0  700  9.0 ""   18000 100000
  rd_fit 10.0 1000 10.0  940 18000 100000
  rd_fit 11.0 1300 11.0 1240 18000 100000
  rd_fit 12.0 1600 12.0 1540 18000 100000
  rd_fit 13.0 1900 13.0 1840 18000 200000
  rd_fit 14.0 2200 14.0 2140 18000 200000
  rd_fit null 2500 15.0 2440 ""    200000
} > "$T/mixed-state/claude-usage/readings.jsonl"

j_mixed=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/week-projects" \
               XDG_STATE_HOME="$T/mixed-state" "$US" --since "$(iso 600)" --until "$(iso 2700)" --fit --json 2>/dev/null)
[ "$(jq -r '.fit.meter' <<<"$j_mixed")" = "week" ] \
  && ok "mixed window (older 5h readings, newest null): bare --fit reports meter week" \
  || bad "mixed window bare --fit meter: $(jq -r '.fit.meter' <<<"$j_mixed")"

out_pts_mixed=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/week-projects" \
                     XDG_STATE_HOME="$T/mixed-state" "$US" --since "$(iso 600)" --until "$(iso 2700)" --points)
grep -qF "note: five-hour delta not usable (some readings in the window have no 5h figure)" <<<"$out_pts_mixed" \
  && ! grep -q "0 reset(s)" <<<"$out_pts_mixed" \
  && ok "mixed window: --points prints 'some readings in the window have no 5h figure' and not '0 reset(s)'" \
  || bad "mixed window --points note failed: $out_pts_mixed"

j_one_null=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/week-projects" \
                  XDG_STATE_HOME="$T/mixed-state" "$US" --since "$(iso 2500)" --until "$(iso 2700)" --points --json)
[ "$(jq -r '.points.readings_used == 1 and .points.five_hour_usable == false and .points.five_hour_absent == true' <<<"$j_one_null")" = true ] \
  && ok "one-reading null window: --points --json has five_hour_usable false and five_hour_absent true" \
  || bad "one-reading null window failed: $(jq -c '.points | {readings_used, five_hour_usable, five_hour_absent}' <<<"$j_one_null")"

# --- Numeric UTC offsets + invalid timestamps (TASK-319) ---
mkdir -p "$T/tz-projects/slugA"
{ line tz1 2026-09-24T19:00:00Z 100 0 0
  line tz2 2026-09-24T21:00:00Z 200 0 0
} > "$T/tz-projects/slugA/s1.jsonl"
run_tz() { env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/tz-projects" "$US" "$@"; }

tz_txt=$(run_tz --since '2026-09-24T15:00-05:00')
grep -qF "window: since 2026-09-24 20:00Z" <<<"$tz_txt" \
  && ! grep -qF "15:00Z" <<<"$tz_txt" \
  && ok "numeric UTC offset text output prints true UTC (20:00Z, not 15:00Z)" \
  || bad "numeric UTC offset text output: $tz_txt"

tz_json=$(run_tz --since '2026-09-24T15:00-05:00' --json)
[ "$(jq -r '.since' <<<"$tz_json")" = "2026-09-24T20:00:00+00:00" ] \
  && [ "$(jq -r '.total_weighted' <<<"$tz_json")" = "200" ] \
  && ok "numeric UTC offset JSON since is canonical +00:00 and filters at 20:00Z (200)" \
  || bad "numeric UTC offset JSON: $(jq -c '{since, total_weighted}' <<<"$tz_json")"

tz_excl=$(run_tz --since '2026-09-24T15:00-05:00' --until '2026-09-24T22:30+02:00' --json | jq -r .total_weighted)
tz_incl=$(run_tz --since '2026-09-24T15:00-05:00' --until '2026-09-24T23:30+02:00' --json | jq -r .total_weighted)
[ "$tz_excl" = "0" ] && [ "$tz_incl" = "200" ] \
  && ok "--until numeric UTC offset normalizes to UTC (22:30+02:00 excludes 21:00Z; 23:30+02:00 includes it)" \
  || bad "--until numeric UTC offset failed: excl=$tz_excl incl=$tz_incl"

tz_lowerz=$(run_tz --since '2026-09-24T20:00z' --json)
[ "$(jq -r '.since' <<<"$tz_lowerz")" = "2026-09-24T20:00:00+00:00" ] \
  && [ "$(jq -r '.total_weighted' <<<"$tz_lowerz")" = "200" ] \
  && ok "lowercase trailing z timestamp parses cleanly to UTC" \
  || bad "lowercase z failed: $(jq -c '{since, total_weighted}' <<<"$tz_lowerz")"

err_bad_since=$(run_tz --since not-a-date 2>&1); rc=$?
[ "$rc" = 2 ] && ! grep -q "Traceback" <<<"$err_bad_since" && grep -q "invalid --since timestamp" <<<"$err_bad_since" \
  && ok "invalid --since exits 2 with clean stderr (no Traceback)" \
  || bad "invalid --since failed (rc $rc): $err_bad_since"

err_bad_until=$(run_tz --since 2026-09-24T20:00Z --until not-a-date 2>&1); rc=$?
[ "$rc" = 2 ] && ! grep -q "Traceback" <<<"$err_bad_until" && grep -q "invalid --until timestamp" <<<"$err_bad_until" \
  && ok "invalid --until exits 2 with clean stderr (no Traceback)" \
  || bad "invalid --until failed (rc $rc): $err_bad_until"

err_bad_probe=$(run_tz --since 2026-09-24T20:00Z --probe bad 2026-09-24T21:00Z 2>&1); rc=$?
[ "$rc" = 2 ] && ! grep -q "Traceback" <<<"$err_bad_probe" && grep -q "invalid --probe timestamp" <<<"$err_bad_probe" \
  && ok "invalid --probe exits 2 with clean stderr (no Traceback)" \
  || bad "invalid --probe failed (rc $rc): $err_bad_probe"

printf '{"type":"assistant","timestamp":"not-a-ts","requestId":"r-bad","message":{"id":"m-bad","model":"claude-sonnet-4-6","usage":{"input_tokens":50,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}\n' >> "$T/tz-projects/slugA/s1.jsonl"
printf '{"type":"assistant","timestamp":12345,"requestId":"r-bad2","message":{"id":"m-bad2","model":"claude-sonnet-4-6","usage":{"input_tokens":50,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}\n' >> "$T/tz-projects/slugA/s1.jsonl"
tz_badline=$(run_tz --since '2026-09-24T20:00Z' --json)
[ "$(jq -r '[.total_weighted, .unparseable_lines] | join(",")' <<<"$tz_badline")" = "200,2" ] \
  && ok "malformed JSONL timestamps are skipped and counted in unparseable_lines without crashing" \
  || bad "malformed JSONL timestamps: $(jq -c '{total_weighted, unparseable_lines}' <<<"$tz_badline")"

# --- --session ID prefix filter (TASK-319) ---
mkdir -p "$T/sess-projects/slugA/s1/subagents" "$T/sess-projects/slugA/s0/subagents" \
         "$T/sess-projects/slugA/sess-abc123/subagents" "$T/sess-projects/slugA/sess-xyz999" \
         "$T/sess-projects/slugB/s1"
line ss_s1_m 2026-09-24T02:00:00Z 50 0 0 > "$T/sess-projects/slugA/s1.jsonl"
line ss_s1_sub 2026-09-24T02:01:00Z 0 2 0 > "$T/sess-projects/slugA/s1/subagents/agent-1.jsonl"
line ss_s0_sub 2026-09-24T02:02:00Z 40 0 0 > "$T/sess-projects/slugA/s0/subagents/agent-0.jsonl"
line ss_ab_m 2026-09-24T02:03:00Z 100 0 0 > "$T/sess-projects/slugA/sess-abc123.jsonl"
line ss_ab_sub 2026-09-24T02:04:00Z 0 4 0 > "$T/sess-projects/slugA/sess-abc123/subagents/agent-a.jsonl"
line ss_xy_m 2026-09-24T02:05:00Z 300 0 0 > "$T/sess-projects/slugA/sess-xyz999.jsonl"
line ss_b_s1 2026-09-24T02:06:00Z 70 0 0 > "$T/sess-projects/slugB/s1.jsonl"
line ss_b_s2 2026-09-24T02:07:00Z 90 0 0 > "$T/sess-projects/slugB/s2.jsonl"

mkdir -p "$T/sess-state/claude-usage"
{ rd 10.0 1790208000 10.0
  rd 40.0 1790229600 40.0
} > "$T/sess-state/claude-usage/readings.jsonl"
run_sess() { env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/sess-projects" XDG_STATE_HOME="$T/sess-state" "$US" "$@"; }

js_s1=$(run_sess --since 2026-09-24T01:00Z --session s1 --json)
[ "$(jq -r '[.total_weighted, .main_weighted, .subagent_weighted, .files] | join(",")' <<<"$js_s1")" = "130,120,10,3" ] \
  && ok "--session s1 counts s1.jsonl + s1/subagents across folders, excludes s0/s2/sess-*" \
  || bad "--session s1 failed: $(jq -c '{total_weighted, main_weighted, subagent_weighted, files}' <<<"$js_s1")"

js_pref=$(run_sess --since 2026-09-24T01:00Z --session sess-ab --json)
[ "$(jq -r '[.total_weighted, .main_weighted, .subagent_weighted, .files] | join(",")' <<<"$js_pref")" = "120,100,20,2" ] \
  && ok "--session sess-ab matches sess-abc123 main + subagents and excludes sess-xyz999" \
  || bad "--session sess-ab failed: $(jq -c '{total_weighted, main_weighted, subagent_weighted, files}' <<<"$js_pref")"

js_rep=$(run_sess --since 2026-09-24T01:00Z --session sess-ab --session sess-xy --json)
[ "$(jq -r '[.total_weighted, .files] | join(",")' <<<"$js_rep")" = "420,3" ] \
  && ok "repeatable --session sess-ab --session sess-xy counts both" \
  || bad "repeatable --session failed: $(jq -c '{total_weighted, files}' <<<"$js_rep")"

js_and=$(run_sess --since 2026-09-24T01:00Z --slug slugA --session s1 --json)
[ "$(jq -r '[.total_weighted, .main_weighted, .subagent_weighted, .files] | join(",")' <<<"$js_and")" = "60,50,10,2" ] \
  && ok "--slug slugA --session s1 intersects both filters" \
  || bad "--slug + --session failed: $(jq -c '{total_weighted, main_weighted, subagent_weighted, files}' <<<"$js_and")"

js_pts=$(run_sess --since 2026-09-24T01:00Z --until 2026-09-24T05:30Z --points --by-session --session s1 --json)
[ "$(jq -r '(.points.by_session | keys | sort | join(",")) == "slugA/s1,slugB/s1"' <<<"$js_pts")" = true ] \
  && [ "$(jq -r '([.points.by_session[]] | add) - 30 | if . < 0 then -. else . end < 0.05' <<<"$js_pts")" = true ] \
  && ok "--points --by-session --session s1 reports only matching sessions summing to delta" \
  || bad "--points --by-session --session s1 failed: $(jq -c .points.by_session <<<"$js_pts")"

err_empty_sess=$(run_sess --since 2026-09-24T01:00Z --session "" 2>&1); rc=$?
[ "$rc" = 2 ] && ! grep -q "Traceback" <<<"$err_empty_sess" && grep -q -- "--session cannot be empty" <<<"$err_empty_sess" \
  && ok "empty --session exits 2 with clean stderr" \
  || bad "empty --session failed (rc $rc): $err_empty_sess"

# --session with --fit and --probe (reuses $RLOG_FIT 8-interval readings)
mkdir -p "$T/sess-fit-projects/slugA/sess-abc123/subagents" "$T/sess-fit-projects/slugB"
{ line o1 "$(iso 1790300400)" 2000000 0 0 text claude-opus-4-6
  line h2 "$(iso 1790300700)" 10000000 0 0 text claude-haiku-4
  line o4 "$(iso 1790301300)" 4000000 0 0 text claude-opus-4-6
} > "$T/sess-fit-projects/slugA/sess-abc123.jsonl"
line o3 "$(iso 1790301000)" 1000000 0 0 text claude-opus-4-6 > "$T/sess-fit-projects/slugA/sess-abc123/subagents/agent-1.jsonl"
{ line h5 "$(iso 1790301600)" 10000000 0 0 text claude-haiku-4
  line o8 "$(iso 1790302500)" 3000000 0 0 text claude-opus-4-6
  line h8 "$(iso 1790302500)" 5000000 0 0 text claude-haiku-4
} > "$T/sess-fit-projects/slugA/sess-xyz999.jsonl"
{ line g1 "$(iso 1790300400)" 1000000 0 0 text glm-x
  line h3 "$(iso 1790301000)" 5000000 0 0 text claude-haiku-4
  line h4 "$(iso 1790301300)" 10000000 0 0 text claude-haiku-4
} > "$T/sess-fit-projects/slugB/sess-abc999.jsonl"
{ line o5 "$(iso 1790301600)" 2000000 0 0 text claude-opus-4-6
  line o6 "$(iso 1790301900)" 6000000 0 0 text claude-opus-4-6
  line h7 "$(iso 1790302200)" 20000000 0 0 text claude-haiku-4
} > "$T/sess-fit-projects/slugB/sess-other.jsonl"

run_sfit() { env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/sess-fit-projects" XDG_STATE_HOME="$T/fit-state" "$US" "$@"; }
jsf_all=$(run_sfit --since "$START_WIN" --until "$END_WIN" --fit --json)
jsf_sess=$(run_sfit --since "$START_WIN" --until "$END_WIN" --session sess-abc123 --fit --json)
jsf_nofit=$(run_sfit --since "$START_WIN" --until "$END_WIN" --session sess-abc123 --json)
[ "$(jq -S .fit <<<"$jsf_all")" = "$(jq -S .fit <<<"$jsf_sess")" ] \
  && [ "$(jq -S '{total_weighted, files, usage_lines}' <<<"$jsf_sess")" = "$(jq -S '{total_weighted, files, usage_lines}' <<<"$jsf_nofit")" ] \
  && ok "--session with --fit: fit is byte-identical to unfiltered --fit; report fields match non---fit" \
  || bad "--session with --fit mismatch"

jsf_probe=$(run_sfit --since "$START_WIN" --until "$END_WIN" --probe "$P_START" "$P_END" --session sess-abc123 --json)
s_run_est=$(jq -r '.probe.run.estimate_total' <<<"$jsf_probe")
jsf_probe_both=$(run_sfit --since "$START_WIN" --until "$END_WIN" --probe "$P_START" "$P_END" --session sess-abc --json)
sb_run_est=$(jq -r '.probe.run.estimate_total' <<<"$jsf_probe_both")
jsf_probe_and=$(run_sfit --since "$START_WIN" --until "$END_WIN" --probe "$P_START" "$P_END" --slug slugA --session sess-abc --json)
sand_run_est=$(jq -r '.probe.run.estimate_total' <<<"$jsf_probe_and")
awk -v e1="$s_run_est" -v e2="$sb_run_est" -v e3="$sand_run_est" \
  'BEGIN { exit !(e1 >= 4.05 && e1 <= 4.95 && e2 >= 5.5 && e2 <= 6.5 && e3 >= 4.05 && e3 <= 4.95) }' \
  && ok "--probe with --session (and --slug + --session) scopes probe.run accurately (4.5 / 6.0 / 4.5 pts)" \
  || bad "--probe with --session failed: e1=$s_run_est e2=$sb_run_est e3=$sand_run_est"

out_sfit_only=$(run_sfit --since "$START_WIN" --until "$END_WIN" --session sess-abc123 --fit)
grep -qF "note: --fit uses all sessions (ignoring --session for the fit)" <<<"$out_sfit_only" \
  && ! grep -qF "ignoring --slug for the fit" <<<"$out_sfit_only" \
  && ok "--session with --fit prints the --session note" \
  || bad "--session --fit text note failed: $out_sfit_only"

out_sfit_both=$(run_sfit --since "$START_WIN" --until "$END_WIN" --slug slugA --session sess-abc123 --probe "$P_START" "$P_END")
grep -qF "note: --fit uses all sessions (ignoring --session for the fit)" <<<"$out_sfit_both" \
  && grep -qF "note: --fit uses all project folders (ignoring --slug for the fit)" <<<"$out_sfit_both" \
  && ok "--slug + --session with --probe preserves both fit notes" \
  || bad "--slug + --session --probe notes failed: $out_sfit_both"

# --- Symlinked transcript dirs + cycle safety (TASK-319) ---
EXT="$T/ext-store"
PSYM="$T/sym-projects"
mkdir -p "$EXT/ext-proj" "$EXT/ext-sess/subagents" "$EXT/ext-sub" "$EXT/ext-mined" "$EXT/shared-sess/subagents"
mkdir -p "$PSYM/slugSym/s_real" "$PSYM/slugSym/cycA" "$PSYM/slugSym/cycB" "$PSYM/slugDia"

line sm1 2026-09-24T02:00:00Z 10 0 0 > "$EXT/ext-proj/s_ext.jsonl"
line sm2 2026-09-24T02:01:00Z 20 0 0 > "$EXT/ext-sess/subagents/agent-s.jsonl"
line sm3 2026-09-24T02:02:00Z 30 0 0 > "$EXT/ext-sub/agent-sub.jsonl"
line sm4 2026-09-24T02:03:00Z 40 0 0 > "$EXT/ext-file.jsonl"
line sm_mined 2026-09-24T02:04:00Z 9999 0 0 > "$EXT/ext-mined/ignored.jsonl"
line sm5 2026-09-24T02:05:00Z 50 0 0 > "$EXT/shared-sess/subagents/agent-d.jsonl"

ln -s "$EXT/ext-proj" "$PSYM/projLink"
ln -s "$EXT/ext-sess" "$PSYM/slugSym/slink"
ln -s "$EXT/ext-sub" "$PSYM/slugSym/s_real/subagents"
ln -s "$EXT/ext-file.jsonl" "$PSYM/slugSym/sfile.jsonl"
ln -s "$EXT/ext-mined" "$PSYM/slugSym/mined-corpus"
ln -s "$PSYM/slugSym" "$PSYM/slugSym/loop_parent"
ln -s "$PSYM/slugSym/cycB" "$PSYM/slugSym/cycA/to_b"
ln -s "$PSYM/slugSym/cycA" "$PSYM/slugSym/cycB/to_a"
ln -s "$T/no-such-dir" "$PSYM/slugSym/dangling_dir"
ln -s "$T/no-such-file.jsonl" "$PSYM/slugSym/dangling_file.jsonl"
ln -s "$T/no-such-proj" "$PSYM/danglingProj"
ln -s "$EXT/shared-sess" "$PSYM/slugDia/d1"
ln -s "$EXT/shared-sess" "$PSYM/slugDia/d2"

run_sym() { env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$PSYM" "$US" "$@"; }
jsym=$(run_sym --since 2026-09-24T01:00Z --json); rc=$?
[ "$rc" = 0 ] \
  && [ "$(jq -r '[.total_weighted, .main_weighted, .subagent_weighted, .by_slug.projLink, .by_slug.slugSym, .by_slug.slugDia] | join(",")' <<<"$jsym")" = "150,50,100,10,90,50" ] \
  && ok "symlinked project/session/subagents/file swept with right scope & slug, mined-corpus skipped, cycles & dangling safe" \
  || bad "symlink sweep failed (rc $rc): $(jq -c '{total_weighted, main_weighted, subagent_weighted, by_slug}' <<<"$jsym")"

jsym_slink=$(run_sym --since 2026-09-24T01:00Z --session slink --json)
jsym_sreal=$(run_sym --since 2026-09-24T01:00Z --session s_real --json)
jsym_sfile=$(run_sym --since 2026-09-24T01:00Z --session sfile --json)
jsym_sext=$(run_sym --since 2026-09-24T01:00Z --session s_ext --json)
jsym_d2=$(run_sym --since 2026-09-24T01:00Z --slug slugDia --session d2 --json)
[ "$(jq -r '[.total_weighted, .subagent_weighted] | join(",")' <<<"$jsym_slink")" = "20,20" ] \
  && [ "$(jq -r '[.total_weighted, .subagent_weighted] | join(",")' <<<"$jsym_sreal")" = "30,30" ] \
  && [ "$(jq -r '[.total_weighted, .main_weighted] | join(",")' <<<"$jsym_sfile")" = "40,40" ] \
  && [ "$(jq -r '[.total_weighted, .main_weighted] | join(",")' <<<"$jsym_sext")" = "10,10" ] \
  && [ "$(jq -r '[.total_weighted, .subagent_weighted] | join(",")' <<<"$jsym_d2")" = "50,50" ] \
  && ok "symlinked entries attribute to exact lexical session & scope (including sibling diamond d2)" \
  || bad "symlink session attribution failed"

# --- Timestamp, mode-contract, and symlink hardening probes ---
# 1. Timestamp overflow, date+offset ambiguity, falsey timestamps, non-dict JSONL lines
err_ovf_since=$(run_tz --since '9999-12-31T23:59:59-01:00' 2>&1); rc=$?
[ "$rc" = 2 ] && ! grep -q "Traceback" <<<"$err_ovf_since" && grep -q "invalid --since timestamp" <<<"$err_ovf_since" \
  && ok "overflow --since (9999-12-31T23:59:59-01:00) exits 2 with clean stderr" \
  || bad "overflow --since failed (rc $rc): $err_ovf_since"

err_date_off=$(run_tz --since '2026-09-24+02:00' 2>&1); rc=$?
[ "$rc" = 2 ] && ! grep -q "Traceback" <<<"$err_date_off" && grep -q "invalid --since timestamp" <<<"$err_date_off" \
  && ok "date-only + offset --since (2026-09-24+02:00) exits 2 with clean stderr" \
  || bad "date-only + offset --since failed (rc $rc): $err_date_off"

err_double_tz=$(run_tz --since '2026-09-24T20:00+02:00Z' 2>&1); rc=$?
[ "$rc" = 2 ] && ! grep -q "Traceback" <<<"$err_double_tz" && grep -q "invalid --since timestamp" <<<"$err_double_tz" \
  && ok "double offset --since (2026-09-24T20:00+02:00Z) exits 2 with clean stderr" \
  || bad "double offset --since failed (rc $rc): $err_double_tz"

err_basic_off=$(run_tz --since '20260924+02:00' 2>&1); rc=$?
[ "$rc" = 2 ] && ! grep -q "Traceback" <<<"$err_basic_off" && grep -q "invalid --since timestamp" <<<"$err_basic_off" \
  && ok "basic date + offset --since (20260924+02:00) exits 2 with clean stderr" \
  || bad "basic date + offset --since failed (rc $rc): $err_basic_off"

err_date_z=$(run_tz --since '2026-09-24Z' 2>&1); rc=$?
[ "$rc" = 2 ] && ! grep -q "Traceback" <<<"$err_date_z" && grep -q "invalid --since timestamp" <<<"$err_date_z" \
  && ok "date-only + Z --since (2026-09-24Z) exits 2 with clean stderr" \
  || bad "date-only + Z --since failed (rc $rc): $err_date_z"

mkdir -p "$T/tz-edge-projects/slugA"
{ line tze1 2026-09-24T21:00:00Z 200 0 0
  printf '{"type":"assistant","timestamp":"0001-01-01T00:00:00+01:00","requestId":"r-ovf","message":{"id":"m-ovf","model":"claude-sonnet-4-6","usage":{"input_tokens":50,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}\n'
  printf '{"type":"assistant","timestamp":"","requestId":"r-empty","message":{"id":"m-empty","model":"claude-sonnet-4-6","usage":{"input_tokens":50,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}\n'
  printf '{"type":"assistant","timestamp":0,"requestId":"r-zero","message":{"id":"m-zero","model":"claude-sonnet-4-6","usage":{"input_tokens":50,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}\n'
  printf '{"type":"assistant","timestamp":false,"requestId":"r-false","message":{"id":"m-false","model":"claude-sonnet-4-6","usage":{"input_tokens":50,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}\n'
  printf '{"type":"assistant","timestamp":"20260924+02:00","requestId":"r-basic-off","message":{"id":"m-basic-off","model":"claude-sonnet-4-6","usage":{"input_tokens":50,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}\n'
  printf '{"type":"assistant","timestamp":"2026-09-24Z","requestId":"r-date-z","message":{"id":"m-date-z","model":"claude-sonnet-4-6","usage":{"input_tokens":50,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}\n'
  printf '["usage"]\n'
} > "$T/tz-edge-projects/slugA/s1.jsonl"
tz_edge=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/tz-edge-projects" "$US" --since '2026-09-24T20:00Z' --json)
[ "$(jq -r '[.total_weighted, .unparseable_lines] | join(",")' <<<"$tz_edge")" = "200,7" ] \
  && ok "JSONL overflow, empty/zero/false/malformed-shape timestamps, and non-dict lines count in unparseable_lines without crashing (200,7)" \
  || bad "JSONL timestamp/non-dict edge cases failed: $(jq -c '{total_weighted, unparseable_lines}' <<<"$tz_edge")"

# 2. Mode-contract gaps: --no-dedupe --session, plain --points --session, --session=-dash, --session --json, --probe --session cross-session dup
mkdir -p "$T/nd-sess-projects/slugA"
{ line nd_dup 2026-09-24T02:00:00Z 100 0 0
  line nd_dup 2026-09-24T02:00:00Z 100 0 0
} > "$T/nd-sess-projects/slugA/s0.jsonl"
{ line nd_dup 2026-09-24T02:00:00Z 10 2 0
  line nd_dup 2026-09-24T02:00:00Z 10 6 0
} > "$T/nd-sess-projects/slugA/s1.jsonl"
js_nd=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/nd-sess-projects" "$US" --since 2026-09-24T01:00Z --no-dedupe --session s1 --json)
[ "$(jq -r '[.total_weighted, .usage_lines, .messages_counted, .files] | join(",")' <<<"$js_nd")" = "60,2,2,1" ] \
  && ok "--no-dedupe --session s1 counts exact raw total for s1 only (60, 2 lines, 1 file)" \
  || bad "--no-dedupe --session s1 failed: $(jq -c '{total_weighted, usage_lines, messages_counted, files}' <<<"$js_nd")"

js_pts_plain=$(run_sess --since 2026-09-24T01:00Z --until 2026-09-24T05:30Z --points --session s1 --json)
[ "$(jq -r '(.points | has("by_session") | not) and ((.points.by_slug | keys | sort | join(",")) == "slugA,slugB") and ((([.points.by_slug[]] | add) - .points.weekly_delta | if . < 0 then -. else . end) < 0.05)' <<<"$js_pts_plain")" = true ] \
  && ok "plain --points --session s1: .points.by_slug shares sum to weekly_delta without by_session" \
  || bad "plain --points --session s1 failed: $(jq -c '.points | {weekly_delta, by_slug, has_by_session: has("by_session")}' <<<"$js_pts_plain")"

mkdir -p "$T/dash-sess-projects/slugA"
line dm1 2026-09-24T02:00:00Z 33 0 0 > "$T/dash-sess-projects/slugA/-dash-1.jsonl"
line dm2 2026-09-24T02:00:00Z 99 0 0 > "$T/dash-sess-projects/slugA/other.jsonl"
js_dash=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/dash-sess-projects" "$US" --since 2026-09-24T01:00Z --session=-dash --json)
[ "$(jq -r '[.total_weighted, .files] | join(",")' <<<"$js_dash")" = "33,1" ] \
  && ok "--session=-dash matches dash-leading session id -dash-1 (33, 1 file)" \
  || bad "--session=-dash failed: $(jq -c '{total_weighted, files}' <<<"$js_dash")"

err_sess_missing=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/dash-sess-projects" "$US" --since 2026-09-24T01:00Z --session --json 2>&1); rc=$?
[ "$rc" = 2 ] && ! grep -q "Traceback" <<<"$err_sess_missing" && grep -q -- "--session" <<<"$err_sess_missing" \
  && ok "--session --json exits 2 (does not swallow --json as session value)" \
  || bad "--session --json failed (rc $rc): $err_sess_missing"

mkdir -p "$T/probe-dup-projects/slugA" "$T/probe-dup-projects/slugB"
{ line o1 "$(iso 1790300400)" 2000000 0 0 text claude-opus-4-6
  line h2 "$(iso 1790300700)" 10000000 0 0 text claude-haiku-4
  line h5 "$(iso 1790301600)" 10000000 0 0 text claude-haiku-4
  line o8 "$(iso 1790302500)" 3000000 0 0 text claude-opus-4-6
  line h8 "$(iso 1790302500)" 5000000 0 0 text claude-haiku-4
} > "$T/probe-dup-projects/slugA/s0.jsonl"
{ line o1 "$(iso 1790300400)" 2000000 0 0 text claude-opus-4-6
  line o3 "$(iso 1790301000)" 1000000 0 0 text claude-opus-4-6
  line o4 "$(iso 1790301300)" 4000000 0 0 text claude-opus-4-6
} > "$T/probe-dup-projects/slugA/s1.jsonl"
cp "$PF/slugB/s.jsonl" "$T/probe-dup-projects/slugB/s.jsonl"
jp_dup=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/probe-dup-projects" XDG_STATE_HOME="$T/fit-state" \
         "$US" --since "$START_WIN" --until "$END_WIN" --probe "$P_START" "$P_END" --session s1 --json)
dup_all_opus=$(jq -r '.probe.all.spend_M.opus' <<<"$jp_dup")
dup_run_opus=$(jq -r '.probe.run.spend_M.opus' <<<"$jp_dup")
dup_run_est=$(jq -r '.probe.run.estimate_total' <<<"$jp_dup")
dup_tw=$(jq -r '.total_weighted' <<<"$jp_dup")
awk -v a="$dup_all_opus" -v r="$dup_run_opus" -v e="$dup_run_est" -v tw="$dup_tw" \
  'BEGIN { exit !(a == 7.0 && r == 7.0 && tw == 7000000 && e >= 3.15 && e <= 3.85) }' \
  && ok "--probe --session s1 cross-session dup: probe.all dedupes globally (7.0M) while probe.run still includes s1 reply (7.0M, ~3.5 pts)" \
  || bad "--probe --session cross-session dup failed (all_opus=$dup_all_opus run_opus=$dup_run_opus run_est=$dup_run_est tw=$dup_tw)"

# 3. Symlink hardening: .files count, top-level mined-corpus (real dir + symlink), back_to_root & self_root under timeout 10
[ "$(jq -r '.files' <<<"$jsym")" = "6" ] \
  && ok "symlink sweep reports exact pre-dedupe .files count (6)" \
  || bad "symlink sweep .files count: $(jq -r '.files' <<<"$jsym")"

mkdir -p "$PSYM/mined-corpus"
line sm_top_mined 2026-09-24T02:06:00Z 8888 0 0 > "$PSYM/mined-corpus/ignored.jsonl"
ln -s "$PSYM" "$PSYM/slugSym/back_to_root"
ln -s "$PSYM" "$PSYM/self_root"
jsym_hard=$(timeout 60 env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$PSYM" "$US" --since 2026-09-24T01:00Z --json); rc=$?
[ "$rc" = 0 ] \
  && [ "$(jq -r '[.files, .total_weighted, .main_weighted, .subagent_weighted, .by_slug.projLink, .by_slug.slugSym, .by_slug.slugDia, (.by_slug | has("mined-corpus")), (.by_slug | has("self_root"))] | join(",")' <<<"$jsym_hard")" = "6,150,50,100,10,90,50,false,false" ] \
  && ok "symlink hardening (timeout 10): top-level mined-corpus dir, back_to_root, and self_root skipped with exact .files=6 and no cross-attribution" \
  || bad "symlink hardening failed (rc $rc): $(jq -c '{files, total_weighted, main_weighted, subagent_weighted, by_slug}' <<<"$jsym_hard")"

mkdir -p "$T/sym-mined-link"
ln -s "$EXT/ext-proj" "$T/sym-mined-link/projLink"
ln -s "$EXT/ext-mined" "$T/sym-mined-link/mined-corpus"
jsym_mlink=$(timeout 60 env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/sym-mined-link" "$US" --since 2026-09-24T01:00Z --json); rc=$?
[ "$rc" = 0 ] \
  && [ "$(jq -r '[.files, .total_weighted, (.by_slug | has("mined-corpus"))] | join(",")' <<<"$jsym_mlink")" = "1,10,false" ] \
  && ok "symlink hardening: top-level mined-corpus symlink skipped (files=1, total=10)" \
  || bad "top-level mined-corpus symlink failed (rc $rc): $(jq -c '{files, total_weighted, by_slug}' <<<"$jsym_mlink")"

# 4. Malformed usage token counts and non-list iterations count in unparseable_lines
mkdir -p "$T/malformed-usage/slugA"
{ line mu_ok 2026-09-24T02:00:00Z 10 0 0
  printf '{"type":"assistant","timestamp":"2026-09-24T02:01:00Z","requestId":"r-bad-out","message":{"id":"m-bad-out","model":"claude-sonnet-4-6","usage":{"input_tokens":0,"output_tokens":"bad","cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}\n'
  printf '{"type":"assistant","timestamp":"2026-09-24T02:02:00Z","requestId":"r-iter5","message":{"id":"m-iter5","model":"claude-sonnet-4-6","usage":{"input_tokens":0,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"iterations":5}}}\n'
  printf '{"type":"assistant","timestamp":"2026-09-24T02:03:00Z","requestId":"r-bad-it","message":{"id":"m-bad-it","model":"claude-sonnet-4-6","usage":{"input_tokens":0,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"iterations":[{"type":"advisor_message","model":"claude-opus-4-6","input_tokens":"bad","output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}]}}}\n'
} > "$T/malformed-usage/slugA/s1.jsonl"
mu_out=$(timeout 60 env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/malformed-usage" "$US" --since 2026-09-24T01:00Z --json); mu_rc=$?
[ "$mu_rc" = 0 ] && [ "$(jq -r '[.total_weighted, .unparseable_lines] | join(",")' <<<"$mu_out")" = "10,3" ] \
  && ok "malformed usage token counts and non-list iterations count in unparseable_lines without crashing (10,3)" \
  || bad "malformed usage tokens / non-list iterations failed (rc $mu_rc): $(jq -c '{total_weighted, unparseable_lines}' <<<"$mu_out")"

# 5. Cache-read weight is per model (TASK-472): 1000 cache-read tokens per reply.
# Weights: opus-5-5 0.05 (50), sonnet-5-5 0.05 (50), fable-5-2 0.025 (25), opus-5 0.1 (100),
# haiku-5-5 0.1 (100), dated opus-5-5 0.05 (50). Sum 375.
CR="$T/cache-projects"; mkdir -p "$CR/slugC"
{ line cr1 2026-09-24T02:00:00Z 0 0 1000 text claude-opus-5-5
  line cr2 2026-09-24T02:01:00Z 0 0 1000 text claude-sonnet-5-5
  line cr3 2026-09-24T02:02:00Z 0 0 1000 text claude-fable-5-2
  line cr4 2026-09-24T02:03:00Z 0 0 1000 text claude-opus-5
  line cr5 2026-09-24T02:04:00Z 0 0 1000 text claude-haiku-5-5
  line cr6 2026-09-24T02:05:00Z 0 0 1000 text claude-opus-5-5-20261001
} > "$CR/slugC/s1.jsonl"
crj=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$CR" "$US" --since 2026-09-24T01:00Z --json); cr_rc=$?
[ "$cr_rc" = 0 ] && [ "$(jq .total_weighted <<<"$crj")" = 375 ] \
  && ok "cache-read weight per model: total 375" \
  || bad "cache-read total (rc $cr_rc): $(jq -c '{total_weighted, by_model}' <<<"$crj")"
[ "$(jq -r '[.by_model["claude-opus-5-5"].weighted, .by_model["claude-sonnet-5-5"].weighted, .by_model["claude-fable-5-2"].weighted, .by_model["claude-opus-5"].weighted, .by_model["claude-haiku-5-5"].weighted, .by_model["claude-opus-5-5-20261001"].weighted] | join(",")' <<<"$crj")" = "50,50,25,100,100,50" ] \
  && ok "cache-read weight per model: opus-5-5 50, sonnet-5-5 50, fable-5-2 25, opus-5 100, haiku-5-5 100, dated opus-5-5 50" \
  || bad "cache-read per model $(jq -c '[.by_model[].weighted]' <<<"$crj")"
# Model ids match by whole family prefix: opus-5-50 is a different model from opus-5-5 and reads at the 0.1x default.
C50="$T/cache-opus50-projects"; mkdir -p "$C50/slugC"
{ line c1 2026-09-24T02:00:00Z 0 0 1000 text claude-fable-5-1
  line c2 2026-09-24T02:01:00Z 0 0 1000 text claude-mythos-5-1
  line c3 2026-09-24T02:02:00Z 0 0 1000 text claude-mythos-5-2
  line c4 2026-09-24T02:03:00Z 0 0 1000 text claude-opus-5-50
} > "$C50/slugC/s1.jsonl"
c50j=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$C50" "$US" --since 2026-09-24T01:00Z --json); c50_rc=$?
[ "$c50_rc" = 0 ] && [ "$(jq -r '[.by_model["claude-fable-5-1"].weighted, .by_model["claude-mythos-5-1"].weighted, .by_model["claude-mythos-5-2"].weighted, .by_model["claude-opus-5-50"].weighted] | join(",")' <<<"$c50j")" = "25,25,25,100" ] \
  && ok "cache-read weight: fable-5-1 and both mythos 25; opus-5-50 is not opus-5-5" \
  || bad "cache-read weight fable-5-1/mythos/opus-5-50 (rc $c50_rc): $(jq -c '[.by_model[].weighted]' <<<"$c50j" 2>/dev/null)"

# 6. One-hour cache writes weigh 2x and 5.6 cache reads 0.05x (TASK-473). Every row has its own model id.
W1="$T/onehour-projects"; mkdir -p "$W1/slugD"
wl() { # id model cache_read cache_creation [raw cache_creation split JSON]
  printf '{"type":"assistant","timestamp":"2026-09-24T02:00:00Z","requestId":"r-%s","message":{"id":"%s","model":"%s","content":[{"type":"text"}],"usage":{"input_tokens":0,"output_tokens":0,"cache_read_input_tokens":%s,"cache_creation_input_tokens":%s%s}}}\n' \
    "$1" "$1" "$2" "$3" "$4" "${5:+,\"cache_creation\":$5}"
}
{ wl w56o claude-opus-5-6 1000 0
  wl w56s claude-sonnet-5-6 1000 0
  wl w1h-all claude-sonnet-4-6-all 0 1000 '{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":1000}'
  wl w1h-mix claude-sonnet-4-6-mix 0 1000 '{"ephemeral_5m_input_tokens":600,"ephemeral_1h_input_tokens":400}'
  wl w1h-none claude-sonnet-4-6-none 0 1000
  wl w-bad-cc claude-sonnet-4-6-badcc 0 1000 '"oops"'
  wl w-bad-str claude-sonnet-4-6-badstr 0 1000 '{"ephemeral_1h_input_tokens":"400"}'
  wl w-bad-true claude-sonnet-4-6-badtrue 0 1000 '{"ephemeral_1h_input_tokens":true}'
  wl w-bad-neg claude-sonnet-4-6-badneg 0 1000 '{"ephemeral_1h_input_tokens":-400}'
  wl w-over claude-sonnet-4-6-over 0 1000 '{"ephemeral_1h_input_tokens":5000}'
  printf '%s\n' '{"type":"assistant","timestamp":"2026-09-24T02:00:00Z","requestId":"r-w-adv","message":{"id":"w-adv","model":"claude-sonnet-4-6-adv","content":[{"type":"text"}],"usage":{"input_tokens":0,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"iterations":[{"type":"advisor_message","model":"claude-opus-5-6-adv","input_tokens":0,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":1000,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":1000}}]}}}'
} > "$W1/slugD/s1.jsonl"
w1j=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$W1" "$US" --since 2026-09-24T01:00Z --json); w1_rc=$?
[ "$w1_rc" = 0 ] && [ "$(jq -r '[.by_model["claude-opus-5-6"].weighted, .by_model["claude-sonnet-5-6"].weighted] | join(",")' <<<"$w1j")" = "50,50" ] \
  && ok "cache-read weight: opus-5-6 50, sonnet-5-6 50" \
  || bad "5.6 cache-read weight (rc $w1_rc): $(jq -c '[.by_model["claude-opus-5-6"].weighted, .by_model["claude-sonnet-5-6"].weighted]' <<<"$w1j" 2>/dev/null)"
[ "$w1_rc" = 0 ] && [ "$(jq -r '[.by_model["claude-sonnet-4-6-all"].weighted, .by_model["claude-sonnet-4-6-mix"].weighted, .by_model["claude-sonnet-4-6-none"].weighted] | join(",")' <<<"$w1j")" = "2000,1550,1250" ] \
  && ok "one-hour cache writes weigh 2x: all 2000, mixed 1550, no split 1250" \
  || bad "one-hour cache writes: $(jq -c '[.by_model["claude-sonnet-4-6-all"].weighted, .by_model["claude-sonnet-4-6-mix"].weighted, .by_model["claude-sonnet-4-6-none"].weighted]' <<<"$w1j" 2>/dev/null)"
[ "$w1_rc" = 0 ] && [ "$(jq -r '[.by_model["claude-sonnet-4-6-badcc"].weighted, .by_model["claude-sonnet-4-6-badstr"].weighted, .by_model["claude-sonnet-4-6-badtrue"].weighted, .by_model["claude-sonnet-4-6-badneg"].weighted, .by_model["claude-sonnet-4-6-over"].weighted, .unparseable_lines] | join(",")' <<<"$w1j")" = "1250,1250,1250,1250,2000,0" ] \
  && ok "a bad or oversize one-hour split never hides the line or overcharges it: 1250 x4, oversize 2000, unparseable 0" \
  || bad "bad or oversize splits: $(jq -c '[.by_model["claude-sonnet-4-6-badcc"].weighted, .by_model["claude-sonnet-4-6-badstr"].weighted, .by_model["claude-sonnet-4-6-badtrue"].weighted, .by_model["claude-sonnet-4-6-badneg"].weighted, .by_model["claude-sonnet-4-6-over"].weighted, .unparseable_lines]' <<<"$w1j" 2>/dev/null)"
[ "$w1_rc" = 0 ] && [ "$(jq -r '.by_model["claude-opus-5-6-adv"].weighted' <<<"$w1j")" = "2000" ] \
  && ok "an advisor iteration's one-hour cache writes weigh 2x" \
  || bad "advisor iteration one-hour: $(jq -c '.by_model["claude-opus-5-6-adv"]' <<<"$w1j" 2>/dev/null)"

# 7. Counts that are not finite numbers, and what unparseable_lines counts.
run_in() { local p=$1; shift; timeout 60 env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$p" "$US" "$@"; }
ul() { # id usage-json
  printf '{"type":"assistant","timestamp":"2026-09-24T02:00:00Z","requestId":"r-%s","message":{"id":"%s","model":"claude-sonnet-4-6","usage":%s}}\n' "$1" "$1" "$2"
}
uj() { # in out cache_creation [more usage members]
  printf '{"input_tokens":%s,"output_tokens":%s,"cache_read_input_tokens":0,"cache_creation_input_tokens":%s%s}' "$1" "$2" "$3" "${4:-}"
}
# The NaN one-hour split is no split: its line stays counted, at 1.25x (1250).
NF="$T/nonfinite-projects"; mkdir -p "$NF/slugA"
{ ul nf-ok   "$(uj 10 0 0)"
  ul nf-nan  "$(uj 0 NaN 0)"
  ul nf-inf  "$(uj 0 Infinity 0)"
  ul nf-split "$(uj 0 0 1000 ',"cache_creation":{"ephemeral_1h_input_tokens":NaN}')"
  ul nf-bool "$(uj 0 true 0)"
  ul nf-big  "$(uj "$(printf '1%0399d' 0)" 0 0)"
  ul nf-huge "$(uj 0 1e308 0)"
} > "$NF/slugA/s1.jsonl"
nfj=$(run_in "$NF" --since 2026-09-24T01:00Z --json 2>&1); nf_rc=$?
[ "$nf_rc" = 0 ] && [ "$(jq -r '[.total_weighted, .main_weighted, .unparseable_lines] | join(",")' <<<"$nfj")" = "1260,1260,5" ] \
  && ok "NaN, Infinity, boolean, 400-digit and 1e308 counts are unparseable, a NaN one-hour split is no split (1260, 5)" \
  || bad "non-finite counts (rc $nf_rc): $(tail -n 3 <<<"$nfj")"

SA="$T/skip-adv-projects"; mkdir -p "$SA/slugA"
bad_adv='{"type":"advisor_message","model":"claude-opus-4-6","input_tokens":"bad","output_tokens":0}'
ul sa-1 "$(uj 10 0 0 ",\"iterations\":[$bad_adv,$bad_adv]")" > "$SA/slugA/s1.jsonl"
sa_got="$(run_in "$SA" --since 2026-09-24T01:00Z --json | jq -r '[.total_weighted, .unparseable_lines] | join(",")')"
sa_got="$sa_got $(run_in "$SA" --since 2026-09-24T01:00Z --no-dedupe --json | jq -r '[.total_weighted, .unparseable_lines] | join(",")')"
[ "$sa_got" = "10,1 10,1" ] \
  && ok "one line with two bad advisor entries adds 1 to unparseable_lines, with and without --no-dedupe" \
  || bad "two bad advisor entries: $sa_got"

SR="$T/skip-reply-projects"; mkdir -p "$SR/slugA"
{ for _ in 1 2 3; do ul sr-1 "$(uj 0 '"bad"' 0)"; done; } > "$SR/slugA/s1.jsonl"
sr_got="$(run_in "$SR" --since 2026-09-24T01:00Z --json | jq .unparseable_lines)"
sr_got="$sr_got,$(run_in "$SR" --since 2026-09-24T01:00Z --no-dedupe --json | jq .unparseable_lines)"
[ "$sr_got" = "1,3" ] \
  && ok "three streamed records of one reply with a bad value add 1, and 3 under --no-dedupe" \
  || bad "streamed bad records: $sr_got, want 1,3"

# A bad usage and a bad iterations line before --since and inside the --probe window.
SW="$T/skip-window-projects"; mkdir -p "$SW"; cp -R "$PF/slugA" "$PF/slugB" "$SW/"
{ printf '{"type":"assistant","timestamp":"%s","requestId":"r-sw1","message":{"id":"sw-1","model":"claude-opus-4-6","usage":%s}}\n' "$(iso 1790300400)" "$(uj 0 '"bad"' 0)"
  printf '{"type":"assistant","timestamp":"%s","requestId":"r-sw2","message":{"id":"sw-2","model":"claude-opus-4-6","usage":%s}}\n' "$(iso 1790300400)" "$(uj 0 0 0 ',"iterations":5')"
} >> "$SW/slugA/s.jsonl"
run_sw() { timeout 60 env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$SW" XDG_STATE_HOME="$T/fit-state" "$US" "$@"; }
sw_out=$(run_sw --since "$(iso 1790300600)" --until "$END_WIN" --probe "$P_START" "$P_END" --json)
sw_in=$(run_sw --since "$START_WIN" --until "$END_WIN" --probe "$P_START" "$P_END" --json)
sw_got="$(jq -r '[.unparseable_lines, has("probe")] | join(",")' <<<"$sw_out") $(jq .unparseable_lines <<<"$sw_in")"
[ "$sw_got" = "0,true 2" ] \
  && ok "bad lines outside the report window but inside the --probe window add 0 (2 when the report covers them)" \
  || bad "bad lines vs report window: $sw_got, want 0,true 2"

# A list id, an object requestId, a list model and an advisor iteration with a numeric model each
# make their line unparseable, with and without --no-dedupe; a negative count is unparseable too.
BI="$T/bad-identity-projects"; mkdir -p "$BI/slugA"
{ ul bi-ok "$(uj 10 0 0)"
  printf '{"type":"assistant","timestamp":"2026-09-24T02:00:00Z","requestId":"r-bi-1","message":{"id":["bi-1"],"model":"claude-sonnet-4-6","usage":%s}}\n' "$(uj 0 0 0)"
  printf '{"type":"assistant","timestamp":"2026-09-24T02:00:00Z","requestId":{"x":1},"message":{"id":"bi-2","model":"claude-sonnet-4-6","usage":%s}}\n' "$(uj 0 0 0)"
  printf '{"type":"assistant","timestamp":"2026-09-24T02:00:00Z","requestId":"r-bi-3","message":{"id":"bi-3","model":["claude-sonnet-4-6"],"usage":%s}}\n' "$(uj 0 0 0)"
  printf '{"type":"assistant","timestamp":"2026-09-24T02:00:00Z","requestId":"r-bi-4","message":{"id":"bi-4","model":"claude-sonnet-4-6","usage":%s}}\n' "$(uj 0 0 0 ',"iterations":[{"type":"advisor_message","model":7,"input_tokens":0,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}]')"
} > "$BI/slugA/s1.jsonl"
bi_got=$(run_in "$BI" --since 2026-09-24T01:00Z --json | jq -r '[.total_weighted, .unparseable_lines] | join(",")')
bi_got="$bi_got $(run_in "$BI" --since 2026-09-24T01:00Z --no-dedupe --json | jq -r '[.total_weighted, .unparseable_lines] | join(",")')"
[ "$bi_got" = "10,4 10,4" ] \
  && ok "list id, object requestId, list model and numeric advisor model are unparseable, with and without --no-dedupe (10,4)" \
  || bad "bad identity or model values: $bi_got, want 10,4 10,4"

NG="$T/negative-projects"; mkdir -p "$NG/slugA"
{ ul ng-ok "$(uj 10 0 0)"; ul ng-neg "$(uj 0 -5 0)"; } > "$NG/slugA/s1.jsonl"
ng_got=$(run_in "$NG" --since 2026-09-24T01:00Z --json | jq -r '[.total_weighted, .unparseable_lines] | join(",")')
[ "$ng_got" = "10,1" ] \
  && ok "a negative output_tokens is unparseable (10,1)" \
  || bad "negative output_tokens: $ng_got, want 10,1"

# 8. A dated 5.6 id takes its family's cache-read weight.
DC="$T/dated-cache-projects"; mkdir -p "$DC/slugA"
{ line dc1 2026-09-24T02:00:00Z 0 0 1000 text claude-opus-5-6-20260924
  line dc2 2026-09-24T02:00:00Z 0 0 1000 text claude-sonnet-5-6-20260924
} > "$DC/slugA/s1.jsonl"
dc_got=$(run_in "$DC" --since 2026-09-24T01:00Z --json | jq -r '[.by_model["claude-opus-5-6-20260924"].weighted, .by_model["claude-sonnet-5-6-20260924"].weighted] | join(",")')
[ "$dc_got" = "50,50" ] \
  && ok "dated 5.6 ids take the 0.05x cache-read weight" \
  || bad "dated 5.6 cache-read weight: $dc_got"

# 9. The sweep's cache-read weights agree with price-table's per-token rates.
prices=$(timeout 60 env -i HOME="$T" PATH=/usr/bin:/bin "$(dirname "$US")/price-table" --emit)
xc=$(timeout 60 env -i HOME="$T" PATH=/usr/bin:/bin python3 -I -B -c '
import json, runpy, sys
weights = runpy.run_path(sys.argv[1], run_name="usage_sweep")["CACHE_READ_WEIGHTS"]
rows = json.load(sys.stdin)["modelPricing"]["overrides"]
compared, missing, wrong = 0, [], []
for prefix, w in weights:
    keys = [k for k in rows if k.startswith(prefix)]
    if not keys:
        missing.append(prefix)
    for k in keys:
        compared += 1
        if abs(rows[k]["cacheRead"] / rows[k]["input"] - w) > 1e-9:
            wrong.append("%s: cacheRead/input is not %s" % (k, w))
# The two prefixes have a cache weight but no price-table row yet; drop each from this set when its row lands.
allowed = {"claude-mythos-5-1", "claude-mythos-5-2"}
wrong += ["no price row for %s" % p for p in missing if p not in allowed]
print("%d rows compared; no row for: %s" % (compared, " ".join(missing) or "none"), *wrong, sep="; ")
sys.exit(1 if wrong or not compared else 0)
' "$US" <<<"$prices" 2>&1); xc_rc=$?
[ "$xc_rc" = 0 ] \
  && ok "CACHE_READ_WEIGHTS matches price-table cacheRead / input ($xc)" \
  || bad "cache-read weights vs price-table (rc $xc_rc): $xc"

# --- --process (TASK-46): the call sequence behind the weighted bill ---
# Every write is one-hour; every call has output 100 and input 0 unless a row says otherwise.
pc() { # id ts input output cache_read cache_write [model]
  printf '{"type":"assistant","timestamp":"%s","requestId":"r-%s","message":{"id":"%s","model":"%s","content":[{"type":"text"}],"usage":{"input_tokens":%s,"output_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":%s,"cache_creation":{"ephemeral_1h_input_tokens":%s}}}}\n' \
    "$2" "$1" "$1" "${7:-claude-opus-5-6}" "$3" "$4" "$5" "$6" "$6"
}
pb() { # uuid ts trigger postTokens
  printf '{"type":"system","subtype":"compact_boundary","uuid":"%s","timestamp":"%s","compactMetadata":{"trigger":"%s","postTokens":%s}}\n' "$1" "$2" "$3" "$4"
}
PR="$T/process-projects"; mkdir -p "$PR/slugP/a/subagents"
{ pc c1 2026-09-24T10:00:00Z 0 100 0 100000
  pc c2 2026-09-24T10:01:00Z 0 100 100000 100000
  pb b1 2026-09-24T10:02:00Z auto 40000
  pc c3 2026-09-24T10:03:00Z 0 100 20000 80000
  pc c4 2026-09-24T10:04:00Z 0 100 100000 0
  pc c5 2026-09-24T10:05:00Z 0 100 100000 4000
  pb b2 2026-09-24T10:06:00Z manual 30000
  pc c6 2026-09-24T12:00:00Z 0 100 0 50000
  pc c7 2026-09-24T12:01:00Z 0 100 50000 0
  pb b3 2026-09-24T12:02:00Z auto 10000
  pc c8 2026-09-24T12:03:00Z 0 100 10000 10000
} > "$PR/slugP/a.jsonl"
{ pc c9 2026-09-24T10:00:00Z 0 100 0 60000
  pc c10 2026-09-24T12:00:00Z 0 100 0 60000
  pc c11 2026-09-24T12:01:00Z 0 100 0 60000
} > "$PR/slugP/b.jsonl"
head -n 4 "$PR/slugP/a.jsonl" > "$PR/slugP/c.jsonl"; pc c12 2026-09-24T13:00:00Z 0 100 100000 0 >> "$PR/slugP/c.jsonl"
{ pb b4 2026-09-24T14:00:00Z auto 5000
  printf '{"type":"assistant","timestamp":"2026-09-24T14:01:00Z","requestId":"r-c13","message":{"id":"c13","model":"claude-opus-5-6","content":[{"type":"text"}],"usage":{"input_tokens":0,"output_tokens":100,"cache_read_input_tokens":0,"cache_creation_input_tokens":10000,"cache_creation":{"ephemeral_1h_input_tokens":10000},"iterations":[{"type":"advisor_message","model":"claude-opus-5-6","input_tokens":200,"output_tokens":10,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}]}}}\n'
} > "$PR/slugP/d.jsonl"
pc e1 2026-09-24T11:00:00Z 5000 0 0 0 glm-5.3 > "$PR/slugP/e.jsonl"
pc sa1 2026-09-24T10:30:00Z 1000 100 0 0 > "$PR/slugP/a/subagents/agent-x.jsonl"

pj=$(run_in "$PR" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z --process --json)
W='{"count":4,"auto":3,"manual":1,"unmeasured":1,"open":1,"judged":2,"paid_off":1,"never":0,"old_context_median":104000,"new_context_median":50000,"summary_median":20000,"write_median":50000,"break_even_median":12,"calls_after_median":1.5,"rebuild_write_weighted":280000,"growth_per_call":1333.3}'
jq -e --argjson want "$W" '.process.compactions | {count,auto,manual,unmeasured,open,judged,paid_off,never,old_context_median,new_context_median,summary_median,write_median,break_even_median,calls_after_median,rebuild_write_weighted,growth_per_call} == $want' <<<"$pj" >/dev/null \
  && ok "--process: compactions match the hand count" || bad "--process: compactions $(jq -c '.process.compactions' <<<"$pj")"
K='{"kinds":{"input":{"tokens":1200,"weighted":1200},"output":{"tokens":1410,"weighted":7050},"cache_read":{"tokens":480000,"weighted":24000},"cache_write":{"tokens":534000,"weighted":1068000}},"billed_weighted":1100250,"unbilled_weighted":5000,"main_weighted":1098750,"subagent_weighted":1500}'
jq -e --argjson want "$K" '(.process | {kinds,billed_weighted,unbilled_weighted,main_weighted,subagent_weighted}) == $want and .total_weighted == 1105250' <<<"$pj" >/dev/null \
  && ok "--process: the four kinds and the totals match the hand count" || bad "--process: kinds $(jq -c '.process | {kinds,billed_weighted,unbilled_weighted,main_weighted,subagent_weighted}' <<<"$pj")"
jq -e '.process.calls == {count:13, context_mean:78000, context_median:60000} and .process.starts == {count:2, context_median:80000, write_weighted:320000}' <<<"$pj" >/dev/null \
  && ok "--process: calls and starts match the hand count" || bad "--process: calls/starts $(jq -c '.process | {calls,starts}' <<<"$pj")"
jq -e '.process.rewrites == {idle:{count:1, write_weighted:120000}, other:{count:1, write_weighted:120000}}' <<<"$pj" >/dev/null \
  && ok "--process: rewrites match the hand count" || bad "--process: rewrites $(jq -c '.process.rewrites' <<<"$pj")"

pu=$(run_in "$PR" --since 2026-09-24T01:00Z --until 2026-09-24T10:05:30Z --process --json)
jq -e '.process.compactions | .judged == 0 and .paid_off == 0 and .open == 1' <<<"$pu" >/dev/null \
  && ok "--process: an --until before b2 leaves b1's segment open (judged 0, paid_off 0, open 1)" || bad "--process: until 10:05:30 $(jq -c '.process.compactions' <<<"$pu")"
ps=$(run_in "$PR" --since 2026-09-24T10:01:30Z --until 2026-09-25T00:00Z --process --json)
jq -e '.process.compactions.old_context_median == 104000 and .process.starts.count == 0 and .process.calls.count == 10' <<<"$ps" >/dev/null \
  && ok "--process: a --since after c2 still measures b1 against c2 (old-context median 104000) and drops the a.jsonl start" || bad "--process: since 10:01:30 $(jq -c '.process | {compactions: .compactions.old_context_median, starts, calls: .calls.count}' <<<"$ps")"
run_in "$PR" --since 2026-09-24T01:00Z --process --no-dedupe >/dev/null 2>&1; x1=$?
run_in "$PR" --since 2026-09-24T01:00Z --process --fit >/dev/null 2>&1; x2=$?
run_in "$PR" --since 2026-09-24T01:00Z --process --probe 2026-09-24T10:00Z 2026-09-24T11:00Z >/dev/null 2>&1; x3=$?
[ "$x1 $x2 $x3" = "2 2 2" ] && ok "--process with --no-dedupe, --fit or --probe exits 2" || bad "--process conflicts exit codes: $x1 $x2 $x3"
pn=$(run_in "$PR" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z --json)
jq -e 'has("process") | not' <<<"$pn" >/dev/null && ok "without --process the JSON has no process key" || bad "process key present without --process"
ptxt=$(run_in "$PR" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z --process)
grep -qF "process (Claude models only):" <<<"$ptxt" && grep -qF "note: the call that writes a compaction's summary is not in the logs, so its cost is not counted" <<<"$ptxt" \
  && ok "--process text output has the process heading and the summary-cost note" || bad "--process text output"

OF="$T/old-file-projects"; mkdir -p "$OF/slugO"
{ pc o9 2026-09-24T10:00:00Z 0 100 0 60000
  pc o10 2026-09-24T12:00:00Z 0 100 0 60000
  pc o11 2026-09-24T12:01:00Z 0 100 0 60000
} > "$OF/slugO/old.jsonl"; touch -d 2026-09-23T00:00Z "$OF/slugO/old.jsonl"
pc n1 2026-09-24T10:00:00Z 0 100 0 1000 > "$OF/slugO/new.jsonl"
jo=$(run_in "$OF" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z --json)
jq -e '.files_skipped_old == 1 and .files == 1' <<<"$jo" >/dev/null && ok "a file last written before the window is skipped and counted in files_skipped_old" || bad "old-file skip: $(jq -c '{files, files_skipped_old}' <<<"$jo")"
jo2=$(run_in "$OF" --since 2026-09-22T00:00Z --until 2026-09-25T00:00Z --json)
jq -e '.files_skipped_old == 0 and .files == 2' <<<"$jo2" >/dev/null && ok "the same old-mtime file is read when --since starts before it" || bad "old-file read: $(jq -c '{files, files_skipped_old}' <<<"$jo2")"

FM="$T/five-min-projects"; mkdir -p "$FM/slugF"
printf '{"type":"assistant","timestamp":"2026-09-24T10:00:00Z","requestId":"r-x1","message":{"id":"x1","model":"claude-opus-5-6","usage":{"input_tokens":0,"output_tokens":100,"cache_read_input_tokens":0,"cache_creation_input_tokens":100000}}}\n' > "$FM/slugF/f.jsonl"
printf '{"type":"assistant","timestamp":"2026-09-24T10:10:00Z","requestId":"r-x2","message":{"id":"x2","model":"claude-opus-5-6","usage":{"input_tokens":0,"output_tokens":100,"cache_read_input_tokens":0,"cache_creation_input_tokens":60000}}}\n' >> "$FM/slugF/f.jsonl"
jf=$(run_in "$FM" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z --process --json)
jq -e '.process.rewrites == {idle:{count:1, write_weighted:75000}, other:{count:0, write_weighted:0}}' <<<"$jf" >/dev/null \
  && ok "five-minute lifetime: a write 10 minutes after the last one is an idle rewrite at 1.25x (75000)" || bad "five-minute rewrite: $(jq -c '.process.rewrites' <<<"$jf")"

# A copied call resolves a waiting boundary the way an original call does: in a forked file the
# first original call after a copied boundary is the rewrite candidate, not the post-compaction call.
CP="$T/copy-projects"; mkdir -p "$CP/slugC"
{ pc c1 2026-09-24T10:00:00Z 0 100 0 100000
  pb b1 2026-09-24T10:01:00Z auto 40000
  pc c3 2026-09-24T10:02:00Z 0 100 0 80000
} > "$CP/slugC/a.jsonl"
{ cat "$CP/slugC/a.jsonl"
  pc c4 2026-09-24T12:02:00Z 0 100 0 80000
} > "$CP/slugC/b.jsonl"
pcp=$(run_in "$CP" --since 2026-09-24T09:00Z --until 2026-09-25T00:00Z --process --json)
jq -e '.process.rewrites == {idle:{count:1, write_weighted:160000}, other:{count:0, write_weighted:0}} and .process.starts.count == 1 and .process.compactions.count == 1' <<<"$pcp" >/dev/null \
  && ok "--process: a copied call resolves a waiting boundary (idle 1 / 160000, starts 1, compactions 1)" || bad "--process: copy resolves boundary $(jq -c '{rewrites: .process.rewrites, starts: .process.starts.count, compactions: .process.compactions.count}' <<<"$pcp")"

# a. An open segment past its break-even is judged and paid off before the segment ends. The rebuild
# writes 10000 and reads 10000 against 50000 before: break-even 12 calls. Twelve calls follow, the
# 12th at 10:14; cut at 10:13:30, the 11 calls before it leave the segment open.
PG="$T/open-paid-projects"; mkdir -p "$PG/slugG"
{ pc g0 2026-09-24T10:00:00Z 0 100 0 50000
  pb g1 2026-09-24T10:01:00Z auto 10000
  pc g2 2026-09-24T10:02:00Z 0 100 10000 10000
  for m in $(seq 3 14); do pc "g$m" "2026-09-24T10:$(printf %02d "$m"):00Z" 0 100 20000 0; done
} > "$PG/slugG/g.jsonl"
pgj=$(run_in "$PG" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z --process --json)
jq -e '.process.compactions | .paid_off == 1 and .judged == 1 and .open == 0' <<<"$pgj" >/dev/null \
  && ok "--process: an open segment past its break-even counts (paid_off 1, judged 1, open 0)" || bad "--process: open past break-even $(jq -c '.process.compactions' <<<"$pgj")"
pgc=$(run_in "$PG" --since 2026-09-24T01:00Z --until 2026-09-24T10:13:30Z --process --json)
jq -e '.process.compactions | .paid_off == 0 and .judged == 0 and .open == 1' <<<"$pgc" >/dev/null \
  && ok "--process: the same segment cut before its break-even call stays open (paid_off 0, judged 0, open 1)" || bad "--process: cut before break-even $(jq -c '.process.compactions' <<<"$pgc")"

# b. A compaction whose first call carries more context than the old one never repays: its
# break-even is never. Beside a compaction that repays at once (break-even 0.0), the median of the
# two is inf, so it is null; the never-repaid one is judged when the next boundary closes it.
NV="$T/never-projects"; mkdir -p "$NV/slugV"
{ pc v0 2026-09-24T10:00:00Z 0 100 0 50000
  pb v1 2026-09-24T10:01:00Z auto 10000
  pc v2 2026-09-24T10:02:00Z 0 100 50000 0
  pb v3 2026-09-24T10:03:00Z manual 10000
  pc v4 2026-09-24T10:04:00Z 0 100 0 60000
  pb v5 2026-09-24T10:05:00Z manual 10000
} > "$NV/slugV/v.jsonl"
pnv=$(run_in "$NV" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z --process --json)
jq -e '.process.compactions | .never == 1 and .judged == 2 and .paid_off == 1 and .break_even_median == null' <<<"$pnv" >/dev/null \
  && ok "--process: a compaction that can never repay counts as never 1 and makes the break-even median null" || bad "--process: never $(jq -c '.process.compactions' <<<"$pnv")"
# The same fixture cut after the never-repaid compaction's first call (v4, 10:04) and before the next
# boundary (v5, 10:05): its segment is still open, and a compaction that can never repay is judged anyway.
pnc=$(run_in "$NV" --since 2026-09-24T01:00Z --until 2026-09-24T10:04:30Z --process --json)
jq -e '.process.compactions | .never == 1 and (.judged - .paid_off) == 1 and .open == 0' <<<"$pnc" >/dev/null \
  && ok "--process: a still-open compaction that can never repay is judged" || bad "--process: still-open never $(jq -c '.process.compactions' <<<"$pnc")"
pnt=$(run_in "$NV" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z --process)
grep -qF "median break-even never calls vs median 0 calls after; 1 of 2 judged ones paid off (1 can never repay); 0 still open" <<<"$pnt" \
  && ok "--process text prints 'median break-even never' for a never-repaid compaction" || bad "--process text never line"

# c. A non-Claude call with context in the middle of a segment ends it (judged 1, not paid: 1 call
# after against a break-even of 12). A compaction whose next call is non-Claude is unmeasured.
NC="$T/nonclaude-projects"; mkdir -p "$NC/slugN"
{ pc n0 2026-09-24T10:00:00Z 0 100 0 50000
  pb n1 2026-09-24T10:01:00Z auto 10000
  pc n2 2026-09-24T10:02:00Z 0 100 10000 10000
  pc n3 2026-09-24T10:03:00Z 0 100 20000 0
  pc n4 2026-09-24T10:04:00Z 5000 0 0 0 glm-5.3
  pb n5 2026-09-24T10:05:00Z manual 10000
  pc n6 2026-09-24T10:06:00Z 5000 0 0 0 glm-5.3
} > "$NC/slugN/n.jsonl"
pnc=$(run_in "$NC" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z --process --json)
jq -e '.process.compactions | .count == 2 and .judged == 1 and .paid_off == 0 and .open == 0 and .unmeasured == 1' <<<"$pnc" >/dev/null \
  && ok "--process: a non-Claude call ends a segment (judged 1, open 0) and a compaction followed by one is unmeasured 1" || bad "--process: non-Claude ends $(jq -c '.process.compactions' <<<"$pnc")"

# d. --by-session with --process: the session's calls, compactions, paid-off and open counts.
# slugP/a: calls c1..c8 (8), compactions b1..b3 (3), b2 paid off, b3 still open.
pbs=$(run_in "$PR" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z --process --by-session --json)
jq -e '.process.by_session["slugP/a"] | .calls == 8 and .compactions == 3 and .paid_off == 1 and .open == 1' <<<"$pbs" >/dev/null \
  && ok "--process --by-session: slugP/a has calls 8, compactions 3, paid_off 1, open 1" || bad "--process --by-session json $(jq -c '.process.by_session["slugP/a"]' <<<"$pbs")"
pbt=$(run_in "$PR" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z --process --by-session)
grep -qE '^    slugP/a +.*main-loop calls +8 .*compactions 3 \(1 paid off, 1 still open\)$' <<<"$pbt" \
  && ok "--process --by-session text line says main-loop calls and still open" || bad "--process --by-session text line"

# e. A compact_boundary line that is not JSON, and one with a bad timestamp, are not unparseable
# lines: the count is the same with and without --process (the usage line cut off is the one count).
UL="$T/unparse-projects"; mkdir -p "$UL/slugU"
{ printf '{"type":"system","subtype":"compact_boundary","uuid":"u1",\n'
  printf '{"type":"system","subtype":"compact_boundary","uuid":"u2","timestamp":"not-a-time","compactMetadata":{"trigger":"auto"}}\n'
  printf '{"type":"assistant","timestamp":"2026-09-24T10:00:00Z","message":{"usage"\n'
} > "$UL/slugU/u.jsonl"
ule=$(run_in "$UL" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z --json | jq -c '.unparseable_lines')
ulp=$(run_in "$UL" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z --process --json | jq -c '.unparseable_lines')
[ "$ule" = 1 ] && [ "$ulp" = 1 ] && ok "unparseable_lines is 1 with and without --process (compact_boundary lines are not counted)" || bad "unparseable_lines without process $ule, with process $ulp"

# f. The text output says how many old files were not opened.
ot=$(run_in "$OF" --since 2026-09-24T01:00Z --until 2026-09-25T00:00Z)
grep -qF "note: 1 file(s) last written before the window were not opened" <<<"$ot" \
  && ok "the text output notes the old file that was not opened" || bad "text output lacks the not-opened note"

# A line nested too deep (RecursionError, not ValueError) is skipped like a broken line, in a transcript
# and in the readings log, and the good lines around it still count. The stack is pinned: how deep is
# too deep follows the stack size.
deep=$(deep_json)
mkdir -p "$T/plain-projects/slugP" "$T/deep-projects/slugD"
{ line g1 2026-09-24T02:00:00Z 10 2 0 text; line g2 2026-09-24T02:10:00Z 20 4 0 text; } > "$T/plain-projects/slugP/s.jsonl"
{ line g1 2026-09-24T02:00:00Z 10 2 0 text
  printf '{"type":"assistant","timestamp":"2026-09-24T02:05:00Z","requestId":"r-d1","message":{"id":"d1","model":"claude-sonnet-4-6","content":[{"type":"text"}],"usage":{"input_tokens":99,"output_tokens":9,"cache_read_input_tokens":0}},"x":%s}\n' "$deep"
  line g2 2026-09-24T02:10:00Z 20 4 0 text; } > "$T/deep-projects/slugD/s.jsonl"
tp=$(env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/plain-projects" "$US" --since 2026-09-24T01:00Z --until 2026-09-24T05:00Z --json); rp=$?
td=$( (ulimit -Ss 8192; env -i HOME="$T" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/deep-projects" "$US" --since 2026-09-24T01:00Z --until 2026-09-24T05:00Z --json 2> "$T/deep-t.err") ); rd_t=$?
[ $rp = 0 ] && [ $rd_t = 0 ] && ! grep -q Traceback "$T/deep-t.err" \
  && jq -e '.total_weighted > 0' <<<"$tp" >/dev/null \
  && [ "$(jq .total_weighted <<<"$td")" = "$(jq .total_weighted <<<"$tp")" ] \
  && ok "a transcript line nested too deep is skipped; the usage lines either side still count" \
  || bad "deep transcript line: rc=$rp/$rd_t total plain=$(jq -c .total_weighted <<<"$tp") deep=$(jq -c .total_weighted <<<"$td") err=$(cat "$T/deep-t.err")"

RH="$T/deep-home"; RL_DEEP="$RH/.local/state/claude-usage/readings.jsonl"; mkdir -p "$(dirname "$RL_DEEP")"
{ rd 40.0 1790208000 30.0
  rd 40.0 1790215200 55.0
  printf '{"weekly_pct":40.0,"epoch":1790216000,"five_hour_pct":56.0,"x":%s}\n' "$deep"
  rd 65.0 1790226000 40.0
  rd 65.0 1790229600 70.0; } > "$RL_DEEP"
rj=$( (ulimit -Ss 8192; env -i HOME="$RH" PATH=/usr/bin:/bin CLAUDE_PROJECTS_DIR="$T/plain-projects" "$US" --since 2026-09-24T01:15Z --until 2026-09-24T05:30Z --points --json 2> "$T/deep-r.err") ); rr=$?
[ $rr = 0 ] && ! grep -q Traceback "$T/deep-r.err" \
  && jq -e '.points.readings_used == 4 and .points.readings_skipped == 1' <<<"$rj" >/dev/null \
  && ok "a readings line nested too deep is skipped and counted as skipped; the readings either side are used" \
  || bad "deep readings line: rc=$rr used=$(jq -c .points.readings_used <<<"$rj") skipped=$(jq -c .points.readings_skipped <<<"$rj") err=$(cat "$T/deep-r.err")"

exit $fail
