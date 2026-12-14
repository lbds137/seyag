#!/bin/bash
# Fixture check for plugins/seyag/bin/pr-closeout against a throwaway repo and
# a fake `gh`. Never touches GitHub or any real branch/worktree: the fixture
# repo, its bare origin, its two worktrees and the gh shim all live under this
# probe's own mktemp dir; every pr-closeout run has the fixture repo as cwd.
# The shim returns POST-filter shapes (as if `gh` had applied --json/-q itself)
# and logs issue calls, so write-shaped calls are asserted off the log.
#
# Usage: tests/pr-closeout.probe.sh   (from anywhere)

set -uo pipefail
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BIN="$SCRIPT_DIR/../plugins/seyag/bin/pr-closeout"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/xdg" "$WORK/home"
export XDG_CONFIG_HOME="$WORK/xdg" HOME="$WORK/home"
unset SYG_CONFIG SYG_BACKLOG_DONE_OPEN_STATUSES SYG_BACKLOG_PRIORITY_STATUSES SYG_BACKLOG_DEFERRED_STATUSES
FAKE_BIN="$WORK/fakebin"
mkdir -p "$FAKE_BIN"

cat > "$FAKE_BIN/gh" <<'SHIM'
#!/bin/bash
set -uo pipefail
CMD=${1:-}; shift || true
case $CMD in
  pr)
    cat "${FAKE_PR_JSON:?FAKE_PR_JSON unset}"
    exit 0
    ;;
  issue)
    SUB=${1:-}; URL=${2:-}
    [ -n "${FAKE_GH_LOG:-}" ] && echo "$SUB $URL $*" >> "$FAKE_GH_LOG"
    if [ "$SUB" = view ]; then
      st=$(awk -F'\t' -v u="$URL" '$1==u{print $2; exit}' "${FAKE_ISSUE_STATES:?unset}")
      if [ -z "$st" ]; then echo "gh: Not found ($URL)" >&2; exit 1; fi
      [ -n "${FAKE_ISSUE_WARN:-}" ] && echo "gh: note: API deprecation for $URL" >&2
      echo "$st"
    fi
    exit 0
    ;;
esac
echo "gh shim: unexpected call: $CMD" >&2
exit 64
SHIM
chmod +x "$FAKE_BIN/gh"

# --- fixture repo: main, feat-x (squash-merged), wip-z (unmerged), and two
# agent worktrees: worktree-agent-wt-a clean at origin/main (SAFE), worktree-agent-wt-b
# with an untracked file (HOLD). A bare repo stands in for origin.
FIX="$WORK/fixture"
git init -q -b main "$FIX"
git -C "$FIX" config user.email t@t
git -C "$FIX" config user.name t
echo base > "$FIX/f.txt" && git -C "$FIX" add f.txt
git -C "$FIX" commit -qm base
git -C "$FIX" checkout -qb feat-x
echo feat > "$FIX/f.txt" && git -C "$FIX" commit -qam "feat-x change"
git -C "$FIX" checkout -q main
git -C "$FIX" merge --squash -q feat-x >/dev/null 2>&1
git -C "$FIX" commit -qm "feat-x change"
git -C "$FIX" checkout -qb wip-z
echo wip > "$FIX/g.txt" && git -C "$FIX" add g.txt
git -C "$FIX" commit -qm "wip work"
git -C "$FIX" checkout -q main
git -C "$FIX" worktree add -q "$FIX/.claude/worktrees/wt-a" -b worktree-agent-wt-a
git -C "$FIX" worktree add -q "$FIX/.claude/worktrees/wt-b" -b worktree-agent-wt-b
echo loose > "$FIX/.claude/worktrees/wt-b/d.txt"
git init -q --bare "$WORK/origin.git"
git -C "$FIX" remote add origin "$WORK/origin.git"
git -C "$FIX" push -q origin main
git -C "$FIX" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
PR_SHA=$(git -C "$FIX" rev-parse origin/main)
WTA="$FIX/.claude/worktrees/wt-a"
WTB="$FIX/.claude/worktrees/wt-b"
U1="https://github.example/acme/widget/issues/11"
U2="https://github.example/acme/widget/issues/12"
U3="https://github.example/acme/widget/issues/13"
export FAKE_GH_LOG="$WORK/gh.log"
export FAKE_ISSUE_STATES="$WORK/issues.tsv"
export FAKE_PR_JSON="$WORK/pr.json"
export CLAUDE_PROJECT_DIR="$FIX"

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }
set_pr() { # state headbranch [url]... — POST-filter shape
  local state=$1 branch=$2; shift 2
  local items="" u
  for u in "$@"; do items+="${items:+,}{\"url\":\"$u\"}"; done
  printf '{"state":"%s","mergeCommit":{"oid":"%s"},"closingIssuesReferences":[%s],"headRefName":"%s"}\n' \
    "$state" "$PR_SHA" "$items" "$branch" > "$FAKE_PR_JSON"
}
set_issue() { printf '%s\t%s\n' "$1" "$2" >> "$FAKE_ISSUE_STATES"; }
reset() { : > "$FAKE_ISSUE_STATES"; : > "$FAKE_GH_LOG"; }
run() { (cd "$FIX" && env PATH="$FAKE_BIN:$PATH" bash "$BIN" "$@"); }

