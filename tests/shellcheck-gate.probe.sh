#!/usr/bin/env bash
# Probe for plugins/seyag/bin/shellcheck-gate: usage and exit codes, missing binary error,
# sequential chunking via xargs over tests/shell-files.sh (with a SYG_SHELLCHECK_ROOT run root), -x and flag
# passthrough (including a source/sourcer pair split across chunks with SYG_SHELLCHECK_CHUNK=1),
# exit-code mapping (123 -> 1), gate-lock light-lock serialization (running while the heavy lock
# is held, with label=shellcheck-gate), empty file list, clean env -i execution, and the peak-memory
# check (its note, a declared peak with leading zeros, 00 as off, and a TERM that lands before xargs).
# Usage: tests/shellcheck-gate.probe.sh   (from anywhere)
set -u
export SYG_CONFIG=0
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$REPO/plugins/seyag/bin"
SG="$BIN/shellcheck-gate"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

t=$(mktemp -d); bg=()
cleanup() {
  for p in "${bg[@]}"; do kill "$p" 2>/dev/null; done
  rm -rf "$t"
}
trap cleanup EXIT
export SYG_GATE_LOCK_FILE=$t/gate.lock
export SYG_MEM_GATE_MIN_MB=0 SYG_SHELLCHECK_PEAK_MB=0
export PATH="$BIN:$PATH"

# wait_for COND...: poll a command up to ~5 s (never a bare sleep as the synchronization)
wait_for() {
  for _ in $(seq 50); do "$@" && return 0; sleep 0.1; done
  return 1
}
wait_for_1s() {
  for _ in $(seq 10); do "$@" && return 0; sleep 0.1; done
  return 1
}
exists() { [ -e "$1" ]; }

mkdir -p "$t/minbin"
for cmd in bash dirname readlink mktemp xargs flock cat seq sleep grep rm kill git; do
  if p=$(command -v "$cmd" 2>/dev/null) && [ -n "$p" ]; then
    ln -s "$p" "$t/minbin/$cmd"
  fi
done

STUB="$t/stub-shellcheck"
cat >"$STUB" <<'EOF'
#!/usr/bin/env bash
n=0
rc=0
skip=0
out=()
for a in "$@"; do
  if [ "$skip" = 1 ]; then skip=0; out+=("$a"); continue; fi
  case $a in
    -S) skip=1; out+=("$a") ;;
    -*) out+=("$a") ;;
    *)
      n=$((n + 1))
      if [ ! -f "$a" ]; then
        rc=1
      else
        a=$(readlink -f "$a")
      fi
      out+=("$a")
      if [ -n "${STUB_FAIL_ON:-}" ] && [[ $a == *"$STUB_FAIL_ON"* ]]; then
        rc=1
      fi
      ;;
  esac
done
if [ -n "${STUB_LOG:-}" ]; then
  printf 'nargs=%d args=%s\n' "$n" "${out[*]}" >>"$STUB_LOG"
fi
exit "$rc"
EOF
chmod +x "$STUB"

mkdir -p "$t/fx/tests" "$t/fx-empty/tests" "$t/fx/plugins/seyag/bin"
printf "printf '%%s\\n' '%s'/plugins/seyag/bin/tool0{1..7}\n" "$t/fx" >"$t/fx/tests/shell-files.sh"
printf '#!/usr/bin/env bash\nexit 0\n' >"$t/fx-empty/tests/shell-files.sh"
for i in 1 2 3 4 5 6 7; do printf '#!/usr/bin/env bash\n' >"$t/fx/plugins/seyag/bin/tool0$i"; done

# (1) -h / --help exit 0 and print a usage line; no args exits 125; bad SYG_SHELLCHECK_CHUNK exits 125
out=$("$SG" -h 2>&1 >/dev/null); rc=$?
[ "$rc" = 0 ] && [[ $out == usage:* ]] \
  && ok "-h: exit 0 and usage on stderr" \
  || bad "-h (rc $rc: $out)"
out=$("$SG" --help 2>&1 >/dev/null); rc=$?
[ "$rc" = 0 ] && [[ $out == usage:* ]] \
  && ok "--help: exit 0 and usage on stderr" \
  || bad "--help (rc $rc: $out)"
out=$("$SG" 2>&1 >/dev/null); rc=$?
[ "$rc" = 125 ] && [[ $out == usage:* ]] \
  && ok "no args: exit 125 and usage on stderr" \
  || bad "no args (rc $rc: $out)"
out=$(SYG_SHELLCHECK_CHUNK=0 SYG_SHELLCHECK_BIN="$STUB" "$SG" -S warning 2>&1 >/dev/null); rc=$?
[ "$rc" = 125 ] && [[ $out == *SYG_SHELLCHECK_CHUNK* ]] \
  && ok "invalid SYG_SHELLCHECK_CHUNK=0: exit 125 with message on stderr" \
  || bad "invalid SYG_SHELLCHECK_CHUNK (rc $rc: $out)"

# (2) missing binary: SYG_SHELLCHECK_BIN=$t/definitely-missing and PATH without shellcheck/uvx -> 125
out=$(PATH="$t/minbin" SYG_SHELLCHECK_BIN="$t/definitely-missing" "$SG" -S warning 2>&1 >/dev/null); rc=$?
[ "$rc" = 125 ] && [[ $out == *"shellcheck-gate: no shellcheck found (install shellcheck or set SYG_SHELLCHECK_BIN)"* ]] \
  && ok "missing binary: exit 125 with 'no shellcheck found' message" \
  || bad "missing binary (rc $rc: $out)"

# (3) chunking: 7 fixture files, SYG_SHELLCHECK_CHUNK=3 -> 3 invocations with arg counts 3, 3, 1
log3="$t/case3.log"
SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$STUB" SYG_SHELLCHECK_CHUNK=3 STUB_LOG="$log3" \
  "$SG" -S warning --fstub-marker
rc=$?
lines3=(); mapfile -t lines3 <"$log3" 2>/dev/null
if [ "$rc" = 0 ] && [ "${#lines3[@]}" = 3 ] \
  && [[ ${lines3[0]} == "nargs=3 args="* ]] \
  && [[ ${lines3[1]} == "nargs=3 args="* ]] \
  && [[ ${lines3[2]} == "nargs=1 args="* ]]; then
  ok "chunking: 7 fixture files with SYG_SHELLCHECK_CHUNK=3 invoked stub 3 times with counts 3, 3, 1"
