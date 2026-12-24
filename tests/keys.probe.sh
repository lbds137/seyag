#!/bin/bash
# Fixture check for bin/keys against a mock systemd-creds: no TPM, no real store.
# Usage: tests/keys.probe.sh   (from anywhere)

set -uo pipefail
K="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/plugins/seyag/bin/keys"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

# The mock "encrypts" to a header line plus the plaintext. It logs each call's argv
# with every element bracketed, then whether its stdin was /dev/null.
# MOCK_MODE: fail (rc 1, a TPM error), sleep (outlives the timeout), slow (0.5 s per
# call, then works), corrupt (the encrypted file decrypts to something else),
# generic (every call fails with systemd-creds' generic io.systemd.System error),
# generic1 (that error once, for verb MOCK_FAIL_VERB or any verb, then works),
# generic2 (the generic error once, then "Operation Timed out" on every later call),
# slowgeneric (the generic error after 1.6 s), generic-then-fail (the generic error once, then
# "TPM2 not available" on every later call).
MOCK="$T/mock-creds"
cat > "$MOCK" <<'EOF'
#!/bin/bash
{ printf '[%s]' "$@"; [ "$(readlink /proc/self/fd/0)" = /dev/null ] && echo ' stdin=null' || echo ' stdin=pipe'; } >> "$MOCK_LOG"
case "${MOCK_MODE:-}" in
  fail) echo "TPM2 not available" >&2; exit 1 ;;
  sleep) exec sleep 5 ;;
  slow) sleep 0.5 ;;
  generic) echo "Failed to $1: io.systemd.System" >&2; exit 1 ;;
  generic1)
    if [ "$1" = "${MOCK_FAIL_VERB:-$1}" ] && [ ! -e "$MOCK_LOG.generic1" ]; then
      : > "$MOCK_LOG.generic1"; echo "Failed to $1: io.systemd.System" >&2; exit 1
    fi ;;
  generic2)
    if [ ! -e "$MOCK_LOG.generic2" ]; then
      : > "$MOCK_LOG.generic2"; echo "Failed to $1: io.systemd.System" >&2
    else echo "Operation Timed out" >&2; fi
    exit 1 ;;
  generic-then-fail)
    if [ ! -e "$MOCK_LOG.gtf" ]; then
      : > "$MOCK_LOG.gtf"; echo "Failed to $1: io.systemd.System" >&2
    else echo "TPM2 not available" >&2; fi
    exit 1 ;;
  slowgeneric) sleep 1.6; echo "Failed to $1: io.systemd.System" >&2; exit 1 ;;
esac
name=; for a in "$@"; do case "$a" in --name=*) name=${a#--name=} ;; esac; done
case "$1" in
  encrypt)
    dest=${*: -1}
    { echo "mock-cred:$name"; cat; if [ "${MOCK_MODE:-}" = corrupt ]; then echo extra; fi; } > "$dest" ;;
  decrypt)
    src=${*: -2:1}
    [ "$(head -n 1 "$src")" = "mock-cred:$name" ] || { echo "wrong credential name" >&2; exit 1; }
    tail -n +2 "$src" ;;
  *) echo "mock: unknown verb $1" >&2; exit 2 ;;
esac
EOF
chmod +x "$MOCK"

LOG="$T/creds.log"; : > "$LOG"
S="$T/store/keys.cred"
run() { env -i HOME="$T/home" PATH=/usr/bin:/bin XDG_RUNTIME_DIR="$T/run" \
  SYG_KEYS_STORE="$S" SYG_KEYS_CREDS_CMD="$MOCK" MOCK_LOG="$LOG" "$@"; }

# --- usage ---
h=$(run "$K" --help); rc=$?
[ $rc = 0 ] && grep -qF 'keys set NAME          prompts; input is hidden' <<<"$h" \
  && grep -qF 'SYG_KEYS_LEGACY_FILE' <<<"$h" && grep -qF 'SYG_KEYS_RETRY_S' <<<"$h" && ok "--help prints the usage block" || bad "--help (rc $rc)"
run "$K" >/dev/null 2>&1; rc=$?
[ $rc = 2 ] && ok "no verb -> exit 2" || bad "no verb rc $rc"
e=$(run "$K" get lower_name 2>&1 >/dev/null); rc=$?
[ $rc = 2 ] && grep -qF 'NAME must match ^[A-Z][A-Z0-9_]*$' <<<"$e" && grep -qF 'got 10 characters' <<<"$e" && ! grep -qF lower_name <<<"$e" \
  && ok "a lowercase NAME is a usage error that reports its length, not the NAME" || bad "bad name rc $rc: $e"
o=$(run SYG_KEYS_STORE="$T/none/keys.cred" "$K" names 2>"$T/err"); rc=$?
[ $rc = 0 ] && [ -z "$o" ] && [ "$(cat "$T/err")" = "keys: no store at $T/none/keys.cred yet" ] \
  && ok "names with no store -> exit 0, the no-store message on stderr" || bad "names no store rc $rc out '$o': $(cat "$T/err")"

# --- set ---
o=$(printf '  fixture-key-value-1\r\n' | run "$K" set ALPHA_KEY); rc=$?
[ $rc = 0 ] && [ "$o" = "Stored ALPHA_KEY (19 characters) in $S; it now holds: ALPHA_KEY" ] \
  && ok "set from a pipe strips CR/LF and surrounding spaces" || bad "set rc $rc: $o"
[ "$(tail -n +2 "$S")" = "ALPHA_KEY=fixture-key-value-1" ] && ok "the store holds NAME=value" || bad "store content"
[ "$(stat -c %a "$S")" = 600 ] && [ "$(stat -c %a "$T/store")" = 700 ] && ok "store 0600 in a 0700 dir" \
  || bad "modes $(stat -c %a "$S") $(stat -c %a "$T/store")"
enc=$(grep '^\[encrypt\]' "$LOG")
grep -qF '[--tpm2-pcrs=]' <<<"$enc" && ok "encrypt passes --tpm2-pcrs= with an empty value (not PCR-bound)" || bad "pcrs: $enc"
grep -qF '[--with-key=host+tpm2]' <<<"$enc" && grep -qF '[--name=keys]' <<<"$enc" && grep -qF '[--user]' <<<"$enc" \
  && ok "encrypt passes --with-key=host+tpm2 --name=keys --user" || bad "encrypt argv: $enc"
