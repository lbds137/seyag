#!/bin/bash
# Keep-list checks (SYG_WORKTREE_KEEP_FILE) for bin/safe-worktree-clean: a kept tree survives
# every apply mode, the dry run and --json report KEEP with reason/review_by/review_due, an
# expired review_by still refuses removal but sets review_due, a missing or malformed keep file
# fails every apply mode closed (exit 2, nothing removed) while the dry run still reports, and
# --locks-apply skips a stale lock whose owning worktree is kept. Multi-repo inheritance,
# first-entry-wins duplicates and the prunable exception are covered at the end.
# Fixture and shared helpers: tests/safe-worktree-clean-fixture.sh.
# Usage: tests/safe-worktree-clean-keep.probe.sh   (from anywhere)

REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/safe-worktree-clean-fixture.sh
. "$REPO_TESTS/safe-worktree-clean-fixture.sh" || { echo "FAIL: cannot source tests/safe-worktree-clean-fixture.sh"; exit 1; }

kept_of() { # $1 json, $2 tree name -> True/False (False when the key is absent)
  jq -r --arg suf "/$2" '
    [ .worktrees[] | select(.path | endswith($suf)) | (if .kept == true then "True" else "False" end) ]
    | if length > 0 then .[0] else empty end
  ' <<<"$1"
}
keep_field_of() { # $1 json, $2 tree, $3 field (reason|review_by|review_due)
  jq -r --arg suf "/$2" --arg field "$3" '
    [ .worktrees[] | select(.path | endswith($suf)) | .[$field]
      | if . == true then "True"
        elif . == false then "False"
        elif . == null then "None"
        elif type == "string" then .
        else tostring
        end
    ]
    | if length > 0 then .[0] else empty end
  ' <<<"$1"
}
tree_verdict_of() { # $1 json, $2 tree name -> raw verdict string
  jq -r --arg suf "/$2" '
    [ .worktrees[] | select(.path | endswith($suf)) | (if .verdict == null then "None" else (.verdict | tostring) end) ]
    | if length > 0 then .[0] else empty end
  ' <<<"$1"
}

KF="$T/keep-list.txt"

phase_k1() {
# K1 dry run + JSON: safekeep (clean, kept), plain (clean, removed by --apply later),
# holder (feature branch, HOLD:branch-name). The keep entry has a future review_by, so the
# kept line omits the review-due clause and review_due is False.
mk_repo keepone && [ -d "$T/keepone" ] || bad "K1 setup: mk_repo keepone"
KO="$T/keepone"
KOW="$KO/.claude/worktrees"
add_tree keepone safekeep && [ -d "$KOW/safekeep" ] || bad "K1 setup: add_tree safekeep"
add_tree keepone plain && [ -d "$KOW/plain" ] || bad "K1 setup: add_tree plain"
add_tree keepone holder origin/main feature/holder && [ -d "$KOW/holder" ] || bad "K1 setup: add_tree holder"
# The two decoy entries resolve outside every tree: under exact resolved-path matching they
# match nothing, but a matcher that compares leaf names would wrongly keep the repo's plain
# and holder trees (that is what the purpose canary re-breaks).
printf '%s|owner asked to keep|chat-2026-12-01|2099-01-01\n%s|decoy plain|ref-decoy1\n%s|decoy holder|ref-decoy2\n' \
  "$KOW/safekeep" "$T/keep-elsewhere/plain" "$T/keep-elsewhere/holder" > "$KF" \
  && [ -f "$KF" ] || bad "K1 setup: keep file"

JK1=$(SYG_WORKTREE_KEEP_FILE="$KF" "$TOOL" --repo "$KO" --json)
OUT_K1=$(SYG_WORKTREE_KEEP_FILE="$KF" "$TOOL" --repo "$KO")
if [ "$(tree_verdict_of "$JK1" safekeep)" = "KEEP" ] \
  && grep -q '^kept  \.claude/worktrees/safekeep  \[worktree-agent-safekeep\]  (owner asked to keep)$' <<<"$OUT_K1" \
  && ! grep -q 'review due' <<<"$OUT_K1"; then
  ok "keep - dry run prints kept verdict with reason"
else
  bad "keep - dry run prints kept verdict with reason (verdict=$(tree_verdict_of "$JK1" safekeep))"; printf '%s\n' "$OUT_K1"
fi
if [ "$(kept_of "$JK1" safekeep)" = "True" ] \
  && [ "$(keep_field_of "$JK1" safekeep reason)" = "owner asked to keep" ] \
  && [ "$(keep_field_of "$JK1" safekeep review_by)" = "2099-01-01" ] \
  && [ "$(keep_field_of "$JK1" safekeep review_due)" = "False" ] \
  && [ "$(kept_of "$JK1" plain)" = "False" ]; then
  ok "keep - json carries kept reason review_by review_due"
else
  bad "keep - json carries kept reason review_by review_due (kept=$(kept_of "$JK1" safekeep), reason=$(keep_field_of "$JK1" safekeep reason), review_by=$(keep_field_of "$JK1" safekeep review_by), review_due=$(keep_field_of "$JK1" safekeep review_due))"; printf '%s\n' "$JK1"
fi

}

