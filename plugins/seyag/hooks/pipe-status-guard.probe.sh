#!/bin/bash
# Fixture check for pipe-status-guard.sh — run after ANY edit to the hook or
# lib/checks/pipe-status-guard.py. Exit-code table: `$?` read in the statement
# right after a pipeline that ends in a filter, with pipefail off, blocks
# (exit 2); everything else passes (exit 0). The hook reads only the command
# text, so the payload is all a row needs.
#
# Usage: hooks/pipe-status-guard.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1
export SYG_CONFIG=0

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/pipe-status-guard.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

FAILURES=0
ok() { printf 'ok:   %s\n' "$1"; }
bad() {
  printf 'FAIL: %s\n' "$1"
  FAILURES=$((FAILURES + 1))
}

payload() { # <command> [tool]
  printf '%s' "$1" | jq -Rs --arg t "${2:-Bash}" '{tool_name:$t,tool_input:{command:.}}'
}

# run <expected-exit> <label> <command>
run() {
  local expected="$1" label="$2" cmd="$3" actual
  payload "$cmd" | bash "$HOOK" >/dev/null 2>&1
  actual=$?
  if [ "$actual" = "$expected" ]; then
    ok "$label"
  else
    bad "$label (want $expected, got $actual)"
  fi
}

# --- block: every filter on the list, as the last stage ---
for f in grep egrep fgrep zgrep head tail sed awk sort wc tee cut uniq jq keep-tail; do
  run 2 "block: last stage $f" "build | $f x; echo \$?"
done

# --- block: the read shapes ---
run 2 "block: double-quoted label" 'npm run build | tail -3; echo "build-exit=$?"'
run 2 "block: unquoted label" 'npm run build | tail -3; echo build-exit=$?'
run 2 "block: braced \${?}" 'build | tail -3; echo "rc=${?}"'
run 2 "block: braced unquoted" 'build | tail -3; echo ${?}'
run 2 "block: newline separator" $'build | tail -3\necho "rc=$?"'
run 2 "block: blank and comment lines between" $'build | tail -3\n\n# the status\necho "rc=$?"'
run 2 "block: trailing comment on the pipeline" $'build | tail -3 # short\necho $?'
run 2 "block: printf" 'build | tail -3; printf "rc=%s\n" "$?"'
run 2 "block: assignment" 'build | tail -3; rc=$?; echo "$rc"'
run 2 "block: quoted assignment" 'build | tail -3; rc="$?"'
run 2 "block: local assignment" 'f() { build | tail -3; local rc=$?; }'
run 2 "block: [ test" 'build | tail -3; [ $? -eq 0 ] && deploy'
run 2 "block: [[ test with && inside" 'build | tail -3; [[ -n x && $? -eq 0 ]]'
run 2 "block: test builtin" 'build | tail -3; test $? -eq 0'
run 2 "block: (( arithmetic" 'build | tail -3; (( $? == 0 )) && deploy'
run 2 "block: arithmetic expansion" 'build | tail -3; echo $((1 + $?))'
run 2 "block: if [ \$? ]" 'build | tail -3; if [ $? -ne 0 ]; then exit 1; fi'
run 2 "block: then branch reads the condition's status" 'if build | tail -3; then echo $?; fi'
run 2 "block: read is followed by another pipe" 'build | tail -3; echo $? | cat'
run 2 "block: after an apostrophe in double quotes" 'echo "it'"'"'s"; build | tail -3; echo "rc=$?"'

# --- block: pipeline shapes ---
run 2 "block: three stages" 'build | grep -v noise | tail -3; echo $?'
run 2 "block: |& pipe" 'build |& tail -3; echo $?'
run 2 "block: redirect on the stage" 'build | tail -3 >out.log 2>&1; echo $?'
run 2 "block: redirect before the filter" 'build | 2>&1 tail -3; echo $?'
run 2 "block: fd redirect upstream" 'build 2>&1 | tail -3; echo $?'
run 2 "block: env assignment on the filter" 'build | LC_ALL=C sort; echo $?'
run 2 "block: path-qualified filter" 'build | /usr/bin/tail -3; echo $?'
run 2 "block: escaped filter name" 'build | \tail -3; echo $?'
run 2 "block: pipeline continued over a newline" $'build |\n  tail -3; echo $?'
run 2 "block: backslash continuation" $'build \\\n  | tail -3; echo $?'
run 2 "block: after && in the same list" 'cd repo && build | tail -3; echo $?'
run 2 "block: quoted pipe argument, real pipe after" "grep 'a|b' f | head -1; echo \$?"
run 2 "block: inside a brace group" '{ build | tail -3; echo $?; }'
run 2 "block: inside a subshell" '(cd repo; build | tail -3; echo $?)'
run 2 "block: substitution as a filter argument" 'build | grep "$(cat pat)"; echo $?'
run 2 "block: heredoc-fed pipeline" $'cat <<EOF | tail -1\nbody\nEOF\necho $?'
run 2 "block: grep -C is context, not count" 'build | grep -C2 err; echo $?'
run 2 "block: grep -e argument is not a flag" 'build | grep -e -c; echo $?'

