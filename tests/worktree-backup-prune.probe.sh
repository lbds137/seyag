#!/bin/bash
# Retention checks for bin/worktree-backup-prune (TASK-524): dry run by default, the strictly-greater-than
# window, the run-directory name and symlink rules, the knob and --exclude handling, the missing-root note,
# and the safe-worktree-clean --apply-hold integration, single repo and multi-repo sweep (rows 1-15).
# Fixture and shared helpers: tests/safe-worktree-clean-fixture.sh (hermetic HOME, EXIT trap, cd into $T).
# Usage: tests/worktree-backup-prune.probe.sh   (from anywhere)

REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/safe-worktree-clean-fixture.sh
. "$REPO_TESTS/safe-worktree-clean-fixture.sh" || { echo "FAIL: cannot source tests/safe-worktree-clean-fixture.sh"; exit 1; }

PRUNE="$ROOT/plugins/seyag/bin/worktree-backup-prune"
# Run-directory names are local-time stamps: stamp takes a date(1) expression, stamp_secs_ago a count of seconds.
stamp() { date -d "$1" +%Y-%m-%dT%H%M%S; }
stamp_secs_ago() { date -d "@$(( $(date +%s) - $1 ))" +%Y-%m-%dT%H%M%S; }
mkrun() { mkdir -p "$1" && echo payload > "$1/tree.tgz"; } # $1 run dir path
newroot() { # $1 name -> a fresh backup root path (resolved, created)
  local r; r=$(realpath -m -- "$T/$1"); mkdir -p "$r"; printf '%s\n' "$r"
}

# 1 default dry run: an old run dir survives, the output lists it as a would-prune candidate.
BK=$(newroot b1); OLD=$(stamp '10 days ago'); mkrun "$BK/$OLD"
out1=$(SYG_WORKTREE_BACKUP_DIR="$BK" "$PRUNE"); rc1=$?
if [ "$rc1" -eq 0 ] && [ -d "$BK/$OLD" ] && grep -qF "would prune: $BK/$OLD (" <<<"$out1" \
  && grep -qxF "kept: 0 run(s) within 7 days" <<<"$out1"; then
  ok "1: default is a dry run: the old run dir survives and is listed as would prune"
else
  bad "1: dry run (rc=$rc1, out='$out1')"
fi

# 2 --apply removes a run dir older than 7 days.
BK=$(newroot b2); OLD=$(stamp '10 days ago'); mkrun "$BK/$OLD"
out2=$(SYG_WORKTREE_BACKUP_DIR="$BK" "$PRUNE" --apply); rc2=$?
if [ "$rc2" -eq 0 ] && [ ! -e "$BK/$OLD" ] && grep -qxF "pruned: $BK/$OLD" <<<"$out2"; then
  ok "2: --apply removes a 10-day-old run dir and reports pruned"
else
  bad "2: --apply on a 10-day-old dir (rc=$rc2, out='$out2')"
fi

# 3 a 6-day-old dir and one a minute INSIDE the window survive --apply; one a minute PAST it is pruned (both sides of the strict boundary).
BK=$(newroot b3); SIX=$(stamp "6 days ago"); EDGE=$(stamp_secs_ago $((7 * 86400 - 60))); PAST=$(stamp_secs_ago $((7 * 86400 + 60)))
mkrun "$BK/$SIX"; mkrun "$BK/$EDGE"; mkrun "$BK/$PAST"
out3=$(SYG_WORKTREE_BACKUP_DIR="$BK" "$PRUNE" --apply); rc3=$?
if [ "$rc3" -eq 0 ] && [ -d "$BK/$SIX" ] && [ -d "$BK/$EDGE" ] && [ ! -e "$BK/$PAST" ] \
  && grep -qxF "kept: 2 run(s) within 7 days" <<<"$out3" && grep -qxF "pruned: $BK/$PAST" <<<"$out3"; then
  ok "3: 6 days and 7-days-minus-1-minute survive --apply; 7-days-plus-1-minute is pruned"
else
  bad "3: window edges (rc=$rc3, out='$out3')"
fi

# 4 KEEP_DAYS=1 prunes a 2-day-old dir and keeps a 12-hour-old one.
BK=$(newroot b4); TWO=$(stamp '2 days ago'); HALF=$(stamp '12 hours ago')
mkrun "$BK/$TWO"; mkrun "$BK/$HALF"
out4=$(SYG_WORKTREE_BACKUP_KEEP_DAYS=1 SYG_WORKTREE_BACKUP_DIR="$BK" "$PRUNE" --apply); rc4=$?
if [ "$rc4" -eq 0 ] && [ ! -e "$BK/$TWO" ] && [ -d "$BK/$HALF" ] && grep -qxF "kept: 1 run(s) within 1 days" <<<"$out4"; then
  ok "4: KEEP_DAYS=1 prunes the 2-day-old dir and keeps the 12-hour-old one"
