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
    n=$(tail -c 4000000 "$t" 2>/dev/null | jq -R -n -r --argjson e "$epoch" '
        [inputs | fromjson? | objects
         | select(.type == "system" and .subtype == "compact_boundary")
         | ((.timestamp? // "") | tostring | sub("\\.[0-9]+Z$"; "Z")
            | (try fromdateiso8601 catch 0))
         | select(. > $e)] | length' 2>/dev/null) || return 1
    [ "${n:-0}" -gt 0 ] 2>/dev/null
}
