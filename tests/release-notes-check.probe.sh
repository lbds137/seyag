#!/bin/bash
# Fixture check for tests/release-notes-check.sh. Each row builds an offline repo
# in $T: release 0.1.0 (PR 10), a follow-up on PR 10 (README), code commit A
# (PR 11), a backlog-only commit (PR 99), code commit B (PR 12), release 0.2.0
# (PR 13). The PR lookup is a stub reading a map file (sha<TAB>pr rows; a row
# sha<TAB>FAIL makes the stub exit 3; a row sha<TAB>LAG:n makes the first lookup of
# that sha print nothing and later lookups print n). Each row asserts rc AND output text.
# Usage: tests/release-notes-check.probe.sh   (from anywhere)

set -uo pipefail
export SYG_RELEASE_NOTES_RETRY_S=0
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO/tests/release-notes-check.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

mkdir -p "$T/nohooks"
STUB="$T/stub.sh"
cat > "$STUB" <<'EOF'
#!/bin/bash
# Stub PR lookup. $1: map file (sha<TAB>pr rows); $2: commit sha.
map=$1; sha=$2
if awk -F'\t' -v s="$sha" '$1 == s && $2 == "FAIL" { hit = 1 } END { exit !hit }' "$map"; then
  echo "stub: lookup failed for $sha" >&2
  exit 3
fi
lag=$(awk -F'\t' -v s="$sha" '$1 == s && $2 ~ /^LAG:/ { sub(/^LAG:/, "", $2); print $2; exit }' "$map")
if [ -n "$lag" ]; then
  if [ ! -e "$map.lag.$sha" ]; then
    : > "$map.lag.$sha"
    exit 0
  fi
  echo "$lag"
  exit 0
fi
awk -F'\t' -v s="$sha" '$1 == s && $2 != "" { print $2 }' "$map"
EOF
chmod +x "$STUB"

pjson() { printf '{\n  "name": "seyag",\n  "version": "%s"\n}\n' "$2" > "$1/plugins/seyag/.claude-plugin/plugin.json"; }
commit() { git -C "$1" add -A && git -C "$1" commit -q -m "$2"; }

# write_cl FILE ITEM...: a changelog whose newest section (0.2.0) holds ITEMs.
write_cl() {
  local f=$1; shift
  {
    printf '# Changelog\n\n## 0.2.0 - 2026-11-30\n\n### Features\n'
    printf '%s\n' "$@"
    printf '\n## 0.1.0 - 2026-11-29\n\n### Features\n- **old:** earlier change (#10)\n'
  } > "$f"
}

# mkfix NAME CHANGELOG [backlog-src] [release-src] [extra-path]: builds the fixture
# repo $T/NAME and sets SHA_P, SHA_F, SHA_A, SHA_BL, SHA_B, SHA_V (and SHA_X when an
# extra-path commit is made, between B and the release; empty otherwise).
mkfix() {
  local d="$T/$1"
  SHA_X=""
  mkdir -p "$d/plugins/seyag/.claude-plugin" "$d/src"
  git init -q "$d"
  git -C "$d" config user.name "Fixture Bot"
  git -C "$d" config user.email fixture@example.invalid
  git -C "$d" config commit.gpgsign false
  git -C "$d" config core.hooksPath "$T/nohooks"
  pjson "$d" 0.1.0
  printf '# Changelog\n\n## 0.1.0 - 2026-11-29\n\n### Features\n- **old:** earlier change (#10)\n' > "$d/CHANGELOG.md"
  commit "$d" "release 0.1.0"; SHA_P=$(git -C "$d" rev-parse HEAD)
  printf 'readme\n' > "$d/README.md"
  commit "$d" "docs: readme follow-up"; SHA_F=$(git -C "$d" rev-parse HEAD)
  printf 'a\n' > "$d/src/x"
  commit "$d" "feat: a"; SHA_A=$(git -C "$d" rev-parse HEAD)
  mkdir -p "$d/backlog"; printf 'x\n' > "$d/backlog/x.md"
  if [ "${3:-}" = 1 ]; then printf 'y\n' > "$d/src/y"; fi
  commit "$d" "backlog: x"; SHA_BL=$(git -C "$d" rev-parse HEAD)
  printf 'b\n' > "$d/src/w"
  commit "$d" "feat: b"; SHA_B=$(git -C "$d" rev-parse HEAD)
  if [ -n "${5:-}" ]; then
    printf 'n\n' > "$d/$5"
    commit "$d" "chore: extra path"; SHA_X=$(git -C "$d" rev-parse HEAD)
  fi
  cp "$2" "$d/CHANGELOG.md"
  pjson "$d" 0.2.0
  if [ "${4:-}" = 1 ]; then printf 'z\n' > "$d/src/z"; fi
  commit "$d" "release 0.2.0"; SHA_V=$(git -C "$d" rev-parse HEAD)
}

