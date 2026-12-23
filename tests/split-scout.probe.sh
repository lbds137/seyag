#!/usr/bin/env bash
# Hermetic probe for plugins/seyag/bin/split-scout.
# Covers: help, exit-2 errors, unborn HEAD, size/file filters,
# nesting collapse, churn + --now clock seam, mass-commit cap, chained renames,
# cohesion states (unmeasured/cohesive/low), cross-dir hidden units + subtree boundary,
# junk-drawer detection, import-graph adapters (dep-cruiser + generic), spaced paths,
# table/JSON output contracts, the stderr note for an import graph that matches no
# counted file (12d), and chunked line counts with binary detection (23).
# Usage: tests/split-scout.probe.sh   (from anywhere)
set -uo pipefail

export SYG_CONFIG=0
export PYTHONDONTWRITEBYTECODE=1

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCOUT="$REPO/plugins/seyag/bin/split-scout"

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

if [ ! -x "$SCOUT" ]; then
  bad "split-scout missing or not executable: $SCOUT"
  exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

NOW=1700000000
DAY=86400
T_OLD=$((NOW - 300 * DAY))

init_repo() {
  local d=$1
  mkdir -p "$d"
  git -C "$d" init -q -b main
  git -C "$d" config user.name "Test Author"
  git -C "$d" config user.email "test@example.invalid"
  git -C "$d" config commit.gpgsign false
}

write_lines() {
  local f=$1 n=$2 prefix=${3:-line}
  mkdir -p "$(dirname "$f")"
  awk -v n="$n" -v p="$prefix" 'BEGIN { for (i = 1; i <= n; i++) print p " " i }' > "$f"
}

bump_file() { printf '# %s\n' "$2" >> "$1"; }

commit_at() {
  local d=$1 ts=$2 msg=$3
  git -C "$d" add -A
  GIT_AUTHOR_DATE="$ts +0000" GIT_COMMITTER_DATE="$ts +0000" git -C "$d" commit -q -m "$msg"
}

jq_check() {
  local label=$1 payload=$2 expr=$3
  shift 3
  if printf '%s\n' "$payload" | jq -e "$@" "$expr" >/dev/null 2>&1; then
    ok "$label"
  else
    bad "$label (json=$payload)"
  fi
}

run_expect_2() {
  local label=$1; shift
  local err_out rc
  err_out=$("$SCOUT" "$@" 2>&1 >/dev/null); rc=$?
  [ "$rc" = 2 ] && [ -n "$err_out" ] && ok "$label" || bad "$label (rc=$rc err=$err_out)"
}

# --- 1. -h / --help exits 0, empty stderr -------------------------------------
out=$("$SCOUT" -h 2>"$TMP/err1a"); rc=$?
[ "$rc" = 0 ] && [ ! -s "$TMP/err1a" ] && [[ $out == *"split-scout"* ]] \
  && ok "case 1a: -h exits 0 with empty stderr" || bad "case 1a: -h (rc=$rc)"

out=$("$SCOUT" --help 2>"$TMP/err1b"); rc=$?
[ "$rc" = 0 ] && [ ! -s "$TMP/err1b" ] && [[ $out == *"--import-graph"* ]] \
  && ok "case 1b: --help exits 0 with empty stderr" || bad "case 1b: --help (rc=$rc)"

# --- 2. Error handling (exit 2) -----------------------------------------------
mkdir -p "$TMP/not-a-repo"
printf '%s\n' '{"unexpected": true}' > "$TMP/bad-graph.json"
printf '%s\n' '{not json' > "$TMP/malformed-graph.json"

run_expect_2 "case 2a: unknown flag exits 2" --no-such-flag
run_expect_2 "case 2b: non-git dir exits 2" "$TMP/not-a-repo"
run_expect_2 "case 2c: non-existent dir exits 2" "$TMP/does-not-exist"
run_expect_2 "case 2d: bad --now exits 2" --now not-a-timestamp "$TMP/not-a-repo"
run_expect_2 "case 2e: bad --test-pattern regex exits 2" --test-pattern "[unclosed" "$TMP/not-a-repo"
run_expect_2 "case 2f: missing --import-graph file exits 2" --import-graph "$TMP/missing.json" "$TMP/not-a-repo"
run_expect_2 "case 2g: malformed JSON --import-graph exits 2" --import-graph "$TMP/malformed-graph.json" "$TMP/not-a-repo"
run_expect_2 "case 2h: invalid schema --import-graph exits 2" --import-graph "$TMP/bad-graph.json" "$TMP/not-a-repo"

# --- 3. Empty / unborn-HEAD git repo exits 0 cleanly --------------------------
r3="$TMP/r3-unborn"
init_repo "$r3"
out3t=$("$SCOUT" "$r3" --now "$NOW" 2>"$TMP/err3t"); rc=$?
[ "$rc" = 0 ] && [ ! -s "$TMP/err3t" ] && [[ $out3t == *"No directories met the split-candidate thresholds"* ]] \
  && ok "case 3a: unborn-HEAD repo exits 0 in table mode" || bad "case 3a: unborn-HEAD table (rc=$rc)"

out3j=$("$SCOUT" "$r3" --json --now "$NOW" 2>"$TMP/err3j"); rc=$?
if [ "$rc" = 0 ] && [ ! -s "$TMP/err3j" ]; then
  jq_check "case 3b: unborn-HEAD repo exits 0 with valid JSON" "$out3j" \
    '.schema_version == 1 and (.candidates | length == 0) and (.hidden_units | length == 0) and .summary.counted_files == 0'
else
  bad "case 3b: unborn-HEAD json (rc=$rc)"
fi

