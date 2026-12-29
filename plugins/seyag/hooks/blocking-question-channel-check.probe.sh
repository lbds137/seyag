#!/bin/bash
# Fixture check for blocking-question-channel-check.sh — run after ANY edit to
# the hook. Asserts the exit-code table over synthetic transcripts: a turn that
# ends on a question fires unless AskUserQuestion or PushNotification was used
# in the same turn; a closing text matching a pending marker (SYG_BQ_PENDING_MARKERS,
# with its built-in default) fires the same way. Statements, the stop_hook_active
# re-stop, and a missing transcript all stay silent. Also pins the banner: a firing
# quotes the tripped closing line on stderr, and on lanes matched by
# SYG_BQ_NO_RC_LANES (a broken regex fails open) the advice routes through
# SendMessage instead.
#
# Colocated with the hook — the transcript-parsing python is the fragile part;
# this probe pins its behavior on hook edits.
#
# Usage: hooks/blocking-question-channel-check.probe.sh   (from repo root)

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/blocking-question-channel-check.sh"
CLAUDE_PROJECT_DIR=$(cd "$SCRIPT_DIR/../.." && pwd)
export CLAUDE_PROJECT_DIR
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

jsonstr() { printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'; }

# Build a transcript: one user turn + an optional tool_use/tool_result pair + a final text block.
mktx() { # $1=out $2=text $3=tool_name(optional)
  : > "$1"
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}' >> "$1"
  if [ -n "${3:-}" ]; then
    printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"%s","input":{}}]}}\n' "$3" >> "$1"
    echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":false,"content":"ok"}]}}' >> "$1"
  fi
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' "$(jsonstr "$2")" >> "$1"
}

fail=0
check() { # $1=expected_exit $2=label $3=transcript $4=stop_active $5+=stderr regexes
  # Each regex must match the captured stderr; a regex prefixed with "!" must NOT.
  echo "{\"stop_hook_active\":${4:-false},\"transcript_path\":\"$3\"}" | "$HOOK" >/dev/null 2>"$TMP/stderr.out"
  local got=$? pat
  if [ "$got" != "$1" ]; then echo "FAIL [$got≠$1]: $2"; fail=1; return; fi
  for pat in "${@:5}"; do
    if [ "${pat#!}" != "$pat" ]; then
      if grep -qE "${pat#!}" "$TMP/stderr.out"; then
        echo "FAIL [stderr matches /${pat#!}/ but must not]: $2"; fail=1; return
      fi
    elif ! grep -qE "$pat" "$TMP/stderr.out"; then
      echo "FAIL [stderr misses /$pat/]: $2"; fail=1; return
    fi
  done
  echo "ok   [$got]: $2"
}

# Hermetic: ambient lane vars must not flip the legacy cases' advice, and the
# ambient quiet-hours knobs must not arm the window cases below.
unset SYG_BQ_NO_RC_LANES ANTHROPIC_BASE_URL SYG_BQ_PENDING_MARKERS \
  SYG_ASK_QUIET_WINDOW SYG_ASK_QUIET_NOW SYG_ASK_QUIET_OWNER_ACTIVE_MIN \
  SYG_CONTEXT_BLOCK_PATHS SYG_CONTEXT_BLOCK_CMDS SYG_PICK_CMD
# A block with a session id writes an ask marker: never into the real state dir.
export SYG_STATE_DIR="$TMP/state-default"

# --- 1. the core fire case ---------------------------------------------------
mktx "$TMP/a.jsonl" "Both approaches work here. Should I use X or Y?"
check 2 "closing question, no formal channel this turn" "$TMP/a.jsonl" "" 'used neither'
# shellcheck source=tests/deep-line-row.sh
. "$SCRIPT_DIR/../../../tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }
deep_row "closing question: deep line between good lines still fires" 2 "$TMP/a.jsonl" '{"stop_hook_active":false,"transcript_path":"TX"}'

# --- 2/3. the formal channels clear it ---------------------------------------
mktx "$TMP/b.jsonl" "Both approaches work here. Should I use X or Y?" "AskUserQuestion"
check 0 "same question + AskUserQuestion in the turn" "$TMP/b.jsonl"

mktx "$TMP/c.jsonl" "Both approaches work here. Should I use X or Y?" "PushNotification"
check 0 "same question + PushNotification in the turn" "$TMP/c.jsonl"

# An unrelated tool does NOT clear it — only the two formal channels do.
mktx "$TMP/c2.jsonl" "Both approaches work here. Should I use X or Y?" "Bash"
check 2 "an ordinary tool_use is not a formal channel" "$TMP/c2.jsonl"

# --- 4. a statement close ----------------------------------------------------
mktx "$TMP/d.jsonl" "Done — the fix is in and every gate is green."
check 0 "closing statement, no question" "$TMP/d.jsonl"

# --- 5. block-once ------------------------------------------------------------
check 0 "stop_hook_active re-stop always allows" "$TMP/a.jsonl" true

# --- 6. fail-open on a missing/empty transcript ------------------------------
check 0 "missing transcript path (fail-open)" "$TMP/does-not-exist.jsonl"
check 0 "empty transcript path (fail-open)" ""

: > "$TMP/empty.jsonl"
check 0 "empty transcript file (no text block)" "$TMP/empty.jsonl"

# --- 7. trailing markdown must not hide the mark -----------------------------
mktx "$TMP/e.jsonl" "That leaves one call to make. **Ship it as-is, right?**"
check 2 "trailing bold after the question mark still fires" "$TMP/e.jsonl"

TICK=$(printf '\140')
mktx "$TMP/e2.jsonl" "One thing left: do we keep ${TICK}--strict${TICK}?${TICK}"
check 2 "trailing backtick after the question mark still fires" "$TMP/e2.jsonl"

mktx "$TMP/e3.jsonl" "So: which one, A or B?   "
check 2 "trailing whitespace after the question mark still fires" "$TMP/e3.jsonl"

# --- 8. a mid-text question mark is not a closing ask ------------------------
mktx "$TMP/f.jsonl" "The obvious question is: why did it retry?

Because the busy path throws before the usage row is written. Fixed and green."
check 0 "question mid-message, statement close — does not fire" "$TMP/f.jsonl"

mktx "$TMP/f2.jsonl" "Should we cache this? I checked, and the answer is no.
Landed the direct read instead."
check 0 "question in an earlier line, statement close — does not fire" "$TMP/f2.jsonl"

# Trailing blank lines must not mask the question — the LAST NON-EMPTY line decides.
mktx "$TMP/f3.jsonl" "Ready to push. Want me to open the PR?

"
check 2 "trailing blank lines do not mask the closing question" "$TMP/f3.jsonl"

# The final TEXT block is what counts, even when a tool_use follows earlier text.
mktx "$TMP/g.jsonl" "Gates are green. Merge now or wait for the release cut?" "Read"
check 2 "question after an unrelated tool_use in the same turn" "$TMP/g.jsonl"

