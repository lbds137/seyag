#!/bin/bash
# Fixture check for .github/workflows/claude-code-review.yml: the automerge job gates on the
# PR's live draft state read from the API, never on the event payload's draft flag. A run
# whose payload predates a draft-to-ready flip (a push and "ready for review" seconds apart,
# the ready run cancelled by the concurrency group) carries a stale draft=true; gating the
# job's `if` on it skipped the merge of a green, ready PR. The probe pins:
#  - the automerge job's `if` never reads github.event.pull_request.draft;
#  - a first step reads isDraft from the API: false -> ready=true, true -> held (exit 0,
#    no ready=true output), an unreadable state -> red;
#  - on ready=true a second step reads the live head commit: the reviewed SHA ->
#    current=true, another SHA -> current=false and exit 0 (the new head's run decides),
#    an empty or failed read -> red;
#  - the wait and merge steps run only on current=true, and the merge step re-reads isDraft
#    right before `gh pr merge` (a PR flipped back to draft during the wait is not merged),
#    then confirms state == MERGED before writing merged=true (OPEN/CLOSED -> merged=false,
#    exit 0; unreadable/unexpected state -> red);
#  - the wait step never counts this workflow's own checks, review-route among them;
#  - branch delete and post-merge run only when the merge step reports merged=true, and the
#    job output reads 'false' on every path without one.
# The step scripts are cut from the workflow and run under `bash -e` with a stub gh.
# Usage: tests/review-workflow-draft.probe.sh   (writes only in a temp dir)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WF="$REPO/.github/workflows/claude-code-review.yml"
# shellcheck source=tests/workflow-steps.sh
. "$REPO/tests/workflow-steps.sh"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

# --- A1. the job-level gate never reads the payload's draft flag ------------
am_if=$(job_if automerge)
if [ -z "$am_if" ]; then
  bad "A1: automerge job has an if: expression"
elif grep -q 'pull_request\.draft' <<<"$am_if"; then
  bad "A1: automerge if: reads github.event.pull_request.draft (stale on a draft-to-ready race): $am_if"
else
  ok "A1: automerge if: does not read the payload's draft flag"
fi

# Stub gh: `pr view ... --json isDraft` prints $STUB_DRAFT, `--json headRefOid` prints
# $STUB_HEAD, `--json state` prints $STUB_STATE (defaults to MERGED; fails when
# STUB_STATE_FAIL=1); isDraft/headRefOid fail when STUB_FAIL=1; `pr merge` fails when
# STUB_MERGE_FAIL=1. Every call is logged.
cat >"$tmp/gh" <<EOF
#!/bin/bash
echo "\$*" >>"$tmp/calls"
case "\$1 \$2" in
  "pr view")
    case " \$* " in
      *" state "*)
        [ "\${STUB_STATE_FAIL:-}" = 1 ] && { echo "HTTP 502" >&2; exit 1; }
        echo "\${STUB_STATE-MERGED}" ;;
      *" headRefOid "*)
        [ "\${STUB_FAIL:-}" = 1 ] && { echo "HTTP 502" >&2; exit 1; }
        echo "\${STUB_HEAD:-}" ;;
      *)
        [ "\${STUB_FAIL:-}" = 1 ] && { echo "HTTP 502" >&2; exit 1; }
        echo "\$STUB_DRAFT" ;;
    esac ;;
  "pr merge")
    [ "\${STUB_MERGE_FAIL:-}" = 1 ] && { echo "HTTP 405" >&2; exit 1; }
    exit 0 ;;
  *) echo "unexpected gh call: \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$tmp/gh"

# run_step SCRIPT DRAFT [FAIL]: runs SCRIPT like Actions does (bash -e), stub gh first on PATH.
run_step() {
  : >"$tmp/calls"; : >"$tmp/out"
  PATH="$tmp:$PATH" STUB_DRAFT="$2" STUB_FAIL="${3:-}" STUB_HEAD="${STUB_HEAD:-}" \
    STUB_STATE="${STUB_STATE-MERGED}" STUB_STATE_FAIL="${STUB_STATE_FAIL:-}" \
    STUB_MERGE_FAIL="${STUB_MERGE_FAIL:-}" GITHUB_OUTPUT="$tmp/out" \
    PR=7 REPO=octo/widget SHA="${RUN_SHA-0123456789abcdef0123456789abcdef01234567}" \
    bash -e "$1" >"$tmp/log" 2>&1
}

