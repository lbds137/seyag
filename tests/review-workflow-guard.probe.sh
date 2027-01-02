#!/bin/bash
# Fixture check for .github/workflows/claude-code-review.yml: review-route's `Check whether
# the review workflow changed` step checks the PR's own changed files via the GitHub PR-files
# API instead of diffing against the default branch's tip (which false-positives on stale-base
# PRs after an unrelated workflow edit lands on the default branch), and claude-review's
# `Verify the review passed` step reads the verdict. The probe pins:
#  - step env declares FILES for the PR-files endpoint and does not declare BASE;
#  - step script never invokes git (`git fetch` / `FETCH_HEAD` absent, stub git fails);
#  - normal/stale-base, near-miss filenames, and empty PR file lists route to normal;
#  - with the switch off, page-1 edits, page-2 edits, and renames away from the workflow file
#    route to skip with a reason;
#  - 3000-file truncated responses, API errors, empty/non-array/empty-pages/malformed JSON
#    fail closed and write no route, even with the switch on `merge`;
#  - only a fresh PASS naming the head commit passes the verdict read;
#  - the verdict step is a labelled skip on route skip, and sets workflow_edit=false only on
#    route normal, or on main-copy with the switch on `merge`;
#  - both prompt copies state which severities block and what may not be loosened.
# The step scripts are cut from the workflow and run under `bash -e` with stub gh and git.
# Usage: tests/review-workflow-guard.probe.sh   (writes only in a temp dir)

set -uo pipefail
REPO="$(CDPATH="" cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
WF="$REPO/.github/workflows/claude-code-review.yml"
# shellcheck source=tests/workflow-steps.sh
. "$REPO/tests/workflow-steps.sh"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

tmp=$(mktemp -d) || exit 1
trap 'rm -rf -- "$tmp"' EXIT

STEP="Check whether the review workflow changed"
SHA="0123456789abcdef0123456789abcdef01234567"
step_env review-route "$STEP" >"$tmp/env"
step_run review-route "$STEP" >"$tmp/changed.sh"
step_run claude-review "Verify the review passed" >"$tmp/verify.sh"
step_run claude-review "Verify the dispatched verdict" >"$tmp/dispatched-verify.sh"

# --- G1a. step env declares FILES and does not declare BASE ------------------
expected_files_env="FILES: repos/\${{ github.repository }}/pulls/\${{ github.event.pull_request.number }}/files?per_page=100"
if grep -qxF "$expected_files_env" "$tmp/env" && ! grep -qE '^BASE:' "$tmp/env"; then
  ok "G1a: step env declares FILES for PR-files API and omits BASE"
else
  bad "G1a: step env declares FILES for PR-files API and omits BASE (env: $(tr '\n' ';' <"$tmp/env"))"
fi

# --- G1b. step script never references git fetch or FETCH_HEAD ---------------
if [ -s "$tmp/changed.sh" ] && ! grep -qE 'git fetch|FETCH_HEAD' "$tmp/changed.sh"; then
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
    printf '%s\n' "\$STUB_COMMENTS" ;;
  *)
    echo "unexpected gh call: \$*" >&2
    exit 1 ;;
esac
EOF
chmod +x "$tmp/gh"

# run_changed FILES_JSON [FILES_FAIL] [FILES_FILE]: runs step script under bash -e, with the
# switch on $SWITCH (default `merge`, the setting under which a missed failure would go on).
run_changed() {
  local files_json="${1:-}" files_fail="${2:-}" files_file="${3:-}"
  : >"$tmp/calls"
  : >"$tmp/git_calls"
  : >"$tmp/out"
  PATH="$tmp:$PATH" \
    STUB_FILES_JSON="$files_json" \
    STUB_FILES_FAIL="$files_fail" \
    STUB_FILES_FILE="$files_file" \
    GH_TOKEN=tok \
    MODE="${SWITCH-merge}" \
    REPO=octo/widget \
    HEAD_REPO=octo/widget \
    BASE_REF=main \
    DEFAULT_BRANCH=main \
    GITHUB_OUTPUT="$tmp/out" \
    FILES="repos/octo/widget/pulls/7/files?per_page=100" \
    bash -e "$tmp/changed.sh" >"$tmp/log" 2>&1
}
is_normal() { [ "$(cat "$tmp/out")" = route=normal ]; }
# no_route: nothing decided, and nothing asked of the API beyond the file list.
no_route() { ! grep -q '^route=' "$tmp/out" && ! grep -qv 'pulls/7/files' "$tmp/calls"; }
# skipped RC: route skip and a one-line reason, decided on the file list alone.
skipped() {
  [ "$1" = 0 ] && [ "$(grep -c . "$tmp/out")" = 2 ] && grep -qx 'route=skip' "$tmp/out" &&
    grep -q '^reason=.' "$tmp/out" && [ "$(tr '\n' ';' <"$tmp/calls")" = "$expected_calls" ]
}
run_state() { echo "rc=$rc, out='$(tr '\n' ';' <"$tmp/out")', calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")'"; }