# A formal channel from a PREVIOUS turn does not clear the current one.
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"AskUserQuestion","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":"option 1"}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Applied option 1. Should I also bump the baseline?")"
} > "$TMP/h.jsonl"
check 2 "formal channel in an EARLIER turn does not clear this one" "$TMP/h.jsonl"

# --- 9. the lenient no-boundary fallback (the one deliberate deviation from ---
# --- promise-ledger-check: turn_start is None => scan the WHOLE transcript ---
# A boundary-less transcript (no genuine user message) WITH a formal channel:
# the lenient scan credits it — silent. Strict-fail would fire here.
{
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"AskUserQuestion","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":false,"content":"ok"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Truncated transcript. Which option did you want?")"
} > "$TMP/i.jsonl"
check 0 "no turn boundary + formal channel anywhere — lenient scan credits it" "$TMP/i.jsonl"

# Same boundary-less shape WITHOUT a formal channel: the fallback still fires.
{
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Truncated transcript. Which option did you want?")"
} > "$TMP/i2.jsonl"
check 2 "no turn boundary + no formal channel — still fires" "$TMP/i2.jsonl"

# --- 10. the banner quotes the tripped closing line ---------------------------
check 2 "fire banner quotes the tripped line" "$TMP/a.jsonl" "" \
  'Your closing message ends with:' 'Should I use X or Y\?'

# --- 11. lane routing: no-RC lanes get SendMessage advice ---------------------
export SYG_BQ_NO_RC_LANES='z\.ai' ANTHROPIC_BASE_URL='https://api.z.ai/api/anthropic'
check 2 "no-RC lane routes the ask through SendMessage" "$TMP/a.jsonl" "" \
  'no Remote Control' 'SendMessage' 'never went' '!prose ask'
unset SYG_BQ_NO_RC_LANES ANTHROPIC_BASE_URL

check 2 "lane vars unset keeps the default advice" "$TMP/a.jsonl" "" \
  'AskUserQuestion' 'the ask fits structured options' '!SendMessage'

export SYG_BQ_NO_RC_LANES='[' ANTHROPIC_BASE_URL='https://api.z.ai/api/anthropic'
check 2 "broken lane regex fails open to the default advice" "$TMP/a.jsonl" "" \
  '!no Remote Control' 'broken ERE'
unset SYG_BQ_NO_RC_LANES ANTHROPIC_BASE_URL

export SYG_BQ_NO_RC_LANES='z\.ai' ANTHROPIC_BASE_URL='https://api.z.ai/api/anthropic'
check 0 "statement close with lane vars set — silent stays silent" "$TMP/d.jsonl" "" '!.'
unset SYG_BQ_NO_RC_LANES ANTHROPIC_BASE_URL

# --- 12. pending-marker pass (no closing "?") ---------------------------------
mktx "$TMP/m1.jsonl" "Everything is staged — say the word and I'll start 3c"
check 2 "pending marker: 'say the word'" "$TMP/m1.jsonl" "" \
  'Your closing message leaves an ask pending:' \
  '!Your closing message ends with:' \
  "say the word and I'll start 3c"

mktx "$TMP/m2.jsonl" "The branch is pushed; still waiting on you for that"
check 2 "pending marker: 'waiting on you'" "$TMP/m2.jsonl"

mktx "$TMP/m3.jsonl" "Diff is clean, this needs your yes before it ships"
check 2 "pending marker: 'needs your yes'" "$TMP/m3.jsonl"

mktx "$TMP/m3b.jsonl" "Ready to cut; this needs your go before I tag"
check 2 "pending marker: 'needs your go'" "$TMP/m3b.jsonl"

mktx "$TMP/m4.jsonl" "Left the two defaults in place; needs your call on the preset"
check 2 "pending marker: 'needs your call'" "$TMP/m4.jsonl"

mktx "$TMP/m4b.jsonl" "The migration plan need your input on the retention window"
check 2 "pending marker: 'need your input'" "$TMP/m4b.jsonl"

mktx "$TMP/m5.jsonl" "Two layouts are ready, for you to decide the ordering"
check 2 "pending marker: 'for you to decide'" "$TMP/m5.jsonl"

mktx "$TMP/m6.jsonl" "Build is deployed to staging, for you to test on the phone"
check 2 "pending marker: 'for you to test'" "$TMP/m6.jsonl"

mktx "$TMP/m7.jsonl" "Logs are rotated and archived, for you to check in the morning"
check 2 "pending marker: 'for you to check'" "$TMP/m7.jsonl"

mktx "$TMP/m8.jsonl" "Waiting on you."
check 2 "pending marker: case-insensitive ('Waiting on you.')" "$TMP/m8.jsonl"

mktx "$TMP/m9.jsonl" "The hook docs quote ${TICK}say the word${TICK} as an example phrase."
check 0 "pending marker inside inline code span does not fire" "$TMP/m9.jsonl"

mktx "$TMP/m9b.jsonl" "Earlier I was waiting on you for the token; that is resolved now.

Shipped and verified."
check 0 "pending marker in an earlier paragraph, clean final paragraph — does not fire" "$TMP/m9b.jsonl"

FENCE="${TICK}${TICK}${TICK}"
mktx "$TMP/m9c.jsonl" "Example:
${FENCE}
waiting on you
${FENCE}
All set."
check 0 "pending marker inside fenced code block does not fire" "$TMP/m9c.jsonl"

mktx "$TMP/m11.jsonl" "Next for me is still the fix for fleet's false \"waiting on you\" alerts."
check 0 "quoted mention of a marker (straight quotes) does not fire" "$TMP/m11.jsonl"

CQO=$(printf '“'); CQC=$(printf '”')  # curly double quotes (SC1111: no literals)
mktx "$TMP/m11b.jsonl" "Next for me is still the fix for fleet's false ${CQO}waiting on you${CQC} alerts."
check 0 "quoted mention of a marker (curly quotes) does not fire" "$TMP/m11b.jsonl"

mktx "$TMP/m11c.jsonl" "Deploy is still waiting on you to go."
check 2 "true positive: unquoted marker still fires after the quote strip" "$TMP/m11c.jsonl"

mktx "$TMP/m11d.jsonl" "Nothing is currently waiting on you."
check 0 "negated marker stays silent after the quote strip" "$TMP/m11d.jsonl"

mktx "$TMP/m11e.jsonl" "the fix for fleet's false \"waiting on you alerts."
check 2 "unbalanced quote is not stripped — marker still fires (accepted residual)" "$TMP/m11e.jsonl"

mktx "$TMP/m11f.jsonl" "\"a ${CQO}b\" c${CQC} and the deploy is waiting on you."
check 2 "interleaved quotes: the straight span cannot hide a marker outside it" "$TMP/m11f.jsonl"

mktx "$TMP/m11g.jsonl" "The pipe is 12\" waiting on you 24\" wide."
check 0 "stray quotes pairing as a mention (inch marks) — accepted fail-open residual" "$TMP/m11g.jsonl"