# --- A2. a first step reads the live draft state -----------------------------
first_step=$(job_block automerge | awk '/^    steps:/ { s = 1; next } s && /^      - name: / { sub(/^      - name: /, ""); print; exit }')
live_id=$(step_field automerge "$first_step" id)
step_run automerge "$first_step" >"$tmp/live.sh"
if [ "$live_id" != live ] || ! grep -q 'isDraft' "$tmp/live.sh"; then
  bad "A2: automerge's first step (id: live) reads isDraft from the API (first step: '$first_step', id: '$live_id')"
else
  ok "A2: automerge's first step (id: live) reads isDraft from the API"
  run_step "$tmp/live.sh" false; rc=$?
  if [ "$rc" = 0 ] && grep -qx 'ready=true' "$tmp/out"; then
    ok "A2a: live draft=false -> ready=true"
  else
    bad "A2a: live draft=false -> ready=true (rc=$rc, out: $(cat "$tmp/out"))"
  fi
  run_step "$tmp/live.sh" true; rc=$?
  if [ "$rc" = 0 ] && grep -qx 'ready=false' "$tmp/out" && ! grep -q '^ready=true' "$tmp/out"; then
    ok "A2b: live draft=true -> held, exit 0, ready=false"
  else
    bad "A2b: live draft=true -> held, exit 0, ready=false (rc=$rc, out: $(cat "$tmp/out"))"
  fi
  run_step "$tmp/live.sh" "" 1; rc=$?
  if [ "$rc" != 0 ] && ! grep -q '^ready=true' "$tmp/out"; then
    ok "A2c: unreadable draft state -> red, no ready output"
  else
    bad "A2c: unreadable draft state -> red, no ready output (rc=$rc)"
  fi
fi

# --- A3. the head read runs on a live ready; wait and merge on a current head --
v=$(step_field automerge "Read the live head commit" if)
if [ "$v" = "steps.live.outputs.ready == 'true'" ] && [ "$(step_field automerge "Read the live head commit" id)" = head ]; then
  ok "A3: step 'Read the live head commit' (id: head) runs only on steps.live.outputs.ready"
else
  bad "A3: step 'Read the live head commit' (id: head) runs only on steps.live.outputs.ready (if: '$v')"
fi
for s in "Wait for the other checks" "Merge"; do
  v=$(step_field automerge "$s" if)
  if [ "$v" = "steps.head.outputs.current == 'true'" ]; then
    ok "A3: step '$s' runs only on steps.head.outputs.current"
  else
    bad "A3: step '$s' runs only on steps.head.outputs.current (if: '$v')"
  fi
done
# Order matters too: a head read placed after the wait would skip the wait and still merge.
order=$(job_block automerge | awk '/^      - name: / { sub(/^      - name: /, ""); print }' \
  | grep -xE 'Read the live draft state|Read the live head commit|Wait for the other checks|Merge' | tr '\n' ';')
if [ "$order" = "Read the live draft state;Read the live head commit;Wait for the other checks;Merge;" ]; then
  ok "A3: steps run in order: draft read, head read, wait, merge"
else
  bad "A3: steps run in order: draft read, head read, wait, merge (got: $order)"
fi

# --- A6. the head read: reviewed SHA, moved head, unreadable ------------------
step_run automerge "Read the live head commit" >"$tmp/head.sh"
STUB_HEAD=0123456789abcdef0123456789abcdef01234567 run_step "$tmp/head.sh" false; rc=$?
if [ "$rc" = 0 ] && grep -qx 'current=true' "$tmp/out" && grep -q 'headRefOid' "$tmp/calls"; then
  ok "A6a: live head == reviewed SHA -> current=true"
else
  bad "A6a: live head == reviewed SHA -> current=true (rc=$rc, out: $(cat "$tmp/out"))"
fi
STUB_HEAD=fedcba9876543210fedcba9876543210fedcba98 run_step "$tmp/head.sh" false; rc=$?
if [ "$rc" = 0 ] && grep -qx 'current=false' "$tmp/out" && grep -q 'fedcba9876543210fedcba9876543210fedcba98' "$tmp/log"; then
  ok "A6b: moved head -> current=false, exit 0, log names the new head"
else
  bad "A6b: moved head -> current=false, exit 0, log names the new head (rc=$rc, out: $(cat "$tmp/out"))"
