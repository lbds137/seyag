#!/bin/bash
# Hermetic fixture checks for TASK-512 in .github/workflows/claude-code-review.yml:
#  - Check the repository's Claude settings stages .github/review-excludes from the base branch
#    (regular file only; symlink/dir fail closed; PR working-tree edits do not leak).
#  - Filter the review diff applies exclude patterns, refuses protected and invalid patterns,
#    handles renames and C-quoted paths, leaves plain diffs untouched when no excludes exist,
#    and classifies unreadable blobs into unreadable-blob-only vs unreadable-blob-block.
#  - Both reviewer prompts document .review-context/diff-summary.txt, unreadable-blob-only, and
#    .github/review-excludes.
#  - Verify the review passed and Verify the dispatched verdict bind DIFF_OUTCOME and refuse
#    VERDICT: PASS when DIFF_OUTCOME=unreadable-blob-block.
# Usage: tests/review-workflow-diff-filter.probe.sh   (writes only in a temp dir)

set -uo pipefail
REPO="$(CDPATH="" cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
# shellcheck disable=SC2034 # read by tests/workflow-steps.sh
WF="$REPO/.github/workflows/claude-code-review.yml"
# shellcheck source=tests/workflow-steps.sh
. "$REPO/tests/workflow-steps.sh"

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

tmp=$(mktemp -d) || exit 1
trap 'rm -rf -- "$tmp"' EXIT

step_run claude-review "Check the repository's Claude settings" >"$tmp/check.sh" || exit 1
step_run claude-review "Filter the review diff" >"$tmp/filter.sh" || exit 1
step_run claude-review "Verify the review passed" >"$tmp/verify.sh" || exit 1
step_run claude-review "Verify the dispatched verdict" >"$tmp/dverify.sh" || exit 1

if [ -s "$tmp/filter.sh" ] && [ "$(step_field claude-review "Filter the review diff" id)" = "diff-filter" ]; then
  ok "S0: Filter the review diff step exists with id diff-filter"
else
  bad "S0: Filter the review diff step missing or wrong id"
fi

# --- 1. Base-branch staging of .github/review-excludes ------------------------
sn=0
stage_case() { # LABEL WANT_RC BASE_SETUP WORK_SETUP CHECK_CMD
  sn=$((sn + 1))
  local src="$tmp/ssrc$sn" work="$tmp/swork$sn" rc
  git init -q -b main "$src" || exit 1
  (
    cd "$src" || exit 1
    mkdir -p .claude
    echo '{}' >.claude/settings.json
    echo x >file
    eval "$3"
    git add -A -f
    git -c user.name=p -c user.email=p@example.invalid commit -qm fixture
  ) || exit 1
  git clone -q "$src" "$work" || exit 1
  if [ -n "$4" ]; then
    (cd "$work" && eval "$4") || exit 1
  fi
  (cd "$work" && BASE_REF=main DEFAULT_REF=main bash "$tmp/check.sh") >"$tmp/slog" 2>&1
  rc=$?
  [ "$rc" = 0 ] || rc=1
  if [ "$rc" = "$2" ] && (cd "$work" && eval "$5"); then
    ok "$1"
  else
    bad "$1 (rc=$rc, want=$2, log='$(cat "$tmp/slog")')"
  fi
}

stage_case "S1a: absent .github/review-excludes leaves staged file absent" 0 \
  ':' '' '[ ! -e .review-context/review-excludes ]'

stage_case "S1b: regular .github/review-excludes staged verbatim from base" 0 \
  'mkdir -p .github && printf "vendor/**\n" >.github/review-excludes' '' \
  '[ -f .review-context/review-excludes ] && [ "$(cat .review-context/review-excludes)" = "vendor/**" ]'

stage_case "S1c: PR working-tree edit to .github/review-excludes does not leak" 0 \
  'mkdir -p .github && printf "vendor/**\n" >.github/review-excludes' \
  'printf "src/**\n" >.github/review-excludes' \
  '[ "$(cat .review-context/review-excludes)" = "vendor/**" ]'

