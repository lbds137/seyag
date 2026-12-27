#!/usr/bin/env bash
# Probe for clock-stamp-bash-guard.sh (PreToolUse Bash) and the Edit hook's opt-in near-future knob.
# Every row runs under env -i with TZ, SYG_CLOCK_STAMP_NOW and an invented HOME, so the real
# config and clock are never read. The hooks sit next to this file; a copy of this probe beside a
# hooks tree whose near-future check is stubbed out exercises the purpose canary.

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1

DIR="$(cd "$(dirname "$0")" && pwd)"
HOOK="$DIR/clock-stamp-bash-guard.sh"
EDIT_HOOK="$DIR/clock-stamp-guard.sh"
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT

BANNER_READ='Read the time with `date`, or use a tool that stamps it.'

# Fixed instants (epoch seconds, UTC wall time in the labels).
T_1035=1795170900   # 10:35:00
T_1110=1795173000   # 11:10:00
T_1400=1795183200   # 14:00:00
T_1433=1795185180   # 14:33:00
T_1439=1795185540   # 14:39:00
T_2320=1795216800   # 23:20:00

pass=0
fail=0
OUT=""
RC=0

ok() { pass=$((pass + 1)); }
bad() {
  fail=$((fail + 1))
  echo "FAIL [$1]: $2" >&2
}

# run_hook HOOK NOW CMDS PAYLOAD [VAR=VALUE ...]: sets OUT and RC.
run_hook() {
  local hook=$1 now=$2 cmds=$3 payload=$4
  shift 4
  OUT=$(printf '%s' "$payload" | env -i PATH="$PATH" HOME="$TMP/home" TZ=UTC \
    SYG_CLOCK_STAMP_NOW="$now" SYG_CLOCK_STAMP_COMMANDS_FILE="$cmds" \
    SYG_CLOCK_STAMP_PATHS_FILE="$TMP/cfg/paths.txt" "$@" bash "$hook" 2>&1)
  RC=$?
}

# block_has LABEL PHRASE NOW CMDS PAYLOAD [VAR=VALUE ...]: expects exit 2 with PHRASE in the message.
block_has() {
  local label=$1 phrase=$2
  shift 2
  run_hook "$HOOK" "$@"
  if [ "$RC" = 2 ] && grep -qF -- "$BANNER_READ" <<<"$OUT" \
    && grep -qF -- "$phrase" <<<"$OUT"; then
    ok
    echo "ok: $label"
  else
    bad "$label" "expected block (exit 2) with '$phrase', got rc=$RC out=$OUT"
  fi
}

# pass_case LABEL NOW CMDS PAYLOAD [VAR=VALUE ...]: expects exit 0 and no output.
pass_case() {
  local label=$1
  shift
  run_hook "$HOOK" "$@"
  if [ "$RC" = 0 ] && [ -z "$OUT" ]; then
    ok
    echo "pass: $label"
  else
    bad "$label" "expected pass (exit 0, silent), got rc=$RC out=$OUT"
  fi
}

# edit_block / edit_pass: the Edit hook (clock-stamp-guard.sh) with the paths file as its config.
edit_block() {
  local label=$1 phrase=$2 now=$3 payload=$4
  shift 4
  run_hook "$EDIT_HOOK" "$now" "$TMP/cfg/none.txt" "$payload" "$@"
  if [ "$RC" = 2 ] && grep -qF -- "$phrase" <<<"$OUT"; then
    ok
    echo "ok: $label"
  else
    bad "$label" "expected block with '$phrase', got rc=$RC out=$OUT"
  fi
}
edit_pass() {
  local label=$1 now=$2 payload=$3
  shift 3
  run_hook "$EDIT_HOOK" "$now" "$TMP/cfg/none.txt" "$payload" "$@"
  if [ "$RC" = 0 ] && [ -z "$OUT" ]; then
    ok
    echo "pass: $label"
  else
    bad "$label" "expected pass (exit 0, silent), got rc=$RC out=$OUT"
  fi
}

jq_bash() { # CMD [CWD]
  jq -cn --arg k "$1" --arg c "${2:-$TMP}" '{tool_name: "Bash", cwd: $c, tool_input: {command: $k}}'
}
jq_edit() { # FILE OLD NEW
  jq -cn --arg f "$1" --arg o "$2" --arg n "$3" --arg c "$TMP" \
    '{tool_name: "Edit", cwd: $c, tool_input: {file_path: $f, old_string: $o, new_string: $n, replace_all: false}}'
}