fi
STUB_HEAD='' run_step "$tmp/head.sh" false; rc=$?
if [ "$rc" != 0 ] && ! grep -q '^current=' "$tmp/out"; then
  ok "A6c: empty head read -> red, no current output"
else
  bad "A6c: empty head read -> red, no current output (rc=$rc, out: $(cat "$tmp/out"))"
fi
run_step "$tmp/head.sh" false 1; rc=$?
if [ "$rc" != 0 ] && ! grep -q '^current=' "$tmp/out"; then
  ok "A6d: failed head read -> red, no current output"
else
  bad "A6d: failed head read -> red, no current output (rc=$rc)"
fi
RUN_SHA='' STUB_HEAD='' run_step "$tmp/head.sh" false; rc=$?
if [ "$rc" != 0 ] && ! grep -q '^current=' "$tmp/out"; then
  ok "A6e: empty head read with an empty reviewed SHA -> still red, not current"
else
  bad "A6e: empty head read with an empty reviewed SHA -> still red, not current (rc=$rc, out: $(cat "$tmp/out"))"
fi

# --- A7. the wait step needs something besides this workflow's own checks -----
step_run automerge "Wait for the other checks" >"$tmp/wait.sh"
mkdir "$tmp/waitbin"
printf '#!/bin/sh\nexit 0\n' >"$tmp/waitbin/sleep"
# Stub gh for the wait: no other workflow run, no commit status, no list of required ones,
# check runs from $STUB_CHECKS.
cat >"$tmp/waitbin/gh" <<'EOF'
#!/bin/bash
case "$*" in
  *"/check-runs?"*) printf '%s\n' "$STUB_CHECKS" ;;
  *"/actions/runs?"*) echo '[{"workflow_runs":[]}]' ;;
  *"/actions/runs/"*) echo 1 ;;
  *"/status?"*) echo '{"state":"pending","statuses":[],"total_count":0}' ;;
  *"/contents/.github/required-statuses?ref=main "*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$tmp/waitbin/gh" "$tmp/waitbin/sleep"
# wait_with NAME...: the wait step when these check runs, all green, are listed.
wait_with() {
  local checks
  checks=$(jq -cn '[{check_runs: [$ARGS.positional | to_entries[]
    | {id: .key, app: {id: 1}, name: .value, status: "completed", conclusion: "success"}]}]' --args "$@")
  PATH="$tmp/waitbin:$PATH" STUB_CHECKS="$checks" PR=7 REPO=octo/widget RUN_ID=9 BASE=main \
    SHA=0123456789abcdef0123456789abcdef01234567 bash -e "$tmp/wait.sh" >"$tmp/log" 2>&1
}
wait_with review-route claude-review; rc=$?
if [ "$rc" != 0 ] && grep -q 'none besides the review' "$tmp/log"; then
  ok "A7a: only review-route and claude-review listed -> not merged"
else
  bad "A7a: only review-route and claude-review listed -> not merged (rc=$rc, log: $(cat "$tmp/log"))"
fi
wait_with review-route claude-review probes; rc=$?
if [ "$rc" = 0 ] && grep -q 'check probes' "$tmp/log" && ! grep -q 'review-route' "$tmp/log"; then
  ok "A7b: another green check beside them -> goes on, review-route not counted"
else
  bad "A7b: another green check beside them -> goes on, review-route not counted (rc=$rc, log: $(cat "$tmp/log"))"
fi

# --- A4. the merge step re-reads draft right before merging ------------------
step_run automerge Merge >"$tmp/merge.sh"
[ "$(step_field automerge Merge id)" = merge ] && ok "A4: Merge step has id: merge" || bad "A4: Merge step has id: merge"
run_step "$tmp/merge.sh" true; rc=$?
if [ "$rc" != 0 ] && ! grep -q '^pr merge' "$tmp/calls" && ! grep -q '^merged=true' "$tmp/out"; then
  ok "A4a: flipped back to draft during the wait -> no merge, red"
else
  bad "A4a: flipped back to draft during the wait -> no merge, red (rc=$rc, calls: $(tr '\n' ';' <"$tmp/calls"))"
