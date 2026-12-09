#!/bin/bash
# Fixture check for discard-guard.sh — run after ANY edit to the hook or lib/discard.py.
# Builds a hermetic throwaway repo under mktemp, feeds PreToolUse JSON payloads on
# stdin (never runs a destructive git command), and pins: an ask (exit 0, one
# JSON object on stdout with permissionDecision "ask" and a DISCARD GUARD reason,
# empty stderr), a pass (exit 0, empty stdout and stderr), the temp-root excusal,
# the delegation step-0 heal, and the SYG_DISABLE=discard bypass through run.sh.
# The temp-root seam SYG_DISCARD_TEMP_ROOTS_OVERRIDE is set empty for every row that
# must hit (the fixtures live under /tmp); the excusal rows unset it.
#
# Usage: hooks/discard-guard.probe.sh   (from anywhere)

set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
unset SYG_DISABLE SYG_ENABLE SYG_PROFILE SYG_WORKTREE_BRANCH_RE

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/discard-guard.sh"
RUN="$SCRIPT_DIR/run.sh"

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
export XDG_CACHE_HOME="$TMP/xdg-cache"

GIT=(git -c user.name=t -c user.email=t@example.invalid)
REPO="$TMP/repo"
WT_AGENT="$REPO/.claude/worktrees/x"
WT_DIRTY="$REPO/.claude/worktrees/dirty"
WT_PLAIN="$TMP/wt-plain"
NOGIT="$TMP/nogit"

mkdir -p "$REPO" "$NOGIT"
git -C "$REPO" init -q -b main >/dev/null 2>&1 || { git -C "$REPO" init -q; git -C "$REPO" symbolic-ref HEAD refs/heads/main; }
echo base > "$REPO/f"
mkdir -p "$REPO/d"
echo dir > "$REPO/d/g"
git -C "$REPO" add f d
"${GIT[@]}" -C "$REPO" commit -q -m init
git -C "$REPO" branch d
"${GIT[@]}" -C "$REPO" worktree add -q -b worktree-agent-x "$WT_AGENT" >/dev/null 2>&1
"${GIT[@]}" -C "$REPO" worktree add -q -b worktree-agent-dirty "$WT_DIRTY" >/dev/null 2>&1
"${GIT[@]}" -C "$REPO" worktree add -q -b wt-plain "$WT_PLAIN" >/dev/null 2>&1
echo untracked > "$WT_DIRTY/new-file"
for d in "$REPO" "$WT_AGENT" "$WT_DIRTY" "$WT_PLAIN"; do
  [ -d "$d" ] || { echo "FAIL [setup]: missing fixture $d"; exit 1; }
done

fail=0
count=0
LAST_OUT=""
LAST_ERR=""

# payload <cwd> <command> [session]
payload() {
  jq -cn --arg c "$2" --arg d "$1" --arg s "${3:-}" \
    '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}
     + (if $s == "" then {} else {session_id: $s} end)'
}

# HOOK_ENV: the env words the hook runs under. Default: the seam empty, so the
# /tmp fixtures are not excused.
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE=)

run_hook() {
  local errf="$TMP/err"
  LAST_RC=0
  LAST_OUT=$(payload "$1" "$2" "${3:-}" | env "${HOOK_ENV[@]}" bash "$HOOK" 2>"$errf") || LAST_RC=$?
  LAST_ERR=$(cat "$errf")
}

# ask <label> <cwd> <command>: the hook asks (exit 0, exact JSON shape, no stderr).
ask() {
  count=$((count + 1))
  run_hook "$2" "$3"
  if [ "$LAST_RC" != 0 ] || [ -n "$LAST_ERR" ]; then
    echo "FAIL [$1]: rc=$LAST_RC stderr=$LAST_ERR (want rc 0, empty stderr)"
    fail=1
  elif jq -e '
      (keys == ["hookSpecificOutput"])
      and (.hookSpecificOutput | keys == ["hookEventName","permissionDecision","permissionDecisionReason"])
      and .hookSpecificOutput.hookEventName == "PreToolUse"
      and .hookSpecificOutput.permissionDecision == "ask"
      and (.hookSpecificOutput.permissionDecisionReason | startswith("DISCARD GUARD"))
    ' >/dev/null 2>&1 <<<"$LAST_OUT"; then
    echo "ok   [$1]: ask"
  else
    echo "FAIL [$1]: no ask JSON of the exact shape on stdout: $LAST_OUT"
    fail=1
  fi
}

