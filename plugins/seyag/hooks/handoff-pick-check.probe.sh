#!/bin/bash
# Fixture check for handoff-pick-check.sh — run after ANY edit to the hook.
# Asserts the exit-code table over synthetic transcripts: a turn that writes a
# handoff (via a Bash command matching SYG_HANDOFF_CMDS, an Edit/Write whose
# file_path matches SYG_HANDOFF_PATHS, or when unwired the narrow built-in
# default HANDOFF.md / handoff.md) blocks unless the closing message names
# one of the pick tokens (/clear, /compact, or the standalone word keep).
# Unmatched tool calls, an earlier turn's write, unwired non-default paths
# (including docs/roles/admin.md), stop_hook_active re-stops, and
# missing/broken inputs all stay silent. Fire-once memory: a fired (or
# pick-accompanied) write never re-arms the poll turn-ends absorbed after it,
# a NEW write past the stored offset re-arms, isMeta cron prompts do not bound
# the turn, and state failures (corrupt content, unwritable dir) fail open.
#
# Emitter mode (SYG_PICK_CMD, section 17): when the machine names a pick
# command, the pick counts only when the turn ran it (`<cmd> clear|compact|keep`)
# after the handoff write; pick words in the closing text do not count, and a
# mention (grep, echo, --help), an earlier call, an errored call or a call to
# another command does not either. Empty or multi-line values keep the text match.
# Section 18 covers the stale-pick trigger: a turn that a task-notification started,
# with an earlier clear or compact pick and no pick of its own, blocks once per turn
# start (the .stale state file).
#
# Usage: plugins/seyag/hooks/handoff-pick-check.probe.sh   (from repo root)

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/handoff-pick-check.sh"
CORE="$SCRIPT_DIR/../rules/core.md"
CLAUDE_PROJECT_DIR=$(cd "$SCRIPT_DIR/../.." && pwd)
export CLAUDE_PROJECT_DIR
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

jsonstr() { printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'; }

# Build a transcript: one user turn + a Bash tool_use + a final text block.
mktx_bash() { # $1=out $2=command $3=text
  : > "$1"
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}' >> "$1"
  printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":%s}}]}}\n' "$(jsonstr "$2")" >> "$1"
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' "$(jsonstr "$3")" >> "$1"
}

# Build a transcript: one user turn + an Edit/Write tool_use + a final text block.
mktx_file() { # $1=out $2=tool_name $3=file_path $4=text [$5=new_string/content [$6=old_string]]
  local body="${5-$'## Handoff\nnext steps'}" old="${6-}"
  : > "$1"
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}' >> "$1"
  if [ "$2" = "Write" ]; then
    printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"%s","input":{"file_path":%s,"content":%s}}]}}\n' \
      "$2" "$(jsonstr "$3")" "$(jsonstr "$body")" >> "$1"
  else
    printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"%s","input":{"file_path":%s,"old_string":%s,"new_string":%s}}]}}\n' \
      "$2" "$(jsonstr "$3")" "$(jsonstr "$old")" "$(jsonstr "$body")" >> "$1"
  fi
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' "$(jsonstr "$4")" >> "$1"
}

mkfile() { mkdir -p "$(dirname "$1")" && printf '%s' "$2" > "$1"; }

fail=0
check() { # $1=expected_exit $2=label $3=transcript $4=stop_active $5+=stderr regexes (CHECK_LAM optional)
  # Each regex must match the captured stderr; a regex prefixed with "!" must NOT.
  local lam_field=""
  [ -n "${CHECK_LAM+x}" ] && lam_field=",\"last_assistant_message\":$(jsonstr "$CHECK_LAM")"
  echo "{\"stop_hook_active\":${4:-false},\"transcript_path\":\"$3\"$lam_field}" | bash "$HOOK" >/dev/null 2>"$TMP/stderr.out"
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
# Text-span pin (no hook execution; [0] is synthetic to match check()'s ok-line shape).
file_span() { # $1=file $2=label $3=span
  if grep -qF -- "$3" "$1"; then
    echo "ok   [0]: $2"
  else
    echo "FAIL [span /$3/ not found in $1]: $2"; fail=1
  fi
}

# Hermetic: ambient machine config must not leak into the probe, and the
# fire-once memory's state lives under the fixture tmp, never ~/.local/state.
unset SYG_HANDOFF_PATHS SYG_HANDOFF_CMDS SYG_HANDOFF_SECTIONS SYG_PICK_CMD
export XDG_STATE_HOME="$TMP/state"

# --- 1. Handoff via Bash matching SYG_HANDOFF_CMDS + no pick → exit 2 ---------
mktx_bash "$TMP/bash-nopick.jsonl" "myrole --set widget --handoff 'unit 3 done'" \
  "Unit 3 is landed and the handoff is written to disk."

export SYG_HANDOFF_CMDS='myrole --set'
check 2 "Bash handoff write + no pick token blocks" "$TMP/bash-nopick.jsonl" "" \
  'HANDOFF PICK' \
  '/clear \(unrelated next unit\)' \
  '/compact \(same thread\)' \
  'keep \(reply due within the hour; warm cache\)' \
  'never schedule wakeups to keep the cache warm' \
  'and is every owner directive from this session on disk\?' \
  'once per turn' \
  '!SYG_HANDOFF_PATHS' \
  '!SYG_HANDOFF_CMDS'

# shellcheck source=tests/deep-line-row.sh
. "$SCRIPT_DIR/../../../tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }
deep_row "Bash handoff + no pick: deep line between good lines still blocks" 2 "$TMP/bash-nopick.jsonl" '{"stop_hook_active":false,"transcript_path":"TX"}'

# --- 2. Same Bash handoff write + each pick token → exit 0 --------------------
mktx_bash "$TMP/bash-keep.jsonl" "myrole --set widget --handoff 'unit 3 done'" \
  "Handoff on disk. Pick: keep (reply due within the hour)."
check 0 "Bash handoff write + 'keep' passes" "$TMP/bash-keep.jsonl"

mktx_bash "$TMP/bash-compact.jsonl" "myrole --set widget --handoff 'unit 3 done'" \
  "Handoff on disk. Next-session pick: /compact (same thread)."
check 0 "Bash handoff write + '/compact' passes" "$TMP/bash-compact.jsonl"

mktx_bash "$TMP/bash-clear.jsonl" "myrole --set widget --handoff 'unit 3 done'" \
  "Handoff on disk. Recommended pick: /clear (unrelated next unit)."
check 0 "Bash handoff write + '/clear' passes" "$TMP/bash-clear.jsonl"

mktx_bash "$TMP/bash-case.jsonl" "myrole --set widget --handoff 'unit 3 done'" \
  "Handoff on disk. Keep the session warm for the follow-up."
check 0 "Bash handoff write + capitalized 'Keep' passes (case-insensitive)" "$TMP/bash-case.jsonl"

# --- 3. Word-boundary negative: 'keep' inside 'keeper' is not a pick ----------
mktx_bash "$TMP/bash-keeper.jsonl" "myrole --set widget --handoff 'unit 3 done'" \
  "Handoff on disk. That helper is a keeper for the next batch."
check 2 "'keep' inside 'keeper' is not a pick token" "$TMP/bash-keeper.jsonl"

mktx_bash "$TMP/bash-pathclear.jsonl" "myrole --set widget --handoff 'unit 3 done'" \
  "Handoff on disk. Updated src/clear/handler.ts too."
check 2 "'/clear' inside a file path is not a pick token" "$TMP/bash-pathclear.jsonl"
unset SYG_HANDOFF_CMDS

# --- 4. Handoff via Edit/Write matching SYG_HANDOFF_PATHS ---------------------
export SYG_HANDOFF_PATHS='team-roles/.*\.md$|(^|/)HANDOFF\.md$'
mktx_file "$TMP/edit-nopick.jsonl" "Edit" "/tmp/fixture/team-roles/widget.md" \
  "Updated the role file with the handoff and next steps."
check 2 "Edit matching SYG_HANDOFF_PATHS + no pick blocks" "$TMP/edit-nopick.jsonl"

mktx_file "$TMP/write-nopick.jsonl" "Write" "/tmp/fixture/proj/HANDOFF.md" \
  "Wrote HANDOFF.md for the next session."
check 2 "Write matching SYG_HANDOFF_PATHS + no pick blocks" "$TMP/write-nopick.jsonl"

mktx_file "$TMP/edit-withpick.jsonl" "Edit" "/tmp/fixture/team-roles/widget.md" \
  "Updated the role file. Pick: /clear."
check 0 "Edit matching SYG_HANDOFF_PATHS + '/clear' passes" "$TMP/edit-withpick.jsonl"

# --- 5. No handoff written this turn (tool calls exist but don't match) -------
export SYG_HANDOFF_CMDS='myrole --set'
mktx_file "$TMP/edit-other.jsonl" "Edit" "/tmp/fixture/proj/src/index.ts" \
  "Landed the parser fix; all checks pass."
check 0 "Edit to a non-matching path + no pick passes" "$TMP/edit-other.jsonl"

mktx_bash "$TMP/bash-other.jsonl" "git status --short" \
  "Working tree is clean."
check 0 "Bash command not matching SYG_HANDOFF_CMDS + no pick passes" "$TMP/bash-other.jsonl"

# Handoff written in an EARLIER turn does not trigger on the current turn.
{
  echo '{"type":"user","isMeta":null,"message":{"content":"wrap up"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"myrole --set widget"}}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Handoff written. Pick: keep."}]}}'
  echo '{"type":"user","isMeta":null,"message":{"content":"one quick check"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git status"}}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Working tree is clean."}]}}'
} > "$TMP/earlier-turn.jsonl"
check 0 "handoff write in an earlier turn does not trigger this turn" "$TMP/earlier-turn.jsonl"

# --- 6. stop_hook_active re-stop always allows --------------------------------
check 0 "stop_hook_active true allows the re-stop" "$TMP/bash-nopick.jsonl" true
unset SYG_HANDOFF_PATHS SYG_HANDOFF_CMDS

# --- 7. Unwired non-default paths and Bash calls stay silent → exit 0 ---------
check 0 "unwired env: Bash call with no SYG_HANDOFF_CMDS stays silent" "$TMP/bash-nopick.jsonl" "" '!.'
check 0 "unwired env: non-default path Edit stays silent" "$TMP/edit-nopick.jsonl" "" '!.'

mktx_file "$TMP/unwired-docs-role.jsonl" "Edit" "/tmp/fixture/proj/docs/roles/admin.md" \
  "Documented the admin RBAC role permissions."
check 0 "unwired env: docs/roles/admin.md write stays silent (narrowed default)" "$TMP/unwired-docs-role.jsonl" "" '!.'

export SYG_HANDOFF_PATHS="" SYG_HANDOFF_CMDS=""
check 0 "both env vars empty: non-default Bash call stays silent" "$TMP/bash-nopick.jsonl" "" '!.'
unset SYG_HANDOFF_PATHS SYG_HANDOFF_CMDS

# --- 8. Fail-open on broken ERE or missing/empty transcript -------------------
export SYG_HANDOFF_CMDS='['
check 0 "broken SYG_HANDOFF_CMDS regex fails open" "$TMP/bash-nopick.jsonl"
unset SYG_HANDOFF_CMDS

export SYG_HANDOFF_PATHS='team-roles/'
check 0 "missing transcript file fails open" "$TMP/does-not-exist.jsonl"
: > "$TMP/empty.jsonl"
check 0 "empty transcript file fails open" "$TMP/empty.jsonl"
unset SYG_HANDOFF_PATHS

# --- 9. Fire-once memory: an accounted write never re-arms ---------------------
export SYG_HANDOFF_CMDS='myrole --set'
# §1 fired on bash-nopick.jsonl and recorded the write; a poll turn-end that
# writes nothing (the today-bug: isMeta polls never bound the window) stays
# silent on re-evaluation.
check 0 "re-evaluation with no new handoff write stays silent" "$TMP/bash-nopick.jsonl" "" '!.'

# A NEW matching write past the stored offset re-arms the gate.
mktx_bash "$TMP/mem-chain.jsonl" "myrole --set widget --handoff 'unit 3 done'" \
  "Unit 3 is landed and the handoff is written to disk."
check 2 "memory chain: fresh write, first fire" "$TMP/mem-chain.jsonl"
{
  echo '{"type":"user","isMeta":true,"message":{"content":"[Cron] poll the worker"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"myrole --set widget --handoff unit-4-done"}}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Polled; handoff updated for unit 4."}]}}'
} >> "$TMP/mem-chain.jsonl"
check 2 "a NEW handoff write past the stored offset fires again" "$TMP/mem-chain.jsonl"
check 0 "and the advanced state absorbs the next poll turn-end" "$TMP/mem-chain.jsonl" "" '!.'

# A pick-accompanied write is accounted too (not only fires): the poll
# turn-ends absorbed after it must not re-arm the gate.
mktx_bash "$TMP/pick-then-poll.jsonl" "myrole --set widget --handoff 'unit 3 done'" \
  "Handoff on disk. Pick: keep."
check 0 "pick-accompanied write passes (and is accounted)" "$TMP/pick-then-poll.jsonl"
{
  echo '{"type":"user","isMeta":true,"message":{"content":"[Cron] poll the worker"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Polled; nothing new to report."}]}}'
} >> "$TMP/pick-then-poll.jsonl"
check 0 "absorbed poll turn-end after a picked write stays silent" "$TMP/pick-then-poll.jsonl" "" '!.'

# --- 10. isMeta cron prompts do not bound the turn ------------------------------
# The write stays in the window across the isMeta entry, so the gate fires on
# the poll's pickless closing — pins the boundary rule itself (were isMeta a
# boundary, the poll turn alone has no write and would pass).
mktx_bash "$TMP/cron-boundary.jsonl" "myrole --set widget --handoff 'unit 3 done'" \
  "Unit 3 is landed and the handoff is written to disk."
{
  echo '{"type":"user","isMeta":true,"message":{"content":"[Cron] poll the worker"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Polled; nothing new to report."}]}}'
} >> "$TMP/cron-boundary.jsonl"
check 2 "isMeta cron prompt does not bound the turn (write stays in window)" "$TMP/cron-boundary.jsonl"

# --- 11. State failures fail open ----------------------------------------------
mkdir -p "$XDG_STATE_HOME/seyag/handoff-pick-check"
echo 'not-a-number' > "$XDG_STATE_HOME/seyag/handoff-pick-check/bash-nopick.jsonl.offset"
check 2 "corrupt state content fails open (fires)" "$TMP/bash-nopick.jsonl"

: > "$TMP/state-not-a-dir"  # a regular file where the state dir must go
XDG_STATE_HOME="$TMP/state-not-a-dir"
export XDG_STATE_HOME
check 2 "unwritable state dir still fires (fail-open)" "$TMP/bash-nopick.jsonl" "" \
  'HANDOFF PICK' '!Traceback'
export XDG_STATE_HOME="$TMP/state"
unset SYG_HANDOFF_CMDS

# --- 12. Unwired-state fallback: default handoff write + setup hint -----------
unset SYG_HANDOFF_PATHS SYG_HANDOFF_CMDS
mktx_file "$TMP/unwired-handoff-nopick.jsonl" "Write" "/tmp/fixture/proj/HANDOFF.md" \
  "Wrote HANDOFF.md for the next session."
check 2 "unwired env: default HANDOFF.md write + no pick blocks with banner + setup hint" \
  "$TMP/unwired-handoff-nopick.jsonl" "" \
  'HANDOFF PICK' \
  '/clear \(unrelated next unit\)' \
  'SYG_HANDOFF_PATHS' \
  'SYG_HANDOFF_CMDS' \
  'syg_handoff_paths, syg_handoff_cmds' \
  'HANDOFF\\\.md\|handoff\\\.md'

mktx_file "$TMP/unwired-lower-nopick.jsonl" "Write" "/tmp/fixture/proj/handoff.md" \
  "Wrote handoff.md for the next session."
check 2 "unwired env: default lowercase handoff.md write + no pick blocks with banner + setup hint" \
  "$TMP/unwired-lower-nopick.jsonl" "" \
  'HANDOFF PICK' \
  'SYG_HANDOFF_PATHS' \
  'SYG_HANDOFF_CMDS' \
  'syg_handoff_paths, syg_handoff_cmds' \
  'HANDOFF\\\.md\|handoff\\\.md'

mktx_file "$TMP/unwired-role-nopick.jsonl" "Edit" "/tmp/fixture/notes/roles/widget.md" \
  "Updated the role handoff for the next session."
check 0 "unwired env: roles/*.md write stays silent unless SYG_HANDOFF_PATHS wires it" \
  "$TMP/unwired-role-nopick.jsonl" "" '!.'

mktx_file "$TMP/unwired-handoff-pick.jsonl" "Write" "/tmp/fixture/proj/HANDOFF.md" \
  "Wrote HANDOFF.md for the next session. Pick: /clear."
check 0 "unwired env: default HANDOFF.md write + pick token passes" \
  "$TMP/unwired-handoff-pick.jsonl" "" '!.'

# Setting EITHER env var replaces (does not extend) the built-in path defaults:
# with only SYG_HANDOFF_CMDS set, a write to HANDOFF.md does not trip DEFAULT_HANDOFF_PATHS.
export SYG_HANDOFF_CMDS='myrole --set'
mktx_file "$TMP/cmds-only-handoff-nopick.jsonl" "Write" "/tmp/fixture/proj/HANDOFF.md" \
  "Wrote HANDOFF.md for the next session."
check 0 "replace semantics: only SYG_HANDOFF_CMDS set drops the HANDOFF.md path default" \
  "$TMP/cmds-only-handoff-nopick.jsonl" "" '!.'
unset SYG_HANDOFF_CMDS

# --- 13. Stop envelope last_assistant_message (transcript lag) ----------------
export SYG_HANDOFF_CMDS='myrole --set'
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"myrole --set widget --handoff '\''unit 3 done'\''"}}]}}'
} > "$TMP/lag-pick.jsonl"
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/lag-pick.jsonl\",\"last_assistant_message\":\"Handoff on disk. Pick: keep.\"}" \
  | bash "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" != 0 ] || grep -q Traceback "$TMP/stderr.out"; then echo "FAIL [$got≠0]: last_assistant_message pick passes when transcript lacks closing text"; fail=1
