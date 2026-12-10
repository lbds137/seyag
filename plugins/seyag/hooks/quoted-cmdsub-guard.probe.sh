#!/bin/bash
# Fixture check for quoted-cmdsub-guard.sh — run after ANY edit to the hook.
# Usage: hooks/quoted-cmdsub-guard.probe.sh   (from anywhere)

set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT="${SCRIPT_DIR%/*/*/*}"
cd "$REPO_ROOT" || { echo "FAIL [setup]: cd $REPO_ROOT"; exit 1; }

FAILURES=0
ERR=""

ok() { printf 'PASS  %s\n' "$1"; }
bad() { printf 'FAIL  %s\n' "$1"; FAILURES=$((FAILURES + 1)); }

# run_hook <expected-rc> <label> <cmd> [extra_cmds] [extra_allow]
run_hook() {
  local want="$1" label="$2" cmd="$3" extra_cmds="${4:-}" extra_allow="${5:-}"
  local ev rc
  ev=$(printf '%s' "$cmd" | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}')
  if [ -n "$extra_cmds" ] && [ -n "$extra_allow" ]; then
    ERR=$(printf '%s' "$ev" | env -u SYG_ALLOW_QUOTED_CMDSUB -u SYG_QUOTED_CMDSUB_CMDS SYG_QUOTED_CMDSUB_CMDS="$extra_cmds" SYG_ALLOW_QUOTED_CMDSUB="$extra_allow" bash plugins/seyag/hooks/quoted-cmdsub-guard.sh 2>&1 >/dev/null)
  elif [ -n "$extra_cmds" ]; then
    ERR=$(printf '%s' "$ev" | env -u SYG_ALLOW_QUOTED_CMDSUB -u SYG_QUOTED_CMDSUB_CMDS SYG_QUOTED_CMDSUB_CMDS="$extra_cmds" bash plugins/seyag/hooks/quoted-cmdsub-guard.sh 2>&1 >/dev/null)
  elif [ -n "$extra_allow" ]; then
    ERR=$(printf '%s' "$ev" | env -u SYG_ALLOW_QUOTED_CMDSUB -u SYG_QUOTED_CMDSUB_CMDS SYG_ALLOW_QUOTED_CMDSUB="$extra_allow" bash plugins/seyag/hooks/quoted-cmdsub-guard.sh 2>&1 >/dev/null)
  else
    ERR=$(printf '%s' "$ev" | env -u SYG_ALLOW_QUOTED_CMDSUB -u SYG_QUOTED_CMDSUB_CMDS bash plugins/seyag/hooks/quoted-cmdsub-guard.sh 2>&1 >/dev/null)
  fi
  rc=$?
  if [ "$rc" -eq "$want" ]; then
    ok "(exit $rc) $label"
  else
    bad "(exit $rc, expected $want) $label"
  fi
}

# run_raw <expected-rc> <label> <json-payload>
run_raw() {
  local want="$1" label="$2" payload="$3"
  local rc
  ERR=$(printf '%s' "$payload" | env -u SYG_ALLOW_QUOTED_CMDSUB -u SYG_QUOTED_CMDSUB_CMDS bash plugins/seyag/hooks/quoted-cmdsub-guard.sh 2>&1 >/dev/null)
  rc=$?
  if [ "$rc" -eq "$want" ]; then
    ok "(exit $rc) $label"
  else
    bad "(exit $rc, expected $want) $label"
  fi
}

