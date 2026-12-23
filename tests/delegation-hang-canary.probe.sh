#!/usr/bin/env bash
# Hermetic probe for the delegation skill's hang-canary wrapper recipe.
# Extracts the FIRST ```bash fence of spec-template.md's "### Hang canaries" section
# and pins:
#   - structure: the block uses job control (set -m), runner stdin redirection
#     ("$@" </dev/null &), process-group SIGKILL (kill -KILL -- -$p), timer
#     process-group teardown (kill -- -$w and wait $w), and timer stdio
#     redirection (</dev/null >/dev/null 2>&1), and never uses timeout -s KILL
#     or timeout -k;
#   - prose: the extracted section names this probe, warns against timeout -s
#     KILL and timeout -k, and documents the process-group detachment caveat;
#   - behavior: normal pass (rc 0, with case 1e verifying the timer sleep PID
#     is gone) and fail (rc 1) return immediately without waiting on the timer,
#     cases 3 and 4 pin both regression shapes from the rejected timeout -k
#     failure (TERM-ignoring parent vs TERM-exiting parent, each with a
#     TERM-ignoring busy-looping child) exiting 137 with zero surviving
#     children and no "No such process" stderr noise, and runner arguments
#     with spaces and globs are preserved intact.
# Usage: tests/delegation-hang-canary.probe.sh   (from anywhere)
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILL="$REPO/plugins/seyag/skills/delegation/spec-template.md"

# shellcheck source=tests/pid-gone.sh
. "$REPO/tests/pid-gone.sh"

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