# write_map FILE [A_PR=11] [B_FAIL]: the stub's map for the current SHA_* values.
write_map() {
  {
    printf '%s\t10\n' "$SHA_P" "$SHA_F"
    printf '%s\t%s\n' "$SHA_A" "${2-11}"
    printf '%s\t99\n' "$SHA_BL"
    printf '%s\t12\n' "$SHA_B"
    printf '%s\t13\n' "$SHA_V"
    if [ -n "${3:-}" ]; then printf '%s\t%s\n' "$SHA_B" "$3"; fi
    if [ -n "${SHA_X:-}" ]; then printf '%s\t14\n' "$SHA_X"; fi
  } > "$1"
}

# run_rn DIR MAP ARGS...: runs the script from DIR; sets RC and OUT.
run_rn() {
  OUT=$(cd "$1" && SYG_RELEASE_NOTES_PR_CMD="$STUB $2" bash "$SCRIPT" "${@:3}" 2>&1)
  RC=$?
}

# check LABEL WANT_RC TEXT: rc must equal WANT_RC and OUT must hold TEXT (fixed string).
check() {
  local label=$1 want=$2 text=$3
  if [ "$RC" -ne "$want" ]; then bad "$label: rc=$RC want $want: $OUT"; return; fi
  if [ -n "$text" ] && ! grep -qF -- "$text" <<< "$OUT"; then
    bad "$label: output lacks '$text': $OUT"; return
  fi
  ok "$label"
}

# Changelog variants (newest section items).
CL_ALL="$T/cl-all.md"; CL_ONLY11="$T/cl-11.md"; CL_BOTH="$T/cl-both.md"
CL_BOUNDARY="$T/cl-boundary.md"; CL_PROSE="$T/cl-prose.md"; CL_13="$T/cl-13.md"
write_cl "$CL_ALL" '- **alpha:** first change (#11)' '- **beta:** second change (TASK-1) (#12)'
write_cl "$CL_ONLY11" '- **alpha:** first change (#11)'
write_cl "$CL_BOTH" '- **both:** combined change (#11, #12)'
write_cl "$CL_BOUNDARY" '- **big:** section change (#120)' '- **alpha:** first change (#11)'
write_cl "$CL_PROSE" '- **alpha:** first change (#11)' '- **prose:** see #12 for context (#11)'
write_cl "$CL_13" '- **alpha:** first change (#11)' '- **beta:** second change (TASK-1) (#12)' '- **gamma:** release change (#13)'

# Row 1: every PR cited (TASK-1 item cites #12), follow-up/backlog/release exempt or excluded.
mkfix r1 "$CL_ALL"; write_map "$T/r1.map"
R1_V=$SHA_V
R1_A=$SHA_A
run_rn "$T/r1" "$T/r1.map"
check "row 1: section cites (#11) and (TASK-1) (#12) passes" 0 "0.2.0 notes cite every PR merged since 0.1.0 (3 code commits, 2 PRs)"
if grep -Eq '#(10|13)([^0-9]|$)' <<< "$OUT"; then
  bad "row 5: row 1 output names #10 or #13: $OUT"
else
  ok "row 5: PR 10 (previous release follow-up) and PR 13 (release) uncited, rc 0 (excluded)"
fi

# Row 2: only #11 cited, so #12 is missing.
mkfix r2 "$CL_ONLY11"; write_map "$T/r2.map"
run_rn "$T/r2" "$T/r2.map"
check "row 2: cites only #11 fails naming #12" 1 "0.2.0 notes miss #12 ("

# Row 3: combined parenthetical cites both.
mkfix r3 "$CL_BOTH"; write_map "$T/r3.map"
run_rn "$T/r3" "$T/r3.map"
check "row 3: combined (#11, #12) passes" 0 "notes cite every PR"

# Row 4: positive control. The backlog-only commit also touches src/y, so PR 99 is required.
mkfix r4 "$CL_ALL" 1; write_map "$T/r4.map"
run_rn "$T/r4" "$T/r4.map"
check "row 4: backlog commit touching src/y needs PR 99 (AC2 control)" 1 "0.2.0 notes miss #99 ("

