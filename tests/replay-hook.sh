#!/bin/bash
# tests/replay-hook.sh — replay one Bash-matching seyag hook against the
# Bash commands recorded in local Claude Code session JSONLs, and report what
# it would have blocked.
#
# SECRETS WARNING: the commands this prints are pulled verbatim from real
# recorded sessions and can contain tokens, paths, or other secrets. This
# output is local working material only — never paste it into a commit, PR,
# or tracked doc (same boundary as the session-mining corpus).
#
# Usage: tests/replay-hook.sh <hook-name> [--since N] [--slug SLUG] [--projects-dir DIR] [--tool NAME] [--event PreToolUse|PostToolUse] [--allow-inert] [--max-calls N] [--progress N]
#   <hook-name>          a hook under plugins/seyag/hooks/ (e.g. lossy-pipe-guard);
#                        an unknown name is refused with a one-line error, exit 2.
#   --since N            only JSONLs modified in the last N days (default 7).
#   --slug SLUG          only ~/.claude/projects/SLUG/*.jsonl and
#                        SLUG/*/subagents/*.jsonl (default: every slug).
#   --projects-dir DIR   the projects root (default $HOME/.claude/projects); lets
#                        a probe point this at a fixture instead of real logs.
#   --tool NAME          tool_use name to replay (default Bash; e.g. AskUserQuestion).
#   --event EVENT        PreToolUse or PostToolUse (default PreToolUse).
#   --allow-inert        continue even when a REPLAY-ARMED-BY env var is unset or
#                        empty; without this flag, an inert replay aborts (exit 2).
#   --max-calls N        stop after replaying at most N calls (0 = unlimited,
#                        default 0); eligible files are visited newest-first.
#   --progress N         emit a stderr progress line every N replayed calls
#                        (default 100; 0 disables progress output).
#
# Mechanism: with the default --tool Bash, pulls every Bash tool_use command from
# .message.content[] entries (.type=="tool_use", .name=="Bash", .input.command)
# and builds the hook JSON Claude Code sends ({"tool_name":"Bash",
# "tool_input":{"command":...},"cwd":<entry's cwd, else $HOME>,
# "hook_event_name":<event>,"session_id":<derived per file, see below>}) in the
# SAME jq pass, so a huge command never round-trips through a shell argv.
# With --tool AskUserQuestion (or any non-Bash tool), every main-lane tool_use
# of that name is replayed with {tool_name, tool_input:.input, tool_use_id:.id,
# cwd, hook_event_name:<event>, session_id, transcript_path:<prefix file>},
# plus tool_response:null for PostToolUse, where the prefix file in the
# per-file scratch state dir is cut before the FIRST line whose record carries
# the ask's message.id for PreToolUse, and up to and including the line holding
# the ask's tool_use for PostToolUse. Fed to the hook script DIRECTLY
# (`bash plugins/seyag/hooks/<hook-name>.sh`, not via run.sh — a project
# shipping its own `.claude/hooks/<name>.sh` override makes run.sh exit 0 for
# every command, reading as "nothing blocked"). Each payload is fed on stdin
# from a per-call scratch file (`$REPLAY_STATE/payload.json`, regular file
# rather than a pipe) so early-exit hooks never trigger `SIGPIPE` under
# `pipefail`.
#
# Subagent transcripts (<slug>/<session>/subagents/*.jsonl) are replayed too
# and labelled "(subagent)"; other nested JSONLs (mined-corpus reports) are
# not. session_id is the filename stem, or the parent dir for a subagent.
#
# Hooks run with a fresh per-JSONL-file XDG_STATE_HOME, XDG_RUNTIME_DIR and
# SYG_STATE_DIR (all in a scratch dir removed on exit), and with
# SYG_PR_MONITOR_SEEN_FILE and SYG_PR_BODY_ACK_FILE unset, so a replay never
# reads or writes the caller's state through those paths. The state and
# runtime dirs are wiped and recreated before EACH file's commands, so two
# sessions in one replay start equal — one session's ack never masks a later
# session's identical block. Within one file the state persists across that
# file's commands, as it did live; the next file starts empty. NOT isolated:
# hooks that write a hardcoded /tmp/claude-$(id -u) path
# (dispatch-posture-gate) still use the caller's /tmp state;
# queued-message-receipt, context-size-reminder and context-block-gate honor
# SYG_STATE_DIR and are isolated by the wipe above.
# Also unset (they name files outside those dirs): SYG_LAUNCH_RECORD_DIR,
# SYG_CREDIT_LEDGER, SYG_CLASSIFIER_LEDGER, SYG_DISPATCH_ACK_FILE.
#
# A hit ("block") is a non-zero exit from the hook script, OR, for PreToolUse,
# an exit-0 `permissionDecision` of "ask" or "deny" in its JSON, OR, for
# PostToolUse, a non-empty stdout. Output: one section per hit (`command: <first 200 chars>`
# for Bash, `ask: <first question text, 200 chars, one line>` otherwise; slug;
# the hook's stdout then stderr, under PostToolUse stderr then stdout, first 3
# lines). An exit 2 whose stdout offers a
# rewrite (hookSpecificOutput.updatedInput, no permissionDecision) is counted
# apart, not as blocked: its section is headed `--- rewritten ---` and shows
# `to: <new command, first 200 chars>` in place of the hook's output. Then a
# summary line, whose `, R rewritten` appears only when R > 0:
#   replay-hook: <hook-name>: <blocked>/<total> commands|asks blocked[, R rewritten] across <files> files[ (capped at --max-calls N)][ (INERT: <VAR> unset or empty)]
# A hook that exits 0 unless a switch is set blocks nothing in a run without
# it, so its header may carry `# REPLAY-ARMED-BY: VAR [VAR...]`. The field
# names only the variables, not every condition: a gate may also need its
# target marked (private-term-guard needs the repo public), so an armed replay
# that blocks nothing is not proof by itself. Before creating scratch state or
# running the replay, each named VAR that is unset or empty in this environment
# gets a stderr line (`replay-hook: warning: <hook-name> is inert without <VAR>
# (unset or empty here); export it for this run`), and the summary line gains
# ` (INERT: <VAR> unset or empty)` for each one; tokens that are not shell
# identifiers are skipped. Without `--allow-inert`, any unset/empty valid VAR
# aborts immediately with exit 2 (`replay-hook: aborting inert replay (pass
# --allow-inert to run anyway)`); with `--allow-inert`, the replay proceeds and
# exits 0. The field is for gates only: a hook with side effects (one that
# writes files or state) must not carry it, or a replay would run it for real.
# Nothing else is printed on stdout. Exit 0 even with blocks — a report, not a
# gate.
#
# Eligible JSONLs are discovered with batched `stat`, filtered by `--since`,
# and ordered newest-first (`mtime desc`, tie-broken by path). `--max-calls N`
# caps total replayed calls (visiting newest files first, stopping before any
# uninspected file or call once N is reached). `--progress N` emits periodic
# stderr status lines every N calls (default 100; 0 disables).
#
# Streams each file through one jq pass (malformed lines skipped, not fatal);
# 10+ MB session logs are normal. ~20ms/command observed (one hook spawn per
# command) — a 7-day all-slug run is ~10-12 min (subagent logs roughly double
# the commands; ~17 ms/command measured), not the ~14 min a
# three-jq-spawns-per-command version cost. Both modes stream: an ask replay
# keeps only message ids in memory and appends to its transcript prefix from
# ask to ask instead of copying the log from line 1 each time.

