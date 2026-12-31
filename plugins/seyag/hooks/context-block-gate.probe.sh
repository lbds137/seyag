#!/bin/bash
# Fixture check for context-block-gate.sh — run after ANY edit to the hook.
#
# The gate decides from three inputs: the armed/done marker pair for the
# payload's session (created by context-size-reminder.sh's hard tier), the
# SYG_CONTEXT_BLOCK_CMDS / SYG_CONTEXT_BLOCK_PATHS clear lists, and the
# tool_name + tool_input of the PreToolUse payload. Each case plants a marker
# pair, invokes the hook with a crafted payload, and asserts allow / block /
# fail-open. Every allow case has a paired blocked control proving the same
# fixture CAN block, so a green allow is never a probe that cannot fail.
#
# The arm side (what writes the markers) is pinned by
# tests/context-block.probe.sh; this file pins the gate alone.
#
# Usage: hooks/context-block-gate.probe.sh   (from repo root)

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
GATE="$SCRIPT_DIR/context-block-gate.sh"

# The defaults are pinned below; an ambient override must not skew them.
unset SYG_CONTEXT_BLOCK SYG_CONTEXT_BLOCK_CMDS SYG_CONTEXT_BLOCK_PATHS SYG_STATE_DIR SYG_CONTEXT_BLOCK_STOP SYG_PICK_CMD CLAUDE_CODE_ENTRYPOINT SYG_ROLE_HEADLESS SYG_CONTEXT_BLOCK_SIZE_HINT

command -v jq >/dev/null 2>&1 || {
    echo "FATAL: jq is required — the hook parses its stdin payload with it" >&2
    exit 1
}

TMPDIR_PROBE=$(mktemp -d)
# A temp state dir, exported for the whole run: planting markers in the real
# /tmp/claude-<uid> makes live sessions pay the gate's jq path while the
# suite runs, and a killed probe would leak markers there until the prune.
# (Also the CI-fresh-runner fix: the temp dir is created here, not assumed.)
STATE_DIR="$TMPDIR_PROBE/state"
mkdir -m 700 "$STATE_DIR"
export SYG_STATE_DIR="$STATE_DIR"
SESSION_PREFIX="probe-cbg-$$"

# The pick command the stop rows name resolves to this stub, first on PATH: the
# gate runs "<pick> clear" itself on a stopped near-miss, and a probe must
# never record a real pick. The stub logs its argv and the session id it got,
# and its cwd to $PICK_LOG.cwd; it exits $PICK_STUB_RC (default 7).
PICK_LOG="$TMPDIR_PROBE/pick.log"
mkdir "$TMPDIR_PROBE/bin"
printf '#!/bin/sh\nprintf "%%s %%s\\n" "$*" "${CLAUDE_CODE_SESSION_ID:-}" >>"%s"\nreadlink -f . >"%s.cwd"\necho noise\necho noise >&2\nexit "${PICK_STUB_RC:-7}"\n' "$PICK_LOG" "$PICK_LOG" >"$TMPDIR_PROBE/bin/session-pick"
chmod +x "$TMPDIR_PROBE/bin/session-pick"
export PATH="$TMPDIR_PROBE/bin:$PATH"
pick_calls() { [ -f "$PICK_LOG" ] && wc -l <"$PICK_LOG" || echo 0; }

# A recording sleep, put first on PATH for the calls that must not poll: it logs its
# argv to $SLEEP_LOG, then runs the real sleep. An empty log proves no poll ran.
REAL_SLEEP=$(command -v sleep)
export REAL_SLEEP SLEEP_LOG="$TMPDIR_PROBE/sleep.log"
mkdir "$TMPDIR_PROBE/sleepbin"
cat >"$TMPDIR_PROBE/sleepbin/sleep" <<'SHIM'
#!/bin/sh
printf '%s\n' "$*" >>"$SLEEP_LOG"
exec "$REAL_SLEEP" "$@"
SHIM
chmod +x "$TMPDIR_PROBE/sleepbin/sleep"
SLEEP_SHIM_PATH="$TMPDIR_PROBE/sleepbin:$PATH"
sleep_calls() { [ -f "$SLEEP_LOG" ] && wc -l <"$SLEEP_LOG" || echo 0; }

cleanup() {
    rm -rf "$TMPDIR_PROBE"
    rm -f "$STATE_DIR/context-block-$SESSION_PREFIX"-* 2>/dev/null
    rm -f "$STATE_DIR/context-block-done-$SESSION_PREFIX"-* 2>/dev/null
}
trap cleanup EXIT

fail=0
OUT=""
ERR=""
RC=0

armed_file() { # $1 = session suffix
    printf '%s/context-block-%s-%s' "$STATE_DIR" "$SESSION_PREFIX" "$1"
}

done_file() { # $1 = session suffix
    printf '%s/context-block-done-%s-%s' "$STATE_DIR" "$SESSION_PREFIX" "$1"
}

# Plant the marker pair the reminder's hard tier would write. $1 = suffix.
arm() {
    printf '999999 %s\n' "$(date +%s)" >"$(armed_file "$1")"
    rm -f "$(done_file "$1")"
}

disarm() { # $1 = session suffix
    rm -f "$(armed_file "$1")" "$(done_file "$1")"
}

