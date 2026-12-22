#!/bin/bash
# Lint-doc probe: the tests/ and plugins/seyag/bin/ paths in docs/lint-checks.md's
# table are tracked, and at least 12 are read. Usage: tests/lint-checks-doc.probe.sh
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DOC="$REPO/docs/lint-checks.md"
POS=$(mktemp)
trap 'rm -f "$POS"' EXIT
fail=0

# check_doc FILE: "P path" or "M path" per table path (M: not tracked), then "N count".
check_doc() {
  local tok t word n=0
  while IFS= read -r tok; do
    t=${tok//\`/}; t=${t#bash }; t=${t#python3 }; word=${t%% *}
    case "$word" in tests/*|plugins/seyag/bin/*) ;; *) continue ;; esac
    n=$((n + 1))
    if git -C "$REPO" ls-files --error-unmatch -- "$word" >/dev/null 2>&1; then echo "P $word"; else echo "M $word"; fi
  done < <(grep -oE '`[^`]+`' <<<"$(grep '^|' "$1")")
  echo "N $n"
}

out=$(check_doc "$DOC")
n=$(sed -n 's/^N //p' <<<"$out")
if [ "$n" -ge 12 ]; then echo "ok:   lint-checks doc: $n table paths read"; else echo "FAIL: $n table paths read, want at least 12"; fail=1; fi
while IFS= read -r line; do echo "FAIL: docs/lint-checks.md names an untracked path: ${line#M }"; fail=1; done < <(grep '^M ' <<<"$out")

# Positive control: a temp copy with one invented path must report that path.
cp "$DOC" "$POS"
printf '%s\n' '| control | `tests/no-such-control.probe.sh` |' >> "$POS"
if grep -Fxq 'M tests/no-such-control.probe.sh' <<<"$(check_doc "$POS")"; then
  echo "ok:   positive control reports an invented path"
else
  echo "FAIL: positive control did not report the invented path"; fail=1
fi

if [ "$fail" -eq 0 ]; then echo "ok:   lint-checks doc: every table path is tracked"; fi
exit "$fail"
