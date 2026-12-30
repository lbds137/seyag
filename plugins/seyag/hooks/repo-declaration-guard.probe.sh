#!/bin/bash
# Fixture check for repo-declaration-guard.sh — run after ANY edit to the hook.
# Builds throwaway repos under a temp dir (a declared repo with a linked
# worktree, an undeclared repo with a linked worktree, a non-repo dir), then
# asserts exit codes and the block line text on stderr.
#
# Usage: hooks/repo-declaration-guard.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1
export SYG_CONFIG=0

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/repo-declaration-guard.sh"
RUN="$SCRIPT_DIR/run.sh"

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT

# Hermetic: git must not climb out of $TMP on non-repo cases.
export GIT_CEILING_DIRECTORIES="$TMP"

DECL="$TMP/declared"
DECL_SUB="$DECL/sub/dir"
DECL_WT="$TMP/declared-wt"
UNDECL="$TMP/undeclared"
UNDECL_WT="$TMP/undeclared-wt"
NOREPO="$TMP/norepo"
mkdir -p "$NOREPO"

mkrepo() { # <dir>
  git init -q -b main "$1" >/dev/null 2>&1 || {
    git init -q "$1" >/dev/null 2>&1
    git -C "$1" symbolic-ref HEAD refs/heads/main >/dev/null 2>&1
  }
  echo "x" >"$1/f.txt"
  git -C "$1" add f.txt >/dev/null 2>&1
  git -C "$1" -c user.email=probe@example.invalid -c user.name=probe \
    commit -q -m init >/dev/null 2>&1
}
mkrepo "$DECL"
mkrepo "$UNDECL"
mkdir -p "$DECL_SUB"
git -C "$DECL" worktree add -q -b wt-d "$DECL_WT" main >/dev/null 2>&1
git -C "$UNDECL" worktree add -q -b wt-u "$UNDECL_WT" main >/dev/null 2>&1
if [ ! -e "$DECL_WT/.git" ] || [ ! -e "$UNDECL_WT/.git" ]; then
  echo "FAIL [setup]: could not build fixture repos and worktrees"
  exit 1
fi

UNDECL_REAL=$(realpath "$UNDECL")
UNDECL_WT_REAL=$(realpath "$UNDECL_WT")

fail=0
count=0
LAST_ERR=""
LAST_OUT=""

# run_hook <expected-exit> <label> <payload-json> [ENV=val ...]
run_hook() {
  local expected="$1" label="$2" payload="$3" got first_line
  shift 3
  LAST_OUT=$(printf '%s' "$payload" | env \
    -u SYG_DECLARED_REPOS \
    -u SYG_ALLOW_UNDECLARED_REPO \
    "$@" \
    bash "$HOOK" 2>"$TMP/hook.err")
  got=$?
  LAST_ERR=$(cat "$TMP/hook.err")
  count=$((count + 1))

  if [ "$got" != "$expected" ]; then
    echo "FAIL [$got≠$expected]: $label (stderr: $LAST_ERR)"
    fail=1
    return
  fi
  if [ -n "$LAST_OUT" ]; then
    echo "FAIL [stdout non-empty]: $label (stdout: $LAST_OUT)"
    fail=1
    return
  fi
  if [ "$expected" = 2 ]; then
    first_line=$(printf '%s\n' "$LAST_ERR" | sed -n '1p')
    case "$first_line" in
      "REPO-DECLARATION GUARD — blocked: "?*)
        echo "ok   [2]: $label"
        ;;
      *)
        echo "FAIL [bad first stderr line '$first_line']: $label"
        fail=1
        ;;
    esac
  else
    if [ -n "$LAST_ERR" ]; then
      echo "FAIL [stderr non-empty on allow]: $label (stderr: $LAST_ERR)"
      fail=1
      return
    fi
    echo "ok   [$got]: $label"
  fi
}

# check_bash <expected-exit> <label> <command> <cwd> [ENV=val ...]
check_bash() {
  local expected="$1" label="$2" cmd="$3" cwd="$4" payload
  shift 4
  payload=$(printf '%s' "$cmd" | jq -Rs --arg d "$cwd" '{tool_name:"Bash",tool_input:{command:.},cwd:$d}')
  run_hook "$expected" "$label" "$payload" "$@"
}

# err_has <label> <needle>: the last block's stderr contains the needle.
err_has() {
  count=$((count + 1))
  if grep -qF -- "$2" <<<"$LAST_ERR"; then
    echo "ok   [msg]: $1"
  else
    echo "FAIL [msg]: $1 (missing '$2' in: $LAST_ERR)"
    fail=1
  fi
}

D="SYG_DECLARED_REPOS=$DECL"

