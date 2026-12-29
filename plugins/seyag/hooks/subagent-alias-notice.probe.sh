#!/bin/bash
# Fixture check for subagent-alias-notice.sh — run after ANY edit to the hook or lib/checks/subagent-alias-notice.py.
# Feeds Agent PreToolUse payloads on stdin with the six model variables unset
# and then set per row, and pins: the context JSON (hookEventName PreToolUse,
# the alias, the real id and the variable named), silence (rc 0, empty stdout
# and stderr) for each way the notice must not fire, the once-per-caller rule
# (a second call for the same alias in one session is silent; a new session,
# a new agent id or another alias warns), the definition lookup (project,
# user, nearest folder, subfolder, the plugin's own agents), fail-open input,
# an unwritable state folder, and the SYG_DISABLE toggle through run.sh.
# Ids are invented (vendor-x/model-y, model-z[1m]); the state lives in a temp folder.
#
# Usage: hooks/subagent-alias-notice.probe.sh   (from anywhere)

set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
export SYG_CONFIG=0
unset SYG_DISABLE SYG_ENABLE SYG_PROFILE SYG_PY_CACHE_ARG

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/subagent-alias-notice.sh"
RUN="$SCRIPT_DIR/run.sh"

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT
HOME_DIR="$TMP/home"
STATE="$TMP/state"
PROJ="$TMP/proj"
mkdir -p "$HOME_DIR" "$STATE" "$PROJ/.git"

fail=0
count=0
RC=0
OUT=""
ERR=""

# payload SESSION AGENT_ID TYPE MODEL [CWD]: an Agent payload. An empty TYPE or
# MODEL omits that field; an empty AGENT_ID omits agent_id.
payload() {
  jq -cn --arg s "$1" --arg a "$2" --arg t "$3" --arg m "$4" --arg c "${5:-$PROJ}" '
    ({prompt: "fixture"}
     + (if $t == "" then {} else {subagent_type: $t} end)
     + (if $m == "" then {} else {model: $m} end)) as $ti
    | {tool_name: "Agent", tool_input: $ti, cwd: $c, session_id: $s}
    + (if $a == "" then {} else {agent_id: $a} end)'
}

# run_hook PAYLOAD [VAR=value ...]: the wrapper with the six model variables
# and CLAUDE_CONFIG_DIR and CLAUDE_PLUGIN_ROOT unset, then the given env. Sets RC, OUT, ERR.
run_hook() {
  local p=$1
  shift
  printf '%s' "$p" | env -u ANTHROPIC_DEFAULT_OPUS_MODEL -u ANTHROPIC_DEFAULT_SONNET_MODEL \
    -u ANTHROPIC_DEFAULT_HAIKU_MODEL -u ANTHROPIC_DEFAULT_FABLE_MODEL \
    -u CLAUDE_CODE_SUBAGENT_MODEL -u CLAUDE_CODE_SUBAGENT_MODEL_FORCE \
    -u CLAUDE_CONFIG_DIR -u CLAUDE_PLUGIN_ROOT \
    HOME="$HOME_DIR" XDG_STATE_HOME="$STATE" "$@" \
    bash "$HOOK" >"$TMP/out" 2>"$TMP/err"
  RC=$?
  OUT=$(cat "$TMP/out")
  ERR=$(cat "$TMP/err")
}

# context_text: the additionalContext string of OUT (empty when OUT is not the JSON shape).
context_text() {
  jq -r 'if (.hookSpecificOutput.hookEventName == "PreToolUse") then .hookSpecificOutput.additionalContext else empty end' <<<"$OUT" 2>/dev/null
}

# expect_warn LABEL NEEDLE...: rc 0, valid PreToolUse context JSON, empty stderr, each needle in the context.
expect_warn() {
  local label=$1 t text
  shift
  count=$((count + 1))
  text=$(context_text)
  local ok=1
  [ "$RC" = 0 ] || ok=0
  [ -z "$ERR" ] || ok=0
  [ -n "$text" ] || ok=0
  for t in "$@"; do
    grep -qF -- "$t" <<<"$text" || { ok=0; break; }
  done
  if [ "$ok" = 1 ]; then
    echo "PASS [$label]: warns (rc $RC)"
  else
    echo "FAIL [$label]: rc $RC stdout: $OUT stderr: $ERR"
    fail=1
  fi
}