jq_write() { # FILE CONTENT
  jq -cn --arg f "$1" --arg n "$2" --arg c "$TMP" \
    '{tool_name: "Write", cwd: $c, tool_input: {file_path: $f, content: $n}}'
}
jq_multi() { # FILE OLD1 NEW1 OLD2 NEW2
  jq -cn --arg f "$1" --arg o1 "$2" --arg n1 "$3" --arg o2 "$4" --arg n2 "$5" --arg c "$TMP" \
    '{tool_name: "MultiEdit", cwd: $c, tool_input: {file_path: $f, edits: [{old_string: $o1, new_string: $n1}, {old_string: $o2, new_string: $n2}]}}'
}

# --- Fixtures ---------------------------------------------------------------
mkdir -p "$TMP/home" "$TMP/cfg" "$TMP/notes" "$TMP/other"
CMDS="$TMP/cfg/commands.txt"
printf '%s\n' '# commands whose text is judged' '' '[invalid(' '^(pnpm -s )?tasker (edit|create)\b' '^printf\b' > "$CMDS"
CMDS_REDIR="$TMP/cfg/commands-redirect.txt"
printf '%s\n' '# only the redirect selector' 'redirect-paths' > "$CMDS_REDIR"
CMDS_EMPTY="$TMP/cfg/commands-empty.txt"
printf '%s\n' '# nothing here' '' '   # indented comment' > "$CMDS_EMPTY"
CMDS_MISSING="$TMP/cfg/absent.txt"
printf '%s\n' "$TMP/notes/*.md" > "$TMP/cfg/paths.txt"
: > "$TMP/cfg/none.txt"
EDIT_FILE="$TMP/notes/log.md"
printf '%s\n' '# Log' '' '- old line' > "$EDIT_FILE"
EDIT_PATHS_ENV="SYG_CLOCK_STAMP_PATHS_FILE=$TMP/cfg/paths.txt"

# --- 1. Must pass (AC1) -----------------------------------------------------
pass_case "must-pass: stamp behind now" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "11-20 10:30 done"')"
pass_case "must-pass: stamp at now" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "11-20 10:35 done"')"
pass_case "must-pass: due 11-22 06:30 read on 11-20" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "due 11-22 06:30"')"
pass_case "must-pass: resets Sun 11-22 01:00" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "resets Sun 11-22 01:00"')"
pass_case "must-pass: same-day 18:00 read at 14:00 (4 h > 10800 s)" \
  "$T_1400" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "plan 11-20 18:00"')"
pass_case "must-pass: stamp in an inline code span" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "see `11-20 10:40` here"')"
# A backtick span is a command in the shell, so a time in it is an argument (the date a command is given), not a
# stamp being written. A literal code span in single quotes is markdown quoted as an example. $(...) has no
# markdown reading and stays judged as text.
pass_case "must-pass: a single-quoted note with a markdown code span" \
  "$T_1035" "$CMDS" "$(jq_bash "tasker edit 5 --notes 'see \`11-20 10:40\` here'")"
pass_case "must-pass: an unquoted backtick date substitution as an argument" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --when `date -d "11-20 10:40" +%s`')"
block_has "must-block: the same date in a \$(...) substitution is judged (future: today)" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --when $(date -d "11-20 10:40" +%s)')"
block_has "must-block: a stamp in a quoted substitution behind a \${x:-a #b}" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash 'echo ${x:-a #b}; echo "$(tasker edit 5 --notes 11-20T10:40)"')"
block_has "must-block: a stamp beside a \${x:-a #b} in one substitution" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash 'echo "$(echo ${x:-a #b}; tasker edit 5 --notes 11-20T10:40)"')"
pass_case "must-pass: command no regex matches" \
  "$T_1035" "$CMDS" "$(jq_bash 'echo "11-20 10:40 later"')"
pass_case "must-pass: commands file missing" \
  "$T_1035" "$CMDS_MISSING" "$(jq_bash 'tasker edit 5 --notes "11-20 10:40"')"
pass_case "must-pass: commands file empty (comments only)" \
  "$T_1035" "$CMDS_EMPTY" "$(jq_bash 'tasker edit 5 --notes "11-20 10:40"')"
pass_case "AC2: a bare 23:25 at 23:20 stays unjudged" \
  "$T_2320" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "23:25: next step"')"