# pass <label> <cwd> <command>: the hook is silent (exit 0, empty stdout and stderr).
pass() {
  count=$((count + 1))
  run_hook "$2" "$3"
  if [ "$LAST_RC" = 0 ] && [ -z "$LAST_OUT" ] && [ -z "$LAST_ERR" ]; then
    echo "ok   [$1]: pass"
  else
    echo "FAIL [$1]: rc=$LAST_RC stdout=$LAST_OUT stderr=$LAST_ERR (want silent exit 0)"
    fail=1
  fi
}

# --- reset ---
ask  "reset --hard"                 "$REPO" "git reset --hard"
ask  "reset --hard HEAD~1"          "$REPO" "git reset --hard HEAD~1"
ask  "reset --merge"                "$REPO" "git reset --merge"
pass "reset --soft passes"          "$REPO" "git reset --soft HEAD~1"
pass "reset --mixed passes"         "$REPO" "git reset --mixed HEAD~1"
pass "bare reset passes"            "$REPO" "git reset"
pass "reset pathspec passes"        "$REPO" "git reset HEAD -- f"

# --- restore ---
ask  "restore f"                    "$REPO" "git restore f"
ask  "restore --worktree f"         "$REPO" "git restore --worktree f"
ask  "restore -SW f"                "$REPO" "git restore -SW f"
ask  "restore --staged --worktree f" "$REPO" "git restore --staged --worktree f"
ask  "restore --source=HEAD~1 f"    "$REPO" "git restore --source=HEAD~1 f"
pass "restore --staged f passes"    "$REPO" "git restore --staged f"
pass "restore -S f passes"          "$REPO" "git restore -S f"
ask  "restore -sStash~1 f asks"     "$REPO" "git restore -sStash~1 f"
pass "restore -S -sHEAD f passes"   "$REPO" "git restore -S -sHEAD f"

# --- clean ---
ask  "clean -fd"                    "$REPO" "git clean -fd"
ask  "clean -xdf"                   "$REPO" "git clean -xdf"
pass "clean -n passes"              "$REPO" "git clean -n"
pass "clean -nfd passes"            "$REPO" "git clean -nfd"
pass "clean --dry-run passes"       "$REPO" "git clean --dry-run -fd"
ask  "clean -fdx -enode_modules asks" "$REPO" "git clean -fdx -enode_modules"
ask  "clean -fd -e notes asks"      "$REPO" "git clean -fd -e notes"

# --- checkout ---
ask  "checkout -- f"                "$REPO" "git checkout -- f"
ask  "checkout HEAD -- f"           "$REPO" "git checkout HEAD -- f"
ask  "checkout ."                   "$REPO" "git checkout ."
ask  "checkout :/"                  "$REPO" "git checkout :/"
ask  "checkout -f main"             "$REPO" "git checkout -f main"
ask  "checkout --force"             "$REPO" "git checkout --force"
ask  "checkout -p"                  "$REPO" "git checkout -p"
pass "checkout main passes"         "$REPO" "git checkout main"
pass "checkout -b new passes"       "$REPO" "git checkout -b new-branch"
pass "checkout trailing -- passes"  "$REPO" "git checkout main --"
ask  "checkout HEAD f (paths)"      "$REPO" "git checkout HEAD f"
ask  "checkout main f (paths)"      "$REPO" "git checkout main f"
ask  "checkout --pathspec-from-file=list" "$REPO" "git checkout --pathspec-from-file=list"
ask  "checkout --pathspec-from-file list" "$REPO" "git checkout --pathspec-from-file list"
ask  "checkout --ours f"            "$REPO" "git checkout --ours f"
ask  "checkout --theirs f"          "$REPO" "git checkout --theirs f"
ask  "checkout f (tracked file, not a ref)" "$REPO" "git checkout f"
pass "checkout -b nb main passes"   "$REPO" "git checkout -b nb main"
pass "checkout d (branch named like a dir) passes" "$REPO" "git checkout d"
pass "checkout nosuchthing passes"  "$REPO" "git checkout nosuchthing"
pass "checkout \$X (unexpanded var) passes" "$REPO" "git checkout \$X"

