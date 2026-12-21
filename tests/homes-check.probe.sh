#!/usr/bin/env bash
# Hermetic probe for plugins/seyag/bin/homes-check: throwaway git repos under mktemp -d with
# invented files, each run bounded by timeout. Rows (each prints `ok: homes-check <name>`):
# clean repo passes every kind; home (outside hit, allowed, empty why); count (over, under,
# files vs lines); size (unlisted over, over ceiling, between limit and ceiling, no trailing
# newline, stale over entry); missing paths (map, home, allowed, twin) and twin shape; config
# errors (unknown table, unknown key, schema, bad TOML, bad regex, mutually exclusive flags);
# --rev replay from a dirty checkout and --homes-ref judging by the base's rows; --report;
# the SYG_HOMES_CHECK=0 toggle; no homes file; scope include/exclude; pattern injection.
# Usage: tests/homes-check.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HC="$REPO/plugins/seyag/bin/homes-check"
[ -x "$HC" ] || { echo "FAIL  $HC is not executable (chmod +x it)"; exit 1; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/homes-check-probe.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
cd "$tmp" || exit 1

unset SYG_HOMES_CHECK
export HOME="$tmp/home" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME"

fails=0
msgs=""
cur=""
R=""

begin() { cur="$1"; msgs=""; : > out; : > err; rc=-1; }
end_row() {
  if [ -z "$msgs" ]; then
    echo "ok: homes-check $cur"
  else
    fails=$((fails + 1))
    echo "FAIL: homes-check $cur"
    printf '%s' "$msgs"
    sed 's/^/      last stdout: /' out
    sed 's/^/      last stderr: /' err
  fi
}
note() { msgs="$msgs      $1"$'\n'; }
expect_rc() { [ "$rc" -eq "$1" ] || note "expected exit $1, got $rc"; }
expect_out() { grep -Eq -- "$1" out || note "stdout lacks /$1/"; }
expect_err() { grep -Eq -- "$1" err || note "stderr lacks /$1/"; }
refute_out() { ! grep -Eq -- "$1" out || note "stdout has /$1/"; }

# mk NAME: fresh repo in $R with a local identity.
mk() {
  R="$tmp/$1"
  rm -rf "$R"
  git init -q -b main "$R"
  git -C "$R" config user.email t@t
  git -C "$R" config user.name t
  git -C "$R" config commit.gpgsign false
  mkdir -p "$R/.github"
}
# put PATH CONTENT: write printf-expanded CONTENT (relative to $R).
put() { mkdir -p "$(dirname "$R/$1")"; printf '%b' "$2" > "$R/$1"; }
commit() { git -C "$R" add -A && git -C "$R" commit -qm "${1:-c}"; }
homes() { cat > "$R/.github/homes.toml"; }
# hc ARGS: run homes-check from inside $R.
hc() { (cd "$R" && timeout 60 "$HC" "$@") > out 2> err; rc=$?; }

# --- 1. a clean repo that passes every row kind ---
mk clean
put src/home.txt 'HOMEMARK one\n'
put src/other.txt 'nothing here\n'
put docs/a.txt 'COUNTMARK x\nCOUNTMARK y\n'
put docs/small.txt 'a\nb\n'
put twin/a.txt 'same\n'
put twin/b.txt 'same\n'
put twin/pin.sh 'echo pin\n'
homes <<'EOF'
schema = 1
[map]
as_of = "2026-01-01"
text = "src holds the code\ndocs holds the notes"
paths = ["src/home.txt", "docs/a.txt"]
[[home]]
job = "h1"
home = "src/home.txt"
pattern = 'HOMEMAR[K]'
[[count]]
job = "c1"
pattern = 'COUNTMAR[K]'
max = 2
decided = "two lines are known"
[[size]]
scope = ["**/*.txt"]
limit = 5
[[twin]]
job = "t1"
copies = ["twin/a.txt", "twin/b.txt"]
test = "twin/pin.sh"
EOF
commit
begin "clean repo passes"
hc
expect_rc 0
tail -n 1 out | python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); sys.exit(0 if d["fail"]==0 and d["schema"]==1 else 1)' \
  || note "last stdout line is not JSON with fail 0"
end_row