# Row 6: boundary. #120 is not #12; prose #12 outside the closing parenthetical is not a cite.
mkfix r6a "$CL_BOUNDARY"; write_map "$T/r6a.map"
run_rn "$T/r6a" "$T/r6a.map"
check "row 6a: (#120) does not cite #12" 1 "0.2.0 notes miss #12 ("
mkfix r6b "$CL_PROSE"; write_map "$T/r6b.map"
run_rn "$T/r6b" "$T/r6b.map"
check "row 6b: prose 'see #12' does not cite #12" 1 "0.2.0 notes miss #12 ("

# Row 7: a code commit with an empty PR lookup.
mkfix r7 "$CL_ALL"; write_map "$T/r7.map" ""
short_a=$(git -C "$T/r7" log -1 --format=%h "$SHA_A")
run_rn "$T/r7" "$T/r7.map"
check "row 7: code commit with no PR fails" 1 "0.2.0 range has $short_a with no PR (feat: a)"

# Row 8: the lookup fails for a range commit, so the script exits 2.
mkfix r8 "$CL_ALL"; write_map "$T/r8.map" 11 FAIL
run_rn "$T/r8" "$T/r8.map"
check "row 8: lookup failure exits 2 naming the sha" 2 "PR lookup failed for $SHA_B"

# Row 9: --base at commit B (version 0.1.0) runs the check; --base at release V skips.
mkfix r9 "$CL_ALL"; write_map "$T/r9.map"
run_rn "$T/r9" "$T/r9.map" --base "$SHA_B"
check "row 9a: --base at commit B (0.1.0 != 0.2.0) runs the check" 0 "notes cite every PR"
run_rn "$T/r9" "$T/r9.map" --base "$SHA_V"
check "row 9b: --base at release V skips as not a release" 0 "not a release (version 0.2.0 unchanged since $SHA_V); skipping"

# Row 10a: the release commit touches src/z, so it is not exempt by path; its PR 13 is
# not excluded (only the previous release's PR is), so it must be cited.
mkfix r10a "$CL_ALL" 0 1; write_map "$T/r10a.map"
run_rn "$T/r10a" "$T/r10a.map"
check "row 10a: release commit touching src/z, PR 13 uncited, fails naming #13" 1 "0.2.0 notes miss #13 ("
# Row 10b: the same with the release notes citing (#13) passes.
mkfix r10b "$CL_13" 0 1; write_map "$T/r10b.map"
run_rn "$T/r10b" "$T/r10b.map"
check "row 10b: release commit touching src/z, PR 13 cited, passes" 0 "(4 code commits, 3 PRs)"

# Row 11: release commit exempt by path (CHANGELOG.md and plugin.json only).
mkfix r11 "$CL_ALL"; write_map "$T/r11.map"
run_rn "$T/r11" "$T/r11.map"
check "row 11: release commit (CHANGELOG+plugin.json only) passes" 0 "notes cite every PR"

# Row 12: literal exemption. CHANGELOGxmd is not CHANGELOG.md, so its commit needs PR 14.
mkfix r12 "$CL_ALL" 0 0 CHANGELOGxmd; write_map "$T/r12.map"
run_rn "$T/r12" "$T/r12.map"
check "row 12: CHANGELOGxmd is not exempt (literal match), PR 14 uncited fails" 1 "0.2.0 notes miss #14 ("

# Row 13: ancestry. The previous release's setter (0.1.5) is on a side branch that
# is not an ancestor of the newest release. The side is merged (-s ours, keeping the
# newest tree) into HEAD so the setter search, which walks from HEAD, can find it.
mkfix r13 "$CL_ALL"
git -C "$T/r13" checkout -q -b side "$SHA_P"
pjson "$T/r13" 0.1.5
commit "$T/r13" "release 0.1.5"
git -C "$T/r13" checkout -q --detach "$SHA_V"
git -C "$T/r13" merge -q -s ours --no-edit side >/dev/null
CL_ANC="$T/cl-anc.md"
printf '# Changelog\n\n## 0.2.0 - 2026-11-30\n\n### Features\n- **alpha:** first change (#11)\n\n## 0.1.5 - 2026-11-29\n\n### Features\n- **side:** side change (#15)\n' > "$CL_ANC"
write_map "$T/r13.map"
run_rn "$T/r13" "$T/r13.map" --changelog "$CL_ANC"
check "row 13: previous release not an ancestor of the newest exits 2" 2 "is not an ancestor of"

# Row 14: the newest changelog heading must match the work tree's plugin.json.
CL_MISMATCH="$T/cl-mismatch.md"
printf '# Changelog\n\n## 0.3.0 - 2026-12-01\n\n### Features\n- **alpha:** first change (#11)\n\n## 0.1.0 - 2026-11-29\n\n### Features\n- **old:** earlier change (#10)\n' > "$CL_MISMATCH"
run_rn "$T/r1" "$T/r1.map" --changelog "$CL_MISMATCH"
check "row 14: newest heading 0.3.0 vs plugin.json 0.2.0 exits 2" 2 "does not match plugin.json version 0.2.0"