else echo "ok   [0]: last_assistant_message pick passes when transcript lacks closing text"; fi

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"myrole --set widget --handoff '\''unit 3 done'\''"}}]}}'
} > "$TMP/lag-nopick.jsonl"
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/lag-nopick.jsonl\",\"last_assistant_message\":\"Unit 3 is landed and the handoff is written to disk.\"}" \
  | bash "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" != 2 ] || grep -q Traceback "$TMP/stderr.out"; then echo "FAIL [$got≠2]: last_assistant_message without pick still blocks when transcript lacks closing text"; fail=1
else echo "ok   [2]: last_assistant_message without pick still blocks when transcript lacks closing text"; fi

# Empty LAM (older payloads) falls back to the transcript closing.
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"myrole --set widget --handoff '\''unit 3 done'\''"}}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Handoff on disk. Pick: /clear for the next unit."}]}}'
} > "$TMP/empick.jsonl"
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/empick.jsonl\",\"last_assistant_message\":\"\"}" \
  | bash "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" != 0 ] || grep -q Traceback "$TMP/stderr.out"; then echo "FAIL [$got≠0]: empty last_assistant_message falls back to the transcript closing"; fail=1
else echo "ok   [0]: empty last_assistant_message falls back to the transcript closing"; fi

# A truncated LAM (the harness's "… [+N chars]" suffix) with the pick cut
# still blocks: the accepted fail-closed residual (header note). Fresh
# transcript: a reused one is already accounted for by the fire-once offset.
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"myrole --set widget --handoff '\''unit 3 done'\''"}}]}}'
} > "$TMP/lag-trunc.jsonl"
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/lag-trunc.jsonl\",\"last_assistant_message\":\"Handoff on disk. Pick: k… [+40 chars]\"}" \
  | bash "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" != 2 ] || grep -q Traceback "$TMP/stderr.out"; then echo "FAIL [$got≠2]: truncated last_assistant_message with the pick cut still blocks"; fail=1
else echo "ok   [2]: truncated last_assistant_message with the pick cut still blocks"; fi
unset SYG_HANDOFF_CMDS

# --- 14. Section narrowing (SYG_HANDOFF_SECTIONS) -----------------------------
export SYG_HANDOFF_PATHS='team-roles/.*\.md$'
mkfile "$TMP/team-roles/widget.md" $'# Widget\n\n## Needs Owner\n- first bullet\n\n## Next\n- ship unit 4\n'
mktx_file "$TMP/sec-fp-nonhandoff.jsonl" "Edit" "$TMP/team-roles/widget.md" \
  "Added one bullet to the non-handoff section." \
  $'## Needs Owner\n- first bullet\n- added bullet' \
  $'## Needs Owner\n- first bullet'
check 0 "FP-class: wired Edit to non-handoff section (## Needs Owner bullet) + no pick passes" \
  "$TMP/sec-fp-nonhandoff.jsonl"

mktx_file "$TMP/sec-edit-new-handoff.jsonl" "Edit" "/tmp/fixture/team-roles/widget.md" \
  "Updated the handoff section." \
  $'## Handoff\n- ship unit 4' "old bullet"
check 2 "wired Edit with ## Handoff in new_string + no pick blocks" \
  "$TMP/sec-edit-new-handoff.jsonl"

mkfile "$TMP/team-roles/nextonly.md" $'# Widget\n\n## Needs Owner\n- a\n\n## Next\n- ship unit 4\n'
mktx_file "$TMP/sec-edit-old-next.jsonl" "Edit" "$TMP/team-roles/nextonly.md" \
  "Cleared the next steps section." \
  "- done" $'## Next\n- ship unit 4'
# TASK-151: ## Next left the default sections regex — a Next-only section
# rewrite queues work, it is not a unit-closing handoff.
check 0 "wired Edit with ## Next in old_string (section rewrite) + no pick passes (TASK-151)" \
  "$TMP/sec-edit-old-next.jsonl"

mktx_file "$TMP/sec-write-next.jsonl" "Write" "/tmp/fixture/team-roles/widget.md" \
  "Wrote the role file." \
  $'# Widget\n\n## Next\n- ship unit 4'
# TASK-151: ## Next left the default sections regex (Next-only queues work).
check 0 "wired Write with ## Next in content + no pick passes (TASK-151)" \
  "$TMP/sec-write-next.jsonl"

mktx_file "$TMP/sec-write-nohead.jsonl" "Write" "/tmp/fixture/team-roles/widget.md" \
  "Wrote plain notes." \
  "plain body without any matching section heading"
check 0 "wired Write with heading-free content + no pick passes" \
  "$TMP/sec-write-nohead.jsonl"

mkfile "$TMP/team-roles/multiedit-next.md" $'# Widget\n\n## Needs Owner\n- a\nold\n'
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"MultiEdit","input":{"file_path":%s,"edits":[{"old_string":"- a","new_string":"- b"},{"old_string":"old","new_string":"## Next\\n- ship unit 4"}]}}]}}\n' \
    "$(jsonstr "$TMP/team-roles/multiedit-next.md")"
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Applied multi-edit."}]}}'
} > "$TMP/sec-multiedit-hit.jsonl"
# TASK-151: ## Next left the default sections regex; both items resolve under
# ## Needs Owner on disk, so the MultiEdit does not fire.
check 0 "wired MultiEdit with one edits[] item carrying ## Next + no pick passes (TASK-151)" \
  "$TMP/sec-multiedit-hit.jsonl"

mkfile "$TMP/team-roles/widget.md" $'# Widget\n\n## Needs Owner\n- a\n- b\n- c\n- d\n'
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"MultiEdit","input":{"file_path":%s,"edits":[{"old_string":"- a","new_string":"- b"},{"old_string":"- c","new_string":"- d"}]}}]}}\n' \
    "$(jsonstr "$TMP/team-roles/widget.md")"
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Applied multi-edit to bullets."}]}}'
} > "$TMP/sec-multiedit-miss.jsonl"
check 0 "wired MultiEdit with no edits[] item carrying a section + no pick passes" \
  "$TMP/sec-multiedit-miss.jsonl"

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"NotebookEdit","input":{"notebook_path":"/tmp/fixture/team-roles/widget.md","new_source":"## Handoff\n- notebook state"}}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Updated notebook cell."}]}}'
} > "$TMP/sec-notebook-hit.jsonl"
check 2 "wired NotebookEdit with new_source carrying ## Handoff + no pick blocks" \
  "$TMP/sec-notebook-hit.jsonl"

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"NotebookEdit","input":{"notebook_path":"/tmp/fixture/team-roles/widget.md","new_source":"print(42)"}}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Updated notebook code cell."}]}}'
} > "$TMP/sec-notebook-miss.jsonl"
check 0 "wired NotebookEdit without handoff section + no pick passes" \
  "$TMP/sec-notebook-miss.jsonl"

export SYG_HANDOFF_SECTIONS='^## Status\b'
mktx_file "$TMP/sec-custom-hit.jsonl" "Edit" "/tmp/fixture/team-roles/widget.md" \
  "Updated status section." \
  $'## Status\n- green' "old"
check 2 "custom SYG_HANDOFF_SECTIONS: Edit touching ## Status blocks" \
  "$TMP/sec-custom-hit.jsonl"

mkfile "$TMP/team-roles/widget.md" $'# Widget\n\n## Needs Owner\n- first bullet\n\n## Next\n- item\n- ship unit 4\n'
mktx_file "$TMP/sec-custom-replaces-default.jsonl" "Edit" "$TMP/team-roles/widget.md" \
  "Updated next section." \
  $'## Next\n- item' "old"
check 0 "custom SYG_HANDOFF_SECTIONS replaces default: Edit touching only ## Next passes" \
  "$TMP/sec-custom-replaces-default.jsonl"
unset SYG_HANDOFF_SECTIONS

export SYG_HANDOFF_SECTIONS=""
mktx_file "$TMP/sec-empty-disables.jsonl" "Edit" "/tmp/fixture/team-roles/widget.md" \
  "Added one bullet to the non-handoff section." \
  $'## Needs Owner\n- first bullet\n- added bullet' \
  $'## Needs Owner\n- first bullet'
