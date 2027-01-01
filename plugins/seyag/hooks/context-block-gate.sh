#!/bin/bash
# Context block gate (PreToolUse, wired matcher-less: sees every tool call).
#
# The soft context-size reminder demonstrably does not self-execute at long
# context (the reminder's own header says why it exists), so a session that
# crosses the hard tier (SYG_CONTEXT_BLOCK) gets a mandatory handoff instead
# of a nag. Two things arm this gate (write the armed marker): the reminder,
# context-size-reminder.sh (UserPromptSubmit), and this hook itself on
# PreToolUse — an autonomous session running one long unit gets no user prompt,
# so without the self-arm it would run into Claude Code's auto-compact. The
# hard total counts the last turn's input, cache AND output tokens: the context
# the NEXT request carries includes that turn's output (a 25k-output thinking
# turn moved a real session from 188.4k to 214.6k). While armed-and-uncleared
# every tool call that is not the handoff write itself — and not an
# unambiguous reader, a session-record call or a demanded ask (below) — is blocked here until
# ONE handoff write lands: a Bash command starting with a
# SYG_CONTEXT_BLOCK_CMDS prefix, or a Write/Edit/NotebookEdit whose file_path matches a SYG_CONTEXT_BLOCK_PATHS
# glob. That write creates the done marker (context-block-done-<session>, newer
# than the armed marker) and the session runs free for the rest of its length.
#
# Opt-in stop state (SYG_CONTEXT_BLOCK_STOP=1): the handoff write no longer
# frees the session; it is stopped for a fresh start. While stopped only
# readers, session-record calls, a demanded ask, a further handoff write and
# "$SYG_PICK_CMD clear" pass, and every block names the pick. A stopped Bash
# command that starts with "$SYG_PICK_CMD clear" and adds more after it stays blocked, but the gate runs
# "$SYG_PICK_CMD clear" once itself first (insurance: a session that keeps
# chaining the pick would otherwise stay stopped with none recorded), and its
# block still asks for the exact form. A compact_boundary in the transcript
# tail newer than the done marker's epoch releases the stop (both markers removed, the next
# call arms afresh from the post-compaction usage): a backstop auto-compact
# must never leave a session read-only forever.
#
# Self-arm: with the tier on and no armed marker, the hook scans the transcript
# tail for the last assistant usage. A compact_boundary after it mutes the arm
# (that usage describes the context just discarded). Claude Code buffers its
# transcript writes, so when PreToolUse fires the current turn's assistant row
# is usually not on disk yet (it appeared 0.47-0.73 s after the hook started);
# a stale total within ARM_POLL_MARGIN under the threshold therefore polls
# briefly for the row carrying this call's tool_use_id, so the arm is not one
# request late. Ordinary calls far below the threshold pay no wait.
#
# Headless runs (CLAUDE_CODE_ENTRYPOINT=sdk-* or SYG_ROLE_HEADLESS=1) exit 0:
# nobody is there to write a handoff.
#
# Antigravity (agy): ruled out (TASK-633). Live agy 1.6.5 drops toolCall.id
# from both transcript.jsonl and transcript_full.jsonl, so block_settle_done /
# await_handoff_result cannot verify whether a handoff write landed (without an
# id, SYG_CONTEXT_BLOCK_STOP=1 deadlocks and a sibling PreToolUse refusal could
# falsely clear the block). context-size-reminder never arms this gate on agy.
#
# Hot path: this runs on every tool call of every session on the machine.
# Tier off (SYG_CONTEXT_BLOCK unset or non-numeric, or both clear lists empty)
# exits before any fork — the whole gate is one bash process, which is also
# the never-opted-in case. Tier on costs one jq on the payload plus one
# transcript-tail scan per tool call; only sessions that opt in pay it.
#
# Bash policy while armed (or stopped) is deliberately conservative (the friction window
# ends at the first handoff write; there is no full shell parser here):
# - Read, Grep, Glob, ToolSearch, TaskStop, TaskCreate, TaskUpdate, TaskList and
#   TaskGet pass (a deferred tool cannot be called before ToolSearch loads it;
#   the task-list tools record progress without doing the unit's work).
# - A Bash command passes as a single allowed reader — or a chain of allowed
#   readers separated by unquoted `;` or `&&` — whose first word is cat, ls,
#   pwd, date, wc, head, tail, grep, rg or find (find only without its acting
#   flags), or git with only status, log, diff, show, branch (bare or listing
#   flags only, the same read-only forms cwd-drift-guard allows), stash list
#   or worktree list. Any command string containing |, >, <, $(, a backtick,
#   newline or CR — even inside quotes — is blocked. Chain splitting rejects
#   lengths over 8192 bytes (LC_ALL=C, so byte lengths), unclosed quotes, trailing backslashes,
#   $'...' / $"..." quoting, single &, ;;, ;&, &&&, &&;, and empty segments.
#   Quotes and backslashes are stripped before checking acting/writing flags;
#   brace and parameter expansions (e.g. {-delete,-print}, ${VAR:+--output=…})
#   are not modelled (the threat model is accidental writes, not an adversary).
# - SYG_CONTEXT_BLOCK_PATHS globs are matched literally with bash [[ == ]],
#   extglob off: one glob pattern per colon-separated entry, no ~ or $HOME
#   expansion, so machine config writes absolute patterns. A file_path
#   containing /../ is refused before matching: a glob's * crosses /, so
#   /x/handoffs/* would otherwise clear on a write to
#   /x/handoffs/../../elsewhere.
# - The SYG_CONTEXT_BLOCK_CMDS match is a literal prefix with no word
#   boundary, and a matching compound command clears AND runs whole —
#   operator-config trust, deliberate: the machine sets its own prefixes.
# - The clear counts only if the write lands. PreToolUse sees the attempt, so
#   the done marker records that call's tool_use_id, and the next call (or the
#   reminder) looks for its tool_result in the transcript: an error (refused by
#   another hook, denied, failed, a non-zero exit) removes the marker and the
#   session is armed again. No result yet leaves it done: only evidence of a
#   failure re-arms. The pick is the exception: while stopped it waits briefly
#   for that result and is blocked without one. Bounds: a command whose failure
#   is masked ("... | tail -3") reads as landed; a subagent's write, or one
#   without a usable id, is not checked.
# - TaskStop and a single claude-role call whose first argument is --stamp,
#   --need, --need-done or --size pass, armed or stopped, without counting as
#   the handoff. They record state, or stop background work the session must not
#   leave behind; none of them does the unit's work. record_call has the exact
#   shape: no chaining, no redirect but 2>&1, no --set, --next or --handoff.
#   Its bare key=value words (status=, holds=) pass: they too only record state.
#   So does --file, which may name any role file: that is still only recording.
# - A tool named in the ask marker (context-block-ask-<session>, written by
#   blocking-question-channel-check.sh when it blocks a stop) passes once, armed
#   or stopped: the marker is removed, and a marker that cannot be removed grants
#   nothing. Otherwise the two hooks lock the session: one demands a SendMessage,
#   the other refuses it. The pass is not the handoff and writes no done marker.
# - Every other tool_name, including unknown ones, is blocked.
# The armed text leads with short-handoff guidance (and an optional single-line
# SYG_CONTEXT_BLOCK_SIZE_HINT parenthetical) so the first write fits within any
# sibling size guard, and also names the fallback when one still refuses it.
#
# Known bound: the armed/cleared decision compares marker mtimes, and two
# rapid writes can land identical mtime stamps (one kernel tick) that read as
# not-newer — a done marker tied with the armed marker leaves the gate armed
# (the probe stamps its markers out-of-band to keep the ordering strict; a
# production handoff write in the same kernel tick as the armed marker would
# re-block once — TASK-338: compare the markers' content epochs instead).
#
# Known bound: a pick sent in the same message as the handoff write may be
# blocked as "not visible yet", if the harness writes the write's result to the
# transcript only after the whole batch; sending the pick again passes.
#
# Fail-open everywhere: no jq, no session_id or tool_name in the payload, a
# state dir that is not this user's, an unparsable payload — exit 0. A gate
# that cannot decide must not block.