else
  bad "chunking (rc=$rc lines=${#lines3[@]}: $(cat "$log3" 2>/dev/null))"
fi

# (4) passthrough: -x, -S warning and --fstub-marker reach every stub invocation
if [ "${#lines3[@]}" = 3 ] \
  && [[ ${lines3[0]} == *"args=-x -S warning --fstub-marker "* ]] \
  && [[ ${lines3[1]} == *"args=-x -S warning --fstub-marker "* ]] \
  && [[ ${lines3[2]} == *"args=-x -S warning --fstub-marker "* ]]; then
  ok "passthrough: -x, -S warning and --fstub-marker reached every stub invocation"
else
  bad "passthrough ($(cat "$log3" 2>/dev/null))"
fi

# (5) exit propagation: stub exits 1 on marked file -> runner exits 1 (123->1 mapping); clean stub -> 0
log5a="$t/case5a.log"
SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$STUB" SYG_SHELLCHECK_CHUNK=3 STUB_LOG="$log5a" STUB_FAIL_ON=tool05 \
  "$SG" -S warning
rc_fail=$?
log5b="$t/case5b.log"
SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$STUB" SYG_SHELLCHECK_CHUNK=3 STUB_LOG="$log5b" \
  "$SG" -S warning
rc_clean=$?
if [ "$rc_fail" = 1 ] && [ "$rc_clean" = 0 ]; then
  ok "exit propagation: marked file exits 1 (xargs 123 mapped to 1); all-clean stub exits 0"
else
  bad "exit propagation (rc_fail=$rc_fail rc_clean=$rc_clean)"
fi

# (6) lock: busy light lock blocks stub execution until released, then runs and returns stub code
lock6="$t/case6.lock"
lock6_light="$t/case6.light.lock"
log6="$t/case6.log"
mkfifo "$t/release"
( exec 8>>"$lock6_light"; flock 8; : >"$t/held"; read -r _ <"$t/release" ) &
holder=$!; bg+=("$holder")
if wait_for exists "$t/held"; then
  SYG_GATE_LOCK_FILE="$lock6" SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$STUB" SYG_SHELLCHECK_CHUNK=3 \
    STUB_LOG="$log6" STUB_FAIL_ON=tool02 "$SG" -S warning 2>"$t/lock6.err" &
  sg_pid=$!; bg+=("$sg_pid")
  waited=0
  wait_for grep -q "waiting for" "$t/lock6.err" && waited=1
  early=0
  wait_for_1s exists "$log6" && early=1
  echo go >"$t/release"
  wait "$holder" 2>/dev/null
  wait "$sg_pid"; rc6=$?
  if [ "$waited" = 1 ] && [ "$early" = 0 ] && [ -s "$log6" ] && [ "$rc6" = 1 ]; then
    ok "lock: runner waited while light lock held (no stub run within ~1 s), then ran and exited with stub code 1"
  else
    bad "lock (waited=$waited early=$early rc=$rc6 log=$(cat "$log6" 2>/dev/null) err=$(cat "$t/lock6.err" 2>/dev/null))"
  fi
else
  bad "lock: background holder never acquired lock"
  echo go >"$t/release" 2>/dev/null
fi

# (7) empty file list: fixture enumerator prints nothing -> exit 0, stub never invoked
log7="$t/case7.log"
SYG_SHELLCHECK_ROOT="$t/fx-empty" SYG_SHELLCHECK_BIN="$STUB" SYG_SHELLCHECK_CHUNK=3 STUB_LOG="$log7" \
  "$SG" -S warning
rc7=$?
if [ "$rc7" = 0 ] && [ ! -e "$log7" ]; then
  ok "empty file list: exit 0 and stub never invoked"
else
  bad "empty file list (rc=$rc7 log_exists=$([ -e "$log7" ] && echo yes || echo no))"
fi

# (8) env -i with minimal PATH: bin defaults do not depend on inherited env beyond PATH/HOME
log8="$t/case8.log"
env -i PATH="$t/minbin" HOME="$t" SYG_SHELLCHECK_ROOT="$t/fx" SYG_GATE_LOCK_FILE="$t/envi.lock" SYG_MEM_GATE_MIN_MB=0 \
  SYG_SHELLCHECK_PEAK_MB=0 SYG_SHELLCHECK_BIN="$STUB" STUB_LOG="$log8" "$SG" -S warning
rc8=$?
lines8=(); mapfile -t lines8 <"$log8" 2>/dev/null
if [ "$rc8" = 0 ] && [ "${#lines8[@]}" = 1 ] && [[ ${lines8[0]} == "nargs=7 args=-x -S warning "* ]]; then
  ok "env -i with minimal PATH: default chunk=20 ran 7 fixture files in 1 invocation, exit 0"
else
  bad "env -i (rc=$rc8 lines=${#lines8[@]}: $(cat "$log8" 2>/dev/null))"
fi

# (9) failing enumerator: fixture prints two paths then exits 1 -> 125, stub never invoked
mkdir -p "$t/fxfail/tests"
cat >"$t/fxfail/tests/shell-files.sh" <<EOF
#!/usr/bin/env bash
printf '%s\n' '$t/fx/plugins/seyag/bin/tool01' '$t/fx/plugins/seyag/bin/tool02'
exit 1
EOF
log9="$t/case9.log"
out=$(SYG_SHELLCHECK_ROOT="$t/fxfail" SYG_SHELLCHECK_BIN="$STUB" STUB_LOG="$log9" "$SG" -S warning 2>&1 >/dev/null); rc=$?
if [ "$rc" = 125 ] && [[ $out == *"file enumeration failed (exit 1)"* ]] && [ ! -e "$log9" ]; then
  ok "failing enumerator: exit 125 with 'file enumeration failed' message, stub never invoked"
else
  bad "failing enumerator (rc=$rc out=$out log=$([ -e "$log9" ] && echo present || echo absent))"
fi

