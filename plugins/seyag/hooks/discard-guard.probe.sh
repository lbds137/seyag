#!/bin/bash
# Fixture check for discard-guard.sh — run after ANY edit to the hook or lib/discard.py.
# Builds a hermetic throwaway repo under mktemp, feeds PreToolUse JSON payloads on
# stdin (never runs a destructive git command), and pins: an ask (exit 0, one
# JSON object on stdout with permissionDecision "ask" and a DISCARD GUARD reason,
# empty stderr), a pass (exit 0, empty stdout and stderr), the temp-root excusal,
# the delegation step-0 heal, the delegation skill block EXTRACTED from
# SKILL.md at probe time (its identity-gate requirement before the judged
# reset --hard), the config-independent clean-path porcelain
# (--untracked-files=all, --ignored=matching for a ref source), and the
# SYG_DISABLE=discard bypass through run.sh.
# The temp-root seam SYG_DISCARD_TEMP_ROOTS_OVERRIDE is set empty for every row that
# must hit (the fixtures live under /tmp); the excusal rows unset it.
#
# Usage: hooks/discard-guard.probe.sh   (from anywhere)

set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
export SYG_CONFIG=0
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
REPO2="$TMP/repo2"
WT2="$TMP/wt2"
WTA="$TMP/wta"
WTAX="$TMP/wtax"
WT_BLIND="$TMP/wt-blind"
WT_DETACHED="$TMP/wt-detached"
WT_SPARSE="$TMP/wt-sparse"

mkdir -p "$REPO" "$NOGIT" "$REPO2"
git -C "$REPO" init -q -b main >/dev/null 2>&1 || { git -C "$REPO" init -q; git -C "$REPO" symbolic-ref HEAD refs/heads/main; }
echo base > "$REPO/f"
mkdir -p "$REPO/d" "$REPO/e"
echo dir > "$REPO/d/g"
echo ea > "$REPO/e/a"
echo eb > "$REPO/e/b"
git -C "$REPO" add f d e
"${GIT[@]}" -C "$REPO" commit -q -m init
# a second commit and a checkout round-trip: the revision rows (R27/R28) need
# HEAD@{1} and @{-1} to resolve, so HEAD needs reflog history and a previous
# branch. The new file keeps `f` at "base" for the fixtures-untouched check.
echo second > "$REPO/second"
# R35's blind-tag files ride this commit so HEAD's commit count below stays 2
echo skbase > "$REPO/sk"
echo sk2base > "$REPO/sk2"
git -C "$REPO" add second sk sk2
"${GIT[@]}" -C "$REPO" commit -q -m second
git -C "$REPO" checkout -q -b tmpreflog
git -C "$REPO" checkout -q main
# a tracked e/a with an uncommitted modification, for the brace-path rows
# (R17/R18): bash expands e/{a,b} into e/a e/b and the checkout would
# overwrite the dirty e/a
echo dirty >> "$REPO/e/a"
git -C "$REPO" branch d
"${GIT[@]}" -C "$REPO" worktree add -q -b worktree-agent-x "$WT_AGENT" >/dev/null 2>&1
"${GIT[@]}" -C "$REPO" worktree add -q -b worktree-agent-dirty "$WT_DIRTY" >/dev/null 2>&1
"${GIT[@]}" -C "$REPO" worktree add -q -b wt-plain "$WT_PLAIN" >/dev/null 2>&1
echo untracked > "$WT_DIRTY/new-file"
echo unstaged >> "$WT_DIRTY/f"
echo staged > "$WT_DIRTY/staged-f"
git -C "$WT_DIRTY" add staged-f
echo dirmod >> "$WT_DIRTY/d/g"
# a second small repo with its own linked worktree-agent worktree (R3)
git -C "$REPO2" init -q -b main >/dev/null 2>&1
echo two > "$REPO2/f"
git -C "$REPO2" add f
"${GIT[@]}" -C "$REPO2" commit -q -m init2
"${GIT[@]}" -C "$REPO2" worktree add -q -b worktree-agent-r3 "$WT2" >/dev/null 2>&1
# finding 1 (round 2): a main checkout genuinely sitting on a worktree-agent-*
# branch (clean, no worktrees of its own) — the isolation-shaped cwd whose
# WT='' command 2 must still ask on
REPO_F1="$TMP/repo-f1"
mkdir -p "$REPO_F1"
git -C "$REPO_F1" init -q -b main >/dev/null 2>&1
echo one > "$REPO_F1/f"
git -C "$REPO_F1" add f
"${GIT[@]}" -C "$REPO_F1" commit -q -m init-f1
git -C "$REPO_F1" switch -q -c worktree-agent-f1
# carried-lows fixtures: a clean/dirty agent pair for the trailing-quote row
# (R33), a blind agent worktree (R36) and a detached one (R37)
"${GIT[@]}" -C "$REPO" worktree add -q -b worktree-agent-clean "$WTA" >/dev/null 2>&1
"${GIT[@]}" -C "$REPO" worktree add -q -b worktree-agent-dirtyx "$WTAX" >/dev/null 2>&1
"${GIT[@]}" -C "$REPO" worktree add -q -b worktree-agent-blind "$WT_BLIND" >/dev/null 2>&1
"${GIT[@]}" -C "$REPO" worktree add -q --detach "$WT_DETACHED" HEAD >/dev/null 2>&1
echo taxmod >> "$WTAX/f"
# R41/R42: a clean agent worktree with sparse checkout on; e/ is outside the
# cone, so its tracked files are `S`-tagged by ls-files -v yet absent from disk
"${GIT[@]}" -C "$REPO" worktree add -q -b worktree-agent-sparse "$WT_SPARSE" >/dev/null 2>&1
"${GIT[@]}" -C "$WT_SPARSE" sparse-checkout set --cone d >/dev/null 2>&1
sparse_ls=$("${GIT[@]}" -C "$WT_SPARSE" ls-files -v)
{ grep -q '^S e/' <<<"$sparse_ls" && [ ! -e "$WT_SPARSE/e" ] \
  && [ -z "$("${GIT[@]}" -C "$WT_SPARSE" status --porcelain --untracked-files=all)" ]; } \
  || { echo "FAIL [setup]: wt-sparse is not a clean sparse tree with an S-tagged absent e/"; exit 1; }
# R36: a clean agent worktree whose only change is hidden by skip-worktree
echo sk3base > "$WT_BLIND/sk3"
git -C "$WT_BLIND" add sk3
"${GIT[@]}" -C "$WT_BLIND" commit -q -m sk3
echo sk3mod >> "$WT_BLIND/sk3"
git -C "$WT_BLIND" update-index --skip-worktree sk3
[ -z "$(git -C "$WT_BLIND" status --porcelain --untracked-files=all)" ] || { echo "FAIL [setup]: wt-blind not porcelain-clean"; exit 1; }
# R35: sk/sk2 modified, then hidden from porcelain by skip-worktree /
# assume-unchanged — porcelain reports neither
echo skmod >> "$REPO/sk"
echo sk2mod >> "$REPO/sk2"
git -C "$REPO" update-index --skip-worktree sk
git -C "$REPO" update-index --assume-unchanged sk2
[ -z "$(git -C "$REPO" status --porcelain -- sk sk2)" ] || { echo "FAIL [setup]: sk/sk2 not porcelain-blind"; exit 1; }
# a source ref tracking a file HEAD does not (R11), built by plumbing so no
# fixture worktree or the main HEAD ever moves
echo src > "$TMP/srcfile"
blob=$(git -C "$REPO" hash-object -w "$TMP/srcfile")
tree2=$(printf '100644 blob %s\tsrcfile\n' "$blob" | git -C "$REPO" mktree)
git -C "$REPO" branch dgsrc "$("${GIT[@]}" -C "$REPO" commit-tree "$tree2" -p HEAD -m dgsrc)"
# an ignored file (R11/R12) and an untracked one (R10)
mkdir -p "$REPO/ignd" "$REPO/u-dir"
echo ign > "$REPO/ignd/ignored.log"
echo u > "$REPO/u-dir/untracked"
echo '*.log' >> "$REPO/.git/info/exclude"
for d in "$REPO" "$WT_AGENT" "$WT_DIRTY" "$WT_PLAIN" "$REPO2" "$WT2" "$WTA" "$WTAX" "$WT_BLIND" "$WT_DETACHED"; do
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

# deny <label> <cwd> <command>: the hook denies (exit 0, exact JSON shape, no stderr).
deny() {
  count=$((count + 1))
  run_hook "$2" "$3"
  if [ "$LAST_RC" != 0 ] || [ -n "$LAST_ERR" ]; then
    echo "FAIL [$1]: rc=$LAST_RC stderr=$LAST_ERR (want rc 0, empty stderr)"
    fail=1
  elif jq -e '
      (keys == ["hookSpecificOutput"])
      and (.hookSpecificOutput | keys == ["hookEventName","permissionDecision","permissionDecisionReason"])
      and .hookSpecificOutput.hookEventName == "PreToolUse"
      and .hookSpecificOutput.permissionDecision == "deny"
      and (.hookSpecificOutput.permissionDecisionReason | startswith("DISCARD GUARD"))
    ' >/dev/null 2>&1 <<<"$LAST_OUT"; then
    echo "ok   [$1]: deny"
  else
    echo "FAIL [$1]: no deny JSON of the exact shape on stdout: $LAST_OUT"
    fail=1
  fi
}

# ask_specific <label> <cwd> <command>: the hook asks with the SPECIFIC verdict
# (no dropped-word "Cause:" sentence) — a variable-carried judged word that
# resolves must not downgrade to an opaque ask.
ask_specific() {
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
      and (.hookSpecificOutput.permissionDecisionReason | contains("Cause:") | not)
    ' >/dev/null 2>&1 <<<"$LAST_OUT"; then
    echo "ok   [$1]: ask (specific)"
  else
    echo "FAIL [$1]: no specific ask JSON of the exact shape on stdout: $LAST_OUT"
    fail=1
  fi
}