phase_k2() {
# K2 --apply: plain (SAFE) removed, safekeep (KEEP) and holder (HOLD) stay.
OUT_K2=$(SYG_WORKTREE_KEEP_FILE="$KF" "$TOOL" --repo "$KO" --apply); rc_k2=$?
if [ "$rc_k2" -eq 0 ] && [ ! -e "$KOW/plain" ] && [ -d "$KOW/safekeep" ] && [ -d "$KOW/holder" ]; then
  ok "keep - apply removes SAFE tree elsewhere, kept tree present"
else
  bad "keep - apply removes SAFE tree elsewhere, kept tree present (rc=$rc_k2, plain=$([ -e "$KOW/plain" ] && echo present || echo gone), safekeep=$([ -d "$KOW/safekeep" ] && echo present || echo gone), holder=$([ -d "$KOW/holder" ] && echo present || echo gone))"; printf '%s\n' "$OUT_K2"
fi

}

phase_k3() {
# K3 --apply-hold with the plan id from the keep-aware dry run: holder removed after backup,
# safekeep skipped per-tree (it is not approvable, so it is not in the plan).
PLAN_K3=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <(SYG_WORKTREE_KEEP_FILE="$KF" "$TOOL" --repo "$KO" --json))
[ -n "$PLAN_K3" ] || bad "K3 setup: PLAN_K3"
OUT_K3=$(SYG_WORKTREE_KEEP_FILE="$KF" SYG_WORKTREE_BACKUP_DIR="$T/bk" "$TOOL" --repo "$KO" --apply-hold "$PLAN_K3"); rc_k3=$?
if [ "$rc_k3" -eq 0 ] && [ ! -e "$KOW/holder" ] && [ -d "$KOW/safekeep" ]; then
  ok "keep - apply-hold valid plan id refused, kept tree present"
else
  bad "keep - apply-hold valid plan id refused, kept tree present (rc=$rc_k3, holder=$([ -e "$KOW/holder" ] && echo present || echo gone), safekeep=$([ -d "$KOW/safekeep" ] && echo present || echo gone))"; printf '%s\n' "$OUT_K3"
fi

}