# --- pipefail ---
run 0 "pass: set -o pipefail" 'set -o pipefail; build | tail -3; echo $?'
run 0 "pass: set -euo pipefail" $'set -euo pipefail\nbuild | tail -3\necho $?'
run 0 "pass: set -o errexit -o pipefail" 'set -o errexit -o pipefail; build | tail -3; echo $?'
run 0 "pass: set after && is segment-leading" 'cd repo && set -o pipefail; build | tail -3; echo $?'
run 2 "block: set pipefail after the pipeline" 'build | tail -3; echo $?; set -o pipefail'
run 2 "block: echo of set -o pipefail" 'echo set -o pipefail; build | tail -3; echo $?'
run 2 "block: quoted set -o pipefail" 'echo "; set -o pipefail"; build | tail -3; echo $?'
run 2 "block: commented set -o pipefail" $'# set -o pipefail\nbuild | tail -3; echo $?'
run 2 "block: set +o pipefail turns it off" 'set -o pipefail; set +o pipefail; build | tail -3; echo $?'
run 2 "block: pipefail set in a subshell does not persist" '(set -o pipefail; x); build | tail -3; echo $?'
run 2 "block: set -e alone" 'set -e; build | tail -3; echo $?'

# --- pass: grep verdict flags ---
run 0 "pass: grep -c" 'build | grep -c error; echo $?'
run 0 "pass: grep -q" 'build | grep -q error; echo $?'
run 0 "pass: bundled -Eq" 'build | grep -Eq "a|b"; echo $?'
run 0 "pass: bundled -ic" 'build | grep -ic error; echo $?'
run 0 "pass: egrep -c" 'build | egrep -c error; echo $?'
run 0 "pass: flag after the pattern" 'build | grep error -c; echo $?'
run 0 "pass: grep --quiet" 'build | grep --quiet error; echo $?'
run 0 "pass: grep --count" 'build | grep --count error; echo $?'

# --- pass: PIPESTATUS ---
run 0 "pass: PIPESTATUS read" 'build | tail -3; echo "rc=${PIPESTATUS[0]}"'
run 0 "pass: PIPESTATUS beside \$?" 'build | tail -3; echo "$? ${PIPESTATUS[0]}"'
run 0 "pass: PIPESTATUS in (( ))" 'build | tail -3; rc=$?; (( PIPESTATUS[0] == 0 ))'
run 2 "block: PIPESTATUS only mentioned in single quotes" "build | tail -3; echo 'use PIPESTATUS[0]' \$?"
run 2 "block: PIPESTATUS only in a comment" $'build | tail -3; echo $? # ${PIPESTATUS[0]}'

# --- pass: substitutions ---
run 0 "pass: pipe inside \$( )" 'x=$(build | tail -3); echo $?'
run 0 "pass: pipe inside quoted \$( )" 'echo "$(build | tail -3)"; echo $?'
run 0 "pass: pipe and read both inside \$( )" 'x=$(build | tail -3; echo $?)'
run 0 "pass: pipe inside backticks" 'x=`build | tail -3`; echo $?'
run 0 "pass: pipes inside <( )" 'diff <(a | sort) <(b | sort); echo $?'
run 0 "pass: a substitution before \$? replaces the status" 'build | tail -3; echo "$(date) rc=$?"'