# --- 4. Size + filters --------------------------------------------------------
r4="$TMP/r4-filters"
init_repo "$r4"
write_lines "$r4/app/core.ts" 40
write_lines "$r4/app/api.js" 30
write_lines "$r4/app/worker.py" 25
write_lines "$r4/app/run-tool" 20
chmod 755 "$r4/app/run-tool"
write_lines "$r4/app/core.test.ts" 50
write_lines "$r4/app/api.spec.js" 50
write_lines "$r4/app/check.probe.sh" 50
write_lines "$r4/tests/helper.py" 50
write_lines "$r4/app/__tests__/unit.ts" 50
write_lines "$r4/app/README.md" 60
write_lines "$r4/app/config.json" 60
write_lines "$r4/app/deps.lock" 60
printf 'bin\000data\nline2\n' > "$r4/app/blob.py"
commit_at "$r4" "$T_OLD" "init filters fixture"

j4=$("$SCOUT" "$r4" --json --min-lines 50 --min-files 2 --now "$NOW")
jq_check "case 4a: default filters skip tests/non-code/binary and count extensionless scripts" "$j4" \
  '.summary.counted_files == 4 and .summary.counted_lines == 115 and .summary.skipped_test_files == 5 and .summary.skipped_non_code_files == 3 and .summary.skipped_binary_files == 1 and (.candidates | length == 1) and .candidates[0].dir == "app"'

jq_check "case 4b: --ext filters to requested extensions only" \
  "$("$SCOUT" "$r4" --json --ext ts,js --min-lines 10 --min-files 1 --now "$NOW")" \
  '.summary.counted_files == 2 and .summary.counted_lines == 70'

jq_check "case 4c: --all-files includes non-code while still skipping tests and binaries" \
  "$("$SCOUT" "$r4" --json --all-files --min-lines 10 --min-files 1 --now "$NOW")" \
  '.summary.counted_files == 7 and .summary.skipped_non_code_files == 0 and .summary.skipped_test_files == 5 and .summary.skipped_binary_files == 1'

jq_check "case 4d: --include-tests counts test files" \
  "$("$SCOUT" "$r4" --json --include-tests --min-lines 10 --min-files 1 --now "$NOW")" \
  '.summary.counted_files == 9 and .summary.skipped_test_files == 0'

jq_check "case 4e: --test-pattern replaces default test detector" \
  "$("$SCOUT" "$r4" --json --test-pattern '^app/worker\.py$' --min-lines 10 --min-files 1 --now "$NOW")" \
  '.summary.skipped_test_files == 1 and .summary.counted_files == 8'

# --- 5. Nesting collapse ------------------------------------------------------
r5="$TMP/r5-collapse"
init_repo "$r5"
for i in 1 2 3 4 5; do
  write_lines "$r5/pkg/src/big_a/a$i.py" 30
  write_lines "$r5/pkg/src/big_b/b$i.py" 30
done
for i in 1 2 3 4 5 6; do
  write_lines "$r5/flat_hub/s$i/m.py" 25
done
commit_at "$r5" "$T_OLD" "init collapse fixture"

jq_check "case 5a: collapse suppresses pass-through ancestors and keeps parent of tiny subdirs" \
  "$("$SCOUT" "$r5" --json --min-lines 100 --min-files 5 --now "$NOW")" \
  '([.candidates[].dir] | sort) == ["flat_hub", "pkg/src/big_a", "pkg/src/big_b"] and .summary.candidates_before_collapse == 6 and .summary.candidates_after_collapse == 3'

jq_check "case 5b: --no-collapse shows all qualifying ancestors" \
  "$("$SCOUT" "$r5" --json --min-lines 100 --min-files 5 --no-collapse --now "$NOW")" \
  '([.candidates[].dir] | sort) == [".", "flat_hub", "pkg", "pkg/src", "pkg/src/big_a", "pkg/src/big_b"] and .summary.candidates_after_collapse == 6'

# --- 6. Churn + --now clock seam (epoch & ISO-8601) ---------------------------
r6="$TMP/r6-churn"
init_repo "$r6"
for i in 1 2 3 4 5; do write_lines "$r6/mod/f$i.py" 30; done
commit_at "$r6" $((NOW - 60 * DAY)) "older than churn window"
bump_file "$r6/mod/f1.py" "in1"; bump_file "$r6/mod/f2.py" "in1"
commit_at "$r6" $((NOW - 10 * DAY)) "in churn window 1"
bump_file "$r6/mod/f1.py" "in2"
commit_at "$r6" $((NOW - 2 * DAY)) "in churn window 2"
bump_file "$r6/mod/f3.py" "future"
commit_at "$r6" $((NOW + 5 * DAY)) "after --now"

jq_check "case 6a: churn counts in-window commits only (excludes older and post---now)" \
  "$("$SCOUT" "$r6" --json --min-lines 100 --min-files 5 --churn-days 30 --now "$NOW")" \
  '.summary.churn_commits == 2 and .candidates[0].dir == "mod" and .candidates[0].churn == 3'

jq_check "case 6b: --now accepts ISO-8601 UTC timestamp identically to epoch" \
  "$("$SCOUT" "$r6" --json --min-lines 100 --min-files 5 --churn-days 30 --now "2023-11-14T22:13:20Z")" \
  '.now == "2023-11-14T22:13:20Z" and .candidates[0].churn == 3'

# --- 7. Mass-commit cap -------------------------------------------------------
r7="$TMP/r7-mass"
init_repo "$r7"
for i in 1 2 3 4 5; do write_lines "$r7/svc/f$i.py" 30; done
commit_at "$r7" "$T_OLD" "init mass fixture"
bump_file "$r7/svc/f1.py" "ok1"; bump_file "$r7/svc/f2.py" "ok1"
commit_at "$r7" $((NOW - 5 * DAY)) "normal 2-file commit"
for i in 1 2 3 4 5; do bump_file "$r7/svc/f$i.py" "mass"; done
commit_at "$r7" $((NOW - 3 * DAY)) "mass 5-file commit"

jq_check "case 7: --max-commit-files skips mass commits from churn and co-change" \
  "$("$SCOUT" "$r7" --json --min-lines 100 --min-files 5 --max-commit-files 3 --min-support 1 --now "$NOW")" \
  '.summary.skipped_mass_commits == 1 and .summary.churn_commits == 1 and .summary.coupling_commits == 1 and .candidates[0].churn == 2'

