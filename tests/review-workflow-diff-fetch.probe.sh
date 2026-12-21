#!/bin/bash
# Fixture check for the diff fetch in .github/workflows/claude-code-review.yml: a PR whose diff
# carries terminal escape bytes (a colour-golden fixture) must still fetch, because `gh pr diff`
# refuses such a diff unless given --allow-escape-sequences. The probe pins:
#  - the fetch passes --allow-escape-sequences (a stub gh refuses the diff without it);
#  - the diff file the reviewer reads holds no raw ESC byte, and shows each one as <ESC>;
#  - a plain diff comes through unchanged and the raw intermediate file is removed;
#  - a failing gh still stops the step with the "diff could not be fetched" error.
# The lines are cut from the workflow and run under `bash -e` with a stub gh.
# Usage: tests/review-workflow-diff-fetch.probe.sh   (writes only in a temp dir)

set -uo pipefail
REPO="$(CDPATH="" cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
WF="$REPO/.github/workflows/claude-code-review.yml"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

tmp=$(mktemp -d) || exit 1
trap 'rm -rf -- "$tmp"' EXIT

# From the `gh pr diff` line through the raw file's removal.
awk '/gh pr diff "\$PR"/{on=1} on{print} /rm -f \.review-context\/diff\.raw/{if(on) exit}' "$WF" >"$tmp/fetch.sh"
[ -s "$tmp/fetch.sh" ] && grep -qF 'allow-escape-sequences' "$tmp/fetch.sh" \
    && ok "D0: the fetch lines are found in the workflow and pass --allow-escape-sequences" \
    || { bad "D0: fetch lines not found or missing the flag: $(cat "$tmp/fetch.sh")"; echo "review-workflow-diff-fetch: FAILED"; exit 1; }

mkdir "$tmp/bin"
# A stand-in for gh that behaves like the real one: it refuses a diff holding ESC bytes unless
# --allow-escape-sequences is given, and PROBE_GH_FAIL makes it fail outright.
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/bash
[ -n "${PROBE_GH_FAIL:-}" ] && { echo "gh: boom" >&2; exit 1; }
allow=0
for a in "$@"; do [ "$a" = --allow-escape-sequences ] && allow=1; done
if [ -n "${PROBE_DIFF_ESC:-}" ]; then
  [ "$allow" = 1 ] || { echo "the diff contains terminal escape sequences; pass --allow-escape-sequences to output it anyway" >&2; exit 1; }
  printf '+\033[31m\033[1m83%%!\033[0m\n+plain line\n'
else
  printf '+plain line\n+another\n'
fi
STUB
chmod +x "$tmp/bin/gh"

run() { # run <label-env...> : executes the cut lines in a fresh dir; echoes rc
    rm -rf "$tmp/w"; mkdir -p "$tmp/w/.review-context"
    ( cd "$tmp/w" && env PATH="$tmp/bin:$PATH" PR=1 REPO=o/r "$@" bash -e "$tmp/fetch.sh" >"$tmp/out" 2>"$tmp/err" )
    echo $?
}

rc=$(run PROBE_DIFF_ESC=1)
d="$tmp/w/.review-context/diff.patch"
if [ "$rc" = 0 ] && ! grep -q $'\x1b' "$d" && [ "$(grep -o '<ESC>' "$d" | wc -l)" = 3 ] && grep -qF '+plain line' "$d"; then
    ok "D1: a diff with ESC bytes fetches, and the reviewer's file shows them as <ESC>, none raw"
else
    bad "D1: rc=$rc esc_raw=$(grep -c $'\x1b' "$d" 2>/dev/null) marked=$(grep -o '<ESC>' "$d" 2>/dev/null | wc -l) err=$(cat "$tmp/err")"
fi
[ ! -e "$tmp/w/.review-context/diff.raw" ] && ok "D2: the raw intermediate file is removed" || bad "D2: diff.raw left behind"

rc=$(run)
printf '+plain line\n+another\n' >"$tmp/plain.expect"
if [ "$rc" = 0 ] && cmp -s "$tmp/w/.review-context/diff.patch" "$tmp/plain.expect"; then
    ok "D3: a plain diff comes through unchanged"
else
    bad "D3: rc=$rc diff=$(cat "$tmp/w/.review-context/diff.patch" 2>/dev/null)"
fi

rc=$(run PROBE_GH_FAIL=1)
if [ "$rc" != 0 ] && grep -qF 'The diff could not be fetched' "$tmp/out" && [ ! -e "$tmp/w/.review-context/diff.patch" ]; then
    ok "D4: a failing gh stops the step with the diff-could-not-be-fetched error and leaves no diff.patch"
else
    bad "D4: rc=$rc out=$(cat "$tmp/out") err=$(cat "$tmp/err")"
fi

[ "$fail" = 0 ] && echo "review-workflow-diff-fetch: all checks passed"
exit "$fail"