# --- G2. normal / stale-base PR passes without calling git -------------------
run_changed '[[{"filename":"README.md"},{"filename":"tests/foo.sh"}]]'; rc=$?
calls=$(tr '\n' ';' <"$tmp/calls")
expected_calls="api repos/octo/widget/pulls/7/files?per_page=100 --paginate --slurp;"
if [ "$rc" = 0 ] \
  && is_normal \
  && [ ! -s "$tmp/git_calls" ] \
  && [ "$calls" = "$expected_calls" ]; then
  ok "G2: normal/stale-base PR routes to normal, never calls git, queries only the files"
else
  bad "G2: normal/stale-base PR (rc=$rc, git_calls='$(cat "$tmp/git_calls")', calls='$calls', log='$(cat "$tmp/log")')"
fi

# --- G3. near-miss filenames do not false-positive ---------------------------
run_changed '[[{"filename":".github/workflows/claude-code-review.yml.bak"},{"filename":"docs/.github/workflows/claude-code-review.yml"},{"filename":".github/workflows/claude-code-reviewXyml"}]]'; rc=$?
if [ "$rc" = 0 ] && is_normal && [ ! -s "$tmp/git_calls" ]; then
  ok "G3: near-miss workflow filenames do not false-positive"
else
  bad "G3: near-miss workflow filenames (rc=$rc, log='$(cat "$tmp/log")')"
fi

# --- G4. empty PR file list passes -------------------------------------------
run_changed '[[]]'; rc=$?
if [ "$rc" = 0 ] && is_normal && [ ! -s "$tmp/git_calls" ]; then
  ok "G4: empty PR file list passes"
else
  bad "G4: empty PR file list (rc=$rc, log='$(cat "$tmp/log")')"
fi

# --- G5. PR edits workflow on page 1 -> skip with a reason -------------------
SWITCH=off run_changed '[[{"filename":".github/workflows/claude-code-review.yml"}]]'; rc=$?
if skipped "$rc"; then
  ok "G5: workflow edit on page 1 routes to skip with a reason"
else
  bad "G5: workflow edit on page 1 ($(run_state))"
fi

# --- G6. PR edits workflow on page 2 -> skip with a reason -------------------
SWITCH=off run_changed '[[{"filename":"a.md"}],[{"filename":".github/workflows/claude-code-review.yml"}]]'; rc=$?
if skipped "$rc"; then
  ok "G6: workflow edit on page 2 routes to skip with a reason"
else
  bad "G6: workflow edit on page 2 ($(run_state))"
fi

# --- G7. PR renames workflow away -> skip with a reason ----------------------
SWITCH=off run_changed '[[{"filename":".github/workflows/other.yml","status":"renamed","previous_filename":".github/workflows/claude-code-review.yml"}]]'; rc=$?
if skipped "$rc"; then
  ok "G7: rename away from workflow file routes to skip with a reason"
else
  bad "G7: rename away from workflow file ($(run_state))"
fi

# --- G8a. 3000-file truncated response (30x100 pages) -> red, no route written
jq -n '[range(30) as $p | [range(100) | {filename: "p\($p)/f\(.)"}]]' >"$tmp/3000.json"
run_changed "" "" "$tmp/3000.json"; rc=$?
if [ "$rc" != 0 ] \
  && grep -qF "3000" "$tmp/log" \
  && no_route; then
  ok "G8a: 3000-file truncated PR list (30 pages) fails closed, no route written"
