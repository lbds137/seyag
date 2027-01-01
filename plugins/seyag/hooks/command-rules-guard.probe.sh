#!/bin/bash
# Fixture check for command-rules-guard.sh and its check module, run after ANY
# edit to either. Builds a rules file under a temp dir and asserts exit codes,
# the channel each verdict uses, and the text. Fixtures are git and plain shell
# words only.
#
# Usage: hooks/command-rules-guard.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1
export SYG_CONFIG=0

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/command-rules-guard.sh"
RUN="$SCRIPT_DIR/run.sh"

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT
cd "$TMP" || exit 1

# Hermetic: the machine's own rules file and config must not leak in. Every
# call unsets the knob and the XDG home; a row that needs one passes it back.
export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/xdg" XDG_STATE_HOME="$TMP/state"
mkdir -p "$HOME" "$XDG_CONFIG_HOME"
RULES="$TMP/rules"

fail=0
count=0
LAST_RC=0
LAST_OUT=""
LAST_ERR=""
LAST_TEXT=""

pass() { count=$((count + 1)); echo "ok   $1"; }
fail_row() { count=$((count + 1)); fail=1; echo "FAIL $1"; }

# jq_ok FILTER DOC: true when DOC satisfies the jq FILTER.
jq_ok() { jq -e "$1" >/dev/null 2>&1 <<<"$2"; }

# bash_payload CMD: a PreToolUse Bash payload with invented ids only.
bash_payload() {
  jq -nc --arg c "$1" --arg d "$TMP" \
    '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d, session_id: "command-rules-probe"}'
}

# run_raw PAYLOAD [ENV=val ...]: the wrapper on PAYLOAD; sets LAST_RC/OUT/ERR.
run_raw() {
  local payload="$1"
  shift
  LAST_OUT=$(printf '%s' "$payload" | env -u SYG_COMMAND_RULES_FILE -u XDG_CONFIG_HOME \
    -u SYG_ASK_QUIET_WINDOW -u SYG_ASK_QUIET_NOW -u SYG_ASK_QUIET_OWNER_ACTIVE_MIN \
    "$@" bash "$HOOK" 2>"$TMP/hook.err")
  LAST_RC=$?
  LAST_ERR=$(cat "$TMP/hook.err")
}

# runsh_case EXPECT LABEL CMD [ENV=val ...]: the same command through run.sh
# --event PreToolUse --only command-rules-guard, the default-path route.
runsh_case() {
  local expected="$1" label="$2" cmd="$3"
  shift 3
  LAST_OUT=$(bash_payload "$cmd" | env -u SYG_COMMAND_RULES_FILE -u XDG_CONFIG_HOME \
    -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE CLAUDE_PROJECT_DIR="$TMP" "$@" bash "$RUN" --event PreToolUse --only command-rules-guard \
    2>"$TMP/hook.err")
  LAST_RC=$?
  LAST_ERR=$(cat "$TMP/hook.err")
  expect_verdict "$expected" "$label"
}

# set_rules TEXT: write the rules file (TEXT is printf %b, so \n is a newline).
set_rules() { printf '%b' "$1" >"$RULES"; }

# rules_case EXPECT LABEL CMD: judge CMD against the rules file.
rules_case() {
  local expected="$1" label="$2" cmd="$3"
  run_raw "$(bash_payload "$cmd")" SYG_COMMAND_RULES_FILE="$RULES"
  expect_verdict "$expected" "$label"
}