TMP=$(mktemp -d)
cleanup() {
  local pf p
  for pf in "$TMP"/child-*.pid "$TMP"/timer-*.pid; do
    [ -f "$pf" ] || continue
    p=$(cat "$pf" 2>/dev/null || true)
    [[ $p =~ ^[1-9][0-9]*$ ]] && kill -9 "$p" 2>/dev/null || true
  done
  rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# --- extraction ----------------------------------------------------------------
if [ ! -f "$SKILL" ]; then
  bad "spec-template.md missing: $SKILL"
  exit 1
fi

section=$(awk '/^### Hang canaries$/{f=1; next} /^##(#)? /{f=0} f' "$SKILL")
[ -n "$section" ] \
  || { bad "extraction: no '### Hang canaries' section in spec-template.md"; exit 1; }

block=$(printf '%s\n' "$section" | awk '/^```bash$/{f=1; next} /^```$/{if (f) exit} f')
[ -n "$block" ] \
  || { bad "extraction: no bash fence in section '### Hang canaries'"; exit 1; }

# positive controls: extraction caught the hang-canary wrapper line
if grep -qF 'sleep 60' <<<"$block" \
   && grep -qF '<runner cmd...>' <<<"$block"; then
  ok "positive controls: extracted block holds the hang-canary wrapper (sleep 60 + <runner cmd...>)"
else
  bad "positive controls: extraction broke - block lacks 'sleep 60' or '<runner cmd...>'"
  exit 1
fi

# --- structure pins on the block ------------------------------------------------
grep -qF 'set -m' <<<"$block" \
  && ok "structure: block enables job control (set -m)" \
  || bad "structure: block lacks 'set -m'"

grep -qF '"$@" </dev/null &' <<<"$block" \
  && ok "structure: block redirects runner stdin from /dev/null (\"\$@\" </dev/null &)" \
  || bad "structure: block lacks '\"\$@\" </dev/null &'"

grep -qF 'kill -KILL -- -$p' <<<"$block" \
  && ok "structure: block signals runner process group (kill -KILL -- -\$p)" \
  || bad "structure: block lacks 'kill -KILL -- -\$p'"

grep -qF 'kill -- -$w' <<<"$block" \
  && ok "structure: block signals timer process group (kill -- -\$w)" \
  || bad "structure: block lacks 'kill -- -\$w'"

grep -qF '</dev/null >/dev/null 2>&1' <<<"$block" \
  && ok "structure: block redirects timer stdio (</dev/null >/dev/null 2>&1)" \
  || bad "structure: block lacks '</dev/null >/dev/null 2>&1'"

grep -qF 'wait $w' <<<"$block" \
  && ok "structure: block reaps timer subshell (wait \$w)" \
  || bad "structure: block lacks 'wait \$w'"

if grep -qF 'timeout -s KILL' <<<"$block"; then
  bad "structure: block must not contain 'timeout -s KILL'"
else
  ok "structure: block does not contain 'timeout -s KILL'"
fi

if grep -qF 'timeout -k' <<<"$block"; then
  bad "structure: block must not contain 'timeout -k'"
else
  ok "structure: block does not contain 'timeout -k'"
fi

# --- prose pins on the extracted section ---------------------------------------
grep -qF 'tests/delegation-hang-canary.probe.sh' <<<"$section" \
  && ok "prose: section names tests/delegation-hang-canary.probe.sh" \
  || bad "prose: section does not name tests/delegation-hang-canary.probe.sh"

grep -qF 'timeout -s KILL' <<<"$section" \
  && ok "prose: section warns against 'timeout -s KILL'" \
  || bad "prose: section does not warn against 'timeout -s KILL'"

grep -qF 'timeout -k' <<<"$section" \
  && ok "prose: section warns against 'timeout -k'" \
  || bad "prose: section does not warn against 'timeout -k'"

grep -qE 'setsid|own process group' <<<"$section" \
  && ok "prose: section documents process-group detachment caveat" \
  || bad "prose: section lacks process-group detachment caveat (setsid / own process group)"

# --- live behavioral helpers ----------------------------------------------------
RC=1
OUT=""
ERR=""
ELAPSED=0

build_run_script() {
  local budget=$1
  shift
  local quoted_cmd="" arg cmd_line placeholder='<runner cmd...>'
  for arg in "$@"; do
    quoted_cmd+=" $(printf '%q' "$arg")"
  done
  quoted_cmd=${quoted_cmd# }
  cmd_line=${block//sleep 60/sleep $budget}
  cmd_line="${cmd_line%%"$placeholder"*}${quoted_cmd}${cmd_line#*"$placeholder"}"
  printf '#!/usr/bin/env bash\n%s\n' "$cmd_line" > "$TMP/run.sh"
}

# Capture stdout through a pipe so an un-redirected surviving timer blocks
# command substitution until its sleep finishes (catching missing stdio redir).
run_wrapper_pipe() {
  local budget=$1
  shift
  build_run_script "$budget" "$@"
  SECONDS=0
  OUT=$(bash "$TMP/run.sh" 2>"$TMP/stderr")
  RC=$?
  ELAPSED=$SECONDS
  ERR=$(cat "$TMP/stderr")
}
# Bash 5.2 under `set -m` emits job-status lines (e.g. `[1]- Done ...`) on stderr.
non_job_err() { printf '%s\n' "$1" | grep -Ev '^$|^\[[0-9]+\][+-]?[[:space:]]+(Done|Exit [0-9]+|Terminated|Killed)[[:space:]]' || true; }

# Capture stdout to a file for hang cases so a broken mutant cannot block
# command substitution forever; child survival is checked directly via pid_gone.
run_wrapper_file() {
  local budget=$1
  shift
  build_run_script "$budget" "$@"
  SECONDS=0
  bash "$TMP/run.sh" >"$TMP/stdout" 2>"$TMP/stderr"
  RC=$?
  ELAPSED=$SECONDS
  OUT=$(cat "$TMP/stdout")
  ERR=$(cat "$TMP/stderr")
}

# --- case 1: normal pass + timer PGID cleanup (sleep 60) -----------------------
REAL_SLEEP=$(type -P sleep)
mkdir -p "$TMP/shim-sleep"
cat > "$TMP/shim-sleep/sleep" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$$" > "$TIMER_PIDFILE"
exec "$REAL_SLEEP" "$@"
EOF
chmod +x "$TMP/shim-sleep/sleep"

cat > "$TMP/pass-case1.sh" <<'EOF'
#!/usr/bin/env bash
i=0
while [ ! -s "$TIMER_PIDFILE" ] && [ "$i" -lt 40 ]; do
  "$REAL_SLEEP" 0.05
  i=$((i + 1))
done
printf 'ok\n'
exit 0
EOF
chmod +x "$TMP/pass-case1.sh"

pf_timer1="$TMP/timer-1.pid"
REAL_SLEEP="$REAL_SLEEP" TIMER_PIDFILE="$pf_timer1" PATH="$TMP/shim-sleep:$PATH" \
  run_wrapper_pipe 60 bash "$TMP/pass-case1.sh"
[ "$RC" -eq 0 ] \
  && ok "case 1a: pass exits 0" \
  || bad "case 1a: pass exited $RC (expected 0)"
[ "$OUT" = "ok" ] \
  && ok "case 1b: pass stdout is 'ok'" \
  || bad "case 1b: pass stdout was '$OUT' (expected 'ok')"
[ -z "$(non_job_err "$ERR")" ] \
  && ok "case 1c: pass stderr has no errors" \
  || bad "case 1c: pass stderr had unexpected output: $ERR"
[ "$ELAPSED" -lt 30 ] \
  && ok "case 1d: pass returned immediately (${ELAPSED}s < 30s)" \
  || bad "case 1d: pass waited on timer (${ELAPSED}s >= 30s)"
if [ -s "$pf_timer1" ]; then
  timer1=$(cat "$pf_timer1")
  if pid_gone "$timer1"; then
    ok "case 1e: timer sleep ($timer1) is gone"
  else
    bad "case 1e: timer sleep ($timer1) survived!"
    kill -9 "$timer1" 2>/dev/null || true
  fi
else
  bad "case 1e: timer did not write pidfile $pf_timer1"
fi

# --- case 2: normal fail (sleep 60) --------------------------------------------
run_wrapper_pipe 60 bash -c 'printf "bad\n"; exit 1'
[ "$RC" -eq 1 ] \
  && ok "case 2a: fail exits 1" \
  || bad "case 2a: fail exited $RC (expected 1)"
[ "$OUT" = "bad" ] \
  && ok "case 2b: fail stdout is 'bad'" \
  || bad "case 2b: fail stdout was '$OUT' (expected 'bad')"
[ -z "$(non_job_err "$ERR")" ] \
  && ok "case 2c: fail stderr has no errors" \
  || bad "case 2c: fail stderr had unexpected output: $ERR"
[ "$ELAPSED" -lt 30 ] \
  && ok "case 2d: fail returned immediately (${ELAPSED}s < 30s)" \
  || bad "case 2d: fail waited on timer (${ELAPSED}s >= 30s)"

# --- case 3: hang, TERM-ignoring parent + TERM-ignoring busy child (sleep 3) ---
cat > "$TMP/hang-case3.sh" <<'EOF'
#!/usr/bin/env bash
trap '' TERM
pidfile=$1
(
  trap '' TERM
  printf '%s\n' "$BASHPID" > "$pidfile"
  while :; do :; done
) &
wait
EOF
chmod +x "$TMP/hang-case3.sh"

pf3="$TMP/child-3.pid"
run_wrapper_file 3 bash "$TMP/hang-case3.sh" "$pf3"
[ "$RC" -eq 137 ] \
  && ok "case 3a: TERM-ignoring parent + busy child exits 137" \
  || bad "case 3a: case 3 exited $RC (expected 137)"
if [ -s "$pf3" ]; then
  child3=$(cat "$pf3")
  if pid_gone "$child3"; then
    ok "case 3b: TERM-ignoring busy child ($child3) is gone"
  else
    bad "case 3b: TERM-ignoring busy child ($child3) survived!"
    kill -9 "$child3" 2>/dev/null || true
  fi
else
  bad "case 3b: child did not write pidfile $pf3"
fi
if grep -qF 'No such process' <<<"$ERR"; then
  bad "case 3c: stderr contains 'No such process': $ERR"
else
  ok "case 3c: stderr has no 'No such process' noise"
fi

# --- case 4: hang, parent exits on TERM + TERM-ignoring busy child (sleep 3) ---
cat > "$TMP/hang-case4.sh" <<'EOF'
#!/usr/bin/env bash
pidfile=$1
(
  trap '' TERM
  printf '%s\n' "$BASHPID" > "$pidfile"
  while :; do :; done
) &
wait
EOF
chmod +x "$TMP/hang-case4.sh"

pf4="$TMP/child-4.pid"
run_wrapper_file 3 bash "$TMP/hang-case4.sh" "$pf4"
[ "$RC" -eq 137 ] \
  && ok "case 4a: TERM-exiting parent + busy child exits 137" \
  || bad "case 4a: case 4 exited $RC (expected 137)"
if [ -s "$pf4" ]; then
  child4=$(cat "$pf4")
  if pid_gone "$child4"; then
    ok "case 4b: TERM-ignoring busy child ($child4) is gone (group killed on hang)"
  else
    bad "case 4b: TERM-ignoring busy child ($child4) survived!"
    kill -9 "$child4" 2>/dev/null || true
  fi
else
  bad "case 4b: child did not write pidfile $pf4"
fi
if grep -qF 'No such process' <<<"$ERR"; then
  bad "case 4c: stderr contains 'No such process': $ERR"
else
  ok "case 4c: stderr has no 'No such process' noise"
fi

# --- case 5: argument preservation (sleep 60) ----------------------------------
cat > "$TMP/args-case5.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s|%s\n' "$#" "$1"
EOF
chmod +x "$TMP/args-case5.sh"

run_wrapper_pipe 60 bash "$TMP/args-case5.sh" "hello world *"
[ "$RC" -eq 0 ] \
  && ok "case 5a: arg-preservation exits 0" \
  || bad "case 5a: arg-preservation exited $RC (expected 0)"
[ "$OUT" = "1|hello world *" ] \
  && ok "case 5b: arg-preservation stdout is '1|hello world *'" \
  || bad "case 5b: arg-preservation stdout was '$OUT' (expected '1|hello world *')"
[ -z "$(non_job_err "$ERR")" ] \
  && ok "case 5c: arg-preservation stderr has no errors" \
  || bad "case 5c: arg-preservation stderr had unexpected output: $ERR"
[ "$ELAPSED" -lt 30 ] \
  && ok "case 5d: arg-preservation returned immediately (${ELAPSED}s < 30s)" \
  || bad "case 5d: arg-preservation waited on timer (${ELAPSED}s >= 30s)"

echo ""
if [ "$fail" -eq 0 ]; then
  echo "delegation-hang-canary.probe: ALL PASSED"
  exit 0
else
  echo "delegation-hang-canary.probe: FAILED"
  exit 1
fi