pass_case "heredoc body of an unmatched command is not split into commands" \
  "$T_1035" "$CMDS" "$(jq_bash $'cat <<EOF\ntasker edit 1\n11-20 10:40 later\nEOF')"
pass_case "a non-Bash tool is ignored" \
  "$T_1035" "$CMDS" "$(jq -cn --arg c "$TMP" '{tool_name:"Read",cwd:$c,tool_input:{file_path:"/x",command:"tasker edit 5 11-20 10:40"}}')"
pass_case "unparsable payload fails open" \
  "$T_1035" "$CMDS" 'not json'

# --- 2. Must block (AC1) ----------------------------------------------------
block_has "must-block: line-leading 11-20 11:13 at 11:10" "future: today, 180 s ahead of now" \
  "$T_1110" "$CMDS" "$(jq_bash $'tasker edit 5 --notes "\n11-20 11:13 x"')"
block_has "must-block: mid-line ~11-20 10:40 at 10:35" "future: today, 300 s ahead of now" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "meet ~11-20 10:40"')"
block_has "must-block: mid-line 11-20 ~10:40 (approximation marker after the date) at 10:35" "future: today, 300 s ahead of now" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "meet 11-20 ~10:40"')"
block_has "must-block: mid-line 11-20 ca. 10:40 at 10:35" "future: today, 300 s ahead of now" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "meet 11-20 ca. 10:40"')"
block_has "must-block: mid-line 11-20 14:40 at 14:33" "future: today, 420 s ahead of now" \
  "$T_1433" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "back at 11-20 14:40"')"
block_has "must-block: 11-20 14:45 at 14:39" "future: today, 360 s ahead of now" \
  "$T_1439" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "11-20 14:45 x"')"
block_has "must-block: x-placeholder stamp in a matched command" "placeholder" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "at 11-20 23:3x"')"
block_has "must-block: banner names the Bash hook and the hint rides along" "clock-stamp-bash-guard: BLOCKED" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "11-20 10:40"')" "SYG_CLOCK_STAMP_HINT=use the stamper"
block_has "must-block: SYG_CLOCK_STAMP_HINT is appended" "use the stamper" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "11-20 10:40"')" "SYG_CLOCK_STAMP_HINT=use the stamper"
block_has "must-block: stamp inside the heredoc body of a matched command" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash $'tasker edit 5 --notes-file - <<\'EOF\'\nplan 11-20 10:40\nEOF')"
block_has "must-block: second command of an a && b chain matches" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash 'cd /somewhere && tasker edit 5 --notes "11-20 10:40"')"
block_has "must-block: second command after a semicolon matches" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash 'echo hi; printf "%s\n" "11-20 10:40"')"
block_has "must-block: second command after a pipe matches" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash 'echo "11-20 10:40" | printf x')"
pass_case "a separator inside quotes does not start a new simple command" \
  "$T_1035" "$CMDS" "$(jq_bash 'echo "a; printf b" "11-20 10:40"')"
block_has "an unterminated quote judges the whole text" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash 'echo "oops printf x 11-20 10:40')"

# --- 3. redirect-paths selector --------------------------------------------
block_has "redirect-paths: >> to a listed path blocks" "future: today" \
  "$T_1035" "$CMDS_REDIR" "$(jq_bash "echo \"- 11-20 10:40 x\" >> $TMP/notes/log.md")"
pass_case "redirect-paths: the same stamp to an unlisted path passes" \
  "$T_1035" "$CMDS_REDIR" "$(jq_bash "echo \"- 11-20 10:40 x\" >> $TMP/other/log.md")"
block_has "redirect-paths: > glued to the target, relative path against cwd" "future: today" \
  "$T_1035" "$CMDS_REDIR" "$(jq_bash 'echo "11-20 10:40" >notes/log.md' "$TMP")"
block_has "redirect-paths: tee -a to a listed path blocks" "future: today" \
  "$T_1035" "$CMDS_REDIR" "$(jq_bash "echo \"11-20 10:40\" | tee -a $TMP/notes/log.md")"
block_has "redirect-paths: sed -i on a listed path blocks" "future: today" \
  "$T_1035" "$CMDS_REDIR" "$(jq_bash "sed -i 's/x/11-20 10:40/' $TMP/notes/log.md")"
pass_case "redirect-paths: sed without -i is not a write" \
  "$T_1035" "$CMDS_REDIR" "$(jq_bash "sed 's/x/11-20 10:40/' $TMP/notes/log.md")"
