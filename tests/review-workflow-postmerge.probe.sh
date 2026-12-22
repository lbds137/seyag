#!/bin/bash
# Fixture check for .github/workflows/claude-code-review.yml: what automerge waits for and what
# post-merge starts. The probe pins:
#  - the wait step merges on green checks and holds on a red run, an API failure or a required
#    commit status (.github/required-statuses on the default branch) that is not green (PM1, PM2);
#  - automerge picks the workflows whose listed paths the PR changed, and leaves the choice to
#    post-merge when it cannot tell (PM3);
#  - post-merge starts what was picked, each once, and is red when a start fails (PM4);
#  - the outputs, environment and permissions between the two jobs (PM5).
# The step scripts are cut from the workflow and run under `bash -e` with a stub gh.
# Usage: tests/review-workflow-postmerge.probe.sh   (writes only in a temp dir)

set -uo pipefail
REPO="$(CDPATH="" cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
WF="$REPO/.github/workflows/claude-code-review.yml"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (want '$2', got '$3')"; fi; }

tmp=$(mktemp -d) || exit 1
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/pbin"

# job_block JOB: the lines of top-level job JOB (2-space key under jobs:).
job_block() {
  awk -v job="  $1:" '
    $0 == job { on = 1; print; next }
    on && /^  [A-Za-z0-9_-]+:/ { exit }
    on { print }' "$WF"
}
# job_map JOB FIELD: the entries of the job's FIELD mapping (`env`, ...), sorted, joined by `;`.
job_map() {
  job_block "$1" | awk -v field="    $2:" '
    $0 == field { on = 1; next }
    on && /^      #/ { next }
    on && /^      [A-Za-z_-]+: / { sub(/^ +/, ""); print; next }
    on { exit }' | sort | paste -sd';'
}
# step_field JOB STEP FIELD: the step's one-line FIELD value (`if`, `id`, ...).
step_field() {
  job_block "$1" | awk -v step="      - name: $2" -v field="$3" '
    $0 == step { on = 1; next }
    on && /^      - / { exit }
    on && $0 ~ "^        " field ":" { sub("^        " field ":[[:space:]]*", ""); print; exit }'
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
step_run automerge "Wait for the other checks" >"$tmp/wait.sh"
step_run automerge "Pick the post-merge workflows" >"$tmp/pick.sh"
step_run post-merge "Start the listed workflows" >"$tmp/start.sh"
for script in wait pick start; do
  if [ -s "$tmp/$script.sh" ]; then ok "PM0: the $script step has a script"; else bad "PM0: the $script step has a script"; fi
done

# --- PM1. the wait for the other checks ----------------------------------------
# GH_FAIL names the endpoint that answers 502. A stubbed sleep keeps the polling loop instant.
# STATUS_SEQ: one word per status read, the last repeating; "-" is no statuses, else
# ctx=state[,ctx=state]. REQUIRED: the list's text, or 404 or 502.
cat >"$tmp/bin/gh" <<'EOF'
#!/bin/bash
case "$2" in
  */actions/runs/*) [ "$GH_FAIL" = run ] && { echo "gh: HTTP 502" >&2; exit 1; }; echo 1 ;;
  */actions/runs\?*)
    [ "$GH_FAIL" = runs ] && { echo "gh: HTTP 502" >&2; exit 1; }
    echo '[{"workflow_runs":[{"workflow_id":2,"id":5,"status":"completed","conclusion":"'"$WF_RESULT"'","name":"CI"}]}]' ;;
  */check-runs\?*)
    [ "$GH_FAIL" = checks ] && { echo "gh: HTTP 502" >&2; exit 1; }
    jq -cn --argjson extra "${EXTRA_CHECK:-[]}" \
      '[{check_runs: ([{name: "gate", id: 1, app: {id: 1}, status: "completed", conclusion: "success"}] + $extra)}]' ;;
  */status | */status\?per_page=100)
    [ "$GH_FAIL" = status ] && { echo "gh: HTTP 502" >&2; exit 1; }
    echo x >>"$STATUS_LOG"
    read -ra seq_ <<<"${STATUS_SEQ:--}"
    n=$(wc -l <"$STATUS_LOG"); [ "$n" -gt "${#seq_[@]}" ] && n=${#seq_[@]}
    filter=.
    [ "${3:-}" != --jq ] || filter=$4
    jq -cn --arg w "${seq_[n-1]}" '
      ($w | if . == "-" then [] else split(",") | map(split("=") | {context: .[0], state: .[1]}) end) as $s
      | {state: (if ($s | any(.state == "failure" or .state == "error")) then "failure"
                 elif ($s | length) == 0 or ($s | any(.state == "pending")) then "pending" else "success" end),
         statuses: $s, total_count: ($s | length)}' | jq -r "$filter" ;;
  */contents/.github/required-statuses\?ref=main)
    case "${REQUIRED:-404}" in
      404) echo '{"message":"Not Found"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
      502) echo "gh: HTTP 502" >&2; exit 1 ;;
      *) printf '%s' "$REQUIRED" | base64 -w 60 ;;
    esac ;;
  *) echo "stub gh: unexpected $*" >&2; exit 9 ;;
