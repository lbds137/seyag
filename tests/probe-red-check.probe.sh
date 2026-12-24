#!/bin/bash
# Fixture check for plugins/seyag/bin/probe-red-check against a throwaway repo.
# The fixture repo stands in for the "current checkout": `main` carries the
# unfixed subject tool (checked out), a `fix` branch carries the fixed one, and
# the "new probes" are uncommitted files in the fixture's tests/. Each
# probe-red-check run has the fixture repo as cwd (the bin registers and
# removes one detached worktree in whatever repo it runs from).
#
# Usage: tests/probe-red-check.probe.sh   (from anywhere)

set -uo pipefail
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
TOOL="$SCRIPT_DIR/../plugins/seyag/bin/probe-red-check"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
FIX="$T/fixture"
git init -q -b main "$FIX"
git -C "$FIX" config user.email t@t
git -C "$FIX" config user.name t
mkdir -p "$FIX/tools"
echo 'echo old' > "$FIX/tools/subject.sh"
git -C "$FIX" add -A
git -C "$FIX" commit -qm "base subject"
git -C "$FIX" checkout -qb fix
echo 'echo new' > "$FIX/tools/subject.sh"
echo 'V2=v2' > "$FIX/tools/v2-helper.sh"
git -C "$FIX" commit -qam "fix subject"
git -C "$FIX" checkout -q main
mkdir -p "$FIX/tests"
# The uncommitted new probes. Each resolves the subject via its own dirname.
cat > "$FIX/tests/red.probe.sh" <<'PROBE'
#!/bin/bash
set -uo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
fail=0
out=$(bash "$D/tools/subject.sh")
[ "$out" = "new" ] && echo "ok:   subject fixed" || { echo "FAIL: subject printed: $out"; fail=1; }
exit $fail
PROBE
cat > "$FIX/tests/red2sp.probe.sh" <<'PROBE'
#!/bin/bash
set -uo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
fail=0
out=$(bash "$D/tools/subject.sh")
[ "$out" = "new" ] && echo "ok:   subject fixed" || { echo "FAIL  subject printed: $out"; fail=1; }
exit $fail
PROBE
cat > "$FIX/tests/red1sp.probe.sh" <<'PROBE'
#!/bin/bash
set -uo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
fail=0
out=$(bash "$D/tools/subject.sh")
[ "$out" = "new" ] && echo "ok:   subject fixed" || { echo "FAIL subject printed: $out"; fail=1; }
exit $fail
PROBE
cat > "$FIX/tests/notfail.probe.sh" <<'PROBE'
#!/bin/bash
echo "  FAIL: indented colon form"
echo "FAILED not a fail line"
printf 'FAIL\ttab form\n'
echo "FAIL"
exit 1
PROBE
cat > "$FIX/tests/green.probe.sh" <<'PROBE'
#!/bin/bash
set -uo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
fail=0
out=$(bash "$D/tools/subject.sh")
[ "$out" = "old" ] && echo "ok:   subject unfixed" || { echo "FAIL: subject printed: $out"; fail=1; }
exit $fail
PROBE
cat > "$FIX/tests/green2sp.probe.sh" <<'PROBE'
#!/bin/bash
set -uo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
fail=0
out=$(bash "$D/tools/subject.sh")
[ "$out" = "old" ] && echo "ok:   subject unfixed" || { echo "FAIL  subject printed: $out"; fail=1; }
exit $fail
PROBE
# Bracket FAIL form passing at base ("old") and failing on fix ("new").
cat > "$FIX/tests/greenbrk.probe.sh" <<'PROBE'
#!/bin/bash
set -uo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
fail=0
out=$(bash "$D/tools/subject.sh")
[ "$out" = "old" ] && echo "ok:   subject unfixed" || { echo "FAIL [exit=1 want=0]: subject printed: $out"; fail=1; }
exit $fail
PROBE
# Bracket FAIL form ("FAIL [ ... ]", one space + square bracket at column 0).
cat > "$FIX/tests/redbrk.probe.sh" <<'PROBE'
#!/bin/bash
set -uo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
fail=0
out=$(bash "$D/tools/subject.sh")
[ "$out" = "new" ] && echo "ok:   subject fixed" || { echo "FAIL [exit=1 want=0]: subject printed: $out"; fail=1; }
exit $fail
PROBE
# Here-side unrecognized failure: passes at base (subject "old"), fails on the
# fix with a FAILED line the checker does not recognize — the
# here evidence must print the labeled tail, not FAIL lines.
cat > "$FIX/tests/unrec.probe.sh" <<'PROBE'
#!/bin/bash
set -uo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
fail=0
out=$(bash "$D/tools/subject.sh")
[ "$out" = "old" ] && echo "ok:   subject unfixed" || { echo "FAILED subject printed: $out"; fail=1; }
exit $fail
PROBE
# Dies at base: it sources a helper file only the fix adds, under set -e, so
# the missing name kills it before any assertion — the INCONCLUSIVE class
# (an error from a name only the fix adds is not the behavior's red).
cat > "$FIX/tests/dies.probe.sh" <<'PROBE'
#!/bin/bash
set -euo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
. "$D/tools/v2-helper.sh"
[ "${V2:-}" = "v2" ] && echo "ok:   v2"
PROBE
# Would classify RED, but the TERM case kills the tool mid-run first: signal
# readiness via SLOW_READY_FILE, then sleep long enough that waiting for exit
# would clearly fail the <30 s timing assertion.
cat > "$FIX/tests/slow.probe.sh" <<'PROBE'
#!/bin/bash
if [ -n "${SLOW_READY_FILE:-}" ]; then
  printf '%s\n' "$$" > "${SLOW_READY_FILE}.tmp" && mv -f "${SLOW_READY_FILE}.tmp" "$SLOW_READY_FILE"