stage_case "S1d: symlink .github/review-excludes fails closed" 1 \
  'mkdir -p .github && ln -s ../file .github/review-excludes' '' \
  'grep -qF "not a regular file" "$tmp/slog"'

stage_case "S1e: directory .github/review-excludes fails closed" 1 \
  'mkdir -p .github/review-excludes && echo y >.github/review-excludes/a' '' \
  'grep -qF "not a regular file" "$tmp/slog"'

# --- 2. Diff filtering helper -------------------------------------------------
fn=0
run_filter() { # run_filter EXCL_CONTENT(or __NONE__) DIFF_FILE
  fn=$((fn + 1))
  fdir="$tmp/f$fn"
  mkdir -p "$fdir/.review-context"
  if [ "$1" != "__NONE__" ]; then
    printf '%s' "$1" >"$fdir/.review-context/review-excludes"
  fi
  cp "$2" "$fdir/.review-context/diff.patch"
  : >"$fdir/gh_output.txt"
  (cd "$fdir" && GITHUB_OUTPUT="$fdir/gh_output.txt" bash "$tmp/filter.sh") >"$fdir/log" 2>&1
  frc=$?
}

out_val() {
  sed -n "s/^$1=//p" "$fdir/gh_output.txt"
}

# Plain diff fixture
cat >"$tmp/plain.diff" <<'DIFF'
diff --git a/src/app.js b/src/app.js
index 1111111..2222222 100644
--- a/src/app.js
+++ b/src/app.js
@@ -1 +1 @@
-old
+new
DIFF

run_filter __NONE__ "$tmp/plain.diff"
if [ "$frc" = 0 ] \
  && cmp -s "$tmp/plain.diff" "$fdir/.review-context/diff.patch" \
  && [ "$(out_val outcome)" = "clean" ] \
  && [ "$(out_val excluded_count)" = "0" ] \
  && [ -f "$fdir/.review-context/excluded-files.txt" ] \
  && [ ! -s "$fdir/.review-context/excluded-files.txt" ] \
  && [ -f "$fdir/.review-context/diff-summary.txt" ] \
  && [ -f "$fdir/.review-context/diff-filter.json" ]; then
  ok "F1: no excludes keeps plain diff byte-identical, outcome=clean, excluded_count=0"
else
  bad "F1: frc=$frc outcome=$(out_val outcome) count=$(out_val excluded_count) log='$(cat "$fdir/log")'"
fi

# Exclude vendor/** and *.min.js while keeping src/app.js
cat >"$tmp/mixed.diff" <<'DIFF'
diff --git a/vendor/lib.js b/vendor/lib.js
index 1111111..2222222 100644
--- a/vendor/lib.js
+++ b/vendor/lib.js
@@ -1,2 +1,2 @@
-v1
+v2
 keep
diff --git a/dist/bundle.min.js b/dist/bundle.min.js
index 3333333..4444444 100644
--- a/dist/bundle.min.js
+++ b/dist/bundle.min.js
@@ -1 +1 @@
-min1
+min2
diff --git a/src/app.js b/src/app.js
index 5555555..6666666 100644
--- a/src/app.js
+++ b/src/app.js
@@ -1 +1 @@
-before
+after
DIFF

run_filter $'vendor/**\n*.min.js\n' "$tmp/mixed.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val outcome)" = "clean" ] \
  && [ "$(out_val excluded_count)" = "2" ] \
  && grep -qF '# [excluded by .github/review-excludes: 7 lines omitted]' "$fdir/.review-context/diff.patch" \
  && grep -qF '# [excluded by .github/review-excludes: 6 lines omitted]' "$fdir/.review-context/diff.patch" \
  && ! grep -qF '+v2' "$fdir/.review-context/diff.patch" \
  && ! grep -qF '+min2' "$fdir/.review-context/diff.patch" \
  && grep -qF '+after' "$fdir/.review-context/diff.patch" \
  && grep -qxF 'vendor/lib.js' "$fdir/.review-context/excluded-files.txt" \
  && grep -qxF 'dist/bundle.min.js' "$fdir/.review-context/excluded-files.txt"; then
  ok "F2: vendor/** and *.min.js omit matching sections and keep src/app.js"
