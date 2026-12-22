#!/bin/bash
# Fixture check for .github/workflows/claude-code-review.yml: the `Decide the z.ai
# fallback` step falls back only on quota-shaped failures, so its signature lists must
# recognise Anthropic's real weekly-cap wording ("You've hit your weekly limit · ..."),
# which none of the original QUOTA_SIGNS entries is a substring of. The probe extracts
# the step's real QUOTA_SIGNS, AUTH_SIGNS and sig_matched() from the workflow file and
# pins:
#  - the observed weekly-cap text matches QUOTA via the `weekly limit` signature;
#  - an existing quota entry still matches (positive control over the extraction);
#  - the auth matcher fires on a text carrying both 401 and 429;
#  - numeric signatures match only at a boundary (HTTP 429 yes, req_429abc no);
#  - an unknown failure text matches neither matcher.
# It also pins the z.ai steps' wiring: the model is named by the alias that z.ai's environment
# resolves, and no z.ai step runs unless every setup step succeeded.
# Usage: tests/review-workflow-zai-gate.probe.sh   (reads the workflow, writes only in a temp dir)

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
# step_run JOB STEP: the step's `run: |` script, de-indented.
step_run() {
  job_block "$1" | awk -v step="      - name: $2" '
    $0 == step { on = 1; next }
    on && /^      - / { exit }
    on && /^        run: \|[[:space:]]*$/ { body = 1; next }
    body && /[^[:space:]]/ && !/^          / { exit }
    body { sub(/^          /, ""); print }'
}

# The gate's definitions: the step script from QUOTA_SIGNS= through sig_matched()'s
# closing brace — the three definitions and nothing after them.
step_run claude-review "Decide the z.ai fallback" \
  | awk '/^QUOTA_SIGNS=/ { on = 1 } on { print } on && /^}$/ { exit }' >"$tmp/gate_defs.sh"

# --- Z1. the three definitions are present in the gate step -------------------
if [ -s "$tmp/gate_defs.sh" ] \
  && grep -q '^QUOTA_SIGNS=' "$tmp/gate_defs.sh" \
  && grep -q "^AUTH_SIGNS='" "$tmp/gate_defs.sh" \
  && grep -q '^sig_matched() {' "$tmp/gate_defs.sh"; then
  ok "Z1: extracted QUOTA_SIGNS, AUTH_SIGNS and sig_matched() from the gate step"
else
  bad "Z1: gate definitions not found in the Decide the z.ai fallback step"
  exit 1
fi

# run_sig MATCHER_NAME TEXT: sources the extracted definitions in a fresh bash and
# calls sig_matched MATCHER_NAME TEXT; prints the matched signature, nonzero on none.
run_sig() {
  bash -c '
    . "$1" || exit 9
    sig_matched "${!2}" "$3"
  ' run_sig "$tmp/gate_defs.sh" "$1" "$2"
}

# --- Z2. the observed weekly-cap text matches QUOTA via `weekly limit` ---------
matched=$(run_sig QUOTA_SIGNS "You've hit your weekly limit · resets Dec 13, 6am (UTC)"); rc=$?
if [ "$rc" = 0 ] && [ "$matched" = "weekly limit" ]; then
  ok "Z2: observed weekly-cap text matches QUOTA via the 'weekly limit' signature"
else
  bad "Z2: observed weekly-cap text (rc=$rc, matched='${matched:-}')"
fi

# --- Z3. positive control: an existing quota entry still matches ---------------
matched=$(run_sig QUOTA_SIGNS "You've hit your usage limit"); rc=$?
if [ "$rc" = 0 ] && [ "$matched" = "usage limit" ]; then
  ok "Z3: 'You've hit your usage limit' matches the existing 'usage limit' entry"
else
  bad "Z3: positive control over 'usage limit' (rc=$rc, matched='${matched:-}')"
fi

# --- Z4. auth-first: the auth matcher fires on mixed 401+429 text --------------
matched=$(run_sig AUTH_SIGNS "Request failed with 401 after a 429 retry"); rc=$?
if [ "$rc" = 0 ] && [ "$matched" = "401" ]; then
  ok "Z4: auth matcher fires with '401' on a text that also carries 429"
else
  bad "Z4: auth matcher on mixed 401+429 text (rc=$rc, matched='${matched:-}')"
fi

# --- Z5a. numeric boundary: a request id containing 429 matches nothing --------
out=$(run_sig QUOTA_SIGNS "req_429abc"); rc=$?
if [ "$rc" != 0 ] && [ -z "$out" ]; then
  ok "Z5a: 'req_429abc' alone matches nothing (nonzero)"