# --- 8. Rename tracking (cross-dir & chained a -> b -> c) ---------------------
r8="$TMP/r8-rename"
init_repo "$r8"
write_lines "$r8/stage_a/moved.py" 40 "moved_body"
write_lines "$r8/stage_c/partner.py" 40 "partner_body"
commit_at "$r8" "$T_OLD" "init rename fixture"
bump_file "$r8/stage_a/moved.py" "c1"; bump_file "$r8/stage_c/partner.py" "c1"
commit_at "$r8" $((NOW - 10 * DAY)) "touch in stage_a + partner"
mkdir -p "$r8/stage_b"
git -C "$r8" mv stage_a/moved.py stage_b/moved.py
commit_at "$r8" $((NOW - 8 * DAY)) "rename a -> b"
bump_file "$r8/stage_b/moved.py" "c3"; bump_file "$r8/stage_c/partner.py" "c3"
commit_at "$r8" $((NOW - 6 * DAY)) "touch in stage_b + partner"
git -C "$r8" mv stage_b/moved.py stage_c/moved.py
commit_at "$r8" $((NOW - 4 * DAY)) "rename b -> c"

jq_check "case 8: chained git mv attributes historical churn and co-change to current dir" \
  "$("$SCOUT" "$r8" --json --min-lines 50 --min-files 2 --min-support 2 --now "$NOW")" \
  '(.candidates | length == 1) and .candidates[0].dir == "stage_c" and .candidates[0].churn == 6 and .candidates[0].cohesion_state == "cohesive" and .candidates[0].cohesion == 1.0'

# --- 9. Internal cohesion states (unmeasured vs cohesive vs low) --------------
r9="$TMP/r9-cohesion"
init_repo "$r9"
for d in unmeasured_few unmeasured_one cohesive_dir split_dir; do
  for i in 1 2 3 4 5 6 7; do write_lines "$r9/$d/f$i.py" 20; done
done
commit_at "$r9" "$T_OLD" "init cohesion fixture"

bump_file "$r9/unmeasured_few/f1.py" "u1"; bump_file "$r9/unmeasured_few/f2.py" "u1"
commit_at "$r9" $((NOW - 20 * DAY)) "uf1"
bump_file "$r9/unmeasured_few/f3.py" "u2"
commit_at "$r9" $((NOW - 19 * DAY)) "uf2"

for k in 1 2 3 4; do
  bump_file "$r9/unmeasured_one/f1.py" "o$k"
  commit_at "$r9" $((NOW - (18 - k) * DAY)) "uo$k"
done

for k in 1 2 3; do
  for i in 1 2 3 4 5 6 7; do bump_file "$r9/cohesive_dir/f$i.py" "c$k"; done
  commit_at "$r9" $((NOW - (14 - k) * DAY)) "coh$k"
done

t_step=11
for round in 1 2; do
  for pair in "1 2" "2 3" "3 4" "4 5" "6 7"; do
    read -r a b <<< "$pair"
    bump_file "$r9/split_dir/f$a.py" "s${round}_${a}_${b}"
    bump_file "$r9/split_dir/f$b.py" "s${round}_${a}_${b}"
    commit_at "$r9" $((NOW - t_step * DAY + round * 100)) "split_${round}_${a}_${b}"
    t_step=$((t_step - 1))
  done
done
bump_file "$r9/split_dir/f6.py" "s_extra"
commit_at "$r9" $((NOW - 1 * DAY)) "split_extra_churn_parity"

jq_check "case 9: cohesion distinguishes unmeasured/cohesive/low and ranks split dir above equal cohesive dir" \
  "$("$SCOUT" "$r9" --json --min-lines 100 --min-files 5 --min-support 3 --now "$NOW")" \
  'def bydir(d): (.candidates[] | select(.dir == d));
   bydir("unmeasured_few").cohesion == null and bydir("unmeasured_few").cohesion_state == "unmeasured" and bydir("unmeasured_few").clusters == null and
   bydir("unmeasured_one").cohesion == null and bydir("unmeasured_one").cohesion_state == "unmeasured" and
   bydir("cohesive_dir").cohesion == 1.0 and bydir("cohesive_dir").clusters == 1 and bydir("cohesive_dir").cohesion_state == "cohesive" and
   bydir("split_dir").cohesion < 0.25 and bydir("split_dir").clusters == 2 and bydir("split_dir").cohesion_state == "low" and
   (bydir("split_dir").signals | index("low-cohesion") != null) and (bydir("split_dir").signals | index("split-clusters") != null) and
   bydir("split_dir").churn == bydir("cohesive_dir").churn and bydir("split_dir").rank < bydir("cohesive_dir").rank'

# --- 10. Cross-dir hidden units + intra-subtree exclusion ---------------------
r10="$TMP/r10-coupling"
init_repo "$r10"
write_lines "$r10/alpha/a1.py" 30; write_lines "$r10/alpha/a2.py" 30
write_lines "$r10/beta/b1.py" 30;  write_lines "$r10/beta/b2.py" 30
write_lines "$r10/bundle/sub_x/x1.py" 30; write_lines "$r10/bundle/sub_y/y1.py" 30
commit_at "$r10" "$T_OLD" "init coupling fixture"

for k in 1 2 3; do
  bump_file "$r10/alpha/a1.py" "ab$k"; bump_file "$r10/beta/b1.py" "ab$k"
  commit_at "$r10" $((NOW - (10 - k) * DAY)) "alpha+beta $k"
  bump_file "$r10/bundle/sub_x/x1.py" "xy$k"; bump_file "$r10/bundle/sub_y/y1.py" "xy$k"
  commit_at "$r10" $((NOW - (6 - k) * DAY)) "bundle internal $k"
done