grep -q '^\[decrypt\]\[--user\]\[--name=keys\]\[.*\]\[-\] stdin=null$' "$LOG" \
  && ok "the verify decrypt runs with stdin on /dev/null" || bad "decrypt argv/stdin: $(grep decrypt "$LOG")"

printf 'fixture-key-value-2' | run "$K" set BETA_KEY >/dev/null || bad "set BETA_KEY"
f=$(LC_ALL=C ls -A "$T/store" | tr '\n' ' ')
[ "$f" = ".keys.cred.lock keys.cred " ] && [ "$(stat -c %a "$T/store/.keys.cred.lock")" = 600 ] \
  && ok "two names, one .cred file beside its 0600 lock, no temp left behind" || bad "store dir holds: $f"
printf 'fixture-key-value-3\n' | run "$K" set ALPHA_KEY >/dev/null || bad "replace ALPHA_KEY"
[ "$(run "$K" names)" = "$(printf 'BETA_KEY\nALPHA_KEY')" ] && ok "replacing a NAME keeps its siblings" || bad "names: $(run "$K" names)"
[ "$(run "$K" get ALPHA_KEY; echo .)" = "$(printf 'fixture-key-value-3\n.')" ] && [ "$(run "$K" get BETA_KEY)" = fixture-key-value-2 ] \
  && ok "get prints exactly the replaced value plus one newline, and the sibling's" || bad "get after replace"
printf 'fixture=with=equals' | run "$K" set GAMMA_KEY >/dev/null
[ "$(run "$K" get GAMMA_KEY)" = fixture=with=equals ] && ok "a value containing = round-trips (first-= split)" || bad "equals value"

sum=$(md5sum "$S")
e=$(run "$K" set DELTA_KEY </dev/null 2>&1); rc=$?
[ $rc = 1 ] && grep -qF 'no value given for DELTA_KEY; nothing stored' <<<"$e" && [ "$(md5sum "$S")" = "$sum" ] \
  && ok "an empty value is an error and stores nothing" || bad "empty value rc $rc: $e"
e=$(printf 'fix\xffture' | run "$K" set DELTA_KEY 2>&1); rc=$?
[ $rc = 1 ] && [ "$e" = "keys: the value for DELTA_KEY is not UTF-8 text; nothing stored" ] && [ "$(md5sum "$S")" = "$sum" ] \
  && ok "a non-UTF-8 value -> exit 1, one clean line, store unchanged" || bad "non-utf8 rc $rc: $e"
# "(stdin is closed)" vs plain: depends on the interpreter's closed-fd-0 behavior.
# The sentinel runs under run()'s own env -i PATH=/usr/bin:/bin so it resolves the
# SAME python3 keys' shebang resolves — the caller's PATH may hold a different
# interpreter whose sys.stdin classifies a closed fd 0 differently.
STDIN_NONE=$(env -i HOME="$T/home" PATH=/usr/bin:/bin XDG_RUNTIME_DIR="$T/run" \
  SYG_KEYS_STORE="$S" SYG_KEYS_CREDS_CMD="$MOCK" MOCK_LOG="$LOG" \
  python3 -c 'import sys; print(sys.stdin is None)' <&- 2>/dev/null)
if [ "$STDIN_NONE" = "True" ]; then
  expected_closed_err="keys: no value given for DELTA_KEY (stdin is closed); nothing stored"
else
  expected_closed_err="keys: no value given for DELTA_KEY; nothing stored"
fi
e=$(run "$K" set DELTA_KEY <&- 2>&1); rc=$?
[ $rc = 1 ] && [ "$e" = "$expected_closed_err" ] && [ "$(md5sum "$S")" = "$sum" ] \
  && ok "a closed stdin -> exit 1, one clean line, store unchanged" || bad "closed stdin rc $rc: $e"
printf 'fixture\tkey with  spaces \n' | run "$K" set THETA_KEY >/dev/null || bad "set THETA_KEY"
[ "$(run "$K" get THETA_KEY; echo .)" = "$(printf 'fixturekey with  spaces\n.')" ] \
  && ok "tabs are removed and interior spaces kept" || bad "tab/space value: $(run "$K" get THETA_KEY | od -c)"
run "$K" delete THETA_KEY >/dev/null || bad "delete THETA_KEY"

# --- get: env > store > legacy ---
L="$T/legacy.env"
printf '# a comment line\nALPHA_KEY=fixture-legacy-alpha\nDELTA_KEY=fixture-legacy-delta\n' > "$L"
[ "$(run ALPHA_KEY=fixture-env-alpha SYG_KEYS_LEGACY_FILE="$L" "$K" get ALPHA_KEY)" = fixture-env-alpha ] \
  && ok "the env var beats the store and the legacy file" || bad "env first"
[ "$(run SYG_KEYS_LEGACY_FILE="$L" "$K" get ALPHA_KEY)" = fixture-key-value-3 ] && ok "the store beats the legacy file" || bad "store second"
[ "$(run ALPHA_KEY= SYG_KEYS_LEGACY_FILE="$L" "$K" get ALPHA_KEY)" = fixture-key-value-3 ] && ok "an empty env var counts as unset" || bad "empty env"
[ "$(run SYG_KEYS_LEGACY_FILE="$L" "$K" get DELTA_KEY)" = fixture-legacy-delta ] && ok "a NAME not stored falls to the legacy file" || bad "legacy third"
log_lines=$(wc -l < "$LOG")
[ "$(run SYG_KEYS_STORE="$T/none/keys.cred" SYG_KEYS_CREDS_CMD="$T/no-such-creds" SYG_KEYS_LEGACY_FILE="$L" "$K" get ALPHA_KEY)" = fixture-legacy-alpha ] \
  && [ "$(wc -l < "$LOG")" = "$log_lines" ] && ok "with no store, the legacy file is read without systemd-creds" || bad "legacy without creds"
[ "$(md5sum < "$L")" = "$(printf '# a comment line\nALPHA_KEY=fixture-legacy-alpha\nDELTA_KEY=fixture-legacy-delta\n' | md5sum)" ] \
  && ok "the legacy file is left untouched" || bad "legacy file changed"