printf '\n--- BLOCK: git commit ---\n'
run_hook 2 'git commit -m backticks' 'git commit -m "fix `foo`"'
run_hook 2 'git commit -m $()' 'git commit -m "fix $(id)"'
run_hook 2 'git commit -am backticks' 'git commit -am "fix `foo`"'
run_hook 2 'git commit -sm backticks' 'git commit -sm "fix `foo`"'
run_hook 2 'git commit -asm $()' 'git commit -asm "fix $(id)"'
run_hook 2 'git commit -m attached' 'git commit -m"see $(id)"'
run_hook 2 'git commit -am attached' 'git commit -am"fix `foo`"'
run_hook 2 'git -C /tmp/repo commit --message=' 'git -C /tmp/repo commit --message="see $(id)"'
run_hook 2 'git global opts before commit' 'git -c user.name=probe --no-pager --git-dir=/tmp/g commit --message "fix `foo`"'
run_hook 2 'git commit after &&' 'echo ok && git commit -m "fix `foo`"'
run_hook 2 'git commit behind runners' 'env FOO=1 timeout 10 nice -n 5 command nohup git commit -m "fix `foo`"'
run_hook 2 'git commit escaped backslash before backtick' 'git commit -m "fix \\`foo\\`"'
CMD_MIXED=$(cat <<'CMDEOF'
git commit -m 'safe `ok` '"and $(id)"
CMDEOF
)
run_hook 2 'git commit mixed single+double quotes' "$CMD_MIXED"
run_hook 2 'git commit arithmetic with nested $()' 'git commit -m "$(( $(id) + 1 ))"'
run_hook 2 'git commit arithmetic with nested backticks' 'git commit -m "$(( `id` + 1 ))"'
run_hook 2 'git commit --trailer $()' 'git commit --trailer "Co-Authored-By: $(id)" -m "plain"'
run_hook 2 'git commit --trailer= backticks' 'git commit --trailer="Signed-off-by: `whoami`" -m "plain"'
run_hook 0 'git commit --trailer single-quoted backticks' "git commit --trailer 'Signed-off-by: \`ok\`' -m \"plain\""
run_hook 2 'git commit --no-trailer does not swallow -m' 'git commit --no-trailer -m "fix $(id)"'
run_hook 0 'git commit trailing --trailer with no value' "git commit -m 'ok \`x\`' --trailer"

printf '\n--- BLOCK: gh pr/issue create|comment|edit ---\n'
run_hook 2 'gh pr create --body backticks' 'gh pr create --title "a" --body "ran `npm test`"'
run_hook 2 'gh pr comment -b $()' 'gh pr comment 12 -b "check $(whoami)"'
run_hook 2 'gh -R global opt before pr comment' 'gh -R owner/repo pr comment 5 --body "ran `x`"'
run_hook 2 'gh --repo global opt before issue edit' 'gh --repo owner/repo issue edit 5 --title "bug `x`"'
run_hook 2 'gh --repo= global opt before pr create' 'gh --repo=owner/repo pr create -b "ran `x`"'
run_hook 2 'gh issue edit --title backticks' 'gh issue edit 5 --title "bug `x`"'
run_hook 2 'gh pr edit --body= $()' 'gh pr edit 12 --body="see $(id)"'
run_hook 2 'gh issue create -b attached' 'gh issue create -t "plain" -b"ran `ls`"'
run_hook 2 'gh pr new with a backticked body is guarded like pr create' 'gh pr new --title "a" --body "ran `npm test`"'
run_hook 2 'gh issue new with a backticked body is guarded like issue create' 'gh issue new -t "plain" -b"ran `ls`"'
run_hook 2 'gh release new with a backticked body is guarded like release create' 'gh release new -t "v1" --notes "ran `ls`"'
run_hook 2 'gh issue comment --body $()' 'gh issue comment 9 --body "fix $(id)"'
run_hook 2 'gh pr create -e does not swallow -t' 'gh pr create -e -t "fix $(id)"'
run_hook 2 'gh pr create --editor does not swallow -b' 'gh pr create --editor -b "fix `x`"'
run_hook 2 'gh pr comment -e does not swallow -b' 'gh pr comment 12 -e -b "check $(id)"'
run_hook 2 'gh pr review -r boolean before -b' 'gh pr review 12 -r -b "fix $(id)"'
run_hook 2 'gh pr review -rb short-flag cluster' 'gh pr review 12 -rb "fix `x`"'
run_hook 2 'gh pr review --approve --body=' 'gh pr review 12 --approve --body="fix $(id)"'
run_hook 2 'gh pr merge -s -b' 'gh pr merge 12 -s -b "merge $(id)"'
run_hook 2 'gh pr merge -m boolean before -t' 'gh pr merge 12 -m -t "subject $(id)"'
run_hook 2 'gh pr merge --squash --subject=' 'gh pr merge 12 --squash --subject="merge `x`"'
run_hook 2 'gh pr merge -sb short-flag cluster' 'gh pr merge 12 -sb "merge $(id)"'
run_hook 2 'gh pr close -c' 'gh pr close 12 -c "closing $(id)"'
run_hook 2 'gh pr close -dc short-flag cluster' 'gh pr close 12 -dc "closing `x`"'
run_hook 2 'gh issue close -r val before --comment' 'gh issue close 9 -r "not planned" --comment "dup $(id)"'
run_hook 2 'gh release create -p boolean before -n' 'gh release create v1.0 -p -n "notes $(id)"'
run_hook 2 'gh release create --title=' 'gh release create v1.0 --title="v1 `x`"'
run_hook 2 'gh release edit --notes' 'gh release edit v1.0 --notes "updated $(id)"'
run_hook 2 'gh release edit --title' 'gh release edit v1.0 --title "v1 $(id)"'
run_hook 0 'gh pr create -m consumes -b as milestone value' 'gh pr create -m "-b" "$(id)"'
run_hook 2 'gh pr merge --author-email val before -b' 'gh pr merge 12 --author-email "a@b.com" -b "merge $(id)"'
run_hook 0 'gh pr merge --author-email consumes -b as value' 'gh pr merge 12 --author-email "-b" "$(id)"'
run_hook 0 'gh issue close -r consumes -c as value' 'gh issue close 9 -r "-c" "$(id)"'
run_hook 2 'gh pr create -F- attached non-msg val flag before -t' 'gh pr create -F- -t "fix $(id)"'
run_hook 2 'gh pr create -R attached value before -t' 'gh pr create -Rowner/repo -t "fix $(id)"'
run_hook 2 'gh pr create -eb short-flag cluster' 'gh pr create -eb "fix $(id)"'
run_hook 2 'gh pr merge -dsb short-flag cluster' 'gh pr merge 12 -dsb "merge $(id)"'

