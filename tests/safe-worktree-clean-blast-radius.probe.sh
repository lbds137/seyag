#!/bin/bash
# Blast-radius checks (P35-P47b) for bin/safe-worktree-clean: sweep parity, ref namespaces, batch fallback,
# blast-radius refusals and scoped ids. Defines the P38/P38b reference helpers used here.
# One of four files split from tests/safe-worktree-clean-apply-hold.probe.sh for parallel runs (the others:
# tests/safe-worktree-clean-{apply-hold,hold-refs,eligible}.probe.sh). The fixture and shared helpers
# come from tests/safe-worktree-clean-fixture.sh.
# Usage: tests/safe-worktree-clean-blast-radius.probe.sh   (from anywhere)

REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/safe-worktree-clean-fixture.sh
. "$REPO_TESTS/safe-worktree-clean-fixture.sh" || { echo "FAIL: cannot source tests/safe-worktree-clean-fixture.sh"; exit 1; }
# P38/P38b reference formulas and helpers (used only by this probe).
ref_plan_p38() { # $1 = the batch sentinel the tool must fold in ("0:0" healthy, "1:1" seam)
  local p h rc38 state head reasons
  state=$(
    {
      printf '\001atrisk=%s\0' 0
      git -C "$WT38" status --porcelain=v1 -z --ignored --untracked-files=all; rc38=$?
      printf '\001status=%s\0' "$rc38"
      git -C "$WT38" diff --binary HEAD; rc38=$?
      printf '\001diff=%s\0' "$rc38"
      git -C "$WT38" diff --binary --cached HEAD; rc38=$?
      printf '\001diffcached=%s\0' "$rc38"
      printf '\001batch=%s\0' "$1"
      for p in u1.txt u2.txt; do
        rc38=0
        h=$(git -C "$WT38" hash-object --no-filters -- "$p") || rc38=$?
        printf '%s\0%s\0' "$p" "${h:-}"
        printf '\001hash=%s\0' "$rc38"
      done
      git -C "$WT38" for-each-ref --format='%(objectname) %(refname)' refs/worktree/ refs/bisect/ refs/rewritten/; rc38=$?
      printf '\001foreachref=%s\0' "$rc38"
    } | sha256sum | cut -d' ' -f1
  )
  head=$(git -C "$WT38" rev-parse HEAD)
  reasons=$(printf '%s\n' \
    $'untracked-new\tu1.txt is untracked and not on origin/main' \
    $'untracked-new\tu2.txt is untracked and not on origin/main' \
    | LC_ALL=C sort)
  printf '%s\0%s\0%s\0%s\0%s\0' "$WT38" "worktree-agent-wt38" "$head" "$reasons" "$state" | sha256sum | cut -c1-12
}
fail_plan() { # $1 = match fragment -> that poisoned run's hold plan id
  SHIM38B_MATCH=$1 PATH="$T/shim38b:$PATH" "$TOOL" --repo "$SW38B" --json 2>/dev/null \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")'
}
check38b() { # $1 label, $2 match fragment: the poisoned plan must differ from the healthy id
  local plan
  plan=$(fail_plan "$2")
  if [ -n "$plan" ] && [ "$plan" != "$PLAN_38B_OK" ]; then
    ok "P38b: $1 child failing (rc 42, real output intact) changes the hold plan id"
  else
    bad "P38b: $1 (plan='$plan', healthy='$PLAN_38B_OK')"
  fi
}

# --- Blast-radius: sweep parity, ref namespaces, batch fallback, scoped ids (P35-P47b). ---

phase_56() {
local SW35 SW35W bk35_readmes
# P35 same tree basename at different depths in one repo: .claude/worktrees/a/wt and .claude/worktrees/b/wt -> both backed up and removed, rc 0.
mk_repo sweep35 && [ -d "$T/sweep35" ] || bad "P35 setup: mk_repo sweep35"
SW35="$T/sweep35"
SW35W="$SW35/.claude/worktrees"
mkdir -p "$SW35W/a" "$SW35W/b" || bad "P35 setup: mkdir a b"
git -C "$SW35" worktree add -q -b worktree-agent-awt "$SW35W/a/wt" origin/main 2>/dev/null \
  && git -C "$SW35" worktree add -q -b worktree-agent-bwt "$SW35W/b/wt" origin/main 2>/dev/null \
  && [ -d "$SW35W/a/wt" ] && [ -d "$SW35W/b/wt" ] || bad "P35 setup: worktrees a/wt and b/wt"
echo ua > "$SW35W/a/wt/u.txt" && echo ub > "$SW35W/b/wt/u.txt" \
  && [ -f "$SW35W/a/wt/u.txt" ] && [ -f "$SW35W/b/wt/u.txt" ] || bad "P35 setup: u.txt in a/wt and b/wt"
PLAN_P35=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW35" --json))
[ -n "$PLAN_P35" ] || bad "P35 setup: PLAN_P35"
SYG_WORKTREE_BACKUP_DIR="$T/bk35" "$TOOL" --repo "$SW35" --apply-hold "$PLAN_P35" >/dev/null; rc_p35=$?
shopt -s nullglob
bk35_readmes=("$T/bk35"/*/sweep35--wt--*/README.txt)
shopt -u nullglob
if [ "$rc_p35" -eq 0 ] && [ ! -e "$SW35W/a/wt" ] && [ ! -e "$SW35W/b/wt" ] && [ "${#bk35_readmes[@]}" -eq 2 ]; then
  ok "P35: two approvable trees with basename wt under .claude/worktrees/{a,b}/wt get distinct backup leaves and both are removed"
else
  bad "P35: duplicate tree basename in one repo (rc=$rc_p35, readmes=${#bk35_readmes[@]})"
fi

}
phase_56
phase_57() {
local SW36A SW36B
# P36 text and JSON sweep plan parity on a two-repo fixture.
mk_repo sweep36a && mk_repo sweep36b && [ -d "$T/sweep36a" ] && [ -d "$T/sweep36b" ] || bad "P36 setup: mk_repo sweep36a/b"
SW36A="$T/sweep36a"
SW36B="$T/sweep36b"
add_tree sweep36a wt36a && add_tree sweep36b wt36b \
  && [ -d "$SW36A/.claude/worktrees/wt36a" ] && [ -d "$SW36B/.claude/worktrees/wt36b" ] || bad "P36 setup: add_tree wt36a/b"
echo a36 > "$SW36A/.claude/worktrees/wt36a/u.txt" && echo b36 > "$SW36B/.claude/worktrees/wt36b/u.txt" \
  && [ -f "$SW36A/.claude/worktrees/wt36a/u.txt" ] && [ -f "$SW36B/.claude/worktrees/wt36b/u.txt" ] || bad "P36 setup: u.txt"
out_p36t=$("$TOOL" --repo "$SW36A" --repo "$SW36B"); rc_p36t=$?
J_P36=$("$TOOL" --repo "$SW36A" --repo "$SW36B" --json); rc_p36j=$?
SWEEP_P36_TXT=$(sed -n 's/^sweep plan: \([0-9a-f]\{12\}\)$/\1/p' <<<"$out_p36t")
SWEEP_P36_JSON=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["sweep_plan"] or "")' "$J_P36")
if [ "$rc_p36t" -eq 0 ] && [ "$rc_p36j" -eq 0 ] && [ -n "$SWEEP_P36_TXT" ] && [ "$SWEEP_P36_TXT" = "$SWEEP_P36_JSON" ]; then
  ok "P36: text and JSON dry runs produce identical non-empty sweep plan id ($SWEEP_P36_TXT)"
else
  bad "P36: text vs JSON sweep plan (rc_t=$rc_p36t, rc_j=$rc_p36j, txt='$SWEEP_P36_TXT', json='$SWEEP_P36_JSON')"