phase_k4() {
# K4 expired review_by: oldkeep kept with a review_by far in the past -> review_due True, the
# kept line carries the "; review due <date>" clause, and --apply still refuses removal. late
# (feature branch) stays for K5's apply-hold leg.
add_tree keepone oldkeep && [ -d "$KOW/oldkeep" ] || bad "K4 setup: add_tree oldkeep"
add_tree keepone late origin/main feature/late && [ -d "$KOW/late" ] || bad "K4 setup: add_tree late"
printf '%s|owner asked to keep|chat-2026-12-01|2099-01-01\n%s|expired keep ruling|chat-2020-01-01|2020-01-01\n' \
  "$KOW/safekeep" "$KOW/oldkeep" > "$KF" || bad "K4 setup: keep file"
JK4=$(SYG_WORKTREE_KEEP_FILE="$KF" "$TOOL" --repo "$KO" --json)
OUT_K4=$(SYG_WORKTREE_KEEP_FILE="$KF" "$TOOL" --repo "$KO")
if [ "$(kept_of "$JK4" oldkeep)" = "True" ] \
  && [ "$(keep_field_of "$JK4" oldkeep review_due)" = "True" ] \
  && grep -q '^kept  \.claude/worktrees/oldkeep  \[worktree-agent-oldkeep\]  (expired keep ruling; review due 2020-01-01)$' <<<"$OUT_K4"; then
  ok "keep - expired review-by refuses, review_due true"
else
  bad "keep - expired review-by refuses, review_due true (kept=$(kept_of "$JK4" oldkeep), review_due=$(keep_field_of "$JK4" oldkeep review_due))"; printf '%s\n' "$OUT_K4"
fi
OUT_K4A=$(SYG_WORKTREE_KEEP_FILE="$KF" "$TOOL" --repo "$KO" --apply); rc_k4a=$?
# Only kept trees remain removable candidates here, so a clean exit is 0 (nothing else to do)
# or 1 (nothing removed); 2 or 3 is a failure.
if [ "$rc_k4a" -le 1 ] && [ -d "$KOW/oldkeep" ] && [ -d "$KOW/safekeep" ]; then
  ok "keep - expired review-by keeps the tree on --apply"
else
  bad "keep - expired review-by keeps the tree on --apply (rc=$rc_k4a, oldkeep=$([ -d "$KOW/oldkeep" ] && echo present || echo gone))"; printf '%s\n' "$OUT_K4A"
fi

}