o=$(run SYG_KEYS_LEGACY_FILE="$L" "$K" get EPSILON_KEY 2>"$T/err"); rc=$?
[ $rc = 1 ] && [ -z "$o" ] && [ "$(cat "$T/err")" = "keys: EPSILON_KEY is not set (no env var, no stored key, no legacy file)" ] \
  && ok "a NAME found nowhere -> exit 1, the not-set message, empty stdout" || bad "missing rc $rc out '$o': $(cat "$T/err")"

# --- delete ---
o=$(run "$K" delete GAMMA_KEY); rc=$?
[ $rc = 0 ] && [ "$o" = "Deleted GAMMA_KEY from $S" ] && [ "$(run "$K" names)" = "$(printf 'BETA_KEY\nALPHA_KEY')" ] \
  && ok "delete removes one NAME and keeps the rest" || bad "delete rc $rc: $o"
e=$(run "$K" delete GAMMA_KEY 2>&1); rc=$?
[ $rc = 1 ] && grep -qF "GAMMA_KEY is not stored in $S; nothing deleted" <<<"$e" && ok "deleting a missing NAME -> exit 1" || bad "delete missing rc $rc: $e"
run "$K" delete ALPHA_KEY >/dev/null
[ "$(run SYG_KEYS_LEGACY_FILE="$L" "$K" get ALPHA_KEY)" = fixture-legacy-alpha ] && ok "a NAME deleted from the store falls to the legacy file" || bad "legacy after delete"

# --- malformed store lines are skipped and never printed ---
printf 'mock-cred:keys\nfixture-malformed-no-equals\nlower=fixture-lower\n\nBETA_KEY=fixture-key-value-2\n' > "$S"
o=$(run "$K" names 2>&1)
[ "$o" = BETA_KEY ] && ok "names skips blank and malformed lines without printing them" || bad "malformed names: $o"
o=$(run "$K" get lower 2>&1); [ $? = 2 ] && ! grep -q fixture-lower <<<"$o" && ok "get refuses a malformed NAME and never prints its stored value" || bad "lower get: $o"

# --- failures are loud ---
sum=$(md5sum "$S")
o=$(run MOCK_MODE=fail "$K" get BETA_KEY 2>"$T/err"); rc=$?
[ $rc = 1 ] && [ -z "$o" ] && grep -qF 'systemd-creds decrypt of '"$S"' failed (exit 1): TPM2 not available' "$T/err" \
  && ok "TPM unavailable: get exits 1 with the creds error and empty stdout" || bad "tpm fail rc $rc out '$o': $(cat "$T/err")"
DECRYPT_HINT='Likely causes: SYG_KEYS_NAME differs from the name used when it was encrypted, the TPM is unavailable or was reset, or the file was written by another user or machine.'
o=$(run MOCK_MODE=fail SYG_KEYS_LEGACY_FILE="$L" "$K" get ALPHA_KEY 2>"$T/err"); rc=$?
[ $rc = 1 ] && [ -z "$o" ] && grep -qF 'systemd-creds decrypt of '"$S"' failed (exit 1): TPM2 not available' "$T/err" \
  && ok "a failed decrypt never falls through to the legacy file (exit 1, empty stdout)" || bad "legacy fallthrough rc $rc out '$o': $(cat "$T/err")"
e=$(run SYG_KEYS_NAME=other-cred "$K" get BETA_KEY 2>&1); rc=$?
[ $rc = 1 ] && grep -qF "failed (exit 1): wrong credential name. $DECRYPT_HINT" <<<"$e" && ! grep -qF SYG_KEYS_WITH_KEY <<<"$e" \
  && ok "a decrypt failure names its likely causes, without the encrypt hint" || bad "decrypt hint rc $rc: $e"
e=$(printf 'fixture-key-value-4' | run MOCK_MODE=fail SYG_KEYS_STORE="$T/encfail/keys.cred" "$K" set BETA_KEY 2>&1); rc=$?
[ $rc = 1 ] && grep -qF "failed (exit 1): TPM2 not available. Without a TPM, set SYG_KEYS_WITH_KEY=host and re-store the keys." <<<"$e" \
  && ! grep -qF 'Likely causes' <<<"$e" && [ ! -e "$T/encfail/keys.cred" ] \
  && ok "an encrypt failure gives the SYG_KEYS_WITH_KEY hint and stores nothing" || bad "encrypt hint rc $rc: $e"
printf 'fixture-key-value-4' | run MOCK_MODE=fail "$K" set BETA_KEY >/dev/null 2>&1; rc=$?
[ $rc = 1 ] && [ "$(md5sum "$S")" = "$sum" ] && ok "TPM unavailable: set exits 1 and stores nothing" || bad "tpm fail set rc $rc"
e=$(printf 'fixture-key-value-4' | run MOCK_MODE=corrupt "$K" set BETA_KEY 2>&1); rc=$?
[ $rc = 1 ] && grep -qF 'the new keys.cred did not decrypt back to the same content; nothing stored' <<<"$e" \
  && [ "$(md5sum "$S")" = "$sum" ] && [ "$(LC_ALL=C ls -A "$T/store" | tr '\n' ' ')" = ".keys.cred.lock keys.cred " ] \
  && ok "a store that doesn't verify is not swapped in, and its temp file is removed" || bad "corrupt rc $rc: $e"
e=$(run SYG_KEYS_CREDS_CMD="$T/no-such-creds" "$K" get BETA_KEY 2>&1); rc=$?
[ $rc = 1 ] && grep -qF 'not found: keys needs systemd-creds' <<<"$e" && ok "a missing systemd-creds is named" || bad "no creds rc $rc: $e"

# --- a fast generic systemd-creds failure is retried once ---
MK="$T/run/seyag-keys/tpm-stalled"
rm -f "$LOG.generic1"
log_lines=$(wc -l < "$LOG")
o=$(run SYG_KEYS_RETRY_S=0 MOCK_MODE=generic1 "$K" get BETA_KEY 2>"$T/err"); rc=$?
[ $rc = 0 ] && [ "$o" = fixture-key-value-2 ] && [ "$(( $(wc -l < "$LOG") - log_lines ))" = 2 ] \
  && ok "a fast generic failure is retried once and the retry's value is returned" \
  || bad "generic retry rc $rc out '$o' new log lines $(( $(wc -l < "$LOG") - log_lines )): $(cat "$T/err")"