set -uo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
HOOKS_DIR="$REPO/plugins/seyag/hooks"

HOOK_NAME="${1:-}"
if [ -z "$HOOK_NAME" ] || [[ "$HOOK_NAME" == --* ]]; then
  echo "replay-hook: usage: replay-hook.sh <hook-name> [--since N] [--slug SLUG] [--projects-dir DIR] [--tool NAME] [--event PreToolUse|PostToolUse] [--allow-inert] [--max-calls N] [--progress N]" >&2
  exit 2
fi
shift

if [ ! -f "$HOOKS_DIR/$HOOK_NAME.sh" ]; then
  echo "replay-hook: unknown hook '$HOOK_NAME'" >&2
  exit 2
fi

SINCE=7
SLUG=""
PROJECTS_DIR="$HOME/.claude/projects"
TOOL="Bash"
EVENT="PreToolUse"
ALLOW_INERT=0
MAX_CALLS=0
PROGRESS_EVERY=100

need_value() { [ $# -ge 2 ] || { echo "replay-hook: $1 needs a value" >&2; exit 2; }; }
while [ $# -gt 0 ]; do
  case "$1" in
    --since) need_value "$@"; SINCE="$2"; shift 2 ;;
    --slug) need_value "$@"; SLUG="$2"; shift 2 ;;
    --projects-dir) need_value "$@"; PROJECTS_DIR="$2"; shift 2 ;;
    --tool) need_value "$@"; TOOL="$2"; shift 2 ;;
    --event) need_value "$@"; EVENT="$2"; shift 2 ;;
    --allow-inert) ALLOW_INERT=1; shift ;;
    --max-calls) need_value "$@"; MAX_CALLS="$2"; shift 2 ;;
    --progress) need_value "$@"; PROGRESS_EVERY="$2"; shift 2 ;;
    *) echo "replay-hook: unknown argument '$1'" >&2; exit 2 ;;
  esac
