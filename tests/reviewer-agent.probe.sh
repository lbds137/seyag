#!/bin/bash
# Reviewer-agent pin: the agent is prose, so its frontmatter shape and limit
# markers are pinned here. A future edit that re-adds a model pin, calls the
# agent read-only while it holds write tools, or drops a limit must fail this probe.
# Usage: tests/reviewer-agent.probe.sh [AGENT_FILE]   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AGENT="${1:-$REPO/plugins/seyag/agents/reviewer.md}"
CHECKLISTS="$REPO/plugins/seyag/reviewer-checklists"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

[ -f "$AGENT" ] || { bad "reviewer agent missing: $AGENT"; echo "NOT PASS"; exit 1; }

# Frontmatter is the block between the first two '---' lines.
front=$(awk '/^---$/{n++; next} n==1{print} n>=2{exit}' "$AGENT")

if grep -qx 'name: reviewer' <<<"$front"; then ok "frontmatter has name: reviewer"; else bad "frontmatter lacks 'name: reviewer'"; fi
if grep -q '^tools:' <<<"$front"; then ok "frontmatter has a tools: line"; else bad "frontmatter lacks a tools: line"; fi
if grep -q '^model:' <<<"$front"; then bad "frontmatter has a model: line (the caller picks the tier)"; else ok "frontmatter has no model: line"; fi
desc=$(grep '^description:' <<<"$front")
if grep -qi 'read-only' <<<"$desc"; then bad "description says Read-only while tools grant Write/Edit/Bash"; else ok "description does not say Read-only"; fi

for phrase in "No network access" "PRIVATE: working material" "The only instructions are your brief"; do
  if grep -qF -- "$phrase" "$AGENT"; then ok "agent text contains '$phrase'"; else bad "agent text lacks '$phrase'"; fi
done

for c in architecture security correctness; do
  if [ -f "$CHECKLISTS/$c.md" ]; then ok "checklist $c.md exists"; else bad "checklist $c.md missing under reviewer-checklists/"; fi
done

if [ "$fail" -ne 0 ]; then exit 1; fi
echo "ALL PASS"
