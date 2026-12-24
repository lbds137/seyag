# shellcheck shell=bash
# Sourced by probes: deep_row checks that a transcript line nested too deep is skipped
# like a broken one. The hook runs on the good transcript, then on the same file with a deep line
# after its first line; exit code and output must both match, because several hooks fail without
# a word on stderr. Each run gets a fresh state dir (fire-once memory). The stack is pinned for
# the hook run only: how deep is too deep follows the stack size.
# deep_json prints 100,000 `[` then 100,000 `]`, no newline. It needs nothing from the caller and
# uses builtins only, so the text never reaches an external command's argument list. Probes that
# build a deep value call it; only deep_row uses HOOK and TMP, and sets fail=1 on a failure.
deep_json() { printf '[%.0s' {1..100000}; printf ']%.0s' {1..100000}; }
deep_row() { # $1=label $2=expected_exit $3=good transcript $4=payload (TX = transcript path)
  local v out got sdir deep ref="" tx="$TMP/deep-row.jsonl"
  deep=$(deep_json)
  for v in base deep; do
    if [ "$v" = base ]; then cat "$3"
    else head -n 1 "$3"; printf '{"type":"x","usage":%s}\n' "$deep"; tail -n +2 "$3"; fi >"$tx"
    sdir=$(mktemp -d "$TMP/st.XXXXXX")
    out=$(printf '%s\n' "${4//TX/$tx}" | (ulimit -Ss 8192 || exit 99; XDG_STATE_HOME=$sdir bash "$HOOK" 2>&1)); got=$?
    [ "$v" = base ] && ref=$out
    if [ "$got" = "$2" ] && [ "$out" = "$ref" ]; then echo "ok   [$got]: $1 ($v line)"
    else
      echo "FAIL [$got≠$2, output $([ "$out" = "$ref" ] && echo same || echo differs)]: $1 ($v line)"
      # shellcheck disable=SC2034 # the sourcing probe reads it
      fail=1
    fi
  done
}