# expect_verdict EXPECT LABEL: judge the LAST_* run. EXPECT is ask, deny,
# allow or notice (a context-only config notice). Sets LAST_TEXT.
expect_verdict() {
  local expected="$1" label="$2"
  case "$expected" in
    ask)
      LAST_TEXT=$(jq -r '.hookSpecificOutput.permissionDecisionReason // ""' <<<"$LAST_OUT" 2>/dev/null)
      if [ "$LAST_RC" = 0 ] && [ -z "$LAST_ERR" ] \
        && jq_ok '.hookSpecificOutput.permissionDecision == "ask"' "$LAST_OUT"; then
        pass "$label"
      else
        fail_row "$label [rc=$LAST_RC out='$LAST_OUT' err='$LAST_ERR']"
      fi
      ;;
    deny)
      LAST_TEXT=$LAST_ERR
      if [ "$LAST_RC" = 2 ] && [ -z "$LAST_OUT" ] \
        && [[ "$LAST_ERR" == "COMMAND-RULES GUARD — blocked: "* ]]; then
        pass "$label"
      else
        fail_row "$label [rc=$LAST_RC out='$LAST_OUT' err='$LAST_ERR']"
      fi
      ;;
    allow)
      LAST_TEXT=""
      if [ "$LAST_RC" = 0 ] && [ -z "$LAST_OUT" ] && [ -z "$LAST_ERR" ]; then
        pass "$label"
      else
        fail_row "$label [rc=$LAST_RC out='$LAST_OUT' err='$LAST_ERR']"
      fi
      ;;
    notice)
      LAST_TEXT=$(jq -r '.hookSpecificOutput.additionalContext // ""' <<<"$LAST_OUT" 2>/dev/null)
      if [ "$LAST_RC" = 0 ] && [ -z "$LAST_ERR" ] && [ -n "$LAST_TEXT" ] \
        && jq_ok '.hookSpecificOutput | has("permissionDecision") | not' "$LAST_OUT"; then
        pass "$label"
      else
        fail_row "$label [rc=$LAST_RC out='$LAST_OUT' err='$LAST_ERR']"
      fi
      ;;
  esac
}

# text_has LABEL NEEDLE / text_lacks LABEL NEEDLE: the last verdict's text, fixed string.
text_has() {
  if [[ "$LAST_TEXT" == *"$2"* ]]; then pass "$1"; else fail_row "$1 (no '$2' in: $LAST_TEXT)"; fi
}
text_lacks() {
  if [[ "$LAST_TEXT" != *"$2"* ]]; then pass "$1"; else fail_row "$1 ('$2' echoed in: $LAST_TEXT)"; fi
}

# --- inert: no file, comment-only file, component disabled ---
run_raw "$(bash_payload 'git stash pop')"
expect_verdict allow "inert: no file at the default path"

set_rules '# nothing to judge here\n\n   \n'
rules_case allow "inert: a comment-only rules file" 'git stash pop'

set_rules 'deny git stash pop*\n'
runsh_case deny "run.sh: the same rule denies with the component on" 'git stash pop' \
  SYG_COMMAND_RULES_FILE="$RULES"
runsh_case allow "run.sh: SYG_DISABLE=command-rules turns the component off" 'git stash pop' \
  SYG_COMMAND_RULES_FILE="$RULES" SYG_DISABLE=command-rules

# --- default path: $XDG_CONFIG_HOME/seyag, then $HOME/.config with XDG unset ---
mkdir -p "$XDG_CONFIG_HOME/seyag"
printf 'deny git stash pop*\n' >"$XDG_CONFIG_HOME/seyag/command-rules"
run_raw "$(bash_payload 'git stash pop')" XDG_CONFIG_HOME="$XDG_CONFIG_HOME"
expect_verdict deny "default path: a file under XDG_CONFIG_HOME denies through the wrapper"
runsh_case deny "default path: the XDG file denies through run.sh" 'git stash pop' \
  XDG_CONFIG_HOME="$XDG_CONFIG_HOME"

mkdir -p "$HOME/.config/seyag"
printf 'deny git stash pop*\n' >"$HOME/.config/seyag/command-rules"
run_raw "$(bash_payload 'git stash pop')"
expect_verdict deny "default path: with XDG unset, \$HOME/.config denies through the wrapper"
runsh_case deny "default path: with XDG unset, \$HOME/.config denies through run.sh" 'git stash pop'