else
  bad "F2: frc=$frc outcome=$(out_val outcome) count=$(out_val excluded_count) diff='$(cat "$fdir/.review-context/diff.patch")'"
fi

# Cross-boundary rename NOT excluded
cat >"$tmp/rename-cross.diff" <<'DIFF'
diff --git a/src/a.js b/vendor/a.js
similarity index 90%
rename from src/a.js
rename to vendor/a.js
index 1111111..2222222 100644
--- a/src/a.js
+++ b/vendor/a.js
@@ -1 +1 @@
-old
+new
DIFF

run_filter $'vendor/**\n' "$tmp/rename-cross.diff"
if [ "$frc" = 0 ] && [ "$(out_val excluded_count)" = "0" ] && grep -qF '+new' "$fdir/.review-context/diff.patch"; then
  ok "F3: cross-boundary rename src/a.js -> vendor/a.js is NOT excluded"
else
  bad "F3: frc=$frc count=$(out_val excluded_count) diff='$(cat "$fdir/.review-context/diff.patch")'"
fi

# Excluded-to-excluded rename IS excluded
cat >"$tmp/rename-in.diff" <<'DIFF'
diff --git a/vendor/old.js b/vendor/new.js
similarity index 90%
rename from vendor/old.js
rename to vendor/new.js
index 1111111..2222222 100644
--- a/vendor/old.js
+++ b/vendor/new.js
@@ -1 +1 @@
-old
+new
DIFF

run_filter $'vendor/**\n' "$tmp/rename-in.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val excluded_count)" = "2" ] \
  && ! grep -qF '+new' "$fdir/.review-context/diff.patch" \
  && grep -qF '[excluded by .github/review-excludes:' "$fdir/.review-context/diff.patch"; then
  ok "F4: excluded-to-excluded rename vendor/old.js -> vendor/new.js IS excluded"
else
  bad "F4: frc=$frc count=$(out_val excluded_count) diff='$(cat "$fdir/.review-context/diff.patch")'"
fi

# C-quoted rename path inside vendor/
cat >"$tmp/rename-quoted.diff" <<'DIFF'
diff --git "a/vendor/old name.js" "b/vendor/quoted name.js"
similarity index 100%
rename from "vendor/old name.js"
rename to "vendor/quoted name.js"
DIFF

run_filter $'vendor/**\n' "$tmp/rename-quoted.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val excluded_count)" = "2" ] \
  && grep -qxF 'vendor/quoted name.js' "$fdir/.review-context/excluded-files.txt" \
  && grep -qF '[excluded by .github/review-excludes:' "$fdir/.review-context/diff.patch"; then
  ok "F5: C-quoted rename path inside vendor/ is excluded and unquoted"
else
  bad "F5: frc=$frc count=$(out_val excluded_count) excl='$(cat "$fdir/.review-context/excluded-files.txt")' diff='$(cat "$fdir/.review-context/diff.patch")'"
fi

# swept: on a readable UTF-8 diff leaves it in diff.patch with outcome=clean
cat >"$tmp/swept-text.diff" <<'DIFF'
diff --git a/docs/notes.txt b/docs/notes.txt
index 1111111..2222222 100644
--- a/docs/notes.txt
+++ b/docs/notes.txt
@@ -1 +1 @@
-old note
+new note
DIFF

run_filter $'swept: docs/*.txt\n' "$tmp/swept-text.diff"
if [ "$frc" = 0 ] \
  && grep -qF '+new note' "$fdir/.review-context/diff.patch" \
  && [ "$(out_val excluded_count)" = "0" ] \
  && [ "$(out_val covered_unreadable_count)" = "0" ] \
  && [ "$(out_val outcome)" = "clean" ]; then
  ok "F6: swept: docs/*.txt on readable UTF-8 diff stays in diff.patch with outcome=clean"