# expect_silent LABEL: rc 0, empty stdout, empty stderr.
expect_silent() {
  count=$((count + 1))
  if [ "$RC" = 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ]; then
    echo "PASS [$1]: silent (rc 0)"
  else
    echo "FAIL [$1]: rc $RC stdout: $OUT stderr: $ERR"
    fail=1
  fi
}

FABLE=ANTHROPIC_DEFAULT_FABLE_MODEL=vendor-x/model-y
OPUS=ANTHROPIC_DEFAULT_OPUS_MODEL=vendor-x/model-y
HAIKU=ANTHROPIC_DEFAULT_HAIKU_MODEL=vendor-x/model-z

# ---- fixtures for the definition lookup (row 7) ----
# project: a file whose name differs from its frontmatter name; a subfolder file.
mkdir -p "$PROJ/.claude/agents/team"
printf '%s\n' '---' 'name: proj-agent' 'model: opus' '---' 'Body.' >"$PROJ/.claude/agents/renamed-file.md"
printf '%s\n' '---' 'name: sub-thing' 'model: fable' '---' >"$PROJ/.claude/agents/team/sub-file.md"
# user: ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/agents
mkdir -p "$HOME_DIR/.claude/agents"
printf '%s\n' '---' 'name: user-agent' 'model: "fable"' '---' >"$HOME_DIR/.claude/agents/user-file.md"
# nearest project folder wins: mono/ holds .git and an opus definition; mono/pkg/ (no .git) holds a sonnet one.
mkdir -p "$TMP/mono/.git" "$TMP/mono/.claude/agents" "$TMP/mono/pkg/.claude/agents"
printf '%s\n' '---' 'name: dup-agent' 'model: opus' '---' >"$TMP/mono/.claude/agents/dup.md"
printf '%s\n' '---' 'name: dup-agent' 'model: sonnet' '---' >"$TMP/mono/pkg/.claude/agents/dup.md"
# inherit definition (row 10)
printf '%s\n' '---' 'name: inh-agent' 'model: inherit # keeps the parent model' '---' >"$PROJ/.claude/agents/inh.md"

# ---- 1. call fable, remapped: warns with the alias, the real id and the variable ----
run_hook "$(payload s1 "" "" fable)" "$FABLE"
expect_warn "1 call fable remapped warns" "fable" "vendor-x/model-y" "ANTHROPIC_DEFAULT_FABLE_MODEL" "the call"
jq -e '.hookSpecificOutput.hookEventName == "PreToolUse"' <<<"$OUT" >/dev/null 2>&1 \
  && echo "PASS [1b output is valid JSON with hookEventName PreToolUse]" \
  || { echo "FAIL [1b output is not PreToolUse JSON]: $OUT"; fail=1; }
count=$((count + 1))

# ---- 2. the same again, same session: silent ----
run_hook "$(payload s1 "" "" fable)" "$FABLE"
expect_silent "2 same alias, same session: silent"

# ---- 3. another remapped alias, same session: warns ----
run_hook "$(payload s1 "" "" haiku)" "$FABLE" "$HAIKU"
expect_warn "3 another alias, same session: warns" "haiku" "vendor-x/model-z" "ANTHROPIC_DEFAULT_HAIKU_MODEL"

# ---- 4. same alias, new session: warns ----
run_hook "$(payload s4 "" "" fable)" "$FABLE"
expect_warn "4 same alias, new session: warns" "fable" "vendor-x/model-y"

# ---- 5. same alias, same session, with an agent_id: warns ----
run_hook "$(payload s1 a5 "" fable)" "$FABLE"
expect_warn "5 same alias, same session, with agent_id: warns" "fable" "vendor-x/model-y"