# deny_cause <label> <cwd> <command> <cause-substring>: the hook denies (exact
# JSON shape, no stderr) AND the reason names the expected tree-cause sentence.
deny_cause() {
  count=$((count + 1))
  run_hook "$2" "$3"
  if [ "$LAST_RC" != 0 ] || [ -n "$LAST_ERR" ]; then
    echo "FAIL [$1]: rc=$LAST_RC stderr=$LAST_ERR (want rc 0, empty stderr)"
    fail=1
  elif jq -e '
      (keys == ["hookSpecificOutput"])
      and (.hookSpecificOutput | keys == ["hookEventName","permissionDecision","permissionDecisionReason"])
      and .hookSpecificOutput.hookEventName == "PreToolUse"
      and .hookSpecificOutput.permissionDecision == "deny"
      and (.hookSpecificOutput.permissionDecisionReason | startswith("DISCARD GUARD"))
    ' >/dev/null 2>&1 <<<"$LAST_OUT"; then
    reason=$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$LAST_OUT" 2>/dev/null)
    if [[ "$reason" == *"$4"* ]]; then
      echo "ok   [$1]: deny + cause"
    else
      echo "FAIL [$1]: deny without the expected cause '$4': $reason"
      fail=1
    fi
  else
    echo "FAIL [$1]: no deny JSON of the exact shape on stdout: $LAST_OUT"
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

# deny_line <label> <cwd> <command> <line>: as `deny`, and the reason carries
# <line> as a whole line after the pinned reason (a cause or route line).
deny_line() {
  count=$((count + 1))
  run_hook "$2" "$3"
  if [ "$LAST_RC" != 0 ] || [ -n "$LAST_ERR" ]; then
    echo "FAIL [$1]: rc=$LAST_RC stderr=$LAST_ERR (want rc 0, empty stderr)"
    fail=1
  elif jq -e --arg line "$4" '
      (keys == ["hookSpecificOutput"])
      and (.hookSpecificOutput | keys == ["hookEventName","permissionDecision","permissionDecisionReason"])
      and .hookSpecificOutput.hookEventName == "PreToolUse"
      and .hookSpecificOutput.permissionDecision == "deny"
      and (.hookSpecificOutput.permissionDecisionReason | startswith("DISCARD GUARD"))
      and (.hookSpecificOutput.permissionDecisionReason | contains("\n" + $line))
    ' >/dev/null 2>&1 <<<"$LAST_OUT"; then
    echo "ok   [$1]: deny"
  else
    echo "FAIL [$1]: no deny JSON of the exact shape carrying the line '$4': $LAST_OUT"
    fail=1
  fi
}

# deny_no_line <label> <cwd> <command> <prefix>: as `deny`, and no line of the
# reason starts with <prefix> (e.g. a deny that must carry no route line).
deny_no_line() {
  count=$((count + 1))
  run_hook "$2" "$3"
  if [ "$LAST_RC" != 0 ] || [ -n "$LAST_ERR" ]; then
    echo "FAIL [$1]: rc=$LAST_RC stderr=$LAST_ERR (want rc 0, empty stderr)"
    fail=1
  elif jq -e --arg pre "$4" '
      (keys == ["hookSpecificOutput"])
      and (.hookSpecificOutput | keys == ["hookEventName","permissionDecision","permissionDecisionReason"])
      and .hookSpecificOutput.hookEventName == "PreToolUse"
      and .hookSpecificOutput.permissionDecision == "deny"
      and (.hookSpecificOutput.permissionDecisionReason | startswith("DISCARD GUARD"))
      and ([.hookSpecificOutput.permissionDecisionReason | split("\n")[] | select(startswith($pre))] | length == 0)
    ' >/dev/null 2>&1 <<<"$LAST_OUT"; then
    echo "ok   [$1]: deny, no '$4' line"
  else
    echo "FAIL [$1]: no deny JSON of the exact shape without a '$4' line: $LAST_OUT"
    fail=1
  fi
}

# --- reset ---
ask  "reset --hard"                 "$REPO" "git reset --hard"
ask  "reset --hard HEAD~1"          "$REPO" "git reset --hard HEAD~1"
ask  "reset after a data-heredoc apostrophe in a shell script" "$REPO" \
  "$(printf "bash <<'EOF'\ncat <<'DOC' >/dev/null\nit's data\nDOC\ngit reset --hard 'HEAD~1'\nEOF\n")"

# >64 KiB command: the judge's fd 3 is fed from a temp file (a pipe would block
# past the 64 KiB buffer once the judge reads it at import); the ask verdict
# survives any command size.
BIGPAD=$(printf 'x%.0s' $(seq 1 73623))
ask  "73 KB command still asks"     "$REPO" "$BIGPAD; git reset --hard HEAD~1"
ask  "reset --merge"                "$REPO" "git reset --merge"
pass "reset --soft passes"          "$REPO" "git reset --soft HEAD~1"
pass "reset --mixed passes"         "$REPO" "git reset --mixed HEAD~1"
pass "bare reset passes"            "$REPO" "git reset"
pass "reset pathspec passes"        "$REPO" "git reset HEAD -- f"

# --- restore ---
# Path-scoped restore of a clean path is a no-op: it passes silently. A dirty,
# staged or untracked named path still asks.
pass "restore f (clean path passes silently)" "$REPO" "git restore f"
pass "restore --worktree f (clean path passes silently)" "$REPO" "git restore --worktree f"
pass "restore -SW f (clean path passes silently)" "$REPO" "git restore -SW f"
pass "restore --staged --worktree f (clean path passes silently)" "$REPO" "git restore --staged --worktree f"
pass "restore --source=HEAD~1 f (clean path passes silently)" "$REPO" "git restore --source=HEAD~1 f"
pass "restore --source=HEAD~1 -- f (clean path passes silently)" "$REPO" "git restore --source=HEAD~1 -- f"
pass "restore --staged f passes"    "$REPO" "git restore --staged f"
pass "restore -S f passes"          "$REPO" "git restore -S f"
deny "restore -sStash~1 a dirty path denies" "$WT_DIRTY" "git restore -sStash~1 f"
pass "restore -S -sHEAD f passes"   "$REPO" "git restore -S -sHEAD f"
deny "restore a dirty path denies"    "$WT_DIRTY" "git restore f"
deny "restore :/ in a dirty tree denies" "$WT_DIRTY" "git restore :/"
deny "restore :(exclude) with other dirty files denies" "$WT_DIRTY" "git restore ':(exclude)f'"
pass "restore :/ in a clean tree passes" "$WT_AGENT" "git restore :/"
deny "restore --staged --worktree a staged path denies" "$WT_DIRTY" "git restore --staged --worktree staged-f"
deny "restore an untracked path denies" "$WT_DIRTY" "git restore new-file"
ask  "restore \$P (variable path) asks" "$REPO" "git restore \$P"

# --- clean ---
ask  "clean -fd"                    "$REPO" "git clean -fd"
ask  "clean -xdf"                   "$REPO" "git clean -xdf"
pass "clean -n passes"              "$REPO" "git clean -n"
pass "clean -nfd passes"            "$REPO" "git clean -nfd"
pass "clean --dry-run passes"       "$REPO" "git clean --dry-run -fd"
ask  "clean -fdx -enode_modules asks" "$REPO" "git clean -fdx -enode_modules"
ask  "clean -fd -e notes asks"      "$REPO" "git clean -fd -e notes"

# --- checkout ---
# Path-scoped checkout (after `--`) of a clean path or a clean directory is a
# no-op: it passes silently. A dirty, staged or untracked named path, a
# directory holding one dirty file, a variable path word and the branch-moving
# forms keep the ask.
pass "checkout <sha> -- a clean path passes silently" "$REPO" "git checkout $(git -C "$REPO" rev-parse HEAD) -- f"
pass "checkout -- f (clean path passes silently)" "$REPO" "git checkout -- f"
pass "checkout HEAD -- f (clean path passes silently)" "$REPO" "git checkout HEAD -- f"
pass "checkout HEAD -- d (clean dir passes silently)" "$REPO" "git checkout HEAD -- d"
deny "checkout HEAD -- an unstaged path denies" "$WT_DIRTY" "git checkout HEAD -- f"
deny "checkout HEAD -- a staged path denies" "$WT_DIRTY" "git checkout HEAD -- staged-f"
deny "checkout HEAD -- an untracked path denies" "$WT_DIRTY" "git checkout HEAD -- new-file"
deny "checkout HEAD -- a dir holding one dirty file denies" "$WT_DIRTY" "git checkout HEAD -- d"
ask  "checkout <sha> -- \$P (variable path) asks" "$REPO" "git checkout $(git -C "$REPO" rev-parse HEAD) -- \$P"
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
ask  "checkout \$X (unexpanded var) asks" "$REPO" "git checkout \$X"   # TASK-603: was a pass; an unresolvable positional now asks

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
deny "git -C repo restore a dirty path" "$NOGIT" "git -C $WT_DIRTY restore f"
ask  "cd repo && clean -xdf"        "$NOGIT" "cd $REPO && git clean -xdf"
ask  "chain: status then reset"     "$REPO" "git status && git reset --hard HEAD~1"
ask  "git -c opt reset --hard"      "$REPO" "git -c core.x=y reset --hard"
pass "destructive in a non-repo passes" "$NOGIT" "git clean -fd"
pass "unresolvable cd from a non-repo payload cwd passes" "$NOGIT" "cd \$NOPE_UNSET/x && git reset --hard"
deny "unresolvable cd is judged in the payload cwd repo" "$WT_DIRTY" "cd \$NOPE_UNSET/x && git checkout -- f"
ask  "cd \$(git rev-parse --show-toplevel) && clean -fdx" "$REPO" "cd \"\$(git rev-parse --show-toplevel)\" && git clean -fdx"
ask  "git -C \$(toplevel) reset --hard" "$REPO" "git -C \"\$(git rev-parse --show-toplevel)\" reset --hard"

# --- xargs / parallel: more words reach git than the text shows (stdin, an
# arg file, `:::` inputs), and they can be paths, so a checkout or a
# worktree-touching restore under one asks whatever the written words say.
ask  "xargs git checkout -- (paths from stdin)" "$REPO" "git diff --name-only | xargs git checkout --"
ask  "xargs -0 git checkout HEAD -- (paths from stdin)" "$REPO" "git ls-files -m -z | xargs -0 git checkout HEAD --"
ask  "xargs git checkout (no --, paths from stdin)" "$REPO" "git ls-files -m | xargs git checkout"
ask  "xargs -n1 git checkout main (stdin may add paths)" "$REPO" "git ls-files -m | xargs -n1 git checkout main"
ask  "xargs git checkout -- f (a clean named path, more from stdin)" "$REPO" "git ls-files -m | xargs git checkout -- f"
ask  "xargs -a list git checkout -- (paths from a file)" "$REPO" "xargs -a list git checkout --"
ask  "parallel git checkout -- (paths from stdin)" "$REPO" "git ls-files -m | parallel git checkout --"
ask  "parallel git checkout -- :::: list (paths from a file)" "$REPO" "parallel git checkout -- :::: list"
ask  "xargs git restore -- f (a clean named path, more from stdin)" "$REPO" "git ls-files -m | xargs git restore -- f"
ask  "xargs git restore --source=HEAD~1 -- f (clean, more from stdin)" "$REPO" "git ls-files -m | xargs git restore --source=HEAD~1 -- f"
ask  "xargs git restore (paths from stdin)" "$REPO" "git ls-files -m | xargs git restore"
ask  "xargs git clean -fd"          "$REPO" "git ls-files -o | xargs git clean -fd"
ask  "env + xargs git checkout --"  "$REPO" "git ls-files -m | env LC_ALL=C xargs git checkout --"
deny "xargs git checkout -- a dirty named path still denies" "$WT_DIRTY" "git ls-files -m | xargs git checkout -- f"
# ordinary xargs/parallel use that must still pass
pass "xargs git restore --staged (unstage only) passes" "$REPO" "git diff --cached --name-only | xargs git restore --staged"
pass "xargs git clean -n passes"    "$REPO" "git ls-files -o | xargs git clean -n"
pass "xargs git reset -- (unstage) passes" "$REPO" "git diff --cached --name-only | xargs git reset --"
pass "xargs git add passes (word checkout elsewhere)" "$REPO" "git ls-files -m | xargs git add; git checkout main"
pass "xargs git branch -d passes"   "$REPO" "git branch --merged | grep -v checkout | xargs git branch -d"
pass "xargs grep checkout passes"   "$REPO" "git ls-files | xargs grep -l checkout"
pass "xargs git diff -- passes (word restore elsewhere)" "$REPO" "git ls-files -m | xargs git diff -- ; echo restore"
pass "xargs git switch passes"      "$REPO" "echo main | xargs git switch"
pass "xargs git checkout -- in a non-repo passes" "$NOGIT" "ls | xargs git checkout --"
pass "checkout main -- without a runner still passes" "$REPO" "git ls-files -m | cat; git checkout main --"
HOOK_ENV=(-u SYG_DISCARD_TEMP_ROOTS_OVERRIDE)
pass "temp-root repo, seam unset: xargs git checkout -- passes" "$REPO" "git ls-files -m | xargs git checkout --"
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE=)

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
# a non-literal path word keeps the ask, so the reason is produced at all
# (a literal clean path passes silently now)
run_hook "$REPO" "git restore \$P $long"
reason=$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$LAST_OUT" 2>/dev/null)
needle='git restore $P xxxx'
if [[ "$reason" != *"$long"* ]] && [[ "$reason" == *"$needle"* ]]; then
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

# --- git pointed at another tree: the directory's own state is no excuse ---
HOOK_ENV=(-u SYG_DISCARD_TEMP_ROOTS_OVERRIDE)
ask  "re-pointed: temp repo with --work-tree=, checkout . asks" "$NOGIT" "git -C $REPO --work-tree=\"\$HOME/proj\" checkout ."
ask  "re-pointed: temp repo with a separate --work-tree word asks" "$NOGIT" "git -C $REPO --work-tree \"\$HOME/proj\" checkout ."
ask  "re-pointed: temp repo with --git-dir=, reset --hard asks" "$NOGIT" "git -C $REPO --git-dir=\"\$HOME/proj/.git\" reset --hard"
ask  "re-pointed: temp repo with GIT_WORK_TREE= in front asks" "$NOGIT" "GIT_WORK_TREE=\"\$HOME/proj\" git -C $REPO clean -fd"
ask  "re-pointed: temp repo with GIT_DIR= in front asks" "$NOGIT" "GIT_DIR=\"\$HOME/proj/.git\" git -C $REPO reset --hard"
ask  "re-pointed: temp repo with GIT_DIR exported earlier asks" "$NOGIT" "export GIT_DIR=\"\$HOME/proj/.git\"; git -C $REPO reset --hard"
ask  "re-pointed: declare -n alias export GIT_DIR in temp repo asks" "$NOGIT" "declare -n r=GIT_DIR; r=\"\$HOME/proj/.git\"; export r; git -C $REPO reset --hard"
ask  "re-pointed: GIT_DIR= on bash -c around temp repo reset --hard asks" "$NOGIT" "GIT_DIR=\"\$HOME/proj/.git\" bash -c \"git -C $REPO reset --hard\""
ask  "re-pointed: GIT_WORK_TREE= on bash -c around temp repo checkout . asks" "$NOGIT" "GIT_WORK_TREE=\"\$HOME/proj\" bash -c \"git -C $REPO checkout .\""
ask  "re-pointed: GIT_DIR= on bash heredoc around temp repo reset --hard asks" "$NOGIT" $'GIT_DIR="$HOME/proj/.git" bash <<\'EOF\'\ngit -C '"$REPO"$' reset --hard\nEOF'
pass "re-pointed control: GIT_DIR=/x bash -c true then temp reset --hard passes" "$NOGIT" "GIT_DIR=/x bash -c 'true'; git -C $REPO reset --hard"
pass "re-pointed control: FOO=1 bash -c around temp reset --hard passes" "$NOGIT" "FOO=1 bash -c \"git -C $REPO reset --hard\""
ask  "re-pointed: non-repo cwd with --git-dir and --work-tree reset --hard asks" "$NOGIT" "git --git-dir=\"$REPO/.git\" --work-tree=\"$REPO\" reset --hard"
ask  "re-pointed: non-repo cwd with GIT_DIR and GIT_WORK_TREE reset --hard asks" "$NOGIT" "GIT_DIR=\"$REPO/.git\" GIT_WORK_TREE=\"$REPO\" git reset --hard"
pass "re-pointed control: plain reset --hard from non-repo cwd passes" "$NOGIT" "git reset --hard"
ask  "re-pointed: -c core.worktree= in temp repo reset --hard asks" "$NOGIT" "git -C $REPO -c core.worktree=\"\$HOME/proj\" reset --hard"
ask  "re-pointed: --config-env=core.worktree= in temp repo reset --hard asks" "$NOGIT" "git -C $REPO --config-env=core.worktree=VAR reset --hard"
ask  "re-pointed: -c include.path= in temp repo reset --hard asks" "$NOGIT" "git -C $REPO -c include.path=/x reset --hard"
ask  "re-pointed: -c includeIf. path= in temp repo reset --hard asks" "$NOGIT" "git -C $REPO -c includeIf.gitdir:/tmp/.path=/x reset --hard"
ask  "re-pointed: GIT_CONFIG_GLOBAL= in front of temp repo reset --hard asks" "$NOGIT" "GIT_CONFIG_GLOBAL=/x git -C $REPO reset --hard"
ask  "re-pointed: git config core.worktree then reset --hard in temp repo asks" "$NOGIT" "git -C $REPO config core.worktree /x; git -C $REPO reset --hard"
pass "re-pointed control: git config --get core.worktree then reset --hard passes" "$NOGIT" "git -C $REPO config --get core.worktree; git -C $REPO reset --hard"
ask  "re-pointed: env -S '-i GIT_DIR=/x git' in temp repo reset --hard asks" "$NOGIT" "env -S '-i GIT_DIR=/x git -C $REPO reset --hard'"
pass "re-pointed control: -c user.name=t in temp repo reset --hard passes" "$NOGIT" "git -C $REPO -c user.name=t reset --hard"
ask  "re-pointed: single-path checkout with --work-tree absent in temp repo asks" "$NOGIT" "git -C $REPO --work-tree=\"\$HOME/proj\" checkout absent_only_in_real.py"
ask  "re-pointed: single-path checkout from non-repo cwd with --git-dir --work-tree asks" "$NOGIT" "git --git-dir=\"$REPO/.git\" --work-tree=\"\$HOME/proj\" checkout absent_only_in_real.py"
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE="$REPO")
ask  "re-pointed: env -C outside temp repo after cd temp asks" "$NOGIT" "cd $REPO && env -C $REPO2 git reset --hard"
ask  "re-pointed: env -C unknown dir after cd temp asks" "$NOGIT" "cd $REPO && env -C \"\$UNKNOWN\" git reset --hard"
pass "re-pointed control: env -C temp repo passes" "$NOGIT" "env -C $REPO git reset --hard"
HOOK_ENV=(-u SYG_DISCARD_TEMP_ROOTS_OVERRIDE)
pass "unrelated assignments: the temp repo still passes" "$NOGIT" "export FOO=1; BAR=2 git -C $REPO reset --hard"
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE=)
ask  "re-pointed: env - in non-temp repo reset --hard asks" "$REPO" "env - git reset --hard"
ask  "re-pointed: env -S '- git' in non-temp repo reset --hard asks" "$REPO" "env -S '- git reset --hard'"
ask  "re-pointed: /usr/bin/env - in non-temp repo reset --hard asks" "$REPO" "/usr/bin/env - git reset --hard"
pass "re-pointed control: non-temp single-path checkout main without --work-tree passes" "$NOGIT" "git -C $REPO checkout main"
ask  "re-pointed: step0_heal with GIT_DIR= in front asks" "$WT_AGENT" "GIT_DIR=\"\$HOME/proj/.git\" git reset --hard"
ask  "re-pointed: step0_heal with --git-dir and --work-tree asks" "$WT_AGENT" "git --git-dir=\"$REPO/.git\" --work-tree=\"$REPO\" reset --hard"
ask  "re-pointed: step0_heal with -c core.worktree= asks" "$WT_AGENT" "git -c core.worktree=\"$REPO\" reset --hard"
ask  "re-pointed: step0_heal with GIT_DIR= on bash -c asks" "$WT_AGENT" "GIT_DIR=\"$REPO/.git\" bash -c 'git reset --hard'"
ask  "re-pointed: step0_heal with env -C REPO asks" "$WT_AGENT" "env -C \"$REPO\" git reset --hard"
pass "re-pointed control: step0_heal plain reset --hard passes" "$WT_AGENT" "git reset --hard"
pass "control: checkout of a clean path passes" "$NOGIT" "git -C $REPO checkout -- f"
ask  "re-pointed: a path clean here, with --work-tree=, asks" "$NOGIT" "git -C $REPO --work-tree=\"\$HOME/proj\" checkout -- f"
ask  "re-pointed: a path clean here, with GIT_DIR= in front, asks" "$NOGIT" "GIT_DIR=\"\$HOME/proj/.git\" git -C $REPO restore f"
deny "re-pointed: a path dirty here still denies" "$NOGIT" "git -C $REPO --work-tree=\"\$HOME/proj\" checkout -- e/a"
pass "a path word that only looks like a variable name still passes" "$REPO" "git checkout HEAD -- GIT_DIR_notes"