else
  bad "F6: frc=$frc outcome=$(out_val outcome) excl=$(out_val excluded_count) cov=$(out_val covered_unreadable_count)"
fi

# Copy inside vendor/ IS excluded
cat >"$tmp/copy-in.diff" <<'DIFF'
diff --git a/vendor/a.js b/vendor/b.js
similarity index 90%
copy from vendor/a.js
copy to vendor/b.js
index 1111111..2222222 100644
--- a/vendor/a.js
+++ b/vendor/b.js
@@ -1 +1 @@
-old
+copied
DIFF

run_filter $'vendor/**\n' "$tmp/copy-in.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val excluded_count)" = "2" ] \
  && ! grep -qF '+copied' "$fdir/.review-context/diff.patch" \
  && grep -qF '[excluded by .github/review-excludes:' "$fdir/.review-context/diff.patch"; then
  ok "F7a: copy inside vendor/ (vendor/a.js -> vendor/b.js) IS excluded"
else
  bad "F7a: frc=$frc count=$(out_val excluded_count) diff='$(cat "$fdir/.review-context/diff.patch")'"
fi

# Cross-boundary copy NOT excluded
cat >"$tmp/copy-cross.diff" <<'DIFF'
diff --git a/src/a.js b/vendor/a.js
similarity index 90%
copy from src/a.js
copy to vendor/a.js
index 1111111..2222222 100644
--- a/src/a.js
+++ b/vendor/a.js
@@ -1 +1 @@
-old
+copied
DIFF

run_filter $'vendor/**\n' "$tmp/copy-cross.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val excluded_count)" = "0" ] \
  && grep -qF '+copied' "$fdir/.review-context/diff.patch"; then
  ok "F7b: cross-boundary copy src/a.js -> vendor/a.js is NOT excluded"
else
  bad "F7b: frc=$frc count=$(out_val excluded_count) diff='$(cat "$fdir/.review-context/diff.patch")'"
fi

# Mode-only section inside vendor/ IS excluded
cat >"$tmp/mode-only.diff" <<'DIFF'
diff --git a/vendor/run.sh b/vendor/run.sh
old mode 100644
new mode 100755
DIFF

run_filter $'vendor/**\n' "$tmp/mode-only.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val excluded_count)" = "1" ] \
  && ! grep -qF 'old mode 100644' "$fdir/.review-context/diff.patch" \
  && grep -qF '[excluded by .github/review-excludes:' "$fdir/.review-context/diff.patch"; then
  ok "F8: mode-only section inside vendor/ IS excluded"
else
  bad "F8: frc=$frc count=$(out_val excluded_count) diff='$(cat "$fdir/.review-context/diff.patch")'"
fi

# --- 3. Protected-path refusal ------------------------------------------------
for pat in \
  '.github/workflows/*' \
  '.github/workflows/claude-code-review.yml' \
  '*.yml' \
  '**/*.yml' \
  '.github/review-excludes' \
  '.github/homes.toml' \
  '.github/required-statuses' \
  '.github/change-class.toml' \
  '.github/**' \
  '.claude/**' \
  'CLAUDE.md' \
  '*' \
  '**' \
  'swept: .github/workflows/ci.yml' \
  'swept: .github/review-excludes'; do
  run_filter "${pat}"$'\n' "$tmp/plain.diff"
  if [ "$frc" != 0 ] && grep -qF "matches protected" "$fdir/log"; then
    ok "P-refuse: '$pat' rejected"
  else
    bad "P-refuse: '$pat' not rejected (frc=$frc, log='$(cat "$fdir/log")')"
  fi
done