else
  bad "G8a: 3000-file truncated PR list (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G8b. 2999-file response (29x100 + 99 pages) -> passes -------------------
jq -n '[range(29) as $p | [range(100) | {filename: "p\($p)/f\(.)"}]] + [[range(99) | {filename: "p29/f\(.)"}]]' >"$tmp/2999.json"
run_changed "" "" "$tmp/2999.json"; rc=$?
if [ "$rc" = 0 ] && is_normal && [ ! -s "$tmp/git_calls" ]; then
  ok "G8b: 2999-file PR list (30 pages) passes below truncation threshold"
else
  bad "G8b: 2999-file PR list (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G8c. 3000 files ending with workflow file -> changed takes precedence ---
jq -n '[range(29) as $p | [range(100) | {filename: "p\($p)/f\(.)"}]] + [[range(99) | {filename: "p29/f\(.)"}] + [{filename: ".github/workflows/claude-code-review.yml"}]]' >"$tmp/3000-wf.json"
SWITCH=off run_changed "" "" "$tmp/3000-wf.json"; rc=$?
if skipped "$rc"; then
  ok "G8c: workflow match at 3000th entry reports changed (takes precedence over truncated)"
else
  bad "G8c: workflow match at 3000th entry ($(run_state))"
fi

# --- G9a. gh api fails -> red, no route written ------------------------------
run_changed "" 1; rc=$?
if [ "$rc" != 0 ] && no_route; then
  ok "G9a: gh api failure aborts, no route written"
else
  bad "G9a: gh api failure (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G9b. gh api returns empty stdout -> red, no route written ---------------
run_changed ""; rc=$?
if [ "$rc" != 0 ] && no_route; then
  ok "G9b: empty gh api stdout fails closed, no route written"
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
  run_changed "$payload"; rc=$?
  if [ "$rc" = 0 ] || ! no_route; then
    g9c_fail="${g9c_fail:+$g9c_fail; }payload=$payload rc=$rc calls=$(tr '\n' ',' <"$tmp/calls")"
  fi
done
if [ -z "$g9c_fail" ]; then
  ok "G9c: non-array shapes and malformed file records fail closed, no route written"
else
  bad "G9c: malformed response accepted ($g9c_fail)"
fi

# --- G9d. zero pages ([]) -> red, no route written ---------------------------
run_changed '[]'; rc=$?
if [ "$rc" != 0 ] && no_route; then
  ok "G9d: zero pages ([]) fails closed, no route written"
else
  bad "G9d: zero pages (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G9e. malformed JSON -> red, no route written ----------------------------
run_changed '{not-json'; rc=$?
if [ "$rc" != 0 ] && no_route; then
  ok "G9e: malformed JSON aborts, no route written"
else
  bad "G9e: malformed JSON (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- G9f. gh prints valid JSON then exits non-zero -> red, no route written --
run_changed '[[{"filename":"README.md"}]]' 1; rc=$?
if [ "$rc" != 0 ] && no_route; then
  ok "G9f: gh non-zero exit with valid JSON aborts, no route written"
else
  bad "G9f: gh non-zero exit with valid JSON (rc=$rc, calls='$(tr '\n' ';' <"$tmp/calls")', log='$(cat "$tmp/log")')"
fi

