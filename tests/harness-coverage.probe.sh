#!/bin/bash
# Harness coverage: docs/harness-coverage.md is exactly what the generator
# prints, a few known rows hold, and the table follows the agy wiring.
# Usage: tests/harness-coverage.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN="$REPO/plugins/seyag"
GEN="$PLUGIN/hooks/lib/harness_coverage.py"
DOC="$REPO/docs/harness-coverage.md"
REGEN="python3 -I -B plugins/seyag/hooks/lib/harness_coverage.py > docs/harness-coverage.md"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

TMP=$(mktemp -d) || { bad "mktemp failed"; exit 1; }
trap 'rm -rf "$TMP"' EXIT

# gen OUT [ARG...]: run the generator, stdout to OUT, stderr to OUT.err.
gen() {
  local out=$1
  shift
  python3 -I -B "$GEN" "$@" >"$out" 2>"$out.err"
}

# row NAME FILE HOOK EVENT WANT: WANT is an ERE over "fires,block,text".
row() {
  local got
  got=$(awk -F' *[|] *' -v h="\`$3\`" -v e="$4" '$2 == h && $4 == e { print $5 "," $6 "," $7 }' "$2")
  if [[ $got =~ ^($5)$ ]]; then
    ok "$1: $3 ($4) = $got"
  else
    bad "$1: $3 ($4): want $5, got [$got]"
  fi
}

# copy NAME: a fresh copy of the plugin under TMP; prints its path.
copy() {
  cp -a "$PLUGIN" "$TMP/$1" && echo "$TMP/$1"
}

# --- the committed doc and its known rows ---
if ! gen "$TMP/doc"; then
  bad "the generator failed: $(cat "$TMP/doc.err")"
  exit 1
fi
if cmp -s "$TMP/doc" "$DOC"; then
  ok "docs/harness-coverage.md matches the generator"
else
  bad "docs/harness-coverage.md is stale; regenerate with: $REGEN"
fi
row "unreachable event" "$TMP/doc" compact-trigger PreCompact 'no,no,no'
row "no added text after a tool" "$TMP/doc" pr-monitor-reminder PostToolUse 'yes,(yes|no),no'
row "tool guard blocks" "$TMP/doc" force-push-guard PreToolUse 'yes,yes,(yes|no)'
row "Stop gate blocks" "$TMP/doc" turn-end-shape-gate Stop 'yes,yes,(yes|no)'

# --- the table follows the build script (temp copies of the plugin) ---
if P=$(copy nostop); then
  build="$P/bin/agy-plugin-build"
  sed -i -e '/^ *Stop: \[cmd("Stop")\]$/d' -e 's/^\( *PostToolUse: \[matched("PostToolUse")\]\),$/\1/' "$build"
  if ! grep -q '^ *Stop: \[cmd(' "$build" && grep -q '^ *PostToolUse: \[matched("PostToolUse")\]$' "$build"; then
    ok "mutation applied: Stop line removed"
    if gen "$TMP/nostop.doc" --root "$P"; then
      row "unwired Stop" "$TMP/nostop.doc" turn-end-shape-gate Stop 'no,no,no'
    else
      bad "unwired Stop: the generator failed: $(cat "$TMP/nostop.doc.err")"
    fi
  else
    bad "mutation did not apply: Stop line"
  fi
else
  bad "cannot copy the plugin"
fi

if P=$(copy precompact); then
  build="$P/bin/agy-plugin-build"
  sed -i 's/^\( *\)Stop: \[cmd("Stop")\]$/\1PreCompact: [cmd("PreCompact")],\n&/' "$build"
  if grep -q '^ *PreCompact: \[cmd("PreCompact")\],$' "$build"; then
    ok "mutation applied: PreCompact line added"
    if gen "$TMP/precompact.doc" --root "$P"; then
      row "wired PreCompact" "$TMP/precompact.doc" compact-trigger PreCompact 'yes,(yes|no),(yes|no)'
    else
      bad "wired PreCompact: the generator failed: $(cat "$TMP/precompact.doc.err")"
    fi
  else
    bad "mutation did not apply: PreCompact line"
  fi
else
  bad "cannot copy the plugin"
fi

# --- a hook missing from the registry: no document ---
if P=$(copy nocomponent); then
  tsv="$P/hooks/components.tsv"
  sed -i '/^compact-trigger\t/d' "$tsv"
  if ! grep -q '^compact-trigger' "$tsv"; then
    ok "mutation applied: compact-trigger dropped from components.tsv"
    gen "$TMP/nocomponent.doc" --root "$P"
    rc=$?
    if [ "$rc" -eq 1 ] && [ ! -s "$TMP/nocomponent.doc" ] && grep -q 'compact-trigger' "$TMP/nocomponent.doc.err"; then
      ok "an unregistered component exits 1, names the hook and prints nothing"
    else
      bad "unregistered component: rc=$rc, stderr: $(cat "$TMP/nocomponent.doc.err")"
    fi
  else
    bad "mutation did not apply: components.tsv"
  fi
else
  bad "cannot copy the plugin"
fi

exit "$fail"