# ---- 6. eight calls at once, one session, one alias: exactly one warns ----
for i in 1 2 3 4 5 6 7 8; do
  (
    printf '%s' "$(payload s6 "" "" fable)" | env -u ANTHROPIC_DEFAULT_OPUS_MODEL \
      -u ANTHROPIC_DEFAULT_SONNET_MODEL -u ANTHROPIC_DEFAULT_HAIKU_MODEL \
      -u ANTHROPIC_DEFAULT_FABLE_MODEL -u CLAUDE_CODE_SUBAGENT_MODEL \
      -u CLAUDE_CODE_SUBAGENT_MODEL_FORCE -u CLAUDE_CONFIG_DIR -u CLAUDE_PLUGIN_ROOT \
      HOME="$HOME_DIR" XDG_STATE_HOME="$STATE" "$FABLE" \
      bash "$HOOK" >"$TMP/c6-$i.out" 2>"$TMP/c6-$i.err"
    echo $? >"$TMP/c6-$i.rc"
  ) &
done
wait
count=$((count + 1))
warned=$(grep -l additionalContext "$TMP"/c6-*.out 2>/dev/null | wc -l)
bad_rc=$(grep -L '^0$' "$TMP"/c6-*.rc 2>/dev/null | wc -l)
if [ "$warned" = 1 ] && [ "$bad_rc" = 0 ]; then
  echo "PASS [6 eight concurrent calls: exactly one warns, all rc 0]: $warned warned"
else
  echo "FAIL [6 eight concurrent calls]: warned=$warned rc-not-0=$bad_rc"
  fail=1
fi

# ---- 7. definition alias: project file (name differs from filename), user file, nearest project wins, subfolder, the plugin's own agent ----
run_hook "$(payload s7a "" proj-agent "")" "$OPUS"
expect_warn "7a project definition, filename differs from name: warns" "opus" "vendor-x/model-y" "the agent definition"
run_hook "$(payload s7b "" user-agent "")" "$FABLE"
expect_warn "7b user definition: warns" "fable" "vendor-x/model-y" "the agent definition"
run_hook "$(payload s7c "" sub-thing "")" "$FABLE"
expect_warn "7c subfolder definition: warns" "fable" "vendor-x/model-y"
run_hook "$(payload s7d "" dup-agent "" "$TMP/mono/pkg")" "$OPUS"
expect_silent "7d nearest project folder (sonnet, unmapped) wins over the parent (opus, mapped)"
run_hook "$(payload s7e "" dup-agent "" "$TMP/mono")" "$OPUS"
expect_warn "7e the parent folder alone: its opus definition warns" "opus" "vendor-x/model-y"
# fixture plugin root: its own name, its agents folder, a model that is an alias
mkdir -p "$TMP/fixture-plugin/.claude-plugin" "$TMP/fixture-plugin/agents"
printf '%s\n' '{"name": "fixture-plugin"}' >"$TMP/fixture-plugin/.claude-plugin/plugin.json"
printf '%s\n' '---' 'name: fixture-agent' 'model: opus' '---' 'Body.' >"$TMP/fixture-plugin/agents/fixture-file.md"
run_hook "$(payload s7f "" fixture-plugin:fixture-agent "")" "CLAUDE_PLUGIN_ROOT=$TMP/fixture-plugin" "$OPUS"
expect_warn "7f fixture plugin root: fixture-plugin:fixture-agent found, opus remapped: warns" "opus" "vendor-x/model-y" "the agent definition"
# the real root: only that seyag:implementer is found; all four aliases remapped
run_hook "$(payload s7g "" seyag:implementer "")" "$OPUS" "$FABLE" "$HAIKU" ANTHROPIC_DEFAULT_SONNET_MODEL=vendor-x/model-s
expect_warn "7g seyag:implementer through the real plugin root, all four aliases remapped: warns" "vendor-x/model-" "the agent definition"