j10=$("$SCOUT" "$r10" --json --min-lines 50 --min-files 2 --min-support 3 --min-jaccard 0.25 --now "$NOW")
jq_check "case 10: hidden units surface cross-dir pairs and exclude intra-subtree pairs from candidate ext coupling" "$j10" \
  'def bydir(d): (.candidates[] | select(.dir == d));
   bydir("alpha").external_coupling_pairs == 1 and bydir("alpha").external_coupled_dirs[0].dir == "beta" and
   (bydir("alpha").signals | index("cross-dir-coupling") != null) and
   bydir("beta").external_coupling_pairs == 1 and bydir("beta").external_coupled_dirs[0].dir == "alpha" and
   bydir("bundle").external_coupling_pairs == 0 and (bydir("bundle").signals | index("cross-dir-coupling") == null) and
   ([.hidden_units[] | "\(.dir_a)<->\(.dir_b)"] | sort) == ["alpha<->beta", "bundle/sub_x<->bundle/sub_y"]'

# --- 11. Junk-drawer detection ------------------------------------------------
r11="$TMP/r11-junk"
init_repo "$r11"
for i in 1 2 3 4 5; do
  write_lines "$r11/utils/u$i.py" 120
  write_lines "$r11/domain/d$i.py" 120
  write_lines "$r11/grabbag/g$i.py" 120
done
commit_at "$r11" "$T_OLD" "init junk fixture"

jq_check "case 11a: utils/ over --junk-min-lines flags junk-drawer and outranks identical non-junk dir" \
  "$("$SCOUT" "$r11" --json --min-lines 500 --min-files 5 --junk-min-lines 500 --now "$NOW")" \
  'def bydir(d): (.candidates[] | select(.dir == d));
   bydir("utils").junk_drawer == true and (bydir("utils").signals | index("junk-drawer") != null) and
   bydir("domain").junk_drawer == false and bydir("utils").rank < bydir("domain").rank'

jq_check "case 11b: utils/ under --junk-min-lines is not flagged" \
  "$("$SCOUT" "$r11" --json --min-lines 500 --min-files 5 --junk-min-lines 1000 --now "$NOW")" \
  '(.candidates[] | select(.dir == "utils")).junk_drawer == false'

jq_check "case 11c: custom --junk-names overrides default junk basename list" \
  "$("$SCOUT" "$r11" --json --min-lines 500 --min-files 5 --junk-names grabbag --junk-min-lines 500 --now "$NOW")" \
  '(.candidates[] | select(.dir == "grabbag")).junk_drawer == true and (.candidates[] | select(.dir == "utils")).junk_drawer == false'

# --- 12. Import-graph adapters (dependency-cruiser & generic edges) -----------
r12="$TMP/r12-imports"
init_repo "$r12"
for i in 1 2 3 4 5; do
  write_lines "$r12/core/c$i.ts" 30
  write_lines "$r12/edge/e$i.ts" 30
done
commit_at "$r12" "$T_OLD" "init imports fixture"

cat >"$TMP/depcruiser.json" <<'EOF'
{"modules":[
  {"source":"core/c1.ts","dependencies":[
    {"resolved":"core/c2.ts","coreModule":false,"couldNotResolve":false},
    {"resolved":"edge/e1.ts","coreModule":false,"couldNotResolve":false},
    {"resolved":"fs","coreModule":true,"couldNotResolve":false},
    {"resolved":"missing","coreModule":false,"couldNotResolve":true},
    {"resolved":"node_modules/pkg/index.js","coreModule":false,"couldNotResolve":false}
  ]},
  {"source":"./edge/e1.ts","dependencies":[{"resolved":"core/c1.ts"},{"resolved":"core/c2.ts"}]},
  {"source":"edge/e2.ts","dependencies":[{"resolved":"core/c3.ts"}]}
]}
EOF

cat >"$TMP/generic-edges.json" <<'EOF'
{"edges":[
  {"from":"core/c1.ts","to":"core/c2.ts"},
  {"from":"core/c1.ts","to":"edge/e1.ts"},
  {"from":"edge/e1.ts","to":"core/c1.ts"},
  {"from":"edge/e1.ts","to":"core/c2.ts"},
  {"from":"edge/e2.ts","to":"core/c3.ts"},
  {"from":"edge/e2.ts","to":"node_modules/lib/x.js"}
]}
EOF

base_score=$("$SCOUT" "$r12" --json --min-lines 100 --min-files 5 --now "$NOW" | jq -r '.candidates[] | select(.dir == "core") | .score')
imp_expr='def bydir(d): (.candidates[] | select(.dir == d)); bydir("core").fan_in == 3 and bydir("core").fan_out == 1 and bydir("edge").fan_in == 1 and bydir("edge").fan_out == 3 and bydir("core").score > $base'

jq_check "case 12a: dependency-cruiser JSON computes exact fan_in/fan_out and raises score" \
  "$("$SCOUT" "$r12" --json --min-lines 100 --min-files 5 --import-graph "$TMP/depcruiser.json" --now "$NOW")" \
  "$imp_expr" --argjson base "$base_score"

jq_check "case 12b: generic edges JSON computes exact fan_in/fan_out and raises score" \
  "$("$SCOUT" "$r12" --json --min-lines 100 --min-files 5 --import-graph "$TMP/generic-edges.json" --now "$NOW")" \
  "$imp_expr" --argjson base "$base_score"

t12_no=$("$SCOUT" "$r12" --min-lines 100 --min-files 5 --now "$NOW")
t12_yes=$("$SCOUT" "$r12" --min-lines 100 --min-files 5 --import-graph "$TMP/depcruiser.json" --now "$NOW")
[[ $t12_no != *"FAN_IN"* ]] && [[ $t12_yes == *"FAN_IN"* ]] && [[ $t12_yes == *"FAN_OUT"* ]] \
  && ok "case 12c: table includes FAN_IN/FAN_OUT only when --import-graph is provided" \
  || bad "case 12c: table import columns"

