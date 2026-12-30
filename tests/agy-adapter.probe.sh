#!/bin/bash
# Probe for generic Antigravity (agy) harness adapter and --only/--exclude
# hook subset filtering in plugins/seyag/hooks/run.sh (lib/agy_adapter.py).
#
# Usage: tests/agy-adapter.probe.sh   (from anywhere)

set -uo pipefail
unset SYG_EVENT_CMD # a machine that sets it would get fake events from this probe

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
REAL_HOOKS="$REPO/plugins/seyag/hooks"

TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
export XDG_CACHE_HOME="$TMP/xdg-cache"

mkdir -p "$TMP/plugin/hooks/lib" "$TMP/proj" "$TMP/work-a" "$TMP/work-b" "$TMP/home" "$TMP/xdg-config" "$TMP/xdg-state"
cp "$REAL_HOOKS/run.sh" "$TMP/plugin/hooks/run.sh"
cp "$REAL_HOOKS/components.tsv" "$TMP/plugin/hooks/components.tsv"
cp "$REAL_HOOKS/lib/components.sh" "$TMP/plugin/hooks/lib/components.sh"
if [ -f "$REAL_HOOKS/lib/agy_adapter.py" ]; then
  cp "$REAL_HOOKS/lib/agy_adapter.py" "$TMP/plugin/hooks/lib/agy_adapter.py"
fi
if [ -f "$REAL_HOOKS/lib/agy_transcript.py" ]; then
  cp "$REAL_HOOKS/lib/agy_transcript.py" "$TMP/plugin/hooks/lib/agy_transcript.py"
fi

RUN="$TMP/plugin/hooks/run.sh"

fail=0
pass_msg() { echo "ok   $1"; }
fail_msg() { echo "FAIL $1"; fail=1; }

run_stub() {
  local -a extra=()
  while [[ "${1:-}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do extra+=("$1"); shift; done
  env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS \
    -u CLAUDE_PROJECT_DIR -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE \
    -u SYG_FAIL_CLOSED_HOOKS -u SYG_EVENT_HOOK_TIMEOUT -u SYG_CONFIG \
    -u SYG_CLOCK_STAMP_PATHS_FILE -u SYG_HARNESS_SHELL_ESCAPE \
    -u SYG_SESSION_ID -u ANTIGRAVITY_CONVERSATION_ID -u CLAUDE_CODE_SESSION_ID \
    -u PYTHONPYCACHEPREFIX -u PYTHONDONTWRITEBYTECODE -u SYG_AGY_ASK \
    HOME="$TMP/home" XDG_CACHE_HOME="$TMP/xdg-cache" \
    XDG_CONFIG_HOME="$TMP/xdg-config" XDG_STATE_HOME="$TMP/xdg-state" \
    "${extra[@]+"${extra[@]}"}" bash "$RUN" "$@"
}

run_real() {
  local -a extra=()
  while [[ "${1:-}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do extra+=("$1"); shift; done
  env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS \
    -u CLAUDE_PROJECT_DIR -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE \
    -u SYG_FAIL_CLOSED_HOOKS -u SYG_EVENT_HOOK_TIMEOUT -u SYG_CONFIG \
    -u SYG_CLOCK_STAMP_PATHS_FILE -u SYG_HARNESS_SHELL_ESCAPE \
    -u SYG_SESSION_ID -u ANTIGRAVITY_CONVERSATION_ID -u CLAUDE_CODE_SESSION_ID \
    -u PYTHONPYCACHEPREFIX -u PYTHONDONTWRITEBYTECODE -u SYG_AGY_ASK \
    HOME="$TMP/home" XDG_CACHE_HOME="$TMP/xdg-cache" \
    XDG_CONFIG_HOME="$TMP/xdg-config" XDG_STATE_HOME="$TMP/xdg-state" \
    "${extra[@]+"${extra[@]}"}" bash "$REAL_HOOKS/run.sh" "$@"
}

# Build stub hooks inside $TMP/plugin/hooks
cat >"$TMP/plugin/hooks/stub-bash-deny.sh" <<'EOF'
#!/bin/bash
payload=$(cat)
cmd=$(printf '%s' "$payload" | jq -r '.tool_input.command // ""')
if [ "$cmd" = "bad-cmd" ] || [ "$cmd" = "both-cmd" ]; then
  echo "denied $cmd by stub" >&2
  exit 2
fi
exit 0
EOF

cat >"$TMP/plugin/hooks/stub-bash-ask.sh" <<'EOF'
#!/bin/bash
payload=$(cat)
cmd=$(printf '%s' "$payload" | jq -r '.tool_input.command // ""')
if [ "$cmd" = "ask-cmd" ] || [ "$cmd" = "both-cmd" ]; then
  jq -nc '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"ask",permissionDecisionReason:"confirm ask-cmd"}}'
fi
exit 0
EOF

cat >"$TMP/plugin/hooks/stub-record.sh" <<'EOF'
#!/bin/bash
payload=$(cat)
if [ -n "${RECORD_FILE:-}" ]; then
  printf '%s' "$payload" >"$RECORD_FILE"
fi
if [ -n "${RECORD_ENV:-}" ]; then
  printf 'PWD=%s\nCLAUDE_PROJECT_DIR=%s\n' "$PWD" "${CLAUDE_PROJECT_DIR:-}" >"$RECORD_ENV"
fi
exit 0
EOF

cat >"$TMP/plugin/hooks/stub-fc-crash.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
echo "crash detail" >&2
exit 1
EOF

cat >"$TMP/plugin/hooks/stub-fc-timeout.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
sleep 5
exit 0
EOF

cat >"$TMP/plugin/hooks/stub-session-ctx.sh" <<'EOF'
#!/bin/bash
payload=$(cat)
if [ -n "${RECORD_FILE:-}" ]; then
  printf '%s' "$payload" >"$RECORD_FILE"
fi
jq -nc '{systemMessage:"sys-banner",hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:"ctx-line"}}'
exit 0
EOF

cat >"$TMP/plugin/hooks/stub-session-silent.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
exit 0
EOF

cat >"$TMP/plugin/hooks/stub-prompt.sh" <<'EOF'
#!/bin/bash
payload=$(cat)
prompt=$(printf '%s' "$payload" | jq -r '.prompt // ""')
printf 'prompt-ctx:%s\n' "$prompt"
exit 0
EOF

cat >"$TMP/plugin/hooks/stub-post-ok.sh" <<'EOF'
#!/bin/bash
payload=$(cat)
if [ -n "${POST_OK_FILE:-}" ]; then
  printf '%s' "$payload" >"$POST_OK_FILE"
fi
exit 0
EOF

cat >"$TMP/plugin/hooks/stub-post-fail.sh" <<'EOF'
#!/bin/bash
payload=$(cat)
if [ -n "${POST_FAIL_FILE:-}" ]; then
  printf '%s' "$payload" >"$POST_FAIL_FILE"
fi
exit 0
EOF

cat >"$TMP/plugin/hooks/stub-stop-block.sh" <<'EOF'
#!/bin/bash
payload=$(cat)
if [ -n "${RECORD_FILE:-}" ]; then
  printf '%s' "$payload" >"$RECORD_FILE"
fi
if [ "${STOP_BLOCK:-0}" = 1 ]; then
  echo "finish pending checks" >&2
  exit 2
fi
exit 0
EOF

cat >"$TMP/plugin/hooks/stub-only-a.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
echo "ran-a" >>"${FILTER_LOG:-/dev/null}"
exit 0
EOF

cat >"$TMP/plugin/hooks/stub-only-b.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
echo "ran-b" >>"${FILTER_LOG:-/dev/null}"
exit 0
EOF

cat >"$TMP/plugin/hooks/stub-only-c.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
echo "ran-c" >>"${FILTER_LOG:-/dev/null}"
exit 0
EOF

cat >"$TMP/plugin/hooks/stub-warn.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
echo "hook-stderr-note" >&2
exit 0
EOF

# The five stubs under the "*" matcher share it on purpose: a PreToolUse row picks its stub
# with --only, so no row runs the whole set. JSON takes no comments, so this sits here.
cat >"$TMP/plugin/hooks/hooks.json" <<'EOF'
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-bash-deny"},
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-bash-ask"},
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-fc-crash", "onFailure": "block"},
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-fc-timeout", "onFailure": "block"}
        ]
      },
      {
        "matcher": "*",
        "hooks": [
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-record"},
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-only-a"},
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-only-b"},
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-only-c"},
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-warn"}
        ]
      }
    ],
    "SessionStart": [
      {
        "hooks": [
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-session-ctx"},
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-session-silent"}
        ]
      }
    ],
    "UserPromptSubmit": [
      {
        "hooks": [
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-prompt"}
        ]
      }
    ],
    "PostToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-post-ok"}
        ]
      }
    ],
    "PostToolUseFailure": [
      {
        "matcher": "Bash",
        "hooks": [
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-post-fail"}
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" stub-stop-block"}
        ]
      }
    ]
  }
}
EOF