phase_k5() {
# K5 missing keep file: the dry run warns on stderr and still reports every tree (unjudged by
# keep), while --apply, --apply-hold, --apply-eligible and --locks-apply each exit 2 and
# remove nothing.
MISSING_KF="$T/keep-list-absent.txt"
PLAN_K5=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$KO" --json))
[ -n "$PLAN_K5" ] || bad "K5 setup: PLAN_K5"
OUT_K5=$(SYG_WORKTREE_KEEP_FILE="$MISSING_KF" "$TOOL" --repo "$KO" 2>"$T/k5.err"); rc_k5=$?
if [ "$rc_k5" -eq 0 ] && grep -qF "safe-worktree-clean: keep file $MISSING_KF" "$T/k5.err" \
  && grep -q 'agent worktrees: 3' <<<"$OUT_K5" \
  && grep -q '^SAFE  \.claude/worktrees/safekeep' <<<"$OUT_K5"; then
  ok "keep - missing keep file dry run still reports (warns, trees unjudged by keep)"
else
  bad "keep - missing keep file dry run still reports (rc=$rc_k5, err=$(cat "$T/k5.err"))"; printf '%s\n' "$OUT_K5"
fi
err_k5a=$(SYG_WORKTREE_KEEP_FILE="$MISSING_KF" "$TOOL" --repo "$KO" --apply 2>&1 >/dev/null); rc_k5a=$?
err_k5b=$(SYG_WORKTREE_KEEP_FILE="$MISSING_KF" "$TOOL" --repo "$KO" --apply-hold "$PLAN_K5" 2>&1 >/dev/null); rc_k5b=$?
err_k5c=$(SYG_WORKTREE_KEEP_FILE="$MISSING_KF" SYG_WORKTREE_ELIGIBLE_REASONS="branch-name" \
  "$TOOL" --repo "$KO" --apply-eligible 2>&1 >/dev/null); rc_k5c=$?
err_k5d=$(SYG_WORKTREE_KEEP_FILE="$MISSING_KF" "$TOOL" --repo "$KO" --locks-apply 2>&1 >/dev/null); rc_k5d=$?
if [ "$rc_k5a" -eq 2 ] && [ "$rc_k5b" -eq 2 ] && [ "$rc_k5c" -eq 2 ] && [ "$rc_k5d" -eq 2 ] \
  && grep -qF "safe-worktree-clean: keep file $MISSING_KF" <<<"$err_k5a" \
  && grep -qF "safe-worktree-clean: keep file $MISSING_KF" <<<"$err_k5b" \
  && grep -qF "safe-worktree-clean: keep file $MISSING_KF" <<<"$err_k5c" \
  && grep -qF "safe-worktree-clean: keep file $MISSING_KF" <<<"$err_k5d" \
  && [ -d "$KOW/safekeep" ] && [ -d "$KOW/oldkeep" ] && [ -d "$KOW/late" ]; then
  ok "keep - missing keep file exits 2 on all apply modes"
else
  bad "keep - missing keep file exits 2 on all apply modes (apply=$rc_k5a, apply-hold=$rc_k5b, apply-eligible=$rc_k5c, locks-apply=$rc_k5d, err_a='$err_k5a')"
fi
# The "; the keep list is ignored this run" warning belongs to dry-run only: apply modes
# fail closed (exit 2) rather than ignore the keep list, so the contradictory clause must
# not leak into their stderr.
if grep -qF "the keep list is ignored this run" "$T/k5.err" \
  && ! grep -qF "the keep list is ignored this run" <<<"$err_k5a" \
  && ! grep -qF "the keep list is ignored this run" <<<"$err_k5b" \
  && ! grep -qF "the keep list is ignored this run" <<<"$err_k5c" \
  && ! grep -qF "the keep list is ignored this run" <<<"$err_k5d"; then
  ok "keep - apply modes omit ignored-this-run warning on broken keep file"
else
  bad "keep - apply modes omit ignored-this-run warning on broken keep file (dry=$(grep -cF 'the keep list is ignored this run' "$T/k5.err"), a=$(grep -cF 'the keep list is ignored this run' <<<"$err_k5a"), b=$(grep -cF 'the keep list is ignored this run' <<<"$err_k5b"), c=$(grep -cF 'the keep list is ignored this run' <<<"$err_k5c"), d=$(grep -cF 'the keep list is ignored this run' <<<"$err_k5d"))"
fi
# K5e TASK-416: an early apply exit (here --only on a path that is not a worktree, the exit before
# the apply-time keep re-check) still names the broken keep file, once, and never the dry-run clause.
err_k5e=$(SYG_WORKTREE_KEEP_FILE="$MISSING_KF" "$TOOL" --repo "$KO" --apply --only "$T" 2>&1 >/dev/null); rc_k5e=$?
if [ "$rc_k5e" -eq 2 ] && [ "$(grep -cF "safe-worktree-clean: keep file $MISSING_KF: " <<<"$err_k5e")" -eq 1 ] \
  && ! grep -qF "the keep list is ignored this run" <<<"$err_k5e"; then
  ok "keep - early apply exit (--only on a non-worktree) names the broken keep file once"
else
  bad "keep - early apply exit (--only on a non-worktree) names the broken keep file once (rc=$rc_k5e, err='$err_k5e')"
fi
# K5f TASK-416: each apply mode names the broken keep file exactly once (startup print, then the
# apply-time re-check stays silent for the same error text).
if [ "$(grep -cF "safe-worktree-clean: keep file $MISSING_KF: " <<<"$err_k5a")" -eq 1 ] \
  && [ "$(grep -cF "safe-worktree-clean: keep file $MISSING_KF: " <<<"$err_k5b")" -eq 1 ] \
  && [ "$(grep -cF "safe-worktree-clean: keep file $MISSING_KF: " <<<"$err_k5c")" -eq 1 ] \
  && [ "$(grep -cF "safe-worktree-clean: keep file $MISSING_KF: " <<<"$err_k5d")" -eq 1 ]; then
  ok "keep - apply modes name a broken keep file exactly once"
else
  bad "keep - apply modes name a broken keep file exactly once (a=$(grep -cF "safe-worktree-clean: keep file $MISSING_KF: " <<<"$err_k5a"), b=$(grep -cF "safe-worktree-clean: keep file $MISSING_KF: " <<<"$err_k5b"), c=$(grep -cF "safe-worktree-clean: keep file $MISSING_KF: " <<<"$err_k5c"), d=$(grep -cF "safe-worktree-clean: keep file $MISSING_KF: " <<<"$err_k5d"))"
fi

}