# --- 2. home ---
mk home
put src/home.txt 'HOMEMARK one\n'
put src/copy.txt 'x\nHOMEMARK two\n'
homes <<'EOF'
schema = 1
[[home]]
job = "h1"
home = "src/home.txt"
pattern = 'HOMEMAR[K]'
EOF
commit
begin "home flags a copy outside its home"
hc
expect_rc 1
expect_out 'FAIL h1 src/copy.txt:2'
end_row
homes <<'EOF'
schema = 1
[[home]]
job = "h1"
home = "src/home.txt"
pattern = 'HOMEMAR[K]'
allowed = [{ path = "src/copy.txt", why = "documented example" }]
EOF
begin "home accepts an allowed path with a why"
hc
expect_rc 0
end_row
homes <<'EOF'
schema = 1
[[home]]
job = "h1"
home = "src/home.txt"
pattern = 'HOMEMAR[K]'
allowed = [{ path = "src/copy.txt", why = "" }]
EOF
begin "home refuses an empty why"
hc
expect_rc 2
expect_err 'why'
end_row

# --- 3. count ---
mk count
put a.txt 'CM 1\nCM 2\nCM 3\n'
put b.txt 'CM 4\nother\n'
cnt() { # cnt MAX [UNIT-LINE]
  homes <<EOF
schema = 1
[[count]]
job = "c1"
pattern = 'C[M]'
max = $1
decided = "fixture"
$2
EOF
}
cnt 3 ''
commit
begin "count fails over max"
hc
expect_rc 1
expect_out 'FAIL c1 count 4 > max 3'
end_row
cnt 6 ''
begin "count notices a lower max"
hc
expect_rc 0
expect_out 'NOTICE c1 lower max to 4'
end_row
cnt 2 'unit = "files"'
begin "count unit files counts files not lines"
hc
expect_rc 0
refute_out 'lower max'
tail -n 1 out | python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); sys.exit(0 if d["counts"][0]["count"]==2 else 1)' \
  || note "JSON count is not 2 files"
end_row

# --- 4. size ---
mk size
put small.txt 'a\nb\n'
put big.txt '1\n2\n3\n4\n5\n'
put nonl.txt 'a\nb\nc\nd'
sz() { # sz OVER-ARRAY-LINE
  homes <<EOF
schema = 1
[[size]]
scope = ["*.txt"]
limit = 3
$1
EOF
}
sz ''
commit
begin "size fails an unlisted file over limit"
hc
expect_rc 1
expect_out 'FAIL size\[1\] big.txt has 5 lines > limit 3'
end_row
sz 'over = [{ path = "big.txt", ceiling = 4, why = "known" }, { path = "nonl.txt", ceiling = 9, why = "k" }]'
begin "size fails a listed file over its ceiling"
hc
expect_rc 1
expect_out 'FAIL size\[1\] big.txt has 5 lines > ceiling 4'
end_row
sz 'over = [{ path = "big.txt", ceiling = 8, why = "known" }, { path = "nonl.txt", ceiling = 9, why = "k" }]'
begin "size reports a listed file between limit and ceiling"
hc
expect_rc 0
expect_out 'REPORT size\[1\] big.txt has 5 lines'
end_row
sz 'over = [{ path = "big.txt", ceiling = 8, why = "known" }]'
begin "size counts the last line of a file with no trailing newline"
hc
expect_rc 1
expect_out 'FAIL size\[1\] nonl.txt has 4 lines > limit 3'
end_row
sz 'over = [{ path = "big.txt", ceiling = 8, why = "known" }, { path = "nonl.txt", ceiling = 9, why = "k" }, { path = "small.txt", ceiling = 9, why = "k" }]'
begin "size notices a stale over entry"
hc
expect_rc 0
expect_out 'NOTICE size\[1\] remove the over entry for small.txt'
end_row