# --- 1. PreToolUse run_command -> Bash block -> rc 0 + deny JSON --------------
OUT=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c1","transcriptPath":"/tmp/t.jsonl","cwd":"'"$TMP/proj"'","toolCall":{"id":"id1","name":"run_command","args":{"CommandLine":"bad-cmd"}}}' \
  | run_stub --event PreToolUse --harness agy --only stub-bash-deny 2>"$TMP/err")
RC=$?
REASON=$(printf '%s' "$OUT" | jq -r '.reason // ""' 2>/dev/null)
if [ "$RC" -eq 0 ] \
  && [ "$(printf '%s' "$OUT" | jq -r '.decision // ""' 2>/dev/null)" = "deny" ] \
  && grep -q "denied bad-cmd by stub" <<<"$REASON"; then
  pass_msg "1. PreToolUse run_command block -> rc 0 + decision=deny + reason"
else
  fail_msg "1. PreToolUse run_command block (rc=$RC out='$OUT' err='$(cat "$TMP/err")')"
fi

# --- 2. PreToolUse run_command allow -> rc 0 + allow JSON ---------------------
OUT=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c1","cwd":"'"$TMP/proj"'","toolCall":{"id":"id2","name":"run_command","args":{"CommandLine":"good-cmd"}}}' \
  | run_stub --event PreToolUse --harness agy --only stub-bash-deny 2>"$TMP/err")
