#!/bin/bash
# Probe for tests/cpu-time.sh (syg_cpu_run): the CPU reading tells a sleeper from a busy command,
# and the wrapper passes through the exit code, stdout, stderr and stdin, runs a shell function in
# the caller's shell, and leaves the caller's TIMEFORMAT alone.
# Usage: tests/cpu-time.probe.sh   (from anywhere)

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=tests/cpu-time.sh
. "$SCRIPT_DIR/cpu-time.sh"

TMPDIR_PROBE=$(mktemp -d)
cleanup() { rm -rf "$TMPDIR_PROBE"; }
trap cleanup EXIT

FAILURES=0

pass() { printf 'PASS  %s\n' "$1"; }
fail() {
  printf 'FAIL  %s\n' "$1"
  FAILURES=$((FAILURES + 1))
}

# A sleeper waits for 1 s and burns almost no CPU.
syg_cpu_run sleep 1
rc=$?
if [ "$rc" -eq 0 ] && [ "$SYG_CPU_MS" -ge 0 ] && [ "$SYG_CPU_MS" -lt 500 ]; then
  pass "sleep 1 reads under 500 ms CPU (${SYG_CPU_MS} ms)"
else
  fail "sleep 1: exit $rc, CPU ${SYG_CPU_MS} ms (want exit 0, under 500 ms)"
fi

# A busy command burns at least 1 s CPU. It runs under timeout, so the reading must include the
# CPU of a child that timeout waited for (bash's time counts waited children).
BUSY='import time
t = time.process_time()
while time.process_time() - t < 1.5:
    pass'
syg_cpu_run timeout 60 python3 -I -B -c "$BUSY"
rc=$?
if [ "$rc" -eq 0 ] && [ "$SYG_CPU_MS" -ge 1000 ]; then
  pass "busy python under timeout 60 reads at least 1000 ms CPU (${SYG_CPU_MS} ms, through the waited child)"
else
  fail "busy python under timeout 60: exit $rc, CPU ${SYG_CPU_MS} ms (want exit 0, at least 1000 ms)"
fi

# Comma-decimal locale: bash prints the timing with a comma, so the reading must still come out in ms
# (the same busy child, under tr_TR). Skipped where the host has no such locale.
# shellcheck source=tests/tr-locale.sh
. "$SCRIPT_DIR/tr-locale.sh"
if syg_tr_locale "$TMPDIR_PROBE/loc" && [ "$(env "${SYG_TR_ENV[@]}" bash -c "printf '%.1f' 1")" = "1,0" ]; then
  # A child bash started under the locale, as in the check above, runs `time` and prints the timing.
  COMMA_RES=$(env "${SYG_TR_ENV[@]}" bash -c '. "$1"; syg_cpu_run timeout 60 python3 -I -B -c "$2"; printf "rc=%s ms=%s" "$?" "$SYG_CPU_MS"' _ "$SCRIPT_DIR/cpu-time.sh" "$BUSY")
  rc=${COMMA_RES%% *}; rc=${rc#rc=}
  cms=${COMMA_RES##*ms=}
  # 1400 ms, not 1000: whole-second parsing reads this child as exactly 1000 ms, so only the fractional parse clears it.
  if [ "$rc" -eq 0 ] && [ "$cms" -ge 1400 ]; then
    pass "busy python under timeout 60 with a comma-decimal locale reads at least 1400 ms CPU (${cms} ms)"
  else
    fail "busy python under timeout 60, comma-decimal locale: ${COMMA_RES} (want rc 0, at least 1400 ms)"
  fi
elif syg_tr_required; then
  fail "no comma-decimal locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the comma-decimal row"
else
  printf 'skip: tr_TR: no tr_TR locale on this host\n'
fi

# Exit code, stdout, stderr and stdin pass through unchanged.
printf 'in-line\n' | syg_cpu_run sh -c 'read -r x; printf "out:%s\n" "$x"; printf "err:%s\n" "$x" >&2; exit 3' \
  >"$TMPDIR_PROBE/out" 2>"$TMPDIR_PROBE/err"
rc=$?
if [ "$rc" -eq 3 ] && [ "$(cat "$TMPDIR_PROBE/out")" = "out:in-line" ] && [ "$(cat "$TMPDIR_PROBE/err")" = "err:in-line" ]; then
  pass "exit code 3, stdin, stdout and stderr pass through"
else
  fail "pass-through: exit $rc, stdout [$(cat "$TMPDIR_PROBE/out")], stderr [$(cat "$TMPDIR_PROBE/err")]"
fi

# A shell function runs in this shell: its exit code comes back and the variables it sets survive.
SYG_CPU_PROBE_VAR="before"
set_in_function() {
  SYG_CPU_PROBE_VAR=set-in-function
  return 4
}
syg_cpu_run set_in_function
rc=$?
if [ "$rc" -eq 4 ] && [ "$SYG_CPU_PROBE_VAR" = set-in-function ]; then
  pass "shell function: exit code 4 back, its variable survives"
else
  fail "shell function: exit $rc, SYG_CPU_PROBE_VAR=$SYG_CPU_PROBE_VAR (want 4, set-in-function)"
fi

# The caller's TIMEFORMAT is the one it had before and after the call.
TIMEFORMAT='caller-%R'
syg_cpu_run true
if [ "$TIMEFORMAT" = 'caller-%R' ]; then
  pass "caller's TIMEFORMAT is unchanged after syg_cpu_run"
else
  fail "caller's TIMEFORMAT changed to [$TIMEFORMAT]"
fi
unset TIMEFORMAT

exit "$FAILURES"