else
  bad "4: KEEP_DAYS=1 (rc=$rc4, out='$out4')"
fi

# 5 non-matching names and a symlinked run dir are never removed, even when old; the symlink target survives.
BK=$(newroot b5); OLD=$(stamp '10 days ago'); TGT=$(realpath -m -- "$T/b5-target"); mkdir -p "$TGT"
echo precious > "$TGT/precious.txt"
echo note > "$BK/notes.txt"
mkdir -p "$BK/keep-me" "$BK/2026-13-45T000000"
ln -s "$TGT" "$BK/$OLD"
out5=$(SYG_WORKTREE_BACKUP_DIR="$BK" "$PRUNE" --apply); rc5=$?
if [ "$rc5" -eq 0 ] && [ -f "$BK/notes.txt" ] && [ -d "$BK/keep-me" ] && [ -d "$BK/2026-13-45T000000" ] \
  && [ -L "$BK/$OLD" ] && [ -f "$TGT/precious.txt" ] \
  && ! grep -qE "pruned: |would prune: " <<<"$out5"; then
  ok "5: notes.txt, keep-me/, the unparseable 2026-13-45T000000 and a symlinked run dir all survive; the symlink target survives"
else
  bad "5: non-matching and symlink safety (rc=$rc5, out='$out5')"
fi

# 6 a bad knob (abc, -1, empty) exits 2, names the variable and removes nothing.
BK=$(newroot b6); OLD=$(stamp '10 days ago'); mkrun "$BK/$OLD"
ok6=true
for v in abc -1 ""; do
  err6=$(SYG_WORKTREE_BACKUP_KEEP_DAYS="$v" SYG_WORKTREE_BACKUP_DIR="$BK" "$PRUNE" --apply 2>&1 >/dev/null); rc6=$?
  if [ "$rc6" -ne 2 ] || [ ! -d "$BK/$OLD" ] || ! grep -qF SYG_WORKTREE_BACKUP_KEEP_DAYS <<<"$err6"; then
    ok6=false
    bad "6: knob value '$v' (rc=$rc6, err='$err6', dir=$([ -d "$BK/$OLD" ] && echo kept || echo gone))"
  fi
done
$ok6 && ok "6: knob values abc, -1 and empty exit 2 naming the variable, and remove nothing"

# 7 --exclude DIR protects an otherwise-old dir; the other old dir is still pruned.
BK=$(newroot b7); PROT=$(stamp '10 days ago'); GONE=$(stamp '20 days ago')
mkrun "$BK/$PROT"; mkrun "$BK/$GONE"
out7=$(SYG_WORKTREE_BACKUP_DIR="$BK" "$PRUNE" --apply --exclude "$BK/$PROT"); rc7=$?
if [ "$rc7" -eq 0 ] && [ -d "$BK/$PROT" ] && [ ! -e "$BK/$GONE" ] \
  && grep -qxF "skipped (excluded): $BK/$PROT" <<<"$out7"; then
  ok "7: --exclude protects the named 10-day-old dir and the 20-day-old one is pruned"
else
  bad "7: --exclude (rc=$rc7, out='$out7')"
fi

# 8 a missing backup root exits 0 and prints the note, with and without --apply.
MISS=$(realpath -m -- "$T/no-such-root")
out8a=$(SYG_WORKTREE_BACKUP_DIR="$MISS" "$PRUNE"); rc8a=$?
out8b=$(SYG_WORKTREE_BACKUP_DIR="$MISS" "$PRUNE" --apply); rc8b=$?
if [ "$rc8a" -eq 0 ] && [ "$rc8b" -eq 0 ] && [ "$out8a" = "no backup dir: $MISS" ] && [ "$out8b" = "no backup dir: $MISS" ]; then
  ok "8: a missing backup root exits 0 with 'no backup dir: <root>'"
else
  bad "8: missing root (rc=$rc8a/$rc8b, out='$out8a' / '$out8b')"
fi

