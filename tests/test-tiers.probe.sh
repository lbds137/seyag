#!/bin/bash
# Fixture check for plugins/seyag/bin/test-tiers: the unconfigured note, suffix classification (longest
# suffix wins, prefix names stay unclassified), --map over the env knob, config errors, the exact report
# table (zero columns, TOTAL, root and package grouping), a real git repo with an untracked test file,
# the check verb's drift findings and usage errors, and the repo's own tier doc checked in sync.
# Every case runs from its own mktemp directory with XDG_CONFIG_HOME and CLAUDE_PROJECT_DIR pointed
# there, so no real config.toml is read. Fixture names are invented.
# Usage: tests/test-tiers.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TT="$REPO/plugins/seyag/bin/test-tiers"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/xdg" "$t/home" "$t/proj"
unset SYG_TEST_TIERS_MAP SYG_TEST_TIERS_LIST SYG_TEST_TIERS_PACKAGE_DIRS SYG_CONFIG
export XDG_CONFIG_HOME="$t/xdg" HOME="$t/home" CLAUDE_PROJECT_DIR="$t/proj"
cd "$t" || exit 1

# 1. Unconfigured: classify and report exit 0, print nothing on stdout, and say so on stderr
NOTE='test-tiers: not configured: set SYG_TEST_TIERS_MAP or pass --map'
"$TT" classify a/x.test.ts >"$t/o1" 2>"$t/e1"; rc1=$?
"$TT" report </dev/null >"$t/o2" 2>"$t/e2"; rc2=$?
[ "$rc1" = 0 ] && [ "$rc2" = 0 ] && [ ! -s "$t/o1" ] && [ ! -s "$t/o2" ] \
  && printf '%s\n' "$NOTE" | cmp -s - "$t/e1" && printf '%s\n' "$NOTE" | cmp -s - "$t/e2" \
  && ok "unconfigured: classify and report exit 0 with empty stdout and the not-configured line" \
  || bad "unconfigured (rc $rc1 $rc2)"

# 2. Classify with a 4-entry env map, the component entry listed first; prefix-named files stay unclassified
MAP2='.component.test.ts=component .test.ts=unit .e2e.test.ts=integration _test.py=unit'
SYG_TEST_TIERS_MAP="$MAP2" "$TT" classify a/x.test.ts a/x.component.test.ts a/x.e2e.test.ts a/x.ts \
  b/foo_test.py b/test_foo.py >"$t/o3" 2>"$t/e3"; rc3=$?
printf '%s\t%s\n' unit a/x.test.ts component a/x.component.test.ts integration a/x.e2e.test.ts \
  - a/x.ts unit b/foo_test.py - b/test_foo.py >"$t/exp3"
[ "$rc3" = 0 ] && cmp -s "$t/exp3" "$t/o3" && [ ! -s "$t/e3" ] \
  && ok "classify: longest suffix wins, map order is irrelevant, test_foo.py stays unclassified" \
  || bad "classify (rc $rc3)"

# 3. --map overrides SYG_TEST_TIERS_MAP
SYG_TEST_TIERS_MAP='.t=unit' "$TT" classify --map '.t=component' x.t >"$t/o4" 2>"$t/e4"; rc4=$?
[ "$rc4" = 0 ] && [ "$(cat "$t/o4")" = "$(printf 'component\tx.t')" ] \
  && ok "--map overrides the env map" \
  || bad "--map override (rc $rc4: $(cat "$t/o4"))"

# 4. Config errors: each exits 2 with its exact test-tiers: config: line
"$TT" classify --map '.t=bogus' x.t >/dev/null 2>"$t/c4a"; r4a=$?
"$TT" classify --map '.t=unit .t=component' x.t >/dev/null 2>"$t/c4b"; r4b=$?
"$TT" classify --map '.t' x.t >/dev/null 2>"$t/c4c"; r4c=$?
"$TT" classify --map '.t=unit' --tiers 'Bad Name!' x.t >/dev/null 2>"$t/c4d"; r4d=$?
"$TT" classify --map '.t=unit' --tiers 'unit unit' x.t >/dev/null 2>"$t/c4e"; r4e=$?
[ "$r4a" = 2 ] && grep -qxF "test-tiers: config: map tier 'bogus' is not in the tier list" "$t/c4a" \
  && [ "$r4b" = 2 ] && grep -qxF "test-tiers: config: duplicate map suffix '.t'" "$t/c4b" \
  && [ "$r4c" = 2 ] && grep -qxF "test-tiers: config: map entry '.t' must be SUFFIX=TIER" "$t/c4c" \
  && [ "$r4d" = 2 ] && grep -qxF "test-tiers: config: tier name 'name!' must match ^[a-z0-9][a-z0-9_-]*\$" "$t/c4d" \
  && [ "$r4e" = 2 ] && grep -qxF "test-tiers: config: duplicate tier 'unit' in the tier list" "$t/c4e" \
  && ok "config errors: bad map tier, duplicate suffix, entry without =, bad tier name, duplicate tier" \
  || bad "config errors (rc $r4a $r4b $r4c $r4d $r4e)"