fi

}
phase_57
phase_58() {
local BK37 SW37 SW37W bk37_dirs restore_p37
# P37 per-worktree ref namespaces beyond refs/worktree/: refs/bisect/* (organic git bisect) and
# refs/rewritten/* (a --rebase-merges label stopped mid-rebase). wt37live keeps BISECT_LOG, so it
# also holds as in-progress and is never approvable; wt37done is back on its branch with BISECT_LOG
# gone, holds as bisect-refs only, and its --apply-hold backup lists the refs and restores the
# commit; wt37rew stops an authored todo (label + break) after the pick, so refs/rewritten/mid-rew
# points at a rebased commit on no branch.
mk_repo sweep37 && [ -d "$T/sweep37" ] || bad "P37 setup: mk_repo sweep37"
SW37="$T/sweep37"
SW37W="$SW37/.claude/worktrees"
add_tree sweep37 wt37live && [ -d "$SW37W/wt37live" ] || bad "P37 setup: add_tree wt37live"
echo live > "$SW37W/wt37live/live.txt" && git -C "$SW37W/wt37live" add live.txt \
  && git -C "$SW37W/wt37live" commit -qm "live era" || bad "P37 setup: wt37live commit"
LIVE37=$(git -C "$SW37W/wt37live" rev-parse HEAD)
git -C "$SW37W/wt37live" reset -q --hard origin/main || bad "P37 setup: wt37live reset"
git -C "$SW37W/wt37live" bisect start >/dev/null 2>&1 \
  && git -C "$SW37W/wt37live" bisect bad "$LIVE37" >/dev/null 2>&1 \
  && git -C "$SW37W/wt37live" bisect good origin/main >/dev/null 2>&1 || bad "P37 setup: wt37live bisect"
[ -n "$(git -C "$SW37W/wt37live" for-each-ref refs/bisect/ 2>/dev/null)" ] \
  && [ -e "$(git -C "$SW37W/wt37live" rev-parse --git-path BISECT_LOG)" ] || bad "P37 setup: wt37live refs/bisect + BISECT_LOG"
add_tree sweep37 wt37done && [ -d "$SW37W/wt37done" ] || bad "P37 setup: add_tree wt37done"
echo bisect-done > "$SW37W/wt37done/done.txt" && git -C "$SW37W/wt37done" add done.txt \
  && git -C "$SW37W/wt37done" commit -qm "done era" || bad "P37 setup: wt37done commit"
DONE37=$(git -C "$SW37W/wt37done" rev-parse HEAD)
git -C "$SW37W/wt37done" reset -q --hard origin/main || bad "P37 setup: wt37done reset"
git -C "$SW37W/wt37done" bisect start >/dev/null 2>&1 \
  && git -C "$SW37W/wt37done" bisect bad "$DONE37" >/dev/null 2>&1 \
  && git -C "$SW37W/wt37done" bisect good origin/main >/dev/null 2>&1 || bad "P37 setup: wt37done bisect"
git -C "$SW37W/wt37done" checkout -q worktree-agent-wt37done >/dev/null 2>&1 \
  && rm -f "$(git -C "$SW37W/wt37done" rev-parse --git-path BISECT_LOG)" \
  && [ -n "$(git -C "$SW37W/wt37done" for-each-ref refs/bisect/ 2>/dev/null)" ] \
  && [ ! -e "$(git -C "$SW37W/wt37done" rev-parse --git-path BISECT_LOG)" ] || bad "P37 setup: wt37done refs/bisect without BISECT_LOG"
add_tree sweep37 wt37rew && [ -d "$SW37W/wt37rew" ] || bad "P37 setup: add_tree wt37rew"
echo rew > "$SW37W/wt37rew/rew.txt" && git -C "$SW37W/wt37rew" add rew.txt \
  && git -C "$SW37W/wt37rew" commit -qm "rew one" || bad "P37 setup: wt37rew commit"
echo m37 > "$SW37/m37.txt" && git -C "$SW37" add m37.txt && git -C "$SW37" commit -qm "main ahead" \
  || bad "P37 setup: main ahead commit"
printf '#!/bin/sh\nawk \x27{print} /^pick /{print "label mid-rew"; print "break"; exit}\x27 "$1" > "$1.new" && mv "$1.new" "$1"\n' > "$T/seqed_p37.sh"
chmod +x "$T/seqed_p37.sh"
GIT_SEQUENCE_EDITOR="$T/seqed_p37.sh" git -C "$SW37W/wt37rew" rebase -i --rebase-merges main >/dev/null 2>&1 \
  && [ -n "$(git -C "$SW37W/wt37rew" for-each-ref refs/rewritten/ 2>/dev/null)" ] \
  || bad "P37 setup: wt37rew rebase stopped with refs/rewritten"
J_P37=$("$TOOL" --repo "$SW37" --json); rc_p37=$?
if [ "$rc_p37" -eq 0 ] && [ "$(verdict "$J_P37" wt37live)" = "HOLD:bisect-refs,in-progress" ] \
  && [ "$(approvable_of "$J_P37" wt37live)" = "False" ]; then
  ok "P37(i): a mid-bisect tree with refs/bisect/bad at an orphan commit is HOLD:bisect-refs,in-progress and not approvable"
else
  bad "P37(i): wt37live (rc=$rc_p37, verdict='$(verdict "$J_P37" wt37live)', approvable=$(approvable_of "$J_P37" wt37live))"
fi
if [ "$(verdict "$J_P37" wt37done)" = "HOLD:bisect-refs" ] && [ "$(approvable_of "$J_P37" wt37done)" = "True" ]; then
  ok "P37(ii): refs/bisect/* with no bisect in progress is HOLD:bisect-refs alone and approvable"
else
  bad "P37(ii): wt37done (verdict='$(verdict "$J_P37" wt37done)', approvable=$(approvable_of "$J_P37" wt37done))"
fi
want_p37d="refs/bisect/* holds commits on neither origin/main nor another branch (2 ref(s) in the namespace, first: refs/bisect/bad)"
got_p37d=$(reason_msg "$J_P37" wt37done)
[ "$got_p37d" = "$want_p37d" ] && ok "P37(ii): bisect-refs reason line: $want_p37d" \
  || bad "P37(ii): bisect-refs reason line: got '$got_p37d', want '$want_p37d'"
v_p37r=$(verdict "$J_P37" wt37rew)
if [ "$v_p37r" = "HOLD:detached-unreferenced,rewritten-refs,in-progress" ] \
  && [ "$(approvable_of "$J_P37" wt37rew)" = "False" ]; then
  ok "P37(iii): a --rebase-merges label at a rebased commit is HOLD with rewritten-refs (shared scan) and not approvable"
else
  bad "P37(iii): wt37rew (verdict='$v_p37r', approvable=$(approvable_of "$J_P37" wt37rew))"
fi
want_p37r="refs/rewritten/* holds commits on neither origin/main nor another branch (2 ref(s) in the namespace, first: refs/rewritten/mid-rew)"
got_p37r=$(python3 -c '
import json, sys
d = json.loads(sys.argv[1])
for t in d["worktrees"]:
    if t["path"].endswith("/" + sys.argv[2]):
        for r in t["reasons"]:
            if r["code"] == sys.argv[3]:
                print(r["detail"])
                break
' "$J_P37" wt37rew rewritten-refs)
[ "$got_p37r" = "$want_p37r" ] && ok "P37(iii): rewritten-refs reason line: $want_p37r" \
  || bad "P37(iii): rewritten-refs reason line: got '$got_p37r', want '$want_p37r'"
PLAN_P37=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' <<<"$J_P37")
[ -n "$PLAN_P37" ] || bad "P37 setup: PLAN_P37"
# wt37done is commit-carrying (bisect-refs): apply with every judged tree named via --only
# (the approvable set is unchanged, so PLAN_P37 still matches; wt37live/wt37rew hold in-progress and stay).
SYG_WORKTREE_BACKUP_DIR="$T/bk37" "$TOOL" --repo "$SW37" --apply-hold "$PLAN_P37" \
  --only "$SW37W/wt37live" --only "$SW37W/wt37done" --only "$SW37W/wt37rew" >/dev/null 2>&1; rc_p37a=$?
sha_sw37=$(printf '%s\0%s' "$SW37" "$SW37W/wt37done" | sha256sum | cut -c1-8)
shopt -s nullglob
bk37_dirs=("$T/bk37"/*/"sweep37--wt37done--$sha_sw37")
shopt -u nullglob
BK37=${bk37_dirs[0]:-}
GOOD37=$(sed -n 's/^\([0-9a-f]*\) refs\/bisect\/good-.*$/\1/p' "$BK37/changes.txt" 2>/dev/null)
restore_p37=''
git clone -q "$T/sweep37-origin.git" "$T/p37-clone" 2>/dev/null && [ -d "$T/p37-clone" ] || bad "P37 setup: clone p37-clone"
if [ "$rc_p37a" -eq 0 ] && [ ! -e "$SW37W/wt37done" ] && [ -f "$BK37/reflog.pack" ] \
  && _pipe_out=$(sed -n '/^=== Per-worktree refs (refs\/worktree\/\*, refs\/bisect\/\*, refs\/rewritten\/\*) ===$/,/^===/p' "$BK37/changes.txt") \
  && grep -qx "$DONE37 refs/bisect/bad" <<<"$_pipe_out" \
  && grep -q "^$GOOD37 refs/bisect/good-" <<<"$_pipe_out" \
  && restore_p37=$(grep '^  git -C .* update-ref refs/seyag-restored/.*bisect/bad ' "$BK37/README.txt") \
  && eval "$restore_p37" \
  && [ "$(git -C "$SW37" rev-parse -q --verify "refs/seyag-restored/$PLAN_P37/bisect/bad" 2>/dev/null)" = "$DONE37" ] \
  && ! git -C "$SW37" rev-parse -q --verify refs/bisect/bad >/dev/null 2>&1 \
  && ! grep -qE 'update-ref refs/(worktree|bisect|rewritten)/' "$BK37/README.txt" \
  && git -C "$T/p37-clone" index-pack --stdin --fix-thin < "$BK37/reflog.pack" >/dev/null 2>&1 \
  && git -C "$T/p37-clone" cat-file -e "$DONE37^{commit}" 2>/dev/null; then
  ok "P37(iv): --apply-hold backs up wt37done, lists both refs/bisect refs in changes.txt, and the README's update-ref line restores refs/bisect/bad as refs/seyag-restored/<plan>/bisect/bad (no verbatim refs/bisect/bad, and no update-ref line names a verbatim per-worktree ref), the bad tip into a scratch clone"
else
  bad "P37(iv): bisect backup (rc=$rc_p37a, dir='$BK37', good='$GOOD37', cmd='$restore_p37', got='$(git -C "$SW37" rev-parse -q --verify "refs/seyag-restored/$PLAN_P37/bisect/bad" 2>/dev/null)', want='$DONE37')"
fi

}
phase_58
phase_59() {
local SW38
# P38 batch-fallback seam: SYG_WORKTREE_STATE_BATCH_FAIL=1 skips tree_state_sha's hash-object
# batch child (batch_ok=false, rc_batch=1), forcing each at-risk file to hash per file; the
# plan id must equal the per-file reference formula (true content, not a vacuous batch) with
# the batch sentinel flipped, and differ from the healthy-batch id of the same tree.
mk_repo sweep38 && [ -d "$T/sweep38" ] || bad "P38 setup: mk_repo sweep38"
SW38="$T/sweep38"
WT38="$SW38/.claude/worktrees/wt38"
add_tree sweep38 wt38 && [ -d "$WT38" ] || bad "P38 setup: add_tree wt38"
echo f1 > "$WT38/u1.txt" && echo f2 > "$WT38/u2.txt" \
  && [ -f "$WT38/u1.txt" ] && [ -f "$WT38/u2.txt" ] || bad "P38 setup: u1.txt u2.txt"
PLAN_P38_SEAM=$(SYG_WORKTREE_STATE_BATCH_FAIL=1 "$TOOL" --repo "$SW38" --json 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")')
PLAN_P38_NORM=$("$TOOL" --repo "$SW38" --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")')
if [ -n "$PLAN_P38_SEAM" ] && [ "$PLAN_P38_SEAM" = "$(ref_plan_p38 '1:1')" ] \
  && [ -n "$PLAN_P38_NORM" ] && [ "$PLAN_P38_NORM" = "$(ref_plan_p38 '0:0')" ] \
  && [ "$PLAN_P38_SEAM" != "$PLAN_P38_NORM" ]; then
  ok "P38: with the batch failed, the hold plan still matches the per-file formula (batch=1:1) and differs from the healthy-batch id ($PLAN_P38_NORM)"
else
  bad "P38: batch fallback (seam='$PLAN_P38_SEAM' want '$(ref_plan_p38 '1:1')', norm='$PLAN_P38_NORM' want '$(ref_plan_p38 '0:0')')"
fi

}
phase_59
phase_60() {
local WT38B p38b ref_state_38b_pf
# P38b real-failure family: a fake git first on PATH proxies every call to real git, but for
# the one tree_state_sha call shape baked into SHIM38B_MATCH it emits the real output
# byte-for-byte and exits 42 — so the poisoned run's stream differs from the healthy one ONLY
# by the folded child rc (status / diff / diff --cached / for-each-ref / batch hash-object),
# or, for the per-file hash-object shape, by the rc plus the emptied hash that rc forces.
# Each variant's hold plan id must differ from the same tree's healthy id; the two hash-object
# variants exercise the real `else rc_batch=$?` / per-file failure branches (P38 above pins
# only the seam's skipping). Red-check: a tree_state_sha that dropped child rcs hashes the
# poisoned streams identically for the status/diff/diff --cached/for-each-ref variants, so
# their checks fail — the batch hash-object variant still differs on such a mutant, but via
# the batch_ok flip (a failed batch child zeroes the \001batch=<rc>:<0|1> ok bit and forces
# the per-file fallback), not via the rc in its own sentinel; the per-file variant is pinned
# by its rc-faithful formula below, which the mutant also misses.
mk_repo sweep38b && [ -d "$T/sweep38b" ] || bad "P38b setup: mk_repo sweep38b"
SW38B="$T/sweep38b"
WT38B="$SW38B/.claude/worktrees/wt38b"
add_tree sweep38b wt38b && [ -d "$WT38B" ] || bad "P38b setup: add_tree wt38b"
echo f1 > "$WT38B/u1.txt" && echo f2 > "$WT38B/u2.txt" \
  && echo nl > "$WT38B/"$'u\nnl.txt' \
  && [ -f "$WT38B/u1.txt" ] && [ -f "$WT38B/u2.txt" ] && [ -f "$WT38B/"$'u\nnl.txt' ] \
  || bad "P38b setup: untracked files (2 batchable, 1 newline-named)"
REAL_GIT=$(command -v git)
[ -n "$REAL_GIT" ] || bad "P38b setup: command -v git"
mkdir -p "$T/shim38b"
cat > "$T/shim38b/git" <<EOF
#!/bin/sh
# P38b: proxy to real git; for the one tree_state_sha call shape matched by
# SHIM38B_MATCH, emit the real output byte-for-byte and exit 42.
real='$REAL_GIT'
case " \$* " in
  *"\$SHIM38B_MATCH"*) ;;
  *) exec "\$real" "\$@" ;;
esac
tmp=\$(mktemp) || exit 1
"\$real" "\$@" >"\$tmp" 2>/dev/null
cat "\$tmp"
rm -f "\$tmp"
exit 42
EOF
chmod +x "$T/shim38b/git"
PLAN_38B_OK=$("$TOOL" --repo "$SW38B" --json 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")')
[ -n "$PLAN_38B_OK" ] || bad "P38b setup: healthy hold plan id"
# the fragments match tree_state_sha's call shapes, never the judge's (status: --ignored
# bare vs the judge's --no-renames --ignored=matching; diff: --binary vs --name-only;
# for-each-ref: the two-field format vs the judge's three-field one). NOT unique by shape
# alone, though: regen_verdict's `hash-object --no-filters --` call and backup_tree's
# `diff --binary HEAD` / two-field for-each-ref are byte-identical to tree_state_sha's.
# Uniqueness today rests on --json never invoking backup_tree (an apply-path function) and
# sweep38b holding no regenerable or ignored entries (so regen_verdict never runs) — a
# fixture edit adding either must re-check every fragment here.
check38b 'git status'                     ' status --porcelain=v1 -z --ignored '
check38b 'git diff'                       ' diff --binary HEAD '
check38b 'git diff --cached'              ' diff --binary --cached HEAD '
check38b 'git for-each-ref'               'for-each-ref --format=%(objectname) %(refname) refs/worktree/'
check38b 'batch hash-object --stdin-paths' ' hash-object --no-filters --stdin-paths'

# the per-file shape empties the hash on its nonzero rc, so this variant also pins the exact
# rc-faithful stream: the newline-named file's hash is empty and its hash sentinel is 42
plan_38b_pf=$(fail_plan ' hash-object --no-filters -- ')
ref_state_38b_pf=$(
  {
    printf '\001atrisk=%s\0' 0
    git -C "$WT38B" status --porcelain=v1 -z --ignored --untracked-files=all; rc38b=$?
    printf '\001status=%s\0' "$rc38b"
    git -C "$WT38B" diff --binary HEAD; rc38b=$?
    printf '\001diff=%s\0' "$rc38b"
    git -C "$WT38B" diff --binary --cached HEAD; rc38b=$?
    printf '\001diffcached=%s\0' "$rc38b"
    printf '\001batch=%s\0' "0:0"  # u1.txt and u2.txt still batch healthy
    for p38b in $'u\nnl.txt' u1.txt u2.txt; do
      rc38b=0
      if [ "$p38b" = $'u\nnl.txt' ]; then
        h38b=""; rc38b=42
      else
        h38b=$(git -C "$WT38B" hash-object --no-filters -- "$p38b") || rc38b=$?
      fi
      printf '%s\0%s\0' "$p38b" "${h38b:-}"
      printf '\001hash=%s\0' "$rc38b"
    done
    git -C "$WT38B" for-each-ref --format='%(objectname) %(refname)' refs/worktree/ refs/bisect/ refs/rewritten/; rc38b=$?
    printf '\001foreachref=%s\0' "$rc38b"
  } | sha256sum | cut -d' ' -f1
)
head38b=$(git -C "$WT38B" rev-parse HEAD)
reasons38b=$(printf '%s\n' \
  $'untracked-new\tu\nnl.txt is untracked and not on origin/main' \
  $'untracked-new\tu1.txt is untracked and not on origin/main' \
  $'untracked-new\tu2.txt is untracked and not on origin/main' \
  | LC_ALL=C sort)
ref_plan_38b_pf=$(printf '%s\0%s\0%s\0%s\0%s\0' "$WT38B" "worktree-agent-wt38b" "$head38b" "$reasons38b" "$ref_state_38b_pf" | sha256sum | cut -c1-12)
if [ -n "$plan_38b_pf" ] && [ "$plan_38b_pf" != "$PLAN_38B_OK" ] && [ "$plan_38b_pf" = "$ref_plan_38b_pf" ]; then
  ok "P38b: per-file hash-object failing (rc 42, hash emptied) changes the plan id and matches the rc-faithful formula"
else
  bad "P38b: per-file hash-object (plan='$plan_38b_pf', formula='$ref_plan_38b_pf', healthy='$PLAN_38B_OK')"
fi

}
phase_60
phase_61() {
local SW39 WT39
# P39 refs/bisect non-commit tip (shape follows P31(iv)/(v), for the bisect namespace): a ref
# at a blob under refs/bisect/ HOLDs as bisect-refs-object — pinning the $ns-refs-object
# interpolation — names the object type, and the tree is never approvable (the backup packs
# commits only).
mk_repo sweep39 && [ -d "$T/sweep39" ] || bad "P39 setup: mk_repo sweep39"
SW39="$T/sweep39"
WT39="$SW39/.claude/worktrees/wt39blob"
add_tree sweep39 wt39blob && [ -d "$WT39" ] || bad "P39 setup: add_tree wt39blob"
blob_39=$(printf 'bisect blob payload\n' | git -C "$WT39" hash-object -w --stdin 2>/dev/null)
[ -n "$blob_39" ] && git -C "$WT39" update-ref refs/bisect/blobref "$blob_39" || bad "P39 setup: hash-object -w + update-ref refs/bisect/blobref"
[ "$(git -C "$WT39" for-each-ref --format='%(objecttype)' refs/bisect/blobref 2>/dev/null)" = blob ] || bad "P39 setup: blobref is not a blob"
J_P39=$("$TOOL" --repo "$SW39" --json); rc_p39=$?
want_p39="refs/bisect/blobref points at a blob; back it up by hand before removing the tree"
if [ "$rc_p39" -eq 0 ] && [ "$(verdict "$J_P39" wt39blob)" = "HOLD:bisect-refs-object" ] \
  && [ "$(approvable_of "$J_P39" wt39blob)" = "False" ] \
  && [ "$(reason_msg "$J_P39" wt39blob)" = "$want_p39" ]; then
  ok "P39: refs/bisect/blobref at a blob is HOLD:bisect-refs-object, names the object type ('points at a blob'), not approvable"
else
  bad "P39: bisect blob ref (rc=$rc_p39, verdict='$(verdict "$J_P39" wt39blob)', approvable='$(approvable_of "$J_P39" wt39blob)', reason='$(reason_msg "$J_P39" wt39blob)')"
fi

}
phase_61
phase_62() {
local SW40 SW40W
# P40 blast radius: a plan over an unmerged tree (um, 1 commit beyond base) and a dirty tree (dy)
# prints its tree list, and bare --apply-hold refuses while the commit-carrying tree is unnamed;
# a scoped id (--only) approves exactly the named trees.
mk_repo sweep40 && [ -d "$T/sweep40" ] || bad "P40 setup: mk_repo sweep40"
SW40="$T/sweep40"
SW40W="$SW40/.claude/worktrees"
add_tree sweep40 um && [ -d "$SW40W/um" ] || bad "P40 setup: add_tree um"
echo new > "$SW40W/um/c.txt" && git -C "$SW40W/um" add c.txt \
  && git -C "$SW40W/um" commit -qm "unique work" || bad "P40 setup: um commit"
UNM40=$(git -C "$SW40W/um" rev-list --count origin/main..worktree-agent-um 2>/dev/null)
[ "$UNM40" = 1 ] || bad "P40 setup: um has 1 commit beyond base (got $UNM40)"
add_tree sweep40 dy && [ -d "$SW40W/dy" ] || bad "P40 setup: add_tree dy"
echo mine > "$SW40W/dy/a.txt" || bad "P40 setup: dy dirty edit"
out_p40=$("$TOOL" --repo "$SW40"); rc_p40=$?
J_P40=$("$TOOL" --repo "$SW40" --json)
PLAN_P40=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["hold_plan"] or "")' "$J_P40")
[ -n "$PLAN_P40" ] || bad "P40 setup: PLAN_P40"
SUM40="hold plan $PLAN_P40 would remove 2 tree(s): .claude/worktrees/dy, .claude/worktrees/um"
if [ "$rc_p40" -eq 0 ] && grep -qxF "$SUM40" <<<"$out_p40" && grep -qx "hold plan: $PLAN_P40" <<<"$out_p40"; then
  ok "P40(i): dry run text prints the plan's tree list and the id: $SUM40"
else
  bad "P40(i): plan summary line (rc=$rc_p40)"; printf '%s\n' "$out_p40"
fi
if python3 -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["hold_plan_trees"] == [sys.argv[2] + "/.claude/worktrees/dy", sys.argv[2] + "/.claude/worktrees/um"], d["hold_plan_trees"]
cc = d["hold_plan_commit_carrying"]
assert len(cc) == 1 and cc[0]["path"] == sys.argv[2] + "/.claude/worktrees/um" \
  and cc[0]["commits"] == 1 and cc[0]["base"] == "origin/main", cc
' "$J_P40" "$SW40"; then
  ok "P40(i): JSON hold_plan_trees lists both trees and hold_plan_commit_carrying names um with 1 commit"
else
  bad "P40(i): JSON plan tree fields"; printf '%s\n' "$J_P40"
fi
err_p40b=$(SYG_WORKTREE_BACKUP_DIR="$T/bk40" "$TOOL" --repo "$SW40" --apply-hold "$PLAN_P40" 2>&1 >/dev/null); rc_p40b=$?
want_p40b="safe-worktree-clean: --apply-hold refused: plan $PLAN_P40 includes commit-carrying tree .claude/worktrees/um (1 commit(s) not on origin/main) — only on the owner's yes for that tree: re-run the dry run and apply with --only <tree>"
bk40_left=$(ls "$T/bk40" 2>/dev/null)
if [ "$rc_p40b" -eq 2 ] && [ "$err_p40b" = "$want_p40b" ] \
  && [ -d "$SW40W/um" ] && [ -d "$SW40W/dy" ] && [ -z "$bk40_left" ]; then
  ok "P40(ii): bare --apply-hold exits 2 with the naming-refusal line (um, 1 commit), removes nothing, writes no backup"
else
  bad "P40(ii): bare --apply-hold refusal (rc=$rc_p40b, um=$([ -d "$SW40W/um" ] && echo ok || echo gone), dy=$([ -d "$SW40W/dy" ] && echo ok || echo gone), err='$err_p40b')"
fi
err_p40c=$(SYG_WORKTREE_BACKUP_DIR="$T/bk40c" "$TOOL" --repo "$SW40" --apply-hold "$PLAN_P40" --only "$SW40W/dy" 2>&1 >/dev/null); rc_p40c=$?
if [ "$rc_p40c" -eq 2 ] && [ -d "$SW40W/um" ] && [ -d "$SW40W/dy" ] && grep -q 'hold plan changed' <<<"$err_p40c"; then
  ok "P40(iii): bare id with --only naming only the dirty tree exits 2 (the bare plan still spans um) and removes nothing"
else
  bad "P40(iii): bare id + --only dirty (rc=$rc_p40c, err='$err_p40c')"
fi
sout_p40=$("$TOOL" --repo "$SW40" --only "$SW40W/um" --only "$SW40W/dy")
SID_P40=$(sed -n 's/^hold plan: \([0-9a-f]\{12\}\)$/\1/p' <<<"$sout_p40")
# The scoped dry run names the same approvable set the bare dry run judged, so its id EQUALS
# the bare id; P40(iii) is what keeps a bare id from removing a tree a narrower scope didn't name.
[ -n "$SID_P40" ] && [ "$SID_P40" = "$PLAN_P40" ] \
  || bad "P40 setup: scoped id ($SID_P40) should equal the bare id over the same set ($PLAN_P40)"
if grep -qxF "hold plan $SID_P40 would remove 2 tree(s): .claude/worktrees/dy, .claude/worktrees/um" <<<"$sout_p40"; then
  ok "P40(iv): scoped dry run's summary line lists the named trees only"
else
  bad "P40(iv): scoped summary line"; printf '%s\n' "$sout_p40"
fi
out_p40a=$(SYG_WORKTREE_BACKUP_DIR="$T/bk40a" "$TOOL" --repo "$SW40" --apply-hold "$SID_P40" --only "$SW40W/um" --only "$SW40W/dy"); rc_p40a=$?
if [ "$rc_p40a" -eq 0 ] && [ ! -e "$SW40W/um" ] && [ ! -e "$SW40W/dy" ]; then
  ok "P40(v): scoped id over both trees applies with --only naming both, removing um and dy"
else
  bad "P40(v): scoped apply both (rc=$rc_p40a, um=$([ -e "$SW40W/um" ] && echo present || echo gone), dy=$([ -e "$SW40W/dy" ] && echo present || echo gone))"; printf '%s\n' "$out_p40a"
fi
}
phase_62
phase_63() {
local SW40B SW40BW
# P40(vi): a scoped id over only the commit-carrying tree approves just it; the dirty tree stays.
mk_repo sweep40b && [ -d "$T/sweep40b" ] || bad "P40(vi) setup: mk_repo sweep40b"
SW40B="$T/sweep40b"
SW40BW="$SW40B/.claude/worktrees"
add_tree sweep40b um2 && [ -d "$SW40BW/um2" ] || bad "P40(vi) setup: add_tree um2"
echo n2 > "$SW40BW/um2/c.txt" && git -C "$SW40BW/um2" add c.txt \
  && git -C "$SW40BW/um2" commit -qm "unique work 2" || bad "P40(vi) setup: um2 commit"
add_tree sweep40b dy2 && [ -d "$SW40BW/dy2" ] || bad "P40(vi) setup: add_tree dy2"
echo m2 > "$SW40BW/dy2/a.txt" || bad "P40(vi) setup: dy2 dirty edit"
SID_P40B=$(sed -n 's/^hold plan: \([0-9a-f]\{12\}\)$/\1/p' < <("$TOOL" --repo "$SW40B" --only "$SW40BW/um2"))
[ -n "$SID_P40B" ] || bad "P40(vi) setup: scoped id over um2"
SYG_WORKTREE_BACKUP_DIR="$T/bk40b" "$TOOL" --repo "$SW40B" --apply-hold "$SID_P40B" --only "$SW40BW/um2" >/dev/null; rc_p40ba=$?
if [ "$rc_p40ba" -eq 0 ] && [ ! -e "$SW40BW/um2" ] && [ -d "$SW40BW/dy2" ] && [ "$(cat "$SW40BW/dy2/a.txt")" = m2 ]; then
  ok "P40(vi): scoped id over the commit-carrying tree alone applies with --only naming it; the dirty tree stays"
else
  bad "P40(vi): scoped apply um2 only (rc=$rc_p40ba, um2=$([ -e "$SW40BW/um2" ] && echo present || echo gone), dy2=$([ -e "$SW40BW/dy2" ] && echo present || echo gone))"
fi

}
phase_63
phase_64() {
local SW41 SW41W t41
# P41 summary truncation: four approvable dirty trees -> text lists 3 and "… +1 more"; JSON lists all four.
mk_repo sweep41 && [ -d "$T/sweep41" ] || bad "P41 setup: mk_repo sweep41"
SW41="$T/sweep41"
SW41W="$SW41/.claude/worktrees"
for t41 in ta tb tc td; do
  add_tree sweep41 "$t41" && echo x > "$SW41W/$t41/a.txt" && [ -d "$SW41W/$t41" ] || bad "P41 setup: tree $t41"
done
out_p41=$("$TOOL" --repo "$SW41"); rc_p41=$?
PLAN_P41=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW41" --json))
SUM41="hold plan $PLAN_P41 would remove 4 tree(s): .claude/worktrees/ta, .claude/worktrees/tb, .claude/worktrees/tc, … +1 more"
if [ "$rc_p41" -eq 0 ] && grep -qxF "$SUM41" <<<"$out_p41"; then
  ok "P41: summary line truncates at 3 with … +1 more: $SUM41"
else
  bad "P41: truncation line (rc=$rc_p41)"; printf '%s\n' "$out_p41"
fi
J_P41_TREES=$("$TOOL" --repo "$SW41" --json)
if python3 -c '
import json, sys
d = json.loads(sys.argv[1])
want = [sys.argv[2] + "/.claude/worktrees/" + n for n in ("ta", "tb", "tc", "td")]
assert d["hold_plan_trees"] == want, d["hold_plan_trees"]
' "$J_P41_TREES" "$SW41"; then
  ok "P41: JSON hold_plan_trees carries the full four-tree list"
else
  bad "P41: JSON full tree list"; printf '%s\n' "$J_P41_TREES"
fi

}
phase_64
phase_65() {
# P42 sweep blast radius: repo A holds an unmerged tree (ua), repo B a dirty tree (ub); the sweep
# id's tree list spans both repos, a bare sweep apply refuses at the parent (nothing removed
# anywhere), and the per-repo --only flow is the approval path for the commit-carrying tree.
mk_repo sweep42a && mk_repo sweep42b && [ -d "$T/sweep42a" ] && [ -d "$T/sweep42b" ] || bad "P42 setup: mk_repo sweep42a/b"
SW42A="$T/sweep42a"
SW42B="$T/sweep42b"
SW42AW="$SW42A/.claude/worktrees"
SW42BW="$SW42B/.claude/worktrees"
add_tree sweep42a ua && [ -d "$SW42AW/ua" ] || bad "P42 setup: add_tree ua"
echo new > "$SW42AW/ua/c.txt" && git -C "$SW42AW/ua" add c.txt \
  && git -C "$SW42AW/ua" commit -qm "unique sweep work" || bad "P42 setup: ua commit"
add_tree sweep42b ub && [ -d "$SW42BW/ub" ] || bad "P42 setup: add_tree ub"
echo mine > "$SW42BW/ub/a.txt" || bad "P42 setup: ub dirty edit"
out_p42=$("$TOOL" --repo "$SW42A" --repo "$SW42B"); rc_p42=$?
SWEEP_P42=$(sed -n 's/^sweep plan: \([0-9a-f]\{12\}\)$/\1/p' <<<"$out_p42")
[ -n "$SWEEP_P42" ] || bad "P42 setup: sweep plan id (rc=$rc_p42)"
SUM_P42="sweep plan $SWEEP_P42 would remove 2 tree(s): $SW42A/.claude/worktrees/ua, $SW42B/.claude/worktrees/ub"
if [ "$rc_p42" -eq 0 ] && grep -qxF "$SUM_P42" <<<"$out_p42"; then
  ok "P42(i): sweep dry run prints the sweep plan's full cross-repo tree list"
else
  bad "P42(i): sweep summary line (rc=$rc_p42)"; printf '%s\n' "$out_p42"
fi
J_P42=$("$TOOL" --repo "$SW42A" --repo "$SW42B" --json)
if python3 -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["sweep_plan_trees"] == [sys.argv[2] + "/.claude/worktrees/ua", sys.argv[3] + "/.claude/worktrees/ub"], d["sweep_plan_trees"]
cc = d["sweep_plan_commit_carrying"]
assert len(cc) == 1 and cc[0]["path"] == sys.argv[2] + "/.claude/worktrees/ua" and cc[0]["commits"] == 1, cc
' "$J_P42" "$SW42A" "$SW42B"; then
  ok "P42(i): JSON sweep_plan_trees spans both repos and sweep_plan_commit_carrying names ua"
else
  bad "P42(i): JSON sweep tree fields"; printf '%s\n' "$J_P42"
fi
err_p42a=$(SYG_WORKTREE_BACKUP_DIR="$T/bk42" "$TOOL" --repo "$SW42A" --repo "$SW42B" --apply-hold "$SWEEP_P42" 2>&1 >/dev/null); rc_p42a=$?
want_p42a="safe-worktree-clean: --apply-hold refused: plan $SWEEP_P42 includes commit-carrying tree $SW42A/.claude/worktrees/ua (1 commit(s) not on origin/main) — only on the owner's yes for that tree: re-run the dry run and apply with --only <tree>"
bk42_left=$(ls "$T/bk42" 2>/dev/null)
if [ "$rc_p42a" -eq 2 ] && [ "$err_p42a" = "$want_p42a" ] \
  && [ -d "$SW42AW/ua" ] && [ -d "$SW42BW/ub" ] && [ -z "$bk42_left" ]; then
  ok "P42(ii): bare sweep id refuses at the parent with the repo-prefixed refusal line; nothing removed anywhere"
else
  bad "P42(ii): sweep refusal (rc=$rc_p42a, ua=$([ -d "$SW42AW/ua" ] && echo ok || echo gone), ub=$([ -d "$SW42BW/ub" ] && echo ok || echo gone), err='$err_p42a')"
fi
}
phase_65
phase_66() {
# P42(iii): the per-repo --only flow approves the commit-carrying tree.
SID_P42=$(sed -n 's/^hold plan: \([0-9a-f]\{12\}\)$/\1/p' < <("$TOOL" --repo "$SW42A" --only "$SW42AW/ua"))
[ -n "$SID_P42" ] || bad "P42 setup: scoped id over ua"
SYG_WORKTREE_BACKUP_DIR="$T/bk42a" "$TOOL" --repo "$SW42A" --apply-hold "$SID_P42" --only "$SW42AW/ua" >/dev/null; rc_p42a2=$?
if [ "$rc_p42a2" -eq 0 ] && [ ! -e "$SW42AW/ua" ] && [ -d "$SW42BW/ub" ]; then
  ok "P42(iii): per-repo scoped id applies ua; repo B untouched"
else
  bad "P42(iii): per-repo --only apply (rc=$rc_p42a2, ua=$([ -e "$SW42AW/ua" ] && echo present || echo gone), ub=$([ -d "$SW42BW/ub" ] && echo ok || echo gone))"
fi
}
phase_66
phase_67() {
# P42(iv): repo B's dirty-only plan has no commit-carrying tree; the bare id applies.
PLAN_P42B=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW42B" --json))
[ -n "$PLAN_P42B" ] || bad "P42 setup: repo B plan id"
SYG_WORKTREE_BACKUP_DIR="$T/bk42b" "$TOOL" --repo "$SW42B" --apply-hold "$PLAN_P42B" >/dev/null; rc_p42b=$?
if [ "$rc_p42b" -eq 0 ] && [ ! -e "$SW42BW/ub" ]; then
  ok "P42(iv): a plan with no commit-carrying tree still applies bare"
else
  bad "P42(iv): dirty-only bare apply (rc=$rc_p42b, ub=$([ -e "$SW42BW/ub" ] && echo present || echo gone))"
fi

}
phase_67
phase_68() {
local SW43 SW43B SW43BW SW43W
# P43 scoped id staleness: a scoped id invalidates when a NAMED tree changes (hold plan changed,
# nothing removed) but NOT when an unrelated tree outside the named set changes (apply still runs).
mk_repo sweep43 && [ -d "$T/sweep43" ] || bad "P43 setup: mk_repo sweep43"
SW43="$T/sweep43"
SW43W="$SW43/.claude/worktrees"
add_tree sweep43 na && [ -d "$SW43W/na" ] || bad "P43 setup: add_tree na"
add_tree sweep43 nb && [ -d "$SW43W/nb" ] || bad "P43 setup: add_tree nb"
echo a > "$SW43W/na/a.txt" && echo b > "$SW43W/nb/a.txt" \
  && [ -f "$SW43W/na/a.txt" ] && [ -f "$SW43W/nb/a.txt" ] || bad "P43 setup: dirty edits"
SID_P43=$(sed -n 's/^hold plan: \([0-9a-f]\{12\}\)$/\1/p' < <("$TOOL" --repo "$SW43" --only "$SW43W/na"))
[ -n "$SID_P43" ] || bad "P43 setup: scoped id over na"
echo drift > "$SW43W/nb/extra.txt" && [ -f "$SW43W/nb/extra.txt" ] || bad "P43 setup: touch unrelated nb"
out_p43=$(SYG_WORKTREE_BACKUP_DIR="$T/bk43" "$TOOL" --repo "$SW43" --apply-hold "$SID_P43" --only "$SW43W/na"); rc_p43=$?
if [ "$rc_p43" -eq 0 ] && [ ! -e "$SW43W/na" ] && [ -d "$SW43W/nb" ] && [ -f "$SW43W/nb/extra.txt" ]; then
  ok "P43(i): an unrelated tree changing between dry run and apply does NOT invalidate the scoped id (na removed, nb kept with its drift)"
else
  bad "P43(i): unrelated-tree change (rc=$rc_p43, na=$([ -e "$SW43W/na" ] && echo present || echo gone), nb=$([ -d "$SW43W/nb" ] && echo ok || echo gone))"; printf '%s\n' "$out_p43"
fi
mk_repo sweep43b && [ -d "$T/sweep43b" ] || bad "P43(ii) setup: mk_repo sweep43b"
SW43B="$T/sweep43b"
SW43BW="$SW43B/.claude/worktrees"
add_tree sweep43b nc && [ -d "$SW43BW/nc" ] || bad "P43(ii) setup: add_tree nc"
echo c > "$SW43BW/nc/a.txt" && [ -f "$SW43BW/nc/a.txt" ] || bad "P43(ii) setup: dirty edit"
SID_P43B=$(sed -n 's/^hold plan: \([0-9a-f]\{12\}\)$/\1/p' < <("$TOOL" --repo "$SW43B" --only "$SW43BW/nc"))
[ -n "$SID_P43B" ] || bad "P43(ii) setup: scoped id over nc"
echo extra > "$SW43BW/nc/extra.txt" && [ -f "$SW43BW/nc/extra.txt" ] || bad "P43(ii) setup: touch named nc"
err_p43b=$(SYG_WORKTREE_BACKUP_DIR="$T/bk43b" "$TOOL" --repo "$SW43B" --apply-hold "$SID_P43B" --only "$SW43BW/nc" 2>&1 >/dev/null); rc_p43b=$?
if [ "$rc_p43b" -eq 2 ] && [ -d "$SW43BW/nc" ] && grep -q 'hold plan changed' <<<"$err_p43b"; then
  ok "P43(ii): a NAMED tree changing between dry run and apply invalidates the scoped id (rc 2, tree kept)"
else
  bad "P43(ii): named-tree change (rc=$rc_p43b, err='$err_p43b')"
fi

}
phase_68
phase_69() {
local SW42C SW42D t42
# P42(v): the sweep summary line aggregates a truncated child line: repo C holds four approvable
# dirty trees (its own summary truncates at three), repo D one; the sweep line totals five,
# shows C's first three, and counts the rest as "… +2 more".
mk_repo sweep42c && mk_repo sweep42d && [ -d "$T/sweep42c" ] && [ -d "$T/sweep42d" ] || bad "P42(v) setup: mk_repo sweep42c/d"
SW42C="$T/sweep42c"
SW42D="$T/sweep42d"
for t42 in ta tb tc td; do
  add_tree sweep42c "$t42" && echo x > "$SW42C/.claude/worktrees/$t42/a.txt" \
    && [ -d "$SW42C/.claude/worktrees/$t42" ] || bad "P42(v) setup: tree $t42"
done
add_tree sweep42d te && echo y > "$SW42D/.claude/worktrees/te/a.txt" \
  && [ -d "$SW42D/.claude/worktrees/te" ] || bad "P42(v) setup: tree te"
out_p42v=$("$TOOL" --repo "$SW42C" --repo "$SW42D"); rc_p42v=$?
SWEEP_P42V=$(sed -n 's/^sweep plan: \([0-9a-f]\{12\}\)$/\1/p' <<<"$out_p42v")
SUM_P42V="sweep plan $SWEEP_P42V would remove 5 tree(s): $SW42C/.claude/worktrees/ta, $SW42C/.claude/worktrees/tb, $SW42C/.claude/worktrees/tc, … +2 more"
if [ "$rc_p42v" -eq 0 ] && [ -n "$SWEEP_P42V" ] && grep -qxF "$SUM_P42V" <<<"$out_p42v"; then
  ok "P42(v): sweep summary aggregates the truncated child line and totals 5 with … +2 more"
else
  bad "P42(v): sweep summary aggregation (rc=$rc_p42v, id='$SWEEP_P42V')"; printf '%s\n' "$out_p42v"
fi

}
phase_69
phase_70() {
local SW44 SW44W
# P44 --json refusal: the bare-id naming refusal under --json fires on stderr with exit 2 and
# the stdout stays clean of the refusal text (empty here: the refusal precedes any JSON output).
mk_repo sweep44 && [ -d "$T/sweep44" ] || bad "P44 setup: mk_repo sweep44"
SW44="$T/sweep44"
SW44W="$SW44/.claude/worktrees"
add_tree sweep44 uj && [ -d "$SW44W/uj" ] || bad "P44 setup: add_tree uj"
echo n44 > "$SW44W/uj/n.txt" && git -C "$SW44W/uj" add n.txt \
  && git -C "$SW44W/uj" commit -qm "p44 work" && [ -d "$SW44W/uj" ] || bad "P44 setup: uj commit"
PLAN_P44=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW44" --json))
[ -n "$PLAN_P44" ] || bad "P44 setup: PLAN_P44"
out_p44r=$(SYG_WORKTREE_BACKUP_DIR="$T/bk44" "$TOOL" --repo "$SW44" --apply-hold "$PLAN_P44" --json 2>"$T/p44.err"); rc_p44r=$?
err_p44r=$(cat "$T/p44.err")
want_p44r="safe-worktree-clean: --apply-hold refused: plan $PLAN_P44 includes commit-carrying tree .claude/worktrees/uj (1 commit(s) not on origin/main) — only on the owner's yes for that tree: re-run the dry run and apply with --only <tree>"
bk44_left=$(ls "$T/bk44" 2>/dev/null)
if [ "$rc_p44r" -eq 2 ] && [ "$err_p44r" = "$want_p44r" ] \
  && [ -z "$out_p44r" ] \
  && [ -d "$SW44W/uj" ] && [ -z "$bk44_left" ]; then
  ok "P44: --json bare --apply-hold refusal fires on stderr with exit 2 and stdout stays clean"
else
  bad "P44: --json refusal (rc=$rc_p44r, uj=$([ -d "$SW44W/uj" ] && echo ok || echo gone), bk44='$bk44_left', out='${out_p44r:0:120}', err='$err_p44r')"
fi

}
phase_70
phase_71() {
local SW45 SW45W
# P45 count honesty: a git shim that fails `rev-list --count` must not print a real-looking 0 —
# the refusal line's count is "?" (plan id, refusal set and exit codes unchanged).
# The shim fails EVERY `rev-list --count`, so the classifier must never start using that form
# for anything but the refusal count; if it does, this probe's plan id would stop matching.
REAL_GIT=$(command -v git)
mkdir -p "$T/shimcc" && [ -n "$REAL_GIT" ] || bad "P45 setup: shimcc dir"
cat > "$T/shimcc/git" <<EOF
#!/bin/bash
case " \$* " in
  *" rev-list --count "*) exit 1 ;;
esac
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$T/shimcc/git" && [ -x "$T/shimcc/git" ] || bad "P45 setup: chmod git shim"
mk_repo sweep45 && [ -d "$T/sweep45" ] || bad "P45 setup: mk_repo sweep45"
SW45="$T/sweep45"
SW45W="$SW45/.claude/worktrees"
add_tree sweep45 uk && [ -d "$SW45W/uk" ] || bad "P45 setup: add_tree uk"
echo n45 > "$SW45W/uk/n.txt" && git -C "$SW45W/uk" add n.txt \
  && git -C "$SW45W/uk" commit -qm "p45 work" && [ -d "$SW45W/uk" ] || bad "P45 setup: uk commit"
PLAN_P45=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW45" --json))
[ -n "$PLAN_P45" ] || bad "P45 setup: PLAN_P45"
err_p45=$(PATH="$T/shimcc:$PATH" SYG_WORKTREE_BACKUP_DIR="$T/bk45" "$TOOL" --repo "$SW45" --apply-hold "$PLAN_P45" 2>&1 >/dev/null); rc_p45=$?
want_p45="safe-worktree-clean: --apply-hold refused: plan $PLAN_P45 includes commit-carrying tree .claude/worktrees/uk (? commit(s) not on origin/main) — only on the owner's yes for that tree: re-run the dry run and apply with --only <tree>"
bk45_left=$(ls "$T/bk45" 2>/dev/null)
if [ "$rc_p45" -eq 2 ] && [ "$err_p45" = "$want_p45" ] \
  && [ -d "$SW45W/uk" ] && [ -z "$bk45_left" ]; then
  ok "P45: a failed rev-list --count prints ? in the refusal count, still refusing with exit 2"
else
  bad "P45: ? count on rev-list failure (rc=$rc_p45, uk=$([ -d "$SW45W/uk" ] && echo ok || echo gone), bk45='$bk45_left', err='$err_p45')"
fi

}
phase_71
# P46 sweep-parent ref-only suffix: the sweep parent's python emitter must carry the same
# reason-aware count form as the per-repo one — repo A holds a worktree-refs tree built like
phase_73() {
local SW46A SW46AW SW46B SW46BW
# P31's wt31k (branch even with the base, an orphan commit only in refs/worktree/keep), repo B
# one sweep-legal tree; the bare sweep id refuses at the parent with the suffixed line.
mk_repo sweep46a && mk_repo sweep46b \
  && [ -d "$T/sweep46a" ] && [ -d "$T/sweep46b" ] || bad "P46 setup: mk_repo sweep46a/b"
SW46A="$T/sweep46a"
SW46AW="$SW46A/.claude/worktrees"
SW46B="$T/sweep46b"
SW46BW="$SW46B/.claude/worktrees"
add_tree sweep46a wt46k && [ -d "$SW46AW/wt46k" ] || bad "P46 setup: add_tree wt46k"
tree_46=$(git -C "$SW46AW/wt46k" rev-parse 'HEAD^{tree}' 2>/dev/null)
C_P46=$(git -C "$SW46AW/wt46k" commit-tree "$tree_46" -p HEAD -m keep46 2>/dev/null)
[ -n "$C_P46" ] && git -C "$SW46AW/wt46k" update-ref refs/worktree/keep "$C_P46" \
  || bad "P46 setup: commit-tree + update-ref keep46"
add_tree sweep46b ub46 && echo mine > "$SW46BW/ub46/a.txt" \
  && [ -d "$SW46BW/ub46" ] || bad "P46 setup: add_tree ub46"
out_p46=$("$TOOL" --repo "$SW46A" --repo "$SW46B"); rc_p46d=$?
SWEEP_P46=$(sed -n 's/^sweep plan: \([0-9a-f]\{12\}\)$/\1/p' <<<"$out_p46")
[ "$rc_p46d" -eq 0 ] && [ -n "$SWEEP_P46" ] || bad "P46 setup: sweep plan id (rc=$rc_p46d)"
err_p46=$(SYG_WORKTREE_BACKUP_DIR="$T/bk46" "$TOOL" --repo "$SW46A" --repo "$SW46B" --apply-hold "$SWEEP_P46" 2>&1 >/dev/null); rc_p46r=$?
want_p46="safe-worktree-clean: --apply-hold refused: plan $SWEEP_P46 includes commit-carrying tree $SW46A/.claude/worktrees/wt46k (0 branch commit(s) not on origin/main; per-worktree refs hold more) — only on the owner's yes for that tree: re-run the dry run and apply with --only <tree>"
bk46_left=$(ls "$T/bk46" 2>/dev/null)
if [ "$rc_p46r" -eq 2 ] && [ "$err_p46" = "$want_p46" ] \
  && [ -d "$SW46AW/wt46k" ] && [ -d "$SW46BW/ub46" ] && [ -z "$bk46_left" ]; then
  ok "P46: bare sweep id refuses the worktree-refs tree at the parent with the reason-aware 0-branch-count line; nothing removed anywhere"
else
  bad "P46: sweep-parent ref-only suffix line (rc=$rc_p46r, wt46k=$([ -d "$SW46AW/wt46k" ] && echo ok || echo gone), ub46=$([ -d "$SW46BW/ub46" ] && echo ok || echo gone), bk46='$bk46_left', err='$err_p46')"
fi

# P47 config.toml loader: with SYG_WORKTREE_BRANCH_RE unset and $XDG_CONFIG_HOME/seyag/config.toml
# setting syg_worktree_branch_re = "^feat-", a tree on branch feat-x is not held as branch-name.
local SW47 XDG47 out_p47 out_p47b
mk_repo cfg47 && [ -d "$T/cfg47" ] || bad "P47 setup: mk_repo cfg47"
SW47="$T/cfg47"
add_tree cfg47 fx origin/main feat-x && [ -d "$SW47/.claude/worktrees/fx" ] || bad "P47 setup: add_tree fx"
XDG47="$T/xdg47"
mkdir -p "$XDG47/seyag"
printf 'syg_worktree_branch_re = "^feat-"\n' > "$XDG47/seyag/config.toml"
out_p47=$(env -u SYG_WORKTREE_BRANCH_RE XDG_CONFIG_HOME="$XDG47" CLAUDE_PROJECT_DIR="$SW47" "$TOOL" --repo "$SW47" --json)
expect "$out_p47" fx SAFE "P47: config.toml syg_worktree_branch_re = ^feat- accepts feat-x without branch-name HOLD"

# P47b project .claude/seyag.toml refusal: syg_worktree_branch_re in CLAUDE_PROJECT_DIR/.claude/seyag.toml
# is refused from project scope, so feat-x is still reported branch-name.
mkdir -p "$SW47/.claude" "$T/xdg47-none"
printf 'syg_worktree_branch_re = "^feat-"\n' > "$SW47/.claude/seyag.toml"
out_p47b=$(env -u SYG_WORKTREE_BRANCH_RE XDG_CONFIG_HOME="$T/xdg47-none" CLAUDE_PROJECT_DIR="$SW47" "$TOOL" --repo "$SW47" --json 2>/dev/null)
expect "$out_p47b" fx HOLD:branch-name "P47b: project .claude/seyag.toml syg_worktree_branch_re refused; feat-x still held as branch-name"

}
phase_73
exit $fail