log_lines=$(wc -l < "$LOG")
o=$(run SYG_KEYS_RETRY_S=0 MOCK_MODE=generic "$K" get BETA_KEY 2>"$T/err"); rc=$?
[ $rc = 1 ] && [ -z "$o" ] && [ "$(( $(wc -l < "$LOG") - log_lines ))" = 2 ] && [ ! -e "$MK" ] \
  && grep -qF 'failed twice (exit 1): Failed to decrypt: io.systemd.System' "$T/err" \
  && grep -qF 'TPM busy/timed out' "$T/err" && grep -qF 'journalctl -k' "$T/err" && ! grep -qF 'first attempt:' "$T/err" \
  && grep -qF "With no such kernel line: $DECRYPT_HINT" "$T/err" \
  && ok "a second generic failure names the TPM timeout and leaves no stall marker" \
  || bad "generic twice rc $rc out '$o' new log lines $(( $(wc -l < "$LOG") - log_lines )): $(cat "$T/err")"
rm -f "$LOG.generic2"
log_lines=$(wc -l < "$LOG")
o=$(run SYG_KEYS_RETRY_S=0 MOCK_MODE=generic2 "$K" get BETA_KEY 2>"$T/err"); rc=$?
[ $rc = 1 ] && [ -z "$o" ] && [ "$(( $(wc -l < "$LOG") - log_lines ))" = 2 ] \
  && grep -qF "failed twice (exit 1): Operation Timed out (first attempt: Failed to decrypt: io.systemd.System). TPM busy/timed out" "$T/err" \
  && ok "failed twice names the first attempt's different message" \
  || bad "generic2 rc $rc out '$o' new log lines $(( $(wc -l < "$LOG") - log_lines )): $(cat "$T/err")"
rm -f "$LOG.gtf"
log_lines=$(wc -l < "$LOG")
o=$(run SYG_KEYS_RETRY_S=0 MOCK_MODE=generic-then-fail "$K" get BETA_KEY 2>"$T/err"); rc=$?
[ $rc = 1 ] && [ -z "$o" ] && [ "$(( $(wc -l < "$LOG") - log_lines ))" = 2 ] \
  && grep -qF "failed (exit 1): TPM2 not available (first attempt: Failed to decrypt: io.systemd.System). $DECRYPT_HINT" "$T/err" \
  && ok "a transient first attempt then a specific second failure names both messages" \
  || bad "transient then specific rc $rc out '$o' new log lines $(( $(wc -l < "$LOG") - log_lines )): $(cat "$T/err")"
rm -f "$LOG.generic2"
log_lines=$(wc -l < "$LOG")
o=$(run SYG_KEYS_RETRY_S=0 MOCK_MODE=fail "$K" get BETA_KEY 2>"$T/err"); rc=$?
[ $rc = 1 ] && [ -z "$o" ] && [ "$(( $(wc -l < "$LOG") - log_lines ))" = 1 ] \
  && grep -qF "failed (exit 1): TPM2 not available. $DECRYPT_HINT" "$T/err" && ! grep -qF 'failed twice' "$T/err" && ! grep -qF 'journalctl -k' "$T/err" \
  && ok "a specific failure (TPM2 not available) is not retried" \
  || bad "specific not retried rc $rc out '$o' new log lines $(( $(wc -l < "$LOG") - log_lines )): $(cat "$T/err")"
rm -f "$LOG.generic1"
names_before=$(run "$K" names)
enc_before=$(grep -c '^\[encrypt\]' "$LOG")
printf 'fixture-key-value-2' | run MOCK_MODE=generic1 MOCK_FAIL_VERB=encrypt SYG_KEYS_RETRY_S=0 "$K" set BETA_KEY >/dev/null 2>"$T/err"; rc=$?
[ $rc = 0 ] && [ "$(run "$K" get BETA_KEY)" = fixture-key-value-2 ] && [ "$(run "$K" names)" = "$names_before" ] \
  && [ "$(( $(grep -c '^\[encrypt\]' "$LOG") - enc_before ))" = 2 ] \
  && ok "a fast generic encrypt failure is retried and set lands the key" \
  || bad "encrypt retry rc $rc: $(cat "$T/err")"
log_lines=$(wc -l < "$LOG")
o=$(run MOCK_MODE=slowgeneric SYG_KEYS_TIMEOUT_S=3 SYG_KEYS_RETRY_S=0 "$K" get BETA_KEY 2>"$T/err"); rc=$?
[ $rc = 1 ] && [ -z "$o" ] && [ "$(( $(wc -l < "$LOG") - log_lines ))" = 1 ] \
  && grep -qF "failed (exit 1): Failed to decrypt: io.systemd.System. The kernel log (journalctl -k) shows 'tpm tpm0: Operation Timed out' when the TPM was busy. $DECRYPT_HINT" "$T/err" && ! grep -qF 'failed twice' "$T/err" \
  && ok "a slow generic failure (1.6 s of a 3 s timeout) is not retried" \
  || bad "slow not retried rc $rc out '$o' new log lines $(( $(wc -l < "$LOG") - log_lines )): $(cat "$T/err")"
rm -f "$LOG.generic1"
t0=$(date +%s%N)
o=$(run SYG_KEYS_RETRY_S=0.6 MOCK_MODE=generic1 "$K" get BETA_KEY 2>"$T/err"); rc=$?
t1=$(date +%s%N)
[ $rc = 0 ] && [ "$o" = fixture-key-value-2 ] && [ "$(( (t1 - t0) / 1000000 ))" -ge 600 ] \
  && ok "the retry waits SYG_KEYS_RETRY_S before the second attempt" \
  || bad "backoff rc $rc out '$o' elapsed $(( (t1 - t0) / 1000000 )) ms: $(cat "$T/err")"