# --- step-0 heal (rule 2) ---
pass "heal: clean linked worktree-agent-x tree, reset --hard <sha>" "$WT_AGENT" "git reset --hard $(git -C "$REPO" rev-parse HEAD)"
pass "heal: via git -C from another dir" "$NOGIT" "git -C $WT_AGENT reset --hard HEAD"
ask  "heal does not cover --merge" "$WT_AGENT" "git reset --merge"
ask  "heal does not cover clean"   "$WT_AGENT" "git clean -fd"
deny "restore a dirty directory path denies" "$WT_DIRTY" "git restore d"
ask  "same reset asks on a dirty linked agent tree" "$WT_DIRTY" "git reset --hard HEAD"
ask  "same reset asks on a linked tree on a non-agent branch" "$WT_PLAIN" "git reset --hard HEAD"
ask  "same reset asks on the main tree" "$REPO" "git reset --hard HEAD"
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE= SYG_WORKTREE_BRANCH_RE='^wt-')
pass "custom SYG_WORKTREE_BRANCH_RE honoured (wt- branch heals)" "$WT_PLAIN" "git reset --hard HEAD"
ask  "custom SYG_WORKTREE_BRANCH_RE: worktree-agent- no longer matches" "$WT_AGENT" "git reset --hard HEAD"
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE= 'SYG_WORKTREE_BRANCH_RE=(')
ask  "invalid SYG_WORKTREE_BRANCH_RE matches nothing" "$WT_AGENT" "git reset --hard HEAD"
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE=)

# --- the delegation skill's shipped step-0 block, judged from a payload cwd
# --- that is NOT the worktree (the live false-positive shape: a headless
# --- worker launches in the main checkout and runs the block verbatim).
# --- The block is EXTRACTED from skills/delegation/SKILL.md at probe time —
# --- the single fenced bash block containing REQ= — so a drift there (an
# --- apostrophe back in a comment, the identity gate gone) is caught by
# --- these rows, because the extracted text is what they test. Extraction
# --- fails the probe loudly. The shipped block is kept quote-balanced so
# --- the other quote-reading guards can parse it; the setup check below
# --- holds that. ---
REQ_SHA=$(git -C "$REPO" rev-parse HEAD)
SKILL_MD="$SCRIPT_DIR/../skills/delegation/SKILL.md"
[ -f "$SKILL_MD" ] || { echo "FAIL [setup]: missing $SKILL_MD"; exit 1; }
SKILL_BLOCK=$(python3 -I -B - "$SKILL_MD" "$SCRIPT_DIR/lib" <<'PYEOF'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
hits = [b for b in re.findall(r"```bash\n(.*?)\n```", text, re.S) if "REQ=" in b]
if len(hits) != 1:
    sys.stderr.write(
        "FAIL [setup]: expected exactly one fenced bash block containing REQ= in SKILL.md, found %d\n"
        % len(hits)
    )
    sys.exit(1)
sys.path.insert(0, sys.argv[2])
from shell_quotes import strip_quoted_indexed
if strip_quoted_indexed(hits[0]) is None:
    sys.stderr.write(
        "FAIL [setup]: the SKILL.md step-0 block is quote-unbalanced; keep it balanced so the quote-reading guards can parse it\n"
    )
    sys.exit(1)
sys.stdout.write(hits[0])
PYEOF
) || { echo "FAIL [setup]: could not extract the step-0 block from SKILL.md"; exit 1; }
[ -n "$SKILL_BLOCK" ] || { echo "FAIL [setup]: SKILL.md step-0 block extraction came back empty"; exit 1; }

# The fence ships as TWO self-contained commands split on the marker line
# (the same string tests/delegation-step0.probe.sh splits on); the two-command
# rows below judge each command as its own hook call, the joined rows keep
# judging the whole fence as one text (back-compat pins).
STEP0_MARKER='# --- step 0 runs as TWO shell calls: folder-change-capped guards judge per command ---'
SKILL_CMD1_TXT=$(printf '%s\n' "$SKILL_BLOCK" | awk -v m="$STEP0_MARKER" 'index($0, m) == 1 {exit} {print}')
SKILL_CMD2_TXT=$(printf '%s\n' "$SKILL_BLOCK" | awk -v m="$STEP0_MARKER" 'seen {print} index($0, m) == 1 {seen=1}')
[ -n "$SKILL_CMD1_TXT" ] || { echo "FAIL [setup]: step-0 command 1 split came back empty (marker drifted?)"; exit 1; }
[ -n "$SKILL_CMD2_TXT" ] || { echo "FAIL [setup]: step-0 command 2 split came back empty (marker drifted?)"; exit 1; }

skill_cmd() {  # the extracted block with WT=$1 and optional REQ=${2:-$REQ_SHA} filled
  local blk req=${2:-$REQ_SHA}
  blk=$(printf '%s\n' "$SKILL_BLOCK" \
    | sed -e "s|^REQ=.*|REQ=$req   # probe|" \
          -e "s|^WT=.*|WT='$1'   # the unit worktree path, filled whenever the dispatcher knows it; empty for a harness-cut isolation tree|")
  printf '%s' "$blk"
}

skill_cmd1() {  # command 1 (identity guard) with REQ and its WT value filled
  local blk
  blk=$(printf '%s\n' "$SKILL_CMD1_TXT" \
    | sed -e "s|^REQ=.*|REQ=$REQ_SHA   # probe|" \
          -e "s|^WT=.*|WT='$1'   # the unit worktree path, filled whenever the dispatcher knows it; empty for a harness-cut isolation tree|")
  printf '%s' "$blk"
}

skill_cmd2() {  # command 2 (base self-heal) with WT=$1 and optional REQ=${2:-$REQ_SHA} filled
  local blk req=${2:-$REQ_SHA}
  blk=$(printf '%s\n' "$SKILL_CMD2_TXT" \
    | sed -e "s|^REQ=.*|REQ=$req   # probe|" \
          -e "s|^WT=.*|WT='$1'|")
  printf '%s' "$blk"
}

# --- two-command transport (the shipped shape): command 1 (identity guard)
# --- and command 2 (the self-heal) are separate hook calls from the
# --- main-repo payload cwd. Command 1 judges no git destructive form and
# --- stays silent; command 2 carries the heal skeleton the allowance judges,
# --- asserting identity via realpath without a cd.
pass "skill step-0 command 1 alone from the main-repo payload cwd is silent" "$REPO" "$(skill_cmd1 "$WT_AGENT")"
pass "skill step-0 command 2 alone (cd-less identity assert), clean linked agent worktree, payload cwd is the main repo" "$REPO" "$(skill_cmd2 "$WT_AGENT")"
deny "skill step-0 command 2 alone with a dirty WT tree" "$REPO" "$(skill_cmd2 "$WT_DIRTY")"
deny "skill step-0 command 2 alone with a wrong-branch WT tree" "$REPO" "$(skill_cmd2 "$WT_PLAIN")"
deny "skill step-0 command 2 alone with WT naming the main tree (not linked)" "$REPO" "$(skill_cmd2 "$REPO")"
ask  "skill step-0 command 2 alone with a variable in the WT value" "$REPO" "$(skill_cmd2 '$VARPATH')"

# --- finding 6 (round 2): the fence judged whole keeps its allowance through
# --- the heal matcher's rule (ii) pass path (a complete, clean command-1
# --- skeleton before the heal gate) — the joined back-compat pass pin.
pass "skill step-0 fence judged whole (rule (ii) pass path), clean linked agent worktree" "$REPO" "$(skill_cmd "$WT_AGENT")"

# --- finding 1 (round 2): command 2 with WT='' from a main checkout
# --- genuinely on a worktree-agent-* branch (REPO_F1, clean) still asks —
# --- the step-0 heal path refuses a main checkout (not a linked worktree)
# --- and wt_literal_verdict's no-literal path keeps the ask. The paired
# --- pass row pins the isolation path it must not disturb: the same
# --- command from the linked agent worktree itself is excused by
# --- step0_heal, not by the WT literal.
ask  "heal command with WT='' from a clean agent-branch main checkout asks" "$REPO_F1" "$(skill_cmd2 '')"
pass "heal command with WT='' from the linked agent worktree itself is silent (isolation path)" "$WT_AGENT" "$(skill_cmd2 '')"

# --- finding 2 (round 2): the heal-command skeleton fails closed — each
# --- piece deleted, altered or preceded keeps the ask. All rows judge
# --- command 2 alone from the main-repo payload cwd.
heal_cmd2=$(skill_cmd2 "$WT_AGENT")
ask  "heal command with the whole gate line deleted, asks" "$REPO" \
  "$(printf '%s\n' "$heal_cmd2" | sed '/^\[ -z "\$WT" \]/d')"
ask  "heal command with the gate's abort arm deleted, asks" "$REPO" \
  "$(printf '%s\n' "$heal_cmd2" | sed 's/ || { echo "STOP: not in the unit worktree.*//')"
ask  "heal command with a cd line before the gate, asks" "$REPO" "cd $REPO
$heal_cmd2"
ask  "heal command with a git -C log line before the gate, asks" "$REPO" "git -C $REPO log --oneline -1
$heal_cmd2"
ask  "heal command with REQ bound to a substitution, asks" "$REPO" \
  "$(printf '%s\n' "$heal_cmd2" | sed "s|^REQ=.*|REQ=\$(git rev-parse HEAD)|")"
