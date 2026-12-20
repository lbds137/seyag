#!/bin/bash
# Machine-coupling lint: this repo must not quietly grow references to this
# machine (personal paths, the owner's name, dev-docs tools). Every allowed
# reference is licensed by a line in tests/coupling-allowlist.txt; the probe
# fails on a NEW reference with no entry, and on an entry whose reference
# died. Usage: tests/coupling-lint.probe.sh   (from anywhere)
# A machine's own home path is guarded machine-side (a staged-content terms
# list), not by a hardcoded token here; TOKENS below are the portable ones.

set -uo pipefail
# SYG_COUPLING_LINT_REPO overrides the scanned repo (the self-test uses it).
REPO="${SYG_COUPLING_LINT_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
ALLOW="tests/coupling-allowlist.txt"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

# Private names are never listed here: they belong in the machine-side terms
# list. Store claim names (`assignee:`) are not tokens, so they need no entry.
TOKENS=('gdrive' 'lbds137' 'Lila' \
  'deck-sessions' 'deck-platform' 'deck platform' 'deck-doctor' 'claude-attach-cmd' \
  'dev-docs' 'claude-memory' 'deck-gate' 'deck-job' 'deck management')
PATHSPEC=(':(exclude)tests/coupling-lint.probe.sh' ":(exclude)$ALLOW")
SEP=$'\x1f'   # token/path key separator; never occurs in a repo path

# Initialised empty: a bare `declare -A` stays unset, and `${#FILES[@]}`
# then dies under `set -u` when the allowlist licenses nothing.
declare -A HITS=() SEEN=() FILES=()   # HITS["tok<SEP>path"]=matching-line count
total=0 n_new=0 n_stale=0 grep_failed=0

# Measured hits per token across tracked and untracked non-ignored files:
# git grep --untracked -F, fixed strings, excludes via pathspec. git grep's
# exit 1 just means "no matches" for that token — a zero-hit token simply
# needs no allowlist entries.
for tok in "${TOKENS[@]}"; do
  out="$(git -C "$REPO" -c core.quotePath=false grep --untracked -F -i -c "$tok" -- "${PATHSPEC[@]}")"
  rc=$?
  if [ "$rc" -ge 2 ]; then
    bad "git grep failed for $tok (rc=$rc)"
    grep_failed=1
    continue
  fi
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    HITS["$tok$SEP${row%:*}"]="${row##*:}"
  done <<< "$out"
done

# Read the allowlist: license entries, flag stale/malformed/duplicate ones.
if [ ! -f "$REPO/$ALLOW" ]; then
  bad "allowlist missing: $ALLOW"
else
  n=0
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    case "$line" in ''|'#'*) continue ;; esac
    tok="${line%%:*}"; path="${line#*:}"
    if [ "$path" = "$line" ] || [ -z "$tok" ] || [ -z "$path" ]; then
      bad "MALFORMED ALLOWLIST LINE $n: $line"
      continue
    fi
    key="$tok$SEP$path"
    if [ -n "${SEEN[$key]+x}" ]; then
      bad "MALFORMED ALLOWLIST LINE $n: $line (duplicate of an earlier entry)"
      continue
    fi
    SEEN[$key]=1
    c="${HITS[$key]:-0}"
    # A broken grep means zero hits everywhere is a measurement gap, not
    # rot: skip the STALE verdict (the grep failure already fails the run).
    if [ "$c" -eq 0 ] && [ "$grep_failed" -eq 0 ]; then
      n_stale=$((n_stale + 1))
      bad "STALE ENTRY: $tok in $path (0 hits) — remove it; the list may only shrink"
    else
      total=$((total + c)); FILES[$path]=1
    fi
  done < "$REPO/$ALLOW"
fi

# Anything with hits and no entry is new coupling.
for tok in "${TOKENS[@]}"; do
  for key in "${!HITS[@]}"; do
    case "$key" in "$tok$SEP"*) ;; *) continue ;; esac
    [ -n "${SEEN[$key]+x}" ] && continue
    n_new=$((n_new + 1))
    bad "NEW COUPLING: $tok in ${key#"$tok$SEP"} (${HITS[$key]} hits)"
  done
