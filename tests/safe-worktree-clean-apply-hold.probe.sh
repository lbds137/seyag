#!/bin/bash
# Multi-repo sweep and --apply-hold backup/removal checks (P1-P20, except P11) for bin/safe-worktree-clean.
# The other three files, split from this probe for parallel runs: hold-refs (P11, P21-P34: backup races,
# volatile roots, reflogs, per-worktree refs, batch hashing), blast-radius (P35-P47b: sweep parity, ref
# namespaces, batch fallback, blast-radius refusals, scoped ids), eligible (PM1-PM10, L7, P48: pr-merged
# resolution and --apply-eligible). The single-repo checks live in tests/safe-worktree-clean.probe.sh;
# the fixture and shared helpers in tests/safe-worktree-clean-fixture.sh.
# Usage: tests/safe-worktree-clean-apply-hold.probe.sh   (from anywhere)

REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/safe-worktree-clean-fixture.sh
. "$REPO_TESTS/safe-worktree-clean-fixture.sh" || { echo "FAIL: cannot source tests/safe-worktree-clean-fixture.sh"; exit 1; }

# --- Multi-repo sweep and --apply-hold backup/removal (P1-P20, except P11). ---

phase_17() {
local BUSY_PID
# P1 dry run: sweepone with fine (SAFE), held (commit + dirty + untracked + notes.log + __pycache__/x.pyc), busy (live cwd).
mk_repo sweepone && [ -d "$T/sweepone" ] || bad "P1 setup: mk_repo sweepone"
SW1="$T/sweepone"
SW1W="$SW1/.claude/worktrees"
add_tree sweepone fine && [ -d "$SW1W/fine" ] || bad "P1 setup: add_tree fine"
add_tree sweepone held && [ -d "$SW1W/held" ] || bad "P1 setup: add_tree held"
echo committed > "$SW1W/held/committed.txt" \
  && git -C "$SW1W/held" add committed.txt \
  && git -C "$SW1W/held" commit -qm "held work" \
  || bad "P1 setup: held commit"
HELD_SHA=$(git -C "$SW1W/held" rev-parse HEAD 2>/dev/null)
[ -n "$HELD_SHA" ] || bad "P1 setup: HELD_SHA"
echo dirty-edit > "$SW1W/held/a.txt" && [ -f "$SW1W/held/a.txt" ] || bad "P1 setup: dirty edit"
echo untracked-item > "$SW1W/held/extra.txt" && [ -f "$SW1W/held/extra.txt" ] || bad "P1 setup: untracked extra.txt"
echo keep-log > "$SW1W/held/notes.log" && [ -f "$SW1W/held/notes.log" ] || bad "P1 setup: ignored notes.log"
mkdir -p "$SW1W/held/__pycache__" && echo pyc > "$SW1W/held/__pycache__/x.pyc" && [ -f "$SW1W/held/__pycache__/x.pyc" ] \
  || bad "P1 setup: ignored __pycache__/x.pyc"
add_tree sweepone busy && [ -d "$SW1W/busy" ] || bad "P1 setup: add_tree busy"
(cd "$SW1W/busy" && exec sleep 300) &
BUSY_PID=$!
PIDS+=("$BUSY_PID")
wait_exec "$BUSY_PID"
kill -0 "$BUSY_PID" 2>/dev/null || bad "P1 setup: busy sleep process"

J_P1=$("$TOOL" --repo "$SW1" --json); rc_p1j=$?
out_p1=$("$TOOL" --repo "$SW1"); rc_p1t=$?
expect "$J_P1" fine SAFE "P1: fine is SAFE"
expect "$J_P1" held HOLD:unmerged,dirty,untracked-new,ignored "P1: held has expected HOLD reasons"
expect "$J_P1" busy HOLD:live-cwd "P1: busy has HOLD:live-cwd"
if [ "$(approvable_of "$J_P1" fine)" = "False" ] && [ "$(approvable_of "$J_P1" held)" = "True" ]; then
  ok "P1: held is approvable and fine is not"
else
  bad "P1: fine/held approvable flags (fine=$(approvable_of "$J_P1" fine), held=$(approvable_of "$J_P1" held))"
fi
if [ "$rc_p1t" -eq 0 ] && [ "$(approvable_of "$J_P1" busy)" = "False" ] && ! grep -q 'approvable with --apply-hold: .*busy' <<<"$out_p1"; then
  ok "P1: busy is not approvable"
else
  bad "P1: busy should not be approvable (got $(approvable_of "$J_P1" busy))"
fi
PLAN_P1_JSON=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["hold_plan"] or "")' "$J_P1")
PLAN_P1_TXT=$(sed -n 's/^hold plan: \([0-9a-f]\{12\}\)$/\1/p' <<<"$out_p1")
if [ "$rc_p1j" -eq 0 ] && [ "$rc_p1t" -eq 0 ] && [ -n "$PLAN_P1_TXT" ] && [ "$PLAN_P1_TXT" = "$PLAN_P1_JSON" ] \
  && grep -qx '  approvable with --apply-hold: \.claude/worktrees/held' <<<"$out_p1"; then
  ok "P1: dry run text hold plan ($PLAN_P1_TXT) matches JSON hold_plan and lists held"
else
  bad "P1: dry run plan id (rc_j=$rc_p1j, rc_t=$rc_p1t, txt='$PLAN_P1_TXT', json='$PLAN_P1_JSON')"; printf '%s\n' "$out_p1"
fi
# TASK-94: held is commit-carrying, so the dry run prints a scoped dry run line (never an apply
# line the tool would refuse); running it verbatim prints the apply line with the same id.
want_p1s=$(printf 'scoped dry run first (the plan holds commit-carrying trees; the owner'\''s yes names each): safe-worktree-clean --repo %q --only %q' "$SW1" "$SW1W/held")
if grep -qxF "$want_p1s" <<<"$out_p1" && ! grep -q "^apply on the owner's yes" <<<"$out_p1"; then
  ok "P1: a commit-carrying plan prints the scoped dry run line, not an apply line (TASK-94)"
else
  bad "P1: scoped dry run line (want '$want_p1s')"; printf '%s\n' "$out_p1"
fi
line_p1s=$(grep -m1 '^scoped dry run first (' <<<"$out_p1")
out_p1s=$(PATH="$(dirname "$TOOL"):$PATH" eval "${line_p1s#*: }" 2>&1)
want_p1a=$(printf "apply on the owner's yes for plan %s: safe-worktree-clean --repo %q --only %q --apply-hold %s" "$PLAN_P1_JSON" "$SW1" "$SW1W/held" "$PLAN_P1_JSON")
if [ -n "$line_p1s" ] && grep -qxF "$want_p1a" <<<"$out_p1s"; then
  ok "P1: the printed scoped line runs verbatim and prints the apply line with the same id (TASK-94)"
else
  bad "P1: scoped line verbatim (line='$line_p1s', want '$want_p1a')"; printf '%s\n' "$out_p1s"