# Row 15: range end. On a --base run the range runs through HEAD, so a commit after the
# version-bump commit is checked; without --base it ends at the bump commit and is excluded.
mkfix r15 "$CL_ALL"; write_map "$T/r15.map"
printf 'p\n' > "$T/r15/src/post"; commit "$T/r15" "fix: after bump"; SHA_POST=$(git -C "$T/r15" rev-parse HEAD)
printf '%s\t13\n' "$SHA_POST" >> "$T/r15.map"
run_rn "$T/r15" "$T/r15.map" --base "$SHA_B"
check "row 15a: --base run checks a commit after the bump through HEAD, PR 13 uncited fails" 1 "0.2.0 notes miss #13 ("
run_rn "$T/r15" "$T/r15.map"
check "row 15b: no --base ends at the bump commit, so the post-bump commit is excluded" 0 "notes cite every PR"
mkfix r15c "$CL_13"; write_map "$T/r15c.map"
printf 'p\n' > "$T/r15c/src/post"; commit "$T/r15c" "fix: after bump"; SHA_POST=$(git -C "$T/r15c" rev-parse HEAD)
printf '%s\t13\n' "$SHA_POST" >> "$T/r15c.map"
run_rn "$T/r15c" "$T/r15c.map" --base "$SHA_B"
check "row 15c: --base run with PR 13 cited passes" 0 "(4 code commits, 3 PRs)"

# Row 16: a non-release --base run skips before the heading check, so the mismatched
# 0.3.0 heading does not fail it (row 14 without --base still exits 2).
run_rn "$T/r1" "$T/r1.map" --changelog "$CL_MISMATCH" --base "$R1_V"
check "row 16: --base run with version unchanged skips before the heading check" 0 "not a release (version 0.2.0 unchanged since"

# Row 17: two PRs on one commit. Any cited PR satisfies the commit; each uncited PR is
# named once even when several commits carry it.
CL_16="$T/cl-16.md"; write_cl "$CL_16" '- **alpha:** first change (#11)' '- **delta:** other change (#16)'
mkfix r17a "$CL_16"; write_map "$T/r17a.map" 11 16
run_rn "$T/r17a" "$T/r17a.map"
check "row 17a: commit with PRs 12 and 16 passes when 16 is cited (any-of)" 0 "notes cite every PR"
mkfix r17b "$CL_ONLY11"; write_map "$T/r17b.map" 12 16
run_rn "$T/r17b" "$T/r17b.map"
c12=$(grep -cF "notes miss #12 (" <<< "$OUT"); c16=$(grep -cF "notes miss #16 (" <<< "$OUT")
if [ "$RC" -ne 1 ]; then bad "row 17b: rc=$RC want 1: $OUT"
elif [ "$c12" -ne 1 ] || [ "$c16" -ne 1 ]; then bad "row 17b: miss #12 x$c12, miss #16 x$c16, want 1 each: $OUT"
else ok "row 17b: PRs 12 and 16 uncited, each named once (MISSED dedupe)"; fi

# Row 19: a synthetic merge commit in the range (the CI pull_request checkout shape). Its
# own diff prints no paths, so it is exempt; the side commit it brings in is checked.
mkfix r19 "$CL_ALL"; write_map "$T/r19.map"
git -C "$T/r19" checkout -q -b side "$SHA_B"
printf 's\n' > "$T/r19/src/side"; commit "$T/r19" "feat: side"; SHA_S=$(git -C "$T/r19" rev-parse HEAD)
git -C "$T/r19" checkout -q --detach "$SHA_V"
git -C "$T/r19" merge -q --no-ff --no-edit side
printf '%s\t11\n' "$SHA_S" >> "$T/r19.map"
# Row 19a: a merge-commit HEAD with a stale --base sha (a release merged under an
# open PR). The fixture builds CI's geometry (HEAD^1 is the base tip, HEAD^2 the PR
# head; the stale pin $BASE is an ancestor of HEAD^1, not the tip itself), so the
# skip compares the PR head (HEAD^2) against the parents' merge base rather than
# against $BASE.
run_rn "$T/r19" "$T/r19.map" --base "$SHA_B"
check "row 19a: stale-base merge-ref checkout (equal versions) skips as not a release" 0 "not a release (version 0.1.0 unchanged from merge base"

