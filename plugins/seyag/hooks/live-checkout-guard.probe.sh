#!/bin/bash
# Fixture check for live-checkout-guard.sh — run after ANY edit to the hook.
# Builds throwaway repos under a temp dir (an origin bare repo with HEAD on
# `main`, a "plugin" checkout cloned from it with CLAUDE_PLUGIN_ROOT pointing at
# a subdirectory inside it, a linked worktree of that plugin repo, a nested
# linked worktree under <plugin>/.claude/worktrees/, and a second standalone
# repo for SYG_LIVE_CHECKOUTS), then asserts exit codes and block stderr lines.
#
# Usage: hooks/live-checkout-guard.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1
export SYG_CONFIG=0
unset SYG_WORKTREE_BRANCH_RE

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/live-checkout-guard.sh"

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT

# Hermetic: git must not climb out of $TMP on non-repo cases.
export GIT_CEILING_DIRECTORIES="$TMP"

ORIGIN="$TMP/origin.git"
LIVE="$TMP/plugin-checkout"
PLUGIN_SUB="$LIVE/plugins/demo"
WT="$TMP/linked-wt"
NESTED_WT="$LIVE/.claude/worktrees/unit-wt"
SECOND="$TMP/second-repo"
NOREPO="$TMP/norepo"

mkdir -p "$NOREPO"

git init -q --bare -b main "$ORIGIN" >/dev/null 2>&1 || {
  git init -q --bare "$ORIGIN" >/dev/null 2>&1
  git -C "$ORIGIN" symbolic-ref HEAD refs/heads/main >/dev/null 2>&1
}

git init -q -b main "$LIVE" >/dev/null 2>&1 || {
  git init -q "$LIVE" >/dev/null 2>&1
  git -C "$LIVE" symbolic-ref HEAD refs/heads/main >/dev/null 2>&1
}
mkdir -p "$PLUGIN_SUB" "$LIVE/.claude-plugin" "$LIVE/.claude/dispatch"
printf '*.log\n.claude/dispatch/\nbuild/\n' >"$LIVE/.gitignore"
printf '{"name":"demo","plugins":[{"name":"demo","source":"./plugins/demo"}]}\n' >"$LIVE/.claude-plugin/marketplace.json"
echo "tracked" >"$LIVE/tracked.txt"
echo "plugin" >"$PLUGIN_SUB/hook.sh"
git -C "$LIVE" add .gitignore .claude-plugin/marketplace.json tracked.txt plugins/demo/hook.sh >/dev/null 2>&1
git -C "$LIVE" -c user.email=probe@example.invalid -c user.name=probe \
  commit -q -m "initial" >/dev/null 2>&1
INIT_SHA=$(git -C "$LIVE" rev-parse --short HEAD)
git -C "$LIVE" tag v1.0 >/dev/null 2>&1
git -C "$LIVE" branch other >/dev/null 2>&1
git -C "$LIVE" remote add origin "$ORIGIN" >/dev/null 2>&1
git -C "$LIVE" push -q -u origin main >/dev/null 2>&1
git -C "$LIVE" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main >/dev/null 2>&1
git -C "$LIVE" update-ref refs/remotes/origin/remote-only "$INIT_SHA" >/dev/null 2>&1

git -C "$LIVE" worktree add -q -b feat-wt "$WT" main >/dev/null 2>&1
mkdir -p "$LIVE/.claude/worktrees"
git -C "$LIVE" worktree add -q -b feat-nested "$NESTED_WT" main >/dev/null 2>&1

# Second repo for SYG_LIVE_CHECKOUTS and no-marketplace auto check (with origin/HEAD -> origin/trunk).
git init -q -b trunk "$SECOND" >/dev/null 2>&1 || {
  git init -q "$SECOND" >/dev/null 2>&1
  git -C "$SECOND" symbolic-ref HEAD refs/heads/trunk >/dev/null 2>&1
}
mkdir -p "$SECOND/plugins/sub"
echo "second" >"$SECOND/app.txt"
echo "sub" >"$SECOND/plugins/sub/hook.sh"
git -C "$SECOND" add app.txt plugins/sub/hook.sh >/dev/null 2>&1
git -C "$SECOND" -c user.email=probe@example.invalid -c user.name=probe \
  commit -q -m "init second" >/dev/null 2>&1
git -C "$SECOND" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk >/dev/null 2>&1

if [ ! -e "$WT/.git" ] || [ ! -e "$NESTED_WT/.git" ] || [ ! -d "$SECOND/.git" ]; then
  echo "FAIL [setup]: could not build fixture repos and worktrees"
  exit 1
fi
if ! git -C "$LIVE" rev-parse --verify -q refs/heads/other >/dev/null 2>&1 \
  || ! git -C "$LIVE" rev-parse --verify -q refs/tags/v1.0 >/dev/null 2>&1 \
  || ! git -C "$LIVE" rev-parse --verify -q refs/remotes/origin/remote-only >/dev/null 2>&1 \
  || ! git -C "$LIVE" symbolic-ref -q refs/remotes/origin/HEAD >/dev/null 2>&1 \
  || ! git -C "$SECOND" symbolic-ref -q refs/remotes/origin/HEAD >/dev/null 2>&1; then
  echo "FAIL [setup]: missing other branch, v1.0 tag, remote-only ref, or origin/HEAD in fixture repos"
  exit 1
fi

LIVE_REAL=$(realpath "$LIVE")
SECOND_REAL=$(realpath "$SECOND")

fail=0
count=0
LAST_ERR=""
LAST_OUT=""

# run_hook <expected-exit> <label> <payload-json> [ENV=val ...]
run_hook() {
  local expected="$1" label="$2" payload="$3" got first_line
  shift 3
  LAST_OUT=$(printf '%s' "$payload" | env \
    -u CLAUDE_PLUGIN_ROOT \
    -u SYG_LIVE_CHECKOUT_AUTO \
    -u SYG_LIVE_CHECKOUTS \
    -u SYG_ALLOW_LIVE_CHECKOUT \
    CLAUDE_PLUGIN_ROOT="$PLUGIN_SUB" \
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
      "LIVE-CHECKOUT GUARD — blocked: "?*)
        echo "ok   [2]: $label"
        ;;
      *)
        echo "FAIL [bad first stderr line '$first_line']: $label"
        fail=1
        ;;
    esac
  else
    echo "ok   [$got]: $label"
  fi
}

# check_bash <expected-exit> <label> <command> <cwd> [ENV=val ...]
check_bash() {
  local expected="$1" label="$2" cmd="$3" cwd="$4" payload
  shift 4
  if [ "$cwd" = "__NONE__" ]; then
    payload=$(printf '%s' "$cmd" | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}')
  else
    payload=$(printf '%s' "$cmd" | jq -Rs --arg d "$cwd" '{tool_name:"Bash",tool_input:{command:.},cwd:$d}')
  fi
  run_hook "$expected" "$label" "$payload" "$@"
}

# check_file <expected-exit> <label> <tool_name> <file_path> <cwd> [ENV=val ...]
check_file() {
  local expected="$1" label="$2" tool="$3" fpath="$4" cwd="$5" payload
  shift 5
  if [ "$tool" = "NotebookEdit" ]; then
    if [ "$cwd" = "__NONE__" ]; then
      payload=$(jq -nc --arg t "$tool" --arg p "$fpath" '{tool_name:$t,tool_input:{notebook_path:$p}}')
    else
      payload=$(jq -nc --arg t "$tool" --arg p "$fpath" --arg d "$cwd" '{tool_name:$t,tool_input:{notebook_path:$p},cwd:$d}')
    fi
  elif [ "$cwd" = "__NONE__" ]; then
    payload=$(jq -nc --arg t "$tool" --arg p "$fpath" '{tool_name:$t,tool_input:{file_path:$p}}')
  else
    payload=$(jq -nc --arg t "$tool" --arg p "$fpath" --arg d "$cwd" '{tool_name:$t,tool_input:{file_path:$p},cwd:$d}')
  fi
  run_hook "$expected" "$label" "$payload" "$@"
}

# --- 1. Branch switching & checkout in live root ------------------------------
check_bash 2 "switch to a feature branch blocks" "git switch other" "$LIVE"
check_bash 2 "switch - blocks" "git switch -" "$LIVE"
check_bash 2 "switch @{-1} blocks" "git switch @{-1}" "$LIVE"
check_bash 2 "switch --track origin/x blocks" "git switch --track origin/x" "$LIVE"
count=$((count + 1))
if grep -qF "origin/x" <<<"$LAST_ERR"; then
  echo "ok   [switch-track]: git switch --track origin/x block message names origin/x"
else
  echo "FAIL [switch-track]: git switch --track origin/x block message missing origin/x: $LAST_ERR"
  fail=1
fi
check_bash 2 "switch -c new branch blocks" "git switch -c feat-x" "$LIVE"
# An odd quote: bash skips a comment and runs the lines before an open quote.
check_bash 2 "switch -c behind a comment with an apostrophe blocks" $'# it\'s\ngit switch -c feat-x' "$LIVE"
check_bash 2 "switch -c before a line that opens a quote blocks" $'git switch -c feat-x\necho "open' "$LIVE"
check_bash 2 "switch -c after an escaped quote in \$'...' blocks" $'echo $\'it\\\'s\'\ngit switch -c feat-x' "$LIVE"
check_bash 0 "switch -c on the line that opens a quote allows" $'git switch -c feat-x; echo "open' "$LIVE"
check_bash 0 "switch -c after the line that opens a quote allows" $'echo "open\ngit switch -c feat-x' "$LIVE"
check_bash 0 "quoted switch -c behind a comment with an apostrophe allows" $'# it\'s\necho "git switch -c feat-x"' "$LIVE"
check_bash 0 "quoted switch -c before a line that opens a quote allows" $'echo "git switch -c feat-x"\necho "open' "$LIVE"
check_bash 2 "switch -C existing branch blocks" "git switch -C main" "$LIVE"
check_bash 2 "switch --create blocks" "git switch --create feat-x" "$LIVE"
check_bash 2 "switch --detach blocks" "git switch --detach main" "$LIVE"
check_bash 2 "switch -d blocks" "git switch -d" "$LIVE"
check_bash 0 "switch main (default branch) allows" "git switch main" "$LIVE"
check_bash 0 "switch -q main allows" "git switch -q main" "$LIVE"