RC=$?
if [ "$RC" -eq 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.decision // ""' 2>/dev/null)" = "allow" ]; then
  pass_msg "2. PreToolUse run_command allow -> rc 0 + decision=allow"
else
  fail_msg "2. PreToolUse run_command allow (rc=$RC out='$OUT' err='$(cat "$TMP/err")')"
fi

# --- 3. PreToolUse permissionDecision ask, SYG_AGY_ASK unset -> rc 0 + deny ---
OUT=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c1","cwd":"'"$TMP/proj"'","toolCall":{"id":"id3","name":"run_command","args":{"CommandLine":"ask-cmd"}}}' \
  | run_stub --event PreToolUse --harness agy --only stub-bash-ask 2>"$TMP/err")
RC=$?
REASON=$(printf '%s' "$OUT" | jq -r '.reason // ""' 2>/dev/null)
if [ "$RC" -eq 0 ] \
  && [ "$(printf '%s' "$OUT" | jq -r '.decision // ""' 2>/dev/null)" = "deny" ] \
  && [[ "$REASON" == "confirm ask-cmd"* ]] && [[ "$REASON" == *"Denied, not asked"* ]]; then
  pass_msg "3. PreToolUse ask -> rc 0 + decision=deny (SYG_AGY_ASK unset) + reason"
else
  fail_msg "3. PreToolUse ask, unset (rc=$RC out='$OUT' err='$(cat "$TMP/err")')"
fi

# SYG_AGY_ASK values: only ask (trimmed, case-folded) sends the prompt.
ask_value_row() { # ask_value_row <value> <want: force_ask|deny>
  local value="$1" want="$2" out rc reason
  out=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c3v","cwd":"'"$TMP/proj"'","toolCall":{"id":"id3v","name":"run_command","args":{"CommandLine":"ask-cmd"}}}' \
    | run_stub "SYG_AGY_ASK=$value" --event PreToolUse --harness agy --only stub-bash-ask 2>"$TMP/err")
  rc=$?
  reason=$(printf '%s' "$out" | jq -r '.reason // ""' 2>/dev/null)
  if [ "$rc" -eq 0 ] && [ "$(printf '%s' "$out" | jq -r '.decision // ""' 2>/dev/null)" = "$want" ]; then
    if [ "$want" = force_ask ] && [ "$reason" = "confirm ask-cmd" ]; then
      pass_msg "3a. SYG_AGY_ASK=[$value] -> rc 0 + force_ask, reason exactly confirm ask-cmd"
      return
    fi
    if [ "$want" = deny ] && [[ "$reason" == "confirm ask-cmd"* ]] && [[ "$reason" == *"Denied, not asked"* ]]; then
      pass_msg "3a. SYG_AGY_ASK=[$value] -> rc 0 + deny with the not-asked note"
      return
    fi
  fi
  fail_msg "3a. SYG_AGY_ASK=[$value] want $want (rc=$rc out='$out' err='$(cat "$TMP/err")')"
}
ask_value_row ask force_ask
ask_value_row " ASK " force_ask
for v in deny "" yes; do
  ask_value_row "$v" deny
done

# Real guard end to end: force-push-guard asks about a hand-typed force push.
# The command text is only data in the hook's JSON, never run by this shell.
# The scratch repo lives under $TMP (a temp root), so the temp-root exemption is
# pointed at a path that does not contain it.
mkdir -p "$TMP/fp-repo" && git init -q "$TMP/fp-repo"
FP_JSON='{"hookEventName":"PreToolUse","conversationId":"fp1","cwd":"'"$TMP/fp-repo"'","toolCall":{"id":"fp1","name":"run_command","args":{"CommandLine":"git push --force origin main"}}}'
fp_run() { printf '%s' "$FP_JSON" | run_real SYG_FP_TEMP_ROOTS_OVERRIDE="$TMP/no-temp-root" "$@" --event PreToolUse --harness agy --only force-push-guard 2>"$TMP/err"; }
fp_check() { # fp_check <label> <want decision> <rc> <out>
  if [ "$3" -eq 0 ] && [ "$(printf '%s' "$4" | jq -r '.decision // ""' 2>/dev/null)" = "$2" ]; then
    pass_msg "$1"
  else
    fail_msg "$1 (rc=$3 out='$4' err='$(cat "$TMP/err")')"
  fi
}
OUT_FP=$(fp_run); RC_FP=$?
fp_check "3b. real force-push-guard, SYG_AGY_ASK unset -> deny" deny "$RC_FP" "$OUT_FP"
OUT_FPA=$(fp_run SYG_AGY_ASK=ask); RC_FPA=$?
fp_check "3c. real force-push-guard, SYG_AGY_ASK=ask -> force_ask" force_ask "$RC_FPA" "$OUT_FPA"
# The workspace (the payload cwd) is the project here, so its file is the one read;
# the stderr check proves the loader met the key and refused it.
mkdir -p "$TMP/fp-repo/.claude"
printf '%s\n' 'syg_agy_ask = "ask"' >"$TMP/fp-repo/.claude/seyag.toml"
OUT_FPP=$(fp_run); RC_FPP=$?
rm -f "$TMP/fp-repo/.claude/seyag.toml"
fp_check "3d. real force-push-guard, project seyag.toml syg_agy_ask=ask is refused -> deny" deny "$RC_FPP" "$OUT_FPP"
if grep -q "SYG_AGY_ASK.*cannot be set from project scope" "$TMP/err"; then
  pass_msg "3d. the loader read the project file and refused the key"
else
  fail_msg "3d. no project-scope refusal on stderr (err='$(cat "$TMP/err")')"
fi
mkdir -p "$TMP/xdg-config/seyag"
printf '%s\n' 'syg_agy_ask = "ask"' >"$TMP/xdg-config/seyag/config.toml"
OUT_FPU=$(fp_run); RC_FPU=$?
rm -f "$TMP/xdg-config/seyag/config.toml"
fp_check "3e. real force-push-guard, user config syg_agy_ask=ask -> force_ask" force_ask "$RC_FPU" "$OUT_FPU"

# Real command-rules-guard end to end: its ask (a rule the user wrote) is a deny
# under agy unless SYG_AGY_ASK=ask, the same as 3b and 3c.
CR_AGY_RULES="$TMP/cr-agy-rules"
printf 'ask git stash pop*\n' >"$CR_AGY_RULES"
CR_JSON='{"hookEventName":"PreToolUse","conversationId":"cr1","cwd":"'"$TMP/fp-repo"'","toolCall":{"id":"cr1","name":"run_command","args":{"CommandLine":"git stash pop"}}}'
cr_run() { printf '%s' "$CR_JSON" | run_real SYG_COMMAND_RULES_FILE="$CR_AGY_RULES" "$@" --event PreToolUse --harness agy --only command-rules-guard 2>"$TMP/err"; }
OUT_CR=$(cr_run); RC_CR=$?
fp_check "3f. real command-rules-guard ask, SYG_AGY_ASK unset -> deny" deny "$RC_CR" "$OUT_CR"
OUT_CRA=$(cr_run SYG_AGY_ASK=ask); RC_CRA=$?
fp_check "3g. real command-rules-guard ask, SYG_AGY_ASK=ask -> force_ask" force_ask "$RC_CRA" "$OUT_CRA"

# --- 4a. edit_file (single Target/Replacement -> Edit) ------------------------
REC="$TMP/rec-edit.json"
OUT=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c4","cwd":"'"$TMP/proj"'","toolCall":{"id":"id4a","name":"edit_file","args":{"Path":"/tmp/foo.txt","Target":"old","Replacement":"new"}}}' \
  | run_stub RECORD_FILE="$REC" --event PreToolUse --harness agy --only stub-record 2>"$TMP/err")
RC=$?
if [ "$RC" -eq 0 ] && [ -f "$REC" ] \
  && jq -e '.tool_name == "Edit" and .tool_use_id == "id4a" and .tool_input.file_path == "/tmp/foo.txt" and .tool_input.old_string == "old" and .tool_input.new_string == "new"' "$REC" >/dev/null 2>&1; then
  pass_msg "4a. edit_file single -> Edit with file_path/old_string/new_string"
else
  fail_msg "4a. edit_file single (rc=$RC out='$OUT' rec='$(cat "$REC" 2>/dev/null || true)')"
fi

# --- 4b. edit_file (Edits[] -> MultiEdit) -------------------------------------
REC="$TMP/rec-multiedit.json"
OUT=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c4","cwd":"'"$TMP/proj"'","toolCall":{"id":"id4b","name":"edit_file","args":{"Path":"/tmp/bar.txt","Edits":[{"Target":"a","Replacement":"b"},{"Target":"c","Replacement":"d"}]}}}' \
  | run_stub RECORD_FILE="$REC" --event PreToolUse --harness agy --only stub-record 2>"$TMP/err")
RC=$?
if [ "$RC" -eq 0 ] && [ -f "$REC" ] \
  && jq -e '.tool_name == "MultiEdit" and .tool_input.file_path == "/tmp/bar.txt" and (.tool_input.edits | length) == 2 and .tool_input.edits[0].old_string == "a" and .tool_input.edits[1].new_string == "d"' "$REC" >/dev/null 2>&1; then
  pass_msg "4b. edit_file Edits[] -> MultiEdit with edits[]"
else
  fail_msg "4b. edit_file MultiEdit (rc=$RC out='$OUT' rec='$(cat "$REC" 2>/dev/null || true)')"
fi

# --- 4c. write_file (Path/Content and TargetFile/CodeContent -> Write) --------
REC="$TMP/rec-write1.json"
OUT=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c4","cwd":"'"$TMP/proj"'","toolCall":{"name":"write_file","args":{"Path":"/tmp/w1.txt","Content":"hello"}}}' \
  | run_stub RECORD_FILE="$REC" --event PreToolUse --harness agy --only stub-record 2>"$TMP/err")
RC=$?
REC2="$TMP/rec-write2.json"
OUT2=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c4","cwd":"'"$TMP/proj"'","toolCall":{"name":"write_file","args":{"TargetFile":"/tmp/w2.txt","CodeContent":"world"}}}' \
  | run_stub RECORD_FILE="$REC2" --event PreToolUse --harness agy --only stub-record 2>"$TMP/err")
RC2=$?
if [ "$RC" -eq 0 ] && [ "$RC2" -eq 0 ] && [ -f "$REC" ] && [ -f "$REC2" ] \
  && jq -e '.tool_name == "Write" and .tool_input.file_path == "/tmp/w1.txt" and .tool_input.content == "hello"' "$REC" >/dev/null 2>&1 \
  && jq -e '.tool_name == "Write" and .tool_input.file_path == "/tmp/w2.txt" and .tool_input.content == "world"' "$REC2" >/dev/null 2>&1; then
  pass_msg "4c. write_file -> Write (Path/Content and TargetFile/CodeContent)"
else
  fail_msg "4c. write_file (rc=$RC/$RC2 rec1='$(cat "$REC" 2>/dev/null || true)' rec2='$(cat "$REC2" 2>/dev/null || true)')"
fi

# --- 4d. read_file -> Read and unknown tool passthrough -----------------------
REC="$TMP/rec-read.json"
OUT=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c4","cwd":"'"$TMP/proj"'","toolCall":{"name":"read_file","args":{"Path":"/tmp/r.txt"}}}' \
  | run_stub RECORD_FILE="$REC" --event PreToolUse --harness agy --only stub-record 2>"$TMP/err")
RC=$?
REC2="$TMP/rec-other.json"
OUT2=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c4","cwd":"'"$TMP/proj"'","toolCall":{"name":"custom_tool","args":{"k":"v"}}}' \
  | run_stub RECORD_FILE="$REC2" --event PreToolUse --harness agy --only stub-record 2>"$TMP/err")
RC2=$?
if [ "$RC" -eq 0 ] && [ "$RC2" -eq 0 ] && [ -f "$REC" ] && [ -f "$REC2" ] \
  && jq -e '.tool_name == "Read" and .tool_input.file_path == "/tmp/r.txt"' "$REC" >/dev/null 2>&1 \
  && jq -e '.tool_name == "custom_tool" and .tool_input.k == "v"' "$REC2" >/dev/null 2>&1; then
  pass_msg "4d. read_file -> Read and unknown tool passthrough"
else
  fail_msg "4d. read_file/passthrough (rc=$RC/$RC2)"
fi

# --- 5. ask_question with string options[] normalized to {"label": s} ---------
REC="$TMP/rec-ask.json"
OUT=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c5","cwd":"'"$TMP/proj"'","toolCall":{"name":"ask_question","args":{"questions":[{"header":"Choice","question":"Which step?","options":["Run the command above",{"label":"Skip","description":"Do nothing"}]}]}}}' \
  | run_stub RECORD_FILE="$REC" --event PreToolUse --harness agy --only stub-record 2>"$TMP/err")
RC=$?
if [ "$RC" -eq 0 ] && [ -f "$REC" ] \
  && jq -e '.tool_name == "AskUserQuestion" and .tool_input.questions[0].header == "Choice" and .tool_input.questions[0].options[0] == {"label":"Run the command above"} and .tool_input.questions[0].options[1].description == "Do nothing"' "$REC" >/dev/null 2>&1; then
  pass_msg "5. ask_question string options[] normalized to {label: s}, dict options preserved"
else
  fail_msg "5. ask_question normalization (rc=$RC rec='$(cat "$REC" 2>/dev/null || true)')"
fi

# --- 6. invoke_subagent -> Agent & send_message -> SendMessage ----------------
REC="$TMP/rec-agent.json"
OUT=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c6","cwd":"'"$TMP/proj"'","toolCall":{"name":"invoke_subagent","args":{"Prompt":"do work","TypeName":"implementer","Role":"coder","Model":"model-x","Workspace":"branch"}}}' \
  | run_stub RECORD_FILE="$REC" --event PreToolUse --harness agy --only stub-record 2>"$TMP/err")
RC=$?
REC2="$TMP/rec-send.json"
OUT2=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c6","cwd":"'"$TMP/proj"'","toolCall":{"name":"send_message","args":{"Recipient":"agent-2","Message":"done"}}}' \
  | run_stub RECORD_FILE="$REC2" --event PreToolUse --harness agy --only stub-record 2>"$TMP/err")
RC2=$?
if [ "$RC" -eq 0 ] && [ "$RC2" -eq 0 ] && [ -f "$REC" ] && [ -f "$REC2" ] \
  && jq -e '.tool_name == "Agent" and .tool_input.prompt == "do work" and .tool_input.subagent_type == "implementer" and .tool_input.description == "coder" and .tool_input.model == "model-x" and .tool_input.isolation == "worktree"' "$REC" >/dev/null 2>&1 \
  && jq -e '.tool_name == "SendMessage" and .tool_input.to == "agent-2" and .tool_input.message == "done"' "$REC2" >/dev/null 2>&1; then
  pass_msg "6. invoke_subagent -> Agent (isolation=worktree) & send_message -> SendMessage"
else
  fail_msg "6. invoke_subagent/send_message (rc=$RC/$RC2 rec1='$(cat "$REC" 2>/dev/null || true)' rec2='$(cat "$REC2" 2>/dev/null || true)')"
fi

# --- 7. cwd chdir + CLAUDE_PROJECT_DIR propagation (+ workspacePaths fallback)
ENV_OUT="$TMP/rec-env1.txt"
OUT=$(cd "$TMP/proj" && printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c7","cwd":"'"$TMP/work-a"'","toolCall":{"name":"run_command","args":{"CommandLine":"true"}}}' \
  | run_stub RECORD_ENV="$ENV_OUT" --event PreToolUse --harness agy --only stub-record 2>"$TMP/err")
RC=$?
ENV_OUT2="$TMP/rec-env2.txt"
OUT2=$(cd "$TMP/proj" && printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c7","workspacePaths":["'"$TMP/work-b"'"],"toolCall":{"name":"run_command","args":{"CommandLine":"true"}}}' \
  | run_stub RECORD_ENV="$ENV_OUT2" --event PreToolUse --harness agy --only stub-record 2>"$TMP/err")
RC2=$?
if [ "$RC" -eq 0 ] && [ "$RC2" -eq 0 ] && [ -f "$ENV_OUT" ] && [ -f "$ENV_OUT2" ] \
  && grep -qxF "PWD=$TMP/work-a" "$ENV_OUT" \
  && grep -qxF "CLAUDE_PROJECT_DIR=$TMP/work-a" "$ENV_OUT" \
  && grep -qxF "PWD=$TMP/work-b" "$ENV_OUT2" \
  && grep -qxF "CLAUDE_PROJECT_DIR=$TMP/work-b" "$ENV_OUT2"; then
  pass_msg "7. cwd + workspacePaths chdir and CLAUDE_PROJECT_DIR propagation"
else
  fail_msg "7. cwd propagation (rc=$RC/$RC2 env1='$(cat "$ENV_OUT" 2>/dev/null || true)' env2='$(cat "$ENV_OUT2" 2>/dev/null || true)')"
fi

# --- 8a. fail-closed hook crash (onFailure: block) -> rc 0 + deny JSON --------
OUT=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c8","cwd":"'"$TMP/proj"'","toolCall":{"name":"run_command","args":{"CommandLine":"x"}}}' \
  | run_stub --event PreToolUse --harness agy --only stub-fc-crash 2>"$TMP/err")
RC=$?
REASON=$(printf '%s' "$OUT" | jq -r '.reason // ""' 2>/dev/null)
if [ "$RC" -eq 0 ] \
  && [ "$(printf '%s' "$OUT" | jq -r '.decision // ""' 2>/dev/null)" = "deny" ] \
  && grep -q "fail-closed hook 'stub-fc-crash' failed" <<<"$REASON"; then
  pass_msg "8a. fail-closed crash -> rc 0 + decision=deny (never fails open)"
else
  fail_msg "8a. fail-closed crash (rc=$RC out='$OUT' err='$(cat "$TMP/err")')"
fi

# --- 8b. fail-closed hook timeout (onFailure: block) -> rc 0 + deny JSON ------
OUT=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c8","cwd":"'"$TMP/proj"'","toolCall":{"name":"run_command","args":{"CommandLine":"x"}}}' \
  | run_stub SYG_EVENT_HOOK_TIMEOUT=1 --event PreToolUse --harness agy --only stub-fc-timeout 2>"$TMP/err")
RC=$?
REASON=$(printf '%s' "$OUT" | jq -r '.reason // ""' 2>/dev/null)
if [ "$RC" -eq 0 ] \
  && [ "$(printf '%s' "$OUT" | jq -r '.decision // ""' 2>/dev/null)" = "deny" ] \
  && grep -q "fail-closed hook 'stub-fc-timeout' timed out" <<<"$REASON"; then
  pass_msg "8b. fail-closed timeout -> rc 0 + decision=deny (never fails open)"
else
  fail_msg "8b. fail-closed timeout (rc=$RC out='$OUT' err='$(cat "$TMP/err")')"
fi

# --- 9a. SessionStart -> injectSteps[0].systemMessage.systemMessage -----------
REC="$TMP/rec-ss.json"
OUT=$(printf '%s' '{"hookEventName":"SessionStart","conversationId":"c9","cwd":"'"$TMP/proj"'"}' \
  | run_stub RECORD_FILE="$REC" --event SessionStart --harness agy --only stub-session-ctx 2>"$TMP/err")
RC=$?
INJ=$(printf '%s' "$OUT" | jq -r '.injectSteps[0].systemMessage.systemMessage // ""' 2>/dev/null)
if [ "$RC" -eq 0 ] && [ -f "$REC" ] \
  && jq -e '.source == "startup" and .hook_event_name == "SessionStart"' "$REC" >/dev/null 2>&1 \
  && grep -q "ctx-line" <<<"$INJ" \
  && grep -q "sys-banner" <<<"$INJ"; then
  pass_msg "9a. SessionStart -> injectSteps[0].systemMessage.systemMessage + source=startup"
else
  fail_msg "9a. SessionStart (rc=$RC out='$OUT' rec='$(cat "$REC" 2>/dev/null || true)')"
fi

# --- 9b. SessionStart silent -> {} --------------------------------------------
OUT=$(printf '%s' '{"hookEventName":"SessionStart","conversationId":"c9","cwd":"'"$TMP/proj"'"}' \
  | run_stub --event SessionStart --harness agy --only stub-session-silent 2>"$TMP/err")
RC=$?
if [ "$RC" -eq 0 ] && [ "$(printf '%s' "$OUT" | jq -c '.' 2>/dev/null)" = "{}" ]; then
  pass_msg "9b. SessionStart silent -> {}"
else
  fail_msg "9b. SessionStart silent (rc=$RC out='$OUT')"
fi

# --- 9c. PreInvocation -> UserPromptSubmit -> injectSteps ---------------------
OUT=$(printf '%s' '{"hookEventName":"PreInvocation","conversationId":"c9","cwd":"'"$TMP/proj"'","lastUserInput":"hello world"}' \
  | run_stub --harness agy --only stub-prompt 2>"$TMP/err")
RC=$?
if [ "$RC" -eq 0 ] \
  && [ "$(printf '%s' "$OUT" | jq -r '.injectSteps[0].systemMessage.systemMessage // ""' 2>/dev/null)" = "prompt-ctx:hello world" ]; then
  pass_msg "9c. PreInvocation -> UserPromptSubmit with lastUserInput -> injectSteps"
else
  fail_msg "9c. PreInvocation (rc=$RC out='$OUT' err='$(cat "$TMP/err")')"
fi

# --- 10. PostToolUse with non-empty error -> inferred PostToolUseFailure ------
PF="$TMP/post-fail.json"
PO="$TMP/post-ok1.json"
OUT=$(printf '%s' '{"hookEventName":"PostToolUse","conversationId":"c10","cwd":"'"$TMP/proj"'","error":"exit status 1","toolCall":{"id":"id10","name":"run_command","args":{"CommandLine":"false"}}}' \
  | run_stub POST_FAIL_FILE="$PF" POST_OK_FILE="$PO" --harness agy 2>"$TMP/err")
RC=$?
if [ "$RC" -eq 0 ] \
  && [ "$(printf '%s' "$OUT" | jq -c '.' 2>/dev/null)" = "{}" ] \
  && [ -f "$PF" ] && [ ! -e "$PO" ] \
  && jq -e '.hook_event_name == "PostToolUseFailure" and .error == "exit status 1" and .is_interrupt == false and .tool_name == "Bash" and .tool_input.command == "false"' "$PF" >/dev/null 2>&1; then
  pass_msg "10. PostToolUse with error -> inferred PostToolUseFailure + emits {}"
else
  fail_msg "10. PostToolUse with error (rc=$RC out='$OUT' pf='$(cat "$PF" 2>/dev/null || true)' po_exists=$([ -e "$PO" ] && echo 1 || echo 0))"
fi

# --- 11. PostToolUse without error -> PostToolUse only, not Failure -----------
PF2="$TMP/post-fail2.json"
PO2="$TMP/post-ok2.json"
OUT=$(printf '%s' '{"hookEventName":"PostToolUse","conversationId":"c11","cwd":"'"$TMP/proj"'","toolCall":{"id":"id11","name":"run_command","args":{"CommandLine":"true"}}}' \
  | run_stub POST_FAIL_FILE="$PF2" POST_OK_FILE="$PO2" --harness agy 2>"$TMP/err")
RC=$?
if [ "$RC" -eq 0 ] \
  && [ "$(printf '%s' "$OUT" | jq -c '.' 2>/dev/null)" = "{}" ] \
  && [ -f "$PO2" ] && [ ! -e "$PF2" ] \
  && jq -e '.hook_event_name == "PostToolUse" and .tool_name == "Bash"' "$PO2" >/dev/null 2>&1; then
  pass_msg "11. PostToolUse without error -> runs PostToolUse, skips PostToolUseFailure"
else
  fail_msg "11. PostToolUse without error (rc=$RC out='$OUT' po_exists=$([ -e "$PO2" ] && echo 1 || echo 0) pf_exists=$([ -e "$PF2" ] && echo 1 || echo 0))"
fi

# --- 12a. Stop blocking -> rc 0 + continue + stop_hook_active=false -----------
REC="$TMP/rec-stop1.json"
OUT=$(printf '%s' '{"hookEventName":"Stop","conversationId":"c12","cwd":"'"$TMP/proj"'","continuationActive":false,"executionNum":0}' \
  | run_stub RECORD_FILE="$REC" STOP_BLOCK=1 --event Stop --harness agy --only stub-stop-block 2>"$TMP/err")
RC=$?
if [ "$RC" -eq 0 ] && [ -f "$REC" ] \
  && [ "$(printf '%s' "$OUT" | jq -r '.decision // ""' 2>/dev/null)" = "continue" ] \
  && [ "$(printf '%s' "$OUT" | jq -r '.reason // ""' 2>/dev/null)" = "finish pending checks" ] \
  && jq -e '.stop_hook_active == false' "$REC" >/dev/null 2>&1; then
  pass_msg "12a. Stop block -> rc 0 + decision=continue + stop_hook_active=false"
else
  fail_msg "12a. Stop block (rc=$RC out='$OUT' rec='$(cat "$REC" 2>/dev/null || true)')"
fi

# --- 12b. Stop clean + continuationActive/executionNum -> stop_hook_active=true
REC="$TMP/rec-stop2.json"
OUT=$(printf '%s' '{"hookEventName":"Stop","conversationId":"c12","cwd":"'"$TMP/proj"'","executionNum":2}' \
  | run_stub RECORD_FILE="$REC" STOP_BLOCK=0 --event Stop --harness agy --only stub-stop-block 2>"$TMP/err")
RC=$?
if [ "$RC" -eq 0 ] && [ -f "$REC" ] \
  && [ "$(printf '%s' "$OUT" | jq -c '.' 2>/dev/null)" = "{}" ] \
  && jq -e '.stop_hook_active == true' "$REC" >/dev/null 2>&1; then
  pass_msg "12b. Stop clean -> rc 0 + {} + executionNum=2 sets stop_hook_active=true"
else
  fail_msg "12b. Stop clean (rc=$RC out='$OUT' rec='$(cat "$REC" 2>/dev/null || true)')"
fi

# --- 13a. --only and --exclude in claude mode ---------------------------------
FLOG="$TMP/filter-claude.log"
: >"$FLOG"
printf '%s' '{"tool_name":"Read","tool_input":{"file_path":"/tmp/x"}}' \
  | run_stub FILTER_LOG="$FLOG" --event PreToolUse --only " stub-only-a , stub-only-b , stub-only-c " --exclude stub-only-b >/dev/null 2>"$TMP/err"
RC=$?
GOT=$(sort "$FLOG" | tr '\n' ',')
if [ "$RC" -eq 0 ] && [ "$GOT" = "ran-a,ran-c," ]; then
  pass_msg "13a. --only + --exclude filtering in claude mode (whitespace trimmed)"
else
  fail_msg "13a. claude filter (rc=$RC got='$GOT' err='$(cat "$TMP/err")')"
fi

# --- 13b. --only= and --exclude= in agy mode + empty selection emits allow ----
FLOG="$TMP/filter-agy.log"
: >"$FLOG"
OUT=$(printf '%s' '{"hookEventName":"PreToolUse","cwd":"'"$TMP/proj"'","toolCall":{"name":"read_file","args":{"Path":"/tmp/x"}}}' \
  | run_stub FILTER_LOG="$FLOG" --event=PreToolUse --harness=agy --only=stub-only-b,stub-only-c --exclude=stub-only-c 2>"$TMP/err")
RC=$?
GOT=$(tr '\n' ',' <"$FLOG")
OUT_EMPTY=$(printf '%s' '{"hookEventName":"PreToolUse","cwd":"'"$TMP/proj"'","toolCall":{"name":"read_file","args":{"Path":"/tmp/x"}}}' \
  | run_stub --event PreToolUse --harness agy --only nonexistent-hook 2>"$TMP/err")
RC_EMPTY=$?
if [ "$RC" -eq 0 ] && [ "$GOT" = "ran-b," ] \
  && [ "$(printf '%s' "$OUT" | jq -r '.decision // ""' 2>/dev/null)" = "allow" ] \
  && [ "$RC_EMPTY" -eq 0 ] \
  && [ "$(printf '%s' "$OUT_EMPTY" | jq -r '.decision // ""' 2>/dev/null)" = "allow" ]; then
  pass_msg "13b. --only=/--exclude= in agy mode + empty selection emits allow"
else
  fail_msg "13b. agy filter (rc=$RC got='$GOT' out='$OUT' rc_empty=$RC_EMPTY out_empty='$OUT_EMPTY')"
fi

# --- 13c. unknown option and invalid --harness exit 2 -------------------------
printf '{}' | run_stub --bogus >/dev/null 2>"$TMP/err1"
RC1=$?
printf '{}' | run_stub --event PreToolUse --harness bogus >/dev/null 2>"$TMP/err2"
RC2=$?
if [ "$RC1" -eq 2 ] && [ "$RC2" -eq 2 ] && [ -s "$TMP/err1" ] && [ -s "$TMP/err2" ]; then
  pass_msg "13c. unknown option and invalid --harness exit 2 with stderr error"
else
  fail_msg "13c. bad flags (rc1=$RC1 rc2=$RC2)"
fi

# --- 14. malformed stdin JSON in agy mode -> rc 0 + valid JSON ----------------
OUT1=$(printf '{not-json' | run_stub --event PreToolUse --harness agy 2>"$TMP/err1")
RC1=$?
OUT2=$(printf '[]' | run_stub --event Stop --harness agy 2>"$TMP/err2")
RC2=$?
if [ "$RC1" -eq 0 ] && [ "$(printf '%s' "$OUT1" | jq -r '.decision // ""' 2>/dev/null)" = "allow" ] \
  && [ "$RC2" -eq 0 ] && [ "$(printf '%s' "$OUT2" | jq -c '.' 2>/dev/null)" = "{}" ]; then
  pass_msg "14. malformed/non-object stdin JSON in agy mode -> rc 0 + valid JSON"
else
  fail_msg "14. malformed stdin (rc1=$RC1 out1='$OUT1' rc2=$RC2 out2='$OUT2')"
fi

# --- 15a. real plugin integration: env-print-guard via run_command ------------
OUT_DENY=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"real1","cwd":"'"$TMP/proj"'","toolCall":{"id":"r1","name":"run_command","args":{"CommandLine":"env"}}}' \
  | run_real --event PreToolUse --harness agy --only env-print-guard 2>"$TMP/err")
RC_DENY=$?
OUT_ALLOW=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"real1","cwd":"'"$TMP/proj"'","toolCall":{"id":"r2","name":"run_command","args":{"CommandLine":"echo hello"}}}' \
  | run_real --event PreToolUse --harness agy --only env-print-guard 2>"$TMP/err")
RC_ALLOW=$?
if [ "$RC_DENY" -eq 0 ] && [ "$(printf '%s' "$OUT_DENY" | jq -r '.decision // ""' 2>/dev/null)" = "deny" ] \
  && [ "$RC_ALLOW" -eq 0 ] && [ "$(printf '%s' "$OUT_ALLOW" | jq -r '.decision // ""' 2>/dev/null)" = "allow" ]; then
  pass_msg "15a. real env-print-guard via agy run_command (env->deny, echo->allow)"
else
  fail_msg "15a. real env-print-guard (rc_deny=$RC_DENY out_deny='$OUT_DENY' rc_allow=$RC_ALLOW out_allow='$OUT_ALLOW')"
fi

# --- 15b. real plugin integration: clock-stamp-guard via edit_file ------------
printf '%s\n' "$TMP/proj/*.md" >"$TMP/clock-paths"
printf '## Log\nold line\n' >"$TMP/proj/notes.md"
OUT_CS=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"real2","cwd":"'"$TMP/proj"'","toolCall":{"id":"r3","name":"edit_file","args":{"Path":"'"$TMP/proj/notes.md"'","Target":"old line","Replacement":"- 11-02 23:3x guessed"}}}' \
  | run_real SYG_CLOCK_STAMP_PATHS_FILE="$TMP/clock-paths" --event PreToolUse --harness agy --only clock-stamp-guard 2>"$TMP/err")