ask  "heal command with REQ value in backticks, asks" "$REPO" \
  "$(printf '%s\n' "$heal_cmd2" | sed "s|^REQ=.*|REQ=\`git rev-parse HEAD\`|")"
ask  "heal command with the gate reading -z OTHER instead of WT, asks" "$REPO" \
  "$(printf '%s\n' "$heal_cmd2" | sed 's/\[ -z "\$WT" \]/[ -z "\$OTHER" ]/')"
ask  "heal command with a cd between the head_sha binding and the heal if, asks" "$REPO" \
  "$(printf '%s\n' "$heal_cmd2" | sed "/^head_sha=/a cd $REPO")"
ask  "heal command with a cd between two heal conditions, asks" "$REPO" \
  "$(printf '%s\n' "$heal_cmd2" | sed "/cat-file/a cd $REPO")"
ask  "heal command with a cd after the closing fi, asks" "$REPO" \
  "$(printf '%s\n' "$heal_cmd2" | sed "/^fi$/a cd $REPO")"

# --- finding 3 (round 2): the gate's comparison replaced by an always-true
# --- form — its second bracket reads [ "$WT" = "$(echo "$WT"
# --- 2>/dev/null)" ], whose spans split identically but whose pwd side is
# --- not the shipped $(pwd -P) and whose substitution is not the shipped
# --- realpath, so the new span value checks refuse the allowance.
ask  "heal gate with an always-true comparison asks" "$REPO" \
  "$(printf '%s\n' "$heal_cmd2" | sed 's/\[ "\$(pwd -P)" = "\$(realpath "\$WT" 2>\/dev\/null)" \]/[ "\$WT" = "\$(echo "\$WT" 2>\/dev\/null)" ]/')"

# A deny names its route on a second line (the cause sentence rides the first):
# the step-0 deny for a dirty WT tree (4 porcelain entries in the fixture), the
# path-scoped deny for a staged or unstaged named path.
deny_line "skill step-0 command 2 with a dirty WT tree names the dirty count and route" "$REPO" \
  "$(skill_cmd2 "$WT_DIRTY")" \
  "route: commit or clean the unit worktree (4 path(s) dirty), then rerun the step-0 self-heal command (the second step-0 command) - the self-heal's reset is unreachable while the tree is dirty"
deny_line "checkout HEAD -- an unstaged path denies with the commit-or-snapshot route" "$WT_DIRTY" \
  "git checkout HEAD -- f" "route: commit or snapshot the named paths first, then retry"

# A deny has no prompt behind it, so its reason must not tell the reader to
# approve one; an ask reason still does. One deny row per deny exit.
# reason_text <label> <cwd> <command> <deny|ask> <must-contain> <must-not-contain>...
reason_text() {
  local label=$1 cwd=$2 cmd=$3 want=$4 has=$5 bad decision reason why=""
  shift 5
  count=$((count + 1))
  run_hook "$cwd" "$cmd"
  decision=$(jq -r '.hookSpecificOutput.permissionDecision' <<<"$LAST_OUT" 2>/dev/null)
  reason=$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$LAST_OUT" 2>/dev/null)
  if [ "$LAST_RC" != 0 ] || [ -n "$LAST_ERR" ] || [ "$decision" != "$want" ]; then
    why="rc=$LAST_RC stderr=$LAST_ERR decision=$decision"
  elif [[ "$reason" != *"$has"* ]]; then
    why="reason lacks '$has'"
  else
    for bad in "$@"; do
      [[ "$reason" != *"$bad"* ]] || why="reason carries '$bad'"
    done
  fi
  if [ -z "$why" ]; then
    echo "ok   [$label]: $want + reason text"
  else
    echo "FAIL [$label]: $why: $reason"
    fail=1
  fi
}
reason_text "deny text: step-0 command 2, dirty WT tree" "$REPO" "$(skill_cmd2 "$WT_DIRTY")" \
  deny "there is no prompt to approve" "approve the prompt." "Ask the owner"
reason_text "deny text: step-0 command 2, wrong-branch WT tree" "$REPO" "$(skill_cmd2 "$WT_PLAIN")" \
  deny "there is no prompt to approve" "approve the prompt." "Ask the owner"
reason_text "deny text: dirty named path, tracked change" "$WT_DIRTY" "git checkout HEAD -- f" \
  deny "there is no prompt to approve" "approve the prompt." "Ask the owner"
reason_text "deny text: dirty named path, untracked only" "$WT_DIRTY" "git checkout HEAD -- new-file" \
  deny "there is no prompt to approve" "approve the prompt." "Ask the owner"
reason_text "ask text keeps the approve sentence" "$REPO" "git reset --hard HEAD~1" \
  ask "approve the prompt." "Refused:"

# --- an odd quote anywhere in the command does not switch the guard off: the
# --- walk handles comments and open quotes, so a git form is judged wherever
# --- it sits. The step-0 block is judged with an apostrophe in its comment too.
# --- Bounds: an unterminated quote is judged as written. ---
apos_cmd() {  # the extracted block with an apostrophe in its REQ comment
  skill_cmd "$1" | sed "s|^REQ=\(.*\)# probe\$|REQ=\1# round-1's lows|"
}
block_with() {  # $1: a block; $2: text put on its own line(s) just before its head_sha= line
  printf '%s\n' "$1" | TXT="$2" awk 'index($0, "head_sha=") == 1 && !done { print ENVIRON["TXT"]; done = 1 } { print }'
}
ask  "apostrophe in a comment before a reset asks" "$REPO" $'# it\'s\ngit reset --hard HEAD~1'
ask  "apostrophe in a trailing comment asks" "$REPO" "git reset --hard HEAD~1 # it's"
ask  "reset before a later open quote asks" "$REPO" $'git reset --hard HEAD~1\necho \'oops'
ask  "reset after an open quote on its line asks" "$REPO" "echo 'oops; git reset --hard HEAD~1"
ask  "private-use character does not switch the guard off" "$REPO" "echo "$'\xee\x80\x80'"; git reset --hard HEAD~1"
ask  "73 KB command with an open quote still asks" "$REPO" "$BIGPAD; git reset --hard HEAD~1; echo 'oops"
pass "apostrophe in a comment before a harmless git command passes" "$REPO" $'# it\'s\ngit checkout main'
pass "step-0 block with an apostrophe in a comment, clean agent worktree" "$REPO" "$(apos_cmd "$WT_AGENT")"
deny "step-0 block with an apostrophe in a comment, dirty WT tree" "$REPO" "$(apos_cmd "$WT_DIRTY")"
ask  "step-0 block with an apostrophe in a comment and a second reset asks" "$REPO" "$(apos_cmd "$WT_AGENT")"$'\n'"git reset --hard HEAD~1"
ask  "step-0 block with an apostrophe in a comment and a cd before the reset asks" "$REPO" "$(apos_cmd "$WT_AGENT" | sed "s|^head_sha=.*|echo x#y; cd $REPO|")"
ask  "step-0 block with an open quote after it asks" "$REPO" "$(skill_cmd "$WT_AGENT")"$'\n'"echo 'oops"
ask  "step-0 block with a WT_REAL rebind behind a \${x:-a #b} asks" "$REPO" "$(block_with "$(apos_cmd "$WT_AGENT")" ': ${x:-a #b}; WT_REAL=$WT_DIRTY')"
ask  "step-0 block with a GIT_DIR rebind behind an arithmetic # asks" "$REPO" "$(block_with "$(apos_cmd "$WT_AGENT")" ': $(( 1 #b )); GIT_DIR=$WT_DIRTY/.git')"
ask  "step-0 block with a WT_REAL rebind between two comment apostrophes asks" "$REPO" "$(block_with "$(skill_cmd "$WT_AGENT")" $'# it\'s\nWT_REAL=$WT_DIRTY\n# don\'t')"
pass "step-0 block with two comment apostrophes and no rebind between passes" "$REPO" "$(block_with "$(skill_cmd "$WT_AGENT")" $'# it\'s\necho ok\n# don\'t')"

# --- the NEW skeleton (the self-heal command judged alone) is pinned by its
# --- own tokenizer rows: an apostrophe in a comment must not break the
# --- skeleton (pass alone, ask with a second reset), and a WT_REAL rebind
# --- injected between the heal command's gate and its head_sha line keeps
# --- the ask (fail closed).
apos_cmd2() {  # command 2 with an apostrophe in its REQ comment
  skill_cmd2 "$1" | sed "s|^REQ=\(.*\)# probe\$|REQ=\1# round-1's lows|"
}
pass "heal command alone with an apostrophe in a comment, clean agent worktree" "$REPO" "$(apos_cmd2 "$WT_AGENT")"
ask  "heal command with an apostrophe in a comment and a second reset asks" "$REPO" "$(apos_cmd2 "$WT_AGENT")"$'\n'"git reset --hard HEAD~1"
ask  "heal command with a WT_REAL rebind before its head_sha line asks" "$REPO" "$(block_with "$(apos_cmd2 "$WT_AGENT")" 'WT_REAL=$WT_DIRTY')"

# --- rows pin the fail-closed sides of the WT-literal allowance's identity-
# --- gate requirement (the gate must sit in the quote-stripped text before
# --- the judged reset --hard) and the config-independent clean-path
# --- porcelain. R1-R9 ask (each through the named hole); R12 passes. ---

# R1: the reviewer's concrete hole - the WT literal names the clean unit
# worktree but the reset runs (via cd) in the main checkout; the block's
# identity gate is absent, so the allowance must refuse.
ask  "R1: WT literal + cd to the main checkout, no identity gate, asks" "$REPO" "WT='$WT_AGENT'
cd $REPO && git reset --hard $REQ_SHA"

# R2: the judged reset sits in a clean linked sibling worktree on a non-agent
# branch (the heal does not cover it) and the WT literal names a valid tree;
# without the gate requirement this passed silently.
ask  "R2: reset in a clean linked sibling tree, WT names a valid tree, no gate, asks" "$WT_PLAIN" "WT='$WT_AGENT'
git reset --hard"

# R3: the verbatim block with the WT literal naming a valid unit worktree of a
# DIFFERENT repo: the same-repo tie refuses even though the gate is present,
# and the deny names the repo mismatch.
deny_cause "R3: WT names another repo's worktree (verbatim block), denies" "$REPO" "$(skill_cmd "$WT2")" "belongs to a different repository"

# R4: two distinct WT values refuse the allowance outright.
ask  "R4: two distinct WT values, asks" "$REPO" "WT='$WT_AGENT'
WT='$WT_PLAIN'
cd $REPO && git reset --hard $REQ_SHA"

# R5: a double-quoted WT value refuses the allowance outright.
ask  "R5: double-quoted WT value, asks" "$REPO" "WT=\"$WT_AGENT\"
cd $REPO && git reset --hard $REQ_SHA"

# R6: a relative WT value refuses the allowance outright.
ask  "R6: relative WT value, asks" "$REPO" "WT='rel/path'
cd $REPO && git reset --hard $REQ_SHA"

# R7: the verbatim block MINUS the identity-gate line pins the gate
# requirement itself (clean WT, judged from the main checkout).
nogate_block=$(skill_cmd "$WT_AGENT" | sed '/^[[:space:]]*{ \[ -n "\$WT_REAL" \]/d')
[ "$nogate_block" != "$(skill_cmd "$WT_AGENT")" ] || { echo "FAIL [setup]: R7 gate-line strip removed nothing"; exit 1; }
ask  "R7: verbatim block minus the identity-gate line, asks" "$REPO" "$nogate_block"

# R8: the gate text inside quotes is inert and must never match.
ask  "R8: identity gate inside quotes (inert), asks" "$REPO" "WT='$WT_AGENT'
echo '{ [ -n \"\$WT_REAL\" ] && [ \"\$(pwd -P)\" = \"\$WT_REAL\" ]; }'; git reset --hard $REQ_SHA"

# R9: gate text AFTER the reset never boxes it.
ask  "R9: reset before the gate text, asks" "$REPO" "WT='$WT_AGENT'
git reset --hard $REQ_SHA && { [ -n \"\$WT_REAL\" ] && [ \"\$(pwd -P)\" = \"\$WT_REAL\" ]; }"

# R10: status.showUntrackedFiles=no must not hide untracked files from the
# clean-path check (config-independence of the porcelain call).
git -C "$REPO" config status.showUntrackedFiles no
deny "R10: untracked file under the path with showUntrackedFiles=no, denies" "$REPO" "git checkout HEAD -- u-dir"

# R11: an ignored file under a path checked out from a ref other than
# HEAD/index: the ref can overwrite it, so --ignored=matching keeps the hit.
deny "R11: ignored file under a ref-source path, denies" "$REPO" "git checkout dgsrc -- ignd"

# R12: the same ignored file under a HEAD-source checkout: HEAD/index sources
# can only clobber tracked-and-modified files, which plain porcelain sees.
pass "R12: ignored file under a HEAD-source path passes silently" "$REPO" "git checkout HEAD -- ignd"
git -C "$REPO" config --unset status.showUntrackedFiles

# --- structure rows: the allowance must match the shipped block's STRUCTURE
# --- (WT_REAL binding line, gate with its abort arm, clean spans between
# --- arm/else/fi/reset), and brace or leading-tilde path words cannot
# --- escape the clean-path and checkout-single checks. ---

# R13: the gate text with NO abort arm: its failure would not exit, so the
# shipped skeleton is absent and the allowance refuses.
ask  "R13: identity gate without an abort arm, asks" "$REPO" "WT='$WT_AGENT'
{ [ -n \"\$WT_REAL\" ] && [ \"\$(pwd -P)\" = \"\$WT_REAL\" ]; }
git reset --hard $REQ_SHA"

# R14: the shipped skeleton with a cd injected between the abort arm and the
# reset: span A (arm to else) is unclean, the allowance refuses.
gate_cd_block=$(skill_cmd "$WT_AGENT" | sed "/^[[:space:]]*{ \[ -n \"\$WT_REAL\" \]/a cd $REPO")
[ "$gate_cd_block" != "$(skill_cmd "$WT_AGENT")" ] || { echo "FAIL [setup]: R14 cd insert changed nothing"; exit 1; }
ask  "R14: cd between the abort arm and the reset, asks" "$REPO" "$gate_cd_block"

# R15: WT_REAL re-bound from the running directory: the gate passes vacuously
# while the reset hits the main checkout, and the binding line has no
# `$(cd "$WT" ...)` shape, so the allowance refuses.
ask  "R15: WT_REAL re-bound from pwd -P (gate passes vacuously), asks" "$REPO" "WT='$WT_AGENT'
WT_REAL=\$(pwd -P)
{ [ -n \"\$WT_REAL\" ] && [ \"\$(pwd -P)\" = \"\$WT_REAL\" ]; } || { echo \"STOP: not in the unit worktree\"; exit 1; }
git reset --hard $REQ_SHA"

# R16: the verbatim block with a dead cd INSIDE the else branch stays a
# silent pass: a parsed WT is never empty, so the else branch never runs and
# the else..fi region is deliberately not scanned (P3).
deadelse_block=$(skill_cmd "$WT_AGENT" | sed "/^else$/a cd $NOGIT   # dead: the WT value is never empty")
[ "$deadelse_block" != "$(skill_cmd "$WT_AGENT")" ] || { echo "FAIL [setup]: R16 dead-cd insert changed nothing"; exit 1; }
pass "R16: verbatim block with a dead cd inside the else branch passes" "$REPO" "$deadelse_block"

# R17: a brace path word: bash expands e/{a,b} into e/a e/b (e/a is dirty
# tracked), the unexpanded word would match no pathspec, so the ask stands.
ask  "R17: brace path word e/{a,b} with a dirty tracked e/a, asks" "$REPO" "git checkout HEAD -- e/{a,b}"

# R18: the same brace word as a single positional: the unexpanded word lexists
# nowhere, which used to excuse the form while bash expanded it into e/a e/b.
ask  "R18: brace single-positional checkout e/{a,b}, asks" "$REPO" "git checkout e/{a,b}"

# --- the allowance excuses only the block's own reset --hard: the text must
# --- carry exactly one of them, so a second one chained after the block (in
# --- any tree) keeps the ask, and the if header is anchored and value-checked
# --- like the binding line. ---

# R19: the verbatim block followed by a chained cd to the main checkout and a
# second reset --hard: the trailing reset runs in the main checkout and the
# block's skeleton must not excuse it.
ask  "R19: verbatim block chained with cd + reset --hard, asks" "$REPO" "$(skill_cmd "$WT_AGENT")
cd '$REPO' && git reset --hard $REQ_SHA"

# R20: the same shape with git -C: the trailing reset names the main checkout
# without a cd, and the single-reset rule must still refuse the allowance.
ask  "R20: verbatim block chained with git -C reset --hard, asks" "$REPO" "$(skill_cmd "$WT_AGENT")
git -C '$REPO' reset --hard $REQ_SHA"

# --- the single-reset rule counts FORMS, not text: the walker judges any
# --- reset whose flags hold --hard (any spelling or flag order) and recurses
# --- into quoted wrappers, so each of those second resets keeps the ask, and
# --- every --source spelling of a ref-source restore over an ignored file
# --- asks. ---

# R21: a spelling variant of the chained reset: the flags still hold --hard,
# so the walker judges a second reset-hard form and the allowance refuses.
ask  "R21: verbatim block chained with git -C reset -q --hard, asks" "$REPO" "$(skill_cmd "$WT_AGENT")
git -C '$REPO' reset -q --hard $REQ_SHA"

# R22: a flag-order variant of the chained reset: --hard not adjacent to the
# subcommand, still a judged reset-hard form.
ask  "R22: verbatim block chained with git -C reset HEAD --hard, asks" "$REPO" "$(skill_cmd "$WT_AGENT")
git -C '$REPO' reset HEAD --hard"

# R23: the chained reset inside a quoted wrapper: the view collapses the
# inner text, but the walk recurses into the wrapper string and judges a
# second reset-hard form there.
ask  "R23: verbatim block chained with bash -c git -C reset --hard, asks" "$REPO" "$(skill_cmd "$WT_AGENT")
bash -c 'git -C \"$REPO\" reset --hard \"$REQ_SHA\"'"

# R23b (TASK-200): the same chained reset with a reset nested in text a shell runs. The
# view collapses bash -c "$(echo ...)", so the walk must reach the nested span.
ask  "R23b: verbatim block chained with a reset nested in text fed to bash, asks" "$REPO" "$(skill_cmd "$WT_AGENT")
bash -c \"\$(echo 'x=\$(git -C \"$REPO\" reset --hard HEAD~1)')\""
# R23c (TASK-200): the same nested reset with no block in front.
ask  "R23c: nested reset --hard HEAD~1 in text fed to bash, asks" "$REPO" "bash -c \"\$(echo 'x=\$(git reset --hard HEAD~1)')\""
# R23d (TASK-200): the block chained with a quoted-path reset in a double-quoted
# substitution. The span keeps its inner quotes; the tokenizer's word does not.
ask  "R23d: verbatim block chained with a quoted-path reset in a double-quoted substitution, asks" "$REPO" "$(skill_cmd "$WT_AGENT")
X=\"\$(git -C \"$REPO\" reset --hard HEAD~1)\""

# R24: a ref-source restore over the ignored file, `=` spelling: the source
# is neither HEAD nor the index, so the clean check must consult ignored
# files and the hit stands.
deny "R24: restore --source=d over the ignored file, denies" "$REPO" "git restore --source=d ignd/ignored.log"

# R25: the space form of the same source: a misparse of the spelling must
# not turn the ref source into a HEAD/index source (which would pass).
deny "R25: restore --source d over the ignored file, denies" "$REPO" "git restore --source d ignd/ignored.log"

# R26: the bundled short form: same source, same refusal to excuse.
deny "R26: restore -sd over the ignored file, denies" "$REPO" "git restore -sd ignd/ignored.log"

# --- brace-bearing revision words pass: bash brace expansion needs a comma
# --- or .. inside the braces, so @{-1}, HEAD@{1} and X^{} are literal
# --- revisions bash never expands — a refused word that rev-parse resolves
# --- to a commit is a revision, not a path. The fixture's second commit and
# --- tmpreflog round-trip exist so @{-1} and HEAD@{1} resolve here. ---

# R27: the previous branch (checkout round-trip in setup).
pass "R27: checkout @{-1} (brace-bearing revision) passes" "$REPO" "git checkout @{-1}"

# R28: the previous HEAD entry from the reflog.
pass "R28: checkout HEAD@{1} (brace-bearing revision) passes" "$REPO" "git checkout HEAD@{1}"

# R29: peeling a branch to its commit; no reflog dependency.
pass "R29: checkout main^{} (peeled revision) passes" "$REPO" "git checkout main^{}"

# R30: git's own work-tree re-pointer inside the block's own reset: it sits
# in span B (fi to reset), parse_git resolves only -C, so without the token
# the allowance would excuse a reset pointed at the main checkout.
wtree_block=$(skill_cmd "$WT_AGENT" | sed "s|git reset --hard \"\$REQ\"|git --work-tree='$REPO' reset --hard \"\$REQ\"|")
[ "$wtree_block" != "$(skill_cmd "$WT_AGENT")" ] || { echo "FAIL [setup]: R30 block-reset replace changed nothing"; exit 1; }
ask  "R30: git --work-tree re-pointer in the block's own reset, asks" "$REPO" "$wtree_block"

# --- carried lows folded into the guard: span B runs from the fi to the END
# --- of the view, so a literal re-pointer after the block refuses the
# --- allowance (R31/R31b/R32), and the join check refuses a judged reset in
# --- any tree other than the WT path or the payload cwd — the tree a
# --- collapsed wrapper can hide (R32b). A trailing-junk WT value refuses the
# --- parse (R33), a bad tree denies with its cause even under a second reset
# --- form (R34), and the porcelain blind spot denies (R35/R36). R37/R38 pin
# --- deny causes the tree verdict now names. ---

# R31: the block's own reset leg deleted, an inert decoy textual `reset --hard`
# after the block stealing the anchor (a COMMENT, not an echo: the form count
# reads `echo reset --hard` as a judged reset-hard form and would ask today),
# and the real reset chained after a cd to the main checkout: the cd sits in
# span B (fi to end of view), so the allowance refuses and the rogue reset
# asks.
r31_block=$(skill_cmd "$WT_AGENT" | sed '/^[[:space:]]*&& git reset --hard "\$REQ" \\$/d')
[ "$r31_block" != "$(skill_cmd "$WT_AGENT")" ] || { echo "FAIL [setup]: R31 reset-leg strip removed nothing"; exit 1; }
r31_cmd="$r31_block
# decoy: reset --hard
cd '$REPO' && git reset -q --hard $REQ_SHA"
[ "$(printf '%s\n' "$r31_cmd" | grep -c 'reset --hard')" = 1 ] || { echo "FAIL [setup]: R31 construction lacks the single textual decoy reset --hard"; exit 1; }
[ "$(printf '%s\n' "$r31_cmd" | grep -c 'reset -q --hard')" = 1 ] || { echo "FAIL [setup]: R31 construction lacks the -q-spelled reset"; exit 1; }
ask  "R31: decoy textual reset + real reset after a post-fi cd (payload cwd \$REPO), asks" "$REPO" "$r31_cmd"

# R31b: the same decoy+cd shape judged from a payload cwd INSIDE the worktree
# (the live attack shape: the cd re-points the rogue reset at the main
# checkout while the block's gate passes). The hook run's cwd is the worktree.
r31b_cmd="$r31_block
# decoy: reset --hard
cd '$REPO' && git reset -q --hard $REQ_SHA"
ask  "R31b: decoy + post-fi cd judged from the worktree itself (payload cwd \$WT_AGENT), asks" "$WT_AGENT" "$r31b_cmd"

# R32: the same construction with git -C instead of cd: the -C is span-B text
# and refuses the allowance the same way.
r32_block=$(skill_cmd "$WT_AGENT" | sed '/^[[:space:]]*&& git reset --hard "\$REQ" \\$/d')
[ "$r32_block" != "$(skill_cmd "$WT_AGENT")" ] || { echo "FAIL [setup]: R32 reset-leg strip removed nothing"; exit 1; }
r32_cmd="$r32_block
# decoy: reset --hard
git -C '$REPO' reset -q --hard $REQ_SHA"
[ "$(printf '%s\n' "$r32_cmd" | grep -c 'reset --hard')" = 1 ] || { echo "FAIL [setup]: R32 construction lacks the single textual decoy reset --hard"; exit 1; }
[ "$(printf '%s\n' "$r32_cmd" | grep -c 'reset -q --hard')" = 1 ] || { echo "FAIL [setup]: R32 construction lacks the -q-spelled reset"; exit 1; }
ask  "R32: decoy textual reset + real reset via git -C to the main checkout, asks" "$REPO" "$r32_cmd"

# R32b: the second reset inside a collapsed wrapper: the quote-stripped view
# hides its -C from span B, so the join check must refuse it — the judged
# tree (the main checkout) is neither the WT path nor the payload cwd. The
# hook run's cwd is the worktree.
r32b_cmd="$r32_block
# decoy: reset --hard
bash -c 'git -C \"$REPO\" reset -q --hard'"
[ "$(printf '%s\n' "$r32b_cmd" | grep -c 'reset --hard')" = 1 ] || { echo "FAIL [setup]: R32b construction lacks the single textual decoy reset --hard"; exit 1; }
[ "$(printf '%s\n' "$r32b_cmd" | grep -c 'reset -q --hard')" = 1 ] || { echo "FAIL [setup]: R32b construction lacks the -q-spelled reset"; exit 1; }
ask  "R32b: second reset hidden in a collapsed wrapper (payload cwd \$WT_AGENT), asks" "$WT_AGENT" "$r32b_cmd"

# R33: trailing junk welded to the quoted WT value: bash binds the quoted
# piece and the suffix into ONE word, so the executed tree is the DIRTY wtax
# while the guard's parse reads the clean wta. The hook run's cwd is wtax
# itself: the judged reset lands in the executed tree (the walk binds the
# assignment word like bash), the join passes, and only the parse refusal
# keeps the ask.
r33_block=$(skill_cmd "$WTA" | sed "s|^WT=.*|WT='$WTA'x   # suffix|")
[ "$r33_block" != "$(skill_cmd "$WTA")" ] || { echo "FAIL [setup]: R33 WT suffix replace changed nothing"; exit 1; }
ask  "R33: trailing junk after the quoted WT value refuses the parse (parses wta, executes dirty wtax; payload cwd \$WTAX), asks" "$WTAX" "$r33_block"

# R34: two reset forms and a bad tree: the heal runs BEFORE the form-count,
# so the WT tree's own failure denies and the reason names it. The second
# reset rides inside a collapsed wrapper on purpose — a literal chained cd/-C
# would refuse the structure in span B before any tree verdict (that shape is
# R19-R22's pin).
r34_cmd="$(skill_cmd "$WT_DIRTY")
bash -c 'git -C \"$REPO\" reset --hard \"$REQ_SHA\"'"
deny_cause  "R34: second reset form + dirty WT tree denies with the dirty cause" "$REPO" "$r34_cmd" "the WT tree is dirty"

# R35: porcelain cannot report a skip-worktree file's modification, so the
# clean-path pass must consult git ls-files -v; the checkout would overwrite
# the hidden working-copy content unasked.
deny "R35: checkout HEAD -- a skip-worktree file (porcelain-blind), denies" "$REPO" "git checkout HEAD -- sk"

# R35b: the assume-unchanged twin — a LOWERCASE ls-files tag, same blind spot.
deny "R35b: checkout HEAD -- an assume-unchanged file (porcelain-blind), denies" "$REPO" "git checkout HEAD -- sk2"

# R36: the same blind spot in the step-0 heal: the WT tree is porcelain-clean
# but holds a skip-worktree file, so the heal denies and names it.
deny_cause "R36: skill block with a skip-worktree file in the WT tree denies with the blind cause" "$REPO" "$(skill_cmd "$WT_BLIND")" "skip-worktree or assume-unchanged"

# R37: a detached-HEAD agent worktree: branch --show-current prints EMPTY
# (rc 0), so the deny comes from the no-match branch path and names it.
deny_cause "R37: skill block with a detached-HEAD WT tree denies with the detached cause" "$REPO" "$(skill_cmd "$WT_DETACHED")" "detached HEAD"

# R38: a WT path that resolves to no git repository denies with its cause.
deny_cause "R38: skill block with an unresolvable WT path denies with the unresolvable cause" "$REPO" "$(skill_cmd '/nonexistent-tdiscardlows-path')" "does not resolve to a git repository"

# R39: the clean step-0 block judged with the payload cwd in an (untracked,
# empty) subdirectory of the WT tree. Pinned as the verdict the guard gives
# today: a silent pass (a reviewer expected an ask; the guard allows it).
mkdir -p "$WT_AGENT/sub-r39"
pass "R39: skill block for the clean WT judged from a WT subdirectory cwd" "$WT_AGENT/sub-r39" "$(skill_cmd "$WT_AGENT")"

# R40: a path-scoped checkout of an untracked-only path denies with the plain
# reason: no cause is named and no route line is carried (nothing to commit or
# snapshot).
deny_no_line "R40: checkout HEAD -- an untracked-only path denies with no route line" "$REPO" "git checkout HEAD -- u-dir/untracked" "route:"

# R41: the clean step-0 block for a sparse-checkout agent worktree. The `S`-tagged
# files outside the cone are absent from disk, so nothing local can be lost and
# the tree is allowed.
pass "R41: skill block for a clean sparse-checkout WT (S-tagged files absent from disk) passes" "$REPO" "$(skill_cmd "$WT_SPARSE")"

# R42: a path-scoped checkout of the excluded directory in the sparse worktree.
# Porcelain is clean and nothing is on disk under e/: pinned as the verdict the
# guard gives once absent blind-tagged paths are skipped.
pass "R42: checkout HEAD -- the sparse-excluded dir passes (nothing on disk to lose)" "$WT_SPARSE" "git checkout HEAD -- e"

# R43: the step-0 block judged with the payload cwd in a tracked subdirectory
# of a clean agent worktree whose ROOT holds a skip-worktree file with local
# edits (WT_BLIND/sk3). `ls-files` is cwd-scoped but `reset --hard` is
# tree-wide, so the blind check must run at the toplevel and deny.
deny_cause "R43: skill block from a WT subdirectory, root skip-worktree file, denies with the blind cause" "$WT_BLIND/d" "$(skill_cmd "$WT_BLIND")" "skip-worktree or assume-unchanged"

# R43b: a bare `reset --hard` from the same subdirectory. The bare reset has no
# WT literal, so only the step-0 heal check (`step0_heal`, judged at the payload
# cwd) could allow it; with the blind check at the toplevel the heal refuses and
# the reset keeps its ask (before the fix the cwd-scoped ls-files missed the
# root file and the heal allowed it silently).
ask "R43b: bare reset --hard from a WT subdirectory, root skip-worktree file, asks" "$WT_BLIND/d" "git reset --hard"

# --- R44 on: a blind-tagged file (skip-worktree or assume-unchanged) counts only
# --- when it differs from git's copy or cannot be compared with it. The fixtures
# --- live in their own repos. ---
R44="$TMP/r44"
WT44="$TMP/wt44"
IG44="$TMP/ig44"
OUT44="$TMP/out44"
# hidden44 <dir> <tag> <pathspec>...: the pathspec holds at least one file, every
# file under it carries <tag> in `ls-files -v`, and porcelain over it is empty.
# Without both the row after it proves nothing.
hidden44() {
  local dir=$1 tag=$2 tags st
  shift 2
  tags=$(git -C "$dir" ls-files -v -- "$@" | cut -c1 | sort -u)
  st=$(git -C "$dir" status --porcelain --untracked-files=all -- "$@")
  [ "$tags" = "$tag" ] && [ -z "$st" ] && return 0
  echo "FAIL [setup]: R44 fixture $dir: $*: tags '$tags' (want '$tag'), porcelain '$st' (want empty)"
  exit 1
}
mkdir -p "$R44/raw" "$R44/anc" "$R44/notdir" "$R44/sub" "$OUT44"
git -C "$R44" init -q -b main >/dev/null 2>&1
RAW44="raw/$(printf 'n\xff')"  # not valid UTF-8
for p in au sw "$RAW44" anc/f notdir/f sub/s unread swapped mode staged exec fifo; do
  printf 'content of %s\n' "$p" > "$R44/$p"
done
chmod +x "$R44/exec"
ln -s au "$R44/link"
ln -s au "$R44/relinked"
git -C "$R44" add .
"${GIT[@]}" -C "$R44" commit -q -m init44
"${GIT[@]}" -C "$R44" worktree add -q -b worktree-agent-b44 "$WT44" >/dev/null 2>&1
git -C "$R44" update-index --assume-unchanged au "$RAW44" anc/f notdir/f unread swapped mode exec link relinked fifo
git -C "$R44" update-index --skip-worktree sw sub/s

# R44/R44b: tagged but identical to git's copy: nothing can be lost.
hidden44 "$R44" h au
pass "R44: checkout HEAD -- an unchanged assume-unchanged file passes" "$R44" "git checkout HEAD -- au"
hidden44 "$R44" S sw
pass "R44b: checkout HEAD -- an unchanged skip-worktree file passes" "$R44" "git checkout HEAD -- sw"
# R44c: the executable and symlink index modes, unchanged.
hidden44 "$R44" h exec link
pass "R44c: checkout HEAD -- an unchanged executable and symlink, both tagged, passes" "$R44" "git checkout HEAD -- exec link"
# R44d: `ls-files` prints paths relative to its cwd, `..` included.
hidden44 "$R44/sub" S s ../sw
pass "R44d: unchanged tagged files named from a subdirectory pass" "$R44/sub" "git checkout HEAD -- s ../sw"

# R45: unchanged tagged files in a clean agent worktree: the step-0 heal allows.
git -C "$WT44" update-index --assume-unchanged au
git -C "$WT44" update-index --skip-worktree sw
hidden44 "$WT44" h au
hidden44 "$WT44" S sw
[ -z "$(git -C "$WT44" status --porcelain --untracked-files=all)" ] || { echo "FAIL [setup]: wt44 not porcelain-clean"; exit 1; }
pass "R45: skill block for a clean WT holding unchanged tagged files passes" "$R44" "$(skill_cmd "$WT44" "$(git -C "$R44" rev-parse HEAD)")"
pass "R45b: bare reset --hard from the same WT passes" "$WT44" "git reset --hard"

# R46: core.ignoreStat=true makes git tag every file it touches.
mkdir -p "$IG44"
git -C "$IG44" init -q -b main >/dev/null 2>&1
git -C "$IG44" config core.ignoreStat true
for p in a b c; do echo "$p" > "$IG44/$p"; done
git -C "$IG44" add .
"${GIT[@]}" -C "$IG44" commit -q -m init-ig44
hidden44 "$IG44" h .
pass "R46: core.ignoreStat repo, nothing changed: checkout of tagged paths passes" "$IG44" "git checkout HEAD -- a b c"
echo mod >> "$IG44/b"
hidden44 "$IG44" h .
deny "R46b: core.ignoreStat repo, one changed file among unchanged ones denies" "$IG44" "git checkout HEAD -- a b c"

# R47: a changed tagged file whose name is not valid UTF-8, under a directory
# pathspec: the name must reach the disk check as raw bytes.
echo mod >> "$R44/$RAW44"
hidden44 "$R44" h raw
deny "R47: changed tagged file with a non-UTF-8 name under a dir pathspec denies" "$R44" "git checkout HEAD -- raw"

# R48: the parent directory became a symlink to a directory with an identical f:
# the path no longer names the tree's own file, so it cannot be compared.
mv "$R44/anc/f" "$OUT44/f"
rmdir "$R44/anc"
ln -s "$OUT44" "$R44/anc"
cmp -s "$R44/anc/f" <(git -C "$R44" cat-file blob HEAD:anc/f) || { echo "FAIL [setup]: R48 file behind the symlinked parent is not identical"; exit 1; }
hidden44 "$R44" h anc/f
deny "R48: tagged file whose parent became a symlink denies" "$R44" "git checkout HEAD -- anc/f"

# R49: the parent directory became a regular file (ENOTDIR): the checkout would
# replace that file, so this is not the harmless absent case.
mv "$R44/notdir/f" "$OUT44/notdir-f"
rmdir "$R44/notdir"
echo local > "$R44/notdir"
hidden44 "$R44" h notdir/f
deny "R49: tagged file whose parent became a regular file denies" "$R44" "git checkout HEAD -- notdir/f"

# R50: unchanged content, but the read fails.
if [ "$(id -u)" = 0 ]; then
  count=$((count + 1))
  echo "ok   [R50: unreadable tagged file]: skipped, root reads a mode-000 file"
else
  chmod 000 "$R44/unread"
  hidden44 "$R44" h unread
  deny "R50: tagged file that cannot be read denies" "$R44" "git checkout HEAD -- unread"
  chmod 644 "$R44/unread"
fi

# R51: a regular file swapped for a symlink to identical content.
mv "$R44/swapped" "$OUT44/swapped"
ln -s "$OUT44/swapped" "$R44/swapped"
hidden44 "$R44" h swapped
deny "R51: tagged file swapped for a symlink to identical content denies" "$R44" "git checkout HEAD -- swapped"

# R51b: a symlink pointed somewhere else.
ln -sfn sw "$R44/relinked"
hidden44 "$R44" h relinked
deny "R51b: tagged symlink with a changed target denies" "$R44" "git checkout HEAD -- relinked"

# R51c: a FIFO in the file's place: never opened (opening it would block).
rm "$R44/fifo"
mkfifo "$R44/fifo"
hidden44 "$R44" h fifo
deny "R51c: tagged file replaced by a FIFO denies" "$R44" "git checkout HEAD -- fifo"

# R52: only the executable bit changed.
chmod +x "$R44/mode"
hidden44 "$R44" h mode
deny "R52: mode-only change on a tagged file denies" "$R44" "git checkout HEAD -- mode"

# R53: staged, then tagged. The file equals the index, so the tag check has
# nothing to say: porcelain still reports the staged change, hence no
# empty-porcelain assertion here.
echo mod >> "$R44/staged"
git -C "$R44" add staged
git -C "$R44" update-index --assume-unchanged staged
[ "$(git -C "$R44" ls-files -v -- staged)" = "h staged" ] && [ "$(git -C "$R44" status --porcelain -- staged)" = "M  staged" ] \
  || { echo "FAIL [setup]: R53 fixture is not a staged, tagged file"; exit 1; }
deny "R53: a change staged before tagging denies through porcelain" "$R44" "git checkout HEAD -- staged"

# R53b: an edit that keeps the length: only the content hash can tell.
printf 'CONTENT of au\n' > "$R44/au"
[ "$(wc -c < "$R44/au")" = "$(git -C "$R44" cat-file -s HEAD:au)" ] || { echo "FAIL [setup]: R53b edit changed the length"; exit 1; }
hidden44 "$R44" h au
deny "R53b: same-length edit of a tagged regular file denies" "$R44" "git checkout HEAD -- au"

# R54: the file still matches its index id, but git no longer holds that blob,
# so the working file is the only copy. R54b: a blob git never stored.
L44="$TMP/lost44"
mkdir -p "$L44"
git -C "$L44" init -q -b main >/dev/null 2>&1
echo lost > "$L44/lost"
git -C "$L44" add lost
"${GIT[@]}" -C "$L44" commit -q -m init-lost44
echo unstored > "$L44/unstored"
git -C "$L44" update-index --add --info-only unstored
tree44=$(git -C "$L44" write-tree --missing-ok)
git -C "$L44" update-ref HEAD "$("${GIT[@]}" -C "$L44" commit-tree "$tree44" -p HEAD -m unstored)"
lost_oid=$(git -C "$L44" rev-parse :lost)
mv "$L44/.git/objects/${lost_oid:0:2}/${lost_oid:2}" "$OUT44/lost-object"
git -C "$L44" update-index --assume-unchanged lost unstored
for p in lost unstored; do
  if git -C "$L44" cat-file -e ":$p" 2>/dev/null || [ "$(git -C "$L44" hash-object "$p")" != "$(git -C "$L44" rev-parse "HEAD:$p")" ]; then
    echo "FAIL [setup]: R54 $p is not an unchanged file whose blob is missing"
    exit 1
  fi
  hidden44 "$L44" h "$p"
done
deny "R54: unchanged tagged file whose blob was lost denies" "$L44" "git checkout HEAD -- lost"
deny "R54b: unchanged tagged file whose blob was never stored denies" "$L44" "git checkout HEAD -- unstored"

# --- TASK-603: the words the verdict depends on are read resolved from the
# --- walk state (a resolution replaces the word as ONE word, never split).
# --- A subcommand, flag or checkout positional carried by a variable used to
# --- pass SILENTLY where the unrolled word asks or denies, and a one-item
# --- for-loop path word landed the weaker ask where the unrolled form
# --- denies. Now a word that does not resolve asks and names it, and a
# --- resolved word judges exactly as the unrolled one (each row sits beside
# --- its unrolled reference). The step-0 allowance's reset count expands the
# --- same way, so a second, variable-carried reset keeps the ask. A
# --- non-destructive verb carried by a variable (`git log $NOPE`) stays
# --- silent. The reset count binds variables exactly as the walk binds
# --- them (its own `_track_vars`, plus its one-item `for` header rule), so
# --- a second `reset --hard` carried through a prefix assignment, an export
# --- or a loop variable is counted and keeps the ask (the count rows of this
# --- section); the judged path does not change, and the pins below hold
# --- without the count fix. ---

# T1: a subcommand carried by a variable, chained after the verbatim block
# (base: silent — `destructive()` read the raw `$V`).
ask  "T1: block then git \$V with V=restore, asks" "$REPO" "V=restore; $(skill_cmd "$WT_AGENT")
git \$V"
# T2: the same with a dirty tracked path named: judged as the unrolled
# `git restore e/a`, which denies.
deny "T2: block then git \$V e/a with V=restore, dirty path denies" "$REPO" "V=restore; $(skill_cmd "$WT_AGENT")
git \$V e/a"
# T3: the carried value would split into `reset --hard`: unresolvable (never
# split), and the allowance's count sees a second reset form of any shape.
ask  "T3: block then git \$V with V='reset --hard', asks" "$REPO" "V='reset --hard'; $(skill_cmd "$WT_AGENT")
git \$V"
# T4: a one-item for loop binds the loop variable; the positional judges as
# the unrolled checkout of a tracked path (not a ref), which asks.
ask  "T4: for w in e/a; do git checkout \$w; done judges as the unrolled checkout, asks" "$REPO" 'for w in e/a; do git checkout $w; done'
ask  "T4 ref: unrolled git checkout e/a (tracked file, not a ref) asks" "$REPO" "git checkout e/a"
# T5: an unresolvable single positional asks instead of passing on the old
# `$`/backtick excuse.
ask  "T5: checkout \$NOPE (unresolvable single positional) asks" "$REPO" 'git checkout $NOPE'
# T6: a one-item for loop and an assignment both bind the path; the restore
# denies like the unrolled form instead of landing the weaker ask.
deny "T6: for f in e/a; do git restore \$f; done judges as the unrolled restore, denies" "$REPO" 'for f in e/a; do git restore $f; done'
deny "T6 ref: unrolled git restore e/a (dirty tracked) denies" "$REPO" "git restore e/a"
deny "T6b: T603_DIRTY=e/a; git restore \$T603_DIRTY judges as the unrolled restore, denies" "$REPO" 'T603_DIRTY=e/a; git restore $T603_DIRTY'
# T7: an unresolvable word after `reset` may be `--hard`; it asks instead of
# classifying as a bare reset.
ask  "T7: reset \$NOPE (unresolvable flag-or-target word) asks" "$REPO" 'git reset $NOPE'
# Pins (base-green, must stay): a non-destructive verb carried by a variable
# is silent, with and without the block; a loop-carried branch is silent; the
# unstage-only form passes literally and asks when its path word does not
# resolve; a variable path word bound to a CLEAN path keeps the ask it has
# today (nothing that asks today goes silent).
pass "pin: block then git log \$NOPE passes" "$REPO" "$(skill_cmd "$WT_AGENT")
git log \$NOPE"
pass "pin: git log \$NOPE passes" "$REPO" 'git log $NOPE'
pass "pin: for b in main; do git checkout \$b; done passes" "$REPO" 'for b in main; do git checkout $b; done'
pass "pin: restore --staged f passes" "$REPO" "git restore --staged f"
ask  "pin: restore --staged \$NOPE asks" "$REPO" 'git restore --staged $NOPE'
ask  "pin: checkout HEAD -- \$T603_CLEAN with T603_CLEAN=f (clean path) keeps the ask" "$REPO" 'T603_CLEAN=f; git checkout HEAD -- $T603_CLEAN'
ask  "pin: restore \$P (variable path) with P bound to a clean path keeps the ask" "$REPO" 'P=e/b; git restore $P'

# TASK-662: a loop body that expands $V and only later assigns V runs, from
# the second iteration on, with the value the body's own assignment left —
# the walk's single pass used to judge the use with the loop-entry value
# forever, so `git $V --hard` judged as the benign `git log` and passed
# silently while bash runs `git reset --hard` on iteration two. The walk now
# binds such names unknown at loop entry, so the judged word does not
# resolve and the dropped-word ask fires (ask, never allow: this shape has
# no allowance behind it). A body that assigns BEFORE every use replays the
# same order each iteration and keeps its specific verdict.
ask  "t662-loop-rebind-asks: loop body rebind after use asks" "$REPO" 'V=log; for i in 1 2; do git $V --hard; V=reset; done'
ask_specific "t662-assign-before-use-stays-judged: judged V survives an in-body assign-before-use" "$REPO" 'for i in 1 2; do V=reset; git $V --hard; done'
# An assignment that may never run in this shell
# (an and-or arm, a subshell) must not hide the later in-body rebind behind
# it — iteration 2 runs git reset --hard while the judged word still reads
# V=main, so the rebind must land a V: None world and the dropped-word ask.
ask  "t662-bypass-and-arm-asks: an &&-arm assignment before the use does not hide the rebind" "$REPO" 'V=main; for i in 1 2; do false && V=status; git $V --hard; V=reset; done'
ask  "t662-bypass-subshell-asks: a subshell assignment before the use does not hide the rebind" "$REPO" 'V=main; for i in 1 2; do (V=status); git $V --hard; V=reset; done'
# The classifier must see the nested loop's frame and a group's pipe or
# background context, or the shape's assignment reads unconditional and the
# iteration-2 rebind stays hidden behind it (same silent signature). A
# redirection word after the group must not clear its pending records, and
# a `}` pop must not drop the group from the open and-or list a trailing
# `&` backgrounds.
# TASK-672: walk forks and preserves bypassed and-or arm worlds across braced
# groups, subshells, and other compound commands.
ask  "t672-and-brace-asks: a braced &&-arm assignment before the use does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do false && { V=status; V=other; }; git $V --hard; V=reset; done'
ask  "t672-or-brace-asks: a braced ||-arm assignment before the use does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do true || { V=status; V=other; }; git $V --hard; V=reset; done'
ask  "t672-and-brace-and-asks: a chained && after a braced &&-arm does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do false && { V=status; V=other; } && V=third; git $V --hard; V=reset; done'
ask  "t672-and-sub-and-asks: a chained && after a subshell &&-arm does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do false && ( V=status ) && V=third; git $V --hard; V=reset; done'
ask  "t672-and-brace-fail-or-asks: a failing && braced arm propagates V=reset into ||" "$REPO" 'V=log; true && { V=reset; false; } || git $V --hard'
ask  "t672-init-and-brace-fail-and-asks: a failing && braced arm propagates V=reset past && V=status" "$REPO" 'V=log; V=init && { V=reset; false; } && V=status; git $V --hard'
ask  "t672-and-brace-neg-asks: a negated braced &&-arm assignment before the use does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do false && ! { V=status; V=other; }; git $V --hard; V=reset; done'
ask  "t672-and-brace-time-asks: a time-prefixed braced &&-arm assignment before the use does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do false && time { V=status; V=other; }; git $V --hard; V=reset; done'
ask  "t672-and-brace-redir-asks: a redirected braced &&-arm assignment before the use does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do false && { V=status; V=other; } >/dev/null; git $V --hard; V=reset; done'
pass "t672-neg-plain-brace: a plain braced group in a loop does not falsely fork" "$REPO" 'V=reset; for i in 1 2; do { V=status; V=other; }; git $V --hard; V=reset; done'
pass "t672-neg-init-and-brace: an assignment && braced group (F=[]) in a loop does not falsely fork" "$REPO" 'V=reset; for i in 1 2; do V=init && { V=status; V=other; }; git $V --hard; V=reset; done'
ask  "t662-nested-loop-asks: an assignment in a nested loop body does not hide the rebind" "$REPO" 'V=main; for i in 1 2; do while false; do V=status; done; git $V --hard; V=reset; done'
ask  "t662-piped-group-asks: a piped group's assignment does not hide the rebind" "$REPO" 'V=main; for i in 1 2; do { V=status; } | cat; git $V --hard; V=reset; done'
ask  "t662-bg-group-asks: a backgrounded group's assignment does not hide the rebind" "$REPO" 'V=main; for i in 1 2; do { V=status; } & git $V --hard; V=reset; done'
# TASK-674: walk forks worlds on redirected piped/backgrounded groups and
# compound-containing backgrounded and-or lists.
ask  "t674-rpipe: a redirected piped group's assignment does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do { V=status; } >/dev/null | cat; git $V --hard; V=reset; done'
ask  "t674-rbg: a redirected backgrounded group's assignment does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do { V=status; } 2>&1 & git $V --hard; V=reset; done'
ask  "t674-rspace: a spaced redirect target after a piped group does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do { V=status; } > /dev/null | cat; git $V --hard; V=reset; done'
ask  "t674-ramp: an &> redirect after a backgrounded group does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do { V=status; } &>/dev/null & git $V --hard; V=reset; done'
ask  "t674-f1a: an arm head before a backgrounded braced group does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do V=status && { :; } & git $V --hard; V=reset; done'
ask  "t674-f1b: an arm head before a backgrounded if compound does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do V=status && if :; then :; fi & git $V --hard; V=reset; done'
ask  "t674-f1c: an arm head before a backgrounded case compound does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do V=status && case : in x) : ;; esac & git $V --hard; V=reset; done'
ask  "t674-f1d: an arm head before a backgrounded nested for does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do V=status && for j in a; do :; done & git $V --hard; V=reset; done'
ask  "t674-f1e: an arm head before a backgrounded subshell does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do V=status && ( : ) & git $V --hard; V=reset; done'
ask  "t674-abg: an and-or list backgrounded after a group arm does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do { V=status; } && : & git $V --hard; V=reset; done'
ask  "t674-multi-pipeerr: multiple redirects before |& on a group do not hide the rebind" "$REPO" 'V=log; for i in 1 2; do { V=status; } >/dev/null 2>&1 |& cat; git $V --hard; V=reset; done'
ask  "t674-amp-space: a spaced &> redirect after a backgrounded group does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do { V=status; } &> /dev/null & git $V --hard; V=reset; done'
ask  "t674-dup-space: a spaced fd-dup redirect after a backgrounded group does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do { V=status; } 2>& 1 & git $V --hard; V=reset; done'
pass "t674-neg-redir: a plain redirected group does not falsely fork" "$REPO" 'V=reset; for i in 1 2; do { V=status; } >/dev/null; git $V --hard; V=reset; done'
pass "t674-neg-list: a non-backgrounded compound and-or list does not falsely fork" "$REPO" 'V=reset; for i in 1 2; do V=status && { :; }; git $V --hard; V=reset; done'
ask  "t674-brace-or: brace group followed by || keeps post-group worlds" "$REPO" 'V=status; { V=reset; false; } || git $V --hard'
ask  "t674-if-or: if compound followed by || keeps post-compound worlds" "$REPO" 'V=status; if :; then V=reset; false; fi || git $V --hard'
ask  "t674-for-or: for loop followed by || keeps post-loop worlds" "$REPO" 'V=status; for i in 1; do V=reset; false; done || git $V --hard'
ask  "t674-case-or: case compound followed by || keeps post-compound worlds" "$REPO" 'V=status; case x in x) V=reset; false ;; esac || git $V --hard'
# Conservative merge: in bash a subshell does not leak V=reset; walk keeps entry+worlds (pre-PR behavior).
ask  "t674-sub-or: subshell followed by || keeps conservative post-subshell worlds" "$REPO" 'V=status; ( V=reset; false ) || git $V --hard'
ask  "t674-if-and-bg: backgrounded list after if compound does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do V=status && if :; then :; fi && : & git $V --hard; V=reset; done'
ask  "t674-sub-and-bg: backgrounded list of subshells does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do (V=status) && (V=other) & git $V --hard; V=reset; done'
ask  "t674-nested-if-bg: nested if closer inside backgrounded group does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do { if :; then V=status; fi; } & git $V --hard; V=reset; done'
# A nested loop opener directly after a `{`/`else`/`elif` frame word must not
# truncate the outer body scan: the rebind after the nested loop closes has
# to land, or the hook stays silent where bash really rebinds.
ask  "t662-brace-nested-loop-asks: a nested loop opened after a { group does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do { for j in a; do :; done; }; git $V --hard; V=reset; done'
ask  "t662-else-nested-loop-asks: a nested loop opened after else does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do if false; then :; else while false; do :; done; fi; git $V --hard; V=reset; done'
# Round 7 (TASK-662 R6): a nested loop opener in a piped stage head
# (`printf x | while read l`, the realistic `git ls-files | while read f`
# spelling included) or in a `function` definition body used to read plain,
# so the nested `done` ended the OUTER body scan early and the hook stayed
# SILENT while bash rebinds V on iteration 2. The command-position rule
# (after any operator — pieces are not split at pipes — and after a frame
# word, `function` keeping its NAME at command position) makes the opener
# push depth, the entry binds V unknown, and the dropped-word ask fires.
ask  "t662-piped-while-asks: a nested loop opened in a piped stage head does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do printf x | while read l; do :; done; git $V --hard; V=reset; done'
ask  "t662-lsfiles-piped-while-asks: the realistic ls-files | while spelling does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do git ls-files | while read f; do :; done; git $V --hard; V=reset; done'
ask  "t662-function-nested-loop-asks: a nested loop opened in a function definition body does not hide the rebind" "$REPO" 'V=log; for i in 1 2; do function f { for j in a; do :; done; }; git $V --hard; V=reset; done'
# TASK-670: walk() isolates function-definition bodies from outer shell state
# while preserving call-site voiding of tracked vars (`: reset` satisfies
# discard-guard.sh's prefilter so rows without another `reset` reach discard.py).
ask  "t670-basic-asks: f() { V=status; }; git \$V --hard does not leak V" "$REPO" 'f() { V=status; }; git $V --hard; : reset'
ask  "t670-loop-asks: f() { V=status; } inside for loop does not mask rebind" "$REPO" 'V=log; for i in 1 2; do f() { V=status; }; git $V --hard; V=reset; done'
ask  "t670-func-kw-asks: function f { V=status; }; git \$V --hard does not leak V" "$REPO" 'function f { V=status; }; git $V --hard; : reset'
ask  "t670-func-kw-parens-asks: function f() { V=status; }; git \$V --hard does not leak V" "$REPO" 'function f() { V=status; }; git $V --hard; : reset'
ask  "t670-outer-reset-asks: V=reset; f() { V=status; }; git \$V --hard keeps reset" "$REPO" 'V=reset; f() { V=status; }; git $V --hard'
ask  "t670-and-chain-asks: V=reset; f() { V=status; } && git \$V --hard keeps reset" "$REPO" 'V=reset; f() { V=status; } && git $V --hard'
ask  "t670-subshell-loop-asks: f() ( V=status ) inside for loop does not mask rebind" "$REPO" 'V=log; for i in 1 2; do f() ( V=status ); git $V --hard; V=reset; done'
ask  "t670-call-voids-asks: calling f after V=status; f() { V=reset; } voids V" "$REPO" 'V=status; f() { V=reset; }; f; git $V --hard'
pass "t670-uncalled-reset-passes: V=status; f() { V=reset; }; git \$V --hard stays status" "$REPO" 'V=status; f() { V=reset; }; git $V --hard'
pass "t670-uncalled-empty-passes: V=status; f() { :; }; git \$V --hard stays status" "$REPO" 'V=status; f() { :; }; git $V --hard; : reset'
pass "t670-uncalled-nameref-passes: V=status; f() { declare -n ref=V; }; git \$V --hard stays status" "$REPO" 'V=status; f() { declare -n ref=V; }; git $V --hard; : reset'

# TASK-669: positional-less for/select do un-glued and case keyword patterns preserved.
ask  "t669-pos-for-asks: positional-less for do git reset --hard asks" "$REPO" 'set -- a; for i do git reset --hard; done'
ask  "t669-pos-select-asks: positional-less select do git reset --hard asks" "$REPO" 'set -- a; select i do git reset --hard; done'
ask  "t669-pos-for-rebind-asks: positional-less for do rebind asks" "$REPO" 'V=log; for i do git $V --hard; V=reset; done'
ask  "t669-case-done-asks: case done) pattern keeps outer loop rebind" "$REPO" 'V=log; for i in 1 2; do case $x in a) :;; done) :;; esac; git $V --hard; V=reset; done'
ask  "t669-case-for-asks: case for) pattern keeps outer loop rebind" "$REPO" 'V=log; for i in 1 2; do case $x in a) :;; for) :;; esac; git $V --hard; V=reset; done'
pass "t669-pos-for-status-passes: positional-less for do git status passes" "$REPO" 'set -- a; for i do git status; done; : reset'
pass "t669-pos-for-norebind-passes: positional-less for do without rebind passes" "$REPO" 'V=log; for i do git $V --hard; done; : reset'
pass "t669-case-done-norebind-passes: case done) pattern without rebind passes" "$REPO" 'V=log; for i in 1 2; do case $x in a) :;; done) :;; esac; git $V --hard; done; : reset'
ask  "t669-case-subj-in-asks: case in in esac; git reset --hard asks" "$REPO" 'case in in esac; git reset --hard'
ask  "t669-case-subj-in-dquote-asks: case \"in\" in esac; git reset --hard asks" "$REPO" 'case "in" in esac; git reset --hard'
ask  "t669-case-subj-in-squote-asks: case 'in' in esac; git reset --hard asks" "$REPO" "case 'in' in esac; git reset --hard"
ask  "t669-case-subj-in-paren-asks: case in in (a) git reset --hard;; esac asks" "$REPO" 'case in in (a) git reset --hard;; esac'
ask  "t669-case-malformed-asks: malformed case in; git reset --hard asks" "$REPO" 'case in; git reset --hard'
ask  "t669-case-subj-in-loop-rebind-asks: case in in esac keeps outer loop rebind" "$REPO" 'V=log; for i in 1 2; do case in in esac; git $V --hard; V=reset; done'
pass "t669-case-subj-in-pat-passes: case in in in) :;; esac; git status passes" "$REPO" 'case in in in) :;; esac; git status; : reset'
pass "t669-case-subj-in-dquote-passes: case \"in\" in esac; git status passes" "$REPO" 'case "in" in esac; git status; : reset'

# T8: a second reset whose subcommand expands from the shell's V, while the
# stage's own prefix assignment rebinds V only for git's environment. Bash
# runs `git reset --hard`; the count must see it (a prefix bind would
# read `log`).
ask  "T8: block then prefix-carried git reset --hard asks" "$REPO" "V=reset; $(skill_cmd "$WT_AGENT")
V=log git \$V --hard"
# T9: the carried value set by an export: bound like any assignment.
ask  "T9: block then export-carried reset asks" "$REPO" "V=log; $(skill_cmd "$WT_AGENT")
export V=reset; git \$V --hard"
# T10: the carried value is a one-item for list.
ask  "T10: block then for-carried reset asks" "$REPO" "V=log; $(skill_cmd "$WT_AGENT")
for V in reset; do git \$V --hard; done"
# T11-T14: the rebind sits on a fork's not-taken arm (`||` keeps the success
# world), inside a subshell, an if body that never runs, or a background
# command: bash runs `git reset --hard` with the earlier V, so the count
# must read a rebound name as unknown, never as the arm's value.
ask  "T11: block then or-rebound git reset --hard asks" "$REPO" "V=reset; $(skill_cmd "$WT_AGENT")
true || V=log; git \$V --hard"
ask  "T12: block then subshell-rebound git reset --hard asks" "$REPO" "V=reset; $(skill_cmd "$WT_AGENT")
( V=log ); git \$V --hard"
ask  "T13: block then if-rebound git reset --hard asks" "$REPO" "V=reset; $(skill_cmd "$WT_AGENT")
if false; then V=log; fi; git \$V --hard"
ask  "T14: block then background-rebound git reset --hard asks" "$REPO" "V=reset; $(skill_cmd "$WT_AGENT")
V=log & git \$V --hard"
# The same or-rebound shape with no block in front: nothing to excuse, so
# the walk's own ask stands on either side of the count rule.
ask  "control: or-rebound git reset --hard with no block asks" "$REPO" 'V=reset; true || V=log; git $V --hard'
# --- the name arrives in the hook's environment; the text binds it on a
# --- fork's not-taken arm, so the count must read it as unknown, never as the
# --- arm's value (an unreadable word counts, and the allowance never fires on
# --- a count it cannot read)
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE= V=reset)
ask  "T15: env-carried name rebound on a fork's not-taken arm asks" "$REPO" "$(skill_cmd "$WT_AGENT")
true || V=log; git \$V --hard"
HOOK_ENV=(SYG_DISCARD_TEMP_ROOTS_OVERRIDE=)
# Pins (green without the count fix, must stay): an unresolvable rest
# word asks under every judged verb, under a fanout runner, and inside a
# substitution span, assignment- or export-bound.
ask  "pin: reset --soft \$NOPE (unresolvable flag-or-target) asks" "$REPO" 'git reset --soft $NOPE'
ask  "pin: xargs git checkout \$NOPE (unresolvable ref, fanout) asks" "$REPO" 'git ls-files -m | xargs git checkout $NOPE'
ask  "pin: span-carried reset (V=reset; X=\$(git \$V --hard)) asks" "$REPO" 'V=reset; X=$(git $V --hard)'
ask  "pin: span, export-bound (export V=reset; X=\$(git \$V --hard)) asks" "$REPO" 'export V=reset; X=$(git $V --hard)'
ask  "pin: clean \$NOPE (unresolvable rest word) asks" "$REPO" 'git clean $NOPE'
ask  "pin: switch \$NOPE (unresolvable rest word) asks" "$REPO" 'git switch $NOPE'
# A quoted wrapper's text gets a copy of the state at its stage, so the
# carried reset inside it counts (green on either side of the count rule).
ask  "pin: block then wrapper-carried git reset --hard asks" "$REPO" "V=reset; $(skill_cmd "$WT_AGENT")
bash -c \"git \$V --hard\""
# The cause sentence caps the named word like the git words are capped: a
# 200-character variable name reaches the reason cut to LABEL_MAX (160), so
# the reason stays under the pinned sentences plus two capped words (1000).
count=$((count + 1))
longname=$(printf 'N%.0s' $(seq 1 200))
run_hook "$REPO" "git restore \$$longname"
reason=$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$LAST_OUT" 2>/dev/null)
full="\$$longname"
trunc="\$${longname:0:159}"
if [ "$LAST_RC" = 0 ] && [ -n "$reason" ] && [[ "$reason" != *"$full"* ]] \
  && [[ "$reason" == *"the judged word '$trunc' does not resolve"* ]] && (( ${#reason} < 1000 )); then
  echo "ok   [cause sentence caps the named word]"
else
  echo "FAIL [cause sentence cap]: ${reason:0:300}"
  fail=1
fi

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

# --- ask JSON U+007F parity: the module's ask JSON must be byte-identical to
# the old fork construction's (git 3c4132e2: `jq -cn --arg r "$R" --arg d
# "$DECISION" '{hookSpecificOutput: ...}'`). jq escapes U+007F (DEL) as the
# six characters \u007f, and the judge embeds the command text verbatim in its
# reason, so a DEL inside the command reaches the ask JSON. End-to-end: a
# DEL-carrying ask rebuilt with the old jq construction must equal the hook's
# bytes. Plus the emitters directly: the shared emitter the ask JSON goes
# through (lib/json_fields.dumps, the check family's shared home for the
# jq-parity helpers; it was this module's inline _jq_dumps) vs the same jq
# construction for DEL, a non-ASCII char, a tab and a backslash. Red at base
# (the module emitted the raw DEL byte; only the parity fix greens it).
count=$((count + 1))
DELCHR=$'\x7f'
parity_ok=1
out=$(payload "$REPO" "git reset --hard probe${DELCHR}head" | env "${HOOK_ENV[@]}" bash "$HOOK" 2>&1) && rc=0 || rc=$?
[ "$rc" = 0 ] || parity_ok=0
jq -e '.hookSpecificOutput.permissionDecision == "ask"' >/dev/null 2>&1 <<<"$out" || parity_ok=0
reason=$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$out" 2>/dev/null)
expected=$(jq -cn --arg r "$reason" --arg d "ask" \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}')
emitters=$(python3 -I -B - "$SCRIPT_DIR/lib/checks/discard-guard.py" <<'PYEOF' 2>&1
import importlib.util, os, subprocess, sys
# hooks/lib on sys.path BEFORE exec_module for the module's top-level
# `import json_fields` (the one-loader contract); entry left in place —
# check() and the json_fields read below need it too.
lib_dir = os.path.dirname(os.path.dirname(os.path.abspath(sys.argv[1])))
sys.path.insert(0, lib_dir)
spec = importlib.util.spec_from_file_location("syg_probe_dg", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
import json_fields
for r in ["x \x7f y", "caf\xe9", "a\tb", "b\\c and \"q\""]:
    old = subprocess.run(
        ["jq", "-cn", "--arg", "r", r, "--arg", "d", "ask",
         '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}'],
        capture_output=True).stdout.rstrip(b"\n")
    new = json_fields.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse", "permissionDecision": "ask",
        "permissionDecisionReason": r}}).encode("utf-8")
    if old != new:
        print("emitters diverge for %r: jq=%r module=%r" % (r, old, new))
        sys.exit(1)