# 1. not-MERGED: exit 1, nothing done (shim log empty of any issue call).
reset
set_pr OPEN feat-x
out=$(run 7 2>&1); rc=$?
[ $rc = 1 ] && ok "OPEN PR: exit 1" || bad "OPEN PR exit $rc (out: $out)"
grep -qF "pr-closeout: PR 7 is OPEN, not MERGED — nothing done" <<<"$out" \
  && ok "OPEN PR: nothing-done line" || bad "OPEN PR line (out: $out)"
[ -s "$FAKE_GH_LOG" ] && bad "OPEN PR: shim log has calls: $(cat "$FAKE_GH_LOG")" \
  || ok "OPEN PR: shim log has no calls"

# 2. ELIGIBLE, dry run: verdict + plan line, branch kept, exit 0.
reset
set_pr MERGED feat-x
out=$(run 7 2>&1); rc=$?
[ $rc = 0 ] && ok "ELIGIBLE dry: exit 0" || bad "ELIGIBLE dry exit $rc (out: $out)"
grep -qF "ELIGIBLE feat-x (tree identical to $PR_SHA)" <<<"$out" \
  && ok "ELIGIBLE dry: verdict line verbatim" || bad "ELIGIBLE verdict (out: $out)"
grep -qF "plan: branch-sweep --only feat-x --apply" <<<"$out" \
  && ok "ELIGIBLE dry: plan line" || bad "ELIGIBLE plan (out: $out)"
git -C "$FIX" rev-parse --verify -q refs/heads/feat-x >/dev/null \
  && ok "ELIGIBLE dry: feat-x kept" || bad "ELIGIBLE dry deleted feat-x"
! grep -q '^deleted ' <<<"$out" && ok "ELIGIBLE dry: nothing deleted" || bad "ELIGIBLE dry deleted"

# 3. ELIGIBLE, --apply: branch deleted, exit 0.
out=$(run 7 --apply 2>&1); rc=$?
[ $rc = 0 ] && ok "ELIGIBLE apply: exit 0" || bad "ELIGIBLE apply exit $rc (out: $out)"
grep -qF "done: branch-sweep --only feat-x --apply" <<<"$out" \
  && ok "ELIGIBLE apply: done line" || bad "ELIGIBLE done (out: $out)"
grep -qF "deleted feat-x (matching SHA $PR_SHA)" <<<"$out" \
  && ok "ELIGIBLE apply: deletion line passes through" || bad "ELIGIBLE deletion (out: $out)"
git -C "$FIX" rev-parse --verify -q refs/heads/feat-x >/dev/null \
  && bad "ELIGIBLE apply: feat-x still exists" || ok "ELIGIBLE apply: feat-x deleted"
grep -qF "pr-closeout: PR 7 closed out" <<<"$out" \
  && ok "ELIGIBLE apply: closed-out line" || bad "ELIGIBLE closed-out (out: $out)"

# 4. SKIP (checked out in a worktree) → SAFE: dry plan line.
reset
set_pr MERGED worktree-agent-wt-a
out=$(run 8 2>&1); rc=$?
[ $rc = 0 ] && ok "SAFE dry: exit 0" || bad "SAFE dry exit $rc (out: $out)"
grep -qF "SKIP worktree-agent-wt-a (checked out in a worktree)" <<<"$out" \
  && ok "SAFE dry: SKIP verdict verbatim" || bad "SAFE SKIP verdict (out: $out)"
