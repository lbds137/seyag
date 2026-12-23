#!/bin/bash
# Lint-doc probe: the tests/, docs/ and plugins/seyag/bin/ paths in either column of
# docs/lint-checks.md's table are tracked, and at least 12 Run-column paths are read.
# A token ending in / is a folder and is not checked. Usage: tests/lint-checks-doc.probe.sh
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DOC="$REPO/docs/lint-checks.md"
POS=$(mktemp)
trap 'rm -f "$POS"' EXIT
fail=0

# check_doc FILE: "P path" or "M path" per table path in either column (M: not tracked), then "N count",
# the number of paths in the Run column (the second column) alone. A token ending in / is a folder: skipped.
check_doc() {
  local tok t word line col cells c1 c2 n=0
  while IFS= read -r line; do
    # IFS='|' splits on every pipe: an escaped pipe (\|) in a cell would shift the columns.
    IFS='|' read -r _ c1 c2 _ <<<"$line"
    for col in 1 2; do
      if [ "$col" = 1 ]; then cells=$c1; else cells=$c2; fi
      while IFS= read -r tok; do
        t=${tok//\`/}; t=${t#bash }; t=${t#python3 }; word=${t%% *}
        case "$word" in */) continue ;; tests/*|docs/*|plugins/seyag/bin/*) ;; *) continue ;; esac
        [ "$col" = 2 ] && n=$((n + 1))
        if git -C "$REPO" ls-files --error-unmatch -- "$word" >/dev/null 2>&1; then echo "P $word"; else echo "M $word"; fi
      done < <(grep -oE '`[^`]+`' <<<"$cells")
    done
  done < <(grep '^|' "$1")
  echo "N $n"
}

out=$(check_doc "$DOC")
n=$(sed -n 's/^N //p' <<<"$out")
if [ "$n" -ge 12 ]; then echo "ok:   lint-checks doc: $n table paths read"; else echo "FAIL: $n table paths read, want at least 12"; fail=1; fi
while IFS= read -r line; do echo "FAIL: docs/lint-checks.md names an untracked path: ${line#M }"; fail=1; done < <(grep '^M ' <<<"$out")

# Positive control: a temp copy with invented paths must report them. An invented docs/ path in the first
# column is reported; a tests/ folder token (ends in /) is not, in either column.
cp "$DOC" "$POS"
printf '%s\n' '| control | `tests/no-such-control.probe.sh` |' \
  '| `docs/no-such-first.md` | `tests/pipe-early-exit.probe.sh` |' \
  '| a folder | `tests/` |' \
  '| `docs/` | `tests/pipe-early-exit.probe.sh` |' >> "$POS"
pos_out=$(check_doc "$POS")
if grep -Fxq 'M tests/no-such-control.probe.sh' <<<"$pos_out"; then
  echo "ok:   positive control reports an invented path"
else
  echo "FAIL: positive control did not report the invented path"; fail=1
fi
if ! grep -Exq '[PM] docs/' <<<"$pos_out"; then
  echo "ok:   positive control: a folder token in the first column is not checked"
else
  echo "FAIL: positive control checked a folder token in the first column: $(grep -E '[PM] docs/' <<<"$pos_out" | tr '\n' ' ')"; fail=1
fi
if grep -Fxq 'M docs/no-such-first.md' <<<"$pos_out" && ! grep -Exq '[PM] tests/' <<<"$pos_out"; then
  echo "ok:   positive control reports an invented docs/ first-column path and no tests/ folder token"
else
  echo "FAIL: positive control: first-column docs/ path or tests/ folder token: $(grep -E 'docs/no-such|tests/$' <<<"$pos_out" | tr '\n' ' ')"; fail=1
fi

if [ "$fail" -eq 0 ]; then echo "ok:   lint-checks doc: every table path is tracked"; fi
exit "$fail"