mktx "$TMP/m11h.jsonl" "This one is genuinely \"waiting on you\" now."
check 0 "fully-quoted marker in a genuine ask — accepted-silent per the header contract" "$TMP/m11h.jsonl"

mktx "$TMP/m11i.jsonl" "Used the 12\" pipe.

Deploy is waiting on you; flip the \"go\" flag."
check 2 "stray quote in an earlier paragraph cannot hide a final-paragraph marker (quote pairs are line-local)" "$TMP/m11i.jsonl"

mktx "$TMP/m11j.jsonl" "Used the ${TICK}quick path.

Deploy is fine, still waiting on you${TICK} and more."
check 2 "stray backtick in an earlier paragraph cannot swallow the final-paragraph marker (code-span pairs are line-local)" "$TMP/m11j.jsonl"

mktx "$TMP/m11k.jsonl" "It's not \"done.\" Waiting on you to test."
check 2 "clause punctuation inside a stripped span keeps the negator in its own clause" "$TMP/m11k.jsonl"

mktx "$TMP/m11l.jsonl" "It's not ${TICK}done.${TICK} Waiting on you to test."
check 2 "code-span variant: stripped span boundary keeps the negator in its own clause" "$TMP/m11l.jsonl"

mktx "$TMP/m11m.jsonl" "Deploy is waiting on you.

${TICK}make deploy${TICK}"
check 2 "a stripped-span-only final paragraph does not become the scan scope — scope falls back" "$TMP/m11m.jsonl"

mktx "$TMP/m11n.jsonl" "Deploy is waiting on you.

\"Ship it\""
check 2 "quoted-only final paragraph does not become the scan scope — scope falls back" "$TMP/m11n.jsonl"

ED=$(printf '—')  # em-dash, codepoint-built (SC1111 concerns the curly quotes)
mktx "$TMP/m11o.jsonl" "No ${TICK}x${TICK} is waiting on you."
check 0 "punctuation-free code span between a negator and the marker makes no clause boundary — stays silent" "$TMP/m11o.jsonl"

mktx "$TMP/m11p.jsonl" "No \"x\" is waiting on you."
check 0 "punctuation-free quoted span between a negator and the marker makes no clause boundary — stays silent" "$TMP/m11p.jsonl"

mktx "$TMP/m11q.jsonl" "Not ${CQO}held ${ED} done${CQC} waiting on you."
check 2 "clause punctuation (em-dash) inside a stripped span still makes the boundary" "$TMP/m11q.jsonl"

mktx "$TMP/m11r.jsonl" "If ${TICK}x${TICK} not waiting on you."
check 2 "STOP word before a punctuation-free span keeps 'not' conditional — still fires" "$TMP/m11r.jsonl"

mktx "$TMP/m10a.jsonl" "There's nothing waiting on you either."
check 0 "negated pending marker: 'nothing waiting on you' does not fire" "$TMP/m10a.jsonl"

mktx "$TMP/m10b.jsonl" "Otherwise I'm idle, with nothing waiting on you."
check 0 "negated pending marker: 'with nothing waiting on you' does not fire" "$TMP/m10b.jsonl"

mktx "$TMP/m10c.jsonl" "I'm idle again, and nothing is waiting on you."
check 0 "negated pending marker: 'nothing is waiting on you' does not fire" "$TMP/m10c.jsonl"

mktx "$TMP/m10d.jsonl" "Nobody is waiting on you right now."
check 0 "negated pending marker: 'Nobody is waiting on you' does not fire" "$TMP/m10d.jsonl"

mktx "$TMP/m10e.jsonl" "It isn't waiting on you anymore."
check 0 "negated pending marker: \"isn't waiting on you\" does not fire" "$TMP/m10e.jsonl"

mktx "$TMP/m10f.jsonl" "It isn’t waiting on you anymore."
check 0 "negated pending marker: curly apostrophe (isn’t) does not fire" "$TMP/m10f.jsonl"

mktx "$TMP/m10f.jsonl" "No rush, but this is waiting on you"
check 2 "negator before comma boundary does not suppress pending marker" "$TMP/m10f.jsonl"

mktx "$TMP/m10g.jsonl" "I can't ship it until it is waiting on you for the final check"
check 2 "negator more than three words back does not suppress pending marker" "$TMP/m10g.jsonl"

mktx "$TMP/m10h.jsonl" "Nothing else to do; say the word and I'll start"
check 2 "negator before semicolon boundary does not suppress pending marker" "$TMP/m10h.jsonl"

mktx "$TMP/m10i.jsonl" "No changes pushed - waiting on you"
check 2 "negator before spaced-hyphen boundary does not suppress pending marker" "$TMP/m10i.jsonl"

mktx "$TMP/m10j.jsonl" "If not say the word"
check 2 "conditional 'If not' before pending marker still fires" "$TMP/m10j.jsonl"

mktx "$TMP/m10k.jsonl" "Not sure if it's waiting on you"
check 2 "non-governing negator ('Not sure if it's') does not suppress pending marker" "$TMP/m10k.jsonl"

mktx "$TMP/m10l.jsonl" "There is nothing left but waiting on you"
check 2 "negator separated by 'left but' does not suppress pending marker" "$TMP/m10l.jsonl"

mktx "$TMP/m10m.jsonl" "Don't forget for you to test"
check 2 "negator before non-filler verb ('Don't forget') does not suppress pending marker" "$TMP/m10m.jsonl"

mktx "$TMP/m10n.jsonl" "All merged, no questions are waiting on you."
check 0 "TASK-451: 'no questions are waiting on you' does not fire" "$TMP/m10n.jsonl"

mktx "$TMP/m10o.jsonl" "All merged, no open questions are waiting on you."
check 0 "TASK-451: 'no open questions are waiting on you' (two-word subject) does not fire" "$TMP/m10o.jsonl"

mktx "$TMP/m10p.jsonl" "No rush, but questions are waiting on you."
check 2 "TASK-451: 'no' before a comma boundary still does not reach 'questions are waiting on you'" "$TMP/m10p.jsonl"

mktx "$TMP/m10q.jsonl" "No big deal but a few questions are waiting on you."
check 2 "TASK-451: 'no' more than two words before the subject, with 'but' between, still fires" "$TMP/m10q.jsonl"

export SYG_BQ_PENDING_MARKERS='green light'
mktx "$TMP/m10.jsonl" "Once the build finishes, consider it a green light from me"
check 2 "custom SYG_BQ_PENDING_MARKERS trips on its own pattern" "$TMP/m10.jsonl" "" \
  'consider it a green light from me'
check 0 "custom SYG_BQ_PENDING_MARKERS replaces the default ('say the word' passes)" "$TMP/m1.jsonl"
unset SYG_BQ_PENDING_MARKERS

export SYG_BQ_PENDING_MARKERS=""
check 0 "empty SYG_BQ_PENDING_MARKERS disables the marker pass" "$TMP/m1.jsonl"
check 2 "empty SYG_BQ_PENDING_MARKERS keeps the closing-'?' check active" "$TMP/a.jsonl"
unset SYG_BQ_PENDING_MARKERS

