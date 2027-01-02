#!/bin/bash
# Fixture check for push-tree-guard.sh — run after ANY edit to the hook or lib/push_tree.py.
# Builds a hermetic throwaway repo R with linked worktrees A and B, plus an
# unrelated repo O, feeds PreToolUse JSON payloads on stdin, and pins: a block
# (exit 2, PUSH-TREE GUARD on stderr, both paths named), a pass (exit 0, empty
# stderr), and the SYG_DISABLE=push-tree bypass through run.sh.
#
# Usage: hooks/push-tree-guard.probe.sh   (from anywhere)

set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
export SYG_CONFIG=0
unset SYG_DISABLE SYG_ENABLE SYG_PROFILE

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/push-tree-guard.sh"
RUN="$SCRIPT_DIR/run.sh"

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
STATE="$TMP/state"

GIT=(git -c user.name=t -c user.email=t@example.invalid)
REPO="$TMP/repo"
WT_A="$TMP/wt-a"
WT_B="$TMP/wt-b"
WT_C="$TMP/wt-c"
OTHER="$TMP/other"

mkdir -p "$REPO" "$OTHER"
git -C "$REPO" init -q -b main >/dev/null 2>&1 || { git -C "$REPO" init -q; git -C "$REPO" symbolic-ref HEAD refs/heads/main; }
"${GIT[@]}" -C "$REPO" commit -q --allow-empty -m init
"${GIT[@]}" -C "$REPO" worktree add -q -b wt-a "$WT_A" >/dev/null 2>&1
"${GIT[@]}" -C "$REPO" worktree add -q -b wt-b "$WT_B" >/dev/null 2>&1
"${GIT[@]}" -C "$REPO" worktree add -q -b wt-c "$WT_C" >/dev/null 2>&1
"${GIT[@]}" -C "$REPO" worktree add -q -b wt-x "$REPO/.claude/worktrees/x" >/dev/null 2>&1
git -C "$OTHER" init -q -b main >/dev/null 2>&1 || { git -C "$OTHER" init -q; git -C "$OTHER" symbolic-ref HEAD refs/heads/main; }
"${GIT[@]}" -C "$OTHER" commit -q --allow-empty -m init

fail=0
count=0
LAST_ERR=""

# payload <cwd> <command> <session> <agent>: empty session/agent omits the field.
payload() {
  jq -cn --arg c "$2" --arg d "$1" --arg s "$3" --arg a "$4" \
    '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}
     + (if $s == "" then {} else {session_id: $s} end)
     + (if $a == "" then {} else {agent_id: $a} end)'
}

# hook <want-rc> <label> <cwd> <command> <session> [agent] [runner]
# Runner defaults to the hook itself; "run" goes through run.sh with env passed
# as RUN_ENV (for the SYG_DISABLE case). HOOK_STATE overrides the state base.
hook() {
  local want=$1 label=$2 cwd=$3 cmd=$4 sid=$5 ag=${6:-} runner=${7:-hook} rc=0 err got
  if [ "$runner" = run ]; then
    err=$(payload "$cwd" "$cmd" "$sid" "$ag" \
      | env -u SYG_PROFILE -u SYG_ENABLE SYG_DISABLE="${RUN_DISABLE:-}" XDG_STATE_HOME="${HOOK_STATE:-$STATE}" \
        bash "$RUN" push-tree-guard 2>&1 >/dev/null) || rc=$?
  else
    err=$(payload "$cwd" "$cmd" "$sid" "$ag" \
      | XDG_STATE_HOME="${HOOK_STATE:-$STATE}" bash "$HOOK" 2>&1 >/dev/null) || rc=$?
  fi
  LAST_ERR=$err
  count=$((count + 1))
  got=$rc
  if [ "$got" = "$want" ]; then
    if [ "$want" = 2 ] && ! grep -qF 'PUSH-TREE GUARD' <<<"$err"; then
      echo "FAIL [$label]: exit 2 without PUSH-TREE GUARD on stderr: $err"
      fail=1
    elif [ "$want" = 0 ] && [ -n "$err" ]; then
      echo "FAIL [$label]: exit 0 with stderr: $err"
      fail=1
    else
      echo "ok   [$label]: exit $got"
    fi
  else
    echo "FAIL [$label]: exit $got (want $want) stderr: $err"
    fail=1
  fi
}

# expect_paths <label> <path>...: the last block names every path.
expect_paths() {
  local label=$1 p
  shift
  for p in "$@"; do
    if ! grep -qF "$p" <<<"$LAST_ERR"; then
      echo "FAIL [$label]: stderr does not name $p"
      fail=1
      return
    fi
  done
  echo "ok   [$label]: stderr names both trees"
}