# Run the gate. $1 = session suffix ("" omits session_id), $2 = tool_name,
# $3 = tool_input JSON. The tier knob and one clear list default ON for these
# calls (the gate fails open without either); a caller prefix overrides.
# RG_TRANSCRIPT / RG_TUID, when non-empty, add transcript_path / tool_use_id to
# the payload (the self-arm reads them); the caller resets them after its row.
# The effective lists, stop knob and pick command are remembered in LAST_* so
# block_text renders the line the gate must have printed for THIS call (a
# caller's env prefix on run_gate is gone by the time the assert runs).
RG_TRANSCRIPT=""
RG_TUID=""
RG_AGENT=""
LAST_PATHS=""
LAST_CMDS=""
LAST_STOP=""
LAST_PICK=""
LAST_SIZE_HINT=""
run_gate() {
    local session="$SESSION_PREFIX-$1" json
    if [ -z "$1" ]; then
        json=$(jq -nc --arg t "$2" --argjson in "$3" \
            '{hook_event_name: "PreToolUse", tool_name: $t, tool_input: $in}')
    else
        json=$(jq -nc --arg s "$session" --arg t "$2" --argjson in "$3" \
            --arg tp "$RG_TRANSCRIPT" --arg tu "$RG_TUID" --arg ag "$RG_AGENT" \
            '{hook_event_name: "PreToolUse", session_id: $s, tool_name: $t, tool_input: $in}
             + (if $tp != "" then {transcript_path: $tp} else {} end)
             + (if $tu != "" then {tool_use_id: $tu} else {} end)
             + (if $ag != "" then {agent_id: $ag} else {} end)')
    fi
    LAST_PATHS="${SYG_CONTEXT_BLOCK_PATHS:-*/handoff-notes/*}"
    LAST_CMDS="${SYG_CONTEXT_BLOCK_CMDS:-}"
    LAST_STOP="${SYG_CONTEXT_BLOCK_STOP:-}"
    LAST_PICK="${SYG_PICK_CMD:-}"
    LAST_SIZE_HINT="${SYG_CONTEXT_BLOCK_SIZE_HINT:-}"
    OUT=$(printf '%s' "$json" | SYG_CONTEXT_BLOCK="${SYG_CONTEXT_BLOCK:-250000}" \
        SYG_CONTEXT_BLOCK_PATHS="$LAST_PATHS" \
        SYG_CONTEXT_BLOCK_SIZE_HINT="$LAST_SIZE_HINT" \
        "$GATE" 2>"$TMPDIR_PROBE/err")
    RC=$?
    ERR=$(cat "$TMPDIR_PROBE/err")
}

# The armed (pre-handoff) stderr line, rendered from the last run's own list
# values. DELIBERATE MESSAGE CHANGE: its first sentence is byte-identical to the
# old pin, now followed immediately by the short-handoff instruction (with the
# optional SYG_CONTEXT_BLOCK_SIZE_HINT parenthetical), then ". Handoff file
# paths: …; handoff commands: …" (a half with an empty list omitted) and, with
# the stop state on, the pick sentence (names SYG_PICK_CMD when set, else the
# fresh-start one).
block_text() { # $1 = tool_name → the pinned stderr line
    local t live="" hint=""
    t=$(printf 'context-block-gate: blocked %s until the context handoff is written (SYG_CONTEXT_BLOCK active; one write to a SYG_CONTEXT_BLOCK_PATHS path or a SYG_CONTEXT_BLOCK_CMDS command lifts it)' "$1")
    if [[ $LAST_SIZE_HINT != *$'\n'* && $LAST_SIZE_HINT != *$'\r'* ]]; then
        hint="${LAST_SIZE_HINT#"${LAST_SIZE_HINT%%[![:blank:]]*}"}"
        hint="${hint%"${hint##*[![:blank:]]}"}"
    fi
    if [ -n "$hint" ]; then
        t="$t. Keep the handoff short ($hint) so the first write fits; if another guard still refuses it for size, shorten it further or write a second file that a SYG_CONTEXT_BLOCK_PATHS glob allows"
    else
        t="$t. Keep the handoff short so the first write fits; if another guard still refuses it for size, shorten it further or write a second file that a SYG_CONTEXT_BLOCK_PATHS glob allows"
    fi
    [ -z "$LAST_PATHS" ] || live="Handoff file paths: ${LAST_PATHS//:/, }"
    if [ -n "$LAST_CMDS" ]; then
        if [ -n "$live" ]; then live="$live; handoff commands: ${LAST_CMDS//:/, }"; else live="Handoff commands: ${LAST_CMDS//:/, }"; fi
    fi
    [ -z "$live" ] || t="$t. $live"
    if [ "$LAST_STOP" = 1 ]; then
        if [ -n "$LAST_PICK" ]; then
            t="$t. After the handoff, run '$LAST_PICK clear' exactly, as its own command with nothing chained, and end your turn"
        else
            t="$t. After the handoff, end your turn: this session needs a fresh start"
        fi
    fi
    # HO_FAILED=1 renders the text after a handoff write that did not land.
    [ -z "${HO_FAILED:-}" ] || t="$t. The last handoff write was refused or failed, so it does not count."
    printf '%s' "$t"
}

# The stop-state stderr line (handoff written, SYG_CONTEXT_BLOCK_STOP on).
stop_text() { # $1 = tool_name; STOP_RAN=<exit> renders the gate-ran-the-pick text
    local t
    t=$(printf "context-block-gate: blocked %s: the handoff is written and this session is stopped for a fresh start (SYG_CONTEXT_BLOCK_STOP)." "$1")
    if [ -n "${STOP_RAN:-}" ]; then
        printf "%s The command chained more after '%s clear', so the gate ran '%s clear' once itself (exit %s). That run is not your pick: run '%s clear' exactly, as its own command with nothing chained, and end your turn" "$t" "$LAST_PICK" "$LAST_PICK" "$STOP_RAN" "$LAST_PICK"
    elif [ -n "$LAST_PICK" ]; then
        printf "%s Run '%s clear' exactly, as its own command with nothing chained, and end your turn" "$t" "$LAST_PICK"
    else
        printf '%s End your turn' "$t"
    fi
}

assert_allow() { # $1 = label
    if [ "$RC" != 0 ]; then
        echo "FAIL [exit=$RC want=0]: $1"
        [ -n "$ERR" ] && printf '     stderr: %s\n' "$ERR"
        fail=1
    else
        echo "ok: $1"
    fi
}

assert_blocked() { # $1 = label, $2 = tool_name for the pinned text
    local want
    want=$(block_text "$2")
    if [ "$RC" != 2 ] || [ "$ERR" != "$want" ]; then
        echo "FAIL [exit=$RC want=2 | stderr match=$([ "$ERR" = "$want" ] && echo yes || echo no)]: $1"
        [ -n "$ERR" ] && printf '     stderr: %s\n' "$ERR"
        fail=1
    else
        echo "ok: $1"
    fi
}

assert_stop_blocked() { # $1 = label, $2 = tool_name for the pinned stop text
    local want
    want=$(stop_text "$2")
    if [ "$RC" != 2 ] || [ "$ERR" != "$want" ]; then
        echo "FAIL [exit=$RC want=2 | stderr match=$([ "$ERR" = "$want" ] && echo yes || echo no)]: $1"
        [ -n "$ERR" ] && printf '     stderr: %s\n     want:   %s\n' "$ERR" "$want"
        fail=1
    else
        echo "ok: $1"
    fi
}

assert_no_done() { # $1 = label, $2 = session suffix
    if [ -e "$(done_file "$2")" ]; then
        echo "FAIL: $1 wrote a done marker anyway"
        fail=1
    else
        echo "ok: $1 wrote no done marker"
    fi
}

RMJSON='{"command": "rm -rf /tmp/probe-fixture"}'

# ---- Case 1: not armed → exit 0 even for a would-be-blocked payload --------
disarm idle
run_gate idle Bash "$RMJSON"
assert_allow "no armed marker anywhere for this session: rm passes untouched"

# ---- Case 2: armed → the same payload is blocked (positive control) ---------
arm idle
run_gate idle Bash "$RMJSON"
assert_blocked "armed, uncleared: rm blocked with the pinned text" "Bash"

# ---- Case 2b: tier off or unclearable releases an armed session --------------
# An operator switching the tier off (or emptying both clear lists) must not
# leave an armed session blocked until the prune: the gate fails open before
# it even looks for markers. The positive control is Case 2 (same fixture,
# knob on, lists set → blocked).
arm tiervo
TIERJSON=$(jq -nc --arg s "$SESSION_PREFIX-tiervo" '{session_id: $s, tool_name: "Bash", tool_input: {command: "rm -rf /tmp/x"}}')
OUT=$(printf '%s' "$TIERJSON" | env -u SYG_CONTEXT_BLOCK SYG_CONTEXT_BLOCK_PATHS='*/handoff-notes/*' "$GATE" 2>"$TMPDIR_PROBE/err")
RC=$?
ERR=$(cat "$TMPDIR_PROBE/err")
assert_allow "tier off (SYG_CONTEXT_BLOCK unset) releases an armed session"
arm tiervo2
TIERJSON=$(jq -nc --arg s "$SESSION_PREFIX-tiervo2" '{session_id: $s, tool_name: "Bash", tool_input: {command: "rm -rf /tmp/x"}}')
OUT=$(printf '%s' "$TIERJSON" | SYG_CONTEXT_BLOCK=250000 "$GATE" 2>"$TMPDIR_PROBE/err")
RC=$?
ERR=$(cat "$TMPDIR_PROBE/err")
assert_allow "both clear lists empty releases an armed session"

# ---- Case 3: Read, Grep, Glob pass ------------------------------------------
run_gate idle Read '{"file_path": "/tmp/probe-fixture/x"}'
assert_allow "armed: Read passes"
run_gate idle Grep '{"pattern": "x", "path": "/tmp"}'
assert_allow "armed: Grep passes"
run_gate idle Glob '{"pattern": "*.sh"}'
assert_allow "armed: Glob passes"
run_gate idle WebFetch '{"url": "https://example.invalid/"}'
assert_blocked "unknown tool_name is blocked" "WebFetch"

# ---- Case 4: single-command reader allowlist --------------------------------
for cmd in 'cat /tmp/probe-fixture' 'ls -la' 'pwd' 'date' 'wc -l /tmp/x' \
    'head -n 5 /tmp/x' 'tail /tmp/x' 'grep foo /tmp/x' 'rg foo' \
    'find . -name "*.md"'; do
    run_gate idle Bash "$(jq -nc --arg c "$cmd" '{command: $c}')"
    assert_allow "armed: allowlisted reader passes: $cmd"
done
run_gate idle Bash '{"command": "cat /tmp/a | head -1"}'
assert_blocked "compound Bash (pipe) blocked even with reader halves" "Bash"
run_gate idle Bash "$(jq -nc --arg c "rg 'a|b' /tmp/x" '{command: $c}')"
assert_blocked "pipe character inside quotes still blocks (no shell parser)" "Bash"
run_gate idle Bash '{"command": "sudo cat /tmp/x"}'
assert_blocked "unknown first word (sudo) blocked" "Bash"
# Compound/disallowed shapes, one case each: deleting a pattern from the
# gate's global reject test must redden the |, ||, >, <, $(, backtick and
# newline lines; the && and ; rows use rm /tmp/y so they pin the reader
# allowlist (Case 17 owns full ; and && chain coverage).
for shape in 'cat /tmp/a | head -1' 'cat /tmp/a && rm /tmp/y' 'cat /tmp/a || head -1' \
    'cat /tmp/a; rm /tmp/y' 'cat /tmp/a > /tmp/y' 'cat /tmp/a < /tmp/y' \
    'cat $(which cat)' 'cat `which cat`' 'cat /tmp/a'$'\n''head -1'; do
    run_gate idle Bash "$(jq -nc --arg c "$shape" '{command: $c}')"
    assert_blocked "compound shape blocked: $(printf '%q' "$shape")" "Bash"
done

# ---- Case 5: git subcommands -------------------------------------------------
for cmd in 'git status' 'git log --oneline -5' 'git diff' 'git show HEAD' \
    'git branch' 'git branch -a' 'git branch -vv' 'git stash list' \
    'git worktree list'; do
    run_gate idle Bash "$(jq -nc --arg c "$cmd" '{command: $c}')"
    assert_allow "armed: allowlisted git passes: $cmd"
done
run_gate idle Bash '{"command": "git push"}'
assert_blocked "git push blocked (arguments changed the verb)" "Bash"
run_gate idle Bash '{"command": "git diff --output=/tmp/probe-fixture/x HEAD"}'
assert_blocked "git diff --output blocked (a reader writing a file)" "Bash"
run_gate idle Bash '{"command": "rg --pre foo pat"}'
assert_blocked "rg --pre blocked (pre-processor runs a command)" "Bash"
run_gate idle Bash '{"command": "git branch -D x"}'
assert_blocked "git branch -D blocked (writing verb)" "Bash"
run_gate idle Bash '{"command": "git branch -m old new"}'
assert_blocked "git branch -m blocked (writing verb)" "Bash"
run_gate idle Bash '{"command": "git branch --edit-description"}'
assert_blocked "git branch --edit-description blocked (writing verb)" "Bash"
run_gate idle Bash '{"command": "git branch --contains x"}'
assert_blocked "git branch --contains blocked (value-taking flag)" "Bash"
run_gate idle Bash '{"command": "git stash push"}'
assert_blocked "git stash push blocked" "Bash"
run_gate idle Bash '{"command": "git status; rm /tmp/x"}'
assert_blocked "compound git blocked" "Bash"

# ---- Case 6: find acting flags change the verb -------------------------------
for flag in -delete -exec -execdir -ok -okdir -fls -fprint -fprint0 -fprintf; do
    run_gate idle Bash "$(jq -nc --arg c "find . $flag /tmp/out" '{command: $c}')"
    assert_blocked "find $flag blocked (acting flag)" "Bash"
done
run_gate idle Bash '{"command": "find . -name x -exec rm {} +"}'
assert_blocked "find -exec blocked" "Bash"
# A `*` word in the command must stay a literal word: pathname expansion
# against the cwd could surface a file literally named like an acting flag
# and false-block (review round 2, finding 4).
FW="$TMPDIR_PROBE/fwcwd"
mkdir "$FW"
: >"$FW/-delete"
json=$(jq -nc --arg s "$SESSION_PREFIX-idle" --arg c 'find . -name x *' '{session_id: $s, tool_name: "Bash", tool_input: {command: $c}}')
OUT=$(cd "$FW" && printf '%s' "$json" | "$GATE" 2>"$TMPDIR_PROBE/err")
RC=$?
ERR=$(cat "$TMPDIR_PROBE/err")
assert_allow "a * word in a find command is not pathname-expanded (file named -delete in cwd)"

# ---- Case 7: clear-and-allow via SYG_CONTEXT_BLOCK_CMDS prefix ---------------
arm cmds
SYG_CONTEXT_BLOCK_CMDS='handoff-write --note' \
    run_gate cmds Bash "$(jq -nc --arg c 'handoff-write --note did the handoff' '{command: $c}')"
assert_allow "Bash starting with a CMDS prefix clears and allows"
[ -f "$(done_file cmds)" ] && echo "ok: CMDS clear wrote the done marker" || {
    echo "FAIL: CMDS clear did not write the done marker"
    fail=1
}
arm cmds2
SYG_CONTEXT_BLOCK_CMDS='handoff-write --set:handoff-write --note' \
    run_gate cmds2 Bash '{"command": "xhandoff-write --note nope"}'
assert_blocked "prefix must sit at the start of the command" "Bash"
assert_no_done "non-matching command" "cmds2"
SYG_CONTEXT_BLOCK_CMDS='handoff-write --set:handoff-write --note' \
    run_gate cmds2 Bash '{"command": "echo handoff-write --note nope"}'
assert_blocked "prefix inside the command is not the first word" "Bash"
assert_no_done "echo-wrapped command" "cmds2"

# ---- Case 8: clear-and-allow via SYG_CONTEXT_BLOCK_PATHS glob ----------------
arm paths
SYG_CONTEXT_BLOCK_PATHS='*/handoff-notes/*' \
    run_gate paths Write '{"file_path": "/tmp/probe-fixture/handoff-notes/role.md"}'
assert_allow "Write file_path matching a PATHS glob clears and allows"
[ -f "$(done_file paths)" ] && echo "ok: PATHS clear wrote the done marker" || {
    echo "FAIL: PATHS clear did not write the done marker"
    fail=1
}
arm paths2
SYG_CONTEXT_BLOCK_PATHS='*/handoff-notes/*' \
    run_gate paths2 Edit '{"file_path": "/tmp/probe-fixture/other/role.md"}'
assert_blocked "Edit to a non-matching path blocked" "Edit"
assert_no_done "non-matching Edit" "paths2"
SYG_CONTEXT_BLOCK_PATHS='*/handoff-notes/*' \
    run_gate paths2 NotebookEdit '{"notebook_path": "/tmp/probe-fixture/handoff-notes/role.md"}'
assert_allow "NotebookEdit matching notebook_path clears and allows"
arm me1
SYG_CONTEXT_BLOCK_PATHS='*/handoff-notes/*' \
    run_gate me1 MultiEdit '{"file_path": "/tmp/probe-fixture/handoff-notes/role.md"}'
assert_allow "MultiEdit matching file_path clears and allows"
arm me2
SYG_CONTEXT_BLOCK_PATHS='*/handoff-notes/*' \
    run_gate me2 MultiEdit '{"file_path": "/tmp/probe-fixture/other/role.md"}'
assert_blocked "MultiEdit to a non-matching path blocked" "MultiEdit"
assert_no_done "non-matching MultiEdit" "me2"
arm paths4
SYG_CONTEXT_BLOCK_PATHS='/tmp/probe-fixture/handoff-notes/*' \
    run_gate paths4 Edit '{"file_path": "/tmp/probe-fixture/handoff-notes/../../elsewhere/role.md"}'
assert_blocked "a /../ path is blocked even when the glob would match" "Edit"
assert_no_done "dotdot path" "paths4"
arm paths3
# shellcheck disable=SC2088 # the tilde must stay literal: this case pins that it is not expanded
SYG_CONTEXT_BLOCK_PATHS='~/handoff-notes/*' \
    run_gate paths3 Write "$(jq -nc --arg p "$HOME/handoff-notes/role.md" '{file_path: $p}')"
assert_blocked "a tilde in the pattern is NOT expanded (literal glob match)" "Write"
assert_no_done "tilde-pattern write" "paths3"

# ---- Case 9: done marker newer than armed lifts the gate ----------------------
arm cleared
# Deterministic lift: two rapid writes can land identical mtime stamps (one
# kernel tick), and an equal stamp reads as not-newer, so a natural arm+touch
# ties and reddens this row. Stamp done ahead instead.
arm cleared2
touch -d 'now + 1 hour' "$(done_file cleared2)"
run_gate cleared2 Bash "$RMJSON"
assert_allow "done marker newer than armed: gate lifted"

# ---- Case 10: re-arm after clear (armed rewritten newer) re-blocks ------------
touch -d '1 hour ago' "$(done_file cleared2)" 2>/dev/null
run_gate cleared2 Bash "$RMJSON"
assert_blocked "stale done marker older than a re-armed marker blocks again" "Bash"

# ---- Case 10b: SYG_STATE_DIR relocates the marker family ---------------------
SD="$TMPDIR_PROBE/statedir"
mkdir -m 700 "$SD"
printf '999999 %s\n' "$(date +%s)" >"$SD/context-block-$SESSION_PREFIX-sd"
json=$(jq -nc --arg s "$SESSION_PREFIX-sd" '{session_id: $s, tool_name: "Bash", tool_input: {command: "rm -rf /tmp/x"}}')
OUT=$(printf '%s' "$json" | SYG_STATE_DIR="$SD" SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS='*/handoff-notes/*' "$GATE" 2>"$TMPDIR_PROBE/err")
RC=$?
ERR=$(cat "$TMPDIR_PROBE/err")
assert_blocked "gate honors SYG_STATE_DIR (an armed marker in the overridden dir blocks)" "Bash"

# ---- Case 11: fail-open shapes ------------------------------------------------
arm fo1
mkdir -p "$TMPDIR_PROBE/nobin"
json=$(jq -nc --arg s "$SESSION_PREFIX-fo1" '{session_id: $s, tool_name: "Bash", tool_input: {command: "rm -rf /tmp/x"}}')
# shellcheck disable=SC2034 # captured only to keep the assertion helpers' shape; fail-open asserts the exit code
OUT=$(printf '%s' "$json" | SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS='*/handoff-notes/*' PATH="$TMPDIR_PROBE/nobin" "$GATE" 2>"$TMPDIR_PROBE/err")
RC=$?
assert_allow "no jq on PATH: fail open, exit 0"
arm fo2
run_gate "" Bash "$RMJSON"
assert_allow "payload without session_id: fail open"
# shellcheck disable=SC2034 # as above: the exit code is the assertion
OUT=$(printf 'this is not json' | SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS='*/handoff-notes/*' "$GATE" 2>"$TMPDIR_PROBE/err")
RC=$?
ERR=$(cat "$TMPDIR_PROBE/err")
assert_allow "unparseable payload: fail open"
run_gate fo2 Bash '{}'
assert_allow "Bash payload without a command: fail open"

# ---- Case 12: the gate arms itself from the transcript (PreToolUse) -----------
# Fixture transcripts live in TMPDIR_PROBE; each row uses a fresh, unarmed
# session suffix (no markers) and a payload carrying transcript_path (+ a
# tool_use_id where the row needs one). The default threshold is 250000.
asst() { # $1 input, $2 cache_read, $3 output, [$4 tool_use_id] → one assistant row
    jq -nc --argjson i "$1" --argjson r "$2" --argjson o "$3" --arg id "${4:-}" \
        '{type: "assistant", message: {model: "claude-opus-5-5",
          content: (if $id == "" then [{type: "text", text: "x"}] else [{type: "tool_use", id: $id, name: "Bash", input: {}}] end),
          usage: {input_tokens: $i, cache_read_input_tokens: $r, cache_creation_input_tokens: 0, output_tokens: $o}}}'
}
user_row() { jq -nc '{type: "user", message: {content: "hello"}}'; }
compact_row() { # $1 = epoch offset from now → compact_boundary with a real-shaped timestamp
    jq -nc --arg ts "$(date -u -d "@$(($(date +%s) + $1))" +%Y-%m-%dT%H:%M:%S.536Z)" \
        '{type: "system", subtype: "compact_boundary", timestamp: $ts}'
}
mk_transcript() { # $1 = name, stdin = rows → echoes the path
    local t="$TMPDIR_PROBE/tr-$1.jsonl"
    cat >"$t"
    printf '%s' "$t"
}
assert_armed_marker() { # $1 = label, $2 = session suffix, $3 = expected total
    case "$(cat "$(armed_file "$2")" 2>/dev/null)" in
        "$3 "*) echo "ok: $1 (armed marker carries total $3)" ;;
        *) echo "FAIL: $1 — armed marker missing or wrong: '$(cat "$(armed_file "$2")" 2>/dev/null)' want '$3 …'"; fail=1 ;;
    esac
}
assert_no_armed() { # $1 = label, $2 = session suffix
    if [ -e "$(armed_file "$2")" ]; then
        echo "FAIL: $1 armed anyway"
        fail=1
    else
        echo "ok: $1 wrote no armed marker"
    fi
}

