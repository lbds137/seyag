#!/bin/bash
# Council-skill coupling lint (TASK-345): pins that the council skill,
# session-start hook and knobs registry agree on SYG_COUNCIL_MCP_SERVER and
# default server key etzah, and that no tracked file under plugins/ or tests/
# hardcodes the old mcp__council__ prefix.
# Usage: tests/council-skill.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILL="$REPO/plugins/seyag/skills/council/SKILL.md"
HOOK="$REPO/plugins/seyag/hooks/session-start.sh"
KNOBS="$REPO/plugins/seyag/config/knobs.tsv"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

check_token() {
  local file=$1 token=$2 rel="${1#"$REPO"/}"
  if grep -qF -- "$token" "$file" 2>/dev/null; then
    ok "$rel contains '$token'"
  else
    bad "$rel missing '$token'"
  fi
}

check_token "$SKILL" "SYG_COUNCIL_MCP_SERVER"
check_token "$SKILL" "etzah"
check_token "$SKILL" "mcp__etzah__"
check_token "$HOOK" "SYG_COUNCIL_MCP_SERVER"
check_token "$HOOK" "etzah"

knob_row=$(awk -F'\t' '$1 == "SYG_COUNCIL_MCP_SERVER" { print $2 "\t" $3 "\t" $4 }' "$KNOBS")
if [ "$knob_row" = $'user\tsession\tetzah' ]; then
  ok "knobs.tsv registers SYG_COUNCIL_MCP_SERVER as user/session/etzah"
else
  bad "knobs.tsv SYG_COUNCIL_MCP_SERVER row: got '$knob_row', want 'user\tsession\tetzah'"
fi

# Positive control before asserting zero hits on the old prefix.
pos_out=$(git -C "$REPO" grep -n -F 'mcp__etzah__' -- plugins/ tests/ ':(exclude)tests/council-skill.probe.sh')
pos_rc=$?
if [ "$pos_rc" -eq 0 ] && [ -n "$pos_out" ]; then
  ok "positive control: mcp__etzah__ matches under plugins/ and tests/"
else
  bad "positive control: mcp__etzah__ returned rc=$pos_rc with no matches"
fi

old_out=$(git -C "$REPO" grep -n -F 'mcp__council__' -- plugins/ tests/ ':(exclude)tests/council-skill.probe.sh')
old_rc=$?
if [ "$old_rc" -eq 1 ] && [ -z "$old_out" ]; then
  ok "no mcp__council__ occurrences remain under plugins/ or tests/"
else
  bad "stale mcp__council__ occurrences found (rc=$old_rc): $old_out"
fi

if [ "$fail" -ne 0 ]; then exit 1; fi
ok "council-skill coupling: all checks passed"