# Valid scoped pattern passes and leaves .github/workflows/ci.yml untouched
cat >"$tmp/scoped.diff" <<'DIFF'
diff --git a/vendor/sub/a.yml b/vendor/sub/a.yml
index 1111111..2222222 100644
--- a/vendor/sub/a.yml
+++ b/vendor/sub/a.yml
@@ -1 +1 @@
-a: 1
+a: 2
diff --git a/.github/workflows/ci.yml b/.github/workflows/ci.yml
index 3333333..4444444 100644
--- a/.github/workflows/ci.yml
+++ b/.github/workflows/ci.yml
@@ -1 +1 @@
-run: old
+run: new
DIFF

run_filter $'vendor/**/*.yml\n' "$tmp/scoped.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val excluded_count)" = "1" ] \
  && grep -qxF 'vendor/sub/a.yml' "$fdir/.review-context/excluded-files.txt" \
  && ! grep -qF '+a: 2' "$fdir/.review-context/diff.patch" \
  && grep -qF '+run: new' "$fdir/.review-context/diff.patch"; then
  ok "P-allow: vendor/**/*.yml passes and keeps .github/workflows/ci.yml intact"
else
  bad "P-allow: frc=$frc count=$(out_val excluded_count) log='$(cat "$fdir/log")'"
fi

# Filter-time protected-path normalization refuses traversal under an excluded prefix
cat >"$tmp/traversal.diff" <<'DIFF'
diff --git a/vendor/../.github/workflows/ci.yml b/vendor/../.github/workflows/ci.yml
index 1111111..2222222 100644
--- a/vendor/../.github/workflows/ci.yml
+++ b/vendor/../.github/workflows/ci.yml
@@ -1 +1 @@
-run: ok
+run: evil
DIFF

run_filter $'vendor/**\n' "$tmp/traversal.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val excluded_count)" = "0" ] \
  && grep -qF '+run: evil' "$fdir/.review-context/diff.patch"; then
  ok "P-filter-layer: vendor/../.github/workflows/ci.yml is not excluded under vendor/**"
else
  bad "P-filter-layer: frc=$frc count=$(out_val excluded_count) diff='$(cat "$fdir/.review-context/diff.patch")'"
fi

# Invalid patterns fail closed
for pat in '../escape' '/abs/path' 'swept:' 'vendor\bad' 'a**b' 'vendor/a**b.js' 'vendor/[a-z].js' 'vendor/[[:alpha:]].js' 'vendor/'; do
  run_filter "${pat}"$'\n' "$tmp/plain.diff"
  if [ "$frc" != 0 ]; then
    ok "I-refuse: invalid pattern '$pat' rejected"
  else
    bad "I-refuse: invalid pattern '$pat' accepted"
  fi
done

# --- 4. unreadable-blob-only vs unreadable-blob-block -------------------------
cat >"$tmp/bin-vendor.diff" <<'DIFF'
diff --git a/vendor/x.bin b/vendor/x.bin
index 1111111..2222222 100644
Binary files a/vendor/x.bin and b/vendor/x.bin differ
DIFF

run_filter $'vendor/**\n' "$tmp/bin-vendor.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val outcome)" = "unreadable-blob-only" ] \
  && [ "$(out_val covered_unreadable_count)" = "1" ] \
  && [ "$(out_val uncovered_unreadable_count)" = "0" ] \
  && grep -qF '[excluded by .github/review-excludes:' "$fdir/.review-context/diff.patch"; then
  ok "U1: excluded binary blob produces outcome=unreadable-blob-only"
else
  bad "U1: frc=$frc outcome=$(out_val outcome) cov=$(out_val covered_unreadable_count) uncov=$(out_val uncovered_unreadable_count)"
fi

cat >"$tmp/bin-swept.diff" <<'DIFF'
diff --git a/assets/logo.png b/assets/logo.png
index 1111111..2222222 100644
Binary files a/assets/logo.png and b/assets/logo.png differ
DIFF