check 2 "empty SYG_HANDOFF_SECTIONS disables narrowing: non-handoff Edit blocks" \
  "$TMP/sec-empty-disables.jsonl"
unset SYG_HANDOFF_SECTIONS

export SYG_HANDOFF_SECTIONS='['
mktx_file "$TMP/sec-broken-regex.jsonl" "Edit" "/tmp/fixture/team-roles/widget.md" \
  "Updated handoff section." \
  $'## Handoff\n- ship unit 4' "old"
check 0 "broken SYG_HANDOFF_SECTIONS regex fails open" \
  "$TMP/sec-broken-regex.jsonl" "" '!Traceback'
unset SYG_HANDOFF_SECTIONS SYG_HANDOFF_PATHS

export SYG_HANDOFF_PATHS='team-roles/.*\.md$'
export SYG_HANDOFF_CMDS='myrole --set'
mktx_bash "$TMP/sec-bash-untouched.jsonl" "myrole --set widget --handoff 'unit 5 done'" \
  "Handoff recorded via CLI."
check 2 "Bash branch untouched by default section narrowing: SYG_HANDOFF_CMDS still blocks" \
  "$TMP/sec-bash-untouched.jsonl"
unset SYG_HANDOFF_CMDS SYG_HANDOFF_PATHS

unset SYG_HANDOFF_PATHS SYG_HANDOFF_CMDS SYG_HANDOFF_SECTIONS
mktx_file "$TMP/sec-unwired-headingfree.jsonl" "Write" "/tmp/fixture/proj/HANDOFF.md" \
  "Wrote HANDOFF.md for the next session." \
  "Plain handoff notes with no markdown section headings at all."
check 2 "unwired built-in HANDOFF.md Write with heading-free content still blocks with setup hint" \
  "$TMP/sec-unwired-headingfree.jsonl" "" \
  'HANDOFF PICK' \
  'SYG_HANDOFF_PATHS' \
  'SYG_HANDOFF_CMDS'

# --- 15. Round-1 refinements: broken SECTIONS vs CMDS, built-in path exemption ---
export SYG_HANDOFF_PATHS='team-roles/.*\.md$' SYG_HANDOFF_CMDS='myrole --set' SYG_HANDOFF_SECTIONS='['
mktx_bash "$TMP/r1-broken-cmds.jsonl" "myrole --set widget --handoff 'unit 5 done'" \
  "Handoff recorded via CLI."
check 2 "broken SYG_HANDOFF_SECTIONS disables file branch only; SYG_HANDOFF_CMDS still blocks" \
  "$TMP/r1-broken-cmds.jsonl"
unset SYG_HANDOFF_CMDS

mktx_file "$TMP/r1-broken-file.jsonl" "Edit" "/tmp/fixture/team-roles/widget.md" \
  "Updated handoff section." \
  $'## Handoff\n- ship unit 5' "old"
check 0 "broken SYG_HANDOFF_SECTIONS with CMDS unset leaves file branch inert" \
  "$TMP/r1-broken-file.jsonl" "" '!Traceback'
unset SYG_HANDOFF_PATHS SYG_HANDOFF_SECTIONS

export SYG_HANDOFF_PATHS='(^|/)(?:HANDOFF\.md|handoff\.md)$'
mktx_file "$TMP/r2-built-in-wired.jsonl" "Write" "/tmp/fixture/proj/HANDOFF.md" \
  "Wrote HANDOFF.md for the next session." \
  "Plain handoff notes with no markdown section headings at all."
check 2 "wired built-in HANDOFF.md path stays path-only (heading-free Write blocks)" \
  "$TMP/r2-built-in-wired.jsonl"

mktx_file "$TMP/r2-built-in-still-fp.jsonl" "Edit" "/tmp/fixture/team-roles/widget.md" \
  "Updated role file." \
  $'## Handoff\n- ship unit 5' "old"
check 0 "wired built-in pattern does not match non-default role path (control)" \
  "$TMP/r2-built-in-still-fp.jsonl"
unset SYG_HANDOFF_PATHS

export SYG_HANDOFF_PATHS='team-roles/.*\.md$'
mkfile "$TMP/team-roles/widget.md" $'# Widget\n\n## Needs Owner\n- b1\n\n## Next\n- ship unit 4\n'
mktx_file "$TMP/r3-insection.jsonl" "Edit" "$TMP/team-roles/widget.md" \
  "Updated handoff bullet." \
  "- unit 4 shipped; next: unit 5" "- ship unit 4"
# TASK-151: ## Next left the default sections regex — the in-section Edit under
# ## Next no longer fires (Next-only queues work, not a unit-closing handoff).
check 0 "r3-insection: in-section Edit under ## Next passes (TASK-151; old_string-fallback no longer fires)" \
  "$TMP/r3-insection.jsonl"
unset SYG_HANDOFF_PATHS

# --- 16. Disk-based section resolution (locator) ------------------------------
export SYG_HANDOFF_PATHS='r4-roles/.*\.md$'
mkfile "$TMP/r4-roles/widget.md" $'# Widget\n\n## Needs Owner\n- b1\n\n## Next\n- unit 4 shipped; next: unit 5\n'
mktx_file "$TMP/r4-locator-fire.jsonl" "Edit" "$TMP/r4-roles/widget.md" \
  "Updated handoff bullet." \
  "- unit 4 shipped; next: unit 5" "- ship unit 4"
# TASK-151: ## Next left the default sections regex — the locator no longer fires there.
check 0 "r4-locator-fire: in-section Edit under ## Next on disk + no pick passes (TASK-151)" \
  "$TMP/r4-locator-fire.jsonl"

mkfile "$TMP/r4-roles/widget.md" $'# Widget\n\n## Needs Owner\n- b1 confirmed\n\n## Next\n- ship unit 4\n'
mktx_file "$TMP/r4-locator-pass.jsonl" "Edit" "$TMP/r4-roles/widget.md" \
  "Confirmed bullet under non-handoff section." \
  "- b1 confirmed" "- b1"
check 0 "r4-locator-pass: in-section Edit under ## Needs Owner on disk + no pick passes" \
  "$TMP/r4-locator-pass.jsonl"

# TASK-151 control: the narrowed default still fires on ## Handoff on disk.
mkfile "$TMP/r4-roles/handoff.md" $'# Widget\n\n## Needs Owner\n- b1\n\n## Handoff\n- ship unit 4\n'
mktx_file "$TMP/r4-locator-handoff.jsonl" "Edit" "$TMP/r4-roles/handoff.md" \
  "Updated handoff bullet." \
  "- unit 4 shipped" "- ship unit 4"
check 2 "r4-locator-handoff: in-section Edit under ## Handoff on disk + no pick blocks (TASK-151 control)" \
  "$TMP/r4-locator-handoff.jsonl"

mktx_file "$TMP/r4-missing-file.jsonl" "Edit" "$TMP/r4-roles/missing.md" \
  "Edited a file no longer on disk." \
  "- new line" "- old line"
check 2 "r4-missing-file: wired Edit to missing file on disk fails closed (blocks)" \
  "$TMP/r4-missing-file.jsonl"

mkfile "$TMP/r4-roles/rewritten.md" $'# Widget\n\n## Needs Owner\n- completely rewritten section\n'
mktx_file "$TMP/r4-not-found.jsonl" "Edit" "$TMP/r4-roles/rewritten.md" \
  "Edited a region later rewritten." \
  "- gone new" "- gone old"
check 2 "r4-not-found: wired Edit whose old/new strings are absent from disk fails closed (blocks)" \
  "$TMP/r4-not-found.jsonl"

mktx_file "$TMP/r4-short-circuit.jsonl" "Edit" "$TMP/r4-roles/widget.md" \
  "Updated next section with heading." \
  $'## Next\n- ship unit 5' "- ship unit 4"
# TASK-151: ## Next left the default sections regex — the input-string
# short-circuit no longer fires; on disk the old_string resolves under ## Next.
check 0 "r4-short-circuit: wired Edit carrying ## Next in new_string passes (TASK-151)" \
  "$TMP/r4-short-circuit.jsonl"

mkfile "$TMP/r4-roles/widget.md" $'# Widget\n\n## Needs Owner\n- b1 confirmed\n\n## Next\n- unit 4 shipped; next: unit 5\n'
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"MultiEdit","input":{"file_path":%s,"edits":[{"old_string":"- b1","new_string":"- b1 confirmed"},{"old_string":"- ship unit 4","new_string":"- unit 4 shipped; next: unit 5"}]}}]}}\n' \
    "$(jsonstr "$TMP/r4-roles/widget.md")"
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Applied multi-edit to role file."}]}}'
} > "$TMP/r4-multiedit.jsonl"
# TASK-151: ## Next left the default sections regex — the in-section item no longer fires.
check 0 "r4-multiedit: wired MultiEdit with one in-section item under ## Next on disk passes (TASK-151)" \
  "$TMP/r4-multiedit.jsonl"

mkfile "$TMP/r4-roles/priority.md" $'# Widget\n\n## Needs Owner\n- ship unit 4\n\n## Next\n- unit 4 shipped\n'
mktx_file "$TMP/r4-priority.jsonl" "Edit" "$TMP/r4-roles/priority.md" \
  "Moved the bullet between sections." \
  "- unit 4 shipped" "- ship unit 4"
# TASK-151: ## Next left the default sections regex; new_string still resolves
# first (under ## Next here), and that no longer fires either.
check 0 "r4-priority: both strings on disk resolve new_string first; under ## Next it passes (TASK-151)" \
  "$TMP/r4-priority.jsonl"

mkfile "$TMP/r4-roles/delete-pass.md" $'# Widget\n\n## Needs Owner\n'
mktx_file "$TMP/r4-delete-pass.jsonl" "Edit" "$TMP/r4-roles/delete-pass.md" \
  "Removed obsolete bullet." \
  "" "- b1"
check 0 "r4-delete-pass: unlocatable deletion (old_string absent post-edit) passes (deletion residual)" \
  "$TMP/r4-delete-pass.jsonl"

mkfile "$TMP/r4-roles/delete-fire.md" $'# Widget\n\n## Needs Owner\n- b1\n\n## Next\n- duplicated line\n'
mktx_file "$TMP/r4-delete-fire.jsonl" "Edit" "$TMP/r4-roles/delete-fire.md" \
  "Removed duplicate bullet." \
  "" "- duplicated line"
# TASK-151: ## Next left the default sections regex — the deletion resolves under
# ## Next and no longer fires.
check 0 "r4-delete-fire: deletion whose old_string still appears under ## Next on disk passes (TASK-151)" \
  "$TMP/r4-delete-fire.jsonl"

mkfile "$TMP/r4-roles/newstring-pass.md" $'# Widget\n\n## Needs Owner\n- b1 confirmed\n\n## Next\n- ship unit 4\n'
mktx_file "$TMP/r4-newstring-pass.jsonl" "Edit" "$TMP/r4-roles/newstring-pass.md" \
  "Replaced bullet under non-handoff section." \
  "- b1 confirmed" "- gone"
check 0 "r4-newstring-pass: found new_string under ## Needs Owner dominates missing old_string and passes" \
  "$TMP/r4-newstring-pass.jsonl"
unset SYG_HANDOFF_PATHS

# --- 17. SYG_PICK_CMD emitter mode --------------------------------------------
# The pick counts only when the turn ran the named command after the handoff
# write (same record or later). Tool calls are paired with their results by id.
export SYG_HANDOFF_CMDS='myrole --set' SYG_PICK_CMD='pick-note'
tx_user() { printf '%s\n' '{"type":"user","isMeta":null,"message":{"content":"go"}}' >> "$1"; }
tx_bash() { # $1=out $2=tool_use id $3=command
  printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":%s,"name":"Bash","input":{"command":%s}}]}}\n' \
    "$(jsonstr "$2")" "$(jsonstr "$3")" >> "$1"
}
tx_result() { # $1=out $2=tool_use id [$3=true marks is_error]
  local err=""
  [ "${3:-}" = true ] && err=',"is_error":true'
  printf '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":%s,"content":"done"%s}]}}\n' \
    "$(jsonstr "$2")" "$err" >> "$1"
}
tx_text() { # $1=out $2=text
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' "$(jsonstr "$2")" >> "$1"
}
HANDOFF_CALL="myrole --set widget --handoff 'unit 3 done'"

f="$TMP/pick-run-later.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_bash "$f" t2 "pick-note clear"; tx_result "$f" t2
tx_text "$f" "Unit 3 is landed and the handoff is on disk."
check 0 "emitter: handoff write, then 'pick-note clear' run, closing without pick words passes" "$f"

f="$TMP/pick-text-only.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_text "$f" "Handoff on disk. Pick: /clear."
check 2 "emitter: closing 'Pick: /clear' with no emitter call blocks, naming pick-note" "$f" "" \
  'handoff written without running the pick command' \
  'pick-note clear\|compact\|keep' \
  '!without a next-session pick'

f="$TMP/pick-same-record.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t1 "$HANDOFF_CALL && pick-note keep"; tx_result "$f" t1
tx_text "$f" "Handoff on disk."
check 0 "emitter: same record '<handoff> && pick-note keep' passes" "$f"