# --- ask and deny: exact rc and channel, reason and FILE:LINE shown ---
set_rules '# header\nask git stash pop* # a pop can conflict with work in progress\n'
rules_case ask "ask: exit 0, JSON on stdout, nothing on stderr" 'git stash pop'
text_has "ask: names the rule with FILE:LINE" "$RULES:2"
text_has "ask: shows the reason" "a pop can conflict with work in progress"
text_has "ask: says the owner wrote the rule" "The owner wrote this rule"
text_has "ask: says do not reword the command" "Do not reword the command"
rules_case ask "ask: the words beyond the pattern still judged" 'git stash pop fixture-extra-words'
text_lacks "ask: the command's own extra words are not echoed" "fixture-extra-words"

set_rules '# header\ndeny git push --force* # no forced pushes here\n'
rules_case deny "deny: exit 2, plain text on stderr, nothing on stdout" 'git push --force origin main'
text_has "deny: names the rule with FILE:LINE" "$RULES:2"
text_has "deny: shows the reason" "no forced pushes here"
text_lacks "deny: the command's own words beyond the pattern are not echoed" "origin main"

# --- spellings that must hit git stash pop* (ask) ---
set_rules 'ask git stash pop*\n'
SPELLINGS=(
  'git stash pop'
  'sudo git stash pop'
  "bash -c 'git stash pop'"
  'echo $(git stash pop)'
  'true && git stash pop'
  'git -C /x stash pop'
  '/usr/bin/git stash pop'
  'VAR=1 git stash pop'
  'xargs git stash pop'
  "git stash pop 'un"
)
for cmd in "${SPELLINGS[@]}"; do
  rules_case ask "spelling hits the rule: $cmd" "$cmd"
done

# --- must pass: no hit for these ---
ALLOWED=(
  "git commit -m 'git stash pop'"
  'git stash list'
  '# git stash pop'
  "cat <<'EOF'
git stash pop
EOF"
  'echo git stash pop'
)
for cmd in "${ALLOWED[@]}"; do
  rules_case allow "must pass: $cmd" "$cmd"
done

# --- the raw form: git -c core.hooksPath* ---
set_rules 'ask git -c core.hooksPath*\n'
rules_case ask "raw form: git -c core.hooksPath* hits git -c core.hooksPath=/x commit" \
  'git -c core.hooksPath=/x commit'

# --- git diff *--output*: hits with the option, passes without ---
set_rules 'ask git diff *--output*\n'
rules_case ask "glob: git diff *--output* hits git diff HEAD --output=x" 'git diff HEAD --output=x'
rules_case allow "glob: git diff *--output* passes git diff HEAD" 'git diff HEAD'

# --- a pattern without * hits only the exact command ---
set_rules 'deny git status\n'
rules_case deny "exact: deny git status hits git status" 'git status'
rules_case deny "exact: deny git status hits git status 2>&1" 'git status 2>&1'
rules_case allow "exact: deny git status passes git status --short" 'git status --short'

# --- ? and [ are literal ---
set_rules 'deny echo a?c\ndeny echo [x]\n'
rules_case deny "literal: ? matches only a question mark" 'echo a?c'
rules_case allow "literal: ? does not match abc" 'echo abc'
rules_case deny "literal: [ matches a bracket word" 'echo [x]'
rules_case allow "literal: [x] does not match x" 'echo x'

# --- deny beats an earlier ask: by file order, and within one chain ---
set_rules 'ask git stash pop*\ndeny git stash pop*\n'
rules_case deny "deny wins over an earlier ask (file order)" 'git stash pop'
text_has "deny wins over an earlier ask: the deny's FILE:LINE" "$RULES:2"

set_rules 'ask git stash pop*\ndeny git status\n'
rules_case deny "deny wins over an earlier ask within one chain" 'git stash pop && git status'
text_has "deny wins within one chain: the deny rule is named" "deny git status"