fi
want_p1r=$(printf 'remove the SAFE ones: safe-worktree-clean --repo %q --apply' "$SW1")
if grep -qxF "$want_p1r" <<<"$out_p1" && [ "$(grep -c '^remove the SAFE ones: ' <<<"$out_p1")" = 1 ]; then
  ok "P1: a dry run with a SAFE tree prints the remove-the-SAFE-ones line (TASK-94)"
else
  bad "P1: remove the SAFE ones line (want '$want_p1r')"; printf '%s\n' "$out_p1"
fi

}
phase_17
phase_18() {
# P2 wrong id: --apply-hold 000000000000 -> rc 2, stderr starts safe-worktree-clean: hold plan changed:, all three trees stay.
err_p2=$("$TOOL" --repo "$SW1" --apply-hold 000000000000 2>&1 >/dev/null); rc_p2=$?
if [ "$rc_p2" -eq 2 ] \
  && [[ $err_p2 == "safe-worktree-clean: hold plan changed: approved 000000000000, now $PLAN_P1_JSON; rerun the dry run and get a fresh yes"* ]] \
  && [ -d "$SW1W/fine" ] && [ -d "$SW1W/held" ] && [ -d "$SW1W/busy" ]; then
  ok "P2: wrong id exits 2 with hold plan changed message and leaves all three trees in place"
else
  bad "P2: wrong id (rc=$rc_p2, err='$err_p2', fine=$([ -d "$SW1W/fine" ] && echo ok || echo gone), held=$([ -d "$SW1W/held" ] && echo ok || echo gone))"
fi

}
phase_18
phase_19() {
# P3 stale id: add an untracked file in held, apply with old id -> rc 2, nothing removed; remove file again and re-read id.
echo drift > "$SW1W/held/drift.txt" && [ -f "$SW1W/held/drift.txt" ] || bad "P3 setup: create drift.txt"
err_p3=$("$TOOL" --repo "$SW1" --apply-hold "$PLAN_P1_JSON" 2>&1 >/dev/null); rc_p3=$?
if [ "$rc_p3" -eq 2 ] \
  && [[ $err_p3 == "safe-worktree-clean: hold plan changed: approved $PLAN_P1_JSON, now "* ]] \
  && [ -d "$SW1W/fine" ] && [ -d "$SW1W/held" ] && [ -d "$SW1W/busy" ]; then
  ok "P3: stale id after adding untracked file exits 2 and removes nothing"
else
  bad "P3: stale id (rc=$rc_p3, err='$err_p3')"
fi
rm "$SW1W/held/drift.txt" && [ ! -e "$SW1W/held/drift.txt" ] || bad "P3 setup: remove drift.txt"
PLAN_P3=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW1" --json))
if [ "$PLAN_P3" = "$PLAN_P1_JSON" ]; then
  ok "P3: removing drift.txt restores the original hold plan id ($PLAN_P3)"
else
  bad "P3: restored plan id got '$PLAN_P3', want '$PLAN_P1_JSON'"
fi

}
phase_19
phase_20() {
local bf bk_dirs modes_ok
# P4 apply: --apply-hold <id> with --only naming every tree (held is commit-carrying, so the bare
# id refuses; the approvable set is unchanged by the naming, so the id still matches PLAN_P3)
# -> rc 0; fine and held gone, branches deleted, busy present, backup verified.
out_p4=$(SYG_WORKTREE_BACKUP_DIR="$T/bk" "$TOOL" --repo "$SW1" --apply-hold="$PLAN_P3" \
  --only "$SW1W/fine" --only "$SW1W/held" --only "$SW1W/busy"); rc_p4=$?
if [ "$rc_p4" -eq 0 ] && [ ! -e "$SW1W/fine" ] && [ ! -e "$SW1W/held" ] && [ -d "$SW1W/busy" ] \
  && ! git -C "$SW1" rev-parse -q --verify refs/heads/worktree-agent-fine >/dev/null \
  && ! git -C "$SW1" rev-parse -q --verify refs/heads/worktree-agent-held >/dev/null \
  && git -C "$SW1" rev-parse -q --verify refs/heads/worktree-agent-busy >/dev/null \
  && grep -q "^backups: $T/bk/" <<<"$out_p4"; then
  ok "P4: --apply-hold removes fine and held and their branches, keeps busy, and prints backups dir"
else
  bad "P4: --apply-hold removal/branches (rc=$rc_p4, fine=$([ -e "$SW1W/fine" ] && echo present || echo gone), held=$([ -e "$SW1W/held" ] && echo present || echo gone), busy=$([ -d "$SW1W/busy" ] && echo present || echo gone))"; printf '%s\n' "$out_p4"
fi
shopt -s nullglob
bk_dirs=("$T/bk"/*/sweepone--held--[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f])
shopt -u nullglob
BK_HELD=${bk_dirs[0]:-}
if [ "${#bk_dirs[@]}" -eq 1 ] && [ -d "$BK_HELD" ] && [ "$(stat -c %a "$BK_HELD")" = 700 ]; then
  ok "P4: backup dir exists for held with mode 700"
else
  bad "P4: backup dir for held (count=${#bk_dirs[@]}, dir='$BK_HELD', mode=$(stat -c %a "$BK_HELD" 2>/dev/null))"
fi
modes_ok=true
for bf in tree.tgz branch.bundle uncommitted.patch changes.txt README.txt; do
  if [ ! -f "$BK_HELD/$bf" ] || [ "$(stat -c %a "$BK_HELD/$bf" 2>/dev/null)" != 600 ]; then
    modes_ok=false
    bad "P4: $bf missing or not mode 600 (got $(stat -c %a "$BK_HELD/$bf" 2>/dev/null))"
  fi
done
$modes_ok && ok "P4: tree.tgz, branch.bundle, uncommitted.patch, changes.txt, README.txt all mode 600"
tar_list=$(tar -tzf "$BK_HELD/tree.tgz" 2>/dev/null) || bad "P4: tar -tzf on the backup tree.tgz failed"
if grep -qx 'extra\.txt' <<<"$tar_list" && grep -qx 'notes\.log' <<<"$tar_list" && ! grep -qE '(^|/)\.git(/|$)' <<<"$tar_list"; then
  ok "P4: tree.tgz lists extra.txt and notes.log and omits .git"
else
  bad "P4: tree.tgz contents missing extra.txt or notes.log (list: $tar_list)"
fi
if ! grep -q '__pycache__' <<<"$tar_list"; then
  ok "P4: tree.tgz excludes __pycache__"
else
  bad "P4: tree.tgz includes __pycache__ (list: $tar_list)"
fi
git clone -q "$T/sweepone-origin.git" "$T/p4-scratch" 2>/dev/null && [ -d "$T/p4-scratch" ] || bad "P4 setup: clone scratch"
if git -C "$T/p4-scratch" fetch -q "$BK_HELD/branch.bundle" worktree-agent-held:worktree-agent-held 2>/dev/null \
  && [ "$(git -C "$T/p4-scratch" rev-parse worktree-agent-held 2>/dev/null)" = "$HELD_SHA" ]; then
  ok "P4: fetching branch.bundle into scratch repo yields worktree-agent-held at pre-removal HEAD"
else
  bad "P4: bundle fetch (got '$(git -C "$T/p4-scratch" rev-parse worktree-agent-held 2>/dev/null)', want '$HELD_SHA')"
fi
if grep -q 'a\.txt' "$BK_HELD/uncommitted.patch" && grep -q 'dirty-edit' "$BK_HELD/uncommitted.patch"; then
  ok "P4: uncommitted.patch names the dirty path a.txt"
else
  bad "P4: uncommitted.patch contents"
fi

}
phase_20
phase_21() {
local SW5 SW5W bk5_dirs
# P5 no commits beyond base: a tree with only an untracked new file -> apply removes it, no branch.bundle, changes.txt says no commits beyond.
mk_repo sweepnoc && [ -d "$T/sweepnoc" ] || bad "P5 setup: mk_repo sweepnoc"
SW5="$T/sweepnoc"
SW5W="$SW5/.claude/worktrees"
add_tree sweepnoc onlynew && [ -d "$SW5W/onlynew" ] || bad "P5 setup: add_tree onlynew"
echo u > "$SW5W/onlynew/only.txt" && [ -f "$SW5W/onlynew/only.txt" ] || bad "P5 setup: only.txt"
PLAN_P5=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW5" --json))
[ -n "$PLAN_P5" ] || bad "P5 setup: PLAN_P5"
# TASK-94: apply with the dry run's printed line, run verbatim (bare tool name on PATH, as the
# owner's allow rule matches it).
out_p5d=$("$TOOL" --repo "$SW5")
line_p5=$(grep -m1 "^apply on the owner's yes for plan " <<<"$out_p5d")
want_p5=$(printf "apply on the owner's yes for plan %s: safe-worktree-clean --repo %q --apply-hold %s" "$PLAN_P5" "$SW5" "$PLAN_P5")
[ "$line_p5" = "$want_p5" ] && ok "P5: the dry run prints the ready-to-run apply line (TASK-94)" || bad "P5: apply line (got '$line_p5', want '$want_p5')"
SYG_WORKTREE_BACKUP_DIR="$T/bk5" PATH="$(dirname "$TOOL"):$PATH" eval "${line_p5#*: }" >/dev/null; rc_p5=$?
shopt -s nullglob
bk5_dirs=("$T/bk5"/*/sweepnoc--onlynew--[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f])
shopt -u nullglob
BK5=${bk5_dirs[0]:-}
if [ "$rc_p5" -eq 0 ] && [ ! -e "$SW5W/onlynew" ] && [ -d "$BK5" ] && [ ! -e "$BK5/branch.bundle" ] \
  && grep -q 'no commits beyond origin/main' "$BK5/changes.txt" \
  && grep -q 'no branch.bundle: no commits beyond origin/main' "$BK5/README.txt"; then
  ok "P5: tree with no commits beyond base is removed without branch.bundle and changes.txt/README.txt note no commits beyond"
else
  bad "P5: no commits beyond base (rc=$rc_p5, dir='$BK5')"
fi

}
phase_21
phase_22() {
local SW6 SW6W
# P6 backup failure: SYG_WORKTREE_BACKUP_DIR set to a regular file -> rc 3, tree stays, action names failed: backup:.
mk_repo sweepfail && [ -d "$T/sweepfail" ] || bad "P6 setup: mk_repo sweepfail"
SW6="$T/sweepfail"
SW6W="$SW6/.claude/worktrees"
add_tree sweepfail stuck && [ -d "$SW6W/stuck" ] || bad "P6 setup: add_tree stuck"
echo u > "$SW6W/stuck/u.txt" && [ -f "$SW6W/stuck/u.txt" ] || bad "P6 setup: u.txt"
PLAN_P6=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW6" --json))
[ -n "$PLAN_P6" ] || bad "P6 setup: PLAN_P6"
echo not-a-dir > "$T/bkfile" && [ -f "$T/bkfile" ] || bad "P6 setup: bkfile"
J_P6=$(SYG_WORKTREE_BACKUP_DIR="$T/bkfile" "$TOOL" --repo "$SW6" --apply-hold "$PLAN_P6" --json 2>/dev/null); rc_p6=$?
act_p6=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["worktrees"][0]["action"] or "")' "$J_P6")
if [ "$rc_p6" -eq 3 ] && [ -d "$SW6W/stuck" ] && [ -f "$SW6W/stuck/u.txt" ] && [[ $act_p6 == "failed: backup: "* ]]; then
  ok "P6: backup failure exits 3, leaves the tree in place, and records failed: backup: action"
