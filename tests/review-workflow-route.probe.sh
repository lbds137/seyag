#!/bin/bash
# Fixture check for .github/workflows/claude-code-review.yml: how a pull request that changes
# the review workflow is routed to the default branch's copy of it. The probe pins:
#  - the review-route job decides red, normal or main-copy from the CLAUDE_REVIEW_MAIN_COPY
#    variable, the head repo and the base branch (RT1-RT3);
#  - on main-copy it starts one run for the exact head, waits for it, and is green only when
#    that run succeeded and the variable is `merge` (RT4-RT8);
#  - claude-review goes on only after a decided route (RT9) and on validated inputs (RT10);
#  - the pull request's tree is kept as data, for the reviewed commit only (RT11);
#  - triggers, conditions, permissions, prompts and concurrency are wired to match (RT12).
# Scripts are cut from the workflow and run under `bash -e` with stub gh and sleep.
# Usage: tests/review-workflow-route.probe.sh   (writes only in a temp dir)

set -uo pipefail
REPO="$(CDPATH="" cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
WF="$REPO/.github/workflows/claude-code-review.yml"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (want '$2', got '$3')"; fi; }

tmp=$(mktemp -d) || exit 1
tmp=$(cd "$tmp" && pwd -P) || exit 1
trap 'rm -rf -- "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

# job_block JOB: the lines of top-level job JOB (2-space key under jobs:).
job_block() {
  awk -v job="  $1:" '
    $0 == job { on = 1; print; next }
    on && /^  [A-Za-z0-9_-]+:/ { exit }
    on { print }' "$WF"
}
# job_if JOB: the job-level `if:` value (folded or inline), joined into one line.
job_if() {
  job_block "$1" | awk '
    /^    if:/ { on = 1; sub(/^    if:[[:space:]]*/, ""); print; next }
    on && /^    [A-Za-z0-9_-]+:/ { exit }
    on && /^      / { print; next }
    on { exit }' | tr -s ' \n' '  ' | sed 's/^>- //; s/ $//'
}
# job_permissions JOB: the job's permission lines, sorted, joined by `;`.
job_permissions() {
  job_block "$1" | awk '
    /^    permissions:/ { on = 1; next }
    on && /^      [a-z-]+: / { sub(/^ +/, ""); print; next }
    on { exit }' | sort | paste -sd';'
}
# step_block JOB STEP: every line of the step after its name.
step_block() {
  job_block "$1" | awk -v step="      - name: $2" '
    $0 == step { on = 1; next }
    on && /^      - / { exit }
    on { print }'
}
# step_field JOB STEP FIELD: the step's FIELD line value (one line, e.g. `if`, `id`).
step_field() { step_block "$1" "$2" | sed -n "s/^        $3:[[:space:]]*//p"; }
# step_run JOB STEP: the step's `run: |` script, de-indented.
step_run() {
  step_block "$1" "$2" | awk '
    /^        run: \|[[:space:]]*$/ { body = 1; next }
    body && /[^[:space:]]/ && !/^          / { exit }
    body { sub(/^          /, ""); print }'
}
# step_env JOB STEP: the step's `env:` lines, de-indented.
step_env() {
  step_block "$1" "$2" | awk '
    /^        env:/ { body = 1; next }
    body && /[^[:space:]]/ && !/^          / { exit }
    body { sub(/^          /, ""); print }'
}
step_names() { job_block "$1" | sed -n 's/^      - name: //p'; }

CHANGED="Check whether the review workflow changed"
DISPATCH="Have the default branch's copy review it"
REQUIRE="Require a decided route"
RESOLVE="Resolve the pull request"
PRTREE="Check out the pull request's tree"
PIN="Pin the pull request's tree to the reviewed commit"
MOVED="Check the pull request did not move"

# cut_step FILE JOB STEP: writes the script; an empty one would pass every green row below.
cut_step() {
  step_run "$2" "$3" >"$tmp/$1"
  if [ -s "$tmp/$1" ]; then ok "RT0: step '$3' is found in $2"; else bad "RT0: step '$3' is found in $2"; fi
}
cut_step changed.sh review-route "$CHANGED"
cut_step dispatch.sh review-route "$DISPATCH"
cut_step require.sh claude-review "$REQUIRE"
cut_step resolve.sh claude-review "$RESOLVE"
cut_step pin.sh claude-review "$PIN"
cut_step moved.sh claude-review "$MOVED"

