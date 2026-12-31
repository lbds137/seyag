#!/bin/bash
# Fixture check for tests/run-probes.sh against a synthetic repo of fake probes:
# suite-order output under -j 1 and -j 3, non-zero exit status, self-SIGKILL (137),
# process-group cleanup of a leaked background child, SIGTERM propagation,
# resource-profile clamping and -j 1 skip, -j / --jobs option parsing (including
# leading zeros and the 9-digit cap), --shard partitioning and balance,
# longest-first launch order, --durations-out, and the untracked-dirs pollution
# check.
# Usage: tests/run-probes-runner.probe.sh   (from anywhere; never recurses into real probes)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

gone() {
  local pid=$1 i
  [ -n "$pid" ] || return 1
  for ((i = 0; i < 40; i++)); do
    if ! kill -0 "$pid" 2>/dev/null || grep -q '^State:[[:space:]]*Z' "/proc/$pid/status" 2>/dev/null; then
      return 0
    fi
    sleep 0.05
  done
  return 1
}

T=$(mktemp -d)
R="$T/repo"
PIDFILE="$R/leaked.pid"
RC="$T/clamprepo"
CLAMP_PIDFILE="$RC/leaked.pid"
RS="$T/sigrepo"
SIG_LEAK_PIDFILE="$RS/leaked.pid"
SIG_FG_PIDFILE="$RS/fg.pid"
leaked_pids=()
cleanup() {
  local f
  for f in "$PIDFILE" "$CLAMP_PIDFILE" "$SIG_LEAK_PIDFILE" "$SIG_FG_PIDFILE"; do
    [ -s "$f" ] && leaked_pids+=("$(<"$f")")
  done
  # A recorded PID may be long dead and reused: kill it only while it is still
  # one of this probe's own sleep/bash fixtures.
  local p comm
  for p in ${leaked_pids[@]+"${leaked_pids[@]}"}; do
    comm=$(cat "/proc/$p/comm" 2>/dev/null) || continue
    case "$comm" in sleep | bash) kill -9 "$p" 2>/dev/null || true ;; esac
  done
  rm -rf "$T"
}
trap cleanup EXIT
# Hermetic config: no user or project seyag config file and no inherited knob reach the bin.
mkdir -p "$T/xdg" "$T/home"
export XDG_CONFIG_HOME="$T/xdg" HOME="$T/home"
unset CLAUDE_PROJECT_DIR SYG_CONFIG

mkdir -p "$R/tests" "$R/plugins/seyag/hooks"
cp "$REPO/tests/run-probes.sh" "$R/tests/run-probes.sh"
chmod +x "$R/tests/run-probes.sh"
RUNNER="$R/tests/run-probes.sh"

cat >"$R/tests/a.probe.sh" <<'EOF'
#!/bin/bash
sleep 0.3
exit 0
EOF

cat >"$R/tests/b.probe.sh" <<'EOF'
#!/bin/bash
echo bad
exit 3
EOF

cat >"$R/tests/c.probe.sh" <<'EOF'
#!/bin/bash
exit 0
EOF

cat >"$R/tests/d.probe.sh" <<'EOF'
#!/bin/bash
kill -9 $$
EOF

cat >"$R/tests/e.probe.sh" <<'EOF'
#!/bin/bash
sleep 300 &
echo "$!" >"$(dirname "${BASH_SOURCE[0]}")/../leaked.pid"
exit 0
EOF

want_lines='PASS  a
FAIL  b (exit 3)
      bad
PASS  c
FAIL  d (exit 137)
      (SIGTERM/SIGKILL after the 600s per-probe ceiling — usually the timeout, but an external cancel looks the same; the probe'\''s own output follows)
PASS  e
---
3 passed, 2 failed (of 5)'

rm -f "$PIDFILE"
out1=$(env -u SYG_PROBE_TIMEOUT bash "$RUNNER" -j 1)
rc1=$?
[ -s "$PIDFILE" ] && leaked_pids+=("$(<"$PIDFILE")")
if [ "$rc1" -eq 1 ] && [ "$(grep -v '^ *$' <<<"$out1")" = "$want_lines" ]; then
  ok "-j 1: suite-order PASS/FAIL lines, indented failure output, summary 3 passed, 2 failed (of 5), exit 1"
