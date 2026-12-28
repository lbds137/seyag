#!/usr/bin/env bash
# Probe for plugins/seyag/bin/parity-matrix-lint:
#   - -h / --help usage and no side effects
#   - valid matrix (parity, gap: TASK-N, by-design: reason, '-' Files) + --json
#   - duplicate Row ID, bad Row ID format, empty required cells
#   - invalid State values (bare gap, gap without ref, bare by-design, unknown)
#   - dead Files glob vs recursive ** glob
#   - optional Layer column (<!-- parity-layers: ... -->, --allowed-layers, empty)
#   - drift check (--diff-base, --pr-body, --pr-body-text, commit log, matrix row edit, uncovered file)
#   - round-1 edge cases (dirty tree, HEAD vs SHA, diverged base merge-base,
#     --no-renames, malformed glob, nested 4-backtick fence, malformed base
#     matrix, escaped-pipe normalization, subdirectory --root)
#   - round-2 edge cases (--harness-columns & <!-- parity-harnesses: ... -->,
#     4-space indented fence line, POSIX [[:class:]] glob rejection, PR body +
#     commit message citation union, parity (<note>) state error text)
#   - round-3 edge cases (comma inside single backtick span, --pr-body file
#     starting with '-')
#   - usage/missing-file/non-git errors (exit 2)
#   - live repo docs/harness-parity.md check
# Usage: bash tests/parity-matrix-lint.probe.sh   (from anywhere)
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$REPO/plugins/seyag/bin/parity-matrix-lint"

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# Hermetic config: no user or project seyag config file and no inherited knob reach the bin.
mkdir -p "$TMP/xdg" "$TMP/home"
export XDG_CONFIG_HOME="$TMP/xdg" HOME="$TMP/home"
unset CLAUDE_PROJECT_DIR SYG_CONFIG

need_bin() {
  if [ ! -x "$BIN" ]; then
    bad "parity-matrix-lint bin missing or not executable: $BIN"
    return 1
  fi
  return 0
}

run_lint() {
  python3 -I -B "$BIN" "$@"
}

init_repo() {
  local dir=$1
  mkdir -p "$dir"
  git init -q "$dir"
  git -C "$dir" config user.name "Test Author"
  git -C "$dir" config user.email "test@example.com"
}

commit_all() {
  local dir=$1 msg=$2
  git -C "$dir" add -A
  git -C "$dir" commit -q -m "$msg"
}

if ! need_bin; then
  exit 1
fi

# 1. -h / --help exits 0 with usage, no side effects.
help_dir="$TMP/help-cwd"
mkdir -p "$help_dir"
out_h=$(cd "$help_dir" && run_lint -h 2>&1); rc_h=$?
out_help=$(cd "$help_dir" && run_lint --help 2>&1); rc_help=$?
leftovers=$(ls -A "$help_dir")
if [ "$rc_h" -eq 0 ] && [ "$rc_help" -eq 0 ] \
  && grep -qF "Usage:" <<<"$out_h" && grep -qF "Usage:" <<<"$out_help" \
  && [ -z "$leftovers" ]; then
  ok "help: -h and --help exit 0 with usage and no side effects"
else
  bad "help: rc_h=$rc_h rc_help=$rc_help leftovers=[$leftovers] out=[$out_h]"
fi

# 2. Valid matrix + --json output.
r_valid="$TMP/valid"
init_repo "$r_valid"
mkdir -p "$r_valid/docs" "$r_valid/src/nested/deep"
printf '#!/usr/bin/env bash\n' >"$r_valid/src/app.sh"
printf '#!/usr/bin/env bash\n' >"$r_valid/src/nested/deep/helper.sh"
cat >"$r_valid/docs/harness-parity.md" <<'EOF'
# Demo Parity Matrix

| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| `DEMO-01` | App entry | `src/app.sh` | Native runner | Adapter runner | `src/app.sh` | `parity` |
| `DEMO-02` | Nested helpers | `src/**/*.sh` | Auto-loaded | Loaded via startup | `src/` | `parity (PR #42)` |
| `DEMO-03` | Pending feature | `src/app.sh` | Supported | Planned | `src/app.sh` | `gap: TASK-123` |
| `DEMO-04` | External surface | `-` | Native UI | Host UI | external | `by-design: host harness owns UI` |
EOF
commit_all "$r_valid" "init valid matrix"