# (10) SYG_SHELLCHECK_ROOT set but no enumerator under it: no silent repo-enumerator fallback
mkdir -p "$t/fx2"
log10="$t/case10.log"
out=$(SYG_SHELLCHECK_ROOT="$t/fx2" SYG_SHELLCHECK_BIN="$STUB" STUB_LOG="$log10" "$SG" -S warning 2>&1 >/dev/null); rc=$?
if [ "$rc" = 125 ] && [[ $out == *"SYG_SHELLCHECK_ROOT is set but"* ]] && [ ! -e "$log10" ]; then
  ok "SYG_SHELLCHECK_ROOT without tests/shell-files.sh: exit 125, no repo-enumerator fallback, stub never invoked"
else
  bad "SYG_SHELLCHECK_ROOT without enumerator (rc=$rc out=$out log=$([ -e "$log10" ] && echo present || echo absent))"
fi

# (11) bare name: a stub named shellcheck on PATH (no SYG_SHELLCHECK_BIN) is resolved via command -v
log11="$t/case11.log"
lines11=()
cp "$STUB" "$t/minbin/shellcheck"
PATH="$t/minbin" SYG_SHELLCHECK_ROOT="$t/fx" STUB_LOG="$log11" "$SG" -S warning >/dev/null 2>&1; rc=$?
mapfile -t lines11 <"$log11" 2>/dev/null
if [ "$rc" = 0 ] && [ "${#lines11[@]}" = 1 ] && [[ ${lines11[0]} == "nargs=7 args=-x -S warning "* ]]; then
  ok "bare name: shellcheck on PATH resolved via command -v and ran (7 files, exit 0)"
else
  bad "bare name (rc=$rc lines=${#lines11[@]}: $(cat "$log11" 2>/dev/null))"
fi

# (12) path-shaped knob that exists but is not an executable file -> 125, no uvx fallback
out=$(PATH="$t/minbin" SYG_SHELLCHECK_BIN="$t" "$SG" -S warning 2>&1 >/dev/null); rc=$?
if [ "$rc" = 125 ] && [[ $out == *"SYG_SHELLCHECK_BIN"*"is not an executable file"* ]]; then
  ok "unusable SYG_SHELLCHECK_BIN (directory): exit 125 with knob-naming message, no uvx attempt"
else
  bad "unusable SYG_SHELLCHECK_BIN (rc=$rc out=$out)"
fi

# (13) signal forwarding: TERM to the runner kills the pipeline; the lock outlives it
mkdir -p "$t/sigfx/tests" "$t/sigfx/files"
for i in 1 2 3 4; do printf '#!/usr/bin/env bash\n' >"$t/sigfx/files/f$i"; done
paths13=""
for i in 1 2 3 4; do paths13+=" '$t/sigfx/files/f$i'"; done
cat >"$t/sigfx/tests/shell-files.sh" <<EOF
#!/usr/bin/env bash
printf '%s\n'$paths13
EOF
SSTUB="$t/stub-slow"
cat >"$SSTUB" <<'EOF'
#!/usr/bin/env bash
sleep 1
printf 'done %s\n' "$*" >>"$SLOW_LOG"
exit 0
EOF
chmod +x "$SSTUB"
mark="$t/case13.marks"
lock13="$t/case13.lock"
rm -f "$mark"
SLOW_LOG="$mark" SYG_SHELLCHECK_ROOT="$t/sigfx" SYG_SHELLCHECK_BIN="$SSTUB" SYG_SHELLCHECK_CHUNK=1 \
  SYG_GATE_LOCK_FILE="$lock13" "$SG" -S warning >/dev/null 2>"$t/case13.err" &
sg13=$!; bg+=("$sg13")
dead() { local s; s=$(ps -o stat= -p "$1" 2>/dev/null); [ -z "$s" ] || [[ $s == Z* ]]; }
lockfree13() { ( exec 8>>"$t/case13.light.lock" && flock -n 8 ); }
if wait_for test -s "$mark"; then
  kill -TERM "$sg13" 2>/dev/null
  a_gone=0; wait_for dead "$sg13" && a_gone=1
  a_lock=0; wait_for lockfree13 && a_lock=1
  wait "$sg13" 2>/dev/null; rc13=$?
  n13a=0; [ -s "$mark" ] && n13a=$(wc -l <"$mark")
  sleep 1
  n13b=0; [ -s "$mark" ] && n13b=$(wc -l <"$mark")
  if [ "$a_gone" = 1 ] && [ "$a_lock" = 1 ] && [ "$n13a" = "$n13b" ] && [ "$rc13" = 143 ]; then
    ok "signal forwarding: TERM reached runner -> runner gone (rc=$rc13), lock freed, no stub completed after the signal"
  else
    bad "signal forwarding (gone=$a_gone lockfree=$a_lock markers=$n13a->$n13b rc=$rc13 err=$(cat "$t/case13.err" 2>/dev/null))"
  fi
else
  bad "signal forwarding: no stub marker appeared within ~5 s (err=$(cat "$t/case13.err" 2>/dev/null))"
fi

# (14) an invocation killed by a signal: stub TERMs itself on a marked file -> xargs 125 -> exit 1
KSTUB="$t/stub-selfkill"
cat >"$KSTUB" <<'EOF'
#!/usr/bin/env bash
for a in "$@"; do
  case $a in *killed*) kill -TERM $$ ;; esac
done
exit 0
EOF
chmod +x "$KSTUB"
mkdir -p "$t/kfx/tests" "$t/kfx/files"
for f in ok1 killed; do printf '#!/usr/bin/env bash\n' >"$t/kfx/files/$f"; done
cat >"$t/kfx/tests/shell-files.sh" <<EOF
#!/usr/bin/env bash
printf '%s\n' '$t/kfx/files/ok1' '$t/kfx/files/killed'
EOF
SYG_SHELLCHECK_ROOT="$t/kfx" SYG_SHELLCHECK_BIN="$KSTUB" SYG_SHELLCHECK_CHUNK=1 SYG_GATE_LOCK_FILE="$t/case14.lock" \
  "$SG" -S warning >/dev/null 2>&1
rc14=$?
if [ "$rc14" = 1 ]; then
  ok "invocation killed by signal: stub self-TERM -> xargs 125 mapped to exit 1"
else
  bad "invocation killed by signal (rc=$rc14)"
