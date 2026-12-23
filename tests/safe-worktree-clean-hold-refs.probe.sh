#!/bin/bash
# Hold-refs checks (P11, P21-P34) for bin/safe-worktree-clean: backup races, volatile roots, reflogs,
# per-worktree refs and batch hashing. Defines the P33b reference helper (ref_plan_p33b) used here.
# One of four files split from tests/safe-worktree-clean-apply-hold.probe.sh for parallel runs (the others:
# tests/safe-worktree-clean-{apply-hold,blast-radius,eligible}.probe.sh). The fixture and shared helpers
# come from tests/safe-worktree-clean-fixture.sh.
# Usage: tests/safe-worktree-clean-hold-refs.probe.sh   (from anywhere)

REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/safe-worktree-clean-fixture.sh
. "$REPO_TESTS/safe-worktree-clean-fixture.sh" || { echo "FAIL: cannot source tests/safe-worktree-clean-fixture.sh"; exit 1; }
# P33b reference formula and helper (used only by this probe).
ref_plan_p33b() {
  local p h rc_b state head reasons
  state=$(
    {
      printf '\001atrisk=%s\0' 0
      git -C "$WT33B" status --porcelain=v1 -z --ignored --untracked-files=all; rc_b=$?
      printf '\001status=%s\0' "$rc_b"
      git -C "$WT33B" diff --binary HEAD; rc_b=$?
      printf '\001diff=%s\0' "$rc_b"
      git -C "$WT33B" diff --binary --cached HEAD; rc_b=$?
      printf '\001diffcached=%s\0' "$rc_b"
      printf '\001batch=%s\0' "0:0"   # the batch holds only `a`; the quoted name is hashed per file
      for p in '"a"' a; do
        rc_b=0
        h=$(git -C "$WT33B" hash-object --no-filters -- "$p") || rc_b=$?
        printf '%s\0%s\0' "$p" "${h:-}"
        printf '\001hash=%s\0' "$rc_b"
      done
      git -C "$WT33B" for-each-ref --format='%(objectname) %(refname)' refs/worktree/ refs/bisect/ refs/rewritten/; rc_b=$?
      printf '\001foreachref=%s\0' "$rc_b"
    } | sha256sum | cut -d' ' -f1
  )
  head=$(git -C "$WT33B" rev-parse HEAD)
  reasons=$(printf '%s\n' \
    $'untracked-new\t"a" is untracked and not on origin/main' \
    $'untracked-new\ta is untracked and not on origin/main' \
    | LC_ALL=C sort)
  printf '%s\0%s\0%s\0%s\0%s\0' "$WT33B" "worktree-agent-wt33b" "$head" "$reasons" "$state" | sha256sum | cut -c1-12
}

# --- Hold-refs: backup races, volatile roots, reflogs, per-worktree refs, batch hashing (P11, P21-P34). ---