# --- switch ---
ask  "switch --discard-changes x"   "$REPO" "git switch --discard-changes x"
ask  "switch -f x"                  "$REPO" "git switch -f x"
pass "switch x passes"              "$REPO" "git switch x"
pass "switch -c x passes"           "$REPO" "git switch -c x"
ask  "switch -fc x (mixed bundle)"  "$REPO" "git switch -fc x"
ask  "checkout -fb x (mixed bundle)" "$REPO" "git checkout -fb x"
pass "checkout -bf x (branch name f...) passes" "$REPO" "git checkout -bf x"

# --- not judged / unrelated ---
pass "stash drop is not judged"     "$REPO" "git stash drop"
pass "echo reset is not git"        "$REPO" "echo git reset --hard"
pass "git status passes"            "$REPO" "git status"
pass "no git word at all passes"    "$REPO" "ls restore"

# --- command shapes: -C, cd, chains ---
ask  "git -C repo restore f"        "$NOGIT" "git -C $REPO restore f"
ask  "cd repo && clean -xdf"        "$NOGIT" "cd $REPO && git clean -xdf"
ask  "chain: status then reset"     "$REPO" "git status && git reset --hard HEAD~1"
ask  "git -c opt reset --hard"      "$REPO" "git -c core.x=y reset --hard"
pass "destructive in a non-repo passes" "$NOGIT" "git clean -fd"
pass "unresolvable cd from a non-repo payload cwd passes" "$NOGIT" "cd \$NOPE_UNSET/x && git reset --hard"
ask  "unresolvable cd is judged in the payload cwd repo" "$REPO" "cd \$NOPE_UNSET/x && git checkout -- f"
ask  "cd \$(git rev-parse --show-toplevel) && clean -fdx" "$REPO" "cd \"\$(git rev-parse --show-toplevel)\" && git clean -fdx"
ask  "git -C \$(toplevel) reset --hard" "$REPO" "git -C \"\$(git rev-parse --show-toplevel)\" reset --hard"

# --- the ask JSON: reason text pieces ---
count=$((count + 1))
run_hook "$REPO" "git reset --hard HEAD~1"
reason=$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$LAST_OUT" 2>/dev/null)
if [[ "$reason" == "DISCARD GUARD"*"'git reset --hard HEAD~1'"*"$REPO"*"Off switch: SYG_DISABLE=discard." ]]; then
  echo "ok   [reason names the git words, the toplevel and the off switch]"
else
  echo "FAIL [reason text]: $reason"
  fail=1
fi
count=$((count + 1))
long=$(printf 'x%.0s' $(seq 1 300))
run_hook "$REPO" "git restore $long"
reason=$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$LAST_OUT" 2>/dev/null)
if [[ "$reason" != *"$long"* ]] && [[ "$reason" == *"git restore xxxx"* ]]; then
  echo "ok   [reason truncates the git words]"
else
  echo "FAIL [reason truncation]: ${reason:0:300}"
  fail=1
fi

# --- temp-root excusal: with the seam unset, /tmp fixtures pass ---
HOOK_ENV=(-u SYG_DISCARD_TEMP_ROOTS_OVERRIDE)
pass "temp-root repo, seam unset: reset --hard passes" "$REPO" "git reset --hard"
pass "temp-root repo, seam unset: clean -fd passes"    "$REPO" "git clean -fd"
pass "temp-root payload repo, unresolvable cd: temp excuse passes" "$REPO" "cd \"\$(mktemp -d)\" && git reset --hard"
pass "temp-root linked worktree of a temp repo passes" "$WT_PLAIN" "git restore f"
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE="$TMP/not-the-root")
ask  "seam names another root: the repo is not excused" "$REPO" "git reset --hard"
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE="$TMP/not-the-root
$TMP")
pass "seam names the repo's parent: excused (newline list)" "$REPO" "git reset --hard"
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE=)