fi

# (15) caller git toplevel run-root: from a subdir with no SYG_SHELLCHECK_ROOT, enumerates and runs in toplevel so relative paths resolve
mkdir -p "$t/fxgit/tests" "$t/fxgit/plugins/seyag/bin" "$t/fxgit/sub"
git -C "$t/fxgit" init -q
printf "printf '%%s\\n' plugins/seyag/bin/tool0{1..7}\n" >"$t/fxgit/tests/shell-files.sh"
for i in 1 2 3 4 5 6 7; do printf '#!/usr/bin/env bash\n' >"$t/fxgit/plugins/seyag/bin/tool0$i"; done
log15="$t/case15.log"
( cd "$t/fxgit/sub" && PATH="$t/minbin" SYG_SHELLCHECK_BIN="$STUB" STUB_LOG="$log15" "$SG" -S warning )
rc15=$?
exp15="nargs=7 args=-x -S warning"
for i in 1 2 3 4 5 6 7; do exp15+=" $t/fxgit/plugins/seyag/bin/tool0$i"; done
lines15=(); mapfile -t lines15 <"$log15" 2>/dev/null
if [ "$rc15" = 0 ] && [ "${#lines15[@]}" = 1 ] && [ "${lines15[0]}" = "$exp15" ]; then
  ok "git toplevel run-root: from subdir without SYG_SHELLCHECK_ROOT, enumerated and ran in git toplevel (7 relative paths resolved to absolute fixture paths)"
else
  bad "git toplevel run-root (rc=$rc15 lines=${#lines15[@]} got='${lines15[0]:-}' want='$exp15')"
fi
# (15b) a generic ROOT in the caller's environment is not a run-root override
log15b="$t/case15b.log"
( cd "$t/fxgit/sub" && ROOT="$t/fx2" PATH="$t/minbin" SYG_SHELLCHECK_BIN="$STUB" STUB_LOG="$log15b" "$SG" -S warning )
rc15b=$?
lines15b=(); mapfile -t lines15b <"$log15b" 2>/dev/null
if [ "$rc15b" = 0 ] && [ "${#lines15b[@]}" = 1 ] && [ "${lines15b[0]}" = "$exp15" ]; then
  ok "stray ROOT ignored: run root stays the caller's git toplevel"
else
  bad "stray ROOT (rc=$rc15b lines=${#lines15b[@]} got='${lines15b[0]:-}' want='$exp15')"
fi

# (16) exported SYG_SHELLCHECK_GATE_INNER=1 in the environment must not bypass gate-lock
lock16="$t/case16.lock"
lock16_light="$t/case16.light.lock"
log16="$t/case16.log"
mkfifo "$t/release16"
( exec 8>>"$lock16_light"; flock 8; : >"$t/held16"; read -r _ <"$t/release16" ) &
holder16=$!; bg+=("$holder16")
if wait_for exists "$t/held16"; then
  SYG_SHELLCHECK_GATE_INNER=1 SYG_GATE_LOCK_FILE="$lock16" SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$STUB" \
    SYG_SHELLCHECK_CHUNK=3 STUB_LOG="$log16" STUB_FAIL_ON=tool02 "$SG" -S warning 2>"$t/lock16.err" &
  sg16=$!; bg+=("$sg16")
  waited16=0
  wait_for grep -q "waiting for" "$t/lock16.err" && waited16=1
  early16=0
  wait_for_1s exists "$log16" && early16=1
  echo go >"$t/release16"
  wait "$holder16" 2>/dev/null
  wait "$sg16"; rc16=$?
  if [ "$waited16" = 1 ] && [ "$early16" = 0 ] && [ -s "$log16" ] && [ "$rc16" = 1 ]; then
    ok "inner env ignored: exported SYG_SHELLCHECK_GATE_INNER=1 still waited on gate-lock, then ran and exited with stub code 1"
  else
    bad "inner env ignored (waited=$waited16 early=$early16 rc=$rc16 log=$(cat "$log16" 2>/dev/null) err=$(cat "$t/lock16.err" 2>/dev/null))"
  fi
else
  bad "inner env ignored: background holder never acquired lock"
  echo go >"$t/release16" 2>/dev/null
fi

# (17) a source/sourcer pair split across chunks (SYG_SHELLCHECK_CHUNK=1) receives -x on every chunk
# and passes with the real shellcheck (TASK-186)
mkdir -p "$t/srcfx/tests"
cat >"$t/srcfx/lib.sh" <<'EOF'
#!/usr/bin/env bash
# shellcheck disable=SC2034
shared_from_lib=42
EOF
cat >"$t/srcfx/sourcer.sh" <<'EOF'
#!/usr/bin/env bash
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
printf '%s\n' "$shared_from_lib"
EOF
cat >"$t/srcfx/tests/shell-files.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' lib.sh sourcer.sh
EOF
log17="$t/case17.log"
SYG_SHELLCHECK_ROOT="$t/srcfx" SYG_SHELLCHECK_BIN="$STUB" SYG_SHELLCHECK_CHUNK=1 STUB_LOG="$log17" \
  "$SG" -S warning
rc17_stub=$?
lines17=(); mapfile -t lines17 <"$log17" 2>/dev/null
real_sc_ok=1
# Real shellcheck: a runnable binary, else uvx from its local cache only (UV_OFFLINE: an offline
# sandbox with no cached shellcheck-py skips this half instead of failing on the network).
if { command -v shellcheck >/dev/null 2>&1 && shellcheck --version >/dev/null 2>&1; } \
  || { command -v uvx >/dev/null 2>&1 && UV_OFFLINE=1 uvx --from 'shellcheck-py==0.12.0.1' shellcheck --version >/dev/null 2>&1; }; then
  out17=$(UV_OFFLINE=1 SYG_SHELLCHECK_ROOT="$t/srcfx" SYG_SHELLCHECK_CHUNK=1 "$SG" -S warning 2>&1)
  [ $? = 0 ] && [ -z "$out17" ] || real_sc_ok=0
