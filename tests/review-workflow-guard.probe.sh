#!/bin/bash
# Fixture check for .github/workflows/claude-code-review.yml: the `Verify the review passed`
# step checks the PR's own changed files via the GitHub PR-files API instead of diffing
# against the default branch's tip (which false-positives on stale-base PRs after an
# unrelated workflow edit lands on the default branch). The probe pins:
#  - step env declares FILES for the PR-files endpoint and does not declare BASE;
#  - step script never invokes git (`git fetch` / `FETCH_HEAD` absent, stub git fails);
#  - normal/stale-base, near-miss filenames, and empty PR file lists pass;
#  - page-1 edits, page-2 edits, and renames away from the workflow file fail closed
#    before fetching comments;
#  - 3000-file truncated responses, API errors, empty/non-array/empty-pages/malformed JSON
#    fail closed before fetching comments.
# The step script is cut from the workflow and run under `bash -e` with stub gh and git.
# Usage: tests/review-workflow-guard.probe.sh   (writes only in a temp dir)

set -uo pipefail
REPO="$(CDPATH="" cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
WF="$REPO/.github/workflows/claude-code-review.yml"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

tmp=$(mktemp -d) || exit 1
trap 'rm -rf -- "$tmp"' EXIT

# job_block JOB: the lines of top-level job JOB (2-space key under jobs:).
job_block() {
  awk -v job="  $1:" '
    $0 == job { on = 1; print; next }
    on && /^  [A-Za-z0-9_-]+:/ { exit }
    on { print }' "$WF"
}
# step_env JOB STEP: the step's `env:` block lines, de-indented.
step_env() {
  job_block "$1" | awk -v step="      - name: $2" '
    $0 == step { on = 1; next }
    on && /^      - / { exit }
    on && /^        env:/ { body = 1; next }
    body && /[^[:space:]]/ && !/^          / { exit }
    body { sub(/^          /, ""); print }'
}
# step_run JOB STEP: the step's `run: |` script, de-indented.
step_run() {
  job_block "$1" | awk -v step="      - name: $2" '
    $0 == step { on = 1; next }
    on && /^      - / { exit }
    on && /^        run: \|[[:space:]]*$/ { body = 1; next }
    body && /[^[:space:]]/ && !/^          / { exit }
    body { sub(/^          /, ""); print }'
}

STEP="Verify the review passed"
SHA="0123456789abcdef0123456789abcdef01234567"
step_env claude-review "$STEP" >"$tmp/env"
step_run claude-review "$STEP" >"$tmp/verify.sh"

# --- G1a. step env declares FILES and does not declare BASE ------------------
expected_files_env="FILES: repos/\${{ github.repository }}/pulls/\${{ github.event.pull_request.number }}/files?per_page=100"
if grep -qxF "$expected_files_env" "$tmp/env" && ! grep -qE '^BASE:' "$tmp/env"; then
  ok "G1a: step env declares FILES for PR-files API and omits BASE"
else
  bad "G1a: step env declares FILES for PR-files API and omits BASE (env: $(tr '\n' ';' <"$tmp/env"))"
fi

# --- G1b. step script never references git fetch or FETCH_HEAD ---------------
if [ -s "$tmp/verify.sh" ] && ! grep -qE 'git fetch|FETCH_HEAD' "$tmp/verify.sh"; then
  ok "G1b: step script does not reference git fetch or FETCH_HEAD"
else
  bad "G1b: step script missing or references git fetch / FETCH_HEAD"
fi

# Stub git: fails loudly if invoked, proving the step never calls git.
cat >"$tmp/git" <<EOF
#!/bin/bash
echo "\$*" >>"$tmp/git_calls"
echo "unexpected git call: \$*" >&2
exit 99
EOF
chmod +x "$tmp/git"

# Stub gh: handles the PR-files and issue-comments paginated API calls; logs every call.
cat >"$tmp/gh" <<EOF
#!/bin/bash
echo "\$*" >>"$tmp/calls"
case "\$*" in
  "api repos/octo/widget/pulls/7/files?per_page=100 --paginate --slurp")
    if [ -n "\${STUB_FILES_FILE:-}" ]; then
      cat "\$STUB_FILES_FILE"
    elif [ -n "\${STUB_FILES_JSON:-}" ]; then
      printf '%s\n' "\$STUB_FILES_JSON"
    fi
    if [ "\${STUB_FILES_FAIL:-}" = 1 ]; then
      [ -z "\${STUB_FILES_FILE:-}\${STUB_FILES_JSON:-}" ] && echo "HTTP 502" >&2
      exit 1
    fi ;;
  "api repos/octo/widget/issues/7/comments?per_page=100 --paginate --slurp")
    printf '%s\n' '[[{"user":{"login":"claude[bot]"},"created_at":"2026-01-01T00:01:00Z","body":"Looks good.\n\nVERDICT: PASS $SHA"}]]' ;;
  *)
    echo "unexpected gh call: \$*" >&2
    exit 1 ;;