phase_28() {
local SW11 SW11W bk11_dirs
# P11 changed during backup: tar shim writes late.txt into -C dir after -czf.
REAL_TAR=$(command -v tar)
mkdir -p "$T/shim" && [ -n "$REAL_TAR" ] || bad "P11 setup: shim dir"
cat > "$T/shim/tar" <<EOF
#!/bin/bash
"$REAL_TAR" "\$@"
rc=\$?
is_czf=false
c_dir=""
prev=""
for a in "\$@"; do
  [ "\$prev" = "-C" ] && c_dir=\$a
  [ "\$a" = "-czf" ] && is_czf=true
  prev=\$a
done
if \$is_czf && [ -n "\$c_dir" ]; then
  echo late > "\$c_dir/late.txt"
fi
exit \$rc
EOF
chmod +x "$T/shim/tar" && [ -x "$T/shim/tar" ] || bad "P11 setup: chmod tar shim"
mk_repo sweeprace && [ -d "$T/sweeprace" ] || bad "P11 setup: mk_repo sweeprace"
SW11="$T/sweeprace"
SW11W="$SW11/.claude/worktrees"
add_tree sweeprace wr && [ -d "$SW11W/wr" ] || bad "P11 setup: add_tree wr"
echo u > "$SW11W/wr/u.txt" && [ -f "$SW11W/wr/u.txt" ] || bad "P11 setup: u.txt"
PLAN_P11=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW11" --json))
[ -n "$PLAN_P11" ] || bad "P11 setup: PLAN_P11"
J_P11=$(PATH="$T/shim:$PATH" SYG_WORKTREE_BACKUP_DIR="$T/bk11" "$TOOL" --repo "$SW11" --apply-hold "$PLAN_P11" --json); rc_p11=$?
act_p11=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["worktrees"][0]["action"] or "")' "$J_P11")
sha_sw11=$(printf '%s\0%s' "$SW11" "$SW11W/wr" | sha256sum | cut -c1-8)
shopt -s nullglob
bk11_dirs=("$T/bk11"/*/"sweeprace--wr--$sha_sw11")
shopt -u nullglob
if [ "$rc_p11" -eq 3 ] && [ -d "$SW11W/wr" ] && [ -f "$SW11W/wr/late.txt" ] \
  && [[ $act_p11 == *"kept: tree changed during backup"* ]] \
  && [ "${#bk11_dirs[@]}" -eq 1 ] && [ -d "${bk11_dirs[0]}" ]; then
  ok "P11: tree changed during backup exits 3, keeps tree with late.txt, keeps backup dir, and reports kept: tree changed during backup"
else
  bad "P11: changed during backup (rc=$rc_p11, action='$act_p11', dirs=${#bk11_dirs[@]})"
fi

}
phase_28

phase_38() {
local PROBE_PID SW21 SW21W
# P21 locked during backup: tar shim locks the tree with live pid $$ -> rc 3, tree stays, action contains kept: tree locked during backup.
PROBE_PID=$$
kill -0 "$PROBE_PID" 2>/dev/null || bad "P21 setup: PROBE_PID alive"
mkdir -p "$T/shim21" && [ -n "$REAL_TAR" ] || bad "P21 setup: shim21 dir"
cat > "$T/shim21/tar" <<EOF
#!/bin/bash
"$REAL_TAR" "\$@"
rc=\$?
is_czf=false
c_dir=""
prev=""
for a in "\$@"; do
  [ "\$prev" = "-C" ] && c_dir=\$a
  [ "\$a" = "-czf" ] && is_czf=true
  prev=\$a
done
if \$is_czf && [ -n "\$c_dir" ]; then
  git -C "\$c_dir" worktree lock --reason "pid $PROBE_PID" "\$c_dir"
fi
exit \$rc
EOF
chmod +x "$T/shim21/tar" && [ -x "$T/shim21/tar" ] || bad "P21 setup: chmod tar shim21"
mk_repo sweeplockrace && [ -d "$T/sweeplockrace" ] || bad "P21 setup: mk_repo sweeplockrace"
SW21="$T/sweeplockrace"
SW21W="$SW21/.claude/worktrees"
add_tree sweeplockrace wlr && [ -d "$SW21W/wlr" ] || bad "P21 setup: add_tree wlr"
echo u > "$SW21W/wlr/u.txt" && [ -f "$SW21W/wlr/u.txt" ] || bad "P21 setup: u.txt"
PLAN_P21=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW21" --json))
[ -n "$PLAN_P21" ] || bad "P21 setup: PLAN_P21"
J_P21=$(PATH="$T/shim21:$PATH" SYG_WORKTREE_BACKUP_DIR="$T/bk21" "$TOOL" --repo "$SW21" --apply-hold "$PLAN_P21" --json); rc_p21=$?
act_p21=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["worktrees"][0]["action"] or "")' "$J_P21")
if [ "$rc_p21" -eq 3 ] && [ -d "$SW21W/wlr" ] && [[ $act_p21 == *"kept: tree locked during backup"* ]]; then
  ok "P21: tree locked during backup exits 3, keeps tree, and reports kept: tree locked during backup"
else
  bad "P21: locked during backup (rc=$rc_p21, action='$act_p21')"
fi

}
phase_38
phase_39() {
local SW22 SW22A SW22AW SW22B SW22BW SW22W bk22b_readmes
# P22 volatile root: real-tmpfs branch when $T is tmpfs/ramfs, plus host-independent stat shim sub-cases (a) tmpfs and (b) ext2/ext3.
mk_repo sweep22 && [ -d "$T/sweep22" ] || bad "P22 setup: mk_repo sweep22"
SW22="$T/sweep22"
SW22W="$SW22/.claude/worktrees"
add_tree sweep22 wt22 && [ -d "$SW22W/wt22" ] || bad "P22 setup: add_tree wt22"
echo u > "$SW22W/wt22/u.txt" && [ -f "$SW22W/wt22/u.txt" ] || bad "P22 setup: u.txt"
PLAN_P22=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW22" --json))
[ -n "$PLAN_P22" ] || bad "P22 setup: PLAN_P22"
t_fstype=$(stat -f -c %T "$T" 2>/dev/null) || t_fstype=""
case "$t_fstype" in
  tmpfs | ramfs)
    err_p22=$(env -u SYG_WORKTREE_BACKUP_ALLOW_VOLATILE SYG_WORKTREE_BACKUP_DIR="$T/bk22" "$TOOL" --repo "$SW22" --apply-hold "$PLAN_P22" 2>&1 >/dev/null); rc_p22=$?
    if [ "$rc_p22" -eq 2 ] \
      && [[ $err_p22 == "safe-worktree-clean: backup dir "* ]] \
      && [[ $err_p22 == *"lost on reboot"* ]] \
      && [ -d "$SW22W/wt22" ] && [ -f "$SW22W/wt22/u.txt" ] && [ ! -e "$T/bk22" ]; then
      ok "P22: volatile backup root ($t_fstype) without SYG_WORKTREE_BACKUP_ALLOW_VOLATILE=1 exits 2, keeps tree, and leaves $T/bk22 absent"
    else
      bad "P22: volatile backup root (rc=$rc_p22, err='$err_p22', tree=$([ -d "$SW22W/wt22" ] && echo present || echo gone), bk22=$([ -e "$T/bk22" ] && echo present || echo absent))"
    fi
    ;;
  *)
    echo "skip: P22 real tmpfs ($T is $t_fstype)"
    ;;
esac
REAL_STAT=$(command -v stat)
mkdir -p "$T/shim22" && [ -n "$REAL_STAT" ] || bad "P22 setup: shim22 dir"
cat > "$T/shim22/stat" <<EOF
#!/bin/bash
for a in "\$@"; do
  if [ "\$a" = "-f" ]; then
    printf '%s\n' "\${P22_FSTYPE:-}"
    exit 0
  fi
done
exec "$REAL_STAT" "\$@"
EOF
chmod +x "$T/shim22/stat" && [ -x "$T/shim22/stat" ] || bad "P22 setup: chmod stat shim22"
mk_repo sweep22a && [ -d "$T/sweep22a" ] || bad "P22a setup: mk_repo sweep22a"
SW22A="$T/sweep22a"
SW22AW="$SW22A/.claude/worktrees"
add_tree sweep22a wt22a && [ -d "$SW22AW/wt22a" ] || bad "P22a setup: add_tree wt22a"
echo u > "$SW22AW/wt22a/u.txt" && [ -f "$SW22AW/wt22a/u.txt" ] || bad "P22a setup: u.txt"
PLAN_P22A=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW22A" --json))
[ -n "$PLAN_P22A" ] || bad "P22a setup: PLAN_P22A"
err_p22a=$(env -u SYG_WORKTREE_BACKUP_ALLOW_VOLATILE PATH="$T/shim22:$PATH" P22_FSTYPE=tmpfs SYG_WORKTREE_BACKUP_DIR="$T/bk22s" "$TOOL" --repo "$SW22A" --apply-hold "$PLAN_P22A" 2>&1 >/dev/null); rc_p22a=$?
if [ "$rc_p22a" -eq 2 ] \
  && [[ $err_p22a == "safe-worktree-clean: backup dir "* ]] \
  && [[ $err_p22a == *"lost on reboot"* ]] \
  && [ -d "$SW22AW/wt22a" ] && [ -f "$SW22AW/wt22a/u.txt" ] && [ ! -e "$T/bk22s" ]; then
  ok "P22(a): stat shim tmpfs without SYG_WORKTREE_BACKUP_ALLOW_VOLATILE=1 exits 2, keeps tree, and leaves $T/bk22s absent"
else
  bad "P22(a): stat shim tmpfs (rc=$rc_p22a, err='$err_p22a', tree=$([ -d "$SW22AW/wt22a" ] && echo present || echo gone), bk22s=$([ -e "$T/bk22s" ] && echo present || echo absent))"
fi
mk_repo sweep22b && [ -d "$T/sweep22b" ] || bad "P22b setup: mk_repo sweep22b"
SW22B="$T/sweep22b"
SW22BW="$SW22B/.claude/worktrees"
add_tree sweep22b wt22b && [ -d "$SW22BW/wt22b" ] || bad "P22b setup: add_tree wt22b"
echo u > "$SW22BW/wt22b/u.txt" && [ -f "$SW22BW/wt22b/u.txt" ] || bad "P22b setup: u.txt"
PLAN_P22B=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW22B" --json))
[ -n "$PLAN_P22B" ] || bad "P22b setup: PLAN_P22B"
env -u SYG_WORKTREE_BACKUP_ALLOW_VOLATILE PATH="$T/shim22:$PATH" P22_FSTYPE=ext2/ext3 SYG_WORKTREE_BACKUP_DIR="$T/bk22p" "$TOOL" --repo "$SW22B" --apply-hold "$PLAN_P22B" >/dev/null 2>&1; rc_p22b=$?
sha_sw22b=$(printf '%s\0%s' "$SW22B" "$SW22BW/wt22b" | sha256sum | cut -c1-8)
shopt -s nullglob
bk22b_readmes=("$T/bk22p"/*/"sweep22b--wt22b--$sha_sw22b/README.txt")
shopt -u nullglob
if [ "$rc_p22b" -eq 0 ] && [ ! -e "$SW22BW/wt22b" ] && [ "${#bk22b_readmes[@]}" -eq 1 ] && [ -f "${bk22b_readmes[0]}" ]; then
  ok "P22(b): stat shim ext2/ext3 without SYG_WORKTREE_BACKUP_ALLOW_VOLATILE=1 exits 0, removes tree, and writes backup README.txt"
else
  bad "P22(b): stat shim ext2/ext3 (rc=$rc_p22b, tree=$([ -e "$SW22BW/wt22b" ] && echo present || echo gone), readmes=${#bk22b_readmes[@]})"
