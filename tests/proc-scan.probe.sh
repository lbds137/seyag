#!/bin/bash
# The shared /proc scan (lib/proc_scan.sh, run by lib/proc_scan.py) as bin/safe-worktree-clean calls it. A scan
# that prints nothing, exits non-zero, hangs past its deadline or has no helper holds the tree
# (HOLD:proc-unreadable): an unfinished scan is never read as "no process". A python3 shim first on PATH makes
# the scan fail (SHIM=empty, SHIM=rc7, SHIM=hang) or lets only the first scan through (SHIM=first); rows 1-7
# cover the cleaner's dry run, --apply, the --apply-hold re-check, --locks-apply and a copy without the helper.
# Row 8 sources the helper and checks its others mode straight through.
# Fixture and shared helpers: tests/safe-worktree-clean-fixture.sh.
# Usage: tests/proc-scan.probe.sh   (from anywhere)

REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/safe-worktree-clean-fixture.sh
. "$REPO_TESTS/safe-worktree-clean-fixture.sh" || { echo "FAIL: cannot source tests/safe-worktree-clean-fixture.sh"; exit 1; }
HELPER="$ROOT/plugins/seyag/lib/proc_scan.sh"

# The python3 shim, first on PATH. It acts only on the scan call (a */proc_scan.py argument, or the base's
# inline " - use " / " - git " form) and passes every other call through. REAL is found before PATH changes.
REAL_PY=$(type -P python3)
mkdir -p "$T/shimbin"
{ printf '#!/bin/bash\nREAL=%q\n' "$REAL_PY"; cat <<'SHIM'
helper=false
for a in "$@"; do case $a in */proc_scan.py) helper=true ;; esac; done
scan=$helper
case " $* " in *" - use "*|*" - git "*) scan=true ;; esac
$scan || exec "$REAL" "$@"
case ${SHIM:-} in
  empty) exit 0 ;;
  rc7) exit 7 ;;
  first)
    n=$(( $(cat "$(dirname "$0")/count" 2>/dev/null || echo 0) + 1 ))
    echo "$n" > "$(dirname "$0")/count"
    [ "$n" -eq 1 ] && exec "$REAL" "$@"
    exit 0 ;;
  hang)
    if $helper; then
      if [ "$1" = -I ]; then shift; fi
      if [ "$1" = -B ]; then shift; fi
      exec "$REAL" -I -B -c "$(cat "$(dirname "$0")/hang-prelude.py")" "$@"
    fi ;;
esac
exec "$REAL" "$@"
SHIM
} > "$T/shimbin/python3"
chmod +x "$T/shimbin/python3"
# hang: the real scan with a 1 s alarm, and realpath (the first call a scan makes on a path) hangs for 60 s
cat > "$T/shimbin/hang-prelude.py" <<'PY'
import os, runpy, signal, sys, time
_alarm = signal.alarm
signal.alarm = lambda _seconds: _alarm(1)
os.path.realpath = lambda *_a, **_k: time.sleep(60)
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")
PY
SHIMPATH="$T/shimbin:$PATH"

# Rows 1-4: one fixture repo with one otherwise SAFE tree.
mk_repo pscan && [ -d "$T/pscan" ] || bad "setup: mk_repo pscan"
PS="$T/pscan"; PSW="$PS/.claude/worktrees"
add_tree pscan safe && [ -d "$PSW/safe" ] || bad "setup: add_tree safe"

# 1 positive control: through the shimmed PATH without SHIM, the tree is SAFE
J=$(PATH="$SHIMPATH" "$TOOL" --repo "$PS" --json)
expect "$J" safe SAFE "1 positive control: the shimmed PATH without SHIM"

# 2 a scan that finishes without its end marker, or with a bad exit status, holds the tree
J=$(SHIM=empty PATH="$SHIMPATH" "$TOOL" --repo "$PS" --json)
expect "$J" safe HOLD:proc-unreadable "2a SHIM=empty: a scan that prints nothing holds the tree"
d=$(reason_msg "$J" safe)
if [[ $d == *"no end marker"* ]]; then ok "2a the detail says no end marker"; else bad "2a detail '$d'"; fi
J=$(SHIM=rc7 PATH="$SHIMPATH" "$TOOL" --repo "$PS" --json)
expect "$J" safe HOLD:proc-unreadable "2b SHIM=rc7: a scan that exits 7 holds the tree"
d=$(reason_msg "$J" safe)
if [[ $d == *"exit 7"* ]]; then ok "2b the detail says exit 7"; else bad "2b detail '$d'"; fi