SHA=0123456789abcdef0123456789abcdef01234567
OTHER=fedcba9876543210fedcba9876543210fedcba98
BASE=00000000000000000000000000000000000000aa
RUN_URL=https://github.com/octo/widget/actions/runs/4242

mkdir "$tmp/bin"
# Stub gh. Calls are logged; a --jq filter is applied with the real jq, as gh does.
#  files    prints $STUB_FILES
#  pulls/7  prints $STUB_PULL (fails when it is FAIL)
#  dispatch keeps the body, notes whether `since` was already written, answers $STUB_RUN
#           (exits 1 as well when STUB_RUN_FAIL is set)
#  runs/ID  answers line N of $STUB_POLLS on the Nth poll, then its last line; FAIL fails
cat >"$tmp/bin/gh" <<EOF
#!/bin/bash
echo "\$*" >>"$tmp/calls"
filter=.
args=("\$@")
for i in "\${!args[@]}"; do [ "\${args[i]}" = --jq ] && filter=\${args[i + 1]}; done
case "\$*" in
  "api repos/octo/widget/pulls/7/files?per_page=100 --paginate --slurp") printf '%s\n' "\$STUB_FILES" ;;
  "api -X POST repos/octo/widget/actions/workflows/claude-code-review.yml/dispatches --input -"*)
    cat >"$tmp/body"
    grep -qE '^since=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\$' "\$GITHUB_OUTPUT" && echo yes >"$tmp/since-first"
    [ -z "\$STUB_RUN" ] || jq -r "\$filter" <<<"\$STUB_RUN"
    [ -z "\${STUB_RUN_FAIL:-}" ] || { echo "HTTP 403" >&2; exit 1; } ;;
  "api repos/octo/widget/actions/runs/4242"*)
    n=\$(grep -c 'actions/runs/4242' "$tmp/calls")
    line=\$(sed -n "\${n}p" <<<"\$STUB_POLLS")
    [ -n "\$line" ] || line=\$(sed -n '\$p' <<<"\$STUB_POLLS")
    [ "\$line" != FAIL ] || { echo "HTTP 502" >&2; exit 1; }
    jq -r "\$filter" <<<"\$line" ;;
  "api repos/octo/widget/pulls/7"*)
    [ "\$STUB_PULL" != FAIL ] || { echo "HTTP 502" >&2; exit 1; }
    jq -r "\$filter" <<<"\$STUB_PULL" ;;
  *) echo "unexpected gh call: \$*" >&2; exit 1 ;;
esac
EOF
printf '#!/bin/sh\necho "$*" >>"%s"\n' "$tmp/sleeps" >"$tmp/bin/sleep"
chmod +x "$tmp/bin/gh" "$tmp/bin/sleep"

# run_step SCRIPT VAR=VALUE...: runs it as Actions does; sets rc. An empty script is rc 97.
run_step() {
  local script="$tmp/$1"
  shift
  : >"$tmp/calls"; : >"$tmp/sleeps"; : >"$tmp/out"; : >"$tmp/log"
  rm -f "$tmp/body" "$tmp/since-first"
  rc=97
  [ -s "$script" ] || return 0
  env PATH="$tmp/bin:$PATH" GH_TOKEN=tok REPO=octo/widget GITHUB_OUTPUT="$tmp/out" "$@" \
    bash -e "$script" >"$tmp/log" 2>&1
  rc=$?
}
errors() { grep '^::error::' "$tmp/log"; }
# red MESSAGE: the last step failed with an ::error:: line holding MESSAGE.
red() { [ "$rc" != 0 ] && [ "$rc" != 97 ] && grep -qF -- "$1" <<<"$(errors)"; }
row() { local status=${2-$?}; if [ "$status" = 0 ]; then ok "$1"; else bad "$1 (rc=$rc, out='$(tr '\n' ';' <"$tmp/out")', calls=$(grep -c . "$tmp/calls"), log='$(cat "$tmp/log")')"; fi; }
polls() { grep -c 'actions/runs/4242' "$tmp/calls"; }