set -uo pipefail

# Drain stdin before any early exit: a caller writing a large payload down the
# pipe (>64KiB pipe buffer) gets SIGPIPE — and, under the caller's pipefail, a
# nonzero exit that reads as a block — if this hook exits without consuming it.
# run.sh's own skip paths drain the same way. `read -d ''` is a builtin, so
# this stays fork-free on the every-tool-call path.
IFS= read -r -d '' INPUT || true

# Headless: no human to act on a handoff. The same test as
# context-size-reminder.sh and _syg_is_headless in lib/components.sh, kept
# inline so the hot path sources nothing; change all three together.
# Builtins only; the drain above already ran.
if [[ "${CLAUDE_CODE_ENTRYPOINT:-}" == sdk-* ]] || [ "${SYG_ROLE_HEADLESS:-}" = 1 ]; then
    exit 0
fi

# Tier-off fails open BEFORE any marker work: an operator unsetting
# SYG_CONTEXT_BLOCK — or emptying both clear lists, the same condition the
# reminder refuses to arm under — must release an armed session at once; the
# gate would otherwise keep blocking on stale markers until the prune, and rm
# itself is blocked. Same non-numeric rule and empty-list idiom as the
# reminder.
BLOCK_THRESHOLD=${SYG_CONTEXT_BLOCK:-}
case "$BLOCK_THRESHOLD" in '' | *[!0-9]*) exit 0 ;; esac
BLOCK_CMDS=${SYG_CONTEXT_BLOCK_CMDS:-}
BLOCK_PATHS=${SYG_CONTEXT_BLOCK_PATHS:-}
if [ -z "${BLOCK_CMDS//:/}" ] && [ -z "${BLOCK_PATHS//:/}" ]; then
    exit 0
