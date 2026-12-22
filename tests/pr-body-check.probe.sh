#!/bin/bash
# Hermetic probe for plugins/seyag/bin/pr-body-check: the by-name wrapper around
# the pr-body-ref-gate --check preflight. Isolated HOME/XDG_CONFIG_HOME (via
# `env -i`), temp body files, no network and no GitHub.
#
# Usage: bash tests/pr-body-check.probe.sh   (from anywhere)

set -uo pipefail
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BIN="$SCRIPT_DIR/../plugins/seyag/bin/pr-body-check"
GATE="$SCRIPT_DIR/../plugins/seyag/hooks/pr-body-ref-gate.sh"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

HOME_DIR="$WORK/home"
XDG_DIR="$WORK/xdg"
LINK_DIR="$WORK/links"
ELSEWHERE="$WORK/elsewhere"
mkdir -p "$HOME_DIR" "$XDG_DIR" "$LINK_DIR" "$ELSEWHERE"
ln -s "$BIN" "$LINK_DIR/pr-body-check"

fail=0

# run_check ARGS... : runs the wrapper hermetically; sets RC, OUT (stdout) and ERR (stderr).
run_check() {
  local out_file="$WORK/stdout" err_file="$WORK/stderr"
  env -i HOME="$HOME_DIR" XDG_CONFIG_HOME="$XDG_DIR" PATH="$PATH" \
    bash "$BIN" "$@" >"$out_file" 2>"$err_file"
  RC=$?
  OUT=$(cat "$out_file")
  ERR=$(cat "$err_file")
}

assert_rc() { # $1 = label, $2 = want rc
  if [ "$RC" != "$2" ]; then
    echo "FAIL [exit=$RC want=$2]: $1"
    [ -n "$OUT" ] && printf '     stdout: %s\n' "$OUT"
    [ -n "$ERR" ] && printf '     stderr: %s\n' "$ERR"
    fail=1
  else
    echo "ok: $1"
  fi
}

assert_has() { # $1 = label, $2 = stream (OUT|ERR), $3 = substring
  local text
  if [ "$2" = OUT ]; then text="$OUT"; else text="$ERR"; fi
  if [[ "$text" == *"$3"* ]]; then
    echo "ok: $1"
  else
    echo "FAIL (missing $3 on $2): $1"
    printf '     %s: %s\n' "$2" "$text"
    fail=1
  fi
}

assert_lacks() { # $1 = label, $2 = stream (OUT|ERR), $3 = substring
  local text
  if [ "$2" = OUT ]; then text="$OUT"; else text="$ERR"; fi
  if [[ "$text" != *"$3"* ]]; then
    echo "ok: $1"
  else
    echo "FAIL (unexpected $3 on $2): $1"
    printf '     %s: %s\n' "$2" "$text"
    fail=1
  fi
}

# ---- Usage: help, argument count, unknown option ----------------------------
run_check -h
assert_rc "-h exits 0" 0
assert_has "-h prints usage on stdout" OUT "usage: pr-body-check BODY_FILE"
assert_has "-h says the gate covers tracker refs and claim lines only" OUT "session-link and private-term scans"

run_check --help
assert_rc "--help exits 0" 0
assert_has "--help prints usage on stdout" OUT "usage: pr-body-check BODY_FILE"

run_check
assert_rc "no argument exits 2" 2
assert_has "no argument prints usage on stderr" ERR "usage: pr-body-check BODY_FILE"

run_check "$WORK/a.md" "$WORK/b.md"
assert_rc "two arguments exit 2" 2
assert_has "two arguments print usage on stderr" ERR "usage: pr-body-check BODY_FILE"

run_check --bogus
assert_rc "unknown option exits 2" 2
assert_has "unknown option prints usage on stderr" ERR "usage: pr-body-check BODY_FILE"

# ---- Gate pass-through ---------------------------------------------------------
run_check "$WORK/does-not-exist.md"
MISSING_RC=$RC
MISSING_ERR=$ERR
env -i HOME="$HOME_DIR" XDG_CONFIG_HOME="$XDG_DIR" PATH="$PATH" \
  bash "$GATE" --check "$WORK/does-not-exist.md" >/dev/null 2>"$WORK/gate-stderr"
GATE_RC=$?
GATE_ERR=$(cat "$WORK/gate-stderr")
if [ "$MISSING_RC" = "$GATE_RC" ] && [ "$MISSING_RC" != 0 ]; then
  echo "ok: missing body file exits with the gate's own non-zero status ($MISSING_RC)"
else
  echo "FAIL: missing body file exit $MISSING_RC, gate exit $GATE_RC"
  fail=1
fi
if [ -n "$MISSING_ERR" ] && [ "$MISSING_ERR" = "$GATE_ERR" ]; then
  echo "ok: missing body file passes the gate's own message through"
else
  echo "FAIL: missing body file message differs from the gate's own message"
  printf '     wrapper: %s\n     gate: %s\n' "$MISSING_ERR" "$GATE_ERR"
  fail=1
fi

# ---- Clean body passes ------------------------------------------------------------
printf '%s\n' "Adds a preflight command for PR bodies." >"$WORK/clean.md"
run_check "$WORK/clean.md"
assert_rc "clean body exits 0" 0
assert_has "clean body prints pr-body-check: ok on stdout" OUT "pr-body-check: ok"

# ---- One uncited claim line is refused and named --------------------------------
printf '%s\n' "Adds a preflight command for PR bodies." "This fixes all 4 call sites." >"$WORK/uncited.md"
run_check "$WORK/uncited.md"
assert_rc "uncited claim line exits 2" 2
assert_has "uncited claim line is named in the block" ERR "This fixes all 4 call sites."
assert_lacks "a block does not print the ok line" OUT "pr-body-check: ok"

# ---- The same claim with the cite in backticks passes ---------------------------
printf '%s\n' "Adds a preflight command for PR bodies." 'This fixes all 4 call sites (see `grep -rn fooBar src/`).' >"$WORK/cited.md"
run_check "$WORK/cited.md"
assert_rc "the same claim with a backticked cite exits 0" 0
assert_has "the cited body prints pr-body-check: ok" OUT "pr-body-check: ok"

# ---- Symlinked call from another directory works --------------------------------
(
  cd "$ELSEWHERE" || exit 1
  env -i HOME="$HOME_DIR" XDG_CONFIG_HOME="$XDG_DIR" PATH="$PATH" \
    "$LINK_DIR/pr-body-check" "$WORK/clean.md" >"$WORK/link-stdout" 2>"$WORK/link-stderr"
  echo $? >"$WORK/link-rc"
)
LINK_RC=$(cat "$WORK/link-rc")
LINK_OUT=$(cat "$WORK/link-stdout")
if [ "$LINK_RC" = 0 ] && [[ "$LINK_OUT" == *"pr-body-check: ok"* ]]; then
  echo "ok: symlinked call from another directory passes the clean body"
else
  echo "FAIL: symlinked call exit $LINK_RC, stdout: $LINK_OUT"
  cat "$WORK/link-stderr"
  fail=1
fi

exit $fail