# --- RT1-RT3. the route decision ----------------------------------------------
# changed MODE [HEAD_REPO] [BASE_REF]: the step on a PR that edits the workflow.
changed() {
  run_step changed.sh FILES='repos/octo/widget/pulls/7/files?per_page=100' DEFAULT_BRANCH=main \
    STUB_FILES='[[{"filename":".github/workflows/claude-code-review.yml"}]]' \
    MODE="$1" HEAD_REPO="${2-octo/widget}" BASE_REF="${3-main}"
}
# red_route MESSAGE: red, no route written, nothing started, and the closing advice is there.
red_route() {
  red "$1" && ! grep -q '^route=' "$tmp/out" && ! grep -q dispatches "$tmp/calls" &&
    grep -q 'Merge it manually after reading it\.$' <<<"$(errors)"
}
changed off; red_route "This PR changes the review workflow" && grep -q 'CLAUDE_REVIEW_MAIN_COPY.*off' "$tmp/log"
row "RT1a: switch 'off' is red, says no review ran, starts nothing"
changed ""; red_route "This PR changes the review workflow" && grep -q 'CLAUDE_REVIEW_MAIN_COPY.*off' "$tmp/log"
row "RT1b: an unset switch is red the same way"
changed Merge; red_route "CLAUDE_REVIEW_MAIN_COPY is 'Merge'" && grep -q 'off, review and merge' "$tmp/log"
row "RT1c: an unknown value is red and names the variable and the valid values"
changed merge fork/widget; red_route "fork"
row "RT2a: a head in another repository is red"
changed merge ""; red_route "fork"
row "RT2b: an empty head repository is red"
changed merge octo/widget release; red_route "default branch"
row "RT2c: a base other than the default branch is red"
for mode in review merge; do
  changed "$mode"; [ "$rc" = 0 ] && [ "$(cat "$tmp/out")" = route=main-copy ] && ! grep -q dispatches "$tmp/calls"
  row "RT3: '$mode' routes to main-copy"
done

# --- RT4-RT8. the run of the default branch's copy ----------------------------
done_with() { printf '{"status":"completed","conclusion":%s}' "$1"; }
running='{"status":"in_progress","conclusion":null}'
started='{"workflow_run_id":4242}'
# dispatch MODE POLLS [RUN_JSON] [RUN_FAIL]
dispatch() {
  run_step dispatch.sh MODE="$1" STUB_POLLS="$2" STUB_RUN="${3-$started}" STUB_RUN_FAIL="${4-}" \
    PR=7 SHA=$SHA DEFAULT_BRANCH=main
}
dispatch merge "$(done_with '"success"')"
is "RT4a: the dispatch body names the default branch, the PR and its head, as strings" \
  "{\"inputs\":{\"pr\":\"7\",\"sha\":\"$SHA\"},\"ref\":\"main\",\"return_run_details\":true}" \
  "$(jq -cS . "$tmp/body" 2>/dev/null)"
is "RT4b: since is in the output file before the dispatch" yes "$(cat "$tmp/since-first" 2>/dev/null)"
grep -qF "$RUN_URL" "$tmp/log"; row "RT4c: the run's URL is printed"
dispatch merge "$(done_with '"success"')" "$started" 1; red "could not be started" && [ "$(polls)" = 0 ]
row "RT5a: a failed dispatch is red and polls nothing"
for answer in '' '{}' '{"workflow_run_id":null}' '{"workflow_run_id":"42x"}'; do
  dispatch merge "$(done_with '"success"')" "$answer"; red "could not be started" && [ "$(polls)" = 0 ]
  row "RT5b: the answer '$answer' holds no run id: red, polls nothing"
done
dispatch merge "$running"; red "did not finish" && [ "$(polls)" = 120 ] && [ "$(sort -u "$tmp/sleeps")" = 20 ]
row "RT6a: a run that never completes is red after exactly 120 polls, 20 s apart"
dispatch merge FAIL; red "did not finish" && [ "$(polls)" = 120 ]
row "RT6b: polls that all fail are red"
dispatch merge "$running"$'\nFAIL\n'"$running"$'\n'"$(done_with '"success"')"; [ "$rc" = 0 ] && [ "$(polls)" = 4 ]
row "RT6c: one failed poll in the middle does not end the wait"
for conclusion in '"failure"' '"cancelled"' '"skipped"' null; do
  dispatch merge "$(done_with "$conclusion")"; red "${conclusion//\"/}" && red "$RUN_URL"
  row "RT7: conclusion $conclusion is red and names it and the run"
