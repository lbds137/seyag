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
# It also runs the lane, z.ai-fallback and outcome steps whole under bash -e and env -i: the
# lane's values, the fallback's decisions, and the outcome's green rule over all 240 input
# cases (39 green). Three sed mutants of those steps must each be caught.
# Usage: tests/review-workflow-zai-gate.probe.sh   (reads the workflow, writes only in a temp dir)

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

is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (want '$2', got '$3')"; fi; }

# --- Z7. an alias reaches glm-5.4 through the environment; a full id goes out as written --
REVIEW="Run Claude Code Review"
ZAI="Run Claude Code Review (z.ai fallback lane)"
is "Z7a: the z.ai attempt names its model by the alias opus" "--model opus" \
  "$(step_block claude-review "$ZAI" | grep -E '^          claude_args: ' | grep -oE -- '--model [^ ]+')"
is "Z7b: that alias resolves to glm-5.4 there" "glm-5.4" \
  "$(step_block claude-review "$ZAI" | sed -n 's/^          ANTHROPIC_DEFAULT_OPUS_MODEL:[[:space:]]*//p' | tr -d "\"'")"
is "Z7c: the Anthropic attempt keeps its full model id" "--model claude-opus-5-5" \
  "$(step_block claude-review "$REVIEW" | grep -E '^          claude_args: ' | grep -oE -- '--model [^ ]+')"

# --- Z8. the z.ai steps need every setup step ----------------------------------
# They run on !cancelled(), so a failed setup step has to be named in their conditions. The
# id sits on the last setup step; its success means the others succeeded only while none of
# them can run after a failure, or pass in spite of one.
setup=$(step_names claude-review | sed "/^$REVIEW\$/,\$d")
with_id=$(step_names claude-review | while IFS= read -r name; do [ "$(step_field claude-review "$name" id)" != setup-done ] || printf '%s;' "$name"; done)
is "Z8a: setup-done is the id of the last step before the reviews, and of no other" "$(tail -n 1 <<<"$setup");" "$with_id"
loose=
while IFS= read -r name; do
  if step_field claude-review "$name" if | grep -E '(success|always|failure|cancelled)\(\)' >/dev/null || [ -n "$(step_field claude-review "$name" continue-on-error)" ]; then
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
    "$(step_field claude-review "$name" if)"
done

# --- Z9-Z12. the lane, fallback and outcome steps, run whole ------------------
# Each check takes the step script file, so a mutant runs through the same function as the
# real row. Rows come out as PASS/FAIL lines, reported with ok/bad.
lane_src="$tmp/lane.sh"
fallback_src="$tmp/fallback.sh"
outcome_src="$tmp/outcome.sh"
step_run claude-review "Resolve the review lane" >"$lane_src"
step_run claude-review "Decide the z.ai fallback" >"$fallback_src"
step_run claude-review "Decide the review outcome" >"$outcome_src"
mkdir -p "$tmp/rt"
if [ -s "$lane_src" ] && [ -s "$fallback_src" ] && [ -s "$outcome_src" ]; then
  ok "Z9a: extracted the lane, fallback and outcome step scripts"
else
  bad "Z9a: a step script is empty (Resolve the review lane, Decide the z.ai fallback, Decide the review outcome)"
  exit 1
fi

# run_step FILE [VAR=VALUE...]: bash -e FILE under env -i, as GitHub runs a step with no
# shell. Sets rc, out (stdout and stderr) and gh (the content of GITHUB_OUTPUT).
run_step() {
  local file=$1
  shift
  : >"$tmp/gh_out"
  out=$(env -i PATH="$PATH" RUNNER_TEMP="$tmp/rt" GITHUB_OUTPUT="$tmp/gh_out" "$@" bash -e "$file" 2>&1); rc=$?
  gh=$(<"$tmp/gh_out")
}
# emit NAME yes|no [DETAIL]: one PASS or FAIL line for report_rows.
emit() {
  if [ "$2" = yes ]; then printf 'PASS\t%s\n' "$1"; else printf 'FAIL\t%s\t%s\n' "$1" "${3:-}"; fi
}
# report_rows TEXT: turns the PASS/FAIL lines of a check into ok/bad.
report_rows() {
  local st name detail
  while IFS=$'\t' read -r st name detail; do
    if [ "$st" = PASS ]; then ok "$name"; else bad "$name${detail:+ ($detail)}"; fi
  done <<<"$1"
}