# ---- 8. no alias remapped (variables unset; and set to Claude ids): silent ----
run_hook "$(payload s8 "" "" fable)"
expect_silent "8a no variable set: silent"
run_hook "$(payload s8 "" "" fable)" ANTHROPIC_DEFAULT_FABLE_MODEL=claude-x ANTHROPIC_DEFAULT_OPUS_MODEL=claude-opus-4 CLAUDE_CODE_SUBAGENT_MODEL=claude-x
expect_silent "8b Claude ids in the variables: silent"
run_hook "$(payload s8b "" "" fable)" "$FABLE"
expect_warn "8c twin: the same call with fable remapped warns" "vendor-x/model-y"

# ---- 9. Claude ids in the variable: silent; twin with an other-id opus alias warns ----
for id in 'claude-x[1m]' 'us.anthropic.claude-x-v1:0' 'anthropic/claude-x-4.5' '~anthropic/claude-x' 'claude-x@20250101' 'arn:aws:bedrock:us-east-1:111122223333:application-inference-profile/abc123'; do
  run_hook "$(payload "s9-$RANDOM" "" "" fable)" "ANTHROPIC_DEFAULT_FABLE_MODEL=$id" "$OPUS"
  expect_silent "9 Claude id '$id' in the fable variable: silent"
  run_hook "$(payload "s9-$RANDOM" "" "" opus)" "ANTHROPIC_DEFAULT_FABLE_MODEL=$id" "$OPUS"
  expect_warn "9 twin for '$id': opus remapped warns" "vendor-x/model-y"
done

# ---- 10. definition inherit with CLAUDE_CODE_SUBAGENT_MODEL remapped: silent; twin general-purpose warns ----
run_hook "$(payload s10 "" inh-agent "")" CLAUDE_CODE_SUBAGENT_MODEL=vendor-x/model-y
expect_silent "10a definition inherit, subagent variable remapped: silent"
run_hook "$(payload s10b "" general-purpose "")" CLAUDE_CODE_SUBAGENT_MODEL=vendor-x/model-y
expect_warn "10b twin: general-purpose takes the remapped variable: warns" "CLAUDE_CODE_SUBAGENT_MODEL" "vendor-x/model-y"

# ---- 11. type fork with a remapped model: silent; twin general-purpose with the same model warns ----
run_hook "$(payload s11 "" fork fable)" "$FABLE"
expect_silent "11a fork type with a remapped model: silent"
run_hook "$(payload s11b "" general-purpose fable)" "$FABLE"
expect_warn "11b twin: general-purpose with the remapped model: warns" "fable" "vendor-x/model-y"

# ---- 12. Plan, no model, subagent variable remapped, FORCE unset: silent; with FORCE 1: warns ----
run_hook "$(payload s12 "" Plan "")" CLAUDE_CODE_SUBAGENT_MODEL=vendor-x/model-y
expect_silent "12a Plan, no model, FORCE unset: silent"
run_hook "$(payload s12 "" Plan "")" CLAUDE_CODE_SUBAGENT_MODEL=vendor-x/model-y CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1
expect_warn "12b twin: Plan with FORCE 1 warns" "CLAUDE_CODE_SUBAGENT_MODEL" "vendor-x/model-y"

# ---- 13. unknown agent type, no model: silent; twin general-purpose warns ----
run_hook "$(payload s13 "" no-such-agent "")" CLAUDE_CODE_SUBAGENT_MODEL=vendor-x/model-y
expect_silent "13a unknown type, no model: silent"
run_hook "$(payload s13b "" general-purpose "")" CLAUDE_CODE_SUBAGENT_MODEL=vendor-x/model-y
expect_warn "13b twin: general-purpose with the same variable: warns" "vendor-x/model-y"