else
  bad "-j 1 (rc=$rc1): [$out1]"
fi
if [ -s "$PIDFILE" ] && gone "$(<"$PIDFILE")"; then
  ok "-j 1: leaked sleep 300 PID ($(<"$PIDFILE")) is no longer alive"
else
  bad "-j 1: leaked sleep 300 PID (${PIDFILE}: $(cat "$PIDFILE" 2>/dev/null)) still alive or missing"
fi

rm -f "$PIDFILE"
out3=$(env -u SYG_PROBE_TIMEOUT bash "$RUNNER" -j 3)
rc3=$?
[ -s "$PIDFILE" ] && leaked_pids+=("$(<"$PIDFILE")")
if [ "$rc3" -eq 1 ] && [ "$(grep -v '^ *$' <<<"$out3")" = "$want_lines" ]; then
  ok "-j 3: suite-order PASS/FAIL lines, indented failure output, summary 3 passed, 2 failed (of 5), exit 1"
else
  bad "-j 3 (rc=$rc3): [$out3]"
fi
if [ -s "$PIDFILE" ] && gone "$(<"$PIDFILE")"; then
  ok "-j 3: leaked sleep 300 PID ($(<"$PIDFILE")) is no longer alive"
else
  bad "-j 3: leaked sleep 300 PID (${PIDFILE}: $(cat "$PIDFILE" 2>/dev/null)) still alive or missing"
fi

if [ "$out1" = "$out3" ]; then
  ok "-j 1 and -j 3 outputs are identical"
else
  bad "-j 1 and -j 3 outputs differ: [-j 1: $out1] vs [-j 3: $out3]"
fi

# Host resource profile clamp: when plugins/seyag/bin/resource-profile is present
# beside tests/run-probes.sh, -j 3 under SYG_MAX_PARALLEL=1 clamps to 1 on stderr
# and produces output identical to -j 1.
cp -R "$R" "$RC"
mkdir -p "$RC/plugins/seyag/bin" "$RC/plugins/seyag/hooks/lib" "$RC/plugins/seyag/lib"
cp "$REPO/plugins/seyag/bin/resource-profile" "$RC/plugins/seyag/bin/resource-profile"
cp "$REPO/plugins/seyag/hooks/lib/config-env.sh" "$RC/plugins/seyag/hooks/lib/config-env.sh"
cp "$REPO/plugins/seyag/lib/psi.sh" "$RC/plugins/seyag/lib/psi.sh"
chmod +x "$RC/plugins/seyag/bin/resource-profile"
rm -f "$CLAMP_PIDFILE"
out_clamp=$(env -u SYG_PROBE_TIMEOUT -u SYG_RESOURCE_PROFILE SYG_CONFIG=0 SYG_MAX_PARALLEL=1 \
  bash "$RC/tests/run-probes.sh" -j 3 2>"$T/clamp.err")
rc_clamp=$?
err_clamp=$(<"$T/clamp.err")
[ -s "$CLAMP_PIDFILE" ] && leaked_pids+=("$(<"$CLAMP_PIDFILE")")
if [ "$rc_clamp" -eq 1 ] && [ "$out_clamp" = "$out1" ] \
  && grep -qF 'resource-profile: clamped jobs 3 -> 1 (SYG_MAX_PARALLEL=1)' <<<"$err_clamp" \
  && [ -s "$CLAMP_PIDFILE" ] && gone "$(<"$CLAMP_PIDFILE")"; then
  ok "resource-profile clamp: -j 3 with SYG_MAX_PARALLEL=1 matches -j 1 output and prints clamp line on stderr"
else
  bad "resource-profile clamp (rc=$rc_clamp): out=[$out_clamp] err=[$err_clamp]"
fi

rm -f "$CLAMP_PIDFILE"
out_j1_rp=$(env -u SYG_PROBE_TIMEOUT -u SYG_MAX_PARALLEL SYG_CONFIG=0 SYG_RESOURCE_PROFILE=fast \
  bash "$RC/tests/run-probes.sh" -j 1 2>"$T/j1-rp.err")