f="$TMP/pick-cd-later.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_bash "$f" t2 "cd /x && pick-note compact"; tx_result "$f" t2
tx_text "$f" "Handoff on disk."
check 0 "emitter: later record 'cd /x && pick-note compact' passes" "$f"

# Mentions are not calls: argv[0] must be the command.
pick_mention_tx() { # $1=out $2=command
  : > "$1"; tx_user "$1"
  tx_bash "$1" t1 "$HANDOFF_CALL"; tx_result "$1" t1
  tx_bash "$1" t2 "$2"; tx_result "$1" t2
  tx_text "$1" "Handoff on disk."
}
pick_mention_tx "$TMP/pick-mention-grep.jsonl" "grep pick-note file"
check 2 "emitter: 'grep pick-note file' is a mention, not a call" "$TMP/pick-mention-grep.jsonl"
pick_mention_tx "$TMP/pick-mention-echo.jsonl" "echo pick-note clear"
check 2 "emitter: 'echo pick-note clear' is a mention, not a call" "$TMP/pick-mention-echo.jsonl"
pick_mention_tx "$TMP/pick-mention-help.jsonl" "pick-note --help"
check 2 "emitter: 'pick-note --help' is not a call" "$TMP/pick-mention-help.jsonl"

f="$TMP/pick-before-write.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t0 "pick-note keep"; tx_result "$f" t0
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_text "$f" "Handoff on disk."
check 2 "emitter: call before the handoff write does not count" "$f"

f="$TMP/pick-errored.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_bash "$f" t2 "pick-note clear"; tx_result "$f" t2 true
tx_text "$f" "Handoff on disk."
check 2 "emitter: call whose tool_result carries is_error does not count" "$f"

export SYG_PICK_CMD='pick-note --fleet'
f="$TMP/pick-fleet-ok.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_bash "$f" t2 "pick-note --fleet clear"; tx_result "$f" t2
tx_text "$f" "Handoff on disk."
check 0 "multi-word SYG_PICK_CMD: 'pick-note --fleet clear' passes" "$f"

f="$TMP/pick-fleet-short.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_bash "$f" t2 "pick-note clear"; tx_result "$f" t2
tx_text "$f" "Handoff on disk."
check 2 "multi-word SYG_PICK_CMD: bare 'pick-note clear' (missing --fleet) does not count" "$f"
export SYG_PICK_CMD='pick-note'

f="$TMP/pick-path-form.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_bash "$f" t2 "/opt/bin/pick-note keep"; tx_result "$f" t2
tx_text "$f" "Handoff on disk."
check 0 "path-form emitter: '/opt/bin/pick-note keep' matches on basename" "$f"

export SYG_PICK_CMD=''
mktx_bash "$TMP/pick-empty-text.jsonl" "$HANDOFF_CALL" "Handoff on disk. Pick: /clear."
check 0 "empty SYG_PICK_CMD: text pick '/clear' still passes" "$TMP/pick-empty-text.jsonl"
mktx_bash "$TMP/pick-empty-none.jsonl" "$HANDOFF_CALL" "Unit 3 is landed."
check 2 "empty SYG_PICK_CMD: no pick still blocks with the old title" "$TMP/pick-empty-none.jsonl" "" \
  'handoff written without a next-session pick' '!pick-note'

export SYG_PICK_CMD=$'pick-note\nevil'
mktx_bash "$TMP/pick-nl-text.jsonl" "$HANDOFF_CALL" "Handoff on disk. Pick: /clear."
check 0 "multi-line SYG_PICK_CMD: text pick '/clear' still passes" "$TMP/pick-nl-text.jsonl"
mktx_bash "$TMP/pick-nl-none.jsonl" "$HANDOFF_CALL" "Unit 3 is landed."
check 2 "multi-line SYG_PICK_CMD: no pick still blocks with the old title" "$TMP/pick-nl-none.jsonl" "" \
  'handoff written without a next-session pick' '!handoff written without running the pick command'

# Order within one record is not checked (accepted, see the hook header). The
# multi-line value above is still exported, so restore the single-word command.
export SYG_PICK_CMD='pick-note'
f="$TMP/pick-before-handoff-same-record.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t1 "pick-note keep && $HANDOFF_CALL"; tx_result "$f" t1
tx_text "$f" "Handoff on disk."
check 0 "emitter: pick before the handoff inside one record counts (order within a record unchecked, accepted)" "$f"

# Mode agreement with session-start.sh: whitespace-only is unset in both; any
# other single-line value is emitter mode, even one shlex cannot split.
export SYG_PICK_CMD='   '
mktx_bash "$TMP/pick-blank-text.jsonl" "$HANDOFF_CALL" "Handoff on disk. Pick: /clear."
check 0 "whitespace-only SYG_PICK_CMD: text mode (text pick passes)" "$TMP/pick-blank-text.jsonl"
export SYG_PICK_CMD='pick-note "x'
mktx_bash "$TMP/pick-unbal.jsonl" "$HANDOFF_CALL" "Handoff on disk. Pick: /clear."
check 2 "unbalanced-quote SYG_PICK_CMD: still emitter mode (text pick does not count)" "$TMP/pick-unbal.jsonl" "" \
  'handoff written without running the pick command'
export SYG_PICK_CMD="''"
f="$TMP/pick-emptyword.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_bash "$f" t2 "pick-note clear"; tx_result "$f" t2
tx_text "$f" "Handoff on disk."
check 2 "quoted-empty SYG_PICK_CMD: matches no call, blocks in emitter mode" "$f" "" \
  'handoff written without running the pick command'
unset SYG_PICK_CMD SYG_HANDOFF_CMDS

# --- 18. Stale-pick trigger: a notification-started turn that ends without a pick ---
# Section 18 runs with SYG_PICK_CMD=pick-note, and each case that can fire gets its
# own XDG_STATE_HOME (the fire-once .stale file lives there); cases 1 and 3 share one
# state dir on purpose, and cases 3 and 4 reuse case 1's transcript.
tx_notif() { # $1=out $2=task id: a task-notification turn start (origin kind)
  local body
  body=$(printf '<task-notification>\n<task-id>%s</task-id>\n<status>completed</status>\n</task-notification>' "$2")
  printf '{"type":"user","isMeta":null,"origin":{"kind":"task-notification"},"message":{"content":%s}}\n' \
    "$(jsonstr "$body")" >> "$1"
}
tx_human() { printf '%s\n' '{"type":"user","isMeta":null,"origin":{"kind":"human"},"message":{"content":"go"}}' >> "$1"; }
export SYG_PICK_CMD='pick-note'
unset SYG_HANDOFF_CMDS SYG_HANDOFF_PATHS

# Base: a human turn, a clear pick, a closing text, then a notification turn that ends.
S18="$TMP/s18-base.jsonl"; : > "$S18"; tx_human "$S18"
tx_bash "$S18" t1 "pick-note clear"; tx_result "$S18" t1
tx_text "$S18" "Done."
tx_notif "$S18" b1
tx_text "$S18" "b1 finished; nothing else to do."

XDG_STATE_HOME="$TMP/state18-1" check 2 "stale-pick: base notification turn blocks once" "$S18" "" \
  'the pick went stale on a notification turn' 'pick-note clear\|compact\|keep' 'SYG_DISABLE=stale-pick'

# Case 2: the notification turn re-runs the pick before its text.
f="$TMP/s18-2.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note clear"; tx_result "$f" t1
tx_text "$f" "Done."
tx_notif "$f" b1
tx_bash "$f" t2 "pick-note clear"; tx_result "$f" t2
tx_text "$f" "b1 finished; nothing else to do."
XDG_STATE_HOME="$TMP/state18-2" check 0 "stale-pick: the notification turn re-runs the pick, passes" "$f"

# Case 3: the base transcript, checked a second time unchanged, is fire-once silent.
XDG_STATE_HOME="$TMP/state18-1" check 0 "stale-pick: fire-once, same transcript checked again passes" "$S18"

# Case 4: a second notification turn appended re-arms the gate.
tx_notif "$S18" b2
tx_text "$S18" "b2 finished too."
XDG_STATE_HOME="$TMP/state18-1" check 2 "stale-pick: a new notification turn re-arms and blocks" "$S18" "" \
  'the pick went stale on a notification turn'

# Case 5: an earlier keep pick is not a clear or compact pick.
f="$TMP/s18-5.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note keep"; tx_result "$f" t1
tx_text "$f" "Done."
tx_notif "$f" b1; tx_text "$f" "b1 finished."
XDG_STATE_HOME="$TMP/state18-5" check 0 "stale-pick: earlier pick is keep, passes" "$f"

# Case 6: an owner turn between the pick and the notification ends the walk.
f="$TMP/s18-6.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note clear"; tx_result "$f" t1
tx_text "$f" "Done."
tx_human "$f"; tx_text "$f" "Thanks, next question."
tx_notif "$f" b1; tx_text "$f" "b1 finished."
XDG_STATE_HOME="$TMP/state18-6" check 0 "stale-pick: owner turn between pick and notification, passes" "$f"

# Case 7: a compaction between the pick and the notification ends the walk.
f="$TMP/s18-7.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note clear"; tx_result "$f" t1
tx_text "$f" "Done."
printf '%s\n' '{"type":"system","subtype":"compact_boundary","content":"Conversation compacted"}' >> "$f"
tx_notif "$f" b1; tx_text "$f" "b1 finished."
XDG_STATE_HOME="$TMP/state18-7" check 0 "stale-pick: compact boundary between pick and notification, passes" "$f"

# Case 8: a slash-command entry with no origin is skipped over, so the clear still counts.
f="$TMP/s18-8.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note clear"; tx_result "$f" t1
tx_text "$f" "Done."
printf '%s\n' '{"type":"user","isMeta":null,"message":{"content":"<command-name>/reload-plugins</command-name>"}}' >> "$f"
tx_notif "$f" b1; tx_text "$f" "b1 finished."
XDG_STATE_HOME="$TMP/state18-8" check 2 "stale-pick: command-name entry between pick and notification is skipped, blocks" "$f" "" \
  'the pick went stale on a notification turn'

# Case 9: a plain typed message with no origin ends the walk.
f="$TMP/s18-9.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note clear"; tx_result "$f" t1
tx_text "$f" "Done."
printf '%s\n' '{"type":"user","isMeta":null,"message":{"content":"hello"}}' >> "$f"
tx_notif "$f" b1; tx_text "$f" "b1 finished."
XDG_STATE_HOME="$TMP/state18-9" check 0 "stale-pick: plain typed message between pick and notification, passes" "$f"

# Case 10: the turn starts with a plain user entry (no origin), so there is no notification turn.
f="$TMP/s18-10.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note clear"; tx_result "$f" t1
tx_text "$f" "Done."
tx_user "$f"; tx_text "$f" "b1 finished; nothing else to do."
XDG_STATE_HOME="$TMP/state18-10" check 0 "stale-pick: turn starts with a plain user entry, passes" "$f"

# Case 11: an errored earlier pick does not count.
f="$TMP/s18-11.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note clear"; tx_result "$f" t1 true
tx_text "$f" "Done."
tx_notif "$f" b1; tx_text "$f" "b1 finished."
XDG_STATE_HOME="$TMP/state18-11" check 0 "stale-pick: earlier pick errored, passes" "$f"

# Case 12: a background task launched this session and not yet ended keeps the turn silent.
f="$TMP/s18-12.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note clear"; tx_result "$f" t1
tx_text "$f" "Done."
tx_bash "$f" t9 "sleep 999"
printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t9","content":"started"}]},"toolUseResult":{"backgroundTaskId":"b9"}}' >> "$f"
tx_notif "$f" b1; tx_text "$f" "b1 finished."
XDG_STATE_HOME="$TMP/state18-12" check 0 "stale-pick: live background task b9 (notification names b1) passes" "$f"

# Case 13: the same transcript, the notification names b9, which ends the live task.
f="$TMP/s18-13.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note clear"; tx_result "$f" t1
tx_text "$f" "Done."
tx_bash "$f" t9 "sleep 999"
printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t9","content":"started"}]},"toolUseResult":{"backgroundTaskId":"b9"}}' >> "$f"
tx_notif "$f" b9; tx_text "$f" "b9 finished."
XDG_STATE_HOME="$TMP/state18-13" check 2 "stale-pick: notification ends the live task b9, blocks" "$f" "" \
  'the pick went stale on a notification turn'

# Case 13b: b9 is launched, a task-notification for it is queued mid-turn (a queued_command
# attachment, not a user entry), then the notification turn starts and ends. The queued
# attachment ends b9, so nothing is live and the turn blocks.
f="$TMP/s18-13b.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note clear"; tx_result "$f" t1
tx_text "$f" "Done."
tx_bash "$f" t9 "sleep 999"
printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t9","content":"started"}]},"toolUseResult":{"backgroundTaskId":"b9"}}' >> "$f"
printf '%s\n' '{"type":"attachment","attachment":{"type":"queued_command","commandMode":"task-notification","origin":{"kind":"task-notification"},"prompt":"<task-notification>\n<task-id>b9</task-id>\n<status>completed</status>\n</task-notification>"}}' >> "$f"
tx_notif "$f" b1; tx_text "$f" "b1 finished."
XDG_STATE_HOME="$TMP/state18-13b" check 2 "stale-pick: b9 ended by a queued mid-turn notification, blocks" "$f" "" \
  'the pick went stale on a notification turn'