# --- 1. unset / empty var: inert ----------------------------------------------
check_bash 0 "unset var: commit in an undeclared repo allows (inert)" "git commit -m x" "$UNDECL"
check_bash 0 "empty var: commit allows (inert)" "git commit -m x" "$UNDECL" SYG_DECLARED_REPOS=

# --- 2. commit: declared vs undeclared ----------------------------------------
check_bash 0 "declared repo + git commit allows" "git commit -m x" "$DECL" "$D"
check_bash 0 "declared repo subdirectory + git commit allows" "git commit -m x" "$DECL_SUB" "$D"
check_bash 2 "undeclared repo + git commit blocks" "git commit -m x" "$UNDECL" "$D"
# TASK-561: git init on a repository that already exists makes nothing new, so it
# does not excuse a commit through that path.
check_bash 2 "git init on an existing undeclared repo, then git -C <it> commit blocks" "git init -q $UNDECL && git -C $UNDECL commit -m x" "$DECL" "$D"
err_has "block names the repo toplevel" "$UNDECL_REAL"
err_has "block names the declared list" "$DECL"
err_has "block names the fix variable" "SYG_DECLARED_REPOS"
err_has "block names the one-shot bypass" "SYG_ALLOW_UNDECLARED_REPO=1"
check_bash 2 "commit behind a comment with an apostrophe blocks" $'# it\'s\ngit commit -m x' "$UNDECL" "$D"
check_bash 2 "commit before a line that opens a quote blocks" $'git commit -m x\necho "open' "$UNDECL" "$D"
check_bash 0 "commit after the line that opens a quote allows" $'echo "open\ngit commit -m x' "$UNDECL" "$D"
check_bash 0 "quoted commit behind a comment with an apostrophe allows" $'# it\'s\necho "git commit -m x"' "$UNDECL" "$D"
check_bash 0 "quoted commit before a line that opens a quote allows" $'echo "git commit -m x"\necho "open' "$UNDECL" "$D"

# --- 3. push and read-only subcommands ----------------------------------------
check_bash 2 "undeclared + git push blocks" "git push origin main" "$UNDECL" "$D"
check_bash 2 "undeclared + git push --force blocks" "git push --force origin main" "$UNDECL" "$D"
check_bash 0 "undeclared + git push -n allows" "git push -n origin main" "$UNDECL" "$D"
check_bash 0 "undeclared + git push --dry-run allows" "git push --dry-run origin main" "$UNDECL" "$D"
check_bash 0 "undeclared + git commit --dry-run allows" "git commit --dry-run" "$UNDECL" "$D"
check_bash 2 "undeclared + git commit -n (no-verify, not a dry run) blocks" "git commit -n -m x" "$UNDECL" "$D"
check_bash 0 "undeclared + git status allows" "git status" "$UNDECL" "$D"
check_bash 0 "undeclared + git log allows" "git log -1" "$UNDECL" "$D"
check_bash 0 "undeclared + non-git command allows" "ls -la" "$UNDECL" "$D"
check_bash 0 "declared + git push allows" "git push origin main" "$DECL" "$D"

# --- 4. linked worktrees share their repo's identity --------------------------
check_bash 0 "linked worktree of a declared repo + commit allows" "git commit -m x" "$DECL_WT" "$D"
check_bash 2 "linked worktree of an undeclared repo + commit blocks" "git commit -m x" "$UNDECL_WT" "$D"
err_has "worktree block names the worktree toplevel" "$UNDECL_WT_REAL"
check_bash 0 "declaring a linked worktree declares its repo" "git commit -m x" "$DECL" "SYG_DECLARED_REPOS=$DECL_WT"

# --- 5. directory changes -----------------------------------------------------
check_bash 2 "cd <undeclared> && git commit blocks" "cd $UNDECL && git commit -m x" "$DECL" "$D"
check_bash 2 "git -C <undeclared> commit blocks" "git -C $UNDECL commit -m x" "$DECL" "$D"
check_bash 2 "env -C <undeclared> git commit blocks" "env -C $UNDECL git commit -m x" "$DECL" "$D"
check_bash 0 "cd <declared> && git commit allows (cwd undeclared)" "cd $DECL && git commit -m x" "$UNDECL" "$D"
check_bash 0 "git -C <declared> commit allows (cwd undeclared)" "git -C $DECL commit -m x" "$UNDECL" "$D"
check_bash 0 "env -C <declared> git commit allows (cwd undeclared)" "env -C $DECL git commit -m x" "$UNDECL" "$D"
check_bash 2 "git --git-dir=<undeclared>/.git commit blocks" "git --git-dir=$UNDECL/.git commit -m x" "$DECL" "$D"
check_bash 0 "git --git-dir=<declared>/.git commit allows" "git --git-dir=$DECL/.git commit -m x" "$UNDECL" "$D"