else
  bad "Z5a: 'req_429abc' alone (rc=$rc, matched='${out:-}')"
fi

# --- Z5b. numeric boundary: HTTP 429 matches the '429' signature ---------------
matched=$(run_sig QUOTA_SIGNS "HTTP 429"); rc=$?
if [ "$rc" = 0 ] && [ "$matched" = "429" ]; then
  ok "Z5b: 'HTTP 429' matches the '429' signature"
else
  bad "Z5b: 'HTTP 429' (rc=$rc, matched='${matched:-}')"
fi

# --- Z6. an unknown failure text matches neither matcher -----------------------
out=$(run_sig QUOTA_SIGNS "some other error"); qrc=$?
out2=$(run_sig AUTH_SIGNS "some other error"); arc=$?
if [ "$qrc" != 0 ] && [ -z "$out" ] && [ "$arc" != 0 ] && [ -z "$out2" ]; then
  ok "Z6: 'some other error' matches neither QUOTA nor AUTH"
else
  bad "Z6: 'some other error' (quota rc=$qrc, auth rc=$arc)"
fi

# step_block STEP: every line of the claude-review step after its name.
step_block() {
  job_block claude-review | awk -v step="      - name: $1" '
    $0 == step { on = 1; next }
    on && /^      - / { exit }
    on { print }'
}
# step_field STEP FIELD: the step's one-line FIELD value (`if`, `id`, ...), empty when absent.
step_field() { step_block "$1" | sed -n "s/^        $2:[[:space:]]*//p"; }
step_names() { job_block claude-review | sed -n 's/^      - name: //p'; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (want '$2', got '$3')"; fi; }

# --- Z7. an alias reaches glm-5.4 through the environment; a full id goes out as written --
REVIEW="Run Claude Code Review"
ZAI="Run Claude Code Review (z.ai fallback lane)"
is "Z7a: the z.ai attempt names its model by the alias opus" "--model opus" \
  "$(step_block "$ZAI" | grep -E '^          claude_args: ' | grep -oE -- '--model [^ ]+')"
is "Z7b: that alias resolves to glm-5.4 there" "glm-5.4" \
  "$(step_block "$ZAI" | sed -n 's/^          ANTHROPIC_DEFAULT_OPUS_MODEL:[[:space:]]*//p' | tr -d "\"'")"
is "Z7c: the Anthropic attempt keeps its full model id" "--model claude-opus-5-5" \
  "$(step_block "$REVIEW" | grep -E '^          claude_args: ' | grep -oE -- '--model [^ ]+')"

# --- Z8. the z.ai steps need every setup step ----------------------------------
# They run on !cancelled(), so a failed setup step has to be named in their conditions. The
# id sits on the last setup step; its success means the others succeeded only while none of
# them can run after a failure, or pass in spite of one.
setup=$(step_names | sed "/^$REVIEW\$/,\$d")
with_id=$(step_names | while IFS= read -r name; do [ "$(step_field "$name" id)" != setup-done ] || printf '%s;' "$name"; done)
is "Z8a: setup-done is the id of the last step before the reviews, and of no other" "$(tail -n 1 <<<"$setup");" "$with_id"
loose=
while IFS= read -r name; do
  if step_field "$name" if | grep -E '(success|always|failure|cancelled)\(\)' >/dev/null || [ -n "$(step_field "$name" continue-on-error)" ]; then
    loose="$loose$name;"
  fi
done <<<"$setup"
if [ "$(grep -c . <<<"$setup")" -gt 5 ] && [ -z "$loose" ]; then
  ok "Z8b: no setup step runs after a failure or passes in spite of one"
else
  bad "Z8b: no setup step runs after a failure or passes in spite of one (steps: $(tr '\n' ';' <<<"$setup") loose: $loose)"
fi
for name in "Clear the shared execution file before the z.ai attempt" "Check the PR author family for the z.ai review label" "$ZAI"; do
  is "Z8c: '$name' requires the setup steps" \
    "\${{ !cancelled() && steps.lane.outcome == 'success' && steps.setup-done.outcome == 'success' && (steps.lane.outputs.lane == 'zai' || steps.zai-fallback-gate.outputs.fallback == 'true') }}" \
    "$(step_field "$name" if)"
done

[ "$fail" = 0 ] && echo "review-workflow-zai-gate: all checks passed"
exit "$fail"