esac
EOF
chmod +x "$tmp/gh"

# run_verify FILES_JSON [FILES_FAIL] [FILES_FILE]: runs step script under bash -e.
run_verify() {
  local files_json="${1:-}" files_fail="${2:-}" files_file="${3:-}"
  : >"$tmp/calls"
  : >"$tmp/git_calls"
  PATH="$tmp:$PATH" \
    STUB_FILES_JSON="$files_json" \
    STUB_FILES_FAIL="$files_fail" \
    STUB_FILES_FILE="$files_file" \
    GH_TOKEN=tok \
    SINCE=2026-01-01T00:00:00Z \
    SHA="$SHA" \
    FILES="repos/octo/widget/pulls/7/files?per_page=100" \
    COMMENTS="repos/octo/widget/issues/7/comments?per_page=100" \
    bash -e "$tmp/verify.sh" >"$tmp/log" 2>&1
}

# --- G2. normal / stale-base PR passes without calling git -------------------
run_verify '[[{"filename":"README.md"},{"filename":"tests/foo.sh"}]]'; rc=$?
calls=$(tr '\n' ';' <"$tmp/calls")
expected_calls="api repos/octo/widget/pulls/7/files?per_page=100 --paginate --slurp;api repos/octo/widget/issues/7/comments?per_page=100 --paginate --slurp;"
if [ "$rc" = 0 ] \
  && grep -qF "Review of $SHA passed." "$tmp/log" \
  && [ ! -s "$tmp/git_calls" ] \
  && [ "$calls" = "$expected_calls" ]; then
  ok "G2: normal/stale-base PR passes, never calls git, queries files before comments"
else
  bad "G2: normal/stale-base PR (rc=$rc, git_calls='$(cat "$tmp/git_calls")', calls='$calls', log='$(cat "$tmp/log")')"
fi

# --- G3. near-miss filenames do not false-positive ---------------------------
run_verify '[[{"filename":".github/workflows/claude-code-review.yml.bak"},{"filename":"docs/.github/workflows/claude-code-review.yml"},{"filename":".github/workflows/claude-code-reviewXyml"}]]'; rc=$?
if [ "$rc" = 0 ] && grep -qF "Review of $SHA passed." "$tmp/log" && [ ! -s "$tmp/git_calls" ]; then
  ok "G3: near-miss workflow filenames do not false-positive"
else
  bad "G3: near-miss workflow filenames (rc=$rc, log='$(cat "$tmp/log")')"
fi

# --- G4. empty PR file list passes -------------------------------------------
run_verify '[[]]'; rc=$?
if [ "$rc" = 0 ] && grep -qF "Review of $SHA passed." "$tmp/log" && [ ! -s "$tmp/git_calls" ]; then
  ok "G4: empty PR file list passes"
else
  bad "G4: empty PR file list (rc=$rc, log='$(cat "$tmp/log")')"
fi

# --- G5. PR edits workflow on page 1 -> fails before comments ----------------
run_verify '[[{"filename":".github/workflows/claude-code-review.yml"}]]'; rc=$?
if [ "$rc" != 0 ] \
  && grep -qF "This PR changes the review workflow" "$tmp/log" \
  && ! grep -q 'issues/7/comments' "$tmp/calls"; then
  ok "G5: workflow edit on page 1 fails closed before fetching comments"
else
  bad "G5: workflow edit on page 1 (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G6. PR edits workflow on page 2 -> fails before comments ----------------
run_verify '[[{"filename":"a.md"}],[{"filename":".github/workflows/claude-code-review.yml"}]]'; rc=$?
if [ "$rc" != 0 ] \
  && grep -qF "This PR changes the review workflow" "$tmp/log" \
  && ! grep -q 'issues/7/comments' "$tmp/calls"; then
  ok "G6: workflow edit on page 2 fails closed before fetching comments"
else
  bad "G6: workflow edit on page 2 (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G7. PR renames workflow away -> fails before comments -------------------
run_verify '[[{"filename":".github/workflows/other.yml","status":"renamed","previous_filename":".github/workflows/claude-code-review.yml"}]]'; rc=$?
if [ "$rc" != 0 ] \
  && grep -qF "This PR changes the review workflow" "$tmp/log" \
  && ! grep -q 'issues/7/comments' "$tmp/calls"; then
  ok "G7: rename away from workflow file fails closed before fetching comments"
else
  bad "G7: rename away from workflow file (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G8a. 3000-file truncated response (30x100 pages) -> fails before comments