RC_CS=$?
if [ "$RC_CS" -eq 0 ] && [ "$(printf '%s' "$OUT_CS" | jq -r '.decision // ""' 2>/dev/null)" = "deny" ]; then
  pass_msg "15b. real clock-stamp-guard denies placeholder stamp via agy edit_file"
else
  fail_msg "15b. real clock-stamp-guard (rc=$RC_CS out='$OUT_CS' err='$(cat "$TMP/err")')"
fi

# --- 15c. real plugin integration: ask-pretext-guard via ask_question ---------
OUT_ASK=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"real3","cwd":"'"$TMP/proj"'","toolCall":{"id":"r4","name":"ask_question","args":{"questions":[{"header":"Action","question":"Which option?","options":["Run the command above","Skip"]}]}}}' \
  | run_real --event PreToolUse --harness agy --only ask-pretext-guard 2>"$TMP/err")
RC_ASK=$?
if [ "$RC_ASK" -eq 0 ] && [ "$(printf '%s' "$OUT_ASK" | jq -r '.decision // ""' 2>/dev/null)" = "deny" ]; then
  pass_msg "15c. real ask-pretext-guard denies pretext in bare string option via agy ask_question"
else
  fail_msg "15c. real ask-pretext-guard (rc=$RC_ASK out='$OUT_ASK' err='$(cat "$TMP/err")')"