# --- 6. unusable entries: inert ------------------------------------------------
check_bash 0 "only a relative entry: inert" "git commit -m x" "$UNDECL" SYG_DECLARED_REPOS=declared
check_bash 0 "only a non-repo entry: inert" "git commit -m x" "$UNDECL" "SYG_DECLARED_REPOS=$NOREPO"
check_bash 0 "only a missing path: inert" "git commit -m x" "$UNDECL" "SYG_DECLARED_REPOS=$TMP/nope"
check_bash 0 "relative + non-repo + empty entries: inert" "git commit -m x" "$UNDECL" "SYG_DECLARED_REPOS=rel::$NOREPO:"
check_bash 2 "unusable entries beside a usable one: usable one still enforces" "git commit -m x" "$UNDECL" "SYG_DECLARED_REPOS=rel:$NOREPO:$DECL"
check_bash 0 "two declared entries: either allows" "git commit -m x" "$UNDECL" "SYG_DECLARED_REPOS=$DECL:$UNDECL"

# --- 7. bypass ----------------------------------------------------------------
check_bash 0 "prefix SYG_ALLOW_UNDECLARED_REPO=1 git commit allows" "SYG_ALLOW_UNDECLARED_REPO=1 git commit -m x" "$UNDECL" "$D"
check_bash 0 "exported earlier in the command allows" "export SYG_ALLOW_UNDECLARED_REPO=1; git commit -m x" "$UNDECL" "$D"
check_bash 0 "env bypass allows" "git commit -m x" "$UNDECL" "$D" SYG_ALLOW_UNDECLARED_REPO=1
check_bash 2 "bypass value other than 1 does not allow" "SYG_ALLOW_UNDECLARED_REPO=0 git commit -m x" "$UNDECL" "$D"

# --- 8. fail open on an unresolvable target -----------------------------------
check_bash 0 'unresolvable `cd $VAR && git commit` allows (fail open)' 'cd $SOME_UNSET_DIR && git commit -m x' "$UNDECL" "$D"
check_bash 2 'unresolvable `cd $VAR` then an absolute --git-dir to an undeclared repo still blocks' "cd \$SOME_UNSET_DIR && git --git-dir=$UNDECL/.git commit -m x" "$DECL" "$D"
check_bash 0 'unresolvable `git -C $VAR commit` allows (fail open)' 'git -C $SOME_UNSET_DIR commit -m x' "$UNDECL" "$D"
check_bash 0 "cd into a missing directory allows (fail open)" "cd $TMP/does-not-exist && git commit -m x" "$UNDECL" "$D"
check_bash 0 "non-repo cwd + commit allows (nothing to resolve)" "git commit -m x" "$NOREPO" "$D"

# --- 9. malformed input -------------------------------------------------------
run_hook 0 "malformed JSON exits 0 silently" '{"tool_name":"Bash","tool_input":' "$D"
run_hook 0 "empty payload exits 0 silently" '' "$D"
check_bash 0 "empty command exits 0 silently" "" "$UNDECL" "$D"
run_hook 0 "non-Bash tool exits 0" '{"tool_name":"Read","tool_input":{"file_path":"/x"}}' "$D"

# --- 10. component toggle (opt-in) through run.sh -----------------------------
mkdir -p "$TMP/home"
PAYLOAD=$(printf '%s' "git commit -m x" | jq -Rs --arg d "$UNDECL" '{tool_name:"Bash",tool_input:{command:.},cwd:$d}')
run_via_runsh() { # <expected-exit> <label> [ENV=val ...]
  local expected="$1" label="$2" got
  shift 2
  printf '%s' "$PAYLOAD" | env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS \
    -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_ALLOW_UNDECLARED_REPO \
    HOME="$TMP/home" "$D" "$@" bash "$RUN" repo-declaration-guard >/dev/null 2>"$TMP/run.err"
  got=$?
  count=$((count + 1))
  if [ "$got" = "$expected" ]; then
    echo "ok   [$got]: $label"
  else
    echo "FAIL [$got≠$expected]: $label (stderr: $(cat "$TMP/run.err"))"
    fail=1
  fi
}
run_via_runsh 0 "run.sh: disabled by default (opt-in, no SYG_ENABLE)"
run_via_runsh 0 "run.sh: still off under SYG_PROFILE=full" SYG_PROFILE=full
run_via_runsh 2 "run.sh: SYG_ENABLE=repo-declaration turns it on" SYG_ENABLE=repo-declaration
run_via_runsh 0 "run.sh: SYG_DISABLE wins over SYG_ENABLE" SYG_ENABLE=repo-declaration SYG_DISABLE=repo-declaration

echo "---"
echo "$count cases"
[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