rc_j1_rp=$?
err_j1_rp=$(<"$T/j1-rp.err")
[ -s "$CLAMP_PIDFILE" ] && leaked_pids+=("$(<"$CLAMP_PIDFILE")")
if [ "$rc_j1_rp" -eq 1 ] && [ "$out_j1_rp" = "$out1" ] \
  && ! grep -qF 'resource-profile:' <<<"$err_j1_rp" \
  && [ -s "$CLAMP_PIDFILE" ] && gone "$(<"$CLAMP_PIDFILE")"; then
  ok "resource-profile skipped at -j 1: SYG_RESOURCE_PROFILE=fast produces no resource-profile: stderr line"
else
  bad "resource-profile -j 1 skip (rc=$rc_j1_rp): out=[$out_j1_rp] err=[$err_j1_rp]"
fi

want_usage="Usage: tests/run-probes.sh [-j N | --jobs N] [--shard I/N] [--durations-out FILE]"
for bad_args in "-j x" "-j -1" "-j 99999999999999999999" "--jobs=1234567890" "--bogus"; do
  # shellcheck disable=SC2086 # intentional word splitting of flag + arg pair
  out=$(bash "$RUNNER" $bad_args 2>"$T/err")
  rc=$?
  err=$(<"$T/err")
  if [ "$rc" -eq 2 ] && [ -z "$out" ] && [ "$err" = "$want_usage" ]; then
    ok "invalid option '$bad_args': exit 2 with usage line on stderr"
  else
    bad "invalid option '$bad_args': rc=$rc out=[$out] err=[$err]"
  fi
done

rm -f "$PIDFILE"
out_zpad=$(env -u SYG_PROBE_TIMEOUT bash "$RUNNER" -j 0000000000001)
rc_zpad=$?
[ -s "$PIDFILE" ] && leaked_pids+=("$(<"$PIDFILE")")
if [ "$rc_zpad" -eq 1 ] && [ "$out_zpad" = "$out1" ] \
  && [ -s "$PIDFILE" ] && gone "$(<"$PIDFILE")"; then
  ok "valid option '-j 0000000000001': leading zeros stripped, output matches -j 1"
else
  bad "valid option '-j 0000000000001': rc=$rc_zpad out=[$out_zpad]"
fi

for ok_args in "-j0" "--jobs=2" "-j 2"; do
  rm -f "$PIDFILE"
  # shellcheck disable=SC2086 # intentional word splitting of flag + arg pair
  out=$(bash "$RUNNER" $ok_args)
  rc=$?
  [ -s "$PIDFILE" ] && leaked_pids+=("$(<"$PIDFILE")")
  if [ "$rc" -eq 1 ] && [ "$(tail -n 1 <<<"$out")" = "3 passed, 2 failed (of 5)" ] \
    && [ -s "$PIDFILE" ] && gone "$(<"$PIDFILE")"; then
    ok "valid option '$ok_args': exit 1 with summary '3 passed, 2 failed (of 5)' and leaked child stopped"
  else
    bad "valid option '$ok_args': rc=$rc out=[$out]"
  fi
done

# --- --shard, longest-first launch order, --durations-out ---
# Six fake probes a..f that log their start and pass. Table seconds: a 5, b 9,
# c 1, d 7, e 3, f 2. Longest first: b d a e f c. Greedy over 3 shards (smallest
# running total, ties to the lowest shard): b->1 (9), d->2 (7), a->3 (5),
# e->3 (8), f->2 (9), c->3 (9). So shard 1 = {b}, 2 = {d f}, 3 = {a c e}.
RP="$T/shardrepo"
mkdir -p "$RP/tests" "$RP/plugins/seyag/hooks"
cp "$REPO/tests/run-probes.sh" "$RP/tests/run-probes.sh"
for n in a b c d e f; do
  cat >"$RP/tests/$n.probe.sh" <<EOF
#!/bin/bash
echo $n >>"\$(dirname "\${BASH_SOURCE[0]}")/../start.log"
exit 0
EOF
done
printf '%s\n' \
  '# fixture durations' \
  '' \
  $'tests/a.probe.sh\t5.0' \
  $'tests/b.probe.sh\t9' \
  $'tests/c.probe.sh\t1.0' \
  $'tests/d.probe.sh\t7.0' \
  $'tests/e.probe.sh\t3.0' \
  $'tests/f.probe.sh\t2.0' \
  $'tests/ghost.probe.sh\t99.0' >"$RP/tests/probe-durations.tsv"
RPRUN="$RP/tests/run-probes.sh"