# expect_record <label> <session> <want-top>: line 1 of the session state file
# equals <want-top>. Pass lines carry no dynamic content (fixture paths are mktemp).
expect_record() {
  local label=$1 sid=$2 want=$3 got="" f
  f="$STATE/seyag/push-tree-guard/$sid"
  count=$((count + 1))
  if [ -f "$f" ]; then
    IFS= read -r got < "$f" || true
  fi
  if [ "$got" = "$want" ]; then
    echo "ok   [$label]"
  else
    echo "FAIL [$label]: record got '$got' (want '$want')"
    fail=1
  fi
}

# 1. commit in A, push in B blocks once; the identical re-run passes.
hook 0 "1a commit A" "$WT_A" "git commit -m x" c1
hook 2 "1b push B blocks" "$WT_B" "git push" c1
expect_paths "1b paths" "$WT_A" "$WT_B"
hook 0 "1c identical re-run passes" "$WT_B" "git push" c1

# 2. commit A, push A passes.
hook 0 "2a commit A" "$WT_A" "git commit -m x" c2
hook 0 "2b push A" "$WT_A" "git push" c2

# 3. no prior commit, push B passes.
hook 0 "3 push B with no prior commit" "$WT_B" "git push" c3

# 4. gh pr create blocks in B; --head (or --head=, -H) passes.
hook 0 "4a commit A" "$WT_A" "git commit -m x" c4
hook 2 "4a gh pr create --fill in B blocks" "$WT_B" "gh pr create --fill" c4
hook 0 "4b commit A (fresh session)" "$WT_A" "git commit -m x" c5
hook 0 "4b gh pr create --head foo in B passes" "$WT_B" "gh pr create --head foo" c5
hook 0 "4c gh pr create --head=foo in B passes" "$WT_B" "gh pr create --head=foo --fill" c5

# 5. a push naming a branch passes; a push of HEAD blocks.
hook 0 "5a commit A" "$WT_A" "git commit -m x" c6
hook 0 "5a git push origin some-branch in B passes" "$WT_B" "git push origin some-branch" c6
hook 2 "5b git push origin HEAD in B blocks" "$WT_B" "git push origin HEAD" c6

# 6. --dry-run is never judged.
hook 0 "6a commit A" "$WT_A" "git commit -m x" c7
hook 0 "6b git push --dry-run in B passes" "$WT_B" "git push --dry-run" c7

# 7. one command from the main checkout, cd-ing through A and then B.
hook 2 "7 cd A && commit && cd B && push blocks" "$REPO" \
  "cd ../wt-a && git commit -m x && cd ../wt-b && git push" c8

# 8. git -C A commit from cwd B records A; a later push in B blocks.
hook 0 "8a git -C A commit in cwd B" "$WT_B" "git -C $WT_A commit -m x" c9
hook 2 "8b push in B blocks" "$WT_B" "git push" c9

# 9. a push in an unrelated repo never blocks.
hook 0 "9a commit A" "$WT_A" "git commit -m x" c10
hook 0 "9b push in unrelated repo O passes" "$OTHER" "git push" c10

# 10. a different agent's commit does not reach the main session's push.
hook 0 "10a commit A as agent ag1" "$WT_A" "git commit -m x" c11 ag1
hook 0 "10b push B with no agent id passes" "$WT_B" "git push" c11

# 11. commit in the main checkout, push in B blocks.
hook 0 "11a commit in main checkout" "$REPO" "git commit -m x" c12
hook 2 "11b push in B blocks" "$WT_B" "git push" c12

# 12. no session id: no state, nothing blocked.
hook 0 "12a commit A, no session id" "$WT_A" "git commit -m x" ""
hook 0 "12b push B, no session id" "$WT_B" "git push" ""

# 13. one session: the first push blocks, the second passes.
hook 0 "13a git -C A commit (cwd B), commit only" "$WT_B" "git -C $WT_A commit -m x" c13
hook 2 "13b same command, first run blocks" "$WT_B" "git -C $WT_A commit -m x && git push" c13
hook 0 "13c same command, second run passes" "$WT_B" "git -C $WT_A commit -m x && git push" c13

# 14. SYG_DISABLE=push-tree through run.sh passes; with it unset the same push blocks.
hook 0 "14a commit A" "$WT_A" "git commit -m x" c14
RUN_DISABLE=push-tree hook 0 "14b SYG_DISABLE=push-tree via run.sh passes" "$WT_B" "git push" c14 "" run
hook 0 "14c commit A" "$WT_A" "git commit -m x" c15
RUN_DISABLE="" hook 2 "14d no disable via run.sh blocks" "$WT_B" "git push" c15 "" run