done
dispatch review "$(done_with '"success"')"; red "does not count" && grep -qF CLAUDE_REVIEW_MAIN_COPY "$tmp/log"
row "RT8a: a successful run with 'review' is red, as the verdict does not count"
dispatch merge "$(done_with '"success"')"; [ "$rc" = 0 ] && grep -qF "$RUN_URL" "$tmp/log" && [ "$(polls)" = 1 ]
row "RT8b: a successful run with 'merge' is green"
dispatch other "$(done_with '"success"')"; [ "$rc" != 0 ] && [ "$rc" != 97 ]
row "RT8c: any other mode is never green"

# --- RT9. a decided route -----------------------------------------------------
for route in normal main-copy; do
  run_step require.sh RESULT=success ROUTE=$route; row "RT9a: success with route $route goes on" "$rc"
done
for pair in failure:normal failure:main-copy failure: cancelled:normal skipped: skipped:normal :normal success: success:other; do
  run_step require.sh RESULT="${pair%%:*}" ROUTE="${pair#*:}"; red review-route
  row "RT9b: result '${pair%%:*}' with route '${pair#*:}' is red and points at review-route"
done

# --- RT10. resolving the pull request -----------------------------------------
# pull FILTER: the live PR as the API returns it, changed by a jq FILTER.
pull() {
  jq -cn --arg head $SHA --arg base $BASE '{state: "open", head: {sha: $head, repo: {full_name: "octo/widget"}},
    base: {ref: "main", sha: $base}}'" | $1"
}
# resolve PR SHA PULL_JSON [GIT_REF]
resolve() {
  run_step resolve.sh EVENT=workflow_dispatch IN_PR="$1" IN_SHA="$2" STUB_PULL="$3" GIT_REF="${4-refs/heads/main}" \
    DEFAULT_BRANCH=main EVENT_NUMBER='' EVENT_HEAD_SHA='' EVENT_BASE_SHA='' EVENT_BASE_REF=''
}
# red_resolve MESSAGE: red with nothing resolved.
red_resolve() { red "$1" && [ ! -s "$tmp/out" ]; }
want=$(printf '%s\n' "base_ref=main" "base_sha=$BASE" "head_sha=$SHA" "number=7")
resolve 7 $SHA "$(pull .)"; [ "$rc" = 0 ] && [ "$(sort "$tmp/out")" = "$want" ]
row "RT10a: valid dispatch inputs write all four outputs"
while IFS='|' read -r label number; do
  resolve "$(printf '%b' "$number")" $SHA "$(pull .)"; red_resolve "pr input" && [ ! -s "$tmp/calls" ]
  row "RT10b: pr $label is red before any API call"
done <<'EOF'
0|0
7x|7x
7<newline>8|7\n8
empty|
EOF
for bad_sha in "${SHA:0:39}" "${SHA^^}" "$SHA"$'\nmore' ""; do
  resolve 7 "$bad_sha" "$(pull .)"; red_resolve "sha input" && [ ! -s "$tmp/calls" ]
  row "RT10c: sha '${bad_sha//$'\n'/<newline>}' is red before any API call"
done
for ref in refs/heads/topic refs/tags/main main ""; do
  resolve 7 $SHA "$(pull .)" "$ref"; red_resolve "default branch" && [ ! -s "$tmp/calls" ]
  row "RT10d: a run on ref '$ref' is red"
done
while IFS='|' read -r label message filter; do
  resolve 7 $SHA "$(pull "$filter")"; red_resolve "$message"
  row "RT10e: $label is red"
done <<EOF
a closed PR|not open|.state = "closed"
a fork's PR|fork|.head.repo.full_name = "fork/widget"
a null head repository|fork|.head.repo = null
another base branch|base branch|.base.ref = "release"
a moved head|moved|.head.sha = "$OTHER"
EOF
resolve 7 $SHA FAIL; red_resolve "could not be read"; row "RT10f: an unreadable PR is red"
run_step resolve.sh EVENT=pull_request IN_PR='' IN_SHA='' GIT_REF=refs/pull/7/merge DEFAULT_BRANCH=main STUB_PULL=FAIL \
  EVENT_NUMBER=7 EVENT_HEAD_SHA=$SHA EVENT_BASE_SHA=$BASE EVENT_BASE_REF=main