phase_k6() {
# K6 malformed keep file (relative PATH on line 2): the dry run warns and still reports;
# --apply exits 2 and removes nothing.
KFB="$T/keep-bad.txt"
printf '%s|owner asked to keep|chat-2026-12-01|2099-01-01\n../relative/path|bad entry|ref-bad\n' "$KOW/safekeep" > "$KFB" \
  || bad "K6 setup: bad keep file"
OUT_K6=$(SYG_WORKTREE_KEEP_FILE="$KFB" "$TOOL" --repo "$KO" 2>"$T/k6.err"); rc_k6=$?
if [ "$rc_k6" -eq 0 ] && grep -qF "safe-worktree-clean: keep file $KFB" "$T/k6.err" \
  && grep -q 'agent worktrees: 3' <<<"$OUT_K6"; then
  ok "keep - malformed line dry run still reports"
else
  bad "keep - malformed line dry run still reports (rc=$rc_k6, err=$(cat "$T/k6.err"))"; printf '%s\n' "$OUT_K6"
fi
err_k6a=$(SYG_WORKTREE_KEEP_FILE="$KFB" "$TOOL" --repo "$KO" --apply 2>&1 >/dev/null); rc_k6a=$?
if [ "$rc_k6a" -eq 2 ] && grep -qF "safe-worktree-clean: keep file $KFB" <<<"$err_k6a" \
  && [ -d "$KOW/safekeep" ] && [ -d "$KOW/oldkeep" ] && [ -d "$KOW/late" ]; then
  ok "keep - malformed line exits 2, dry run still reports"
else
  bad "keep - malformed line exits 2, dry run still reports (rc=$rc_k6a, err='$err_k6a')"
fi

}

phase_k7() {
# K7 --locks-apply: a stale index.lock under the kept tree's git dir survives, the unkept
# tree's stale lock is deleted.
LG_KEPT="$(git -C "$KOW/safekeep" rev-parse --git-dir)/index.lock"
LG_UNKEPT="$(git -C "$KOW/late" rev-parse --git-dir)/index.lock"
: > "$LG_KEPT"; touch -d '20 minutes ago' "$LG_KEPT"
: > "$LG_UNKEPT"; touch -d '20 minutes ago' "$LG_UNKEPT"
OUT_K7=$(SYG_WORKTREE_KEEP_FILE="$KF" "$TOOL" --repo "$KO" --locks-apply); rc_k7=$?
if [ "$rc_k7" -eq 0 ] && [ -e "$LG_KEPT" ] && [ ! -e "$LG_UNKEPT" ] \
  && grep -qF "$LG_KEPT" <<<"$OUT_K7" && grep -q 'skipped: owning worktree is kept' <<<"$OUT_K7"; then
  ok "keep - locks-apply skips kept tree lock, removes unkept stale lock"
else
  bad "keep - locks-apply skips kept tree lock, removes unkept stale lock (rc=$rc_k7, kept_lock=$([ -e "$LG_KEPT" ] && echo present || echo gone), unkept_lock=$([ -e "$LG_UNKEPT" ] && echo present || echo gone))"; printf '%s\n' "$OUT_K7"
fi

}