# Row 19b: a PR that bumps the version (head parent differs from the parents' merge base)
# is still audited through the merge-ref shape; the merge commit itself stays exempt by shape.
mkfix r19b "$CL_ALL"; write_map "$T/r19b.map"
git -C "$T/r19b" checkout -q -b side2 "$SHA_B"
pjson "$T/r19b" 0.2.0
cp "$CL_ALL" "$T/r19b/CHANGELOG.md"
commit "$T/r19b" "release: version bump on the PR branch"
git -C "$T/r19b" checkout -q --detach "$SHA_B"
git -C "$T/r19b" merge -q --no-ff --no-edit side2
run_rn "$T/r19b" "$T/r19b.map" --base "$SHA_B"
check "row 19b: release-PR merge-ref shape (head bumps version) audits; merge commit exempt" 0 "notes cite every PR merged since 0.1.0 (3 code commits, 2 PRs)"
if grep -qF "with no PR" <<< "$OUT"; then bad "row 19b: merge commit reported with no PR: $OUT"; fi

# Row 19c: the bumped shape stays a red audit when a cite is missing.
mkfix r19c "$CL_ONLY11"; write_map "$T/r19c.map"
git -C "$T/r19c" checkout -q -b side3 "$SHA_B"
pjson "$T/r19c" 0.2.0
cp "$CL_ONLY11" "$T/r19c/CHANGELOG.md"
commit "$T/r19c" "release: version bump on the PR branch"
git -C "$T/r19c" checkout -q --detach "$SHA_B"
git -C "$T/r19c" merge -q --no-ff --no-edit side3
run_rn "$T/r19c" "$T/r19c.map" --base "$SHA_B"
check "row 19c: release-PR merge-ref shape stays red when a cite is missing" 1 "0.2.0 notes miss #12 ("

# Row 19d: the mirrored merge (main merged INTO the bumping PR branch: HEAD^1 = the
# PR tip, HEAD^2 = the main tip). --base is the main tip, which is not on HEAD^1's
# lineage, so the legacy compare runs: the caller's --base (0.1.0) differs from the
# bumped work-tree version, so no skip; the audit passes (the bump commit is exempt
# by path, the main-side follow-up is backlog-only).
mkfix r19d "$CL_ALL"; write_map "$T/r19d.map"
git -C "$T/r19d" checkout -q --detach "$SHA_B"
printf 'm\n' > "$T/r19d/backlog/m.md"
commit "$T/r19d" "backlog: main-side follow-up"; SHA_M=$(git -C "$T/r19d" rev-parse HEAD)
git -C "$T/r19d" checkout -q -b side4 "$SHA_B"
pjson "$T/r19d" 0.2.0
cp "$CL_ALL" "$T/r19d/CHANGELOG.md"
commit "$T/r19d" "release: version bump on the PR branch"
git -C "$T/r19d" merge -q --no-ff --no-edit "$SHA_M"
run_rn "$T/r19d" "$T/r19d.map" --base "$SHA_M"
check "row 19d: mirrored merge (main into bumping branch) honors caller --base: legacy compare runs, audit passes" 0 "notes cite every PR"
if grep -qF "; skipping" <<< "$OUT"; then
  bad "row 19d: mirrored merge (main into bumping branch) honors caller --base: legacy compare runs, audit passes: the merge-ref skip fired: $OUT"
fi

# Row 19e: already-merged --no-ff merge (HEAD^2 is an ancestor of HEAD^1): HEAD^1
# bumped 0.1.0 -> 0.2.0 and merged SHA_B back with --no-ff, invoked with --base SHA_B.
# Because HEAD^2 is an ancestor of HEAD^1, merge-base equals HEAD^2; routing to the
# legacy compare instead of merge-ref ensures the bump in HEAD^1 is audited rather
# than unconditionally skipped.
mkfix r19e "$CL_ALL"; write_map "$T/r19e.map"
git -C "$T/r19e" checkout -q -b side5 "$SHA_B"
pjson "$T/r19e" 0.2.0
cp "$CL_ALL" "$T/r19e/CHANGELOG.md"
commit "$T/r19e" "release: version bump on branch before no-ff merge of ancestor"
M19E=$(git -C "$T/r19e" commit-tree 'HEAD^{tree}' -p HEAD -p "$SHA_B" -m "merge: ancestor into bumping branch")
git -C "$T/r19e" checkout -q --detach "$M19E"
run_rn "$T/r19e" "$T/r19e.map" --base "$SHA_B"
check "row 19e: no-ff merge of ancestor (HEAD^2 ancestor of HEAD^1) routes to legacy compare and audits" 0 "notes cite every PR"
if grep -qF "; skipping" <<< "$OUT"; then
  bad "row 19e: no-ff merge of ancestor falsely skipped: $OUT"
fi