run_filter $'swept: assets/*.png\n' "$tmp/bin-swept.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val outcome)" = "unreadable-blob-only" ] \
  && [ "$(out_val covered_unreadable_count)" = "1" ] \
  && [ "$(out_val uncovered_unreadable_count)" = "0" ] \
  && grep -qF 'Binary files a/assets/logo.png and b/assets/logo.png differ' "$fdir/.review-context/diff.patch" \
  && grep -qF 'assets/logo.png' "$fdir/.review-context/diff-summary.txt"; then
  ok "U2: swept binary blob produces outcome=unreadable-blob-only and keeps diff entry"
else
  bad "U2: frc=$frc outcome=$(out_val outcome) summary='$(cat "$fdir/.review-context/diff-summary.txt")'"
fi

cat >"$tmp/bin-uncovered.diff" <<'DIFF'
diff --git a/src/raw.bin b/src/raw.bin
index 1111111..2222222 100644
Binary files a/src/raw.bin and b/src/raw.bin differ
DIFF

run_filter __NONE__ "$tmp/bin-uncovered.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val outcome)" = "unreadable-blob-block" ] \
  && [ "$(out_val uncovered_unreadable_count)" = "1" ] \
  && grep -qF 'src/raw.bin' "$fdir/.review-context/diff-summary.txt"; then
  ok "U3: uncovered binary blob produces outcome=unreadable-blob-block"
else
  bad "U3: frc=$frc outcome=$(out_val outcome) uncov=$(out_val uncovered_unreadable_count)"
fi

# NUL byte in non-excluded text section
printf 'diff --git a/src/nul.txt b/src/nul.txt\n--- a/src/nul.txt\n+++ b/src/nul.txt\n@@ -1 +1 @@\n+a\x00b\n' >"$tmp/nul.diff"
run_filter __NONE__ "$tmp/nul.diff"
if [ "$frc" = 0 ] && [ "$(out_val outcome)" = "unreadable-blob-block" ]; then
  ok "U4a: NUL byte in non-excluded section produces outcome=unreadable-blob-block"
else
  bad "U4a: frc=$frc outcome=$(out_val outcome)"
fi

# Invalid UTF-8 in non-excluded text section
printf 'diff --git a/src/bad.txt b/src/bad.txt\n--- a/src/bad.txt\n+++ b/src/bad.txt\n@@ -1 +1 @@\n+\xff\xfe\n' >"$tmp/badutf8.diff"
run_filter __NONE__ "$tmp/badutf8.diff"
if [ "$frc" = 0 ] && [ "$(out_val outcome)" = "unreadable-blob-block" ]; then
  ok "U4b: invalid UTF-8 in non-excluded section produces outcome=unreadable-blob-block"
else
  bad "U4b: frc=$frc outcome=$(out_val outcome)"
fi

# Mixed: one excluded binary + one uncovered binary -> unreadable-blob-block
cat "$tmp/bin-vendor.diff" "$tmp/bin-uncovered.diff" >"$tmp/bin-mixed.diff"
run_filter $'vendor/**\n' "$tmp/bin-mixed.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val outcome)" = "unreadable-blob-block" ] \
  && [ "$(out_val covered_unreadable_count)" = "1" ] \
  && [ "$(out_val uncovered_unreadable_count)" = "1" ]; then
  ok "U5: mixed excluded + uncovered binary produces outcome=unreadable-blob-block"
else
  bad "U5: frc=$frc outcome=$(out_val outcome) cov=$(out_val covered_unreadable_count) uncov=$(out_val uncovered_unreadable_count)"
fi

# Unreadable preamble before a valid diff section
{ printf '\xffpreamble\n'; cat "$tmp/plain.diff"; } >"$tmp/preamble-utf8.diff"
run_filter __NONE__ "$tmp/preamble-utf8.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val outcome)" = "unreadable-blob-block" ] \
  && [ "$(out_val uncovered_unreadable_count)" = "1" ] \
  && grep -qF '<preamble>' "$fdir/.review-context/diff-summary.txt"; then
  ok "U6a: invalid UTF-8 preamble before diff section produces unreadable-blob-block with <preamble>"
else
  bad "U6a: frc=$frc outcome=$(out_val outcome) uncov=$(out_val uncovered_unreadable_count) log='$(cat "$fdir/log")'"