else
  bad "P6: backup failure (rc=$rc_p6, action='$act_p6')"
fi

}
phase_22
phase_23() {
# P7 several repos: sweepa and sweepb, one approvable tree each.
mk_repo sweepa && [ -d "$T/sweepa" ] || bad "P7 setup: mk_repo sweepa"
mk_repo sweepb && [ -d "$T/sweepb" ] || bad "P7 setup: mk_repo sweepb"
SWA="$T/sweepa"
SWB="$T/sweepb"
add_tree sweepa ha && [ -d "$SWA/.claude/worktrees/ha" ] || bad "P7 setup: add_tree ha"
add_tree sweepb hb && [ -d "$SWB/.claude/worktrees/hb" ] || bad "P7 setup: add_tree hb"
echo a > "$SWA/.claude/worktrees/ha/new_a.txt" && [ -f "$SWA/.claude/worktrees/ha/new_a.txt" ] || bad "P7 setup: new_a.txt"
echo b > "$SWB/.claude/worktrees/hb/new_b.txt" && [ -f "$SWB/.claude/worktrees/hb/new_b.txt" ] || bad "P7 setup: new_b.txt"

out_p7=$("$TOOL" --repo "$SWA" --repo "$SWB"); rc_p7=$?
SWEEP_ID=$(sed -n 's/^sweep plan: \([0-9a-f]\{12\}\)$/\1/p' <<<"$out_p7")
if [ "$rc_p7" -eq 0 ] && grep -q "^repo: $SWA " <<<"$out_p7" && grep -q "^repo: $SWB " <<<"$out_p7" && [ -n "$SWEEP_ID" ]; then
  ok "P7: --repo A --repo B shows both repo: headers and sweep plan: $SWEEP_ID"
else
  bad "P7: multi-repo text dry run (rc=$rc_p7, sweep_id='$SWEEP_ID')"; printf '%s\n' "$out_p7"
fi

printf '# comment line\n\n%s/sweepa\n%s\n' '~' "$SWB" > "$T/repos.txt" && [ -f "$T/repos.txt" ] || bad "P7 setup: repos.txt"
out_p7f=$(HOME="$T" "$TOOL" --repos-file "$T/repos.txt"); rc_p7f=$?
SWEEP_ID_FILE=$(sed -n 's/^sweep plan: \([0-9a-f]\{12\}\)$/\1/p' <<<"$out_p7f")
if [ "$rc_p7f" -eq 0 ] && [ "$SWEEP_ID_FILE" = "$SWEEP_ID" ]; then
  ok "P7: --repos-file with comment, blank line, and ~/ gives the same sweep plan id"
else
  bad "P7: --repos-file (rc=$rc_p7f, got '$SWEEP_ID_FILE', want '$SWEEP_ID')"
fi
want_p7s=$(printf "apply on the owner's yes for sweep plan %s: safe-worktree-clean --repo %q --repo %q --apply-hold %s" "$SWEEP_ID" "$SWA" "$SWB" "$SWEEP_ID")
if grep -qxF "$want_p7s" <<<"$out_p7"; then
  ok "P7: the sweep dry run prints the ready-to-run sweep apply line (TASK-94)"
else
  bad "P7: sweep apply line (want '$want_p7s')"; printf '%s\n' "$out_p7"
fi

J_P7=$("$TOOL" --repo "$SWA" --repo "$SWB" --json); rc_p7j=$?
if [ "$rc_p7j" -eq 0 ] && python3 -c '
import json, sys
d = json.loads(sys.argv[1])
assert len(d["repos"]) == 2 and d["sweep_plan"] == sys.argv[2]
' "$J_P7" "$SWEEP_ID"; then
  ok "P7: --json has repos of length 2 and matching sweep_plan"
else
  bad "P7: --json multi-repo (rc=$rc_p7j)"; printf '%s\n' "$J_P7"
fi

err_p7w=$("$TOOL" --repo "$SWA" --repo "$SWB" --apply-hold 000000000000 2>&1 >/dev/null); rc_p7w=$?
if [ "$rc_p7w" -eq 2 ] && [ -d "$SWA/.claude/worktrees/ha" ] && [ -d "$SWB/.claude/worktrees/hb" ]; then
  ok "P7: wrong sweep id exits 2 and removes nothing in either repo"
else
  bad "P7: wrong sweep id (rc=$rc_p7w, err='$err_p7w')"
fi

out_p7a=$(SYG_WORKTREE_BACKUP_DIR="$T/bk7" "$TOOL" --repo "$SWA" --repo "$SWB" --apply-hold "$SWEEP_ID"); rc_p7a=$?
if [ "$rc_p7a" -eq 0 ] && [ ! -e "$SWA/.claude/worktrees/ha" ] && [ ! -e "$SWB/.claude/worktrees/hb" ] \
  && [ "$(grep -c '^backups: ' <<<"$out_p7a")" -eq 1 ]; then
  ok "P7: right sweep id backs up and removes both trees across repos"
else
  bad "P7: right sweep id apply (rc=$rc_p7a)"; printf '%s\n' "$out_p7a"
fi

}
phase_23
phase_24() {
# P8 refusals: --apply-hold X --all -> 2; --repo A --repo B --only P -> 2; --repos-file /nonexistent -> 2.
"$TOOL" --repo "$SWA" --apply-hold "$SWEEP_ID" --all >/dev/null 2>&1; rc_r1=$?
[ "$rc_r1" -eq 2 ] && ok "P8: --apply-hold with --all exits 2" || bad "P8: --apply-hold --all exit $rc_r1"
err_r2=$("$TOOL" --repo "$SWA" --repo "$SWB" --only "$SWA/.claude/worktrees/ha" 2>&1 >/dev/null); rc_r2=$?
[ "$rc_r2" -eq 2 ] && grep -qF -- '--only applies to one repo' <<<"$err_r2" \
  && ok "P8: --repo A --repo B --only P exits 2 (--only applies to one repo)" || bad "P8: multi-repo --only (rc=$rc_r2, err='$err_r2')"
"$TOOL" --repos-file "$T/no-such-repos-file" >/dev/null 2>&1; rc_r3=$?
[ "$rc_r3" -eq 2 ] && ok "P8: --repos-file /nonexistent exits 2" || bad "P8: --repos-file /nonexistent exit $rc_r3"

}
phase_24
phase_25() {
local sp
# P9 same basename + spaces: two repos $T/sp1/my proj and $T/sp2/my proj, each with tree w.
for sp in sp1 sp2; do
  mkdir -p "$T/$sp" && [ -d "$T/$sp" ] || bad "P9 setup: mkdir $sp"
  r_sp="$T/$sp/my proj"
  git init -q --bare -b main "$T/$sp/origin.git" && [ -d "$T/$sp/origin.git" ] || bad "P9 setup: bare $sp"
  git clone -q "$T/$sp/origin.git" "$r_sp" 2>/dev/null && [ -d "$r_sp" ] || bad "P9 setup: clone $sp"
  printf '*.log\n__pycache__/\n' > "$r_sp/.gitignore"
  echo v1 > "$r_sp/a.txt"
  git -C "$r_sp" add . && git -C "$r_sp" commit -qm first && git -C "$r_sp" push -q origin main 2>/dev/null \
    && git -C "$r_sp" remote set-head origin main \
    && echo .claude/ >> "$r_sp/.git/info/exclude" \
    || bad "P9 setup: init commits $sp"
  git -C "$r_sp" worktree add -q -b worktree-agent-w "$r_sp/.claude/worktrees/w" origin/main 2>/dev/null \
    && [ -d "$r_sp/.claude/worktrees/w" ] || bad "P9 setup: worktree w in $sp"
  echo "commit-$sp" > "$r_sp/.claude/worktrees/w/c.txt" \
    && git -C "$r_sp/.claude/worktrees/w" add c.txt \
    && git -C "$r_sp/.claude/worktrees/w" commit -qm "work $sp" \
    || bad "P9 setup: commit in $sp/w"
  echo "only-in-$sp" > "$r_sp/.claude/worktrees/w/u.txt" \
    && [ -f "$r_sp/.claude/worktrees/w/u.txt" ] || bad "P9 setup: u.txt in $sp/w"
done
SPA="$T/sp1/my proj"
SPB="$T/sp2/my proj"
SPA_W_SHA=$(git -C "$SPA" rev-parse refs/heads/worktree-agent-w 2>/dev/null)
[ -n "$SPA_W_SHA" ] || bad "P9 setup: SPA_W_SHA"
out_p9d=$("$TOOL" --repo "$SPA" --repo "$SPB"); rc_p9d=$?
SWEEP_P9=$(sed -n 's/^sweep plan: \([0-9a-f]\{12\}\)$/\1/p' <<<"$out_p9d")
[ "$rc_p9d" -eq 0 ] && [ -n "$SWEEP_P9" ] || bad "P9 setup: sweep plan id (rc=$rc_p9d, id='$SWEEP_P9')"
# TASK-94: commit-carrying sweep: no sweep apply line, a pointer to the per-repo scoped lines,
# and each scoped line (the repo path holds a space) runs verbatim.
if grep -qxF 'sweep plan holds commit-carrying trees: apply each repo on its own (its scoped dry run line above, or its apply line below)' <<<"$out_p9d" \
  && ! grep -q "^apply on the owner's yes for sweep plan" <<<"$out_p9d"; then
  ok "P9: a commit-carrying sweep prints the per-repo pointer, not a sweep apply line (TASK-94)"
else
  bad "P9: sweep pointer line"; printf '%s\n' "$out_p9d"
fi
line_p9s=$(grep -m1 '^scoped dry run first (' <<<"$out_p9d")
out_p9s=$(PATH="$(dirname "$TOOL"):$PATH" eval "${line_p9s#*: }" 2>&1)
if [ -n "$line_p9s" ] && grep -qF -e 'safe-worktree-clean --repo' <<<"$line_p9s" && grep -qF -e 'my\ proj' <<<"$line_p9s" \
  && grep -q "^apply on the owner's yes for plan [0-9a-f]\{12\}: .*--apply-hold [0-9a-f]\{12\}$" <<<"$out_p9s"; then
  ok "P9: a scoped line with a space in the repo path is shell-quoted and runs verbatim (TASK-94)"
else
  bad "P9: quoted scoped line (line='$line_p9s')"; printf '%s\n' "$out_p9s"
fi
}
phase_25
phase_25b() {
# TASK-94 mixed sweep: repo A holds a commit-carrying tree, repo B only an untracked-new one.
# The parent points at the per-repo flow and still prints B's own apply line (sweep children never do).
mk_repo mixa && [ -d "$T/mixa" ] || bad "mixed setup: mk_repo mixa"
mk_repo mixb && [ -d "$T/mixb" ] || bad "mixed setup: mk_repo mixb"
MXA="$T/mixa"
MXB="$T/mixb"
add_tree mixa ca && [ -d "$MXA/.claude/worktrees/ca" ] || bad "mixed setup: add_tree ca"
add_tree mixb onlynew && [ -d "$MXB/.claude/worktrees/onlynew" ] || bad "mixed setup: add_tree onlynew"
echo c > "$MXA/.claude/worktrees/ca/c.txt" \
  && git -C "$MXA/.claude/worktrees/ca" add c.txt \
  && git -C "$MXA/.claude/worktrees/ca" commit -qm "mixed work" || bad "mixed setup: commit in ca"
echo u > "$MXB/.claude/worktrees/onlynew/only.txt" || bad "mixed setup: only.txt"
out_mx=$("$TOOL" --repo "$MXA" --repo "$MXB"); rc_mx=$?
mx_id_b=$("$TOOL" --repo "$MXB" | sed -n 's/^hold plan: \([0-9a-f]\{12\}\)$/\1/p')
want_mxb=$(printf "apply on the owner's yes for plan %s: safe-worktree-clean --repo %q --apply-hold %s" "$mx_id_b" "$MXB" "$mx_id_b")
if [ "$rc_mx" -eq 0 ] && [ -n "$mx_id_b" ] \
  && grep -qxF 'sweep plan holds commit-carrying trees: apply each repo on its own (its scoped dry run line above, or its apply line below)' <<<"$out_mx" \
  && ! grep -q "^apply on the owner's yes for sweep plan" <<<"$out_mx" \
  && [ "$(grep -c "^apply on the owner's yes for plan " <<<"$out_mx")" = 1 ] \
  && grep -qxF "$want_mxb" <<<"$out_mx"; then
  ok "mixed sweep: pointer line, no sweep apply line, and exactly one apply line for the repo without commit-carrying trees (TASK-94)"
else
  bad "mixed sweep lines (rc=$rc_mx, B id='$mx_id_b')"; printf '%s\n' "$out_mx"
fi
line_mxb=$(grep -m1 "^apply on the owner's yes for plan " <<<"$out_mx")
SYG_WORKTREE_BACKUP_DIR="$T/bkmx" PATH="$(dirname "$TOOL"):$PATH" eval "${line_mxb#*: }" >/dev/null 2>&1; rc_mxb=$?
if [ -n "$line_mxb" ] && [ "$rc_mxb" -eq 0 ] && [ ! -e "$MXB/.claude/worktrees/onlynew" ] && [ -d "$MXA/.claude/worktrees/ca" ]; then
  ok "mixed sweep: B's printed apply line runs verbatim and removes B's tree, leaving A's (TASK-94)"
else
  bad "mixed sweep: B apply verbatim (rc=$rc_mxb, line='$line_mxb')"
fi
}
phase_25b
phase_26() {
local BK9_A BK9_B
# P9 apply: each w tree is commit-carrying (a commit beyond base), so the bare sweep id refuses
# (P42(ii)); the per-repo scoped flow approves each: scoped dry run over w, then
# --apply-hold <scoped id> --only w.
SID_P9A=$(sed -n 's/^hold plan: \([0-9a-f]\{12\}\)$/\1/p' < <("$TOOL" --repo "$SPA" --only "$SPA/.claude/worktrees/w"))
SID_P9B=$(sed -n 's/^hold plan: \([0-9a-f]\{12\}\)$/\1/p' < <("$TOOL" --repo "$SPB" --only "$SPB/.claude/worktrees/w"))
[ -n "$SID_P9A" ] && [ -n "$SID_P9B" ] || bad "P9 setup: scoped ids ('$SID_P9A'/'$SID_P9B')"
out_p9a=$(SYG_WORKTREE_BACKUP_DIR="$T/bk9" "$TOOL" --repo "$SPA" --apply-hold "$SID_P9A" --only "$SPA/.claude/worktrees/w"); rc_p9a=$?
SYG_WORKTREE_BACKUP_DIR="$T/bk9" "$TOOL" --repo "$SPB" --apply-hold "$SID_P9B" --only "$SPB/.claude/worktrees/w" >/dev/null; rc_p9b=$?
[ "$rc_p9b" -eq 0 ] || rc_p9a=$rc_p9b
sha_spa=$(printf '%s\0%s' "$SPA" "$SPA/.claude/worktrees/w" | sha256sum | cut -c1-8)
sha_spb=$(printf '%s\0%s' "$SPB" "$SPB/.claude/worktrees/w" | sha256sum | cut -c1-8)
shopt -s nullglob
bk9_dirs=("$T/bk9"/*/"my proj--w--"[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f])
bk9_a=("$T/bk9"/*/"my proj--w--$sha_spa")
bk9_b=("$T/bk9"/*/"my proj--w--$sha_spb")
shopt -u nullglob
BK9_A=${bk9_a[0]:-}
BK9_B=${bk9_b[0]:-}
if [ "$rc_p9a" -eq 0 ] && [ ! -e "$SPA/.claude/worktrees/w" ] && [ ! -e "$SPB/.claude/worktrees/w" ] \
  && [ "${#bk9_dirs[@]}" -eq 2 ] && [ -d "$BK9_A" ] && [ -d "$BK9_B" ] && [ "$BK9_A" != "$BK9_B" ] \
  && [ "$(tar -xzOf "$BK9_A/tree.tgz" u.txt 2>/dev/null)" = "only-in-sp1" ] \
  && [ "$(tar -xzOf "$BK9_B/tree.tgz" u.txt 2>/dev/null)" = "only-in-sp2" ]; then
  ok "P9: same basename repos get two distinct backup dirs my proj--w--<8hex> with their own tree.tgz content"
else
  bad "P9: same basename backups (rc=$rc_p9a, count=${#bk9_dirs[@]}, A='$BK9_A', B='$BK9_B')"; printf '%s\n' "$out_p9a"
fi
restore_cmd=$(grep '^  git -C .* fetch ' "$BK9_A/README.txt" 2>/dev/null)
if [ -n "$restore_cmd" ] && eval "$restore_cmd" 2>/dev/null \
  && [ "$(git -C "$SPA" rev-parse -q --verify refs/heads/worktree-agent-w 2>/dev/null)" = "$SPA_W_SHA" ]; then
  ok "P9: eval of quoted git -C restore line from README.txt restores refs/heads/worktree-agent-w in repo with space"
else
  bad "P9: README restore eval (cmd='$restore_cmd', sha='$(git -C "$SPA" rev-parse -q --verify refs/heads/worktree-agent-w 2>/dev/null)', want='$SPA_W_SHA')"
fi

}
phase_26
phase_27() {
local SW10 SW10L SW10LW SW10W
# P10 content change: editing an untracked file's or ignored non-cache file's content invalidates the plan id.
mk_repo sweepcontent && [ -d "$T/sweepcontent" ] || bad "P10 setup: mk_repo sweepcontent"
SW10="$T/sweepcontent"
SW10W="$SW10/.claude/worktrees"
add_tree sweepcontent wc && [ -d "$SW10W/wc" ] || bad "P10 setup: add_tree wc"
echo v1 > "$SW10W/wc/u.txt" && [ -f "$SW10W/wc/u.txt" ] || bad "P10 setup: u.txt v1"
PLAN_P10_U=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW10" --json))
[ -n "$PLAN_P10_U" ] || bad "P10 setup: PLAN_P10_U"
echo v2 > "$SW10W/wc/u.txt" && [ -f "$SW10W/wc/u.txt" ] || bad "P10 setup: u.txt v2"
err_p10u=$(SYG_WORKTREE_BACKUP_DIR="$T/bk10" "$TOOL" --repo "$SW10" --apply-hold "$PLAN_P10_U" 2>&1 >/dev/null); rc_p10u=$?
if [ "$rc_p10u" -eq 2 ] && [ -d "$SW10W/wc" ] && grep -q 'hold plan changed' <<<"$err_p10u"; then
  ok "P10: changing untracked file content (same name) invalidates plan id (rc 2, tree stays)"
else
  bad "P10: untracked content change (rc=$rc_p10u, err='$err_p10u')"
fi
mk_repo sweepcontentlog && [ -d "$T/sweepcontentlog" ] || bad "P10 setup: mk_repo sweepcontentlog"
SW10L="$T/sweepcontentlog"
SW10LW="$SW10L/.claude/worktrees"
add_tree sweepcontentlog wclog && [ -d "$SW10LW/wclog" ] || bad "P10 setup: add_tree wclog"
echo log1 > "$SW10LW/wclog/app.log" && [ -f "$SW10LW/wclog/app.log" ] || bad "P10 setup: app.log v1"
PLAN_P10_L=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW10L" --json))
[ -n "$PLAN_P10_L" ] || bad "P10 setup: PLAN_P10_L"
echo log2 > "$SW10LW/wclog/app.log" && [ -f "$SW10LW/wclog/app.log" ] || bad "P10 setup: app.log v2"
err_p10l=$(SYG_WORKTREE_BACKUP_DIR="$T/bk10" "$TOOL" --repo "$SW10L" --apply-hold "$PLAN_P10_L" 2>&1 >/dev/null); rc_p10l=$?
if [ "$rc_p10l" -eq 2 ] && [ -d "$SW10LW/wclog" ] && grep -q 'hold plan changed' <<<"$err_p10l"; then
  ok "P10: changing ignored non-cache file content (*.log) invalidates plan id (rc 2, tree stays)"
else
  bad "P10: ignored content change (rc=$rc_p10l, err='$err_p10l')"
fi

}
phase_27

phase_29() {
local PRE_LEAF STAMP_P12 SW12 SW12W
# P12 pre-existing leaf: fixed SYG_WORKTREE_RUN_STAMP, pre-created leaf dir with sentinel.
mk_repo sweeppre && [ -d "$T/sweeppre" ] || bad "P12 setup: mk_repo sweeppre"
SW12="$T/sweeppre"
SW12W="$SW12/.claude/worktrees"
add_tree sweeppre wp && [ -d "$SW12W/wp" ] || bad "P12 setup: add_tree wp"
echo u > "$SW12W/wp/u.txt" && [ -f "$SW12W/wp/u.txt" ] || bad "P12 setup: u.txt"
PLAN_P12=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW12" --json))
[ -n "$PLAN_P12" ] || bad "P12 setup: PLAN_P12"
STAMP_P12="2026-01-02T030405"
sha_sw12=$(printf '%s\0%s' "$SW12" "$SW12W/wp" | sha256sum | cut -c1-8)
PRE_LEAF="$T/bk12/$STAMP_P12/sweeppre--wp--$sha_sw12"
mkdir -p "$PRE_LEAF" && echo keep-sentinel > "$PRE_LEAF/sentinel.txt" && [ -f "$PRE_LEAF/sentinel.txt" ] \
  || bad "P12 setup: pre-create leaf dir"
J_P12=$(SYG_WORKTREE_BACKUP_DIR="$T/bk12" SYG_WORKTREE_RUN_STAMP="$STAMP_P12" "$TOOL" --repo "$SW12" --apply-hold "$PLAN_P12" --json); rc_p12=$?
act_p12=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["worktrees"][0]["action"] or "")' "$J_P12")
if [ "$rc_p12" -eq 3 ] && [ -d "$SW12W/wp" ] && [ -f "$SW12W/wp/u.txt" ] \
  && [[ $act_p12 == *"already exists"* ]] \
  && [ "$(cat "$PRE_LEAF/sentinel.txt" 2>/dev/null)" = "keep-sentinel" ] \
  && [ ! -e "$PRE_LEAF/tree.tgz" ]; then
  ok "P12: pre-existing backup leaf dir exits 3 with already exists, keeps tree, and leaves sentinel untouched"
else
  bad "P12: pre-existing leaf (rc=$rc_p12, action='$act_p12')"
fi

}
phase_29
phase_30() {
# P13 text after apply: P4 text output has HOLD removed after backup: 1 tree(s) and HOLD report: 1 tree(s) left in place.
if grep -qx 'HOLD removed after backup: 1 tree(s)' <<<"$out_p4" \
  && grep -q '^  \.claude/worktrees/held  \[worktree-agent-held\]  backed up to ' <<<"$out_p4" \
  && grep -qx 'HOLD report: 1 tree(s) left in place' <<<"$out_p4" \
  && grep -q '^  \.claude/worktrees/busy  \[worktree-agent-busy\]$' <<<"$out_p4"; then
  ok "P13: text after apply separates HOLD removed after backup: 1 tree(s) and HOLD report: 1 tree(s) left in place"
else
  bad "P13: text after apply"; printf '%s\n' "$out_p4"
fi

}
phase_30
phase_31() {
local SW14 SW14W
# P14 multi-repo failures: --repo <good> --repo $T/not-a-repo --apply-hold X and --json dry run.
mk_repo sweepgood && [ -d "$T/sweepgood" ] || bad "P14 setup: mk_repo sweepgood"
SW14="$T/sweepgood"
SW14W="$SW14/.claude/worktrees"
add_tree sweepgood wg && [ -d "$SW14W/wg" ] || bad "P14 setup: add_tree wg"
echo u > "$SW14W/wg/u.txt" && [ -f "$SW14W/wg/u.txt" ] || bad "P14 setup: u.txt"
mkdir -p "$T/not-a-repo" && [ -d "$T/not-a-repo" ] || bad "P14 setup: mkdir not-a-repo"
err_p14=$("$TOOL" --repo "$SW14" --repo "$T/not-a-repo" --apply-hold 000000000000 2>&1 >/dev/null); rc_p14=$?
if [ "$rc_p14" -eq 2 ] && grep -qF "safe-worktree-clean: $T/not-a-repo: dry run failed; nothing removed" <<<"$err_p14" \
  && [ -d "$SW14W/wg" ]; then
  ok "P14: multi-repo --apply-hold with a failing dry run exits 2 with dry run failed; nothing removed and keeps good repo's tree"
else
  bad "P14: multi-repo --apply-hold failure (rc=$rc_p14, err='$err_p14')"
fi
J_P14=$("$TOOL" --repo "$SW14" --repo "$T/not-a-repo" --json 2>/dev/null); rc_p14j=$?
out_p14t=$("$TOOL" --repo "$SW14" --repo "$T/not-a-repo" 2>/dev/null); rc_p14t=$?
if [ "$rc_p14j" -eq 2 ] && [ "$rc_p14t" -eq 2 ] && python3 -c '
import json, sys
d = json.loads(sys.argv[1])
repos = d["repos"]
assert len(repos) == 2
assert repos[0]["repo"] == sys.argv[2] and "worktrees" in repos[0]
assert repos[1] == {"repo": sys.argv[3], "error": "exit 2"}
assert d["sweep_plan"] is None
' "$J_P14" "$SW14" "$T/not-a-repo" \
  && grep -qxF "sweep plan: none (dry run failed for $T/not-a-repo; fix it or drop it from the list)" <<<"$out_p14t" \
  && ! grep -q '^sweep plan: [0-9a-f]\{12\}$' <<<"$out_p14t"; then
  ok "P14: multi-repo dry run with failed child has sweep_plan null in JSON and prints sweep plan: none in text"
else
  bad "P14: multi-repo dry run (rc_j=$rc_p14j, rc_t=$rc_p14t)"; printf '%s\n%s\n' "$J_P14" "$out_p14t"
fi

}
phase_31
phase_32() {
local BK15 SW15 SW15W bk15_dirs
# P15 staged-reverted: tree with echo secret > a.txt; git add a.txt; echo hi > a.txt (status MM, checked).
mk_repo sweep15 && [ -d "$T/sweep15" ] || bad "P15 setup: mk_repo sweep15"
SW15="$T/sweep15"
SW15W="$SW15/.claude/worktrees"
add_tree sweep15 mm && [ -d "$SW15W/mm" ] || bad "P15 setup: add_tree mm"
echo secret > "$SW15W/mm/a.txt" \
  && git -C "$SW15W/mm" add a.txt \
  && echo hi > "$SW15W/mm/a.txt" \
  && _pipe_out=$(git -C "$SW15W/mm" status --porcelain=v1) && grep -qx 'MM a\.txt' <<<"$_pipe_out" \
  || bad "P15 setup: status MM a.txt"
PLAN_P15=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW15" --json))
[ -n "$PLAN_P15" ] || bad "P15 setup: PLAN_P15"
SYG_WORKTREE_BACKUP_DIR="$T/bk15" "$TOOL" --repo "$SW15" --apply-hold "$PLAN_P15" >/dev/null; rc_p15=$?
sha_sw15=$(printf '%s\0%s' "$SW15" "$SW15W/mm" | sha256sum | cut -c1-8)
shopt -s nullglob
bk15_dirs=("$T/bk15"/*/"sweep15--mm--$sha_sw15")
shopt -u nullglob
BK15=${bk15_dirs[0]:-}
git clone -q "$T/sweep15-origin.git" "$T/p15-clone" 2>/dev/null && [ -d "$T/p15-clone" ] || bad "P15 setup: clone p15-clone"
if [ "$rc_p15" -eq 0 ] && [ ! -e "$SW15W/mm" ] && [ -f "$BK15/staged.patch" ] \
  && [ "$(stat -c %a "$BK15/staged.patch" 2>/dev/null)" = 600 ] \
  && grep -q 'secret' "$BK15/staged.patch" \
  && grep -q 'git -C <tree or new worktree> apply --index .*staged\.patch' "$BK15/README.txt" \
  && git -C "$T/p15-clone" apply --check "$BK15/staged.patch" 2>/dev/null; then
  ok "P15: staged-reverted (MM) tree removed, staged.patch (mode 600) has secret and applies cleanly to base clone"
else
  bad "P15: staged-reverted (rc=$rc_p15, dir='$BK15')"
fi

}
phase_32
phase_33() {
local SW16 SW16W
# P16 index-only change: staged edit, dry run id, change index only, old id -> rc 2, tree stays.
mk_repo sweep16 && [ -d "$T/sweep16" ] || bad "P16 setup: mk_repo sweep16"
SW16="$T/sweep16"
SW16W="$SW16/.claude/worktrees"
add_tree sweep16 idx && [ -d "$SW16W/idx" ] || bad "P16 setup: add_tree idx"
echo staged1 > "$SW16W/idx/a.txt" \
  && git -C "$SW16W/idx" add a.txt \
  && echo work > "$SW16W/idx/a.txt" \
  || bad "P16 setup: initial staged edit"
cached_p16_before=$(git -C "$SW16W/idx" diff --cached HEAD 2>/dev/null)
[ -n "$cached_p16_before" ] || bad "P16 setup: cached_p16_before"
PLAN_P16=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW16" --json))
[ -n "$PLAN_P16" ] || bad "P16 setup: PLAN_P16"
echo staged2 > "$SW16W/idx/a.txt" \
  && git -C "$SW16W/idx" add a.txt \
  && echo work > "$SW16W/idx/a.txt" \
  || bad "P16 setup: second staged edit"
cached_p16_after=$(git -C "$SW16W/idx" diff --cached HEAD 2>/dev/null)
[ -n "$cached_p16_after" ] && [ "$cached_p16_after" != "$cached_p16_before" ] && [ "$(cat "$SW16W/idx/a.txt")" = "work" ] \
  || bad "P16 setup: git diff --cached changed while worktree file unchanged"
err_p16=$(SYG_WORKTREE_BACKUP_DIR="$T/bk16" "$TOOL" --repo "$SW16" --apply-hold "$PLAN_P16" 2>&1 >/dev/null); rc_p16=$?
if [ "$rc_p16" -eq 2 ] && [ -d "$SW16W/idx" ] && grep -q 'hold plan changed' <<<"$err_p16"; then
  ok "P16: index-only change invalidates plan id (rc 2, tree stays)"
else
  bad "P16: index-only change (rc=$rc_p16, err='$err_p16')"
fi

}
phase_33
phase_34() {
local SW17 SW17W
# P17 unmerged: unmerged index entry without MERGE_HEAD plus untracked file -> approvable false, no hold plan:.
mk_repo sweep17 && [ -d "$T/sweep17" ] || bad "P17 setup: mk_repo sweep17"
SW17="$T/sweep17"
SW17W="$SW17/.claude/worktrees"
add_tree sweep17 unm && [ -d "$SW17W/unm" ] || bad "P17 setup: add_tree unm"
b1_17=$(printf 'base\n' | git -C "$SW17W/unm" hash-object -w --stdin)
b2_17=$(printf 'ours\n' | git -C "$SW17W/unm" hash-object -w --stdin)
b3_17=$(printf 'theirs\n' | git -C "$SW17W/unm" hash-object -w --stdin)
[ -n "$b1_17" ] && [ -n "$b2_17" ] && [ -n "$b3_17" ] || bad "P17 setup: hash-object stage blobs"
printf '100644 %s 1\ta.txt\n100644 %s 2\ta.txt\n100644 %s 3\ta.txt\n' "$b1_17" "$b2_17" "$b3_17" \
  | git -C "$SW17W/unm" update-index --index-info || bad "P17 setup: update-index --index-info"
[ "$(git -C "$SW17W/unm" ls-files -u | wc -l)" -eq 3 ] \
  && [ ! -e "$(git -C "$SW17W/unm" rev-parse --git-path MERGE_HEAD)" ] \
  || bad "P17 setup: git ls-files -u has 3 entries and no MERGE_HEAD"
echo u > "$SW17W/unm/u.txt" && [ -f "$SW17W/unm/u.txt" ] || bad "P17 setup: u.txt"
J_P17=$("$TOOL" --repo "$SW17" --json); rc_p17j=$?
out_p17=$("$TOOL" --repo "$SW17"); rc_p17t=$?
if [ "$rc_p17j" -eq 0 ] && [ "$rc_p17t" -eq 0 ] \
  && [ "$(approvable_of "$J_P17" unm)" = "False" ] \
  && python3 -c 'import json,sys; assert json.loads(sys.argv[1])["hold_plan"] is None' "$J_P17" \
  && ! grep -q '^hold plan:' <<<"$out_p17"; then
  ok "P17: unmerged index entry without MERGE_HEAD makes tree non-approvable with no hold plan:"
else
  bad "P17: unmerged index entry (rc_j=$rc_p17j, rc_t=$rc_p17t, approvable=$(approvable_of "$J_P17" unm))"; printf '%s\n' "$out_p17"
fi

}
phase_34
phase_35() {
local SW18 SW18W
# P18 backup root inside a tree or repo root -> rc 2, stderr starts safe-worktree-clean: backup dir, tree stays.
mk_repo sweep18 && [ -d "$T/sweep18" ] || bad "P18 setup: mk_repo sweep18"
SW18="$T/sweep18"
SW18W="$SW18/.claude/worktrees"
add_tree sweep18 wt18 && [ -d "$SW18W/wt18" ] || bad "P18 setup: add_tree wt18"
echo u > "$SW18W/wt18/u.txt" && [ -f "$SW18W/wt18/u.txt" ] || bad "P18 setup: u.txt"
PLAN_P18=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW18" --json))
[ -n "$PLAN_P18" ] || bad "P18 setup: PLAN_P18"
err_p18a=$(SYG_WORKTREE_BACKUP_DIR="$SW18W/wt18/bk" "$TOOL" --repo "$SW18" --apply-hold "$PLAN_P18" 2>&1 >/dev/null); rc_p18a=$?
err_p18b=$(SYG_WORKTREE_BACKUP_DIR="$SW18/bk" "$TOOL" --repo "$SW18" --apply-hold "$PLAN_P18" 2>&1 >/dev/null); rc_p18b=$?
if [ "$rc_p18a" -eq 2 ] && [ "$rc_p18b" -eq 2 ] \
  && [[ $err_p18a == "safe-worktree-clean: backup dir "*"; choose SYG_WORKTREE_BACKUP_DIR outside the repo and its worktrees" ]] \
  && [[ $err_p18b == "safe-worktree-clean: backup dir "*"; choose SYG_WORKTREE_BACKUP_DIR outside the repo and its worktrees" ]] \
  && [ -d "$SW18W/wt18" ] && [ ! -e "$SW18W/wt18/bk" ] && [ ! -e "$SW18/bk" ]; then
  ok "P18: backup root inside approvable tree or repo root exits 2 with backup dir error and leaves tree in place"
else
  bad "P18: backup root guard (rc_a=$rc_p18a, err_a='$err_p18a', rc_b=$rc_p18b, err_b='$err_p18b')"
fi

}
phase_35
phase_36() {
local BK19 SW19 SW19W bk19_dirs
# P19 backslash name: untracked back\slash.txt -> apply rc 0, tree removed, tar --quoting-style=literal -tzf lists back\slash.txt.
mk_repo sweep19 && [ -d "$T/sweep19" ] || bad "P19 setup: mk_repo sweep19"
SW19="$T/sweep19"
SW19W="$SW19/.claude/worktrees"
add_tree sweep19 bs && [ -d "$SW19W/bs" ] || bad "P19 setup: add_tree bs"
echo bs > "$SW19W/bs/"'back\slash.txt' && [ -f "$SW19W/bs/"'back\slash.txt' ] || bad "P19 setup: back\\slash.txt"
PLAN_P19=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW19" --json))
[ -n "$PLAN_P19" ] || bad "P19 setup: PLAN_P19"
SYG_WORKTREE_BACKUP_DIR="$T/bk19" "$TOOL" --repo "$SW19" --apply-hold "$PLAN_P19" >/dev/null; rc_p19=$?
sha_sw19=$(printf '%s\0%s' "$SW19" "$SW19W/bs" | sha256sum | cut -c1-8)
shopt -s nullglob
bk19_dirs=("$T/bk19"/*/"sweep19--bs--$sha_sw19")
shopt -u nullglob
BK19=${bk19_dirs[0]:-}
tar19_list=$(tar --quoting-style=literal -tzf "$BK19/tree.tgz" 2>/dev/null)
if [ "$rc_p19" -eq 0 ] && [ ! -e "$SW19W/bs" ] && [ -f "$BK19/tree.tgz" ] \
  && grep -qxF 'back\slash.txt' <<<"$tar19_list"; then
  ok "P19: untracked back\\slash.txt backs up, verifies with literal quoting, and removes tree"
else
  bad "P19: backslash name (rc=$rc_p19, dir='$BK19', list='$tar19_list')"
fi

}
phase_36
phase_37() {
# P20 cache record: P4's held backup changes.txt lists __pycache__ under the excluded section.
if [ -f "$BK_HELD/changes.txt" ] \
  && _pipe_out=$(sed -n '/^=== Excluded as cache\/regenerable (not in tree\.tgz) ===$/,$p' "$BK_HELD/changes.txt") && grep -qx '__pycache__' <<<"$_pipe_out" \
  && _pipe_out=$(sed -n '/^=== Excluded as cache\/regenerable (not in tree\.tgz) ===$/,$p' "$BK5/changes.txt") && grep -qx 'none' <<<"$_pipe_out"; then
  ok "P20: changes.txt lists __pycache__ under excluded section for P4 held and none when none excluded"
else
  bad "P20: changes.txt excluded section"; cat "$BK_HELD/changes.txt" 2>/dev/null
fi

}
phase_37
exit $fail