check_bash 2 "checkout feature branch blocks" "git checkout other" "$LIVE"
check_bash 2 "checkout - blocks" "git checkout -" "$LIVE"
check_bash 2 "checkout @{-1} blocks" "git checkout @{-1}" "$LIVE"
check_bash 2 "checkout @{-2} blocks" "git checkout @{-2}" "$LIVE"
check_bash 2 "checkout remote-only branch (DWIM) blocks" "git checkout remote-only" "$LIVE"
check_bash 0 "checkout --no-guess remote-only branch allows" "git checkout --no-guess remote-only" "$LIVE"
check_bash 0 "checkout non-existent non-remote name allows" "git checkout no-such-branch-or-file" "$LIVE"
check_bash 2 "checkout --conflict=diff3 other blocks" "git checkout --conflict=diff3 other" "$LIVE"
check_bash 2 "checkout -b new branch blocks" "git checkout -b feat-x" "$LIVE"
check_bash 2 "checkout -B branch blocks" "git checkout -B main" "$LIVE"
check_bash 2 "checkout --detach blocks" "git checkout --detach" "$LIVE"
check_bash 2 "checkout sha blocks" "git checkout $INIT_SHA" "$LIVE"
check_bash 2 "checkout tag blocks" "git checkout v1.0" "$LIVE"
check_bash 0 "checkout main (default branch) allows" "git checkout main" "$LIVE"
check_bash 0 "checkout -- <path> allows" "git checkout -- tracked.txt" "$LIVE"
check_bash 0 "checkout <file> without -- allows" "git checkout tracked.txt" "$LIVE"
check_bash 0 "checkout <subdir/file> without -- allows" "git checkout plugins/demo/hook.sh" "$LIVE"
check_bash 0 "checkout . without -- allows" "git checkout ." "$LIVE"
check_bash 0 "checkout main <file> without -- allows" "git checkout main tracked.txt" "$LIVE"
check_bash 0 "checkout HEAD <file> without -- allows" "git checkout HEAD tracked.txt" "$LIVE"
check_bash 2 "checkout other <file> without -- blocks" "git checkout other tracked.txt" "$LIVE"
check_bash 0 "checkout HEAD -- file allows" "git checkout HEAD -- tracked.txt" "$LIVE"
check_bash 0 "checkout main -- file allows" "git checkout main -- tracked.txt" "$LIVE"
check_bash 0 "restore tracked file allows" "git restore tracked.txt" "$LIVE"
check_bash 0 "restore -s main allows" "git restore -s main tracked.txt" "$LIVE"
check_bash 0 "restore -smain allows" "git restore -smain tracked.txt" "$LIVE"
check_bash 0 "restore --source=main allows" "git restore --source=main tracked.txt" "$LIVE"
check_bash 0 "restore --source HEAD allows" "git restore --source HEAD tracked.txt" "$LIVE"
check_bash 2 "restore -s other blocks" "git restore -s other tracked.txt" "$LIVE"
check_bash 2 "restore -sother blocks" "git restore -sother tracked.txt" "$LIVE"
check_bash 2 "restore --source=other blocks" "git restore --source=other tracked.txt" "$LIVE"
check_bash 2 "restore --source other blocks" "git restore --source other tracked.txt" "$LIVE"
check_bash 2 "checkout other -- file blocks" "git checkout other -- tracked.txt" "$LIVE"
check_bash 2 "checkout sha -- file blocks" "git checkout $INIT_SHA -- tracked.txt" "$LIVE"

# --- 2. Banner / message structure assertions ---------------------------------
count=$((count + 1))
LAST_LINE=$(printf '%s\n' "$LAST_ERR" | tail -n 1)
if grep -qF "$LIVE_REAL" <<<"$LAST_ERR" \
  && grep -qF "default branch: main" <<<"$LAST_ERR" \
  && grep -qF "this checkout's files are the code every session loads" <<<"$LAST_ERR" \
  && grep -qF "git fetch origin && git worktree add -b worktree-agent-<name> $LIVE_REAL/.claude/worktrees/<name> origin/main" <<<"$LAST_ERR" \
  && grep -qF "git pull --ff-only" <<<"$LAST_ERR" \
  && grep -qF "edit the same path inside that worktree" <<<"$LAST_ERR" \
  && [[ "$LAST_LINE" == *SYG_ALLOW_LIVE_CHECKOUT=1* ]]; then
  echo "ok   [banner]: block message names live root, default branch, why, worktree fix, ff-only sync form, and bypass on last line"
else
  echo "FAIL [banner]: block message missing required elements: $LAST_ERR"
  fail=1
fi

# A raw walk-handed word holding a literal newline must keep the reason on one
# line: a split reason's tail would parse as a bogus hold banner.
check_bash 2 "a judged word holding a literal newline still blocks" \
  $'git checkout $(echo a\necho b)' "$LIVE"
count=$((count + 1))
if awk 'NR==1 && /unresolvable word/ {found=1} END{exit !found}' "$TMP/hook.err"; then
  echo "ok   [reason one-line deny]: an unresolvable subst word denies with the reason on line 1"
else
  echo "FAIL [reason one-line deny]: the deny reason left line 1: $LAST_ERR"
  fail=1
fi

# The collapse itself, pinned where the reason really carries a newline: a
# quoted literal newline in the `-- <paths>` form reaches the message intact,
# and `_flat` must collapse it to `a b` on line 1 — a split reason's tail
# (`b -- <paths> ...`) would land after line 1 and could parse as a bogus
# hold banner.
check_bash 2 "a quoted-literal-newline checkout word still blocks" \
  $'git checkout \'a\nb\' -- tracked.txt' "$LIVE"
count=$((count + 1))
if awk 'NR==1 && index($0, "git checkout a b -- <paths>") {ok=1} NR>1 && index($0, "<paths>") {bad=1} END{exit !(ok && !bad)}' "$TMP/hook.err"; then
  echo "ok   [reason single-line]: a raw word holding a newline keeps the reason on one line"
else
  echo "FAIL [reason single-line]: the reason line split or lost the deny: $LAST_ERR"
  fail=1
fi

# --- 3. Stash, commit, history/tree mutations, pull, apply, bisect ------------
check_bash 2 "stash (bare) blocks" "git stash" "$LIVE"
check_bash 2 "stash push blocks" "git stash push -m wip" "$LIVE"
check_bash 2 "stash pop blocks" "git stash pop" "$LIVE"
check_bash 2 "stash drop blocks" "git stash drop" "$LIVE"
check_bash 0 "stash list allows" "git stash list" "$LIVE"
check_bash 0 "stash show allows" "git stash show" "$LIVE"

check_bash 2 "commit blocks" "git commit -m wip" "$LIVE"
check_bash 2 "merge blocks" "git merge other" "$LIVE"
check_bash 2 "rebase blocks" "git rebase other" "$LIVE"
check_bash 2 "cherry-pick blocks" "git cherry-pick $INIT_SHA" "$LIVE"
check_bash 2 "revert blocks" "git revert HEAD" "$LIVE"
check_bash 2 "am blocks" "git am patch.mbox" "$LIVE"
check_bash 2 "reset --hard blocks" "git reset --hard HEAD" "$LIVE"
check_bash 2 "reset (mixed) blocks" "git reset HEAD~1" "$LIVE"
check_bash 0 "merge --abort allows" "git merge --abort" "$LIVE"
check_bash 0 "merge --quit allows" "git merge --quit" "$LIVE"
check_bash 0 "rebase --abort allows" "git rebase --abort" "$LIVE"
check_bash 0 "rebase --quit allows" "git rebase --quit" "$LIVE"
check_bash 0 "cherry-pick --abort allows" "git cherry-pick --abort" "$LIVE"
check_bash 0 "revert --quit allows" "git revert --quit" "$LIVE"
check_bash 0 "am --abort allows" "git am --abort" "$LIVE"

check_bash 2 "rm blocks" "git rm tracked.txt" "$LIVE"
check_bash 2 "mv blocks" "git mv tracked.txt renamed.txt" "$LIVE"
check_bash 2 "read-tree -u blocks" "git read-tree -u HEAD" "$LIVE"
check_bash 2 "read-tree -m blocks" "git read-tree -m HEAD" "$LIVE"
check_bash 2 "read-tree -um blocks" "git read-tree -um HEAD" "$LIVE"
check_bash 0 "read-tree without -u/-m allows" "git read-tree HEAD" "$LIVE"

check_bash 2 "update-ref HEAD blocks" "git update-ref HEAD $INIT_SHA" "$LIVE"
check_bash 2 "update-ref refs/heads/main blocks" "git update-ref refs/heads/main $INIT_SHA" "$LIVE"
check_bash 2 "update-ref -d refs/heads/other blocks" "git update-ref -d refs/heads/other" "$LIVE"
check_bash 2 "update-ref -m reason refs/heads/main blocks" "git update-ref -m reason refs/heads/main $INIT_SHA" "$LIVE"
check_bash 2 "update-ref --stdin blocks" "git update-ref --stdin" "$LIVE"
check_bash 0 "update-ref refs/remotes/origin/main allows" "git update-ref refs/remotes/origin/main $INIT_SHA" "$LIVE"
check_bash 0 "update-ref refs/tags/v1.0 allows" "git update-ref refs/tags/v1.0 $INIT_SHA" "$LIVE"
check_bash 2 "symbolic-ref HEAD <ref> blocks" "git symbolic-ref HEAD refs/heads/other" "$LIVE"
check_bash 2 "symbolic-ref -m reason HEAD <ref> blocks" "git symbolic-ref -m reason HEAD refs/heads/other" "$LIVE"
check_bash 0 "symbolic-ref HEAD (read, one operand) allows" "git symbolic-ref HEAD" "$LIVE"
check_bash 0 "symbolic-ref --short -q HEAD (read) allows" "git symbolic-ref --short -q HEAD" "$LIVE"
check_bash 2 "symbolic-ref -d HEAD blocks" "git symbolic-ref -d HEAD" "$LIVE"
check_bash 2 "symbolic-ref --delete HEAD blocks" "git symbolic-ref --delete HEAD" "$LIVE"
check_bash 0 "symbolic-ref -d refs/remotes/origin/HEAD allows" "git symbolic-ref -d refs/remotes/origin/HEAD" "$LIVE"
check_bash 0 "pull --ff-only origin main allows" "git pull --ff-only origin main" "$LIVE"
check_bash 0 "SYG_ALLOW_LIVE_CHECKOUT=1 prefix on git allows" "SYG_ALLOW_LIVE_CHECKOUT=1 git commit -m x" "$LIVE"
check_bash 0 "symbolic-ref refs/remotes/origin/HEAD <ref> allows" \
  "git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main" "$LIVE"

