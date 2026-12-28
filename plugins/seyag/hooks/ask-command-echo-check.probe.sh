#!/bin/bash
# Fixture check for ask-command-echo-check.sh — run after ANY edit to the hook.
# Asserts the exit-code table over synthetic transcripts: an AskUserQuestion in the
# current turn carrying a `!` command or a URL (question text or any option label,
# description or preview) blocks the stop once unless the closing message repeats
# it in a fenced code block (a URL may instead stand alone on its own line). A
# plain command from a fenced block written before the ask and carried by it
# (not only by an option preview) is held to the same repeat. Prose
# "! line", placeholder and example URLs, inline-backtick-only echoes, earlier-turn
# asks, block-once-per-ask (including under stop_hook_active), a "Stop hook
# feedback:" entry not ending the turn, and missing or garbage transcripts are
# pinned too.
#
# Usage: hooks/ask-command-echo-check.probe.sh   (from repo root)

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="${HOOK:-$SCRIPT_DIR/ask-command-echo-check.sh}"
CLAUDE_PROJECT_DIR=$(cd "$SCRIPT_DIR/../.." && pwd)
export CLAUDE_PROJECT_DIR
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Hermetic state: the hook remembers the ask it blocked on under XDG_STATE_HOME.
export XDG_STATE_HOME="$TMP/state"
unset SYG_HARNESS_SHELL_ESCAPE

TICK=$(printf '\140')
FENCE="${TICK}${TICK}${TICK}"

# Build a transcript: genuine user line, an assistant AskUserQuestion tool_use,
# the answer as a tool_result, then the closing text.
# $1=out $2=question $3=closing text $4=options JSON (optional, default [])
# Env: ASKID = the ask's tool_use id (default t1; empty = omit the field),
#      FEEDBACK = text of a user entry inserted before the closing text.
mktx() {
  OUT="$1" Q="$2" CLOSE="${3:-Done.}" OPTS="${4:-[]}" ASKID="${ASKID-t1}" FEEDBACK="${FEEDBACK:-}" python3 -I -B - << 'PY'
import json, os
inp = {"questions": [{"question": os.environ["Q"], "options": json.loads(os.environ["OPTS"])}]}
ask = {"type": "tool_use", "name": "AskUserQuestion", "input": inp}
if os.environ["ASKID"]:
    ask["id"] = os.environ["ASKID"]
rows = [
    {"type": "user", "isMeta": None, "message": {"content": "go"}},
    {"type": "assistant", "message": {"content": [ask]}},
    {"type": "user", "message": {"content": [{"type": "tool_result", "content": "answered"}]}},
]
if os.environ["FEEDBACK"]:
    rows.append({"type": "user", "message": {"content": os.environ["FEEDBACK"]}})
rows.append({"type": "assistant", "message": {"content": [{"type": "text", "text": os.environ["CLOSE"]}]}})
with open(os.environ["OUT"], "w") as f:
    for r in rows:
        f.write(json.dumps(r) + "\n")
PY
}

fail=0
NCASE=0
# SID overrides the per-call session id (default: a fresh one, so state never leaks between cases).
check() { # $1=expected_exit $2=label $3=transcript $4=stop_active $5+=stderr regexes ("!" prefix = must not match)
  NCASE=$((NCASE + 1))
  echo "{\"session_id\":\"${SID:-case-$NCASE}\",\"stop_hook_active\":${4:-false},\"transcript_path\":\"$3\"}" | "$HOOK" >/dev/null 2>"$TMP/stderr.out"
  local got=$? pat
  if [ "$got" != "$1" ]; then echo "FAIL [$got≠$1]: $2"; fail=1; return; fi
  for pat in "${@:5}"; do
    if [ "${pat#!}" != "$pat" ]; then
      if grep -qE -e "${pat#!}" "$TMP/stderr.out"; then
        echo "FAIL [stderr matches /${pat#!}/ but must not]: $2"; fail=1; return
      fi
    elif ! grep -qE -e "$pat" "$TMP/stderr.out"; then
      echo "FAIL [stderr misses /$pat/]: $2"; fail=1; return
    fi
  done
  echo "ok   [$got]: $2"
}

# shellcheck source=tests/deep-line-row.sh
. "$SCRIPT_DIR/../../../tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }

CMD='gh pr merge 1 --rebase'
Q1="Merge it? Run: ! $CMD"

# 1. command only in the question → fires, banner names it
mktx "$TMP/1.jsonl" "$Q1" "Done. Run the line when ready."
check 2 "command only in the question fires" "$TMP/1.jsonl" "" 'ASK-DIALOG COMMAND' "$CMD"
deep_row "command only in the question: deep line between good lines still fires" 2 "$TMP/1.jsonl" '{"stop_hook_active":false,"transcript_path":"TX"}'

# 2. fenced in the closing → silent
mktx "$TMP/2.jsonl" "$Q1" "Run this:
${FENCE}
! $CMD
${FENCE}"
check 0 "command in a fenced block passes" "$TMP/2.jsonl"