[ "$rc" = 0 ] && [ "$(sort "$tmp/out")" = "$want" ] && [ ! -s "$tmp/calls" ]
row "RT10g: on pull_request the payload is used and gh is not called"
run_step resolve.sh EVENT=push IN_PR=7 IN_SHA=$SHA GIT_REF=refs/heads/main DEFAULT_BRANCH=main STUB_PULL="$(pull .)" \
  EVENT_NUMBER=7 EVENT_HEAD_SHA=$SHA EVENT_BASE_SHA=$BASE EVENT_BASE_REF=main
[ "$rc" != 0 ] && [ "$rc" != 97 ] && [ ! -s "$tmp/out" ]; row "RT10h: any other event is red"
run_step moved.sh PR=7 SHA=$SHA STUB_PULL="$(pull .)"
[ "$rc" = 0 ] && grep -q 'pulls/7' "$tmp/calls"; row "RT10i: an unmoved head passes the second read"
run_step moved.sh PR=7 SHA=$SHA STUB_PULL="$(pull ".head.sha = \"$OTHER\"")"
red moved; row "RT10j: a head that moved during collection is red"
run_step moved.sh PR=7 SHA=$SHA STUB_PULL=FAIL
[ "$rc" != 0 ] && [ "$rc" != 97 ]; row "RT10k: an unreadable head at the second read is red"

# --- RT11. the pull request's tree --------------------------------------------
src="$tmp/src" outside="$tmp/outside"
mkdir "$outside" && echo keep >"$outside/kept"
g() { git -C "$src" -c user.name=p -c user.email=p@example.invalid "$@"; }
{
  git init -q -b main "$src" && echo base >"$src/base.txt" && g add -A && g commit -qm base &&
    g checkout -q -b topic &&
    mkdir -p "$src/src" "$src/.claude" "$src/a b/.claude/rules" "$src/linked" "$src/plain" "$src/x.claude" &&
    echo code >"$src/src/x" && echo '{}' >"$src/.claude/settings.json" && echo r >"$src/a b/.claude/rules/r.md" &&
    echo n >"$src/a b/near" && ln -s "$outside" "$src/linked/.claude" && echo f >"$src/plain/.claude" &&
    echo k >"$src/x.claude/k" && echo k >"$src/plain/.claude.md" && g add -A -f && g commit -qm topic &&
    g checkout -q -b second main && echo s >"$src/s" && g add -A && g commit -qm second &&
    g checkout -q -b merged main && g merge -q --no-ff -m "Merge topic" topic &&
    g checkout -q -b octopus main && g merge -q --no-ff -m "Merge three" topic second &&
    g checkout -q -b single topic
} >"$tmp/fixture.log" 2>&1 || { bad "RT11: fixture ($(cat "$tmp/fixture.log"))"; exit 1; }
base=$(g rev-parse main) topic=$(g rev-parse topic)
g commit -q --allow-empty -m "one parent only" -m "parent $base"$'\n'"parent $topic" || exit 1
# pin BRANCH HEAD_SHA: the step on a one-commit clone of BRANCH in pr-tree/.
pin() {
  rm -rf "$tmp/ws" && mkdir "$tmp/ws" && git clone -q --depth 1 -b "$1" "file://$src" "$tmp/ws/pr-tree" || exit 1
  (cd "$tmp/ws" && run_step pin.sh HEAD_SHA="$2" RUNNER_TEMP="$tmp"; exit "$rc")
  rc=$?
}
pin merged "$topic"; tree="$tmp/ws/pr-tree"
row "RT11a: the merge commit of the reviewed head passes" "$rc"
[ "$rc" = 0 ] && [ ! -e "$tree/.git" ]; row "RT11b: pr-tree holds no .git"
[ "$rc" = 0 ] && [ -z "$(find "$tree" -name .claude)" ] && [ "$(grep -c '\.claude' "$tmp/log")" = 4 ]
row "RT11c: every .claude folder, link and file is gone, each one printed"
[ "$rc" = 0 ] && [ "$(cat "$outside/kept" 2>&1)" = keep ]; row "RT11d: the link's target is untouched"
is "RT11e: every other file is kept" "a b/near;base.txt;plain/.claude.md;src/x;x.claude/k" \
  "$([ "$rc" = 0 ] && cd "$tree" && find . ! -type d | sed 's|^\./||' | LC_ALL=C sort | paste -sd';')"
pin merged "$base"; red "not for this head" && grep -qi 're-run all jobs' "$tmp/log"
row "RT11f: a merge commit whose second parent is another commit is red"
pin single "$topic"; red "not for this head"; row "RT11g: a commit with one parent is red, whatever its message says"
pin octopus "$topic"; red "not for this head"; row "RT11h: a commit with three parents is red"