check_bash 0 "pull --ff-only (no refspec) allows" "git pull --ff-only" "$LIVE"
check_bash 0 "pull --ff-only origin allows" "git pull --ff-only origin" "$LIVE"
check_bash 0 "pull --ff-only origin main allows" "git pull --ff-only origin main" "$LIVE"
check_bash 2 "pull --ff-only non-origin remote blocks" "git pull --ff-only upstream" "$LIVE"
check_bash 2 "pull --ff-only non-origin remote with default branch blocks" "git pull --ff-only upstream main" "$LIVE"
check_bash 2 "pull --ff-only origin feat blocks" "git pull --ff-only origin feat" "$LIVE"
check_bash 2 "pull --ff-only origin main feat blocks" "git pull --ff-only origin main feat" "$LIVE"
check_bash 2 "pull without --ff-only blocks" "git pull origin main" "$LIVE"
check_bash 2 "bare pull blocks" "git pull" "$LIVE"
check_bash 2 "pull --ff-only --ff blocks" "git pull --ff-only --ff" "$LIVE"
check_bash 0 "pull --ff --ff-only allows" "git pull --ff --ff-only" "$LIVE"
check_bash 2 "pull --ff-only --rebase blocks" "git pull --ff-only --rebase" "$LIVE"
check_bash 2 "pull --ff-only --rebase=merges blocks" "git pull --ff-only --rebase=merges" "$LIVE"
check_bash 0 "pull --ff-only --rebase=false allows" "git pull --ff-only --rebase=false" "$LIVE"
check_bash 2 "pull --ff-only -r blocks" "git pull --ff-only -r" "$LIVE"
check_bash 2 "pull -qr --ff-only blocks" "git pull -qr --ff-only" "$LIVE"
check_bash 0 "pull --ff-only --no-rebase allows" "git pull --ff-only --no-rebase" "$LIVE"

# --- held live checkout (checkout-hold's marker in the main .git) ------------
printf 'freeze for release review\n' >"$LIVE/.git/seyag-checkout-hold"
check_bash 2 "held: git pull --ff-only blocks" "git pull --ff-only" "$LIVE"
count=$((count + 1))
if grep -qxF 'Hold: freeze for release review' <<<"$LAST_ERR" \
  && grep -qF 'checkout-hold lift --repo '"$LIVE_REAL" <<<"$LAST_ERR" \
  && grep -qF 'Why: a pull here puts the new files live in every session on the machine' <<<"$LAST_ERR" \
  && ! grep -qF "this checkout's files are the code every session loads" <<<"$LAST_ERR"; then
  echo "ok   [2]: held banner holds the reason, the lift command, and no worktree banner text"
else
  echo "FAIL [held-banner]: held banner missing its reason or lift command: $LAST_ERR"
  fail=1
fi
# TASK-603: expansion precedes the hold check, so the hold sees
# the emptied rest (never a dropped word's `--abort`) and the hold banner wins over
# the drop reason; the harness asserts the banner text, not only rc 2.
check_bash 2 "held: git merge with an unresolvable word blocks (hold banner wins over the drop reason)" \
  'git merge $T603_UNSET' "$LIVE"
count=$((count + 1))
if grep -qxF 'Hold: freeze for release review' <<<"$LAST_ERR" && ! grep -qF 'unresolvable word' <<<"$LAST_ERR"; then
  echo "ok   [2]: held merge with an unresolvable word prints the hold banner, not the drop reason"
else
  echo "FAIL [held-drop-order]: held merge with an unresolvable word must print the hold banner alone: $LAST_ERR"
  fail=1
fi
check_bash 2 "held: git pull --ff-only -n blocks" "git pull --ff-only -n" "$LIVE"
check_bash 2 "held: git pull --ff-only origin main blocks" "git pull --ff-only origin main" "$LIVE"
check_bash 2 "held: git -C <live> pull --ff-only from an unrelated cwd blocks" "git -C $LIVE pull --ff-only" "$NOREPO"
check_bash 0 "held: git fetch allows" "git fetch origin" "$LIVE"
check_bash 0 "held: git merge --abort allows" "git merge --abort" "$LIVE"
check_bash 0 "held: a pull in a linked worktree allows" "git pull --ff-only" "$WT"
check_bash 0 "held: SYG_ALLOW_LIVE_CHECKOUT=1 prefix on pull allows" "SYG_ALLOW_LIVE_CHECKOUT=1 git pull --ff-only" "$LIVE"
: >"$LIVE/.git/seyag-checkout-hold"
check_bash 2 "held with an empty marker blocks" "git pull --ff-only" "$LIVE"
count=$((count + 1))
if grep -qxF 'Hold: (no reason recorded)' <<<"$LAST_ERR"; then
  echo "ok   [2]: an empty hold marker says (no reason recorded)"
else
  echo "FAIL [empty-hold]: empty marker banner lacks (no reason recorded): $LAST_ERR"
  fail=1
fi
rm -f "$LIVE/.git/seyag-checkout-hold"
check_bash 0 "with the hold marker removed, pull --ff-only allows" "git pull --ff-only" "$LIVE"
check_bash 2 "with the hold marker removed, merge prints the old worktree banner" "git merge x" "$LIVE"
count=$((count + 1))
if grep -qF "this checkout's files are the code every session loads" <<<"$LAST_ERR" \
  && ! grep -qF 'Hold:' <<<"$LAST_ERR"; then
  echo "ok   [2]: unheld merge banner is the worktree banner"
else
  echo "FAIL [unheld-banner]: unheld merge banner: $LAST_ERR"
  fail=1
fi

check_bash 0 "apply --check allows" "git apply --check patch.diff" "$LIVE"
check_bash 0 "apply --stat allows" "git apply --stat patch.diff" "$LIVE"
check_bash 0 "apply --numstat allows" "git apply --numstat patch.diff" "$LIVE"
check_bash 0 "apply --summary allows" "git apply --summary patch.diff" "$LIVE"
check_bash 2 "apply --stat --apply blocks" "git apply --stat --apply patch.diff" "$LIVE"
check_bash 2 "apply --stat --index blocks" "git apply --stat --index patch.diff" "$LIVE"
check_bash 2 "apply without check/stat/numstat/summary blocks" "git apply patch.diff" "$LIVE"

check_bash 2 "clean -fdx blocks" "git clean -fdx" "$LIVE"
check_bash 0 "clean -n allows" "git clean -n" "$LIVE"
check_bash 0 "clean -ndx allows" "git clean -ndx" "$LIVE"
check_bash 0 "clean --dry-run -fdx allows" "git clean --dry-run -fdx" "$LIVE"
check_bash 2 "sparse-checkout set foo blocks" "git sparse-checkout set foo" "$LIVE"
check_bash 2 "sparse-checkout add foo blocks" "git sparse-checkout add foo" "$LIVE"
check_bash 2 "sparse-checkout reapply blocks" "git sparse-checkout reapply" "$LIVE"
check_bash 2 "sparse-checkout init blocks" "git sparse-checkout init" "$LIVE"
check_bash 2 "sparse-checkout disable blocks" "git sparse-checkout disable" "$LIVE"
check_bash 0 "sparse-checkout list allows" "git sparse-checkout list" "$LIVE"
check_bash 0 "sparse-checkout check-rules allows" "git sparse-checkout check-rules" "$LIVE"

check_bash 2 "bisect start blocks" "git bisect start" "$LIVE"
check_bash 0 "bisect log allows" "git bisect log" "$LIVE"

# --- 4. Allowed read-only, fetch, worktree, branch commands -------------------
check_bash 0 "fetch allows" "git fetch origin" "$LIVE"
check_bash 0 "status allows" "git status --short" "$LIVE"
check_bash 0 "log allows" "git log --oneline -5" "$LIVE"
check_bash 0 "diff allows" "git diff" "$LIVE"
check_bash 0 "worktree add allows" "git worktree add -b new-wt $LIVE/.claude/worktrees/new-wt main" "$LIVE"
check_bash 0 "worktree list allows" "git worktree list" "$LIVE"
check_bash 0 "worktree remove allows" "git worktree remove $LIVE/.claude/worktrees/new-wt" "$LIVE"
check_bash 0 "worktree prune allows" "git worktree prune" "$LIVE"
check_bash 0 "branch (creating ref) allows" "git branch new-ref main" "$LIVE"

# --- 5. Directory resolution: -C, cd, pushd, --git-dir, --work-tree, GIT_DIR -
check_bash 2 "git -C <live> commit from unrelated cwd blocks" "git -C $LIVE commit -m x" "$NOREPO"
check_bash 2 "git -C <live-subdir> commit from unrelated cwd blocks" "git -C $PLUGIN_SUB commit -m x" "$NOREPO"
check_bash 2 "cd <live> && git commit from unrelated cwd blocks" "cd $LIVE && git commit -m x" "$NOREPO"
check_bash 2 "pushd <live> && git commit from unrelated cwd blocks" "pushd $LIVE && git commit -m x" "$NOREPO"
check_bash 0 "commit inside linked worktree allows" "git commit -m x" "$WT"
check_bash 0 "switch -c inside linked worktree allows" "git switch -c another" "$WT"
check_bash 0 "git -C <linked-wt> commit from live cwd allows" "git -C $WT commit -m x" "$LIVE"
check_bash 0 "cd <linked-wt> && git commit from live cwd allows" "cd $WT && git commit -m x" "$LIVE"
check_bash 0 "commit inside nested .claude/worktrees linked worktree allows" "git commit -m x" "$NESTED_WT"
check_bash 2 "unexpanded git -C \"\$VAR\" commit with live payload cwd blocks (falls back to payload cwd)" \
  'git -C "$UNSET_VAR" commit -m x' "$LIVE"
check_bash 2 "unreadable cd target with live payload cwd blocks (falls back to payload cwd)" \
  'cd "$UNSET_VAR" && git commit -m x' "$LIVE"