grep -qF "plan: safe-worktree-clean --only $WTA --apply" <<<"$out" \
  && ok "SAFE dry: plan line" || bad "SAFE plan (out: $out)"
wtl=$(git -C "$FIX" worktree list --porcelain)
grep -qF "$WTA" <<<"$wtl" \
  && ok "SAFE dry: worktree kept" || bad "SAFE dry removed worktree"

# 5. SAFE, --apply: worktree removed (gone from git worktree list), exit 0.
out=$(run 8 --apply 2>&1); rc=$?
[ $rc = 0 ] && ok "SAFE apply: exit 0" || bad "SAFE apply exit $rc (out: $out)"
grep -qF "done: safe-worktree-clean --only $WTA --apply" <<<"$out" \
  && ok "SAFE apply: done line" || bad "SAFE done (out: $out)"
wtl=$(git -C "$FIX" worktree list --porcelain)
grep -qF "$WTA" <<<"$wtl" \
  && bad "SAFE apply: worktree still listed" || ok "SAFE apply: worktree removed"
git -C "$FIX" rev-parse --verify -q refs/heads/worktree-agent-wt-a >/dev/null \
  && bad "SAFE apply: branch still exists" || ok "SAFE apply: branch removed too"

# 6. HOLD: dirty tree held, HOLD lines + hold plan id reported, exit 1.
reset
set_pr MERGED worktree-agent-wt-b
out=$(run 8 2>&1); rc=$?
[ $rc = 1 ] && ok "HOLD: exit 1" || bad "HOLD exit $rc (out: $out)"
grep -q 'HOLD:' <<<"$out" && ok "HOLD: HOLD lines reported" || bad "HOLD lines (out: $out)"
grep -q '^hold plan: ' <<<"$out" && ok "HOLD: hold plan id reported" || bad "hold plan (out: $out)"
grep -q "^apply on the owner's yes for plan " <<<"$out" && ok "HOLD: ready-to-run apply line passed through (TASK-94)" || bad "apply line pass-through (out: $out)"
wtl=$(git -C "$FIX" worktree list --porcelain)
grep -qF "$WTB" <<<"$wtl" \
  && ok "HOLD: tree left in place" || bad "HOLD: tree removed"

# 7. DIFFERS: verdict verbatim, branch left, exit 1.
reset
set_pr MERGED wip-z
out=$(run 7 2>&1); rc=$?
[ $rc = 1 ] && ok "DIFFERS: exit 1" || bad "DIFFERS exit $rc (out: $out)"
grep -q '^DIFFERS wip-z$' <<<"$out" \
  && ok "DIFFERS: verdict line verbatim" || bad "DIFFERS verdict (out: $out)"
git -C "$FIX" rev-parse --verify -q refs/heads/wip-z >/dev/null \
  && ok "DIFFERS: wip-z kept" || bad "DIFFERS deleted wip-z"

# 8. Issues OPEN + CLOSED, ABSENT branch: dry plans only the OPEN issue with
# the exact Fixed-by text; --apply runs it (asserted on the shim log); exit 0.
reset
set_issue "$U1" OPEN
set_issue "$U2" CLOSED
set_pr MERGED gone-branch "$U1" "$U2"
out=$(run 9 2>&1); rc=$?
[ $rc = 0 ] && ok "issues dry: exit 0" || bad "issues dry exit $rc (out: $out)"
[ "$(grep -c '^plan: ' <<<"$out")" = 1 ] \
  && ok "issues dry: exactly one plan line" || bad "issues dry plans (out: $out)"
grep -qF "plan: gh issue close $U1 --comment \"Fixed by $PR_SHA (#9).\"" <<<"$out" \
  && ok "issues dry: exact Fixed-by plan text" || bad "issues dry plan (out: $out)"
grep -qF "issue $U2: already closed" <<<"$out" \
  && ok "issues dry: CLOSED reported" || bad "issues dry CLOSED (out: $out)"
grep -qF "ABSENT gone-branch (no such local branch)" <<<"$out" \
  && ok "ABSENT: verdict line verbatim, no leftover" || bad "ABSENT verdict (out: $out)"