# Case 13c/13d: a Monitor launched this session. Its own status-less event starts the turn
# (still live, silent); its expiry notice ends it (blocks, as case 13).
tx_mon_notif() { # $1=out $2=event text: a Monitor m9 notification turn start, no status
  local body
  body=$(printf '<task-notification>\n<task-id>m9</task-id>\n<summary>Monitor event: "w"</summary>\n<event>%s</event>\n</task-notification>' "$2")
  printf '{"type":"user","isMeta":null,"origin":{"kind":"task-notification"},"message":{"content":%s}}\n' \
    "$(jsonstr "$body")" >> "$1"
}
tx_mon_base() { # $1=out: a clear pick, then a Monitor m9 launch
  : > "$1"; tx_human "$1"
  tx_bash "$1" t1 "pick-note clear"; tx_result "$1" t1
  tx_text "$1" "Done."
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t9","name":"Monitor","input":{"command":"tail -f build.log","description":"w"}}]}}' >> "$1"
  printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t9","content":"Monitor started"}]},"toolUseResult":{"taskId":"m9","timeoutMs":5000,"persistent":false}}' >> "$1"
}
f="$TMP/s18-13c.jsonl"; tx_mon_base "$f"
tx_mon_notif "$f" "probe-event"; tx_text "$f" "Saw an event."
XDG_STATE_HOME="$TMP/state18-13c" check 0 "stale-pick: live Monitor m9, its status-less event turn passes" "$f"

f="$TMP/s18-13d.jsonl"; tx_mon_base "$f"
tx_mon_notif "$f" "[Monitor expired after 5s with 1 event delivered. Re-arm it if you still need the watch.]"; tx_text "$f" "Saw an event."
XDG_STATE_HOME="$TMP/state18-13d" check 2 "stale-pick: Monitor m9 expiry notice ends it, blocks" "$f" "" \
  'the pick went stale on a notification turn'

# Case 14: the component switched off by SYG_DISABLE passes the base fixture.
XDG_STATE_HOME="$TMP/state18-14" SYG_DISABLE=stale-pick check 0 "stale-pick: SYG_DISABLE=stale-pick passes base" "$S18"
unset SYG_DISABLE

# Case 15: no SYG_PICK_CMD (text mode) passes the base fixture.
unset SYG_PICK_CMD
XDG_STATE_HOME="$TMP/state18-15" check 0 "stale-pick: SYG_PICK_CMD unset (text mode) passes base" "$S18"
export SYG_PICK_CMD='pick-note'

# Case 16: a stop-hook re-stop passes the base fixture.
XDG_STATE_HOME="$TMP/state18-16" check 0 "stale-pick: stop_hook_active true passes base" "$S18" true

unset SYG_PICK_CMD

# --- 19. Prose-pick trigger: a no-handoff turn that names a pick in prose -----
export SYG_PICK_CMD='pick-note'
unset SYG_HANDOFF_CMDS SYG_HANDOFF_PATHS SYG_HANDOFF_SECTIONS SYG_PROSE_PICK_RE CHECK_LAM
PROSE_S1="The handoff is on disk, so **/clear** is still my pick here."
mktx_prose() { # $1=out $2=text
  : > "$1"; tx_human "$1"; tx_text "$1" "$2"
}

# Case 1: human turn naming /clear as present pick blocks once.
S19_1="$TMP/s19-1.jsonl"; mktx_prose "$S19_1" "$PROSE_S1"
XDG_STATE_HOME="$TMP/state19-1" check 2 "prose-pick: case 1 human turn naming /clear in prose blocks once" "$S19_1" "" \
  'pick named in prose, not run' 'pick-note clear\|compact\|keep' 'SYG_DISABLE=prose-pick'

# Case 2: '/compact is queued' blocks.
f="$TMP/s19-2.jsonl"; mktx_prose "$f" '`/compact` is queued for when this session goes idle.'
XDG_STATE_HOME="$TMP/state19-2" check 2 "prose-pick: case 2 '/compact is queued' blocks" "$f" "" \
  'pick named in prose, not run'

# Case 3: 'Pick: **/compact**.' blocks.
f="$TMP/s19-3.jsonl"; mktx_prose "$f" 'Pick: **/compact**.'
XDG_STATE_HOME="$TMP/state19-3" check 2 "prose-pick: case 3 'Pick: **/compact**.' blocks" "$f" "" \
  'pick named in prose, not run'

# Case 4: 'My pick is `/clear` now' blocks.
f="$TMP/s19-4.jsonl"; mktx_prose "$f" 'My pick is `/clear` now: the next unit is unrelated.'
XDG_STATE_HOME="$TMP/state19-4" check 2 "prose-pick: case 4 'My pick is /clear now' blocks" "$f" "" \
  'pick named in prose, not run'

# Case 4b: a sentence-initial 'Now' reaches the pick across six words; a
# mid-sentence 'now' that far from it (a mention) does not.
f="$TMP/s19-4b.jsonl"; mktx_prose "$f" 'Now is a good time to /compact, since the thread continues.'
XDG_STATE_HOME="$TMP/state19-4b" check 2 "prose-pick: case 4b 'Now is a good time to /compact' blocks" "$f" "" \
  'pick named in prose, not run'
f="$TMP/s19-4c.jsonl"; mktx_prose "$f" 'All of this is in my role file now, so it carries across a /compact.'
XDG_STATE_HOME="$TMP/state19-4c" check 0 "prose-pick: case 4c mid-sentence 'now' far from the pick passes" "$f"

# Case 5: forecast with future markers passes.
f="$TMP/s19-5.jsonl"; mktx_prose "$f" 'Once the PR merges, my pick will be `/clear`.'
XDG_STATE_HOME="$TMP/state19-5" check 0 "prose-pick: case 5 forecast with future markers passes" "$f"

# Case 6: mention without a pick claim passes.
f="$TMP/s19-6.jsonl"; mktx_prose "$f" '`/clear` still doesn'\''t reset the counter.'
XDG_STATE_HOME="$TMP/state19-6" check 0 "prose-pick: case 6 mention without pick word passes" "$f"

# Case 7: case 1's text with a pick-note clear call in the same turn passes.
f="$TMP/s19-7.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note clear"; tx_result "$f" t1
tx_text "$f" "$PROSE_S1"
XDG_STATE_HOME="$TMP/state19-7" check 0 "prose-pick: case 7 emitter call in same turn passes" "$f"

# Case 8: case 1 with SYG_PICK_CMD unset passes.
unset SYG_PICK_CMD
XDG_STATE_HOME="$TMP/state19-8" check 0 "prose-pick: case 8 SYG_PICK_CMD unset passes" "$S19_1"
export SYG_PICK_CMD='pick-note'

# Case 9: case 1 with SYG_DISABLE=prose-pick passes.
XDG_STATE_HOME="$TMP/state19-9" SYG_DISABLE=prose-pick check 0 "prose-pick: case 9 SYG_DISABLE=prose-pick passes" "$S19_1"

# Case 10: fire-once — case 1's transcript and state dir again passes.
XDG_STATE_HOME="$TMP/state19-1" check 0 "prose-pick: case 10 fire-once same transcript and state dir passes" "$S19_1"

# Case 11: case 1 with stop_hook_active true passes.
XDG_STATE_HOME="$TMP/state19-11" check 0 "prose-pick: case 11 stop_hook_active true passes" "$S19_1" true

# Case 12: LAM vs transcript last text — both scanned.
f="$TMP/s19-12a.jsonl"; mktx_prose "$f" "Done."
XDG_STATE_HOME="$TMP/state19-12a" CHECK_LAM="$PROSE_S1" check 2 "prose-pick: case 12a LAM has prose pick while transcript has Done. -> blocks" "$f" "" \
  'pick named in prose, not run'
# TASK-271: the closing is the LAM when non-blank (turn_scan.closing_text), so the
# transcript's prose pick is mid-turn narration here, no longer scanned.
XDG_STATE_HOME="$TMP/state19-12b" CHECK_LAM="Done." check 0 "prose-pick: case 12b LAM 'Done.' shadows the transcript's prose pick -> passes" "$S19_1"

# Case 13: carry-forward across live background work.
f="$TMP/s19-13ab.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t9 "sleep 999"
printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t9","content":"started"}]},"toolUseResult":{"backgroundTaskId":"b9"}}' >> "$f"
tx_text "$f" "$PROSE_S1"
XDG_STATE_HOME="$TMP/state19-13ab" check 0 "prose-pick: case 13a live background task b9 defers prose pick" "$f"

tx_notif "$f" b9
tx_text "$f" "b9 finished."
XDG_STATE_HOME="$TMP/state19-13ab" check 2 "prose-pick: case 13b b9 notification ends live work and blocks with owed message" "$f" "" \
  'a prose pick is still owed' 'pick-note clear\|compact\|keep' 'SYG_DISABLE=prose-pick'

f="$TMP/s19-13c.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t9 "sleep 999"
printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t9","content":"started"}]},"toolUseResult":{"backgroundTaskId":"b9"}}' >> "$f"
tx_text "$f" "$PROSE_S1"
XDG_STATE_HOME="$TMP/state19-13c" check 0 "prose-pick: case 13c setup (records .prose-owed)" "$f"
tx_notif "$f" b9
tx_bash "$f" t10 "pick-note clear"; tx_result "$f" t10
tx_text "$f" "b9 finished."
XDG_STATE_HOME="$TMP/state19-13c" check 0 "prose-pick: case 13c notification turn runs pick-note clear -> passes" "$f"

f="$TMP/s19-13d.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t9 "sleep 999"
printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t9","content":"started"}]},"toolUseResult":{"backgroundTaskId":"b9"}}' >> "$f"
tx_text "$f" "$PROSE_S1"
XDG_STATE_HOME="$TMP/state19-13d" check 0 "prose-pick: case 13d setup (records .prose-owed)" "$f"
tx_human "$f"; tx_text "$f" "ok."
tx_notif "$f" b9; tx_text "$f" "b9 finished."
XDG_STATE_HOME="$TMP/state19-13d" check 0 "prose-pick: case 13d intervening human turn cancels .prose-owed -> passes" "$f"

# Case 14: stale-pick takes precedence over prose-pick on a notification turn after an earlier pick.
f="$TMP/s19-14.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note clear"; tx_result "$f" t1
tx_text "$f" "Done."
tx_notif "$f" b1
tx_text "$f" "$PROSE_S1"
XDG_STATE_HOME="$TMP/state19-14" check 2 "prose-pick: case 14 stale-pick takes precedence over prose-pick" "$f" "" \
  'the pick went stale on a notification turn' '!pick named in prose'

# Case 15: SYG_PROSE_PICK_RE override and invalid-regex fallback.
XDG_STATE_HOME="$TMP/state19-15a" SYG_PROSE_PICK_RE='zzz-never' check 0 "prose-pick: case 15a SYG_PROSE_PICK_RE override replaces default" "$S19_1"
XDG_STATE_HOME="$TMP/state19-15b" SYG_PROSE_PICK_RE='(' check 2 "prose-pick: case 15b invalid SYG_PROSE_PICK_RE falls back to default" "$S19_1" "" \
  'pick named in prose, not run'

# Case 16: a handoff turn whose closing names a prose pick uses missing:emitter, not prose.
f="$TMP/s19-16.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_text "$f" "$PROSE_S1"
XDG_STATE_HOME="$TMP/state19-16" SYG_HANDOFF_CMDS='myrole --set' check 2 "prose-pick: case 16 handoff turn uses missing:emitter message, not prose" "$f" "" \
  'handoff written without running the pick command' '!pick named in prose'