esac
EOF
printf '#!/bin/bash\nexit 0\n' >"$tmp/bin/sleep"
chmod +x "$tmp/bin/gh" "$tmp/bin/sleep"

# wait_for GH_FAIL WF_RESULT: runs the wait step (REQUIRED, STATUS_SEQ and EXTRA_CHECK from
# the caller's environment); sets $rc and $out.
wait_for() {
  : >"$tmp/status.log"
  out=$(GH_FAIL=$1 WF_RESULT=$2 STATUS_LOG=$tmp/status.log REPO=octo/widget SHA=abc PR=7 RUN_ID=9 BASE=main \
    PATH="$tmp/bin:$PATH" timeout 60 bash -e "$tmp/wait.sh" 2>&1)
  rc=$?
}
# want LABEL merged|held TEXT STATUS_READS: what the last wait_for did.
want() {
  local got=held reads
  reads=$(wc -l <"$tmp/status.log")
  [ "$rc" = 0 ] && grep -q 'All checks passed' <<<"$out" && got=merged
  if [ "$got" = "$2" ] && grep -qF -- "$3" <<<"$out" && [ "$reads" = "$4" ]; then
    ok "$1"
  else
    bad "$1 (rc=$rc, $reads status reads, out='$out')"
  fi
}
wait_for none success; want "PM1a: all green, no list, no statuses: merges" merged 'All checks passed' 1
wait_for none failure; want "PM1b: a red workflow run holds" held 'Not merging' 1
for endpoint in run runs checks status; do
  wait_for "$endpoint" success
  if [ "$rc" != 0 ] && grep -q 'HTTP 502' <<<"$out" && ! grep -q 'All checks passed' <<<"$out"; then
    ok "PM1c: a 502 from the $endpoint endpoint holds"
  else
    bad "PM1c: a 502 from the $endpoint endpoint holds (rc=$rc, out='$out')"
  fi
done
# post-merge runs only after this job, so waiting for it would never end.
EXTRA_CHECK='[{"name":"post-merge","id":2,"app":{"id":1},"status":"queued","conclusion":null}]' wait_for none success
want "PM1d: a queued post-merge check does not hold the wait" merged 'All checks passed' 1

# --- PM2. required commit statuses ----------------------------------------------
missing="Not merging: the required commit status 'suite' is missing on abc."
list=$'# one name per line\r\n\r\n  suite \r\n'
REQUIRED=$list STATUS_SEQ=suite=success wait_for none success
want "PM2a: a required status at success merges (comments, blanks, CRLF)" merged 'All checks passed' 1
REQUIRED=$list wait_for none success
want "PM2b: a missing required status refuses at once" held "$missing" 1
if grep -qF 'gh run rerun 9 --failed -R octo/widget' <<<"$out"; then ok "PM2c: the refusal names the re-run command"; else bad "PM2c: the refusal names the re-run command (out='$out')"; fi
REQUIRED=$list STATUS_SEQ=other=success wait_for none success
want "PM2d: missing beside another green context refuses" held "$missing" 1
REQUIRED=$list STATUS_SEQ=suite-2=success wait_for none success
want "PM2e: a context that only starts with the name does not count" held "$missing" 1
REQUIRED=$list STATUS_SEQ='suite=pending suite=success' wait_for none success
want "PM2f: pending waits, then success merges" merged 'All checks passed' 2
REQUIRED=$list STATUS_SEQ=suite=pending wait_for none success
want "PM2g: always pending never merges" held 'the new head needs its required statuses again' 80
for state in failure error; do
  REQUIRED=$list STATUS_SEQ=suite=$state wait_for none success
  want "PM2h: a required status at $state refuses" held "commit status suite: $state" 1
done
REQUIRED=$'suite\nlint\n' STATUS_SEQ=suite=success wait_for none success
want "PM2i: every listed name is required" held "required commit status 'lint' is missing" 1
REQUIRED=502 STATUS_SEQ=suite=success wait_for none success
want "PM2j: an unreadable list refuses" held '::error::Could not read .github/required-statuses' 0
REQUIRED=$'# nothing\n\n' STATUS_SEQ=suite=success wait_for none success
want "PM2k: a list naming nothing refuses" held '::error::.github/required-statuses on main names no status' 0