rm -f "$LOG.generic1"
# The retry cap is read from the recorded time.sleep argument, not from a stopwatch: this row loads keys
# as a module in a Python child, started through run() like the CLI rows, so it gets the same clean
# environment. A contended TpmLock poll also records its time.sleep(0.1) calls in the same list;
# the assertion and the printed line count only the sleeps other than that 0.1 s poll.
py_out=$(run MOCK_MODE=generic1 SYG_KEYS_TIMEOUT_S=40 SYG_KEYS_RETRY_S=60 python3 -I -B - "$K" "$S" <<'PYEOF' 2>&1
import importlib.machinery
import importlib.util
import sys
import time

keys_path, store_path = sys.argv[1], sys.argv[2]
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("keys_mod", keys_path)
spec = importlib.util.spec_from_loader(loader.name, loader)
keys_mod = importlib.util.module_from_spec(spec)
loader.exec_module(keys_mod)

sleeps = []


class Clock:
    """The time module as keys sees it: sleep is recorded, not taken. Only keys gets it, because
    subprocess polls a slow child with the real time.sleep."""
    sleep = staticmethod(sleeps.append)

    def __getattr__(self, name):
        return getattr(time, name)


keys_mod.time = Clock()
with keys_mod.TpmLock() as tpm:
    out = tpm.decrypt(store_path)
retry = [s for s in sleeps if s != 0.1]
assert retry == [20.0], sleeps
assert out, out
print("slept", retry)
PYEOF
); rc=$?
[ $rc = 0 ] && [ "$py_out" = "slept [20.0]" ] \
  && ok "the retry wait is capped at half of SYG_KEYS_TIMEOUT_S" \
  || bad "retry cap rc $rc: $py_out"
e=$(run SYG_KEYS_RETRY_S=nan "$K" get BETA_KEY 2>&1); rc=$?
[ $rc = 2 ] && [ "$e" = "keys: SYG_KEYS_RETRY_S='nan' is not a finite, non-negative number of seconds (keys --help for usage)" ] \
  && ok "a non-finite retry wait is a usage error" || bad "nan retry rc $rc: $e"

# --- the stall marker and the lock ---
M="$T/run/seyag-keys/tpm-stalled"
e=$(run MOCK_MODE=sleep SYG_KEYS_TIMEOUT_S=1 "$K" get BETA_KEY 2>&1); rc=$?
[ $rc = 1 ] && grep -qF 'timed out after 1 s' <<<"$e" && [ -e "$M" ] && ok "a timeout fails loudly and leaves the stall marker" || bad "timeout rc $rc: $e"
log_lines=$(wc -l < "$LOG")
e=$(run "$K" get BETA_KEY 2>&1); rc=$?
[ $rc = 1 ] && grep -qF 'the TPM is busy or stuck' <<<"$e" && [ "$(wc -l < "$LOG")" = "$log_lines" ] \
  && ok "while the marker stands, calls fail fast without touching the TPM" || bad "stalled rc $rc: $e"
o=$(run SYG_KEYS_STALL_S=30 SYG_KEYS_LEGACY_FILE="$L" "$K" get ALPHA_KEY 2>"$T/err"); rc=$?
[ $rc = 1 ] && [ -z "$o" ] && grep -qF 'the TPM is busy or stuck' "$T/err" \
  && ok "while the marker stands, get never falls through to the legacy file" || bad "stalled legacy rc $rc out '$o': $(cat "$T/err")"
[ "$(run SYG_KEYS_STALL_S=0 "$K" get BETA_KEY)" = fixture-key-value-2 ] && [ ! -e "$M" ] \
  && ok "after the stall window, a good decrypt clears the marker" || bad "stall expiry"
( flock "$T/run/seyag-keys/tpm.lock" sh -c "touch '$T/held'; sleep 2" ) &
for _ in $(seq 50); do [ -e "$T/held" ] && break; sleep 0.1; done
e=$(run SYG_KEYS_LOCK_WAIT_S=0.3 "$K" get BETA_KEY 2>&1); rc=$?
[ $rc = 1 ] && grep -qF 'the TPM is busy or stuck' <<<"$e" && ok "a held lock past the wait fails loudly" || bad "lock rc $rc: $e"
wait
# The outer timeout catches a hang (the flock holder sleeps 2s), not speed: a
# loaded shared runner needs more than the 5s this once assumed.
e=$(timeout 20 env -i HOME="$T/home" PATH=/usr/bin:/bin XDG_RUNTIME_DIR="$T/run" SYG_KEYS_STORE="$S" \
  SYG_KEYS_CREDS_CMD="$MOCK" MOCK_LOG="$LOG" SYG_KEYS_LOCK_WAIT_S=nan "$K" get BETA_KEY 2>&1); rc=$?
[ $rc = 2 ] && [ "$e" = "keys: SYG_KEYS_LOCK_WAIT_S='nan' is not a finite, non-negative number of seconds (keys --help for usage)" ] \
  && ok "a non-finite lock wait is a usage error, not a hang" || bad "nan wait rc $rc: $e"

# --- a timeout writes the stall marker before the kill, even if the reap hangs ---
SLEEP_MOCK="$T/sleep-creds"
cat > "$SLEEP_MOCK" <<'EOF'
#!/bin/bash
exec sleep 5
EOF
chmod +x "$SLEEP_MOCK"

py_out=$(run SYG_KEYS_CREDS_CMD="$SLEEP_MOCK" SYG_KEYS_TIMEOUT_S=0.1 python3 - "$K" "$M" <<'PYEOF' 2>&1
import importlib.machinery
import importlib.util
import os
import subprocess
import sys
from pathlib import Path

keys_path = sys.argv[1]
marker_path = Path(sys.argv[2])

marker_path.unlink(missing_ok=True)

# Load plugins/seyag/bin/keys as a module; run()'s env -i drops
# PYTHONDONTWRITEBYTECODE, so keep the loader from writing bin/__pycache__.
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("keys_mod", keys_path)
spec = importlib.util.spec_from_loader(loader.name, loader)
keys_mod = importlib.util.module_from_spec(spec)
loader.exec_module(keys_mod)

kill_called = []
marker_existed_at_kill = []
orig_kill = subprocess.Popen.kill

def mock_kill(self):
    kill_called.append(True)
    marker_existed_at_kill.append(marker_path.exists())
    try:
        orig_kill(self)
    except OSError:
        pass

wait_called = []
def mock_wait(self, *args, **kwargs):
    wait_called.append(True)
    raise subprocess.TimeoutExpired(cmd=self.args, timeout=kwargs.get("timeout", 1))

subprocess.Popen.kill = mock_kill
subprocess.Popen.wait = mock_wait

keys_error_raised = False
try:
    with keys_mod.TpmLock() as tpm:
        tpm.run("decrypt", ["--user", f"--name={keys_mod.credential_name()}", "dummy", "-"], None, "dummy")
except keys_mod.KeysError:
    keys_error_raised = True

assert keys_error_raised, "KeysError was not raised on timeout"
assert len(kill_called) > 0, "Popen.kill was not called"
assert all(marker_existed_at_kill), "Stall marker did not exist when proc.kill() was called"
assert len(wait_called) > 0, "Popen.wait was not called"
assert marker_path.exists(), "Stall marker does not exist after timeout"
PYEOF
)
rc=$?
[ $rc = 0 ] && ok "stall marker exists at kill time even if reap hangs" || bad "stall marker check rc $rc: $py_out"
rm -f "$M"