fi
run_step "$tmp/merge.sh" false; rc=$?
order=$(grep -oE '^pr (view|merge)' "$tmp/calls" | tr '\n' ';')
if [ "$rc" = 0 ] && [ "$order" = "pr view;pr merge;pr view;" ] && grep -qx 'merged=true' "$tmp/out" \
  && grep -q -- '--match-head-commit 0123456789abcdef0123456789abcdef01234567' "$tmp/calls" \
  && grep -q -- '--json state' "$tmp/calls"; then
  ok "A4b: live ready -> isDraft read, merge --match-head-commit, state MERGED read -> merged=true"
else
  bad "A4b: live ready -> isDraft read, merge --match-head-commit, state MERGED read -> merged=true (rc=$rc, calls: $order)"
fi
STUB_STATE=OPEN run_step "$tmp/merge.sh" false; rc=$?
if [ "$rc" = 0 ] && grep -qx 'merged=false' "$tmp/out" && ! grep -q '^merged=true' "$tmp/out" \
  && grep -q 'OPEN' "$tmp/log"; then
  ok "A4c: state OPEN after merge (e.g. merge queue) -> merged=false, exit 0, log names OPEN"
else
  bad "A4c: state OPEN after merge -> merged=false, exit 0, log names OPEN (rc=$rc, out: $(cat "$tmp/out"), log: $(cat "$tmp/log"))"
fi
STUB_STATE=CLOSED run_step "$tmp/merge.sh" false; rc=$?
if [ "$rc" = 0 ] && grep -qx 'merged=false' "$tmp/out" && ! grep -q '^merged=true' "$tmp/out" \
  && grep -q 'CLOSED' "$tmp/log"; then
  ok "A4d: state CLOSED after merge -> merged=false, exit 0, log names CLOSED"
else
  bad "A4d: state CLOSED after merge -> merged=false, exit 0, log names CLOSED (rc=$rc, out: $(cat "$tmp/out"), log: $(cat "$tmp/log"))"
fi
STUB_STATE_FAIL=1 run_step "$tmp/merge.sh" false; rc=$?
if [ "$rc" != 0 ] && ! grep -q '^merged=true' "$tmp/out"; then
  ok "A4e: failed state read after merge -> red, no merged=true"
else
  bad "A4e: failed state read after merge -> red, no merged=true (rc=$rc, out: $(cat "$tmp/out"))"
fi
for bad_state in "" "null"; do
  STUB_STATE="$bad_state" run_step "$tmp/merge.sh" false; rc=$?
  if [ "$rc" != 0 ] && grep -qx 'merged=false' "$tmp/out" && ! grep -q '^merged=true' "$tmp/out" \
    && grep -q '::error::' "$tmp/log"; then
    ok "A4f: unexpected state '$bad_state' after merge -> red, merged=false, ::error::"
  else
    bad "A4f: unexpected state '$bad_state' after merge -> red, merged=false, ::error:: (rc=$rc, out: $(cat "$tmp/out"), log: $(cat "$tmp/log"))"
  fi
done
STUB_MERGE_FAIL=1 run_step "$tmp/merge.sh" false; rc=$?
order=$(grep -oE '^pr (view|merge)' "$tmp/calls" | tr '\n' ';')
if [ "$rc" != 0 ] && [ "$order" = "pr view;pr merge;" ] && ! grep -q '^merged=true' "$tmp/out"; then
  ok "A4g: failed gh pr merge -> red, no state read, no merged=true"
else
  bad "A4g: failed gh pr merge -> red, no state read, no merged=true (rc=$rc, calls: $order, out: $(cat "$tmp/out"))"
fi

# --- A5. branch delete and post-merge follow a real merge only --------------
del_if=$(step_field automerge "Delete the merged branch" if)
grep -q "steps.merge.outputs.merged == 'true'" <<<"$del_if" \
  && ok "A5: branch delete runs only after merged=true" \
  || bad "A5: branch delete runs only after merged=true (if: '$del_if')"
grep -q "merged: \${{ steps.merge.outputs.merged || 'false' }}" <(job_block automerge) \
  && ok "A5: automerge exports outputs.merged, 'false' when the merge step wrote none" \
  || bad "A5: automerge exports outputs.merged, 'false' when the merge step wrote none"
grep -q "needs.automerge.outputs.merged == 'true'" <<<"$(job_if post-merge)" \
  && ok "A5: post-merge runs only after merged=true" \
  || bad "A5: post-merge runs only after merged=true"

[ "$fail" = 0 ] && echo "review-workflow-draft: all checks passed"
exit "$fail"