fi

# SYG_STATE_DIR relocates the marker family (session-start prunes it there);
# $UID instead of $(id -u) keeps even the armed path fork-free here.
STATE_DIR="${SYG_STATE_DIR:-/tmp/claude-$UID}"

command -v jq >/dev/null 2>&1 || exit 0

# Tier is on: only now is the shared helper file sourced (tier-off stays
# source-free). A file that cannot be sourced fails open.
HOOK_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 0
# shellcheck source=lib/context-block.sh
[ -r "$HOOK_DIR/lib/context-block.sh" ] && source "$HOOK_DIR/lib/context-block.sh" 2>/dev/null \
    && declare -F block_join >/dev/null || exit 0

# Arm-poll tunables, in one place. Claude Code buffers its transcript writes, so
# when PreToolUse fires the current turn's assistant row is usually NOT on disk
# yet (driver probe: it appeared 0.47-0.73 s after the hook started, n=4);
# without the poll the arm is one request late. The poll runs only when the
# stale total is within ARM_POLL_MARGIN tokens under the threshold, so
# ordinary calls pay no wait: at most ARM_POLL_TRIES sleeps of ARM_POLL_SLEEP.
ARM_POLL_MARGIN=40000
ARM_POLL_TRIES=30
ARM_POLL_SLEEP=0.1