export SYG_BQ_PENDING_MARKERS='['
check 0 "broken SYG_BQ_PENDING_MARKERS regex fails open" "$TMP/m1.jsonl"
unset SYG_BQ_PENDING_MARKERS

# --- 13. Stop envelope last_assistant_message (transcript lag) ----------------
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"AskUserQuestion","input":{}}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
  echo '{"type":"user","isMeta":null,"message":{"content":"option 1"}}'
} > "$TMP/lag-clear.jsonl"
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/lag-clear.jsonl\",\"last_assistant_message\":\"Applied option 1 — all checks are green.\"}" \
  | "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" != 0 ] || grep -q Traceback "$TMP/stderr.out"; then echo "FAIL [$got≠0]: last_assistant_message statement passes when transcript lacks closing text"; fail=1
else echo "ok   [0]: last_assistant_message statement passes when transcript lacks closing text"; fi

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
} > "$TMP/lag-ask.jsonl"
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/lag-ask.jsonl\",\"last_assistant_message\":\"Both approaches work here. Should I use X or Y?\"}" \
  | "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" != 2 ] || grep -q Traceback "$TMP/stderr.out"; then echo "FAIL [$got≠2]: last_assistant_message closing question blocks when transcript lacks closing text"; fail=1
else echo "ok   [2]: last_assistant_message closing question blocks when transcript lacks closing text"; fi

# Empty LAM (older payloads) falls back to the transcript's last text block;
# a statement closing stays a pass.
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"AskUserQuestion","input":{}}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Applied option 1 — all checks are green."}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":"next"}}'
} > "$TMP/emask.jsonl"
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/emask.jsonl\",\"last_assistant_message\":\"\"}" \
  | "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" != 0 ] || grep -q Traceback "$TMP/stderr.out"; then echo "FAIL [$got≠0]: empty last_assistant_message falls back to the transcript closing"; fail=1
else echo "ok   [0]: empty last_assistant_message falls back to the transcript closing"; fi

# A truncated LAM ends in the "… [+N chars]" suffix, not "?": the cut
# question is missed — the accepted fail-open residual (header note).
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/lag-ask.jsonl\",\"last_assistant_message\":\"Both approaches work here. Should I use X or Y… [+9 chars]\"}" \
  | "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" != 0 ] || grep -q Traceback "$TMP/stderr.out"; then echo "FAIL [$got≠0]: truncated last_assistant_message misses the cut question (accepted fail-open)"; fail=1
else echo "ok   [0]: truncated last_assistant_message misses the cut question (accepted fail-open)"; fi

# TASK-262: LAM-absent fallback reads only this turn's text after its last tool call.
. "$SCRIPT_DIR/../../../tests/stop-turn-fixture.sh" || { echo "FAIL: cannot source tests/stop-turn-fixture.sh"; exit 1; }
BQQ="Both approaches work here. Should I use X or Y?"
mkseq "$TMP/t262a.jsonl" "u:start" "a:$BQQ" "u:go" "tool" "est"
check 0 "LAM-absent: prior turn's closing question is not judged when this turn ends signed-empty" "$TMP/t262a.jsonl"
mkseq "$TMP/t262b.jsonl" "u:go" "a:$BQQ" "tool" "est"
check 0 "LAM-absent: a question in mid-turn narration before the last tool call is not the closing" "$TMP/t262b.jsonl"
mkseq "$TMP/t262c.jsonl" "u:go" "tool" "a:$BQQ" "est"
check 2 "LAM-absent: visible closing question after the last tool call still blocks" "$TMP/t262c.jsonl"

# --- 14. quiet hours (TASK-583): SYG_ASK_QUIET_WINDOW changes the verdicts -----
mktx "$TMP/q-wd-unset.jsonl" "The baseline question is written down until 06:00; shall I start the queue meanwhile?"
check 2 "unset window: a written-down closing is not accepted" "$TMP/q-wd-unset.jsonl"

export SYG_ASK_QUIET_WINDOW="22:00-06:00" SYG_ASK_QUIET_NOW="23:30"

mktx "$TMP/q-wd-ok.jsonl" "The baseline question is written down until 06:00; shall I start the queue meanwhile?"
check 0 "in-window written-down closing with correct end time passes" "$TMP/q-wd-ok.jsonl"

mktx "$TMP/q-wt-ok.jsonl" "The baseline question is written to the backlog until 06:00; shall I start the queue meanwhile?"
check 0 "in-window 'written to' closing with correct end time passes" "$TMP/q-wt-ok.jsonl"

mktx "$TMP/q-wd-wrong.jsonl" "The baseline question is written down until 08:00; shall I start the queue meanwhile?"
check 2 "wrong end time rejected" "$TMP/q-wd-wrong.jsonl" "" \
  'Your closing message ends with:' 'QUIET HOURS \(window 22:00-06:00\)' 'until 06:00' \
  '!Momentum rule'

mktx "$TMP/q-push.jsonl" "Both approaches work here. Should I use X or Y?" "PushNotification"
check 2 "PushNotification no longer clears the formal-channel pass in-window" "$TMP/q-push.jsonl" "" \
  'QUIET HOURS \(window 22:00-06:00\)' 'the ask tool will deny non-urgent questions until 06:00 unless the owner is active'

mktx "$TMP/q-ask.jsonl" "Both approaches work here. Should I use X or Y?" "AskUserQuestion"
check 0 "in-window AskUserQuestion still clears the formal-channel pass" "$TMP/q-ask.jsonl"

mktx "$TMP/q-plain.jsonl" "Both approaches work here. Should I use X or Y?"
check 2 "in-window closing question fires with the quiet-hours block" "$TMP/q-plain.jsonl" "" \
  'QUIET HOURS \(window 22:00-06:00\)' 'Do not PushNotification' "it reaches the owner's phone"

# On a no-RC lane the same quiet-hours block appends to the SendMessage advice.
export SYG_BQ_NO_RC_LANES='z\.ai' ANTHROPIC_BASE_URL='https://api.z.ai/api/anthropic'
check 2 "no-RC lane in-window: SendMessage advice with the quiet-hours block" "$TMP/q-plain.jsonl" "" \
  'SendMessage' 'QUIET HOURS \(window 22:00-06:00\)'
unset SYG_BQ_NO_RC_LANES ANTHROPIC_BASE_URL

# Out of the window: today's verdicts unchanged.
SYG_ASK_QUIET_NOW="09:00" check 2 "out-of-window behavior unchanged: written-down closing question still fires" "$TMP/q-wd-unset.jsonl" "" \
  '!QUIET HOURS'
mktx "$TMP/q-push2.jsonl" "Both approaches work here. Should I use X or Y?" "PushNotification"
SYG_ASK_QUIET_NOW="09:00" check 0 "out-of-window: PushNotification still clears the formal-channel pass" "$TMP/q-push2.jsonl"