# --- the lock dirs resist tampering ---
mkdir -p "$T/run2/seyag-keys"; chmod 700 "$T/run2/seyag-keys"; echo fixture-victim > "$T/victim"
ln -s "$T/victim" "$T/run2/seyag-keys/tpm.lock"
o=$(run XDG_RUNTIME_DIR="$T/run2" "$K" get BETA_KEY 2>"$T/err"); rc=$?
[ $rc = 1 ] && [ -z "$o" ] && grep -qF "cannot open the TPM lock in $T/run2/seyag-keys" "$T/err" && [ "$(cat "$T/victim")" = fixture-victim ] \
  && ok "a symlinked tpm.lock is refused and its target left untouched" || bad "symlinked lock rc $rc, victim '$(cat "$T/victim")': $(cat "$T/err")"
mkdir -p "$T/run3/seyag-keys"; chmod 777 "$T/run3/seyag-keys"
e=$(run XDG_RUNTIME_DIR="$T/run3" "$K" get BETA_KEY 2>&1); rc=$?
[ $rc = 1 ] && grep -qF "refusing the TPM lock dir $T/run3/seyag-keys" <<<"$e" \
  && ok "a group/world-accessible TPM lock dir is refused" || bad "open lock dir rc $rc: $e"

# --- two writers with different runtime dirs keep both keys ---
R="$T/race/keys.cred"; mkdir -m 777 "$T/race"
printf 'fixture-race-a' | run MOCK_MODE=slow SYG_KEYS_STORE="$R" XDG_RUNTIME_DIR="$T/r1" "$K" set AAA_KEY >"$T/race-a" 2>&1 &
pa=$!
sleep 0.2
printf 'fixture-race-b' | run MOCK_MODE=slow SYG_KEYS_STORE="$R" XDG_RUNTIME_DIR="$T/r2" "$K" set BBB_KEY >"$T/race-b" 2>&1 &
pb=$!
wait $pa; ra=$?; wait $pb; rb=$?
names=$(run SYG_KEYS_STORE="$R" "$K" names | sort | tr '\n' ' ')
[ $ra = 0 ] && [ $rb = 0 ] && [ "$names" = "AAA_KEY BBB_KEY " ] && [ "$(stat -c %a "$T/race")" = 700 ] \
  && ok "two concurrent sets with different runtime dirs both land, and the store dir is tightened to 0700" \
  || bad "race rc $ra/$rb names '$names' dir $(stat -c %a "$T/race"): $(cat "$T/race-a" "$T/race-b")"

# --- configuration ---
CLOG="$T/config.log"; : > "$CLOG"
printf 'fixture-key-value-5' | env -i HOME="$T/home" PATH=/usr/bin:/bin XDG_RUNTIME_DIR="$T/run" \
  SYG_KEYS_CREDS_CMD="$MOCK" MOCK_LOG="$CLOG" SYG_KEYS_WITH_KEY=host SYG_KEYS_NAME=fixture-cred "$K" set ZETA_KEY >/dev/null
D="$T/home/.local/share/keys/keys.cred"
[ -f "$D" ] && [ "$(stat -c %a "$(dirname "$D")")" = 700 ] && ok "the default store is ~/.local/share/keys/keys.cred" || bad "default store"
grep -qF '[--with-key=host]' "$CLOG" && grep -qF '[--name=fixture-cred]' "$CLOG" \
  && ok "SYG_KEYS_WITH_KEY and SYG_KEYS_NAME reach systemd-creds" || bad "config argv: $(cat "$CLOG")"

# --- fullmatch NAME, line-separator rejection, and CRLF store ---
sum=$(md5sum "$S")
e=$(printf 'fixture-key-value-baz\n' | run "$K" set $'BAZ\n' 2>&1); rc=$?
[ $rc = 2 ] && grep -qF 'NAME must match ^[A-Z][A-Z0-9_]*$' <<<"$e" && [ "$(md5sum "$S")" = "$sum" ] \
  && { _pipe_out=$(run "$K" names) && ! grep -qxF BAZ <<<"$_pipe_out"; } \
  && ok "set \$'BAZ\\n' is a usage error and stores nothing" || bad "set BAZ\\n rc $rc: $e"
sum=$(md5sum "$S")
e=$(printf 'abc\xe2\x80\xa8QUX=x\n' | run "$K" set SEP_KEY 2>&1); rc=$?
[ $rc = 1 ] && [ "$e" = "keys: the value for SEP_KEY holds a line-separator character; nothing stored" ] \
  && [ "$(md5sum "$S")" = "$sum" ] && { _pipe_out=$(run "$K" names) && ! grep -qxF QUX <<<"$_pipe_out"; } \
  && ok "a value with U+2028 refuses, stores nothing, and injects no QUX in names" || bad "U+2028 value rc $rc: $e"
sum=$(md5sum "$S")
e=$(printf 'abc\x0bdef\n' | run "$K" set SEP_KEY 2>&1); rc=$?
[ $rc = 1 ] && [ "$e" = "keys: the value for SEP_KEY holds a line-separator character; nothing stored" ] \
  && [ "$(md5sum "$S")" = "$sum" ] && { _pipe_out=$(run "$K" names) && ! grep -qxF SEP_KEY <<<"$_pipe_out"; } \
  && ok "a value with VT (0x0b) refuses and stores nothing" || bad "VT value rc $rc: $e"
CRLF_S="$T/crlf/keys.cred"; mkdir -m 700 "$T/crlf"
printf 'mock-cred:keys\nALPHA_KEY=fixture-crlf-alpha\r\nBETA_KEY=fixture-crlf-beta\r\n' > "$CRLF_S"
[ "$(run SYG_KEYS_STORE="$CRLF_S" "$K" names)" = "$(printf 'ALPHA_KEY\nBETA_KEY')" ] \
  && [ "$(run SYG_KEYS_STORE="$CRLF_S" "$K" get ALPHA_KEY)" = fixture-crlf-alpha ] \
  && [ "$(run SYG_KEYS_STORE="$CRLF_S" "$K" get BETA_KEY)" = fixture-crlf-beta ] \
  && ok "a CRLF store parses names and values cleanly" || bad "CRLF store parse"