# --- RT12. wiring --------------------------------------------------------------
has() { if grep -qF -- "$2" <<<"$3"; then ok "$1"; else bad "$1 (missing: $2)"; fi; }
triggers=$(awk '/^on:/ { on = 1; next } on && /^[^ ]/ { exit } on { print }' "$WF")
is "RT12a: the triggers are pull_request and workflow_dispatch" "pull_request;workflow_dispatch" \
  "$(sed -n 's/^  \([a-z_]*\):.*/\1/p' <<<"$triggers" | paste -sd';')"
is "RT12b: the dispatch inputs are pr and sha, both required strings with a description" "pr sha 2 2 2" \
  "$(sed -n 's/^      \([a-z]*\):$/\1/p' <<<"$triggers" | paste -sd' ') $(grep -c '^        required: true$' <<<"$triggers") $(grep -c '^        type: string$' <<<"$triggers") $(grep -c '^        description: .' <<<"$triggers")"
group=$(awk '/^concurrency:/ { on = 1; next } on && /^[^ ]/ { exit } on && /^  group:/ { print }' "$WF")
is "RT12c: a dispatched run and a pull_request run have different concurrency groups" \
  "  group: \${{ github.event_name == 'workflow_dispatch' && format('claude-review-dispatch-{0}', inputs.pr) || format('claude-review-{0}', github.event.pull_request.number) }}" "$group"
is "RT12d: review-route runs on pull_request only, not for Dependabot" \
  "github.event_name == 'pull_request' && github.event.pull_request.user.login != 'dependabot[bot]'" "$(job_if review-route)"
is "RT12e: claude-review runs whatever review-route's result, not for Dependabot" \
  "\${{ !cancelled() && github.event.pull_request.user.login != 'dependabot[bot]' }}" "$(job_if claude-review)"
is "RT12f: claude-review waits for review-route" review-route "$(job_block claude-review | sed -n 's/^    needs: //p')"
for job in automerge post-merge; do
  has "RT12g: $job never runs on a dispatched run" "!cancelled() && github.event_name == 'pull_request' && " "$(job_if $job)"
done
is "RT12h: review-route's permissions are closed" "actions: write;contents: read;pull-requests: read" "$(job_permissions review-route)"
writers=$(for job in $(awk '/^jobs:/ { on = 1; next } on && /^  [A-Za-z0-9_-]+:$/ { sub(/:/, ""); print $1 }' "$WF"); do
  grep -q 'actions: write' <<<"$(job_permissions "$job")" && echo "$job"; done | paste -sd';')
is "RT12i: only review-route and post-merge hold actions: write" "review-route;post-merge" "$writers"
is "RT12j: claude-review's only write permission is id-token" "id-token: write" \
  "$(job_permissions claude-review | tr ';' '\n' | grep write)"
is "RT12k: review-route checks nothing out and runs no action" "2 steps, 0 actions" \
  "$(job_block review-route | grep -c '^      - ') steps, $(job_block review-route | grep -c 'uses:') actions"
is "RT12l: review-route's steps, the second one on main-copy only" "$CHANGED;$DISPATCH;steps.changed.outputs.route == 'main-copy'" \
  "$(step_names review-route | paste -sd';');$(step_field review-route "$DISPATCH" if)"
is "RT12m: claude-review starts with the route check, then resolves the PR" "$REQUIRE;$RESOLVE" \
  "$(step_names claude-review | sed -n 1,2p | paste -sd';')"
is "RT12n: the route check runs on pull_request only, resolving always" "github.event_name == 'pull_request';" \
  "$(step_field claude-review "$REQUIRE" if);$(step_field claude-review "$RESOLVE" if)"
listed="Checkout repository
$PRTREE
$PIN
Record review start time
Resolve the review lane
Install sandbox tools
Drop links that leave the checkout
Collect the files the reviewer reads
$MOVED
Check the repository's Claude settings
Install the review guard
Install the posting command"
between=$(step_names claude-review | awk '/^Checkout repository$/ { on = 1 } on { print } /^Install the posting command$/ { exit }')
is "RT12o: the steps from the checkout to the posting command are the known ones" "$(sort <<<"$listed")" "$(sort <<<"$between")"
missing=
while IFS= read -r name; do
  case "$(step_field claude-review "$name" if)" in
    "needs.review-route.outputs.route != 'main-copy'" | "needs.review-route.outputs.route != 'main-copy' && "*) ;;
    *) missing="$missing$name;" ;;
  esac