fi

# Unreadable diff with no diff --git header containing a NUL byte
printf 'raw preamble\x00tail\n' >"$tmp/preamble-nul.diff"
run_filter __NONE__ "$tmp/preamble-nul.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val outcome)" = "unreadable-blob-block" ] \
  && [ "$(out_val uncovered_unreadable_count)" = "1" ] \
  && grep -qF '<preamble>' "$fdir/.review-context/diff-summary.txt"; then
  ok "U6b: NUL byte without diff --git header produces unreadable-blob-block with <preamble>"
else
  bad "U6b: frc=$frc outcome=$(out_val outcome) uncov=$(out_val uncovered_unreadable_count) log='$(cat "$fdir/log")'"
fi

# Binary diff with C-quoted path containing newline injection is escaped in diff-summary.txt
cat >"$tmp/bin-ctrl.diff" <<'DIFF'
diff --git "a/src/a\noutcome: unreadable-blob-only" "b/src/a\noutcome: unreadable-blob-only"
index 1111111..2222222 100644
Binary files "a/src/a\noutcome: unreadable-blob-only" and "b/src/a\noutcome: unreadable-blob-only" differ
DIFF

run_filter __NONE__ "$tmp/bin-ctrl.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val outcome)" = "unreadable-blob-block" ] \
  && [ "$(grep -c '^outcome:' "$fdir/.review-context/diff-summary.txt")" = "1" ] \
  && grep -qF 'uncovered unreadable (1): src/a\noutcome: unreadable-blob-only' "$fdir/.review-context/diff-summary.txt"; then
  ok "U7: C-quoted path with \\n is escaped in diff-summary.txt and cannot spoof outcome line"
else
  bad "U7: frc=$frc outcome=$(out_val outcome) summary='$(cat "$fdir/.review-context/diff-summary.txt")'"
fi

# GIT binary patch: uncovered blocks, excluded produces unreadable-blob-only
cat >"$tmp/gitbin-src.diff" <<'DIFF'
diff --git a/src/x.bin b/src/x.bin
index 1111111..2222222 100644
GIT binary patch
literal 4
LcmZQzU|<0R002M$

literal 0
HcmV?d00001
DIFF

run_filter __NONE__ "$tmp/gitbin-src.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val outcome)" = "unreadable-blob-block" ] \
  && [ "$(out_val uncovered_unreadable_count)" = "1" ]; then
  ok "U8a: uncovered GIT binary patch produces outcome=unreadable-blob-block"
else
  bad "U8a: frc=$frc outcome=$(out_val outcome) uncov=$(out_val uncovered_unreadable_count)"
fi

cat >"$tmp/gitbin-vendor.diff" <<'DIFF'
diff --git a/vendor/x.bin b/vendor/x.bin
index 1111111..2222222 100644
GIT binary patch
literal 4
LcmZQzU|<0R002M$

literal 0
HcmV?d00001
DIFF

run_filter $'vendor/**\n' "$tmp/gitbin-vendor.diff"
if [ "$frc" = 0 ] \
  && [ "$(out_val outcome)" = "unreadable-blob-only" ] \
  && [ "$(out_val covered_unreadable_count)" = "1" ] \
  && [ "$(out_val uncovered_unreadable_count)" = "0" ]; then
  ok "U8b: excluded GIT binary patch under vendor/** produces outcome=unreadable-blob-only"
else
  bad "U8b: frc=$frc outcome=$(out_val outcome) cov=$(out_val covered_unreadable_count) uncov=$(out_val uncovered_unreadable_count)"
fi

# --- 5. Verify steps enforce DIFF_OUTCOME -------------------------------------
SHA="0123456789abcdef0123456789abcdef01234567"
for vstep in "Verify the review passed" "Verify the dispatched verdict"; do
  if grep -qxF 'DIFF_OUTCOME: ${{ steps.diff-filter.outputs.outcome }}' <<<"$(step_env claude-review "$vstep")"; then
    ok "V-env ($vstep): declares DIFF_OUTCOME"
  else
    bad "V-env ($vstep): missing DIFF_OUTCOME in env"
  fi