# 9 safe-worktree-clean integration: after a successful --apply-hold, a planted old run dir is pruned and the
# run dir just written survives; with SYG_WORKTREE_BACKUP_PRUNE=0 the old one stays.
# Sets RES to old-gone:<run dir>, old-kept:<run dir>, or a setup/no-run marker. Not run in a subshell: mk_repo
# builds the shared template in the parent shell.
apply_hold_case() { # $1 repo name, $2 backup root, $3 env assignment or empty
  local repo=$1 bk=$2 pe=$3 plan old run
  RES="setup"
  mk_repo "$repo" && [ -d "$T/$repo" ] || return 0
  add_tree "$repo" held && [ -d "$T/$repo/.claude/worktrees/held" ] || return 0
  echo extra > "$T/$repo/.claude/worktrees/held/extra.txt"
  plan=$(SYG_WORKTREE_BACKUP_DIR="$bk" "$TOOL" --repo "$T/$repo" | sed -n 's/^hold plan: \([0-9a-f]\{12\}\)$/\1/p')
  [ -n "$plan" ] || { RES="setup-plan"; return 0; }
  old=$(stamp '10 days ago'); mkrun "$bk/$old"
  run=$(env $pe SYG_WORKTREE_BACKUP_DIR="$bk" "$TOOL" --repo "$T/$repo" --apply-hold "$plan" | sed -n 's/^backups: //p')
  if [ -z "$run" ] || [ ! -d "$run" ]; then RES="no-run"; return 0; fi
  if [ -e "$bk/$old" ]; then RES="old-kept:$run"; else RES="old-gone:$run"; fi
}
BK9=$(newroot b9); apply_hold_case bkp9 "$BK9" ""; res9=$RES
BK9B=$(newroot b9b); apply_hold_case bkp9b "$BK9B" "SYG_WORKTREE_BACKUP_PRUNE=0"; res9b=$RES
if [[ $res9 == old-gone:* ]] && [ -d "${res9#old-gone:}" ] && [[ $res9b == old-kept:* ]] && [ -d "${res9b#old-kept:}" ]; then
  ok "9: --apply-hold prunes the old run dir and keeps the one it wrote; SYG_WORKTREE_BACKUP_PRUNE=0 keeps the old one"
else
  bad "9: apply-hold integration (default='$res9', prune-off='$res9b')"
fi

# 10 a removal that fails exits 3 and leaves the candidate (an unwritable root cannot unlink its children). Skipped as root.
BK=$(newroot b10); OLD=$(stamp '10 days ago'); mkrun "$BK/$OLD"; chmod a-w "$BK"
if [ "$(id -u)" -eq 0 ]; then
  ok "10: skipped (running as root, an unwritable root does not stop rm)"
else
  out10=$(SYG_WORKTREE_BACKUP_DIR="$BK" "$PRUNE" --apply 2>&1); rc10=$?
  if [ "$rc10" -eq 3 ] && [ -d "$BK/$OLD" ] && ! grep -q '^pruned: ' <<<"$out10"; then
    ok "10: a failing removal exits 3 and the candidate stays"
  else
    bad "10: failing removal (rc=$rc10, out='$out10')"
  fi
fi
chmod u+w "$BK"

# 11 the multi-repo sweep parent prunes too: --repo A --repo B --apply-hold <sweep id> removes an old run dir and
# keeps the run it wrote (the parent never reaches the single-repo tail, so it has its own call).
sweep_case() { # $1 backup root; sets RES like apply_hold_case
  local bk=$1 plan old run r
  RES="setup"
  for r in bkswa bkswb; do
    mk_repo "$r" && [ -d "$T/$r" ] || return 0
    add_tree "$r" held && [ -d "$T/$r/.claude/worktrees/held" ] || return 0
    echo extra > "$T/$r/.claude/worktrees/held/extra.txt"
  done
  plan=$(SYG_WORKTREE_BACKUP_DIR="$bk" "$TOOL" --repo "$T/bkswa" --repo "$T/bkswb" | sed -n 's/^sweep plan: \([0-9a-f]\{12\}\)$/\1/p')
  [ -n "$plan" ] || { RES="setup-plan"; return 0; }
  old=$(stamp '10 days ago'); mkrun "$bk/$old"
  run=$(SYG_WORKTREE_BACKUP_DIR="$bk" "$TOOL" --repo "$T/bkswa" --repo "$T/bkswb" --apply-hold "$plan" | sed -n 's/^backups: //p')
  if [ -z "$run" ] || [ ! -d "$run" ]; then RES="no-run"; return 0; fi
  if [ -e "$bk/$old" ]; then RES="old-kept:$run"; else RES="old-gone:$run"; fi
}
BK11=$(newroot b11); sweep_case "$BK11"; res11=$RES
if [[ $res11 == old-gone:* ]] && [ -d "${res11#old-gone:}" ]; then
  ok "11: the multi-repo sweep --apply-hold prunes the old run dir and keeps the run it wrote"
else
  bad "11: sweep integration ($res11)"
fi