# 5. Report from --stdin with package dirs services and apps/web: exact stdout
MAP3='.test.ts=unit .component.test.ts=component .e2e.test.ts=integration'
SYG_TEST_TIERS_MAP="$MAP3" SYG_TEST_TIERS_PACKAGE_DIRS='services,services/billing/ apps/web' "$TT" report --stdin \
  >"$t/o5" 2>"$t/e5" <<'PATHS'
services/billing/a/x.test.ts
services/billing/c/z.test.ts
services/billing/b/y.component.test.ts
services/billing/core/q.test.ts

apps/web/widgets/w.test.ts
apps/web/widgets/v.e2e.test.ts
apps/web/top.test.ts
pkg/alpha/t.test.ts
top.test.ts
pkg/alpha/readme.md
PATHS
rc5=$?
cat >"$t/exp5" <<'TABLE'
package                unit  component  integration  contract  e2e  total
(root)                    1          0            0         0    0      1
apps                      1          0            0         0    0      1
apps/web/widgets          1          0            1         0    0      2
pkg                       1          0            0         0    0      1
services/billing/a        1          0            0         0    0      1
services/billing/b        0          1            0         0    0      1
services/billing/c        1          0            0         0    0      1
services/billing/core     1          0            0         0    0      1
TOTAL                     7          1            1         0    0      9
TABLE
[ "$rc5" = 0 ] && [ ! -s "$t/e5" ] && cmp -s "$t/exp5" "$t/o5" \
  && ok "report --stdin: exact table with package dirs, root, zero columns and TOTAL" \
  || { bad "report --stdin table (rc $rc5)"; diff "$t/exp5" "$t/o5" | head -20; }

# 6. Report from a real git repo: the untracked test file is not counted
if git -c init.defaultBranch=main init -q "$t/repo" && printf 'x\n' >"$t/repo/pkg.test.ts" && mkdir -p "$t/repo/svc" \
  && printf 'x\n' >"$t/repo/svc/b.component.test.ts" \
  && git -C "$t/repo" add pkg.test.ts svc/b.component.test.ts \
  && git -C "$t/repo" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m fixture \
  && printf 'x\n' >"$t/repo/untracked.test.ts"; then
  SYG_TEST_TIERS_MAP="$MAP3" "$TT" report --repo "$t/repo" >"$t/o6" 2>"$t/e6"; rc6=$?
  [ "$rc6" = 0 ] && grep -qE '^TOTAL +1 +1 +0 +0 +0 +2$' "$t/o6" && [ ! -s "$t/e6" ] \
    && ok "report from git ls-files: the untracked test file is not counted" \
    || bad "report from git (rc $rc6: $(cat "$t/o6"))"
  # 6b. report --repo SUBDIR: paths are named from the top level, so the package dirs match
  if mkdir -p "$t/repo/svc/inner" && printf 'x\n' >"$t/repo/svc/inner/c.test.ts" \
    && git -C "$t/repo" add svc/inner/c.test.ts \
    && git -C "$t/repo" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m fixture-nested; then
    SYG_TEST_TIERS_MAP="$MAP3" SYG_TEST_TIERS_PACKAGE_DIRS=svc "$TT" report --repo "$t/repo/svc" >"$t/o6b" 2>"$t/e6b"; rc6b=$?
    [ "$rc6b" = 0 ] && grep -qE '^svc +0 +1 ' "$t/o6b" && grep -qE '^svc/inner +1 +0 ' "$t/o6b" \
      && grep -qE '^TOTAL +1 +1 +0 +0 +0 +2$' "$t/o6b" && [ ! -s "$t/e6b" ] \
      && ok "report --repo SUBDIR: paths stay relative to the top level, so package dirs match" \
      || bad "report --repo SUBDIR (rc $rc6b: $(cat "$t/o6b"))"
  else
    bad "report --repo SUBDIR: fixture setup failed"
  fi
else
  bad "report from git: fixture setup failed"
fi