# --- V. the verdict read -------------------------------------------------------
# verdict LABEL WANT_RC MESSAGE CREATED BODY [SINCE]: one claude[bot] comment (none when BODY
# is empty; or $STUB_COMMENTS_RAW when set) against the head commit; the step must end WANT_RC
# and print MESSAGE. The route is $ROUTE_IS (default normal) with the switch on $SWITCH_IS
# (default unset); $FLAG is the wanted workflow_edit output (default false), empty for none.
# On route normal, $tmp/marks/approved.md is populated with $APPROVED_BODY (default BODY)
# unless NO_APPROVED=1 or APPROVED_SYMLINK=1.
verdict() {
  local comments='[[]]' rc flag="${FLAG-false}" route="${ROUTE_IS-normal}"
  if [ -n "${STUB_COMMENTS_RAW:-}" ]; then
    comments="$STUB_COMMENTS_RAW"
  elif [ -n "$5" ]; then
    comments=$(jq -cn --arg at "$4" --arg body "$5" '[[{id: 1, user: {login: "claude[bot]"}, created_at: $at, body: $body}]]')
  fi
  rm -rf "$tmp/marks"; mkdir -p "$tmp/marks"
  if [ "$route" = normal ]; then
    if [ -n "${APPROVED_SYMLINK:-}" ]; then
      ln -s /dev/null "$tmp/marks/approved.md"
    elif [ -z "${NO_APPROVED:-}" ]; then
      if [ "${APPROVED_BODY+x}" = x ]; then
        [ -z "$APPROVED_BODY" ] || printf '%s' "$APPROVED_BODY" >"$tmp/marks/approved.md"
      elif [ -n "$5" ]; then
        printf '%s' "$5" >"$tmp/marks/approved.md"
      fi
    fi
  fi
  : >"$tmp/calls"; : >"$tmp/out"; : >"$tmp/summary"
  PATH="$tmp:$PATH" STUB_COMMENTS="$comments" GH_TOKEN=tok SHA="$SHA" MARKS="$tmp/marks" \
    SINCE="${6-2026-01-01T00:00:00Z}" \
    COMMENTS="repos/octo/widget/issues/7/comments?per_page=100" \
    ROUTE="$route" MODE="${SWITCH_IS-}" REASON="${REASON_IS-}" \
    DIFF_OUTCOME="${DIFF_OUTCOME_IS-$([ "$route" = normal ] && echo clean || echo "")}" \
    GITHUB_OUTPUT="$tmp/out" GITHUB_STEP_SUMMARY="$tmp/summary" \
    bash -e "$tmp/verify.sh" >"$tmp/log" 2>&1
  rc=$?
  [ "$rc" = 0 ] || rc=1
  if [ "$rc" = "$2" ] && grep -qF -- "$3" "$tmp/log" && [ "$(cat "$tmp/out")" = "${flag:+workflow_edit=$flag}" ]; then
    ok "$1"
  else
    bad "$1 ($(run_state))"
  fi
}
new=2026-01-01T00:01:00Z old=2025-12-31T23:59:00Z
rerun="Re-run all jobs of this run (re-running only the failed one starts no new review when the default branch's copy did the review)."
verdict "V1: a fresh PASS naming the head passes" 0 "Review of $SHA passed." "$new" $'Looks good.\n\nVERDICT: PASS '"$SHA"
verdict "V2: a fresh BLOCK is red" 1 "The review found critical, high or medium issues" "$new" "VERDICT: BLOCK $SHA"
NO_APPROVED=1 \
  verdict "V3: an older BLOCK naming the head is red" 1 "The review found critical, high or medium issues" "$old" "VERDICT: BLOCK $SHA"
ROUTE_IS=main-copy SWITCH_IS=merge FLAG=false \
  verdict "V4: no comment is red and says to re-run all jobs" 1 "$rerun" "$new" ""
ROUTE_IS=main-copy SWITCH_IS=merge FLAG=false \
  verdict "V5: a PASS from before the start does not count" 1 "without posting a comment" "$old" "VERDICT: PASS $SHA"
verdict "V6: a comment without a verdict line is red and says to re-run all jobs" 1 "$rerun" "$new" "Looks good."
verdict "V7: a PASS naming another commit is red" 1 "No VERDICT line naming $SHA" "$new" "VERDICT: PASS ${SHA//0/f}"
verdict "V8: without a start time no PASS counts" 1 "start time" "$new" "VERDICT: PASS $SHA" ""

# On a skip there is no start time, as no review ran.
skip_text="Review skipped: this PR edits the review workflow, and the switch is off. It is not merged automatically: merge it by hand after a fresh-context review."
ROUTE_IS=skip REASON_IS="the switch is off" FLAG=true \
  verdict "V9a: route skip is green, holds the PR and prints a notice with the reason" 0 "::notice::$skip_text" "$new" "" ""
if [ "$(cat "$tmp/summary")" = "$skip_text" ]; then ok "V9b: the same text is the step summary"; else bad "V9b: the same text is the step summary (got '$(cat "$tmp/summary")')"; fi
if [ -s "$tmp/log" ] && [ ! -s "$tmp/calls" ]; then ok "V9c: a skip calls no API"; else bad "V9c: a skip calls no API ($(tr '\n' ';' <"$tmp/calls"))"; fi
ROUTE_IS=skip SWITCH_IS=merge REASON_IS="its head is elsewhere" FLAG=true \
  verdict "V9d: route skip holds the PR with the switch on merge too" 0 "::notice::Review skipped: this PR edits the review workflow" "$new" "VERDICT: PASS $SHA"