# Row 19f: merge-ref die path (fail closed): on a true merge-ref shape where
# plugin.json is unreadable (corrupt JSON) at HEAD^2, exit 2 naming the PR head sha.
mkfix r19f "$CL_ALL"; write_map "$T/r19f.map"
git -C "$T/r19f" checkout -q -b side6 "$SHA_B"
printf '{bad json\n' > "$T/r19f/plugins/seyag/.claude-plugin/plugin.json"
commit "$T/r19f" "fix: corrupt plugin.json on side branch"; SHA_BAD=$(git -C "$T/r19f" rev-parse HEAD)
git -C "$T/r19f" checkout -q --detach "$SHA_V"
git -C "$T/r19f" merge -q --no-ff --no-edit -X ours side6
run_rn "$T/r19f" "$T/r19f.map" --base "$SHA_B"
check "row 19f: merge-ref with unreadable plugin.json at HEAD^2 exits 2 naming PR head" 2 "cannot read version from PR head $SHA_BAD"

# Row 19g: octopus merge (3 parents) falls back to the legacy compare instead of
# skipping via HEAD^2: HEAD^1 is the bumped 0.2.0 tip, HEAD^2 and HEAD^3 are
# unbumped 0.1.0 branches off SHA_B, and --base is SHA_B.
mkfix r19g "$CL_ALL"; write_map "$T/r19g.map"
git -C "$T/r19g" checkout -q -b side7a "$SHA_B"
printf 'a\n' > "$T/r19g/backlog/s7a.md"; commit "$T/r19g" "backlog: side 7a"
SHA_S7A=$(git -C "$T/r19g" rev-parse HEAD)
git -C "$T/r19g" checkout -q -b side7b "$SHA_B"
printf 'b\n' > "$T/r19g/backlog/s7b.md"; commit "$T/r19g" "backlog: side 7b"
SHA_S7B=$(git -C "$T/r19g" rev-parse HEAD)
M19G=$(git -C "$T/r19g" commit-tree "$SHA_V^{tree}" -p "$SHA_V" -p "$SHA_S7A" -p "$SHA_S7B" -m "merge: octopus")
git -C "$T/r19g" checkout -q --detach "$M19G"
run_rn "$T/r19g" "$T/r19g.map" --base "$SHA_B"
check "row 19g: octopus merge (HEAD^3 present) routes to legacy compare and audits" 0 "notes cite every PR"
if grep -qF "; skipping" <<< "$OUT"; then
  bad "row 19g: octopus merge falsely skipped: $OUT"
fi

# Row 19h: criss-cross history yields >1 merge base between HEAD^1 and HEAD^2;
# the merge-ref branch fails closed (exit 2) naming the ambiguity.
mkfix r19h "$CL_ALL"; write_map "$T/r19h.map"
git -C "$T/r19h" checkout -q -b side8a "$SHA_V"
printf 'c1\n' > "$T/r19h/backlog/c1.md"; commit "$T/r19h" "backlog: c1"
SHA_C1=$(git -C "$T/r19h" rev-parse HEAD)
git -C "$T/r19h" checkout -q -b side8b "$SHA_V"
printf 'c2\n' > "$T/r19h/backlog/c2.md"; commit "$T/r19h" "backlog: c2"
SHA_C2=$(git -C "$T/r19h" rev-parse HEAD)
git -C "$T/r19h" checkout -q side8a
git -C "$T/r19h" merge -q --no-ff --no-edit "$SHA_C2"
SHA_M1=$(git -C "$T/r19h" rev-parse HEAD)
git -C "$T/r19h" checkout -q side8b
git -C "$T/r19h" merge -q --no-ff --no-edit "$SHA_C1"
SHA_M2=$(git -C "$T/r19h" rev-parse HEAD)
M19H=$(git -C "$T/r19h" commit-tree "$SHA_M1^{tree}" -p "$SHA_M1" -p "$SHA_M2" -m "merge: criss-cross")
git -C "$T/r19h" checkout -q --detach "$M19H"
run_rn "$T/r19h" "$T/r19h.map" --base "$SHA_B"
check "row 19h: criss-cross merge with multiple merge bases exits 2" 2 "multiple merge bases between HEAD^1 and HEAD^2"

# Row 18: an empty first PR lookup is retried, so a lagging association still passes;
# with SYG_RELEASE_NOTES_RETRIES=0 the same empty lookup is not retried and fails.
mkfix r18 "$CL_ALL"; write_map "$T/r18.map" LAG:11
run_rn "$T/r18" "$T/r18.map"
check "row 18a: empty first lookup is retried and passes" 0 "notes cite every PR"
mkfix r18b "$CL_ALL"; write_map "$T/r18b.map" LAG:11
SYG_RELEASE_NOTES_RETRIES=0 run_rn "$T/r18b" "$T/r18b.map"
check "row 18b: RETRIES=0 does not retry, so feat: a reports no PR" 1 "with no PR (feat: a)"