# Case 17: direct present-tense declarations and widened leading Pick: labels block.
f="$TMP/s19-17a.jsonl"; mktx_prose "$f" '**My pick is `/compact`**, because the next step continues this same unit.'
XDG_STATE_HOME="$TMP/state19-17a" check 2 "prose-pick: case 17a incident shape (**My pick is /compact**) blocks" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17b.jsonl"; mktx_prose "$f" 'The pick is `/clear` — the next unit is unrelated.'
XDG_STATE_HOME="$TMP/state19-17b" check 2 "prose-pick: case 17b 'The pick is /clear' blocks" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17c.jsonl"; mktx_prose "$f" '**My pick** is `/compact`.'
XDG_STATE_HOME="$TMP/state19-17c" check 2 "prose-pick: case 17c '**My pick** is /compact' blocks" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17d.jsonl"; mktx_prose "$f" 'The pick stays `/compact`.'
XDG_STATE_HOME="$TMP/state19-17d" check 2 "prose-pick: case 17d 'The pick stays /compact' blocks" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17e.jsonl"; mktx_prose "$f" 'This is the clean break, and I recommend **/clear**.'
XDG_STATE_HOME="$TMP/state19-17e" check 2 "prose-pick: case 17e 'I recommend **/clear**' blocks" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17f.jsonl"; mktx_prose "$f" 'My recommendation is `/clear`, unrelated thread.'
XDG_STATE_HOME="$TMP/state19-17f" check 2 "prose-pick: case 17f 'My recommendation is /clear' blocks" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17g.jsonl"; mktx_prose "$f" 'Unrelated unit, so `/clear` is the pick.'
XDG_STATE_HOME="$TMP/state19-17g" check 2 "prose-pick: case 17g '/clear is the pick' blocks" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17h.jsonl"; mktx_prose "$f" '**Boundary pick: `/compact`** — continues this thread.'
XDG_STATE_HOME="$TMP/state19-17h" check 2 "prose-pick: case 17h '**Boundary pick: /compact**' blocks" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17i.jsonl"; mktx_prose "$f" '**My pick:** `/clear`.'
XDG_STATE_HOME="$TMP/state19-17i" check 2 "prose-pick: case 17i '**My pick:** /clear' blocks" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17j.jsonl"; mktx_prose "$f" '__My pick__ is `/compact`.'
XDG_STATE_HOME="$TMP/state19-17j" check 2 "prose-pick: case 17j '__My pick__ is /compact' blocks" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17k.jsonl"; mktx_prose "$f" 'I suggest `/compact`.'
XDG_STATE_HOME="$TMP/state19-17k" check 2 "prose-pick: case 17k 'I suggest /compact' blocks" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17l.jsonl"; mktx_prose "$f" 'My pick is `/compact` because the earlier checks were inconclusive.'
XDG_STATE_HOME="$TMP/state19-17l" check 2 "prose-pick: case 17l rationale containing 'were' does not veto _DECL" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17m.jsonl"; mktx_prose "$f" 'Pick: `/compact` — preserve the notes from the decision at that point.'
XDG_STATE_HOME="$TMP/state19-17m" check 2 "prose-pick: case 17m legacy Pick: label is not vetoed by _BOUND_FUT" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17n.jsonl"; mktx_prose "$f" '__My pick__: `/compact`.'
XDG_STATE_HOME="$TMP/state19-17n" check 2 "prose-pick: case 17n '__My pick__: /compact' (underscore bold on widened label) blocks" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17o.jsonl"; mktx_prose "$f" 'My pick is `/compact` because we could reuse the existing context.'
XDG_STATE_HOME="$TMP/state19-17o" check 2 "prose-pick: case 17o _COND word ('could') inside because rationale does not veto" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17p.jsonl"; mktx_prose "$f" 'My pick is `/compact` because the notes saved at that point are relevant.'
XDG_STATE_HOME="$TMP/state19-17p" check 2 "prose-pick: case 17p _BOUND_FUT phrase ('at that point') inside because rationale does not veto" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17q.jsonl"; mktx_prose "$f" 'My pick is `/compact` because the smoke test passed after the retry.'
XDG_STATE_HOME="$TMP/state19-17q" check 2 "prose-pick: case 17q _FUT word ('after') inside because rationale does not veto" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17r.jsonl"; mktx_prose "$f" $'My pick is `/compact`\nSecond line.'
XDG_STATE_HOME="$TMP/state19-17r" check 2 "prose-pick: case 17r newline-terminated direct declaration without period blocks" "$f" "" \
  'pick named in prose, not run'

f="$TMP/s19-17s.jsonl"; mktx_prose "$f" 'My pick is `/clear` because the context is stale; the handoff is on disk.'
XDG_STATE_HOME="$TMP/state19-17s" check 2 "prose-pick: case 17s post-semicolon clause without veto still blocks" "$f" "" \
  'pick named in prose, not run'

# Case 18: negative controls for direct declarations (forecasts, conditionals, past, negation, question, command binding, token boundary) pass.
f="$TMP/s19-18a.jsonl"; mktx_prose "$f" 'That is an unrelated unit, so `/clear` is the pick at that point.'
XDG_STATE_HOME="$TMP/state19-18a" check 0 "prose-pick: case 18a boundary forecast ('at that point') passes" "$f"

f="$TMP/s19-18b.jsonl"; mktx_prose "$f" 'At that boundary, my pick is `/clear`.'
XDG_STATE_HOME="$TMP/state19-18b" check 0 "prose-pick: case 18b boundary forecast ('At that boundary') passes" "$f"

f="$TMP/s19-18c.jsonl"; mktx_prose "$f" 'My pick is `/clear` at the next clean boundary.'
XDG_STATE_HOME="$TMP/state19-18c" check 0 "prose-pick: case 18c boundary forecast ('next clean boundary') passes" "$f"

f="$TMP/s19-18d.jsonl"; mktx_prose "$f" 'If the gate fails, my pick is `/compact`.'
XDG_STATE_HOME="$TMP/state19-18d" check 0 "prose-pick: case 18d conditional ('If ...') passes" "$f"

f="$TMP/s19-18e.jsonl"; mktx_prose "$f" 'My pick was `/clear`.'
XDG_STATE_HOME="$TMP/state19-18e" check 0 "prose-pick: case 18e past tense ('was') pins present-tense _DECL (not _COND)" "$f"

f="$TMP/s19-18f.jsonl"; mktx_prose "$f" 'My pick is not `/clear`.'
XDG_STATE_HOME="$TMP/state19-18f" check 0 "prose-pick: case 18f negation ('is not') passes" "$f"

f="$TMP/s19-18g.jsonl"; mktx_prose "$f" 'My pick is `/clear`?'
XDG_STATE_HOME="$TMP/state19-18g" check 0 "prose-pick: case 18g question ('?') vetoes _DECL" "$f"

f="$TMP/s19-18h.jsonl"; mktx_prose "$f" 'My pick: `/clear`?'
XDG_STATE_HOME="$TMP/state19-18h" check 0 "prose-pick: case 18h question ('?') vetoes widened Pick: label" "$f"

f="$TMP/s19-18i.jsonl"; mktx_prose "$f" 'I recommend against `/clear`.'
XDG_STATE_HOME="$TMP/state19-18i" check 0 "prose-pick: case 18i 'I recommend against /clear' passes (command binding)" "$f"

f="$TMP/s19-18j.jsonl"; mktx_prose "$f" 'I recommend keeping this session, not `/clear`.'
XDG_STATE_HOME="$TMP/state19-18j" check 0 "prose-pick: case 18j 'I recommend keeping this session, not /clear' passes (command binding)" "$f"

f="$TMP/s19-18k.jsonl"; mktx_prose "$f" 'My pick is **not** `/clear`.'
XDG_STATE_HOME="$TMP/state19-18k" check 0 "prose-pick: case 18k Markdown-wrapped negation ('**not**') passes" "$f"

f="$TMP/s19-18l.jsonl"; mktx_prose "$f" 'My pick is `/clear-cache`.'
XDG_STATE_HOME="$TMP/state19-18l" check 0 "prose-pick: case 18l hyphenated token ('/clear-cache') passes" "$f"

f="$TMP/s19-18m.jsonl"; mktx_prose "$f" 'My pick: keep this session, not `/clear`.'
XDG_STATE_HOME="$TMP/state19-18m" check 0 "prose-pick: case 18m widened Pick: label bound to token passes" "$f"

f="$TMP/s19-18n.jsonl"; mktx_prose "$f" 'Once the PR merges, my pick is `/clear`.'
XDG_STATE_HOME="$TMP/state19-18n" check 0 "prose-pick: case 18n _FUT before _DECL still vetoes" "$f"

f="$TMP/s19-18o.jsonl"; mktx_prose "$f" 'My pick: keep this session; I still want to retain the context, so do not run `/clear`.'
XDG_STATE_HOME="$TMP/state19-18o" check 0 "prose-pick: case 18o widened label exclusive ownership blocks still heuristic bypass" "$f"

f="$TMP/s19-18p.jsonl"; mktx_prose "$f" 'My pick: should we still run `/clear`?'
XDG_STATE_HOME="$TMP/state19-18p" check 0 "prose-pick: case 18p widened label exclusive ownership blocks still + ? bypass" "$f"

f="$TMP/s19-18q.jsonl"; mktx_prose "$f" "Don't assume my pick is \`/clear\`."
XDG_STATE_HOME="$TMP/state19-18q" check 0 "prose-pick: case 18q embedded rejected declaration passes via clause anchoring" "$f"

f="$TMP/s19-18r.jsonl"; mktx_prose "$f" 'My pick is `/clear` because the context is stale; run it only if the PR merges.'
XDG_STATE_HOME="$TMP/state19-18r" check 0 "prose-pick: case 18r veto resumes after semicolon following because rationale" "$f"

# --- 20. TASK-271: closing selection via turn_scan.closing_text ----------------
# The closing is the LAM when non-blank, else the last text AFTER the turn's
# last tool_use; a pick claim in mid-turn narration followed by a later tool
# call is not a closing claim, and a turn whose text all precedes the last
# tool_use has no closing ("" fails the pick check fail-closed).
unset SYG_PICK_CMD SYG_HANDOFF_CMDS SYG_HANDOFF_PATHS SYG_HANDOFF_SECTIONS CHECK_LAM
export SYG_HANDOFF_CMDS='myrole --set'

# Narration pick in TEXT mode: pick text, then another tool call, no closing text.
f="$TMP/s20-text-narration.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_text "$f" "Pick: /clear."
tx_bash "$f" t2 "git status --short"; tx_result "$f" t2
XDG_STATE_HOME="$TMP/state20-1" check 2 "271: text mode, pick in mid-turn narration before a later tool call blocks" "$f" "" \
  'handoff written without a next-session pick'

# Control: the same narration pick with no tool call after it still passes.
f="$TMP/s20-text-final.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_text "$f" "Pick: /clear."
XDG_STATE_HOME="$TMP/state20-2" check 0 "271: text mode, pick in the closing after the last tool call passes" "$f"

# Narration pick in PROSE mode: prose claim, then a tool call, no closing text.
# (SYG_HANDOFF_CMDS stays set; the prose rows run no handoff write.)
export SYG_PICK_CMD='pick-note'
f="$TMP/s20-prose-narration.jsonl"; : > "$f"; tx_human "$f"
tx_text "$f" "The handoff is on disk, so **/clear** is still my pick here."
tx_bash "$f" t1 "git status --short"; tx_result "$f" t1
XDG_STATE_HOME="$TMP/state20-3" check 0 "271: prose claim in mid-turn narration before a later tool call passes" "$f"

# Control: the same prose claim as the closing (no tool call after) still blocks.
f="$TMP/s20-prose-final.jsonl"; : > "$f"; tx_human "$f"
tx_text "$f" "The handoff is on disk, so **/clear** is still my pick here."
XDG_STATE_HOME="$TMP/state20-4" check 2 "271: prose claim as the closing still blocks" "$f" "" \
  'pick named in prose, not run'

# A non-blank LAM is the closing even when the transcript's own last text differs.
f="$TMP/s20-lam-wins.jsonl"; : > "$f"; tx_user "$f"
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_text "$f" "Pick: /clear."
XDG_STATE_HOME="$TMP/state20-5" CHECK_LAM="Unit landed; see you next session." check 2 \
  "271: non-blank LAM without a pick shadows the transcript's narration pick and blocks" "$f" "" \
  'handoff written without running the pick command'
unset SYG_PICK_CMD SYG_HANDOFF_CMDS CHECK_LAM

# --- 21. TASK-108: SYG_HANDOFF_CMDS matches executed argvs, not raw text -------
# A command that only carries the pattern as data (an env-assignment prefix, a
# heredoc body) is not a handoff write; a command whose argvs join to the
# pattern still is, quoting variance included.
export SYG_HANDOFF_CMDS='myrole --set'

mktx_bash "$TMP/s21-envprefix.jsonl" "SYG_HANDOFF_CMDS='myrole --set' bash tests/replay-stop-hook.sh handoff-pick-check" \
  "Replayed the hook fixtures with the pattern exported as data."
check 0 "108: pattern as an env-assignment prefix (data) passes" "$TMP/s21-envprefix.jsonl"

mktx_bash "$TMP/s21-heredoc.jsonl" "cat <<'EOF'
myrole --set widget --handoff 'unit 7 done'
EOF" \
  "Printed the wiring notes; nothing was written."
check 0 "108: pattern only inside a heredoc body (data) passes" "$TMP/s21-heredoc.jsonl"

# The widening direction: quoting variance that hides the pattern from a raw
# search still matches once the argvs are joined.
mktx_bash "$TMP/s21-quoted-arg.jsonl" "myrole '--set' widget --handoff 'unit 8 done'" \
  "Handoff recorded via CLI."
check 2 "108: quoted argument ('myrole --set' split by quotes) still blocks" "$TMP/s21-quoted-arg.jsonl" "" \
  'HANDOFF PICK'

# Control: the plain real command still blocks (argv join keeps the match).
mktx_bash "$TMP/s21-plain.jsonl" "myrole --set widget --handoff 'unit 9 done'" \
  "Handoff recorded via CLI."
check 2 "108: plain real handoff command still blocks via argv join" "$TMP/s21-plain.jsonl" "" \
  'HANDOFF PICK'
unset SYG_HANDOFF_CMDS