# fo. Fail-open: fo1 is a would-be hit whose ack cannot be written (read-only
# state dir); fo2's state path is a file, so nothing records and both calls pass silently.
hook 0 "fo1 commit A" "$WT_A" "git commit -m x" fo1
if [ -f "$STATE/seyag/push-tree-guard/fo1" ]; then
  chmod 555 "$STATE/seyag/push-tree-guard"
  hook 0 "fo1 push B with read-only state dir fails open" "$WT_B" "git push" fo1
  chmod 755 "$STATE/seyag/push-tree-guard"
  hook 2 "fo1 control: the failed write acked nothing, so the push blocks once writable" "$WT_B" "git push" fo1
else
  echo "FAIL [fo1 setup]: no state file for fo1, so the push is not a would-be hit"
  fail=1
fi
mkdir -p "$TMP/state-file-base" && : > "$TMP/state-file-base/seyag"
HOOK_STATE="$TMP/state-file-base" hook 0 "fo2 commit A, state path is a file" "$WT_A" "git commit -m x" fo2
HOOK_STATE="$TMP/state-file-base" hook 0 "fo2 push B, state path is a file passes silently (no record possible)" "$WT_B" "git push" fo2

# pf. Prefilter positive control: gh pr create still reaches the judge after the prefilter narrowed to pr create.
hook 0 "pf1 commit A" "$WT_A" "git commit -m x" pf1
hook 2 "pf1 gh pr create in B still judged" "$WT_B" "gh pr create --title t --body b" pf1

# Extra: refspec and flag shapes.
hook 0 "x1 commit A" "$WT_A" "git commit -m x" c16
hook 2 "x1b git push origin HEAD:main in B blocks" "$WT_B" "git push origin HEAD:main" c16
hook 0 "x2 commit A" "$WT_A" "git commit -m x" c17
hook 2 "x2b git push -u origin in B blocks" "$WT_B" "git push -u origin" c17
hook 0 "x3 commit A" "$WT_A" "git commit -m x" c18
hook 0 "x3b git push --tags in B passes" "$WT_B" "git push --tags" c18
# Literal controls: the var-carried rows below (v3, v4) must not change these.
hook 0 "x4 commit A" "$WT_A" "git commit -m x" c21
hook 2 "x4b git push origin +HEAD in B blocks" "$WT_B" "git push origin +HEAD" c21
hook 0 "x5 commit A" "$WT_A" "git commit -m x" c22
hook 2 "x5b git push origin HEAD:refs/heads/wt in B blocks" "$WT_B" "git push origin HEAD:refs/heads/wt" c22