# 3. inline backticks only → fires
mktx "$TMP/3.jsonl" "$Q1" "Run ${TICK}! $CMD${TICK} when ready."
check 2 "inline backticks do not satisfy" "$TMP/3.jsonl"

# 4. no command or URL
mktx "$TMP/4.jsonl" "Which option do you want?"
check 0 "ask without a command or URL passes" "$TMP/4.jsonl"

# 5. prose "! line"
mktx "$TMP/5.jsonl" "I'll hand you the one ! line after this. OK?" "Done."
check 0 "prose '! line' is not a command" "$TMP/5.jsonl"

# 6. backticked command followed by prose
mktx "$TMP/6.jsonl" "Run ${TICK}! cd x && git push origin b${TICK} and then tell me." "${FENCE}
! cd x && git push origin b
${FENCE}"
check 0 "backtick-bounded command satisfied by the fenced line" "$TMP/6.jsonl"

# 7. command runs on into prose; prefix rule
mktx "$TMP/7.jsonl" "type this: ! foo --bar then pick Done" "${FENCE}
foo --bar
${FENCE}"
check 0 "fenced line that is a prefix of the key satisfies it" "$TMP/7.jsonl"

# 8. option description / preview only
mktx "$TMP/8a.jsonl" "Pick one" "Done." '[{"label":"A","description":"run ! make deploy-all now"}]'
check 2 "command in an option description fires" "$TMP/8a.jsonl" "" 'make deploy-all'
mktx "$TMP/8b.jsonl" "Pick one" "Done." '[{"label":"A","preview":"! make deploy-all"}]'
check 2 "command in an option preview fires" "$TMP/8b.jsonl" "" 'make deploy-all'

# 9. URL
URL='https://github.com/o/r/security'
mktx "$TMP/9a.jsonl" "Open $URL and tell me." "Link:

$URL"
check 0 "URL alone on its own line passes" "$TMP/9a.jsonl"
mktx "$TMP/9b.jsonl" "Open $URL and tell me." "Open $URL when ready."
check 2 "URL only inside a sentence fires" "$TMP/9b.jsonl" "" "$URL"

# 10. illustrative URLs
mktx "$TMP/10.jsonl" "Examples: https://evil.example/x, https://sbar.fyi/i/<code> and http://127.0.0.1:3000 ok?" "Done."
check 0 "example, placeholder and loopback URLs are skipped" "$TMP/10.jsonl"

# 11. two commands, one echoed
mktx "$TMP/11.jsonl" "Run ${TICK}! echo alpha-one${TICK} then ${TICK}! echo beta-two${TICK}" "${FENCE}
echo alpha-one
${FENCE}"
check 2 "two commands, one fenced: names only the missing one" "$TMP/11.jsonl" "" 'beta-two' '!alpha-one'

# 12. stop_hook_active no longer exempts (deliberate change: the ask often happens in a
# retry another Stop hook triggered); block-once is per ask, via the state file.
SID=sess-ask check 2 "A: stop_hook_active true, first sight of ask t1 → fires (was 0 before per-ask state)" "$TMP/1.jsonl" true
SID=sess-ask check 0 "B: same ask t1 again → already reminded, allows" "$TMP/1.jsonl" true
ASKID=t2 mktx "$TMP/12c.jsonl" "$Q1" "Done. Run the line when ready."
SID=sess-ask check 2 "C: a new last ask t2 in the same session → fires again" "$TMP/12c.jsonl" true
ASKID='' mktx "$TMP/12d.jsonl" "$Q1" "Done. Run the line when ready."
SID=sess-hash check 2 "D: ask without an id blocks (hash identity)" "$TMP/12d.jsonl"
SID=sess-hash check 0 "D: identical rerun of the id-less ask allows" "$TMP/12d.jsonl"
FEEDBACK='Stop hook feedback: [x] some other hook blocked' mktx "$TMP/12e.jsonl" "$Q1" "Done. Run the line when ready."
check 2 "E: a 'Stop hook feedback:' user entry is not a turn boundary" "$TMP/12e.jsonl"
touch "$TMP/not-a-dir"
XDG_STATE_HOME="$TMP/not-a-dir" check 2 "F: state dir unwritable, stop_hook_active false → still blocks" "$TMP/1.jsonl" false
XDG_STATE_HOME="$TMP/not-a-dir" check 0 "F: state dir unwritable, stop_hook_active true → allows" "$TMP/1.jsonl" true

# 13. ask in a previous turn
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"AskUserQuestion","input":{"questions":[{"question":"Run ! %s ?","options":[]}]}}]}}\n' "$CMD"
  echo '{"type":"user","isMeta":null,"message":{"content":"yes"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Merged."}]}}'
} > "$TMP/13.jsonl"
check 0 "ask in an earlier turn is not judged" "$TMP/13.jsonl"

# 14. fail-open
check 0 "missing transcript path" "$TMP/does-not-exist.jsonl"
printf 'not json\n{broken\n\n' > "$TMP/14.jsonl"
check 0 "garbage transcript" "$TMP/14.jsonl"