# 12-15 the other triggers and the automatic call's guards. elig_case: $1 backup root, $2 mode (hold|eligible),
# $3 extra env assignment or empty, then repo names (one = single repo, two = multi-repo sweep). It plants a
# 10-day-old and a 12-hour-old run dir, runs the tool, and sets OLD_RUN, RECENT_RUN, ELIG_OUT, ELIG_RC. Not run
# in a subshell: mk_repo builds the shared template in the parent shell.
elig_case() {
  local bk=$1 mode=$2 pe=$3 r plan old recent args=()
  shift 3
  OLD_RUN="" RECENT_RUN="" ELIG_OUT="setup" ELIG_RC=99
  for r in "$@"; do
    mk_repo "$r" && [ -d "$T/$r" ] || return 0
    add_tree "$r" held && [ -d "$T/$r/.claude/worktrees/held" ] || return 0
    echo extra > "$T/$r/.claude/worktrees/held/extra.txt"
    args+=(--repo "$T/$r")
  done
  old=$(stamp '10 days ago'); recent=$(stamp '12 hours ago')
  mkrun "$bk/$old"; mkrun "$bk/$recent"; OLD_RUN="$bk/$old"; RECENT_RUN="$bk/$recent"
  if [ "$mode" = eligible ]; then
    ELIG_OUT=$(env SYG_WORKTREE_ELIGIBLE_REASONS=untracked-new $pe SYG_WORKTREE_BACKUP_DIR="$bk" "$TOOL" "${args[@]}" --apply-eligible 2>&1); ELIG_RC=$?
  else
    plan=$(SYG_WORKTREE_BACKUP_DIR="$bk" "$TOOL" "${args[@]}" | sed -n -e 's/^sweep plan: \([0-9a-f]\{12\}\)$/\1/p' -e 's/^hold plan: \([0-9a-f]\{12\}\)$/\1/p' | head -n1)
    [ -n "$plan" ] || { ELIG_OUT="setup-plan"; return 0; }
    ELIG_OUT=$(env $pe SYG_WORKTREE_BACKUP_DIR="$bk" "$TOOL" "${args[@]}" --apply-hold "$plan" 2>&1); ELIG_RC=$?
  fi
}

# 12 single-repo --apply-eligible triggers the prune: the 10-day-old run dir goes, the 12-hour-old one stays.
BK12=$(newroot b12); elig_case "$BK12" eligible "" bkel12
if [ "$ELIG_RC" -eq 0 ] && [ ! -e "$OLD_RUN" ] && [ -d "$RECENT_RUN" ] && grep -qxF "pruned: $OLD_RUN" <<<"$ELIG_OUT"; then
  ok "12: single-repo --apply-eligible prunes the old run dir and keeps the recent one"
else
  bad "12: --apply-eligible single repo (rc=$ELIG_RC, old='$OLD_RUN', out='$ELIG_OUT')"
fi

# 13 a multi-repo --apply-eligible sweep prunes from the parent (the parent holds no plan id of its own).
BK13=$(newroot b13); elig_case "$BK13" eligible "" bkel13a bkel13b
if [ "$ELIG_RC" -eq 0 ] && [ ! -e "$OLD_RUN" ] && [ -d "$RECENT_RUN" ]; then
  ok "13: a multi-repo --apply-eligible sweep prunes the old run dir"
else
  bad "13: --apply-eligible sweep (rc=$ELIG_RC, old='$OLD_RUN', out='$ELIG_OUT')"
fi

# 14 SYG_WORKTREE_BACKUP_KEEP_DAYS=0 is raised to 1 on the automatic call: the 12-hour-old run dir survives.
BK14=$(newroot b14); elig_case "$BK14" hold "SYG_WORKTREE_BACKUP_KEEP_DAYS=0" bkkd14
if [ "$ELIG_RC" -eq 0 ] && [ ! -e "$OLD_RUN" ] && [ -d "$RECENT_RUN" ]; then
  ok "14: KEEP_DAYS=0 on the automatic call keeps the 12-hour-old run dir and prunes the 10-day-old one"
else
  bad "14: KEEP_DAYS=0 raise (rc=$ELIG_RC, old='$OLD_RUN', out='$ELIG_OUT')"
fi

# 15 a prune that fails (an invalid knob value exits 2) only warns: safe-worktree-clean still exits 0 and the old dir stays.
BK15=$(newroot b15); elig_case "$BK15" hold "SYG_WORKTREE_BACKUP_KEEP_DAYS=abc" bkfl15
if [ "$ELIG_RC" -eq 0 ] && [ -d "$OLD_RUN" ] && grep -qF "warning: backup prune failed (exit 2)" <<<"$ELIG_OUT"; then
  ok "15: a failing automatic prune warns on stderr and leaves safe-worktree-clean's exit at 0"
else
  bad "15: prune-failure warning (rc=$ELIG_RC, out='$ELIG_OUT')"
fi

exit $fail