# --- 22. TASK-181: tail-parse rescue for chained emitter calls -----------------
# An ambiguous command (backslash, $', quoted #) yields no argvs from the strict
# reader; the LAST top-level statement is recovered conservatively, so an
# emitter call chained after the ambiguous part counts. Wrapper-embedded,
# substitution-embedded, heredoc-embedded and unbalanced-quote picks still do not.
chain_tx() { # $1=out $2=chained command
  : > "$1"; tx_user "$1"
  tx_bash "$1" t1 "$HANDOFF_CALL"; tx_result "$1" t1
  tx_bash "$1" t2 "$2"; tx_result "$1" t2
  tx_text "$1" "Handoff on disk."
}
export SYG_PICK_CMD='pick-note' SYG_HANDOFF_CMDS='myrole --set'

chain_tx "$TMP/s22-chain-keep.jsonl" "sed 's/a\\./b/' role.md; grep -c x role.md; pick-note keep"
check 0 "181: chained 'sed ..; grep; pick-note keep' after the ambiguous head counts" "$TMP/s22-chain-keep.jsonl"

chain_tx "$TMP/s22-chain-clear.jsonl" "sed 's/a\\./b/' role.md; grep -c x role.md; pick-note clear"
check 0 "181: chained 'pick-note clear' after the ambiguous head counts" "$TMP/s22-chain-clear.jsonl"

chain_tx "$TMP/s22-chain-newline.jsonl" "sed 's/a\\./b/' f
grep -c x f
pick-note keep"
check 0 "181: newline-separated chain ending in 'pick-note keep' counts" "$TMP/s22-chain-newline.jsonl"

chain_tx "$TMP/s22-chain-ansic.jsonl" "sed \$'s/a\\tb/' f; pick-note keep"
check 0 "181: \$'-quoted ambiguous head; chained 'pick-note keep' counts" "$TMP/s22-chain-ansic.jsonl"

chain_tx "$TMP/s22-chain-escsemi.jsonl" "echo a\\;b; pick-note compact"
check 0 "181: escaped-semicolon ambiguous head; chained 'pick-note compact' counts" "$TMP/s22-chain-escsemi.jsonl"

chain_tx "$TMP/s22-chain-hash.jsonl" "grep 'x #y' f; pick-note keep"
check 0 "181: quoted-# ambiguous head; chained 'pick-note keep' counts" "$TMP/s22-chain-hash.jsonl"

chain_tx "$TMP/s22-wrap-quoted.jsonl" "sed 's/a\\./b/' f; bash -c 'pick-note keep'"
check 2 "181: pick inside a quoted 'bash -c' body in the tail does not count" "$TMP/s22-wrap-quoted.jsonl" "" \
  'handoff written without running the pick command'

chain_tx "$TMP/s22-wrap-unquoted.jsonl" "sed 's/a\\./b/' f; bash -c pick-note keep"
check 2 "181: pick inside an unquoted 'bash -c' tail (wrapper rejection) does not count" "$TMP/s22-wrap-unquoted.jsonl" "" \
  'handoff written without running the pick command'

# The runner rejection is the load-bearing half: unwrap_runners strips xargs
# (likewise parallel/watch), which rewrites argv[0] to the pick command itself.
chain_tx "$TMP/s22-wrap-xargs.jsonl" "sed 's/a\\./b/' f; xargs pick-note keep"
check 2 "181: pick inside an 'xargs' tail (runner rejection) does not count" "$TMP/s22-wrap-xargs.jsonl" "" \
  'handoff written without running the pick command'

chain_tx "$TMP/s22-subst.jsonl" "sed 's/a\\./b/' f; echo \$(pick-note keep)"
check 2 "181: pick inside an unquoted \$(...) in the tail does not count" "$TMP/s22-subst.jsonl"

chain_tx "$TMP/s22-backtick.jsonl" "sed 's/a\\./b/' f; echo \`pick-note keep\`"
check 2 "181: pick inside a backtick span in the tail does not count" "$TMP/s22-backtick.jsonl"
chain_tx "$TMP/s22-comment-tail.jsonl" "sed 's/a\\./b/' f # ; pick-note keep"
check 2 "181: pick after a same-line # comment does not count" "$TMP/s22-comment-tail.jsonl"

chain_tx "$TMP/s22-comment-prevline.jsonl" "# comment about sed 's/a\\./b/'
pick-note keep"
check 0 "181: pick on a line after an earlier-line # comment still counts" "$TMP/s22-comment-prevline.jsonl"

chain_tx "$TMP/s22-subst-semi.jsonl" "sed 's/a\\./b/' f; echo \$(true; pick-note keep)"
check 2 "181: pick after ; inside \$(...) does not count" "$TMP/s22-subst-semi.jsonl"

chain_tx "$TMP/s22-heredoc.jsonl" "sed 's/a\\./b/' f; cat <<'EOF'
pick-note keep
EOF"
check 2 "181: pick only inside a heredoc body does not count" "$TMP/s22-heredoc.jsonl"

chain_tx "$TMP/s22-unbalanced.jsonl" "sed 's/a\\./b/' f; echo \"unterminated; pick-note keep"
check 2 "181: unbalanced quote in the command refuses the tail" "$TMP/s22-unbalanced.jsonl"

chain_tx "$TMP/s22-quoted-data.jsonl" "sed 's/a\\./b/' f; echo 'pick-note keep'"
check 2 "181: pick as quoted data (one argv word) does not count" "$TMP/s22-quoted-data.jsonl"

# Normal path unchanged (TASK-181): a quoted 'bash -c' body is one argv word
# ('pick-note keep') and does not count on the unambiguous path either — the
# strict reader never split it (verified at base), and this change keeps that.
chain_tx "$TMP/s22-plain-wrap.jsonl" "bash -c 'pick-note keep'"
check 2 "181: unambiguous quoted 'bash -c' wrapper body stays one argv word and does not count" "$TMP/s22-plain-wrap.jsonl"
unset SYG_PICK_CMD SYG_HANDOFF_CMDS

# --- 23. TASK-121: next-unit trigger: closing names the next unit -------------
# Emitter mode, no handoff write, after stale-pick and prose-pick. A closing
# line naming the next unit without starting it blocks once; a /clear or
# /compact token anywhere in the closing or a ? in the matching line vetoes;
# the tail form must be closing-final.
export SYG_PICK_CMD='pick-note'
unset SYG_HANDOFF_CMDS SYG_HANDOFF_PATHS SYG_HANDOFF_SECTIONS SYG_NEXT_UNIT_RE CHECK_LAM

# Line forms block once.
f="$TMP/s23-1.jsonl"; mktx_prose "$f" 'Next: TASK-95 (config2 hardening).'
XDG_STATE_HOME="$TMP/state23-1" check 2 "121: 'Next: X' closing blocks once" "$f" "" \
  'the next unit is named, not started' 'pick-note clear\|compact\|keep' 'SYG_DISABLE=next-unit'

f="$TMP/s23-2.jsonl"; mktx_prose "$f" 'Next up: config2-fix.'
XDG_STATE_HOME="$TMP/state23-2" check 2 "121: 'Next up: X' closing blocks" "$f" "" \
  'the next unit is named, not started'

f="$TMP/s23-3.jsonl"; mktx_prose "$f" 'Next is TASK-95.'
XDG_STATE_HOME="$TMP/state23-3" check 2 "121: 'Next is X' closing blocks" "$f" "" \
  'the next unit is named, not started'

f="$TMP/s23-4.jsonl"; mktx_prose "$f" 'Next up is the port of the r4 locator.'
XDG_STATE_HOME="$TMP/state23-4" check 2 "121: 'Next up is X' closing blocks" "$f" "" \
  'the next unit is named, not started'

f="$TMP/s23-5.jsonl"; mktx_prose "$f" 'Next = the r4 port.'
XDG_STATE_HOME="$TMP/state23-5" check 2 "121: 'Next = X' closing blocks" "$f" "" \
  'the next unit is named, not started'

f="$TMP/s23-6.jsonl"; mktx_prose "$f" '- Next: TASK-95'
XDG_STATE_HOME="$TMP/state23-6" check 2 "121: bulleted '- Next: X' closing blocks" "$f" "" \
  'the next unit is named, not started'

# Tail forms: a closing-final 'X is/are next' line.
f="$TMP/s23-7.jsonl"; mktx_prose "$f" 'Landed the batch.
The sweep and the flip are next.'
XDG_STATE_HOME="$TMP/state23-7" check 2 "121: closing-final 'X are next.' tail blocks" "$f" "" \
  'the next unit is named, not started'

f="$TMP/s23-8.jsonl"; mktx_prose "$f" 'config2-fix is next'
XDG_STATE_HOME="$TMP/state23-8" check 2 "121: closing-final 'X is next' tail blocks" "$f" "" \
  'the next unit is named, not started'

# Vetoes pass: ? in the matching line; a /clear or /compact token anywhere.
f="$TMP/s23-9.jsonl"; mktx_prose "$f" 'Next: should I take TASK-95, or park it?'
XDG_STATE_HOME="$TMP/state23-9" check 0 "121: ? in the matching line vetoes the block" "$f"

f="$TMP/s23-10.jsonl"; mktx_prose "$f" '`/clear` remains undecided; Next: TASK-95.'
XDG_STATE_HOME="$TMP/state23-10" check 0 "121: /clear token anywhere in the closing vetoes the block" "$f"

# Anchor negatives: the naming must sit at the line start, the tail at the end.
f="$TMP/s23-11.jsonl"; mktx_prose "$f" 'The next unit is TASK-95.'
XDG_STATE_HOME="$TMP/state23-11" check 0 "121: mid-line 'next unit is X' (not line-anchored) passes" "$f"

f="$TMP/s23-12.jsonl"; mktx_prose "$f" 'TASK-95 is next on the list after the sweep.'
XDG_STATE_HOME="$TMP/state23-12" check 0 "121: 'is next' not closing-final passes" "$f"

# Interplay: pick-label closings stay prose-pick's; narration before a later
# tool call is not a closing claim (TASK-271); handoff turns use missing:emitter.
f="$TMP/s23-13.jsonl"; mktx_prose "$f" 'Next-session pick: `/clear`.'
XDG_STATE_HOME="$TMP/state23-13" SYG_DISABLE=prose-pick check 0 "121: pick-label closing does not fire next-unit" "$f"

f="$TMP/s23-14.jsonl"; : > "$f"; tx_human "$f"
tx_text "$f" 'Next: TASK-95.'
tx_bash "$f" t1 "git status --short"; tx_result "$f" t1
XDG_STATE_HOME="$TMP/state23-14" check 0 "121: naming in mid-turn narration before a later tool call passes" "$f"

f="$TMP/s23-15.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "$HANDOFF_CALL"; tx_result "$f" t1
tx_text "$f" 'Next: TASK-95.'
XDG_STATE_HOME="$TMP/state23-15" SYG_HANDOFF_CMDS='myrole --set' check 2 "121: handoff turn uses missing:emitter, not next-unit" "$f" "" \
  'handoff written without running the pick command' '!the next unit is named'
unset SYG_HANDOFF_CMDS

# An emitter call in the same turn passes.
f="$TMP/s23-16.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t1 "pick-note keep"; tx_result "$f" t1
tx_text "$f" 'Next: TASK-95.'
XDG_STATE_HOME="$TMP/state23-16" check 0 "121: pick command in the same turn passes" "$f"

# Toggles, fire-once, override.
f="$TMP/s23-17.jsonl"; mktx_prose "$f" 'Next: TASK-95.'
XDG_STATE_HOME="$TMP/state23-17" SYG_DISABLE=next-unit check 0 "121: SYG_DISABLE=next-unit passes" "$f"

unset SYG_PICK_CMD
XDG_STATE_HOME="$TMP/state23-18" check 0 "121: SYG_PICK_CMD unset (emitter mode off) passes" "$f"
export SYG_PICK_CMD='pick-note'

XDG_STATE_HOME="$TMP/state23-1" check 0 "121: fire-once same transcript and state dir passes" "$TMP/s23-1.jsonl"

XDG_STATE_HOME="$TMP/state23-19" check 0 "121: stop_hook_active true passes" "$TMP/s23-1.jsonl" true

XDG_STATE_HOME="$TMP/state23-20a" SYG_NEXT_UNIT_RE='zzz-never' check 0 "121: SYG_NEXT_UNIT_RE override replaces default" "$f"
XDG_STATE_HOME="$TMP/state23-20b" SYG_NEXT_UNIT_RE='(' check 2 "121: invalid SYG_NEXT_UNIT_RE falls back to default" "$f" "" \
  'the next unit is named, not started'

# Carry-forward across live background work (.next-owed mirrors .prose-owed).
f="$TMP/s23-21ab.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t9 "sleep 999"
printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t9","content":"started"}]},"toolUseResult":{"backgroundTaskId":"b9"}}' >> "$f"
tx_text "$f" 'Next: TASK-95.'
XDG_STATE_HOME="$TMP/state23-21ab" check 0 "121: live background task b9 defers the next-unit block" "$f"

tx_notif "$f" b9
tx_text "$f" "b9 finished."
XDG_STATE_HOME="$TMP/state23-21ab" check 2 "121: b9 notification ends live work and blocks with owed message" "$f" "" \
  'a named next unit is still owed' 'pick-note clear\|compact\|keep' 'SYG_DISABLE=next-unit'