# ---- 14. CLAUDE_CODE_SUBAGENT_MODEL as an alias and as a full id, general-purpose and no subagent_type: warns ----
run_hook "$(payload s14a "" general-purpose "")" CLAUDE_CODE_SUBAGENT_MODEL=fable "$FABLE"
expect_warn "14a alias in the variable, general-purpose: warns with the alias" "fable" "vendor-x/model-y" "from CLAUDE_CODE_SUBAGENT_MODEL"
run_hook "$(payload s14b "" "" "")" CLAUDE_CODE_SUBAGENT_MODEL=fable "$FABLE"
expect_warn "14b alias in the variable, no subagent_type: warns" "fable" "vendor-x/model-y"
run_hook "$(payload s14c "" general-purpose "")" CLAUDE_CODE_SUBAGENT_MODEL=vendor-x/model-w
expect_warn "14c full other id in the variable, general-purpose: warns" "CLAUDE_CODE_SUBAGENT_MODEL" "vendor-x/model-w"
run_hook "$(payload s14d "" "" "")" CLAUDE_CODE_SUBAGENT_MODEL=vendor-x/model-w
expect_warn "14d full other id in the variable, no subagent_type: warns" "vendor-x/model-w"

# ---- 15. FORCE 1 ----
run_hook "$(payload s15a "" general-purpose fable)" CLAUDE_CODE_SUBAGENT_MODEL=claude-x CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1 "$FABLE"
expect_silent "15a FORCE 1, Claude id in the variable, remapped model in the call: silent"
run_hook "$(payload s15b "" general-purpose opus)" CLAUDE_CODE_SUBAGENT_MODEL=vendor-x/model-w CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1 "$OPUS"
expect_warn "15b FORCE 1, other id and model opus in the call: warns and says the call's model is ignored" "vendor-x/model-w" 'The model named in the call ("opus") is ignored: CLAUDE_CODE_SUBAGENT_MODEL_FORCE is on.'
run_hook "$(payload s15c "" general-purpose "")" CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1 "$OPUS"
expect_silent "15c FORCE alone, the variable unset: silent"

# ---- 16. claude-code-guide with no model and haiku remapped: warns with the built-in default ----
run_hook "$(payload s16 "" claude-code-guide "")" "$HAIKU"
expect_warn "16 claude-code-guide, no model, haiku remapped: warns" "haiku" "vendor-x/model-z" "the built-in agent's own default"

# ---- 17. broken input, each silent with rc 0 (fable remapped so the variable check passes) ----
NESTED_OPEN=$(head -c 200000 /dev/zero | tr '\0' '[')
NESTED_CLOSE=$(head -c 200000 /dev/zero | tr '\0' ']')
run_hook 'not json' "$FABLE"
expect_silent "17a not JSON: silent"
run_hook '' "$FABLE"
expect_silent "17b empty input: silent"
run_hook '[]' "$FABLE"
expect_silent "17c a list: silent"
run_hook '{"tool_name":"Agent","tool_input":"x","session_id":"s17"}' "$FABLE"
expect_silent "17d tool_input a string: silent"
run_hook '{"tool_name":"Agent","tool_input":{"model":5},"session_id":"s17"}' "$FABLE"
expect_silent "17e model a number: silent"
run_hook "{\"tool_name\":\"Agent\",\"x\":${NESTED_OPEN}${NESTED_CLOSE}}" "$FABLE"
expect_silent "17f 200,000 nested brackets: silent"
run_hook '{"tool_name":"Bash","tool_input":{"model":"fable"},"session_id":"s17"}' "$FABLE"
expect_silent "17g another tool_name: silent"
run_hook "$(payload s17h "" "" fable)" "$FABLE"
expect_warn "17h twin: a valid fable call warns" "vendor-x/model-y"

# ---- 18. state folder not writable (a file in its place): warns, rc 0 ----
printf 'not a dir' >"$TMP/state-as-file"
run_hook "$(payload s18 "" "" fable)" "XDG_STATE_HOME=$TMP/state-as-file" "$FABLE"
expect_warn "18 unwritable state folder: warns" "vendor-x/model-y"