printf '\n--- BLOCK: claude-role ---\n'
run_hook 2 'claude-role --note backticks' 'claude-role --note "synced `cp a b`"'
run_hook 2 'claude-role --set status= $()' 'claude-role --set status="done $(id)"'
run_hook 2 'claude-role --set second kv' 'claude-role --set status="ok" holds="wait $(id)"'
run_hook 2 'claude-role --next backticks' 'claude-role --next "run `foo`"'
run_hook 2 'claude-role --need $()' 'claude-role --need "check $(id)"'
run_hook 2 'claude-role --note= attached' 'claude-role --note="synced `cp a b`"'

printf '\n--- SYG_QUOTED_CMDSUB_CMDS ---\n'
run_hook 2 'extra cmd whitespace list blocks positional' \
  'msg-send --to peer "run `foo`"' \
  "msg-send"
run_hook 2 'extra cmd comma list blocks --flag=' \
  'msg-send --msg="$(id)"' \
  "a,msg-send"
run_hook 2 'extra cmd full path basename matches' \
  '/usr/local/bin/msg-send --to peer "run `foo`"' \
  "msg-send"
run_hook 0 'extra cmd NOT blocked when SYG_QUOTED_CMDSUB_CMDS is unset' \
  'msg-send --to peer "run `foo`"'

printf '\n--- ALLOW: single quotes ---\n'
run_hook 0 'git commit single-quoted backticks and $()' \
  "git commit -m 'fix \`foo\` and \$(bar)'"
run_hook 0 'claude-role single-quoted backticks' \
  "claude-role --note 'ran \`x\`'"
run_hook 0 'extra cmd single-quoted backticks' \
  "msg-send --to peer 'cp \`a\`'" \
  "msg-send"

printf '\n--- ALLOW: escaped in double quotes ---\n'
run_hook 0 'git commit escaped backticks and $() in double quotes' \
  'git commit -m "fix \`foo\` and \$(bar)"'

printf '\n--- ALLOW / BLOCK: heredocs inside $() ---\n'
CMD_HD_SQ=$(cat <<'CMDEOF'
git commit -m "$(cat <<'EOF'
fix `foo` and $(bar) and "quotes" and 1) parens
EOF
)"
CMDEOF
)
run_hook 0 "canonical single-quoted heredoc <<'EOF'" "$CMD_HD_SQ"