# --- bad lines: named by number, good lines still enforce ---
set_rules 'ask git stash pop*\nbogus git status\ndeny\nASK git log\n'
rules_case ask "bad lines: good lines still enforce beside bad ones" 'git stash pop'
text_has "bad lines: the notice names the bad line numbers" "bad line(s) 2, 3, 4"
text_has "bad lines: the notice says the rules are not enforced" "not enforced"
rules_case notice "bad lines: no match gives a context notice naming the numbers" 'git log'
text_has "bad lines: the context notice names the file" "$RULES"
text_has "bad lines: the context notice says what a pattern cannot hold" "cannot hold whitespace followed by '#'"
text_has "bad lines: the context notice names the numbers" "bad line(s) 2, 3, 4"

# --- a set knob naming a missing or unreadable file gives the notice ---
run_raw "$(bash_payload 'git log')" SYG_COMMAND_RULES_FILE="$TMP/absent"
expect_verdict notice "knob names a missing file: a context notice"
text_has "missing file: the notice says it cannot be read" "cannot be read"
text_has "missing file: the notice names the file" "$TMP/absent"

run_raw "$(bash_payload 'git log')" SYG_COMMAND_RULES_FILE="$TMP"
expect_verdict notice "knob names a directory: a context notice"
text_has "directory: the notice says it cannot be read" "cannot be read"

# --- non-Bash tool and bad JSON: silent allow ---
set_rules 'deny git stash pop*\n'
run_raw "$(jq -nc '{tool_name: "Edit", tool_input: {command: "git stash pop"}, cwd: "/"}')" \
  SYG_COMMAND_RULES_FILE="$RULES"
expect_verdict allow "non-Bash tool: silent allow"
run_raw '{not json' SYG_COMMAND_RULES_FILE="$RULES"
expect_verdict allow "bad JSON: silent allow"

# --- reason split, whitespace in patterns ---
# bash_payload_as CMD SID [AID]: bash_payload with a session id and an optional agent id.
bash_payload_as() {
  jq -nc --arg c "$1" --arg d "$TMP" --arg s "$2" --arg a "${3:-}" \
    '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d, session_id: $s, agent_id: $a}'
}

set_rules 'deny git stash pop*\t# why\n'
rules_case deny "reason split: a TAB before # starts the reason (deny)" 'git stash pop'
text_has "reason split: the TAB form shows the reason" "why"
set_rules 'deny git stash pop*  #why\n'
rules_case deny "reason split: two spaces before #why (deny)" 'git stash pop'
text_has "reason split: the two-space form shows the reason" "why"
set_rules 'deny git stash pop* #\n'
rules_case deny "reason split: a bare # after the pattern (deny)" 'git stash pop'
set_rules 'deny echo a #b\n'
rules_case deny "reason split: deny echo a #b denies echo a" 'echo a'

set_rules 'deny git\tstash  pop*\n'
rules_case deny "whitespace: a TAB and a double space in the pattern still match" 'git stash pop'
set_rules 'deny echo a b\n'
rules_case deny "whitespace: deny echo a b denies echo 'a  b'" "echo 'a  b'"
set_rules 'deny rm -rf *\n'
rules_case deny "whitespace: deny rm -rf * denies rm -rf with an empty argument" 'rm -rf ""'
set_rules 'deny echo a b\n'
rules_case deny "exact: deny echo a b denies echo a b with an empty argument" 'echo a b ""'
rules_case allow "exact: deny echo a b still allows echo a b c" 'echo a b c'
set_rules 'deny git stash drop\n'
rules_case deny "exact: deny git stash drop denies git -C /x stash drop with an empty argument" 'git -C /x stash drop ""'
set_rules 'deny echo ab\n'
rules_case allow "exact: deny echo ab allows echo a \"\" b (an empty middle word is not trimmed)" 'echo a "" b'
set_rules 'deny echo a b\n'
rules_case allow "exact: deny echo a b allows echo a b \"\" c (an empty middle word is not trimmed)" 'echo a b "" c'
set_rules 'ask echo a b\n'
rules_case ask "exact: ask echo a b asks on echo a b with an empty argument" 'echo a b ""'
set_rules 'deny echo a\xc2\xa0b\n'
rules_case deny "whitespace: a no-break space in the pattern counts as a space" 'echo a b'