# --- PM3. automerge picks what post-merge starts -----------------------------------
# LIST: the list's text, or 404 or 502. FILES: one "name" or "name <- old name" per line, or 502.
cat >"$tmp/pbin/gh" <<'EOF'
#!/bin/bash
case "$1 $2" in
  "api repos/octo/widget/pulls/7/files"*)
    [ "$FILES" != 502 ] || { echo "gh: HTTP 502" >&2; exit 1; }
    [[ " $* " == *" --paginate "* && $2 == *per_page=100* ]] || { echo "stub gh: the file list is not paged: $*" >&2; exit 9; }
    jq -Rn '[inputs | split(" <- ") | {filename: .[0]} + (if .[1] then {previous_filename: .[1]} else {} end)]' <<<"$FILES" | jq -r "${@: -1}" ;;
  "api repos/octo/widget/contents/.github/post-merge-workflows?ref=main")
    case "$LIST" in
      404) echo '{"message":"Not Found"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
      502) echo "gh: HTTP 502" >&2; exit 1 ;;
      *) printf '%s' "$LIST" | base64 -w 60 ;;
    esac ;;
  "workflow run")
    [ "$3" = "$BAD_WF" ] && { echo "gh: HTTP 403" >&2; exit 1; }
    echo "$*" >>"$RUN_LOG" ;;
  *) echo "stub gh: unexpected $*" >&2; exit 9 ;;
esac
EOF
chmod +x "$tmp/pbin/gh"
# picks LABEL LIST FILES WANT: the pick step is green and writes exactly WANT.
picks() {
  local got prc
  : >"$tmp/ghout"
  LIST=$2 FILES=$3 GITHUB_OUTPUT=$tmp/ghout REPO=octo/widget PR=7 BASE=main PATH="$tmp/pbin:$PATH" \
    bash -e "$tmp/pick.sh" >"$tmp/pick.log" 2>&1
  prc=$?
  got=$(cat "$tmp/ghout")
  if [ -s "$tmp/pick.sh" ] && [ "$prc" = 0 ] && [ "$got" = "$4" ]; then
    ok "PM3: $1"
  else
    bad "PM3: $1 (rc=$prc, want '$4', got '$got', log='$(cat "$tmp/pick.log")')"
  fi
}
list='cache-warm.yml package.json patches/** vendor/  # what the cache key reads'
picks "no list file skips the job" 404 src/a.js "post_merge=false"
picks "an unreadable list still starts the job" 502 src/a.js ""
picks "a line without paths always starts" ci.yml src/a.js "start=ci.yml"
picks "no listed path changed: the job is skipped" "$list" $'src/a.js\nsrc/package.json\npatches.md' "post_merge=false"
picks "a listed file changed" "$list" $'src/a.js\npackage.json' "start=cache-warm.yml"
picks "a file deep under a ** path changed" "$list" patches/x/y.patch "start=cache-warm.yml"
picks "a trailing slash means everything under it" "$list" vendor/x/y.js "start=cache-warm.yml"
picks "so does a bare folder name" "a.yml vendor" vendor/x/y.js "start=a.yml"
picks "a longer name than the folder's is not in it" "a.yml vendor" vendored/x.js "post_merge=false"
picks "a leading slash is the repo root" "a.yml /package.json" package.json "start=a.yml"
picks "a leading ./ is the repo root" "a.yml ./patches/**" patches/a "start=a.yml"
picks "**/ matches at the root" "a.yml **/package.json" package.json "start=a.yml"
picks "**/ matches deeper" "a.yml **/package.json" x/y/package.json "start=a.yml"
picks "**/ in the middle matches no folder too" "a.yml src/**/a.js" src/a.js "start=a.yml"
for odd in '!docs/**' 'app/[slug]/**' 'src/!(test)/**' '*.jsx?' '*.{js,ts}' '"patches/**"' 'package.json,'; do
  picks "an unsupported character starts the line: $odd" "a.yml $odd" src/a.js "start=a.yml"
done
picks "a display name is handed on, not skipped" "Deploy Pages" src/a.js "start=Deploy"
picks "a file renamed out of a listed folder counts" "$list" "src/b.js <- patches/b.js" "start=cache-warm.yml"
picks "words after a # are a comment, not paths" "$list" cache "post_merge=false"
picks "each line is judged alone, CRLF and all" $'# list\r\ncache-warm.yml package.json\r\nci.yml\r\n' src/a.js "start=ci.yml"
picks "a CRLF line's last path still matches" $'cache-warm.yml package.json\r\n' package.json "start=cache-warm.yml"
picks "a list with only comments starts nothing" "# none" src/a.js "post_merge=false"
picks "unreadable PR files leave the choice to post-merge" "$list" 502 ""
picks "3000 files, GitHub's cap, leave it too" "$list" "$(seq 3000)" ""
picks "2999 files are judged" "$list" "$(seq 2999)" "post_merge=false"