U2028_S="$T/u2028/keys.cred"; mkdir -m 700 "$T/u2028"
printf 'mock-cred:keys\nU=abc\xe2\x80\xa8QUX=x\n' > "$U2028_S"
[ "$(run SYG_KEYS_STORE="$U2028_S" "$K" names)" = "U" ] \
  && [ "$(run SYG_KEYS_STORE="$U2028_S" "$K" get U)" = $'abc\xe2\x80\xa8QUX=x' ] \
  && ok "a hand-built store holding U=abc<U+2028>QUX=x reads back whole, with no QUX in names" \
  || bad "U+2028 store read"

# --- several names: get and env ---
# One store decrypt per call, argument order, env per name, all or nothing.
MS="$T/multi/keys.cred"
printf 'fixture-key-zulu' | run SYG_KEYS_STORE="$MS" "$K" set ZULU_KEY >/dev/null || bad "set ZULU_KEY for the multi section"
printf 'fixture-key-alpha' | run SYG_KEYS_STORE="$MS" "$K" set ALPHA_KEY >/dev/null || bad "set ALPHA_KEY for the multi section"
printf 'fixture-key-mike' | run SYG_KEYS_STORE="$MS" "$K" set MIKE_KEY >/dev/null || bad "set MIKE_KEY for the multi section"
decrypts() { grep -c '^\[decrypt\]' "$LOG"; }

d=$(decrypts)
run SYG_KEYS_STORE="$MS" "$K" get ZULU_KEY ALPHA_KEY MIKE_KEY >"$T/out" 2>"$T/err"; rc=$?
cmp -s "$T/out" <(printf 'fixture-key-zulu\nfixture-key-alpha\nfixture-key-mike\n') && [ $rc = 0 ] \
  && ok "get with several NAMEs prints one value per line, in argument order" || bad "multi get rc $rc: $(cat "$T/out") $(cat "$T/err")"
[ $(( $(decrypts) - d )) = 1 ] && ok "several NAMEs from the store cost one decrypt" || bad "multi get decrypts: $(( $(decrypts) - d ))"

d=$(decrypts)
run MIKE_KEY=fixture-key-env-mike SYG_KEYS_STORE="$MS" "$K" get ZULU_KEY MIKE_KEY ALPHA_KEY >"$T/out" 2>"$T/err"; rc=$?
cmp -s "$T/out" <(printf 'fixture-key-zulu\nfixture-key-env-mike\nfixture-key-alpha\n') && [ $rc = 0 ] \
  && [ $(( $(decrypts) - d )) = 1 ] && ok "a multi get takes env per name, the store for the rest, with one decrypt" \
  || bad "mixed get rc $rc decrypts $(( $(decrypts) - d )): $(cat "$T/out") $(cat "$T/err")"

d=$(decrypts)
run ZULU_KEY=fixture-key-env-zulu ALPHA_KEY=fixture-key-env-alpha SYG_KEYS_STORE="$MS" "$K" get ZULU_KEY ALPHA_KEY >"$T/out" 2>"$T/err"; rc=$?
cmp -s "$T/out" <(printf 'fixture-key-env-zulu\nfixture-key-env-alpha\n') && [ $rc = 0 ] && [ "$(decrypts)" = "$d" ] \
  && ok "get with env covering every NAME costs zero decrypts" || bad "env-only get rc $rc decrypts $(( $(decrypts) - d ))"
run ZULU_KEY=fixture-key-env-zulu ALPHA_KEY=fixture-key-env-alpha SYG_KEYS_STORE="$MS" "$K" env ZULU_KEY ALPHA_KEY >"$T/out" 2>"$T/err"; rc=$?
[ $rc = 0 ] && [ "$(decrypts)" = "$d" ] && ok "env with env covering every NAME costs zero decrypts" \
  || bad "env-only env rc $rc decrypts $(( $(decrypts) - d ))"

run SYG_KEYS_STORE="$MS" "$K" get ALPHA_KEY NOPE_KEY ZULU_KEY >"$T/out" 2>"$T/err"; rc=$?
[ $rc = 1 ] && [ ! -s "$T/out" ] && [ "$(cat "$T/err")" = "keys: NOPE_KEY is not set (no env var, no stored key, no legacy file)" ] \
  && ok "a missing NAME in a multi get -> exit 1, empty stdout, the not-set message" || bad "multi missing rc $rc out '$(cat "$T/out")': $(cat "$T/err")"
run SYG_KEYS_STORE="$MS" "$K" env ZULU_KEY MISS_B_KEY MISS_A_KEY >"$T/out" 2>"$T/err"; rc=$?
[ $rc = 1 ] && [ ! -s "$T/out" ] && [ "$(cat "$T/err")" = "keys: MISS_B_KEY, MISS_A_KEY are not set (no env var, no stored key, no legacy file)" ] \
  && ok "several missing NAMEs in env -> exit 1, empty stdout, listed in argument order" || bad "env missing rc $rc out '$(cat "$T/out")': $(cat "$T/err")"

run MOCK_MODE=fail SYG_KEYS_LEGACY_FILE="$L" SYG_KEYS_STORE="$MS" "$K" get DELTA_KEY ZULU_KEY >"$T/out" 2>"$T/err"; rc=$?
[ $rc = 1 ] && [ ! -s "$T/out" ] && grep -qF 'systemd-creds decrypt of '"$MS"' failed (exit 1): TPM2 not available' "$T/err" \
  && ok "a store failure in a multi get never falls back to the legacy file for any NAME" || bad "multi store fail rc $rc out '$(cat "$T/out")': $(cat "$T/err")"

run SYG_KEYS_LEGACY_FILE="$L" SYG_KEYS_STORE="$T/none/keys.cred" SYG_KEYS_CREDS_CMD="$T/no-such-creds" "$K" get DELTA_KEY ALPHA_KEY >"$T/out" 2>"$T/err"; rc=$?
cmp -s "$T/out" <(printf 'fixture-legacy-delta\nfixture-legacy-alpha\n') && [ $rc = 0 ] \
  && ok "a multi get resolves legacy-only NAMEs with no store and no systemd-creds" || bad "multi legacy rc $rc: $(cat "$T/out") $(cat "$T/err")"