held="a hand merge"
ROUTE_IS=main-copy SWITCH_IS=merge FLAG=false \
  verdict "V10a: main-copy with merge: a PASS counts, the flag is false" 0 "Review of $SHA passed." "$new" "VERDICT: PASS $SHA"
if [ -s "$tmp/log" ] && ! grep -q '::notice::' "$tmp/log"; then ok "V10b: and nothing says it waits"; else bad "V10b: and nothing says it waits (log='$(cat "$tmp/log")')"; fi
for switch in review "" off Merge "merge "; do
  ROUTE_IS=main-copy SWITCH_IS="$switch" FLAG=true \
    verdict "V11a: main-copy with the switch at '$switch': a PASS is green, the flag is true" 0 "Review of $SHA passed." "$new" "VERDICT: PASS $SHA"
  if grep '^::notice::' "$tmp/log" | grep -F "$held" >/dev/null; then
    ok "V11b: '$switch': a notice says the PR waits for a hand merge"
  else
    bad "V11b: '$switch': a notice says the PR waits for a hand merge (log='$(cat "$tmp/log")')"
  fi
done
for pair in review:true merge:false; do
  export ROUTE_IS=main-copy SWITCH_IS="${pair%%:*}" FLAG="${pair#*:}"
  verdict "V12a: main-copy with $SWITCH_IS: a BLOCK is red" 1 "The review found critical, high or medium issues" "$new" "VERDICT: BLOCK $SHA"
  verdict "V12b: main-copy with $SWITCH_IS: no comment is red" 1 "$rerun" "$new" ""
  verdict "V12c: main-copy with $SWITCH_IS: no verdict line is red" 1 "$rerun" "$new" "Looks good."
done
unset ROUTE_IS SWITCH_IS FLAG
for route in "" other Normal "normal "; do
  ROUTE_IS="$route" SWITCH_IS=merge FLAG="" \
    verdict "V13: the unknown route '$route' is red and sets no flag, even beside a PASS" 1 "::error::" "$new" "VERDICT: PASS $SHA"
  [ ! -s "$tmp/calls" ] || bad "V13: the unknown route '$route' calls no API ($(tr '\n' ';' <"$tmp/calls"))"
done

# V14: normal-route verdicts are bound to review-guard's approved.md matched against fresh comments.
NO_APPROVED=1 \
  verdict "V14a: normal route with GitHub PASS but no approved.md is red" 1 "without an approved post-review submission" "$new" "VERDICT: PASS $SHA"
APPROVED_BODY="VERDICT: BLOCK $SHA" \
  verdict "V14b: normal route with GitHub PASS differing from approved.md is red" 1 "no matching claude[bot] comment" "$new" "VERDICT: PASS $SHA"
APPROVED_SYMLINK=1 \
  verdict "V14c: normal route with symlink approved.md is red" 1 "without an approved post-review submission" "$new" "VERDICT: PASS $SHA"
APPROVED_BODY=$(printf 'Looks good.\r\n\r\nVERDICT: PASS %s\r\n\r\n' "$SHA") \
  verdict "V14d: normal route normalises CRLF and trailing newlines against GitHub body" 0 "Review of $SHA passed." "$new" "$(printf 'Looks good.\n\nVERDICT: PASS %s\n' "$SHA")"
APPROVED_BODY="VERDICT: PASS $SHA" \
  verdict "V14e: normal route where approved.md matches only an old comment is red" 1 "no matching claude[bot] comment" "$old" "VERDICT: PASS $SHA"
NO_APPROVED=1 \
  verdict "V14f: standing BLOCK beats missing approved.md with fix-and-push advice" 1 "The review found critical, high or medium issues" "$old" "VERDICT: BLOCK $SHA"