# --- once per session: the context-only notice shows once per session and agent ---
set_rules 'bogus git status\n'
run_raw "$(bash_payload_as 'git log' once-a)" SYG_COMMAND_RULES_FILE="$RULES"
expect_verdict notice "once: the first context-only call in a session shows the notice"
run_raw "$(bash_payload_as 'git log' once-a)" SYG_COMMAND_RULES_FILE="$RULES"
expect_verdict allow "once: the second call in the same session is silent"
run_raw "$(bash_payload_as 'git log' once-b)" SYG_COMMAND_RULES_FILE="$RULES"
expect_verdict notice "once: another session gets the notice"
run_raw "$(bash_payload_as 'git log' once-a sub-1)" SYG_COMMAND_RULES_FILE="$RULES"
expect_verdict notice "once: the same session with an agent id gets the notice"
set_rules 'bogus git status\nbogus git push\n'
run_raw "$(bash_payload_as 'git log' once-a)" SYG_COMMAND_RULES_FILE="$RULES"
expect_verdict notice "once: the same session after the file gets another bad line: notice"

set_rules 'deny git stash pop*\nbogus git status\n'
run_raw "$(bash_payload_as 'git stash pop' once-c)" SYG_COMMAND_RULES_FILE="$RULES"
expect_verdict deny "once: a deny carrying the notice still denies"
text_has "once: the deny text carries the notice" "bad line(s) 2"
run_raw "$(bash_payload_as 'git log' once-c)" SYG_COMMAND_RULES_FILE="$RULES"
expect_verdict notice "once: after a deny carrying the notice, the first context-only call still shows it"

set_rules 'bogus git status\n'
run_raw "$(bash_payload_as 'git log' '')" SYG_COMMAND_RULES_FILE="$RULES"
expect_verdict notice "once: an empty session id gets the notice"
run_raw "$(bash_payload_as 'git log' '')" SYG_COMMAND_RULES_FILE="$RULES"
expect_verdict notice "once: an empty session id gets the notice again (no marker kept)"

# A session id of ../x is invalid: no marker, and nothing created in its state dir.
# Positive control first: a valid id in its own state dir does create a file.
mkdir -p "$TMP/state-pc" "$TMP/state-dd"
run_raw "$(bash_payload_as 'git log' once-pc)" SYG_COMMAND_RULES_FILE="$RULES" XDG_STATE_HOME="$TMP/state-pc"
if [ -n "$(find "$TMP/state-pc" -type f)" ]; then pass "once: positive control, a valid id leaves a marker"; else fail_row "once: positive control, a valid id leaves no marker"; fi
run_raw "$(bash_payload_as 'git log' '../x')" SYG_COMMAND_RULES_FILE="$RULES" XDG_STATE_HOME="$TMP/state-dd"
expect_verdict notice "once: a session id of ../x gets the notice"
run_raw "$(bash_payload_as 'git log' '../x')" SYG_COMMAND_RULES_FILE="$RULES" XDG_STATE_HOME="$TMP/state-dd"
expect_verdict notice "once: a session id of ../x gets the notice again"
if [ -z "$(find "$TMP/state-dd" -type f)" ]; then pass "once: ../x creates nothing in its state dir"; else fail_row "once: ../x created a file"; fi

# XDG_STATE_HOME naming a regular file: no folder can exist, so every call shows.
printf 'x' >"$TMP/state-file"
run_raw "$(bash_payload_as 'git log' once-d)" SYG_COMMAND_RULES_FILE="$RULES" XDG_STATE_HOME="$TMP/state-file"
expect_verdict notice "once: XDG_STATE_HOME naming a regular file: the notice"
run_raw "$(bash_payload_as 'git log' once-d)" SYG_COMMAND_RULES_FILE="$RULES" XDG_STATE_HOME="$TMP/state-file"
expect_verdict notice "once: XDG_STATE_HOME naming a regular file: the notice again"