done

# Session ids: a Claude session token, or a v4-shaped UUID that is not a fixture
# (a fixture carries -4000-8000- or a first group of one repeated character).
# Judged per match, so a real id never hides behind a fixture on the same line.
# No allowlist: any real-looking id fails. The id itself is never printed.
# The lint reads file contents, not file names.
# The session_ threshold is 20 characters after the prefix.
SID_TOKEN_RE='session_[A-Za-z0-9]{20,}'
SID_UUID_RE='[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}'
sid_out="$(git -C "$REPO" -c core.quotePath=false grep --untracked -I -n -E "$SID_TOKEN_RE|$SID_UUID_RE" -- "${PATHSPEC[@]}")"
sid_rc=$?
if [ "$sid_rc" -ge 2 ]; then
  bad "git grep failed for session ids (rc=$sid_rc)"
  grep_failed=1
fi
while IFS= read -r row; do
  [ -n "$row" ] || continue
  sid_path="${row%%:*}"; rest="${row#*:}"; sid_line="${rest%%:*}"; text="${rest#*:}"
  real=0
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    case "$m" in session_*) real=1; break ;; esac
    case "$m" in *-4000-8000-*) continue ;; esac
    first="${m%%-*}"; c1="${first:0:1}"
    if [ -z "${first//$c1/}" ]; then continue; fi
    real=1; break
  done < <(printf '%s\n' "$text" | grep -o -E "$SID_TOKEN_RE|$SID_UUID_RE")
  [ "$real" -eq 1 ] && bad "SESSION ID: $sid_path:$sid_line"
done <<< "$sid_out"

# Self-test of the session-id check, run only when REPO is not overridden (so the
# inner run does not recurse). Each case plants one file in a temp git repo with
# an empty allowlist and runs this probe against it. Success prints nothing.
# Real-looking ids are assembled from pieces at runtime, never written whole.
if [ -z "${SYG_COUPLING_LINT_REPO:-}" ]; then
  SELF="${BASH_SOURCE[0]}"
  (
    t="$(mktemp -d)" || { echo "FAIL: self-test: mktemp failed"; exit 1; }
    trap 'rm -rf "$t"' EXIT
    git -C "$t" init -q || { echo "FAIL: self-test: git init failed"; exit 1; }
    mkdir -p "$t/tests" && : > "$t/tests/coupling-allowlist.txt"
    real_id="$(printf '%s-%s-%s-%s-%s' 3f50da50 2ed0 4de4 9829 b38a45f944f3)"
    sess_id="session_$(printf 'Q%.0s' {1..24})"
    fixture_id="93b9dc08-b2a2-4000-8000-5cab505c28ea"
    repeat_id="aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
    st_case() {   # $1 label, $2 fail|pass, $3 planted content
      printf '%s\n' "$3" > "$t/planted.txt"
      st_out="$(SYG_COUPLING_LINT_REPO="$t" bash "$SELF" 2>&1)"; st_rc=$?
      rm -f "$t/planted.txt"
      if [ "$2" = fail ]; then
        if [ "$st_rc" -ne 0 ] && grep -q 'FAIL: SESSION ID' <<< "$st_out"; then return 0; fi
        echo "FAIL: self-test: $1 should fail the session-id check (rc=$st_rc)"; exit 1
      fi
      if [ "$st_rc" -eq 0 ]; then return 0; fi
      echo "FAIL: self-test: $1 should pass (rc=$st_rc)"; exit 1
    }
    st_case "real v4 UUID fails" fail "$real_id"
    st_case "session token fails" fail "$sess_id"
    st_case "-4000-8000- fixture passes" pass "$fixture_id"
    st_case "aaaaaaaa- fixture passes" pass "$repeat_id"
    st_case "fixture plus real id on one line fails" fail "$fixture_id $real_id"
  ) || fail=1
fi

if [ "$fail" -ne 0 ]; then exit 1; fi
ok "coupling lint: $total allowlisted references across ${#FILES[@]} files, $n_new new, $n_stale stale"