pass_case "without the redirect-paths line a listed path does not judge the call" \
  "$T_1035" "$CMDS" "$(jq_bash "echo \"- 11-20 10:40 x\" >> $TMP/notes/log.md")"

# With SYG_CLOCK_STAMP_PATHS_FILE unset the paths file is read from its default place under HOME.
mkdir -p "$TMP/home/.config/seyag"
printf '%s\n' "$TMP/notes/*.md" > "$TMP/home/.config/seyag/clock-stamp-paths"
OUT=$(printf '%s' "$(jq_bash "echo \"- 11-20 10:40 x\" >> $TMP/notes/log.md")" | env -i PATH="$PATH" HOME="$TMP/home" TZ=UTC \
  SYG_CLOCK_STAMP_NOW="$T_1035" SYG_CLOCK_STAMP_COMMANDS_FILE="$CMDS_REDIR" bash "$HOOK" 2>&1)
RC=$?
if [ "$RC" = 2 ] && grep -qF -- "$BANNER_READ" <<<"$OUT" && grep -qF -- "future: today" <<<"$OUT"; then
  ok
  echo "ok: redirect-paths: unset paths variable reads the default paths file"
else
  bad "redirect-paths: unset paths variable reads the default paths file" "rc=$RC out=$OUT"
fi

# --- 4. SYG_CLOCK_STAMP_NEAR_SECS (Bash hook) -------------------------------
block_has "NEAR_SECS=300: a stamp exactly 300 s ahead blocks" "future: today, 300 s ahead of now" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "11-20 10:40"')" "SYG_CLOCK_STAMP_NEAR_SECS=300"
pass_case "NEAR_SECS=300: a stamp 20 min ahead passes" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "11-20 10:55"')" "SYG_CLOCK_STAMP_NEAR_SECS=300"
block_has "default window: the same 20 min ahead blocks" "future: today, 1200 s ahead of now" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "11-20 10:55"')"
pass_case "grace: a stamp 60 s ahead passes" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "11-20 10:36"')"
block_has "an invalid NEAR_SECS falls back to the default" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash 'tasker edit 5 --notes "11-20 10:55"')" "SYG_CLOCK_STAMP_NEAR_SECS=soon"

# --- 4b. Command splitting (shell_quotes.py) ---------------------------------
CMDS_UNANCH="$TMP/cfg/commands-unanchored.txt"
printf '%s\n' '\btasker\b' > "$CMDS_UNANCH"
pass_case "a # comment with an apostrophe does not make the whole text judged" \
  "$T_1035" "$CMDS" "$(jq_bash $'# it\'s a note\necho "11-20 10:40"')"
block_has "a |& pipe: the second command matches" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash 'echo hi |& tasker edit 5 --notes "11-20 10:40"')"
block_has "a background &: the next command matches" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash 'sleep 1 & tasker edit 5 --notes "11-20 10:40"')"
block_has "an unanchored regex selects a command inside a command substitution" "future: today" \
  "$T_1035" "$CMDS_UNANCH" "$(jq_bash 'x=$(tasker edit 5 --notes "11-20 10:40")')"
block_has "an unanchored regex selects a command inside backticks" "future: today" \
  "$T_1035" "$CMDS_UNANCH" "$(jq_bash 'echo "11-20 10:40" `tasker edit 5`')"
block_has "an arithmetic \$((1<<2)) is not a heredoc: the next command matches" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash 'echo $((1<<2)); tasker edit 5 --notes "11-20 10:40"')"
block_has "a heredoc opener followed by ; : the second command matches" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash $'cat <<EOF; tasker edit 5 --notes "11-20 10:40"\nbody\nEOF')"
pass_case "an apostrophe in an unmatched command's heredoc body does not judge the call" \
  "$T_1035" "$CMDS" "$(jq_bash $'cat >> notes.md <<\'EOF\'\nI don\'t know; 11-20 10:40\nEOF')"
pass_case "an apostrophe in a git commit -m \$(cat <<EOF) body does not judge the call" \
  "$T_1035" "$CMDS" "$(jq_bash $'git commit -m "$(cat <<\'EOF\'\nit\'s done 11-20 10:40\nEOF\n)"')"