fi
sleep 60
echo "FAIL: never reached at base"
exit 1
PROBE

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

check_term_interrupt() {
  local label=$1 ready_file=$2 out_file=$3
  shift 3
  local tpid tries t0 trc elapsed wtcount slow_pid own_sid sid_alive sid_out line
  rm -f "$ready_file" "${ready_file}.tmp"
  cd "$FIX" || exit 1
  SLOW_READY_FILE="$ready_file" bash "$TOOL" "$@" >"$out_file" 2>&1 &
  tpid=$!
  tries=0
  while [ ! -f "$ready_file" ] && [ "$tries" -lt 100 ]; do
    sleep 0.05
    tries=$((tries + 1))
  done
  if [ ! -f "$ready_file" ]; then
    kill -KILL "$tpid" 2>/dev/null || true
    wait "$tpid" 2>/dev/null || true
    cd "$SCRIPT_DIR" || exit 1
    bad "$label: slow.probe.sh did not become ready within 5 s"
  else
    t0=$SECONDS
    kill -TERM "$tpid" 2>/dev/null
    wait "$tpid"
    trc=$?
    elapsed=$((SECONDS - t0))
    cd "$SCRIPT_DIR" || exit 1
    [ "$trc" = 143 ] && [ "$elapsed" -lt 30 ] \
      && ok "$label: exit 143 promptly without waiting for probe" \
      || bad "$label: expected exit 143 in <30 s, got rc=$trc elapsed=${elapsed}s"
    slow_pid=$(tr -d '[:space:]' <"$ready_file" 2>/dev/null || true)
    sid_alive=0
    if [[ $slow_pid =~ ^[0-9]+$ ]]; then
      own_sid=$(ps -o sid= -p "$$" 2>/dev/null | tr -d '[:space:]')
      if command -v setsid >/dev/null 2>&1 && [ -n "$own_sid" ] && ps -o stat= --sid "$own_sid" >/dev/null 2>&1; then
        sid_out=$(ps -o stat= --sid "$slow_pid" 2>/dev/null || true)
        while IFS= read -r line; do
          if [ -n "$line" ] && [[ $line != Z* ]]; then
            sid_alive=1
            break
          fi
        done <<<"$sid_out"
      elif kill -0 "$slow_pid" 2>/dev/null || { command -v setsid >/dev/null 2>&1 && kill -0 -- "-$slow_pid" 2>/dev/null; }; then
        sid_alive=1
      fi
    else
      sid_alive=1
    fi
    [ "$sid_alive" -eq 0 ] \
      && ok "$label: slow probe process/session gone after TERM" \
      || bad "$label: slow probe pid '${slow_pid:-empty}' or session still alive after TERM"
  fi
  wtcount=$(git -C "$FIX" worktree list | grep -c . || true)
  [ "$wtcount" = 1 ] && ok "$label: worktree registration cleaned" \
    || bad "$label: worktree list has $wtcount entries: $(git -C "$FIX" worktree list)"
}

# RED: the probe fails at base with a FAIL: line; exit 0 (inverted).
out=$( (cd "$FIX" && bash "$TOOL" tests/red.probe.sh main) 2>&1 ); rc=$?
[ $rc = 0 ] && ok "RED: exit 0 (inversion)" || bad "RED exit $rc (out: $out)"
grep -qF "RED: tests/red.probe.sh fails at main (rc 1, 1 FAIL lines)" <<<"$out" \
  && ok "RED: summary line" || bad "RED summary (out: $out)"
grep -qF "FAIL: subject printed: old" <<<"$out" \
  && ok "RED: the FAIL line follows" || bad "RED FAIL line (out: $out)"
grep -qF "probe-red-check: red confirmed" <<<"$out" \
  && ok "RED: confirmation line" || bad "RED confirm (out: $out)"

# RED with the two-space FAIL form ("FAIL  x", no colon; 32 probes print it).
out=$( (cd "$FIX" && bash "$TOOL" tests/red2sp.probe.sh main) 2>&1 ); rc=$?
[ $rc = 0 ] && ok "RED two-space FAIL: exit 0" || bad "RED two-space exit $rc (out: $out)"
grep -qF "RED: tests/red2sp.probe.sh fails at main (rc 1, 1 FAIL lines)" <<<"$out" \
  && ok "RED two-space FAIL: summary line counts the line" || bad "RED two-space summary (out: $out)"
grep -qF "FAIL  subject printed: old" <<<"$out" \
  && ok "RED two-space FAIL: the FAIL line is echoed" || bad "RED two-space FAIL line (out: $out)"