# 3 --apply under an unreadable /proc removes nothing
SHIM=empty PATH="$SHIMPATH" "$TOOL" --repo "$PS" --apply >/dev/null 2>&1
if [ -d "$PSW/safe" ]; then ok "3 SHIM=empty --apply keeps the tree"; else bad "3 SHIM=empty --apply removed the tree"; fi

# 4 the re-check before removal: a held tree's plan is taken without the shim; the first scan (the judge)
# passes and the second (the re-check in --apply-hold) prints nothing, so the tree is kept with exit 3
mk_repo pscan4 && [ -d "$T/pscan4" ] || bad "4 setup: mk_repo pscan4"
S4="$T/pscan4"; W4="$S4/.claude/worktrees"
add_tree pscan4 held && [ -d "$W4/held" ] || bad "4 setup: add_tree held"
echo u > "$W4/held/u.txt"
PLAN4=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")' < <("$TOOL" --repo "$S4" --json))
[ -n "$PLAN4" ] || bad "4 setup: no hold plan"
rm -f "$T/shimbin/count"
J4=$(SHIM=first SYG_WORKTREE_BACKUP_DIR="$T/bk4" PATH="$SHIMPATH" "$TOOL" --repo "$S4" --apply-hold "$PLAN4" --json); rc4=$?
act4=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["worktrees"][0]["action"] or "")' "$J4")
if [ "$rc4" -eq 3 ] && [ -d "$W4/held" ] && [[ $act4 == *"cannot scan /proc"* ]]; then
  ok "4 the re-check's empty scan exits 3, keeps the tree, and says cannot scan /proc"
else
  bad "4 re-check (rc=$rc4, scans=$(cat "$T/shimbin/count" 2>/dev/null), action='$act4')"
fi

# 5 --locks-apply on a stale lock: an unreadable scan keeps the lock; without the shim the lock is deleted
mk_repo pscan5 && [ -d "$T/pscan5" ] || bad "5 setup: mk_repo pscan5"
L5="$T/pscan5"; add_tree pscan5 w1
lc5=$(git -C "$L5" rev-parse --path-format=absolute --git-common-dir)
: > "$lc5/index.lock"; touch -d '20 minutes ago' "$lc5/index.lock"
out5=$(SHIM=empty PATH="$SHIMPATH" "$TOOL" --repo "$L5" --locks-apply)
if [ -e "$lc5/index.lock" ] && grep -q "HOLD:proc-unreadable  $lc5/index.lock" <<<"$out5"; then
  ok "5 SHIM=empty --locks-apply keeps the stale lock with HOLD:proc-unreadable"
else
  bad "5 SHIM=empty --locks-apply"; printf '%s\n' "$out5"
fi
out5b=$(PATH="$SHIMPATH" "$TOOL" --repo "$L5" --locks-apply)
if [ ! -e "$lc5/index.lock" ] && grep -q "STALE  $lc5/index.lock .*deleted" <<<"$out5b"; then
  ok "5 control without SHIM: the stale lock is deleted"
else
  bad "5 control without SHIM"; printf '%s\n' "$out5b"
fi

# 6 a copy of bin and hooks with no lib/: the helper is missing, so the tree is held
mkdir "$T/plug" && cp -a "$ROOT/plugins/seyag/bin" "$ROOT/plugins/seyag/hooks" "$T/plug/" || bad "6 setup: copy bin and hooks"
J6=$(PATH="$SHIMPATH" "$T/plug/bin/safe-worktree-clean" --repo "$PS" --json)
expect "$J6" safe HOLD:proc-unreadable "6 a copy with no lib/ holds the tree"
d=$(reason_msg "$J6" safe)
if [[ $d == *"no scan helper"* ]]; then ok "6 the detail says no scan helper"; else bad "6 detail '$d'"; fi

# 7 the deadline: the scan is killed by its alarm within 20 s and the tree is held with exit 142
t7=$SECONDS
J7=$(SHIM=hang PATH="$SHIMPATH" timeout 40 "$TOOL" --repo "$PS" --json); rc7=$?
el7=$((SECONDS - t7))
expect "$J7" safe HOLD:proc-unreadable "7 SHIM=hang: the scan dies at its deadline and the tree is held"
d=$(reason_msg "$J7" safe)
if [[ $d == *"exit 142"* ]] && [ "$el7" -lt 20 ]; then
  ok "7 the run ends in $el7 s with exit 142 in the detail (rc $rc7)"
else
  bad "7 deadline (rc $rc7, ${el7} s, detail '$d')"
fi