# ---- 19. toggle through run.sh: on by default; SYG_DISABLE=subagent-alias silent ----
p19=$(payload s19 "" "" fable)
printf '%s' "$p19" | env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE \
  -u ANTHROPIC_DEFAULT_OPUS_MODEL -u ANTHROPIC_DEFAULT_SONNET_MODEL \
  -u ANTHROPIC_DEFAULT_HAIKU_MODEL -u ANTHROPIC_DEFAULT_FABLE_MODEL \
  -u CLAUDE_CODE_SUBAGENT_MODEL -u CLAUDE_CODE_SUBAGENT_MODEL_FORCE \
  -u CLAUDE_CONFIG_DIR -u CLAUDE_PLUGIN_ROOT \
  HOME="$HOME_DIR" XDG_STATE_HOME="$STATE" "$FABLE" bash "$RUN" subagent-alias-notice >"$TMP/out" 2>"$TMP/err"
RC=$?
OUT=$(cat "$TMP/out")
ERR=$(cat "$TMP/err")
expect_warn "19a on by default through run.sh: warns" "vendor-x/model-y"
printf '%s' "$(payload s19b "" "" fable)" | env -u SYG_PROFILE -u SYG_ENABLE \
  -u ANTHROPIC_DEFAULT_OPUS_MODEL -u ANTHROPIC_DEFAULT_SONNET_MODEL \
  -u ANTHROPIC_DEFAULT_HAIKU_MODEL -u ANTHROPIC_DEFAULT_FABLE_MODEL \
  -u CLAUDE_CODE_SUBAGENT_MODEL -u CLAUDE_CODE_SUBAGENT_MODEL_FORCE \
  -u CLAUDE_CONFIG_DIR -u CLAUDE_PLUGIN_ROOT \
  HOME="$HOME_DIR" XDG_STATE_HOME="$STATE" "$FABLE" SYG_DISABLE=subagent-alias bash "$RUN" subagent-alias-notice >"$TMP/out" 2>"$TMP/err"
RC=$?
OUT=$(cat "$TMP/out")
ERR=$(cat "$TMP/err")
expect_silent "19b SYG_DISABLE=subagent-alias through run.sh: silent"

# ---- 20. definition and call values: quoted model with a trailing comment; best; built-in defaults; type claude; a definition with no model; CLAUDE_CONFIG_DIR; fable[1m]; a non-Claude id in the fable variable; the wording ----
printf '%s\n' '---' 'name: quoted-agent' 'model: "fable" # note' '---' >"$PROJ/.claude/agents/quoted.md"
printf '%s\n' '---' 'name: nomodel-agent' '---' >"$PROJ/.claude/agents/nomodel.md"
mkdir -p "$TMP/cfg/agents"
printf '%s\n' '---' 'name: cfg-agent' 'model: fable' '---' >"$TMP/cfg/agents/cfg.md"
run_hook "$(payload s20a "" quoted-agent "")" "$FABLE"
expect_warn "20a quoted model with a trailing comment: warns with fable" "fable" "vendor-x/model-y" "the agent definition"
run_hook "$(payload s20b "" "" best)" "$OPUS"
expect_warn "20b best, opus remapped: warns with opus" "opus" "vendor-x/model-y" 'Shown once to each caller for "opus".'
run_hook "$(payload s20c "" web-fetch "")" "$HAIKU"
expect_warn "20c web-fetch, no model, haiku remapped: warns" "haiku" "vendor-x/model-z" "the built-in agent's own default"
run_hook "$(payload s20d "" statusline-setup "")" "$OPUS" ANTHROPIC_DEFAULT_SONNET_MODEL=vendor-x/model-s
expect_warn "20d statusline-setup, no model, sonnet remapped: warns" "sonnet" "vendor-x/model-s" "the built-in agent's own default"
run_hook "$(payload s20e "" claude "")" CLAUDE_CODE_SUBAGENT_MODEL=vendor-x/model-y
expect_warn "20e type claude, subagent variable remapped: warns" "CLAUDE_CODE_SUBAGENT_MODEL" "vendor-x/model-y"
run_hook "$(payload s20f "" nomodel-agent "")" CLAUDE_CODE_SUBAGENT_MODEL=vendor-x/model-y
expect_warn "20f definition with no model takes the subagent variable: warns" "CLAUDE_CODE_SUBAGENT_MODEL" "vendor-x/model-y"
run_hook "$(payload s20g "" cfg-agent "")" "$FABLE" CLAUDE_CONFIG_DIR="$TMP/cfg"
expect_warn "20g definition under CLAUDE_CONFIG_DIR: warns" "fable" "vendor-x/model-y" "the agent definition"
run_hook "$(payload s20h "" "" 'fable[1m]')" "$FABLE"
expect_warn "20h fable[1m] in the call: warns" "fable" "vendor-x/model-y" "the call"
run_hook "$(payload s20i "" "" fable)" "ANTHROPIC_DEFAULT_FABLE_MODEL=arn:aws:bedrock:us-east-1::foundation-model/vendor-x.model-y"
expect_warn "20i foundation-model ARN of another vendor in the fable variable: warns" "foundation-model/vendor-x.model-y"
run_hook "$(payload s20j "" general-purpose "")" CLAUDE_CODE_SUBAGENT_MODEL=vendor-x/model-y
expect_warn "20j subagent variable notice: Shown once to each caller." "Shown once to each caller."

