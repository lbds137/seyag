#!/bin/bash
# Fixture check for compact-trigger.sh (PreCompact): writes the trigger word
# (auto | manual) to $SYG_STATE_DIR/compact-trigger-<session_id>, replaces it on a
# second call, writes nothing for any other input, never writes stdout, always
# exits 0. Hermetic: a temp state dir, a temp project dir, no network.
#
# Usage: hooks/compact-trigger.probe.sh   (from anywhere)

set -uo pipefail
unset CLAUDE_CODE_ENTRYPOINT SYG_DISABLE SYG_PROFILE SYG_ENABLE SYG_STATE_DIR SYG_ROLE_HEADLESS
# run.sh reads user config files; this probe sets its knobs in the environment only.
export SYG_CONFIG=0

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/compact-trigger.sh"
RUN="$SCRIPT_DIR/run.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/proj"

fail=0
ok() { echo "ok:   $1"; }
bad() {
  echo "FAIL: $1"
  [ -n "${2:-}" ] && printf '      got: %s\n' "$2"
  printf '      RC=%s\n' "${RC:-}"
  [ -s "$TMP/err" ] && sed 's/^/      /' "$TMP/err"
  fail=1
}

run() { # $1 = stdin payload → sets OUT (stdout) and RC; state dir $TMP/state
  OUT=$(printf '%s' "$1" | SYG_STATE_DIR="$TMP/state" bash "$HOOK" 2>"$TMP/err")
  RC=$?
}
word() { cat "$TMP/state/compact-trigger-$1" 2>/dev/null; }
state_empty() { [ ! -e "$TMP/state" ] || [ -z "$(ls -A "$TMP/state")" ]; }

# 1. auto is written
run '{"session_id":"probe-auto","trigger":"auto"}'
[ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$(word probe-auto)" = auto ] \
  && ok "auto: the word auto is written, exit 0, no stdout" || bad "auto: expected the file to hold auto" "$OUT"

# 2. manual is written
run '{"session_id":"probe-manual","trigger":"manual"}'
[ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$(word probe-manual)" = manual ] \
  && ok "manual: the word manual is written, exit 0, no stdout" || bad "manual: expected the file to hold manual" "$OUT"

# 3. a second call replaces the first
run '{"session_id":"probe-auto","trigger":"manual"}'
[ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$(word probe-auto)" = manual ] \
  && ok "second call: the earlier word is replaced" || bad "second call: expected manual to replace auto" "$OUT"
[ -z "$(find "$TMP/state" -name '*.tmp.*')" ] \
  && ok "second call: no temp file left behind" || bad "second call: a temp file is left in the state dir" "$(ls -A "$TMP/state")"

# Rows 4-9 write nothing: a fresh state dir each, nothing in it afterwards.
for c in \
  'unknown trigger|{"session_id":"probe-bogus","trigger":"bogus"}' \
  'missing trigger|{"session_id":"probe-missing"}' \
  'session_id with a slash|{"session_id":"a/b","trigger":"auto"}' \
  'session_id with dot-dot|{"session_id":"../x","trigger":"auto"}' \
  'junk JSON|not json at all' \
  'empty stdin|'; do
  label=${c%%|*}
  payload=${c#*|}
  rm -rf "$TMP/state"
  run "$payload"
  if [ "$RC" = 0 ] && [ -z "$OUT" ] && state_empty; then
    ok "$label: nothing written, exit 0, no stdout"
  else
    bad "$label: expected nothing written" "$OUT"
  fi
done

# 10. a symlinked state dir is not written through
mkdir -p "$TMP/elsewhere"
ln -s "$TMP/elsewhere" "$TMP/linkstate"
OUT=$(printf '%s' '{"session_id":"probe-link","trigger":"auto"}' | SYG_STATE_DIR="$TMP/linkstate" bash "$HOOK" 2>"$TMP/err")
RC=$?
if [ "$RC" = 0 ] && [ -z "$OUT" ] && [ -z "$(ls -A "$TMP/elsewhere")" ]; then
  ok "symlinked state dir: nothing written through the link, exit 0"
else
  bad "symlinked state dir: expected nothing written through the link" "$OUT"
fi

# 11. through run.sh: written by default, not written with SYG_DISABLE=compact-notice
rm -rf "$TMP/state"
OUT=$(printf '%s' '{"session_id":"probe-run","trigger":"manual"}' \
  | CLAUDE_PROJECT_DIR="$TMP/proj" SYG_STATE_DIR="$TMP/state" bash "$RUN" compact-trigger 2>"$TMP/err")
RC=$?
if [ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$(word probe-run)" = manual ]; then
  ok "run.sh compact-trigger: the word is written"
else
  bad "run.sh compact-trigger: expected the file to hold manual" "$OUT"
fi
rm -rf "$TMP/state"
OUT=$(printf '%s' '{"session_id":"probe-run","trigger":"manual"}' \
  | CLAUDE_PROJECT_DIR="$TMP/proj" SYG_STATE_DIR="$TMP/state" SYG_DISABLE=compact-notice bash "$RUN" compact-trigger 2>"$TMP/err")
RC=$?
if [ "$RC" = 0 ] && [ -z "$OUT" ] && state_empty; then
  ok "run.sh compact-trigger with SYG_DISABLE=compact-notice: nothing written"
else
  bad "run.sh compact-trigger with SYG_DISABLE=compact-notice: expected nothing written" "$OUT"
fi

exit $fail