CMD_HD_TAB=$(cat <<'CMDEOF'
git commit -m "$(cat <<-'EOF'
	fix `foo` and $(bar)
	EOF
)"
CMDEOF
)
run_hook 0 "canonical indented single-quoted heredoc <<-'EOF'" "$CMD_HD_TAB"

CMD_HD_BS=$(cat <<'CMDEOF'
git commit -m "$(cat <<\EOF
fix `foo` and $(bar)
EOF
)"
CMDEOF
)
run_hook 0 'canonical backslash-escaped heredoc <<\EOF' "$CMD_HD_BS"

CMD_HD_UNQ_BT=$(cat <<'CMDEOF'
git commit -m "$(cat <<EOF
fix `foo`
EOF
)"
CMDEOF
)
run_hook 2 'unquoted heredoc with backticks in body blocks' "$CMD_HD_UNQ_BT"

CMD_HD_UNQ_DS=$(cat <<'CMDEOF'
git commit -m "$(cat <<EOF
fix $(bar)
EOF
)"
CMDEOF
)
run_hook 2 'unquoted heredoc with $() in body blocks' "$CMD_HD_UNQ_DS"

CMD_HD_TRAIL=$(cat <<'CMDEOF'
git commit -m "$(cat <<'EOF'
plain text
EOF
id)"
CMDEOF
)
run_hook 2 'heredoc with trailing command inside $() blocks' "$CMD_HD_TRAIL"

printf '\n--- ALLOW / BLOCK: safe $(printf ...) and $(date ...) idioms ---\n'
run_hook 0 'static single-quoted $(printf) in git commit -m' \
  'git commit -m "$(printf '\''subject\n\nbody'\'')"'
run_hook 0 'static single-quoted $(printf) with format args in gh pr create --body' \
  'gh pr create --body "$(printf '\''%s\n'\'' '\''a'\'' '\''b'\'')"'
run_hook 0 'ANSI-C single-quoted $(printf) in git commit -m' \
  'git commit -m "$(printf $'\''line1\nline2'\'')"'
run_hook 0 'read-only $(date +%H:%M) in claude-role --set' \
  'claude-role --set status="12-05 $(date +%H:%M): done"'
run_hook 0 'read-only $(date -u single-quoted format) in claude-role --note' \
  'claude-role --note "$(date -u '\''+%F %H:%M'\'') ok"'
run_hook 0 'read-only $(date -u double-quoted format without $) in claude-role --note' \
  'claude-role --note "$(date -u "+%Y-%m-%d") ok"'
CMD_PRINTF_APOS=$(cat <<'CMDEOF'
git commit -m "$(printf 'don'\''t\n')"
CMDEOF
)
run_hook 0 'static single-quoted $(printf) with escaped apostrophe' "$CMD_PRINTF_APOS"
run_hook 0 'read-only $(date -Iseconds) in claude-role --note' \
  'claude-role --note "$(date -Iseconds)"'
run_hook 0 'read-only $(date -d "-5 days" +%F) in claude-role --note' \
  'claude-role --note "$(date -d "-5 days" +%F)"'
run_hook 0 'read-only $(date --rfc-3339=seconds) in claude-role --note' \
  'claude-role --note "$(date --rfc-3339=seconds)"'

run_hook 2 '$(printf) with double-quoted arg blocks' \
  'git commit -m "$(printf "$var")"'
run_hook 2 '$(printf) with compound command blocks' \
  'git commit -m "$(printf '\''a'\''; id)"'
run_hook 2 '$(printf) with redirect blocks' \
  'git commit -m "$(printf '\''a'\'' > /tmp/x)"'
run_hook 2 '$(printf -v) blocks' \
  'git commit -m "$(printf -v x '\''a'\'')"'
run_hook 2 '$(printf -vx) attached flag blocks' \
  'git commit -m "$(printf -vx '\''a'\'')"'
run_hook 2 '$(printf) with zero args blocks' \
  'git commit -m "$(printf)"'