# ---- 21. prune: a caller folder 15 days old goes when a new caller folder is made; 13 days stays; a link out of the state folder and its target stay ----
STATE_SA="$STATE/seyag/subagent-alias-notice"
mkdir -p "$STATE_SA/old-caller" "$STATE_SA/old-with-sub/sub" "$STATE_SA/recent-caller" "$TMP/outside-target"
printf 'x' >"$STATE_SA/old-caller/alias-fable"
printf 'x' >"$STATE_SA/old-with-sub/sub/keep"
printf 'x' >"$STATE_SA/recent-caller/alias-fable"
printf 'keep' >"$TMP/outside-target/keep.md"
ln -s "$TMP/outside-target" "$STATE_SA/link-caller"
python3 -c '
import os, sys, time
now = time.time()
for path, days in ((sys.argv[1], 15), (sys.argv[2], 15), (sys.argv[3], 13), (sys.argv[4], 15)):
    t = now - days * 86400
    os.utime(path, (t, t))
t = now - 15 * 86400
os.utime(sys.argv[5], (t, t), follow_symlinks=False)
' "$STATE_SA/old-caller" "$STATE_SA/old-with-sub" "$STATE_SA/recent-caller" "$TMP/outside-target" "$STATE_SA/link-caller"
run_hook "$(payload s21 "" "" fable)" "$FABLE"
expect_warn "21a new caller folder: warns" "vendor-x/model-y"
count=$((count + 1))
if [ ! -e "$STATE_SA/old-caller" ] && [ -f "$STATE_SA/old-with-sub/sub/keep" ] && [ -f "$STATE_SA/recent-caller/alias-fable" ] \
  && [ -L "$STATE_SA/link-caller" ] && [ -f "$TMP/outside-target/keep.md" ]; then
  echo "PASS [21b prune: the 15-day folder goes, the folder with a subfolder, the 13-day folder, the link and its target stay]"
else
  echo "FAIL [21b prune]: old-caller=$(ls -A "$STATE_SA" 2>/dev/null | tr '\n' ' ')"
  fail=1
fi

# ---- 22. definition budget: one 500-file budget over the project folder and the user folder ----
BP="$TMP/budget/proj"
BP2="$TMP/budget/proj2"
mkdir -p "$BP/.git" "$BP/.claude/agents" "$BP2/.git" "$BP2/.claude/agents"
for i in $(seq 1 500); do printf 'filler\n' >"$BP/.claude/agents/filler-$i.md"; done
for i in $(seq 1 10); do printf 'filler\n' >"$BP2/.claude/agents/filler-$i.md"; done
printf '%s\n' '---' 'name: budget-agent' 'model: fable' '---' >"$HOME_DIR/.claude/agents/budget-user.md"
run_hook "$(payload s22a "" budget-agent "" "$BP")" "$FABLE"
expect_silent "22a 500 files in the project folder, the definition in the user folder: silent"
run_hook "$(payload s22b "" budget-agent "" "$BP2")" "$FABLE"
expect_warn "22b twin with 10 files in the project folder: warns" "fable" "vendor-x/model-y" "the agent definition"

