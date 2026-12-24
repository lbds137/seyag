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
export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/xdg"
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

echo "---"
echo "$count cases"
[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