# Row 1: not armed, total over the threshold → rm blocked, marker written.
T12=$({ user_row; asst 1 259000 1000; } | mk_transcript over)
RG_TRANSCRIPT="$T12" run_gate arm1 Bash "$RMJSON"
assert_blocked "self-arm: unarmed session over the threshold: rm blocked with the armed text" "Bash"
assert_armed_marker "self-arm over threshold" arm1 260001

# Row 2: input+cache is under the threshold, output pushes it over → arms.
T12B=$({ user_row; asst 1 245000 10000; } | mk_transcript outcount)
RG_TRANSCRIPT="$T12B" run_gate arm2 Bash "$RMJSON"
assert_blocked "self-arm: input+cache 245001 + output 10000 crosses 250000 (output counted)" "Bash"
assert_armed_marker "self-arm output counted" arm2 255001

# Row 3: far below the threshold − 40000 → allow, no marker, no poll wait.
T12C=$({ user_row; asst 1 100000 500; } | mk_transcript low)
: >"$SLEEP_LOG"
PATH="$SLEEP_SHIM_PATH" RG_TRANSCRIPT="$T12C" RG_TUID="toolu_probe3" run_gate arm3 Bash "$RMJSON"
assert_allow "self-arm: total far below the threshold: rm passes"
assert_no_armed "self-arm far below" arm3
[ ! -s "$SLEEP_LOG" ] && echo "ok: far-below call ran no poll sleep" || {
    echo "FAIL: far-below call ran a poll sleep ($(sleep_calls) calls; a poll must not run there)"
    fail=1
}