block_has "a matched command's heredoc body with an apostrophe still blocks" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash $'tasker edit 5 <<\'EOF\'\nI don\'t know; 11-20 10:40\nEOF')"
pass_case "a trailing comment with an apostrophe does not judge the call" \
  "$T_1035" "$CMDS" "$(jq_bash $'echo ok  # it\'s fine 11-20 10:40')"
block_has "an unterminated quote after a comment still judges the whole text" "future: today" \
  "$T_1035" "$CMDS" "$(jq_bash $'echo ok # it\'s\necho "oops printf x 11-20 10:40')"
pass_case "an unanchored regex does not select a call from an unrelated heredoc body" \
  "$T_1035" "$CMDS_UNANCH" "$(jq_bash $'cat <<EOF\nrun tasker edit here\n11-20 10:40 later\nEOF')"

# --- 5. Edit branch knob ----------------------------------------------------
MIDLINE=$'- old line\n- note: see 11-20 10:40 later'
edit_pass "Edit: NEAR_SECS unset leaves a mid-line stamp unjudged (unchanged)" \
  "$T_1035" "$(jq_edit "$EDIT_FILE" '- old line' "$MIDLINE")" "$EDIT_PATHS_ENV"
edit_block "Edit: NEAR_SECS set judges the mid-line stamp" "future: today, 300 s ahead of now" \
  "$T_1035" "$(jq_edit "$EDIT_FILE" '- old line' "$MIDLINE")" "$EDIT_PATHS_ENV" "SYG_CLOCK_STAMP_NEAR_SECS=10800"
edit_pass "Edit: NEAR_SECS=300 and a stamp 20 min ahead passes" \
  "$T_1035" "$(jq_edit "$EDIT_FILE" '- old line' $'- old line\n- note: see 11-20 10:55 later')" "$EDIT_PATHS_ENV" "SYG_CLOCK_STAMP_NEAR_SECS=300"
edit_pass "Edit: NEAR_SECS of 60 or less is off" \
  "$T_1035" "$(jq_edit "$EDIT_FILE" '- old line' "$MIDLINE")" "$EDIT_PATHS_ENV" "SYG_CLOCK_STAMP_NEAR_SECS=60"
edit_block "Edit: NEAR_SECS set, a line-leading future stamp still blocks as before" "future: 300 s ahead of now" \
  "$T_1035" "$(jq_edit "$EDIT_FILE" '- old line' $'- old line\n11-20 10:40 later')" "$EDIT_PATHS_ENV" "SYG_CLOCK_STAMP_NEAR_SECS=10800"
edit_pass "Edit: NEAR_SECS set, a line-leading approximated stamp stays unjudged by the any-distance rule" \
  "$T_1035" "$(jq_edit "$EDIT_FILE" '- old line' $'- old line\n- 11-20 ~18:00 x')" "$EDIT_PATHS_ENV" "SYG_CLOCK_STAMP_NEAR_SECS=10800"
edit_block "Edit: NEAR_SECS set, a line-leading approximated stamp is near-future-today judged" "future: today, 300 s ahead of now" \
  "$T_1035" "$(jq_edit "$EDIT_FILE" '- old line' $'- old line\n- 11-20 ~10:40 x')" "$EDIT_PATHS_ENV" "SYG_CLOCK_STAMP_NEAR_SECS=10800"
edit_pass "Edit: NEAR_SECS unset, a line-leading approximated stamp is not a stamp (unchanged)" \
  "$T_1035" "$(jq_edit "$EDIT_FILE" '- old line' $'- old line\n- 11-20 ~10:40 x')" "$EDIT_PATHS_ENV"
edit_block "Write: NEAR_SECS set judges a mid-line stamp" "future: today, 300 s ahead of now" \
  "$T_1035" "$(jq_write "$EDIT_FILE" $'# Log\n\n- old line\n- note: see 11-20 10:40 later')" "$EDIT_PATHS_ENV" "SYG_CLOCK_STAMP_NEAR_SECS=10800"
edit_pass "Write: NEAR_SECS=300 and a stamp 20 min ahead passes" \
  "$T_1035" "$(jq_write "$EDIT_FILE" $'# Log\n\n- old line\n- note: see 11-20 10:55 later')" "$EDIT_PATHS_ENV" "SYG_CLOCK_STAMP_NEAR_SECS=300"
edit_pass "Write: NEAR_SECS unset leaves a mid-line stamp unjudged" \
  "$T_1035" "$(jq_write "$EDIT_FILE" $'# Log\n\n- old line\n- note: see 11-20 10:40 later')" "$EDIT_PATHS_ENV"
