#!/bin/bash
# Shared helpers for the hard context tier: context-block-gate.sh (PreToolUse)
# and context-size-reminder.sh (UserPromptSubmit) both source this file, and
# only after their tier-on check (the tier-off gate path stays source-free).
# Sourced, never executed; it defines functions and runs nothing.

# block_join LIST: a colon-separated list rendered with its entries joined
# by ", " — messages never print raw config syntax.
block_join() {
    local out="" e
    local IFS=:
    read -r -a JE <<<"$1"
    for e in "${JE[@]+"${JE[@]}"}"; do
        [ -n "$e" ] || continue
        out="${out:+$out, }$e"
    done
    printf '%s' "$out"
}

# block_lists_line CMDS PATHS: the live clears as one line, each list joined
# by ", " and a half with an empty list omitted; prints nothing when both are
# empty. Lowercase ("handoff file paths: …; handoff commands: …").
block_lists_line() {
    local cmds=$1 paths=$2 live=""
    [ -z "${paths//:/}" ] || live="handoff file paths: $(block_join "$paths")"
    [ -z "${cmds//:/}" ] || live="${live:+$live; }handoff commands: $(block_join "$cmds")"
    printf '%s' "$live"
}

# block_stop_on: 0 when SYG_CONTEXT_BLOCK_STOP=1 (only the literal 1 turns the
# stop state on; anything else keeps one-handoff-write-frees-the-session).
block_stop_on() {
    [ "${SYG_CONTEXT_BLOCK_STOP:-}" = 1 ]
}

# block_pick_cmd: prints SYG_PICK_CMD when it is a non-empty single line, else
# prints nothing and returns 1. A multi-line value could smuggle a second
# command into the literal-prefix pass the gate grants "<pick> clear".
block_pick_cmd() {
    local p=${SYG_PICK_CMD:-}
    [ -n "$p" ] || return 1
    case "$p" in *$'\n'*) return 1 ;; esac
    printf '%s' "$p"
}

# block_size_hint: prints the trimmed single-line SYG_CONTEXT_BLOCK_SIZE_HINT
# when set and non-empty; rejects newlines/CR so config text cannot inject an
# extra line into hook messages. Returns 1 when unset, blank, or multi-line.
block_size_hint() {
    local h=${SYG_CONTEXT_BLOCK_SIZE_HINT:-}
    [ -n "$h" ] || return 1
    case "$h" in *$'\n'* | *$'\r'*) return 1 ;; esac
    h="${h#"${h%%[![:blank:]]*}"}"
    h="${h%"${h##*[![:blank:]]}"}"
    [ -n "$h" ] || return 1
    printf '%s' "$h"
}

# block_short_sentence: the up-front short-handoff guidance shared by
# context-block-gate.sh and context-size-reminder.sh.
block_short_sentence() {
    local h=""
    if h=$(block_size_hint); then
        printf 'Keep the handoff short (%s) so the first write fits' "$h"
    else
        printf 'Keep the handoff short so the first write fits'
    fi
}

# How much of the transcript's end the block tier reads.
BLOCK_TAIL_BYTES=4000000

# block_compact_after EPOCH TRANSCRIPT: 0 when the transcript tail holds a
# compact_boundary whose .timestamp is strictly newer than EPOCH (seconds).
# The timestamp is ISO 8601 with fractional seconds
# (YYYY-MM-DDTHH:MM:SS.sssZ); the fraction is stripped before
# fromdateiso8601. A missing or unparsable timestamp counts as not newer, an
# unreadable transcript or a non-numeric EPOCH as no. `fromjson?` per line
# drops malformed and cut lines, as everywhere the hooks read the tail.
block_compact_after() {
    local epoch=$1 t=$2 n
    case "$epoch" in '' | *[!0-9]*) return 1 ;; esac
    [ -n "$t" ] && [ -f "$t" ] && [ -r "$t" ] || return 1
    n=$(tail -c "$BLOCK_TAIL_BYTES" "$t" 2>/dev/null | jq -R -n -r --argjson e "$epoch" '
        [inputs | fromjson? | objects
         | select(.type == "system" and .subtype == "compact_boundary")
         | ((.timestamp? // "") | tostring | sub("\\.[0-9]+Z$"; "Z")
            | (try fromdateiso8601 catch 0))
         | select(. > $e)] | length' 2>/dev/null) || return 1
    [ "${n:-0}" -gt 0 ] 2>/dev/null
}

# block_settle_done DONE_FILE TRANSCRIPT: settle a done marker that still
# carries the handoff call's tool_use_id ("<epoch> <id>"). Returns 1 when that
# call's tool_result is an error: the write did not land, and the marker is
# removed. Any other result landed: the marker is rewritten to its epoch alone,
# so later calls skip the scan (its mtime moves to now, still newer than the
# armed marker). No id, no readable transcript or no such row yet: 0 with the
# marker untouched, because only evidence of a failure re-arms a session. A
# marker that is gone was settled as failed by a parallel call: 1. Only the
# parsed block's .tool_use_id counts; the grep is a prefilter, since the id can
# be quoted inside another result's text. Forks nothing for a marker without an
# id. The caller has already checked that the marker is no symlink and the
# state dir is this user's.
block_settle_done() {
    local f=$1 t=$2 epoch="" id="" r
    [ -f "$f" ] || return 1
    read -r epoch id _ 2>/dev/null <"$f" || true
    [ -n "$id" ] || return 0
    [ -n "$t" ] && [ -f "$t" ] && [ -r "$t" ] || return 0
    r=$(tail -c "$BLOCK_TAIL_BYTES" "$t" 2>/dev/null | grep -aF -- "$id" | jq -R -n -r --arg id "$id" '
        [inputs | fromjson? | objects | select(.type == "user")
         | .message.content? | arrays | .[] | objects
         | select(.type == "tool_result" and .tool_use_id == $id)
         | if .is_error == true then "failed" else "landed" end] | last // empty' 2>/dev/null) || r=""
    case "$r" in
        failed)
            rm -f "$f"
            return 1
            ;;
        landed) printf '%s\n' "$epoch" 2>/dev/null >"$f" || true ;;
    esac
    return 0
}