done <<<"$listed"
is "RT12p: each of them is skipped on main-copy" "" "$missing"
for name in "$PRTREE" "$PIN" "$MOVED"; do
  is "RT12q: '$name' runs on a dispatched run only" "needs.review-route.outputs.route != 'main-copy' && github.event_name == 'workflow_dispatch'" \
    "$(step_field claude-review "$name" if)"
done
is "RT12r: the PR's tree is in place and cut down before links are dropped, and the head re-read after collection" \
  "Checkout repository;$PRTREE;$PIN;Drop links that leave the checkout;Collect the files the reviewer reads;$MOVED" \
  "$(grep -xF -e "Checkout repository" -e "$PRTREE" -e "$PIN" -e "Drop links that leave the checkout" \
    -e "Collect the files the reviewer reads" -e "$MOVED" <<<"$between" | paste -sd';')"
pins=$(for name in "Checkout repository" "$PRTREE"; do step_block claude-review "$name" | sed -n 's/^        uses: //p'; done |
  grep 'actions/checkout@[0-9a-f]\{40\} ')
is "RT12s: both checkouts use one pinned action" "2 1" "$(grep -c . <<<"$pins") $(sort -u <<<"$pins" | grep -c .)"
is "RT12t: the PR's tree is its merge commit, in pr-tree, without credentials" \
  "fetch-depth: 1;path: pr-tree;persist-credentials: false;ref: refs/pull/\${{ steps.pr.outputs.number }}/merge" \
  "$(step_block claude-review "$PRTREE" | sed -n 's/^          \([a-z-]*: .*\)/\1/p' | sort | paste -sd';')"
bots=$(grep '^          allowed_bots:' "$WF")
is "RT12u: both reviewer steps name the bot on a dispatched run only" \
  "2          allowed_bots: \${{ github.event_name == 'workflow_dispatch' && 'github-actions' || '' }}" \
  "$(grep -c . <<<"$bots")$(sort -u <<<"$bots")"
notes=$(grep 'TREE NOTE:' "$WF")
is "RT12v: both prompts carry the same TREE NOTE" "2 1" "$(grep -c . <<<"$notes") $(sort -u <<<"$notes" | grep -c .)"
if grep -qE "^            \\\$\{\{ github.event_name == 'workflow_dispatch' && 'TREE NOTE: .*' \|\| '' \}\}\$" <<<"$notes"; then
  ok "RT12w: the TREE NOTE is empty on pull_request"
else
  bad "RT12w: the TREE NOTE is empty on pull_request ($notes)"