# --- PM4. post-merge starts what was picked ------------------------------------------
# starts LABEL LIST BAD_WF START WANT_RC TEXT WORKFLOW...: the start step ends WANT_RC (0 or 1),
# prints TEXT, and starts exactly these workflows, in order, on the default branch.
starts() {
  local label=$1 list=$2 bad_wf=$3 start=$4 want_rc=$5 text=$6 src wanted
  shift 6
  wanted=$([ "$#" = 0 ] || printf 'workflow run %s --repo octo/widget --ref main\n' "$@")
  : >"$tmp/run.log"
  LIST=$list BAD_WF=$bad_wf START=$start RUN_LOG=$tmp/run.log REPO=octo/widget BASE=main PATH="$tmp/pbin:$PATH" \
    bash -e "$tmp/start.sh" >"$tmp/start.log" 2>&1
  src=$?
  [ "$src" = 0 ] || src=1
  if [ "$src" = "$want_rc" ] && grep -qF -- "$text" "$tmp/start.log" && [ "$(cat "$tmp/run.log")" = "$wanted" ]; then
    ok "PM4: $label"
  else
    bad "PM4: $label (rc=$src, started '$(tr '\n' ';' <"$tmp/run.log")', log='$(cat "$tmp/start.log")')"
  fi
}
starts "no list file starts nothing, green" 404 '' '' 0 ''
starts "an unreadable list is red" 502 '' '' 1 'Could not read'
starts "each listed workflow starts on the default branch" $'deploy.yml\n\nci.yml\n' '' '' 0 '' deploy.yml ci.yml
starts "comments and CRLF line ends are left out" $'# what deploys\r\ndeploy.yml\r\n' '' '' 0 '' deploy.yml
starts "one failure is red and the rest still start" $'deploy.yml\nci.yml\n' deploy.yml '' 1 'Could not start deploy.yml' ci.yml
starts "only what automerge picked starts" $'cache-warm.yml package.json\nci.yml\n' '' ci.yml 0 '' ci.yml
starts "a name inside a picked name is not picked" $'ci.yml\nmy-ci.yml\n' '' my-ci.yml 0 '' my-ci.yml
starts "a workflow on two lines starts once" $'ci.yml a/\nci.yml b/\n' '' ci.yml 0 '' ci.yml
starts "with no pick every line starts, paths left out of the name" $'cache-warm.yml package.json\nci.yml\n' '' '' 0 '' cache-warm.yml ci.yml

# --- PM5. what connects the two jobs -------------------------------------------------
is "PM5a: automerge hands on whether it merged, and what to start" \
  "merged: \${{ steps.merge.outputs.merged || 'false' }};post_merge: \${{ steps.list.outputs.post_merge }};start: \${{ steps.list.outputs.start }}" \
  "$(job_map automerge outputs)"
is "PM5b: the pick step has the id list" list "$(step_field automerge "Pick the post-merge workflows" id)"
is "PM5c: the pick step runs only after a real merge" "steps.merge.outputs.merged == 'true'" \
  "$(step_field automerge "Pick the post-merge workflows" if)"
is "PM5d: post-merge gets the picked names" "BASE: \${{ github.event.repository.default_branch }};GH_TOKEN: \${{ github.token }};REPO: \${{ github.repository }};START: \${{ needs.automerge.outputs.start }}" \
  "$(job_map post-merge env)"
if grep -xF "BASE: \${{ github.event.repository.default_branch }}" <<<"$(job_map automerge env | tr ';' '\n')" >/dev/null; then
  ok "PM5e: the required list is read from the default branch"
else
  bad "PM5e: the required list is read from the default branch (env: $(job_map automerge env))"
fi
is "PM5f: post-merge holds actions: write" "actions: write;contents: read" "$(job_map post-merge permissions)"
if grep -xF 'actions: read' <<<"$(job_map automerge permissions | tr ';' '\n')" >/dev/null; then
  ok "PM5g: automerge only reads actions"
else
  bad "PM5g: automerge only reads actions (permissions: $(job_map automerge permissions))"
fi

[ "$fail" = 0 ] && echo "review-workflow-postmerge: all checks passed"
exit "$fail"