# V15: dispatched run verifies standing BLOCK and approved.md matched against fresh comments.
dverdict() { # dverdict LABEL WANT_RC MESSAGE MODE(pass|block|missing|symlink|wrong|unposted)
  local comments='[[]]'
  rm -rf "$tmp/marks"; mkdir -p "$tmp/marks"
  case "$4" in
    pass)
      printf 'Ok.\n\nVERDICT: PASS %s\n' "$SHA" >"$tmp/marks/approved.md"
      comments=$(jq -cn --arg at "$new" --arg body "$(cat "$tmp/marks/approved.md")" '[[{id: 1, user: {login: "claude[bot]"}, created_at: $at, body: $body}]]') ;;
    block)
      printf 'Bad.\n\nVERDICT: BLOCK %s\n' "$SHA" >"$tmp/marks/approved.md"
      comments=$(jq -cn --arg at "$new" --arg body "$(cat "$tmp/marks/approved.md")" '[[{id: 1, user: {login: "claude[bot]"}, created_at: $at, body: $body}]]') ;;
    missing)
      comments=$(jq -cn --arg at "$new" --arg sha "$SHA" '[[{id: 1, user: {login: "claude[bot]"}, created_at: $at, body: ("VERDICT: PASS " + $sha)}]]') ;;
    symlink)
      ln -s /dev/null "$tmp/marks/approved.md" ;;
    wrong)
      printf 'VERDICT: PASS %s\n' "${SHA//0/f}" >"$tmp/marks/approved.md"
      comments=$(jq -cn --arg at "$new" --arg body "$(cat "$tmp/marks/approved.md")" '[[{id: 1, user: {login: "claude[bot]"}, created_at: $at, body: $body}]]') ;;
    unposted)
      printf 'Ok.\n\nVERDICT: PASS %s\n' "$SHA" >"$tmp/marks/approved.md" ;;
  esac
  PATH="$tmp:$PATH" STUB_COMMENTS="$comments" GH_TOKEN=tok SINCE="2026-01-01T00:00:00Z" \
    COMMENTS="repos/octo/widget/issues/7/comments?per_page=100" \
    DIFF_OUTCOME="${DIFF_OUTCOME_IS-clean}" \
    MARKS="$tmp/marks" SHA="$SHA" bash -e "$tmp/dispatched-verify.sh" >"$tmp/log" 2>&1
  local rc=$?
  [ "$rc" = 0 ] || rc=1
  if [ "$rc" = "$2" ] && grep -qF -- "$3" "$tmp/log"; then
    ok "$1"
  else
    bad "$1 (rc=$rc, log='$(cat "$tmp/log")')"
  fi
}
if [ -s "$tmp/dispatched-verify.sh" ]; then ok "V15: dispatched verdict step exists"; else bad "V15: dispatched verdict step missing"; fi
dverdict "V15a: dispatched PASS matching approved.md passes" 0 "Dispatched review of $SHA passed." pass
dverdict "V15b: dispatched BLOCK fails" 1 "critical, high or medium" block
dverdict "V15c: dispatched missing approved.md fails" 1 "without an approved post-review submission" missing
dverdict "V15d: dispatched symlink approved.md fails" 1 "without an approved post-review submission" symlink
dverdict "V15e: dispatched wrong SHA fails" 1 "No VERDICT line naming $SHA" wrong
dverdict "V15f: dispatched approved.md with no posted comment fails" 1 "without posting the approved review comment" unposted

# Changing one of these rules is a decision of its own, so it has to change this row too.
# Checked per prompt copy so a drift names the lane that lost or duplicated the rule (#864).
for lane_step in "Run Claude Code Review" "Run Claude Code Review (z.ai fallback lane)"; do
  block=$(step_block claude-review "$lane_step")
  for rule in \
    'do not pre-filter by severity.' \
    '`VERDICT: BLOCK <HEAD SHA>` if any finding is critical, high or medium, otherwise exactly `VERDICT: PASS <HEAD SHA>`' \
    "low findings don't block." \
    'is at least a medium finding, whatever reason the PR gives.'; do
    n=$(grep -cF -- "$rule" <<<"$block")
    if [ "$n" = 1 ]; then
      ok "P1 ($lane_step): prompt says '$rule'"
    else
      bad "P1 ($lane_step): prompt says '$rule' (found on $n lines, want 1)"
    fi
  done
done

[ "$fail" = 0 ] && echo "review-workflow-guard: all checks passed"
exit "$fail"