# 15. last_assistant_message wins over the transcript
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/1.jsonl\",\"last_assistant_message\":\"Run:\\n${FENCE}\\n! $CMD\\n${FENCE}\"}" \
  | "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" != 0 ] || grep -q Traceback "$TMP/stderr.out"; then echo "FAIL [$got≠0]: last_assistant_message fence wins over the transcript's last text"; fail=1
else echo "ok   [0]: last_assistant_message fence wins over the transcript's last text"; fi

# 16. tilde fence
mktx "$TMP/16.jsonl" "$Q1" "Run:
~~~
$CMD
~~~"
check 0 "~~~ fence satisfies" "$TMP/16.jsonl"

# A command closing the question keeps no trailing "?" in its key.
QEND="Will you merge it with: ! gh pr merge 7 --rebase --admin?"
mktx "$TMP/17a.jsonl" "$QEND" "Run this:
\`\`\`
! gh pr merge 7 --rebase --admin
\`\`\`"
check 0 "command ending the question, fenced without the ?, passes" "$TMP/17a.jsonl"
mktx "$TMP/17b.jsonl" "$QEND" "Run the line when ready."
check 2 "command ending the question, not echoed, fires without the ?" "$TMP/17b.jsonl" "" 'gh pr merge 7 --rebase --admin$'

# Code negation with no space after the bang is not a command.
mktx "$TMP/18.jsonl" "Suggested shape: refuse !guild_id unless recipient. OK?" "Done."
check 0 "bang with no following space (code negation) is not a command" "$TMP/18.jsonl"

# A bang followed by a backtick is not detected (pin).
mktx "$TMP/18b.jsonl" "Run ! ${TICK}git push${TICK} now" "Done."
check 0 "bang followed by a backtick is not detected (pin)" "$TMP/18b.jsonl"

# URL echoed inside a fenced block, not alone on its line.
PURL='https://github.com/o/r/pull/1'
mktx "$TMP/19a.jsonl" "Open $PURL and tell me." "Run:
${FENCE}
curl -sI $PURL
${FENCE}"
check 0 "URL inside a fenced line (not alone) passes" "$TMP/19a.jsonl"

# Bare-URL line wrappers: list bullet with angle brackets, and backticks alone on the line.
mktx "$TMP/19b.jsonl" "Open $PURL and tell me." "Link:
- <$PURL>"
check 0 "URL as a '- <url>' line passes" "$TMP/19b.jsonl"
mktx "$TMP/19c.jsonl" "Open $PURL and tell me." "Link:
${TICK}$PURL${TICK}"
check 0 "URL in backticks alone on its line passes" "$TMP/19c.jsonl"

# Host skipping reads past userinfo and port.
mktx "$TMP/20a.jsonl" "Try https://user@example.com:8443/x ok?" "Done."
check 0 "example host with userinfo and port is skipped" "$TMP/20a.jsonl"
mktx "$TMP/20b.jsonl" "Try https://user@github.com:443/o/r ok?" "Done."
check 2 "real host with userinfo and port fires" "$TMP/20b.jsonl" "" 'github\.com:443/o/r'

# Markdown emphasis around a link: the key keeps no `*` or `_` marks.
mktx "$TMP/emph1.jsonl" "Open **$PURL** and tell me." "Link:

$PURL"
check 0 "bold ask link, plain URL alone on its line passes" "$TMP/emph1.jsonl"
mktx "$TMP/emph1s.jsonl" "Open *$PURL* and tell me." "Link:

$PURL"
check 0 "single-star ask link, plain URL alone on its line passes" "$TMP/emph1s.jsonl"
mktx "$TMP/emph1u.jsonl" "Open _${PURL}_ and tell me." "Link:

$PURL"
check 0 "single-underscore ask link, plain URL alone on its line passes" "$TMP/emph1u.jsonl"
mktx "$TMP/emph2.jsonl" "Open __${PURL}__ and tell me." "Link:

$PURL"
check 0 "double-underscore ask link, plain URL alone on its line passes" "$TMP/emph2.jsonl"
mktx "$TMP/emph3.jsonl" "Open **$PURL** and tell me." "Done."
check 2 "bold ask link, closing Done. fires with the URL at line end, no star" "$TMP/emph3.jsonl" "" "${PURL}"'$' '!\*'
mktx "$TMP/emph4.jsonl" "Open __${PURL}__ and tell me." "Done."
check 2 "double-underscore ask link, closing Done. fires with the URL at line end, no underscore" "$TMP/emph4.jsonl" "" "${PURL}"'$' '!1_'
mktx "$TMP/emph3s.jsonl" "Open *$PURL* and tell me." "Done."
check 2 "single-star ask link, closing Done. fires with the URL at line end, no star" "$TMP/emph3s.jsonl" "" "${PURL}"'$' '!\*'
mktx "$TMP/emph4u.jsonl" "Open _${PURL}_ and tell me." "Done."
check 2 "single-underscore ask link, closing Done. fires with the URL at line end, no underscore" "$TMP/emph4u.jsonl" "" "${PURL}"'$' '!1_'
PUNDER='https://github.com/o/r/wiki/Foo_'
mktx "$TMP/emph5.jsonl" "Open $PUNDER and tell me." "Done."
check 2 "plain URL ending in underscore keeps the underscore" "$TMP/emph5.jsonl" "" "${PUNDER}"'$'
mktx "$TMP/emph6.jsonl" "Open $PURL and tell me." "Link:
**$PURL**"
check 0 "closing line '**url**' passes a plain ask link" "$TMP/emph6.jsonl"
mktx "$TMP/emph7.jsonl" "Open $PURL and tell me." "Link:
<$PURL>"
check 0 "closing line '<url>' passes a plain ask link" "$TMP/emph7.jsonl"
mktx "$TMP/emph8.jsonl" "Open $PURL and tell me." "Link:
- **$PURL**"
check 0 "closing line '- **url**' passes a plain ask link" "$TMP/emph8.jsonl"
mktx "$TMP/emph9.jsonl" "Open $PURL and tell me." "Link:
**$PURL** when ready"
check 2 "closing line '**url** when ready' is prose, not the bare link" "$TMP/emph9.jsonl" "" "${PURL}"

# Two asks in one turn: text written before the second ask must not satisfy it.
OUT="$TMP/21.jsonl" CMD="$CMD" FENCE="$FENCE" python3 -I -B - << 'PY'
import json, os
def ask(i, q):
    return {"type": "assistant", "message": {"content": [{"type": "tool_use", "id": i, "name": "AskUserQuestion", "input": {"questions": [{"question": q, "options": []}]}}]}}
def result():
    return {"type": "user", "message": {"content": [{"type": "tool_result", "content": "answered"}]}}
def text(t):
    return {"type": "assistant", "message": {"content": [{"type": "text", "text": t}]}}
f = os.environ["FENCE"]
c = os.environ["CMD"]
rows = [
    {"type": "user", "isMeta": None, "message": {"content": "go"}},
    ask("a1", "Which way?"), result(),
    text(f"Here it is:\n{f}\n! {c}\n{f}"),
    ask("a2", f"Run: ! {c}"), result(),
    text("Done."),
]
with open(os.environ["OUT"], "w") as fh:
    for r in rows:
        fh.write(json.dumps(r) + "\n")
PY
check 2 "text before the second ask does not satisfy its command" "$TMP/21.jsonl" "" "$CMD"

# State files older than 7 days are pruned on write; fresh ones stay.
PDIR="$XDG_STATE_HOME/seyag/ask-command-echo-check"
mkdir -p "$PDIR"
touch -d '8 days ago' "$PDIR/stale-sess"
touch -d '2 days ago' "$PDIR/fresh-sess"
mktx "$TMP/22.jsonl" "$Q1" "Done. Run the line when ready."
check 2 "prune case: blocking write runs" "$TMP/22.jsonl"
NCASE=$((NCASE + 1))
if [ ! -e "$PDIR/stale-sess" ] && [ -e "$PDIR/fresh-sess" ]; then echo "ok   [prune]: stale state file pruned, fresh kept"
else echo "FAIL [prune]: stale present=$([ -e "$PDIR/stale-sess" ] && echo y || echo n) fresh present=$([ -e "$PDIR/fresh-sess" ] && echo y || echo n)"; fail=1; fi

# TASK-262: empty-closing disposition (a visible unfenced closing still blocks: case 1).
. "$SCRIPT_DIR/../../../tests/stop-turn-fixture.sh" || { echo "FAIL: cannot source tests/stop-turn-fixture.sh"; exit 1; }
mkseq "$TMP/t262a.jsonl" "u:go" "ask:$Q1" "est"
check 0 "LAM-absent: a signed-empty closing after the ask passes (unreadable, fail open)" "$TMP/t262a.jsonl"
mkseq "$TMP/t262c.jsonl" "u:go" "ask:$Q1" "a:Checking the branch first." "est"
check 0 "LAM-absent: visible text before a signed-empty closing is not the closing (policy pin)" "$TMP/t262c.jsonl"
mkseq "$TMP/t262b.jsonl" "u:go" "ask:$Q1"
check 2 "LAM-absent: nothing after the ask is still judged and blocks" "$TMP/t262b.jsonl" "" 'ASK-DIALOG COMMAND' "$CMD"

# 23. SYG_HARNESS_SHELL_ESCAPE=0: blocks `!` command handoffs in closing replies (even with no ask)
mkplain() {
  OUT="$1" CLOSE="$2" UUID="${UUID:-u-plain-1}" python3 -I -B - << 'PY'
import json, os
rows = [
    {"type": "user", "uuid": os.environ["UUID"], "isMeta": None, "message": {"content": "go"}},
    {"type": "assistant", "message": {"content": [{"type": "text", "text": os.environ["CLOSE"]}]}},
]
with open(os.environ["OUT"], "w") as f:
    for r in rows:
        f.write(json.dumps(r) + "\n")
PY
}

mkplain "$TMP/bang-line.jsonl" "Run this next:
! git status"
SYG_HARNESS_SHELL_ESCAPE=0 check 2 "SYG_HARNESS_SHELL_ESCAPE=0 blocks line-start '! git status' with no ask" "$TMP/bang-line.jsonl" "" \
  "UNSUPPORTED '!' COMMAND — blocked once" 'SYG_HARNESS_SHELL_ESCAPE=0' '  ! git status'

mkplain "$TMP/bang-fence.jsonl" "Clean it:
${FENCE}bash
! rm -rf build
${FENCE}"
SYG_HARNESS_SHELL_ESCAPE=0 check 2 "SYG_HARNESS_SHELL_ESCAPE=0 blocks fenced '! rm -rf build' with no ask" "$TMP/bang-fence.jsonl" "" \
  "UNSUPPORTED '!' COMMAND — blocked once" '  ! rm -rf build'

mkplain "$TMP/bang-list.jsonl" "Steps:
- ! git push"
SYG_HARNESS_SHELL_ESCAPE=0 check 2 "SYG_HARNESS_SHELL_ESCAPE=0 blocks list-item '- ! git push' with no ask" "$TMP/bang-list.jsonl" "" \
  "UNSUPPORTED '!' COMMAND — blocked once" '  ! git push'

mkplain "$TMP/bang-inline.jsonl" "Check with ${TICK}! git diff${TICK} before committing."
SYG_HARNESS_SHELL_ESCAPE=0 check 2 "SYG_HARNESS_SHELL_ESCAPE=0 blocks inline backtick '! git diff' with no ask" "$TMP/bang-inline.jsonl" "" \
  "UNSUPPORTED '!' COMMAND — blocked once" '  ! git diff'

# Block-once state allows identical retry on the same turn
SID=sess-bang-once SYG_HARNESS_SHELL_ESCAPE=0 check 2 "SYG_HARNESS_SHELL_ESCAPE=0 blocks first sight of '! git status'" "$TMP/bang-line.jsonl" false \
  "UNSUPPORTED '!' COMMAND — blocked once"
SID=sess-bang-once SYG_HARNESS_SHELL_ESCAPE=0 check 0 "SYG_HARNESS_SHELL_ESCAPE=0 block-once state allows identical retry" "$TMP/bang-line.jsonl" true

# LAM-only without transcript (no session_id): blocks when stop_hook_active=false, passes when true
for active_want in "false:2" "true:0"; do
  act=${active_want%%:*}
  want=${active_want#*:}
  printf '{"stop_hook_active":%s,"last_assistant_message":"Run this:\\n! git status"}' "$act" \
    | SYG_HARNESS_SHELL_ESCAPE=0 "$HOOK" >/dev/null 2>"$TMP/stderr.out"
  got=$?
  if [ "$got" != "$want" ]; then
    echo "FAIL [$got≠$want]: SYG_HARNESS_SHELL_ESCAPE=0 LAM-only without transcript (stop_hook_active=$act)"
    fail=1
  elif [ "$want" = "2" ] && ! grep -qE -e "UNSUPPORTED '!' COMMAND — blocked once" "$TMP/stderr.out"; then
    echo "FAIL [stderr misses banner]: SYG_HARNESS_SHELL_ESCAPE=0 LAM-only without transcript"
    fail=1
  else
    echo "ok   [$got]: SYG_HARNESS_SHELL_ESCAPE=0 LAM-only without transcript (stop_hook_active=$act)"
  fi
done

# Non-handoff shell negation, flags, and prose must not false-positive
mkplain "$TMP/bang-fp-if.jsonl" "${FENCE}bash
if ! grep -q x f; then echo missing; fi
${FENCE}"
SYG_HARNESS_SHELL_ESCAPE=0 check 0 "SYG_HARNESS_SHELL_ESCAPE=0 ignores 'if ! grep -q x f'" "$TMP/bang-fp-if.jsonl"

mkplain "$TMP/bang-fp-test.jsonl" "${FENCE}bash
[ ! -f /tmp/x ] && touch /tmp/x
${FENCE}"
SYG_HARNESS_SHELL_ESCAPE=0 check 0 "SYG_HARNESS_SHELL_ESCAPE=0 ignores '[ ! -f /tmp/x ]'" "$TMP/bang-fp-test.jsonl"

mkplain "$TMP/bang-fp-neg.jsonl" "Check !flag before continuing."
SYG_HARNESS_SHELL_ESCAPE=0 check 0 "SYG_HARNESS_SHELL_ESCAPE=0 ignores '!flag'" "$TMP/bang-fp-neg.jsonl"

mkplain "$TMP/bang-fp-prose.jsonl" "! line is only supported on some clients."
SYG_HARNESS_SHELL_ESCAPE=0 check 0 "SYG_HARNESS_SHELL_ESCAPE=0 ignores prose '! line'" "$TMP/bang-fp-prose.jsonl"

mkplain "$TMP/bang-fp-flag.jsonl" "Test with ${TICK}! -f x${TICK} inside brackets."
SYG_HARNESS_SHELL_ESCAPE=0 check 0 "SYG_HARNESS_SHELL_ESCAPE=0 ignores inline '! -f x'" "$TMP/bang-fp-flag.jsonl"

# Unset and =1 keep `!` supported (behavior unchanged)
check 0 "SYG_HARNESS_SHELL_ESCAPE unset passes line-start '! git status' with no ask" "$TMP/bang-line.jsonl"
SYG_HARNESS_SHELL_ESCAPE=1 check 0 "SYG_HARNESS_SHELL_ESCAPE=1 passes line-start '! git status' with no ask" "$TMP/bang-line.jsonl"

# miss: banner omits `! ` prefix and notes no leading '!' when SYG_HARNESS_SHELL_ESCAPE=0
SYG_HARNESS_SHELL_ESCAPE=0 check 2 "SYG_HARNESS_SHELL_ESCAPE=0 omits '! ' prefix in miss: banner" "$TMP/1.jsonl" "" \
  'ASK-DIALOG COMMAND' "  $CMD" "!  ! $CMD" "without a leading '!'"

# Round-1 review coverage for SYG_HARNESS_SHELL_ESCAPE=0
check_lam() { # $1=expected_exit $2=label $3=transcript $4=lam $5=stop_active $6+=stderr regexes
  NCASE=$((NCASE + 1))
  local payload got pat
  payload=$(SID="${SID:-case-$NCASE}" ACT="${5:-false}" TX="$3" LAM="$4" python3 -I -B - << 'PY'
import json, os
obj = {
    "session_id": os.environ["SID"],
    "stop_hook_active": os.environ["ACT"] == "true",
    "transcript_path": os.environ["TX"],
    "last_assistant_message": os.environ["LAM"],
}
print(json.dumps(obj))
PY
)
  printf '%s' "$payload" | "$HOOK" >/dev/null 2>"$TMP/stderr.out"
  got=$?
  if [ "$got" != "$1" ]; then echo "FAIL [$got≠$1]: $2 (stderr: $(tr '\n' ' ' <"$TMP/stderr.out"))"; fail=1; return; fi
  for pat in "${@:6}"; do
    if [ "${pat#!}" != "$pat" ]; then
      if grep -qE -e "${pat#!}" "$TMP/stderr.out"; then
        echo "FAIL [stderr matches /${pat#!}/ but must not]: $2"; fail=1; return
      fi
    elif ! grep -qE -e "$pat" "$TMP/stderr.out"; then
      echo "FAIL [stderr misses /$pat/]: $2 (stderr: $(tr '\n' ' ' <"$TMP/stderr.out"))"; fail=1; return
    fi
  done
  echo "ok   [$got]: $2"
}

# Pre-ask closing text: an envelope field equal to the text written before the last
# ask is judged as the closing (transcript lag: the hook cannot tell a repeat after the
# ask from the older text, so it fails open). The transcript's own closing is judged
# as before: nothing after the ask blocks unless the envelope field carries the command.
PRE="Here it is:
${FENCE}
! $CMD
${FENCE}"
mkseq "$TMP/pre1.jsonl" "u:go" "a:$PRE" "ask:$Q1"
check_lam 0 "envelope field equal to the pre-ask text is judged as the closing (transcript lag, fail open)" \
  "$TMP/pre1.jsonl" "$PRE" false
mkseq "$TMP/pre1b.jsonl" "u:go" "a:Checking the branch first." "ask:$Q1"
check_lam 2 "envelope field equal to pre-ask text that does not carry the command is judged and blocks" \
  "$TMP/pre1b.jsonl" "Checking the branch first." false "ASK-DIALOG COMMAND" "$CMD"
mkseq "$TMP/pre2.jsonl" "u:go" "a:$PRE" "ask:$Q1" "est"
check_lam 0 "envelope field equal to the pre-ask text, then a signed-empty closing, passes" \
  "$TMP/pre2.jsonl" "$PRE" false
mkseq "$TMP/pre3.jsonl" "u:go" "a:Checking the branch first." "ask:$Q1"
check_lam 0 "envelope field that differs from the pre-ask text is judged as the closing" \
  "$TMP/pre3.jsonl" "Run this:
${FENCE}
! $CMD
${FENCE}" false
mkseq "$TMP/pre4.jsonl" "u:go" "ask:$Q1" "a:$PRE" "a:Done."
check_lam 2 "blank envelope field: a repeat in the first of two text blocks after the ask does not count" \
  "$TMP/pre4.jsonl" "" false "ASK-DIALOG COMMAND" "$CMD"

# 24a. LAM together with a transcript blocks on `!` handoff in LAM
mkplain "$TMP/bang-clean.jsonl" "All done."
SYG_HARNESS_SHELL_ESCAPE=0 check_lam 2 "SYG_HARNESS_SHELL_ESCAPE=0 blocks '! git status' in LAM with transcript" \
  "$TMP/bang-clean.jsonl" "$(printf 'Run next:\n! git status')" false \
  "UNSUPPORTED '!' COMMAND — blocked once" '  ! git status'

# 24b. Signed-empty closing with blank LAM -> exits 0 (fail-open)
mkseq "$TMP/bang-est.jsonl" "u:go" "est"
SYG_HARNESS_SHELL_ESCAPE=0 check_lam 0 "SYG_HARNESS_SHELL_ESCAPE=0 signed-empty closing with blank LAM passes" \
  "$TMP/bang-est.jsonl" "" false

# 24c. Unreadable transcript with LAM -> falls back to LAM and blocks
if [ "$(id -u)" != 0 ]; then
  cp "$TMP/bang-clean.jsonl" "$TMP/bang-unreadable.jsonl"
  chmod 000 "$TMP/bang-unreadable.jsonl"
  SYG_HARNESS_SHELL_ESCAPE=0 check_lam 2 "SYG_HARNESS_SHELL_ESCAPE=0 unreadable transcript falls back to LAM and blocks" \
    "$TMP/bang-unreadable.jsonl" "$(printf 'Run next:\n! git status')" false \
    "UNSUPPORTED '!' COMMAND — blocked once" '  ! git status'
  chmod 644 "$TMP/bang-unreadable.jsonl"
fi

# 24d. Numbered list, bold, and prose-plus-inline handoffs
mkplain "$TMP/bang-numlist.jsonl" "Steps:
1. ! git push"
SYG_HARNESS_SHELL_ESCAPE=0 check 2 "SYG_HARNESS_SHELL_ESCAPE=0 blocks numbered list '1. ! git push'" "$TMP/bang-numlist.jsonl" "" \
  "UNSUPPORTED '!' COMMAND — blocked once" '  ! git push'

mkplain "$TMP/bang-bold.jsonl" "**! git push**"
SYG_HARNESS_SHELL_ESCAPE=0 check 2 "SYG_HARNESS_SHELL_ESCAPE=0 blocks bold '**! git push**'" "$TMP/bang-bold.jsonl" "" \
  "UNSUPPORTED '!' COMMAND — blocked once" '  ! git push'

mkplain "$TMP/bang-prose-inline.jsonl" "! line such as ${TICK}! git status${TICK} is unsupported."
SYG_HARNESS_SHELL_ESCAPE=0 check 2 "SYG_HARNESS_SHELL_ESCAPE=0 blocks prose-plus-inline '! line such as \`! git status\`'" "$TMP/bang-prose-inline.jsonl" "" \
  "UNSUPPORTED '!' COMMAND — blocked once" '  ! git status'

# 24e. Combined bang: + URL miss: in the same turn (same SID):
# 1st stop blocks on bang:; 2nd stop with same closing falls through and blocks on URL miss:; 3rd stop passes.
mktx "$TMP/bang-and-url.jsonl" "Open $URL and tell me." "Run this next:
! git status"
SID=sess-bang-url SYG_HARNESS_SHELL_ESCAPE=0 check 2 \
  "SYG_HARNESS_SHELL_ESCAPE=0 combined bang+URL: 1st stop blocks on bang:" "$TMP/bang-and-url.jsonl" false \
  "UNSUPPORTED '!' COMMAND — blocked once" '  ! git status' '!ASK-DIALOG COMMAND'
SID=sess-bang-url SYG_HARNESS_SHELL_ESCAPE=0 check 2 \
  "SYG_HARNESS_SHELL_ESCAPE=0 combined bang+URL: 2nd stop falls through and blocks on URL miss:" "$TMP/bang-and-url.jsonl" true \
  'ASK-DIALOG COMMAND' "$URL" "!UNSUPPORTED '!' COMMAND"
SID=sess-bang-url SYG_HARNESS_SHELL_ESCAPE=0 check 0 \
  "SYG_HARNESS_SHELL_ESCAPE=0 combined bang+URL: 3rd stop passes" "$TMP/bang-and-url.jsonl" true

# 24f. Unwritable state dir on the bang path: blocks when stop_hook_active=false, passes when true
if [ "$(id -u)" != 0 ]; then
  mkdir -p "$TMP/ro-state"
  chmod 555 "$TMP/ro-state"
  XDG_STATE_HOME="$TMP/ro-state" SYG_HARNESS_SHELL_ESCAPE=0 check 2 \
    "SYG_HARNESS_SHELL_ESCAPE=0 unwritable state dir on bang path: stop_hook_active=false blocks" \
    "$TMP/bang-line.jsonl" false "UNSUPPORTED '!' COMMAND — blocked once"
  XDG_STATE_HOME="$TMP/ro-state" SYG_HARNESS_SHELL_ESCAPE=0 check 0 \
    "SYG_HARNESS_SHELL_ESCAPE=0 unwritable state dir on bang path: stop_hook_active=true passes" \
    "$TMP/bang-line.jsonl" true
  chmod 755 "$TMP/ro-state"
fi

# 25. plain command from a fenced block written before the ask and carried by it
# (TASK-418). $1=out $2=text before the ask $3=option description $4=closing
# $5=option preview (optional) $6=text block between the ask and the closing (optional)
mkp() {
  OUT="$1" PRE="$2" DESC="$3" CLOSE="$4" PREVIEW="${5:-}" MID="${6:-}" python3 -I -B - << 'PY'
import json, os
opt = {"label": "A", "description": os.environ["DESC"]}
if os.environ["PREVIEW"]:
    opt["preview"] = os.environ["PREVIEW"]
def text(t):
    return {"type": "assistant", "message": {"content": [{"type": "text", "text": t}]}}
rows = [
    {"type": "user", "isMeta": None, "message": {"content": "go"}},
    text(os.environ["PRE"]),
    {"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "p1", "name": "AskUserQuestion",
        "input": {"questions": [{"question": "Pick one", "options": [opt]}]}}]}},
    {"type": "user", "message": {"content": [{"type": "tool_result", "content": "answered"}]}},
]
if os.environ["MID"]:
    rows.append(text(os.environ["MID"]))
rows.append(text(os.environ["CLOSE"]))
with open(os.environ["OUT"], "w") as f:
    for r in rows:
        f.write(json.dumps(r) + "\n")
PY
}
fenced() { printf '%s\n%s\n%s' "$FENCE" "$1" "$FENCE"; }
PCMD='git push --force-with-lease origin x'

mkp "$TMP/p-a.jsonl" "$(fenced "$PCMD")" "Run $PCMD yourself" "Done."
check 2 "(a) plain fenced command carried by the ask, not repeated, is named without '!'" "$TMP/p-a.jsonl" "" \
  'ASK-DIALOG COMMAND' "^  ${PCMD}\$" '!! git push'
mkp "$TMP/p-a2.jsonl" "$(fenced "\$ $PCMD")" "Run $PCMD yourself" "Done."
check 2 "(a) a '\$ ' prompt is dropped from the fenced candidate" "$TMP/p-a2.jsonl" "" "^  ${PCMD}\$"
mkp "$TMP/p-b.jsonl" "$(fenced "$PCMD")" "Run $PCMD yourself" "Run:
$(fenced "$PCMD")"
check 0 "(b) plain command repeated fenced in the closing passes" "$TMP/p-b.jsonl"
mkp "$TMP/p-b2.jsonl" "$(fenced "$PCMD")" "Run $PCMD yourself" "Run:
$PCMD"
check 2 "(b) plain command alone on an unfenced line does not satisfy" "$TMP/p-b2.jsonl" "" "^  ${PCMD}\$"
mkp "$TMP/p-c.jsonl" "$(fenced "$PCMD")" "Force the push" "Done." "$PCMD"
check 0 "(c) plain command carried only in an option preview passes" "$TMP/p-c.jsonl"
mkp "$TMP/p-d.jsonl" "$(fenced "$PCMD")" "Force the push" "Done."
check 0 "(d) fenced line the ask does not carry passes" "$TMP/p-d.jsonl"
mkp "$TMP/p-e1.jsonl" "$(fenced "ls -la")" "Run ls -la now" "Done."
check 0 "(e) fenced line shorter than 8 chars passes" "$TMP/p-e1.jsonl"
mkp "$TMP/p-e2.jsonl" "$(fenced "deploy-everything")" "Run deploy-everything now" "Done."
check 0 "(e) fenced line without a space passes" "$TMP/p-e2.jsonl"
mkp "$TMP/p-e3.jsonl" "$(fenced "# restart the service
// reload the page")" "Note: # restart the service and // reload the page" "Done."
check 0 "(e) fenced comment lines pass" "$TMP/p-e3.jsonl"
mkp "$TMP/p-f.jsonl" "Looking." "Run $PCMD yourself" "Done." "" "$(fenced "$PCMD")"
check 0 "(f) a fence written only after the ask is not a candidate" "$TMP/p-f.jsonl"
mkp "$TMP/p-g.jsonl" "$(fenced "! git push origin main")" "run ! git push origin main" "Done."
check 2 "(g) a fenced '!' line carried by the ask is listed once" "$TMP/p-g.jsonl" "" \
  '^  ! git push origin main$' '!^  git push origin main$'
mkp "$TMP/p-h.jsonl" "$(fenced "ls -la /var/log")" "after ! ls
run ls -la /var/log" "Run:
$(fenced "! ls")"
check 2 "(h) a short '!' command does not swallow a longer fenced one" "$TMP/p-h.jsonl" "" \
  '^  ls -la /var/log$'

# A link wrapped in underscores with punctuation inside keeps neither.
mktx "$TMP/emphA.jsonl" "Open __${PURL}.__ and tell me." "Link:

$PURL"
check 0 "punctuation inside '__url.__' is stripped, plain URL alone on its line passes" "$TMP/emphA.jsonl"

[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