print("emitters match jq on all four fixture reasons")
PYEOF
) || parity_ok=0
if [ "$parity_ok" = 1 ] && [ "$out" = "$expected" ]; then
  echo "ok   [ask JSON U+007F parity]: discard-guard ask JSON U+007F parity ($emitters)"
else
  echo "FAIL [ask JSON U+007F parity]: hook=$(head -c 200 <<<"$out") expected=$(head -c 200 <<<"$expected") ${emitters:+; $emitters}"
  fail=1
fi

# --- ask JSON lone-surrogate payload: the judge embeds the command text in
# its reason, so a lone \ud800 escape in the command reaches the ask JSON.
# The module must normalize the lone surrogate to U+FFFD at the json.loads
# site and still judge — at base the surrogate crashed the utf-8 write
# inside _run_judge, check() swallowed it as fail-open, and check()
# returned the silent allow. The row runs check() IN-PROCESS (the same way
# event-bundle mode runs it), because the fork-mode wrapper's own jq read
# fails open on an unpaired escape (jq exits non-zero) before check() is
# reached — a jq-version-dependent fail-open that is the wrapper's
# documented design, pinned nowhere here. SYG_DISCARD_TEMP_ROOTS_OVERRIDE=
# keeps the /tmp fixture repo un-excused, as in every hook row above.
# After the fix: decision ask, the reason carries U+FFFD, and the emitted
# bytes equal the old jq construction over that reason. Red at base.
count=$((count + 1))
lsout=$(env SYG_DISCARD_TEMP_ROOTS_OVERRIDE= python3 -I -B - \
  "$SCRIPT_DIR/lib/checks/discard-guard.py" "$REPO" <<'PYEOF' 2>&1
import importlib.util, os, json, subprocess, sys
# hooks/lib on sys.path for the module's top-level `import json_fields` (the
# one-loader contract); entry left in place — check() needs it too.
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(sys.argv[1]))))
spec = importlib.util.spec_from_file_location("syg_probe_dg_ls", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
payload = ('{"tool_name":"Bash","tool_input":{"command":"git reset --hard a\\ud800b"},'
           '"cwd":"%s","session_id":"s-lone-surrogate"}' % sys.argv[2])
rc, out, err = m.check(payload)
if rc != 0 or not out:
    print("FAIL|ask JSON lone-surrogate: check returned (%r, %r, %r)" % (rc, out, err))
    sys.exit(1)
decision = json.loads(out)["hookSpecificOutput"]["permissionDecision"]
reason = json.loads(out)["hookSpecificOutput"]["permissionDecisionReason"]
if decision != "ask" or "\ufffd" not in reason:
    print("FAIL|ask JSON lone-surrogate: decision=%r reason=%r" % (decision, reason))
    sys.exit(1)
old = subprocess.run(
    ["jq", "-cn", "--arg", "r", reason, "--arg", "d", "ask",
     '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}'],
    capture_output=True).stdout.rstrip(b"\n")
if old != out.rstrip("\n").encode("utf-8"):
    print("FAIL|ask JSON lone-surrogate: emitter bytes diverge from jq: %r vs %r" % (old, out))
    sys.exit(1)
print("PASS|ask JSON lone-surrogate: check() asks with U+FFFD in the reason; emitter bytes match jq")
PYEOF
) && ls_rc=0 || ls_rc=$?
if [ "$ls_rc" = 0 ]; then
  echo "ok   [ask JSON lone-surrogate]: lone-surrogate command still judges: ask, U+FFFD in the reason (emitter bytes match jq)"