shard_names() { # prints the PASS names of one --shard run, space separated
  bash "$RPRUN" -j 2 "$@" 2>/dev/null | awk '/^PASS/ { printf "%s ", $2 }'
}

s1=$(shard_names --shard 1/3)
s2=$(shard_names --shard 2/3)
s3=$(shard_names --shard 3/3)
union=$(printf '%s\n' $s1 $s2 $s3 | sort | tr '\n' ' ')
if [ "$union" = "a b c d e f " ]; then
  ok "--shard 1/3, 2/3, 3/3 together run every probe exactly once"
else
  bad "--shard partition: 1/3=[$s1] 2/3=[$s2] 3/3=[$s3] union=[$union]"
fi

if [ "$s1" = "b " ] && [ "$s2" = "d f " ] && [ "$s3" = "a c e " ]; then
  ok "--shard split matches the hand-computed greedy balance (1={b} 2={d f} 3={a c e})"
else
  bad "--shard balance: 1/3=[$s1] 2/3=[$s2] 3/3=[$s3]"
fi

out=$(bash "$RPRUN" -j 2 --shard=3/3 2>"$T/err")
rc=$?
err=$(<"$T/err")
want_s3=$'PASS  a\nPASS  c\nPASS  e\n---\n3 passed, 0 failed (of 3)'
if [ "$rc" -eq 0 ] && [ "$out" = "$want_s3" ] \
  && [ "$(grep -cF 'run-probes: shard 3/3: 3 of 6 probes' <<<"$err")" -eq 1 ]; then
  ok "--shard=3/3: suite-order PASS lines, summary over the selected probes, shard line on stderr"
else
  bad "--shard=3/3: rc=$rc out=[$out] err=[$err]"
fi

rm -f "$RP/start.log"
out=$(bash "$RPRUN" -j 1)
rc=$?
order=$(tr '\n' ' ' <"$RP/start.log")
want_all=$'PASS  a\nPASS  b\nPASS  c\nPASS  d\nPASS  e\nPASS  f\n---\n6 passed, 0 failed (of 6)'
if [ "$rc" -eq 0 ] && [ "$order" = "b d a e f c " ] && [ "$out" = "$want_all" ]; then
  ok "-j 1: probes start longest-first (b d a e f c) while PASS lines stay in suite order"
else
  bad "longest-first: rc=$rc start order=[$order] out=[$out]"
fi

# Duration parser edge cases, one probe per row: p abc (not a number) 100; q 010.1
# with a CRLF ending (CR stripped, leading zero read as decimal) 101; r 9.96
# (second decimal rounds up) 100; s 9.949 (rounds on the second decimal only) 99;
# t -5 (sign not accepted) 100; u 1234567890 (over 9 integer digits) 100; v 0.04
# (rounds down to 0) 0; w 0.05 (rounds up to 1) 1; x 1.2.3 (malformed) 100; y
# empty value 100; z 123456789 (9 integer digits, accepted) 1234567890. Tenths
# parsed; the default is 100.
PP="$T/parserepo"
mkdir -p "$PP/tests" "$PP/plugins/seyag/hooks"
cp "$REPO/tests/run-probes.sh" "$PP/tests/run-probes.sh"
for n in p q r s t u v w x y z; do
  cat >"$PP/tests/$n.probe.sh" <<EOF
#!/bin/bash
echo $n >>"\$(dirname "\${BASH_SOURCE[0]}")/../start.log"
exit 0
EOF
done
printf '%s\n' \
  '# fixture durations' \
  '' \
  $'tests/p.probe.sh\tabc' \
  $'tests/q.probe.sh\t010.1\r' \
  $'tests/r.probe.sh\t9.96' \
  $'tests/s.probe.sh\t9.949' \
  $'tests/t.probe.sh\t-5' \
  $'tests/u.probe.sh\t1234567890' \
  $'tests/v.probe.sh\t0.04' \
  $'tests/w.probe.sh\t0.05' \
  $'tests/x.probe.sh\t1.2.3' \
  $'tests/y.probe.sh\t' \
  $'tests/z.probe.sh\t123456789' >"$PP/tests/probe-durations.tsv"
