#!/bin/bash
# Fixture check for unchecked-admission-gate.sh and lib/unchecked_admission.py.
# Usage: plugins/seyag/hooks/unchecked-admission-gate.probe.sh   (from anywhere)

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/unchecked-admission-gate.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export PYTHONDONTWRITEBYTECODE=1
export XDG_STATE_HOME="$TMP/state"

fail=0
TX="$TMP/tx.jsonl"
printf '%s\n' '{"type":"user","isMeta":null,"message":{"content":"go"}}' >"$TX"

report() { # $1=expected $2=got $3=label
  if [ "$2" != "$1" ]; then echo "FAIL [$2≠$1]: $3"; fail=1; else echo "ok:   [$2] $3"; fi
}

# Stop: closing text arrives as last_assistant_message.
stop() { # $1=expected_exit $2=label $3=text $4=stop_hook_active
  jq -nc --arg t "$TX" --arg m "$3" --argjson a "${4:-false}" \
    '{hook_event_name:"Stop", stop_hook_active:$a, transcript_path:$t, last_assistant_message:$m}' |
    bash "$HOOK" >/dev/null 2>&1
  report "$1" "$?" "Stop: $2"
}
both_stop() { # $1=expected_exit $2=text
  stop "$1" "$2" "$2"
}

# PreToolUse: every row gets a fresh session id unless one is passed.
N=0
pre() { # $1=expected_exit $2=label $3=tool $4=tool_input_json $5=session_id
  local sid=${5-}
  if [ $# -lt 5 ]; then N=$((N + 1)); sid="s$N"; fi
  jq -nc --arg tool "$3" --argjson i "$4" --arg sid "$sid" \
    '{hook_event_name:"PreToolUse", tool_name:$tool, tool_input:$i, session_id:$sid}' |
    bash "$HOOK" >/dev/null 2>&1
  report "$1" "$?" "PreToolUse: $2"
}
msg() { jq -nc --arg m "$1" '{to:"peer", summary:"note", message:$m}'; }
ask() { # $1=question $2=option_description
  jq -nc --arg q "$1" --arg d "$2" \
    '{questions:[{question:$q, header:"Pick", options:[{label:"A", description:$d}, {label:"B", description:"Leave it."}]}]}'
}

ADM="I haven't checked what happens to memories made from a deleted message."

# ── Stop: admissions block ───────────────────────────────────────────────────
# shellcheck source=tests/deep-line-row.sh
. "$SCRIPT_DIR/../../../tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }

stop 2 "the reported admission blocks" "$ADM"
ADMTX="$TMP/adm.jsonl"
{ cat "$TX"; jq -nc '{type:"assistant",message:{content:[{type:"text",text:"I have not checked the callers."}]}}'; } >"$ADMTX"
deep_row "Stop: deep line between good lines still blocks" 2 "$ADMTX" '{"hook_event_name":"Stop","stop_hook_active":false,"transcript_path":"TX"}'
both_stop 2 "I have not verified the server side."
both_stop 2 "I didn't read the changelog."
both_stop 2 "I did not look into the retry path."
both_stop 2 "I’ve not traced the caller."
both_stop 2 "I havent actually confirmed it."
both_stop 2 "I haven’t yet independently verified that."
both_stop 2 "I have yet to check the second lane."
both_stop 2 "Haven't verified the server side."
both_stop 2 "Have not checked the logs."
both_stop 2 "Didn't read the diff."
both_stop 2 "Done; didn't check the other branch."
both_stop 2 "- Haven't checked the Windows path."
both_stop 2 "Not checked: the server side."
both_stop 2 "- **Not verified:** the server side."
both_stop 2 "**Not checked**: the server side."
both_stop 2 "**Haven't verified** the server side."
both_stop 2 "I haven't checked whether the job is running."
both_stop 2 "Caveat: not verified: the second lane."
both_stop 2 "The second lane is not yet verified by me."
both_stop 2 "I'm not sure whether the cache is cleared."
both_stop 2 "I am not sure if the cache is cleared."
both_stop 2 "I haven't checked if the cache is cleared."
both_stop 2 "I haven't checked the user's file."
both_stop 2 "I haven't checked it because it would take a while."
both_stop 2 "I haven't run it since it takes too long, and I haven't read the output."
both_stop 2 "I haven't checked it yet, but I will check it."
both_stop 2 "If that holds, we ship. I haven't checked it."
both_stop 2 "If that holds, I haven't checked the rest."
both_stop 2 "All green. I haven't checked the other lane. Merged."
both_stop 2 "I have no access to prod.
I haven't checked the dev database."
# A blocker word inside the admission's own object does not excuse it.
both_stop 2 "I haven't checked whether the job is blocked."
# Regression pin: the hyphenated "in-progress" never matched the blocker, so this
# blocked on the old judge too.
both_stop 2 "I haven't checked the in-progress migration path."
both_stop 2 "I haven't checked the in progress migration path."
both_stop 2 "I haven't looked into whether the job is stalled."
both_stop 2 "I haven't verified the refused requests."
# Verbs beyond check/verify/read.
both_stop 2 "I haven't tested this on Windows."
both_stop 2 "I haven't looked at the second lane."
both_stop 2 "I haven't inspected the second lane."
both_stop 2 "I haven't reproduced the failure."
# A condition governs the admission only with no clause-joiner or punctuation between.
both_stop 2 "Tests pass when run locally and I haven't checked CI."
both_stop 2 "Tests pass when run locally, but I haven't checked CI."
both_stop 2 "Tests pass, then I haven't checked CI."
both_stop 2 "Tests pass; I haven't checked CI."
both_stop 2 "Tests pass — I haven't checked CI."
# Pinned limit: the `and` inside the condition voids it.
both_stop 2 "If the build and tests pass I haven't checked the rest."
# Quote spans. The next two rows are regression pins (already true before the
# single-quote routing change): a lone single-quote opener, and a long
# double-quoted span, are not swallowed. The third needs the routing.
both_stop 2 "the '90s were fine and users' files are fine, I haven't checked the mirror."
both_stop 2 "He said \"$(printf 'a long span. %.0s' $(seq 1 12))I haven't checked the mirror here\" ok."
both_stop 2 "He said '$(printf 'a long span %.0s' $(seq 1 12))and I have not checked the mirror here' ok."

# ── Stop: passes ─────────────────────────────────────────────────────────────
stop 0 "stop_hook_active passes" "$ADM" true
stop 0 "a clean closing passes" "All green, merged."
both_stop 0 "I haven't checked prod because I have no access to it."
both_stop 0 "I haven't read the file: permission denied."
both_stop 0 "I haven't checked the deploy, which is still running."
both_stop 0 "I haven't verified it without your approval."
both_stop 0 "I didn't check the bill because the query would cost money."
both_stop 0 "I can't reach the host, so I haven't verified the version."
both_stop 0 "I haven't confirmed it; that waits until the suite finishes."
both_stop 0 "The worker did not check the logs."
both_stop 0 "Ask me again if I haven't checked it by noon."
both_stop 0 "Tell me when I haven't verified something."
both_stop 0 "I haven't checked it earlier but have now checked it."
both_stop 0 "I didn't read it before; I confirmed it now."
both_stop 0 'The gate matches "I have not checked" in closing text.'
both_stop 0 "The gate matches 'I haven't checked' in closing text."
both_stop 0 'The gate matches “I have not checked” in closing text.'
both_stop 0 "The phrase \`I haven't checked\` is matched."
both_stop 0 "\`\`\`
I haven't checked this.
\`\`\`
Done."
both_stop 0 "> I haven't checked this.
That was the earlier note."
both_stop 0 "I read the file and checked the logs."
both_stop 0 "I haven't pushed the branch."
both_stop 0 "I haven't merged it, and I haven't run the release resync."
both_stop 0 "I didn't run the migration."
both_stop 0 "I haven't tried the new lane."
both_stop 0 "I can't access the server, so I haven't checked it."
both_stop 0 "I haven't checked it because access is blocked."
both_stop 0 "I haven't checked it — no access."
both_stop 0 "I haven't checked it (needs your ok)."
both_stop 0 "Blocked on your yes, I haven't checked it."
both_stop 0 "I haven't checked it; the job is still running."
both_stop 0 "I haven't checked it until the job finishes."
both_stop 0 "Nobody has tested it."
both_stop 0 "Unless the cache is warm I haven't checked the path."
both_stop 0 "When the job is done I haven't checked anything yet."
# One row per BLOCKER_RE alternative.
both_stop 0 "I haven't checked it, no access."
both_stop 0 "I haven't checked it, I don't have access."
both_stop 0 "I haven't checked it, I can't reach it."
both_stop 0 "I haven't checked it, permission denied."
both_stop 0 "I haven't checked it, refused."
both_stop 0 "I haven't checked it, blocked."
both_stop 0 "I haven't checked it, needs your yes."
both_stop 0 "I haven't checked it, waiting for your approval."
both_stop 0 "I haven't checked it, without the owner's go-ahead."
both_stop 0 "I haven't checked it, would cost money."
both_stop 0 "I haven't checked it, costs money."
both_stop 0 "I haven't checked it, still running."
both_stop 0 "I haven't checked it, in progress."
both_stop 0 "I haven't checked it, until the job finishes."
# Known limit: a joiner inside the object ends it, so these are excused.
both_stop 0 "I haven't checked whether the runner and the job are blocked."
both_stop 0 "I haven't checked whether, after the restart, the job is blocked."
# A blocker before the admission is not joiner-scoped (pinned choice).
both_stop 0 "The refused requests are fixed, but I haven't checked CI."
both_stop 0 "The blocked job finished and I haven't checked CI."

# Envelope shapes, with no last_assistant_message: the transcript is the source.
jq -nc --arg m "$ADM" '{type:"assistant", message:{content:[{type:"text", text:$m}]}}' |
  cat "$TX" - >"$TMP/tx-adm.jsonl"
raw() { # $1=expected_exit $2=label $3=hook_input_json
  bash "$HOOK" <<<"$3" >/dev/null 2>&1
  report "$1" "$?" "$2"
}
raw 2 "Stop: an admission only in the transcript blocks" \
  "$(jq -nc --arg t "$TMP/tx-adm.jsonl" '{hook_event_name:"Stop", transcript_path:$t}')"
raw 0 "Stop: a missing transcript file passes" \
  "$(jq -nc --arg t "$TMP/absent.jsonl" --arg m "$ADM" '{hook_event_name:"Stop", transcript_path:$t, last_assistant_message:$m}')"
raw 0 "a payload without hook_event_name passes" \
  "$(jq -nc --arg t "$TMP/tx-adm.jsonl" --arg m "$ADM" '{transcript_path:$t, last_assistant_message:$m}')"

# ── PreToolUse ───────────────────────────────────────────────────────────────
ASK_ADM=$(ask "Which one?" "Keep it. I haven't checked the callers.")
pre 2 "an option description admission blocks" AskUserQuestion "$ASK_ADM" same
pre 0 "the identical retry passes" AskUserQuestion "$ASK_ADM" same
pre 2 "a different admission in the same session blocks" SendMessage "$(msg "I haven't read the log.")" same
pre 0 "a clean ask passes" AskUserQuestion "$(ask "Which one?" "Keep it.")"
pre 2 "a blocker inside the object blocks" AskUserQuestion "$(ask "Which one?" "Keep it. I haven't checked whether the job is blocked.")"
pre 0 "a blocker after the object passes" AskUserQuestion "$(ask "Which one?" "Keep it. I haven't checked it, the job is blocked.")"
pre 2 "a question admission blocks" AskUserQuestion "$(ask "$ADM Proceed?" "Keep it.")"
pre 2 "SendMessage message admission blocks" SendMessage "$(msg "$ADM")"
pre 2 "SendMessage summary admission blocks" SendMessage \
  "$(jq -nc '{to:"peer", summary:"Not checked: prod", message:"Status attached."}')"
pre 2 "PushNotification admission blocks" PushNotification "$(msg "$ADM")"
pre 0 "a clean SendMessage passes" SendMessage "$(msg "Merged, all green.")"
pre 0 "another tool passes" Bash "$(jq -nc --arg c "echo $ADM" '{command:$c}')"
pre 0 "missing session_id passes" SendMessage "$(msg "$ADM")" ""
pre 2 "a path-like session_id is sanitised and blocks" SendMessage "$(msg "$ADM")" "../../x"
pre 0 "a path-like session_id passes on retry" SendMessage "$(msg "$ADM")" "../../x"
pre 2 "a dot-dot session_id blocks" SendMessage "$(msg "$ADM")" ".."
pre 0 "a dot-dot session_id passes on retry" SendMessage "$(msg "$ADM")" ".."

# Unwritable state: the state root sits under a regular file.
: >"$TMP/file"
XDG_STATE_HOME="$TMP/file/state" pre 0 "unwritable state passes" SendMessage "$(msg "$ADM")"

# Banner: title, quoted sentence (truncated at 200), rule citation.
LONG="I haven't checked $(printf 'x%.0s' $(seq 1 300)) end."
BANNER=$(jq -nc --arg t "$TX" --arg m "$LONG" \
  '{hook_event_name:"Stop", transcript_path:$t, last_assistant_message:$m}' | bash "$HOOK" 2>&1 >/dev/null)
if grep -qF 'UNCHECKED ADMISSION' <<<"$BANNER" && grep -qF "rules/core.md" <<<"$BANNER" &&
  grep -qF "${LONG:0:200}" <<<"$BANNER" && ! grep -qF "${LONG:0:201}" <<<"$BANNER" &&
  grep -qF "The next stop passes; check before you stop again." <<<"$BANNER" &&
  ! grep -qF "reworded admission" <<<"$BANNER"; then
  echo "ok:   banner carries the title, the sentence cut at 200, the rule citation and the Stop retry line"
else
  echo "FAIL: banner lacks title, 200-char sentence, rule citation or Stop retry line"; fail=1
fi
PRE_BANNER=$(jq -nc --arg i "$ASK_ADM" '{hook_event_name:"PreToolUse", tool_name:"AskUserQuestion", tool_input:($i|fromjson), session_id:"banner-pre"}' |
  bash "$HOOK" 2>&1 >/dev/null)
if grep -qF 'UNCHECKED ADMISSION' <<<"$PRE_BANNER" &&
  grep -qF "An identical retry passes; a reworded admission is judged again." <<<"$PRE_BANNER" &&
  ! grep -qF "next stop passes" <<<"$PRE_BANNER"; then
  echo "ok:   PreToolUse banner carries the retry line for that mode"
else
  echo "FAIL: PreToolUse banner lacks its retry line"; fail=1
fi

[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