fi
if [ "$rc17_stub" = 0 ] && [ "${#lines17[@]}" = 2 ] \
  && [[ ${lines17[0]} == *"args=-x -S warning "* ]] \
  && [[ ${lines17[1]} == *"args=-x -S warning "* ]] \
  && [ "$real_sc_ok" = 1 ]; then
  ok "split source/sourcer pair (SYG_SHELLCHECK_CHUNK=1): -x reaches every chunk"
else
  bad "split source/sourcer (stub_rc=$rc17_stub lines=${#lines17[@]} real_ok=$real_sc_ok out=[${out17:-}])"
fi

# (18) shellcheck-gate takes the light lock (with label=shellcheck-gate; the shared env runs the
# first half at SYG_SHELLCHECK_PEAK_MB=0 while the heavy lock is held, and the second half clears
# SYG_SHELLCHECK_PEAK_MB='' to pin the 2048 default on the floor + SYG_SHELLCHECK_PEAK_MB bar)
lock18="$t/case18.lock"
mkfifo "$t/release18"
( exec 8>>"$lock18"; flock 8; : >"$t/held18"; read -r _ <"$t/release18" ) &
holder18=$!; bg+=("$holder18")
if wait_for exists "$t/held18"; then
  LSTUB="$t/stub-rec-lock"
  cat >"$LSTUB" <<'EOF'