# lane_case FILE NAME WANT_RC WANT_GH OUT_PREFIX OUT_MENTION [VAR=VALUE...]
lane_case() {
  local file=$1 name=$2 want_rc=$3 want_gh=$4 prefix=$5 mention=$6 why=
  shift 6
  run_step "$file" "$@"
  [ "$rc" = "$want_rc" ] || why="$why rc=$rc;"
  [ "$gh" = "$want_gh" ] || why="$why gh=[$gh];"
  if [ "$want_rc" = 0 ]; then case "$out" in *"::error::"*) why="$why out holds ::error::;" ;; esac; fi
  case "$out" in "$prefix"*) ;; *) why="$why out does not start with [$prefix];" ;; esac
  case "$out" in *"$mention"*) ;; *) why="$why out does not name [$mention];" ;; esac
  case "$out$gh" in *fixture-token*) why="$why the token leaked;" ;; esac
  if [ -z "$why" ]; then emit "$name" yes; else emit "$name" no "$why"; fi
}
# lane_rows FILE: the Z9 rows for the lane step script FILE.
lane_rows() {
  local f=$1
  # GitHub always sets LANE (empty when the variable is missing), so an unset LANE is only a defence.
  lane_case "$f" "Z9b: LANE unset: lane=auto, rc 0, no token needed" 0 "lane=auto" "" ""
  lane_case "$f" "Z9c: LANE empty: lane=auto, rc 0, no token needed" 0 "lane=auto" "" "" LANE=
  lane_case "$f" "Z9d: LANE auto: lane=auto, rc 0, no token needed" 0 "lane=auto" "" "" LANE=auto
  lane_case "$f" "Z9e: LANE anthropic: lane=anthropic, rc 0, no token needed" 0 "lane=anthropic" "" "" LANE=anthropic
  lane_case "$f" "Z9f: LANE zai with a token: lane=zai, rc 0, token not printed" 0 "lane=zai" "" "" LANE=zai ZAI_TOKEN=fixture-token
  lane_case "$f" "Z9g: LANE zai without a token: rc 1, ::error:: naming ZAI_AUTH_TOKEN" 1 "" "::error::" "ZAI_AUTH_TOKEN" LANE=zai
  lane_case "$f" "Z9h: LANE ZAI: rc 1, ::error:: naming vars.CLAUDE_REVIEW_LANE" 1 "" "::error::" "vars.CLAUDE_REVIEW_LANE" LANE=ZAI
  lane_case "$f" "Z9i: LANE z.ai: rc 1, ::error:: naming vars.CLAUDE_REVIEW_LANE" 1 "" "::error::" "vars.CLAUDE_REVIEW_LANE" LANE=z.ai
  lane_case "$f" "Z9j: LANE 'auto ' (trailing space): rc 1, ::error:: naming vars.CLAUDE_REVIEW_LANE" 1 "" "::error::" "vars.CLAUDE_REVIEW_LANE" "LANE=auto "
}