# v. TASK-603: a refspec or flag word carried by a variable is resolved from the
# walk's state before judging (shell_state.expand_judged_word: one word, never
# split; an assignment or a one-item for-list binds it). A word the walk cannot
# resolve, or whose value holds IFS whitespace, drops out; a push that loses
# its refspec that way is refless, so tree-dependent. Each deny row gets its own
# session: commit A, a branch-naming push passes, the var-carried push blocks,
# and the literal re-run passes on the acknowledged pair. Red-first at base
# (every deny row passed there: the raw `$X` was judged, not HEAD-shaped).
hook 0 "v1a commit A" "$WT_A" "git commit -m x" v1
hook 0 "v1b control: git push origin some-branch in B passes" "$WT_B" "git push origin some-branch" v1
hook 2 "v1c for X in HEAD; do git push origin \$X; done in B blocks" "$WT_B" 'for X in HEAD; do git push origin $X; done' v1
hook 0 "v1d literal git push origin HEAD re-run passes (pair acknowledged)" "$WT_B" "git push origin HEAD" v1
hook 0 "v2a commit A" "$WT_A" "git commit -m x" v2
hook 0 "v2b control: git push origin some-branch in B passes" "$WT_B" "git push origin some-branch" v2
hook 2 "v2c R=HEAD; git push origin \$R in B blocks" "$WT_B" 'R=HEAD; git push origin $R' v2
hook 0 "v2d literal git push origin HEAD re-run passes (pair acknowledged)" "$WT_B" "git push origin HEAD" v2
hook 0 "v3a commit A" "$WT_A" "git commit -m x" v3
hook 0 "v3b control: git push origin some-branch in B passes" "$WT_B" "git push origin some-branch" v3
hook 2 "v3c R=+HEAD; git push origin \$R in B blocks" "$WT_B" 'R=+HEAD; git push origin $R' v3
hook 0 "v4a commit A" "$WT_A" "git commit -m x" v4
hook 0 "v4b control: git push origin some-branch in B passes" "$WT_B" "git push origin some-branch" v4
hook 2 "v4c R=HEAD:refs/heads/wt; git push origin \$R in B blocks" "$WT_B" 'R=HEAD:refs/heads/wt; git push origin $R' v4
# The loop may carry HEAD: one iteration pushes HEAD, so the shape blocks.
hook 0 "v5a commit A" "$WT_A" "git commit -m x" v5
hook 0 "v5b control: git push origin some-branch in B passes" "$WT_B" "git push origin some-branch" v5
hook 2 "v5c for b in main HEAD; do git push origin \$b; done in B blocks" "$WT_B" 'for b in main HEAD; do git push origin $b; done' v5
# Accepted tightening: the walk does not bind multi-item lists, so the word
# drops and the push judges refless/dependent, where the literal multi-ref
# push (v6b) passes.
hook 0 "v6a commit A" "$WT_A" "git commit -m x" v6
hook 0 "v6b control: literal git push origin main feature in B passes" "$WT_B" "git push origin main feature" v6
hook 2 "v6c for b in main feature; do git push origin \$b; done in B blocks" "$WT_B" 'for b in main feature; do git push origin $b; done' v6
# Pins: a resolvable non-HEAD refspec, and a resolved value-opt value, pass.
hook 0 "v7a commit A" "$WT_A" "git commit -m x" v7
hook 0 "v7b R=main; git push origin \$R in B passes" "$WT_B" 'R=main; git push origin $R' v7
hook 0 "v8a commit A" "$WT_A" "git commit -m x" v8
hook 0 "v8b X=run.id; git push -o \$X origin main in B passes" "$WT_B" 'X=run.id; git push -o $X origin main' v8
# An unresolvable value-opt argument drops: -o consumes `origin`, `main` is the
# only positional, the push judges refless (documented mis-parse, toward more
# dependence).
hook 0 "v9a commit A" "$WT_A" "git commit -m x" v9
hook 2 "v9b git push -o \$X origin main (X unset) in B blocks" "$WT_B" 'git push -o $X origin main' v9

# dr. A var-carried --dry-run commit records no commit: bash runs none. Without
# the expansion the dry-run commit in C was recorded, moving the record to C
# and re-creating an unacked (C, B) pair for a push whose pair was acknowledged.
# (In tree A it would only re-record A: the acked pair survives either way.)
hook 0 "dr1 commit A" "$WT_A" "git commit -m x" dr1
hook 2 "dr1 git push origin HEAD in B blocks" "$WT_B" "git push origin HEAD" dr1
hook 0 "dr1 ack re-run passes" "$WT_B" "git push origin HEAD" dr1
hook 0 "dr1 D=--dry-run; git commit \$D in C passes" "$WT_C" 'D=--dry-run; git commit $D' dr1
hook 0 "dr1 git push origin HEAD in B passes: bash ran no commit, the pair is acked" "$WT_B" "git push origin HEAD" dr1

# r1. Two hits in one command (two commit trees, one pushed tree) are both
# acknowledged: the command blocks once and its re-run passes.
R1_CMD="git push; git -C $WT_C commit -m x; git push"
hook 0 "r1a commit A" "$WT_A" "git commit -m x" r1
hook 2 "r1b push B, commit C, push B from cwd B blocks" "$WT_B" "$R1_CMD" r1
hook 0 "r1c identical re-run passes" "$WT_B" "$R1_CMD" r1

# r2. A denied commit in B is not recorded: the next push in C blocks naming A.
hook 0 "r2a commit A" "$WT_A" "git commit -m x" r2
hook 2 "r2b git push; git commit from cwd B blocks" "$WT_B" "git push; git commit -m x" r2
hook 2 "r2c bare push from cwd C blocks" "$WT_C" "git push" r2
expect_paths "r2c names A as last-commit tree" "$WT_A"