done

mkdir -p "$tmp/vbin"
cat >"$tmp/vbin/gh" <<'STUB'
#!/bin/bash
printf '%s\n' "$PROBE_COMMENTS"
STUB
chmod +x "$tmp/vbin/gh"

run_verify() { # SCRIPT EXTRA_ENV VERDICT_LINE WANT_RC NEEDLE LABEL
  local script="$1" outcome="$2" vline="$3" want="$4" needle="$5" label="$6"
  local marks="$tmp/marks-$label" body="review body"$'\n'"$vline"
  rm -rf "$marks" && mkdir -p "$marks"
  printf '%s\n' "$body" >"$marks/approved.md"
  local json
  json=$(jq -n --arg body "$body" '[[{"user":{"login":"claude[bot]"},"created_at":"2027-01-01T00:00:01Z","body":$body}]]')
  env PATH="$tmp/vbin:$PATH" PROBE_COMMENTS="$json" \
    GH_TOKEN=t ROUTE="${VERIFY_ROUTE:-normal}" REASON='' MODE="${VERIFY_MODE:-}" \
    SINCE="2027-01-01T00:00:00Z" SHA="$SHA" MARKS="$marks" \
    COMMENTS="repos/o/r/issues/1/comments" GITHUB_OUTPUT="$tmp/vout" \
    DIFF_OUTCOME="$outcome" \
    bash "$script" >"$tmp/vlog" 2>&1
  local rc=$?
  [ "$rc" = 0 ] || rc=1
  if [ "$rc" = "$want" ] && grep -qF "$needle" "$tmp/vlog"; then
    ok "$label"
  else
    bad "$label (rc=$rc, want=$want, log='$(cat "$tmp/vlog")')"
  fi
}

run_verify "$tmp/verify.sh" "unreadable-blob-only" "VERDICT: PASS $SHA" 0 "Review of $SHA passed." "V1a"
run_verify "$tmp/verify.sh" "unreadable-blob-only" "VERDICT: BLOCK $SHA" 1 "critical, high or medium" "V1b"
run_verify "$tmp/verify.sh" "unreadable-blob-block" "VERDICT: PASS $SHA" 1 "unreadable blob" "V1c"
run_verify "$tmp/verify.sh" "" "VERDICT: PASS $SHA" 1 "Unexpected or missing diff-filter outcome" "V1d"
VERIFY_ROUTE=main-copy VERIFY_MODE=merge \
  run_verify "$tmp/verify.sh" "" "VERDICT: PASS $SHA" 0 "Review of $SHA passed." "V1e"
run_verify "$tmp/dverify.sh" "unreadable-blob-only" "VERDICT: PASS $SHA" 0 "Dispatched review of $SHA passed." "V2a"
run_verify "$tmp/dverify.sh" "unreadable-blob-only" "VERDICT: BLOCK $SHA" 1 "critical, high or medium" "V2b"
run_verify "$tmp/dverify.sh" "unreadable-blob-block" "VERDICT: PASS $SHA" 1 "unreadable blob" "V2c"
run_verify "$tmp/dverify.sh" "" "VERDICT: PASS $SHA" 1 "Unexpected or missing diff-filter outcome" "V2d"

# --- 6. Prompt parity ---------------------------------------------------------
for lane_step in "Run Claude Code Review" "Run Claude Code Review (z.ai fallback lane)"; do
  block=$(step_block claude-review "$lane_step")
  for needle in '.review-context/diff-summary.txt' 'unreadable-blob-only' '.github/review-excludes'; do
    if grep -qF -- "$needle" <<<"$block"; then
      ok "PR ($lane_step): contains '$needle'"
    else
      bad "PR ($lane_step): missing '$needle'"
    fi
  done
done

[ "$fail" = 0 ] && echo "review-workflow-diff-filter: all checks passed"
exit "$fail"