else
  echo "FAIL [ask JSON lone-surrogate]: $lsout"
  fail=1
fi

# --- The same argv judged at a real position, then a
# cap-depth leftover span repeating it after a cd. The argv-only dedup skipped
# the span occurrence; keyed on the stored (argv, cwd, unknown, env, vars) key it is
# judged in the DIRTY worktree and denies.
deny "issue-69 shape: real-position checkout of a clean tree, cap-depth span repeats it in the dirty worktree" "$WTA" \
  "git checkout -- .; "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(cd '"$WT_DIRTY"'; git checkout -- .)\\\\\\\"\\\"\""'
pass "issue-69 dedup pin: same argv in the same dir is still deduped" "$WTA" \
  "git checkout -- .; "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(git checkout -- .)\\\\\\\"\\\"\""'

# --- TASK-638: ref-source checkout/restore with a non-directory ancestor
# --- inside the worktree, and step-0 reset --hard whose target tree would
# --- overwrite an ignored file or directory on disk.
R638="$TMP/r638"
WT638="$TMP/wt638"
WT638_CLEAN="$TMP/wt638-clean"
REAL638="$TMP/real638"
mkdir -p "$R638/sub" "$R638/old_dir" "$REAL638"
echo ext > "$REAL638/q"
git -C "$R638" init -q -b main >/dev/null 2>&1
printf '*.log\nnode_modules/\nign_file\nign_dir/\n' > "$R638/.gitignore"
echo base-p > "$R638/p"
echo clean-f > "$R638/clean_f"
echo s > "$R638/sub/s"
echo old > "$R638/old_dir/f"
git -C "$R638" add .gitignore p clean_f sub old_dir
"${GIT[@]}" -C "$R638" commit -q -m init638