fi

}
phase_39
phase_40() {
local SW23 SW23W
# P23 duplicate repo: --repo <R> --repo <R/.>, --repo <R> --repo <linked worktree>, and with --apply-hold <id> -> rc 2, stderr contains are the same repo, approvable tree stays.
mk_repo sweep23 && [ -d "$T/sweep23" ] || bad "P23 setup: mk_repo sweep23"
SW23="$T/sweep23"
SW23W="$SW23/.claude/worktrees"
add_tree sweep23 wt23 && [ -d "$SW23W/wt23" ] || bad "P23 setup: add_tree wt23"
echo u > "$SW23W/wt23/u.txt" && [ -f "$SW23W/wt23/u.txt" ] || bad "P23 setup: u.txt"
PLAN_P23=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW23" --json))
[ -n "$PLAN_P23" ] || bad "P23 setup: PLAN_P23"
err_p23a=$("$TOOL" --repo "$SW23" --repo "$SW23/." 2>&1 >/dev/null); rc_p23a=$?
err_p23b=$("$TOOL" --repo "$SW23" --repo "$SW23W/wt23" 2>&1 >/dev/null); rc_p23b=$?
err_p23c=$(SYG_WORKTREE_BACKUP_DIR="$T/bk23" "$TOOL" --repo "$SW23" --repo "$SW23/." --apply-hold "$PLAN_P23" 2>&1 >/dev/null); rc_p23c=$?
if [ "$rc_p23a" -eq 2 ] && [ "$rc_p23b" -eq 2 ] && [ "$rc_p23c" -eq 2 ] \
  && [[ $err_p23a == *"are the same repo"* ]] \
  && [[ $err_p23b == *"are the same repo"* ]] \
  && [[ $err_p23c == *"are the same repo"* ]] \
  && [ -d "$SW23W/wt23" ] && [ -f "$SW23W/wt23/u.txt" ]; then
  ok "P23: duplicate repo (different spelling or linked worktree) exits 2 with are the same repo in dry run and --apply-hold, keeping tree"
else
  bad "P23: duplicate repo (rc_a=$rc_p23a, err_a='$err_p23a', rc_b=$rc_p23b, err_b='$err_p23b', rc_c=$rc_p23c, err_c='$err_p23c')"
fi

}
phase_40
phase_41() {
local BK24 SW24 SW24W bk24_dirs
# P24 reflog commit: commit c1 (lost.txt), git reset --hard HEAD~1, untracked file -> apply rc 0, reflog.pack + changes.txt + index-pack restore check.
mk_repo sweep24 && [ -d "$T/sweep24" ] || bad "P24 setup: mk_repo sweep24"
SW24="$T/sweep24"
SW24W="$SW24/.claude/worktrees"
add_tree sweep24 wt24 && [ -d "$SW24W/wt24" ] || bad "P24 setup: add_tree wt24"
echo lost-payload > "$SW24W/wt24/lost.txt" \
  && git -C "$SW24W/wt24" add lost.txt \
  && git -C "$SW24W/wt24" commit -qm "reflog only commit" \
  || bad "P24 setup: commit lost.txt"
C1_P24=$(git -C "$SW24W/wt24" rev-parse HEAD 2>/dev/null)
[ -n "$C1_P24" ] || bad "P24 setup: C1_P24"
git -C "$SW24W/wt24" reset -q --hard HEAD~1 || bad "P24 setup: reset --hard HEAD~1"
! git -C "$SW24W/wt24" merge-base --is-ancestor "$C1_P24" refs/heads/worktree-agent-wt24 2>/dev/null \
  && _pipe_out=$(git -C "$SW24W/wt24" rev-list --walk-reflogs HEAD 2>/dev/null) && grep -qx "$C1_P24" <<<"$_pipe_out" \
  || bad "P24 setup: C1_P24 unreachable from branch and present in HEAD reflog"
echo u > "$SW24W/wt24/u.txt" && [ -f "$SW24W/wt24/u.txt" ] || bad "P24 setup: u.txt"
PLAN_P24=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW24" --json))
[ -n "$PLAN_P24" ] || bad "P24 setup: PLAN_P24"
SYG_WORKTREE_BACKUP_DIR="$T/bk24" "$TOOL" --repo "$SW24" --apply-hold "$PLAN_P24" >/dev/null; rc_p24=$?
sha_sw24=$(printf '%s\0%s' "$SW24" "$SW24W/wt24" | sha256sum | cut -c1-8)
shopt -s nullglob
bk24_dirs=("$T/bk24"/*/"sweep24--wt24--$sha_sw24")
shopt -u nullglob
BK24=${bk24_dirs[0]:-}
git clone -q "$T/sweep24-origin.git" "$T/p24-clone" 2>/dev/null && [ -d "$T/p24-clone" ] || bad "P24 setup: clone p24-clone"
if [ "$rc_p24" -eq 0 ] && [ ! -e "$SW24W/wt24" ] && [ -f "$BK24/reflog.pack" ] \
  && [ "$(stat -c %a "$BK24/reflog.pack" 2>/dev/null)" = 600 ] \
  && [ -f "$BK24/reflog.idx" ] \
  && [ "$(stat -c %a "$BK24/reflog.idx" 2>/dev/null)" = 600 ] \
  && { [ ! -e "$BK24/reflog.rev" ] || [ "$(stat -c %a "$BK24/reflog.rev" 2>/dev/null)" = 600 ]; } \
  && _pipe_out=$(sed -n '/^=== Commits only in reflogs or per-worktree refs (in reflog\.pack) ===$/,/^===/p' "$BK24/changes.txt") && grep -q "^$C1_P24 " <<<"$_pipe_out" \
  && grep -q 'index-pack --stdin --fix-thin < .*reflog\.pack' "$BK24/README.txt" \
  && git -C "$T/p24-clone" index-pack --stdin --fix-thin < "$BK24/reflog.pack" >/dev/null 2>&1 \
  && git -C "$T/p24-clone" cat-file -e "$C1_P24^{commit}" 2>/dev/null \
  && [ "$(git -C "$T/p24-clone" show "$C1_P24:lost.txt" 2>/dev/null)" = "lost-payload" ]; then
  ok "P24: reflog-only commit is packed in reflog.pack, listed in changes.txt, and restores into a fresh clone"
else
  bad "P24: reflog commit (rc=$rc_p24, dir='$BK24')"
fi

}
phase_41
phase_42() {
# P25 detached tree with commits: tree detached at a commit beyond BASE (approvable as detached-unreferenced), apply -> rc 0, README HEAD:restored-worktree fetch restores old HEAD.
mk_repo sweep25 && [ -d "$T/sweep25" ] || bad "P25 setup: mk_repo sweep25"
SW25="$T/sweep25"
SW25W="$SW25/.claude/worktrees"
git -C "$SW25" worktree add -q --detach "$SW25W/det25" origin/main 2>/dev/null \
  && [ -d "$SW25W/det25" ] || bad "P25 setup: worktree add --detach det25"
echo det-work > "$SW25W/det25/det.txt" \
  && git -C "$SW25W/det25" add det.txt \
  && git -C "$SW25W/det25" commit -qm "detached commit" \
  || bad "P25 setup: detached commit"
DET25_SHA=$(git -C "$SW25W/det25" rev-parse HEAD 2>/dev/null)
[ -n "$DET25_SHA" ] || bad "P25 setup: DET25_SHA"
J_P25=$("$TOOL" --repo "$SW25" --json)
expect "$J_P25" det25 HOLD:detached-unreferenced "P25: det25 held as detached-unreferenced"
PLAN_P25=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["hold_plan"] or "")' "$J_P25")
[ "$(approvable_of "$J_P25" det25)" = "True" ] && [ -n "$PLAN_P25" ] || bad "P25 setup: det25 approvable and PLAN_P25 non-empty"
}
phase_42
phase_43() {
local BK25 bk25_dirs
# P25 refusal: the bare id refuses the unnamed detached-unreferenced tree and the line asserts
# the printed count (det25's HEAD is 1 commit beyond origin/main); exit 2, tree kept, no backup.
err_p25r=$(SYG_WORKTREE_BACKUP_DIR="$T/bk25r" "$TOOL" --repo "$SW25" --apply-hold "$PLAN_P25" 2>&1 >/dev/null); rc_p25r=$?
want_p25r="safe-worktree-clean: --apply-hold refused: plan $PLAN_P25 includes commit-carrying tree .claude/worktrees/det25 (1 commit(s) not on origin/main) — only on the owner's yes for that tree: re-run the dry run and apply with --only <tree>"
bk25r_left=$(ls "$T/bk25r" 2>/dev/null)
if [ "$rc_p25r" -eq 2 ] && [ "$err_p25r" = "$want_p25r" ] \
  && [ -d "$SW25W/det25" ] && [ -z "$bk25r_left" ]; then
  ok "P25 refusal: bare id refuses the detached-unreferenced tree with its 1-commit count, removing nothing and writing no backup"
else
  bad "P25 refusal: bare-id count line (rc=$rc_p25r, det25=$([ -d "$SW25W/det25" ] && echo ok || echo gone), bk25r='$bk25r_left', err='$err_p25r')"
fi
# det25 is commit-carrying (detached-unreferenced): apply with the tree named via --only
# (the approvable set is unchanged, so PLAN_P25 still matches).
# TASK-94: the command comes from the dry run's printed scoped line, then from the apply line that
# scoped run prints, both run verbatim.
out_p25d=$("$TOOL" --repo "$SW25")
line_p25s=$(grep -m1 '^scoped dry run first (' <<<"$out_p25d")
out_p25s=$(PATH="$(dirname "$TOOL"):$PATH" eval "${line_p25s#*: }" 2>&1)
line_p25a=$(grep -m1 "^apply on the owner's yes for plan $PLAN_P25: " <<<"$out_p25s")
[ -n "$line_p25a" ] && ok "P25: the scoped dry run prints the apply line for the same id (TASK-94)" || bad "P25: scoped/apply lines (scoped='$line_p25s', out='$out_p25s')"
SYG_WORKTREE_BACKUP_DIR="$T/bk25" PATH="$(dirname "$TOOL"):$PATH" eval "${line_p25a#*: }" >/dev/null; rc_p25=$?
sha_sw25=$(printf '%s\0%s' "$SW25" "$SW25W/det25" | sha256sum | cut -c1-8)
shopt -s nullglob
bk25_dirs=("$T/bk25"/*/"sweep25--det25--$sha_sw25")
shopt -u nullglob
BK25=${bk25_dirs[0]:-}
restore_p25=$(grep '^  git -C .* fetch .* HEAD:restored-worktree$' "$BK25/README.txt" 2>/dev/null)
if [ "$rc_p25" -eq 0 ] && [ ! -e "$SW25W/det25" ] && [ -n "$restore_p25" ] \
  && eval "$restore_p25" 2>/dev/null \
  && [ "$(git -C "$SW25" rev-parse -q --verify refs/heads/restored-worktree 2>/dev/null)" = "$DET25_SHA" ]; then
  ok "P25: detached tree with commits is approvable, removed on apply, and README fetch HEAD:restored-worktree restores old HEAD"
else
  bad "P25: detached tree with commits (rc=$rc_p25, cmd='$restore_p25')"
fi

}
phase_43
phase_44() {
local SW26 SW26W
# P26 dead-pid lock: approvable tree locked with --reason "pid <dead pid>" -> apply rc 0, tree removed.
mk_repo sweep26 && [ -d "$T/sweep26" ] || bad "P26 setup: mk_repo sweep26"
SW26="$T/sweep26"
SW26W="$SW26/.claude/worktrees"
add_tree sweep26 wt26 && [ -d "$SW26W/wt26" ] || bad "P26 setup: add_tree wt26"
echo u > "$SW26W/wt26/u.txt" && [ -f "$SW26W/wt26/u.txt" ] || bad "P26 setup: u.txt"
dp26=$(sh -c 'echo $$')
[ -n "$dp26" ] && [ ! -e "/proc/$dp26" ] || bad "P26 setup: dead pid $dp26"
git -C "$SW26" worktree lock --reason "pid $dp26" "$SW26W/wt26" || bad "P26 setup: worktree lock"
PLAN_P26=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW26" --json))
[ -n "$PLAN_P26" ] || bad "P26 setup: PLAN_P26"
SYG_WORKTREE_BACKUP_DIR="$T/bk26" "$TOOL" --repo "$SW26" --apply-hold "$PLAN_P26" >/dev/null; rc_p26=$?
if [ "$rc_p26" -eq 0 ] && [ ! -e "$SW26W/wt26" ] \
  && ! git -C "$SW26" rev-parse -q --verify refs/heads/worktree-agent-wt26 >/dev/null; then
  ok "P26: approvable tree locked with dead pid unlocks, backs up, and removes on --apply-hold"
else
  bad "P26: dead-pid lock (rc=$rc_p26, tree=$([ -e "$SW26W/wt26" ] && echo present || echo gone))"
fi

}
phase_44
phase_45() {
local PIDFILE_P27 SW27 SW27W pids_p27
# P27 cwd appears during backup: tar shim starts sleep 60 with cwd in tree on -czf, records pid to file -> apply rc 3, action contains has its cwd inside the tree, tree stays; kill recorded pid.
mkdir -p "$T/shim27" && [ -n "$REAL_TAR" ] || bad "P27 setup: shim27 dir"
PIDFILE_P27="$T/p27-sleep.pid"
cat > "$T/shim27/tar" <<EOF
#!/bin/bash
"$REAL_TAR" "\$@"
rc=\$?
is_czf=false
c_dir=""
prev=""
for a in "\$@"; do
  [ "\$prev" = "-C" ] && c_dir=\$a
  [ "\$a" = "-czf" ] && is_czf=true
  prev=\$a
done
if \$is_czf && [ -n "\$c_dir" ]; then
  (cd "\$c_dir" && exec sleep 60) >/dev/null 2>&1 </dev/null &
  echo \$! >> "$PIDFILE_P27"
  for _i in \$(seq 1 250); do case \$(readlink /proc/\$(tail -n 1 "$PIDFILE_P27")/cwd 2>/dev/null) in "\$c_dir"|"\$c_dir"/*) break ;; esac; sleep 0.02; done
fi
exit \$rc
EOF
chmod +x "$T/shim27/tar" && [ -x "$T/shim27/tar" ] || bad "P27 setup: chmod tar shim27"
mk_repo sweepcwdrace && [ -d "$T/sweepcwdrace" ] || bad "P27 setup: mk_repo sweepcwdrace"
SW27="$T/sweepcwdrace"
SW27W="$SW27/.claude/worktrees"
add_tree sweepcwdrace wcr && [ -d "$SW27W/wcr" ] || bad "P27 setup: add_tree wcr"
echo u > "$SW27W/wcr/u.txt" && [ -f "$SW27W/wcr/u.txt" ] || bad "P27 setup: u.txt"
PLAN_P27=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW27" --json))
[ -n "$PLAN_P27" ] || bad "P27 setup: PLAN_P27"
J_P27=$(PATH="$T/shim27:$PATH" SYG_WORKTREE_BACKUP_DIR="$T/bk27" "$TOOL" --repo "$SW27" --apply-hold "$PLAN_P27" --json); rc_p27=$?
pids_p27=()
if [ -s "$PIDFILE_P27" ]; then
  while IFS= read -r p27 || [ -n "$p27" ]; do
    [ -n "$p27" ] || continue
    PIDS+=("$p27")
    pids_p27+=("$p27")
  done < "$PIDFILE_P27"
fi
if [ "${#pids_p27[@]}" -gt 0 ]; then
  for p27 in "${pids_p27[@]}"; do
    kill "$p27" 2>/dev/null
    wait "$p27" 2>/dev/null
  done
else
  bad "P27 setup: recorded sleep pid missing"
fi
act_p27=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["worktrees"][0]["action"] or "")' "$J_P27")
if [ "$rc_p27" -eq 3 ] && [ -d "$SW27W/wcr" ] && [[ $act_p27 == *"has its cwd inside the tree"* ]]; then
  ok "P27: cwd appearing during backup exits 3, keeps tree, and reports has its cwd inside the tree"
else
  bad "P27: cwd during backup (rc=$rc_p27, action='$act_p27')"
fi

}
phase_45
phase_45b() {
local PIDFILE_P27B SW27B SW27BW pids_p27b p27b
# P27b twin of P27 with an argument instead of a cwd: a process started from / with a path inside the tree as an argument appears during backup -> apply rc 3, tree stays, action names the pid. It is started with setsid from a subshell that exits, so it is not a child of the shim or the cleaner; its pid is recorded and killed.
mkdir -p "$T/shim27b" && [ -n "$REAL_TAR" ] || bad "P27b setup: shim27b dir"
PIDFILE_P27B="$T/p27b-sleep.pid"
cat > "$T/shim27b/tar" <<EOF
#!/bin/bash
"$REAL_TAR" "\$@"
rc=\$?
is_czf=false
c_dir=""
prev=""
for a in "\$@"; do
  [ "\$prev" = "-C" ] && c_dir=\$a
  [ "\$a" = "-czf" ] && is_czf=true
  prev=\$a
done
if \$is_czf && [ -n "\$c_dir" ]; then
  ( cd / || exit 1; setsid python3 -c 'import time; time.sleep(60)' "\$c_dir/x" >/dev/null 2>&1 </dev/null & echo "\$!" >> "$PIDFILE_P27B" )
  for _i in \$(seq 1 250); do case \$(tr '\0' ' ' < "/proc/\$(tail -n 1 "$PIDFILE_P27B")/cmdline" 2>/dev/null) in *"\$c_dir/x"*) break ;; esac; sleep 0.02; done
fi
exit \$rc
EOF
chmod +x "$T/shim27b/tar" && [ -x "$T/shim27b/tar" ] || bad "P27b setup: chmod tar shim27b"
mk_repo sweepargrace && [ -d "$T/sweepargrace" ] || bad "P27b setup: mk_repo sweepargrace"
SW27B="$T/sweepargrace"
SW27BW="$SW27B/.claude/worktrees"
add_tree sweepargrace wca && [ -d "$SW27BW/wca" ] || bad "P27b setup: add_tree wca"
echo u > "$SW27BW/wca/u.txt" && [ -f "$SW27BW/wca/u.txt" ] || bad "P27b setup: u.txt"
PLAN_P27B=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW27B" --json))
[ -n "$PLAN_P27B" ] || bad "P27b setup: PLAN_P27B"
J_P27B=$(PATH="$T/shim27b:$PATH" SYG_WORKTREE_BACKUP_DIR="$T/bk27b" "$TOOL" --repo "$SW27B" --apply-hold "$PLAN_P27B" --json); rc_p27b=$?
pids_p27b=()
if [ -s "$PIDFILE_P27B" ]; then
  while IFS= read -r p27b || [ -n "$p27b" ]; do
    [ -n "$p27b" ] || continue
    PIDS+=("$p27b")
    pids_p27b+=("$p27b")
  done < "$PIDFILE_P27B"
fi
if [ "${#pids_p27b[@]}" -gt 0 ]; then
  for p27b in "${pids_p27b[@]}"; do
    kill "$p27b" 2>/dev/null
    wait "$p27b" 2>/dev/null
  done
else
  bad "P27b setup: recorded argument process pid missing"
fi
act_p27b=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["worktrees"][0]["action"] or "")' "$J_P27B")
if [ "$rc_p27b" -eq 3 ] && [ -d "$SW27BW/wca" ] && [ "${#pids_p27b[@]}" -gt 0 ] \
  && [[ $act_p27b == *"kept: pid ${pids_p27b[0]} names a path inside the tree in its arguments"* ]]; then
  ok "P27b: a process named in the tree's path in its arguments appearing during backup exits 3, keeps the tree, and the action names its pid"
else
  bad "P27b: argument process during backup (rc=$rc_p27b, action='$act_p27b')"
fi

}
phase_45b
phase_46() {
local BK28 SW28 SW28W bk28_dirs
# P28 branch-name approvable: tree on branch feature/x (not matching ^worktree-agent-) with an untracked file -> approvable true; apply -> rc 0, tree removed, feature/x deleted, bundle/README name feature/x.
mk_repo sweep28 && [ -d "$T/sweep28" ] || bad "P28 setup: mk_repo sweep28"
SW28="$T/sweep28"
SW28W="$SW28/.claude/worktrees"
add_tree sweep28 wt28 origin/main feature/x && [ -d "$SW28W/wt28" ] || bad "P28 setup: add_tree wt28 feature/x"
echo u > "$SW28W/wt28/u.txt" && [ -f "$SW28W/wt28/u.txt" ] || bad "P28 setup: u.txt"
J_P28_PRE=$("$TOOL" --repo "$SW28" --json)
[ "$(approvable_of "$J_P28_PRE" wt28)" = "True" ] || bad "P28 setup: wt28 on feature/x with untracked file should be approvable"
echo feat > "$SW28W/wt28/feat.txt" \
  && git -C "$SW28W/wt28" add feat.txt \
  && git -C "$SW28W/wt28" commit -qm "feature x commit" \
  || bad "P28 setup: commit feat.txt"
J_P28=$("$TOOL" --repo "$SW28" --json)
PLAN_P28=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["hold_plan"] or "")' "$J_P28")
[ "$(approvable_of "$J_P28" wt28)" = "True" ] && [ -n "$PLAN_P28" ] || bad "P28 setup: PLAN_P28"
# wt28 is commit-carrying (unmerged on feature/x): apply with the tree named via --only.
SYG_WORKTREE_BACKUP_DIR="$T/bk28" "$TOOL" --repo "$SW28" --apply-hold "$PLAN_P28" --only "$SW28W/wt28" >/dev/null; rc_p28=$?
sha_sw28=$(printf '%s\0%s' "$SW28" "$SW28W/wt28" | sha256sum | cut -c1-8)
shopt -s nullglob
bk28_dirs=("$T/bk28"/*/"sweep28--wt28--$sha_sw28")
shopt -u nullglob
BK28=${bk28_dirs[0]:-}
if [ "$rc_p28" -eq 0 ] && [ ! -e "$SW28W/wt28" ] \
  && ! git -C "$SW28" rev-parse -q --verify refs/heads/feature/x >/dev/null \
  && [ -f "$BK28/branch.bundle" ] \
  && _pipe_out=$(git -C "$SW28" bundle list-heads "$BK28/branch.bundle" 2>/dev/null) && grep -q 'refs/heads/feature/x$' <<<"$_pipe_out" \
  && grep -qx 'branch: feature/x' "$BK28/README.txt" \
  && grep -q 'feature/x:feature/x$' "$BK28/README.txt"; then
  ok "P28: branch feature/x tree is approvable, removed on apply with branch deleted, and bundle/README name feature/x"