# --- pass: the read is not the next statement, or not a read ---
run 0 "pass: command between" 'build | tail -3; echo done; echo $?'
run 0 "pass: command between on lines" $'build | tail -3\nls\necho "rc=$?"'
run 0 "pass: single-quoted \$?" "build | tail -3; echo 'rc=\$?'"
run 0 "pass: escaped \$?" 'build | tail -3; echo rc=\$?'
run 0 "pass: escaped \$? in double quotes" 'build | tail -3; echo "rc=\$?"'
run 0 "pass: \$? in single quotes inside an echo of double quotes" "build | tail -3; echo 'say \"rc=\$?\"'"
run 0 "pass: && consumer is lossy-pipe-guard's" 'build | tail -3 && echo $?'
run 0 "pass: || consumer" 'build | tail -3 || echo $?'
run 0 "pass: background pipeline" 'build | tail -3 & echo $?'
run 0 "pass: \$? reads an earlier element of the next list" 'build | tail -3; echo x && echo $?'
run 0 "pass: heredoc body" $'cat <<\'EOF\'\nbuild | tail -3; echo $?\nEOF'
run 0 "pass: comment" $'# build | tail -1; echo $?\nls'
run 0 "pass: comment with an apostrophe" $'# don\'t: build | tail -1; echo $?\nls'
run 0 "pass: quoted pipe is not a pipe" "grep 'a|b' f; echo \$?"
run 0 "pass: || is not a pipe" 'build || tail -3; echo $?'
run 0 "pass: whole command quoted" "echo 'build | tail -3; echo \$?'"
run 0 "pass: filter is not the last stage" 'build | tail -3 | xargs rm-nothing; echo $?'
run 0 "pass: unlisted last stage" 'build | cat; echo $?'
run 0 "pass: no pipe" 'build; echo $?'
run 0 "pass: \$? before the pipeline" 'echo $?; build | tail -3'

# --- case patterns: their `)` closes no subshell ---
run 0 "pass: case in a pipefail subshell" '( set -o pipefail; case $x in a) :;; esac; a | tail -3; echo $? )'
run 0 "pass: two case branches in a pipefail subshell" $'(\nset -o pipefail\ncase $x in\n  a|b) :;;\n  *) :;;\nesac\na | tail -3; echo $?\n)'
run 0 "pass: case fall-through terminators in a pipefail subshell" '(set -o pipefail; case $x in a) :;& b) :;;& c) :; esac; a | tail -3; echo $?)'
run 0 "pass: parenthesised case pattern in a pipefail subshell" '(set -o pipefail; case $x in (a) :;; (b) :;; esac; a | tail -3; echo $?)'
run 0 "pass: nested case in a pipefail subshell" '(set -o pipefail; case $x in a) case $y in b) :;; esac;; c) :;; esac; a | tail -3; echo $?)'
run 2 "block: read inside a top-level case branch" 'case $x in a) build | tail -3; echo $?;; esac'
run 2 "block: after a top-level case" 'case $x in a) :;; *) :;; esac; build | tail -3; echo $?'
run 2 "block: pipefail set in a subshell holding a case" '(set -o pipefail; case $x in a) :;; esac); build | tail -3; echo $?'

# --- a keyword alone on its line does not hide the next line's read ---
run 2 "block: then alone on its line" $'if a | tail -3; then\n  echo $?\nfi'
run 2 "block: do alone on its line" $'while a | tail -3; do\n  echo $?\ndone'
run 2 "block: else alone on its line" $'a | tail -3; else\n  echo $?'
run 2 "block: { alone on its line" $'a | tail -3; {\n  echo $?\n}'
run 2 "block: if alone on its line" $'a | tail -3\nif\n  [ $? -eq 0 ]; then :; fi'
run 2 "block: elif alone on its line" $'a | tail -3; elif\n  [ $? -eq 0 ]'
run 2 "block: while alone on its line" $'a | tail -3\nwhile\n  [ $? -ne 0 ]; do :; done'
run 2 "block: until alone on its line" $'a | tail -3\nuntil\n  [ $? -eq 0 ]; do :; done'
run 2 "block: two keyword lines" $'if a | tail -3; then\n{\n  echo $?\n}\nfi'
run 0 "pass: a command after the keyword line" $'if a | tail -3; then\n  ls\n  echo $?\nfi'

# --- a set inside a function body does not count ---
run 2 "block: set in f() body" 'f() { set -o pipefail; }; a | tail -3; echo $?'
run 2 "block: set in function f body" 'function f { set -o pipefail; }; a | tail -3; echo $?'
run 2 "block: set in function f() body" 'function f() { set -o pipefail; }; a | tail -3; echo $?'
run 2 "block: set in f () body, brace on its own line" $'f ()\n{\n  set -o pipefail\n}\na | tail -3; echo $?'
run 2 "block: set after a nested group in a function body" 'f() { { x; }; set -o pipefail; }; a | tail -3; echo $?'
run 2 "block: set in f() subshell body" 'f() ( set -o pipefail ); a | tail -3; echo $?'
run 0 "pass: set and pipeline both inside a function body" 'f() { set -o pipefail; a | tail -3; echo $?; }'
run 0 "pass: set before the function, read inside it" 'set -o pipefail; f() { a | tail -3; echo $?; }'
run 0 "pass: set in a plain brace group persists" '{ set -o pipefail; }; a | tail -3; echo $?'
run 0 "pass: array assignment is not a function header" 'x=(); { set -o pipefail; }; a | tail -3; echo $?'