# n. A push whose tree is not the payload cwd's is named by the command itself:
# it passes and acknowledges nothing, so a bare push from a drifted shell blocks.
NOREPO="$TMP/norepo"
mkdir -p "$NOREPO" "$WT_B/sub"
named() { # $1 = label, $2 = cwd, $3 = command, $4 = session (fresh: an earlier ack would mask a block)
  hook 0 "$1: commit A" "$WT_A" "git commit -m x" "$4"
  hook 0 "$1 passes" "$2" "$3" "$4"
  hook 2 "$1: a later bare push from cwd B still blocks" "$WT_B" "git push" "$4"
  expect_paths "$1: block paths" "$WT_A" "$WT_B"
}
named "n1 cd B && git push from cwd A" "$WT_A" "cd $WT_B && git push" n1
named "n2 git -C B push from cwd A" "$WT_A" "git -C $WT_B push" n2
named "n3 a variable-held cd to B from cwd A" "$WT_A" "W=$WT_B; cd \"\$W\" && git push" n3
named "n4 relative cd to B && gh pr create from cwd A" "$WT_A" "cd ../wt-b && gh pr create --fill" n4
named "n5 cd B && git push from outside any repo" "$NOREPO" "cd $WT_B && git push" n5
hook 0 "n6 commit A" "$WT_A" "git commit -m x" n6
hook 0 "n6 commit and push in one named tree passes" "$WT_A" "cd $WT_B && git commit -m x && git push" n6

# d. A push whose tree IS the payload cwd's is judged, whatever moves it makes.
hook 0 "d1 commit A" "$WT_A" "git commit -m x" d1
hook 2 "d1 git push from cwd B blocks" "$WT_B" "git push" d1
hook 0 "d2 commit A" "$WT_A" "git commit -m x" d2
hook 2 "d2 gh pr create --fill from cwd B blocks" "$WT_B" "gh pr create --fill" d2
hook 0 "d3 commit A" "$WT_A" "git commit -m x" d3
hook 2 "d3 cd sub && git push from cwd B blocks" "$WT_B" "cd sub && git push" d3
hook 0 "d4 commit A" "$WT_A" "git commit -m x" d4
hook 2 "d4 git -C . push from cwd B blocks" "$WT_B" "git -C . push" d4

# r3. A command ending its commit record in A leaves A as the record.
hook 0 "r3a commits A, B, A in one command passes" "$WT_A" "git -C $WT_A commit -m x; git -C $WT_B commit -m x; git -C $WT_A commit -m x" r3
hook 0 "r3b git push in A passes" "$WT_A" "git push" r3

# r4. An old-format state file (line 2 a bare path) reads as commit A with no acks.
mkdir -p "$STATE/seyag/push-tree-guard"
printf '%s\n%s\n' "$WT_A" "$WT_B" > "$STATE/seyag/push-tree-guard/r4"
hook 2 "r4 old-format state: git push in B blocks" "$WT_B" "git push" r4

# r5. The replay's shape: a conditional cd, a heredoc, then a new-line list that runs in two worlds.
R5_CMD=$(printf '%s\n' "cd \"$REPO\" && git worktree add -q -b wt-x .claude/worktrees/x HEAD && cd .claude/worktrees/x && cat > f <<'EOF'" "body" "EOF" "git add f && git commit -q -m m && gh pr create --draft --title t")
hook 0 "r5 replay shape with a new-line list passes" "$REPO" "$R5_CMD" r5

# Extra: a non-Bash tool, an invalid session id, and a non-commit command pass.
hook 0 "y1 Bash push with no prior commit passes" "$WT_B" "git push" c19 "" hook
bad=$(payload "$WT_A" "git commit -m x" "" "")
count=$((count + 1))
if printf '%s' "$bad" | jq '.tool_name="Read"' | XDG_STATE_HOME="$STATE" bash "$HOOK" >/dev/null 2>&1; then
  echo "ok   [y1b]: non-Bash tool exits 0"
else
  echo "FAIL [y1b]: non-Bash tool did not exit 0"
  fail=1
fi
hook 0 "y2 commit A, session '..' (invalid)" "$WT_A" "git commit -m x" ".."
hook 0 "y2b push B, session '..' (invalid)" "$WT_B" "git push" ".."
hook 0 "y3 push B in a session with no prior commit, on a non-commit command" "$WT_B" "ls" c20
# An odd quote anywhere does not hide the commit or the push from the walk.
hook 0 "oq1 commit A" "$WT_A" "git commit -m x" oq1
hook 2 "oq1b apostrophe in a comment before a push in B blocks" "$WT_B" $'# it\'s\ngit push' oq1
hook 0 "oq2 commit A behind a comment with an apostrophe" "$WT_A" $'# it\'s\ngit commit -m x' oq2
hook 2 "oq2b that commit is recorded, so a push in B blocks" "$WT_B" "git push" oq2