jq -n '[range(30) as $p | [range(100) | {filename: "p\($p)/f\(.)"}]]' >"$tmp/3000.json"
run_verify "" "" "$tmp/3000.json"; rc=$?
if [ "$rc" != 0 ] \
  && grep -qF "3000" "$tmp/log" \
  && ! grep -q 'issues/7/comments' "$tmp/calls"; then
  ok "G8a: 3000-file truncated PR list (30 pages) fails closed before fetching comments"
else
  bad "G8a: 3000-file truncated PR list (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G8b. 2999-file response (29x100 + 99 pages) -> passes -------------------
jq -n '[range(29) as $p | [range(100) | {filename: "p\($p)/f\(.)"}]] + [[range(99) | {filename: "p29/f\(.)"}]]' >"$tmp/2999.json"
run_verify "" "" "$tmp/2999.json"; rc=$?
if [ "$rc" = 0 ] && grep -qF "Review of $SHA passed." "$tmp/log" && [ ! -s "$tmp/git_calls" ]; then
  ok "G8b: 2999-file PR list (30 pages) passes below truncation threshold"
else
  bad "G8b: 2999-file PR list (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G8c. 3000 files ending with workflow file -> changed takes precedence ---
jq -n '[range(29) as $p | [range(100) | {filename: "p\($p)/f\(.)"}]] + [[range(99) | {filename: "p29/f\(.)"}] + [{filename: ".github/workflows/claude-code-review.yml"}]]' >"$tmp/3000-wf.json"
run_verify "" "" "$tmp/3000-wf.json"; rc=$?
if [ "$rc" != 0 ] \
  && grep -qF "This PR changes the review workflow" "$tmp/log" \
  && ! grep -q 'issues/7/comments' "$tmp/calls"; then
  ok "G8c: workflow match at 3000th entry reports changed (takes precedence over truncated)"
else
  bad "G8c: workflow match at 3000th entry (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G9a. gh api fails -> fails before comments ------------------------------
run_verify "" 1; rc=$?
if [ "$rc" != 0 ] && ! grep -q 'issues/7/comments' "$tmp/calls"; then
  ok "G9a: gh api failure aborts before fetching comments"
else
  bad "G9a: gh api failure (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G9b. gh api returns empty stdout -> fails before comments ---------------
run_verify ""; rc=$?
if [ "$rc" != 0 ] && ! grep -q 'issues/7/comments' "$tmp/calls"; then
  ok "G9b: empty gh api stdout fails closed before fetching comments"
else
  bad "G9b: empty gh api stdout (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G9c. non-array shapes and malformed file records -> fail before comments
g9c_fail=""
for payload in \
  '{}' \
  '[{"message":"bad"}]' \
  '[[{}]]' \
  '[[{"filename":123}]]' \
  '[[{"filename":""}]]' \
  '[[{"filename":".github/workflows/other.yml","status":"renamed"}]]' \
  '[[{"filename":".github/workflows/other.yml","previous_filename":123}]]'; do
  run_verify "$payload"; rc=$?
  if [ "$rc" = 0 ] || grep -q 'issues/7/comments' "$tmp/calls"; then
    g9c_fail="${g9c_fail:+$g9c_fail; }payload=$payload rc=$rc calls=$(tr '\n' ',' <"$tmp/calls")"
  fi
done
if [ -z "$g9c_fail" ]; then
  ok "G9c: non-array shapes and malformed file records fail closed before fetching comments"
else
  bad "G9c: malformed response accepted ($g9c_fail)"
fi

# --- G9d. zero pages ([]) -> fails before comments ---------------------------
run_verify '[]'; rc=$?
if [ "$rc" != 0 ] && ! grep -q 'issues/7/comments' "$tmp/calls"; then
  ok "G9d: zero pages ([]) fails closed before fetching comments"
else
  bad "G9d: zero pages (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G9e. malformed JSON -> fails before comments ----------------------------
run_verify '{not-json'; rc=$?
if [ "$rc" != 0 ] && ! grep -q 'issues/7/comments' "$tmp/calls"; then
  ok "G9e: malformed JSON aborts before fetching comments"
else
  bad "G9e: malformed JSON (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G9f. gh prints valid JSON then exits non-zero -> fails before comments --
run_verify '[[{"filename":"README.md"}]]' 1; rc=$?
if [ "$rc" != 0 ] && ! grep -q 'issues/7/comments' "$tmp/calls"; then
  ok "G9f: gh non-zero exit with valid JSON aborts before fetching comments"
else
  bad "G9f: gh non-zero exit with valid JSON (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

[ "$fail" = 0 ] && echo "review-workflow-guard: all checks passed"
exit "$fail"