# A malformed or zero-length window behaves as unset (no quiet block).
SYG_ASK_QUIET_WINDOW="bogus" check 2 "malformed window behaves as unset (no quiet block)" "$TMP/q-plain.jsonl" "" \
  '!QUIET HOURS'
SYG_ASK_QUIET_WINDOW="08:00-08:00" check 2 "zero-length window behaves as unset (no quiet block)" "$TMP/q-plain.jsonl" "" \
  '!QUIET HOURS'

# Refused ask in-window (finding 3): an AskUserQuestion denied by ask-quiet-hours
# leaves a tool_use + errored/deny-marked tool_result; in-window it must not
# credit the formal channel.
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"A1","name":"AskUserQuestion","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"A1","is_error":true,"content":"QUIET HOURS (ask-quiet-hours, window 22:00-06:00): this question waits until 06:00 local."}]}}'
} > "$TMP/q-refused.jsonl"
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/q-refused.jsonl\",\"last_assistant_message\":\"Both approaches work here. Should I use X or Y?\"}" \
  | "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" = 2 ] && grep -qE 'QUIET HOURS \(window 22:00-06:00\)' "$TMP/stderr.out"; then
  echo "ok   [2]: refused ask in-window does not credit formal channel (fires QBLOCK)"
else
  echo "FAIL [$got≠2]: refused ask in-window does not credit formal channel (stderr: $(tr '\n' ' ' <"$TMP/stderr.out"))"
  fail=1
fi

unset SYG_ASK_QUIET_WINDOW SYG_ASK_QUIET_NOW

# Refused ask out-of-window (TASK-589): errored or deny-marked asks never
# credit in either window (generalizes #968's in-window rule); window unset
# fires the standard banner without QBLOCK.
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/q-refused.jsonl\",\"last_assistant_message\":\"Both approaches work here. Should I use X or Y?\"}" \
  | "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" = 2 ] && ! grep -qE 'QUIET HOURS \(window |Traceback' "$TMP/stderr.out"; then
  echo "ok   [2]: refused ask out-of-window (window unset) does not credit formal channel"
else
  echo "FAIL [$got≠2]: refused ask out-of-window (window unset) does not credit formal channel"
  fail=1
fi

# Parser parity with hooks/lib/quiet_window.py (finding 7): pins equivalence
# between the inline quiet_window_state() twin and the shared library module.
# Uses a '?' closing so emit_ask runs and emits QUIET HOURS (window ...) on
# stderr iff the inline parser reports inside.
mktx "$TMP/q-parity.jsonl" "Done for tonight?"
LIB_DIR="$SCRIPT_DIR/lib"
parity_cases=(
  "00:00-08:00|07:59|inside"
  "00:00-08:00|08:00|outside"
  "22:00-02:00|23:30|inside"
  "22:00-02:00|01:00|inside"
  "22:00-02:00|21:59|outside"
  "09:00-17:00|12:00|inside"
  "09:00-17:00|08:59|outside"
  "24:00-02:00|01:00|malformed"
  "abc|01:00|malformed"
  "05:00-05:00|05:00|zero-length"
  "12:00-13:00|ab:cd|malformed-now"
)
for row in "${parity_cases[@]}"; do
  IFS='|' read -r p_win p_now p_tag <<< "$row"
  p_want=$(SYG_ASK_QUIET_WINDOW="$p_win" SYG_ASK_QUIET_NOW="$p_now" \
    python3 -I -B -c 'import os, sys; sys.path.insert(0, sys.argv[1]); import quiet_window as q; w = q.parse_window(os.environ.get("SYG_ASK_QUIET_WINDOW", "")); print("inside" if w and q.in_window(w[0], w[1], q.now_minutes()) else "outside")' "$LIB_DIR")
  echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/q-parity.jsonl\"}" \
    | SYG_ASK_QUIET_WINDOW="$p_win" SYG_ASK_QUIET_NOW="$p_now" "$HOOK" >/dev/null 2>"$TMP/stderr.out"
  p_got=$?
  p_obs="outside"
  grep -qE 'QUIET HOURS \(window ' "$TMP/stderr.out" && p_obs="inside"
  if [ "$p_got" != 2 ] || [ "$p_obs" != "$p_want" ]; then
    echo "FAIL [rc=$p_got obs=$p_obs want=$p_want]: parser parity ($p_tag: win=$p_win now=$p_now)"
    fail=1
  else
    echo "ok   [$p_got]: parser parity ($p_tag: win=$p_win now=$p_now -> $p_obs)"
  fi
done

# --- 15. answered-ask stale-credit, push timing/same-question, start-it (TASK-589) ---
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"A1","name":"AskUserQuestion","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"A1","is_error":false,"content":"option 1"}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"R1","name":"Read","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"R1","is_error":false,"content":"ok"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/t589-ask-work.jsonl"
check 2 "answered ask then work then closing question fires" "$TMP/t589-ask-work.jsonl"

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"A1","name":"AskUserQuestion","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"A1","is_error":false,"content":"option 1"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Applied option 1 — all checks are green.")"
} > "$TMP/t589-ask-plain.jsonl"
check 0 "answered ask with no work after and plain statement stays silent" "$TMP/t589-ask-plain.jsonl"

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"P1","name":"PushNotification","input":{"message":"should i use x or y?"}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"P1","is_error":false,"content":"sent"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/t589-push-same.jsonl"
check 0 "push with the same question right before the close stays silent" "$TMP/t589-push-same.jsonl"

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"P1","name":"PushNotification","input":{"message":"should i use x or y?"}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"P1","is_error":false,"content":"sent"}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"R1","name":"Read","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"R1","is_error":false,"content":"ok"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/t589-push-same-work.jsonl"
check 0 "push with the same question before a follow-up tool stays silent" "$TMP/t589-push-same-work.jsonl"

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"P1","name":"PushNotification","input":{"message":"Build finished."}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"P1","is_error":false,"content":"sent"}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"R1","name":"Read","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"R1","is_error":false,"content":"ok"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/t589-push-diff-work.jsonl"
check 2 "push with a different question before a follow-up tool fires" "$TMP/t589-push-diff-work.jsonl"

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"A1","name":"AskUserQuestion","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"A1","is_error":true,"content":"owner dismissed"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/t589-err-ask.jsonl"
check 2 "errored ask out of window then closing question fires" "$TMP/t589-err-ask.jsonl"

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"P1","name":"PushNotification","input":{"message":"Finished step 1."}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"P1","is_error":false,"content":"sent"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/t589-push-diff-last.jsonl"
check 0 "push as last tool with a different question stays silent" "$TMP/t589-push-diff-last.jsonl"

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"P1","name":"PushNotification","input":{"message":"Should I use X or Y?"}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"P1","is_error":false,"content":"sent"}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"A1","name":"AskUserQuestion","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"A1","is_error":false,"content":"option 1"}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"R1","name":"Read","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"R1","is_error":false,"content":"ok"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/t589-push-before-ask.jsonl"
check 2 "push answered before an answered ask then work then question fires" "$TMP/t589-push-before-ask.jsonl"

