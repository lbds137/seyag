# shellcheck shell=bash
# Sourced by the review-workflow probes (tests/review-workflow-*.probe.sh) to read the jobs and
# steps of .github/workflows/claude-code-review.yml. One reader keeps every probe on the same
# step text; a copy in each probe drifted.
#
# The caller sets WF to the workflow file, then sources this file by an absolute path built
# from its REPO:
#   WF="$REPO/.github/workflows/claude-code-review.yml"
#   . "$REPO/tests/workflow-steps.sh"
# Every reader takes the job name first. Each prints to stdout, reads "$WF" and sets no state;
# step_run alone also names a missing script on stderr and returns 1.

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
# job_map JOB FIELD: the entries of the job's FIELD mapping (`env`, `permissions`, ...), sorted, joined by `;`.
# FIELD is matched as a fixed string; a header may carry trailing spaces or a trailing comment.
job_map() {
  job_block "$1" | awk -v field="    $2:" '
    { line = $0; sub(/[ \t]*(#.*)?$/, "", line) }
    line == field { on = 1; next }
    on && /^      #/ { next }
    on && /^      [A-Za-z0-9_-]+: / { sub(/^ +/, ""); print; next }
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
# step_run JOB STEP: the step's `run: |` script, de-indented. A step with no `run: |` line (a
# one-line `run: cmd`, `run: >`, no run, or no such step) prints nothing on stdout, names the job
# and step on one stderr line, and returns 1.
step_run() {
  # Not a pipe: a reader that stops early would give a good step the status of a broken pipe.
  awk -v job="$1" -v step="$2" '
    /^        run: \|[[:space:]]*$/ { body = 1; found = 1; next }
    body && /[^[:space:]]/ && !/^          / { exit }
    body { sub(/^          /, ""); print }
    END {
      if (!found) { printf "step_run: job %s, step %s: no run: | script\n", job, step > "/dev/stderr"; exit 1 }
    }' < <(step_block "$1" "$2")
}
# step_env JOB STEP: the step's `env:` lines, de-indented.
step_env() {
  step_block "$1" "$2" | awk '
    /^        env:/ { body = 1; next }
    body && /[^[:space:]]/ && !/^          / { exit }
    body { sub(/^          /, ""); print }'
}
# step_names JOB: the names of the job's steps, in order.
step_names() { job_block "$1" | sed -n 's/^      - name: //p'; }