else
  bad "P28: branch-name approvable (rc=$rc_p28, dir='$BK28')"
fi

}
phase_46
phase_47() {
local SW29 SW29W head_log_p29
# P29 big reflog: HEAD reflog with >=60000 entries (appended directly to <common>/worktrees/wt29/logs/HEAD) plus untracked file -> apply rc 0, tree removed.
mk_repo sweep29 && [ -d "$T/sweep29" ] || bad "P29 setup: mk_repo sweep29"
SW29="$T/sweep29"
SW29W="$SW29/.claude/worktrees"
add_tree sweep29 wt29 && [ -d "$SW29W/wt29" ] || bad "P29 setup: add_tree wt29"
sha1_p29=$(git -C "$SW29W/wt29" rev-parse HEAD~1 2>/dev/null)
sha2_p29=$(git -C "$SW29W/wt29" rev-parse HEAD 2>/dev/null)
common_p29=$(git -C "$SW29" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
head_log_p29="$common_p29/worktrees/wt29/logs/HEAD"
[ -n "$sha1_p29" ] && [ -n "$sha2_p29" ] && [ -f "$head_log_p29" ] || bad "P29 setup: shas and HEAD reflog path"
awk -v a="$sha1_p29" -v b="$sha2_p29" 'BEGIN {
  for (i = 0; i < 30000; i++) {
    printf "%s %s t <t@example.invalid> 1700000000 +0000\tflip\n%s %s t <t@example.invalid> 1700000000 +0000\tflop\n", b, a, a, b
  }
}' >> "$head_log_p29"
n_rl_p29=$(git -C "$SW29W/wt29" rev-list --walk-reflogs HEAD 2>/dev/null | wc -l)
[ "$n_rl_p29" -ge 60000 ] || bad "P29 setup: walk-reflogs count ($n_rl_p29 < 60000)"
echo u > "$SW29W/wt29/u.txt" && [ -f "$SW29W/wt29/u.txt" ] || bad "P29 setup: u.txt"
PLAN_P29=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW29" --json))
[ -n "$PLAN_P29" ] || bad "P29 setup: PLAN_P29"
SYG_WORKTREE_BACKUP_DIR="$T/bk29" "$TOOL" --repo "$SW29" --apply-hold "$PLAN_P29" >/dev/null; rc_p29=$?
if [ "$rc_p29" -eq 0 ] && [ ! -e "$SW29W/wt29" ]; then
  ok "P29: tree with >=60000 HEAD reflog entries backs up and removes on --apply-hold without hitting argv limit"
else
  bad "P29: big reflog (rc=$rc_p29, tree=$([ -e "$SW29W/wt29" ] && echo present || echo gone))"
fi

}
phase_47
phase_48() {
local BK30 BR30 SW30 SW30W bk30_dirs
# P30 quoted restore refspec: branch worktree-agent-feat(x);y with commit beyond base + untracked file -> README fetch line run with bash -c recreates branch at backed-up HEAD sha.
mk_repo sweep30 && [ -d "$T/sweep30" ] || bad "P30 setup: mk_repo sweep30"
SW30="$T/sweep30"
SW30W="$SW30/.claude/worktrees"
BR30='worktree-agent-feat(x);y'
add_tree sweep30 wt30 origin/main "$BR30" && [ -d "$SW30W/wt30" ] || bad "P30 setup: add_tree wt30"
echo c30 > "$SW30W/wt30/c30.txt" \
  && git -C "$SW30W/wt30" add c30.txt \
  && git -C "$SW30W/wt30" commit -qm "p30 commit" \
  || bad "P30 setup: commit c30.txt"
SHA_P30=$(git -C "$SW30W/wt30" rev-parse HEAD 2>/dev/null)
echo u30 > "$SW30W/wt30/u30.txt" && [ -f "$SW30W/wt30/u30.txt" ] && [ -n "$SHA_P30" ] || bad "P30 setup: u30.txt and SHA_P30"
PLAN_P30=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW30" --json))
[ -n "$PLAN_P30" ] || bad "P30 setup: PLAN_P30"
# wt30 is commit-carrying (unmerged): apply with the tree named via --only.
SYG_WORKTREE_BACKUP_DIR="$T/bk30" "$TOOL" --repo "$SW30" --apply-hold "$PLAN_P30" --only "$SW30W/wt30" >/dev/null; rc_p30=$?
! git -C "$SW30" rev-parse -q --verify "refs/heads/$BR30" >/dev/null || bad "P30 setup: branch deleted by --apply-hold"
sha_sw30=$(printf '%s\0%s' "$SW30" "$SW30W/wt30" | sha256sum | cut -c1-8)
shopt -s nullglob
bk30_dirs=("$T/bk30"/*/"sweep30--wt30--$sha_sw30")
shopt -u nullglob
BK30=${bk30_dirs[0]:-}
restore_p30=$(grep '^  git -C .* fetch ' "$BK30/README.txt" 2>/dev/null)
if [ "$rc_p30" -eq 0 ] && [ ! -e "$SW30W/wt30" ] && [ -n "$restore_p30" ] \
  && bash -c "$restore_p30" >/dev/null 2>&1 \
  && [ "$(git -C "$SW30" rev-parse -q --verify "refs/heads/$BR30" 2>/dev/null)" = "$SHA_P30" ]; then
  ok "P30: README fetch line quotes special branch name worktree-agent-feat(x);y and bash -c recreates it at backed-up HEAD"
else
  bad "P30: quoted restore refspec (rc=$rc_p30, cmd='$restore_p30', got='$(git -C "$SW30" rev-parse -q --verify "refs/heads/$BR30" 2>/dev/null)', want='$SHA_P30')"
fi

}
phase_48
phase_49() {
# P31 per-worktree refs: (i) refs/worktree/keep at commit-tree commit holds as worktree-refs (approvable); (ii) --apply-hold packs it in reflog.pack and records it in changes.txt/README.txt; (iii) refs/worktree/x on base stays SAFE.
mk_repo sweep31 && [ -d "$T/sweep31" ] || bad "P31 setup: mk_repo sweep31"
SW31="$T/sweep31"
SW31W="$SW31/.claude/worktrees"
add_tree sweep31 wt31k && [ -d "$SW31W/wt31k" ] || bad "P31 setup: add_tree wt31k"
add_tree sweep31 wt31s && [ -d "$SW31W/wt31s" ] || bad "P31 setup: add_tree wt31s"
tree_31=$(git -C "$SW31W/wt31k" rev-parse 'HEAD^{tree}' 2>/dev/null)
C_P31=$(git -C "$SW31W/wt31k" commit-tree "$tree_31" -p HEAD -m keep 2>/dev/null)
[ -n "$C_P31" ] && git -C "$SW31W/wt31k" update-ref refs/worktree/keep "$C_P31" || bad "P31 setup: commit-tree + update-ref keep"
_pipe_out=$(git -C "$SW31W/wt31k" rev-list --walk-reflogs HEAD 2>/dev/null) || bad "P31 setup: walking the HEAD reflog"
! grep -qx "$C_P31" <<<"$_pipe_out" || bad "P31 setup: C_P31 is in the HEAD reflog"
_pipe_out=$(git -C "$SW31W/wt31k" rev-list --walk-reflogs refs/heads/worktree-agent-wt31k 2>/dev/null) || bad "P31 setup: walking the branch reflog"
! grep -qx "$C_P31" <<<"$_pipe_out" || bad "P31 setup: C_P31 is in the branch reflog"
git -C "$SW31W/wt31s" update-ref refs/worktree/x "$C1" || bad "P31 setup: update-ref refs/worktree/x on base"
J_P31=$("$TOOL" --repo "$SW31" --json); rc_p31d=$?
PLAN_P31=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["hold_plan"] or "")' "$J_P31")
if [ "$rc_p31d" -eq 0 ] && [ "$(verdict "$J_P31" wt31k)" = "HOLD:worktree-refs" ] \
  && [ "$(approvable_of "$J_P31" wt31k)" = "True" ] && [ -n "$PLAN_P31" ]; then
  ok "P31(i): tree with unreferenced refs/worktree/keep is HOLD:worktree-refs and approvable"
else
  bad "P31(i): worktree-refs verdict/approvable (rc=$rc_p31d, verdict='$(verdict "$J_P31" wt31k)', approvable='$(approvable_of "$J_P31" wt31k)', plan='$PLAN_P31')"
fi
if [ "$(verdict "$J_P31" wt31s)" = "SAFE" ]; then
  ok "P31(iii): tree whose refs/worktree/x points at a commit on base stays SAFE"
else
  bad "P31(iii): wt31s expected SAFE, got '$(verdict "$J_P31" wt31s)'"
fi
}
phase_49
phase_50() {
local BK31 bk31_dirs restore_p31
# P31 refusal pin: with wt31k unnamed, the bare id refuses even though wt31k's only commit-carrying
# reason is worktree-refs and its branch is even with the base — the count is the branch's
# beyond-base commits, so the line says so ("0 branch commit(s) ... ; per-worktree refs hold
# more"); exit 2, nothing removed (SAFE wt31s included), no backup dir written.
err_p31r=$(SYG_WORKTREE_BACKUP_DIR="$T/bk31r" "$TOOL" --repo "$SW31" --apply-hold "$PLAN_P31" 2>&1 >/dev/null); rc_p31r=$?
want_p31r="safe-worktree-clean: --apply-hold refused: plan $PLAN_P31 includes commit-carrying tree .claude/worktrees/wt31k (0 branch commit(s) not on origin/main; per-worktree refs hold more) — only on the owner's yes for that tree: re-run the dry run and apply with --only <tree>"
bk31r_left=$(ls "$T/bk31r" 2>/dev/null)
if [ "$rc_p31r" -eq 2 ] && [ "$err_p31r" = "$want_p31r" ] \
  && [ -d "$SW31W/wt31k" ] && [ -d "$SW31W/wt31s" ] && [ -z "$bk31r_left" ]; then
  ok "P31 refusal: bare id refuses the unnamed worktree-refs tree with the deliberate 0-count line, removing nothing and writing no backup"
else
  bad "P31 refusal: 0-count worktree-refs line (rc=$rc_p31r, wt31k=$([ -d "$SW31W/wt31k" ] && echo ok || echo gone), wt31s=$([ -d "$SW31W/wt31s" ] && echo ok || echo gone), bk31r='$bk31r_left', err='$err_p31r')"
fi

# wt31k is commit-carrying (worktree-refs): apply with every judged tree named via --only
# (the approvable set is unchanged, so PLAN_P31 still matches, and SAFE wt31s still goes as --apply).
SYG_WORKTREE_BACKUP_DIR="$T/bk31" "$TOOL" --repo "$SW31" --apply-hold "${PLAN_P31:-none}" \
  --only "$SW31W/wt31k" --only "$SW31W/wt31s" >/dev/null 2>&1; rc_p31a=$?
sha_sw31=$(printf '%s\0%s' "$SW31" "$SW31W/wt31k" | sha256sum | cut -c1-8)
shopt -s nullglob
bk31_dirs=("$T/bk31"/*/"sweep31--wt31k--$sha_sw31")
shopt -u nullglob
BK31=${bk31_dirs[0]:-}
restore_p31=''
git clone -q "$T/sweep31-origin.git" "$T/p31-clone" 2>/dev/null && [ -d "$T/p31-clone" ] || bad "P31 setup: clone p31-clone"
if [ "$rc_p31a" -eq 0 ] && [ ! -e "$SW31W/wt31k" ] && [ ! -e "$SW31W/wt31s" ] && [ -f "$BK31/reflog.pack" ] \
  && _pipe_out=$(sed -n '/^=== Commits only in reflogs or per-worktree refs (in reflog\.pack) ===$/,/^===/p' "$BK31/changes.txt") && grep -q "^$C_P31 " <<<"$_pipe_out" \
  && _pipe_out=$(sed -n '/^=== Per-worktree refs (refs\/worktree\/\*, refs\/bisect\/\*, refs\/rewritten\/\*) ===$/,/^===/p' "$BK31/changes.txt") && grep -qx "$C_P31 refs/worktree/keep" <<<"$_pipe_out" \
  && restore_p31=$(grep '^  git -C .* update-ref refs/seyag-restored/' "$BK31/README.txt") \
  && eval "$restore_p31" \
  && [ "$(git -C "$SW31" rev-parse -q --verify "refs/seyag-restored/$PLAN_P31/worktree/keep" 2>/dev/null)" = "$C_P31" ] \
  && ! git -C "$SW31" rev-parse -q --verify refs/worktree/keep >/dev/null 2>&1 \
  && ! grep -qE 'update-ref refs/(worktree|bisect|rewritten)/' "$BK31/README.txt" \
  && git -C "$T/p31-clone" index-pack --stdin --fix-thin < "$BK31/reflog.pack" >/dev/null 2>&1 \
  && git -C "$T/p31-clone" cat-file -e "$C_P31^{commit}" 2>/dev/null; then
  ok "P31(ii): --apply-hold packs refs/worktree/keep commit in reflog.pack, lists it in changes.txt, and the README's update-ref line restores it as refs/seyag-restored/<plan>/worktree/keep (no verbatim refs/worktree/keep, and no update-ref line names a verbatim per-worktree ref)"
else
  bad "P31(ii): worktree-refs backup (rc=$rc_p31a, dir='$BK31', cmd='$restore_p31', got='$(git -C "$SW31" rev-parse -q --verify "refs/seyag-restored/$PLAN_P31/worktree/keep" 2>/dev/null)', want='$C_P31')"
fi

}
phase_50
phase_51() {
local SW31B SW31BW
# P31(iv)/(v) non-commit refs/worktree/* tips: a ref at a blob and a ref at an annotated tag object (on an otherwise-unreferenced commit-tree commit) HOLD as worktree-refs-object and are never approvable (the backup packs commits only).
mk_repo sweep31b && [ -d "$T/sweep31b" ] || bad "P31b setup: mk_repo sweep31b"
SW31B="$T/sweep31b"
SW31BW="$SW31B/.claude/worktrees"
add_tree sweep31b wt31blob && [ -d "$SW31BW/wt31blob" ] || bad "P31b setup: add_tree wt31blob"
add_tree sweep31b wt31tag && [ -d "$SW31BW/wt31tag" ] || bad "P31b setup: add_tree wt31tag"
blob_31=$(printf 'blob payload\n' | git -C "$SW31BW/wt31blob" hash-object -w --stdin 2>/dev/null)
[ -n "$blob_31" ] && git -C "$SW31BW/wt31blob" update-ref refs/worktree/blobref "$blob_31" || bad "P31(iv) setup: hash-object -w + update-ref blobref"
[ "$(git -C "$SW31BW/wt31blob" for-each-ref --format='%(objecttype)' refs/worktree/blobref 2>/dev/null)" = blob ] || bad "P31(iv) setup: blobref is not a blob"
tree_31t=$(git -C "$SW31BW/wt31tag" rev-parse 'HEAD^{tree}' 2>/dev/null)
C_P31T=$(git -C "$SW31BW/wt31tag" commit-tree "$tree_31t" -p HEAD -m tagged 2>/dev/null)
[ -n "$C_P31T" ] && git -C "$SW31BW/wt31tag" tag -a -m "p31 tag" p31tmptag "$C_P31T" 2>/dev/null || bad "P31(v) setup: commit-tree + tag -a"
tag_31=$(git -C "$SW31BW/wt31tag" rev-parse refs/tags/p31tmptag 2>/dev/null)
[ -n "$tag_31" ] && git -C "$SW31BW/wt31tag" update-ref refs/worktree/tagref "$tag_31" \
  && git -C "$SW31BW/wt31tag" tag -d p31tmptag >/dev/null 2>&1 || bad "P31(v) setup: update-ref tagref + delete tag"
[ "$(git -C "$SW31BW/wt31tag" for-each-ref --format='%(objecttype)' refs/worktree/tagref 2>/dev/null)" = tag ] \
  && [ -z "$(git -C "$SW31BW/wt31tag" for-each-ref refs/tags/p31tmptag 2>/dev/null)" ] || bad "P31(v) setup: tagref is not a tag object or the temporary tag remains"
J_P31B=$("$TOOL" --repo "$SW31B" --json); rc_p31b=$?
if [ "$rc_p31b" -eq 0 ] && [ "$(verdict "$J_P31B" wt31blob)" = "HOLD:worktree-refs-object" ] \
  && [ "$(approvable_of "$J_P31B" wt31blob)" = "False" ]; then
  ok "P31(iv): tree whose refs/worktree/blobref points at a blob is HOLD:worktree-refs-object and not approvable"
else
  bad "P31(iv): blob ref verdict/approvable (rc=$rc_p31b, verdict='$(verdict "$J_P31B" wt31blob)', approvable='$(approvable_of "$J_P31B" wt31blob)')"
fi
v_p31t=$(verdict "$J_P31B" wt31tag)
if [[ $v_p31t == HOLD:* ]] && [[ ",${v_p31t#HOLD:}," == *,worktree-refs-object,* ]] \
  && [ "$(approvable_of "$J_P31B" wt31tag)" = "False" ]; then
  ok "P31(v): tree whose refs/worktree/tagref points at an annotated tag object is HOLD with worktree-refs-object and not approvable"
else
  bad "P31(v): tag ref verdict/approvable (verdict='$v_p31t', approvable='$(approvable_of "$J_P31B" wt31tag)')"
fi

}
phase_51
phase_52() {
local SW32 SW32W
# P32 moving refs/worktree/* between dry run and --apply-hold invalidates plan id (exit 2, tree kept).
mk_repo sweep32 && [ -d "$T/sweep32" ] || bad "P32 setup: mk_repo sweep32"
SW32="$T/sweep32"
SW32W="$SW32/.claude/worktrees"
add_tree sweep32 wt32 && [ -d "$SW32W/wt32" ] || bad "P32 setup: add_tree wt32"
tree_32=$(git -C "$SW32W/wt32" rev-parse 'HEAD^{tree}' 2>/dev/null)
C1_P32=$(git -C "$SW32W/wt32" commit-tree "$tree_32" -p HEAD -m keep1 2>/dev/null)
C2_P32=$(git -C "$SW32W/wt32" commit-tree "$tree_32" -p HEAD -m keep2 2>/dev/null)
[ -n "$C1_P32" ] && [ -n "$C2_P32" ] && [ "$C1_P32" != "$C2_P32" ] \
  && git -C "$SW32W/wt32" update-ref refs/worktree/keep "$C1_P32" || bad "P32 setup: update-ref C1_P32"
PLAN_P32=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW32" --json))
[ -n "$PLAN_P32" ] || bad "P32 setup: PLAN_P32"
git -C "$SW32W/wt32" update-ref refs/worktree/keep "$C2_P32" || bad "P32 setup: move refs/worktree/keep to C2_P32"
err_p32=$(SYG_WORKTREE_BACKUP_DIR="$T/bk32" "$TOOL" --repo "$SW32" --apply-hold "${PLAN_P32:-none}" 2>&1 >/dev/null); rc_p32=$?
if [ "$rc_p32" -eq 2 ] && [ -d "$SW32W/wt32" ] && grep -q 'hold plan changed' <<<"$err_p32"; then
  ok "P32: moving refs/worktree/keep between dry run and --apply-hold invalidates plan id (rc 2, tree kept)"
else
  bad "P32: moving refs/worktree/keep (rc=$rc_p32, err='$err_p32')"
fi

}
phase_52
phase_53() {
local SW33W WT33 p33 ref_state_p33
# P33 batch hash-object parity: 3 untracked files (1 regular, 1 symlink, 1 newline-named) + 1 ignored file match reference per-file formula.
mk_repo sweep33 && [ -d "$T/sweep33" ] || bad "P33 setup: mk_repo sweep33"
SW33="$T/sweep33"
SW33W="$SW33/.claude/worktrees"
WT33="$SW33W/wt33"
add_tree sweep33 wt33 && [ -d "$WT33" ] || bad "P33 setup: add_tree wt33"
echo one > "$WT33/u1.txt" \
  && ln -s a.txt "$WT33/ulink" \
  && echo two > "$WT33/"$'u\nnl.txt' \
  && echo three > "$WT33/extra.log" \
  && [ -f "$WT33/u1.txt" ] && [ -L "$WT33/ulink" ] && [ -f "$WT33/"$'u\nnl.txt' ] && [ -f "$WT33/extra.log" ] \
  || bad "P33 setup: create files"
# The reference mirrors tree_state_sha's stream exactly, rc sentinels included (all children
# succeed on a healthy tree, the batch covers u1.txt and extra.log: batch=0:0).
ref_state_p33=$(
  {
    printf '\001atrisk=%s\0' 0
    git -C "$WT33" status --porcelain=v1 -z --ignored --untracked-files=all; rc33=$?
    printf '\001status=%s\0' "$rc33"
    git -C "$WT33" diff --binary HEAD; rc33=$?
    printf '\001diff=%s\0' "$rc33"
    git -C "$WT33" diff --binary --cached HEAD; rc33=$?
    printf '\001diffcached=%s\0' "$rc33"
    printf '\001batch=%s\0' "0:0"
    for p33 in $'u\nnl.txt' u1.txt ulink extra.log; do
      rc33=0
      if [ -L "$WT33/$p33" ]; then
        h33=$(readlink -- "$WT33/$p33") || rc33=$?
      else
        h33=$(git -C "$WT33" hash-object --no-filters -- "$p33") || rc33=$?
      fi
      printf '%s\0%s\0' "$p33" "${h33:-}"
      printf '\001hash=%s\0' "$rc33"
    done
    git -C "$WT33" for-each-ref --format='%(objectname) %(refname)' refs/worktree/ refs/bisect/ refs/rewritten/; rc33=$?
    printf '\001foreachref=%s\0' "$rc33"
  } | sha256sum | cut -d' ' -f1
)
head_p33=$(git -C "$WT33" rev-parse HEAD)
reasons_p33=$(printf '%s\n' \
  $'untracked-new\tu\nnl.txt is untracked and not on origin/main' \
  $'untracked-new\tu1.txt is untracked and not on origin/main' \
  $'untracked-new\tulink is untracked and not on origin/main' \
  $'ignored\textra.log is ignored and not a safe-clean cache name or a declared regenerable path' \
  | LC_ALL=C sort)
ref_plan_p33=$(printf '%s\0%s\0%s\0%s\0%s\0' "$WT33" "worktree-agent-wt33" "$head_p33" "$reasons_p33" "$ref_state_p33" | sha256sum | cut -c1-12)
PLAN_P33=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW33" --json))
if [ -n "$PLAN_P33" ] && [ "$PLAN_P33" = "$ref_plan_p33" ]; then
  ok "P33: batched hash-object hold_plan ($PLAN_P33) matches old per-file formula with regular, symlink, and newline-named files"
else
  bad "P33: batched hash-object parity (got '$PLAN_P33', want '$ref_plan_p33')"
fi

}
phase_53
phase_54() {
local SW33B ref1_p33b ref2_p33b
# P33b batch path hygiene: untracked `a` and `"a"` (literal quotes in the name) must not collide in the batch (git C-unquotes a stdin-paths line starting with a quote); hold_plan equals the old per-file formula and changes when `"a"` changes.
mk_repo sweep33b && [ -d "$T/sweep33b" ] || bad "P33b setup: mk_repo sweep33b"
SW33B="$T/sweep33b"
WT33B="$SW33B/.claude/worktrees/wt33b"
add_tree sweep33b wt33b && [ -d "$WT33B" ] || bad "P33b setup: add_tree wt33b"
printf 'one\n' > "$WT33B/a" \
  && printf 'two\n' > "$WT33B/"'"a"' \
  && [ -f "$WT33B/a" ] && [ -f "$WT33B/"'"a"' ] \
  || bad "P33b setup: create a and quoted-name files"
ref1_p33b=$(ref_plan_p33b)
PLAN1_P33B=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW33B" --json))
printf 'three\n' > "$WT33B/"'"a"' || bad "P33b setup: rewrite quoted-name file"
ref2_p33b=$(ref_plan_p33b)
PLAN2_P33B=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$SW33B" --json))
if [ -n "$PLAN1_P33B" ] && [ "$PLAN1_P33B" = "$ref1_p33b" ] \
  && [ -n "$PLAN2_P33B" ] && [ "$PLAN2_P33B" = "$ref2_p33b" ] && [ "$PLAN1_P33B" != "$PLAN2_P33B" ]; then
  ok "P33b: hold_plan matches the per-file formula for untracked a and \"a\", and changes when \"a\" changes"
else
  bad "P33b: quoted-name batch parity (plan1='$PLAN1_P33B' want '$ref1_p33b'; plan2='$PLAN2_P33B' want '$ref2_p33b')"
fi

}
phase_54
phase_55() {
# P34 SYG_WORKTREE_RUN_STAMP validation: ../x, a/b and a set-but-empty value exit 2 with message prefix; no dir created under backup root.
err_p34a=$(SYG_WORKTREE_BACKUP_DIR="$T/bk34" SYG_WORKTREE_RUN_STAMP="../x" "$TOOL" --repo "$SW33" 2>&1 >/dev/null); rc_p34a=$?
err_p34b=$(SYG_WORKTREE_BACKUP_DIR="$T/bk34" SYG_WORKTREE_RUN_STAMP="a/b" "$TOOL" --repo "$SW33" 2>&1 >/dev/null); rc_p34b=$?
err_p34c=$(SYG_WORKTREE_BACKUP_DIR="$T/bk34" SYG_WORKTREE_RUN_STAMP="" "$TOOL" --repo "$SW33" 2>&1 >/dev/null); rc_p34c=$?
if [ "$rc_p34a" -eq 2 ] && [ "$rc_p34b" -eq 2 ] && [ "$rc_p34c" -eq 2 ] \
  && [[ $err_p34a == "safe-worktree-clean: SYG_WORKTREE_RUN_STAMP is internal and must be a plain name: ../x"* ]] \
  && [[ $err_p34b == "safe-worktree-clean: SYG_WORKTREE_RUN_STAMP is internal and must be a plain name: a/b"* ]] \
  && [[ $err_p34c == "safe-worktree-clean: SYG_WORKTREE_RUN_STAMP is internal and must be a plain name: "* ]] \
  && [ ! -e "$T/bk34" ] && [ ! -e "$T/x" ]; then
  ok "P34: invalid SYG_WORKTREE_RUN_STAMP values ../x, a/b and set-but-empty exit 2 with plain-name error and create no backup dir"
else
  bad "P34: SYG_WORKTREE_RUN_STAMP validation (rc_a=$rc_p34a, err_a='$err_p34a', rc_b=$rc_p34b, err_b='$err_p34b', rc_c=$rc_p34c, err_c='$err_p34c')"
fi

}
phase_55
exit $fail