grep -qF "pr-closeout: PR 9 closed out" <<<"$out" \
  && ok "issues+ABSENT dry: closed-out line" || bad "issues dry closed-out (out: $out)"
out=$(run 9 --apply 2>&1); rc=$?
[ $rc = 0 ] && ok "issues apply: exit 0" || bad "issues apply exit $rc (out: $out)"
grep -qF "close $U1 --comment Fixed by $PR_SHA (#9)." <<<"$(cat "$FAKE_GH_LOG")" \
  && ok "issues apply: shim ran the close with the Fixed-by text" \
  || bad "issues apply shim log: $(cat "$FAKE_GH_LOG")"
grep -qF "issue $U1: closed" <<<"$out" && ok "issues apply: closed line" || bad "issues apply closed (out: $out)"
! grep -qF "close $U2" <<<"$(cat "$FAKE_GH_LOG")" \
  && ok "issues apply: CLOSED issue not re-closed" || bad "issues apply re-closed U2"
grep -qF "done: gh issue close $U1 --comment \"Fixed by $PR_SHA (#9).\"" <<<"$out" \
  && ok "issues apply: done-line shape" || bad "issues apply done line (out: $out)"

# 9. Issue view failure: reported FAILED, never treated as closed, exit 1.

# 9. Issue view failure: reported FAILED, never treated as closed, exit 1.
reset
set_issue "$U1" OPEN
set_pr MERGED gone-branch "$U1" "$U3"
out=$(run 9 2>"$WORK/err"); rc=$?
[ $rc = 1 ] && ok "view failure: exit 1" || bad "view failure exit $rc (out: $out)"
grep -qF "issue $U3: FAILED:" <<<"$out" \
  && ok "view failure: FAILED line" || bad "view failure line (out: $out)"
grep -qF "pr-closeout: cannot read issue $U3:" <"$WORK/err" \
  && ok "view failure: cannot-read line on stderr" || bad "view failure stderr: $(cat "$WORK/err")"

# 10. A warning on stderr of a SUCCESSFUL view must not corrupt the state
# read: OPEN stays a plan (the merged-capture version once read it as
# "already closed" and planned nothing).
FAKE_ISSUE_WARN=1
export FAKE_ISSUE_WARN
reset
set_issue "$U1" OPEN
set_pr MERGED gone-branch "$U1"
out=$(run 9 2>&1); rc=$?
unset FAKE_ISSUE_WARN
[ $rc = 0 ] && ok "stderr warning: exit 0" || bad "stderr warning exit $rc (out: $out)"
grep -qF "plan: gh issue close $U1" <<<"$out" \
  && ok "stderr warning: OPEN still planned" || bad "stderr warning planned (out: $out)"
! grep -qF "already closed" <<<"$out" \
  && ok "stderr warning: not misread as closed" || bad "stderr warning misread: $out"

# --- backlog fixture repo for cases 11-14 -----------------------------------
FIX_BL="$WORK/fixture-bl"
git init -q -b main "$FIX_BL"
git -C "$FIX_BL" config user.email t@t
git -C "$FIX_BL" config user.name t
mkdir -p "$FIX_BL/backlog/tasks"
cat >"$FIX_BL/backlog/config.yml" <<'CFG'
project: fixture-app
task_prefix: "task"
default_status: "To Do"
statuses:
  - To Do
  - In Progress
  - Done
CFG
cat >"$FIX_BL/backlog/tasks/task-1 - done-open.md" <<'TASK'
---
id: TASK-1
title: Done but still In Progress
status: In Progress
priority: medium
---

<!-- AC:BEGIN -->
- [x] Criterion A
- [x] Criterion B
<!-- AC:END -->
TASK
cat >"$FIX_BL/backlog/tasks/task-2 - commit-ref.md" <<'TASK'
---
id: TASK-2
title: Named in commit message
status: In Progress
priority: medium
---

<!-- AC:BEGIN -->
- [x] Criterion A
<!-- AC:END -->
TASK
cat >"$FIX_BL/backlog/tasks/task-3 - open-ac.md" <<'TASK'
---
id: TASK-3
title: Still has open AC
status: In Progress
priority: medium
---