f="$TMP/s23-21c.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t9 "sleep 999"
printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t9","content":"started"}]},"toolUseResult":{"backgroundTaskId":"b9"}}' >> "$f"
tx_text "$f" 'Next: TASK-95.'
XDG_STATE_HOME="$TMP/state23-21c" check 0 "121: setup (records .next-owed)" "$f"
tx_notif "$f" b9
tx_bash "$f" t10 "pick-note clear"; tx_result "$f" t10
tx_text "$f" "b9 finished."
XDG_STATE_HOME="$TMP/state23-21c" check 0 "121: notification turn runs pick-note clear -> passes" "$f"

f="$TMP/s23-21d.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t9 "sleep 999"
printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t9","content":"started"}]},"toolUseResult":{"backgroundTaskId":"b9"}}' >> "$f"
tx_text "$f" 'Next: TASK-95.'
XDG_STATE_HOME="$TMP/state23-21d" check 0 "121: setup (records .next-owed)" "$f"
tx_human "$f"; tx_text "$f" "ok."
tx_notif "$f" b9; tx_text "$f" "b9 finished."
XDG_STATE_HOME="$TMP/state23-21d" check 0 "121: intervening human turn cancels .next-owed -> passes" "$f"

# Case 21e: a compact_boundary after the owed turn cancels .next-owed the same way.
f="$TMP/s23-21e.jsonl"; : > "$f"; tx_human "$f"
tx_bash "$f" t9 "sleep 999"
printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t9","content":"started"}]},"toolUseResult":{"backgroundTaskId":"b9"}}' >> "$f"
tx_text "$f" 'Next: TASK-95.'
XDG_STATE_HOME="$TMP/state23-21e" check 0 "121: setup (records .next-owed)" "$f"
printf '%s\n' '{"type":"system","subtype":"compact_boundary","content":"Conversation compacted"}' >> "$f"
tx_notif "$f" b9; tx_text "$f" "b9 finished."
XDG_STATE_HOME="$TMP/state23-21e" check 0 "121: compact boundary after the owed turn cancels .next-owed -> passes" "$f"
unset SYG_PICK_CMD

# --- 24. Checkpoint-marked file writes are not unit closes ---------------------
# A line starting with `Checkpoint` in the text a file-tool write adds marks a
# mid-unit note: no pick is demanded for it. The unit close still demands one.
export SYG_HANDOFF_PATHS='team-roles/.*\.md$'
unset SYG_HANDOFF_SECTIONS SYG_HANDOFF_CMDS SYG_NEXT_UNIT_RE
CHECKPOINT_TEXT=$'Checkpoint 13:10: parser fix landed; the unit is still open.\n'
CHECKPOINT_CLOSE="Checkpoint 13:10 written to the role file; the unit is still open."

f="$TMP/s24-edit.jsonl"; mktx_file "$f" "Edit" "/tmp/fixture/team-roles/widget.md" "$CHECKPOINT_CLOSE" "$CHECKPOINT_TEXT"
XDG_STATE_HOME="$TMP/state24-1" check 0 "24: Edit whose new_string has a Checkpoint line + no pick is SILENT" "$f"

# A write that adds a section heading is a real close even with a checkpoint
# bullet beside it (the exemption needs a checkpoint line and no heading).
f="$TMP/s24-write.jsonl"; mktx_file "$f" "Write" "/tmp/fixture/team-roles/widget.md" "$CHECKPOINT_CLOSE" \
  $'# Widget\n\n## Handoff\n\n- **Checkpoint:** parser fix landed; the unit is still open.\n'
XDG_STATE_HOME="$TMP/state24-2" check 2 "24: Write with a '## Handoff' heading AND a '- **Checkpoint:**' line + no pick FIRES" "$f" "" \
  'HANDOFF PICK'

f="$TMP/s24-edit-heading.jsonl"; mktx_file "$f" "Edit" "/tmp/fixture/team-roles/widget.md" "$CHECKPOINT_CLOSE" \
  $'## Handoff\n- Checkpoint 12:00 older note\n- ship unit 4\n'
XDG_STATE_HOME="$TMP/state24-2b" check 2 "24: Edit with a '## Handoff' heading AND a '- Checkpoint' bullet + no pick FIRES" "$f" "" \
  'HANDOFF PICK'

f="$TMP/s24-write-plain.jsonl"; mktx_file "$f" "Write" "/tmp/fixture/team-roles/widget.md" "$CHECKPOINT_CLOSE" \
  $'# Widget\n\n- **Checkpoint:** parser fix landed; the unit is still open.\n'
XDG_STATE_HOME="$TMP/state24-3" check 0 "24: Write with a Checkpoint line and no Handoff heading is SILENT" "$f"

# Earlier unit close, then a later checkpoint write in the same turn: the close still fires.
f="$TMP/s24-close-then-checkpoint.jsonl"; : > "$f"
echo '{"type":"user","isMeta":null,"message":{"content":"go"}}' >> "$f"
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"/tmp/fixture/team-roles/widget.md","old_string":"","new_string":%s}}]}}\n' \
  "$(jsonstr $'## Handoff\nnext steps')" >> "$f"
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"/tmp/fixture/team-roles/widget.md","old_string":"","new_string":%s}}]}}\n' \
  "$(jsonstr "$CHECKPOINT_TEXT")" >> "$f"
printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' "$(jsonstr "$CHECKPOINT_CLOSE")" >> "$f"
XDG_STATE_HOME="$TMP/state24-4" check 2 "24: unit close, then a later checkpoint write, no pick still FIRES" "$f" "" \
  'HANDOFF PICK'

# MultiEdit: one checkpoint-only edit, no heading anywhere -> SILENT; control with a heading FIRES.
f="$TMP/s24-multi.jsonl"; : > "$f"
echo '{"type":"user","isMeta":null,"message":{"content":"go"}}' >> "$f"
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"MultiEdit","input":{"file_path":"/tmp/fixture/team-roles/widget.md","edits":[{"old_string":"a","new_string":"Checkpoint 13:09: stub added."},{"old_string":"c","new_string":%s}]}}]}}\n' \
  "$(jsonstr "$CHECKPOINT_TEXT")" >> "$f"
printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' "$(jsonstr "$CHECKPOINT_CLOSE")" >> "$f"
XDG_STATE_HOME="$TMP/state24-5" check 0 "24: MultiEdit with a checkpoint-only new_string + no pick is SILENT" "$f"

f="$TMP/s24-multi-ctl.jsonl"; : > "$f"
echo '{"type":"user","isMeta":null,"message":{"content":"go"}}' >> "$f"
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"MultiEdit","input":{"file_path":"/tmp/fixture/team-roles/widget.md","edits":[{"old_string":"a","new_string":"b"},{"old_string":"c","new_string":%s}]}}]}}\n' \
  "$(jsonstr $'## Handoff\nnext steps')" >> "$f"
printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' "$(jsonstr "$CHECKPOINT_CLOSE")" >> "$f"
XDG_STATE_HOME="$TMP/state24-5b" check 2 "24: control: MultiEdit with a '## Handoff' new_string + no pick FIRES" "$f" "" \
  'HANDOFF PICK'

# NotebookEdit: the path key is notebook_path, the added text is new_source.
export SYG_HANDOFF_PATHS='team-roles/.*\.(md|ipynb)$'
f="$TMP/s24-nb.jsonl"; : > "$f"
echo '{"type":"user","isMeta":null,"message":{"content":"go"}}' >> "$f"
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"NotebookEdit","input":{"notebook_path":"/tmp/fixture/team-roles/widget.ipynb","new_source":%s}}]}}\n' \
  "$(jsonstr "$CHECKPOINT_TEXT")" >> "$f"
printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' "$(jsonstr "$CHECKPOINT_CLOSE")" >> "$f"
XDG_STATE_HOME="$TMP/state24-6" check 0 "24: NotebookEdit with a checkpoint-only new_source + no pick is SILENT" "$f"

f="$TMP/s24-nb-ctl.jsonl"; : > "$f"
echo '{"type":"user","isMeta":null,"message":{"content":"go"}}' >> "$f"
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"NotebookEdit","input":{"notebook_path":"/tmp/fixture/team-roles/widget.ipynb","new_source":%s}}]}}\n' \
  "$(jsonstr $'## Handoff\nnext steps')" >> "$f"
printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' "$(jsonstr "$CHECKPOINT_CLOSE")" >> "$f"
XDG_STATE_HOME="$TMP/state24-6b" check 2 "24: control: NotebookEdit with a '## Handoff' new_source + no pick FIRES" "$f" "" \
  'HANDOFF PICK'
export SYG_HANDOFF_PATHS='team-roles/.*\.md$'

# Bold-only checkpoint line (no list marker) is still a checkpoint.
f="$TMP/s24-bold.jsonl"; mktx_file "$f" "Write" "/tmp/fixture/team-roles/widget.md" "$CHECKPOINT_CLOSE" \
  $'# Widget\n\n**Checkpoint** 13:10 parser fix landed; the unit is still open.\n'
XDG_STATE_HOME="$TMP/state24-7" check 0 "24: Write with a bold-only '**Checkpoint** ...' line + no pick is SILENT" "$f"

# Round-3 (finding 1): a checkpoint bullet beside a non-checkpoint line is not a
# checkpoint-only write, so a real close under an existing heading still counts.
f="$TMP/s24-r3a.jsonl"; mktx_file "$f" "Edit" "/tmp/fixture/team-roles/widget.md" "$CHECKPOINT_CLOSE" \
  $'- **Checkpoint:** half done\n- **Next:** write the close\n' ""
XDG_STATE_HOME="$TMP/state24-r3a" check 2 "24-r3a: Edit with a Checkpoint line + a non-checkpoint line, wired path, no pick FIRES" "$f" "" \
  'HANDOFF PICK'

# Round-3: every non-blank line is a checkpoint line -> still SILENT (multi-line note).
f="$TMP/s24-r3c.jsonl"; mktx_file "$f" "Edit" "/tmp/fixture/team-roles/widget.md" "$CHECKPOINT_CLOSE" \
  $'Checkpoint 13:10: parser fix landed.\n- Checkpoint 13:20: tests green.\n\n' ""
XDG_STATE_HOME="$TMP/state24-r3c" check 0 "24-r3c: multi-line checkpoint-only note (every non-blank line a checkpoint) + no pick is SILENT" "$f"

# The word boundary rejects prefixes: these are not checkpoint lines. Run on the
# unwired built-in HANDOFF.md path (path-only, no heading needed to fire), so the
# FIRES result depends on the exemption not matching, plus a control that a real
# checkpoint line on the same path is SILENT.
unset SYG_HANDOFF_PATHS
f="$TMP/s24-prefix1.jsonl"; mktx_file "$f" "Write" "/tmp/fixture/proj/HANDOFF.md" "$CHECKPOINT_CLOSE" \
  $'# Widget\n\nCheckpoints are listed below.\n'
XDG_STATE_HOME="$TMP/state24-8" check 2 "24: 'Checkpoints are ...' is not a checkpoint line: Write FIRES" "$f" "" \
  'HANDOFF PICK'

f="$TMP/s24-prefix2.jsonl"; mktx_file "$f" "Write" "/tmp/fixture/proj/HANDOFF.md" "$CHECKPOINT_CLOSE" \
  $'# Widget\n\ncheckpointed the parser state.\n'
XDG_STATE_HOME="$TMP/state24-9" check 2 "24: 'checkpointed ...' is not a checkpoint line: Write FIRES" "$f" "" \
  'HANDOFF PICK'

f="$TMP/s24-prefix-ctl.jsonl"; mktx_file "$f" "Write" "/tmp/fixture/proj/HANDOFF.md" "$CHECKPOINT_CLOSE" \
  $'Checkpoint 13:10 parser fix landed.\n'
XDG_STATE_HOME="$TMP/state24-9b" check 0 "24: control: a real checkpoint line on the same HANDOFF.md path is SILENT" "$f"

# Round-3 (finding 2): unwired path-only mode (sections_re None) must not exempt a
# write that carries non-checkpoint content.
f="$TMP/s24-r3b.jsonl"; mktx_file "$f" "Edit" "/tmp/fixture/proj/HANDOFF.md" "$CHECKPOINT_CLOSE" \
  $'- **Checkpoint:** half done\n- **Next:** write the close\n' ""
XDG_STATE_HOME="$TMP/state24-r3b" check 2 "24-r3b: unwired Edit with a Checkpoint line + a non-checkpoint line on HANDOFF.md, no pick FIRES" "$f" "" \
  'HANDOFF PICK'

# --- 25. hook header and core.md carry the compact-fallback branch ------------
# Both the hook header (doc-of-record) and rules/core.md (always-loaded rule)
# must state the start-the-unit fallback for a /compact pick that cannot be
# applied: a live wake cron holding restarts, or a restart-applied compact
# dropping model effort, plus a next unit needing nothing from the owner, means
# start the unit and record keep instead of stopping for a pick that cannot be
# applied. Pinned as raw within-line span greps (same pattern as
# cwd-drift-guard.probe.sh).
file_span "$HOOK" "hook text carries the compact-fallback branch (start the unit, record keep)" \
  'that unit instead, record `keep`'
file_span "$CORE" "core.md carries the compact-fallback branch (start the unit, record keep)" \
  'start it and record `keep`; owner-needing units stop and name it.'

[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