fi

# --- 15d. no __pycache__ written inside plugin checkout -----------------------
PYC_FOUND=$(find "$TMP/plugin" -name '*.pyc' 2>/dev/null)
if [ -z "$PYC_FOUND" ]; then
  pass_msg "15d. zero .pyc files created inside plugin tree"
else
  fail_msg "15d. unexpected .pyc files inside plugin tree: $PYC_FOUND"
fi

# --- 16a. multi-hook precedence: deny wins over ask ---------------------------
OUT=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c16","cwd":"'"$TMP/proj"'","toolCall":{"id":"id16a","name":"run_command","args":{"CommandLine":"both-cmd"}}}' \
  | run_stub --event PreToolUse --harness agy --only stub-bash-ask,stub-bash-deny 2>"$TMP/err")
RC=$?
REASON=$(printf '%s' "$OUT" | jq -r '.reason // ""' 2>/dev/null)
if [ "$RC" -eq 0 ] \
  && [ "$(printf '%s' "$OUT" | jq -r '.decision // ""' 2>/dev/null)" = "deny" ] \
  && grep -q "denied both-cmd by stub" <<<"$REASON"; then
  pass_msg "16a. multi-hook precedence: deny wins over ask"
else
  fail_msg "16a. multi-hook precedence (rc=$RC out='$OUT' err='$(cat "$TMP/err")')"