# Row 20: a backlog-only commit whose file name is non-ASCII. git quotePath wraps
# such paths in quotes in diff-tree output, and the quote-prefixed line broke the
# literal backlog/* match, so the commit fell out of the exemption and was reported
# as a code commit with no PR (seen live: an em dash in a task slug).
mkfix r20 "$CL_ALL"; write_map "$T/r20.map"
printf 'x\n' > "$T/r20/backlog/task-20 — slug.md"; commit "$T/r20" "backlog: em dash name"
run_rn "$T/r20" "$T/r20.map" --base "$SHA_B"
check "row 20: backlog commit with a non-ASCII name is exempt (quotePath)" 0 "notes cite every PR"
if grep -qF "with no PR (backlog: em dash" <<< "$OUT"; then
  bad "row 20: the em-dash backlog commit was treated as code: $OUT"
fi

# Row 21: diverged --base (TASK-607). A non-skipping --base REF run checks commits
# reachable from either REF or HEAD since P_SHA (matching CI's merge-ref), while
# excluding P_SHA and its ancestors.
# Row 21a: diverged --base carrying an uncited code commit fails naming its PR.
mkfix r21a "$CL_ALL"; write_map "$T/r21a.map"
git -C "$T/r21a" checkout -q -b rel21a "$SHA_B"
pjson "$T/r21a" 0.2.0
cp "$CL_ALL" "$T/r21a/CHANGELOG.md"
commit "$T/r21a" "release 0.2.0 on branch"
git -C "$T/r21a" checkout -q --detach "$SHA_B"
printf 'base\n' > "$T/r21a/src/base_only"
commit "$T/r21a" "feat: base only"; SHA_BASE21=$(git -C "$T/r21a" rev-parse HEAD)
printf '%s\t21\n' "$SHA_BASE21" >> "$T/r21a.map"
git -C "$T/r21a" checkout -q rel21a
run_rn "$T/r21a" "$T/r21a.map" --base "$SHA_BASE21"
check "row 21a: diverged --base with uncited code commit fails naming #21" 1 "0.2.0 notes miss #21 ("

# Row 21b: same diverged geometry passes when #21 is cited.
CL_21="$T/cl-21.md"
write_cl "$CL_21" '- **alpha:** first change (#11)' '- **beta:** second change (TASK-1) (#12)' '- **base:** base change (#21)'
mkfix r21b "$CL_21"; write_map "$T/r21b.map"
git -C "$T/r21b" checkout -q -b rel21b "$SHA_B"
pjson "$T/r21b" 0.2.0
cp "$CL_21" "$T/r21b/CHANGELOG.md"
commit "$T/r21b" "release 0.2.0 on branch"
git -C "$T/r21b" checkout -q --detach "$SHA_B"
printf 'base\n' > "$T/r21b/src/base_only"
commit "$T/r21b" "feat: base only"; SHA_BASE21=$(git -C "$T/r21b" rev-parse HEAD)
printf '%s\t21\n' "$SHA_BASE21" >> "$T/r21b.map"
git -C "$T/r21b" checkout -q rel21b
run_rn "$T/r21b" "$T/r21b.map" --base "$SHA_BASE21"
check "row 21b: diverged --base with cited code commit passes" 0 "(4 code commits, 3 PRs)"

# Row 21c: diverged --base carrying only an exempt backlog commit passes without citation.
mkfix r21c "$CL_ALL"; write_map "$T/r21c.map"
git -C "$T/r21c" checkout -q -b rel21c "$SHA_B"
pjson "$T/r21c" 0.2.0
cp "$CL_ALL" "$T/r21c/CHANGELOG.md"
commit "$T/r21c" "release 0.2.0 on branch"
git -C "$T/r21c" checkout -q --detach "$SHA_B"
printf 'b\n' > "$T/r21c/backlog/base21c.md"
commit "$T/r21c" "backlog: base only"; SHA_BASE21C=$(git -C "$T/r21c" rev-parse HEAD)
printf '%s\t22\n' "$SHA_BASE21C" >> "$T/r21c.map"
git -C "$T/r21c" checkout -q rel21c
run_rn "$T/r21c" "$T/r21c.map" --base "$SHA_BASE21C"
check "row 21c: diverged --base with exempt-only commit passes" 0 "notes cite every PR"