# RED with the bracket FAIL form ("FAIL [ ... ]"; the assertion-detail family).
out=$( (cd "$FIX" && bash "$TOOL" tests/redbrk.probe.sh main) 2>&1 ); rc=$?
[ $rc = 0 ] && ok "RED bracket FAIL: exit 0" || bad "RED bracket exit $rc (out: $out)"
grep -qF "RED: tests/redbrk.probe.sh fails at main (rc 1, 1 FAIL lines)" <<<"$out" \
  && ok "RED bracket FAIL: summary line counts the line" || bad "RED bracket summary (out: $out)"
grep -qF "FAIL [exit=1 want=0]: subject printed: old" <<<"$out" \
  && ok "RED bracket FAIL: the FAIL line is echoed" || bad "RED bracket FAIL line (out: $out)"
grep -qF "probe-red-check: red confirmed" <<<"$out" \
  && ok "RED bracket FAIL: confirmation line" || bad "RED bracket confirm (out: $out)"

# --expect matches a bracket FAIL line: exit 0.
out=$( (cd "$FIX" && bash "$TOOL" --expect 'subject printed' tests/redbrk.probe.sh main) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -qF "probe-red-check: red confirmed (expected text found)" <<<"$out" \
  && ok "--expect on bracket FAIL line: exit 0" \
  || bad "--expect bracket match (rc $rc; out: $out)"

# --expect missing from the bracket FAIL line: exit 3 (WRONG REASON).
out=$( (cd "$FIX" && bash "$TOOL" --expect 'no such text' tests/redbrk.probe.sh main) 2>&1 ); rc=$?
[ $rc = 3 ] && grep -qF "WRONG REASON: tests/redbrk.probe.sh fails at main" <<<"$out" \
  && ok "--expect miss on bracket FAIL line: exit 3" \
  || bad "--expect miss bracket (rc $rc; out: $out)"

# --expect matches a two-space FAIL line: exit 0.
out=$( (cd "$FIX" && bash "$TOOL" --expect 'subject printed' tests/red2sp.probe.sh main) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -qF "probe-red-check: red confirmed (expected text found)" <<<"$out" \
  && ok "--expect on two-space FAIL line: exit 0" \
  || bad "--expect two-space match (rc $rc; out: $out)"

# --expect matches a one-space FAIL line: exit 0.
out=$( (cd "$FIX" && bash "$TOOL" --expect 'subject printed' tests/red1sp.probe.sh main) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -qF "probe-red-check: red confirmed (expected text found)" <<<"$out" \
  && ok "--expect on one-space FAIL line: exit 0" \
  || bad "--expect one-space match (rc $rc; out: $out)"

# --expect missing from the two-space FAIL line: exit 3 (WRONG REASON).
out=$( (cd "$FIX" && bash "$TOOL" --expect 'no such text' tests/red2sp.probe.sh main) 2>&1 ); rc=$?
[ $rc = 3 ] && grep -qF "WRONG REASON: tests/red2sp.probe.sh fails at main" <<<"$out" \
  && ok "--expect miss on two-space FAIL line: exit 3" \
  || bad "--expect miss two-space (rc $rc; out: $out)"

# Not FAIL lines: indented, FAILED, a tab after FAIL, a bare FAIL; rc 1 without a FAIL line is INCONCLUSIVE.
out=$( (cd "$FIX" && bash "$TOOL" tests/notfail.probe.sh main) 2>&1 ); rc=$?
[ $rc = 2 ] && grep -qF "INCONCLUSIVE: tests/notfail.probe.sh" <<<"$out" \
  && ok "non-FAIL lines (indented, FAILED, tab, bare FAIL): exit 2 INCONCLUSIVE" \
  || bad "non-FAIL lines (rc $rc; out: $out)"

# The FAIL-line pattern is spelled in this tool (FAIL_RE) and in mutation-canary (FAIL_PATTERN); they must agree.
mc_pat=$(sed -n "s/^FAIL_PATTERN='\([^']*\)'.*/\1/p" "$SCRIPT_DIR/../plugins/seyag/bin/mutation-canary")
prc_pat=$(sed -n "s/^FAIL_RE='\([^']*\)'.*/\1/p" "$TOOL")
[ -n "$prc_pat" ] && [ "$mc_pat" = "$prc_pat" ] \
  && ok "the FAIL-line pattern is the same in probe-red-check and mutation-canary" \
  || bad "the FAIL-line pattern differs: probe-red-check [$prc_pat], mutation-canary [$mc_pat]"

# NOT RED: an already-green probe at base; exit 1.
out=$( (cd "$FIX" && bash "$TOOL" tests/green.probe.sh main) 2>&1 ); rc=$?
[ $rc = 1 ] && ok "NOT RED: exit 1" || bad "NOT RED exit $rc (out: $out)"
grep -qF "NOT RED: tests/green.probe.sh passes at main (rc 0) — the red check failed to prove red" <<<"$out" \
  && ok "NOT RED: summary line" || bad "NOT RED summary (out: $out)"
grep -qF "probe-red-check: no red" <<<"$out" && ok "NOT RED: no-red line" || bad "NOT RED line (out: $out)"

# INCONCLUSIVE: the probe dies before any assertion; exit 2, last lines shown.
out=$( (cd "$FIX" && bash "$TOOL" tests/dies.probe.sh main) 2>&1 ); rc=$?
[ $rc = 2 ] && ok "INCONCLUSIVE: exit 2" || bad "INCONCLUSIVE exit $rc (out: $out)"
grep -qF "INCONCLUSIVE: tests/dies.probe.sh exited rc " <<<"$out" \
  && ok "INCONCLUSIVE: summary line" || bad "INCONCLUSIVE summary (out: $out)"
grep -qF "probe-red-check: inconclusive" <<<"$out" \
  && ok "INCONCLUSIVE: line" || bad "INCONCLUSIVE line (out: $out)"
grep -qF "v2-helper.sh: No such file or directory" <<<"$out" \
  && ok "INCONCLUSIVE: the death error shown in the tail" || bad "INCONCLUSIVE tail (out: $out)"
! grep -q '^FAIL:' <<<"$out" \
  && ok "INCONCLUSIVE: no FAIL lines (else it would classify RED)" || bad "INCONCLUSIVE FAIL leak"

# Base resolution and path forms: default base origin/main fails cleanly on a
# repo without one; --help exits 0; repo-root-relative resolves from a subdir.
out=$( (cd "$FIX" && bash "$TOOL" tests/red.probe.sh nosuchref) 2>&1 ); rc=$?
[ $rc = 2 ] && grep -q "does not resolve" <<<"$out" \
  && ok "unresolvable base: exit 2" || bad "bad base (rc $rc; out: $out)"
out=$( (cd "$FIX" && bash "$TOOL" --help) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -q "Usage:" <<<"$out" && ok "--help: usage, exit 0" || bad "--help (rc $rc)"
out=$( (cd "$FIX/tools" && bash "$TOOL" tests/red.probe.sh main) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -qF "probe-red-check: red confirmed" <<<"$out" \
  && ok "repo-root-relative path resolves from a subdir" || bad "subdir path (rc $rc; out: $out)"
out=$( (cd "$FIX" && bash "$TOOL" tests/nosuch.probe.sh main) 2>&1 ); rc=$?
[ $rc = 2 ] && grep -q "no such probe" <<<"$out" \
  && ok "missing probe: exit 2" || bad "missing probe (rc $rc; out: $out)"

# Path escapes are refused before anything runs: an outside-ROOT probe would
# execute against its own tree and fabricate the verdict.
printf '#!/bin/bash\necho "FAIL: from the wrong tree"\nexit 1\n' > "$T/outside.probe.sh"
out=$( (cd "$FIX" && bash "$TOOL" "$T/outside.probe.sh" main) 2>&1 ); rc=$?
[ $rc = 2 ] && grep -qF "no such probe: $T/outside.probe.sh" <<<"$out" \
  && ok "outside-ROOT path: refused, exit 2" || bad "outside path (rc $rc; out: $out)"
out=$( (cd "$FIX/tools" && bash "$TOOL" ../tests/red.probe.sh main) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -qF "probe-red-check: red confirmed" <<<"$out" \
  && ok "dotform under ROOT: accepted, verdict from the base tree" \
  || bad "dotform under ROOT (rc $rc; out: $out)"

# TERM mid-run cleans up promptly too (timeout(1) sends TERM first).
check_term_interrupt "TERM" "$T/slow.ready" "$T/term.out" tests/slow.probe.sh main

# Cleanup: the registered worktree is gone and the ref is pruned.
wtcount=$(git -C "$FIX" worktree list | grep -c . || true)
[ "$wtcount" = 1 ] && ok "cleanup: only the main checkout remains registered" \
  || bad "cleanup: worktree list has $wtcount entries: $(git -C "$FIX" worktree list)"

# 1. --expect matching a FAIL line: exit 0, confirmation names expected text found.
out=$( (cd "$FIX" && bash "$TOOL" --expect 'subject printed: old' tests/red.probe.sh main) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -qF "probe-red-check: red confirmed (expected text found)" <<<"$out" \
  && ok "--expect match: exit 0 and expected-text confirmation" \
  || bad "--expect match (rc $rc; out: $out)"

# 2. --expect missing from FAIL lines: exit 3, WRONG REASON summary and footer.
out=$( (cd "$FIX" && bash "$TOOL" --expect 'no such text' tests/red.probe.sh main) 2>&1 ); rc=$?
[ $rc = 3 ] \
  && grep -qF "WRONG REASON: tests/red.probe.sh fails at main" <<<"$out" \
  && grep -qF "probe-red-check: red for the wrong reason" <<<"$out" \
  && ok "--expect miss: exit 3, WRONG REASON summary and footer" \
  || bad "--expect miss (rc $rc; out: $out)"

# 3. --expect text present only on an ok: line does not count: exit 3.
cat > "$FIX/tests/okline.probe.sh" <<'PROBE'
#!/bin/bash
echo "ok:   marker-text here"
echo "FAIL: something else"
exit 1
PROBE
out=$( (cd "$FIX" && bash "$TOOL" --expect marker-text tests/okline.probe.sh main) 2>&1 ); rc=$?
[ $rc = 3 ] && grep -qF "probe-red-check: red for the wrong reason" <<<"$out" \
  && ok "--expect ignores ok: lines: exit 3" \
  || bad "--expect okline (rc $rc; out: $out)"

# 4. --expect on dies.probe.sh: exit 2, INCONCLUSIVE summary (TEXT not consulted).
out=$( (cd "$FIX" && bash "$TOOL" --expect anything tests/dies.probe.sh main) 2>&1 ); rc=$?
[ $rc = 2 ] && grep -qF "INCONCLUSIVE: tests/dies.probe.sh exited rc " <<<"$out" \
  && ok "--expect on INCONCLUSIVE probe: exit 2, INCONCLUSIVE summary" \
  || bad "--expect dies (rc $rc; out: $out)"

# 5. Usage refusals, each exit 2.
out=$( (cd "$FIX" && bash "$TOOL" --expect '' tests/red.probe.sh main) 2>&1 ); rc=$?
[ $rc = 2 ] && grep -qF "must not be empty" <<<"$out" && ok "usage refusal: --expect '' exits 2" || bad "--expect '' (rc $rc; out: $out)"
out=$( (cd "$FIX" && bash "$TOOL" --expect a --expect b tests/red.probe.sh main) 2>&1 ); rc=$?
[ $rc = 2 ] && grep -qF "given more than once" <<<"$out" && ok "usage refusal: --expect given twice exits 2" || bad "--expect twice (rc $rc; out: $out)"
out=$( (cd "$FIX" && bash "$TOOL" --base main tests/red.probe.sh) 2>&1 ); rc=$?
[ $rc = 2 ] && grep -qF "valid only with --both" <<<"$out" && ok "usage refusal: --base without --both exits 2" || bad "--base without --both (rc $rc; out: $out)"
out=$( (cd "$FIX" && bash "$TOOL" --both) 2>&1 ); rc=$?
[ $rc = 2 ] && grep -qF "requires at least one probe" <<<"$out" && ok "usage refusal: --both with no probe exits 2" || bad "--both no probe (rc $rc; out: $out)"

# 6. --help mentions --expect, --both, and unrecognized FAIL form under INCONCLUSIVE.
out=$( (cd "$FIX" && bash "$TOOL" --help) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -q -- '--expect' <<<"$out" && grep -q -- '--both' <<<"$out" \
  && ok "--help mentions --expect and --both" \
  || bad "--help content (rc $rc; out: $out)"
[ $rc = 0 ] && grep -qF "does not recognize" <<<"$out" \
  && ok "--help INCONCLUSIVE mentions unrecognized FAIL form" \
  || bad "--help INCONCLUSIVE wording (rc $rc; out: $out)"

# 6b. Options after positionals, `--`, and positional-count reasons in single mode.
out=$( (cd "$FIX" && bash "$TOOL" tests/red.probe.sh --expect 'subject printed: old' main) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -qF "probe-red-check: red confirmed (expected text found)" <<<"$out" \
  && ok "option after positional in single mode: accepted, exit 0" \
  || bad "option after positional single (rc $rc; out: $out)"
out=$( (cd "$FIX" && bash "$TOOL" tests/red.probe.sh --bogus) 2>&1 ); rc=$?
[ $rc = 2 ] && grep -qF "unknown option: --bogus" <<<"$out" \
  && ok "unknown option after positional: exit 2 with option name" \
  || bad "unknown option after positional (rc $rc; out: $out)"
out=$( (cd "$FIX" && bash "$TOOL" --both tests/red.probe.sh --bogus) 2>&1 ); rc=$?
[ $rc = 2 ] && grep -qF "unknown option: --bogus" <<<"$out" \
  && ok "--both unknown option after positional: exit 2 with option name" \
  || bad "--both unknown option after positional (rc $rc; out: $out)"
out=$( (cd "$FIX" && bash "$TOOL" -- tests/red.probe.sh main) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -qF "probe-red-check: red confirmed" <<<"$out" \
  && ok "-- separator before positionals: accepted, exit 0" \
  || bad "-- separator before positionals (rc $rc; out: $out)"
out=$( (cd "$FIX" && bash "$TOOL" -- tests/red.probe.sh --expect) 2>&1 ); rc=$?
[ $rc = 2 ] && grep -qF "base '--expect' does not resolve" <<<"$out" \
  && ok "-- treats following -arg as positional, exit 2" \
  || bad "-- treats -arg as positional (rc $rc; out: $out)"
out0=$( (cd "$FIX" && bash "$TOOL") 2>&1 ); rc0=$?
out3=$( (cd "$FIX" && bash "$TOOL" tests/red.probe.sh main extra) 2>&1 ); rc3=$?
[ $rc0 = 2 ] && grep -qF "missing probe path" <<<"$out0" \
  && [ $rc3 = 2 ] && grep -qF "got 3 positional arguments" <<<"$out3" \
  && ok "positional count refusals print a reason line, exit 2" \
  || bad "positional count refusals (rc0=$rc0 out0=$out0; rc3=$rc3 out3=$out3)"

# 7. --both on fix branch: red+green exits 1; red alone exits 0.
git -C "$FIX" checkout -q fix
both_rg_out=$( (cd "$FIX" && bash "$TOOL" --both --base main tests/red.probe.sh tests/green.probe.sh) 2>&1 ); rc=$?
[ $rc = 1 ] \
  && grep -qxF "tests/red.probe.sh: base main RED (rc 1) | here PASS" <<<"$both_rg_out" \
  && grep -q '^tests/green\.probe\.sh: base main NOT RED (rc 0) | here FAIL' <<<"$both_rg_out" \
  && ok "--both red+green on fix: exit 1 with RED|PASS and NOT RED|FAIL lines" \
  || bad "--both red+green (rc $rc; out: $both_rg_out)"
# --both with the two-space FAIL form on both sides: red2sp RED on base and PASS
# here, green2sp NOT RED on base and FAIL here (the indented echo shows it).
out=$( (cd "$FIX" && bash "$TOOL" --both --base main tests/red2sp.probe.sh tests/green2sp.probe.sh) 2>&1 ); rc=$?
[ $rc = 1 ] \
  && grep -qxF "tests/red2sp.probe.sh: base main RED (rc 1) | here PASS" <<<"$out" \
  && grep -qxF "  here FAIL lines:" <<<"$out" \
  && grep -q '^tests/green2sp\.probe\.sh: base main NOT RED (rc 0) | here FAIL' <<<"$out" \
  && grep -qxF "  FAIL  subject printed: new" <<<"$out" \
  && ok "--both two-space red+green on fix: exit 1, RED|PASS, NOT RED|FAIL, indented FAIL echo" \
  || bad "--both two-space red+green (rc $rc; out: $out)"
out=$( (cd "$FIX" && bash "$TOOL" --both --base main tests/red.probe.sh) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -qxF "tests/red.probe.sh: base main RED (rc 1) | here PASS" <<<"$out" \
  && ok "--both red alone on fix: exit 0" \
  || bad "--both red alone (rc $rc; out: $out)"

# 8. --both --base main tests/dies.probe.sh on fix branch: base INCONCLUSIVE, here PASS, exit 2.
both_dies_out=$( (cd "$FIX" && bash "$TOOL" --both --base main tests/dies.probe.sh) 2>&1 ); rc=$?
[ $rc = 2 ] && grep -qxF "tests/dies.probe.sh: base main INCONCLUSIVE (rc 1) | here PASS" <<<"$both_dies_out" \
  && grep -qxF "  base output tail:" <<<"$both_dies_out" \
  && ok "--both dies on fix: base INCONCLUSIVE, here PASS, exit 2" \
  || bad "--both dies (rc $rc; out: $both_dies_out)"

# 8b. --both on the bracket FAIL form: redbrk is RED at base (its FAIL [ ... ] line
# is recognized now) and PASS here on the fix branch.
out=$( (cd "$FIX" && bash "$TOOL" --both --base main tests/redbrk.probe.sh) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -qxF "tests/redbrk.probe.sh: base main RED (rc 1) | here PASS" <<<"$out" \
  && ok "--both redbrk on fix: exit 0" \
  || bad "--both redbrk (rc $rc; out: $out)"

# 8c. --both --expect miss on the bracket form: base WRONG REASON (the probe's
# own rc 1), exit 1, with the labeled base FAIL-lines evidence block (heading
# pinned contiguously before its evidence line).
out=$( (cd "$FIX" && bash "$TOOL" --both --expect 'no such text' --base main tests/redbrk.probe.sh) 2>&1 ); rc=$?
brk_block=$'  base FAIL lines:\n  FAIL [exit=1 want=0]: subject printed: old'
[ $rc = 1 ] \
  && grep -qxF "tests/redbrk.probe.sh: base main WRONG REASON (rc 1) | here PASS" <<<"$out" \
  && [[ $out == *"$brk_block"* ]] \
  && ok "--both redbrk --expect miss: exit 1, WRONG REASON|PASS, labeled base FAIL lines" \
  || bad "--both redbrk --expect miss (rc $rc; out: $out)"

# 8d. --both here-side unrecognized failure: unrec passes at base (NOT RED, rc 0)
# and fails here with a FAILED line, so the here evidence prints the
# labeled tail instead of FAIL lines.
out=$( (cd "$FIX" && bash "$TOOL" --both --base main tests/unrec.probe.sh) 2>&1 ); rc=$?
[ $rc = 1 ] \
  && grep -qxF "tests/unrec.probe.sh: base main NOT RED (rc 0) | here FAIL (rc 1)" <<<"$out" \
  && grep -qxF "  here output tail:" <<<"$out" \
  && grep -qxF "  FAILED subject printed: new" <<<"$out" \
  && ok "--both here unrecognized failure: exit 1, labeled here output tail" \
  || bad "--both here unrecognized (rc $rc; out: $out)"

# 8e. --both --expect match and WRONG REASON miss on standard FAIL: probe,
# --both here-side bracket FAIL, and options after positionals in --both mode.
out=$( (cd "$FIX" && bash "$TOOL" --both --expect 'subject printed: old' --base main tests/red.probe.sh) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -qxF "tests/red.probe.sh: base main RED (rc 1) | here PASS" <<<"$out" \
  && ok "--both --expect match on fix: exit 0, RED|PASS" \
  || bad "--both --expect match on fix (rc $rc; out: $out)"

out=$( (cd "$FIX" && bash "$TOOL" --both --expect 'no such text' --base main tests/red.probe.sh) 2>&1 ); rc=$?
red_miss_block=$'  base FAIL lines:\n  FAIL: subject printed: old'
[ $rc = 1 ] \
  && grep -qxF "tests/red.probe.sh: base main WRONG REASON (rc 1) | here PASS" <<<"$out" \
  && [[ $out == *"$red_miss_block"* ]] \
  && ok "--both --expect miss on fix: exit 1, WRONG REASON|PASS, labeled base FAIL lines" \
  || bad "--both --expect miss on fix (rc $rc; out: $out)"

out=$( (cd "$FIX" && bash "$TOOL" --both --base main tests/greenbrk.probe.sh) 2>&1 ); rc=$?
gbrk_block=$'  here FAIL lines:\n  FAIL [exit=1 want=0]: subject printed: new'
[ $rc = 1 ] \
  && grep -qxF "tests/greenbrk.probe.sh: base main NOT RED (rc 0) | here FAIL (rc 1)" <<<"$out" \
  && [[ $out == *"$gbrk_block"* ]] \
  && ok "--both here bracket FAIL: exit 1, labeled here FAIL lines" \
  || bad "--both here bracket FAIL (rc $rc; out: $out)"

out=$( (cd "$FIX" && bash "$TOOL" --both tests/red.probe.sh --expect 'subject printed: old' --base main) 2>&1 ); rc=$?
[ $rc = 0 ] && grep -qxF "tests/red.probe.sh: base main RED (rc 1) | here PASS" <<<"$out" \
  && ok "options after positional in --both mode: accepted, exit 0" \
  || bad "options after positional --both (rc $rc; out: $out)"

# 8f. --both failed worktree add on later probe: preserves earlier verdicts and prints summary.
REAL_GIT=$(command -v git)
mkdir -p "$T/wtfail-bin"
cat > "$T/wtfail-bin/git" <<'WRAP'
#!/bin/bash
prev=""
is_wt_add=0
for arg in "$@"; do
  if [ "$prev" = "worktree" ] && [ "$arg" = "add" ]; then
    is_wt_add=1
    break
  fi
  prev=$arg
done
if [ "$is_wt_add" -eq 1 ]; then
  n=0
  [ -f "$WTFAIL_COUNT_FILE" ] && n=$(cat "$WTFAIL_COUNT_FILE")
  n=$((n + 1))
  echo "$n" > "$WTFAIL_COUNT_FILE"
  if [ "$n" -eq 2 ]; then
    echo "fatal: simulated worktree add failure" >&2
    exit 128
  fi
fi
exec "$REAL_GIT" "$@"
WRAP
chmod +x "$T/wtfail-bin/git"

rm -f "$T/wtfail.count"
out=$( (cd "$FIX" && PATH="$T/wtfail-bin:$PATH" REAL_GIT="$REAL_GIT" WTFAIL_COUNT_FILE="$T/wtfail.count" \
  bash "$TOOL" --both --base main tests/red.probe.sh tests/red2sp.probe.sh) 2>&1 ); rc=$?
[ $rc = 2 ] \
  && grep -qxF "tests/red.probe.sh: base main RED (rc 1) | here PASS" <<<"$out" \
  && grep -qxF "tests/red2sp.probe.sh: base main INCONCLUSIVE (rc 128) | here PASS" <<<"$out" \
  && grep -qxF "  base output tail:" <<<"$out" \
  && grep -qF "simulated worktree add failure" <<<"$out" \
  && grep -qxF "probe-red-check: both: 2 probes, 1 red at base and passing here" <<<"$out" \
  && ok "--both failed worktree add on later probe: preserves earlier verdict and summary, exit 2" \
  || bad "--both failed worktree add on later probe (rc $rc; out: $out)"

rm -f "$T/wtfail.count"
out=$( (cd "$FIX" && PATH="$T/wtfail-bin:$PATH" REAL_GIT="$REAL_GIT" WTFAIL_COUNT_FILE="$T/wtfail.count" \
  bash "$TOOL" --both --base main tests/green.probe.sh tests/red2sp.probe.sh) 2>&1 ); rc=$?
[ $rc = 1 ] \
  && grep -qxF "probe-red-check: both: 2 probes, 0 red at base and passing here" <<<"$out" \
  && ok "--both failed worktree add after definite failure: summary printed, exit 1" \
  || bad "--both failed worktree add after definite failure (rc $rc; out: $out)"

# 8g. Single-mode failed worktree add: pre-seed wtfail-bin/git to 1 so the first
# worktree add fails -> exit 2, stderr prints the failure line, stdout empty, no leaked worktree.
printf '1\n' > "$T/wtfail.count"
(cd "$FIX" && PATH="$T/wtfail-bin:$PATH" REAL_GIT="$REAL_GIT" WTFAIL_COUNT_FILE="$T/wtfail.count" \
  bash "$TOOL" tests/red.probe.sh main) >"$T/wtfail-single.out" 2>"$T/wtfail-single.err"; rc=$?
s_out=$(cat "$T/wtfail-single.out")
s_err=$(cat "$T/wtfail-single.err")
wtcount=$(git -C "$FIX" worktree list | grep -c . || true)
[ "$rc" = 2 ] \
  && [ -z "$s_out" ] \
  && grep -qxF "probe-red-check: worktree add at 'main' failed" <<<"$s_err" \
  && [ "$wtcount" = 1 ] \
  && ok "single-mode failed worktree add: exit 2, stderr line, stdout empty, no leaked worktree" \
  || bad "single-mode failed worktree add (rc=$rc wtcount=$wtcount out=$s_out err=$s_err)"

git -C "$FIX" checkout -q main

# 9. Verdict parity: --both base verdict word equals single-mode verdict for red, green, dies.
s_red=$( (cd "$FIX" && bash "$TOOL" tests/red.probe.sh main) 2>&1 ); s_red=${s_red%%:*}
s_green=$( (cd "$FIX" && bash "$TOOL" tests/green.probe.sh main) 2>&1 ); s_green=${s_green%%:*}
s_dies=$( (cd "$FIX" && bash "$TOOL" tests/dies.probe.sh main) 2>&1 ); s_dies=${s_dies%%:*}
b_red=$(sed -n 's/^tests\/red\.probe\.sh: base main \(.*\) (rc [0-9]*) | here .*/\1/p' <<<"$both_rg_out")
b_green=$(sed -n 's/^tests\/green\.probe\.sh: base main \(.*\) (rc [0-9]*) | here .*/\1/p' <<<"$both_rg_out")
b_dies=$(sed -n 's/^tests\/dies\.probe\.sh: base main \(.*\) (rc [0-9]*) | here .*/\1/p' <<<"$both_dies_out")
[ "$b_red" = "RED" ] && [ "$b_red" = "$s_red" ] \
  && [ "$b_green" = "NOT RED" ] && [ "$b_green" = "$s_green" ] \
  && [ "$b_dies" = "INCONCLUSIVE" ] && [ "$b_dies" = "$s_dies" ] \
  && ok "verdict parity: --both base verdicts equal single-mode (RED / NOT RED / INCONCLUSIVE)" \
  || bad "verdict parity (single: $s_red/$s_green/$s_dies vs both: $b_red/$b_green/$b_dies)"

# 10. Isolation: fresh base worktree per probe in --both mode.
cat > "$FIX/tests/writer.probe.sh" <<'PROBE'
#!/bin/bash
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
: > "$D/leftover"
echo "FAIL: wrote leftover"
exit 1
PROBE
cat > "$FIX/tests/reader.probe.sh" <<'PROBE'
#!/bin/bash
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
[ -e "$D/leftover" ] && exit 0
echo "FAIL: no leftover"
exit 1
PROBE
out=$( (cd "$FIX" && bash "$TOOL" --both --base main tests/writer.probe.sh tests/reader.probe.sh) 2>&1 ); rc=$?
rm -f "$FIX/leftover"
grep -q '^tests/reader\.probe\.sh:.*base main RED' <<<"$out" \
  && ok "isolation: reader sees fresh base tree without writer leftover" \
  || bad "isolation (rc $rc; out: $out)"

# 11. After all --both cases, worktree list shows only the main checkout.
wtcount=$(git -C "$FIX" worktree list | grep -c . || true)
[ "$wtcount" = 1 ] && ok "--both cleanup: only the main checkout remains registered" \
  || bad "--both cleanup: worktree list has $wtcount entries: $(git -C "$FIX" worktree list)"

# 12. --both mode TERM cleans up worktree registration promptly.
check_term_interrupt "--both TERM" "$T/slow-both.ready" "$T/term-both.out" --both --base main tests/slow.probe.sh

# 13. --both on an unborn HEAD prints HEAD (unborn) instead of a blank commit id.
UNBORN="$T/unborn"
git init -q -b main "$UNBORN"
git -C "$UNBORN" config user.email t@t
git -C "$UNBORN" config user.name t
mkdir -p "$UNBORN/tools" "$UNBORN/tests"
echo 'echo old' > "$UNBORN/tools/subject.sh"
git -C "$UNBORN" add tools/subject.sh
git -C "$UNBORN" commit -qm "base subject"
git -C "$UNBORN" checkout -q --orphan wip
echo 'echo new' > "$UNBORN/tools/subject.sh"
cp "$FIX/tests/red.probe.sh" "$UNBORN/tests/red.probe.sh"
out=$( (cd "$UNBORN" && bash "$TOOL" --both --base main tests/red.probe.sh) 2>&1 ); rc=$?
[ $rc = 0 ] \
  && grep -qxF "here = working tree at HEAD (unborn), dirty" <<<"$out" \
  && grep -qxF "tests/red.probe.sh: base main RED (rc 1) | here PASS" <<<"$out" \
  && ok "--both on unborn HEAD: prints HEAD (unborn) and exits 0" \
  || bad "--both on unborn HEAD (rc $rc; out: $out)"

exit $fail