# HOME and XDG_STATE_HOME unset, or relative XDG_STATE_HOME: notices twice, writes nothing under cwd.
CR_NOHOME="$TMP/cr-no-home-cwd"
mkdir -p "$CR_NOHOME"
for mode in unset rel; do
  if [ "$mode" = unset ]; then
    extra=()
    label="HOME and XDG_STATE_HOME unset"
  else
    extra=(XDG_STATE_HOME=rel-state)
    label="relative XDG_STATE_HOME"
  fi
  for call in 1 2; do
    LAST_OUT=$(
      cd "$CR_NOHOME" || exit 99
      printf '%s' "$(bash_payload_as 'git log' "once-nh-$mode")" | env -u SYG_COMMAND_RULES_FILE \
        -u XDG_CONFIG_HOME -u HOME -u XDG_STATE_HOME \
        SYG_COMMAND_RULES_FILE="$RULES" ${extra[@]+"${extra[@]}"} bash "$HOOK" 2>"$TMP/hook.err"
    )
    LAST_RC=$?
    LAST_ERR=$(cat "$TMP/hook.err")
    expect_verdict notice "once: $label (call $call): notices"
  done
  if [ -z "$(find "$CR_NOHOME" -mindepth 1)" ]; then
    pass "once: $label: wrote nothing under cwd"
  else
    fail_row "once: $label: wrote under cwd ($(find "$CR_NOHOME" -mindepth 1 | tr '\n' ' '))"
  fi
done

# --- prune: a marker 40 days old goes once a new marker is made; a fresh one stays ---
PRUNE="$TMP/state-prune/seyag/command-rules-guard"
mkdir -p "$PRUNE"
: >"$PRUNE/old-sid.0123456789abcdef"
touch -d '40 days ago' "$PRUNE/old-sid.0123456789abcdef"
: >"$PRUNE/new-sid.0123456789abcdef"
run_raw "$(bash_payload_as 'git log' once-p)" SYG_COMMAND_RULES_FILE="$RULES" XDG_STATE_HOME="$TMP/state-prune"
expect_verdict notice "prune: a new session's first call shows the notice (a marker is made)"
if [ ! -e "$PRUNE/old-sid.0123456789abcdef" ]; then pass "prune: the 40-day-old marker is gone"; else fail_row "prune: the 40-day-old marker stayed"; fi
if [ -e "$PRUNE/new-sid.0123456789abcdef" ]; then pass "prune: the fresh marker stays"; else fail_row "prune: the fresh marker was pruned"; fi

# --- internal error: the check's own failure is named by type only, never by message ---
mkdir -p "$TMP/broken"
cp "$SCRIPT_DIR/command-rules-guard.sh" "$TMP/broken/"
cp -R "$SCRIPT_DIR/lib" "$TMP/broken/lib"
printf '\ndef simple_commands(command):\n    raise RuntimeError("fixture-secret-word")\n' >>"$TMP/broken/lib/shell_quotes.py"
set_rules 'deny git stash pop*\n'
saved_hook=$HOOK
HOOK="$TMP/broken/command-rules-guard.sh"
run_raw "$(bash_payload_as 'git stash pop' once-e)" SYG_COMMAND_RULES_FILE="$RULES"
expect_verdict notice "internal error: a notice on a denied command"
text_has "internal error: the notice names the exception type" "RuntimeError"
text_has "internal error: the notice says the check failed" "check failed"
text_lacks "internal error: the exception message is not echoed" "fixture-secret-word"
run_raw "$(bash_payload_as 'git stash pop' once-e)" SYG_COMMAND_RULES_FILE="$RULES"
expect_verdict notice "internal error: a second run in the same session still gives it"
HOOK=$saved_hook

