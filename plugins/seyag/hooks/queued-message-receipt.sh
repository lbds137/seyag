#!/bin/bash
# Mid-turn message receipt reminder (UserPromptSubmit).
#
# Fires when the user typed one or more messages WHILE the assistant's previous
# turn was still in flight. The seyag rules require a
# one-line receipt at the top of the next reply for exactly those messages — the rule alone kept being violated
# under monitor-notification interleave, so this is its mechanical trigger.
#
# Detection is via the session TRANSCRIPT, because the hook's stdin envelope
# carries no origin flag: mid-turn arrivals are written to the transcript JSONL
# as `"type":"queue-operation"` records. `"enqueue"` pushes an item onto the
# session's pending queue (carrying `.timestamp` and optionally a string
# `.content`); `"dequeue"` delivers the FIFO head; `"remove"` delivers a
# specific item out of order (carrying `.content` and `.reason`, e.g.
# `absorbed_mid_turn`); `"popAll"` clears pending items (user pull-back/cancel,
# not delivery). Only DELIVERED items (`dequeue` / `remove`) are reported so
# still-pending undelivered user messages never leak early.
#
# State: one file per session. Line 1 holds the highest delivery
# (`dequeue`/`remove`) timestamp already reported. Optional line 2 holds
# space-separated enqueue (`at`) timestamps of cross-session messages already
# carried as a prompt before their delivery flushed, newest last, capped at 20
# (old and new versions share line 1 seamlessly). The FIRST run of a session
# only baselines that file and stays silent, so pre-existing history never
# spams. The transcript is written ASYNCHRONOUSLY and may lag the hook, which
# is why catch-up is the design: a delivery that had not been flushed at this
# firing is simply picked up at the next one. Do NOT add sleeps or retries here
# — the state file is what makes lag harmless.
#
# Fail-open everywhere (exit 0, no output): no jq, no/unreadable transcript, no
# session id. A missed reminder is a missed reminder; a hook that errors on a
# UserPromptSubmit is in the way of every message.
#
# Antigravity (agy): ruled out (TASK-633). Live agy 1.6.5 transcripts carry no
# queue-operation or mid-turn user-queue delivery records, so this hook fails
# open silently on agy.

set -uo pipefail

# Bash 4.4+ required: `mapfile` is a 4.0 builtin, but the empty-array `set -u`
# quirk (`"${arr[@]}"` on an empty array reads as unbound) was only FIXED in
# 4.4 — on 4.0-4.3 (RHEL 7 ships 4.2) an empty scan window would error on
# every prompt, and macOS stock bash is 3.2. Older bash fails open instead.
[ "${BASH_VERSINFO[0]:-0}" -gt 4 ] ||
    { [ "${BASH_VERSINFO[0]:-0}" -eq 4 ] && [ "${BASH_VERSINFO[1]:-0}" -ge 4 ]; } ||
    exit 0

# Byte-collation only, so ISO8601 timestamps compare as plain strings regardless
# of the ambient locale's collation rules. LC_CTYPE is deliberately left alone —
# ${#s} must keep counting CHARACTERS for the 80-char excerpt ceiling. Known
# accepted gap: under a non-UTF-8 LC_CTYPE (LC_ALL=C containers), ${s:0:80}
# counts bytes and can split a multi-byte character — cosmetic-only, fails open.
export LC_COLLATE=C

# How much of the transcript tail to scan — bounds runtime to milliseconds on
# a multi-hundred-megabyte transcript. Known accepted gap: if a single turn
# writes more than this window AFTER an enqueue lands, that enqueue scrolls
# out before its `dequeue` is seen (an orphan `dequeue` is ignored; a `remove`
# still carries its own `.content`), and a delivery that scrolls out before the
# next firing is silently lost (a later delivery still advances state past it).
# Fail-open by design — widening the window only trades runtime for a rarer miss.
TAIL_BYTES=4000000

INPUT=$(cat)

command -v jq >/dev/null 2>&1 || exit 0