run_hook 2 '$(date -s) mutating flag blocks' \
  'claude-role --note "$(date -s '\''2026-01-01'\'')"'
run_hook 2 '$(date -us) short-flag cluster containing s blocks' \
  'claude-role --note "$(date -us '\''2026-01-01'\'')"'
run_hook 2 '$(date --set=) mutating flag blocks' \
  'claude-role --note "$(date --set='\''2026-01-01'\'')"'
run_hook 2 '$(date -f) file-reading flag blocks' \
  'claude-role --note "$(date -f /etc/passwd)"'
run_hook 2 '$(date --file=) file-reading flag blocks' \
  'claude-role --note "$(date --file=/etc/passwd)"'
run_hook 2 '$(date) with $ inside double-quoted arg blocks' \
  'claude-role --note "$(date -u "+%Y $USER")"'
run_hook 2 '$(date; id) compound command blocks' \
  'claude-role --note "$(date; id)"'
run_hook 2 'backtick date is never exempted' \
  'claude-role --note "`date +%H:%M`"'
run_hook 2 'backtick printf is never exempted' \
  'git commit -m "`printf '\''a'\''`"'
run_hook 2 'explicit path $(/usr/bin/printf) blocks' \
  'git commit -m "$(/usr/bin/printf '\''a'\'')"'
run_hook 2 'explicit path $(/bin/date) blocks' \
  'claude-role --note "$(/bin/date +%H:%M)"'
run_hook 2 '$(printf) with unquoted glob * blocks' \
  'git commit -m "$(printf '\''%s'\'' *)"'
run_hook 2 '$(printf) with unquoted tilde ~/x blocks' \
  'git commit -m "$(printf '\''%s'\'' ~/x)"'
run_hook 2 '$(printf --) with zero format args blocks' \
  'git commit -m "$(printf --)"'
run_hook 2 '$(date -r) file-stat flag blocks' \
  'claude-role --note "$(date -r /etc/passwd)"'
run_hook 2 '$(date -d) missing option value blocks' \
  'claude-role --note "$(date -d)"'
run_hook 2 '$(date --unknown) unlisted long flag blocks' \
  'claude-role --note "$(date --unknown)"'

printf '\n--- ALLOW / BLOCK: bypass token ---\n'
run_hook 0 'SYG_ALLOW_QUOTED_CMDSUB=1 command prefix bypasses' \
  'SYG_ALLOW_QUOTED_CMDSUB=1 git commit -m "release $(cat VERSION)"'
run_hook 0 'SYG_ALLOW_QUOTED_CMDSUB=1 command prefix bypasses backticks' \
  'SYG_ALLOW_QUOTED_CMDSUB=1 git commit -m "fix `x`"'
run_hook 0 'env SYG_ALLOW_QUOTED_CMDSUB=1 bypasses' \
  'env SYG_ALLOW_QUOTED_CMDSUB=1 git commit -m "release $(cat VERSION)"'
run_hook 0 'SYG_ALLOW_QUOTED_CMDSUB=1 exported env bypasses' \
  'git commit -m "release $(cat VERSION)"' \
  "" "1"
run_hook 2 'lexical export does NOT bypass later commit' \
  'export SYG_ALLOW_QUOTED_CMDSUB=1; git commit -m "fix `x`"'
run_hook 2 'bypass mention inside message does NOT bypass' \
  'git commit -m "SYG_ALLOW_QUOTED_CMDSUB=1 $(id)"'
run_hook 2 'bypass on earlier command does NOT bypass later commit' \
  'SYG_ALLOW_QUOTED_CMDSUB=1 echo ok && git commit -m "fix $(id)"'
run_hook 2 'SYG_ALLOW_QUOTED_CMDSUB=0 does NOT bypass' \
  'SYG_ALLOW_QUOTED_CMDSUB=0 git commit -m "fix $(id)"'

printf '\n--- ALLOW: non-message commands, plain arithmetic, comments, heredoc data ---\n'
run_hook 0 'echo "$(date)"' 'echo "$(date)"'
run_hook 0 'variable assignment x="$(git rev-parse HEAD)"' 'x="$(git rev-parse HEAD)"'
run_hook 0 'git status' 'git status'
run_hook 0 'git commit plain double-quoted message' 'git commit -m "plain message"'
run_hook 0 'git commit plain arithmetic expansion' 'git commit -m "$((1 + 2))"'
run_hook 0 'commented-out git commit' '# git commit -m "fix `foo`"'
CMD_OUTER_HD=$(cat <<'CMDEOF'
cat <<'EOF' > /tmp/example.txt
git commit -m "fix `foo`"
EOF
CMDEOF
)
run_hook 0 'git commit inside outer heredoc body is data' "$CMD_OUTER_HD"

printf '\n--- ALLOW: non-Bash tool_name and malformed input ---\n'
run_raw 0 'non-Bash tool_name Write passes' \
  '{"tool_name":"Write","tool_input":{"content":"git commit -m \"$(x)\""}}'
run_raw 0 'malformed JSON fails open' 'not valid json'
run_raw 0 'empty command passes' '{"tool_name":"Bash","tool_input":{"command":""}}'
run_raw 2 'missing tool_name still scans Bash command' '{"tool_input":{"command":"git commit -m \"$(id)\""}}'

printf '\n--- stderr block message shape ---\n'
run_hook 2 'stderr check trigger' 'git commit -m "fix `foo`"'
case "$ERR" in
  *"git commit"*'`foo`'*"single-quote"*"<<'EOF'"*"--file"*"SYG_ALLOW_QUOTED_CMDSUB=1"*)
    ok 'stderr names command, snippet, safe alternatives, and bypass'
    ;;
  *)
    bad "stderr shape missing expected fields: $ERR"
    ;;
esac

printf '\n--- run.sh integration ---\n'
EV_BLOCK=$(printf '%s' 'git commit -m "fix `foo`"' | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}')

ERR=$(printf '%s' "$EV_BLOCK" | env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_ALLOW_QUOTED_CMDSUB -u SYG_QUOTED_CMDSUB_CMDS \
  SYG_CONFIG=0 XDG_CACHE_HOME="$TMP" CLAUDE_PROJECT_DIR="$TMP" \
  SYG_DISABLE=quoted-cmdsub bash plugins/seyag/hooks/run.sh quoted-cmdsub-guard 2>&1 >/dev/null)
rc=$?
if [ "$rc" -eq 0 ]; then
  ok '(exit 0) run.sh: SYG_DISABLE=quoted-cmdsub disables the hook'
else
  bad "(exit $rc, expected 0) run.sh: SYG_DISABLE=quoted-cmdsub ($ERR)"
fi

ERR=$(printf '%s' "$EV_BLOCK" | env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_ALLOW_QUOTED_CMDSUB -u SYG_QUOTED_CMDSUB_CMDS \
  SYG_CONFIG=0 XDG_CACHE_HOME="$TMP" CLAUDE_PROJECT_DIR="$TMP" \
  bash plugins/seyag/hooks/run.sh quoted-cmdsub-guard 2>&1 >/dev/null)
rc=$?
if [ "$rc" -eq 2 ]; then
  ok '(exit 2) run.sh: default profile runs hook and blocks'
else
  bad "(exit $rc, expected 2) run.sh: default profile ($ERR)"
fi

ERR=$(printf '%s' "$EV_BLOCK" | env -u SYG_ENABLE -u SYG_DISABLE -u SYG_ALLOW_QUOTED_CMDSUB -u SYG_QUOTED_CMDSUB_CMDS \
  SYG_CONFIG=0 XDG_CACHE_HOME="$TMP" CLAUDE_PROJECT_DIR="$TMP" \
  SYG_PROFILE=guards bash plugins/seyag/hooks/run.sh quoted-cmdsub-guard 2>&1 >/dev/null)
rc=$?
if [ "$rc" -eq 2 ]; then
  ok '(exit 2) run.sh: guards profile runs hook and blocks'
else
  bad "(exit $rc, expected 2) run.sh: guards profile ($ERR)"
fi

if [ "$FAILURES" -gt 0 ]; then
  printf '\n%d probe(s) FAILED\n' "$FAILURES" >&2
  exit 1
fi
printf '\nAll probes passed\n'
