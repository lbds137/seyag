#!/bin/bash
# Fixture check for CHANGELOG.md's format contract: the format line still carries
# the `(#PR)` placeholder (a cite-fill replace_all clobbered it once, #313), and the
# newest `## ` heading is `## <version> - <YYYY-MM-DD>` with the version equal to
# plugins/seyag/.claude-plugin/plugin.json's version. Each check runs on the real
# file, then its matcher runs on a mutated copy that must report bad.
# version_unique catches a release that reuses an older release's version: a bump
# that repeats the newest heading's version passes the equality check alone, because
# both headings carry the same version. It names the later heading that took the version.
# Usage: tests/changelog-format.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHANGELOG="$REPO/CHANGELOG.md"
PLUGIN_JSON="$REPO/plugins/seyag/.claude-plugin/plugin.json"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

PLACEHOLDER='`- **scope:** description (#PR)`'

# format_ok FILE: the format line (starts "All notable changes") holds the placeholder.
format_ok() {
  local line
  line=$(grep -m1 '^All notable changes' "$1") || return 1
  grep -qF -- "$PLACEHOLDER" <<< "$line"
}

# heading_ok FILE VERSION: the first `## ` heading is `## VERSION - YYYY-MM-DD`.
heading_ok() {
  local head
  head=$(grep -m1 '^## ' "$1") || return 1
  [[ "$head" =~ ^'## '([0-9]+\.[0-9]+\.[0-9]+)' - '[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || return 1
  [ "${BASH_REMATCH[1]}" = "$2" ]
}

# version_unique FILE: the first `## ` heading's version appears in no later `## ` heading.
# The whole version token is compared (0.5.0 never matches 0.5.01 or 10.5.0). On a repeat
# it prints the later heading's full text: the earlier release that took the version.
version_unique() {
  local line v ver n=0
  while IFS= read -r line; do
    case "$line" in '## '*) ;; *) continue ;; esac
    n=$((n + 1))
    v=${line#'## '}; v=${v%% *}
    if [ "$n" -eq 1 ]; then
      ver=$v
    elif [ "$v" = "$ver" ]; then
      printf '%s\n' "$line"
      return 1
    fi
  done < "$1"
  [ "$n" -gt 0 ]
}

VERSION=$(jq -r '.version // empty' "$PLUGIN_JSON" 2>/dev/null)

if format_ok "$CHANGELOG"; then
  ok "format line carries the (#PR) placeholder"
else
  bad "format line lacks the literal $PLACEHOLDER"
fi

if [ -n "$VERSION" ] && heading_ok "$CHANGELOG" "$VERSION"; then
  ok "first ## heading is ## $VERSION - YYYY-MM-DD (plugin.json version)"
else
  bad "first ## heading is not ## ${VERSION:-<no plugin.json version>} - YYYY-MM-DD"
fi

if dup=$(version_unique "$CHANGELOG"); then
  ok "no later ## heading repeats the first heading's version"
else
  bad "first ## heading's version repeats an earlier release: ${dup:-<no ## headings>}"
fi

# Positive control: mutated copy (format line cites #330; first heading has 0.0.1).
# The mutation is GNU sed (`0,/re/`). A sed that rejects it leaves the copy empty,
# and an empty copy makes both matchers report bad, so the controls would pass
# without testing anything: a sed failure is a FAIL here, and the controls are skipped.
MUT="$T/CHANGELOG.md"
mut_err=$(sed -e '/^All notable changes/s/(#PR)/(#330)/' -e '0,/^## /s/^## [^ ]*/## 0.0.1/' "$CHANGELOG" 2>&1 >"$MUT")
mut_rc=$?
if [ "$mut_rc" -ne 0 ] || [ ! -s "$MUT" ]; then
  bad "positive control: the mutation sed failed (rc=$mut_rc, GNU sed needed for 0,/re/): ${mut_err:-empty output}"
else
  if ! format_ok "$MUT"; then
    ok "positive control: format matcher flags a (#330) format line"
  else
    bad "positive control: format matcher passed a (#330) format line"
  fi
  if ! heading_ok "$MUT" "$VERSION"; then
    ok "positive control: heading matcher flags a 0.0.1 heading"
  else
    bad "positive control: heading matcher passed a 0.0.1 heading"
  fi
fi

# Duplicate-version control: the first heading takes the second heading's version. The
# matcher must flag it and print the second heading. Same GNU `0,/re/` sed rules as above.
second=$(awk '/^## / { n++; if (n == 2) { print; exit } }' "$CHANGELOG")
second_ver=${second#'## '}; second_ver=${second_ver%% *}
DUP="$T/CHANGELOG-dup.md"
if [ -z "$second_ver" ]; then
  bad "duplicate-version control: no second ## heading to take a version from"
else
  dup_err=$(sed -e "0,/^## /s/^## [^ ]*/## $second_ver/" "$CHANGELOG" 2>&1 >"$DUP")
  dup_rc=$?
  if [ "$dup_rc" -ne 0 ] || [ ! -s "$DUP" ]; then
    bad "duplicate-version control: the mutation sed failed (rc=$dup_rc): ${dup_err:-empty output}"
  elif dup_out=$(version_unique "$DUP"); then
    bad "duplicate-version control: version_unique passed a first heading that repeats $second_ver"
  elif [ "$dup_out" = "$second" ]; then
    ok "duplicate-version control: version_unique flags the repeat and prints the later heading"
  else
    bad "duplicate-version control: version_unique printed '$dup_out', not '$second'"
  fi
fi

# Deep control: the repeat is the last of three headings, so a check of the next one only misses it.
DEEP="$T/deep.md"
printf '%s\n' '## 0.5.0 - 2026-01-03' '' '## 0.4.0 - 2026-01-02' '' '## 0.5.0 - 2026-01-01' >"$DEEP"
if deep_out=$(version_unique "$DEEP"); then
  bad "deep control: version_unique passed a repeat in the third heading"
elif [ "$deep_out" = '## 0.5.0 - 2026-01-01' ]; then
  ok "deep control: a repeat past the second heading is flagged and named"
else
  bad "deep control: version_unique printed '$deep_out', not the third heading"
fi

# Negative control: 0.5.0, 10.5.0 and 0.5.01 share no whole version, so the fixture passes.
UNIQ="$T/unique.md"
printf '%s\n' '# Changelog' '' '## 0.5.0 - 2026-01-01' '' '## 10.5.0 - 2026-01-02' '' '## 0.5.01 - 2026-01-03' >"$UNIQ"
if version_unique "$UNIQ" >/dev/null; then
  ok "negative control: 0.5.0, 10.5.0 and 0.5.01 pass version_unique"
else
  bad "negative control: version_unique flagged distinct versions 0.5.0, 10.5.0, 0.5.01"
fi

# Shim case: a sed that rejects `0,/re/` must FAIL this probe, not pass its controls vacuously.
# The nested run is marked so it does not repeat this case.
if [ -z "${CHANGELOG_PROBE_NESTED:-}" ]; then
  mkdir -p "$T/nogsed"
  printf '#!/bin/sh\ncase "$*" in *0,/*) echo "sed: invalid usage of line address 0" >&2; exit 1 ;; esac\nexec "%s" "$@"\n' \
    "$(command -v sed)" >"$T/nogsed/sed"
  chmod +x "$T/nogsed/sed"
  shim_out=$(CHANGELOG_PROBE_NESTED=1 PATH="$T/nogsed:$PATH" bash "${BASH_SOURCE[0]}" 2>&1); shim_rc=$?
  if [ "$shim_rc" -ne 0 ] && grep -q "positive control: the mutation sed failed" <<< "$shim_out"; then
    ok "a sed that rejects 0,/re/ fails the probe (controls not reported as passing)"
  else
    bad "a sed that rejects 0,/re/ did not fail the probe (rc=$shim_rc): $shim_out"
  fi
fi

exit "$fail"