phase_k8() {
# K8 multi-repo: the keep env is inherited by every per-repo child run.
mk_repo keepa && [ -d "$T/keepa" ] || bad "K8 setup: mk_repo keepa"
mk_repo keepb && [ -d "$T/keepb" ] || bad "K8 setup: mk_repo keepb"
KA="$T/keepa"
KB="$T/keepb"
add_tree keepa k && [ -d "$KA/.claude/worktrees/k" ] || bad "K8 setup: add_tree keepa k"
add_tree keepb k && [ -d "$KB/.claude/worktrees/k" ] || bad "K8 setup: add_tree keepb k"
add_tree keepa p && [ -d "$KA/.claude/worktrees/p" ] || bad "K8 setup: add_tree keepa p"
add_tree keepb p && [ -d "$KB/.claude/worktrees/p" ] || bad "K8 setup: add_tree keepb p"
printf '%s|kept in a|ref-a\n%s|kept in b|ref-b\n' \
  "$KA/.claude/worktrees/k" "$KB/.claude/worktrees/k" > "$T/keep-multi.txt" \
  || bad "K8 setup: multi keep file"
OUT_K8=$(SYG_WORKTREE_KEEP_FILE="$T/keep-multi.txt" "$TOOL" --repo "$KA" --repo "$KB" --apply); rc_k8=$?
if [ "$rc_k8" -eq 0 ] && [ -d "$KA/.claude/worktrees/k" ] && [ -d "$KB/.claude/worktrees/k" ] \
  && [ ! -e "$KA/.claude/worktrees/p" ] && [ ! -e "$KB/.claude/worktrees/p" ]; then
  ok "keep - multi-repo apply inherits the keep file"
else
  bad "keep - multi-repo apply inherits the keep file (rc=$rc_k8)"; printf '%s\n' "$OUT_K8"
fi
# K8b TASK-417: multi-repo sweep in every apply mode fails closed on a broken keep file at the
# sweep parent, printing the broken keep-file line once, omitting the dry-run clause, and
# leaving all trees and stale locks intact.
add_tree keepa p2 && [ -d "$KA/.claude/worktrees/p2" ] || bad "K8b setup: add_tree keepa p2"
add_tree keepb p2 && [ -d "$KB/.claude/worktrees/p2" ] || bad "K8b setup: add_tree keepb p2"
add_tree keepa holda origin/main feature/holda && [ -d "$KA/.claude/worktrees/holda" ] || bad "K8b setup: add_tree keepa holda"
add_tree keepb holdb origin/main feature/holdb && [ -d "$KB/.claude/worktrees/holdb" ] || bad "K8b setup: add_tree keepb holdb"
LG_K8A="$(git -C "$KA/.claude/worktrees/p2" rev-parse --git-dir)/index.lock"
LG_K8B="$(git -C "$KB/.claude/worktrees/p2" rev-parse --git-dir)/index.lock"
: > "$LG_K8A"; touch -d '20 minutes ago' "$LG_K8A"
: > "$LG_K8B"; touch -d '20 minutes ago' "$LG_K8B"
PLAN_K8H=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["sweep_plan"] or "")' < <("$TOOL" --repo "$KA" --repo "$KB" --json))
[ -n "$PLAN_K8H" ] || bad "K8b setup: PLAN_K8H"
KFB8="$T/keep-bad-k8.txt"
printf '../relative/path|bad entry|ref-bad\n' > "$KFB8" \
  || bad "K8b setup: bad keep file"
err_k8a=$(SYG_WORKTREE_KEEP_FILE="$KFB8" "$TOOL" --repo "$KA" --repo "$KB" --apply 2>&1 >/dev/null); rc_k8a=$?
err_k8b=$(SYG_WORKTREE_KEEP_FILE="$KFB8" SYG_WORKTREE_ELIGIBLE_REASONS="branch-name" SYG_WORKTREE_BACKUP_DIR="$T/bk" \
  "$TOOL" --repo "$KA" --repo "$KB" --apply-eligible 2>&1 >/dev/null); rc_k8b=$?
err_k8c=$(SYG_WORKTREE_KEEP_FILE="$KFB8" SYG_WORKTREE_BACKUP_DIR="$T/bk" \
  "$TOOL" --repo "$KA" --repo "$KB" --apply-hold "$PLAN_K8H" 2>&1 >/dev/null); rc_k8c=$?