check_bash 2 "git --git-dir=<live/.git> commit from unrelated cwd blocks" \
  "git --git-dir=$LIVE/.git commit -m x" "$NOREPO"
check_bash 2 "git --git-dir <live/.git> commit from unrelated cwd blocks" \
  "git --git-dir $LIVE/.git commit -m x" "$NOREPO"
check_bash 2 "git --work-tree=<live> commit from unrelated cwd blocks" \
  "git --work-tree=$LIVE commit -m x" "$NOREPO"
check_bash 2 "git --work-tree <live> commit from unrelated cwd blocks" \
  "git --work-tree $LIVE commit -m x" "$NOREPO"
check_bash 2 "git --git-dir=<live/.git> --work-tree=<live> commit from unrelated cwd blocks" \
  "git --git-dir=$LIVE/.git --work-tree=$LIVE commit -m x" "$NOREPO"
check_bash 0 "git --git-dir=<other/.git> commit from live cwd allows" \
  "git --git-dir=$SECOND/.git commit -m x" "$LIVE"
check_bash 2 "git --work-tree=<linked-wt> commit from live cwd blocks" \
  "git --work-tree=$WT commit -m x" "$LIVE"
check_bash 2 "git --work-tree=<linked-wt> checkout other from live cwd blocks" \
  "git --work-tree=$WT checkout other" "$LIVE"
check_bash 2 "GIT_DIR=<live/.git> git --work-tree=<linked-wt> checkout other from elsewhere blocks" \
  "GIT_DIR=$LIVE/.git git --work-tree=$WT checkout other" "$NOREPO"
check_bash 2 "git --work-tree=<live> commit from non-live repo cwd blocks" \
  "git --work-tree=$LIVE commit -m x" "$SECOND"
check_bash 0 "git --work-tree=<linked-wt> commit from inside linked worktree allows" \
  "git --work-tree=$WT commit -m x" "$WT"
check_bash 0 "git --git-dir=<other/.git> --work-tree=<other> commit from live cwd allows" \
  "git --git-dir=$SECOND/.git --work-tree=$SECOND commit -m x" "$LIVE"
check_bash 2 "GIT_DIR=<live/.git> prefix git commit from unrelated cwd blocks" \
  "GIT_DIR=$LIVE/.git git commit -m x" "$NOREPO"
check_bash 2 "GIT_WORK_TREE=<live> prefix git commit from unrelated cwd blocks" \
  "GIT_WORK_TREE=$LIVE git commit -m x" "$NOREPO"
check_bash 0 "GIT_DIR=<other/.git> prefix git commit from live cwd allows" \
  "GIT_DIR=$SECOND/.git git commit -m x" "$LIVE"
check_bash 2 "export GIT_DIR=<live/.git> && git commit from unrelated cwd blocks" \
  "export GIT_DIR=$LIVE/.git && git commit -m x" "$NOREPO"
check_bash 2 "export GIT_WORK_TREE=<live> && git commit from unrelated cwd blocks" \
  "export GIT_WORK_TREE=$LIVE && git commit -m x" "$NOREPO"
check_bash 2 "declare -n before export GIT_WORK_TREE treats it as unresolvable and blocks from live payload cwd" \
  "cd $SECOND && declare -n r=GIT_WORK_TREE; r=$LIVE; export GIT_WORK_TREE; git commit -m x" "$LIVE"
check_bash 2 "declare -n alias export r poisons tracked env and blocks from live payload cwd" \
  "cd $SECOND && declare -n r=GIT_WORK_TREE; r=$LIVE; export r; git commit -m x" "$LIVE"
check_bash 2 "declare -n poisons pre-exported GIT_DIR and blocks from live payload cwd" \
  "export GIT_DIR=$SECOND/.git; declare -n r=GIT_DIR; r=$LIVE/.git; git commit -m x" "$LIVE"
check_bash 0 "export GIT_DIR=<other/.git> && git commit from live cwd allows" \
  "export GIT_DIR=$SECOND/.git && git commit -m x" "$LIVE"
check_bash 2 "unexpanded --git-dir=\"\$VAR\" with live payload cwd blocks" \
  'git --git-dir="$UNSET_VAR" commit -m x' "$LIVE"
check_bash 2 "unexpanded --work-tree=\"\$VAR\" with live payload cwd blocks" \
  'git --work-tree="$UNSET_VAR" commit -m x' "$LIVE"
check_bash 0 "git worktree add then git -C <new-wt> commit in same command allows" \
  "git worktree add -b n .claude/worktrees/new main && git -C .claude/worktrees/new commit -m x" "$LIVE"
check_bash 0 "git worktree add then cd <new-wt> && git commit in same command allows" \
  "git worktree add -b n .claude/worktrees/new main && cd .claude/worktrees/new && git commit -m x" "$LIVE"
check_bash 0 "git worktree add -q -b then git -C <new-wt> apply --index in same command allows" \
  "git worktree add -q -b audit-lows-b .claude/worktrees/lowsB-release $INIT_SHA && git -C .claude/worktrees/lowsB-release apply --index ../../dispatch/lowsB.patch" "$LIVE"
check_bash 0 "git worktree add --lock --reason then git -C <new-wt> --work-tree=<new-wt> commit allows" \
  "git worktree add --lock --reason wip -B n .claude/worktrees/new/sub main && git -C .claude/worktrees/new/sub --work-tree=.claude/worktrees/new/sub/inner commit -m x" "$LIVE"
check_bash 2 "git -C <non-existent-wt> commit with no worktree add still blocks" \
  "git -C .claude/worktrees/never-made commit -m x" "$LIVE"
check_bash 2 "cd <non-existent-wt> && git commit with no worktree add still blocks" \
  "cd .claude/worktrees/never-made && git commit -m x" "$LIVE"
check_bash 2 "git worktree add ../elsewhere && git commit in live root still blocks" \
  "git worktree add ../elsewhere && git commit -m x" "$LIVE"
check_bash 2 "git worktree add on existing non-empty tracked dir then git -C <dir> commit still blocks" \
  "git worktree add plugins; git -C plugins commit -am x" "$LIVE"