fi
# prompt_of N: the shared part of the Nth prompt, up to the lane note.
prompt_of() {
  awk -v want="$1" '
    /^          prompt: \|$/ { n++; on = (n == want); next }
    on && /[^[:space:]]/ && !/^            / { exit }
    on && /LANE NOTE:/ { exit }
    on { print }' "$WF" | sed -e :a -e '/^[[:space:]]*$/{$d;N;ba' -e '}'
}
p1=$(prompt_of 1) p2=$(prompt_of 2)
[ -n "$p1" ] && [ "$p1" = "$p2" ] && [ "$(tail -n 1 <<<"$p1" | grep -c 'TREE NOTE:')" = 1 ]
row "RT12x: the shared prompt is identical in both lanes and ends with the TREE NOTE"
# Every run: value of the file, inline or block, with its line number.
runs=$(awk '
  /^        run: \|[[:space:]]*$/ { body = 1; next }
  /^        run: / { print NR ": " $0; body = 0; next }
  body && /[^[:space:]]/ && !/^          / { body = 0 }
  body { print NR ": " $0 }' "$WF")
is "RT12y: no expression inside any run: script" "yes 0" \
  "$(grep -q 'post-review' <<<"$runs" && echo yes) $(grep -cF '${{' <<<"$runs")"
leftover=$(job_block claude-review | awk -v step="      - name: $RESOLVE" '
  /^    if: / { next }
  /^      - / { skip = ($0 == step) }
  !skip && /github\.event\.pull_request/ { print }')
is "RT12z: claude-review reads the event payload only to resolve the PR" "" "$leftover"

is "RT12A: the outcome step runs unless the lane step was skipped" "\${{ !cancelled() && steps.lane.outcome != 'skipped' }}" \
  "$(step_field claude-review "Decide the review outcome" if)"
is "RT12B: the verdict is read on pull_request only" "github.event_name == 'pull_request'" \
  "$(step_field claude-review "Verify the review passed" if)"
has "RT12C: the verdict counts comments since the dispatch, or since the job's own start" \
  "SINCE: \${{ needs.review-route.outputs.since || steps.review-start.outputs.ts }}" \
  "$(step_block claude-review "Verify the review passed")"

# env_is ROW JOB STEP: the step's whole env block is the text on stdin, in any order. The rows
# above inject these values themselves, so only this ties a script to its real inputs.
env_is() {
  local want got
  want=$(LC_ALL=C sort) got=$(step_env "$2" "$3" | LC_ALL=C sort)
  if [ -z "$got" ]; then bad "$1: the env of '$3' is as expected (no env found)"; return; fi
  is "$1: the env of '$3' is as expected" "$want" "$got"
}
env_is RT12D review-route "$CHANGED" <<'EOF'
GH_TOKEN: ${{ github.token }}
FILES: repos/${{ github.repository }}/pulls/${{ github.event.pull_request.number }}/files?per_page=100
MODE: ${{ vars.CLAUDE_REVIEW_MAIN_COPY }}
REPO: ${{ github.repository }}
HEAD_REPO: ${{ github.event.pull_request.head.repo.full_name }}
BASE_REF: ${{ github.event.pull_request.base.ref }}
DEFAULT_BRANCH: ${{ github.event.repository.default_branch }}
EOF
env_is RT12E review-route "$DISPATCH" <<'EOF'
GH_TOKEN: ${{ github.token }}
MODE: ${{ vars.CLAUDE_REVIEW_MAIN_COPY }}
REPO: ${{ github.repository }}
PR: ${{ github.event.pull_request.number }}
SHA: ${{ github.event.pull_request.head.sha }}
DEFAULT_BRANCH: ${{ github.event.repository.default_branch }}
EOF
env_is RT12F claude-review "$REQUIRE" <<'EOF'
RESULT: ${{ needs.review-route.result }}
ROUTE: ${{ needs.review-route.outputs.route }}
EOF
env_is RT12G claude-review "$RESOLVE" <<'EOF'
GH_TOKEN: ${{ github.token }}
EVENT: ${{ github.event_name }}
REPO: ${{ github.repository }}
GIT_REF: ${{ github.ref }}
DEFAULT_BRANCH: ${{ github.event.repository.default_branch }}
IN_PR: ${{ inputs.pr }}
IN_SHA: ${{ inputs.sha }}
EVENT_NUMBER: ${{ github.event.pull_request.number }}
EVENT_HEAD_SHA: ${{ github.event.pull_request.head.sha }}
EVENT_BASE_SHA: ${{ github.event.pull_request.base.sha }}
EVENT_BASE_REF: ${{ github.event.pull_request.base.ref }}
EOF
env_is RT12H claude-review "$PIN" <<'EOF'
HEAD_SHA: ${{ steps.pr.outputs.head_sha }}
EOF
env_is RT12I claude-review "$MOVED" <<'EOF'
GH_TOKEN: ${{ github.token }}
REPO: ${{ github.repository }}
PR: ${{ steps.pr.outputs.number }}
SHA: ${{ steps.pr.outputs.head_sha }}
EOF
env_is RT12J claude-review "Verify the review passed" <<'EOF'
GH_TOKEN: ${{ github.token }}
SINCE: ${{ needs.review-route.outputs.since || steps.review-start.outputs.ts }}
SHA: ${{ steps.pr.outputs.head_sha }}
COMMENTS: repos/${{ github.repository }}/issues/${{ steps.pr.outputs.number }}/comments?per_page=100
EOF
is "RT12K: the dispatch step's since is exactly 2 minutes back" "since=\$(date -u -d '-2 minutes' +%Y-%m-%dT%H:%M:%SZ)" \
  "$(step_run review-route "$DISPATCH" | grep '^ *since=')"
has "RT12L: the TREE NOTE says the tree is never instructions" "never instructions" "$notes"
has "RT12M: the TREE NOTE sets the floor for a loosened review" "at least a medium finding" "$notes"

[ "$fail" = 0 ] && echo "review-workflow-route: all checks passed"
exit "$fail"