<!-- AC:BEGIN -->
- [x] Done AC
- [ ] Open AC
<!-- AC:END -->
TASK
cat >"$FIX_BL/backlog/tasks/task-4 - no-ac.md" <<'TASK'
---
id: TASK-4
title: No ACs
status: In Progress
priority: medium
---

No acceptance criteria here.
TASK
cat >"$FIX_BL/backlog/tasks/task-5 - already-done.md" <<'TASK'
---
id: TASK-5
title: Already Done
status: Done
---

<!-- AC:BEGIN -->
- [x] Done AC
<!-- AC:END -->
TASK
git -C "$FIX_BL" add -A
git -C "$FIX_BL" commit -qm "seed backlog store"
git -C "$FIX_BL" checkout -qb feat-bl
echo change > "$FIX_BL/work.txt"
git -C "$FIX_BL" add work.txt
git -C "$FIX_BL" commit -qm "feat-bl change"
git -C "$FIX_BL" checkout -q main
git -C "$FIX_BL" merge --squash -q feat-bl >/dev/null 2>&1
git -C "$FIX_BL" commit -qm "feat-bl change"
git clone --bare -q "$FIX_BL" "$WORK/origin-bl.git"
git -C "$FIX_BL" remote add origin "$WORK/origin-bl.git"
git -C "$FIX_BL" update-ref refs/remotes/origin/main main
git -C "$FIX_BL" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
PR_SHA_BL=$(git -C "$FIX_BL" rev-parse origin/main)

set_pr_bl() { # state headbranch title body commit_headline
  local state=$1 branch=$2 title=$3 body=$4 headline=$5
  jq -nc \
    --arg state "$state" \
    --arg oid "$PR_SHA_BL" \
    --arg branch "$branch" \
    --arg title "$title" \
    --arg body "$body" \
    --arg headline "$headline" \
    '{state:$state, mergeCommit:{oid:$oid}, closingIssuesReferences:[], headRefName:$branch, title:$title, body:$body, commits:[{messageHeadline:$headline, messageBody:""}]}' \
    > "$FAKE_PR_JSON"
}
run_bl() { (cd "$FIX_BL" && env PATH="$FAKE_BIN:$PATH" CLAUDE_PROJECT_DIR="$FIX_BL" bash "$BIN" "$@"); }

# 11. Merged PR whose body names TASK-1 (In Progress, all ACs checked) with an eligible branch:
#     dry run prints exact offer line, omits closed-out line, exits 1;
#     --apply deletes eligible branch, keeps offer line, exits 1, leaves task file untouched.
reset
set_pr_bl MERGED feat-bl "PR 11" "Implements TASK-1" "misc commit"
OFFER1="offer: TASK-1 (backlog/tasks/task-1 - done-open.md): every acceptance criterion is checked but status is In Progress — set it Done (backlog task edit TASK-1 -s Done)"
out=$(run_bl 11 2>&1); rc=$?
[ "$rc" = 1 ] && grep -qxF "$OFFER1" <<<"$out" && ! grep -qF "pr-closeout: PR 11 closed out" <<<"$out" \
  && ok "backlog offer body dry: exit 1 with offer line and no closed-out line" \
  || bad "backlog offer body dry (rc=$rc out=$out)"

out=$(run_bl 11 --apply 2>&1); rc=$?
[ "$rc" = 1 ] \
  && ! git -C "$FIX_BL" rev-parse --verify -q refs/heads/feat-bl >/dev/null \
  && grep -qxF "$OFFER1" <<<"$out" \
  && grep -qxF "status: In Progress" "$FIX_BL/backlog/tasks/task-1 - done-open.md" \
  && ok "backlog offer body apply: deletes eligible branch, keeps offer, exits 1" \
  || bad "backlog offer body apply (rc=$rc out=$out)"

# 12. Merged PR whose commit messageHeadline (not body) names TASK-2 -> offer line, exit 1.
reset
set_pr_bl MERGED gone-branch "PR 12" "No task id in body" "finish TASK-2 work"
OFFER2="offer: TASK-2 (backlog/tasks/task-2 - commit-ref.md): every acceptance criterion is checked but status is In Progress — set it Done (backlog task edit TASK-2 -s Done)"
out=$(run_bl 12 2>&1); rc=$?
[ "$rc" = 1 ] && grep -qxF "$OFFER2" <<<"$out" \
  && ok "backlog offer commit: commit message naming done-but-open task emits offer and exits 1" \
  || bad "backlog offer commit (rc=$rc out=$out)"