err_k8d=$(SYG_WORKTREE_KEEP_FILE="$KFB8" "$TOOL" --repo "$KA" --repo "$KB" --locks-apply 2>&1 >/dev/null); rc_k8d=$?
if [ "$rc_k8a" -eq 2 ] && [ "$rc_k8b" -eq 2 ] && [ "$rc_k8c" -eq 2 ] && [ "$rc_k8d" -eq 2 ] \
  && [ "$(grep -cF "safe-worktree-clean: keep file $KFB8: " <<<"$err_k8a")" -eq 1 ] \
  && [ "$(grep -cF "safe-worktree-clean: keep file $KFB8: " <<<"$err_k8b")" -eq 1 ] \
  && [ "$(grep -cF "safe-worktree-clean: keep file $KFB8: " <<<"$err_k8c")" -eq 1 ] \
  && [ "$(grep -cF "safe-worktree-clean: keep file $KFB8: " <<<"$err_k8d")" -eq 1 ] \
  && ! grep -qF "the keep list is ignored this run" <<<"$err_k8a" \
  && ! grep -qF "the keep list is ignored this run" <<<"$err_k8b" \
  && ! grep -qF "the keep list is ignored this run" <<<"$err_k8c" \
  && ! grep -qF "the keep list is ignored this run" <<<"$err_k8d" \
  && [ -d "$KA/.claude/worktrees/k" ] && [ -d "$KB/.claude/worktrees/k" ] \
  && [ -d "$KA/.claude/worktrees/p2" ] && [ -d "$KB/.claude/worktrees/p2" ] \
  && [ -d "$KA/.claude/worktrees/holda" ] && [ -d "$KB/.claude/worktrees/holdb" ] \
  && [ -e "$LG_K8A" ] && [ -e "$LG_K8B" ]; then
  ok "keep - multi-repo sweep apply modes name a broken keep file once"
else
  bad "keep - multi-repo sweep apply modes name a broken keep file once (rc=$rc_k8a/$rc_k8b/$rc_k8c/$rc_k8d, cnt=$(grep -cF "safe-worktree-clean: keep file $KFB8: " <<<"$err_k8a")/$(grep -cF "safe-worktree-clean: keep file $KFB8: " <<<"$err_k8b")/$(grep -cF "safe-worktree-clean: keep file $KFB8: " <<<"$err_k8c")/$(grep -cF "safe-worktree-clean: keep file $KFB8: " <<<"$err_k8d"))"
  printf 'err_k8a:\n%s\nerr_k8b:\n%s\nerr_k8c:\n%s\nerr_k8d:\n%s\n' "$err_k8a" "$err_k8b" "$err_k8c" "$err_k8d"
fi

}

phase_k9() {
# K9 duplicate resolved paths: the first matching entry wins (reason and review_by from it).
# A prunable tree (directory already gone) is not kept.
mk_repo keepdup && [ -d "$T/keepdup" ] || bad "K9 setup: mk_repo keepdup"
KDD="$T/keepdup"
KDDW="$KDD/.claude/worktrees"
add_tree keepdup d && [ -d "$KDDW/d" ] || bad "K9 setup: add_tree d"
printf '%s|first reason|ref-1\n%s|second reason|ref-2|2099-01-01\n' "$KDDW/d" "$KDDW/d" > "$T/keep-dup.txt" \
  || bad "K9 setup: dup keep file"
JK9=$(SYG_WORKTREE_KEEP_FILE="$T/keep-dup.txt" "$TOOL" --repo "$KDD" --json)
OUT_K9A=$(SYG_WORKTREE_KEEP_FILE="$T/keep-dup.txt" "$TOOL" --repo "$KDD" --apply); rc_k9a=$?
if [ "$(keep_field_of "$JK9" d reason)" = "first reason" ] \
  && [ "$(keep_field_of "$JK9" d review_by)" = "None" ] \
  && [ "$rc_k9a" -le 1 ] && [ -d "$KDDW/d" ]; then
  ok "keep - duplicate path first entry wins"
else
  bad "keep - duplicate path first entry wins (reason=$(keep_field_of "$JK9" d reason), rc=$rc_k9a, d=$([ -d "$KDDW/d" ] && echo present || echo gone))"; printf '%s\n' "$OUT_K9A"
fi
add_tree keepdup gone && [ -d "$KDDW/gone" ] || bad "K9 setup: add_tree gone"
rm -rf "$KDDW/gone"
JK9B=$(SYG_WORKTREE_KEEP_FILE="$T/keep-dup.txt" "$TOOL" --repo "$KDD" --json)
if [ "$(verdict "$JK9B" gone)" = "HOLD:prunable" ] \
  && [ "$(keep_field_of "$JK9B" gone kept)" = "False" ]; then
  ok "keep - prunable tree is not kept"
else
  bad "keep - prunable tree is not kept (verdict=$(verdict "$JK9B" gone), kept=$(keep_field_of "$JK9B" gone kept))"
fi

}