# fallback_case FILE NAME WANT_GH OUT_MENTION [VAR=VALUE...]: rc 0, gh exact, and out names
# the step's own reason for the decision.
fallback_case() {
  local file=$1 name=$2 want_gh=$3 mention=$4 why=
  shift 4
  run_step "$file" "$@"
  [ "$rc" = 0 ] || why="$why rc=$rc;"
  [ "$gh" = "$want_gh" ] || why="$why gh=[$gh];"
  case "$out" in *"$mention"*) ;; *) why="$why out does not name [$mention];" ;; esac
  case "$out$gh" in *fixture-token*) why="$why the token leaked;" ;; esac
  if [ -z "$why" ]; then emit "$name" yes; else emit "$name" no "$why"; fi
}
# fallback_rows FILE: the Z10 rows for the fallback step script FILE.
fallback_rows() {
  local f=$1 default="$tmp/rt/claude-execution-output.json"
  printf '%s' '[{"type":"result","result":"HTTP 429"}]' >"$tmp/exec-quota.json"
  printf '%s' '[{"type":"result","result":"HTTP 429"},{"type":"result","result":"something unrelated happened"}]' >"$tmp/exec-earlier.json"
  printf '%s' '[{"type":"result","result":"Request failed with 401 after a 429 retry"}]' >"$tmp/exec-auth.json"
  printf '%s' '[{"type":"result","result":"something unrelated happened"}]' >"$tmp/exec-other.json"
  printf '%s' 'this is not JSON {' >"$tmp/exec-notjson.json"
  : >"$tmp/exec-empty.json"
  printf '%s' '[{"type":"system"}]' >"$tmp/exec-noresult.json"
  printf '%s' '{}' >"$tmp/exec-object-empty.json"
  printf '%s' '{"result":"HTTP 429"}' >"$tmp/exec-object.json"
  printf '%s' '[{"type":"result","result":"HTTP 429"}]' >"$default"
  fallback_case "$f" "Z10a: quota text in the last result, with a token: fallback=true" "fallback=true" "falling back to the z.ai lane" EXEC_FILE="$tmp/exec-quota.json" ZAI_TOKEN=fixture-token
  fallback_case "$f" "Z10b: the same text at RUNNER_TEMP, EXEC_FILE empty: fallback=true" "fallback=true" "falling back to the z.ai lane" EXEC_FILE= ZAI_TOKEN=fixture-token
  fallback_case "$f" "Z10c: quota text, no token: not falling back" "" "ZAI_AUTH_TOKEN is not set" EXEC_FILE="$tmp/exec-quota.json"
  rm -f -- "$default"
  fallback_case "$f" "Z10d: no file, with a token: not falling back" "" "No readable execution file" EXEC_FILE= ZAI_TOKEN=fixture-token
  fallback_case "$f" "Z10e: empty file: not falling back" "" "No readable execution file" EXEC_FILE="$tmp/exec-empty.json" ZAI_TOKEN=fixture-token
  fallback_case "$f" "Z10f: file that is not JSON: not falling back" "" "not the expected JSON" EXEC_FILE="$tmp/exec-notjson.json" ZAI_TOKEN=fixture-token
  fallback_case "$f" "Z10g: auth text with a quota sign beside it: not falling back" "" "Auth/config-shaped failure" EXEC_FILE="$tmp/exec-auth.json" ZAI_TOKEN=fixture-token
  fallback_case "$f" "Z10h: other text: not falling back" "" "not quota-shaped" EXEC_FILE="$tmp/exec-other.json" ZAI_TOKEN=fixture-token
  fallback_case "$f" "Z10i: quota text only in an earlier result entry: not falling back" "" "not quota-shaped" EXEC_FILE="$tmp/exec-earlier.json" ZAI_TOKEN=fixture-token
  fallback_case "$f" "Z10j: valid JSON with no result entry: not falling back" "" "not quota-shaped" EXEC_FILE="$tmp/exec-noresult.json" ZAI_TOKEN=fixture-token
  fallback_case "$f" "Z10k: an empty JSON object: not falling back" "" "not quota-shaped" EXEC_FILE="$tmp/exec-object-empty.json" ZAI_TOKEN=fixture-token
  fallback_case "$f" "Z10l: a JSON object whose value is a string holding quota text: not falling back" "" "not the expected JSON" EXEC_FILE="$tmp/exec-object.json" ZAI_TOKEN=fixture-token
}