# 13. Merged PR naming TASK-3 (open AC), TASK-4 (no ACs), TASK-5 (Done) -> no offer, closed out, exit 0.
reset
set_pr_bl MERGED gone-branch "PR 13" "Touches TASK-3, TASK-4, and TASK-5" "misc commit"
out=$(run_bl 13 2>&1); rc=$?
[ "$rc" = 0 ] && ! grep -q '^offer: ' <<<"$out" && grep -qF "pr-closeout: PR 13 closed out" <<<"$out" \
  && ok "backlog offer non-matching: open AC, no AC, and Done tasks emit no offer and exit 0" \
  || bad "backlog offer non-matching (rc=$rc out=$out)"

# 14. SYG_BACKLOG_DONE_OPEN_STATUSES=off suppresses the offer for TASK-1 -> closed out, exit 0.
reset
set_pr_bl MERGED gone-branch "PR 14" "Implements TASK-1" "misc commit"
out=$(SYG_BACKLOG_DONE_OPEN_STATUSES=off run_bl 14 2>&1); rc=$?
[ "$rc" = 0 ] && ! grep -q '^offer: ' <<<"$out" && grep -qF "pr-closeout: PR 14 closed out" <<<"$out" \
  && ok "backlog offer off: SYG_BACKLOG_DONE_OPEN_STATUSES=off suppresses offer and exits 0" \
  || bad "backlog offer off (rc=$rc out=$out)"

# 15. Stale-remote fetch for branch and worktree: pr-closeout fetches origin before judging.
FIX_F="$WORK/fixture-fetch"
git init -q -b main "$FIX_F"
git -C "$FIX_F" config user.email t@t
git -C "$FIX_F" config user.name t
echo base > "$FIX_F/base.txt" && git -C "$FIX_F" add base.txt
git -C "$FIX_F" commit -qm "base"
git init -q --bare -b main "$WORK/origin-fetch.git"
git -C "$FIX_F" remote add origin "$WORK/origin-fetch.git"
git -C "$FIX_F" push -q origin main
git -C "$FIX_F" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
OLD_ORIGIN_SHA=$(git -C "$FIX_F" rev-parse origin/main)

git -C "$FIX_F" checkout -qb feat-stale
echo feat > "$FIX_F/feat.txt" && git -C "$FIX_F" add feat.txt
git -C "$FIX_F" commit -qm "feat-stale change"
git -C "$FIX_F" checkout -q main

WTF="$FIX_F/.claude/worktrees/wt-stale"
git -C "$FIX_F" worktree add -q "$WTF" -b worktree-agent-wt-stale
echo wt > "$WTF/wt.txt" && git -C "$WTF" add wt.txt
git -C "$WTF" commit -qm "wt-stale work"

git clone -q -b main "$WORK/origin-fetch.git" "$WORK/pusher"
git -C "$WORK/pusher" config user.email t@t
git -C "$WORK/pusher" config user.name t
git -C "$WORK/pusher" fetch -q "$FIX_F" refs/heads/feat-stale:refs/heads/feat-stale refs/heads/worktree-agent-wt-stale:refs/heads/worktree-agent-wt-stale
git -C "$WORK/pusher" merge --squash -q feat-stale >/dev/null 2>&1
git -C "$WORK/pusher" commit -qm "squash feat-stale"
git -C "$WORK/pusher" merge --no-edit -q worktree-agent-wt-stale >/dev/null 2>&1
git -C "$WORK/pusher" push -q origin main
PR_SHA_F=$(git -C "$WORK/pusher" rev-parse main)

set_pr_f() {
  printf '{"state":"MERGED","mergeCommit":{"oid":"%s"},"closingIssuesReferences":[],"headRefName":"%s"}\n' \
    "$PR_SHA_F" "$1" > "$FAKE_PR_JSON"
}
run_f() { (cd "$FIX_F" && env PATH="$FAKE_BIN:$PATH" CLAUDE_PROJECT_DIR="$FIX_F" bash "$BIN" "$@"); }

