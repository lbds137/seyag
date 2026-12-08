#!/usr/bin/env bash
# Probe for tests/tr-locale.sh, the Turkish-locale helper the tr_TR probe rows source (TASK-374).
# The rows below stub `bash` on PATH: _syg_tr_folds runs `env ... bash`, so a stub that prints "i"
# stands in for a locale that silently fell back to C, without needing a broken install on the host.
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/tr-locale.sh
. "$REPO/tests/tr-locale.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/tr-locale-probe.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
FAILURES=0
pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; FAILURES=$((FAILURES + 1)); }
REAL_BASH=$(command -v bash)

# Row 1: on this host the helper finds a tr_TR that folds I to the dotless i.
if syg_tr_locale "$tmp/loc1"; then
  # shellcheck disable=SC2016 # expanded by the inner bash
  got=$(env "${SYG_TR_ENV[@]}" bash -c 'x=I; printf %s "${x,,}"')
  if [ "$got" = "ı" ]; then pass "host tr_TR folds I to a dotless i (${SYG_TR_ENV[*]})"
  else fail "helper accepted ${SYG_TR_ENV[*]} but it folds I to '$got'"; fi
elif syg_tr_required; then
  fail "no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires it"
else
  printf 'SKIP  no tr_TR locale on this host\n'
fi

# Row 2: a candidate that folds I to a plain i (a C fallback) is rejected, and SYG_TR_ENV is cleared.
# localedef is stubbed to fail too, so no fallback build can rescue it.
stub2="$tmp/stub2"; mkdir -p "$stub2"
printf '#!%s\nprintf i\n' "$REAL_BASH" > "$stub2/bash"
printf '#!%s\nprintf "C\\ntr_TR.utf8\\n"\n' "$REAL_BASH" > "$stub2/locale"
printf '#!%s\nexit 1\n' "$REAL_BASH" > "$stub2/localedef"
chmod +x "$stub2"/*
if PATH="$stub2:$PATH" syg_tr_locale "$tmp/loc2"; then
  fail "helper accepted a locale that folds I to a plain i (${SYG_TR_ENV[*]})"
elif [ "${#SYG_TR_ENV[@]}" -ne 0 ]; then
  fail "helper rejected the C-fallback locale but left SYG_TR_ENV set (${SYG_TR_ENV[*]})"
else
  pass "a listed tr_TR that folds I to a plain i is rejected"
fi

# Row 2b: a candidate whose fold run prints nothing (the inner bash failed) is rejected too: the check
# requires the dotless i rather than rejecting only a plain i (#647 review).
stub2b="$tmp/stub2b"; mkdir -p "$stub2b"
printf '#!%s\nexit 127\n' "$REAL_BASH" > "$stub2b/bash"
cp "$stub2/locale" "$stub2/localedef" "$stub2b/"
chmod +x "$stub2b"/*
if PATH="$stub2b:$PATH" syg_tr_locale "$tmp/loc2b"; then
  fail "helper accepted a locale whose fold run printed nothing (${SYG_TR_ENV[*]})"
else
  pass "a listed tr_TR whose fold run fails is rejected"
fi

# Row 3: a listed tr_TR that fails the fold check falls back to a localedef build (#647 review).
# The stub bash answers "i" unless LOCPATH is the helper's build dir, so only the built locale can
# pass. It matches the exact dir, because a host may export its own LOCPATH. The precondition is
# a trial build, so a host whose localedef can't build tr_TR (no UTF-8 charmap, say) skips the row
# instead of failing it.
if command -v localedef >/dev/null 2>&1 && [ -r /usr/share/i18n/locales/tr_TR ] \
  && mkdir -p "$tmp/trial" && localedef -i tr_TR -f UTF-8 "$tmp/trial/tr_TR.UTF-8" >/dev/null 2>&1; then
  stub3="$tmp/stub3"; mkdir -p "$stub3"
  printf '#!%s\nif [ "${LOCPATH:-}" = %q ]; then exec %q "$@"; fi\nprintf i\n' "$REAL_BASH" "$tmp/loc3" "$REAL_BASH" > "$stub3/bash"
  printf '#!%s\nprintf "tr_TR.utf8\\n"\n' "$REAL_BASH" > "$stub3/locale"
  chmod +x "$stub3"/*
  if PATH="$stub3:$PATH" syg_tr_locale "$tmp/loc3" && [ "${SYG_TR_ENV[*]}" = "LC_ALL=tr_TR.UTF-8 LOCPATH=$tmp/loc3" ]; then
    pass "a listed tr_TR that fails the fold check falls back to a localedef build"
  else
    fail "no localedef fallback after the listed tr_TR failed the fold check (env=${SYG_TR_ENV[*]})"
  fi
else
  # Not gate-required: this row tests the helper's fallback path, not a guard's behaviour.
  printf 'SKIP  no localedef able to build tr_TR on this host\n'
fi

if [ "$FAILURES" -eq 0 ]; then echo "tr-locale probe: all rows passed"; exit 0; fi
echo "tr-locale probe: $FAILURES failure(s)"; exit 1