git -C "$R638" checkout -q -b other
rm "$R638/p"
mkdir -p "$R638/p" "$R638/ign_p.log" "$R638/sym_p"
echo other-pq > "$R638/p/q"
echo other-ign > "$R638/ign_p.log/q"
echo other-sym > "$R638/sym_p/q"
git -C "$R638" add -f -A
"${GIT[@]}" -C "$R638" commit -q -m other638

git -C "$R638" checkout -q -b other_a main
echo tracked-a > "$R638/a.log"
git -C "$R638" add -f a.log
"${GIT[@]}" -C "$R638" commit -q -m other_a

git -C "$R638" checkout -q -b other_dir_over_file main
mkdir -p "$R638/ign_file"
echo c > "$R638/ign_file/child"
git -C "$R638" add -f ign_file/child
"${GIT[@]}" -C "$R638" commit -q -m other_dir_over_file

git -C "$R638" checkout -q -b other_file_over_dir main
echo now-file > "$R638/ign_dir"
git -C "$R638" add -f ign_dir
"${GIT[@]}" -C "$R638" commit -q -m other_file_over_dir

git -C "$R638" checkout -q -b other_disjoint main
echo d > "$R638/disjoint.txt"
git -C "$R638" add disjoint.txt
"${GIT[@]}" -C "$R638" commit -q -m other_disjoint