rm -f "$PP/start.log"
out=$(bash "$PP/tests/run-probes.sh" -j 1)
rc=$?
order=$(tr '\n' ' ' <"$PP/start.log")
if [ "$rc" -eq 0 ] && [ "$order" = "z q p r t u x y s w v " ]; then
  ok "duration parser: CRLF, leading zero, the 9-digit cap, second-decimal rounding and malformed values (default 10 s) give start order z q p r t u x y s w v"
else
  bad "duration parser: rc=$rc start order=[$order] (want [z q p r t u x y s w v ]) out=[$out]"
fi

# No table: every probe counts as 10 s, so the split is by path: 1={a c e} 2={b d f}.
mv "$RP/tests/probe-durations.tsv" "$RP/probe-durations.saved"
n1=$(shard_names --shard 1/2)
n2=$(shard_names --shard 2/2)
union=$(printf '%s\n' $n1 $n2 | sort | tr '\n' ' ')
if [ "$union" = "a b c d e f " ] && [ "$n1" = "a c e " ] && [ "$n2" = "b d f " ]; then
  ok "no probe-durations.tsv: --shard 1/2 and 2/2 still partition the set (all probes count 10 s)"
else
  bad "no table: 1/2=[$n1] 2/2=[$n2] union=[$union]"
fi
mv "$RP/probe-durations.saved" "$RP/tests/probe-durations.tsv"

for bad_spec in "0/3" "4/3" "1/0" "x" "1/3/2"; do
  out=$(bash "$RPRUN" --shard "$bad_spec" 2>"$T/err")
  rc=$?
  err=$(<"$T/err")
  if [ "$rc" -eq 2 ] && [ -z "$out" ] && [ "$err" = "$want_usage" ]; then
    ok "invalid --shard '$bad_spec': exit 2 with usage line on stderr"
  else
    bad "invalid --shard '$bad_spec': rc=$rc out=[$out] err=[$err]"
  fi
done

out=$(bash "$RPRUN" --shard 9/9 2>"$T/err")
rc=$?
err=$(<"$T/err")
if [ "$rc" -eq 0 ] && [ "$out" = $'---\n0 passed, 0 failed (of 0)' ] \
  && [ "$(grep -cF 'run-probes: shard 9/9: 0 of 6 probes' <<<"$err")" -eq 1 ]; then
  ok "--shard 9/9 over 6 probes: empty shard exits 0 with '0 passed, 0 failed (of 0)'"
else
  bad "empty shard: rc=$rc out=[$out] err=[$err]"
fi

# --durations-out: a run whose probes all pass writes one row per probe, suite
# order; a run with a failing probe writes nothing; with --shard it is a usage error.
RD="$T/durrepo"
mkdir -p "$RD/tests" "$RD/plugins/seyag/hooks"
cp "$REPO/tests/run-probes.sh" "$RD/tests/run-probes.sh"
printf '#!/bin/bash\nsleep 0.3\nexit 0\n' >"$RD/tests/x.probe.sh"
printf '#!/bin/bash\nexit 0\n' >"$RD/tests/z.probe.sh"
for dur_args in "--durations-out $T/dur1.tsv" "--durations-out=$T/dur1.tsv"; do
  rm -f "$T/dur1.tsv"
  # shellcheck disable=SC2086 # intentional word splitting of flag + arg pair
  out=$(bash "$RD/tests/run-probes.sh" -j 2 $dur_args 2>/dev/null)
  rc=$?
  rows=$(grep -v '^#' "$T/dur1.tsv" 2>/dev/null)
  comments=$(grep -c '^#' "$T/dur1.tsv" 2>/dev/null)
  paths=$(awk -F'\t' '{ printf "%s ", $1 }' <<<"$rows")
  numeric=$(awk -F'\t' '$2 !~ /^[0-9]+\.[0-9]$/ { n++ } END { print n + 0 }' <<<"$rows")
  slow=$(awk -F'\t' '$1 == "tests/x.probe.sh" && $2 >= 0.3 { print "yes" }' <<<"$rows")
  if [ "$rc" -eq 0 ] && [ "$comments" -eq 2 ] \
    && [ "$paths" = "tests/x.probe.sh tests/z.probe.sh " ] \
    && [ "$numeric" -eq 0 ] && [ "$slow" = "yes" ]; then
    ok "'${dur_args%%[ =]*}': all probes pass, so two comment lines, then a numeric row per probe in suite order"
  else
    bad "'$dur_args': rc=$rc comments=$comments paths=[$paths] non-numeric=$numeric slow=[$slow] out=[$out]"
  fi