fi

# --- 16b. explicit --event PreInvocation & --event PostToolUse normalize ------
OUT_PI=$(printf '%s' '{"conversationId":"c16b","cwd":"'"$TMP/proj"'","lastUserInput":"explicit pre"}' \
  | run_stub --event PreInvocation --harness agy --only stub-prompt 2>"$TMP/err")
RC_PI=$?
PF3="$TMP/post-fail3.json"
PO3="$TMP/post-ok3.json"
OUT_PT=$(printf '%s' '{"conversationId":"c16b","cwd":"'"$TMP/proj"'","error":"explicit boom","toolCall":{"id":"id16b","name":"run_command","args":{"CommandLine":"false"}}}' \
  | run_stub POST_FAIL_FILE="$PF3" POST_OK_FILE="$PO3" --event PostToolUse --harness agy 2>"$TMP/err")
RC_PT=$?
if [ "$RC_PI" -eq 0 ] \
  && [ "$(printf '%s' "$OUT_PI" | jq -r '.injectSteps[0].systemMessage.systemMessage // ""' 2>/dev/null)" = "prompt-ctx:explicit pre" ] \
  && [ "$RC_PT" -eq 0 ] \
  && [ "$(printf '%s' "$OUT_PT" | jq -c '.' 2>/dev/null)" = "{}" ] \
  && [ -f "$PF3" ] && [ ! -e "$PO3" ] \
  && jq -e '.hook_event_name == "PostToolUseFailure" and .error == "explicit boom"' "$PF3" >/dev/null 2>&1; then
  pass_msg "16b. explicit --event PreInvocation and --event PostToolUse (with error) normalize"
else
  fail_msg "16b. explicit event normalization (rc_pi=$RC_PI out_pi='$OUT_PI' rc_pt=$RC_PT out_pt='$OUT_PT' pf3='$(cat "$PF3" 2>/dev/null || true)')"
fi

# --- 16c. type safety: string "false"/empty executionNum & null Content -------
REC_S="$TMP/rec-stop-types.json"
OUT_S=$(printf '%s' '{"hookEventName":"Stop","conversationId":"c16c","cwd":"'"$TMP/proj"'","continuationActive":"false","executionNum":""}' \
  | run_stub RECORD_FILE="$REC_S" STOP_BLOCK=0 --event Stop --harness agy --only stub-stop-block 2>"$TMP/err")
RC_S=$?
REC_W="$TMP/rec-write-null.json"
OUT_W=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c16c","cwd":"'"$TMP/proj"'","toolCall":{"name":"write_file","args":{"Path":"/tmp/wn.txt","Content":null,"CodeContent":"ok"}}}' \
  | run_stub RECORD_FILE="$REC_W" --event PreToolUse --harness agy --only stub-record 2>"$TMP/err")
RC_W=$?
REC_E="$TMP/rec-edit-nondict.json"
OUT_E=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c16c","cwd":"'"$TMP/proj"'","toolCall":{"name":"edit_file","args":{"Path":"/tmp/en.txt","Target":"a","Replacement":"b","Edits":["not-a-dict"]}}}' \
  | run_stub RECORD_FILE="$REC_E" --event PreToolUse --harness agy --only stub-record 2>"$TMP/err")