# One jq for all fields (was two jq forks plus a tr): the session id is folded
# to the safe set inside jq — it reaches a filesystem path, so anything outside
# it becomes `_` (same fold as context-size-reminder.sh) — and the tool name
# needs no folding. `read` with IFS=tab collapses consecutive tabs, so an empty
# field would shift every later one: each field is emitted as `-` when empty
# and mapped back below (a session id or tool name of `-` reads as absent).
ROW=$(jq -r 'def s: if . == "" then "-" else . end;
    [(.session_id // "" | gsub("[^A-Za-z0-9._-]"; "_") | s),
     (.tool_name // "" | s),
     (.transcript_path // "" | tostring | s),
     (if (.agent_id // "" | tostring) != "" then "" else (.tool_use_id // "" | tostring) end | s)] | @tsv' <<<"$INPUT" 2>/dev/null) || ROW=""
# A subagent's call (non-empty agent_id) carries the parent's transcript_path,
# but its tool_use_id lands in the subagent's own transcript, so the id is
# dropped above: polling the parent's file for it would always time out.
IFS=$'\t' read -r SAFE_SESSION TOOL TRANSCRIPT TOOL_USE_ID <<<"$ROW"
[ "$TRANSCRIPT" != - ] || TRANSCRIPT=""
[ "$TOOL_USE_ID" != - ] || TOOL_USE_ID=""
[ -n "$SAFE_SESSION" ] && [ "$SAFE_SESSION" != - ] && [ -n "$TOOL" ] && [ "$TOOL" != - ] || exit 0

ARMED="$STATE_DIR/context-block-$SAFE_SESSION"
DONE="$STATE_DIR/context-block-done-$SAFE_SESSION"
# Poll-miss note: this session's arm poll once timed out (see arm_check).
POLLMISS="$STATE_DIR/context-block-pollmiss-$SAFE_SESSION"

# scan_transcript: ONE line describing the transcript tail, or nothing. Events
# are collected in file order: `C` for a compact_boundary, `A <Y|N> <total>` for
# an assistant row with usage (total = input + cache read + cache creation +
# OUTPUT tokens; Y when one of the row's content blocks carries this call's
# tool_use_id). The line is the last `A Y` event if any exists, else the last
# event of either kind. `inputs | fromjson?` drops malformed and cut lines (the
# mid-line cut at the start of a >4MB tail, a partial last line mid-write).
scan_transcript() {
    tail -c "$BLOCK_TAIL_BYTES" "$TRANSCRIPT" 2>/dev/null \
        | jq -R -n -r --arg tu "$TOOL_USE_ID" '
            [inputs | fromjson? | objects
             | if (.type == "system" and .subtype == "compact_boundary") then {k: "C"}
               elif (.type == "assistant" and ((.message.usage? // null) != null)) then
                 {k: "A",
                  y: ($tu != "" and ((.message.content? // []) | if type == "array"
                        then any(.[]; type == "object" and .id == $tu) else false end)),
                  t: ((.message.usage.input_tokens // 0) + (.message.usage.cache_read_input_tokens // 0)
                      + (.message.usage.cache_creation_input_tokens // 0) + (.message.usage.output_tokens // 0))}
               else empty end]
            | ((map(select(.k == "A" and .y)) | last) // last)
            | if . == null then empty
              elif .k == "C" then "C"
              else "A \(if .y then "Y" else "N" end) \(.t)" end' 2>/dev/null
}

# arm_check: 0 when this session is over SYG_CONTEXT_BLOCK and the armed marker
# was just written; 1 (no arm) for anything else, every failure included.
arm_check() {
    local res total i size
    [ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ] && [ -r "$TRANSCRIPT" ] && [ -s "$TRANSCRIPT" ] || return 1
    # Taken before the scan: a row the scan missed can only land past this size,
    # so each poll try reads only the appended bytes.
    size=$(wc -c <"$TRANSCRIPT" 2>/dev/null) || size=0
    case "$size" in '' | *[!0-9]*) size=0 ;; esac
    res=$(scan_transcript) || res=""
    # A trailing compaction (or no usable event) mutes the arm: the last usage
    # describes the context that was just discarded.
    case "$res" in 'A '*) ;; *) return 1 ;; esac
    total=${res##* }
    case "$total" in '' | *[!0-9]*) return 1 ;; esac
    # A poll that once timed out for this session (its route never writes the
    # row this way) is not retried: every call in the margin would pay the
    # full wait. The arm then falls back to the stale total, one request late.
    if [ "${res:2:1}" = N ] && [ -n "$TOOL_USE_ID" ] && [ ! -e "$POLLMISS" ] \
        && [ "$total" -ge $((10#$BLOCK_THRESHOLD - ARM_POLL_MARGIN)) ] && [ "$total" -lt "$BLOCK_THRESHOLD" ]; then
        for ((i = 0; i < ARM_POLL_TRIES; i++)); do
            sleep "$ARM_POLL_SLEEP"
            if tail -c +"$((size + 1))" "$TRANSCRIPT" 2>/dev/null | grep -F -- "\"$TOOL_USE_ID\"" >/dev/null; then
                res=$(scan_transcript) || res=""
                case "$res" in 'A '*) total=${res##* } ;; *) return 1 ;; esac
                break
            fi
        done
        if [ "$i" -ge "$ARM_POLL_TRIES" ] && state_dir_ok && [ ! -L "$POLLMISS" ]; then
            : >"$POLLMISS" 2>/dev/null || true
        fi
    fi
    case "$total" in '' | *[!0-9]*) return 1 ;; esac
    [ "$total" -ge "$BLOCK_THRESHOLD" ] || return 1
    state_dir_ok || return 1
    printf '%s %s\n' "$total" "$(date +%s)" >"$ARMED" 2>/dev/null || return 1
    # Back-date the armed marker one second: when this same call is the
    # handoff write, the done marker lands microseconds later and a coarse
    # filesystem clock would tie the mtimes (-nt reads a tie as not newer).
    # `touch -d @epoch` is GNU; elsewhere it fails open and the tie can recur
    # until the markers compare epochs instead of mtimes.
    touch -d "@$(($(date +%s) - 1))" "$ARMED" 2>/dev/null || true
    return 0
}

# state_dir_ok: create the state dir if needed, then trust it only as a
# non-symlink directory this user owns (same hardening as the reminder's arm
# path: mode set atomically).
state_dir_ok() {
    # shellcheck disable=SC2174 # only the leaf holds state; parents take the default mode
    mkdir -p -m 700 "$STATE_DIR" 2>/dev/null || return 1
    [ ! -L "$STATE_DIR" ] || return 1
    [ -O "$STATE_DIR" ] || return 1
    chmod 700 "$STATE_DIR" 2>/dev/null || true
}

# Not armed: look at the transcript. If it does not arm, nothing to enforce; if
# it arms, fall through to the normal enforcement for THIS SAME call (a reader
# still passes, a handoff write still clears, everything else blocks).
if [ ! -f "$ARMED" ]; then
    arm_check || exit 0
fi

[ -f "$ARMED" ] || exit 0
# The state dir path is predictable on a shared /tmp; trust markers only
# inside a directory this user owns, and only write through a non-symlink
# done marker (the same squat/symlink-plant hardening the reminder applies).
[ ! -L "$STATE_DIR" ] || exit 0
[ -O "$STATE_DIR" ] || exit 0
[ ! -L "$DONE" ] || exit 0

STOPPED=0
# 1 once the recorded handoff write turned out not to have landed: the done
# marker is gone, and this same call gets the armed treatment.
HANDOFF_FAILED=0
if [ -f "$DONE" ] && [ "$DONE" -nt "$ARMED" ] \
    && { block_settle_done "$DONE" "$TRANSCRIPT" || { HANDOFF_FAILED=1; false; }; }; then
    # Done: today a handoff write frees the session for the rest of its length.
    block_stop_on || exit 0
    # Stop state. A compact_boundary newer than the done marker's epoch ends
    # it (a backstop auto-compact must never leave a session read-only
    # forever): both markers go, and the next call arms afresh from the
    # post-compaction usage. A non-numeric epoch counts as not released.
    read -r DONE_EPOCH _ <"$DONE" 2>/dev/null || DONE_EPOCH=""
    if block_compact_after "$DONE_EPOCH" "$TRANSCRIPT"; then
        rm -f "$ARMED" "$DONE"
        exit 0
    fi
    STOPPED=1
fi

# block: exit 2 with the armed text (pre-handoff) or the stop text (stopped).
block() {
    local pick="" msg lists short
    pick=$(block_pick_cmd) || pick=""
    if [ "$STOPPED" = 1 ]; then
        msg="context-block-gate: blocked $TOOL: the handoff is written and this session is stopped for a fresh start (SYG_CONTEXT_BLOCK_STOP)."
        if [ -n "$PICK_RC" ]; then
            msg="$msg The command chained more after '$pick clear', so the gate ran '$pick clear' once itself (exit $PICK_RC). That run is not your pick: run '$pick clear' exactly, as its own command with nothing chained, and end your turn"
        elif [ -n "$pick" ]; then
            msg="$msg Run '$pick clear' exactly, as its own command with nothing chained, and end your turn"
        else
            msg="$msg End your turn"
        fi
    else
        short=$(block_short_sentence)
        msg="context-block-gate: blocked $TOOL until the context handoff is written (SYG_CONTEXT_BLOCK active; one write to a SYG_CONTEXT_BLOCK_PATHS path or a SYG_CONTEXT_BLOCK_CMDS command lifts it). $short; if another guard still refuses it for size, shorten it further or write a second file that a SYG_CONTEXT_BLOCK_PATHS glob allows"
        lists=$(block_lists_line "$BLOCK_CMDS" "$BLOCK_PATHS")
        [ -z "$lists" ] || msg="$msg. ${lists^}"
        if block_stop_on; then
            if [ -n "$pick" ]; then
                msg="$msg. After the handoff, run '$pick clear' exactly, as its own command with nothing chained, and end your turn"
            else
                msg="$msg. After the handoff, end your turn: this session needs a fresh start"
            fi
        fi
        [ "$HANDOFF_FAILED" != 1 ] || msg="$msg. The last handoff write was refused or failed, so it does not count."
    fi
    echo "$msg" >&2
    exit 2
}

# await_handoff_result: called before a stopped session's pick passes or runs.
# A handoff write and the pick can arrive in one message, and a clear after a
# refused write would lose the session, so a marker that still carries an id
# waits for that call's result. Returns once the write landed (or the marker
# never had an id); blocks with the armed text when it failed, and with its own
# text when no result shows up in ARM_POLL_TRIES polls. Both markers gone means
# a parallel call released the session after a compaction: unarmed, so allow.
await_handoff_result() {
    local i=0 id
    while :; do
        if [ ! -f "$DONE" ]; then
            [ -f "$ARMED" ] || exit 0
            HANDOFF_FAILED=1
            STOPPED=0
            block
        fi
        id=""
        read -r _ id _ 2>/dev/null <"$DONE" || true
        [ -n "$id" ] || return 0
        if [ "$i" -ge "$ARM_POLL_TRIES" ]; then
            echo "context-block-gate: blocked $TOOL: the result of the handoff write is not visible yet. Run '$PICK clear' again, as its own command, after that result." >&2
            exit 2
        fi
        i=$((i + 1))
        sleep "$ARM_POLL_SLEEP"
        block_settle_done "$DONE" "$TRANSCRIPT" || true # a failure removes the marker
    done
}

# run_pick_clear: run "$PICK clear" once for the stopped near-miss, then block
# with a text that reports its exit status and still asks for the exact form.
# The gate's run is insurance, not the pick: the blocked call returns an error
# result, so a Stop hook that counts the pick from the transcript never sees
# it, and an exit 0 need not mean the pick was recorded. A repeat of the same
# clear pick is assumed harmless. The pick command is split into words with
# `read -a` (no eval, no pathname expansion, so a `~` or `$VAR` in
# SYG_PICK_CMD is not expanded), runs from the payload's cwd, and gets
# CLAUDE_CODE_SESSION_ID from the payload, because a hook's environment need
# not carry the session's id. Its output is discarded: the hook's own stderr
# and exit code stay the gate's block. `timeout` bounds it where present; on a
# host without `timeout`, a hung pick holds the tool call until the harness
# ends the hook.
PICK_RC=""
run_pick_clear() {
    local -a pw
    local cwd
    read -r -a pw <<<"$PICK"
    [ "${#pw[@]}" -gt 0 ] || block
    cwd=$(jq -r '.cwd // empty' <<<"$INPUT" 2>/dev/null) || cwd=""
    PICK_RC=0
    (
        [ -z "$cwd" ] || cd -- "$cwd" 2>/dev/null || true
        if command -v timeout >/dev/null 2>&1; then
            CLAUDE_CODE_SESSION_ID="$SAFE_SESSION" exec timeout 10 "${pw[@]}" clear </dev/null >/dev/null 2>&1
        else
            CLAUDE_CODE_SESSION_ID="$SAFE_SESSION" exec "${pw[@]}" clear </dev/null >/dev/null 2>&1
        fi
    ) || PICK_RC=$?
    block
}

# One handoff write lifts the block for the rest of the session — unless the
# stop state is on and already stopped, where a further handoff write passes
# without rewriting the done marker. The marker records this call's tool_use_id
# (when it has a usable one), so block_settle_done can check that the write
# landed; without an id the attempt alone counts.
clear_and_allow() {
    local id="" id_re='^[A-Za-z0-9_-]+$'
    if [ "$STOPPED" != 1 ]; then
        [[ $TOOL_USE_ID =~ $id_re ]] && id=" $TOOL_USE_ID"
        printf '%s\n' "$(date +%s)$id" >"$DONE" 2>/dev/null || true
    fi
    exit 0
}

# record_call COMMAND: 0 when COMMAND is a single `claude-role` call that only
# records session state. The whole string must match: the first argument is one
# of the four verbs, and every later word is an allowed flag, a bare word of safe
# characters, a single-quoted string, or a double-quoted string without $,
# backtick or backslash. The write verbs combine in one call, so no other word
# may start with `--`, quoted or not. The only suffix is `2>&1` and then a
# `| tail` or `| head` with a line count.
record_call() {
    local cmd=$1 verb='--(stamp|need|need-done|size)' flag bare sq dq re
    flag='--(stamp|need|need-done|size|in-person|deck|due|holds|file|create)'
    bare='-|-?[A-Za-z0-9_./:=@%+,~][A-Za-z0-9_./:=@%+,~-]*'
    sq="'(-|-?[^'-][^']*)?'"
    dq='"(-|-?[^-"$`\][^"$`\]*)?"'
    re="^[[:blank:]]*claude-role[[:blank:]]+$verb([[:blank:]]+($flag|$bare|$sq|$dq))*"
    re="$re([[:blank:]]+2>&1)?([[:blank:]]*\\|[[:blank:]]*(tail|head)[[:blank:]]+-(n[[:blank:]]+)?[0-9]+)?[[:blank:]]*\$"
    case "$cmd" in *$'\n'*) return 1 ;; esac
    [[ $cmd =~ $re ]]
}

# match_paths PATH: 0 when PATH matches any SYG_CONTEXT_BLOCK_PATHS glob.
# `read -a` splits on colons without pathname expansion, so a pattern entry
# like * is never globbed against the cwd; empty entries are skipped. The
# `${arr[@]+"${arr[@]}"}` guards keep an empty list from reading as an unbound
# variable under `set -u` on bash < 4.4 (run.sh uses the same idiom).
match_paths() {
    local path=$1 pat
    local IFS=:
    read -r -a PATS <<<"${SYG_CONTEXT_BLOCK_PATHS:-}"
    for pat in "${PATS[@]+"${PATS[@]}"}"; do
        [ -n "$pat" ] || continue
        # shellcheck disable=SC2053 # the entry IS the glob pattern, unquoted by design
        [[ $path == $pat ]] && return 0
    done
    return 1
}

# match_cmds COMMAND: 0 when COMMAND starts with any SYG_CONTEXT_BLOCK_CMDS
# prefix (literal prefix match; the prefix is quoted, so no pattern reading).
match_cmds() {
    local cmd=$1 pref
    local IFS=:
    read -r -a PREFS <<<"${SYG_CONTEXT_BLOCK_CMDS:-}"
    for pref in "${PREFS[@]+"${PREFS[@]}"}"; do
        [ -n "$pref" ] || continue
        [[ $cmd == "$pref"* ]] && return 0
    done
    return 1
}

# branch_read_only REST: 0 when every word after `git branch` is a read-only
# listing flag (or REST is empty — a bare `git branch`); combined short flags
# and value-taking forms (-D, -m, --contains X, --edit-description …) fail.
# Same list as cwd-drift-guard's BRANCH_LIST_FLAGS.
branch_read_only() {
    local w bad=0
    read -r -a BWORDS <<<"$1"
    for w in "${BWORDS[@]+"${BWORDS[@]}"}"; do
        case "$w" in
            -a | --all | -r | --remotes | -l | --list | --show-current | -v | -vv | --verbose) ;;
            *) bad=1 ;;
        esac
    done
    [ "$bad" = 0 ]
}

# ask_pass: 0 when the ask marker names this tool and was just removed, so the
# call blocking-question-channel-check.sh demanded passes once. `rm` without -f:
# of two parallel calls only the one that removed the marker passes, and a
# marker that cannot be removed grants nothing. Forks only for a named tool.
# The state dir's own symlink and ownership checks already ran above.
ask_pass() {
    local ask="$STATE_DIR/context-block-ask-$SAFE_SESSION" t
    [ ! -L "$ask" ] && [ -f "$ask" ] && [ -O "$ask" ] || return 1
    while IFS= read -r t; do
        [ "$t" = "$TOOL" ] || continue
        rm -- "$ask" 2>/dev/null
        return
    done 2>/dev/null <"$ask"
    return 1
}

# split_reader_chain CMD: populate READER_SEGS with segments separated by
# unquoted `;` or `&&`. Returns 1 on unsafe or ambiguous syntax: length > 8192
# bytes (LC_ALL=C byte length), unclosed quotes, trailing backslash, `$'...'`/`$"..."`, single `&`, `;;`,
# `;&`, `&&&`, `&&;`, or any empty/whitespace-only segment. Pure bash, no forks.
# Python splitters live in hooks/lib/shell_quotes.py and
# hooks/lib/delete_commands.py; this pure-bash copy avoids a Python fork per
# tool call on the PreToolUse path. Update quote rules in all three together.
READER_SEGS=()
split_reader_chain() {
    local LC_ALL=C cmd=$1 len i=0 quote="" seg="" c next after
    READER_SEGS=()
    len=${#cmd}
    [ "$len" -le 8192 ] || return 1
    while [ "$i" -lt "$len" ]; do
        c=${cmd:i:1}
        if [ "$quote" = "'" ]; then
            seg+="$c"
            [ "$c" = "'" ] && quote=""
            i=$((i + 1))
            continue
        fi
        if [ "$quote" = '"' ]; then
            if [ "$c" = '\' ]; then
                [ $((i + 1)) -lt "$len" ] || return 1
                seg+="${cmd:i:2}"
                i=$((i + 2))
                continue
            fi
            seg+="$c"
            [ "$c" = '"' ] && quote=""
            i=$((i + 1))
            continue
        fi
        case "$c" in
            '\')
                [ $((i + 1)) -lt "$len" ] || return 1
                seg+="${cmd:i:2}"
                i=$((i + 2))
                ;;
            "'" | '"')
                quote=$c
                seg+="$c"
                i=$((i + 1))
                ;;
            '$')
                next=${cmd:i+1:1}
                if [ "$next" = "'" ] || [ "$next" = '"' ]; then
                    return 1
                fi
                seg+="$c"
                i=$((i + 1))
                ;;
            ';')
                next=${cmd:i+1:1}
                if [ "$next" = ';' ] || [ "$next" = '&' ]; then
                    return 1
                fi
                [[ $seg == *[![:space:]]* ]] || return 1
                READER_SEGS+=("$seg")
                seg=""
                i=$((i + 1))
                ;;
            '&')
                next=${cmd:i+1:1}
                after=${cmd:i+2:1}
                if [ "$next" != '&' ] || [ "$after" = '&' ] || [ "$after" = ';' ]; then
                    return 1
                fi
                [[ $seg == *[![:space:]]* ]] || return 1
                READER_SEGS+=("$seg")
                seg=""
                i=$((i + 2))
                ;;
            *)
                seg+="$c"
                i=$((i + 1))
                ;;
        esac
    done
    [ -z "$quote" ] || return 1
    [[ $seg == *[![:space:]]* ]] || return 1
    READER_SEGS+=("$seg")
    return 0
}

# allow_single_reader SEG: 0 when SEG is one unambiguous read-only command, 1
# otherwise. Assumes pipes, redirects, substitutions, newlines and CR were
# already rejected, and quotes/backslashes are stripped before flag checks.
allow_single_reader() {
    local seg=$1 W1 W2 REST W W_CLEAN sq="'" dq='"' bs='\'
    local -a RGWORDS=() FWORDS=() GWORDS=() SWORDS=()
    read -r W1 W2 REST <<<"$seg"
    case "$W1" in
        cat | ls | pwd | date | wc | head | tail | grep)
            return 0
            ;;
        rg)
            # rg's --pre* flags run a pre-processor command; the reader
            # is only a reader without them. W2 joins the scan: the
            # first flag lands there, not in REST.
            read -r -a RGWORDS <<<"$W2 $REST"
            for W in "${RGWORDS[@]+"${RGWORDS[@]}"}"; do
                W_CLEAN="${W//"$sq"/}"
                W_CLEAN="${W_CLEAN//"$dq"/}"
                W_CLEAN="${W_CLEAN//"$bs"/}"
                case "$W_CLEAN" in
                    --pre*) return 1 ;;
                esac
            done
            return 0
            ;;
        find)
            # find is a reader except for its acting flags — the same
            # "arguments must not change the verb" rule as git below.
            # `read -a` splits without pathname expansion, so a `*`
            # word stays a literal word (an unquoted for-split would
            # glob it against the cwd).
            read -r -a FWORDS <<<"$seg"
            for W in "${FWORDS[@]+"${FWORDS[@]}"}"; do
                W_CLEAN="${W//"$sq"/}"
                W_CLEAN="${W_CLEAN//"$dq"/}"
                W_CLEAN="${W_CLEAN//"$bs"/}"
                case "$W_CLEAN" in
                    -delete | -exec | -execdir | -ok | -okdir | -fls | -fprint | -fprint0 | -fprintf) return 1 ;;
                esac
            done
            return 0
            ;;
        git)
            case "$W2" in
                status | log | diff | show)
                    # --output* turns the reader into a writer.
                    read -r -a GWORDS <<<"$REST"
                    for W in "${GWORDS[@]+"${GWORDS[@]}"}"; do
                        W_CLEAN="${W//"$sq"/}"
                        W_CLEAN="${W_CLEAN//"$dq"/}"
                        W_CLEAN="${W_CLEAN//"$bs"/}"
                        case "$W_CLEAN" in
                            --output*) return 1 ;;
                        esac
                    done
                    return 0
                    ;;
                # Read-only forms of a writing verb: bare or listing
                # flags only (BRANCH_LIST_FLAGS above).
                branch)
                    branch_read_only "$REST" && return 0
                    return 1
                    ;;
            esac
            case "$W2 ${REST%% *}" in
                'stash list')
                    read -r -a SWORDS <<<"$REST"
                    for W in "${SWORDS[@]+"${SWORDS[@]}"}"; do
                        W_CLEAN="${W//"$sq"/}"
                        W_CLEAN="${W_CLEAN//"$dq"/}"
                        W_CLEAN="${W_CLEAN//"$bs"/}"
                        case "$W_CLEAN" in
                            --output*) return 1 ;;
                        esac
                    done
                    return 0
                    ;;
                'worktree list') return 0 ;;
            esac
            return 1
            ;;
    esac
    return 1
}