# Load-bearing: the message being submitted RIGHT NOW is itself written to the
# transcript as an enqueue and delivery (`dequeue` or `remove`), so whenever
# that delivery lands before this hook runs, the current message would report
# itself as mid-turn. Matching it by content is what excludes it. For
# cross-session messages whose `remove`/`dequeue` flushes AFTER this firing
# (~44 ms lag observed live), a still-pending enqueue matching `$PROMPT` has
# its enqueue timestamp recorded on state line 2 and is skipped once delivered.
# Known accepted gap (human-typed messages only — kept unchanged by design):
# when a human message's delivery flushes AFTER this hook ran, the NEXT firing
# sees its delivery timestamp as newer than state and reports it one turn late;
# the banner's own wording ("confirm instead of re-answering") bounds the cost.
# Upgrading a live session whose prior state file holds an enqueue timestamp
# may similarly re-report an in-flight item once on delivery.
PROMPT=$(jq -r '.prompt // empty' <<<"$INPUT" 2>/dev/null || echo "")

TRANSCRIPT=$(jq -r '.transcript_path // empty' <<<"$INPUT" 2>/dev/null || echo "")
SESSION=$(jq -r '.session_id // empty' <<<"$INPUT" 2>/dev/null || echo "")

[ -n "$TRANSCRIPT" ] || exit 0
[ -f "$TRANSCRIPT" ] && [ -r "$TRANSCRIPT" ] || exit 0
[ -n "$SESSION" ] || exit 0

# The session id reaches a filesystem path, so anything outside the safe set is
# folded to `_` rather than trusted. Real ids are UUIDs; this only matters for
# a malformed envelope.
SAFE_SESSION=$(printf '%s' "$SESSION" | tr -c 'A-Za-z0-9._-' '_')

# SYG_STATE_DIR relocates the state family — session-start prunes it there, so
# the prompt hooks must write their state into the same place.
STATE_DIR="${SYG_STATE_DIR:-/tmp/claude-$(id -u)}"
STATE_FILE="$STATE_DIR/queued-receipt-state-$SAFE_SESSION"

# Mode is set atomically at creation (-m), and a pre-existing directory is
# trusted only if this user owns it: the path is predictable, so on a shared
# /tmp another user could pre-create it (dir squat / symlink plant, CWE-377) —
# chmod on a dir we don't own would fail silently and the write would proceed
# into hostile territory. Fail open instead.
# shellcheck disable=SC2174 # only the leaf holds state; parents take the default mode
mkdir -p -m 700 "$STATE_DIR" 2>/dev/null || exit 0
[ ! -L "$STATE_DIR" ] || exit 0
[ -O "$STATE_DIR" ] || exit 0
chmod 700 "$STATE_DIR" 2>/dev/null || true