d=$(decrypts)
run SYG_KEYS_STORE="$MS" "$K" get ALPHA_KEY ZULU_KEY ALPHA_KEY >"$T/out" 2>"$T/err"; rc=$?
[ $rc = 2 ] && [ ! -s "$T/out" ] && [ "$(cat "$T/err")" = "keys: ALPHA_KEY given more than once (keys --help for usage)" ] && [ "$(decrypts)" = "$d" ] \
  && ok "a NAME given twice is a usage error before any decrypt" || bad "duplicate rc $rc: $(cat "$T/err")"
d=$(decrypts)
run SYG_KEYS_STORE="$MS" "$K" env ALPHA_KEY lower_name >"$T/out" 2>"$T/err"; rc=$?
[ $rc = 2 ] && grep -qF 'NAME must match ^[A-Z][A-Z0-9_]*$ (like OPENROUTER_API_KEY); got 10 characters' "$T/err" && ! grep -qF lower_name "$T/err" && [ "$(decrypts)" = "$d" ] \
  && ok "a bad NAME in a multi call is a usage error before any decrypt, reporting its length" || bad "bad multi name rc $rc: $(cat "$T/err")"

run ZULU_KEY=$'fixture-key-line\nbreak' SYG_KEYS_STORE="$MS" "$K" get ZULU_KEY ALPHA_KEY >"$T/out" 2>"$T/err"; rc=$?
[ $rc = 1 ] && [ ! -s "$T/out" ] && [ "$(cat "$T/err")" = "keys: the value of ZULU_KEY holds a line break; use keys env for this call" ] \
  && ok "a multi get with a line-break env value -> exit 1, empty stdout" || bad "newline value rc $rc out '$(cat "$T/out")': $(cat "$T/err")"
run ZULU_KEY=$'fixture-key-line\xe2\x80\xa8break' SYG_KEYS_STORE="$MS" "$K" get ZULU_KEY ALPHA_KEY >"$T/out" 2>"$T/err"; rc=$?
[ $rc = 1 ] && [ ! -s "$T/out" ] && [ "$(cat "$T/err")" = "keys: the value of ZULU_KEY holds a line break; use keys env for this call" ] \
  && ok "a multi get with a U+2028 env value -> exit 1, empty stdout" || bad "U+2028 value rc $rc out '$(cat "$T/out")': $(cat "$T/err")"
run ZULU_KEY=$'fixture-key-line\nbreak' SYG_KEYS_STORE="$MS" "$K" get ZULU_KEY >"$T/out" 2>"$T/err"; rc=$?
cmp -s "$T/out" <(printf 'fixture-key-line\nbreak\n') && [ $rc = 0 ] \
  && ok "a single-name get still prints a line-break env value as today" || bad "single newline rc $rc: $(cat "$T/out") $(cat "$T/err")"

run QUOTE_KEY="fixture-key-it's a value" ZULU_KEY=fixture-key-env-zulu SYG_KEYS_STORE="$MS" "$K" env QUOTE_KEY ALPHA_KEY ZULU_KEY >"$T/env.sh" 2>"$T/err"; rc=$?
[ $rc = 0 ] && [ "$(cut -d= -f1 "$T/env.sh" | tr '\n' ' ')" = "export QUOTE_KEY export ALPHA_KEY export ZULU_KEY " ] \
  && ok "env prints one export line per NAME, in argument order" || bad "env lines rc $rc: $(cut -d= -f1 "$T/env.sh")"
got=$(unset QUOTE_KEY ALPHA_KEY ZULU_KEY; eval "$(cat "$T/env.sh")"; "$BASH" -c 'printf "%s\n%s\n%s" "$QUOTE_KEY" "$ALPHA_KEY" "$ZULU_KEY"')
[ "$got" = "$(printf "fixture-key-it's a value\nfixture-key-alpha\nfixture-key-env-zulu")" ] \
  && ok "eval of keys env exports a quoted value with a space and a quote to a child process" || bad "env eval round trip: '$got'"

run ZULU_KEY=$'fixture-key-cr\rx' SYG_KEYS_STORE="$MS" "$K" get ZULU_KEY ALPHA_KEY >"$T/out" 2>"$T/err"; rc=$?
[ $rc = 1 ] && [ ! -s "$T/out" ] && [ "$(cat "$T/err")" = "keys: the value of ZULU_KEY holds a line break; use keys env for this call" ] \
  && ok "a multi get with a CR env value -> exit 1, empty stdout" || bad "CR value rc $rc out '$(cat "$T/out")': $(cat "$T/err")"
run AB_KEY=$'ab\xffcd' SYG_KEYS_STORE="$MS" "$K" get AB_KEY >"$T/out" 2>"$T/err"; rc=$?
[ $rc = 1 ] && [ ! -s "$T/out" ] && [ "$(cat "$T/err")" = "keys: the value of AB_KEY is not UTF-8 text" ] && ! grep -q Traceback "$T/err" \
  && ok "a single get with a non-UTF-8 env value -> exit 1, empty stdout, no traceback" || bad "non-UTF-8 get rc $rc out '$(cat "$T/out")': $(cat "$T/err")"
run AB_KEY=$'ab\xffcd' SYG_KEYS_STORE="$MS" "$K" env AB_KEY >"$T/out" 2>"$T/err"; rc=$?
[ $rc = 1 ] && [ ! -s "$T/out" ] && [ "$(cat "$T/err")" = "keys: the value of AB_KEY is not UTF-8 text" ] && ! grep -q Traceback "$T/err" \
  && ok "env with a non-UTF-8 env value -> exit 1, empty stdout, no traceback" || bad "non-UTF-8 env rc $rc out '$(cat "$T/out")': $(cat "$T/err")"

# --- over every call above: set, get, names and delete alike ---
grep -qE '[A-Z]+_KEY|fixture-(key|legacy|race|victim)' "$LOG" "$CLOG" && bad "a key NAME or value reached systemd-creds argv: $(grep -hE '[A-Z]+_KEY|fixture-(key|legacy|race|victim)' "$LOG" "$CLOG" | head -n 3)" \
  || ok "no key NAME or value in any systemd-creds argv, over the whole run"

exit $fail