if [ "$(git -C "$FIX_F" rev-parse origin/main)" != "$OLD_ORIGIN_SHA" ]; then
  bad "stale-remote fetch precondition: origin/main already advanced"
fi

reset
set_pr_f feat-stale
out=$(run_f 15 2>&1); rc=$?
[ "$rc" = 0 ] \
  && grep -qF "ELIGIBLE feat-stale (tree identical to " <<<"$out" \
  && grep -qF "plan: branch-sweep --only feat-stale --apply" <<<"$out" \
  && [ "$(git -C "$FIX_F" rev-parse origin/main)" != "$OLD_ORIGIN_SHA" ] \
  && ok "stale-remote fetch branch: pr-closeout fetches origin before judging ELIGIBLE" \
  || bad "stale-remote fetch branch (rc=$rc out=$out)"

git -C "$FIX_F" update-ref refs/remotes/origin/main "$OLD_ORIGIN_SHA"
reset
set_pr_f worktree-agent-wt-stale
out=$(run_f 15 2>&1); rc=$?
[ "$rc" = 0 ] \
  && grep -qF "SKIP worktree-agent-wt-stale (checked out in a worktree)" <<<"$out" \
  && grep -qF "plan: safe-worktree-clean --only $WTF --apply" <<<"$out" \
  && ! grep -q 'HOLD:' <<<"$out" \
  && ok "stale-remote fetch worktree: pr-closeout fetches origin before safe-worktree-clean judges SAFE" \
  || bad "stale-remote fetch worktree (rc=$rc out=$out)"

# 16. Fetch failure warning: pr-closeout surfaces branch-sweep fetch: failed on stderr.
git -C "$FIX_F" remote set-url origin "$WORK/missing-origin.git"
git -C "$FIX_F" update-ref refs/remotes/origin/main "$OLD_ORIGIN_SHA"
reset
set_pr_f feat-stale
out=$(run_f 16 2>"$WORK/err16"); rc=$?
[ "$rc" = 1 ] \
  && grep -qF "pr-closeout: warning: fetch: failed" "$WORK/err16" \
  && grep -q '^DIFFERS feat-stale$' <<<"$out" \
  && ok "fetch failure: pr-closeout warns on stderr when branch-sweep fetch fails" \
  || bad "fetch failure (rc=$rc out=$out err=$(cat "$WORK/err16"))"

# 17. Subtask ID regex: TASK-1.1 does not falsely match TASK-1; Closes TASK-1. still matches;
#     TASK-1.1 matches only subtask TASK-1.1.
reset
set_pr_bl MERGED gone-branch "PR 15" "Implements TASK-1.1 only" "misc commit"
out=$(run_bl 15 2>&1); rc=$?
[ "$rc" = 0 ] && ! grep -q '^offer: ' <<<"$out" && grep -qF "pr-closeout: PR 15 closed out" <<<"$out" \
  && ok "backlog subtask id: TASK-1.1 does not falsely match parent TASK-1" \
  || bad "backlog subtask id (rc=$rc out=$out)"

reset
set_pr_bl MERGED gone-branch "PR 16" "Closes TASK-1." "misc commit"
out=$(run_bl 16 2>&1); rc=$?
[ "$rc" = 1 ] && grep -qxF "$OFFER1" <<<"$out" \
  && ok "backlog trailing period: Closes TASK-1. still matches TASK-1" \
  || bad "backlog trailing period (rc=$rc out=$out)"

cat >"$FIX_BL/backlog/tasks/task-1.1 - sub.md" <<'TASK'
---
id: TASK-1.1
title: Dotted subtask
status: In Progress
priority: medium
---

<!-- AC:BEGIN -->
- [x] Subtask AC
<!-- AC:END -->
TASK
reset
set_pr_bl MERGED gone-branch "PR 17" "Implements TASK-1.1" "misc commit"
OFFER11="offer: TASK-1.1 (backlog/tasks/task-1.1 - sub.md): every acceptance criterion is checked but status is In Progress — set it Done (backlog task edit TASK-1.1 -s Done)"
out=$(run_bl 17 2>&1); rc=$?
rm -f "$FIX_BL/backlog/tasks/task-1.1 - sub.md"
[ "$rc" = 1 ] && grep -qxF "$OFFER11" <<<"$out" && ! grep -qF "offer: TASK-1 (" <<<"$out" \
  && ok "backlog dotted subtask match: TASK-1.1 matches only subtask TASK-1.1" \
  || bad "backlog dotted subtask match (rc=$rc out=$out)"