RC_E=$?
if [ "$RC_S" -eq 0 ] && [ -f "$REC_S" ] \
  && [ "$(printf '%s' "$OUT_S" | jq -c '.' 2>/dev/null)" = "{}" ] \
  && jq -e '.stop_hook_active == false' "$REC_S" >/dev/null 2>&1 \
  && [ "$RC_W" -eq 0 ] && [ -f "$REC_W" ] \
  && [ "$(printf '%s' "$OUT_W" | jq -r '.decision // ""' 2>/dev/null)" = "allow" ] \
  && jq -e '.tool_name == "Write" and .tool_input.content == "ok"' "$REC_W" >/dev/null 2>&1 \
  && [ "$RC_E" -eq 0 ] && [ -f "$REC_E" ] \
  && [ "$(printf '%s' "$OUT_E" | jq -r '.decision // ""' 2>/dev/null)" = "allow" ] \
  && jq -e '.tool_name == "Edit" and .tool_input.old_string == "a"' "$REC_E" >/dev/null 2>&1; then
  pass_msg "16c. type safety: string false/empty executionNum, Content:null fallback, non-dict Edits fallback"
else
  fail_msg "16c. type safety (rc=$RC_S/$RC_W/$RC_E out='$OUT_S'|'$OUT_W'|'$OUT_E' s='$(cat "$REC_S" 2>/dev/null || true)' w='$(cat "$REC_W" 2>/dev/null || true)' e='$(cat "$REC_E" 2>/dev/null || true)')"
fi

# --- 16d. session_id resolution precedence: conversationId -> SYG_SESSION_ID -> ANTIGRAVITY_CONVERSATION_ID
REC_1="$TMP/rec-sid-1.json"
printf '%s' '{"hookEventName":"PreToolUse","conversationId":"conv-1","cwd":"'"$TMP/proj"'","toolCall":{"name":"read_file","args":{"Path":"/tmp/s1.txt"}}}' \
  | run_stub RECORD_FILE="$REC_1" SYG_SESSION_ID="syg-1" ANTIGRAVITY_CONVERSATION_ID="agy-1" --event PreToolUse --harness agy --only stub-record >/dev/null 2>"$TMP/err"
RC_1=$?
REC_2="$TMP/rec-sid-2.json"
printf '%s' '{"hookEventName":"PreToolUse","conversationId":"   ","cwd":"'"$TMP/proj"'","toolCall":{"name":"read_file","args":{"Path":"/tmp/s2.txt"}}}' \
  | run_stub RECORD_FILE="$REC_2" SYG_SESSION_ID="syg-2" ANTIGRAVITY_CONVERSATION_ID="agy-2" --event PreToolUse --harness agy --only stub-record >/dev/null 2>"$TMP/err"
RC_2=$?
REC_3="$TMP/rec-sid-3.json"
printf '%s' '{"hookEventName":"PreToolUse","cwd":"'"$TMP/proj"'","toolCall":{"name":"read_file","args":{"Path":"/tmp/s3.txt"}}}' \
  | run_stub RECORD_FILE="$REC_3" ANTIGRAVITY_CONVERSATION_ID="agy-3" --event PreToolUse --harness agy --only stub-record >/dev/null 2>"$TMP/err"
RC_3=$?
REC_4="$TMP/rec-sid-4.json"
printf '%s' '{"hookEventName":"PreToolUse","cwd":"'"$TMP/proj"'","toolCall":{"name":"read_file","args":{"Path":"/tmp/s4.txt"}}}' \
  | run_stub RECORD_FILE="$REC_4" CLAUDE_CODE_SESSION_ID="claude-ignored" --event PreToolUse --harness agy --only stub-record >/dev/null 2>"$TMP/err"
RC_4=$?
if [ "$RC_1" -eq 0 ] && [ -f "$REC_1" ] && jq -e '.session_id == "conv-1"' "$REC_1" >/dev/null 2>&1 \
  && [ "$RC_2" -eq 0 ] && [ -f "$REC_2" ] && jq -e '.session_id == "syg-2"' "$REC_2" >/dev/null 2>&1 \
  && [ "$RC_3" -eq 0 ] && [ -f "$REC_3" ] && jq -e '.session_id == "agy-3"' "$REC_3" >/dev/null 2>&1 \
  && [ "$RC_4" -eq 0 ] && [ -f "$REC_4" ] && jq -e '.session_id == ""' "$REC_4" >/dev/null 2>&1; then
  pass_msg "16d. session_id precedence: conversationId > SYG_SESSION_ID > ANTIGRAVITY_CONVERSATION_ID > empty"
else
  fail_msg "16d. session_id precedence (rc=$RC_1/$RC_2/$RC_3/$RC_4 s1='$(cat "$REC_1" 2>/dev/null || true)' s2='$(cat "$REC_2" 2>/dev/null || true)' s3='$(cat "$REC_3" 2>/dev/null || true)' s4='$(cat "$REC_4" 2>/dev/null || true)')"
fi

# --- 16d-2. env session id containing a space is rejected
REC_SP="$TMP/rec-sid-space.json"
printf '%s' '{"hookEventName":"PreToolUse","cwd":"'"$TMP/proj"'","toolCall":{"name":"read_file","args":{"Path":"/tmp/s-sp.txt"}}}' \
  | run_stub RECORD_FILE="$REC_SP" SYG_SESSION_ID="bad id with space" --event PreToolUse --harness agy --only stub-record >/dev/null 2>"$TMP/err"
RC_SP=$?
if [ "$RC_SP" -eq 0 ] && [ -f "$REC_SP" ] && jq -e '.session_id == ""' "$REC_SP" >/dev/null 2>&1; then
  pass_msg "env session id with a space is rejected"
else
  fail_msg "env session id with a space is rejected (rc=$RC_SP s='$(cat "$REC_SP" 2>/dev/null || true)')"
fi

# --- 16e. agy mode RC=0 with non-empty hook stderr forwards stderr and keeps valid allow JSON
OUT_W=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c16e","cwd":"'"$TMP/proj"'","toolCall":{"name":"read_file","args":{"Path":"/tmp/w.txt"}}}' \
  | run_stub --event PreToolUse --harness agy --only stub-warn 2>"$TMP/err16e")
RC_W=$?
if [ "$RC_W" -eq 0 ] \
  && [ "$(printf '%s' "$OUT_W" | jq -c '.' 2>/dev/null)" = '{"decision":"allow"}' ] \
  && grep -q "hook-stderr-note" "$TMP/err16e"; then
  pass_msg "16e. agy RC=0 forwards hook stderr while keeping valid allow JSON on stdout"
else
  fail_msg "16e. agy RC=0 stderr forwarding (rc=$RC_W out='$OUT_W' err='$(cat "$TMP/err16e" 2>/dev/null || true)')"
fi

# --- 16f. agy mode with omitted --event and malformed stdin JSON -> rc 0, {} stdout, diagnostic stderr
OUT_M=$(printf '{not-json' | run_stub --harness agy 2>"$TMP/err16f")
RC_M=$?
if [ "$RC_M" -eq 0 ] \
  && [ "$(printf '%s' "$OUT_M" | jq -c '.' 2>/dev/null)" = "{}" ] \
  && grep -q "agy_adapter: invalid JSON input" "$TMP/err16f"; then
  pass_msg "16f. agy omitted --event + malformed stdin -> rc 0, {} stdout, diagnostic stderr"
else
  fail_msg "16f. agy omitted --event malformed stdin (rc=$RC_M out='$OUT_M' err='$(cat "$TMP/err16f" 2>/dev/null || true)')"
fi


# --- 17. tool mapping (manage_task, TASK-420 AC#4; ask metadata) and a non-ask PreToolUse never converts
ADAPTER="$REAL_HOOKS/lib/agy_adapter.py"
mt_row() { # $1 label, $2 toolCall JSON, $3 jq assertion over .payload
  local out
  out=$(printf '%s' '{"hookEventName":"PreToolUse","conversationId":"c17","cwd":"'"$TMP/proj"'","toolCall":'"$2"'}' \
    | python3 -I -B "$ADAPTER" in --event PreToolUse 2>&1)
  if printf '%s' "$out" | jq -e "$3" >/dev/null 2>&1; then
    pass_msg "17. $1"
  else
    fail_msg "17. $1 (out='$out')"
  fi
}
mt_row "manage_task kill -> TaskStop with task_id" \
  '{"name":"manage_task","args":{"Action":"kill","TaskId":"bg-9"}}' \
  '.payload.tool_name == "TaskStop" and .payload.tool_input == {"task_id":"bg-9"}'
