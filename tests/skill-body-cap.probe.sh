#!/bin/bash
# Lint probe: every skill body and the core rules load whole under agy's caps.
# agy loads only the first 24000 bytes of a skill body (the SKILL.md text after
# its frontmatter, leading and trailing whitespace stripped). The 24000 figure
# and the strip rule come from `agy plugin validate` 1.5.27 ("the body is N
# bytes; only the first 24000 are loaded"), calibrated against delegation
# 51666, review-response 49661, session-mining 24164.
# A rule file has the same limit, counted on the text after its frontmatter with
# nothing stripped (`agy plugin validate` 1.6.1: 24000 bytes load whole, 24001
# are "cut ... to fit the 24000-byte limit"). agy-plugin-build puts frontmatter
# in front of core.md, so its source size is the size that counts.
# Rows: a-c pin body_bytes on fixtures (at the cap, one over, whitespace
# stripped); d checks every plugins/seyag/skills/*/SKILL.md body; e checks that
# every other *.md in a skill folder is named (backticked) by that folder's
# SKILL.md, so a moved section cannot be orphaned; f checks rules/core.md.
# Usage: tests/skill-body-cap.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILLS="$REPO/plugins/seyag/skills"
CAP=24000
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

# body_bytes FILE: byte length of the text after a leading frontmatter block
# (line 1 '---' through the next '---' line, inclusive), whitespace-stripped.
body_bytes() {
  python3 -I -c '
import sys
b = open(sys.argv[1], "rb").read()
lines = b.split(b"\n")
if lines and lines[0].rstrip(b"\r") == b"---":
    for i in range(1, len(lines)):
        if lines[i].rstrip(b"\r") == b"---":
            b = b"\n".join(lines[i + 1:])
            break
print(len(b.strip()))
' "$1"
}

# fixture FILE LEAD N TRAIL: frontmatter, LEAD newlines, N bytes of body, TRAIL newlines.
fixture() {
  {
    printf -- '---\nname: probe\ndescription: fixture\n---\n'
    printf '%*s' "$2" '' | tr ' ' '\n'
    printf '%*s' "$3" '' | tr ' ' 'a'
    printf '%*s' "$4" '' | tr ' ' '\n'
  } > "$1"
}

# a. a 24000-byte body is under the cap
fixture "$T/a.md" 0 "$CAP" 0
n=$(body_bytes "$T/a.md")
[ "$n" = "$CAP" ] && [ "$n" -le "$CAP" ] \
  && ok "fixture: a $CAP-byte body counts $n and is under the cap" \
  || bad "fixture a: a $CAP-byte body counted $n (expected $CAP, within the cap)"

# b. a 24001-byte body is over the cap
fixture "$T/b.md" 0 $((CAP + 1)) 0
n=$(body_bytes "$T/b.md")
[ "$n" = $((CAP + 1)) ] && [ "$n" -gt "$CAP" ] \
  && ok "fixture: a $((CAP + 1))-byte body counts $n and is over the cap" \
  || bad "fixture b: a $((CAP + 1))-byte body counted $n (expected $((CAP + 1)), over the cap)"

# c. surrounding blank lines are stripped before counting
fixture "$T/c.md" 3 100 4
n=$(body_bytes "$T/c.md")
[ "$n" = 100 ] \
  && ok "fixture: surrounding blank lines are stripped (counted $n)" \
  || bad "fixture c: a 100-byte body with surrounding blank lines counted $n (expected 100)"

# d. every skill body is within the cap
over=0
checked=0
for f in "$SKILLS"/*/SKILL.md; do
  [ -f "$f" ] || continue
  checked=$((checked + 1))
  n=$(body_bytes "$f")
  if [ "$n" -gt "$CAP" ]; then
    bad "${f#"$REPO"/} body is $n bytes, over agy's $CAP-byte skill cap (move sections into a reference file)"
    over=$((over + 1))
  fi
done
if [ "$checked" -eq 0 ]; then
  bad "no skill SKILL.md found under plugins/seyag/skills"
elif [ "$over" -eq 0 ]; then
  ok "every skill body is under agy's $CAP-byte cap"
fi

# e. no orphan reference files
orphans=0
for d in "$SKILLS"/*/; do
  skill="${d}SKILL.md"
  [ -f "$skill" ] || continue
  for r in "$d"*.md; do
    [ -f "$r" ] || continue
    name=$(basename "$r")
    [ "$name" = SKILL.md ] && continue
    if ! grep -qF "\`$name\`" "$skill"; then
      bad "${r#"$REPO"/} is not named (as \`$name\`) in ${skill#"$REPO"/}"
      orphans=$((orphans + 1))
    fi
  done
done
[ "$orphans" -eq 0 ] && ok "every skill reference file is named by its SKILL.md"

# f. the core rules load whole as an agy rule
core="$REPO/plugins/seyag/rules/core.md"
n=$(wc -c < "$core" 2>/dev/null) || n=0
if [ "$n" -eq 0 ]; then
  bad "plugins/seyag/rules/core.md is missing or empty"
elif [ "$n" -gt "$CAP" ]; then
  bad "plugins/seyag/rules/core.md is $n bytes, over agy's $CAP-byte rule limit: agy drops its end (cut before adding)"
else
  ok "rules/core.md is under agy's $CAP-byte rule limit"
fi

exit $fail