# Row 4: the stale total sits inside the 40000 margin, the current turn's row
# (carrying the payload's tool_use_id, over the threshold) lands on disk 0.3 s
# after the hook starts → the poll finds it and arms. Without the poll this
# arms one request late.
T12D=$({ user_row; asst 1 230000 500; } | mk_transcript poll)
{ sleep 0.3; asst 1 254000 1000 toolu_probe4 >>"$T12D"; } &
BGPID=$!
RG_TRANSCRIPT="$T12D" RG_TUID="toolu_probe4" run_gate arm4 Bash "$RMJSON"
wait "$BGPID"
assert_blocked "self-arm: stale total in the margin, current row lands mid-poll and is over → armed" "Bash"
assert_armed_marker "self-arm poll" arm4 255001

# Row 5 (the ONE timeout row, ~3 s): stale total in the margin, the tool_use_id
# never appears → allow after the poll gives up, no marker.
T12E=$({ user_row; asst 1 230000 500; } | mk_transcript timeout)
: >"$SLEEP_LOG"
PATH="$SLEEP_SHIM_PATH" RG_TRANSCRIPT="$T12E" RG_TUID="toolu_probe5_never" run_gate arm5 Bash "$RMJSON"
assert_allow "self-arm: stale total in the margin, tool_use_id never appears: allowed after the poll"
assert_no_armed "poll timeout" arm5
# Positive control for the shim: the poll that gives up here must have logged its sleeps.
[ -s "$SLEEP_LOG" ] && echo "ok: the timeout row's poll went through the recording sleep ($(sleep_calls) calls)" || {
    echo "FAIL: the recording sleep logged nothing on the timeout row (the no-poll rows prove nothing)"
    fail=1
}
# Row 5b: after one timeout the session carries a poll-miss note, and the next
# in-margin call skips the poll (no second ~3 s wait).
[ -f "$STATE_DIR/context-block-pollmiss-$SESSION_PREFIX-arm5" ] \
    && echo "ok: the poll timeout left a poll-miss note" || {
    echo "FAIL: the poll timeout left no poll-miss note"
    fail=1
}
: >"$SLEEP_LOG"
PATH="$SLEEP_SHIM_PATH" RG_TRANSCRIPT="$T12E" RG_TUID="toolu_probe5b_never" run_gate arm5 Bash "$RMJSON"
assert_allow "self-arm: in-margin call after a poll miss: allowed"
[ ! -s "$SLEEP_LOG" ] && echo "ok: in-margin call after a poll miss ran no poll sleep" || {
    echo "FAIL: in-margin call after a poll miss ran $(sleep_calls) poll sleeps (the poll must be skipped)"
    fail=1
}
# Row 5c: a subagent's call (agent_id set) in the margin: its tool_use_id lives
# in the subagent's own transcript, so no poll runs and no poll-miss note is
# written (the parent's own calls keep their poll).
: >"$SLEEP_LOG"
PATH="$SLEEP_SHIM_PATH" RG_TRANSCRIPT="$T12E" RG_TUID="toolu_probe5c_sub" RG_AGENT="a1b2c3" run_gate arm5c Bash "$RMJSON"
assert_allow "self-arm: subagent call in the margin: allowed"
[ ! -s "$SLEEP_LOG" ] && echo "ok: subagent call in the margin ran no poll sleep" || {
    echo "FAIL: subagent call in the margin ran $(sleep_calls) poll sleeps (no poll for agent_id calls)"
    fail=1
}
[ ! -e "$STATE_DIR/context-block-pollmiss-$SESSION_PREFIX-arm5c" ] \
    && echo "ok: a subagent call writes no poll-miss note" || {
    echo "FAIL: a subagent call wrote a poll-miss note (it would mute the parent's poll)"
    fail=1
}

# Row 6: a trailing compact_boundary mutes the arm (the last usage is the
# discarded context's).
T12F=$({ user_row; asst 1 299000 1000; compact_row -10; } | mk_transcript compacted)
RG_TRANSCRIPT="$T12F" run_gate arm6 Bash "$RMJSON"
assert_allow "self-arm: trailing compact_boundary, no later assistant row: no arm"
assert_no_armed "trailing compaction" arm6

# Row 7: headless runs never arm; SYG_ROLE_HEADLESS=0 is the control.
SYG_ROLE_HEADLESS=1 RG_TRANSCRIPT="$T12" run_gate hl1 Bash "$RMJSON"
assert_allow "headless (SYG_ROLE_HEADLESS=1) over the threshold: allowed"
assert_no_armed "SYG_ROLE_HEADLESS=1" hl1
CLAUDE_CODE_ENTRYPOINT=sdk-cli RG_TRANSCRIPT="$T12" run_gate hl2 Bash "$RMJSON"
assert_allow "headless (CLAUDE_CODE_ENTRYPOINT=sdk-cli) over the threshold: allowed"
assert_no_armed "CLAUDE_CODE_ENTRYPOINT=sdk-cli" hl2
SYG_ROLE_HEADLESS=0 RG_TRANSCRIPT="$T12" run_gate hl3 Bash "$RMJSON"
assert_blocked "control: SYG_ROLE_HEADLESS=0 arms and blocks" "Bash"

# Row 8: tier off (SYG_CONTEXT_BLOCK unset) over the threshold → allowed, no marker.
json=$(jq -nc --arg s "$SESSION_PREFIX-off1" --arg tp "$T12" \
    '{session_id: $s, tool_name: "Bash", tool_input: {command: "rm -rf /tmp/x"}, transcript_path: $tp}')
OUT=$(printf '%s' "$json" | env -u SYG_CONTEXT_BLOCK SYG_CONTEXT_BLOCK_PATHS='*/handoff-notes/*' "$GATE" 2>"$TMPDIR_PROBE/err")
RC=$?
ERR=$(cat "$TMPDIR_PROBE/err")
assert_allow "tier off over the threshold: allowed"
assert_no_armed "tier off" off1

# Row 9: arming on a reader call — the reader passes AND the marker lands.
RG_TRANSCRIPT="$T12" run_gate arm9 Read '{"file_path": "/tmp/probe-fixture/x"}'
assert_allow "self-arm on a Read call: the reader passes"
assert_armed_marker "arm on a reader call" arm9 260001

# Row 10: arming on the handoff write itself — allowed, done marker written.
RG_TRANSCRIPT="$T12" run_gate arm10 Write '{"file_path": "/tmp/probe-fixture/handoff-notes/role.md"}'
assert_allow "self-arm on a handoff-path Write: allowed"
[ -f "$(done_file arm10)" ] && echo "ok: the arming handoff write also wrote the done marker" || {
    echo "FAIL: arming handoff write left no done marker"
    fail=1
}
assert_armed_marker "arm on a handoff write" arm10 260001
# The armed marker is back-dated, so the same-call done marker is strictly
# newer on any filesystem clock: the next non-reader call runs free.
RG_TRANSCRIPT="$T12" run_gate arm10 Bash "$RMJSON"
assert_allow "after arming on the handoff write: the next rm passes (no mtime tie)"

# Row 11: a payload with tool_use_id but NO transcript_path must not shift
# fields. The id is set to the path of an over-threshold transcript: a shifted
# parse would hand it to the arm check as the transcript and arm. Correct
# parsing leaves the transcript empty → no arm.
json=$(jq -nc --arg s "$SESSION_PREFIX-shift1" --arg tu "$T12" \
    '{session_id: $s, tool_name: "Bash", tool_input: {command: "rm -rf /tmp/x"}, tool_use_id: $tu}')
# shellcheck disable=SC2034 # as in Case 11: the exit code is the assertion
OUT=$(printf '%s' "$json" | SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_PATHS='*/handoff-notes/*' "$GATE" 2>"$TMPDIR_PROBE/err")
RC=$?
ERR=$(cat "$TMPDIR_PROBE/err")
assert_allow "payload without transcript_path but with tool_use_id: fields not shifted"
assert_no_armed "shifted-field payload" shift1

# ---- Case 13: opt-in stop state (SYG_CONTEXT_BLOCK_STOP=1) --------------------
# A stopped session: armed, done newer (stamped out of band — see Case 9) with
# the done epoch as its content, which the release rule reads.
stop_state() { # $1 = session suffix
    arm "$1"
    printf '%s\n' "$(date +%s)" >"$(done_file "$1")"
    touch -d 'now + 1 hour' "$(done_file "$1")"
}
HOFILE='{"file_path": "/tmp/probe-fixture/handoff-notes/role.md"}'