# --- TASK-659: the delegation skill's step-0 self-heal, judged as text only ---
# The skill's worktree-contract block runs `git reset --hard "$REQ"` after an
# `if` whose else branch holds unresolvable `gd=$(cd "$(git rev-parse ...)")`
# assignments. The walk must not pin the substitutions' after-worlds (their
# payload-cwd fallback) onto the trailing reset, which would judge it at the
# live root and block the heal. Nothing here executes the judged command.
STEP0_CMD=$(cat <<EOF
cd "$NESTED_WT" || exit 1
REQ=$INIT_SHA
WT='$NESTED_WT'
if [ -n "\$WT" ]; then
  case "\$WT" in /*) ;; *) echo "STOP: WT must be an absolute path (got: \$WT)"; exit 1 ;; esac
  WT_REAL=\$(cd "\$WT" 2>/dev/null && pwd -P) || WT_REAL=
  { [ -n "\$WT_REAL" ] && [ "\$(pwd -P)" = "\$WT_REAL" ]; } || { echo "STOP: not in the unit worktree (\$WT) - a missing or mismatched worktree is STOP-and-report, never git worktree add"; exit 1; }
else
  gd=\$(cd "\$(git rev-parse --git-dir 2>/dev/null)" 2>/dev/null) || gd=
  gcd=\$(cd "\$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null) || gcd=
  [ -n "\$gd" ] && [ -n "\$gcd" ] && [ "\$gd" != "\$gcd" ] || { echo 'STOP: not in a linked worktree - isolation was lost; stop and report'; exit 1; }
fi
head_sha=\$(git rev-parse HEAD 2>/dev/null) || { echo 'STOP: git rev-parse HEAD failed (not a git repository, or an unborn/corrupt HEAD) - STOP-and-report'; exit 1; }
if [ "\$head_sha" != "\$(git rev-parse --verify -q "\$REQ^{commit}")" ]; then
  git cat-file -e "\$REQ^{commit}" 2>/dev/null \
    && st_out=\$(git status --porcelain 2>/dev/null) && [ -z "\$st_out" ] \
    && case "\$(git branch --show-current)" in worktree-agent-*) true ;; *) false ;; esac \
    && log_out=\$(git log --oneline "\$REQ..HEAD" 2>/dev/null) && [ -z "\$log_out" ] \
    && git reset --hard "\$REQ" \
    || { echo 'STOP: base differs and a self-heal condition fails'; exit 1; }
fi
EOF
)
check_bash 0 "delegation step-0 self-heal compound allows from live root" "$STEP0_CMD" "$LIVE"
check_bash 0 "delegation step-0 bare reset control allows from live root" \
  "cd $NESTED_WT || exit 1
git reset --hard HEAD" "$LIVE"
# TASK-665 fold: the same step-0 compound spelled with WT='' (the delegation
# skill's isolation dispatch, whose else branch holds the unresolvable
# `gd`/`gcd` substitutions). With the leading cd into the nested worktree the
# trailing reset is judged at the cd target — a linked worktree, not a live
# root — and allows; the identical shape WITHOUT a resolvable cd keeps the
# payload cwd at the live root, the substitutions fall back to it, and the
# reset blocks there. The control proves the row above passes for the right
# reason. Judged from the clone-style live root the probe builds ($LIVE),
# never from a linked worktree (which silently allows everything).
STEP0_WT_EMPTY=${STEP0_CMD/"WT='$NESTED_WT'"/"WT=''"}
check_bash 0 "delegation step-0 self-heal compound with WT empty (isolation dispatch) allows from live root" "$STEP0_WT_EMPTY" "$LIVE"
STEP0_NOCD=${STEP0_CMD#*$'\n'}
STEP0_NOCD=${STEP0_NOCD/"WT='$NESTED_WT'"/"WT=''"}
check_bash 2 "delegation step-0 WT-empty shape without a resolvable cd blocks at the live payload cwd" "$STEP0_NOCD" "$LIVE"

# --- TASK-660: a target an earlier `git clone` in the same command creates ----
# Mirror of the TASK-561 init rows: the clone's last positional is the
# destination directory, recorded as a new repository when it lies outside
# every live root, so `git -C` / `cd` into it in the same command is judged
# there, not at the payload cwd.
check_bash 0 "git clone then git -C into the just-created target allows" \
  "git clone -q $ORIGIN $TMP/clone-t && git -C $TMP/clone-t checkout -q -B main $INIT_SHA" "$LIVE"
check_bash 0 "git clone then cd into the just-created target allows" \
  "git clone -q $ORIGIN $TMP/clone-t2 && cd $TMP/clone-t2 && git commit -m x" "$LIVE"
# Deny rows: note_git_clone's refusal branches leave the clone's target
# unrecorded, so the same-command `git -C <target>` is judged by ordinary
# rules — one-positional, --separate-git-dir, under-live-root and a value
# option's word all fall back to the payload cwd (a live root here) and block.
# NOT row-pinnable: an existing non-empty destination. Its refusal makes
# `git -C <dest>` resolve to an ordinary directory outside every live root,
# so the command is allowed and fails at run time with git's own rc (verified:
# the row passes 0≠2 with empty stderr) — a deny row here would pin a natural
# failure, not the guard. The scratch-var and unresolvable-destination
# refusals likewise fall back to ordinary judging pinned by the existing
# scratch-var and unresolvable rows above.
check_bash 2 "one-positional clone records nothing, so git -C of its target blocks at payload cwd" \
  "git clone $TMP/clone-nx && git -C $TMP/clone-nx commit -m x" "$LIVE"
check_bash 2 "--separate-git-dir clone records nothing, later git -C blocks at payload cwd" \
  "git clone --separate-git-dir=$TMP/clone-sgd $ORIGIN $TMP/clone-sd && git -C $TMP/clone-sd commit -m x" "$LIVE"
check_bash 2 "clone destination under the live root records nothing, later git -C blocks" \
  "git clone -q $ORIGIN $LIVE/clone-under && git -C $LIVE/clone-under commit -m x" "$LIVE"
check_bash 2 "a value option consumes its word, so git -C of that word blocks at payload cwd" \
  "git clone -q $ORIGIN --origin $TMP/clone-vo && git -C $TMP/clone-vo commit -m x" "$LIVE"

# --- 6. Edit / Write / MultiEdit / NotebookEdit & check-ignore 128 ------------
check_file 2 "Edit of a tracked file in live root blocks" Edit "$LIVE/tracked.txt" "$LIVE"
check_file 2 "MultiEdit of a tracked file in live root blocks" MultiEdit "$LIVE/tracked.txt" "$LIVE"
check_file 2 "NotebookEdit of a tracked file in live root blocks" NotebookEdit "$LIVE/tracked.txt" "$LIVE"
check_file 0 "NotebookEdit of a gitignored file in live root allows" NotebookEdit "$LIVE/.claude/dispatch/nb.ipynb" "$LIVE"
check_file 0 "NotebookEdit inside linked worktree allows" NotebookEdit "$WT/tracked.txt" "$WT"
check_file 2 "relative file_path resolved against payload cwd blocks" Edit "tracked.txt" "$LIVE"
check_file 2 "relative file_path from subdir resolved against payload cwd blocks" Edit "../../tracked.txt" "$PLUGIN_SUB"
check_file 2 "Write of a new non-ignored file inside live root blocks" Write "$LIVE/new-source.sh" "$LIVE"
check_file 2 "Edit of a file under .git/ blocks" Edit "$LIVE/.git/config" "$LIVE"
check_file 2 "Write of a file under .git/hooks/ blocks" Write "$LIVE/.git/hooks/pre-commit" "$LIVE"

check_file 0 "Edit of an existing gitignored file allows" Edit "$LIVE/.claude/dispatch/unit.md" "$LIVE"
check_file 0 "Write of a new path matching .gitignore (*.log) allows" Write "$LIVE/debug.log" "$LIVE"
check_file 0 "Write of a new path inside a non-existent gitignored dir (build/) allows" Write "$LIVE/build/output.txt" "$LIVE"
check_file 0 "Edit inside external linked worktree allows" Edit "$WT/tracked.txt" "$WT"
check_file 0 "Edit inside nested .claude/worktrees linked worktree allows" Edit "$NESTED_WT/tracked.txt" "$LIVE"
check_file 0 "Write of a new file inside nested .claude/worktrees linked worktree allows" Write "$NESTED_WT/new.txt" "$LIVE"

SHIM_DIR="$TMP/git-shim"
mkdir -p "$SHIM_DIR"
REAL_GIT=$(command -v git)
cat >"$SHIM_DIR/git" <<EOF
#!/bin/bash
for a in "\$@"; do
  [ "\$a" = "check-ignore" ] && exit 128
done
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$SHIM_DIR/git"
check_file 0 "check-ignore exit 128 on existing path fails open (allows)" \
  Edit "$LIVE/tracked.txt" "$LIVE" PATH="$SHIM_DIR:$PATH"
check_file 0 "check-ignore exit 128 on non-existent parent dir fails open (allows)" \
  Write "$LIVE/uncreated-dir/file.txt" "$LIVE" PATH="$SHIM_DIR:$PATH"

# --- 7. Configuration & Bypass env vars ---------------------------------------
check_bash 0 "CLAUDE_PLUGIN_ROOT pointing at a non-git dir allows git commit" \
  "git commit -m x" "$LIVE" CLAUDE_PLUGIN_ROOT="$NOREPO"
check_file 0 "CLAUDE_PLUGIN_ROOT pointing at a non-git dir allows Edit" \
  Edit "$LIVE/tracked.txt" "$LIVE" CLAUDE_PLUGIN_ROOT="$NOREPO"

check_bash 0 "CLAUDE_PLUGIN_ROOT inside repo without .claude-plugin/marketplace.json is inert (Bash)" \
  "git commit -m x" "$SECOND" CLAUDE_PLUGIN_ROOT="$SECOND/plugins/sub"
check_file 0 "CLAUDE_PLUGIN_ROOT inside repo without .claude-plugin/marketplace.json is inert (Edit)" \
  Edit "$SECOND/app.txt" "$SECOND" CLAUDE_PLUGIN_ROOT="$SECOND/plugins/sub"

check_bash 0 "SYG_LIVE_CHECKOUT_AUTO=0 disables auto plugin root detection (Bash)" \
  "git commit -m x" "$LIVE" SYG_LIVE_CHECKOUT_AUTO=0
check_file 0 "SYG_LIVE_CHECKOUT_AUTO=0 disables auto plugin root detection (Edit)" \
  Edit "$LIVE/tracked.txt" "$LIVE" SYG_LIVE_CHECKOUT_AUTO=0

check_bash 2 "SYG_LIVE_CHECKOUTS naming a second repo blocks commit there" \
  "git commit -m x" "$SECOND" SYG_LIVE_CHECKOUT_AUTO=0 SYG_LIVE_CHECKOUTS="$SECOND:$NOREPO"
check_file 2 "SYG_LIVE_CHECKOUTS naming a second repo blocks Edit there" \
  Edit "$SECOND/app.txt" "$SECOND" SYG_LIVE_CHECKOUT_AUTO=0 SYG_LIVE_CHECKOUTS="$SECOND"
check_bash 0 "second repo with origin/HEAD=trunk allows switch trunk" \
  "git switch trunk" "$SECOND" SYG_LIVE_CHECKOUT_AUTO=0 SYG_LIVE_CHECKOUTS="$SECOND"
check_bash 2 "second repo with origin/HEAD=trunk blocks switch main" \
  "git switch main" "$SECOND" SYG_LIVE_CHECKOUT_AUTO=0 SYG_LIVE_CHECKOUTS="$SECOND"
count=$((count + 1))
if grep -qF "$SECOND_REAL" <<<"$LAST_ERR" && grep -qF "default branch: trunk" <<<"$LAST_ERR"; then
  echo "ok   [banner-second]: second repo block message names $SECOND_REAL and default branch trunk"
else
  echo "FAIL [banner-second]: second repo block message missing expected root/branch: $LAST_ERR"
  fail=1
fi

check_bash 0 "SYG_ALLOW_LIVE_CHECKOUT=1 as prefix word in command allows" \
  "SYG_ALLOW_LIVE_CHECKOUT=1 git commit -m x" "$LIVE"
check_bash 0 "SYG_ALLOW_LIVE_CHECKOUT=1 after env in command allows" \
  "env SYG_ALLOW_LIVE_CHECKOUT=1 git switch other" "$LIVE"
check_bash 0 "export SYG_ALLOW_LIVE_CHECKOUT=1 earlier in command allows" \
  "export SYG_ALLOW_LIVE_CHECKOUT=1 && git commit -m x" "$LIVE"
check_bash 2 "true SYG_ALLOW_LIVE_CHECKOUT=1; git commit still blocks" \
  "true SYG_ALLOW_LIVE_CHECKOUT=1; git commit -m x" "$LIVE"
check_bash 2 "SYG_ALLOW_LIVE_CHECKOUT=1 on earlier command only still blocks later git commit" \
  "SYG_ALLOW_LIVE_CHECKOUT=1 true && git commit -m x" "$LIVE"
check_bash 2 "SYG_ALLOW_LIVE_CHECKOUT=1 as git argument still blocks" \
  "git commit -m SYG_ALLOW_LIVE_CHECKOUT=1" "$LIVE"
check_bash 2 "SYG_ALLOW_LIVE_CHECKOUT=1 only inside quoted commit message still blocks" \
  'git commit -m "mention SYG_ALLOW_LIVE_CHECKOUT=1 in msg"' "$LIVE"
check_bash 0 "SYG_ALLOW_LIVE_CHECKOUT=1 in hook environment allows Bash" \
  "git commit -m x" "$LIVE" SYG_ALLOW_LIVE_CHECKOUT=1
check_file 0 "SYG_ALLOW_LIVE_CHECKOUT=1 in hook environment allows Edit" \
  Edit "$LIVE/tracked.txt" "$LIVE" SYG_ALLOW_LIVE_CHECKOUT=1

# --- 8. Fail-open edge cases --------------------------------------------------
run_hook 0 "malformed JSON fails open" "{not valid json"
run_hook 0 "empty JSON fails open" "{}"
run_hook 0 "non-guarded tool (Read) fails open" \
  "$(jq -nc --arg p "$LIVE/tracked.txt" '{tool_name:"Read",tool_input:{file_path:$p}}')"

# --- 9. Judge module (hooks/lib/live_checkout.py): cwd-safe, one jq, cached ---
# a. The hook process runs in a directory holding a planted subprocess.py. The
#    judge must not import it: python3 -I in the guard keeps the cwd off
#    sys.path.
PLANT="$TMP/planted-cwd"
MARKER="$TMP/planted-marker"
mkdir -p "$PLANT"
printf 'open("%s", "w").close()\n' "$MARKER" >"$PLANT/subprocess.py"
PLANT_PAYLOAD=$(jq -nc --arg d "$LIVE" '{tool_name:"Bash",tool_input:{command:"git switch other"},cwd:$d}')
rm -f "$MARKER"
(cd "$PLANT" && printf '%s' "$PLANT_PAYLOAD" | env \
  -u CLAUDE_PLUGIN_ROOT -u SYG_LIVE_CHECKOUT_AUTO -u SYG_LIVE_CHECKOUTS -u SYG_ALLOW_LIVE_CHECKOUT \
  CLAUDE_PLUGIN_ROOT="$PLUGIN_SUB" bash "$HOOK" >/dev/null 2>"$TMP/planted.err")
planted_rc=$?
count=$((count + 1))
if [ "$planted_rc" = 2 ] && [ ! -e "$MARKER" ]; then
  echo "ok   [2]: planted subprocess.py in the process cwd is not imported; still blocks"
else
  echo "FAIL [rc=$planted_rc, marker $([ -e "$MARKER" ] && echo present || echo absent)]: planted subprocess.py in the process cwd is not imported"
  fail=1
fi

# a2. python3 shim on PATH (hook process only): the shim records it ran (so the
#     row cannot pass with the shim unused) and the hook still keeps the planted
#     subprocess.py out and blocks.
REAL_PY3=$(command -v python3)
PY_SHIM="$TMP/py-shim"
mkdir -p "$PY_SHIM"
PY3_RAN="$TMP/py3-shim-ran"
printf '#!/bin/bash\necho ran >>"%s"\nexec "%s" "$@"\n' "$PY3_RAN" "$REAL_PY3" >"$PY_SHIM/python3"
chmod +x "$PY_SHIM/python3"
rm -f "$PY3_RAN" "$MARKER"
(cd "$PLANT" && printf '%s' "$PLANT_PAYLOAD" | env \
  -u CLAUDE_PLUGIN_ROOT -u SYG_LIVE_CHECKOUT_AUTO -u SYG_LIVE_CHECKOUTS -u SYG_ALLOW_LIVE_CHECKOUT \
  CLAUDE_PLUGIN_ROOT="$PLUGIN_SUB" PATH="$PY_SHIM:$PATH" bash "$HOOK" >/dev/null 2>"$TMP/planted-py3.err")
py3_rc=$?
count=$((count + 1))
if [ "$py3_rc" = 2 ] && [ ! -e "$MARKER" ] && [ -s "$PY3_RAN" ]; then
  echo "ok   [2]: python3 shim: planted subprocess.py in the process cwd is not imported; still blocks"
else
  echo "FAIL [rc=$py3_rc, marker $([ -e "$MARKER" ] && echo present || echo absent), shim $([ -s "$PY3_RAN" ] && echo ran || echo did-not-run)]: python3 shim: planted subprocess.py in the process cwd is not imported; still blocks"
  fail=1
fi

# a3. Top-only realpath failure: the Edit branch allows (pre-#297 compared the unresolved
#     top and blocked). The two multi-path realpath calls in one hook run have the SAME
#     arguments (add_live_root's and the Edit branch's: -- <root>/.git <root>/.git <root>),
#     so the shim drops the toplevel argument on the SECOND such call only: add_live_root
#     keeps its top and registers the root; the Edit branch loses it and must allow.
RT_REAL=$(command -v realpath)
RT_SHIM="$TMP/rt-shim"
mkdir -p "$RT_SHIM"
RT_COUNT="$TMP/rt-count"
: >"$RT_COUNT"
printf '#!/bin/bash\nif [ "$#" -eq 4 ] && [ "$1" = "--" ] && [ "$4" = "%s" ]; then n=$(cat "%s" 2>/dev/null); echo "$(( ${n:-0} + 1 ))" >"%s"; if [ "${n:-0}" -ge 1 ]; then exec "%s" "$1" "$2" "$3"; fi; fi\nexec "%s" "$@"\n' \
  "$LIVE_REAL" "$RT_COUNT" "$RT_COUNT" "$RT_REAL" "$RT_REAL" >"$RT_SHIM/realpath"
chmod +x "$RT_SHIM/realpath"
check_file 2 "control: Edit of a non-ignored file in the live root blocks (same payload as a3)" \
  Edit "$PLUGIN_SUB/CHANGELOG.md" "$PLUGIN_SUB"
check_file 0 "realpath failure on the toplevel alone: Edit of a non-ignored file in the live root allows" \
  Edit "$PLUGIN_SUB/CHANGELOG.md" "$PLUGIN_SUB" PATH="$RT_SHIM:$PATH"

# b. One jq per call. The shim counts each jq fork, then runs the real jq. It
#    goes on PATH for the hook process only (run_hook's env), so the payloads
#    built by check_bash/check_file use the real jq and are not counted.
JQ_REAL=$(command -v jq)
JQ_SHIM="$TMP/jq-shim"
JQ_COUNT="$TMP/jq-count"
mkdir -p "$JQ_SHIM"
cat >"$JQ_SHIM/jq" <<EOF
#!/bin/bash
echo x >>"$JQ_COUNT"
exec "$JQ_REAL" "\$@"
EOF
chmod +x "$JQ_SHIM/jq"
# assert_jq_forks <expected> <label>: counts the forks since the last reset.
assert_jq_forks() {
  local got
  got=$(wc -l <"$JQ_COUNT" | tr -d ' ')
  count=$((count + 1))
  if [ "$got" = "$1" ]; then
    echo "ok   [jq=$got]: $2"
  else
    echo "FAIL [jq=$got≠$1]: $2"
    fail=1
  fi
  : >"$JQ_COUNT"
}
: >"$JQ_COUNT"
check_bash 2 "one jq: blocking Bash case" "git switch other" "$LIVE" PATH="$JQ_SHIM:$PATH"
assert_jq_forks 1 "one jq: blocking Bash case forks jq once"
check_file 2 "one jq: blocking Edit on a tracked file" Edit "$LIVE/tracked.txt" "$LIVE" PATH="$JQ_SHIM:$PATH"
assert_jq_forks 1 "one jq: blocking Edit case forks jq once"

# c. An object-valued command: the tostring path. Fails open with no stderr.
OBJ_PAYLOAD=$(jq -nc --arg d "$LIVE" '{tool_name:"Bash",tool_input:{command:{a:1}},cwd:$d}')
run_hook 0 "object-valued command fails open" "$OBJ_PAYLOAD"
if [ -n "$LAST_ERR" ]; then
  echo "FAIL [c-stderr]: object-valued command wrote stderr: $LAST_ERR"
  fail=1
fi

# d. run.sh's per-user bytecode cache holds the judge module's .pyc. The env -u
#    list drops the probe's own no-bytecode settings so run.sh sets its prefix.
CACHE_HOME="$TMP/xdg"
D_PAYLOAD=$(jq -nc --arg d "$LIVE" '{tool_name:"Bash",tool_input:{command:"git switch other"},cwd:$d}')
(cd "$LIVE" && printf '%s' "$D_PAYLOAD" | env \
  -u PYTHONDONTWRITEBYTECODE -u PYTHONPYCACHEPREFIX \
  -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u CLAUDE_CODE_ENTRYPOINT \
  -u CLAUDE_PLUGIN_ROOT -u SYG_LIVE_CHECKOUT_AUTO -u SYG_LIVE_CHECKOUTS -u SYG_ALLOW_LIVE_CHECKOUT \
  XDG_CACHE_HOME="$CACHE_HOME" CLAUDE_PLUGIN_ROOT="$PLUGIN_SUB" \
  bash "$SCRIPT_DIR/run.sh" live-checkout-guard >/dev/null 2>"$TMP/d.err")
d_rc=$?
d_pyc=$(find "$CACHE_HOME/seyag/pycache" -name 'live_checkout*.pyc' 2>/dev/null | head -n 1)
count=$((count + 1))
if [ "$d_rc" = 2 ] && [ -n "$d_pyc" ]; then
  echo "ok   [2]: run.sh caches the judge module's bytecode under the seyag pycache prefix"
else
  echo "FAIL [rc=$d_rc, pyc=${d_pyc:-none}]: run.sh caches the judge module's bytecode under the seyag pycache prefix"
  fail=1
fi

# e. A JSON NUL escape splitting the stash word (git sta<NUL>sh): jq drops the NUL,
#    as bash $() did, so the command is still judged as git stash.
# f. A trailing JSON newline in the cwd: stripped, as $() did, so the live root is
#    still judged (the cwd is the live root plus one newline).
BS=$(python3 -c 'import sys; sys.stdout.write(chr(92))')
NUL_PAYLOAD=$(printf '{"tool_name":"Bash","tool_input":{"command":"git sta%su0000sh"},"cwd":"%s"}' "$BS" "$LIVE")
run_hook 2 "a JSON NUL splitting git stash (git sta<NUL>sh) still blocks" "$NUL_PAYLOAD"
NL_PAYLOAD=$(printf '{"tool_name":"Bash","tool_input":{"command":"git checkout -b x"},"cwd":"%s%sn"}' "$LIVE" "$BS")
run_hook 2 "a trailing JSON newline in cwd still judges the live root (blocks)" "$NL_PAYLOAD"

# g. An inherited DECLARED_REPO_IDS (repo-declaration-guard's mode switch for the
#    shared judge) must not turn live-checkout judging off: `git stash` is a
#    live-checkout block that declared mode would not judge at all.
check_bash 2 "an inherited DECLARED_REPO_IDS does not switch off live-root judging (git stash blocks)" "git stash" "$LIVE" DECLARED_REPO_IDS=/nonexistent

# h. The same argv judged at a real position, then a
# cap-depth leftover span repeating it after a cd. The argv-only dedup skipped
# the span occurrence; keyed on the stored (argv, cwd, unknown, env, worktrees)
# key it is judged in the LIVE checkout and blocks. NOREPO is not a repo, so
# the real position passes.
LC_SPAN="git switch -c feat-x; "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(cd '"$LIVE"'; git switch -c feat-x)\\\\\\\"\\\"\""'
LC_PIN="git switch -c feat-x; "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(git switch -c feat-x)\\\\\\\"\\\"\""'
check_bash 2 "issue-69 shape: real-position switch in a non-repo, cap-depth span repeats it in the live checkout" \
  "$LC_SPAN" "$NOREPO"
check_bash 0 "issue-69 dedup pin: same argv in the same dir is still deduped" \
  "$LC_PIN" "$NOREPO"

# TASK-561: a scratch repository the command makes itself is not the live checkout. A
# directory from `mktemp -d` (assigned once, outside every live root) and a path
# that `git init` creates earlier in the same command resolve as new repositories;
# a target that stays unknown keeps falling back to the cwd and blocks.
check_bash 0 "TASK-561: mktemp -d var, init and git -C commit from the live checkout allows" \
  "r=\$(mktemp -d $TMP/gr.XXXX); git init -q \$r; git -C \$r commit -q --allow-empty -m x" "$LIVE"
check_bash 0 "TASK-561: mktemp -d with no template, quoted var in init and -C allows" \
  "r=\$(mktemp -d); git init -q \"\$r\"; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 0 "TASK-561: mktemp -d --tmpdir=<scratch> var in -C allows" \
  "r=\$(mktemp -d --tmpdir=$TMP); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 0 "TASK-561: git init on a literal scratch path then git -C <path> commit allows" \
  "git init -q $TMP/lit && git -C $TMP/lit commit -q --allow-empty -m x" "$LIVE"
check_bash 0 "TASK-561: cd <scratch> && git init r && git -C r commit allows" \
  "cd $NOREPO && git init -q r && git -C r commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a commit with no target in the live checkout still blocks" \
  "git commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: -C through a variable nothing assigned still blocks" \
  "git -C \$UNKNOWN_DIR commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: mktemp -d var reassigned to the live checkout still blocks" \
  "r=\$(mktemp -d); r=$LIVE; git -C \$r commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: mktemp -d var rebound by read still blocks" \
  "r=\$(mktemp -d); read r; git -C \$r commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: mktemp -d template under the cwd (live) still blocks" \
  "r=\$(mktemp -d \$PWD/x.XXXX); git -C \$r commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: mktemp -d relative template (lands in the cwd) still blocks" \
  "r=\$(mktemp -d x.XXXX); git -C \$r commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: mktemp -d -p <live checkout> still blocks" \
  "r=\$(mktemp -d -p $LIVE); git -C \$r commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a var path climbing out of the scratch dir into the live checkout still blocks" \
  "r=\$(mktemp -d); git -C \$r/../../$LIVE commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a bare commit after a scratch commit still blocks in the live checkout" \
  "r=\$(mktemp -d); git -C \$r commit -q --allow-empty -m x; git commit -q --allow-empty -m y" "$LIVE"
check_bash 2 "TASK-561: git init inside the live checkout then -C into it still blocks" \
  "git init -q $LIVE/sub && git -C $LIVE/sub commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: an init'd scratch path does not excuse a different, unknown -C path" \
  "git init -q $TMP/a && git -C $TMP/b commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: cd into a mktemp -d var still falls back to the cwd and blocks" \
  "r=\$(mktemp -d); cd \$r; git commit -q --allow-empty -m x" "$LIVE"
# Review of #1028: the binding is trusted only in a flat command, and only for names the
# command text alone decides.
check_bash 2 "TASK-561: TMPDIR written in the command makes a bare mktemp -d unknown" \
  "TMPDIR=$LIVE; r=\$(mktemp -d); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: an abbreviated long option (--tmp=<live>) is not read as scratch" \
  "r=\$(mktemp -d --tmp=$LIVE); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: an assignment inside a subshell is not trusted outside it" \
  "( r=\$(mktemp -d) ); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: an assignment after && false is not trusted" \
  "false && r=\$(mktemp -d); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: an assignment inside an if is not trusted" \
  "if test -n \"\$X\"; then r=\$(mktemp -d); fi; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a commit through the name before the assignment (deferred span) blocks" \
  "echo \"\$(git -C \"\$r\" commit -q --allow-empty -m x)\"; r=\$(mktemp -d)" "$LIVE"
check_bash 2 "TASK-561: mktemp -p into a directory that does not exist (mktemp fails) is not trusted" \
  "r=\$(mktemp -d -p $TMP/no-such-dir); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: an array-element write to the same name is not trusted" \
  "r[0]=$LIVE; r=\$(mktemp -d); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: wait -p rebinding the name is not trusted" \
  "r=\$(mktemp -d); wait -p r; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: source after the assignment is not trusted" \
  "r=\$(mktemp -d); source f.sh; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: eval after the assignment is not trusted" \
  "r=\$(mktemp -d); eval \"\$X\"; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a .. component after the scratch var is not trusted" \
  "r=\$(mktemp -d); git -C \$r/../x commit -q --allow-empty -m x" "$LIVE"
check_bash 0 "TASK-561: commit message words that look like control flow do not turn the binding off" \
  "r=\$(mktemp -d); git init -q \$r; git -C \$r commit -q --allow-empty -m \"update for read of x\"" "$LIVE"
# Review of #1028, round 2: forms where the assignment runs in a subshell or mktemp fails
# leave the name empty, and git -C "" means the cwd.
check_bash 2 "TASK-561: a lone & after the assignment (background subshell) blocks" \
  "r=\$(mktemp -d) & git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a lone | after the assignment (pipeline stage subshell) blocks" \
  "r=\$(mktemp -d) | cat; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a template with too few X's (mktemp fails) blocks" \
  "r=\$(mktemp -d $TMP/noX); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: -pd (d is the value of -p) blocks" \
  "r=\$(mktemp -pd $TMP); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a directory template under --tmpdir (mktemp fails) blocks" \
  "r=\$(mktemp -d --tmpdir $TMP/x.XXXXXX); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: two templates (mktemp fails) blocks" \
  "r=\$(mktemp -d $TMP/a.XXXXXX $TMP/b.XXXXXX); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: git init --separate-git-dir <live .git> then -C the new path blocks" \
  "git init -q --separate-git-dir $LIVE/.git $TMP/sep && git -C $TMP/sep commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: git init --separate-git-dir=<live .git> then -C the new path blocks" \
  "git init -q --separate-git-dir=$LIVE/.git $TMP/sep2 && git -C $TMP/sep2 commit -q --allow-empty -m x" "$LIVE"
check_bash 0 "TASK-561: a brace-form var in git init and -C allows" \
  "r=\$(mktemp -d $TMP/gr.XXXXXX); git init -q \${r}; git -C \${r} commit -q --allow-empty -m x" "$LIVE"
check_bash 0 "TASK-561: git init <path> && cd <path> && git commit allows" \
  "git init -q $TMP/lit2 && cd $TMP/lit2 && git commit -q --allow-empty -m x" "$LIVE"
check_bash 0 "TASK-561: assignment chained with && to init and commit allows" \
  "r=\$(mktemp -d $TMP/gr.XXXXXX) && git init -q \$r && git -C \$r commit -q --allow-empty -m x" "$LIVE"

# Review of #1028, round 3: an apostrophe must not pair quotes wrongly and hide a word.
check_bash 2 "TASK-561: apostrophe inside a double-quoted string cannot hide unset" \
  "r=\$(mktemp -d); echo \"it's \$HOME\"; unset r; echo 'ok'; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: apostrophe in a comment cannot hide source" \
  "r=\$(mktemp -d)
# don't reuse the old dir
source ./env.sh
echo 'ready'; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a brace-expanded template (two templates) blocks" \
  "r=\$(mktemp -d $TMP/{a,b}.XXXXXX); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a quoted ~ template blocks" \
  "r=\$(mktemp -d \"~/x.XXXXXX\"); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"

# Review of #1028, round 4: a quoted or escaped command word, `;.`, a quoted ~ base, a PATH prefix.
check_bash 2 "TASK-561: a quoted command word unset blocks" \
  "r=\$(mktemp -d); \"unset\" r; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a quoted command word source blocks" \
  "r=\$(mktemp -d); 'source' ./env.sh; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a backslash command word blocks" \
  "r=\$(mktemp -d); \\unset r; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a dot directly after a semicolon blocks" \
  "r=\$(mktemp -d);. ./env.sh; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a quoted ~ -p base blocks" \
  "r=\$(mktemp -d -p \"~/scratch\"); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a PATH prefix before the assignment blocks" \
  "PATH=$TMP; r=\$(mktemp -d); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"

# Review of #1028, round 5: judged on the walk's argv, a quote or escape inside a command word cannot hide it.
check_bash 2 "TASK-561: un''set (quote inside the word) blocks" \
  "r=\$(mktemp -d); un''set r; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: un\\set (escape inside the word) blocks" \
  "r=\$(mktemp -d); un\\set r; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: so\"urce\" blocks" \
  "r=\$(mktemp -d); so\"urce\" ./env.sh; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: ! before a quoted unset blocks" \
  "r=\$(mktemp -d); ! \"unset\" r; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a redirection before a quoted unset blocks" \
  "r=\$(mktemp -d); >/dev/null \"unset\" r; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: a quoted-value prefix before a quoted unset blocks" \
  "r=\$(mktemp -d); X=\"a b\" \"unset\" r; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: an LD_PRELOAD prefix before the assignment blocks" \
  "LD_PRELOAD=x; r=\$(mktemp -d); git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"
check_bash 0 "TASK-561: a commit message with a quote after a separator still allows" \
  "r=\$(mktemp -d $TMP/gr.XXXXXX); git init -q \$r; git -C \$r commit -q --allow-empty -m \"fix; 'quoted' part\"" "$LIVE"

# Review of #1028, round 6: shell-managed names and the safe-command set.
check_bash 2 "TASK-561: PWD as the bound name then cd . blocks" \
  "PWD=\$(mktemp -d); cd .; git -C \"\$PWD\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: OLDPWD as the bound name then cd blocks" \
  "OLDPWD=\$(mktemp -d); cd /tmp; git -C \"\$OLDPWD\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: RANDOM as the bound name blocks" \
  "RANDOM=\$(mktemp -d); git -C \"\$RANDOM\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: an ordinary helper command after the binding drops it" \
  "r=\$(mktemp -d); cat /dev/null; git -C \"\$r\" commit -q --allow-empty -m x" "$LIVE"

# Review of #1028, round 7: more shell-managed names.
check_bash 2 "TASK-561: _ as the bound name (last argument of the previous command) blocks" \
  "_=\$(mktemp -d); echo .; git -C \"\$_\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: FUNCNAME as the bound name blocks" \
  "FUNCNAME=\$(mktemp -d); git -C \"\$FUNCNAME\" commit -q --allow-empty -m x" "$LIVE"
check_bash 2 "TASK-561: DIRSTACK as the bound name blocks" \
  "DIRSTACK=\$(mktemp -d); git -C \"\$DIRSTACK\" commit -q --allow-empty -m x" "$LIVE"

check_bash 2 "TASK-561: an upper-case bound name is refused (allow-list needs a lowercase letter)" \
  "SCRATCH=\$(mktemp -d); git -C \$SCRATCH commit -q --allow-empty -m x" "$LIVE"

# --- 10. TASK-603 family 5: variable-carried words in a judged subcommand ---------
# A judged subcommand's words arrive expanded from the walk state
# (shell_state.expand_judged_word: a resolution replaces the word as ONE word, never
# split). An unresolvable or IFS-bearing `$`-word denies the command: this judge
# passes an emptied positional list (checkout, pull, update-ref, symbolic-ref,
# sparse-checkout, bisect), so a silent drop would fail open. Non-judged verbs such
# as `log` keep their silence. Red-first at c7739191: rows 1, 2, 5, 5b, 6 and 7 exited 0;
# rows 9 and 10 exited 2 (raw-word false positives the rule restores); rows 3 and 4
# blocked at base too (a single non-default positional blocks raw or resolved) and
# pin that the resolution keeps them blocking.
# 1. The card's family-5 row: the same checkout that blocks as a literal passes
#    inside a loop when the word is judged raw. The one-item list binds, the word
#    resolves to `other`, and the literal reading blocks.
check_bash 2 "TASK-603: for b in other; git checkout \$b in the live checkout blocks" \
  'for b in other; do git checkout $b; done' "$LIVE"
# 2. Resolved to the literal reading (`git checkout other`), which blocks.
check_bash 2 "TASK-603: B=other; git checkout \$B blocks (resolved to the literal reading)" \
  'B=other; git checkout $B' "$LIVE"
check_bash 2 "TASK-603 pin: B=other; git switch \$B blocks (raw or resolved)" \
  'B=other; git switch $B' "$LIVE"
check_bash 2 "TASK-603 pin: S=experiment; git pull --ff-only origin \$S blocks (raw or resolved)" \
  'S=experiment; git pull --ff-only origin $S' "$LIVE"
# 5. Deny-on-drop on a two-positional form: the raw `$X` is neither a commit nor a
#    remote branch, so the word drops and the command denies.
check_bash 2 "TASK-603: git checkout \$T603_UNSET other blocks (unset word drops, then denies)" \
  'git checkout $T603_UNSET other' "$LIVE"
# 5b. Sole-positional deny-on-drop: checkout's lone `$` word is not a commit or a
#     known branch, so at base it passes as a path form; a silent drop would keep
#     it passing, so the unresolvable word denies.
check_bash 2 "TASK-603: git checkout \$T603_UNSET blocks (sole positional drops, then denies)" \
  'git checkout $T603_UNSET' "$LIVE"
count=$((count + 1))
if grep -qF "git checkout with an unresolvable word in live checkout ('\$T603_UNSET')" <<<"$LAST_ERR"; then
  echo "ok   [drop-reason]: the deny names the first raw word that did not resolve"
else
  echo "FAIL [drop-reason]: deny reason does not name the raw dropped word: $LAST_ERR"
  fail=1
fi
# 6. An IFS-bearing resolution cannot be one word or several: drop, then deny.
check_bash 2 "TASK-603: B=\"other main\"; git checkout \$B blocks (IFS-bearing resolution drops, then denies)" \
  'B="other main"; git checkout $B' "$LIVE"
# 7. A command substitution resolves to nothing the walk knows: drop, then deny.
check_bash 2 "TASK-603: git checkout \$(git branch --show-current) blocks (command substitution drops, then denies)" \
  'git checkout $(git branch --show-current)' "$LIVE"
check_bash 0 "TASK-603 pin: B=main; git checkout \$B allows (resolved default branch, as the literal)" \
  'B=main; git checkout $B' "$LIVE"
# 9. Loosening class: at base the raw `--source=$S` is neither `main` nor `HEAD`, a
#    false-positive block; the resolution restores `--source=HEAD`, which allows.
check_bash 0 "TASK-603: S=HEAD; git restore --source=\$S allows (resolved value restores --source=HEAD)" \
  'S=HEAD; git restore --source=$S tracked.txt' "$LIVE"
# 10. Loosening class: at base the raw `$F` is not a flag, so a legitimate dry-run
#     clean was a false-positive block; the resolution restores `git clean -n`.
check_bash 0 "TASK-603: F=-n; git clean \$F allows (resolved flag value restores git clean -n)" \
  'F=-n; git clean $F' "$LIVE"
# 11. Anti-over-block pin: an unjudged verb stays silent with a `$` word in its rest.
check_bash 0 "TASK-603 pin: git log \$R with R unset allows (unjudged verb stays silent)" \
  'git log $R' "$LIVE"
# Over-block pins: the deny is blanket, not scoped to the words a
# verdict turns on. Each form below is on the ALLOW list once its word resolves
# (`checkout -- <paths>`, plain `restore`, `apply --check`); with a word the walk
# cannot resolve (multi-item loop variable, unset name, command-substitution
# assignment, a literal `$` left after quote removal) it denies instead. Each
# exited 0 at c7739191 and under a silent drop.
check_bash 2 "TASK-603 over-block: for f in a.txt b.txt; git checkout -- \$f blocks (paths after --)" \
  'for f in a.txt b.txt; do git checkout -- $f; done' "$LIVE"
check_bash 2 "TASK-603 over-block: git restore \$f with f unset blocks (plain restore)" \
  'git restore $f' "$LIVE"
check_bash 2 "TASK-603 over-block: P=\$(git rev-parse HEAD); git apply --check \$P blocks (command-substitution assignment)" \
  'P=$(git rev-parse HEAD); git apply --check $P' "$LIVE"
check_bash 2 "TASK-603 over-block: git checkout -- 'a\$b' blocks (literal dollar after quote removal)" \
  "git checkout -- 'a\$b'" "$LIVE"

# Drift check: JUDGED_SUBCMDS must equal the set judge_subcommand
# dispatches on (the literals it compares `subcmd` to plus the sets it tests
# membership in), so a verb added to the judge without JUDGED_SUBCMDS fails here.
count=$((count + 1))
if python3 -I - "$SCRIPT_DIR/lib/live_checkout.py" <<'PY'
import ast, sys
tree = ast.parse(open(sys.argv[1]).read())
sets = {}
judged = None
for node in tree.body:
    if isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name):
        name = node.targets[0].id
        if name in ("ALWAYS_BLOCK_SUBCMDS", "ABORTABLE_SUBCMDS"):
            sets[name] = set(ast.literal_eval(node.value))
        elif name == "JUDGED_SUBCMDS":
            judged = set(eval(compile(ast.Expression(node.value), "<judged>", "eval"), sets))
fn = next(n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == "judge_subcommand")
dispatch = set()
for c in ast.walk(fn):
    if isinstance(c, ast.Compare) and isinstance(c.left, ast.Name) and c.left.id == "subcmd":
        for op, comp in zip(c.ops, c.comparators):
            if isinstance(op, ast.Eq) and isinstance(comp, ast.Constant):
                dispatch.add(comp.value)
            elif isinstance(op, ast.In) and isinstance(comp, ast.Name):
                dispatch |= sets[comp.id]
if judged == dispatch:
    sys.exit(0)
print("JUDGED_SUBCMDS drift: judged-only=%s dispatch-only=%s" % (sorted(judged - dispatch), sorted(dispatch - judged)), file=sys.stderr)
sys.exit(1)
PY
then
  echo "ok   [drift]: JUDGED_SUBCMDS equals the set judge_subcommand dispatches on"
else
  echo "FAIL [drift]: JUDGED_SUBCMDS differs from judge_subcommand's dispatch set (python3 exit $?)"
  fail=1
fi

# --- 11. Wiring: events.json marks every live-checkout-guard entry fail-closed.
# TASK-663: a crashed or unloadable live-checkout-guard check must block the
# call it judged, which only happens when run.sh names the hook via
# SYG_HOOK_FAIL_CLOSED — set when the entry carries "onFailure": "block".
# The positive control (discard-guard, a known-marked sibling) keeps a broken
# jq program from passing vacuously.
count=$((count + 1))
WIRING=$(jq -nr --slurpfile ej "$SCRIPT_DIR/events.json" '
  [$ej[0].hooks[][] | (.hooks // [])[]?
    | (((.command // "") | tostring
        | capture("hooks/run\\.sh\" *(?<n>[A-Za-z0-9._-]+)") | .n) // "") as $n
    | select($n != "") | $n] as $all
  | ([$all[] | select(. == "live-checkout-guard")]) as $lc
  | ([$all[] | select(. == "discard-guard")]) as $dg
  | if (($lc | length) != 2) then
      "live-checkout-guard entry count is \(($lc | length)), want 2"
    elif ([$ej[0].hooks[][] | (.hooks // [])[]?
            | select((.command // "") | test("hooks/run\\.sh\" live-checkout-guard"))
            | ((.onFailure // "") != "block")] | any) then
      "a live-checkout-guard entry lacks onFailure block"
    elif (($dg | length) == 0) then
      "positive control: no discard-guard entry found"
    elif ([$ej[0].hooks[][] | (.hooks // [])[]?
            | select((.command // "") | test("hooks/run\\.sh\" discard-guard"))
            | ((.onFailure // "") != "block")] | any) then
      "positive control: a discard-guard entry lacks onFailure block"
    else "" end' 2>&1)
if [ -z "$WIRING" ]; then
  echo "ok   [wiring]: events.json marks every live-checkout-guard entry onFailure block (2 entries; control: discard-guard)"
else
  echo "FAIL [wiring]: events.json live-checkout-guard wiring: $WIRING"
  fail=1
fi

echo "---"
echo "$count cases"
[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