done

# Strict canonical decimal (0..999999999): rejects leading zeros (bash octal in
# $((...))) and >=10-digit ints (64-bit / awk double overflow in SINCE * 86400).
[[ "$SINCE" =~ ^(0|[1-9][0-9]{0,8})$ ]] \
  || { echo "replay-hook: --since needs a whole number of days (0-999999999, no leading zeros)" >&2; exit 2; }
[[ "$MAX_CALLS" =~ ^(0|[1-9][0-9]{0,8})$ ]] \
  || { echo "replay-hook: --max-calls needs a non-negative integer (0-999999999, no leading zeros)" >&2; exit 2; }
[[ "$PROGRESS_EVERY" =~ ^(0|[1-9][0-9]{0,8})$ ]] \
  || { echo "replay-hook: --progress needs a non-negative integer (0-999999999, no leading zeros)" >&2; exit 2; }
[ -n "$TOOL" ] || { echo "replay-hook: --tool needs a tool name" >&2; exit 2; }
case "$EVENT" in
  PreToolUse | PostToolUse) ;;
  *) echo "replay-hook: --event must be PreToolUse or PostToolUse" >&2; exit 2 ;;
esac

# Strip a trailing slash: otherwise ${f#"$PROJECTS_DIR"/} below fails to
# strip (double slash mismatch) and slug_name comes out empty.
PROJECTS_DIR=${PROJECTS_DIR%/}

if [ -n "$SLUG" ]; then
  SEARCH_ROOT="$PROJECTS_DIR/$SLUG"
  MAXDEPTH=1
else
  SEARCH_ROOT="$PROJECTS_DIR"
  MAXDEPTH=2
fi
[ -d "$SEARCH_ROOT" ] || { echo "replay-hook: no such directory: $SEARCH_ROOT" >&2; exit 2; }