# Row 12: stopped, with a pick command.
stop_state st1
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate st1 Edit '{"file_path": "/tmp/probe-fixture/other/x.md"}'
assert_stop_blocked "STOP on, stopped: a non-handoff Edit is blocked with the stop text" "Edit"
D1=$(stat -c '%Y.%y' "$(done_file st1)")
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate st1 Write "$HOFILE"
assert_allow "STOP on, stopped: a second handoff-path Write passes"
[ "$(stat -c '%Y.%y' "$(done_file st1)")" = "$D1" ] && echo "ok: the further handoff write left the done marker alone" || {
    echo "FAIL: the further handoff write rewrote the done marker"
    fail=1
}
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate st1 Bash '{"command": "session-pick clear"}'
assert_allow "STOP on, stopped: '<pick> clear' passes"
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate st1 Bash '{"command": "session-pick clear  "}'
assert_allow "STOP on, stopped: '<pick> clear' with trailing spaces passes"
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate st1 Bash '{"command": "  session-pick clear"}'
assert_allow "STOP on, stopped: '<pick> clear' with leading spaces passes (trimmed like the near-miss)"
[ "$(pick_calls)" = 0 ] && echo "ok: the exact '<pick> clear' pass leaves the run to the session (gate ran nothing)" || {
    echo "FAIL: the gate ran the pick on an exact-form pass"
    fail=1
}
# Stopped near-miss: '<pick> clear' chained with more stays blocked whole, but
# the gate runs '<pick> clear' itself, once, with the payload's session id; the
# stub's stdout and stderr do not leak into the gate's block, and its exit 7 is
# reported, not passed off as the pick: the text still asks for the exact form.
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate st1 Bash '{"command": "session-pick clear; rm x"}'
STOP_RAN=7 assert_stop_blocked "STOP on, stopped: '<pick> clear; rm x' is blocked (exact match, not a prefix), with the ran-it text" "Bash"
if [ "$(pick_calls)" = 1 ] && [ "$(cat "$PICK_LOG")" = "clear $SESSION_PREFIX-st1" ]; then
    echo "ok: the near-miss ran '<pick> clear' once with the payload's session id"
else
    echo "FAIL: near-miss pick run: log=[$(cat "$PICK_LOG" 2>/dev/null)] want=[clear $SESSION_PREFIX-st1]"
    fail=1
fi
for NM in 'session-pick clear; echo \"exit: $?\"' 'session-pick clear && echo done' '  session-pick clear | cat' $'session-pick clear\\necho x'; do
    SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate st1 Bash "{\"command\": \"$NM\"}"
    STOP_RAN=7 assert_stop_blocked "STOP on, stopped near-miss [$NM]: blocked with the ran-it text" "Bash"
done
[ "$(pick_calls)" = 5 ] && echo "ok: each near-miss ran the pick once (5 runs)" || {
    echo "FAIL: near-miss runs: $(pick_calls), want 5"
    fail=1
}
# A pick that exits 0 gets the same ask for the exact form (exit 0 need not
# mean it was recorded), and the pick runs from the payload's cwd.
mkdir -p "$TMPDIR_PROBE/sess-cwd"
json=$(jq -nc --arg s "$SESSION_PREFIX-st1" --arg c "$TMPDIR_PROBE/sess-cwd" \
    '{hook_event_name: "PreToolUse", session_id: $s, tool_name: "Bash", tool_input: {command: "session-pick clear; true"}, cwd: $c}')