# --- spellings (pins: they pass before the fix too) ---
set_rules 'ask git stash pop*\n'
rules_case ask "spelling pin: eval 'git stash pop'" "eval 'git stash pop'"
rules_case ask "spelling pin: a heredoc fed to bash" "bash <<'EOF'
git stash pop
EOF"
rules_case ask "spelling pin: timeout 5 git stash pop" 'timeout 5 git stash pop'
rules_case ask "spelling pin: env A=1 git stash pop" 'env A=1 git stash pop'

# --- HOME unset: the wrapper's default path agrees with Python's expanduser ---
home_trace="$TMP/home-trace.err"
expected_rules=$(env -u HOME python3 -I -c 'import os; print(os.path.join(os.path.expanduser("~"), ".config", "seyag", "command-rules"))')
env -u HOME -u XDG_CONFIG_HOME -u SYG_COMMAND_RULES_FILE bash -x "$HOOK" </dev/null >/dev/null 2>"$home_trace"
trace_line=$(grep -m1 '^+* DEFAULT_RULES=' "$home_trace")
if [ -z "$trace_line" ]; then
  fail_row "HOME unset: no DEFAULT_RULES trace line"
elif [ -n "$expected_rules" ] && [ "${trace_line#*DEFAULT_RULES=}" = "$expected_rules" ]; then
  pass "HOME unset: the default path matches expanduser"
else
  fail_row "HOME unset: default path differs from expanduser [trace='$trace_line' expected='$expected_rules']"
fi

# --- quiet-hours warn (TASK-583): an ask verdict during the window carries one ---
# --- line naming the window end; deny, allow and out-of-window never do.      ---
set_rules 'ask git stash pop*\n'
run_raw "$(bash_payload 'git stash pop')" SYG_COMMAND_RULES_FILE="$RULES" \
  SYG_ASK_QUIET_WINDOW="22:00-06:00" SYG_ASK_QUIET_NOW="23:30" XDG_STATE_HOME="$TMP/state-qh"
expect_verdict ask "quiet: in-window ask keeps its verdict"
text_has "quiet: in-window ask carries the quiet-hours line" \
  "quiet hours: the owner prompt this ask triggers will sit until 06:00 local — defer the command if it can wait."

set_rules 'deny git stash pop*\n'
run_raw "$(bash_payload 'git stash pop')" SYG_COMMAND_RULES_FILE="$RULES" \
  SYG_ASK_QUIET_WINDOW="22:00-06:00" SYG_ASK_QUIET_NOW="23:30" XDG_STATE_HOME="$TMP/state-qh"
expect_verdict deny "quiet: deny verdict unchanged in-window"
text_lacks "quiet: the deny text carries no quiet-hours line" "quiet hours:"

set_rules 'ask git stash pop*\n'
run_raw "$(bash_payload 'git stash pop')" SYG_COMMAND_RULES_FILE="$RULES" \
  SYG_ASK_QUIET_WINDOW="22:00-06:00" SYG_ASK_QUIET_NOW="09:00" XDG_STATE_HOME="$TMP/state-qh"
expect_verdict ask "quiet: out-of-window ask"
text_lacks "quiet: the out-of-window ask carries no quiet-hours line" "quiet hours:"

run_raw "$(bash_payload 'git stash pop')" SYG_COMMAND_RULES_FILE="$RULES" \
  SYG_ASK_QUIET_WINDOW="bogus" XDG_STATE_HOME="$TMP/state-qh"
expect_verdict ask "quiet: malformed window ask"
text_lacks "quiet: the malformed-window ask carries no quiet-hours line" "quiet hours:"

run_raw "$(bash_payload 'git stash pop')" SYG_COMMAND_RULES_FILE="$RULES" XDG_STATE_HOME="$TMP/state-qh"
expect_verdict ask "quiet: unset window ask"
text_lacks "quiet: the unset-window ask carries no quiet-hours line" "quiet hours:"

echo "---"
echo "$count cases"
[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