# --- 5. missing paths and twin shape ---
mk paths
put src/home.txt 'HOMEMARK\n'
put t/a.txt 'x\n'
put t/b.txt 'x\n'
put t/test.sh 'x\n'
commit
begin "missing path in map paths fails"
homes <<'EOF'
schema = 1
[map]
as_of = "d"
text = "t"
paths = ["no/such/map-path"]
EOF
hc
expect_rc 1
expect_out 'FAIL map path missing: no/such/map-path'
end_row
begin "missing home path fails"
homes <<'EOF'
schema = 1
[[home]]
job = "h1"
home = "no/such/home.txt"
pattern = 'HOMEMAR[K]'
EOF
hc
expect_rc 1
expect_out 'path missing: no/such/home.txt'
end_row
begin "missing allowed path fails"
homes <<'EOF'
schema = 1
[[home]]
job = "h1"
home = "src/home.txt"
pattern = 'HOMEMAR[K]'
allowed = [{ path = "no/such/allowed.txt", why = "w" }]
EOF
hc
expect_rc 1
expect_out 'path missing: no/such/allowed.txt'
end_row
begin "missing twin copy fails"
homes <<'EOF'
schema = 1
[[twin]]
job = "t1"
copies = ["t/a.txt", "no/such/copy.txt"]
test = "t/test.sh"
EOF
hc
expect_rc 1
expect_out 'path missing: no/such/copy.txt'
end_row
begin "twin with neither test nor unpinned is a config error"
homes <<'EOF'
schema = 1
[[twin]]
job = "t1"
copies = ["t/a.txt", "t/b.txt"]
EOF
hc
expect_rc 2
expect_err 'exactly one of test or unpinned'
end_row
begin "twin with unpinned needs since"
homes <<'EOF'
schema = 1
[[twin]]
job = "t1"
copies = ["t/a.txt", "t/b.txt"]
unpinned = "not yet"
EOF
hc
expect_rc 2
expect_err 'needs since'
end_row