# 12d. An import graph whose edges touch no counted file says so on stderr; the run still exits 0.
cat >"$TMP/subdir-edges.json" <<'EOF'
{"edges":[{"from":"c1.ts","to":"c2.ts"}]}
EOF
printf 'split-scout: note: no --import-graph edge touches a counted file, so fan_in and fan_out read 0; its paths must be relative to the repo root\n' >"$TMP/note12d"
"$SCOUT" "$r12" --json --min-lines 100 --min-files 5 --import-graph "$TMP/subdir-edges.json" --now "$NOW" >"$TMP/out12d" 2>"$TMP/err12d"; rc12d=$?
"$SCOUT" "$r12" --json --min-lines 100 --min-files 5 --import-graph "$TMP/generic-edges.json" --now "$NOW" >/dev/null 2>"$TMP/err12d-generic"
if [ "$rc12d" = 0 ] && cmp -s "$TMP/note12d" "$TMP/err12d" && [ ! -s "$TMP/err12d-generic" ] \
  && jq -e '.candidates[] | select(.dir == "core") | .fan_in == 0 and .fan_out == 0' "$TMP/out12d" >/dev/null 2>&1; then
  ok "case 12d: an import graph that touches no counted file says so on stderr"
else
  bad "case 12d: no-match import graph note (rc=$rc12d stderr=$(cat "$TMP/err12d"))"
fi

# --- 13. Filenames with spaces ------------------------------------------------
r13="$TMP/r13-spaces"
init_repo "$r13"
write_lines "$r13/my dir/file one.py" 40
write_lines "$r13/my dir/file two.py" 40
commit_at "$r13" "$T_OLD" "init spaces fixture"
bump_file "$r13/my dir/file one.py" "s1"; bump_file "$r13/my dir/file two.py" "s1"
commit_at "$r13" $((NOW - 2 * DAY)) "touch spaced files"

jq_check "case 13: filenames and directories with spaces handled cleanly" \
  "$("$SCOUT" "$r13" --json --min-lines 50 --min-files 2 --now "$NOW")" \
  '.candidates[0].dir == "my dir" and .candidates[0].files == 2 and .candidates[0].lines == 82 and .candidates[0].churn == 2'

# --- 14. Table output contract & JSON schema_version --------------------------
t10=$("$SCOUT" "$r10" --min-lines 50 --min-files 2 --min-support 3 --now "$NOW")
[[ $t10 == *"split-scout: "* ]] \
  && [[ $t10 == *"RANK"*"SCORE"*"LINES"*"FILES"*"CHURN"*"COHESION"*"EXT"*"SIGNALS"*"DIRECTORY"* ]] \
  && [[ $t10 == *"Hidden units (cross-dir co-change, min_support=3):"* ]] \
  && [[ $t10 == *"alpha <-> beta"* ]] \
  && [[ $t10 == *"Note: top candidates go to the owning repo's design session, never straight to a refactor."* ]] \
  && ok "case 14a: table output has header, columns, hidden units block, and design-session footer" \
  || bad "case 14a: table contract ($t10)"

jq_check "case 14b: --json emits schema_version == 1, absolute repo path, and UTC ISO-8601 now" "$j10" \
  '.schema_version == 1 and (.repo | startswith("/")) and (.now | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"))'

# --- 15. Out-of-order committer dates (H1) ------------------------------------
r15="$TMP/r15-ooo"
init_repo "$r15"
write_lines "$r15/mod/f1.py" 30; write_lines "$r15/mod/f2.py" 30
commit_at "$r15" $((NOW - 5 * DAY)) "grandparent in-window"
bump_file "$r15/mod/f1.py" "old_parent"
commit_at "$r15" $((NOW - 45 * DAY)) "parent older than cutoff"
bump_file "$r15/mod/f2.py" "head_in_window"
commit_at "$r15" $((NOW - 2 * DAY)) "head in-window"

jq_check "case 15: out-of-order committer dates still count in-window grandparent churn" \
  "$("$SCOUT" "$r15" --json --churn-days 30 --coupling-days 30 --min-lines 50 --min-files 2 --now "$NOW")" \
  '.summary.churn_commits == 2 and .candidates[0].dir == "mod" and .candidates[0].churn == 3'

# --- 16. Covered-mass collapse chain & 80/20 symmetry (H2 + L2) ---------------
r16a="$TMP/r16a-chain"
init_repo "$r16a"
write_lines "$r16a/a/b/c/c1.py" 325; write_lines "$r16a/a/b/c/c2.py" 325
write_lines "$r16a/a/b/b1.py" 160
write_lines "$r16a/a/a1.py" 190
commit_at "$r16a" "$T_OLD" "init 1000->810->650 chain"

jq_check "case 16a: 1000->810->650 chain suppresses a/b but keeps a and a/b/c" \
  "$("$SCOUT" "$r16a" --json --min-lines 500 --min-files 2 --collapse-ratio 0.80 --now "$NOW")" \
  '([.candidates[].dir] | sort) == ["a", "a/b/c"]'

r16b="$TMP/r16b-sym"
init_repo "$r16b"
write_lines "$r16b/p/c1/f1.py" 20; write_lines "$r16b/p/c1/f2.py" 20
write_lines "$r16b/p/c2/f1.py" 20; write_lines "$r16b/p/c2/f2.py" 20
write_lines "$r16b/p/d1.py" 20
commit_at "$r16b" "$T_OLD" "init 80/20 multi-child boundary"

jq_check "case 16b: exact 80/20 multi-child boundary suppresses parent symmetrically" \
  "$("$SCOUT" "$r16b" --json --min-lines 40 --min-files 2 --collapse-ratio 0.80 --now "$NOW")" \
  '([.candidates[].dir] | sort) == ["p/c1", "p/c2"]'

# --- 17. File-identity lifetime, rename bridges, zero-window modes (M1) -------
r17a="$TMP/r17a-recreate"
init_repo "$r17a"
write_lines "$r17a/mod/keep.py" 40
commit_at "$r17a" "$T_OLD" "init keep"
write_lines "$r17a/mod/old_and_new.py" 40 "old_body"
commit_at "$r17a" $((NOW - 20 * DAY)) "create old_and_new"
for k in 1 2 3; do
  bump_file "$r17a/mod/old_and_new.py" "old_edit_$k"
  commit_at "$r17a" $((NOW - (19 - k) * DAY)) "old edit $k"