#!/usr/bin/env bash
cp "$LOCK18_LIGHT" "$LOCK18_REC" 2>/dev/null || :
: >"$LOCK18_DONE"
exit 0
EOF
  chmod +x "$LSTUB"
  LOCK18_LIGHT="$t/case18.light.lock" LOCK18_REC="$t/case18.rec" LOCK18_DONE="$t/case18.done" \
    SYG_GATE_LOCK_FILE="$lock18" SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$LSTUB" \
    "$SG" -S warning 2>"$t/case18.err" &
  sg18=$!; bg+=("$sg18")
  ran18=0
  wait_for exists "$t/case18.done" && ran18=1
  echo go >"$t/release18"
  wait "$holder18" 2>/dev/null
  wait "$sg18"; rc18=$?
  # Default peak 2048 + floor 2048 = 4096 MB; at 4095 MB (4193280 kB) it waits and names floor 2048 + peak 2048
  printf 'MemTotal: 8388608 kB\nMemAvailable: 4193280 kB\n' >"$t/meminfo-18"
  out18_peak=$(SYG_GATE_LOCK_FILE="$lock18" SYG_MEM_GATE_MEMINFO="$t/meminfo-18" SYG_MEM_GATE_MIN_MB=2048 \
    SYG_SHELLCHECK_PEAK_MB='' SYG_GATE_LOCK_MEM_WAIT_S=1 SYG_GATE_LOCK_MEM_POLL_S=1 SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$STUB" \
    "$SG" -S warning 2>&1)
  rc18_peak=$?
  if [ "$ran18" = 1 ] && [ "$rc18" = 0 ] && [ ! -s "$t/case18.err" ] \
    && grep -qxF "label=shellcheck-gate" "$t/case18.rec" 2>/dev/null \
    && [ "$rc18_peak" = 125 ] \
    && [[ $out18_peak == *"need 4096 MB (floor 2048 + peak 2048)"* ]]; then
    ok "light lock: shellcheck-gate runs while heavy lock is held (label=shellcheck-gate, default peak 2048 MB)"
  else
    bad "light lock (ran=$ran18 rc=$rc18 err=[$(cat "$t/case18.err" 2>/dev/null)] rec=[$(cat "$t/case18.rec" 2>/dev/null)] peak_rc=$rc18_peak peak_out=[$out18_peak])"
  fi
else
  bad "light lock: heavy holder never took lock"
  echo go >"$t/release18" 2>/dev/null
fi

# (cfg) config.toml sets SYG_SHELLCHECK_CHUNK (bad -> 125 from user scope; refused as host knob from project scope)
# and SYG_SHELLCHECK_BIN (valid -> invoked)
mkdir -p "$t/cfg-xdg1/seyag" "$t/cfg-xdg2/seyag" "$t/cfg-proj" "$t/cfg-bad-proj/.claude"
printf 'syg_shellcheck_chunk = "bad"\n' >"$t/cfg-xdg1/seyag/config.toml"
printf 'syg_shellcheck_chunk = "bad"\n' >"$t/cfg-bad-proj/.claude/seyag.toml"
cfg_bad_out=$(env -u SYG_CONFIG -u SYG_SHELLCHECK_CHUNK XDG_CONFIG_HOME="$t/cfg-xdg1" CLAUDE_PROJECT_DIR="$t/cfg-proj" "$SG" -S warning 2>&1); cfg_bad_rc=$?
CFG_SC="$t/cfg-sc-stub"
cat >"$CFG_SC" <<EOF
#!/usr/bin/env bash
: >"$t/cfg-sc-ran"
exit 0
EOF
chmod +x "$CFG_SC"
printf 'syg_shellcheck_bin = "%s"\n' "$CFG_SC" >"$t/cfg-xdg2/seyag/config.toml"
cfg_bin_out=$(env -u SYG_CONFIG -u SYG_SHELLCHECK_BIN XDG_CONFIG_HOME="$t/cfg-xdg2" CLAUDE_PROJECT_DIR="$t/cfg-proj" SYG_SHELLCHECK_ROOT="$t/fx" "$SG" -S warning 2>&1); cfg_bin_rc=$?
cfg_bin_ran=0; [ -e "$t/cfg-sc-ran" ] && cfg_bin_ran=1
rm -f "$t/cfg-sc-ran"
cfg_proj_out=$(env -u SYG_CONFIG -u SYG_SHELLCHECK_CHUNK -u SYG_SHELLCHECK_BIN XDG_CONFIG_HOME="$t/cfg-xdg2" CLAUDE_PROJECT_DIR="$t/cfg-bad-proj" SYG_SHELLCHECK_ROOT="$t/fx" "$SG" -S warning 2>&1); cfg_proj_rc=$?
if [ "$cfg_bad_rc" = 125 ] && [[ $cfg_bad_out == *SYG_SHELLCHECK_CHUNK* ]] \
  && [ "$cfg_bin_rc" = 0 ] && [ "$cfg_bin_ran" = 1 ] \
  && [ "$cfg_proj_rc" = 0 ] && [ -e "$t/cfg-sc-ran" ] && [[ $cfg_proj_out == *"host knob"* ]]; then
  ok "config.toml loads SYG_SHELLCHECK_CHUNK (125 on bad from user, host-knob refused from project) and SYG_SHELLCHECK_BIN (invoked)"
else
  bad "config.toml shellcheck-gate (bad: rc=$cfg_bad_rc out=[$cfg_bad_out]; bin: rc=$cfg_bin_rc ran=$cfg_bin_ran out=[$cfg_bin_out]; proj: rc=$cfg_proj_rc ran=$([ -e "$t/cfg-sc-ran" ] && echo 1 || echo 0) out=[$cfg_proj_out])"
fi

# (cfg-noleak) config.toml keys do not leak to SYG_SHELLCHECK_BIN while own bin knob is honored and caller env passes through
mkdir -p "$t/cfg-nl-xdg/seyag" "$t/cfg-nl-proj"
CFG_SC_NL="$t/cfg-sc-noleak"
cat >"$CFG_SC_NL" <<EOF
#!/usr/bin/env bash
printf '%s|%s\n' "\${SYG_ROLE_DIR-UNSET}" "\${SYG_SHELLCHECK_BIN-UNSET}" >"$t/cfg-nl.out"
exit 0
EOF
chmod +x "$CFG_SC_NL"
cat >"$t/cfg-nl-xdg/seyag/config.toml" <<EOF
syg_role_dir = "/tmp/leaked-role-dir"
syg_shellcheck_bin = "$CFG_SC_NL"
EOF
rm -f "$t/cfg-nl.out"
env -u SYG_CONFIG -u SYG_ROLE_DIR -u SYG_SHELLCHECK_BIN \
  XDG_CONFIG_HOME="$t/cfg-nl-xdg" CLAUDE_PROJECT_DIR="$t/cfg-nl-proj" SYG_SHELLCHECK_ROOT="$t/fx" \
  "$SG" -S warning >/dev/null 2>&1; nl_rc=$?
nl_out=$(cat "$t/cfg-nl.out" 2>/dev/null)
rm -f "$t/cfg-nl.out"
env -u SYG_CONFIG -u SYG_SHELLCHECK_BIN SYG_ROLE_DIR=/tmp/caller-role \
  XDG_CONFIG_HOME="$t/cfg-nl-xdg" CLAUDE_PROJECT_DIR="$t/cfg-nl-proj" SYG_SHELLCHECK_ROOT="$t/fx" \
  "$SG" -S warning >/dev/null 2>&1; nl_pos_rc=$?
nl_pos=$(cat "$t/cfg-nl.out" 2>/dev/null)
if [ "$nl_rc" = 0 ] && [ "$nl_out" = "UNSET|UNSET" ] \
  && [ "$nl_pos_rc" = 0 ] && [ "$nl_pos" = "/tmp/caller-role|UNSET" ]; then
  ok "config.toml keys do not leak to shellcheck-gate child while own bin knob is honored and caller env passes through"
else
  bad "config.toml non-leakage (rc=$nl_rc out=[$nl_out] pos_rc=$nl_pos_rc pos=[$nl_pos])"
fi

# (18) #643 low 1: a stray SYG_SHELL_FILES_ROOT in the caller env must not redirect the enumerator.
# The shared fx enumerator is a fixed printf and ignores the override, so this case builds its own
# fixture: an enumerator that honours SYG_SHELL_FILES_ROOT (as tests/shell-files.sh does), a run
# root with 7 tool files, and a stray tree holding only tool01.
mkdir -p "$t/fx18/tests" "$t/fx18/plugins/seyag/bin" "$t/stray18/plugins/seyag/bin"
cat >"$t/fx18/tests/shell-files.sh" <<'EOF'
#!/usr/bin/env bash
ROOT=${SYG_SHELL_FILES_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
cd "$ROOT" || exit 1
shopt -s nullglob
for f in plugins/seyag/bin/tool0*; do printf '%s\n' "$f"; done
EOF
for i in 1 2 3 4 5 6 7; do printf '#!/usr/bin/env bash\n' >"$t/fx18/plugins/seyag/bin/tool0$i"; done
printf '#!/usr/bin/env bash\n' >"$t/stray18/plugins/seyag/bin/tool01"
log18="$t/case18.log"
SYG_SHELL_FILES_ROOT="$t/stray18" SYG_SHELLCHECK_ROOT="$t/fx18" SYG_SHELLCHECK_BIN="$STUB" SYG_SHELLCHECK_CHUNK=100 STUB_LOG="$log18" "$SG" -S warning >/dev/null 2>&1; rc18=$?
lines18=(); mapfile -t lines18 <"$log18" 2>/dev/null
if [ "$rc18" = 0 ] && [ "${#lines18[@]}" = 1 ] && [[ ${lines18[0]} == "nargs=7 args="* ]]; then
  ok "SYG_SHELL_FILES_ROOT in the caller env does not redirect the enumerator: stub gets the run root's 7 files"
else
  bad "stray SYG_SHELL_FILES_ROOT (rc=$rc18 lines=${#lines18[@]} got='${lines18[0]:-}')"
fi

# (peak) the gate measures its own xargs peak (ru_maxrss of waited children) against the declared
# SYG_SHELLCHECK_PEAK_MB. MEM_STUB_MB makes the stub hold that many MB resident: the stub writes every
# byte (a bytearray may be zero-filled without its pages being touched, so it would not count), and the
# python child's RSS is what the peak reports; the fixture meminfo clears the memory bar.
MEMINFO_BIG="$t/meminfo-big"
printf 'MemTotal: 8388608 kB\nMemAvailable: 8388608 kB\n' >"$MEMINFO_BIG"
MEMSTUB="$t/stub-mem"
cat >"$MEMSTUB" <<'EOF'
#!/usr/bin/env bash
if [ -n "${MEM_STUB_MB:-}" ]; then
  python3 -I -B -c "b = b'\x01' * (${MEM_STUB_MB} * 1024 * 1024)"
fi
[ -z "${STUB_LOG:-}" ] || printf 'ran\n' >>"$STUB_LOG"
exit "${MEM_STUB_RC:-0}"
EOF
chmod +x "$MEMSTUB"
PEAK_RE='peak memory ([0-9]+) MB'
# (peak a) a chunk over the declared peak: one note line, exit 0 kept
SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$MEMSTUB" SYG_SHELLCHECK_PEAK_MB=20 SYG_MEM_GATE_MEMINFO="$MEMINFO_BIG" \
  MEM_STUB_MB=80 "$SG" -S warning >/dev/null 2>"$t/peak-a.err"; rc_pa=$?
mapfile -t err_pa <"$t/peak-a.err"
if [ "$rc_pa" = 0 ] && [ "${#err_pa[@]}" = 1 ] && [[ ${err_pa[0]} =~ $PEAK_RE ]] \
  && [ "${BASH_REMATCH[1]}" -ge 80 ] && [[ ${err_pa[0]} == *"declared 20 MB"* ]] \
  && [[ ${err_pa[0]} == *SYG_SHELLCHECK_PEAK_MB* ]]; then
  ok "peak check: a chunk over the declared peak prints one line and keeps exit 0"
else
  bad "peak check: a chunk over the declared peak prints one line and keeps exit 0 (rc=$rc_pa err=[$(cat "$t/peak-a.err" 2>/dev/null)])"
fi
# (peak a0) a declared peak with leading zeros is still checked: gate-lock reads 020 as 20 MB, so the note says 20
SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$MEMSTUB" SYG_SHELLCHECK_PEAK_MB=020 SYG_MEM_GATE_MEMINFO="$MEMINFO_BIG" \
  MEM_STUB_MB=80 "$SG" -S warning >/dev/null 2>"$t/peak-a0.err"; rc_pa0=$?
mapfile -t err_pa0 <"$t/peak-a0.err"
if [ "$rc_pa0" = 0 ] && [ "${#err_pa0[@]}" = 1 ] && [[ ${err_pa0[0]} =~ $PEAK_RE ]] \
  && [ "${BASH_REMATCH[1]}" -ge 80 ] && [[ ${err_pa0[0]} == *"declared 20 MB"* ]]; then
  ok "peak check: a declared peak with leading zeros is still checked"
else
  bad "peak check: a declared peak with leading zeros is still checked (rc=$rc_pa0 err=[$(cat "$t/peak-a0.err" 2>/dev/null)])"
fi
# (peak a00) a declared peak of 00 is the off value: the same over-peak stub prints nothing
SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$MEMSTUB" SYG_SHELLCHECK_PEAK_MB=00 SYG_MEM_GATE_MEMINFO="$MEMINFO_BIG" \
  MEM_STUB_MB=80 "$SG" -S warning >/dev/null 2>"$t/peak-a00.err"; rc_pa00=$?
if [ "$rc_pa00" = 0 ] && [ ! -s "$t/peak-a00.err" ]; then
  ok "peak check: a declared peak of 00 is off and prints nothing"
else
  bad "peak check: a declared peak of 00 is off and prints nothing (rc=$rc_pa00 err=[$(cat "$t/peak-a00.err" 2>/dev/null)])"
fi
# (peak b) same stub exiting 1: findings keep exit 1 beside the note
SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$MEMSTUB" SYG_SHELLCHECK_PEAK_MB=20 SYG_MEM_GATE_MEMINFO="$MEMINFO_BIG" \
  MEM_STUB_MB=80 MEM_STUB_RC=1 "$SG" -S warning >/dev/null 2>"$t/peak-b.err"; rc_pb=$?
mapfile -t err_pb <"$t/peak-b.err"
if [ "$rc_pb" = 1 ] && [ "${#err_pb[@]}" = 1 ] && [[ ${err_pb[0]} =~ $PEAK_RE ]] \
  && [ "${BASH_REMATCH[1]}" -ge 80 ] && [[ ${err_pb[0]} == *"declared 20 MB"* ]]; then
  ok "peak check: findings keep exit 1 beside the note"
else
  bad "peak check: findings keep exit 1 beside the note (rc=$rc_pb err=[$(cat "$t/peak-b.err" 2>/dev/null)])"
fi
# (peak c) same stub under a declared peak it stays under: no note
SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$MEMSTUB" SYG_SHELLCHECK_PEAK_MB=4000 SYG_MEM_GATE_MEMINFO="$MEMINFO_BIG" \
  MEM_STUB_MB=80 "$SG" -S warning >/dev/null 2>"$t/peak-c.err"; rc_pc=$?
if [ "$rc_pc" = 0 ] && [ ! -s "$t/peak-c.err" ]; then
  ok "peak check: a run under the declared peak prints nothing"
else
  bad "peak check: a run under the declared peak prints nothing (rc=$rc_pc err=[$(cat "$t/peak-c.err" 2>/dev/null)])"
fi
# (peak d) no python3 on PATH: the gate still runs the stub with no parent, no note, no error
log_pd="$t/peak-d.log"
PATH="$t/minbin" SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$MEMSTUB" SYG_SHELLCHECK_PEAK_MB=20 \
  SYG_MEM_GATE_MEMINFO="$MEMINFO_BIG" STUB_LOG="$log_pd" "$SG" -S warning >/dev/null 2>"$t/peak-d.err"; rc_pd=$?
if [ "$rc_pd" = 0 ] && [ ! -s "$t/peak-d.err" ] && [ -s "$log_pd" ]; then
  ok "peak check: without python3 the gate still runs"
else
  bad "peak check: without python3 the gate still runs (rc=$rc_pd err=[$(cat "$t/peak-d.err" 2>/dev/null)] log=[$(cat "$log_pd" 2>/dev/null)])"
fi
# (peak e) TERM with the python parent active: the stub records its pid and sleeps; TERM to the gate
# exits 143 and the stub's pid is gone (polled up to 20 s, the same ps shape as the signal case above)
PIDSTUB="$t/stub-pid"
cat >"$PIDSTUB" <<'EOF'
#!/usr/bin/env bash
echo $$ >"$PEAK_PID_FILE"
sleep 30
exit 0
EOF
chmod +x "$PIDSTUB"
pid_e="$t/peak-e.pid"
rm -f "$pid_e"
PEAK_PID_FILE="$pid_e" SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$PIDSTUB" SYG_SHELLCHECK_PEAK_MB=4000 \
  SYG_MEM_GATE_MEMINFO="$MEMINFO_BIG" SYG_GATE_LOCK_FILE="$t/peak-e.lock" "$SG" -S warning >/dev/null 2>"$t/peak-e.err" &
sg_e=$!; bg+=("$sg_e")
wait_for_20s() { for _ in $(seq 200); do "$@" && return 0; sleep 0.1; done; return 1; }
if wait_for_20s test -s "$pid_e"; then
  stub_e=$(cat "$pid_e"); bg+=("$stub_e")
  kill -TERM "$sg_e" 2>/dev/null
  wait "$sg_e" 2>/dev/null; rc_pe=$?
  gone_e=0; wait_for_20s dead "$stub_e" && gone_e=1
  if [ "$rc_pe" = 143 ] && [ "$gone_e" = 1 ]; then
    ok "peak check: TERM reaches shellcheck through the python parent"
  else
    bad "peak check: TERM reaches shellcheck through the python parent (rc=$rc_pe stub_gone=$gone_e err=[$(cat "$t/peak-e.err" 2>/dev/null)])"
  fi
else
  kill -TERM "$sg_e" 2>/dev/null; wait "$sg_e" 2>/dev/null
  bad "peak check: TERM reaches shellcheck through the python parent (stub never recorded its pid within 20 s)"
fi
# (peak f) a TERM that lands after the python parent has set its handlers and before it starts xargs
# still stops the run. A python3 stand-in on PATH sends the TERM to the parent just before its Popen
# line (the marker proves the wrapper ran); the gate must exit 143 within 20 s, and the stub pid, if
# the stub got as far as recording one, must be gone.
REAL_PY_F=$(command -v python3)
mkdir -p "$t/wrapbin"
cat >"$t/wrapbin/python3" <<'EOF'
#!/usr/bin/env bash
# Stand-in python3: an argument holding the Popen line gets a TERM to this process just before it.
hit=0 args=()
new='os.kill(os.getpid(), signal.SIGTERM)'$'\n''p = subprocess.Popen'
for a in "$@"; do
  case $a in *'p = subprocess.Popen'*) hit=1 ;; esac
  args+=("${a//'p = subprocess.Popen'/$new}")
done
if [ "$hit" = 1 ]; then
  : >"$PEAK_F_MARKER"
  exec "$PEAK_F_REAL_PY" "${args[@]}"
fi
exec "$PEAK_F_REAL_PY" "$@"
EOF
chmod +x "$t/wrapbin/python3"
marker_f="$t/peak-f.marker"; pid_f="$t/peak-f.pid"
rm -f "$marker_f" "$pid_f"
start_f=$SECONDS
PEAK_F_MARKER="$marker_f" PEAK_F_REAL_PY="$REAL_PY_F" PEAK_PID_FILE="$pid_f" \
  PATH="$t/wrapbin:$PATH" SYG_SHELLCHECK_ROOT="$t/fx" SYG_SHELLCHECK_BIN="$PIDSTUB" SYG_SHELLCHECK_PEAK_MB=4000 \
  SYG_MEM_GATE_MEMINFO="$MEMINFO_BIG" SYG_GATE_LOCK_FILE="$t/peak-f.lock" timeout -s KILL 20 "$SG" -S warning \
  >/dev/null 2>"$t/peak-f.err"; rc_pf=$?
elapsed_f=$((SECONDS - start_f))
gone_f=1
if [ -s "$pid_f" ]; then stub_f=$(cat "$pid_f"); bg+=("$stub_f"); wait_for_20s dead "$stub_f" || gone_f=0; fi
if [ "$rc_pf" = 143 ] && [ -e "$marker_f" ] && [ "$elapsed_f" -lt 20 ] && [ "$gone_f" = 1 ]; then
  ok "peak check: a TERM after the parent sets its handlers and before xargs still stops the run"
else
  bad "peak check: a TERM after the parent sets its handlers and before xargs still stops the run (rc=$rc_pf marker=$([ -e "$marker_f" ] && echo yes || echo no) elapsed=${elapsed_f}s stub_gone=$gone_f err=[$(cat "$t/peak-f.err" 2>/dev/null)])"
fi

# (pin) the gate's uvx fallback is pinned to one shellcheck-py wheel (TASK-455): exactly one
# distinct `shellcheck-py==` value in the gate, the pinned string.
pin1=$(grep -o 'shellcheck-py==[0-9.]*' "$SG" 2>/dev/null | sort -u)
if [ "$(printf '%s\n' "$pin1" | wc -l)" = 1 ] && [ -n "$pin1" ]; then
  echo "ok: gate uvx fallback pin present: $pin1"
else
  bad "gate uvx fallback pin present (got: [${pin1:-none}])"
fi

# (pin parity) the gate and the CI workflow pin the same shellcheck-py wheel, so the two pins
# cannot drift silently (TASK-455). Shares the gate grep from the row above.
SG_PINS=$pin1
CI_PINS=$(grep -o 'shellcheck-py==[0-9.]*' "$REPO/.github/workflows/probes.yml" 2>/dev/null | sort -u)
if [ -n "$SG_PINS" ] && [ "$(printf '%s\n' "$SG_PINS" | wc -l)" = 1 ] \
  && [ -n "$CI_PINS" ] && [ "$(printf '%s\n' "$CI_PINS" | wc -l)" = 1 ] \
  && [ "$SG_PINS" = "$CI_PINS" ]; then
  echo "ok: gate and CI pin the same shellcheck-py wheel: $SG_PINS"
else
  bad "gate and CI pin the same shellcheck-py wheel (gate: [${SG_PINS:-none}] CI: [${CI_PINS:-none}])"
fi

# (CI version assert) CI asserts the shellcheck it resolved IS the pinned one, so a PATH
# shadow (an unpinned apt shellcheck ahead of pipx's bin dir) fails the job instead of
# passing silently under the wrong binary (review r1, TASK-455).
if grep -qF "grep -qx 'version: 0.12.0'" "$REPO/.github/workflows/probes.yml"; then
  echo "ok: CI asserts the resolved shellcheck version: version: 0.12.0"
else
  bad "CI asserts the resolved shellcheck version (no 'version: 0.12.0' assert in probes.yml)"
fi

exit "$fail"