# ---- 23. unset HOME / XDG_STATE_HOME, empty HOME, or relative XDG_STATE_HOME: warns twice, writes nothing under cwd ----
run_no_home() { # $1=cwd $2=payload $3...=env overrides
  local d=$1 p=$2
  shift 2
  (
    cd "$d" || exit 99
    printf '%s' "$p" | env -u ANTHROPIC_DEFAULT_OPUS_MODEL -u ANTHROPIC_DEFAULT_SONNET_MODEL \
      -u ANTHROPIC_DEFAULT_HAIKU_MODEL -u ANTHROPIC_DEFAULT_FABLE_MODEL \
      -u CLAUDE_CODE_SUBAGENT_MODEL -u CLAUDE_CODE_SUBAGENT_MODEL_FORCE \
      -u CLAUDE_CONFIG_DIR -u CLAUDE_PLUGIN_ROOT \
      -u HOME -u XDG_STATE_HOME "$@" \
      bash "$HOOK" >"$TMP/out" 2>"$TMP/err"
  )
  RC=$?
  OUT=$(cat "$TMP/out")
  ERR=$(cat "$TMP/err")
}
NO_HOME_CWD="$TMP/no-home-cwd"
mkdir -p "$NO_HOME_CWD"
run_no_home "$NO_HOME_CWD" "$(payload s23a "" "" fable)" "$FABLE"
expect_warn "23a HOME and XDG_STATE_HOME unset (1st call): warns" "vendor-x/model-y"
run_no_home "$NO_HOME_CWD" "$(payload s23a "" "" fable)" "$FABLE"
expect_warn "23b HOME and XDG_STATE_HOME unset (2nd call): warns (no marker)" "vendor-x/model-y"
count=$((count + 1))
if [ -z "$(find "$NO_HOME_CWD" -mindepth 1)" ]; then
  echo "PASS [23c HOME and XDG_STATE_HOME unset: wrote nothing under cwd]"
else
  echo "FAIL [23c HOME and XDG_STATE_HOME unset: wrote under cwd]: $(find "$NO_HOME_CWD" -mindepth 1 | tr '\n' ' ')"
  fail=1
fi
run_no_home "$NO_HOME_CWD" "$(payload s23d "" "" fable)" "HOME=" "$FABLE"
expect_warn "23d HOME empty and XDG_STATE_HOME unset (1st call): warns" "vendor-x/model-y"
run_no_home "$NO_HOME_CWD" "$(payload s23d "" "" fable)" "HOME=" "$FABLE"
expect_warn "23e HOME empty and XDG_STATE_HOME unset (2nd call): warns (no marker)" "vendor-x/model-y"
count=$((count + 1))
if [ -z "$(find "$NO_HOME_CWD" -mindepth 1)" ]; then
  echo "PASS [23f HOME empty: wrote nothing under cwd]"
else
  echo "FAIL [23f HOME empty: wrote under cwd]: $(find "$NO_HOME_CWD" -mindepth 1 | tr '\n' ' ')"
  fail=1
fi
run_no_home "$NO_HOME_CWD" "$(payload s23g "" "" fable)" "XDG_STATE_HOME=rel-state" "$FABLE"
expect_warn "23g relative XDG_STATE_HOME (1st call): warns" "vendor-x/model-y"
run_no_home "$NO_HOME_CWD" "$(payload s23g "" "" fable)" "XDG_STATE_HOME=rel-state" "$FABLE"
expect_warn "23h relative XDG_STATE_HOME (2nd call): warns (no marker)" "vendor-x/model-y"
count=$((count + 1))
if [ -z "$(find "$NO_HOME_CWD" -mindepth 1)" ]; then
  echo "PASS [23i relative XDG_STATE_HOME: wrote nothing under cwd]"
else
  echo "FAIL [23i relative XDG_STATE_HOME: wrote under cwd]: $(find "$NO_HOME_CWD" -mindepth 1 | tr '\n' ' ')"
  fail=1
fi

echo "---"
echo "$count cases"
[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