phase_k10() {
# K10 valid keep file + --apply-eligible: a kept HOLD:branch-name tree survives while an
# unkept eligible HOLD:branch-name tree is removed.
mk_repo keepelig && [ -d "$T/keepelig" ] || bad "K10 setup: mk_repo keepelig"
KE="$T/keepelig"
KEW="$KE/.claude/worktrees"
add_tree keepelig kept_elig origin/main feature/kept-elig && [ -d "$KEW/kept_elig" ] || bad "K10 setup: add_tree kept_elig"
add_tree keepelig unkept_elig origin/main feature/unkept-elig && [ -d "$KEW/unkept_elig" ] || bad "K10 setup: add_tree unkept_elig"
KF_ELIG="$T/keep-elig.txt"
printf '%s|keep eligible tree|ref-elig\n' "$KEW/kept_elig" > "$KF_ELIG" || bad "K10 setup: keep-elig file"
OUT_K10=$(SYG_WORKTREE_KEEP_FILE="$KF_ELIG" SYG_WORKTREE_ELIGIBLE_REASONS="branch-name" SYG_WORKTREE_BACKUP_DIR="$T/bk" \
  "$TOOL" --repo "$KE" --apply-eligible); rc_k10=$?
if [ "$rc_k10" -eq 0 ] && [ -d "$KEW/kept_elig" ] && [ ! -e "$KEW/unkept_elig" ]; then
  ok "keep - apply-eligible keeps kept tree and removes unkept eligible tree"
else
  bad "keep - apply-eligible keeps kept tree and removes unkept eligible tree (rc=$rc_k10, kept_elig=$([ -d "$KEW/kept_elig" ] && echo present || echo gone), unkept_elig=$([ -e "$KEW/unkept_elig" ] && echo present || echo gone))"
  printf '%s\n' "$OUT_K10"
fi

}

phase_k11() {
# K11: strict boolean guard in kept_of and null-verdict guard in tree_verdict_of.
local k_zero k_empty k_true v_null v_missing v_keep
k_zero=$(kept_of '{"worktrees":[{"path":"/a/t","kept":0}]}' t)
k_empty=$(kept_of '{"worktrees":[{"path":"/a/t","kept":""}]}' t)
k_true=$(kept_of '{"worktrees":[{"path":"/a/t","kept":true}]}' t)
v_null=$(tree_verdict_of '{"worktrees":[{"path":"/a/t","verdict":null}]}' t)
v_missing=$(tree_verdict_of '{"worktrees":[{"path":"/a/t"}]}' t)
v_keep=$(tree_verdict_of '{"worktrees":[{"path":"/a/t","verdict":"KEEP"}]}' t)
if [ "$k_zero" = "False" ] && [ "$k_empty" = "False" ] && [ "$k_true" = "True" ] \
  && [ "$v_null" = "None" ] && [ "$v_missing" = "None" ] && [ "$v_keep" = "KEEP" ]; then
  ok "keep - json helper strict boolean and null-verdict guards"
else
  bad "keep - json helper strict boolean and null-verdict guards (k0=$k_zero, ke=$k_empty, kt=$k_true, vn=$v_null, vm=$v_missing, vk=$v_keep)"
fi

}

phase_k1
phase_k2
phase_k3
phase_k4
phase_k5
phase_k6
phase_k7
phase_k8
phase_k9
phase_k10
phase_k11
exit $fail
