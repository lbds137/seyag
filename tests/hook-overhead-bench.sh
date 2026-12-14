#!/bin/bash
# Hook overhead bench (TASK-344). NOT a probe — never wired into run-probes.
#
# Times the event dispatcher (`run.sh --event PreToolUse`) per ask tool with
# representative payloads: one warm-up run, then N timed runs (bash `time`
# builtin, TIMEFORMAT='%3R %3U %3S'), and prints one row per tool with the
# hooks-selected count, the median wall time and the total user+sys CPU over
# the N runs. Plus a floor row (dispatcher, nothing selected) and a context
# line (commit, loadavg, date). The script records NOTHING outside stdout;
# payloads and timing scratch live in a mktemp dir removed on exit.
#
# Flags:
#   --runs N      timed runs per row (default 5)
#   --run-dir P   repo root whose hooks tree is measured (default: this
#                 script's repo root). Override to measure ANOTHER checkout,
#                 e.g. the unmodified main checkout, with this script.
#   --only H      single measurement only: H=__none__ runs the event floor
#                 (dispatcher, nothing selected); any other H runs that hook
#                 in single-hook mode (`run.sh H`) with the Bash payload.
#   --json        print the same data as one JSON line instead of the table.
#
# Timings are load-contaminated: compare BEFORE/AFTER tables taken back to
# back on the same machine, and trust the hooks-selected counts and the delta
# shape more than the absolute numbers.

set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUNS=5
RUN_DIR="$REPO"
ONLY=""
JSON=0
while [ $# -gt 0 ]; do
  case "$1" in
    --runs) RUNS=${2:?--runs needs a value}; shift 2 ;;
    --run-dir) RUN_DIR=${2:?--run-dir needs a value}; shift 2 ;;
    --only) ONLY=${2:?--only needs a value}; shift 2 ;;
    --json) JSON=1; shift ;;
    *) echo "hook-overhead-bench: unknown flag $1" >&2; exit 64 ;;
  esac
done
case "$RUNS" in '' | *[!0-9]* | 0) echo "hook-overhead-bench: --runs wants a positive integer" >&2; exit 64 ;; esac
[ -d "$RUN_DIR" ] || { echo "hook-overhead-bench: no such run dir: $RUN_DIR" >&2; exit 64; }
RUN_DIR=$(cd "$RUN_DIR" && pwd) || exit 1
RUNSH="$RUN_DIR/plugins/seyag/hooks/run.sh"
MANIFEST="$RUN_DIR/plugins/seyag/hooks/events.json"
[ -f "$RUNSH" ] || { echo "hook-overhead-bench: no run.sh under $RUN_DIR" >&2; exit 64; }
[ -f "$MANIFEST" ] || MANIFEST="$RUN_DIR/plugins/seyag/hooks/hooks.json"
[ -f "$MANIFEST" ] || { echo "hook-overhead-bench: no manifest under $RUN_DIR" >&2; exit 64; }

TMPD=$(mktemp -d) || exit 1
trap 'rm -rf "$TMPD"' EXIT
# transcript_path: a scratch path that does not exist.
TRANS="$TMPD/nonexistent/t.jsonl"
WALLS="$TMPD/walls" # one "%3R %3U %3S" line per timed run

# The PreToolUse payload for a tool (cwd is the run dir; session_id bench).
payload_for() {
  local tool=$1 obj=""
  case "$tool" in
    Bash) obj='{command:$c}' ;;
    Edit) obj='{file_path:$f,old_string:"a",new_string:"b"}' ;;
    Read) obj='{file_path:$f}' ;;
    SendMessage) obj='{to:$to,message:$m}' ;;
  esac
  jq -nc --arg t "$tool" --arg d "$RUN_DIR" --arg tr "$TRANS" \
    --arg c "git status --short" --arg f "README.md" --arg to "example" --arg m "hi" \
    "{tool_name:\$t,session_id:\"bench\",transcript_path:\$tr,cwd:\$d,tool_input:$obj}"
}