done

# A failing probe: no file, a 'not writing' line on stderr, exit status still 1.
printf '#!/bin/bash\nexit 3\n' >"$RD/tests/y.probe.sh"
rm -f "$T/dur2.tsv"
out=$(bash "$RD/tests/run-probes.sh" -j 2 --durations-out "$T/dur2.tsv" 2>"$T/err")
rc=$?
err=$(<"$T/err")
if [ "$rc" -eq 1 ] && [ ! -e "$T/dur2.tsv" ] \
  && [ "$(grep -cxF "run-probes: not writing $T/dur2.tsv: 1 probe(s) failed" <<<"$err")" -eq 1 ] \
  && [ "$(tail -n 1 <<<"$out")" = "2 passed, 1 failed (of 3)" ]; then
  ok "--durations-out with a failing probe: no file, 'not writing' line on stderr, summary kept, exit 1"
else
  bad "--durations-out with a failing probe: rc=$rc file=$([ -e "$T/dur2.tsv" ] && echo present || echo absent) err=[$err] out=[$out]"
fi

# --durations-out with --shard is a usage error: exit 2, usage line, no file.
rm -f "$T/dur3.tsv"
out=$(bash "$RD/tests/run-probes.sh" --shard 1/2 --durations-out "$T/dur3.tsv" 2>"$T/err")
rc=$?
err=$(<"$T/err")
if [ "$rc" -eq 2 ] && [ -z "$out" ] && [ "$err" = "$want_usage" ] && [ ! -e "$T/dur3.tsv" ]; then
  ok "--shard 1/2 with --durations-out: exit 2 with usage line on stderr, no file"
else
  bad "--shard with --durations-out: rc=$rc out=[$out] err=[$err] file=$([ -e "$T/dur3.tsv" ] && echo present || echo absent)"
fi

# --- untracked-dirs pollution check: run-probes.sh baselines the repo's
# untracked listing before the run and reports only root-level dirs that are
# new afterwards, failing the run when any appear. The fixture repo is git
# initialized (its own untracked files give a non-empty baseline) and the
# runner is invoked from the repo root, so the polluter's cwd-relative mkdir
# lands there. Case order matters: the polluter's dirs must still exist for
# the pre-existing case, so that runs before the opt-out case removes them.
# Untested branch: the commitless-empty-baseline skip (empty listing, no HEAD)
# has no fixture — a git fixture's own tests/ is untracked, so its baseline is
# never empty without a commit, and committing would stop it being commitless.
PL="$T/pollrepo"
mkdir -p "$PL/tests" "$PL/plugins/seyag/hooks"
git -C "$PL" init -q
cp "$REPO/tests/run-probes.sh" "$PL/tests/run-probes.sh"
printf '#!/bin/bash\nexit 0\n' >"$PL/tests/clean.probe.sh"
printf '#!/bin/bash\nmkdir -p .cache/mise .local/state/mise\nexit 0\n' >"$PL/tests/dirty.probe.sh"
POLL_RUNNER="$PL/tests/run-probes.sh"
want_pl=$'PASS  clean\nPASS  dirty\n---\n2 passed, 0 failed (of 2)'

# New untracked root dirs: the block prints after the summary and rc is 1.
out=$(cd "$PL" && env -u SYG_PROBE_TIMEOUT -u SYG_PROBE_POLLUTION_CHECK bash "$POLL_RUNNER" -j 1)
rc=$?
if [ "$rc" -eq 1 ] \
  && grep -qF 'UNTRACKED-DIRS: the probe run left new untracked dirs at the repo root:' <<<"$out" \
  && grep -qF '      .cache/' <<<"$out" \
  && grep -qF '      .local/' <<<"$out" \
  && grep -qF 'rerun with -j 1 to attribute the polluter' <<<"$out" \
  && grep -qF '(SYG_PROBE_POLLUTION_CHECK=0 skips this check)' <<<"$out" \
  && grep -q '^PASS  clean$' <<<"$out" && grep -q '^PASS  dirty$' <<<"$out" \
  && grep -q '^---$' <<<"$out" && grep -q '^2 passed, 0 failed (of 2)$' <<<"$out"; then
  ok "pollution check: new untracked root dirs reported after the summary, exit 1"