# --- step-0 heal (rule 2) ---
pass "heal: clean linked worktree-agent-x tree, reset --hard <sha>" "$WT_AGENT" "git reset --hard $(git -C "$REPO" rev-parse HEAD)"
pass "heal: via git -C from another dir" "$NOGIT" "git -C $WT_AGENT reset --hard HEAD"
ask  "heal does not cover --merge" "$WT_AGENT" "git reset --merge"
ask  "heal does not cover clean"   "$WT_AGENT" "git clean -fd"
ask  "heal does not cover restore" "$WT_AGENT" "git restore f"
ask  "same reset asks on a dirty linked agent tree" "$WT_DIRTY" "git reset --hard HEAD"
ask  "same reset asks on a linked tree on a non-agent branch" "$WT_PLAIN" "git reset --hard HEAD"
ask  "same reset asks on the main tree" "$REPO" "git reset --hard HEAD"
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE= SYG_WORKTREE_BRANCH_RE='^wt-')
pass "custom SYG_WORKTREE_BRANCH_RE honoured (wt- branch heals)" "$WT_PLAIN" "git reset --hard HEAD"
ask  "custom SYG_WORKTREE_BRANCH_RE: worktree-agent- no longer matches" "$WT_AGENT" "git reset --hard HEAD"
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE= 'SYG_WORKTREE_BRANCH_RE=(')
ask  "invalid SYG_WORKTREE_BRANCH_RE matches nothing" "$WT_AGENT" "git reset --hard HEAD"
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE=)

# --- non-Bash, malformed, empty ---
count=$((count + 1))
out=$(payload "$REPO" "git reset --hard" | jq '.tool_name="Read"' | env "${HOOK_ENV[@]}" bash "$HOOK" 2>&1) && rc=0 || rc=$?
if [ "$rc" = 0 ] && [ -z "$out" ]; then echo "ok   [non-Bash tool passes]"; else echo "FAIL [non-Bash]: rc=$rc out=$out"; fail=1; fi
count=$((count + 1))
out=$(printf '{not json' | env "${HOOK_ENV[@]}" bash "$HOOK" 2>&1) && rc=0 || rc=$?
if [ "$rc" = 0 ] && [ -z "$out" ]; then echo "ok   [malformed JSON is silent]"; else echo "FAIL [malformed JSON]: rc=$rc out=$out"; fail=1; fi
count=$((count + 1))
out=$(printf '' | env "${HOOK_ENV[@]}" bash "$HOOK" 2>&1) && rc=0 || rc=$?
if [ "$rc" = 0 ] && [ -z "$out" ]; then echo "ok   [empty stdin is silent]"; else echo "FAIL [empty stdin]: rc=$rc out=$out"; fail=1; fi

# --- through run.sh: the ask is forwarded; SYG_DISABLE=discard silences it ---
count=$((count + 1))
out=$(payload "$REPO" "git reset --hard" \
  | env -u SYG_PROFILE -u SYG_ENABLE SYG_DISCARD_TEMP_ROOTS_OVERRIDE= SYG_DISABLE= bash "$RUN" discard-guard 2>&1)
if jq -e '.hookSpecificOutput.permissionDecision == "ask"' >/dev/null 2>&1 <<<"$out"; then
  echo "ok   [run.sh forwards the ask]"
else
  echo "FAIL [run.sh forwards the ask]: $out"
  fail=1
fi
count=$((count + 1))
out=$(payload "$REPO" "git reset --hard" \
  | env -u SYG_PROFILE -u SYG_ENABLE SYG_DISCARD_TEMP_ROOTS_OVERRIDE= SYG_DISABLE=discard bash "$RUN" discard-guard 2>&1)
if [ -z "$out" ]; then echo "ok   [SYG_DISABLE=discard via run.sh is silent]"; else echo "FAIL [SYG_DISABLE=discard]: $out"; fail=1; fi

# --- the fixture repo is untouched: nothing destructive ever ran ---
count=$((count + 1))
if [ "$(cat "$REPO/f")" = base ] && [ -f "$WT_DIRTY/new-file" ] && [ "$(git -C "$REPO" rev-list --count HEAD)" = 1 ]; then
  echo "ok   [fixtures untouched]"
else
  echo "FAIL [fixtures untouched]: the probe changed a fixture"
  fail=1
fi

echo "---"
echo "$count cases"
[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