done
git -C "$r17a" rm -q mod/old_and_new.py
commit_at "$r17a" $((NOW - 10 * DAY)) "delete old_and_new"
write_lines "$r17a/mod/old_and_new.py" 40 "new_body"
commit_at "$r17a" $((NOW - 5 * DAY)) "recreate old_and_new"
bump_file "$r17a/mod/old_and_new.py" "new_edit_1"
commit_at "$r17a" $((NOW - 2 * DAY)) "edit recreated old_and_new"

jq_check "case 17a: delete+recreate stops file lineage at A boundary (churn == 2)" \
  "$("$SCOUT" "$r17a" --json --min-lines 50 --min-files 2 --now "$NOW")" \
  '.summary.churn_commits == 2 and .candidates[0].dir == "mod" and .candidates[0].churn == 2'

r17b="$TMP/r17b-bridge"
init_repo "$r17b"
write_lines "$r17b/old_dir/target.py" 40 "target_body"
write_lines "$r17b/dst_dir/anchor.py" 40 "anchor_body"
for k in 1 2 3; do write_lines "$r17b/noise/n$k.py" 10 "noise_$k"; done
commit_at "$r17b" "$T_OLD" "init rename bridge"
bump_file "$r17b/old_dir/target.py" "e1"
commit_at "$r17b" $((NOW - 10 * DAY)) "edit in old_dir"
mkdir -p "$r17b/mid_dir"
git -C "$r17b" mv old_dir/target.py mid_dir/target.py
for k in 1 2 3; do bump_file "$r17b/noise/n$k.py" "mass"; done
commit_at "$r17b" $((NOW - 6 * DAY)) "mass-commit rename old -> mid"
bump_file "$r17b/mid_dir/target.py" "e2"
commit_at "$r17b" $((NOW - 4 * DAY)) "edit in mid_dir"
git -C "$r17b" mv mid_dir/target.py dst_dir/target.py
commit_at "$r17b" $((NOW + 5 * DAY)) "future rename mid -> dst"

jq_check "case 17b: mass and future renames bridge lineage without adding churn" \
  "$("$SCOUT" "$r17b" --json --min-lines 50 --min-files 2 --max-commit-files 2 --now "$NOW")" \
  '.summary.skipped_mass_commits == 1 and .summary.churn_commits == 2 and (.candidates[] | select(.dir == "dst_dir")).churn == 2'

jq_check "case 17c: --churn-days 0 --coupling-days 180 disables churn only" \
  "$("$SCOUT" "$r10" --json --min-lines 50 --min-files 2 --min-support 3 --churn-days 0 --coupling-days 180 --now "$NOW")" \
  '.summary.churn_commits == 0 and .summary.coupling_commits == 6 and (.candidates[] | select(.dir == "alpha")).churn == 0 and (.hidden_units | length == 2)'

jq_check "case 17d: --churn-days 30 --coupling-days 0 disables coupling only" \
  "$("$SCOUT" "$r10" --json --min-lines 50 --min-files 2 --min-support 3 --churn-days 30 --coupling-days 0 --now "$NOW")" \
  '.summary.churn_commits == 6 and .summary.coupling_commits == 0 and (.candidates[] | select(.dir == "alpha")).churn == 3 and (.hidden_units | length == 0)'

jq_check "case 17e: --churn-days 0 --coupling-days 0 disables both windows" \
  "$("$SCOUT" "$r10" --json --min-lines 50 --min-files 2 --min-support 3 --churn-days 0 --coupling-days 0 --now "$NOW")" \
  '.summary.churn_commits == 0 and .summary.coupling_commits == 0 and (.candidates[] | select(.dir == "alpha")).churn == 0 and (.hidden_units | length == 0)'

# --- 18. Empty commits, symlink replacement, extensionless docs, graph norm ---
r18="$TMP/r18-edge"
init_repo "$r18"
GIT_AUTHOR_DATE="$((NOW - 20 * DAY)) +0000" GIT_COMMITTER_DATE="$((NOW - 20 * DAY)) +0000" \
  git -C "$r18" commit --allow-empty -q -m "empty before"
write_lines "$r18/src/a.py" 30; write_lines "$r18/src/b.py" 30; write_lines "$r18/src/replaced.py" 30
write_lines "$r18/README" 40; write_lines "$r18/LICENSE" 40
commit_at "$r18" $((NOW - 10 * DAY)) "add src and docs"
GIT_AUTHOR_DATE="$((NOW - 8 * DAY)) +0000" GIT_COMMITTER_DATE="$((NOW - 8 * DAY)) +0000" \
  git -C "$r18" commit --allow-empty -q -m "empty between"
bump_file "$r18/src/a.py" "edit1"
commit_at "$r18" $((NOW - 5 * DAY)) "edit a"
GIT_AUTHOR_DATE="$((NOW - 2 * DAY)) +0000" GIT_COMMITTER_DATE="$((NOW - 2 * DAY)) +0000" \
  git -C "$r18" commit --allow-empty -q -m "empty after"
write_lines "$TMP/ext-target.py" 50
rm "$r18/src/replaced.py"
ln -s "$TMP/ext-target.py" "$r18/src/replaced.py"

jq_check "case 18a: empty commits parse, replaced symlink skipped, extensionless README/LICENSE skipped" \
  "$("$SCOUT" "$r18" --json --min-lines 50 --min-files 2 --now "$NOW")" \
  '.summary.counted_files == 2 and .summary.counted_lines == 61 and .summary.skipped_non_code_files == 2 and .summary.churn_commits == 2 and .candidates[0].dir == "src" and .candidates[0].churn == 3'