else
  bad "pollution check (rc=$rc): [$out]"
fi

# Dirs already present before the run are in the baseline: no block, rc 0.
out=$(cd "$PL" && env -u SYG_PROBE_TIMEOUT -u SYG_PROBE_POLLUTION_CHECK bash "$POLL_RUNNER" -j 1)
rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "$want_pl" ]; then
  ok "pollution check: pre-existing untracked root dirs do not fire (rc 0, no UNTRACKED-DIRS)"
else
  bad "pollution check pre-existing dirs (rc=$rc): [$out]"
fi

# SYG_PROBE_POLLUTION_CHECK=0 disables the check entirely: clean run, rc 0.
rm -rf "$PL/.cache" "$PL/.local"
out=$(cd "$PL" && env -u SYG_PROBE_TIMEOUT SYG_PROBE_POLLUTION_CHECK=0 bash "$POLL_RUNNER" -j 1)
rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "$want_pl" ]; then
  ok "pollution check opt-out: SYG_PROBE_POLLUTION_CHECK=0 exits 0 with no UNTRACKED-DIRS"
else
  bad "pollution check opt-out (rc=$rc): [$out]"
fi

mkdir -p "$RS/tests" "$RS/plugins/seyag/hooks"
cp "$REPO/tests/run-probes.sh" "$RS/tests/run-probes.sh"
chmod +x "$RS/tests/run-probes.sh"

cat >"$RS/tests/s.probe.sh" <<'EOF'
#!/bin/bash
dir="$(dirname "${BASH_SOURCE[0]}")/.."
sleep 300 &
echo "$!" >"$dir/leaked.pid"
sleep 30 &
echo "$!" >"$dir/fg.pid"
wait
EOF

bash "$RS/tests/run-probes.sh" -j 2 >"$T/sig.out" 2>&1 &
runner_pid=$!
leaked_pids+=("$runner_pid")

for ((i = 0; i < 100; i++)); do
  [ -s "$SIG_LEAK_PIDFILE" ] && [ -s "$SIG_FG_PIDFILE" ] && break
  sleep 0.05
done
[ -s "$SIG_LEAK_PIDFILE" ] && leaked_pids+=("$(<"$SIG_LEAK_PIDFILE")")
[ -s "$SIG_FG_PIDFILE" ] && leaked_pids+=("$(<"$SIG_FG_PIDFILE")")

kill -TERM "$runner_pid" 2>/dev/null || true

runner_exited=0
for ((i = 0; i < 100; i++)); do
  if ! kill -0 "$runner_pid" 2>/dev/null || grep -q '^State:[[:space:]]*Z' "/proc/$runner_pid/status" 2>/dev/null; then
    runner_exited=1
    break
  fi
  sleep 0.05
done
if [ "$runner_exited" -eq 1 ]; then
  wait "$runner_pid" 2>/dev/null
  sig_rc=$?
else
  kill -9 "$runner_pid" 2>/dev/null || true
  wait "$runner_pid" 2>/dev/null
  sig_rc=-1
fi

if [ "$runner_exited" -eq 1 ] && [ "$sig_rc" -eq 143 ]; then
  ok "SIGTERM to runner: exits within 5s with status 143"
else
  bad "SIGTERM to runner: runner_exited=$runner_exited rc=$sig_rc"
fi
if [ -s "$SIG_LEAK_PIDFILE" ] && gone "$(<"$SIG_LEAK_PIDFILE")"; then
  ok "SIGTERM to runner: leaked sleep 300 PID ($(<"$SIG_LEAK_PIDFILE")) is gone"
else
  bad "SIGTERM to runner: leaked sleep 300 PID (${SIG_LEAK_PIDFILE}: $(cat "$SIG_LEAK_PIDFILE" 2>/dev/null)) still alive or missing"
fi
if [ -s "$SIG_FG_PIDFILE" ] && gone "$(<"$SIG_FG_PIDFILE")"; then
  ok "SIGTERM to runner: probe sleep 30 PID ($(<"$SIG_FG_PIDFILE")) is gone"
else
  bad "SIGTERM to runner: probe sleep 30 PID (${SIG_FG_PIDFILE}: $(cat "$SIG_FG_PIDFILE" 2>/dev/null)) still alive or missing"
fi

exit "$fail"