# outcome_rows FILE: the Z11 table over the full product, and the green count.
outcome_rows() {
  local f=$1 lane a z fb want_rc green_ok err n=0 green=0 wrong=
  for lane in anthropic zai auto '' other; do
    for a in success failure skipped ''; do
      for z in success failure skipped ''; do
        for fb in true '' false; do
          n=$((n + 1))
          case "$lane" in
            anthropic) [ "$a" = success ] && green_ok=1 || green_ok=0 ;;
            zai) [ "$z" = success ] && green_ok=1 || green_ok=0 ;;
            auto)
              green_ok=0
              [ "$a" = success ] && green_ok=1
              [ "$a" != success ] && [ "$fb" = true ] && [ "$z" = success ] && green_ok=1
              ;;
            *) green_ok=0 ;;
          esac
          if [ "$green_ok" = 1 ]; then want_rc=0; else want_rc=1; fi
          run_step "$f" LANE="$lane" ANTHROPIC_OUTCOME="$a" ZAI_OUTCOME="$z" FALLBACK="$fb"
          [ "$rc" = 0 ] && green=$((green + 1))
          err=no
          case "$out" in *"::error::The review failed"*) err=yes ;; esac
          if [ "$rc" != "$want_rc" ] || { [ "$want_rc" = 1 ] && [ "$err" = no ]; }; then
            wrong="$wrong [lane='$lane' anthropic='$a' zai='$z' fallback='$fb' want_rc=$want_rc got_rc=$rc];"
          fi
        done
      done
    done
  done
  if [ "$n" = 240 ] && [ -z "$wrong" ]; then
    emit "Z11: the outcome is green exactly when the attempt that counts succeeded (240 cases)" yes
  else
    emit "Z11: the outcome is green exactly when the attempt that counts succeeded (240 cases)" no "ran $n cases; wrong: $wrong"
  fi
  if [ "$green" = 39 ]; then emit "Z11b: 39 cases are green (12 + 12 + 15)" yes; else emit "Z11b: 39 cases are green (12 + 12 + 15)" no "green: $green"; fi
}

# mutant_step NAME SOURCE SED_EXPR CHECK_FN WANT KEEP NOT_IN: a sed copy of SOURCE must differ,
# and CHECK_FN's output must show it caught: a FAIL line containing WANT; a PASS line
# containing KEEP (when set); no FAIL line containing NOT_IN (when set). NAME's row id names
# the mutant file.
mutant_step() {
  local name=$1 src=$2 expr=$3 check=$4 want=$5 keep=$6 not_in=$7
  local id=${name%%:*} m res line hit=no kept=no clean=yes
  [ -n "$keep" ] || kept=yes
  m="$tmp/mutant-$id.sh"
  sed "$expr" "$src" >"$m"
  if cmp -s "$src" "$m"; then bad "$id: the sed expression did not change the script"; return; fi
  res=$("$check" "$m")
  while IFS= read -r line; do
    case "$line" in FAIL*"$want"*) hit=yes ;; esac
    if [ -n "$keep" ]; then case "$line" in PASS*"$keep"*) kept=yes ;; esac; fi
    if [ -n "$not_in" ]; then case "$line" in FAIL*"$not_in"*) clean=no ;; esac; fi
  done <<<"$res"
  if [ "$hit" = yes ] && [ "$kept" = yes ] && [ "$clean" = yes ]; then
    ok "$name: caught"
  else
    bad "$id: not caught as specified (hit=$hit kept=$kept clean=$clean); the check's output follows"
    printf '%s\n' "$res"
  fi
}

report_rows "$(lane_rows "$lane_src")"
report_rows "$(fallback_rows "$fallback_src")"
report_rows "$(outcome_rows "$outcome_src")"
mutant_step "Z12a: the lane step's * arm sets lane=auto in place of exit 1" "$lane_src" \
  '/vars\.CLAUDE_REVIEW_LANE is/,/exit 1/ s/exit 1/lane=auto/' lane_rows "Z9h:" "Z9b:" ""
mutant_step "Z12b: the outcome step's FALLBACK test never true" "$outcome_src" \
  's/\[ "\$FALLBACK" != true \]/false/' outcome_rows \
  "lane='auto' anthropic='failure' zai='success' fallback='false'" "" "lane='anthropic' anthropic='success'"
mutant_step "Z12c: the fallback step's auth check never true" "$fallback_src" \
  's/if auth=/if false \&\& auth=/' fallback_rows "Z10g:" "Z10a:" ""

[ "$fail" = 0 ] && echo "review-workflow-zai-gate: all checks passed"
exit "$fail"