# 18. Derived CLAUDE_PROJECT_DIR exported to Python backlog config load.
FIX_CFG="$WORK/fixture-cfg"
git init -q -b main "$FIX_CFG"
git -C "$FIX_CFG" config user.email t@t
git -C "$FIX_CFG" config user.name t
mkdir -p "$FIX_CFG/.claude" "$FIX_CFG/sub/.claude" "$FIX_CFG/sub/backlog/tasks"
printf '# empty\n' > "$FIX_CFG/.claude/seyag.toml"
printf 'syg_backlog_done_open_statuses = "off"\n' > "$FIX_CFG/sub/.claude/seyag.toml"
cat >"$FIX_CFG/sub/backlog/config.yml" <<'CFG'
project: fixture-cfg-app
task_prefix: "task"
default_status: "To Do"
statuses:
  - To Do
  - In Progress
  - Done
CFG
cat >"$FIX_CFG/sub/backlog/tasks/task-1 - done-open.md" <<'TASK'
---
id: TASK-1
title: Done open in sub
status: In Progress
priority: medium
---

<!-- AC:BEGIN -->
- [x] Sub Criterion
<!-- AC:END -->
TASK
git -C "$FIX_CFG" add -A
git -C "$FIX_CFG" commit -qm "seed cfg fixture"
git clone --bare -q "$FIX_CFG" "$WORK/origin-cfg.git"
git -C "$FIX_CFG" remote add origin "$WORK/origin-cfg.git"
git -C "$FIX_CFG" update-ref refs/remotes/origin/main main
git -C "$FIX_CFG" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
PR_SHA_CFG=$(git -C "$FIX_CFG" rev-parse origin/main)
reset
jq -nc \
  --arg oid "$PR_SHA_CFG" \
  '{state:"MERGED", mergeCommit:{oid:$oid}, closingIssuesReferences:[], headRefName:"gone-branch", title:"PR 18", body:"Implements TASK-1", commits:[{messageHeadline:"misc commit", messageBody:""}]}' \
  > "$FAKE_PR_JSON"
out=$( (cd "$FIX_CFG/sub" && env -u CLAUDE_PROJECT_DIR PATH="$FAKE_BIN:$PATH" bash "$BIN" 18) 2>&1 ); rc=$?
[ "$rc" = 1 ] && grep -qF "offer: TASK-1 (" <<<"$out" \
  && ok "backlog config root: derived CLAUDE_PROJECT_DIR exports to Python backlog check" \
  || bad "backlog config root (rc=$rc out=$out)"

# 19. --help: exits 0, mentions `run `git pull` first`, omits `# END-OF-HELP`.
out=$(run --help 2>&1); rc=$?
if [ "$rc" = 0 ] && grep -qF 'run `git pull` first' <<<"$out" && ! grep -qF '# END-OF-HELP' <<<"$out"; then
  ok "help: --help exits 0, mentions run git pull first, omits END-OF-HELP"
else
  bad "help (rc=$rc out=$out)"
fi

# 20. Chained symlink invocation resolves BIN_DIR for branch-sweep and backlog-lint.
mkdir -p "$WORK/symbin"
ln -s "$BIN" "$WORK/symbin/pr-closeout"
ln -s "$WORK/symbin/pr-closeout" "$WORK/symbin/pr-closeout-chain"
reset
set_pr_bl MERGED gone-branch "PR 20" "Implements TASK-1" "misc commit"
out=$( (cd "$FIX_BL" && env PATH="$FAKE_BIN:$PATH" CLAUDE_PROJECT_DIR="$FIX_BL" "$WORK/symbin/pr-closeout-chain" 20) 2>&1 ); rc=$?
[ "$rc" = 1 ] && grep -q '^ABSENT gone-branch' <<<"$out" && grep -qxF "$OFFER1" <<<"$out" \
  && ok "symlinked invocation: resolves BIN_DIR for branch-sweep and backlog-lint" \
  || bad "symlinked invocation (rc=$rc out=$out)"

exit $fail