# Hooks selected for a tool: PreToolUse entries whose matcher matches it
# (Claude Code's rule, as run.sh reads it: empty or * = all; a matcher of
# only [A-Za-z0-9_|] is an exact-name list; else a POSIX ERE).
selected_count() {
  local tool=$1 count=0 m
  while IFS= read -r m; do
    case "$m" in
      '' | '*') count=$((count + 1)) ;;
      *[!A-Za-z0-9_|]*) grep -Eq -- "$m" <<<"$tool" && count=$((count + 1)) ;;
      *) grep -Fxq "$tool" <<<"${m//|/$'\n'}" && count=$((count + 1)) ;;
    esac
  done < <(jq -r '.hooks.PreToolUse[]? | ((.matcher // "") | tostring) as $m | .hooks[]? | $m' "$MANIFEST" 2>/dev/null)
  echo "$count"
}

# measure CMD... -> "MEDIAN_WALL TOTAL_CPU" over RUNS timed runs (one warm-up
# first, untimed). Payload must already be at $TMPD/payload. The runs' own
# output goes to scratch files, never to stdout.
TIMEFORMAT='%3R %3U %3S'
measure() {
  local i
  "$@" <"$TMPD/payload" >"$TMPD/out" 2>"$TMPD/err" # warm-up
  : >"$WALLS"
  for ((i = 0; i < RUNS; i++)); do
    { time "$@" <"$TMPD/payload" >"$TMPD/out" 2>"$TMPD/err"; } 2>>"$WALLS"
  done
  sort -n "$WALLS" | awk -v n="$RUNS" '
    NR == int((n - 1) / 2) + 1 { printf "%.3f", $1 }
    { u += $2; s += $3 }
    END { printf " %.2f\n", u + s }'
}

event_cmd() { bash "$RUNSH" --event PreToolUse; }

rows=()
add_row() { rows+=("$1"); }

if [ -n "$ONLY" ]; then
  payload_for Bash >"$TMPD/payload"
  if [ "$ONLY" = "__none__" ]; then
    read -r med cpu <<<"$(measure bash "$RUNSH" --event PreToolUse --only __none__)"
    add_row "floor"$'\t'"0"$'\t'"$med"$'\t'"$cpu"
  else
    read -r med cpu <<<"$(measure bash "$RUNSH" "$ONLY")"
    add_row "$ONLY"$'\t'"1(single)"$'\t'"$med"$'\t'"$cpu"
  fi
else
  for tool in Bash Edit Read SendMessage; do
    payload_for "$tool" >"$TMPD/payload"
    sel=$(selected_count "$tool")
    read -r med cpu <<<"$(measure event_cmd)"
    add_row "$tool"$'\t'"$sel"$'\t'"$med"$'\t'"$cpu"
  done
  payload_for Bash >"$TMPD/payload"
  read -r med cpu <<<"$(measure bash "$RUNSH" --event PreToolUse --only __none__)"
  add_row "floor"$'\t'"0"$'\t'"$med"$'\t'"$cpu"
fi

SHA=$(git -C "$RUN_DIR" rev-parse HEAD 2>/dev/null) || SHA="unknown"
read -r L1 L5 L15 _ <"/proc/loadavg" 2>/dev/null || { L1="?"; L5="?"; L15="?"; }
DATE_STR=$(date "+%Y-%m-%dT%H:%M:%S%z")

if [ "$JSON" = 1 ]; then
  printf '{"run_dir":"%s","runs":%s,"commit":"%s","loadavg":["%s","%s","%s"],"date":"%s","rows":[' \
    "$RUN_DIR" "$RUNS" "$SHA" "$L1" "$L5" "$L15" "$DATE_STR"
  first=1
  for r in "${rows[@]}"; do
    IFS=$'\t' read -r tool sel med cpu <<<"$r"
    [ "$first" = 1 ] && first=0 || printf ','
    printf '{"tool":"%s","selected":"%s","median_wall":%s,"cpu":%s}' "$tool" "$sel" "$med" "$cpu"
  done
  printf ']}\n'
else
  printf '# hook-overhead bench: run-dir=%s runs=%s\n' "$RUN_DIR" "$RUNS"
  printf '# commit=%s loadavg=%s/%s/%s date=%s\n' "$SHA" "$L1" "$L5" "$L15" "$DATE_STR"
  printf '%-12s %10s %14s %16s\n' tool selected median_wall_s cpu_user+sys_s
  for r in "${rows[@]}"; do
    IFS=$'\t' read -r tool sel med cpu <<<"$r"
    printf '%-12s %10s %14s %16s\n' "$tool" "$sel" "$med" "$cpu"
  done
fi