# bash_reader_policy: the Bash reader allowlist, shared by the armed and the
# stopped state (block() renders whichever text applies). Exits 0 for an
# unambiguous reader (or safe `;`/`&&` chain of readers), blocks everything
# else. Reads CMD.
bash_reader_policy() {
    local seg
    # Disallowed syntax anywhere in the string (quotes included — there is no
    # full shell parser): pipes, redirects, substitutions, newlines, CR.
    case "$CMD" in
        *'|'* | *'>'* | *'<'* | *'$('* | *'`'* | *'
'* | *$'\r'*) block ;;
    esac
    case "$CMD" in
        *';'* | *'&'*)
            split_reader_chain "$CMD" || block
            for seg in "${READER_SEGS[@]+"${READER_SEGS[@]}"}"; do
                allow_single_reader "$seg" || block
            done
            exit 0
            ;;
    esac
    allow_single_reader "$CMD" && exit 0
    block
}

case "$TOOL" in
    Read | Grep | Glob | ToolSearch | TaskStop | TaskCreate | TaskUpdate | TaskList | TaskGet)
        exit 0
        ;;
    Write | Edit | MultiEdit | NotebookEdit)
        # NotebookEdit carries its target as notebook_path, not file_path.
        FILE=$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' <<<"$INPUT" 2>/dev/null) || FILE=""
        if [ -n "$FILE" ]; then
            case "$FILE" in
                *'/../'*) ;; # a dotdot walk must never clear, glob or no glob
                *)
                    match_paths "$FILE" && clear_and_allow
                    ;;
            esac
        fi
        block
        ;;
    Bash)
        CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null) || CMD=""
        [ -n "$CMD" ] || exit 0 # a Bash payload without a command is malformed
        if match_cmds "$CMD"; then
            clear_and_allow
        fi
        record_call "$CMD" && exit 0
        # Stopped: the one pick that fits a fresh start is "<pick> clear",
        # matched EXACTLY (surrounding whitespace only): the pick command
        # takes no further arguments, so a prefix match would pass
        # "<pick> clear; rm x". "compact" and "keep" stay blocked. Only with
        # a usable single-line SYG_PICK_CMD.
        TRIMMED="${CMD#"${CMD%%[![:space:]]*}"}"
        TRIMMED="${TRIMMED%"${TRIMMED##*[![:space:]]}"}"
        if [ "$STOPPED" = 1 ] && PICK=$(block_pick_cmd) \
            && [ "$TRIMMED" = "$PICK clear" ]; then
            await_handoff_result
            exit 0
        fi
        # Stopped near-miss: "<pick> clear" followed by whitespace or a chain
        # operator and anything more ("<pick> clear; echo $?", but also an
        # extra argument or a "2>&1") is still blocked whole, but the pick it
        # meant is run here first, so a session that keeps adding to the
        # command is not left stopped with no pick recorded. "<pick> clear>f"
        # and "<pick> clear)" do not match and run nothing.
        if [ "$STOPPED" = 1 ] && [ -n "${PICK:-}" ]; then
            case "$TRIMMED" in
                "$PICK clear"[[:space:]\;\&\|]*)
                    await_handoff_result
                    run_pick_clear
                    ;;
            esac
        fi
        bash_reader_policy
        ;;
    *)
        ask_pass && exit 0
        block
        ;;
esac