mktx "$TMP/t589-start-it.jsonl" "Next unit: TASK-593. Want me to start it now?"
check 2 "start-it closing gets the start-it advice" "$TMP/t589-start-it.jsonl" "" \
  'Momentum rule' '!Re-surface the pending ask'

check 2 "product question after answered ask keeps the formal-channel advice" "$TMP/t589-ask-work.jsonl" "" \
  'Re-surface the pending ask' '!Momentum rule'

export SYG_BQ_NO_RC_LANES='no-rc\.example' ANTHROPIC_BASE_URL='https://no-rc.example/v1'
check 2 "NO_RC lane answered-ask-then-work fires with SendMessage advice" "$TMP/t589-ask-work.jsonl" "" \
  'SendMessage'
check 2 "NO_RC lane errored-ask fires with SendMessage advice" "$TMP/t589-err-ask.jsonl" "" \
  'SendMessage'
# TASK-587: on a no-RC lane the RC tools never credit; SendMessage is the
# formal channel there, with the same credit shape as push.
mktx "$TMP/norc-ask-last.jsonl" "Both approaches work here. Should I use X or Y?" "AskUserQuestion"
check 2 "NO_RC lane answered ask as last tool does not credit" "$TMP/norc-ask-last.jsonl"
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"S1","name":"SendMessage","input":{"message":"Both approaches work here. Should I use X or Y?"}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"S1","is_error":false,"content":"relayed"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/norc-send-same.jsonl"
check 0 "NO_RC lane SendMessage with the question credits" "$TMP/norc-send-same.jsonl"
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"S1","name":"SendMessage","input":{"message":"Build finished."}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"S1","is_error":false,"content":"relayed"}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"R1","name":"Read","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"R1","is_error":false,"content":"ok"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/norc-send-diff-work.jsonl"
check 2 "NO_RC lane SendMessage with a different question before work fires" "$TMP/norc-send-diff-work.jsonl"
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"S1","name":"SendMessage","input":{"message":"Should I use X or Y?"}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"S1","is_error":true,"content":"send failed"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/norc-send-err.jsonl"
check 2 "NO_RC lane errored SendMessage fires" "$TMP/norc-send-err.jsonl"
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"S1","name":"SendMessage","input":{"message":"Should I use X or Y?"}}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/norc-send-missing.jsonl"
check 0 "NO_RC lane missing result on the turn's last SendMessage still credits" "$TMP/norc-send-missing.jsonl"
{
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"S1","name":"SendMessage","input":{"message":"Should I use X or Y?"}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"S1","is_error":false,"content":"relayed"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/norc-send-nobound.jsonl"
check 0 "NO_RC lane boundary-less transcript with SendMessage credits" "$TMP/norc-send-nobound.jsonl"
{
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"A1","name":"AskUserQuestion","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"A1","is_error":false,"content":"option 1"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/norc-ask-nobound.jsonl"
check 2 "NO_RC lane boundary-less transcript with only the ask tool fires" "$TMP/norc-ask-nobound.jsonl"
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"P1","name":"PushNotification","input":{"message":"Should I use X or Y?"}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"P1","is_error":false,"content":"sent"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/norc-push-same.jsonl"
check 2 "NO_RC lane PushNotification with the question does not credit" "$TMP/norc-push-same.jsonl" "" \
  'SendMessage' 'no Remote Control'
SYG_ASK_QUIET_WINDOW="22:00-06:00" SYG_ASK_QUIET_NOW="23:30" check 0 "NO_RC lane in-window: SendMessage still credits (no-RC routing wins over quiet hours for crediting)" "$TMP/norc-send-same.jsonl"
SYG_ASK_QUIET_WINDOW="22:00-06:00" SYG_ASK_QUIET_NOW="23:30" check 2 "NO_RC lane in-window start-it: write-down plus SendMessage, no push advice" "$TMP/t589-start-it.jsonl" "" \
  'Momentum rule' 'write the question down until 06:00' '!PushNotification would reach' '!QUIET HOURS \(window'
check 2 "NO_RC lane start-it closing keeps start-it precedence with SendMessage advice" "$TMP/t589-start-it.jsonl" "" \
  'Momentum rule' 'SendMessage'
unset SYG_BQ_NO_RC_LANES ANTHROPIC_BASE_URL

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"S1","name":"SendMessage","input":{"message":"Should I use X or Y?"}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"S1","is_error":false,"content":"relayed"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/nolane-send-same.jsonl"
check 2 "normal lane SendMessage with the question does not credit" "$TMP/nolane-send-same.jsonl" "" \
  'AskUserQuestion' '!SendMessage'

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"A1","name":"AskUserQuestion","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"A1","is_error":false,"content":"option 1"}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"R1","name":"Read","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"R1","is_error":false,"content":"ok"}]}}'
} > "$TMP/t589-lam-ask-work.jsonl"
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/t589-lam-ask-work.jsonl\",\"last_assistant_message\":\"Both approaches work here. Should I use X or Y?\"}" \
  | "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" = 2 ] && ! grep -q Traceback "$TMP/stderr.out"; then
  echo "ok   [2]: LAM closing after answered ask and work fires"
else
  echo "FAIL [$got≠2]: LAM closing after answered ask and work fires"
  fail=1
fi

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"P1","name":"PushNotification","input":{"message":"Should I use X or Y?"}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"P1","is_error":true,"content":"network error"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/t589-err-push.jsonl"
check 2 "errored push then closing question fires" "$TMP/t589-err-push.jsonl"

mktx "$TMP/t589-start-it-gap.jsonl" "Want me to go on and start it now?"
check 2 "start-it advice crosses a gap holding the letter n" "$TMP/t589-start-it-gap.jsonl" "" \
  'Momentum rule'

export SYG_ASK_QUIET_WINDOW='00:00-08:00' SYG_ASK_QUIET_NOW='03:00'
mktx "$TMP/t589-start-it-quiet.jsonl" "Next unit: TASK-593. Want me to start it now?"
check 2 "in-window start-it closing gets start-it advice, no write-down block" \
  "$TMP/t589-start-it-quiet.jsonl" "" \
  'Momentum rule' '!PushNotification beside it' 'write the question down until 08:00' '!QUIET HOURS \(window'
unset SYG_ASK_QUIET_WINDOW SYG_ASK_QUIET_NOW

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"A1","name":"AskUserQuestion","input":{}},{"type":"tool_use","id":"R1","name":"Read","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"A1","is_error":false,"content":"option 1"},{"type":"tool_result","tool_use_id":"R1","is_error":false,"content":"ok"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/t589-ask-parallel.jsonl"
check 0 "parallel tool in the ask's record still credits" "$TMP/t589-ask-parallel.jsonl"

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"A1","name":"AskUserQuestion","input":{}}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/t589-ask-missing-res.jsonl"
check 0 "missing result on the turn's last formal ask still credits" "$TMP/t589-ask-missing-res.jsonl"

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"A1","name":"AskUserQuestion","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"A1","is_error":false,"content":[{"type":"text","text":"QUIET HOURS (ask-quiet-hours, window 22:00-06:00): this question waits until 06:00 local."}]}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Both approaches work here. Should I use X or Y?")"
} > "$TMP/t589-deny-list.jsonl"
check 2 "deny-marked list-content result out of window fires" "$TMP/t589-deny-list.jsonl"