# Row 21d: --base older than P_SHA still excludes P_SHA and its ancestors.
mkdir -p "$T/r21d/plugins/seyag/.claude-plugin" "$T/r21d/src"
git init -q "$T/r21d"
git -C "$T/r21d" config user.name "Fixture Bot"
git -C "$T/r21d" config user.email fixture@example.invalid
git -C "$T/r21d" config commit.gpgsign false
git -C "$T/r21d" config core.hooksPath "$T/nohooks"
pjson "$T/r21d" 0.0.1
printf '# Changelog\n\n## 0.0.1 - 2026-11-28\n\n### Features\n- **init:** initial (#1)\n' > "$T/r21d/CHANGELOG.md"
commit "$T/r21d" "release 0.0.1"; SHA_R0=$(git -C "$T/r21d" rev-parse HEAD)
printf 'pre\n' > "$T/r21d/src/pre"
commit "$T/r21d" "feat: pre-0.1.0"; SHA_PRE=$(git -C "$T/r21d" rev-parse HEAD)
pjson "$T/r21d" 0.1.0
printf '# Changelog\n\n## 0.1.0 - 2026-11-29\n\n### Features\n- **old:** earlier change (#10)\n\n## 0.0.1 - 2026-11-28\n\n### Features\n- **init:** initial (#1)\n' > "$T/r21d/CHANGELOG.md"
commit "$T/r21d" "release 0.1.0"; SHA_P21=$(git -C "$T/r21d" rev-parse HEAD)
printf 'a\n' > "$T/r21d/src/a"
commit "$T/r21d" "feat: a"; SHA_A21=$(git -C "$T/r21d" rev-parse HEAD)
printf 'b\n' > "$T/r21d/src/b"
commit "$T/r21d" "feat: b"; SHA_B21=$(git -C "$T/r21d" rev-parse HEAD)
cp "$CL_ALL" "$T/r21d/CHANGELOG.md"
pjson "$T/r21d" 0.2.0
commit "$T/r21d" "release 0.2.0"; SHA_V21=$(git -C "$T/r21d" rev-parse HEAD)
{
  printf '%s\t1\n' "$SHA_R0"
  printf '%s\t5\n' "$SHA_PRE"
  printf '%s\t10\n' "$SHA_P21"
  printf '%s\t11\n' "$SHA_A21"
  printf '%s\t12\n' "$SHA_B21"
  printf '%s\t13\n' "$SHA_V21"
} > "$T/r21d.map"
run_rn "$T/r21d" "$T/r21d.map" --base "$SHA_PRE"
check "row 21d: --base older than P_SHA excludes pre-P_SHA commits" 0 "notes cite every PR"

# Usage and data errors (exit 2).
run_rn "$T/r1" "$T/r1.map" --bogus
check "usage: unknown argument exits 2" 2 "unknown argument: --bogus"
OUT=$(cd "$T" && bash "$SCRIPT" 2>&1); RC=$?
check "usage: outside a git work tree exits 2" 2 "not inside a git work tree"
ONE="$T/one.md"; printf '# Changelog\n\n## 0.2.0 - 2026-11-30\n\n- **x:** y (#11)\n' > "$ONE"
run_rn "$T/r1" "$T/r1.map" --changelog "$ONE"
check "usage: changelog with one release section exits 2" 2 "needs two '## <x.y.z>' sections"
GONE="$T/gone.md"; printf '# Changelog\n\n## 0.2.0 - 2026-11-30\n\n- **x:** y (#11)\n\n## 9.9.9 - 2026-11-29\n' > "$GONE"
run_rn "$T/r1" "$T/r1.map" --changelog "$GONE"
check "usage: previous version with no setter exits 2 naming it" 2 "no commit in plugins/seyag/.claude-plugin/plugin.json sets previous version 9.9.9"
SYG_RELEASE_NOTES_RETRIES=x run_rn "$T/r1" "$T/r1.map"
check "usage: non-numeric SYG_RELEASE_NOTES_RETRIES exits 2 naming it" 2 "invalid SYG_RELEASE_NOTES_RETRIES: x"
SYG_RELEASE_NOTES_RETRY_S=-1 run_rn "$T/r1" "$T/r1.map"
check "usage: negative SYG_RELEASE_NOTES_RETRY_S exits 2 naming it" 2 "invalid SYG_RELEASE_NOTES_RETRY_S: -1"
cp "$T/r1.map" "$T/r1abc.map"; printf '%s\tabc\n' "$R1_A" >> "$T/r1abc.map"
run_rn "$T/r1" "$T/r1abc.map"
check "usage: PR lookup printing a non-number exits 2 naming it" 2 "printed a non-number: abc"

exit "$fail"