# --- grep long options that take a separate value ---
for o in regexp file max-count after-context before-context context label \
  binary-files devices directories include exclude exclude-from exclude-dir group-separator; do
  run 2 "block: grep --$o value is not a flag" "a | grep --$o -c x; echo \$?"
done
run 0 "pass: -c after a long option's value" 'a | grep --regexp x -c; echo $?'
run 0 "pass: attached long option value, then -c" 'a | grep --regexp=x -c; echo $?'

# --- pass: known gaps, named in the hook header ---
run 0 "gap: piped subshell group" '(build | tail -3); echo $?'
run 0 "gap: brace group" '{ build | tail -3; }; echo $?'
run 0 "gap: exit \$?" 'build | tail -3; exit $?'
run 0 "gap: xargs filter" 'ls | xargs grep x; echo $?'
run 0 "gap: command-prefixed filter" 'build | command tail -3; echo $?'
run 0 "gap: loop closer between" 'for i in 1; do build | tail -3; done; echo $?'
run 0 "gap: string run by bash -c" "bash -c 'build | tail -3; echo \$?'"

# --- payload handling ---
payload 'build | tail -3; echo $?' Read | bash "$HOOK" >/dev/null 2>&1
rc=$?
if [ "$rc" = 0 ]; then ok "non-Bash tool passes"; else bad "non-Bash tool passes (got $rc)"; fi
printf '%s' 'not json | echo $?' | bash "$HOOK" >"$TMP/out" 2>&1
rc=$?
if [ "$rc" = 0 ] && [ ! -s "$TMP/out" ]; then ok "bad JSON fails open, silent"; else bad "bad JSON fails open (rc=$rc)"; fi
mkdir -p "$TMP/nopy"
ln -s "$(command -v dirname)" "$TMP/nopy/dirname"
ln -s "$(command -v cat)" "$TMP/nopy/cat"
payload 'build | tail -3; echo $?' >"$TMP/payload.json"
PATH="$TMP/nopy" "$(command -v bash)" "$HOOK" <"$TMP/payload.json" >"$TMP/out" 2>&1
rc=$?
if [ "$rc" = 0 ] && [ ! -s "$TMP/out" ]; then ok "missing python3 fails open, silent"; else bad "missing python3 fails open (rc=$rc)"; fi

# --- message ---
ERR=$(payload 'build | tail -3; echo $?' | bash "$HOOK" 2>&1 >/dev/null)
for want in 'PIPE STATUS GUARD' "status of \`tail\`" 'not of the command upstream' \
  'set -o pipefail' '${PIPESTATUS[0]}' 'FIRST stage'; do
  if grep -qF -- "$want" <<<"$ERR"; then ok "message holds: $want"; else bad "message holds: $want"; fi
done

# --- component toggle, through run.sh ---
export XDG_CACHE_HOME="$TMP/xdg-cache"
mkdir -p "$TMP/proj"
via_run() { # <SYG_DISABLE value>
  payload 'build | tail -3; echo $?' |
    env -u SYG_PROFILE -u SYG_ENABLE -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS \
      SYG_DISABLE="$1" CLAUDE_PROJECT_DIR="$TMP/proj" bash "$SCRIPT_DIR/run.sh" pipe-status-guard >/dev/null 2>&1
}
via_run ''
rc=$?
if [ "$rc" = 2 ]; then ok "run.sh: on by default"; else bad "run.sh: on by default (got $rc)"; fi
via_run pipe-status
rc=$?
if [ "$rc" = 0 ]; then ok "run.sh: SYG_DISABLE=pipe-status allows"; else bad "run.sh: SYG_DISABLE=pipe-status allows (got $rc)"; fi

echo
if [ "$FAILURES" = 0 ]; then
  echo "pipe-status-guard probe: all pass"
else
  echo "pipe-status-guard probe: $FAILURES FAILURE(S)"
  exit 1
fi