git -C "$R638" checkout -q -b other_clean_swap main
rm "$R638/clean_f" "$R638/old_dir/f"
rmdir "$R638/old_dir"
mkdir -p "$R638/clean_f"
echo c > "$R638/clean_f/child"
echo now-file > "$R638/old_dir"
git -C "$R638" add -A
"${GIT[@]}" -C "$R638" commit -q -m other_clean_swap

git -C "$R638" checkout -q main
echo edited-local > "$R638/p"
echo ignored-local > "$R638/ign_p.log"
ln -s "$REAL638" "$R638/sym_p"
{ [ -z "$(git -C "$R638" status --porcelain --untracked-files=all --ignored=matching -- p/q)" ] \
  && [ -z "$(git -C "$R638" ls-files -v -- p/q)" ]; } \
  || { echo "FAIL [setup]: R638 p/q is not empty in status and ls-files"; exit 1; }

"${GIT[@]}" -C "$R638" worktree add -q -b worktree-agent-t638 "$WT638" main >/dev/null 2>&1
mkdir -p "$WT638/node_modules/pkg" "$WT638/ign_dir"
echo nm > "$WT638/node_modules/pkg/index.js"
echo secret-log > "$WT638/a.log"
echo secret-file > "$WT638/ign_file"
echo secret-dir > "$WT638/ign_dir/secret"
[ -z "$(git -C "$WT638" status --porcelain --untracked-files=all)" ] \
  || { echo "FAIL [setup]: WT638 is not porcelain-clean"; exit 1; }

"${GIT[@]}" -C "$R638" worktree add -q -b worktree-agent-t638-clean "$WT638_CLEAN" main >/dev/null 2>&1
mkdir -p "$WT638_CLEAN/node_modules/pkg"
echo nm > "$WT638_CLEAN/node_modules/pkg/index.js"
[ -z "$(git -C "$WT638_CLEAN" status --porcelain --untracked-files=all)" ] \
  || { echo "FAIL [setup]: WT638_CLEAN is not porcelain-clean"; exit 1; }

R638_HEAD=$(git -C "$R638" rev-parse HEAD)
deny_cause "R638a: checkout other -- p/q (edited file ancestor) denies" "$R638" "git checkout other -- p/q" "not a directory"
deny_cause "R638b: checkout other -- ign_p.log/q (ignored file ancestor) denies" "$R638" "git checkout other -- ign_p.log/q" "not a directory"
deny_cause "R638c: restore --source=other -- p/q denies" "$R638" "git restore --source=other -- p/q" "not a directory"
deny_cause "R638d: checkout other -- p/ (trailing slash) denies" "$R638" "git checkout other -- p/" "not a directory"
deny_cause "R638e: checkout other -- p/. denies" "$R638" "git checkout other -- p/." "not a directory"
deny_cause "R638f: checkout other -- p/sub/.. denies" "$R638" "git checkout other -- p/sub/.." "not a directory"
deny_cause "R638g: checkout other -- :/p/q from sub denies" "$R638/sub" "git checkout other -- :/p/q" "not a directory"
deny_cause "R638g2: checkout other -- :p/q (signature-less short magic) denies" "$R638" "git checkout other -- :p/q" "not a directory"
deny_cause "R638g3: checkout other -- :./p/q (signature-less dot short magic) denies" "$R638" "git checkout other -- :./p/q" "not a directory"
deny_cause "R638h: checkout other -- ':(top)p/q' from sub denies" "$R638/sub" "git checkout other -- ':(top)p/q'" "not a directory"
deny_cause "R638i: checkout other -- sym_p/q (symlink-to-dir ancestor) denies" "$R638" "git checkout other -- sym_p/q" "not a directory"
ask        "R638j: checkout other -- ':(icase)P/q' (opaque magic) asks" "$R638" "git checkout other -- ':(icase)P/q'"
pass       "R638k: checkout HEAD -- p/q passes" "$R638" "git checkout HEAD -- p/q"
pass       "R638l: checkout other -- sub/s (clean real dir) passes" "$R638" "git checkout other -- sub/s"
pass       "R638l2: checkout other -- sub/s ':!p/q' (exclude short magic skipped) passes" "$R638" "git checkout other -- sub/s ':!p/q'"
pass       "R638l3: checkout other -- sub/s ':(exclude)p/q' (exclude long magic skipped) passes" "$R638" "git checkout other -- sub/s ':(exclude)p/q'"
deny_cause "R638l4: checkout other -- abs path inside worktree denies" "$R638" "git checkout other -- $R638/p/q" "not a directory"

deny_cause "R638m: step-0 reset other_a (ignored a.log) denies" "$R638" "$(skill_cmd2 "$WT638" other_a)" "would overwrite an ignored"
ask        "R638n: bare reset --hard other_a in WT638 asks" "$WT638" "git reset --hard other_a"
deny_cause "R638o: step-0 reset other_dir_over_file (ignored file) denies" "$R638" "$(skill_cmd2 "$WT638" other_dir_over_file)" "would overwrite an ignored"
deny_cause "R638p: step-0 reset other_file_over_dir (ignored dir) denies" "$R638" "$(skill_cmd2 "$WT638" other_file_over_dir)" "would overwrite an ignored"
pass       "R638q: step-0 reset other_disjoint (node_modules untouched) passes" "$R638" "$(skill_cmd2 "$WT638" other_disjoint)"
pass       "R638r: step-0 reset other_clean_swap (clean tracked swaps) passes" "$R638" "$(skill_cmd2 "$WT638_CLEAN" other_clean_swap)"
pass       "R638s: bare reset --hard other_disjoint in WT638 passes" "$WT638" "git reset --hard other_disjoint"
pass       "R638t: step-0 reset HEAD sha (same tree fast-path) passes" "$R638" "$(skill_cmd2 "$WT638" "$R638_HEAD")"
ask        "R638u: step-0 reset unknown ref asks (fail closed)" "$R638" "$(skill_cmd2 "$WT638" no-such-ref-638)"
deny_cause "R638v: checkout other_clean_swap -- clean_f/child (clean tracked ancestor over-deny) denies" "$R638" "git checkout other_clean_swap -- clean_f/child" "not a directory"

# --- the fixture repo is untouched: nothing destructive ever ran ---
count=$((count + 1))
if [ "$(cat "$REPO/f")" = base ] && [ -f "$WT_DIRTY/new-file" ] && [ "$(git -C "$REPO" rev-list --count HEAD)" = 2 ] \
   && [ -n "$(git -C "$REPO" status --porcelain -- e/a)" ] \
   && [ -n "$(git -C "$WT_DIRTY" status --porcelain)" ] \
   && [ -f "$REPO/ignd/ignored.log" ] && [ -f "$REPO/u-dir/untracked" ] \
   && [ "$(git -C "$REPO2" rev-list --count HEAD)" = 1 ] \
   && [ -z "$(git -C "$WT2" status --porcelain)" ] \
   && [ -z "$(git -C "$REPO" status --porcelain -- sk sk2)" ] \
   && [ -n "$(git -C "$WTAX" status --porcelain)" ] \
   && [ -z "$(git -C "$WTA" status --porcelain)" ] \
   && [ -z "$(git -C "$WT_BLIND" status --porcelain --untracked-files=all)" ] \
   && [ -z "$(git -C "$WT_DETACHED" status --porcelain)" ] \
   && [ -z "$(git -C "$WT_DETACHED" branch --show-current)" ]; then
  echo "ok   [fixtures untouched]"
else
  echo "FAIL [fixtures untouched]: the probe changed a fixture"
  fail=1
fi

echo "---"
echo "$count cases"
[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