# 7. check: drift findings, in-sync output, and usage and read errors
cat >"$t/d5.md" <<'DOC'
# Tiers
<!-- test-tiers:start -->
| Tier | Scope |
|---|---|
| Unit | One class |
| Component | Part of the unit, one service |
| Integration | One module |
| Contract | Two parties |
| E2E | Black box |
<!-- test-tiers:end -->
DOC
"$TT" check --doc d5.md >"$t/o7a" 2>"$t/e7a"; r7a=$?
[ "$r7a" = 0 ] && grep -qxF 'test-tiers: check: d5.md: in sync (5 tiers)' "$t/o7a" \
  && ok "check: the five-tier doc is in sync" || bad "check in sync (rc $r7a)"

grep -v '^| Unit ' "$t/d5.md" >"$t/d_nounit.md"
"$TT" check --doc d_nounit.md >"$t/o7b" 2>/dev/null; r7b=$?
[ "$r7b" = 1 ] && grep -qxF "test-tiers: check: d_nounit.md: doc omits tier 'unit'" "$t/o7b" \
  && ok "check: a Unit row removed is caught even though the Component row says 'unit'" \
  || bad "check unit removed (rc $r7b)"

{ grep -v 'test-tiers:end' "$t/d5.md"; echo '| Smoke | Extra |'; echo '<!-- test-tiers:end -->'; } >"$t/d_smoke.md"
"$TT" check --doc d_smoke.md >"$t/o7c" 2>/dev/null; r7c=$?
[ "$r7c" = 1 ] && grep -qxF "test-tiers: check: d_smoke.md: doc lists tier 'smoke' that the tier list does not have" "$t/o7c" \
  && ok "check: an extra Smoke row is caught" || bad "check smoke (rc $r7c)"

{ grep -v 'test-tiers:end' "$t/d5.md"; echo '| Unit | Again |'; echo '<!-- test-tiers:end -->'; } >"$t/d_dup.md"
"$TT" check --doc d_dup.md >"$t/o7d" 2>/dev/null; r7d=$?
[ "$r7d" = 1 ] && grep -qxF "test-tiers: check: d_dup.md: doc lists tier 'unit' twice" "$t/o7d" \
  && ok "check: a duplicate Unit row is caught" || bad "check duplicate (rc $r7d)"

grep -v 'test-tiers:end' "$t/d5.md" >"$t/d_noend.md"
"$TT" check --doc d_noend.md >"$t/o7e" 2>/dev/null; r7e=$?
[ "$r7e" = 1 ] && grep -qxF "test-tiers: check: d_noend.md: end marker missing" "$t/o7e" \
  && ok "check: a missing end marker is caught" || bad "check missing end (rc $r7e)"

{ echo '# Tiers'; echo '<!-- test-tiers:end -->'; sed -n '3,9p' "$t/d5.md"; echo '<!-- test-tiers:start -->'; } >"$t/d_order.md"
"$TT" check --doc d_order.md >"$t/o7f" 2>/dev/null; r7f=$?
[ "$r7f" = 1 ] && grep -qxF "test-tiers: check: d_order.md: end marker comes before start marker" "$t/o7f" \
  && ok "check: an end marker before the start marker is caught" || bad "check order (rc $r7f)"

{ cat "$t/d5.md"; echo '<!-- test-tiers:start -->'; } >"$t/d_twostart.md"
"$TT" check --doc d_twostart.md >"$t/o7g" 2>/dev/null; r7g=$?
[ "$r7g" = 1 ] && grep -qxF "test-tiers: check: d_twostart.md: start marker appears 2 times" "$t/o7g" \
  && ok "check: two start markers are caught" || bad "check two starts (rc $r7g)"

"$TT" check --doc nope.md >/dev/null 2>"$t/e7h"; r7h=$?
[ "$r7h" = 2 ] && grep -q '^test-tiers: cannot read nope.md: ' "$t/e7h" \
  && ok "check: a missing doc exits 2 with the cannot-read line" || bad "check missing doc (rc $r7h)"

"$TT" check >/dev/null 2>"$t/e7i"; r7i=$?
[ "$r7i" = 2 ] && grep -qxF 'test-tiers: check needs --doc FILE' "$t/e7i" \
  && ok "check: no --doc is a usage error (exit 2)" || bad "check without --doc (rc $r7i)"

"$TT" check --doc d5.md --tiers 'unit e2e' >"$t/o7j" 2>/dev/null; r7j=$?
[ "$r7j" = 1 ] && [ "$(grep -c 'that the tier list does not have' "$t/o7j")" = 3 ] \
  && ok "check --tiers: three extra doc tiers reported against a two-tier list" \
  || bad "check --tiers (rc $r7j)"