edit_block "MultiEdit: NEAR_SECS set judges a mid-line stamp" "future: today, 300 s ahead of now" \
  "$T_1035" "$(jq_multi "$EDIT_FILE" '- old line' $'- old line\n- note: see 11-20 10:40 later' '# Log' '# Log')" "$EDIT_PATHS_ENV" "SYG_CLOCK_STAMP_NEAR_SECS=10800"
edit_pass "MultiEdit: NEAR_SECS=300 and a stamp 20 min ahead passes" \
  "$T_1035" "$(jq_multi "$EDIT_FILE" '- old line' $'- old line\n- note: see 11-20 10:55 later' '# Log' '# Log')" "$EDIT_PATHS_ENV" "SYG_CLOCK_STAMP_NEAR_SECS=300"
edit_pass "MultiEdit: NEAR_SECS unset leaves a mid-line stamp unjudged" \
  "$T_1035" "$(jq_multi "$EDIT_FILE" '- old line' $'- old line\n- note: see 11-20 10:40 later' '# Log' '# Log')" "$EDIT_PATHS_ENV"
# A stamp moved between mid-line and line-leading in one Edit changes kind, so it counts as added.
MOVE_FILE="$TMP/notes/move.md"
printf '%s\n' '# Log' '- note: see 11-20 10:40 later' '- 11-20 10:41 first' > "$MOVE_FILE"
edit_block "Edit: NEAR_SECS set, a stamp moved from mid-line to line-leading is judged by the leading rule" "future: 300 s ahead of now" \
  "$T_1035" "$(jq_edit "$MOVE_FILE" '- note: see 11-20 10:40 later' '- 11-20 10:40 later')" "$EDIT_PATHS_ENV" "SYG_CLOCK_STAMP_NEAR_SECS=10800"
edit_block "Edit: NEAR_SECS set, a stamp moved from line-leading to mid-line is judged by near-future-today" "future: today, 360 s ahead of now" \
  "$T_1035" "$(jq_edit "$MOVE_FILE" '- 11-20 10:41 first' '- a note 11-20 10:41')" "$EDIT_PATHS_ENV" "SYG_CLOCK_STAMP_NEAR_SECS=10800"
# The library run directly without --edit-near (claude-role's invocation) never reads the knob.
OUT=$(printf '%s' "$(jq_edit "$EDIT_FILE" '- old line' "$MIDLINE")" | env -i PATH="$PATH" HOME="$TMP/home" TZ=UTC \
  SYG_CLOCK_STAMP_NOW="$T_1035" SYG_CLOCK_STAMP_PATHS_FILE="$TMP/cfg/paths.txt" SYG_CLOCK_STAMP_NEAR_SECS=10800 \
  python3 "$DIR/lib/clock_stamp.py" 2>&1)
RC=$?
if [ "$RC" = 0 ] && [ -z "$OUT" ]; then ok; echo "pass: lib without --edit-near ignores the knob"; else bad "lib without --edit-near" "rc=$RC out=$OUT"; fi

# --- 6. Early exits drain a large payload -----------------------------------
BIG="$TMP/big.json"
head -c 300000 /dev/zero | tr '\0' 'a' > "$TMP/big.txt"
jq -cn --rawfile k "$TMP/big.txt" --arg c "$TMP" '{tool_name:"Bash",cwd:$c,tool_input:{command:$k}}' > "$BIG"
for cfg in "$CMDS_MISSING" "$CMDS_EMPTY"; do
  env -i PATH="$PATH" HOME="$TMP/home" SYG_CLOCK_STAMP_COMMANDS_FILE="$cfg" bash -c 'cat "$1" | bash "$2"; echo "$? ${PIPESTATUS[0]}" > "$3"' _ "$BIG" "$HOOK" "$TMP/drain.rc"
  if [ "$(cat "$TMP/drain.rc")" = "0 0" ]; then ok; echo "pass: large payload drained ($(basename "$cfg"))"; else bad "drain ($(basename "$cfg"))" "$(cat "$TMP/drain.rc") (141 is SIGPIPE)"; fi
done

[ "$fail" -eq 0 ] || { echo "FAIL: clock-stamp-bash-guard ($fail failed, $pass passed)"; exit 1; }
echo "PASS: clock-stamp-bash-guard ($pass cases)"