# One record per delivered queue item (`dequeue` or `remove`) as
# `delivery_timestamp<TAB>report|skip<TAB>content`, plus at most one trailing
# `pending<TAB><at>` row when a still-pending cross-session enqueue matches the
# current prompt (separated in bash before MAX_TS).
#
# `jq -Rrn` with `reduce inputs` and `fromjson?` is required rather than a
# plain `jq -c` stream: `tail -c` cuts on a byte boundary, so the first line of
# the window is usually half a JSON object, and a streaming parser aborts the
# whole read on it. Pre-filtering raw lines with `contains("queue-operation")`
# avoids parsing non-queue lines, and `fromjson?` discards any cut line.
#
# Queue simulation across the tail window:
#   enqueue — pushes `{content, at}` (or `{content: null, at}` when `.content`
#             is absent/non-string so FIFO alignment stays intact).
#   dequeue — pops `.q[0]` and emits `[delivery_ts, flag, content]` (or
#             `[delivery_ts, "skip", ""]` for a null placeholder). Orphan
#             dequeues on an empty queue are ignored.
#   remove  — splices the first matching `.q` entry (by normalized content,
#             falling back to the first `null` placeholder) and always emits
#             `[delivery_ts, flag, content]` so a `remove` whose original
#             `enqueue` scrolled off `TAIL_BYTES` is still reported. Narrow
#             accepted gap: if such a scrolled-off `remove` arrives while an
#             unrelated content-less `enqueue` placeholder is simultaneously
#             pending, the `null` fallback can splice that placeholder instead.
#             Without `.content` it splices only a null placeholder, never a
#             real message.
#   popAll  — clears `.q` without emitting (user pull-back/cancel to editor).
#
# @tsv escapes tabs, newlines and backslashes inside the content, so one
# delivered entry is always exactly one output line no matter what the user
# typed. Reported cross-session messages are condensed in jq (where content is
# intact) to `from <from-name>: <first non-blank body line>` ("peer" when
# `from-name` is absent).
#
# The non-reportable shapes are CLASSIFIED here rather than filtered out,
# because a skipped delivery must still advance the state timestamp: it was
# seen, it is just not worth a receipt. Dropping it instead would pin state
# below the newest delivery forever and force a full re-evaluation on every
# message.
#
#   <task-notification>  — Monitor events, not the user typing. They dominate:
#                          57 of 62 queued items in a measured window.
#   /…                   — a slash command; Claude Code owns it, nothing to ack.
#   == the current prompt — the message being submitted right now (see $PROMPT).
#   at in $handled       — a cross-session item whose enqueue `at` was already
#                          recorded as matching an earlier prompt before its
#                          delivery flushed.
#
# The prompt exclusion matches by CONTENT, not entry identity, so an earlier,
# genuinely mid-turn message whose text happens to equal the current prompt is
# also excluded — accepted: the assistant still sees and acts on the current
# copy, only the earlier occurrence's mid-turn timing signal is lost.
#
# Both sides of the prompt comparison are trimmed by the SAME jq expression, so
# the two can't drift the way a bash-trim-vs-jq-trim split would.
#
# `norm` also drops a hop-chain="…" attribute from a cross-session message's
# opening tag: the queue-operation of a relayed message carries it but the
# prompt the hook receives does not (captured live 2026-09-25), so without this
# every relayed message reported itself as mid-turn.
JQ_FILTER='
  def trim: sub("^[[:space:]]+"; "") | sub("[[:space:]]+$"; "");
  def norm: trim | sub("^(?<head><cross-session-message(?:[^\"\u0027>]|\"[^\"]*\"|\u0027[^\u0027]*\u0027)*?) hop-chain=\"[^\"]*\""; "\(.head)");
  def is_xs: startswith("<cross-session-message");
  def xs_preview:
    trim as $t
    | (($t | capture("\\A(?<tag><cross-session-message(?:[[:space:]](?:[^\"\u0027>]|\"[^\"]*\"|\u0027[^\u0027]*\u0027)*)?)>(?<body>[\\s\\S]*)\\z")) // null) as $m
    | if $m == null then .
      else
        ((($m.tag | capture("(?:^|[[:space:]])from-name=\"(?<v>[^\"]*)\""))
          // ($m.tag | capture("(?:^|[[:space:]])from-name=\u0027(?<v>[^\u0027]*)\u0027"))
          // null)
          | if . != null then (.v | trim) else "" end) as $raw_who
        | (if ($raw_who | length) > 0 then $raw_who else "peer" end) as $who
        | ($m.body | sub("</cross-session-message>[[:space:]]*\\z"; "") | split("\n") | map(trim) | map(select(length > 0)) | .[0] // "") as $line
        | "from \($who): \($line)"
      end;
  def preview($c):
    if ($c | trim | is_xs) then ($c | xs_preview) else $c end;
  def classify($now; $seen; $c; $at):
    ($c | norm) as $body
    | if ($body | startswith("<task-notification>")) then "skip"
      elif ($body | startswith("/")) then "skip"
      elif $body == $now then "skip"
      elif ($at != null and ($body | is_xs) and ($seen | has($at))) then "skip"
      else "report" end;
  ($prompt | norm) as $now
  | ($handled | split(" ") | map(select(length > 0) | {key: ., value: true}) | from_entries) as $seen
  | reduce (
      inputs
      | select(contains("queue-operation"))
      | fromjson?
      | select(type == "object" and .type == "queue-operation" and (.timestamp | type) == "string")
    ) as $ev (
      {q: [], out: []};
      if $ev.operation == "enqueue" then
        .q += [{content: (if ($ev.content | type) == "string" then $ev.content else null end), at: $ev.timestamp}]
      elif $ev.operation == "dequeue" then
        if (.q | length) > 0 then
          .q[0] as $item
          | .q = .q[1:]
          | .out += [(if $item.content != null then
                        classify($now; $seen; $item.content; $item.at) as $flag
                        | [$ev.timestamp, $flag, (if $flag == "report" then preview($item.content) else "" end)]
                      else
                        [$ev.timestamp, "skip", ""]
                      end)]
        else
          .
        end
      elif $ev.operation == "remove" then
        if ($ev.content | type) == "string" then
          ($ev.content | norm) as $target
          | .q as $q
          | ([range(0; ($q | length)) | select($q[.].content != null and ($q[.].content | norm) == $target)][0]) as $idx
          | (if $idx != null then $q[$idx].at else null end) as $at
          | (if $idx != null then $idx
             else [range(0; ($q | length)) | select($q[.].content == null)][0]
             end) as $rm
          | (if $rm != null then .q = ($q[:$rm] + $q[$rm+1:]) else . end)
          | classify($now; $seen; $ev.content; $at) as $flag
          | .out += [[$ev.timestamp, $flag, (if $flag == "report" then preview($ev.content) else "" end)]]
        else
          .q as $q
          | ([range(0; ($q | length)) | select($q[.].content == null)][0]) as $rm
          | (if $rm != null then .q = ($q[:$rm] + $q[$rm+1:]) else . end)
          | .out += [[$ev.timestamp, "skip", ""]]
        end
      elif $ev.operation == "popAll" then
        .q = []
      else
        .
      end
    )
  | (
      .out[],
      (
        [.q[] | select(.content != null) | select((.content | norm) as $n | ($n | is_xs) and $n == $now)][0]
        | if . != null then ["pending", .at] else empty end
      )
    )
  | @tsv
'

HANDLED_ATS=""
if [ -f "$STATE_FILE" ]; then
    HANDLED_ATS=$(sed -n '2p' "$STATE_FILE" 2>/dev/null || echo "")
fi

mapfile -t ENTRIES < <(
    tail -c "$TAIL_BYTES" "$TRANSCRIPT" 2>/dev/null |
        jq -Rrn --arg prompt "$PROMPT" --arg handled "$HANDLED_ATS" "$JQ_FILTER" 2>/dev/null
)

# Separate any `pending<TAB><at>` row BEFORE computing MAX_TS ("pending" sorts
# above every ISO8601 timestamp under LC_COLLATE=C).
PENDING_AT=""
DELIVERED=()
for entry in "${ENTRIES[@]}"; do
    case "$entry" in
        pending$'\t'*)
            if [ -z "$PENDING_AT" ]; then
                PENDING_AT=${entry#*$'\t'}
            fi
            ;;
        *)
            DELIVERED+=("$entry")
            ;;
    esac
done

update_handled() { # $1 = existing space-separated list, $2 = new enqueue ts
    local IFS=' '
    local -a existing=() next=()
    local tok drop
    [ -n "$1" ] && read -r -a existing <<<"$1"
    for tok in "${existing[@]}"; do
        [ -n "$tok" ] || continue
        [ "$tok" = "$2" ] && continue
        next+=("$tok")
    done
    next+=("$2")
    if [ "${#next[@]}" -gt 20 ]; then
        drop=$((${#next[@]} - 20))
        next=("${next[@]:drop}")
    fi
    printf '%s' "${next[*]}"
}

if [ -n "$PENDING_AT" ]; then
    HANDLED_ATS=$(update_handled "$HANDLED_ATS" "$PENDING_AT")
fi

# Every delivered entry advances the max, skipped ones included.
MAX_TS=""
for entry in "${DELIVERED[@]}"; do
    ts=${entry%%$'\t'*}
    [ -n "$ts" ] || continue
    if [ -z "$MAX_TS" ] || [[ "$ts" > "$MAX_TS" ]]; then
        MAX_TS="$ts"
    fi
done

write_state() { # $1 = timestamp to record
    # Never move the high-water mark backward: if a transcript were ever
    # rewritten non-monotonically (no observed trigger — defensive only), a
    # lower scan max must not re-open already-reported entries. Still persist
    # line 2 when handled timestamps exist so a pending match is not lost.
    local ts="$1" current=""
    [ -f "$STATE_FILE" ] && current=$(head -n 1 "$STATE_FILE" 2>/dev/null || echo "")
    if [ -n "$current" ] && [[ "$current" > "$ts" ]]; then
        ts="$current"
    fi
    if [ -n "$HANDLED_ATS" ]; then
        printf '%s\n%s\n' "$ts" "$HANDLED_ATS" >"$STATE_FILE" 2>/dev/null || return 0
    else
        printf '%s\n' "$ts" >"$STATE_FILE" 2>/dev/null || return 0
    fi
    chmod 600 "$STATE_FILE" 2>/dev/null || true
}

# First run of this session: baseline and say nothing. Epoch when the tail holds
# no delivered queue items at all, so the next run compares against something
# rather than re-baselining.
if [ ! -f "$STATE_FILE" ]; then
    write_state "${MAX_TS:-1970-01-01T00:00:00.000Z}"
    exit 0
fi

STATE_TS=$(head -n 1 "$STATE_FILE" 2>/dev/null || echo "")
[ -n "$STATE_TS" ] || STATE_TS="1970-01-01T00:00:00.000Z"

# One display line for a message: unescape what @tsv escaped, flatten to a
# single line, and cap at 80 characters.
excerpt() { # $1 = @tsv-escaped content
    local s="$1"
    s=${s//\\n/ }
    s=${s//\\r/ }
    s=${s//\\t/ }
    s=${s//\\\\/\\}
    # Cap BEFORE the collapse loop so a pathological whitespace-heavy paste
    # costs O(cap), not O(message). 400 leaves ample slack to collapse down
    # to the 80-char display ceiling.
    s="${s:0:400}"
    while [[ "$s" == *"  "* ]]; do s=${s//  / }; done
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    if [ "${#s}" -gt 80 ]; then
        s="${s:0:80}…"
    fi
    printf '%s' "$s"
}

NEW_COUNT=0
EXCERPTS=()
# Known accepted gap: strictly-greater-than means a delivery whose millisecond
# timestamp EXACTLY equals the recorded high-water mark (written by a prior
# firing) is treated as already-seen and silently never reported. Closing it
# needs a tie-broken identity (timestamp+content) in the state file; a
# same-millisecond straddle across two separate firings is rare enough that
# the fail-open posture (a missed reminder is a missed reminder) covers it.
# >= is not the fix — it would re-report the boundary entry on every firing.
for entry in "${DELIVERED[@]}"; do
    ts=${entry%%$'\t'*}
    [ -n "$ts" ] || continue
    [[ "$ts" > "$STATE_TS" ]] || continue
    rest=${entry#*$'\t'}
    flag=${rest%%$'\t'*}
    [ "$flag" = "report" ] || continue
    content=${rest#*$'\t'}
    NEW_COUNT=$((NEW_COUNT + 1))
    if [ "${#EXCERPTS[@]}" -lt 3 ]; then
        EXCERPTS+=("$(excerpt "$content")")
    fi
done

if [ "$NEW_COUNT" -eq 0 ]; then
    # Advance anyway. Everything newer than the old state was seen and
    # classified as not worth a receipt; leaving state behind would re-evaluate
    # those same entries on every subsequent message, and one permanently
    # skipped entry (a Monitor notification, say) would pin it forever.
    # `:-$STATE_TS` keeps the value unchanged when the tail held no delivered
    # items at all, so an empty scan never rewinds the baseline.
    write_state "${MAX_TS:-$STATE_TS}"
    exit 0
fi

RULE='━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━'

printf '%s\n' "$RULE"
printf 'MID-TURN MESSAGES: %s user message(s) arrived while a turn was in flight.\n' "$NEW_COUNT"
printf 'Seyag rule (this hook is its only statement): give EACH a one-line receipt\n'
printf 'at the top of your reply (restate the ask); if one was already answered\n'
printf 'mid-turn, confirm that instead of re-answering.\n'
for ex in "${EXCERPTS[@]}"; do
    printf '  - %s\n' "$ex"
done
if [ "$NEW_COUNT" -gt 3 ]; then
    printf '  …and %s more\n' "$((NEW_COUNT - 3))"
fi
printf '%s\n' "$RULE"

write_state "${MAX_TS:-$STATE_TS}"