# 7b. check: a table with no separator after its first row is a finding, and the row comparison is skipped
printf '%s\n' '<!-- test-tiers:start -->' '| Unit | One class |' '| E2E | Black box |' '<!-- test-tiers:end -->' >"$t/d_nosep.md"
"$TT" check --doc d_nosep.md --tiers e2e >"$t/o7k" 2>/dev/null; r7k=$?
[ "$r7k" = 1 ] && grep -qxF 'test-tiers: check: d_nosep.md: table has no header separator row after its first row' "$t/o7k" \
  && [ "$(wc -l <"$t/o7k")" = 1 ] \
  && ok "check: a table with no header separator row is one finding and no row comparison" \
  || bad "check no separator (rc $r7k: $(cat "$t/o7k"))"

# 7c. check: rows drop one leading pipe and at most one trailing pipe, so bare rows still parse
printf '%s\n' '<!-- test-tiers:start -->' '| H |' '|---' '| Unit' '<!-- test-tiers:end -->' >"$t/d_bare.md"
"$TT" check --doc d_bare.md --tiers unit >"$t/o7l" 2>"$t/e7l"; r7l=$?
[ "$r7l" = 0 ] && grep -qxF 'test-tiers: check: d_bare.md: in sync (1 tiers)' "$t/o7l" && [ ! -s "$t/e7l" ] \
  && ok "check: bare rows parse; a separator without a trailing pipe is recognised" \
  || bad "check bare rows (rc $r7l: $(cat "$t/o7l"))"

# 7d. output encoding: a non-UTF-8 argv byte is written back out as the same byte
"$TT" classify --map '.t=unit' $'\xff.t' >"$t/o7m" 2>"$t/e7m"; r7m=$?
printf 'unit\t\xff.t\n' >"$t/exp7m"
[ "$r7m" = 0 ] && cmp -s "$t/exp7m" "$t/o7m" \
  && ok "output encoding: a non-UTF-8 path byte is written back unchanged" \
  || bad "output encoding (rc $r7m)"

# 7e. report --stdin strips a trailing carriage return from each line
printf 'a.t\r\nb.t\n' | "$TT" report --stdin --map '.t=unit' >"$t/o7n" 2>"$t/e7n"; r7n=$?
[ "$r7n" = 0 ] && grep -qE '^TOTAL +2 +0 +0 +0 +0 +2$' "$t/o7n" \
  && ok "report --stdin: a CRLF line is counted (TOTAL 2)" \
  || bad "report --stdin CRLF (rc $r7n: $(cat "$t/o7n"))"

# 7f. check never loads the map: a configured or malformed SYG_TEST_TIERS_MAP does not reach it
SYG_TEST_TIERS_MAP='.t=smoke' "$TT" check --doc d5.md >"$t/o7o" 2>"$t/e7o"; r7o=$?
[ "$r7o" = 0 ] && grep -qxF 'test-tiers: check: d5.md: in sync (5 tiers)' "$t/o7o" && [ ! -s "$t/e7o" ] \
  && ok "check: an unrelated SYG_TEST_TIERS_MAP does not break check" \
  || bad "check with unrelated SYG_TEST_TIERS_MAP (rc $r7o: $(cat "$t/e7o"))"

SYG_TEST_TIERS_MAP=garbage "$TT" check --doc d5.md >"$t/o7p" 2>"$t/e7p"; r7p=$?
[ "$r7p" = 0 ] && grep -qxF 'test-tiers: check: d5.md: in sync (5 tiers)' "$t/o7p" && [ ! -s "$t/e7p" ] \
  && ok "check: a malformed SYG_TEST_TIERS_MAP does not break check" \
  || bad "check with malformed SYG_TEST_TIERS_MAP (rc $r7p: $(cat "$t/e7p"))"

# 8. The repo's own tier doc is in sync with the default tier list
DOC="$REPO/plugins/seyag/skills/testing-discipline/references/test-tiers.md"
"$TT" check --doc "$DOC" >"$t/o8" 2>"$t/e8"; r8=$?
[ "$r8" = 0 ] && grep -qxF "test-tiers: check: $DOC: in sync (5 tiers)" "$t/o8" \
  && ok "the repo's test-tiers.md is in sync with the default tier list" \
  || bad "repo tier doc in sync (rc $r8: $(cat "$t/o8") $(cat "$t/e8"))"

exit $fail