cat >"$TMP/norm-edges.json" <<'EOF'
{"edges":[
  {"from":"./a/../core/c1.ts","to":"edge/e1.ts"},
  {"from":"core/c1.ts","to":"./b/../edge/e1.ts"},
  {"from":"edge\\e2.ts","to":"./core/c2.ts"},
  {"from":"../escape.ts","to":"core/c3.ts"},
  {"from":"/abs/path.ts","to":"core/c4.ts"},
  {"from":"C:\\win\\path.ts","to":"core/c5.ts"},
  {"from":"node_modules","to":"core/c1.ts"},
  {"from":"core/c2.ts","to":"node_modules"},
  {"from":"core/c3.ts","to":"pkg/node_modules/x.js"}
]}
EOF

jq_check "case 18b: import-graph canonicalizes ./../ paths, deduplicates edges, and filters escapes/abs/node_modules" \
  "$("$SCOUT" "$r12" --json --min-lines 100 --min-files 5 --import-graph "$TMP/norm-edges.json" --now "$NOW")" \
  'def bydir(d): (.candidates[] | select(.dir == d)); bydir("core").fan_in == 1 and bydir("core").fan_out == 1 and bydir("edge").fan_in == 1 and bydir("edge").fan_out == 1'

# --- 19. Skewed-date bridge rename (H1) ---------------------------------------
r19="$TMP/r19-skewed-rename"
init_repo "$r19"
write_lines "$r19/mod/old.py" 30 "moved_body"
write_lines "$r19/mod/keep.py" 30 "keep_body"
commit_at "$r19" $((NOW - 5 * DAY)) "commit 1: add old and keep in-window"
git -C "$r19" mv mod/old.py mod/new.py
commit_at "$r19" $((NOW - 400 * DAY)) "commit 2: skewed-date rename old -> new"
bump_file "$r19/mod/new.py" "edit_new"
commit_at "$r19" $((NOW - 2 * DAY)) "commit 3: edit new in-window"

jq_check "case 19: skewed-date bridge rename older than cutoff preserves in-window lineage (churn == 3)" \
  "$("$SCOUT" "$r19" --json --churn-days 30 --coupling-days 30 --min-lines 50 --min-files 2 --now "$NOW")" \
  '.summary.churn_commits == 2 and .candidates[0].dir == "mod" and .candidates[0].churn == 3'

# --- 20. Merge-only rename via first-parent linear history (H2) ---------------
r20="$TMP/r20-merge-rename"
init_repo "$r20"
write_lines "$r20/old_m/item.py" 40 "item_body"
write_lines "$r20/new_m/keep.py" 40 "keep_body"
commit_at "$r20" "$T_OLD" "init merge-rename fixture"
git -C "$r20" checkout -q -b side
bump_file "$r20/new_m/keep.py" "side_edit"
commit_at "$r20" $((NOW - 12 * DAY)) "side edit keep"
git -C "$r20" checkout -q main
bump_file "$r20/old_m/item.py" "main_edit"
commit_at "$r20" $((NOW - 10 * DAY)) "first-parent edit old_m/item"
git -C "$r20" merge --no-ff --no-commit -q side
git -C "$r20" mv old_m/item.py new_m/item.py
commit_at "$r20" $((NOW - 4 * DAY)) "merge with merge-only rename"
git -C "$r20" config log.diffMerges off

jq_check "case 20: merge-only rename attributes pre-merge first-parent commit to current dir (even with log.diffMerges=off)" \
  "$("$SCOUT" "$r20" --json --min-lines 50 --min-files 2 --now "$NOW")" \
  '.summary.churn_commits == 2 and .candidates[0].dir == "new_m" and .candidates[0].churn == 3'

# --- 21. Index-only staged re-add after committed deletion (M1) ---------------
r21="$TMP/r21-staged-readd"
init_repo "$r21"
write_lines "$r21/mod/keep.py" 30 "keep_body"
write_lines "$r21/mod/reborn.py" 30 "v1_body"
commit_at "$r21" "$T_OLD" "init reborn fixture"
bump_file "$r21/mod/reborn.py" "e1"
commit_at "$r21" $((NOW - 10 * DAY)) "edit reborn 1"
bump_file "$r21/mod/reborn.py" "e2"
commit_at "$r21" $((NOW - 8 * DAY)) "edit reborn 2"
git -C "$r21" rm -q mod/reborn.py
commit_at "$r21" $((NOW - 5 * DAY)) "delete reborn"
write_lines "$r21/mod/reborn.py" 30 "v2_body"
git -C "$r21" add mod/reborn.py

jq_check "case 21: staged re-add after committed deletion counts size/files with churn == 0" \
  "$("$SCOUT" "$r21" --json --min-lines 50 --min-files 2 --now "$NOW")" \
  '.summary.counted_files == 2 and .summary.counted_lines == 60 and .summary.churn_commits == 0 and .candidates[0].dir == "mod" and .candidates[0].files == 2 and .candidates[0].lines == 60 and .candidates[0].churn == 0'

# --- 22. Post-norm drive paths, corrupt HEAD, strict git-log parser (M2+M4+M5)
cat >"$TMP/win-norm-edges.json" <<'EOF'
{"edges":[
  {"from":"core/c1.ts","to":"edge/e1.ts"},
  {"from":"./C:/win.ts","to":"core/c1.ts"},
  {"from":"src/../D:/win.ts","to":"core/c2.ts"},
  {"from":"core/c3.ts","to":"./C:/out.ts"},
  {"from":"core/c4.ts","to":"src/../D:/out.ts"}
]}
EOF

jq_check "case 22a: post-normalization Windows drive paths rejected in import graph" \
  "$("$SCOUT" "$r12" --json --min-lines 100 --min-files 5 --import-graph "$TMP/win-norm-edges.json" --now "$NOW")" \
  'def bydir(d): (.candidates[] | select(.dir == d)); bydir("core").fan_in == 0 and bydir("core").fan_out == 1 and bydir("edge").fan_in == 1 and bydir("edge").fan_out == 0'

r22="$TMP/r22-corrupt-head"
init_repo "$r22"
mkdir -p "$r22/.git/refs/heads"
blob_sha=$(printf 'not a commit\n' | git -C "$r22" hash-object -w --stdin)
printf '%s\n' "$blob_sha" > "$r22/.git/refs/heads/broken"
git -C "$r22" symbolic-ref HEAD refs/heads/broken
run_expect_2 "case 22b1: corrupt loose ref pointing to blob exits 2 even with zero windows" \
  "$r22" --churn-days 0 --coupling-days 0 --now "$NOW"