mktx "$TMP/t589-let-me-know.jsonl" "Let me know whether to start the prod migration?"
check 2 "let-me-know closing keeps the formal-channel advice" "$TMP/t589-let-me-know.jsonl" "" \
  'Re-surface the pending ask' '!Momentum rule'

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"P1","name":"PushNotification","input":{"message":"Deploy ready for review"}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"P1","is_error":false,"content":"sent"}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"R1","name":"Read","input":{}}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":[{"type":"tool_result","tool_use_id":"R1","is_error":false,"content":"ok"}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(jsonstr "Ready?")"
} > "$TMP/t589-push-short.jsonl"
check 2 "short closing is not credited by a containing push" "$TMP/t589-push-short.jsonl"

# --- 16. record-keeping after a delivered SendMessage (TASK-606) ---------------
# rk_tx OUT CALL...: a turn of tool calls closed by a reworded question. Each
# CALL is "<tool>|<input JSON>|<result>": ok, err, deny (a deny-marked result
# that is not errored) or none (no result row).
RK_ASK='SendMessage|{"message":"Option A or option B for the cache layer? I recommend A."}|ok'
RK_PUSH="PushNotification|${RK_ASK#*|}"
RK_NOTE='Bash|{"command":"claude-role --need \"cache layer; A or B\" 2>&1"}|ok'
RK_EDIT='Edit|{"file_path":"/srv/demo/handoffs/worker.md"}|ok'
RK_READ='Read|{"file_path":"/srv/demo/src/app.py"}|ok'
rk_tx() {
  local out=$1 call name rest input res n=0
  shift
  {
    echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
    for call in "$@"; do
      n=$((n + 1))
      name=${call%%|*} rest=${call#*|}
      input=${rest%|*} res=${rest##*|}
      jq -nc --arg id "k$n" --arg n "$name" --argjson in "$input" \
        '{type: "assistant", message: {content: [{type: "tool_use", id: $id, name: $n, input: $in}]}}'
      [ "$res" = none ] || jq -nc --arg id "k$n" --arg r "$res" \
        '{type: "user", isMeta: null, message: {content: [{type: "tool_result", tool_use_id: $id, is_error: ($r == "err"),
          content: (if $r == "deny" then "QUIET HOURS (ask-quiet-hours): waits" else "ok" end)}]}}'
    done
    echo '{"type":"assistant","message":{"content":[{"type":"text","text":"The rest is done. Which of the two caching designs do you want?"}]}}'
  } > "$out"
}
rk() { # $1=expected_exit $2=label $3+=calls
  local want=$1 label=$2
  shift 2
  rk_tx "$TMP/rk.jsonl" "$@"
  check "$want" "$label" "$TMP/rk.jsonl"
}
bash_call() { jq -nr --arg c "$1" '"Bash|" + ({command: $c} | tojson) + "|ok"'; }

export SYG_BQ_NO_RC_LANES='no-rc\.example' ANTHROPIC_BASE_URL='https://no-rc.example/v1'
export SYG_CONTEXT_BLOCK_PATHS=':*/handoffs/*:/srv/notes/*.md' SYG_CONTEXT_BLOCK_CMDS=':handoff-write --note' SYG_PICK_CMD='session-pick'
rk 0 "NO_RC record-keeping: send, claude-role note, handoff Edit, reworded question credits" "$RK_ASK" "$RK_NOTE" "$RK_EDIT"
rk 0 "NO_RC record-keeping: send, Read, claude-role note, reworded question credits" "$RK_ASK" "$RK_READ" "$RK_NOTE"
rk 2 "NO_RC record-keeping: an ordinary Bash command after the note fires" "$RK_ASK" "$RK_NOTE" "$(bash_call 'make build')"
rk 2 "NO_RC record-keeping: an Edit of a source file after the note fires" "$RK_ASK" "$RK_NOTE" 'Edit|{"file_path":"/srv/demo/src/app.py"}|ok'
rk 2 "NO_RC record-keeping: another tool (Agent) after the note fires" "$RK_ASK" "$RK_NOTE" 'Agent|{"prompt":"x"}|ok'
rk 0 "NO_RC record-keeping: send, note, then a refused second SendMessage credits" "$RK_ASK" "$RK_NOTE" "${RK_ASK%|ok}|err"
rk 0 "NO_RC record-keeping: errored and deny-marked work is neutral" "$RK_ASK" "$RK_NOTE" 'Bash|{"command":"make build"}|err' 'Agent|{"prompt":"x"}|deny'
rk 2 "NO_RC record-keeping: an errored note is no record write" "$RK_ASK" "${RK_NOTE%|ok}|err" "$RK_READ"
rk 2 "NO_RC record-keeping: an errored send never credits" "${RK_ASK%|ok}|err" "$RK_NOTE"
rk 2 "NO_RC record-keeping: a note BEFORE the send does not count as one after it" "$RK_NOTE" "$RK_ASK" "$RK_READ"
rk 0 "NO_RC record-keeping: Grep, Glob, ToolSearch, TaskStop are neutral" "$RK_ASK" 'Grep|{"pattern":"x"}|ok' 'Glob|{"pattern":"x"}|ok' 'ToolSearch|{"query":"x"}|ok' 'TaskStop|{"task_id":"b1"}|ok' "$RK_NOTE"
rk 0 "NO_RC record-keeping: TaskCreate, TaskUpdate, TaskList, TaskGet are neutral" "$RK_ASK" "$RK_NOTE" 'TaskCreate|{"subject":"s"}|ok' 'TaskUpdate|{"taskId":"1","status":"completed"}|ok' 'TaskList|{}|ok' 'TaskGet|{"taskId":"1"}|ok'
rk 2 "NO_RC record-keeping: TaskUpdate alone without a record write fires" "$RK_ASK" 'TaskUpdate|{"taskId":"1","status":"completed"}|ok'
# Record-write paths, one tool each.
rk 0 "NO_RC record-keeping: Write to a later PATHS glob credits" "$RK_ASK" 'Write|{"file_path":"/srv/notes/a.md"}|ok'
rk 0 "NO_RC record-keeping: MultiEdit of a handoff path credits" "$RK_ASK" 'MultiEdit|{"file_path":"/srv/demo/handoffs/a.md"}|ok'
rk 0 "NO_RC record-keeping: NotebookEdit notebook_path credits" "$RK_ASK" 'NotebookEdit|{"notebook_path":"/srv/demo/handoffs/a.ipynb"}|ok'
rk 0 "NO_RC record-keeping: a /backlog/ path credits" "$RK_ASK" 'Edit|{"file_path":"/srv/demo/backlog/tasks/t-1.md"}|ok'
rk 2 "NO_RC record-keeping: a /../ path never matches" "$RK_ASK" 'Edit|{"file_path":"/srv/demo/handoffs/../src/app.py"}|ok'
rk 2 "NO_RC record-keeping: a /../ walk out of backlog never matches" "$RK_ASK" 'Edit|{"file_path":"/srv/demo/backlog/../src/app.py"}|ok'
# Record-write commands.
rk 2 "NO_RC record-keeping: a chained claude-role command fires" "$RK_ASK" "$(bash_call 'claude-role --stamp ; make build')"
# shellcheck disable=SC2016 # command text under test, never expanded here
for cmd in 'claude-role --stamp && make' 'claude-role --stamp | sh' 'claude-role --stamp > f' 'claude-role --stamp & make' \
  'claude-role --need $(make)' 'claude-role --need `make`' $'claude-role --stamp\nmake' 'claude-role --need "a" ; make "b"' \
  'claude-role --need \"a ; make' 'claude-role --need "a ; make' 'claude-roles --stamp' 'xclaude-role --stamp' 'session-pick clear; make' 'session-pick now' \
  'echo handoff-write --note'; do
  rk 2 "NO_RC record-keeping: not a record write: $(printf '%q' "$cmd")" "$RK_ASK" "$(bash_call "$cmd")"