# The same argv judged at a real position, then a
# cap-depth leftover span repeating it after a cd. The argv-only dedup skipped
# the span occurrence, so the session's recorded commit stayed in wt-b; with
# deferral-state replay the span occurrence is judged in wt-a too, and the
# span's commit — chronologically the LAST one — becomes the recorded tree.
# A later push in wt-b is then correctly a cross-tree push.
hook 0 "t591 commit B; cap-depth span repeats the commit in ../wt-a" "$WT_B" \
  "git commit -m x; "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(cd ../wt-a; git commit -m x)\\\\\\\"\\\"\""' t591
hook 2 "t591b issue-69 shape: the recorded tree is the span's, so a push in wt-b blocks (pre-fix it passed)" "$WT_B" "git push" t591
hook 0 "t591 dedup pin: same argv in the same dir is still deduped" "$WT_B" \
  "git commit -m x; "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(git commit -m x)\\\\\\\"\\\"\""' t591pin
hook 0 "t591pinb the pin's commit is the recorded tree, so a push in wt-b passes" "$WT_B" "git push" t591pin

# TASK-593: deferral-state tag on leftover replay. Only replay walks starting
# from the span's deferral states happen; hypothetical worlds are never walked,
# and real replay walks are not argv- or key-deduped.
hook 0 "t593 phantom A-B command" "$WT_B" \
  'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(git commit -m x)\\\\\\\"\\\"\"" ; cd ../wt-a && ls' t593ab
expect_record "t593 phantom A-B record" t593ab "$WT_B"
hook 2 "t593 phantom A-B push A blocks" "$WT_A" "git push" t593ab

hook 0 "t593 phantom B-A command" "$WT_A" \
  'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(true; git commit -m x)\\\\\\\"\\\"\"" ; cd ../wt-b && ls' t593ba
expect_record "t593 phantom B-A record" t593ba "$WT_A"
hook 2 "t593 phantom B-A push B blocks" "$WT_B" "git push" t593ba

hook 0 "t593 different-argv command" "$WT_A" \
  "git commit -m real; "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(true; git commit -m span)\\\\\\\"\\\"\"" ; cd ../wt-b && ls' t593diff
expect_record "t593 different-argv record" t593diff "$WT_A"

hook 0 "t593 member defect command" "$WT_A" \
  "git commit -m x; cd ../wt-b && git commit -m y; cd ../wt-a && "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(git commit -m x)\\\\\\\"\\\"\""' t593mem
expect_record "t593 member defect record" t593mem "$WT_A"
hook 2 "t593 member defect push B blocks" "$WT_B" "git push" t593mem

hook 2 "t593 at-cap push after cross-tree commit blocks" "$WT_B" \
  "cd ../wt-a && git commit -m x && cd ../wt-b && "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(git push)\\\\\\\"\\\"\""' t593r2push

hook 0 "t593 round2 prior commit A" "$WT_A" "git commit -m x" t593r2b
hook 2 "t593 at-cap push after prior cross-tree commit blocks" "$WT_B" \
  'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(git push)\\\\\\\"\\\"\""' t593r2b

hook 0 "t593 at-cap-only commit command" "$WT_A" \
  'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(git commit -m x)\\\\\\\"\\\"\""' t593caponly
expect_record "t593 at-cap-only commit records" t593caponly "$WT_A"

hook 0 "t593 multi-cmd span command" "$WT_A" \
  'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(cd ../wt-b && git commit -m x)\\\\\\\"\\\"\""' t593multi
expect_record "t593 multi-cmd span records span tree" t593multi "$WT_B"

hook 0 "t593 legit single-tree command" "$WT_A" \
  "git commit -m x; "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(git commit -m y)\\\\\\\"\\\"\""' t593legit
expect_record "t593 legit single-tree record" t593legit "$WT_A"
hook 0 "t593 legit single-tree push A passes" "$WT_A" "git push" t593legit

# Check 6: self-relocating runner (env -C) inside a cap-depth span records the
# target tree, not the outer cwd.
hook 0 "t593 check6 env -C in cap span command" "$WT_A" \
  'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(env -C ../wt-b git commit -m x)\\\\\\\"\\\"\""' t593c6
expect_record "t593 check6 env -C in cap span record" t593c6 "$WT_B"
hook 2 "t593 check6 push A blocks" "$WT_A" "git push" t593c6

# Round 1: unplaced heredoc spans after cd or unresolvable cd ($X) must fall
# back to the union of walked piece worlds (with unknown preserved) so neither
# drops the moved/unknown world into a stale concrete-tree record.
hook 0 "t593 heredoc+cd prior commit A" "$WT_A" "git commit -m x" t593hd
hook 0 "t593 heredoc+cd command" "$WT_A" $'cd ../wt-b && cat <<EOF\n$(git commit -m x)\nEOF' t593hd
expect_record "t593 heredoc+cd records unknown-tree" t593hd ""