mt_row "manage_task kill without TaskId -> TaskStop with empty task_id" \
  '{"name":"manage_task","args":{"Action":"kill"}}' \
  '.payload.tool_name == "TaskStop" and .payload.tool_input == {"task_id":""}'
mt_row "manage_task status stays raw" \
  '{"name":"manage_task","args":{"Action":"status","TaskId":"bg-9"}}' \
  '.payload.tool_name == "manage_task" and .payload.tool_input.Action == "status"'
mt_row "manage_task with no args stays raw" \
  '{"name":"manage_task"}' \
  '.payload.tool_name == "manage_task" and .payload.tool_input == {}'
mt_row "ask_question metadata dict passes through" \
  '{"name":"ask_question","args":{"questions":[],"metadata":{"source":"urgent: x"}}}' \
  '.payload.tool_input.metadata == {"source":"urgent: x"}'
mt_row "ask_question non-dict metadata leaves no key" \
  '{"name":"ask_question","args":{"questions":[],"metadata":"urgent: x"}}' \
  '.payload.tool_input | has("metadata") | not'

CONV_DIR="$TMP/conv17"
printf '%s\n' '{"step_index":0,"type":"USER_INPUT","source":"USER_EXPLICIT","content":"<USER_REQUEST>hi</USER_REQUEST>"}' >"$TMP/t17.jsonl"
RAW17='{"hookEventName":"PreToolUse","conversationId":"c17","transcriptPath":"'"$TMP/t17.jsonl"'","cwd":"'"$TMP/proj"'","toolCall":{"name":"read_file","args":{"Path":"/x"}}}'
IN17=$(printf '%s' "$RAW17" | SYG_AGY_TRANSCRIPT_DIR="$CONV_DIR" python3 -I -B "$ADAPTER" in --event PreToolUse 2>&1)
# `in` never converts; the separate `convert` step also skips a non-ask PreToolUse (default knob: Stop).
OUT17=$(jq -nc --arg raw "$RAW17" --argjson inn "$IN17" '{raw: ($raw | fromjson), payload: $inn.payload}' \
  | SYG_AGY_TRANSCRIPT_DIR="$CONV_DIR" python3 -I -B "$ADAPTER" convert --event PreToolUse 2>&1)
OUT17="{\"payload\":$OUT17}"
if [ ! -e "$CONV_DIR" ] && printf '%s' "$OUT17" | jq -e '.payload.transcript_path == "'"$TMP/t17.jsonl"'" and (.payload | has("agy_transcript_path") | not)' >/dev/null 2>&1; then
  pass_msg "17. PreToolUse keeps the raw transcript path and never creates the converted-transcript dir"
else
  fail_msg "17. PreToolUse conversion skip (out='$OUT17' dir-exists=$([ -e "$CONV_DIR" ] && echo yes || echo no))"
fi

# --- 18. an ask call converts on PreToolUse unless the knob is off (TASK-426)
RAW18='{"hookEventName":"PreToolUse","conversationId":"c18","transcriptPath":"'"$TMP/t17.jsonl"'","cwd":"'"$TMP/proj"'","toolCall":{"name":"ask_question","args":{"questions":[],"metadata":{"source":"urgent: x"}}}}'
ask_convert() { # $1 converted-copy dir, $2.. ENV=val; prints the payload after `in` + `convert`
  local dir=$1 inn
  shift
  inn=$(printf '%s' "$RAW18" | python3 -I -B "$ADAPTER" in --event PreToolUse) || return 1
  jq -nc --arg raw "$RAW18" --argjson inn "$inn" '{raw: ($raw | fromjson), payload: $inn.payload}' \
    | env -u SYG_AGY_TRANSCRIPT_EVENTS SYG_AGY_TRANSCRIPT_DIR="$dir" "$@" python3 -I -B "$ADAPTER" convert --event PreToolUse 2>&1
}
OUT18=$(ask_convert "$TMP/conv18")
if printf '%s' "$OUT18" | jq -e --arg raw "$TMP/t17.jsonl" --arg dir "$TMP/conv18/" \
  '(.transcript_path | startswith($dir)) and .agy_transcript_path == $raw' >/dev/null 2>&1; then
  pass_msg "18. PreToolUse ask_question is converted"
else
  fail_msg "18. PreToolUse ask_question conversion (out='$OUT18')"
fi
OUT18=$(ask_convert "$TMP/conv18off" SYG_AGY_TRANSCRIPT_EVENTS=off)
if [ ! -e "$TMP/conv18off" ] && printf '%s' "$OUT18" | jq -e --arg raw "$TMP/t17.jsonl" '.transcript_path == $raw' >/dev/null 2>&1; then
  pass_msg "18. SYG_AGY_TRANSCRIPT_EVENTS=off keeps an ask call unconverted"
else
  fail_msg "18. ask conversion with the knob off (out='$OUT18')"
fi

# --- 19. rootConversationId != conversationId sets payload.agent_id (TASK-633)
ag_id_row() { # $1 label, $2 raw JSON, $3 jq assertion over .payload
  local out
  out=$(printf '%s' "$2" | python3 -I -B "$ADAPTER" in --event PreToolUse 2>&1)
  if printf '%s' "$out" | jq -e "$3" >/dev/null 2>&1; then
    pass_msg "19. $1"
  else
    fail_msg "19. $1 (out='$out')"
  fi
}
ag_id_row "distinct rootConversationId sets agent_id to conversationId" \
  '{"hookEventName":"PreToolUse","conversationId":"child-1","rootConversationId":"root-1","cwd":"'"$TMP/proj"'"}' \
  '.payload.agent_id == "child-1"'
ag_id_row "matching rootConversationId omits agent_id" \
  '{"hookEventName":"PreToolUse","conversationId":"root-1","rootConversationId":"root-1","cwd":"'"$TMP/proj"'"}' \
  '.payload | has("agent_id") | not'
ag_id_row "absent rootConversationId omits agent_id" \
  '{"hookEventName":"PreToolUse","conversationId":"root-1","cwd":"'"$TMP/proj"'"}' \
  '.payload | has("agent_id") | not'
ag_id_row "empty rootConversationId omits agent_id" \
  '{"hookEventName":"PreToolUse","conversationId":"root-1","rootConversationId":"  ","cwd":"'"$TMP/proj"'"}' \
  '.payload | has("agent_id") | not'

# --- 19b. end-to-end dispatch-posture-gate exemption for agy subagent
mkdir -p "$TMP/dp-proj/src"
DP_NEW=$'line1\nline2\nline3\nline4\nline5\nline6'
dp_run() { # $1 extra top-level JSON field (or empty)
  local dp_extra=$1 body
  body=$(jq -nc --arg c "$TMP/dp-proj" --arg p "$TMP/dp-proj/src/a.txt" --arg n "$DP_NEW" \
    '{hookEventName:"PreToolUse",conversationId:"dp-child",cwd:$c,toolCall:{name:"edit_file",args:{Path:$p,Target:"old",Replacement:$n}}}')
  if [ -n "$dp_extra" ]; then
    body=$(jq -c "$dp_extra" <<<"$body")
  fi
  printf '%s' "$body" | run_real SYG_DISPATCH_SRC_RE='^src/.*\.txt$' \
    SYG_DISPATCH_ACK_FILE="$TMP/dp-ack" --event PreToolUse --harness agy --only dispatch-posture-gate 2>"$TMP/err"
}
OUT_DP1=$(dp_run ''); RC_DP1=$?
fp_check "19b. dispatch-posture-gate: no rootConversationId denies >5-line edit" deny "$RC_DP1" "$OUT_DP1"
OUT_DP2=$(dp_run '.rootConversationId = "dp-child"'); RC_DP2=$?
fp_check "19b. dispatch-posture-gate: matching rootConversationId denies >5-line edit" deny "$RC_DP2" "$OUT_DP2"
OUT_DP3=$(dp_run '.rootConversationId = "dp-root"'); RC_DP3=$?
fp_check "19b. dispatch-posture-gate: distinct rootConversationId exempts subagent edit" allow "$RC_DP3" "$OUT_DP3"

[ "$fail" -eq 0 ]