# 8 the helper's others mode, straight through lib/proc_scan.sh: S is a bash in X that starts a background child in
# X; others lists an unrelated process of the probe, neither S nor its child; use lists all three.
X8=$T/others-x; mkdir -p "$X8"; X8=$(realpath "$X8")
S8="$T/others-s.sh"
cat > "$S8" <<'S'
#!/bin/bash
# S for proc-scan row 8: args are mode, X, helper. It starts a background child with its cwd in X, then asks.
mode=$1 X=$2
. "$3" || exit 9
(cd "$X" && exec sleep 300) & kid=$!
for _i in $(seq 1 250); do case $(tr '\0' ' ' < "/proc/$kid/cmdline" 2>/dev/null) in sleep*) break ;; esac; sleep 0.02; done
echo "self=$$"; echo "kid=$kid"
proc_scan got "$mode" "$$" "$X"; echo "rc=$?"
for ((i = 1; i < ${#got[@]}; i += 3)); do echo "pid ${got[i]}"; done
kill "$kid" 2>/dev/null; wait "$kid" 2>/dev/null
S
(cd "$X8" && exec sleep 300) & OTH=$!
PIDS+=("$OTH")
wait_exec "$OTH"
out8o=$(cd "$X8" && bash "$S8" others "$X8" "$HELPER")
out8u=$(cd "$X8" && bash "$S8" use "$X8" "$HELPER")
self_o=$(sed -n 's/^self=//p' <<<"$out8o"); kid_o=$(sed -n 's/^kid=//p' <<<"$out8o"); pids_o=$(sed -n 's/^pid //p' <<<"$out8o")
self_u=$(sed -n 's/^self=//p' <<<"$out8u"); kid_u=$(sed -n 's/^kid=//p' <<<"$out8u"); pids_u=$(sed -n 's/^pid //p' <<<"$out8u")
if grep -qx "$OTH" <<<"$pids_o" && ! grep -qx "$self_o" <<<"$pids_o" && ! grep -qx "$kid_o" <<<"$pids_o"; then
  ok "8a others lists the unrelated process and neither S nor its background child"
else
  bad "8a others"; printf '%s\n' "$out8o"
fi
if grep -qx "$OTH" <<<"$pids_u" && grep -qx "$self_u" <<<"$pids_u" && grep -qx "$kid_u" <<<"$pids_u"; then
  ok "8b use lists the unrelated process, S and its background child"
else
  bad "8b use"; printf '%s\n' "$out8u"
fi

# 9 the trailer parse, straight through copies of lib/proc_scan.sh: a garbled rc trailer (non-digit junk after
# rc=, what a broken producer prints) is not read as an rc ("no exit status", element kept); a digits-only
# trailer still parses (positive control). The helper prints its own trailer, so the garbled one comes from a
# copy whose printf is garbled.
mkdir "$T/lib9" && cp "$ROOT/plugins/seyag/lib/proc_scan.sh" "$T/lib9/" || bad "9 setup: copy the helper"
mkdir "$T/lib9b" && cp "$ROOT/plugins/seyag/lib/proc_scan.sh" "$T/lib9b/" || bad "9 setup: copy the helper (pristine)"
sed -i 's/rc=%d/rc=5x/' "$T/lib9/proc_scan.sh" || bad "9 setup: garble the printf"
cat > "$T/lib9/proc_scan.py" <<'PY'
import sys
sys.stdout.write("\001end\0")
PY
cp "$T/lib9/proc_scan.py" "$T/lib9b/proc_scan.py"
out9=$(bash -c '. "$1" || exit 9; proc_scan got others m "$2"; printf "rc=%s err=%s n=%d" "$?" "$PROC_SCAN_ERR" "${#got[@]}"' _ "$T/lib9/proc_scan.sh" "$T/lib9")
if [ "$out9" = "rc=1 err=no exit status n=2" ]; then
  ok "9a a garbled rc trailer is not an rc: no exit status, element kept"
else
  bad "9a garbled trailer"; printf '%s\n' "$out9"
fi
out9b=$(bash -c '. "$1" || exit 9; proc_scan got others m "$2"; printf "rc=%s err=%s n=%d" "$?" "$PROC_SCAN_ERR" "${#got[@]}"' _ "$T/lib9b/proc_scan.sh" "$T/lib9b")
if [ "$out9b" = "rc=0 err= n=0" ]; then
  ok "9b a digits-only trailer still parses: both elements stripped, no error"
else
  bad "9b good trailer"; printf '%s\n' "$out9b"
fi

exit $fail