hook 0 "t593 unknown heredoc prior commit A" "$WT_A" "git commit -m x" t593unk
hook 0 "t593 unknown heredoc command" "$WT_B" $'cd "$X" && cat <<EOF\n$(git commit -m x)\nEOF' t593unk
expect_record "t593 unknown heredoc records unknown-tree" t593unk ""

# Round 2: heredoc spans bypass containment tiers (only full world union is
# sound), and multi-anchor multi-command spans fold disagreeing slices.
hook 0 "t593r2 heredoc piece-match command" "$WT_A" $'git commit -m x; cd ../wt-b && cat <<EOF\n$(git commit -m x)\nEOF' t593r2pm
expect_record "t593r2 heredoc piece-match" t593r2pm ""

hook 0 "t593r2 heredoc multi-anchor multi-cmd command" "$WT_B" $'cd ../wt-a && cat <<EOF\n$(true; git commit -m x)\nEOF' t593r2ma
expect_record "t593r2 heredoc multi-anchor multi-cmd" t593r2ma ""

hook 0 "t593r2 heredoc aligned anchors stay concrete command" "$WT_A" $'cd ../wt-c && cat <<EOF\n$(cd ../wt-b && git commit -m x)\nEOF' t593r2al
expect_record "t593r2 heredoc aligned anchors stay concrete" t593r2al "$WT_B"

hook 0 "t593r3 heredoc literal capture command" "$WT_A" $'echo \'$(git commit -m x)\'; cd ../wt-b && cat <<EOF\n$(git commit -m x)\nEOF' t593r3lit
expect_record "t593r3 heredoc literal capture" t593r3lit ""

hook 0 "t593r4 two-span heredoc order command" "$WT_A" $'cat <<EOF\n$(git commit -m a)\n$(cd ../wt-b && git commit -m b)\nEOF' t593r4order
expect_record "t593r4 two-span heredoc order" t593r4order "$WT_B"

hook 0 "t593r4 argv-heredoc same text defers command" "$WT_A" $'cd ../wt-b && echo "$(git commit -m x)"; cat <<EOF\n$(git commit -m x)\nEOF' t593r4same
expect_record "t593r4 argv-heredoc same text defers" t593r4same ""

# TASK-630: --git-dir / --work-tree bypasses must not record/judge the wrong tree.
hook 0 "t630a commit A" "$WT_A" "git commit -m x" t630a
hook 0 "t630a commit with --git-dir/--work-tree to B" "$WT_A" "git --git-dir=$WT_B/.git --work-tree=$WT_B commit -m x" t630a
hook 0 "t630a push B passes after unknown-tree commit" "$WT_B" "git push" t630a

hook 0 "t630b commit A" "$WT_A" "git commit -m x" t630b
hook 0 "t630b push with --git-dir to A from B passes" "$WT_B" "git --git-dir=$WT_A/.git push" t630b

hook 0 "t630c control commit A" "$WT_A" "git commit -m x" t630c
hook 2 "t630c control plain push B still blocks" "$WT_B" "git push" t630c

# TASK-679: prefix-only REPO_ENV scan, env - / env -S unwrapping, and exported
# GIT_COMMON_DIR propagation into deferred heredoc spans.
hook 0 "t679a commit -m GIT_DIR=foo" "$WT_A" "git commit -m 'GIT_DIR=foo'" t679a
expect_record "t679a commit -m GIT_DIR=foo records A" t679a "$WT_A"
hook 2 "t679a push B blocks" "$WT_B" "git push" t679a

hook 0 "t679b commit -m GIT_COMMON_DIR=foo" "$WT_A" "git commit -m 'GIT_COMMON_DIR=foo'" t679b
expect_record "t679b commit -m GIT_COMMON_DIR=foo records A" t679b "$WT_A"
hook 2 "t679b push B blocks" "$WT_B" "git push" t679b

hook 0 "t679c commit A" "$WT_A" "git commit -m x" t679c
hook 2 "t679c push -o GIT_DIR=foo in B blocks" "$WT_B" "git push -o GIT_DIR=foo" t679c

hook 0 "t679d commit A" "$WT_A" "git commit -m x" t679d
hook 0 "t679d env - GIT_DIR commit" "$WT_A" "env - GIT_DIR=$WT_B/.git git commit -m x" t679d
expect_record "t679d env - GIT_DIR commit records unknown" t679d ""
hook 0 "t679d push B passes after env - GIT_DIR commit" "$WT_B" "git push" t679d