out=$(run_lint --root "$r_valid" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
  ok "valid matrix exits 0 (including parity, gap: TASK-N, by-design, '-' Files, ** glob)"
else
  bad "valid matrix failed (rc=$rc): $out"
fi

jout=$(run_lint --root "$r_valid" --json 2>&1); jrc=$?
if [ "$jrc" -eq 0 ] \
  && jq -e '.ok == true and .rows == 4 and (.errors | length == 0) and (.drift_missing | length == 0) and (.file == "docs/harness-parity.md")' <<<"$jout" >/dev/null 2>&1; then
  ok "valid matrix --json emits ok=true, rows=4, empty errors and drift_missing"
else
  bad "valid matrix --json failed (rc=$jrc): $jout"
fi

# 3. Duplicate Row ID -> exits 1.
r_dup="$TMP/dup"
init_repo "$r_dup"
mkdir -p "$r_dup/docs" "$r_dup/src"
printf 'x\n' >"$r_dup/src/a.sh"
cat >"$r_dup/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | One | `src/a.sh` | C | A | M | parity |
| DEMO-01 | Two | `src/a.sh` | C | A | M | parity |
EOF
commit_all "$r_dup" "dup row"
out=$(run_lint --root "$r_dup" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -qF "DEMO-01" <<<"$out"; then
  ok "duplicate Row ID exits 1 naming DEMO-01"
else
  bad "duplicate Row ID (rc=$rc): $out"
fi

# 4. Bad Row ID format -> exits 1.
r_badid="$TMP/badid"
init_repo "$r_badid"
mkdir -p "$r_badid/docs" "$r_badid/src"
printf 'x\n' >"$r_badid/src/a.sh"
cat >"$r_badid/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| row1 | Bad id | `src/a.sh` | C | A | M | parity |
EOF
commit_all "$r_badid" "bad row id"
out=$(run_lint --root "$r_badid" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -qF "row1" <<<"$out"; then
  ok "bad Row ID format (row1) exits 1"
else
  bad "bad Row ID format (rc=$rc): $out"
fi

# 5. Empty required cells (agy, Claude, Shared mechanism) -> each exits 1.
check_empty_col() {
  local name=$1 claude=$2 agy=$3 mech=$4
  local dir="$TMP/empty-$name"
  init_repo "$dir"
  mkdir -p "$dir/docs" "$dir/src"
  printf 'x\n' >"$dir/src/a.sh"
  cat >"$dir/docs/harness-parity.md" <<EOF
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | Surf | \`src/a.sh\` | $claude | $agy | $mech | parity |
EOF
  commit_all "$dir" "empty $name"
  local o r
  o=$(run_lint --root "$dir" 2>&1); r=$?
  if [ "$r" -eq 1 ]; then
    ok "empty $name cell exits 1"
  else
    bad "empty $name cell (rc=$r): $o"
  fi
}
check_empty_col "agy" "C" "" "M"
check_empty_col "Claude" "" "A" "M"
check_empty_col "Shared-mechanism" "C" "A" ""

# 6. Invalid State values -> each exits 1.
check_bad_state() {
  local tag=$1 state=$2
  local dir="$TMP/state-$tag"
  init_repo "$dir"
  mkdir -p "$dir/docs" "$dir/src"
  printf 'x\n' >"$dir/src/a.sh"
  cat >"$dir/docs/harness-parity.md" <<EOF
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | Surf | \`src/a.sh\` | C | A | M | $state |
EOF
  commit_all "$dir" "bad state $tag"
  local o r
  o=$(run_lint --root "$dir" 2>&1); r=$?
  if [ "$r" -eq 1 ]; then
    ok "invalid State '$state' exits 1"
  else
    bad "invalid State '$state' (rc=$r): $o"
  fi
}
check_bad_state "bare-gap" "gap"
check_bad_state "gap-no-ref" "gap: soon"
check_bad_state "bare-by-design" "by-design:"
check_bad_state "short-by-design" "by-design: no"
check_bad_state "unknown-wip" "wip"

# 7. Dead Files glob -> exits 1 naming row ID & glob; recursive ** glob -> exits 0.
r_dead="$TMP/deadglob"
init_repo "$r_dead"
mkdir -p "$r_dead/docs" "$r_dead/src"
printf 'x\n' >"$r_dead/src/a.sh"
cat >"$r_dead/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-09 | Missing files | `src/nope/*.sh` | C | A | M | parity |
EOF
commit_all "$r_dead" "dead glob"
out=$(run_lint --root "$r_dead" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -qF "DEMO-09" <<<"$out" && grep -qF "src/nope/*.sh" <<<"$out"; then
  ok "dead Files glob exits 1 naming DEMO-09 and src/nope/*.sh"
else
  bad "dead Files glob (rc=$rc): $out"
fi

# 8. Optional Layer column: comment directive, undeclared value, --allowed-layers override, empty Layer.
r_layer="$TMP/layers"
init_repo "$r_layer"
mkdir -p "$r_layer/docs" "$r_layer/src"
printf 'x\n' >"$r_layer/src/a.sh"
cat >"$r_layer/docs/harness-parity.md" <<'EOF'
<!-- parity-layers: generic-linux, host-specific -->

| Row | Layer | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | generic-linux | Core | `src/a.sh` | C | A | M | parity |
| DEMO-02 | host-specific | Adapter | `src/a.sh` | C | A | M | gap: #77 |
EOF
commit_all "$r_layer" "layers ok"

out=$(run_lint --root "$r_layer" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
  ok "Layer column with <!-- parity-layers: generic-linux, host-specific --> exits 0"
else
  bad "Layer comment valid (rc=$rc): $out"
fi

# --allowed-layers alpha,beta overrides comment -> generic-linux now fails.
out=$(run_lint --root "$r_layer" --allowed-layers alpha,beta 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -qF "generic-linux" <<<"$out"; then
  ok "--allowed-layers alpha,beta overrides comment and rejects generic-linux"
else
  bad "--allowed-layers override reject (rc=$rc): $out"
fi

# Matrix using alpha passes with --allowed-layers alpha,beta, fails against comment alone.
cat >"$r_layer/docs/harness-parity.md" <<'EOF'
<!-- parity-layers: generic-linux, host-specific -->

| Row | Layer | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | alpha | Core | `src/a.sh` | C | A | M | parity |
EOF
out_bad=$(run_lint --root "$r_layer" 2>&1); rc_bad=$?
out_ok=$(run_lint --root "$r_layer" --allowed-layers alpha,beta 2>&1); rc_ok=$?
if [ "$rc_bad" -eq 1 ] && [ "$rc_ok" -eq 0 ]; then
  ok "undeclared Layer exits 1 against comment; --allowed-layers alpha,beta allows alpha (exit 0)"
else
  bad "Layer override (rc_bad=$rc_bad rc_ok=$rc_ok out_bad=$out_bad out_ok=$out_ok)"
fi

# Layer column present with empty cell -> exits 1.
cat >"$r_layer/docs/harness-parity.md" <<'EOF'
<!-- parity-layers: generic-linux, host-specific -->

| Row | Layer | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 |  | Core | `src/a.sh` | C | A | M | parity |
EOF
out=$(run_lint --root "$r_layer" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -qF "Layer" <<<"$out"; then
  ok "Layer column present with empty cell exits 1"
else
  bad "Layer empty cell (rc=$rc): $out"
fi

# 9. Drift checks (--diff-base).
r_drift="$TMP/drift"
init_repo "$r_drift"
mkdir -p "$r_drift/docs" "$r_drift/src" "$r_drift/lib/sub"
printf 'v1\n' >"$r_drift/src/app.sh"
printf 'v1\n' >"$r_drift/lib/sub/util.sh"
printf 'readme v1\n' >"$r_drift/README.md"
cat >"$r_drift/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/app.sh` | C | A | M | parity |
| DEMO-02 | Lib | `lib/**/*.sh` | C | A | M | gap: TASK-10 |
EOF
commit_all "$r_drift" "base commit"
base_sha=$(git -C "$r_drift" rev-parse HEAD)

# 9a. Touch covered file src/app.sh with no matrix update and no citation in --pr-body -> exits 1.
printf 'v2\n' >"$r_drift/src/app.sh"
commit_all "$r_drift" "update app without citation"
pr_empty="$TMP/pr-empty.md"
printf 'Refactor app internals.\n' >"$pr_empty"
out=$(run_lint --root "$r_drift" --diff-base "$base_sha" --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -qF "DEMO-01" <<<"$out" && grep -qF "src/app.sh" <<<"$out"; then
  ok "drift: covered file without matrix update or PR citation exits 1 naming DEMO-01 and src/app.sh"
else
  bad "drift uncited (rc=$rc): $out"
fi

# Verify --json drift output shape on the same uncited diff.
jout=$(run_lint --root "$r_drift" --diff-base "$base_sha" --pr-body "$pr_empty" --json 2>&1); jrc=$?
if [ "$jrc" -eq 1 ] \
  && jq -e '.ok == false and (.drift_missing | length == 1) and (.drift_missing[0].row == "DEMO-01")' <<<"$jout" >/dev/null 2>&1; then
  ok "drift: --json reports ok=false and drift_missing row DEMO-01"
else
  bad "drift --json (rc=$jrc): $jout"
fi

# 9b. Same diff with "Parity: DEMO-01" in --pr-body -> exits 0 (and --pr-body-text too).
pr_cited="$TMP/pr-cited.md"
printf 'Refactor app.\n\nParity: DEMO-01\n' >"$pr_cited"
out=$(run_lint --root "$r_drift" --diff-base "$base_sha" --pr-body "$pr_cited" 2>&1); rc=$?
out_inline=$(run_lint --root "$r_drift" --diff-base "$base_sha" --pr-body-text "Parity: DEMO-01" 2>&1); rc_inline=$?
if [ "$rc" -eq 0 ] && [ "$rc_inline" -eq 0 ]; then
  ok "drift: citing Parity: DEMO-01 in --pr-body or --pr-body-text exits 0"
else
  bad "drift pr-body cited (rc=$rc rc_inline=$rc_inline out=$out out_inline=$out_inline)"
fi

# 9c. Same diff with DEMO-01 in commit message (no --pr-body) -> exits 0.
git -C "$r_drift" checkout -q -b cite-commit "$base_sha"
printf 'v2-commit\n' >"$r_drift/src/app.sh"
commit_all "$r_drift" "update app (reviewed DEMO-01)"
out=$(run_lint --root "$r_drift" --diff-base "$base_sha" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
  ok "drift: citing DEMO-01 in commit message (no --pr-body) exits 0"
else
  bad "drift commit-msg cited (rc=$rc): $out"
fi

# 9d. Same diff where row DEMO-01 itself was updated in the matrix -> exits 0 without PR body citation.
git -C "$r_drift" checkout -q -b update-matrix "$base_sha"
printf 'v2-matrix\n' >"$r_drift/src/app.sh"
cat >"$r_drift/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/app.sh` | C v2 | A v2 | M | parity (PR #88) |
| DEMO-02 | Lib | `lib/**/*.sh` | C | A | M | gap: TASK-10 |
EOF
commit_all "$r_drift" "update app and refresh matrix"
out=$(run_lint --root "$r_drift" --diff-base "$base_sha" --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
  ok "drift: updating row DEMO-01 in matrix exits 0 without PR body citation"
else
  bad "drift matrix updated (rc=$rc): $out"
fi

# 9e. Touching an uncovered file (README.md) -> exits 0.
git -C "$r_drift" checkout -q -b uncovered "$base_sha"
printf 'readme v2\n' >"$r_drift/README.md"
commit_all "$r_drift" "edit readme only"
out=$(run_lint --root "$r_drift" --diff-base "$base_sha" --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
  ok "drift: touching uncovered file exits 0"
else
  bad "drift uncovered file (rc=$rc): $out"
fi

# 10. Round-1 review edge cases.

# 10a. Dirty working-tree matrix edit does NOT bypass committed drift.
r_dirty="$TMP/r1-dirty"
init_repo "$r_dirty"
mkdir -p "$r_dirty/docs" "$r_dirty/src"
printf 'v1\n' >"$r_dirty/src/app.sh"
cat >"$r_dirty/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/app.sh` | C | A | M | parity |
EOF
commit_all "$r_dirty" "base dirty test"
dirty_base=$(git -C "$r_dirty" rev-parse HEAD)
printf 'v2\n' >"$r_dirty/src/app.sh"
commit_all "$r_dirty" "touch app without matrix update"
cat >"$r_dirty/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/app.sh` | C dirty | A dirty | M | parity |
EOF
out=$(run_lint --root "$r_dirty" --diff-base "$dirty_base" --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -qF "DEMO-01" <<<"$out"; then
  ok "edge 1: dirty working-tree matrix edit does not bypass committed drift"
else
  bad "edge 1 dirty working-tree (rc=$rc): $out"
fi

# 10b. HEAD vs commit SHA equivalence (even with dirty working tree).
dirty_head=$(git -C "$r_dirty" rev-parse HEAD)
j_head=$(run_lint --root "$r_dirty" --diff-base "$dirty_base" --diff-head HEAD --pr-body "$pr_empty" --json 2>&1); rc_head=$?
j_sha=$(run_lint --root "$r_dirty" --diff-base "$dirty_base" --diff-head "$dirty_head" --pr-body "$pr_empty" --json 2>&1); rc_sha=$?
if [ "$rc_head" -eq 1 ] && [ "$rc_sha" -eq 1 ] && [ "$j_head" = "$j_sha" ]; then
  ok "edge 2: --diff-head HEAD and explicit commit SHA produce identical results"
else
  bad "edge 2 HEAD vs SHA (rc_head=$rc_head rc_sha=$rc_sha j_head=$j_head j_sha=$j_sha)"
fi

# 10c. Diverged base branch uses merge-base (changes only on base are ignored).
r_div="$TMP/r1-diverge"
init_repo "$r_div"
mkdir -p "$r_div/docs" "$r_div/src" "$r_div/lib"
printf 'v1\n' >"$r_div/src/app.sh"
printf 'v1\n' >"$r_div/lib/util.sh"
printf 'v1\n' >"$r_div/README.md"
cat >"$r_div/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/app.sh` | C | A | M | parity |
| DEMO-02 | Lib | `lib/util.sh` | C | A | M | parity |
EOF
commit_all "$r_div" "common ancestor"
div_base_branch=$(git -C "$r_div" branch --show-current)
git -C "$r_div" checkout -q -b feature
printf 'v2\n' >"$r_div/README.md"
commit_all "$r_div" "feature edits uncovered readme"
git -C "$r_div" checkout -q "$div_base_branch"
printf 'v2-on-base\n' >"$r_div/lib/util.sh"
commit_all "$r_div" "base diverges on covered lib"
git -C "$r_div" checkout -q feature
out=$(run_lint --root "$r_div" --diff-base "$div_base_branch" --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
  ok "edge 3: diverged base branch uses merge-base and ignores base-only commits"
else
  bad "edge 3 diverged base (rc=$rc): $out"
fi

# 10d. Renamed file (--no-renames) flags the old row.
r_ren="$TMP/r1-rename"
init_repo "$r_ren"
mkdir -p "$r_ren/docs" "$r_ren/src/old"
printf 'keep\n' >"$r_ren/src/old/keep.sh"
printf 'line1\nline2\nline3\nline4\nline5\n' >"$r_ren/src/old/move.sh"
cat >"$r_ren/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | Old dir | `src/old/*.sh` | C | A | M | parity |
EOF
commit_all "$r_ren" "base rename test"
ren_base=$(git -C "$r_ren" rev-parse HEAD)
mkdir -p "$r_ren/other"
git -C "$r_ren" mv src/old/move.sh other/move.sh
commit_all "$r_ren" "rename file out of covered glob"
out=$(run_lint --root "$r_ren" --diff-base "$ren_base" --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -qF "DEMO-01" <<<"$out" && grep -qF "src/old/move.sh" <<<"$out"; then
  ok "edge 4: renamed file (--no-renames) flags old row DEMO-01 for src/old/move.sh"
else
  bad "edge 4 renamed file (rc=$rc): $out"
fi

# 10e. Malformed glob [z-a] exits 1 with a row-level error (no traceback crash).
r_badglob="$TMP/r1-badglob"
init_repo "$r_badglob"
mkdir -p "$r_badglob/docs" "$r_badglob/src"
printf 'x\n' >"$r_badglob/src/a.sh"
cat >"$r_badglob/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | Bad glob | `src/[z-a].sh` | C | A | M | parity |
EOF
commit_all "$r_badglob" "malformed glob"
jout=$(run_lint --root "$r_badglob" --json 2>&1); jrc=$?
if [ "$jrc" -eq 1 ] \
  && jq -e '.ok == false and (.errors | length >= 1)' <<<"$jout" >/dev/null 2>&1 \
  && grep -qF "DEMO-01" <<<"$jout"; then
  ok "edge 5: malformed glob [z-a] exits 1 with structured row-level error"
else
  bad "edge 5 malformed glob (rc=$jrc): $jout"
fi

# 10f. 4-backtick fence containing a 3-backtick example table is ignored.
r_fence="$TMP/r1-fence"
init_repo "$r_fence"
mkdir -p "$r_fence/docs" "$r_fence/src"
printf 'x\n' >"$r_fence/src/a.sh"
cat >"$r_fence/docs/harness-parity.md" <<'EOF'
# Fence Example

````markdown
```markdown
inner block
```
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| FAKE-99 | Example | `nope/*.sh` | C | A | M | invalid |
````

| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | Real | `src/a.sh` | C | A | M | parity |
EOF
commit_all "$r_fence" "nested 4-backtick fence"
jout=$(run_lint --root "$r_fence" --json 2>&1); jrc=$?
if [ "$jrc" -eq 0 ] \
  && jq -e '.ok == true and .rows == 1' <<<"$jout" >/dev/null 2>&1; then
  ok "edge 6: 4-backtick fence containing 3-backtick block and example table is ignored"
else
  bad "edge 6 4-backtick fence (rc=$jrc): $jout"
fi

# 10g. Malformed historical matrix at base ref exits 2.
r_badbase="$TMP/r1-badbase"
init_repo "$r_badbase"
mkdir -p "$r_badbase/docs" "$r_badbase/src"
printf 'v1\n' >"$r_badbase/src/app.sh"
cat >"$r_badbase/docs/harness-parity.md" <<'EOF'
# Broken Historical Matrix

No valid parity matrix table exists here.
EOF
commit_all "$r_badbase" "malformed base matrix"
bad_base_sha=$(git -C "$r_badbase" rev-parse HEAD)
printf 'v2\n' >"$r_badbase/src/app.sh"
cat >"$r_badbase/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/app.sh` | C | A | M | parity |
EOF
commit_all "$r_badbase" "fix matrix in head"
out=$(run_lint --root "$r_badbase" --diff-base "$bad_base_sha" --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 2 ]; then
  ok "edge 7: malformed historical matrix at base ref exits 2"
else
  bad "edge 7 malformed historical matrix (rc=$rc): $out"
fi

# 10h. Escaped-pipe cell boundary distinguishes A\|B | C from A | B\|C.
r_pipe="$TMP/r1-pipe"
init_repo "$r_pipe"
mkdir -p "$r_pipe/docs" "$r_pipe/src"
printf 'v1\n' >"$r_pipe/src/app.sh"
cat >"$r_pipe/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/app.sh` | A\|B | C | M | parity |
EOF
commit_all "$r_pipe" "base escaped pipe"
pipe_base=$(git -C "$r_pipe" rev-parse HEAD)
printf 'v2\n' >"$r_pipe/src/app.sh"
cat >"$r_pipe/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/app.sh` | A | B\|C | M | parity |
EOF
commit_all "$r_pipe" "shift escaped pipe across columns"
out=$(run_lint --root "$r_pipe" --diff-base "$pipe_base" --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
  ok "edge 8: escaped-pipe cell boundary distinguishes A\\|B | C from A | B\\|C"
else
  bad "edge 8 escaped-pipe boundary (rc=$rc): $out"
fi

# 10i. Subdirectory --root normalizes to repo toplevel and exits 0.
jout=$(run_lint --root "$r_valid/src/nested" --json 2>&1); jrc=$?
if [ "$jrc" -eq 0 ] \
  && jq -e '.ok == true and .rows == 4 and .file == "docs/harness-parity.md"' <<<"$jout" >/dev/null 2>&1; then
  ok "edge 9: subdirectory --root normalizes to repo toplevel and exits 0"
else
  bad "edge 9 subdir root (rc=$jrc): $jout"
fi

# 10j. Round-2 review edge cases.

# edge 10: --harness-columns and <!-- parity-harnesses: ... --> validate
# non-Claude/non-agy matrices and reject missing configured harness columns.
r_hc="$TMP/r2-harness-cols"
init_repo "$r_hc"
mkdir -p "$r_hc/docs" "$r_hc/src"
printf 'x\n' >"$r_hc/src/a.sh"
cat >"$r_hc/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | ToolA | ToolB | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/a.sh` | Impl A | Impl B | `src/a.sh` | parity |
EOF
commit_all "$r_hc" "custom harness columns via cli"
out_hc_ok=$(run_lint --root "$r_hc" --harness-columns "ToolA, ToolB" 2>&1); rc_hc_ok=$?
out_hc_miss=$(run_lint --root "$r_hc" --harness-columns "ToolA, ToolC" 2>&1); rc_hc_miss=$?
out_hc_empty=$(run_lint --root "$r_hc" --harness-columns "" 2>&1); rc_hc_empty=$?

cat >"$r_hc/docs/harness-parity.md" <<'EOF'
<!-- parity-harnesses: ToolA, ToolB -->

| Row | Surface | Files | ToolA | ToolB | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/a.sh` | Impl A | Impl B | `src/a.sh` | parity |
EOF
out_hc_cmt=$(run_lint --root "$r_hc" 2>&1); rc_hc_cmt=$?

cat >"$r_hc/docs/harness-parity.md" <<'EOF'
<!-- parity-harnesses: ToolA, ToolB -->

| Row | Surface | Files | ToolA | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/a.sh` | Impl A | `src/a.sh` | parity |
EOF
out_hc_cmt_miss=$(run_lint --root "$r_hc" 2>&1); rc_hc_cmt_miss=$?

if [ "$rc_hc_ok" -eq 0 ] && [ "$rc_hc_miss" -eq 1 ] && [ "$rc_hc_empty" -eq 2 ] \
  && [ "$rc_hc_cmt" -eq 0 ] && [ "$rc_hc_cmt_miss" -eq 1 ]; then
  ok "edge 10: --harness-columns and <!-- parity-harnesses: ... --> validate custom matrices and reject missing columns"
else
  bad "edge 10 harness columns (rc_ok=$rc_hc_ok rc_miss=$rc_hc_miss rc_empty=$rc_hc_empty rc_cmt=$rc_hc_cmt rc_cmt_miss=$rc_hc_cmt_miss out=$out_hc_ok|$out_hc_miss|$out_hc_empty|$out_hc_cmt|$out_hc_cmt_miss)"
fi

# edge 11: 4-space indented ``` line does NOT open a fence and hide the matrix.
r_indent="$TMP/r2-indent-fence"
init_repo "$r_indent"
mkdir -p "$r_indent/docs" "$r_indent/src"
printf 'x\n' >"$r_indent/src/a.sh"
cat >"$r_indent/docs/harness-parity.md" <<'EOF'
# Indented Code Block Example

    ```
    not a fenced code block opener

| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | Real | `src/a.sh` | C | A | M | parity |
EOF
commit_all "$r_indent" "4-space indented backticks"
jout=$(run_lint --root "$r_indent" --json 2>&1); jrc=$?
if [ "$jrc" -eq 0 ] \
  && jq -e '.ok == true and .rows == 1' <<<"$jout" >/dev/null 2>&1; then
  ok "edge 11: 4-space indented backtick line does not open a fence or hide the matrix"
else
  bad "edge 11 4-space fence (rc=$jrc): $jout"
fi

# edge 12: POSIX character class [[:alpha:]]*.sh exits 1 with structured error naming DEMO-01 and POSIX.
r_posix="$TMP/r2-posix-glob"
init_repo "$r_posix"
mkdir -p "$r_posix/docs" "$r_posix/src"
printf 'x\n' >"$r_posix/src/a.sh"
cat >"$r_posix/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | POSIX glob | `src/[[:alpha:]]*.sh` | C | A | M | parity |
EOF
commit_all "$r_posix" "posix character class glob"
jout=$(run_lint --root "$r_posix" --json 2>&1); jrc=$?
if [ "$jrc" -eq 1 ] \
  && jq -e '.ok == false and (.errors | length >= 1)' <<<"$jout" >/dev/null 2>&1 \
  && grep -qF "DEMO-01" <<<"$jout" \
  && grep -qF "POSIX" <<<"$jout"; then
  ok "edge 12: POSIX character class [[:alpha:]]*.sh exits 1 naming DEMO-01 and POSIX"
else
  bad "edge 12 posix glob (rc=$jrc): $jout"
fi

# edge 13: with BOTH empty --pr-body AND a commit message citing DEMO-01, drift passes (union).
r_union="$TMP/r2-citation-union"
init_repo "$r_union"
mkdir -p "$r_union/docs" "$r_union/src"
printf 'v1\n' >"$r_union/src/app.sh"
cat >"$r_union/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/app.sh` | C | A | M | parity |
EOF
commit_all "$r_union" "base union test"
union_base=$(git -C "$r_union" rev-parse HEAD)
printf 'v2\n' >"$r_union/src/app.sh"
commit_all "$r_union" "update app (reviewed DEMO-01)"
pr_blank="$TMP/pr-blank.md"
: >"$pr_blank"
out_f=$(run_lint --root "$r_union" --diff-base "$union_base" --pr-body "$pr_blank" 2>&1); rc_f=$?
out_t=$(run_lint --root "$r_union" --diff-base "$union_base" --pr-body-text "" 2>&1); rc_t=$?
if [ "$rc_f" -eq 0 ] && [ "$rc_t" -eq 0 ]; then
  ok "edge 13: empty --pr-body / --pr-body-text unions with commit message citing DEMO-01 (exit 0)"
else
  bad "edge 13 citation union (rc_f=$rc_f rc_t=$rc_t out_f=$out_f out_t=$out_t)"
fi

# edge 14: validate_state error text mentions 'parity (<note>)'.
r_stnote="$TMP/r2-state-note"
init_repo "$r_stnote"
mkdir -p "$r_stnote/docs" "$r_stnote/src"
printf 'x\n' >"$r_stnote/src/a.sh"
cat >"$r_stnote/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/a.sh` | C | A | M | wip |
EOF
commit_all "$r_stnote" "invalid state error text"
out=$(run_lint --root "$r_stnote" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -qF "parity (<note>)" <<<"$out"; then
  ok "edge 14: validate_state error text mentions parity (<note>)"
else
  bad "edge 14 state error text (rc=$rc): $out"
fi

# 10k. Round-3 review edge cases.

# edge 15: comma inside a single backtick span exits 1 with wrap-each-glob-in-backticks hint.
r_bt="$TMP/r3-backtick-comma"
init_repo "$r_bt"
mkdir -p "$r_bt/docs" "$r_bt/src"
printf 'x\n' >"$r_bt/src/a.sh"
printf 'y\n' >"$r_bt/src/b.sh"
cat >"$r_bt/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/a.sh, src/b.sh` | C | A | M | parity |
EOF
commit_all "$r_bt" "comma inside single backtick span"
out=$(run_lint --root "$r_bt" 2>&1); rc=$?
if [ "$rc" -eq 1 ] \
  && grep -qF "wrap each path/glob in its own backticks" <<<"$out" \
  && ! grep -qF "matched 0 files" <<<"$out"; then
  ok "edge 15: comma inside single backtick span exits 1 with wrap-each-glob-in-backticks hint"
else
  bad "edge 15 backtick comma (rc=$rc): $out"
fi

# edge 16: --pr-body file whose body starts with '-' (e.g. --draft) exits 0 when citing row ID.
r_dash="$TMP/r3-dash-pr-body"
init_repo "$r_dash"
mkdir -p "$r_dash/docs" "$r_dash/src"
printf 'v1\n' >"$r_dash/src/app.sh"
cat >"$r_dash/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| SYG-01 | App | `src/app.sh` | C | A | M | parity |
EOF
commit_all "$r_dash" "base dash pr body test"
dash_base=$(git -C "$r_dash" rev-parse HEAD)
printf 'v2\n' >"$r_dash/src/app.sh"
commit_all "$r_dash" "update app without commit citation"
pr_dash="$TMP/pr-dash.md"
printf '%s\n%s\n' '--draft' 'Parity: SYG-01' >"$pr_dash"
out=$(run_lint --root "$r_dash" --diff-base "$dash_base" --pr-body "$pr_dash" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
  ok "edge 16: --pr-body file starting with '--draft' and citing SYG-01 exits 0"
else
  bad "edge 16 dash pr-body (rc=$rc): $out"
fi

# edge 17: merge-ref (CI) shape — a pinned PR-event base sha plus a merge head.
# The pinned sha sits on the base branch the merge ref merges, so the legacy
# merge-base degenerates to it; the drift must unwrap to the PR's own delta
# (merge-base(HEAD^1, HEAD^2)..HEAD^2) — files and citation text alike.
r_mr="$TMP/r4-mergeref"
init_repo "$r_mr"
mkdir -p "$r_mr/docs" "$r_mr/src" "$r_mr/lib"
printf 'v1\n' >"$r_mr/src/app.sh"
printf 'v1\n' >"$r_mr/lib/util.sh"
cat >"$r_mr/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/app.sh` | C | A | M | parity |
| DEMO-02 | Lib | `lib/**/*.sh` | C | A | M | parity |
EOF
commit_all "$r_mr" "base commit"
mr_pinned=$(git -C "$r_mr" rev-parse HEAD)
mr_base_branch=$(git -C "$r_mr" branch --show-current)
printf 'v2\n' >"$r_mr/lib/util.sh"
commit_all "$r_mr" "release lands on base while PR open (reviewed DEMO-01)"
git -C "$r_mr" checkout -q -b side "$mr_pinned"
printf 'v2\n' >"$r_mr/src/app.sh"
commit_all "$r_mr" "pr edits app only, no citation"
git -C "$r_mr" checkout -q "$mr_base_branch"
git -C "$r_mr" merge -q --no-ff --no-edit side

# 17a: uncited PR — only the PR's own drift may flag (at base the ballooned
# range flags base-side DEMO-02 and masks DEMO-01 behind the base-side cite).
out=$(run_lint --root "$r_mr" --diff-base "$mr_pinned" --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -qF "DEMO-01" <<<"$out" && grep -qF "src/app.sh" <<<"$out" \
  && ! grep -qF "DEMO-02" <<<"$out" && ! grep -qF "lib/util.sh" <<<"$out"; then
  ok "edge 17a: merge-ref head drift-checks the PR delta only (DEMO-01 flagged, base-side DEMO-02 not)"
else
  bad "edge 17a merge-ref unwrap (rc=$rc): $out"
fi

# 17b: citing both rows in the PR body exits 0 (green at base too: at base the
# ballooned range needs DEMO-02 cited as well, and this body cites it).
pr_mr="$TMP/pr-mergeref.md"
printf 'Parity: DEMO-01\nParity: DEMO-02\n' >"$pr_mr"
out=$(run_lint --root "$r_mr" --diff-base "$mr_pinned" --pr-body "$pr_mr" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
  ok "edge 17b: merge-ref head with both rows cited in the PR body exits 0"
else
  bad "edge 17b merge-ref cited (rc=$rc): $out"
fi

# 17c: single-parent head (the PR branch itself) keeps the legacy path.
git -C "$r_mr" checkout -q side
out=$(run_lint --root "$r_mr" --diff-base "$mr_pinned" --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -qF "DEMO-01" <<<"$out" && ! grep -qF "DEMO-02" <<<"$out"; then
  ok "edge 17c: single-parent head keeps the legacy merge-base drift path"
else
  bad "edge 17c legacy single-parent (rc=$rc): $out"
fi

# edge 17d-17g: two- and three-parent heads that are not PR merge refs keep the
# merge-base(base, head)..head path.
r_sm="$TMP/r4-sidemerge"
init_repo "$r_sm"
mkdir -p "$r_sm/docs" "$r_sm/src" "$r_sm/lib"
printf 'v1\n' >"$r_sm/src/app.sh"
printf 'v1\n' >"$r_sm/lib/util.sh"
cat >"$r_sm/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/app.sh` | C | A | M | parity |
| DEMO-02 | Lib | `lib/**/*.sh` | C | A | M | parity |
EOF
commit_all "$r_sm" "base commit"
sm_root=$(git -C "$r_sm" rev-parse HEAD)
sm_base_branch=$(git -C "$r_sm" branch --show-current)
git -C "$r_sm" checkout -q -b side "$sm_root"
printf 'v2\n' >"$r_sm/src/app.sh"
commit_all "$r_sm" "branch edits app only, no citation"
git -C "$r_sm" checkout -q "$sm_base_branch"
printf 'v2\n' >"$r_sm/lib/util.sh"
commit_all "$r_sm" "base branch edits lib"
sm_tip=$(git -C "$r_sm" rev-parse HEAD)
git -C "$r_sm" checkout -q side
git -C "$r_sm" merge -q --no-ff --no-edit "$sm_base_branch"

# side_only ROW LABEL BASE: the branch's own drift flags, the merged-in base does not.
side_only() {
  local row=$1 label=$2 base=$3 o r
  o=$(run_lint --root "$r_sm" --diff-base "$base" --diff-head side --pr-body "$pr_empty" 2>&1); r=$?
  if [ "$r" -eq 1 ] && grep -qF "DEMO-01" <<<"$o" && grep -qF "src/app.sh" <<<"$o" \
    && ! grep -qF "DEMO-02" <<<"$o" && ! grep -qF "lib/util.sh" <<<"$o"; then
    ok "edge $row: $label"
  else
    bad "edge $row (rc=$r): $o"
  fi
}
side_only 17d "branch tip that merged the base tip drift-checks its own changes" "$sm_tip"

git -C "$r_sm" checkout -q "$sm_base_branch"
printf 'v3\n' >"$r_sm/lib/util.sh"
commit_all "$r_sm" "base branch edits lib again"
side_only 17e "branch tip that merged an older base tip drift-checks its own changes" \
  "$(git -C "$r_sm" rev-parse HEAD)"

# 17f: two-parent head whose second parent is already on the first parent's line.
git -C "$r_sm" checkout -q -b contained "$sm_root"
printf 'v2-contained\n' >"$r_sm/src/app.sh"
commit_all "$r_sm" "edit app, no citation"
sm_contained=$(git -C "$r_sm" commit-tree "contained^{tree}" -p contained -p "$sm_root" -m "merge an ancestor")
out=$(run_lint --root "$r_sm" --diff-base "$sm_root" --diff-head "$sm_contained" --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -qF "DEMO-01" <<<"$out"; then
  ok "edge 17f: two-parent head with an already-merged second parent is not unwrapped"
else
  bad "edge 17f contained second parent (rc=$rc): $out"
fi

# 17g: octopus head; the app edit arrives through the third parent.
git -C "$r_sm" checkout -q -b oct-lib "$sm_root"
printf 'v2-oct\n' >"$r_sm/lib/util.sh"
commit_all "$r_sm" "edit lib"
git -C "$r_sm" checkout -q -b oct-app "$sm_root"
printf 'v2-oct\n' >"$r_sm/src/app.sh"
commit_all "$r_sm" "edit app, no citation"
git -C "$r_sm" checkout -q -b oct-tree "$sm_root"
printf 'v2-oct\n' >"$r_sm/lib/util.sh"
printf 'v2-oct\n' >"$r_sm/src/app.sh"
commit_all "$r_sm" "combined tree"
sm_octopus=$(git -C "$r_sm" commit-tree "oct-tree^{tree}" -p "$sm_root" -p oct-lib -p oct-app -m "octopus merge")
out=$(run_lint --root "$r_sm" --diff-base "$sm_root" --diff-head "$sm_octopus" --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -qF "DEMO-01" <<<"$out"; then
  ok "edge 17g: octopus head is not unwrapped"
else
  bad "edge 17g octopus head (rc=$rc): $out"
fi

# edge 18: no-common-ancestor heads reach the dedicated UsageError, not the
# generic "git merge-base ... failed: exit 1" run_git error.
r_orph="$TMP/r-orph"
init_repo "$r_orph"
mkdir -p "$r_orph/docs" "$r_orph/src"
printf 'v1\n' >"$r_orph/src/app.sh"
cat >"$r_orph/docs/harness-parity.md" <<'EOF'
| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| DEMO-01 | App | `src/app.sh` | C | A | M | parity |
EOF
commit_all "$r_orph" "base commit"
orph_base=$(git -C "$r_orph" rev-parse HEAD)
orph_base_branch=$(git -C "$r_orph" branch --show-current)
git -C "$r_orph" checkout -q --orphan orphan_br
commit_all "$r_orph" "orphan commit"

# 18a: single-parent head on unrelated history -> no common ancestor (exit 2).
out=$(run_lint --root "$r_orph" --diff-base "$orph_base" --diff-head orphan_br --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 2 ] && grep -qF "no common ancestor between $orph_base and orphan_br" <<<"$out"; then
  ok "edge 18a: single-parent unrelated history reports no common ancestor (exit 2)"
else
  bad "edge 18a unrelated single-parent (rc=$rc): $out"
fi

# 18b: two-parent merge of unrelated histories -> no common ancestor between
# the parents (exit 2).
git -C "$r_orph" checkout -q "$orph_base_branch"
git -C "$r_orph" merge -q --allow-unrelated-histories -X ours -m "merge unrelated" orphan_br
orph_merge=$(git -C "$r_orph" rev-parse HEAD)
out=$(run_lint --root "$r_orph" --diff-base "$orph_base" --diff-head "$orph_merge" --pr-body "$pr_empty" 2>&1); rc=$?
if [ "$rc" -eq 2 ] && grep -qF "no common ancestor between the parents of merge commit $orph_merge" <<<"$out"; then
  ok "edge 18b: merge commit of unrelated histories reports no common ancestor between parents (exit 2)"
else
  bad "edge 18b unrelated merge (rc=$rc): $out"
fi

# 11. Usage / missing file / non-git errors -> exit 2.
non_git="$TMP/non-git"
mkdir -p "$non_git"
err_flag=$(run_lint --no-such-flag 2>&1); rc_flag=$?
err_missing=$(run_lint --root "$r_valid" --file docs/does-not-exist.md 2>&1); rc_missing=$?
err_nongit=$(run_lint --root "$non_git" 2>&1); rc_nongit=$?
if [ "$rc_flag" -eq 2 ] && [ "$rc_missing" -eq 2 ] && [ "$rc_nongit" -eq 2 ]; then
  ok "errors: unknown flag, missing file, and non-git root all exit 2"
else
  bad "exit-2 errors (rc_flag=$rc_flag rc_missing=$rc_missing rc_nongit=$rc_nongit err=$err_flag|$err_missing|$err_nongit)"
fi

# 12. Live repo check on this repo's real docs/harness-parity.md.
out=$(run_lint --root "$REPO" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
  ok "live repo docs/harness-parity.md passes parity-matrix-lint ($out)"
else
  bad "live repo docs/harness-parity.md failed (rc=$rc): $out"
fi

exit "$fail"