# --- 6. config errors ---
mk cfg
put a.txt 'x\n'
commit
cfgrow() { # cfgrow NAME ERR-REGEX  (homes file on stdin)
  begin "$1"
  homes
  hc
  expect_rc 2
  expect_err "$2"
  end_row
}
cfgrow "unknown table is a config error" "unknown table or key 'bogus'" <<'EOF'
schema = 1
[bogus]
x = 1
EOF
cfgrow "unknown key in a row is a config error" "unknown key 'patern'" <<'EOF'
schema = 1
[[home]]
job = "h1"
home = "a.txt"
patern = 'x'
EOF
cfgrow "schema 2 is a config error" "schema must be 1" <<'EOF'
schema = 2
EOF
cfgrow "bad TOML is a config error" "bad TOML" <<'EOF'
schema = 1
[[home
EOF
cfgrow "bad regex is a config error naming the row" "home h1.*rejected the pattern" <<'EOF'
schema = 1
[[home]]
job = "h1"
home = "a.txt"
pattern = '('
EOF
begin "homes and homes-ref are mutually exclusive"
hc --homes x --homes-ref HEAD
expect_rc 2
expect_err 'mutually exclusive'
end_row

# --- 7. --rev and --homes-ref replay ---
mk replay
put src/home.txt 'HOMEMARK one\n'
put src/other.txt 'plain\n'
homes <<'EOF'
schema = 1
[[home]]
job = "h1"
home = "src/home.txt"
pattern = 'HOMEMAR[K]'
EOF
commit A
A=$(git -C "$R" rev-parse HEAD)
put src/copy.txt 'HOMEMARK two\n'
commit B
B=$(git -C "$R" rev-parse HEAD)
homes <<'EOF'
schema = 1
[[home]]
job = "h1"
home = "src/home.txt"
pattern = 'HOMEMAR[K]'
allowed = [{ path = "src/copy.txt", why = "self-allowed in the head" }]
EOF
commit C
C=$(git -C "$R" rev-parse HEAD)
git -C "$R" checkout -q "$A"
put src/other.txt 'HOMEMARK dirty\n'
begin "rev A is clean and ignores the dirty working tree"
hc --rev "$A"
expect_rc 0
end_row
begin "rev B replays the introducing commit and fails"
hc --rev "$B"
expect_rc 1
expect_out 'FAIL h1 src/copy.txt:1'
end_row
begin "working tree scan sees the dirty file (control)"
hc
expect_rc 1
expect_out 'src/other.txt:1'
end_row
begin "rev C judged by its own allowed rows passes"
hc --rev "$C"
expect_rc 0
end_row
begin "homes-ref judges rev C by the base rows"
hc --rev "$C" --homes-ref "$A:.github/homes.toml"
expect_rc 1
expect_out 'src/copy.txt:1'
end_row
begin "homes-ref default path is .github/homes.toml"
hc --rev "$C" --homes-ref "$A"
expect_rc 1
end_row

# --- 8. --report ---
begin "report exits 0 with findings and 2 on a bad homes file"
hc --rev "$B" --report
expect_rc 0
expect_out 'FAIL h1 src/copy.txt:1'
tail -n 1 out | python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); sys.exit(0 if d["fail"]==1 else 1)' \
  || note "JSON fail is not 1"
printf 'schema = 9\n' > "$tmp/bad.toml"
hc --report --homes "$tmp/bad.toml"
[ "$rc" -eq 2 ] || note "bad homes with --report: expected exit 2, got $rc"
end_row

# --- 9. toggle ---
mk toggle
put .github/homes.toml 'this is = = not toml\n'
begin "SYG_HOMES_CHECK=0 skips even a garbage homes file"
(cd "$R" && SYG_HOMES_CHECK=0 timeout 60 "$HC") > out 2> err
rc=$?
expect_rc 0
expect_out 'homes-check: disabled \(SYG_HOMES_CHECK=0\)'
(cd "$R" && SYG_HOMES_CHECK=1 timeout 60 "$HC") > out2 2> err2
[ "$?" -eq 2 ] || note "SYG_HOMES_CHECK=1 on garbage: expected exit 2"
end_row

# --- 10. no homes file ---
mk nohomes
put a.txt 'x\n'
commit
begin "no homes file prints nothing to check and exits 0"
hc
expect_rc 0
expect_out 'homes-check: no homes file \(.*\); nothing to check'
end_row

begin "explicit unreadable --homes exits 2"
hc --homes /nonexistent/path.toml
expect_rc 2
expect_err 'cannot read homes source'
end_row

begin "explicit unreadable --homes-ref exits 2"
hc --homes-ref no-such-ref:.github/homes.toml
expect_rc 2
expect_err 'cannot read homes source'
end_row

# --- 11. scope ---
mk scope
put src/home.txt 'HOMEMARK\n'
put src/a.test.txt 'HOMEMARK in a test\n'
put docs/x.txt 'HOMEMARK outside scope\n'
scope_homes() { # scope_homes SCOPE-ARRAY
  homes <<EOF
schema = 1
[[home]]
job = "h1"
home = "src/home.txt"
pattern = 'HOMEMAR[K]'
scope = $1
EOF
}
scope_homes '["src/**", "!**/*.test.*"]'
commit
begin "scope exclude and out-of-scope hits are ignored"
hc
expect_rc 0
end_row
scope_homes '["src/**"]'
begin "scope without the exclude sees the test file (control)"
hc
expect_rc 1
expect_out 'src/a.test.txt:1'
refute_out 'docs/x.txt'
end_row
put src/b.txt 'HOMEMARK real\n'
commit
scope_homes '["src/**", "!**/*.test.*"]'
begin "scope still flags an in-scope hit"
hc
expect_rc 1
expect_out 'src/b.txt:1'
refute_out 'a.test.txt'
refute_out 'docs/x.txt'
end_row

# --- 12. pattern injection ---
mk inject
put a.txt 'x; y\n'
put b.txt 'z\n'
commit
begin "a pattern is never run through a shell"
for pat in "x; touch $tmp/SENTINEL1" "z\$(touch $tmp/SENTINEL2)" "\`touch $tmp/SENTINEL3\`"; do
  homes <<EOF
schema = 1
[[home]]
job = "h1"
home = "a.txt"
pattern = '$pat'
EOF
  hc
  [ "$rc" -le 1 ] || note "pattern '$pat' exited $rc"
done
for s in SENTINEL1 SENTINEL2 SENTINEL3; do
  [ ! -e "$tmp/$s" ] && [ ! -e "$R/$s" ] || note "$s was created: a pattern ran through a shell"
done
end_row

if [ "$fails" -ne 0 ]; then echo "homes-check probe: $fails row(s) failed"; exit 1; fi
echo "homes-check probe: all rows passed"