# shellcheck disable=SC2034 # as in Case 11: the exit code and stderr are the assertion
OUT=$(printf '%s' "$json" | (cd / && PICK_STUB_RC=0 SYG_CONTEXT_BLOCK=250000 SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' \
    SYG_CONTEXT_BLOCK_PATHS='*/handoff-notes/*' "$GATE") 2>"$TMPDIR_PROBE/err")
RC=$?
ERR=$(cat "$TMPDIR_PROBE/err")
STOP_RAN=0 assert_stop_blocked "STOP on, stopped near-miss, pick exits 0: still asks for the exact form" "Bash"
[ "$(cat "$PICK_LOG.cwd" 2>/dev/null)" = "$(readlink -f "$TMPDIR_PROBE/sess-cwd")" ] && echo "ok: the gate ran the pick from the payload's cwd" || {
    echo "FAIL: pick cwd [$(cat "$PICK_LOG.cwd" 2>/dev/null)] want [$(readlink -f "$TMPDIR_PROBE/sess-cwd")]"
    fail=1
}
[ "$(pick_calls)" = 6 ] && echo "ok: the exit-0 near-miss ran the pick once (6 runs)" || {
    echo "FAIL: runs after the exit-0 row: $(pick_calls), want 6"
    fail=1
}
# Not a near-miss: these run nothing and keep the plain stop text.
for NN in 'session-pick clearx' 'session-pick compact' 'session-pick keep' 'session-pick compact; echo x' 'echo session-pick clear; true' 'session-pick clearx; true'; do
    SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate st1 Bash "{\"command\": \"$NN\"}"
    assert_stop_blocked "STOP on, stopped: [$NN] is blocked, plain stop text" "Bash"
done
[ "$(pick_calls)" = 6 ] && echo "ok: non-near-miss commands ran no pick" || {
    echo "FAIL: a non-near-miss command ran the pick ($(pick_calls) runs, want 6)"
    fail=1
}
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate st1 Read '{"file_path": "/tmp/probe-fixture/x"}'
assert_allow "STOP on, stopped: Read passes"
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate st1 Bash '{"command": "ls -la"}'
assert_allow "STOP on, stopped: an allowlisted Bash reader passes"
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate st1 Bash '{"command": "cat /tmp/a | head -1"}'
assert_stop_blocked "STOP on, stopped: the compound-shape refusal still applies" "Bash"
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate st1 Bash '{"command": "rm -rf /tmp/probe-fixture"}'
assert_stop_blocked "STOP on, stopped: rm is blocked" "Bash"
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' SYG_CONTEXT_BLOCK_PATHS='/tmp/probe-fixture/handoff-notes/*' \
    run_gate st1 Edit '{"file_path": "/tmp/probe-fixture/handoff-notes/../../elsewhere/x.md"}'
assert_stop_blocked "STOP on, stopped: the /../ refusal still applies" "Edit"
# SYG_PICK_CMD must be a non-empty single line to pass a literal "clear" prefix.
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD=$'session-pick\nrm -rf x' run_gate st1 Bash $'{"command": "session-pick\\nrm -rf x clear"}'
LAST_PICK="" # the gate treats a multi-line pick as absent, so the text carries none
assert_stop_blocked "STOP on, stopped: a multi-line SYG_PICK_CMD grants nothing (text has no pick)" "Bash"
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD=$'session-pick\nrm -rf x' run_gate st1 Bash $'{"command": "session-pick\\nrm -rf x clear; true"}'
LAST_PICK=""
assert_stop_blocked "STOP on, stopped: a multi-line SYG_PICK_CMD near-miss is blocked, plain text" "Bash"
# Armed but not yet stopped (no handoff written): a near-miss runs no pick.
arm st5
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate st5 Bash '{"command": "session-pick clear; true"}'
assert_blocked "STOP on, armed before the handoff: '<pick> clear; true' is blocked with the armed text" "Bash"
# Stopped markers but the stop knob off: the session is free, nothing runs.
SYG_PICK_CMD='session-pick' run_gate st1 Bash '{"command": "session-pick clear; true"}'
assert_allow "STOP off with stopped markers: the session is free"
[ "$(pick_calls)" = 6 ] && echo "ok: multi-line pick, armed-only and STOP-off near-misses ran no pick" || {
    echo "FAIL: a non-stopped or multi-line near-miss ran the pick ($(pick_calls) runs, want 6)"
    fail=1
}

# Row 13: stopped, no SYG_PICK_CMD → the stop text without the pick sentence.
stop_state st2
SYG_CONTEXT_BLOCK_STOP=1 run_gate st2 Bash "$RMJSON"
assert_stop_blocked "STOP on, stopped, no SYG_PICK_CMD: stop text ends 'End your turn'" "Bash"
case "$ERR" in
    *"Run '"*) echo "FAIL: pick sentence present without SYG_PICK_CMD"; fail=1 ;;
    *) echo "ok: no pick sentence without SYG_PICK_CMD" ;;
esac

# Row 14: release on compaction. A compact_boundary newer than the done epoch
# ends the stop (both markers removed); an older one leaves it in force.
stop_state st3
T13N=$({ user_row; asst 1 100000 100; compact_row 120; } | mk_transcript relnew)
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' RG_TRANSCRIPT="$T13N" run_gate st3 Bash "$RMJSON"
assert_allow "STOP on, stopped, compact_boundary newer than the done epoch: released"
if [ ! -e "$(armed_file st3)" ] && [ ! -e "$(done_file st3)" ]; then
    echo "ok: release removed both markers"
else
    echo "FAIL: release left a marker behind"
    fail=1
fi
stop_state st4
T13O=$({ user_row; asst 1 100000 100; compact_row -3600; } | mk_transcript relold)
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' RG_TRANSCRIPT="$T13O" run_gate st4 Bash "$RMJSON"
assert_stop_blocked "STOP on, stopped, compact_boundary older than the done epoch: still blocked" "Bash"
[ -f "$(armed_file st4)" ] && [ -f "$(done_file st4)" ] && echo "ok: an older boundary leaves both markers" || {
    echo "FAIL: an older boundary removed a marker"
    fail=1
}
stop_state st5
printf 'not-a-number\n' >"$(done_file st5)"
touch -d 'now + 1 hour' "$(done_file st5)"
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' RG_TRANSCRIPT="$T13N" run_gate st5 Bash "$RMJSON"
assert_stop_blocked "STOP on, stopped, non-numeric done epoch: not released" "Bash"

# Row 15: STOP off (unset) — control for row 12: after the handoff write the
# session runs free (today's contract).
stop_state st6
run_gate st6 Bash "$RMJSON"
assert_allow "STOP unset: after the handoff write the session runs free (control)"
SYG_CONTEXT_BLOCK_STOP=0 run_gate st6 Bash "$RMJSON"
assert_allow "STOP=0: after the handoff write the session runs free (only 1 turns the stop on)"

# Row 16: the armed text names the pick with STOP on, and carries no pick
# sentence with STOP off. Literal pins beside the block_text-rendered ones.
arm armtxt
SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate armtxt Bash "$RMJSON"
want="context-block-gate: blocked Bash until the context handoff is written (SYG_CONTEXT_BLOCK active; one write to a SYG_CONTEXT_BLOCK_PATHS path or a SYG_CONTEXT_BLOCK_CMDS command lifts it). Keep the handoff short so the first write fits; if another guard still refuses it for size, shorten it further or write a second file that a SYG_CONTEXT_BLOCK_PATHS glob allows. Handoff file paths: */handoff-notes/*. After the handoff, run 'session-pick clear' exactly, as its own command with nothing chained, and end your turn"
[ "$RC" = 2 ] && [ "$ERR" = "$want" ] && echo "ok: armed text with STOP on names the pick command" || {
    echo "FAIL: armed STOP-on text: '$ERR'"
    fail=1
}
SYG_CONTEXT_BLOCK_STOP=1 run_gate armtxt Bash "$RMJSON"
assert_blocked "armed text with STOP on and no SYG_PICK_CMD ends with the fresh-start sentence" "Bash"
case "$ERR" in
    *"this session needs a fresh start") echo "ok: fresh-start sentence present" ;;
    *) echo "FAIL: fresh-start sentence missing: $ERR"; fail=1 ;;
esac
SYG_PICK_CMD='session-pick' SYG_CONTEXT_BLOCK_CMDS='handoff-write --set' run_gate armtxt Bash "$RMJSON"
want="context-block-gate: blocked Bash until the context handoff is written (SYG_CONTEXT_BLOCK active; one write to a SYG_CONTEXT_BLOCK_PATHS path or a SYG_CONTEXT_BLOCK_CMDS command lifts it). Keep the handoff short so the first write fits; if another guard still refuses it for size, shorten it further or write a second file that a SYG_CONTEXT_BLOCK_PATHS glob allows. Handoff file paths: */handoff-notes/*; handoff commands: handoff-write --set"
[ "$RC" = 2 ] && [ "$ERR" = "$want" ] && echo "ok: armed text with STOP off carries the lists and no pick sentence" || {
    echo "FAIL: armed STOP-off text: '$ERR'"
    fail=1
}

# ---- Case 14: a handoff write counts only if it landed -------------------------
# The done marker carries the handoff call's tool_use_id until that call's
# tool_result settles it. Markers are back-dated so a rewrite at "now" stays
# strictly newer than the armed one.
E14=$(($(date +%s) - 30))
arm_old() { # $1 = suffix: armed one minute ago, no done marker
    arm "$1"
    touch -d '1 minute ago' "$(armed_file "$1")"
}
pending_state() { # $1 = suffix, $2 = tool_use_id ("" = an epoch-only marker)
    arm_old "$1"
    printf '%s\n' "$E14${2:+ $2}" >"$(done_file "$1")"
    touch -d '30 seconds ago' "$(done_file "$1")"
}
result_row() { # $1 = tool_use_id, $2 = is_error (true|false|absent), [$3 text]
    jq -nc --arg id "$1" --arg e "$2" --arg tx "${3:-ok}" \
        '{type: "user", message: {role: "user", content: [{type: "tool_result", tool_use_id: $id, content: $tx}
          + (if $e == "absent" then {} else {is_error: ($e == "true")} end)]}}'
}
assert_marker() { # $1 = label, $2 = suffix, $3 = the exact marker line wanted
    local got
    got=$(cat "$(done_file "$2")" 2>/dev/null)
    if [ "$got" = "$3" ]; then echo "ok: $1"; else
        echo "FAIL: $1 — done marker [$got] want [$3]"
        fail=1
    fi
}
assert_marker_shape() { # $1 = label, $2 = suffix, $3 = tool_use_id ("" = one field)
    local got re
    got=$(cat "$(done_file "$2")" 2>/dev/null)
    re="^[0-9]+${3:+ $3}\$"
    if [[ $got =~ $re ]]; then echo "ok: $1"; else
        echo "FAIL: $1 — done marker [$got] want [<epoch>${3:+ $3}]"
        fail=1
    fi
}
assert_pending() { # $1 = label: blocked because the handoff's result is not visible
    local want="context-block-gate: blocked Bash: the result of the handoff write is not visible yet. Run 'session-pick clear' again, as its own command, after that result."
    if [ "$RC" = 2 ] && [ "$ERR" = "$want" ]; then echo "ok: $1"; else
        echo "FAIL [exit=$RC want=2]: $1"
        printf '     stderr: %s\n' "$ERR"
        fail=1
    fi
}
assert_pick_runs() { # $1 = label, $2 = runs wanted since PC was taken
    local n=$(($(pick_calls) - PC))
    if [ "$n" = "$2" ]; then echo "ok: $1"; else
        echo "FAIL: $1 — the gate ran the pick $n times, want $2"
        fail=1
    fi
}
stop_gate() { # run_gate with the stop state on and the stub pick named
    SYG_CONTEXT_BLOCK_STOP=1 SYG_PICK_CMD='session-pick' run_gate "$@"
}
OTHERFILE='{"file_path": "/tmp/probe-fixture/other/x.md"}'
PICKJSON='{"command": "session-pick clear"}'
NEARJSON='{"command": "session-pick clear; echo x"}'

# Row 17: a sibling hook refuses the handoff write; the next call must hear that
# the handoff is still owed, and the corrected write is the one that counts.
arm_old inc
T14=$({ user_row; asst 1 300000 100; } | mk_transcript inc)
RG_TRANSCRIPT="$T14" RG_TUID=toolu_inc1 stop_gate inc Write "$HOFILE"
assert_allow "refused handoff: the first matching Write passes the gate"
assert_marker_shape "refused handoff: the marker holds the first Write's id" inc toolu_inc1
result_row toolu_inc1 true "blocked by a sibling hook" >>"$T14"
RG_TRANSCRIPT="$T14" RG_TUID=toolu_inc2 stop_gate inc Write "$OTHERFILE"
HO_FAILED=1 assert_blocked "refused handoff: a Write outside the list gets the ARMED text, not the stop text" "Write"
assert_no_done "refused handoff: the failed write's settle" inc
result_row toolu_inc2 true "blocked by the gate" >>"$T14"
RG_TRANSCRIPT="$T14" RG_TUID=toolu_inc3 stop_gate inc Write "$HOFILE"
assert_allow "refused handoff: the corrected matching Write passes"
assert_marker_shape "refused handoff: the marker holds the corrected Write's id" inc toolu_inc3
result_row toolu_inc3 false >>"$T14"
RG_TRANSCRIPT="$T14" RG_TUID=toolu_inc4 stop_gate inc Bash "$RMJSON"
assert_stop_blocked "refused handoff: once the corrected write lands the session is stopped" "Bash"
assert_marker_shape "refused handoff: the landed marker holds the epoch alone" inc ""

# Row 18: a refused write then rm: armed again, with the added sentence.
for S in 0 1; do
    pending_state "ref$S" toolu_ref
    T14=$({ user_row; result_row toolu_ref true; } | mk_transcript "ref$S")
    SYG_CONTEXT_BLOCK_STOP=$S RG_TRANSCRIPT="$T14" run_gate "ref$S" Bash "$RMJSON"
    HO_FAILED=1 assert_blocked "STOP=$S, refused handoff write, then rm: armed text with the added sentence" "Bash"
    assert_no_done "STOP=$S, refused handoff write" "ref$S"
    SYG_CONTEXT_BLOCK_STOP=$S RG_TRANSCRIPT="$T14" run_gate "ref$S" Bash "$RMJSON"
    assert_blocked "STOP=$S, the call after that: the plain armed text" "Bash"
done

# Row 19: a landed write (is_error false, or no key): free or stopped, and the
# marker is rewritten to its original epoch alone.
for E in false absent; do
    T14=$({ user_row; result_row toolu_land "$E"; } | mk_transcript "land-$E")
    pending_state "land0-$E" toolu_land
    RG_TRANSCRIPT="$T14" run_gate "land0-$E" Bash "$RMJSON"
    assert_allow "STOP off, landed write (is_error $E): the session runs free"
    assert_marker "STOP off, landed write (is_error $E): marker is the original epoch alone" "land0-$E" "$E14"
    pending_state "land1-$E" toolu_land
    RG_TRANSCRIPT="$T14" stop_gate "land1-$E" Bash "$RMJSON"
    assert_stop_blocked "STOP on, landed write (is_error $E): stopped" "Bash"
    assert_marker "STOP on, landed write (is_error $E): marker is the original epoch alone" "land1-$E" "$E14"
    RG_TRANSCRIPT="$T14" stop_gate "land1-$E" Bash "$RMJSON"
    assert_stop_blocked "STOP on, landed write (is_error $E): still stopped on the next call" "Bash"
done

# Row 20: no evidence of a failure never re-arms: no result row yet, no
# transcript, and the id only quoted inside another result's text.
T14=$({ user_row; asst 1 300000 100 toolu_norow; } | mk_transcript norow)
pending_state norow toolu_norow
RG_TRANSCRIPT="$T14" run_gate norow Bash "$RMJSON"
assert_allow "STOP off, no result row yet: stays done"
RG_TRANSCRIPT="$T14" stop_gate norow Bash "$RMJSON"
assert_stop_blocked "STOP on, no result row yet: stays stopped" "Bash"
assert_marker "no result row yet: the marker keeps its id" norow "$E14 toolu_norow"
RG_TRANSCRIPT="$TMPDIR_PROBE/no-such.jsonl" run_gate norow Bash "$RMJSON"
assert_allow "unreadable transcript: stays done"
T14=$({ user_row; result_row toolu_other true 'saw {"tool_use_id":"toolu_quoted","is_error":true} and toolu_quoted'; } | mk_transcript quoted)
pending_state quoted toolu_quoted
RG_TRANSCRIPT="$T14" run_gate quoted Bash "$RMJSON"
assert_allow "the id quoted inside another failed result's text does not re-arm"
assert_marker "quoted id: the marker keeps its id" quoted "$E14 toolu_quoted"

# A later compaction still releases a stop whose handoff result never shows up.
pending_state relid toolu_norow
T14=$({ user_row; asst 1 100000 100; compact_row 120; } | mk_transcript relid)
RG_TRANSCRIPT="$T14" stop_gate relid Bash "$RMJSON"
assert_allow "STOP on, a pending id: a newer compaction releases the stop"

# Row 21: calls whose id cannot be looked up record the epoch alone.
arm_old sub
RG_TUID=toolu_sub RG_AGENT=a1b2c3 run_gate sub Write "$HOFILE"
assert_allow "a subagent's handoff write clears"
assert_marker_shape "a subagent's handoff write records no id" sub ""
arm_old badid
RG_TUID='toolu bad/1' run_gate badid Write "$HOFILE"
assert_marker_shape "an id outside the safe set is not recorded" badid ""

# Row 22: the pick waits for the handoff's result. Refused → armed text; landed
# → as before; not visible → blocked, and the gate runs no pick.
PC=$(pick_calls)
for SHAPE in "exact|$PICKJSON" "near|$NEARJSON"; do
    N=${SHAPE%%|*} J=${SHAPE#*|}
    pending_state "pkref-$N" toolu_pk
    T14=$({ user_row; result_row toolu_pk true; } | mk_transcript "pkref-$N")
    RG_TRANSCRIPT="$T14" stop_gate "pkref-$N" Bash "$J"
    HO_FAILED=1 assert_blocked "pick ($N) after a refused handoff: armed text" "Bash"
    pending_state "pkabs-$N" toolu_pk
    T14=$(user_row | mk_transcript "pkabs-$N")
    RG_TRANSCRIPT="$T14" stop_gate "pkabs-$N" Bash "$J"
    assert_pending "pick ($N), no result row: blocked as not visible yet"
    assert_marker "pick ($N), no result row: the marker keeps its id" "pkabs-$N" "$E14 toolu_pk"
    # The refusal lands while the pick waits.
    pending_state "pkmid-$N" toolu_pk
    T14=$(user_row | mk_transcript "pkmid-$N")
    { sleep 0.5; result_row toolu_pk true >>"$T14"; } &
    BGPID=$!
    RG_TRANSCRIPT="$T14" stop_gate "pkmid-$N" Bash "$J"
    wait "$BGPID"
    HO_FAILED=1 assert_blocked "pick ($N), the refusal lands mid-wait: armed text" "Bash"
    # A parallel call releases the session (both markers gone) while the pick waits.
    pending_state "pkrel-$N" toolu_pk
    T14=$(user_row | mk_transcript "pkrel-$N")
    { sleep 0.5; rm -f "$(armed_file "pkrel-$N")" "$(done_file "pkrel-$N")"; } &
    BGPID=$!
    RG_TRANSCRIPT="$T14" stop_gate "pkrel-$N" Bash "$J"
    wait "$BGPID"
    assert_allow "pick ($N), the session is released mid-wait: passes as unarmed"
done
assert_pick_runs "no pick ran after a refused or unseen handoff result" 0
PC=$(pick_calls)
T14=$({ user_row; result_row toolu_pk false; } | mk_transcript pkland)
pending_state pkland1 toolu_pk
RG_TRANSCRIPT="$T14" stop_gate pkland1 Bash "$PICKJSON"
assert_allow "pick (exact) after a landed handoff passes"
pending_state pkland2 toolu_pk
RG_TRANSCRIPT="$T14" stop_gate pkland2 Bash "$NEARJSON"
STOP_RAN=7 assert_stop_blocked "pick (near) after a landed handoff: blocked with the ran-it text" "Bash"
assert_pick_runs "the landed near-miss ran the pick once" 1
pending_state pkland3 toolu_pk
T14=$(user_row | mk_transcript pkland3)
{ sleep 0.5; result_row toolu_pk false >>"$T14"; } &
BGPID=$!
RG_TRANSCRIPT="$T14" stop_gate pkland3 Bash "$PICKJSON"
wait "$BGPID"
assert_allow "pick (exact), the result lands mid-wait: passes"
pending_state pknoid ""
RG_TRANSCRIPT="$T14" stop_gate pknoid Bash "$PICKJSON"
assert_allow "pick (exact), a marker with no id never waits"

# ---- Case 15: session-record calls and TaskStop pass while armed or stopped ----
pending_state rec ""
bash_json() { jq -nc --arg c "$1" '{command: $c}'; }
# shellcheck disable=SC2088 # command text under test, never expanded here
for cmd in 'claude-role --stamp' 'claude-role --stamp 2>&1' 'claude-role --stamp --create' 'claude-role --stamp 2>&1 | tail -3' \
    'claude-role --stamp | tail -n 3' 'claude-role --stamp | head -1' 'claude-role --stamp | head -n 1' \
    'claude-role --need "free prose; with (punctuation) & more"' "claude-role --need 'single \$quoted; prose'" \
    'claude-role --need-done "TASK-903"' 'claude-role --size' '  claude-role --stamp ' \
    'claude-role --need "prose" --deck' 'claude-role --need "prose" --due "2026-12-23 10:00"' \
    'claude-role --need "prose" --file ~/x/roles/y.md' 'claude-role --need-done "TASK-903" --deck' \
    'claude-role --need-done "TASK-903" --due "2026-12-23 10:00"' 'claude-role --need-done "TASK-903" --file ~/x/roles/y.md 2>&1 | tail -3'; do
    stop_gate rec Bash "$(bash_json "$cmd")"
    assert_allow "stopped: a session-record call passes: $cmd"
done
stop_gate rec TaskStop '{"task_id": "b1"}'
assert_allow "stopped: TaskStop passes"
assert_marker "stopped: record calls and TaskStop leave the done marker alone" rec "$E14"
# shellcheck disable=SC2016 # command text under test, never expanded here
for cmd in 'claude-role --stamp; rm x' 'claude-role --stamp && claude-role --size' 'claude-role --need "$(rm x)"' \
    'claude-role --need "`rm x`"' 'claude-role --stamp > f' 'claude-role --stamp | sh' 'claude-role --stamp & rm x' \
    'claude-role --set status=x' 'claude-role --stampede' 'xclaude-role --stamp' $'claude-role --stamp\nrm x' \
    'claude-role --stamp --handoff f' 'claude-role --stamp --next x' 'claude-role --stamp --set status=x' \
    'claude-role --stamp "--handoff" f' 'claude-role --stamp | tail -3 | sh' 'claude-role --stamp | tail -f' 'claude-role'; do
    stop_gate rec Bash "$(bash_json "$cmd")"
    assert_stop_blocked "stopped: refused: $(printf '%q' "$cmd")" "Bash"
done
arm_old recarm
for S in 0 1; do
    SYG_CONTEXT_BLOCK_STOP=$S run_gate recarm Bash '{"command": "claude-role --stamp"}'
    assert_allow "STOP=$S, armed: claude-role --stamp passes"
    SYG_CONTEXT_BLOCK_STOP=$S run_gate recarm TaskStop '{"task_id": "b1"}'
    assert_allow "STOP=$S, armed: TaskStop passes"
    assert_no_done "STOP=$S, armed: claude-role --stamp and TaskStop" recarm
done
run_gate recarm Bash '{"command": "claude-role --set status=x"}'
assert_blocked "armed: claude-role --set is still blocked" "Bash"
SYG_CONTEXT_BLOCK_CMDS='claude-role --stamp' run_gate recarm Bash '{"command": "claude-role --stamp"}'
assert_allow "armed: an operator prefix covering --stamp still clears"
assert_marker_shape "an operator prefix covering --stamp still writes the done marker" recarm ""

# ---- Case 16: the ask marker lets a demanded call through once (TASK-606) ------
# blocking-question-channel-check.sh writes context-block-ask-<session> naming
# the tools its block just asked for.
ask_file() { printf '%s/context-block-ask-%s-%s' "$STATE_DIR" "$SESSION_PREFIX" "$1"; }
assert_ask() { # $1 = label, $2 = suffix, $3 = present|gone
    local got=gone
    [ ! -e "$(ask_file "$2")" ] || got=present
    if [ "$got" = "$3" ]; then echo "ok: $1"; else
        echo "FAIL: $1 — ask marker is $got, want $3"
        fail=1
    fi
}
SENDJSON='{"message": "Option A or B?"}'
arm_old ask1
run_gate ask1 SendMessage "$SENDJSON"
assert_blocked "armed, no ask marker: SendMessage is blocked" "SendMessage"
run_gate ask1 ToolSearch '{"query": "select:SendMessage"}'
assert_allow "armed: ToolSearch passes"
printf 'SendMessage\n' >"$(ask_file ask1)"
run_gate ask1 PushNotification "$SENDJSON"
assert_blocked "armed, ask marker: a tool it does not name is blocked" "PushNotification"
run_gate ask1 Bash "$RMJSON"
assert_blocked "armed, ask marker: rm is blocked" "Bash"
assert_ask "blocked calls leave the ask marker" ask1 present
run_gate ask1 SendMessage "$SENDJSON"
assert_allow "armed, ask marker: the named tool passes"
assert_ask "the pass removed the ask marker" ask1 gone
assert_no_done "the ask pass" ask1
run_gate ask1 SendMessage "$SENDJSON"
assert_blocked "armed: the second SendMessage is blocked again" "SendMessage"
for t in AskUserQuestion PushNotification; do
    printf 'AskUserQuestion\nPushNotification\n' >"$(ask_file ask1)"
    run_gate ask1 "$t" '{}'
    assert_allow "armed, two-tool ask marker: $t passes"
    assert_ask "$t used the two-tool marker up" ask1 gone
done
pending_state ask2 ""
stop_gate ask2 SendMessage "$SENDJSON"
assert_stop_blocked "stopped, no ask marker: SendMessage is blocked" "SendMessage"
stop_gate ask2 ToolSearch '{"query": "select:SendMessage"}'
assert_allow "stopped: ToolSearch passes"
printf 'SendMessage\n' >"$(ask_file ask2)"
stop_gate ask2 SendMessage "$SENDJSON"
assert_allow "stopped, ask marker: the named tool passes"
assert_marker "stopped: the ask pass leaves the done marker alone" ask2 "$E14"
stop_gate ask2 SendMessage "$SENDJSON"
assert_stop_blocked "stopped: the second SendMessage is blocked again" "SendMessage"
arm_old ask3
printf 'SendMessage\n' >"$TMPDIR_PROBE/planted"
ln -s "$TMPDIR_PROBE/planted" "$(ask_file ask3)"
run_gate ask3 SendMessage "$SENDJSON"
assert_blocked "a symlinked ask marker grants nothing" "SendMessage"
# A failing rm, first on PATH: a marker that cannot be removed must not pass.
arm_old ask4
printf 'SendMessage\n' >"$(ask_file ask4)"
mkdir "$TMPDIR_PROBE/rmbin"
printf '#!/bin/sh\nexit 1\n' >"$TMPDIR_PROBE/rmbin/rm"
chmod +x "$TMPDIR_PROBE/rmbin/rm"
PATH="$TMPDIR_PROBE/rmbin:$PATH" run_gate ask4 SendMessage "$SENDJSON"
assert_blocked "an ask marker that cannot be removed grants nothing" "SendMessage"
case "$ERR" in
    *"Keep the handoff short so the first write fits; if another guard still refuses it for size, shorten it further or write a second file"*) echo "ok: the armed text names the size way-out" ;;
    *) echo "FAIL: the armed text lacks the size way-out: $ERR"; fail=1 ;;
esac

# ---- Case 17: task-list tools, chained readers, and size hint (TASK-650) -----
# (1) TaskCreate, TaskUpdate, TaskList, TaskGet pass while armed or stopped
#     (and during self-arm) without creating or modifying the done marker.
arm_old tlarm
for tool in TaskCreate TaskUpdate TaskList TaskGet; do
    for S in 0 1; do
        SYG_CONTEXT_BLOCK_STOP=$S run_gate tlarm "$tool" '{"taskId": "1"}'
        assert_allow "STOP=$S, armed: $tool passes"
        assert_no_done "STOP=$S, armed: $tool" tlarm
    done
done
pending_state tlstop ""
for tool in TaskCreate TaskUpdate TaskList TaskGet; do
    stop_gate tlstop "$tool" '{"taskId": "1"}'
    assert_allow "stopped: $tool passes"
    assert_marker "stopped: $tool leaves done marker untouched" tlstop "$E14"
done
T17=$({ user_row; asst 1 259000 1000; } | mk_transcript tlself)
for tool in TaskCreate TaskUpdate TaskList TaskGet; do
    suf="tlself-$tool"
    RG_TRANSCRIPT="$T17" run_gate "$suf" "$tool" '{"subject": "s"}'
    assert_allow "self-arm on $tool: passes"
    assert_armed_marker "self-arm on $tool" "$suf" 260001
    assert_no_done "self-arm on $tool" "$suf"
done

# (2) Chained allowed readers joined by ; or && pass safely (armed and stopped);
#     non-readers and unsafe shapes stay blocked.
for cmd in "date '+%Y-%m-%d'; date -u '+%H:%M'" \
    'date; date' \
    'cat /tmp/a && head -1' \
    'cat /tmp/a; head -1' \
    "date '+%H:%M' && git status && pwd" \
    "date '+%H;%M'" \
    "grep 'a;b' /tmp/x" \
    'cat /tmp/a; git log -1 && ls -la'; do
    run_gate tlarm Bash "$(bash_json "$cmd")"
    assert_allow "armed: chained reader passes: $cmd"
    stop_gate tlstop Bash "$(bash_json "$cmd")"
    assert_allow "stopped: chained reader passes: $cmd"
done
for cmd in 'date; rm -rf /tmp/x' \
    'date && rm -rf /tmp/x' \
    'rm -rf /tmp/x; date' \
    'date & date' \
    'date &' \
    'date &&& date' \
    'date ;; date' \
    'date ;& date' \
    '; date' \
    'date ;' \
    '&& date' \
    'date &&' \
    'date || date' \
    'date; cat /tmp/a | head -1' \
    'date; cat /tmp/a > /tmp/y' \
    'date; cat $(which cat)' \
    'date; cat `which cat`' \
    $'date; cat /tmp/a\ndate' \
    $'date; cat /tmp/a\rdate' \
    "date; 'unclosed" \
    'date; date\' \
    'find . -name "a; date " -exec rm {} +' \
    'git diff "a; date " --output=/tmp/x' \
    'rg "a; date " --pre=sh pat' \
    $'git diff $\x27a\\\x27; date \x27 --output=/tmp/x \x27HEAD\x27' \
    'git diff $"a; date " --output=/tmp/x' \
    'date &&; date' \
    'git branch -D x; date' \
    'git stash drop && date' \
    'git diff a\; date --output=/tmp/x' \
    "find . '-exec' rm {} +" \
    "git diff '--output=/tmp/x'" \
    "rg '--pre=sh' pat" \
    'git stash list --output=/tmp/x' \
    'claude-role --stamp && date'; do
    run_gate tlarm Bash "$(bash_json "$cmd")"
    assert_blocked "armed: unsafe/non-reader chain blocked: $(printf '%q' "$cmd")" "Bash"
    stop_gate tlstop Bash "$(bash_json "$cmd")"
    assert_stop_blocked "stopped: unsafe/non-reader chain blocked: $(printf '%q' "$cmd")" "Bash"
done
LONG_PAD=$(printf '%8200s' '')
LONG_CHAIN="date; date ${LONG_PAD// /a}"
run_gate tlarm Bash "$(bash_json "$LONG_CHAIN")"
assert_blocked "armed: chained reader over 8192-char cap blocked" "Bash"
stop_gate tlstop Bash "$(bash_json "$LONG_CHAIN")"
assert_stop_blocked "stopped: chained reader over 8192-char cap blocked" "Bash"

# (3) Up-front short-handoff wording and SYG_CONTEXT_BLOCK_SIZE_HINT.
arm_old hint1
run_gate hint1 Bash "$RMJSON"
assert_blocked "armed text (hint unset) leads with short-handoff wording before paths" "Bash"
case "$ERR" in
    *"Keep the handoff short so the first write fits;"*"Handoff file paths:"*) echo "ok: short-handoff wording precedes handoff file paths" ;;
    *) echo "FAIL: short-handoff ordering wrong: $ERR"; fail=1 ;;
esac
SYG_CONTEXT_BLOCK_SIZE_HINT='under 10000 characters' run_gate hint1 Bash "$RMJSON"
assert_blocked "armed text includes SYG_CONTEXT_BLOCK_SIZE_HINT" "Bash"
case "$ERR" in
    *"Keep the handoff short (under 10000 characters) so the first write fits;"*) echo "ok: size hint rendered in parentheses" ;;
    *) echo "FAIL: size hint missing or wrong: $ERR"; fail=1 ;;
esac
SYG_CONTEXT_BLOCK_SIZE_HINT='  under 8 KB  ' run_gate hint1 Bash "$RMJSON"
case "$ERR" in
    *"Keep the handoff short (under 8 KB) so the first write fits;"*) echo "ok: size hint trimmed" ;;
    *) echo "FAIL: trimmed size hint wrong: $ERR"; fail=1 ;;
esac
SYG_CONTEXT_BLOCK_SIZE_HINT='   ' run_gate hint1 Bash "$RMJSON"
case "$ERR" in
    *"Keep the handoff short so the first write fits;"*) echo "ok: whitespace-only size hint ignored" ;;
    *) echo "FAIL: whitespace-only size hint leaked: $ERR"; fail=1 ;;
esac
SYG_CONTEXT_BLOCK_SIZE_HINT=$'under 10000\nrm -rf /' run_gate hint1 Bash "$RMJSON"
case "$ERR" in
    *"Keep the handoff short so the first write fits;"*) echo "ok: multi-line size hint ignored" ;;
    *) echo "FAIL: multi-line size hint leaked: $ERR"; fail=1 ;;
esac
SYG_CONTEXT_BLOCK_SIZE_HINT=$'under 10000\rrm -rf /' run_gate hint1 Bash "$RMJSON"
case "$ERR" in
    *"Keep the handoff short so the first write fits;"*) echo "ok: CR size hint ignored" ;;
    *) echo "FAIL: CR size hint leaked: $ERR"; fail=1 ;;
esac

# The Case-1 fixture is armed now (reused); leave the trap to clean up.
exit $fail