hook 0 "t679e commit A" "$WT_A" "git commit -m x" t679e
hook 0 "t679e prefix GIT_DIR commit" "$WT_A" "GIT_DIR=$WT_B/.git git commit -m x" t679e
expect_record "t679e prefix GIT_DIR commit records unknown" t679e ""
hook 0 "t679e push B passes after prefix GIT_DIR commit" "$WT_B" "git push" t679e
hook 0 "t679e2 commit A" "$WT_A" "git commit -m x" t679e2
hook 0 "t679e2 prefix GIT_DIR push in B passes" "$WT_B" "GIT_DIR=$WT_A/.git git push" t679e2

hook 0 "t679f commit A" "$WT_A" "git commit -m x" t679f
hook 0 "t679f exported GIT_DIR commit" "$WT_A" "export GIT_DIR=$WT_B/.git; git commit -m x" t679f
expect_record "t679f exported GIT_DIR commit records unknown" t679f ""
hook 0 "t679f push B passes after exported GIT_DIR commit" "$WT_B" "git push" t679f
hook 0 "t679f2 commit A" "$WT_A" "git commit -m x" t679f2
hook 0 "t679f2 exported GIT_DIR push in B passes" "$WT_B" "export GIT_DIR=$WT_A/.git; git push" t679f2

hook 0 "t679g commit A" "$WT_A" "git commit -m x" t679g
hook 0 "t679g prefix GIT_COMMON_DIR commit" "$WT_A" "GIT_COMMON_DIR=$WT_B/.git git commit -m x" t679g
expect_record "t679g prefix GIT_COMMON_DIR commit records unknown" t679g ""
hook 0 "t679g push B passes after prefix GIT_COMMON_DIR commit" "$WT_B" "git push" t679g
hook 0 "t679g2 commit A" "$WT_A" "git commit -m x" t679g2
hook 0 "t679g2 prefix GIT_COMMON_DIR push in B passes" "$WT_B" "GIT_COMMON_DIR=$WT_A/.git git push" t679g2

hook 0 "t679h commit A" "$WT_A" "git commit -m x" t679h
hook 0 "t679h exported GIT_COMMON_DIR commit" "$WT_A" "export GIT_COMMON_DIR=$WT_B/.git; git commit -m x" t679h
expect_record "t679h exported GIT_COMMON_DIR commit records unknown" t679h ""
hook 0 "t679h push B passes after exported GIT_COMMON_DIR commit" "$WT_B" "git push" t679h
hook 0 "t679h2 commit A" "$WT_A" "git commit -m x" t679h2
hook 0 "t679h2 exported GIT_COMMON_DIR push in B passes" "$WT_B" "export GIT_COMMON_DIR=$WT_A/.git; git push" t679h2
hook 0 "t679h3 commit A" "$WT_A" "git commit -m x" t679h3
hook 0 "t679h3 deferred heredoc export GIT_COMMON_DIR" "$WT_A" $'export GIT_COMMON_DIR='"$WT_B"$'/.git; cat <<EOF\n$(git commit -m x)\nEOF' t679h3
expect_record "t679h deferred heredoc export GIT_COMMON_DIR records unknown" t679h3 ""

hook 0 "t679i commit A" "$WT_A" "git commit -m x" t679i
hook 0 "t679i env -S GIT_DIR commit" "$WT_A" "env -S \"FOO=1 GIT_DIR=$WT_B/.git git commit -m x\"" t679i
expect_record "t679i env -S GIT_DIR commit records unknown" t679i ""
hook 0 "t679i1b commit A" "$WT_A" "git commit -m x" t679i1b
hook 0 "t679i1b env -S leading GIT_DIR commit" "$WT_A" "env -S \"GIT_DIR=$WT_B/.git git commit -m x\"" t679i1b
expect_record "t679i1b env -S leading GIT_DIR commit records unknown" t679i1b ""
hook 0 "t679i2 env -S commit -m GIT_DIR=foo" "$WT_A" 'env -S "git commit -m" GIT_DIR=foo' t679i2
expect_record "t679i env -S commit -m GIT_DIR=foo records A" t679i2 "$WT_A"
hook 2 "t679i env -S push B blocks" "$WT_B" "git push" t679i2
hook 0 "t679i3 env -S single-word commit -m GIT_DIR=foo" "$WT_A" 'env -S "git commit -m GIT_DIR=foo"' t679i3
expect_record "t679i3 env -S single-word commit -m GIT_DIR=foo records A" t679i3 "$WT_A"
hook 2 "t679i3 env -S single-word push B blocks" "$WT_B" "git push" t679i3

echo "---"
echo "$count cases"
[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