printf 'not-a-sha\n' > "$r22/.git/refs/heads/corrupt"
git -C "$r22" symbolic-ref HEAD refs/heads/corrupt
run_expect_2 "case 22b2: malformed loose ref exits 2 even with zero windows" \
  "$r22" --churn-days 0 --coupling-days 0 --now "$NOW"

out22b3=$("$SCOUT" "$r3" --json --churn-days 0 --coupling-days 0 --now "$NOW" 2>"$TMP/err22b3"); rc=$?
if [ "$rc" = 0 ] && [ ! -s "$TMP/err22b3" ]; then
  jq_check "case 22b3: genuine unborn branch with zero windows exits 0" "$out22b3" \
    '.schema_version == 1 and (.candidates | length == 0)'
else
  bad "case 22b3: genuine unborn branch with zero windows (rc=$rc)"
fi

r22t="$TMP/r22-tag-shadow"
init_repo "$r22t"
write_lines "$r22t/mod/f1.py" 30
commit_at "$r22t" $((NOW - 2 * DAY)) "init tag/shadow fixture"
commit_sha=$(git -C "$r22t" rev-parse HEAD)
GIT_COMMITTER_DATE="$((NOW - 2 * DAY)) +0000" git -C "$r22t" -c tag.gpgsign=false tag -a v1 -m "tag"
tag_oid=$(git -C "$r22t" rev-parse v1)
printf '%s\n' "$tag_oid" > "$r22t/.git/refs/heads/tagref"
git -C "$r22t" symbolic-ref HEAD refs/heads/tagref
run_expect_2 "case 22b4: annotated tag OID in loose branch ref exits 2 even with zero windows" \
  "$r22t" --churn-days 0 --coupling-days 0 --now "$NOW"

mkdir -p "$r22t/.git/refs/tags"
printf '%s\n' "$commit_sha" > "$r22t/.git/refs/tags/HEAD"
printf 'not-a-sha\n' > "$r22t/.git/refs/heads/corrupt"
git -C "$r22t" symbolic-ref HEAD refs/heads/corrupt
run_expect_2 "case 22b5: corrupt HEAD with shadow refs/tags/HEAD exits 2" \
  "$r22t" --now "$NOW"

git -C "$r22t" symbolic-ref HEAD refs/heads/unborn_shadow
out22b6=$("$SCOUT" "$r22t" --json --min-lines 1 --min-files 1 --now "$NOW" 2>"$TMP/err22b6"); rc=$?
if [ "$rc" = 0 ] && [ ! -s "$TMP/err22b6" ]; then
  jq_check "case 22b6: unborn HEAD with shadow refs/tags/HEAD exits 0 with zero history" "$out22b6" \
    '.summary.churn_commits == 0 and .summary.coupling_commits == 0'
else
  bad "case 22b6: unborn HEAD with shadow refs/tags/HEAD (rc=$rc)"
fi

if python3 -I -B - "$SCOUT" <<'PYEOF'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("split_scout_mod", sys.argv[1])
spec = importlib.util.spec_from_loader("split_scout_mod", loader)
assert spec is not None
mod = importlib.util.module_from_spec(spec)
sys.modules["split_scout_mod"] = mod
loader.exec_module(mod)
bad_inputs = [
    ("missing_nul", b"COMMIT\x1fdeadbeef\x1f1700000000\x00\nM\x00a.py"),
    ("bogus_status", b"COMMIT\x1fdeadbeef\x1f1700000000\x00\nMgarbage\x00a.py\x00"),
    ("truncated_rename", b"COMMIT\x1fdeadbeef\x1f1700000000\x00\nR100\x00old.py\x00"),
]
for label, payload in bad_inputs:
    try:
        mod.parse_git_log_z(payload)
    except mod.ScoutError:
        continue
    raise SystemExit(f"expected ScoutError for {label}")
PYEOF
then
  ok "case 22c: parse_git_log_z rejects missing trailing NUL, bogus status token, and truncated rename"
else
  bad "case 22c: parse_git_log_z strict framing/status validation"
fi

# --- 23. Chunked line counts: chunk edges, a missing final newline, an early and a late NUL ---
r23="$TMP/r23-big"
init_repo "$r23"
mkdir -p "$r23/big"
awk 'BEGIN { for (i = 0; i < 70000; i++) print "abcdefghijklmnop" }' >"$r23/big/long.py"
printf 'tail' >>"$r23/big/long.py"
awk 'BEGIN { for (i = 0; i < 524288; i++) print "x" }' >"$r23/big/edge.py"
awk 'BEGIN { for (i = 0; i < 3000; i++) print "line text here" }' >"$r23/big/late.py"
printf '\000\n' >>"$r23/big/late.py"
head -c 8191 /dev/zero | tr '\0' 'a' >"$r23/big/early.py"
printf '\000\nmore text\n' >>"$r23/big/early.py"
commit_at "$r23" "$T_OLD" "init big-file fixture"

want23=0
for f in long.py edge.py late.py; do
  n=$(wc -l <"$r23/big/$f")
  if [ "$(tail -c1 "$r23/big/$f" | od -An -tx1 | tr -d ' ')" != "0a" ]; then n=$((n + 1)); fi
  want23=$((want23 + n))
done
jq_check "case 23a: chunked line counts match wc across chunk edges, and only an early NUL is binary" \
  "$("$SCOUT" "$r23" --json --min-lines 1 --min-files 1 --now "$NOW")" \
  '.summary.counted_files == 3 and .summary.skipped_binary_files == 1 and .summary.counted_lines == $want' \
  --argjson want "$want23"

echo ""
if [ "$fail" -eq 0 ]; then
  echo "split-scout.probe: ALL PASSED"
  exit 0
else
  echo "split-scout.probe: FAILED"
  exit 1
fi