done
for cmd in "claude-role --need 'a; b | c'" 'claude-role --need "a (b) & c > d"' 'claude-role --need a\;b' 'claude-role --stamp 2>&1' \
  'handoff-write --note done; ls' 'session-pick clear' 'session-pick compact' 'session-pick keep'; do
  rk 0 "NO_RC record-keeping: a record write: $(printf '%q' "$cmd")" "$RK_ASK" "$(bash_call "$cmd")"
done
SYG_PICK_CMD='' rk 2 "NO_RC record-keeping: no SYG_PICK_CMD, no pick credit" "$RK_ASK" "$(bash_call ' keep')"
rk 2 "NO_RC record-keeping: PushNotification gets no record-keeping credit" "$RK_PUSH" "$RK_NOTE" "$RK_EDIT"
unset SYG_BQ_NO_RC_LANES ANTHROPIC_BASE_URL
rk 2 "RC lane: push, note, handoff Edit, reworded question still fires" "$RK_PUSH" "$RK_NOTE" "$RK_EDIT"
rk 2 "RC lane: a SendMessage with record-keeping after it still fires" "$RK_ASK" "$RK_NOTE" "$RK_EDIT"
unset SYG_CONTEXT_BLOCK_PATHS SYG_CONTEXT_BLOCK_CMDS SYG_PICK_CMD

# --- 17. the banner's already-sent line and the ask marker (TASK-606) ----------
check 2 "RC banner: an already-sent ask is one line and a second stop" "$TMP/a.jsonl" "" \
  'If you already sent the ask' 'say so in one line'
SYG_BQ_NO_RC_LANES='no-rc\.example' ANTHROPIC_BASE_URL='https://no-rc.example/v1' \
  check 2 "NO_RC banner: an already-sent ask is one line and a second stop" "$TMP/a.jsonl" "" \
  'If you already sent the ask' 'say so in one line'
SD="$TMP/state"
mark() { # $1=label $2=want_exit $3=transcript $4=session_id ("" omits it) $5=marker file $6=want content ("" = absent)
  local got body
  jq -nc --arg t "$3" --arg s "$4" --argjson a "${MARK_ACTIVE:-false}" '{stop_hook_active: $a, transcript_path: $t} + (if $s == "" then {} else {session_id: $s} end)' \
    | SYG_STATE_DIR="${MARK_DIR:-$SD}" "$HOOK" >/dev/null 2>"$TMP/stderr.out"
  got=$?
  body=$(tr '\n' ' ' 2>/dev/null <"$5")
  if [ "$got" = "$2" ] && [ "${body% }" = "$6" ] && { [ "$2" = 0 ] || grep -q 'BLOCKING QUESTION' "$TMP/stderr.out"; }; then
    echo "ok   [$got]: $1"
  else
    echo "FAIL [exit=$got want=$2 marker=[$body] want=[$6]]: $1"; fail=1
  fi
}
mark "a passing stop writes no ask marker" 0 "$TMP/d.jsonl" s0 "$SD/context-block-ask-s0" ""
mark "RC lane block writes the ask marker with both tools" 2 "$TMP/a.jsonl" s1 "$SD/context-block-ask-s1" "AskUserQuestion PushNotification"
SYG_BQ_NO_RC_LANES='no-rc\.example' ANTHROPIC_BASE_URL='https://no-rc.example/v1' \
  mark "NO_RC block writes the ask marker with SendMessage, session id folded" 2 "$TMP/a.jsonl" 'a/../b c' "$SD/context-block-ask-a_.._b_c" "SendMessage"
[ "$(stat -c %a "$SD")" = 700 ] && echo "ok: the state dir is created 0700" || { echo "FAIL: state dir mode $(stat -c %a "$SD")"; fail=1; }
MARK_DIR="$TMP/state-nosid" mark "no session id: still blocks" 2 "$TMP/a.jsonl" "" "$TMP/state-nosid/context-block-ask-" ""
[ ! -e "$TMP/state-nosid" ] && echo "ok: no session id writes nothing" || { echo "FAIL: no session id wrote state"; fail=1; }
: >"$TMP/victim"
ln -s "$TMP/victim" "$SD/context-block-ask-s2"
mark "a symlinked marker is not written through" 2 "$TMP/a.jsonl" s2 "$TMP/victim" ""
ln -s "$SD" "$TMP/state-link"
MARK_DIR="$TMP/state-link" mark "a symlinked state dir gets no marker" 2 "$TMP/a.jsonl" s3 "$SD/context-block-ask-s3" ""
# An unused marker must not outlive the turn: every stop removes it first.
for s in s5 s6 s7 s8 other; do echo SendMessage >"$SD/context-block-ask-$s"; done
mark "a passing stop removes a stale ask marker" 0 "$TMP/d.jsonl" s5 "$SD/context-block-ask-s5" ""
MARK_ACTIVE=true mark "a stop_hook_active stop removes a stale ask marker" 0 "$TMP/a.jsonl" s6 "$SD/context-block-ask-s6" ""
mark "a stop with no transcript removes a stale ask marker" 0 "$TMP/absent.jsonl" s7 "$SD/context-block-ask-s7" ""
MARK_DIR="$TMP/state-link" mark "a stale ask marker behind a symlinked state dir is left alone" 0 "$TMP/d.jsonl" s8 "$SD/context-block-ask-s8" "SendMessage"
mark "another session's ask marker is left alone" 0 "$TMP/d.jsonl" s5 "$SD/context-block-ask-other" "SendMessage"
MARK_DIR="$TMP/victim/state" mark "an uncreatable state dir fails open to the block text" 2 "$TMP/a.jsonl" s4 "$TMP/victim/state/x" ""

[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