# REPLAY-ARMED-BY (see the header): a switch the hook needs to act, unset or empty here.
# Checked before creating scratch state or scanning logs so an inert abort does no work.
INERT_SUFFIX=""
ARMED_LINE=$(grep -m1 '^# REPLAY-ARMED-BY:' "$HOOKS_DIR/$HOOK_NAME.sh" 2>/dev/null || true)
if [ -n "$ARMED_LINE" ]; then
  read -r -a ARMED_VARS <<<"${ARMED_LINE#*REPLAY-ARMED-BY:}"
  for armed_var in ${ARMED_VARS[@]+"${ARMED_VARS[@]}"}; do
    [[ "$armed_var" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    if [ -z "${!armed_var:-}" ]; then
      echo "replay-hook: warning: $HOOK_NAME is inert without $armed_var (unset or empty here); export it for this run" >&2
      INERT_SUFFIX="$INERT_SUFFIX (INERT: $armed_var unset or empty)"
    fi
  done
fi
if [ -n "$INERT_SUFFIX" ] && [ "$ALLOW_INERT" -ne 1 ]; then
  echo "replay-hook: aborting inert replay (pass --allow-inert to run anyway)" >&2
  exit 2
fi

# Hook state (see the header): one state and one runtime dir, wiped and
# recreated before each JSONL file's commands.
REPLAY_STATE=$(mktemp -d) || { echo "replay-hook: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$REPLAY_STATE"' EXIT
mkdir -p "$REPLAY_STATE/state" "$REPLAY_STATE/runtime"
chmod 700 "$REPLAY_STATE/runtime"

HOOK_CMD=(
  env -u CLAUDE_PROJECT_DIR -u SYG_PR_MONITOR_SEEN_FILE -u SYG_PR_BODY_ACK_FILE
  -u SYG_LAUNCH_RECORD_DIR -u SYG_CREDIT_LEDGER -u SYG_CLASSIFIER_LEDGER
  -u SYG_DISPATCH_ACK_FILE
  SYG_STATE_DIR="$REPLAY_STATE/state"
  XDG_STATE_HOME="$REPLAY_STATE/state"
  XDG_RUNTIME_DIR="$REPLAY_STATE/runtime"
  PYTHONDONTWRITEBYTECODE=1
  bash "$HOOKS_DIR/$HOOK_NAME.sh"
)

# Invoke the target hook with $1 on stdin via a scratch file rather than a pipe:
# under `set -uo pipefail`, `printf | env ... bash hook` dies on SIGPIPE (rc 141)
# whenever an early-exit hook closes stdin before printf finishes writing (under
# load or deterministically for payloads >64 KB), falsely counting as a block.
# Writes $REPLAY_STATE/payload.json (outside state/runtime so per-file wipes
# leave it alone; cleaned by the EXIT trap) and sets caller-visible `out`, `hit`
# and `rewrite` (the new command when a PreToolUse block offers one, else empty).
run_hook() {
  local hout herr rc
  rewrite=""
  printf '%s' "$1" > "$REPLAY_STATE/payload.json" || { echo "replay-hook: cannot write payload file" >&2; exit 2; }
  if [ "$EVENT" = "PostToolUse" ]; then
    hout=$("${HOOK_CMD[@]}" 4<&- < "$REPLAY_STATE/payload.json" 2>"$REPLAY_STATE/hook.err")
    rc=$?
    herr=$(cat "$REPLAY_STATE/hook.err" 2>/dev/null || true)
    out="${herr}${herr:+${hout:+$'\n'}}${hout}"
    hit=0
    if [ "$rc" -ne 0 ] || [ -n "$hout" ]; then hit=1; fi
  else
    "${HOOK_CMD[@]}" 4<&- < "$REPLAY_STATE/payload.json" >"$REPLAY_STATE/hook.out" 2>"$REPLAY_STATE/hook.err"
    rc=$?
    hit=0
    if [ "$rc" -ne 0 ]; then hit=1; fi
    out=$(cat "$REPLAY_STATE/hook.out" "$REPLAY_STATE/hook.err")
    # Exit 2 with a rewrite candidate on stdout, by the test run.sh's event merge applies.
    if [ "$rc" -eq 2 ] && [ -s "$REPLAY_STATE/hook.out" ]; then
      rewrite=$(jq -r 'objects | select(has("decision") | not) | .hookSpecificOutput | objects
        | select(has("permissionDecision") | not) | .updatedInput | objects | .command | strings' \
        "$REPLAY_STATE/hook.out" 2>/dev/null || true)
    fi
    # An exit-0 ask/deny decision (permissionDecision JSON) is a hit too.
    if [ "$hit" -eq 0 ] && [[ "$out" == *permissionDecision* ]] \
      && jq -e 'select(type == "object") | .hookSpecificOutput.permissionDecision | IN("ask", "deny")' >/dev/null 2>&1 <<<"$out"; then
      hit=1
    fi
  fi
}

# grow_prefix CUT — make $PREFIX_FILE the first CUT lines of $f. Descriptor 4 is
# open on $f and keeps its place between calls: GNU head puts a seekable input
# back to just after the last line it printed, which is why the next call continues there.
grow_prefix() {
  local cut=$1
  if [ "$cut" -lt "$PREFIX_LINES" ]; then
    exec 4< "$f" && : > "$PREFIX_FILE" || { echo "replay-hook: cannot write prefix file" >&2; exit 2; }
    PREFIX_LINES=0
  fi
  if [ "$cut" -gt "$PREFIX_LINES" ]; then
    head -n $((cut - PREFIX_LINES)) <&4 >> "$PREFIX_FILE" || { echo "replay-hook: cannot write prefix file" >&2; exit 2; }
    PREFIX_LINES=$cut
  fi
}

TOTAL=0
BLOCKED=0
REWRITTEN=0
FILES=0
CAPPED=0
UNIT_LABEL="commands"
[ "$TOOL" != "Bash" ] && UNIT_LABEL="asks"

# Epoch cutoff, not `find -mtime`: -mtime's day-bucket semantics differ across
# find implementations (bfs matches -mtime -0; GNU find's docs say it
# shouldn't). --since 0 means "modified after right now" — no existing file
# can satisfy that, so it deterministically yields 0 files.
CUTOFF=$(( $(date +%s) - SINCE * 86400 ))
ELIGIBLE_FILES=()
while IFS=$'\t' read -r _ _path; do
  [ -n "$_path" ] && ELIGIBLE_FILES+=("$_path")
done < <( {
  find "$SEARCH_ROOT" -maxdepth "$MAXDEPTH" -type f -name '*.jsonl' -exec stat -c $'%Y\t%n' {} + 2>/dev/null
  find "$SEARCH_ROOT" -mindepth $((MAXDEPTH + 2)) -maxdepth $((MAXDEPTH + 2)) -type f -regex '.*/subagents/[^/]*\.jsonl' -exec stat -c $'%Y\t%n' {} + 2>/dev/null
} | awk -F'\t' -v cutoff="$CUTOFF" 'NF >= 2 && ($1 + 0) > (cutoff + 0)' | LC_ALL=C sort -t$'\t' -k1,1nr -k2,2 )

TOTAL_FILES=${#ELIGIBLE_FILES[@]}
START_EPOCH=$(date +%s)

maybe_progress() {
  if [ "$PROGRESS_EVERY" -gt 0 ] && [ $((TOTAL % PROGRESS_EVERY)) -eq 0 ]; then
    local elapsed cap_part=""
    elapsed=$(( $(date +%s) - START_EPOCH ))
    [ "$MAX_CALLS" -gt 0 ] && cap_part="/$MAX_CALLS"
    echo "replay-hook: progress: ${TOTAL}${cap_part} ${UNIT_LABEL} (${BLOCKED} blocked, ${FILES}/${TOTAL_FILES} files, ${elapsed}s)" >&2
  fi
}

# report_rewrite <first line> — one section for a hit that offers a rewrite.
report_rewrite() {
  local new="${rewrite//$'\n'/ }"
  new="${new//$'\r'/ }"; new="${new//$'\t'/ }"
  REWRITTEN=$((REWRITTEN + 1))
  printf '%s\n' "--- rewritten ---" "$1" "to: ${new:0:200}" "$slug_label" ""
}

for f in ${ELIGIBLE_FILES[@]+"${ELIGIBLE_FILES[@]}"}; do
  if [ "$MAX_CALLS" -gt 0 ] && [ "$TOTAL" -ge "$MAX_CALLS" ]; then
    CAPPED=1
    break
  fi
  FILES=$((FILES + 1))
  rel=${f#"$PROJECTS_DIR"/}
  case "$rel" in
    */*) slug_name=${rel%%/*} ;;
    *) slug_name="(root)" ;;
  esac
  slug_label="slug: $slug_name"
  case "$rel" in
    */subagents/*) slug_label="$slug_label (subagent)" ;;
  esac
  case "$rel" in
    */subagents/*)
      _sub_dir=${f%/*}
      _parent_dir=${_sub_dir%/*}
      sess_id=${_parent_dir##*/}
      ;;
    *)
      _base=${f##*/}
      sess_id=${_base%.jsonl}
      ;;
  esac

  # Fresh state for this file (see the header): one session's ack must never
  # mask a later session's identical block.
  rm -rf "$REPLAY_STATE/state" "$REPLAY_STATE/runtime"
  mkdir -p "$REPLAY_STATE/state" "$REPLAY_STATE/runtime"
  chmod 700 "$REPLAY_STATE/runtime"

  if [ "$TOOL" = "Bash" ]; then
    while IFS= read -r payload; do
      [ -z "$payload" ] && continue
      if [ "$MAX_CALLS" -gt 0 ] && [ "$TOTAL" -ge "$MAX_CALLS" ]; then
        CAPPED=1
        break
      fi
      TOTAL=$((TOTAL + 1))

      run_hook "$payload"

      if [ "$hit" -eq 1 ]; then
        cmd=$(jq -r '.tool_input.command' <<<"$payload")
        cmd="${cmd//$'\n'/ }"; cmd="${cmd//$'\r'/ }"; cmd="${cmd//$'\t'/ }"
        if [ -n "$rewrite" ]; then
          report_rewrite "command: ${cmd:0:200}"
        else
          BLOCKED=$((BLOCKED + 1))
          echo "--- blocked ---"
          echo "command: ${cmd:0:200}"
          echo "$slug_label"
          printf '%s\n' "$out" | head -3
          echo
        fi
      fi
      maybe_progress
    done < <(jq -Rc --arg home "$HOME" --arg sid "$sess_id" --arg ev "$EVENT" '
        (fromjson? // empty) |
        (.cwd // $home) as $cwd |
        (.message.content // [])[]? | select(.type=="tool_use" and .name=="Bash" and .input.command != null) |
        ({tool_name:"Bash", tool_input:{command:.input.command}, cwd:$cwd, hook_event_name:$ev, session_id:$sid}
         + (if $ev == "PostToolUse" then {tool_response:null} else {} end))
      ' "$f")
  else
    PREFIX_FILE="$REPLAY_STATE/state/prefix.jsonl"
    : > "$PREFIX_FILE" || { echo "replay-hook: cannot write prefix file" >&2; exit 2; }
    exec 4< "$f" || { echo "replay-hook: cannot read log" >&2; exit 2; }
    PREFIX_LINES=0
    while IFS=$'\t' read -r cut payload; do
      [ -z "$payload" ] && continue
      if [ "$MAX_CALLS" -gt 0 ] && [ "$TOTAL" -ge "$MAX_CALLS" ]; then
        CAPPED=1
        break
      fi
      TOTAL=$((TOTAL + 1))

      grow_prefix "${cut:-0}"

      run_hook "$payload"

      if [ "$hit" -eq 1 ]; then
        ask_q=$(jq -r '.tool_input.questions[0].question // ""' <<<"$payload")
        ask_q="${ask_q//$'\n'/ }"; ask_q="${ask_q//$'\r'/ }"; ask_q="${ask_q//$'\t'/ }"
        if [ -n "$rewrite" ]; then
          report_rewrite "ask: ${ask_q:0:200}"
        else
          BLOCKED=$((BLOCKED + 1))
          echo "--- blocked ---"
          echo "ask: ${ask_q:0:200}"
          echo "$slug_label"
          printf '%s\n' "$out" | head -3
          echo
        fi
      fi
      maybe_progress
    done < <(jq -Rnr --arg home "$HOME" --arg sid "$sess_id" --arg tool "$TOOL" --arg ev "$EVENT" --arg pfx "$PREFIX_FILE" '
        foreach (inputs | {line: input_line_number, rec: (fromjson? // null)} | select((.rec | type) == "object")) as $r
          ({first: {}};
           (($r.rec.message.id? // "") | tostring) as $mid
           | .row = $r | .mid = $mid
           | if $mid != "" and (.first | has($mid) | not) then .first[$mid] = $r.line else . end;
           . as $s
           | $s.row.rec
           | select((.isSidechain // false) | not)
           | (.cwd // $home) as $cwd
           | (if $ev == "PreToolUse" then ((if $s.mid != "" then $s.first[$s.mid] else $s.row.line end) - 1) else $s.row.line end) as $cut
           | (.message.content // [])[]?
           | select((type == "object") and .type == "tool_use" and .name == $tool and (.input != null))
           | ({tool_name: $tool, tool_input: .input, tool_use_id: (.id // ""), cwd: $cwd, hook_event_name: $ev, session_id: $sid, transcript_path: $pfx}
              + (if $ev == "PostToolUse" then {tool_response: null} else {} end)) as $p
           | "\($cut)\t\($p | tojson)")
      ' "$f")
    exec 4<&-
  fi
done

REWRITE_PART=""
[ "$REWRITTEN" -gt 0 ] && REWRITE_PART=", $REWRITTEN rewritten"
CAP_SUFFIX=""
[ "$CAPPED" -eq 1 ] && CAP_SUFFIX=" (capped at --max-calls $MAX_CALLS)"
echo "replay-hook: $HOOK_NAME: $BLOCKED/$TOTAL $UNIT_LABEL blocked$REWRITE_PART across $FILES files$CAP_SUFFIX$INERT_SUFFIX"
exit 0
