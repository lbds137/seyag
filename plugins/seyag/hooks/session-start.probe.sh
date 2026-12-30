#!/bin/bash
# Fixture check for session-start.sh. Uses a temp CLAUDE_PLUGIN_ROOT and a temp
# user rules dir (SYG_USER_RULES_DIR), so it never depends on the real ones.
#
# Usage: hooks/session-start.probe.sh   (from anywhere)

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/session-start.sh"
# shellcheck source=tests/deep-line-row.sh
. "$SCRIPT_DIR/../../../tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Hermetic: the fixtures below set the SYG_ knobs explicitly, so an ambient
# SYG_ variable must not override them.
unset SYG_STATE_DIR SYG_STATE_MAX_DAYS SYG_USER_RULES_DIR SYG_INSTALLED_PLUGINS SYG_PROFILE SYG_ENABLE SYG_DISABLE SYG_MEM_GATE_CMD SYG_LONG_JOB_CMD SYG_CROSS_REVIEW_CMD SYG_POSTURE_CMD SYG_TASK_CLAIM_CMD SYG_TASK_NEW_CMD SYG_CARRIED_LOWS_FILE SYG_COUNCIL_MCP_SERVER SYG_PICK_CMD SYG_BROAD_WALK_MOUNT_DIR SYG_SECURITY_SWEEP SYG_SECURITY_SWEEP_REPOS SYG_STABLE_PROMPT SECURITY_SWEEP_GH CLAUDE_CODE_ENTRYPOINT SYG_ROLE_HEADLESS
# The git-hooks relink acts on ${XDG_DATA_HOME}/seyag/git-hooks: a scratch one,
# so a run with the real plugin root never re-points a real install.
export XDG_DATA_HOME="$TMP/xdg"
# relink prefers the dir the GLOBAL core.hooksPath names: a scratch global
# config, so a real install is never what it rewrites.
export GIT_CONFIG_GLOBAL="$TMP/gitconfig"
: >"$GIT_CONFIG_GLOBAL"

mkdir -p "$TMP/root/rules" "$TMP/rules-linked" "$TMP/rules-empty" "$TMP/root-agy/rules"
printf '# Core\nfixture\n' > "$TMP/root/rules/core.md"
cp "$TMP/root/rules/core.md" "$TMP/rules-linked/seyag-core.md"  # same content, different path (cache copy case)
printf 'unrelated\n' > "$TMP/rules-empty/other.md"
# The agy-plugin-build tree: same root plus a plugin.json at its root.
printf '# Core\nfixture\n' > "$TMP/root-agy/rules/core.md"
printf '{}\n' > "$TMP/root-agy/plugin.json"

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; [ -n "${2:-}" ] && printf '      got: %s\n' "$2"; fail=1; }

run() { # $1 source, $2 user rules dir, $3 plugin root (default $TMP/root) → sets OUT, RC
  OUT=$(jq -nc --arg s "$1" '{session_id: "probe", source: $s}' \
    | env -u SYG_MEM_GATE_CMD -u SYG_LONG_JOB_CMD -u SYG_CROSS_REVIEW_CMD -u SYG_POSTURE_CMD -u SYG_TASK_CLAIM_CMD -u SYG_TASK_NEW_CMD -u SYG_CARRIED_LOWS_FILE -u SYG_COUNCIL_MCP_SERVER -u SYG_PICK_CMD -u SYG_BROAD_WALK_MOUNT_DIR \
      CLAUDE_PLUGIN_ROOT="${3:-$TMP/root}" SYG_USER_RULES_DIR="$2" SYG_STATE_DIR="$TMP/state" bash "$HOOK" 2>/dev/null)
  RC=$?
}
ctx() { jq -r '.hookSpecificOutput.additionalContext' <<<"$OUT" 2>/dev/null; }
valid() {
  jq -e '.hookSpecificOutput.hookEventName == "SessionStart" and (.hookSpecificOutput.additionalContext | type == "string")' \
    <<<"$OUT" >/dev/null 2>&1
}

for src in startup clear; do
  run "$src" "$TMP/rules-linked"
  # No plugin.json under $TMP/root, so the version falls back to "unknown"; with
  # rules linked, that version line is the only output.
  [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ] && ok "$src with rules linked: version line only" || bad "$src linked: expected version-only output" "$OUT"
  run "$src" "$TMP/rules-empty"
  if [ "$RC" = 0 ] && valid && [ "$(ctx | head -1)" = "seyag plugin unknown" ] && grep -q 'core rules are not loaded' <<<"$(ctx)"; then
    ok "$src without the link: version line then warning"
  else
    bad "$src without link: expected version line + warning JSON" "$OUT"
  fi
done

# A root plugin.json marks the agy-plugin-build tree: its core rule loads through
# agy's trigger, so an empty rules dir gets the version line only, no warning.
run startup "$TMP/rules-empty" "$TMP/root-agy"
[ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ] && ok "agy-built root (plugin.json at its root), no rules link: version line only" || bad "agy-built root: expected version-only output" "$OUT"

# Real repo plugin.json: the version line reads $PLUGIN_ROOT/.claude-plugin/plugin.json.
REAL_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
REAL_VERSION=$(jq -r '.version' "$REAL_ROOT/.claude-plugin/plugin.json")
OUT=$(jq -nc '{session_id: "probe", source: "startup"}' \
  | CLAUDE_PLUGIN_ROOT="$REAL_ROOT" SYG_USER_RULES_DIR="$TMP/rules-empty" SYG_STATE_DIR="$TMP/state" bash "$HOOK" 2>/dev/null)
RC=$?
if [ "$RC" = 0 ] && valid && [ "$(ctx | head -1)" = "seyag plugin $REAL_VERSION" ]; then
  ok "startup with the real PLUGIN_ROOT: version line matches the repo's plugin.json ($REAL_VERSION)"
else
  bad "startup with real PLUGIN_ROOT: expected version line $REAL_VERSION" "$OUT"
fi
case "$(ctx)" in *"seyag git hooks"*) bad "startup, not installed: a relink line appeared" "$OUT" ;;
  *) ok "startup, git hooks not installed: no relink line" ;; esac

# An installed dispatcher dir left at an older plugin root: startup relinks
# it, adds one line after the version line, and the version line stays first.
D="$TMP/xdg/seyag/git-hooks"
mkdir -p "$D"
printf 'seyag git hooks dispatcher dir (seyag-git-hooks)\n' >"$D/.seyag-git-hooks"
printf '%s\n' "$TMP/old-version" >"$D/plugin-root"
OUT=$(jq -nc '{session_id: "probe", source: "startup"}' \
  | CLAUDE_PLUGIN_ROOT="$REAL_ROOT" SYG_USER_RULES_DIR="$TMP/rules-empty" SYG_STATE_DIR="$TMP/state" bash "$HOOK" 2>/dev/null)
if [ "$(cat "$D/plugin-root")" = "$(cd "$REAL_ROOT" && pwd -P)" ] && [ -x "$D/pre-push" ] \
  && [ "$(ctx | head -1)" = "seyag plugin $REAL_VERSION" ] && grep -q '^seyag git hooks: relinked' <<<"$(ctx)"; then
  ok "startup relinks a stale dispatcher dir; the version line stays first"
else
  bad "startup relink of a stale dispatcher dir" "$OUT"
fi
OUT=$(jq -nc '{session_id: "probe", source: "startup"}' \
  | CLAUDE_PLUGIN_ROOT="$REAL_ROOT" SYG_USER_RULES_DIR="$TMP/rules-empty" SYG_STATE_DIR="$TMP/state" bash "$HOOK" 2>/dev/null)
case "$(ctx)" in *"seyag git hooks"*) bad "second startup: relink line again" "$OUT" ;;
  *) ok "second startup: the link is current, no relink line" ;; esac
# A relink that fails (a stale root in a dir it cannot write) says so in one line.
printf '%s\n' "$TMP/old-version" >"$D/plugin-root"
chmod 555 "$D"
OUT=$(jq -nc '{session_id: "probe", source: "startup"}' \
  | CLAUDE_PLUGIN_ROOT="$REAL_ROOT" SYG_USER_RULES_DIR="$TMP/rules-empty" SYG_STATE_DIR="$TMP/state" bash "$HOOK" 2>/dev/null)
RC=$?
chmod 755 "$D"
if [ "$RC" = 0 ] && [ "$(ctx | head -1)" = "seyag plugin $REAL_VERSION" ] \
  && grep -qx 'seyag git hooks: relink failed (run seyag-git-hooks status)' <<<"$(ctx)"; then
  ok "a failed relink adds one line naming status, and the hook still exits 0"
else
  bad "failed relink line" "$OUT"
fi

run compact "$TMP/rules-linked"
if [ "$RC" = 0 ] && valid && grep -q 'POST-COMPACTION RECOVERY' <<<"$(ctx)" && ! grep -q '# Core' <<<"$(ctx)"; then
  ok "compact: checklist only, core.md not injected"
else
  bad "compact: expected checklist without core.md" "$OUT"
fi

run resume "$TMP/rules-empty"
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "resume: no output" || bad "resume: expected empty output" "$OUT"

run "" "$TMP/rules-empty"
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "missing source: no output" || bad "missing source: expected empty" "$OUT"

# Components: SYG_DISABLE=rules (or a profile without `rules`) drops the checklist and
# the rules-link warning; the version line never goes. An unset env keeps both.
runenv() { # $1 source, $2 user rules dir, rest = NAME=value env → sets OUT, RC
  local src=$1 dir=$2
  shift 2
  OUT=$(jq -nc --arg s "$src" '{session_id: "probe", source: $s}' \
    | env -u SYG_MEM_GATE_CMD -u SYG_LONG_JOB_CMD -u SYG_CROSS_REVIEW_CMD -u SYG_POSTURE_CMD -u SYG_TASK_CLAIM_CMD -u SYG_TASK_NEW_CMD -u SYG_CARRIED_LOWS_FILE -u SYG_COUNCIL_MCP_SERVER -u SYG_PICK_CMD -u SYG_BROAD_WALK_MOUNT_DIR \
      CLAUDE_PLUGIN_ROOT="$TMP/root" SYG_USER_RULES_DIR="$dir" SYG_STATE_DIR="$TMP/state" "$@" bash "$HOOK" 2>/dev/null)
  RC=$?
}
runenv compact "$TMP/rules-linked" SYG_DISABLE=rules
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "SYG_DISABLE=rules, compact: no checklist, exit 0" || bad "SYG_DISABLE=rules compact: expected empty output" "$OUT"
runenv compact "$TMP/rules-linked" SYG_PROFILE=none
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "SYG_PROFILE=none, compact: no checklist" || bad "profile none compact: expected empty output" "$OUT"
runenv compact "$TMP/rules-linked" SYG_PROFILE=none SYG_ENABLE=rules
[ "$RC" = 0 ] && valid && grep -q 'POST-COMPACTION RECOVERY' <<<"$(ctx)" && ok "SYG_PROFILE=none SYG_ENABLE=rules, compact: checklist back" || bad "enable rules compact: expected the checklist" "$OUT"
# Post-compaction notice (component compact-notice, inside `rules`). compact-trigger
# writes $STATE_DIR/compact-trigger-<session_id> at PreCompact; session-start reads
# it once, only when it is fresh (15 min) and holds exactly auto or manual.
CT_HM='[0-2][0-9]:[0-5][0-9]'
CT_CHECK_L1='POST-COMPACTION RECOVERY (structural checklist — act before new work):'
CT_AUTO_L2='It was automatic: in your first reply, tell the owner in one short sentence that the session compacted.'
CT_MAN_L2="It was requested: don't announce it."
CT_SYS_RE='^This session compacted automatically at [0-2][0-9]:[0-5][0-9]\. No need to compact it again\.$'
CT_FILE="$TMP/state/compact-trigger-probe"
mkdir -p "$TMP/state"
ct_l1() { # $1 = auto | manual | (empty: trigger unknown) → regex for line 1
  printf '^This session was compacted just now \\(%s%s\\)\\. Any earlier suggestion, plan or pick to compact is done: don'\''t repeat it\\.$' "$CT_HM" "${1:+, $1}"
}
rm -f "$CT_FILE"
printf 'auto' >"$CT_FILE"
runenv compact "$TMP/rules-linked"
if [ "$RC" = 0 ] && valid && grep -qxE "$(ct_l1 auto)" <<<"$(ctx | sed -n 1p)" \
  && [ "$(ctx | sed -n 2p)" = "$CT_AUTO_L2" ] && [ "$(ctx | sed -n 3p)" = "$CT_CHECK_L1" ] \
  && grep -qxE "$CT_SYS_RE" <<<"$(jq -r '.systemMessage // empty' <<<"$OUT")" && [ ! -e "$CT_FILE" ]; then
  ok "compact, trigger auto (fresh): notice line 1, automatic line 2, systemMessage, file deleted after the read"
else
  bad "compact, trigger auto: expected notice lines 1-2, the checklist from line 3, systemMessage, file gone" "$OUT"
fi
printf 'manual' >"$CT_FILE"
runenv compact "$TMP/rules-linked"
if [ "$RC" = 0 ] && valid && grep -qxE "$(ct_l1 manual)" <<<"$(ctx | sed -n 1p)" \
  && [ "$(ctx | sed -n 2p)" = "$CT_MAN_L2" ] && [ "$(ctx | sed -n 3p)" = "$CT_CHECK_L1" ] \
  && jq -e 'has("systemMessage") | not' <<<"$OUT" >/dev/null 2>&1 && [ ! -e "$CT_FILE" ]; then
  ok "compact, trigger manual: line 1 manual, \"don't announce it\", no systemMessage"
else
  bad "compact, trigger manual: expected manual notice, no systemMessage" "$OUT"
fi
rm -f "$CT_FILE"
runenv compact "$TMP/rules-linked"
if [ "$RC" = 0 ] && valid && grep -qxE "$(ct_l1)" <<<"$(ctx | sed -n 1p)" \
  && [ "$(ctx | sed -n 2p)" = "$CT_CHECK_L1" ] && jq -e 'has("systemMessage") | not' <<<"$OUT" >/dev/null 2>&1; then
  ok "compact, no trigger file: line 1 with the time only, no line 2, no systemMessage"
else
  bad "compact, no trigger file: expected time-only line 1 and no line 2" "$OUT"
fi
printf 'auto' >"$CT_FILE"
touch -d '20 minutes ago' "$CT_FILE"
runenv compact "$TMP/rules-linked"
if [ "$RC" = 0 ] && valid && grep -qxE "$(ct_l1)" <<<"$(ctx | sed -n 1p)" \
  && [ "$(ctx | sed -n 2p)" = "$CT_CHECK_L1" ] && jq -e 'has("systemMessage") | not' <<<"$OUT" >/dev/null 2>&1; then
  ok "compact, trigger file older than 15 minutes: treated as no file"
else
  bad "compact, stale trigger file: expected the unknown-trigger notice" "$OUT"
fi
rm -f "$CT_FILE"
printf 'junk' >"$CT_FILE"
runenv compact "$TMP/rules-linked"
if [ "$RC" = 0 ] && valid && grep -qxE "$(ct_l1)" <<<"$(ctx | sed -n 1p)" \
  && [ "$(ctx | sed -n 2p)" = "$CT_CHECK_L1" ] && jq -e 'has("systemMessage") | not' <<<"$OUT" >/dev/null 2>&1; then
  ok "compact, trigger file with junk content: treated as no file"
else
  bad "compact, junk trigger file: expected the unknown-trigger notice" "$OUT"
fi
rm -f "$CT_FILE"
printf 'auto' >"$TMP/state/compact-trigger-other-session"
runenv compact "$TMP/rules-linked"
if [ "$RC" = 0 ] && valid && grep -qxE "$(ct_l1)" <<<"$(ctx | sed -n 1p)" \
  && jq -e 'has("systemMessage") | not' <<<"$OUT" >/dev/null 2>&1 \
  && [ "$(cat "$TMP/state/compact-trigger-other-session" 2>/dev/null)" = auto ]; then
  ok "compact, another session's trigger file: not used and not deleted"
else
  bad "compact, another session's trigger file: expected unknown notice and the file kept" "$OUT"
fi
rm -f "$TMP/state/compact-trigger-other-session"
printf 'auto' >"$CT_FILE"
runenv compact "$TMP/rules-linked" SYG_DISABLE=compact-notice
if [ "$RC" = 0 ] && valid && [ "$(ctx | sed -n 1p)" = "$CT_CHECK_L1" ] \
  && jq -e 'has("systemMessage") | not' <<<"$OUT" >/dev/null 2>&1; then
  ok "SYG_DISABLE=compact-notice, compact: checklist first, no systemMessage"
else
  bad "SYG_DISABLE=compact-notice: expected the checklist as line 1 and no systemMessage" "$OUT"
fi
rm -f "$CT_FILE"
printf 'auto' >"$CT_FILE"
runenv startup "$TMP/rules-linked"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ] \
  && jq -e 'has("systemMessage") | not' <<<"$OUT" >/dev/null 2>&1; then
  ok "startup with a trigger file present: no notice, no systemMessage"
else
  bad "startup with a trigger file: expected the version line alone" "$OUT"
fi
rm -f "$CT_FILE"
printf 'auto' >"$CT_FILE"
runenv compact "$TMP/rules-linked" SYG_ROLE_HEADLESS=1
if [ "$RC" = 0 ] && valid && grep -qxE "$(ct_l1 auto)" <<<"$(ctx | sed -n 1p)" \
  && [ "$(ctx | sed -n 2p)" = "$CT_CHECK_L1" ] \
  && grep -qxE "$CT_SYS_RE" <<<"$(jq -r '.systemMessage // empty' <<<"$OUT")"; then
  ok "headless auto compact: line 1 and systemMessage, no automatic line 2"
else
  bad "headless auto compact: expected line 1 and systemMessage, no line 2" "$OUT"
fi
rm -f "$CT_FILE"

runenv startup "$TMP/rules-empty" SYG_DISABLE=rules
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_DISABLE=rules, startup, link missing: version line present, warning absent"
else
  bad "SYG_DISABLE=rules startup: expected the version line alone" "$OUT"
fi
runenv startup "$TMP/rules-empty" SYG_PROFILE=guards
[ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ] && ok "SYG_PROFILE=guards, startup, link missing: version line only" || bad "profile guards startup: expected the version line alone" "$OUT"
runenv startup "$TMP/rules-empty" SYG_PROFILE=none SYG_DISABLE=session
[ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ] && ok "SYG_DISABLE=session is ignored: version line stays" || bad "disable session: version line must stay" "$OUT"
runenv startup "$TMP/rules-empty" SYG_PROFILE=bogus
[ "$RC" = 0 ] && valid && grep -q 'core rules are not loaded' <<<"$(ctx)" && ok "SYG_PROFILE=bogus behaves as full: warning present" || bad "bogus profile: expected the warning" "$OUT"

# Machine gates: SYG_MEM_GATE_CMD, SYG_LONG_JOB_CMD and SYG_CROSS_REVIEW_CMD append on
# startup/clear/compact, stay off when empty or multiline, and are not gated by the
# `rules` component.
MEM_LINE='Memory gate: run `mem-gate --ok` before launching a worker, a test suite or a fan-out (exit 0 = go).'
JOB_LINE='Long jobs (over ~10 min): run them as `long-job-run NAME -- CMD` so a low-memory reaper can'\''t kill them.'
runenv startup "$TMP/rules-linked" SYG_MEM_GATE_CMD="mem-gate --ok" SYG_LONG_JOB_CMD="long-job-run"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s\n%s' "$MEM_LINE" "$JOB_LINE")" ]; then
  ok "startup with both gate vars set: version line first, then the two lines"
else
  bad "startup with both gate vars set: expected version line + two gate lines" "$OUT"
fi
runenv compact "$TMP/rules-linked" SYG_MEM_GATE_CMD="mem-gate --ok"
if [ "$RC" = 0 ] && valid && grep -q '^POST-COMPACTION RECOVERY' <<<"$(ctx)" \
  && [ "$(ctx | tail -1)" = "$MEM_LINE" ] && ! grep -q 'Long jobs' <<<"$(ctx)"; then
  ok "compact with SYG_MEM_GATE_CMD set: checklist then the gate line"
else
  bad "compact with SYG_MEM_GATE_CMD set: expected checklist + gate line" "$OUT"
fi
runenv compact "$TMP/rules-linked" SYG_DISABLE=rules SYG_MEM_GATE_CMD="mem-gate --ok"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$MEM_LINE" ]; then
  ok "compact with SYG_DISABLE=rules and gate set: only the gate line"
else
  bad "compact with SYG_DISABLE=rules and gate set: expected only the gate line" "$OUT"
fi
NL=$'\n'
runenv startup "$TMP/rules-linked" SYG_MEM_GATE_CMD="mem-gate${NL}evil" SYG_LONG_JOB_CMD="long-job${NL}evil"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "gate values with an embedded newline: ignored (no gate line)"
else
  bad "gate values with an embedded newline: expected no gate line" "$OUT"
fi

# SYG_CROSS_REVIEW_CMD (the cross-family reviewer route) appends after the other gate lines.
XFAM_LINE='Cross-family review: run `xfam-route --for review` for the reviewer route when a local review is due (an automated PR review satisfies the gate); same-family fresh context is a labelled fallback only when that route is closed.'
runenv startup "$TMP/rules-linked" SYG_MEM_GATE_CMD="mem-gate --ok" SYG_LONG_JOB_CMD="long-job-run" SYG_CROSS_REVIEW_CMD="xfam-route --for review"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s\n%s\n%s' "$MEM_LINE" "$JOB_LINE" "$XFAM_LINE")" ]; then
  ok "startup with all three gate vars set: version line, then the MEM, JOB and XFAM lines in order"
else
  bad "startup with all three gate vars set: expected version line + three gate lines" "$OUT"
fi
runenv compact "$TMP/rules-linked" SYG_CROSS_REVIEW_CMD="xfam-route --for review"
if [ "$RC" = 0 ] && valid && grep -q '^POST-COMPACTION RECOVERY' <<<"$(ctx)" \
  && [ "$(ctx | tail -1)" = "$XFAM_LINE" ] && ! grep -q 'Memory gate\|Long jobs' <<<"$(ctx)"; then
  ok "compact with SYG_CROSS_REVIEW_CMD only: checklist then the cross-family line last"
else
  bad "compact with SYG_CROSS_REVIEW_CMD only: expected checklist + cross-family line last" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_CROSS_REVIEW_CMD="xfam-route${NL}evil"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_CROSS_REVIEW_CMD with an embedded newline: ignored (no cross-family line)"
else
  bad "SYG_CROSS_REVIEW_CMD with an embedded newline: expected no cross-family line" "$OUT"
fi
runenv compact "$TMP/rules-linked" SYG_DISABLE=rules SYG_CROSS_REVIEW_CMD="xfam-route --for review"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$XFAM_LINE" ]; then
  ok "compact with SYG_DISABLE=rules and SYG_CROSS_REVIEW_CMD set: only the cross-family line"
else
  bad "compact with SYG_DISABLE=rules and SYG_CROSS_REVIEW_CMD set: expected only the cross-family line" "$OUT"
fi

# The value is printed, never evaluated: command substitution, backticks, $VAR and quotes stay literal.
TRICKY='x $(echo PWNED) `echo PWNED2` $HOME "q"'
TRICKY_LINE='Cross-family review: run `'"$TRICKY"'` for the reviewer route when a local review is due (an automated PR review satisfies the gate); same-family fresh context is a labelled fallback only when that route is closed.'
runenv startup "$TMP/rules-linked" SYG_CROSS_REVIEW_CMD="$TRICKY"
if [ "$RC" = 0 ] && valid && [ "$(ctx | tail -1)" = "$TRICKY_LINE" ] && ! grep -qxE 'PWNED|PWNED2' <<<"$(ctx)"; then
  ok "SYG_CROSS_REVIEW_CMD with substitution, backticks, \$VAR and quotes: printed literally, never evaluated"
else
  bad "SYG_CROSS_REVIEW_CMD printed-literal case: expected the literal value in the line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_CROSS_REVIEW_CMD=""
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_CROSS_REVIEW_CMD set to empty: no cross-family line"
else
  bad "SYG_CROSS_REVIEW_CMD empty: expected version line only" "$OUT"
fi

# CR and whitespace-only values skip like POSTURE/TASK_*/PICK for the three
# _syg_driver-gated lines too (the class sweep); one row per var on clear.
for _dvar in SYG_MEM_GATE_CMD SYG_LONG_JOB_CMD SYG_CROSS_REVIEW_CMD; do
  runenv clear "$TMP/rules-linked" "$_dvar=xfam-route"$'\r'
  if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
    ok "$_dvar with a carriage return: ignored (clear source)"
  else
    bad "$_dvar with a carriage return: expected version line only" "$OUT"
  fi
  runenv startup "$TMP/rules-linked" "$_dvar=   "
  if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
    ok "whitespace-only $_dvar: ignored"
  else
    bad "whitespace-only $_dvar: expected version line only" "$OUT"
  fi
done

# SYG_PICK_CMD (the boundary-pick command) appends last, on startup and compact.
PICK_LINE='Pick command: at a finished unit, once the handoff is on disk, run `pick-note clear|compact|keep` as the last Bash call and leave the pick out of the reply (mention it only if the command fails).'
runenv startup "$TMP/rules-linked" SYG_PICK_CMD="pick-note"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$PICK_LINE")" ]; then
  ok "startup with SYG_PICK_CMD set: version line, then the pick line"
else
  bad "startup with SYG_PICK_CMD set: expected version line + pick line" "$OUT"
fi
runenv compact "$TMP/rules-linked" SYG_PICK_CMD="pick-note"
if [ "$RC" = 0 ] && valid && grep -q '^POST-COMPACTION RECOVERY' <<<"$(ctx)" \
  && [ "$(ctx | tail -1)" = "$PICK_LINE" ]; then
  ok "compact with SYG_PICK_CMD set: checklist then the pick line last"
else
  bad "compact with SYG_PICK_CMD set: expected checklist + pick line last" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_PICK_CMD="pick-note${NL}evil"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_PICK_CMD with an embedded newline: ignored (no pick line)"
else
  bad "SYG_PICK_CMD with an embedded newline: expected no pick line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_PICK_CMD="pick-note"$'\r'
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_PICK_CMD with a carriage return: ignored (matches handoff-pick-check)"
else
  bad "SYG_PICK_CMD with a carriage return: expected no pick line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_PICK_CMD="   "
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "whitespace-only SYG_PICK_CMD: ignored (matches handoff-pick-check)"
else
  bad "whitespace-only SYG_PICK_CMD: expected no pick line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_PICK_CMD=$' \t\v\f'
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "ASCII-whitespace-only SYG_PICK_CMD: ignored (matches handoff-pick-check)"
else
  bad "ASCII-whitespace-only SYG_PICK_CMD: expected no pick line" "$OUT"
fi
EM_SPACE=$(printf '\xe2\x80\x83')
EM_PICK_LINE='Pick command: at a finished unit, once the handoff is on disk, run `'"$EM_SPACE"' clear|compact|keep` as the last Bash call and leave the pick out of the reply (mention it only if the command fails).'
runenv startup "$TMP/rules-linked" LC_ALL=C SYG_PICK_CMD="$EM_SPACE"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$EM_PICK_LINE")" ]; then
  ok "SYG_PICK_CMD U+2003 under LC_ALL=C: not treated as blank, advertises pick line"
else
  bad "SYG_PICK_CMD U+2003 under LC_ALL=C: expected version line + pick line" "$OUT"
fi
if LC_ALL=C.UTF-8 bash -c 'case "$1" in *[![:space:]]*) exit 1 ;; *) exit 0 ;; esac' _ "$EM_SPACE" 2>/dev/null; then
  runenv startup "$TMP/rules-linked" LC_ALL=C.UTF-8 SYG_PICK_CMD="$EM_SPACE"
  if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$EM_PICK_LINE")" ]; then
    ok "SYG_PICK_CMD U+2003 under LC_ALL=C.UTF-8: not treated as blank, advertises pick line"
  else
    bad "SYG_PICK_CMD U+2003 under LC_ALL=C.UTF-8: expected version line + pick line" "$OUT"
  fi
else
  ok "SYG_PICK_CMD U+2003 under LC_ALL=C.UTF-8 (skipped: C.UTF-8 does not classify U+2003 as [:space:])"
fi

# SYG_TASK_CLAIM_CMD (the backlog task-claim command) appends before SYG_PICK_CMD, on startup and compact.
CLAIM_LINE='Task claims: claim a backlog task by running `claim-task <task id>` from the repository instead of a CLI edit; exit 0 is the claim, any other exit is no claim.'
runenv startup "$TMP/rules-linked" SYG_TASK_CLAIM_CMD="claim-task"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$CLAIM_LINE")" ]; then
  ok "startup with SYG_TASK_CLAIM_CMD set: version line, then the claim line"
else
  bad "startup with SYG_TASK_CLAIM_CMD set: expected version line + claim line" "$OUT"
fi
runenv compact "$TMP/rules-linked" SYG_TASK_CLAIM_CMD="claim-task"
if [ "$RC" = 0 ] && valid && grep -q '^POST-COMPACTION RECOVERY' <<<"$(ctx)" \
  && [ "$(ctx | tail -1)" = "$CLAIM_LINE" ]; then
  ok "compact with SYG_TASK_CLAIM_CMD set: checklist then the claim line last"
else
  bad "compact with SYG_TASK_CLAIM_CMD set: expected checklist + claim line last" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_TASK_CLAIM_CMD="claim-task" SYG_PICK_CMD="pick-note"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s\n%s' "$CLAIM_LINE" "$PICK_LINE")" ] \
  && [ "$(ctx | tail -1)" = "$PICK_LINE" ]; then
  ok "startup with SYG_TASK_CLAIM_CMD and SYG_PICK_CMD set: claim line immediately before pick line, pick line last"
else
  bad "startup with SYG_TASK_CLAIM_CMD and SYG_PICK_CMD set: expected version + claim + pick lines" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_TASK_CLAIM_CMD="claim-task${NL}evil"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_TASK_CLAIM_CMD with an embedded newline: ignored (no claim line)"
else
  bad "SYG_TASK_CLAIM_CMD with an embedded newline: expected no claim line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_TASK_CLAIM_CMD="claim-task"$'\r'
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_TASK_CLAIM_CMD with a carriage return: ignored (no claim line)"
else
  bad "SYG_TASK_CLAIM_CMD with a carriage return: expected no claim line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_TASK_CLAIM_CMD="   "
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "whitespace-only SYG_TASK_CLAIM_CMD: ignored (no claim line)"
else
  bad "whitespace-only SYG_TASK_CLAIM_CMD: expected no claim line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_TASK_CLAIM_CMD=""
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_TASK_CLAIM_CMD set to empty: no claim line"
else
  bad "SYG_TASK_CLAIM_CMD empty: expected version line only" "$OUT"
fi

# SYG_TASK_NEW_CMD (the project's own create-a-task command) appends before SYG_TASK_CLAIM_CMD, on startup and compact.
NEW_LINE='New tasks: file a backlog task by running `new-task "<title>" [create options]` from the repository instead of `backlog task create`; it prints the new id and the file.'
runenv startup "$TMP/rules-linked" SYG_TASK_NEW_CMD="new-task"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$NEW_LINE")" ]; then
  ok "startup with SYG_TASK_NEW_CMD set: version line, then the new-task line"
else
  bad "startup with SYG_TASK_NEW_CMD set: expected version line + new-task line" "$OUT"
fi
runenv compact "$TMP/rules-linked" SYG_TASK_NEW_CMD="new-task"
if [ "$RC" = 0 ] && valid && grep -q '^POST-COMPACTION RECOVERY' <<<"$(ctx)" \
  && [ "$(ctx | tail -1)" = "$NEW_LINE" ]; then
  ok "compact with SYG_TASK_NEW_CMD set: checklist then the new-task line last"
else
  bad "compact with SYG_TASK_NEW_CMD set: expected checklist + new-task line last" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_TASK_NEW_CMD="new-task" SYG_TASK_CLAIM_CMD="claim-task"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s\n%s' "$NEW_LINE" "$CLAIM_LINE")" ]; then
  ok "startup with SYG_TASK_NEW_CMD and SYG_TASK_CLAIM_CMD set: new-task line first, claim line last"
else
  bad "startup with SYG_TASK_NEW_CMD and SYG_TASK_CLAIM_CMD set: expected version + new-task + claim lines" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_TASK_NEW_CMD="new-task${NL}evil"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_TASK_NEW_CMD with an embedded newline: ignored (no new-task line)"
else
  bad "SYG_TASK_NEW_CMD with an embedded newline: expected no new-task line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_TASK_NEW_CMD="new-task"$'\r'
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_TASK_NEW_CMD with a carriage return: ignored (no new-task line)"
else
  bad "SYG_TASK_NEW_CMD with a carriage return: expected no new-task line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_TASK_NEW_CMD="   "
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "whitespace-only SYG_TASK_NEW_CMD: ignored (no new-task line)"
else
  bad "whitespace-only SYG_TASK_NEW_CMD: expected no new-task line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_TASK_NEW_CMD=""
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_TASK_NEW_CMD set to empty: no new-task line"
else
  bad "SYG_TASK_NEW_CMD empty: expected version line only" "$OUT"
fi

# SYG_POSTURE_CMD (the machine-local model/usage posture command) appends after
# SYG_CROSS_REVIEW_CMD and before SYG_TASK_CLAIM_CMD / SYG_PICK_CMD, on startup,
# clear and compact, and is not gated by `rules`.
POSTURE_LINE='Model posture: run `posture-cmd --show` for machine-local model roles, budgets and spend thresholds.'
runenv startup "$TMP/rules-linked" SYG_POSTURE_CMD="posture-cmd --show"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$POSTURE_LINE")" ]; then
  ok "startup with SYG_POSTURE_CMD set: version line, then the posture line"
else
  bad "startup with SYG_POSTURE_CMD set: expected version line + posture line" "$OUT"
fi
runenv clear "$TMP/rules-linked" SYG_POSTURE_CMD="posture-cmd --show"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$POSTURE_LINE")" ]; then
  ok "clear with SYG_POSTURE_CMD set: version line, then the posture line"
else
  bad "clear with SYG_POSTURE_CMD set: expected version line + posture line" "$OUT"
fi
runenv compact "$TMP/rules-linked" SYG_POSTURE_CMD="posture-cmd --show"
if [ "$RC" = 0 ] && valid && grep -q '^POST-COMPACTION RECOVERY' <<<"$(ctx)" \
  && [ "$(ctx | tail -1)" = "$POSTURE_LINE" ]; then
  ok "compact with SYG_POSTURE_CMD set: checklist then the posture line last"
else
  bad "compact with SYG_POSTURE_CMD set: expected checklist + posture line last" "$OUT"
fi
runenv compact "$TMP/rules-linked" SYG_DISABLE=rules SYG_POSTURE_CMD="posture-cmd --show"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$POSTURE_LINE" ]; then
  ok "compact with SYG_DISABLE=rules and SYG_POSTURE_CMD set: only the posture line"
else
  bad "compact with SYG_DISABLE=rules and SYG_POSTURE_CMD set: expected only the posture line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_POSTURE_CMD="posture-cmd${NL}evil"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_POSTURE_CMD with an embedded newline: ignored (no posture line)"
else
  bad "SYG_POSTURE_CMD with an embedded newline: expected no posture line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_POSTURE_CMD="posture-cmd"$'\r'
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_POSTURE_CMD with a carriage return: ignored (no posture line)"
else
  bad "SYG_POSTURE_CMD with a carriage return: expected no posture line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_POSTURE_CMD="   "
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "whitespace-only SYG_POSTURE_CMD: ignored (no posture line)"
else
  bad "whitespace-only SYG_POSTURE_CMD: expected no posture line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_POSTURE_CMD=""
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_POSTURE_CMD set to empty: no posture line"
else
  bad "SYG_POSTURE_CMD empty: expected version line only" "$OUT"
fi
TRICKY_POSTURE_LINE='Model posture: run `'"$TRICKY"'` for machine-local model roles, budgets and spend thresholds.'
runenv startup "$TMP/rules-linked" SYG_POSTURE_CMD="$TRICKY"
if [ "$RC" = 0 ] && valid && [ "$(ctx | tail -1)" = "$TRICKY_POSTURE_LINE" ] && ! grep -qxE 'PWNED|PWNED2' <<<"$(ctx)"; then
  ok "SYG_POSTURE_CMD with substitution, backticks, \$VAR and quotes: printed literally, never evaluated"
else
  bad "SYG_POSTURE_CMD printed-literal case: expected the literal value in the line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_CROSS_REVIEW_CMD="xfam-route --for review" SYG_POSTURE_CMD="posture-cmd --show" SYG_TASK_CLAIM_CMD="claim-task" SYG_PICK_CMD="pick-note"
if [ "$RC" = 0 ] && valid \
  && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s\n%s\n%s\n%s' "$XFAM_LINE" "$POSTURE_LINE" "$CLAIM_LINE" "$PICK_LINE")" ]; then
  ok "startup with XFAM, POSTURE, CLAIM and PICK set: emitted in exact order, pick line last"
else
  bad "startup with XFAM, POSTURE, CLAIM and PICK set: expected exact ordering" "$OUT"
fi

# SYG_CARRIED_LOWS_FILE (the carried review lows file) appends before SYG_PICK_CMD, on startup, clear and compact.
LOWS_LINE='Carried review lows: record and fold low/nit PR review findings in `docs/local/custom-lows.md` (relative to the main checkout).'
LOWS_DOTS_LINE='Carried review lows: record and fold low/nit PR review findings in `docs/lows..md` (relative to the main checkout).'
LOWS_WARN='SYG_CARRIED_LOWS_FILE ignored (must be a single-line repo-relative path with no .. segments, control chars, leading/trailing spaces, or backticks); using default `docs/local/next-pr-lows.md` relative to the main checkout.'
runenv startup "$TMP/rules-linked" CLAUDE_PROJECT_DIR="$TMP" SYG_CARRIED_LOWS_FILE="docs/local/custom-lows.md"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$LOWS_LINE")" ]; then
  ok "startup with SYG_CARRIED_LOWS_FILE set: version line, then the lows line"
else
  bad "startup with SYG_CARRIED_LOWS_FILE set: expected version line + lows line" "$OUT"
fi
runenv clear "$TMP/rules-linked" CLAUDE_PROJECT_DIR="$TMP" SYG_CARRIED_LOWS_FILE="docs/local/custom-lows.md"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$LOWS_LINE")" ]; then
  ok "clear with SYG_CARRIED_LOWS_FILE set: version line, then the lows line"
else
  bad "clear with SYG_CARRIED_LOWS_FILE set: expected version line + lows line" "$OUT"
fi
runenv compact "$TMP/rules-linked" CLAUDE_PROJECT_DIR="$TMP" SYG_CARRIED_LOWS_FILE="docs/local/custom-lows.md"
if [ "$RC" = 0 ] && valid && grep -q '^POST-COMPACTION RECOVERY' <<<"$(ctx)" \
  && [ "$(ctx | tail -1)" = "$LOWS_LINE" ]; then
  ok "compact with SYG_CARRIED_LOWS_FILE set: checklist then the lows line last"
else
  bad "compact with SYG_CARRIED_LOWS_FILE set: expected checklist + lows line last" "$OUT"
fi
runenv startup "$TMP/rules-linked" CLAUDE_PROJECT_DIR="$TMP" SYG_CARRIED_LOWS_FILE="docs/local/custom-lows.md" SYG_PICK_CMD="pick-note"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s\n%s' "$LOWS_LINE" "$PICK_LINE")" ] \
  && [ "$(ctx | tail -1)" = "$PICK_LINE" ]; then
  ok "startup with SYG_CARRIED_LOWS_FILE and SYG_PICK_CMD set: lows line immediately before pick line, pick line last"
else
  bad "startup with SYG_CARRIED_LOWS_FILE and SYG_PICK_CMD set: expected version + lows + pick lines" "$OUT"
fi
runenv startup "$TMP/rules-linked" CLAUDE_PROJECT_DIR="$TMP" SYG_CARRIED_LOWS_FILE="docs/lows..md"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$LOWS_DOTS_LINE")" ]; then
  ok "SYG_CARRIED_LOWS_FILE with .. inside a filename: accepted"
else
  bad "SYG_CARRIED_LOWS_FILE with .. inside a filename: expected version line + lows line" "$OUT"
fi
runenv startup "$TMP/rules-linked" CLAUDE_PROJECT_DIR="$TMP" SYG_CARRIED_LOWS_FILE=""
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_CARRIED_LOWS_FILE set to empty: no lows line"
else
  bad "SYG_CARRIED_LOWS_FILE empty: expected version line only" "$OUT"
fi
for _lows_case in \
  "absolute path|/tmp/lows.md" \
  "leading .. segment|../lows.md" \
  "interior .. segment|docs/../lows.md" \
  "trailing .. segment|docs/.." \
  "bare .. segment|.." \
  'backticks|docs/`lows`.md' \
  "embedded newline|docs/local/custom-lows.md${NL}evil" \
  "carriage return|docs/local/custom-lows.md"$'\r' \
  "tab control char|docs/local/a"$'\t'"b.md" \
  "whitespace-only|   " \
  "leading space| docs/x.md" \
  "trailing space|docs/x.md "; do
  _lows_label=${_lows_case%%|*}
  _lows_val=${_lows_case#*|}
  runenv startup "$TMP/rules-linked" CLAUDE_PROJECT_DIR="$TMP" SYG_CARRIED_LOWS_FILE="$_lows_val"
  if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$LOWS_WARN")" ]; then
    ok "SYG_CARRIED_LOWS_FILE rejected ($_lows_label): emits warning"
  else
    bad "SYG_CARRIED_LOWS_FILE rejected ($_lows_label): expected warning" "$OUT"
  fi
done

# Linked-worktree fixture: SYG_CARRIED_LOWS_FILE resolves against the main checkout root,
# whether invoked from the main checkout, from a linked worktree via CLAUDE_PROJECT_DIR,
# or from a linked worktree via hook JSON .cwd with CLAUDE_PROJECT_DIR unset.
git init -q "$TMP/lows-main"
git -C "$TMP/lows-main" -c user.name=Test -c user.email=t@example.com commit -q --allow-empty -m "init"
git -C "$TMP/lows-main" worktree add -q -b wt-branch "$TMP/lows-wt" HEAD
LOWS_MAIN_REAL=$(cd "$TMP/lows-main" && pwd -P)
LOWS_MAIN_LINE="Carried review lows: record and fold low/nit PR review findings in \`$LOWS_MAIN_REAL/docs/local/custom-lows.md\` (main checkout)."
runenv startup "$TMP/rules-linked" CLAUDE_PROJECT_DIR="$TMP/lows-main" SYG_CARRIED_LOWS_FILE="docs/local/custom-lows.md"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$LOWS_MAIN_LINE")" ]; then
  ok "SYG_CARRIED_LOWS_FILE in main checkout: resolves to main checkout root"
else
  bad "SYG_CARRIED_LOWS_FILE in main checkout: expected main checkout path" "$OUT"
fi
runenv startup "$TMP/rules-linked" CLAUDE_PROJECT_DIR="$TMP/lows-wt" SYG_CARRIED_LOWS_FILE="docs/local/custom-lows.md"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$LOWS_MAIN_LINE")" ]; then
  ok "SYG_CARRIED_LOWS_FILE in linked worktree (CLAUDE_PROJECT_DIR): resolves to main checkout root"
else
  bad "SYG_CARRIED_LOWS_FILE in linked worktree (CLAUDE_PROJECT_DIR): expected main checkout path" "$OUT"
fi
OUT=$(jq -nc --arg cwd "$TMP/lows-wt" '{session_id: "probe", source: "startup", cwd: $cwd}' \
  | env -u CLAUDE_PROJECT_DIR -u SYG_MEM_GATE_CMD -u SYG_LONG_JOB_CMD -u SYG_CROSS_REVIEW_CMD -u SYG_POSTURE_CMD -u SYG_TASK_CLAIM_CMD -u SYG_TASK_NEW_CMD -u SYG_COUNCIL_MCP_SERVER -u SYG_PICK_CMD \
    CLAUDE_PLUGIN_ROOT="$TMP/root" SYG_USER_RULES_DIR="$TMP/rules-linked" SYG_STATE_DIR="$TMP/state" \
    SYG_CARRIED_LOWS_FILE="docs/local/custom-lows.md" bash "$HOOK" 2>/dev/null)
RC=$?
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$LOWS_MAIN_LINE")" ]; then
  ok "SYG_CARRIED_LOWS_FILE in linked worktree (hook JSON .cwd, CLAUDE_PROJECT_DIR unset): resolves to main checkout root"
else
  bad "SYG_CARRIED_LOWS_FILE in linked worktree (hook JSON .cwd): expected main checkout path" "$OUT"
fi
git init --bare -q "$TMP/bare-parent/.git"
runenv startup "$TMP/rules-linked" CLAUDE_PROJECT_DIR="$TMP/bare-parent/.git" SYG_CARRIED_LOWS_FILE="docs/local/custom-lows.md"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$LOWS_LINE")" ]; then
  ok "SYG_CARRIED_LOWS_FILE in bare repo named .git: falls back to relative wording"
else
  bad "SYG_CARRIED_LOWS_FILE in bare repo named .git: expected relative fallback" "$OUT"
fi

# SYG_COUNCIL_MCP_SERVER (the council skill's MCP server key) appends after
# SYG_CARRIED_LOWS_FILE and before SYG_PICK_CMD, on startup, clear and compact.
COUNCIL_LINE='Council MCP server: use server key `my-council` (tools `mcp__my-council__*`) with the council skill.'
COUNCIL_DOT_LINE='Council MCP server: use server key `council.v2` (tools `mcp__council.v2__*`) with the council skill.'
COUNCIL_US_LINE='Council MCP server: use server key `my_council` (tools `mcp__my_council__*`) with the council skill.'
COUNCIL_WARN="SYG_COUNCIL_MCP_SERVER ignored (must start with an ASCII letter or digit and hold only letters, digits, '.', '_' and '-', with no '__'); using default \`etzah\` (\`mcp__etzah__*\`)."
runenv startup "$TMP/rules-linked" SYG_COUNCIL_MCP_SERVER="my-council"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$COUNCIL_LINE")" ]; then
  ok "startup with SYG_COUNCIL_MCP_SERVER set: version line, then council line"
else
  bad "startup with SYG_COUNCIL_MCP_SERVER set: expected version line + council line" "$OUT"
fi
runenv clear "$TMP/rules-linked" SYG_COUNCIL_MCP_SERVER="council.v2"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$COUNCIL_DOT_LINE")" ]; then
  ok "clear with SYG_COUNCIL_MCP_SERVER set (with dot): version line, then council line"
else
  bad "clear with SYG_COUNCIL_MCP_SERVER set: expected version line + council line" "$OUT"
fi
runenv compact "$TMP/rules-linked" SYG_COUNCIL_MCP_SERVER="my_council"
if [ "$RC" = 0 ] && valid && grep -q '^POST-COMPACTION RECOVERY' <<<"$(ctx)" \
  && [ "$(ctx | tail -1)" = "$COUNCIL_US_LINE" ]; then
  ok "compact with SYG_COUNCIL_MCP_SERVER set (with underscore): checklist then council line last"
else
  bad "compact with SYG_COUNCIL_MCP_SERVER set: expected checklist + council line last" "$OUT"
fi
runenv compact "$TMP/rules-linked" SYG_DISABLE=rules SYG_COUNCIL_MCP_SERVER="my-council"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$COUNCIL_LINE" ]; then
  ok "compact with SYG_DISABLE=rules and SYG_COUNCIL_MCP_SERVER set: only council line"
else
  bad "compact with SYG_DISABLE=rules and SYG_COUNCIL_MCP_SERVER: expected only council line" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_DISABLE=driver-lines SYG_COUNCIL_MCP_SERVER="my-council"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$COUNCIL_LINE")" ]; then
  ok "startup with SYG_DISABLE=driver-lines and SYG_COUNCIL_MCP_SERVER set: still emits council line"
else
  bad "startup with SYG_DISABLE=driver-lines and SYG_COUNCIL_MCP_SERVER: expected council line" "$OUT"
fi
runenv startup "$TMP/rules-linked" CLAUDE_PROJECT_DIR="$TMP" SYG_CARRIED_LOWS_FILE="docs/local/custom-lows.md" SYG_COUNCIL_MCP_SERVER="my-council" SYG_PICK_CMD="pick-note"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s\n%s\n%s' "$LOWS_LINE" "$COUNCIL_LINE" "$PICK_LINE")" ] \
  && [ "$(ctx | tail -1)" = "$PICK_LINE" ]; then
  ok "startup with LOWS, COUNCIL and PICK set: emitted in exact order, pick line last"
else
  bad "startup with LOWS, COUNCIL and PICK set: expected exact ordering" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_COUNCIL_MCP_SERVER=""
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_COUNCIL_MCP_SERVER set to empty: no council line"
else
  bad "SYG_COUNCIL_MCP_SERVER empty: expected version line only" "$OUT"
fi
runenv resume "$TMP/rules-empty" SYG_COUNCIL_MCP_SERVER="my-council"
if [ "$RC" = 0 ] && [ -z "$OUT" ]; then
  ok "resume with SYG_COUNCIL_MCP_SERVER set: no output"
else
  bad "resume with SYG_COUNCIL_MCP_SERVER set: expected empty output" "$OUT"
fi
for _cmcp_case in \
  "leading dash|-bad" \
  "leading dot|.bad" \
  "leading underscore|_bad" \
  "double underscore|foo__bar" \
  "interior space|foo bar" \
  "whitespace-only|   " \
  "leading space| etzah" \
  "trailing space|etzah " \
  "embedded newline|foo${NL}evil" \
  "trailing newline|foo${NL}" \
  "carriage return|foo"$'\r' \
  'backticks|foo`bar`' \
  "slash|a/b" \
  'cmdsub|$(id)' \
  "non-ascii|étzah"; do
  _cmcp_label=${_cmcp_case%%|*}
  _cmcp_val=${_cmcp_case#*|}
  runenv startup "$TMP/rules-linked" SYG_COUNCIL_MCP_SERVER="$_cmcp_val"
  if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$COUNCIL_WARN")" ] \
    && [[ "$(ctx)" != *"$_cmcp_val"* ]]; then
    ok "SYG_COUNCIL_MCP_SERVER rejected ($_cmcp_label): emits warning without echoing value"
  else
    bad "SYG_COUNCIL_MCP_SERVER rejected ($_cmcp_label): expected warning without echoing value" "$OUT"
  fi
done

# Output must stay far below Claude Code's ~10 KB hook-output preview cliff.
run compact "$TMP/rules-linked"
[ "${#OUT}" -lt 4000 ] && ok "compact output is ${#OUT} bytes (< 4000)" || bad "compact output too large: ${#OUT} bytes"

# State-file age-out: old prompt-hook state goes; fresh state, other files and symlinks stay.
S="$TMP/state"; mkdir -m 700 "$S"
for n in queued-receipt-state-old context-reminder-old context-block-old context-block-done-old context-block-note-old queued-receipt-state-new cache-break-state-old.json; do echo x > "$S/$n"; done
touch -d '10 days ago' "$S/queued-receipt-state-old" "$S/context-reminder-old" "$S/context-block-old" "$S/context-block-done-old" "$S/context-block-note-old" "$S/cache-break-state-old.json"
echo keep > "$TMP/target"; ln -s "$TMP/target" "$S/context-reminder-link"; touch -h -d '10 days ago' "$S/context-reminder-link"
run resume "$TMP/rules-linked"
[ ! -e "$S/queued-receipt-state-old" ] && [ ! -e "$S/context-reminder-old" ] && ok "ages out old state files" || bad "old state files survived"
[ ! -e "$S/context-block-old" ] && [ ! -e "$S/context-block-done-old" ] && [ ! -e "$S/context-block-note-old" ] && ok "ages out old context-block markers (armed, done, note)" || bad "old context-block markers survived"
[ -e "$S/queued-receipt-state-new" ] && ok "keeps a fresh state file" || bad "fresh state file deleted"
[ -e "$S/cache-break-state-old.json" ] && ok "leaves other tools' files alone" || bad "deleted a foreign file"
[ -L "$S/context-reminder-link" ] && [ -e "$TMP/target" ] && ok "leaves a symlink and its target alone" || bad "symlink touched"
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "pruning adds no output" || bad "pruning produced output" "$OUT"

# Install record: the installed copy's hooks.json differing from the source's no longer
# warns (hooks, agents and skills load from the source tree), so only the version line shows.
# SYG_INSTALLED_PLUGINS is set only so a reinserted drift block would read this fixture.
mkdir -p "$TMP/root/hooks" "$TMP/inst/hooks"
echo '{"h":2}' > "$TMP/root/hooks/hooks.json"; echo '{"h":1}' > "$TMP/inst/hooks/hooks.json"
jq -n --arg p "$TMP/inst" '{plugins: {"seyag@lbds137": [{installPath: $p}]}}' > "$TMP/installed.json"
OUT=$(jq -nc '{session_id: "probe", source: "startup"}' \
  | CLAUDE_PLUGIN_ROOT="$TMP/root" SYG_USER_RULES_DIR="$TMP/rules-linked" SYG_STATE_DIR="$TMP/state" \
    SYG_INSTALLED_PLUGINS="$TMP/installed.json" bash "$HOOK" 2>/dev/null)
RC=$?
[ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ] && ok "installed copy differs from source: version line only, no warning" || bad "differing install record: expected version-only output" "$OUT"

prune() { # $1 state dir, $2 max days ("" = unset), $3 PATH (optional) → runs a resume start
  jq -nc '{session_id: "probe", source: "resume"}' >"$TMP/in.json"
  env ${3:+PATH="$3"} SYG_STATE_DIR="$1" ${2:+SYG_STATE_MAX_DAYS="$2"} \
    /usr/bin/bash "$HOOK" <"$TMP/in.json" >/dev/null 2>&1
}
old() { echo x >"$1"; touch -d '10 days ago' "$1"; }

D="$TMP/deep"
# shellcheck disable=SC2174 # the mode applies to the deepest dir only, which is all the probe needs
mkdir -p -m 700 "$D/sub"; old "$D/sub/context-reminder-deep"
prune "$D"
[ -e "$D/sub/context-reminder-deep" ] && ok "only prunes the top level (a deep match survives)" || bad "pruned inside a subdirectory"

N="$TMP/neg"; mkdir -m 700 "$N"; echo x >"$N/queued-receipt-state-fresh"
for v in -1 -7 junk "7 -o -true"; do prune "$N" "$v"; done
[ -e "$N/queued-receipt-state-fresh" ] && ok "a negative or junk max-days never deletes a fresh file" || bad "bad max-days deleted a fresh file"
old "$N/queued-receipt-state-stale"; prune "$N" junk
[ ! -e "$N/queued-receipt-state-stale" ] && ok "junk max-days falls back to the default" || bad "junk max-days disabled pruning"

W="$TMP/window"; mkdir -m 700 "$W"; echo x >"$W/context-reminder-mid"; touch -d '7 days ago 12 hours ago' "$W/context-reminder-mid"
prune "$W"
[ ! -e "$W/context-reminder-mid" ] && ok "cutoff is 7 days (a 7.5-day file goes)" || bad "7.5-day file survived the 7-day cutoff"

L="$TMP/linked"; mkdir -m 700 "$TMP/linked-real"; ln -s "$TMP/linked-real" "$L"; old "$TMP/linked-real/context-reminder-x"
prune "$L"; prune "$L/"; prune "$L//"   # pins the slash stripping; the [ ! -L ] test is backup (find -P won't descend a symlinked start point either)
[ -e "$TMP/linked-real/context-reminder-x" ] && ok "skips a symlinked state dir, with or without trailing slashes" || bad "pruned through a symlinked state dir"

J="$TMP/nojq"; mkdir -p "$J/bin" "$J/state"; chmod 700 "$J/state"; ln -s /usr/bin/find /usr/bin/id "$J/bin/"; old "$J/state/queued-receipt-state-y"
prune "$J/state" "" "$J/bin"
[ ! -e "$J/state/queued-receipt-state-y" ] && ok "prunes even without jq" || bad "no jq: pruning skipped"

# Security sweep opt-in line (component `security`):
# - runs on startup/clear when syg_enabled security (SYG_ENABLE=security); SYG_SECURITY_SWEEP_REPOS scopes it
# - legacy SYG_SECURITY_SWEEP=1 or bare SYG_SECURITY_SWEEP_REPOS without SYG_ENABLE=security still runs with a deprecation warning
# - version line stays FIRST
# - env unset, SYG_DISABLE=security, CLAUDE_CODE_ENTRYPOINT=sdk-cli, source compact, or a >2s timeout adds no line
# - a >2s timeout (exit 124) detaches a cache-warming run so the next startup reads a warm cache
[ -x "$REAL_ROOT/bin/security-sweep" ] && ok "security-sweep bin is executable" || bad "security-sweep bin is not executable at $REAL_ROOT/bin/security-sweep"
ln -s "$REAL_ROOT/bin" "$TMP/root/bin"
mkdir -p "$TMP/sec-bin" "$TMP/sec-repo"
git init -q "$TMP/sec-repo"
git -C "$TMP/sec-repo" remote add origin "https://github.com/example-org/widget.git"
cat > "$TMP/sec-bin/gh" <<'EOF'
#!/bin/bash
if [ -n "${STUB_GH_HOLD:-}" ]; then
  for ((_i = 0; _i < 300; _i++)); do
    [ -e "$STUB_GH_HOLD" ] && break
    sleep 0.1
  done
  [ -e "$STUB_GH_HOLD" ] || : > "$STUB_GH_HOLD.expired"
fi
case "$*" in
  *repos/example-org/widget/code-scanning/alerts*)
    printf '[{"number":1,"rule":{"id":"r1","security_severity_level":"critical"},"tool":{"name":"CodeQL"}}]\n' ;;
  *repos/example-org/gadget/dependabot/alerts*)
    printf '[{"number":2,"security_advisory":{"severity":"high"},"dependency":{"package":{"name":"pkg-a"}}}]\n' ;;
  *)
    printf '[]\n' ;;
esac
EOF
chmod +x "$TMP/sec-bin/gh"

runsec() { # $1 source, rest = env assignments
  local src=$1
  shift
  rm -rf "$TMP/sec-state"
  OUT=$(cd "$TMP/sec-repo" && jq -nc --arg s "$src" '{session_id: "probe", source: $s}' \
    | env -u SYG_MEM_GATE_CMD -u SYG_LONG_JOB_CMD -u SYG_CROSS_REVIEW_CMD -u SYG_POSTURE_CMD -u SYG_CARRIED_LOWS_FILE -u SYG_COUNCIL_MCP_SERVER \
      -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_SECURITY_SWEEP -u SYG_SECURITY_SWEEP_REPOS \
      CLAUDE_PLUGIN_ROOT="$TMP/root" SYG_USER_RULES_DIR="$TMP/rules-linked" SYG_STATE_DIR="$TMP/state" \
      XDG_STATE_HOME="$TMP/sec-state" SECURITY_SWEEP_GH="$TMP/sec-bin/gh" "$@" bash "$HOOK" 2>/dev/null)
  RC=$?
}

WANT_SEC="security: example-org/widget: 1 code-scanning (1 critical) — dispositions per skill seyag:security-sweep"
WANT_SEC_REPOS="security: example-org/widget: 1 code-scanning (1 critical); example-org/gadget: 1 dependabot — dispositions per skill seyag:security-sweep"
WANT_SEC_DEP="seyag: SYG_SECURITY_SWEEP and a SYG_SECURITY_SWEEP_REPOS without SYG_ENABLE=security are deprecated; add security to SYG_ENABLE (the old trigger stops working next release)."

# (a) no env -> no sweep
runsec startup
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "security-sweep env unset: no security line"
else
  bad "security-sweep env unset: expected version line only" "$OUT"
fi

# (b) SYG_ENABLE=security -> sweep runs, no deprecation line
runsec startup SYG_ENABLE=security
if [ "$RC" = 0 ] && valid && [[ "$(ctx | head -1)" == "seyag plugin "* ]] \
  && [ "$(ctx)" = "seyag plugin unknown
$WANT_SEC" ]; then
  ok "security-sweep startup with SYG_ENABLE=security: version line first, then security line, no deprecation"
else
  bad "security-sweep startup with SYG_ENABLE=security" "$OUT"
fi

# (c) SYG_ENABLE=security SYG_SECURITY_SWEEP_REPOS=o/r -> sweep runs with --repo=o/r, no deprecation line
runsec clear SYG_ENABLE=security SYG_SECURITY_SWEEP_REPOS="example-org/widget example-org/gadget"
if [ "$RC" = 0 ] && valid && [[ "$(ctx | head -1)" == "seyag plugin "* ]] \
  && [ "$(ctx)" = "seyag plugin unknown
$WANT_SEC_REPOS" ]; then
  ok "security-sweep clear with SYG_ENABLE=security + SYG_SECURITY_SWEEP_REPOS: sweeps listed repos, no deprecation"
else
  bad "security-sweep clear with SYG_ENABLE=security + SYG_SECURITY_SWEEP_REPOS" "$OUT"
fi

runsec startup SYG_ENABLE=security SYG_SECURITY_SWEEP_REPOS="-bad/x example-org/widget"
if [ "$RC" = 0 ] && valid && [[ "$(ctx | head -1)" == "seyag plugin "* ]] && grep -qxF "$WANT_SEC" <<<"$(ctx)"; then
  ok "security-sweep startup with leading-dash token in SYG_SECURITY_SWEEP_REPOS: sweeps valid widget repo"
else
  bad "security-sweep startup with leading-dash token in SYG_SECURITY_SWEEP_REPOS" "$OUT"
fi

# (d) SYG_SECURITY_SWEEP=1 only -> sweep runs AND deprecation line appears exactly
runsec startup SYG_SECURITY_SWEEP=1
if [ "$RC" = 0 ] && valid && [[ "$(ctx | head -1)" == "seyag plugin "* ]] \
  && [ "$(ctx)" = "seyag plugin unknown
$WANT_SEC
$WANT_SEC_DEP" ]; then
  ok "security-sweep startup with SYG_SECURITY_SWEEP=1 only: sweep runs and deprecation line appears"
else
  bad "security-sweep startup with SYG_SECURITY_SWEEP=1 only" "$OUT"
fi

# (e) SYG_SECURITY_SWEEP_REPOS=o/r only -> sweep runs with --repo, deprecation line appears
runsec clear SYG_SECURITY_SWEEP_REPOS="example-org/widget example-org/gadget"
if [ "$RC" = 0 ] && valid && [[ "$(ctx | head -1)" == "seyag plugin "* ]] \
  && [ "$(ctx)" = "seyag plugin unknown
$WANT_SEC_REPOS
$WANT_SEC_DEP" ]; then
  ok "security-sweep clear with SYG_SECURITY_SWEEP_REPOS only: sweeps listed repos and deprecation line appears"
else
  bad "security-sweep clear with SYG_SECURITY_SWEEP_REPOS only" "$OUT"
fi

# (f) SYG_SECURITY_SWEEP=1 SYG_DISABLE=security -> no sweep, no deprecation line (and SYG_ENABLE=security SYG_DISABLE=security)
runsec startup SYG_SECURITY_SWEEP=1 SYG_DISABLE=security
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "security-sweep SYG_SECURITY_SWEEP=1 SYG_DISABLE=security: no security line and no deprecation"
else
  bad "security-sweep SYG_SECURITY_SWEEP=1 SYG_DISABLE=security: expected version line only" "$OUT"
fi

runsec startup SYG_ENABLE=security SYG_DISABLE=security
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "security-sweep SYG_ENABLE=security SYG_DISABLE=security: no security line"
else
  bad "security-sweep SYG_ENABLE=security SYG_DISABLE=security: expected version line only" "$OUT"
fi

# (f2) the legacy trigger still honours SYG_PROFILE: guards lacks security (#642 review)
runsec startup SYG_SECURITY_SWEEP=1 SYG_PROFILE=guards
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "security-sweep SYG_SECURITY_SWEEP=1 SYG_PROFILE=guards: no security line and no deprecation"
else
  bad "security-sweep SYG_SECURITY_SWEEP=1 SYG_PROFILE=guards: expected version line only" "$OUT"
fi

# (f3) a resolver that will not load keeps opt-in security off; the legacy trigger still reaches it (#642 review)
mkdir -p "$TMP/nolib-hooks"
cp "$HOOK" "$TMP/nolib-hooks/session-start.sh"
_sec_hook=$HOOK
HOOK="$TMP/nolib-hooks/session-start.sh"
runsec startup
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "security-sweep with no resolver lib and no env: no security line"
else
  bad "security-sweep with no resolver lib and no env: expected version line only" "$OUT"
fi
runsec startup SYG_SECURITY_SWEEP=1
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown
$WANT_SEC
$WANT_SEC_DEP" ]; then
  ok "security-sweep with no resolver lib and SYG_SECURITY_SWEEP=1: sweep plus deprecation line"
else
  bad "security-sweep with no resolver lib and SYG_SECURITY_SWEEP=1" "$OUT"
fi
HOOK=$_sec_hook

# (g) headless (CLAUDE_CODE_ENTRYPOINT=sdk-cli) + SYG_ENABLE=security -> no sweep
runsec startup SYG_ENABLE=security CLAUDE_CODE_ENTRYPOINT=sdk-cli
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "security-sweep headless (CLAUDE_CODE_ENTRYPOINT=sdk-cli) + SYG_ENABLE=security: no security line"
else
  bad "security-sweep headless + SYG_ENABLE=security: expected version line only" "$OUT"
fi

# (g2) the legacy trigger is headless-off too (#642 review): sdk-cli +
# SYG_SECURITY_SWEEP=1 expects the version line only, no sweep, no deprecation.
runsec startup SYG_SECURITY_SWEEP=1 CLAUDE_CODE_ENTRYPOINT=sdk-cli
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "security-sweep headless (CLAUDE_CODE_ENTRYPOINT=sdk-cli) + SYG_SECURITY_SWEEP=1: no security line"
else
  bad "security-sweep headless + SYG_SECURITY_SWEEP=1: expected version line only" "$OUT"
fi

rm -f "$TMP/gh-release" "$TMP/gh-release.expired"
runsec startup SYG_ENABLE=security STUB_GH_HOLD="$TMP/gh-release"
if [ "$RC" = 0 ] && [ ! -e "$TMP/gh-release.expired" ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "security-sweep held stub times out within 2s cap before the hold ended, exit 0, no security line"
else
  bad "security-sweep timeout (rc=$RC, hold ran out: $([ -e "$TMP/gh-release.expired" ] && echo yes || echo no))" "$OUT"
fi
: > "$TMP/gh-release"

SEC_CACHE="$TMP/sec-state/seyag/security-sweep/example-org_widget.json"
for _ in $(seq 1 30); do
  [ -s "$SEC_CACHE" ] && break
  sleep 0.5
done
if [ -s "$SEC_CACHE" ]; then
  sleep 0.1
  ok "security-sweep timeout detached warm run populates cache file"
else
  bad "security-sweep timeout detached warm run did not populate $SEC_CACHE within 15s"
fi

OUT=$(cd "$TMP/sec-repo" && jq -nc '{session_id: "probe", source: "startup"}' \
  | env -u SYG_MEM_GATE_CMD -u SYG_LONG_JOB_CMD -u SYG_CROSS_REVIEW_CMD -u SYG_POSTURE_CMD -u SYG_COUNCIL_MCP_SERVER \
    -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_SECURITY_SWEEP -u SYG_SECURITY_SWEEP_REPOS \
    CLAUDE_PLUGIN_ROOT="$TMP/root" SYG_USER_RULES_DIR="$TMP/rules-linked" SYG_STATE_DIR="$TMP/state" \
    XDG_STATE_HOME="$TMP/sec-state" SECURITY_SWEEP_GH="$TMP/sec-bin/gh" \
    SYG_ENABLE=security STUB_GH_HOLD="$TMP/gh-never-released" bash "$HOOK" 2>/dev/null)
RC=$?
if [ "$RC" = 0 ] && valid && [[ "$(ctx | head -1)" == "seyag plugin "* ]] && grep -qxF "$WANT_SEC" <<<"$(ctx)"; then
  ok "security-sweep second startup after timeout warm run reads warm cache and emits security line"
else
  bad "security-sweep second startup after timeout warm run" "$OUT"
fi

runsec compact SYG_ENABLE=security
if [ "$RC" = 0 ] && valid && grep -q 'POST-COMPACTION RECOVERY' <<<"$(ctx)" && ! grep -q '^security:' <<<"$(ctx)"; then
  ok "security-sweep compact: no security line"
else
  bad "security-sweep compact: unexpected security line" "$OUT"
fi

# Project file turned the sweep off (TASK-379): run through the real config loader
# (hooks/lib/config-env.sh, as run.sh does) with a user and a project seyag.toml.
# $1 user toml body (empty = no file), $2 project toml body (empty = no file), rest = env.
runproj() {
  local utoml=$1 ptoml=$2
  shift 2
  rm -rf "$TMP/pj-xdg" "$TMP/pj-proj"
  mkdir -p "$TMP/pj-xdg/seyag" "$TMP/pj-proj/.claude"
  [ -z "$utoml" ] || printf '%s\n' "$utoml" >"$TMP/pj-xdg/seyag/config.toml"
  [ -z "$ptoml" ] || printf '%s\n' "$ptoml" >"$TMP/pj-proj/.claude/seyag.toml"
  PJ_FILE="$TMP/pj-proj/.claude/seyag.toml"
  rm -rf "$TMP/sec-state"
  OUT=$(cd "$TMP/sec-repo" && jq -nc '{session_id: "probe", source: "startup"}' \
    | env -u SYG_MEM_GATE_CMD -u SYG_LONG_JOB_CMD -u SYG_CROSS_REVIEW_CMD -u SYG_POSTURE_CMD -u SYG_CARRIED_LOWS_FILE -u SYG_COUNCIL_MCP_SERVER \
      -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_SECURITY_SWEEP -u SYG_SECURITY_SWEEP_REPOS \
      CLAUDE_PLUGIN_ROOT="$TMP/root" SYG_USER_RULES_DIR="$TMP/rules-linked" SYG_STATE_DIR="$TMP/state" \
      XDG_STATE_HOME="$TMP/sec-state" SECURITY_SWEEP_GH="$TMP/sec-bin/gh" \
      XDG_CONFIG_HOME="$TMP/pj-xdg" CLAUDE_PROJECT_DIR="$TMP/pj-proj" "$@" \
      bash -c 'source "$1/hooks/lib/config-env.sh" && syg_config_env "$1"; exec bash "$2"' _ "$REAL_ROOT" "$HOOK" 2>/dev/null)
  RC=$?
}
want_pj() { printf 'seyag plugin unknown\nSecurity alerts: not checked: %s turns the security sweep off for this repo (sets %s).' "$PJ_FILE" "$1"; }

runproj 'SYG_ENABLE = "security"' 'SYG_DISABLE = "security"'
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(want_pj SYG_DISABLE)" ]; then
  ok "project-select: user enables security, project SYG_DISABLE turns it off: line names the project file and SYG_DISABLE, no sweep"
else
  bad "project-select: project SYG_DISABLE=security over a user enable" "$OUT"
fi

runproj 'SYG_ENABLE = "security"' 'SYG_ENABLE = "rules"'
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(want_pj SYG_ENABLE)" ]; then
  ok "project-select: project SYG_ENABLE replaces the user's and drops security: line names SYG_ENABLE"
else
  bad "project-select: project SYG_ENABLE replacing the user's" "$OUT"
fi

runproj 'SYG_ENABLE = "security"' '' SYG_DISABLE=security
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "project-select: env SYG_DISABLE=security over a user enable (no project file): no line"
else
  bad "project-select: env disable must not print the project line" "$OUT"
fi

runproj 'SYG_ENABLE = "security"' 'SYG_DISABLE = "security"' SYG_DISABLE=security
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "project-select: env SYG_DISABLE wins over the project file: no line"
else
  bad "project-select: env SYG_DISABLE beating a project SYG_DISABLE" "$OUT"
fi

runproj 'SYG_DISABLE = "security"' ''
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "project-select: user file SYG_DISABLE=security only: no line"
else
  bad "project-select: user-scope disable must not print the project line" "$OUT"
fi

runproj '' 'SYG_DISABLE = "security"'
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "project-select: security never enabled, project SYG_DISABLE=security: no line"
else
  bad "project-select: a disable of a never-enabled sweep must not print the line" "$OUT"
fi

runproj 'SYG_SECURITY_SWEEP = 1' 'SYG_SECURITY_SWEEP = 0'
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(want_pj SYG_SECURITY_SWEEP)" ]; then
  ok "project-select: legacy user SYG_SECURITY_SWEEP=1, project =0: line names SYG_SECURITY_SWEEP"
else
  bad "project-select: legacy SYG_SECURITY_SWEEP turned off by the project" "$OUT"
fi

# A project-set SYG_PROFILE over a user full profile + legacy sweep: the none
# profile drops security, so the sweep is off until the profile is restored.
runproj 'SYG_PROFILE = "full"
SYG_SECURITY_SWEEP = 1' 'SYG_PROFILE = "none"'
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(want_pj SYG_PROFILE)" ]; then
  ok "project-select: a project SYG_PROFILE over a user full profile + legacy sweep: line names SYG_PROFILE"
else
  bad "project-select: project SYG_PROFILE turned the legacy sweep off" "$OUT"
fi

# A project file emptying SYG_SECURITY_SWEEP_REPOS (valid empty string) turns
# the legacy trigger off; restoring the user value turns it back on.
runproj 'SYG_SECURITY_SWEEP_REPOS = "example-org/widget"' 'SYG_SECURITY_SWEEP_REPOS = ""'
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(want_pj SYG_SECURITY_SWEEP_REPOS)" ]; then
  ok "project-select: a project file emptying SYG_SECURITY_SWEEP_REPOS: line names SYG_SECURITY_SWEEP_REPOS"
else
  bad "project-select: project emptied SYG_SECURITY_SWEEP_REPOS" "$OUT"
fi

# An inherited stale record with no project file: the loader clears it (neither
# path through it leaves a line), and with no names listed the hook ignores it.
runproj 'SYG_DISABLE = "security"' '' SYG_ENABLE=security _SYG_CFG_PROJECT_SELECT=/x _SYG_CFG_PROJECT_SELECT_NAMES=SYG_DISABLE
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "project-select: stale inherited _SYG_CFG_PROJECT_SELECT with no project file: loader clears it, no line"
else
  bad "project-select: stale inherited record" "$OUT"
fi
OUT=$(cd "$TMP/sec-repo" && jq -nc '{session_id: "probe", source: "startup"}' \
  | env -u SYG_ENABLE -u SYG_DISABLE -u SYG_PROFILE -u SYG_SECURITY_SWEEP -u SYG_SECURITY_SWEEP_REPOS \
    CLAUDE_PLUGIN_ROOT="$TMP/root" SYG_USER_RULES_DIR="$TMP/rules-linked" SYG_STATE_DIR="$TMP/state" \
    _SYG_CFG_PROJECT_SELECT=/x bash "$HOOK" 2>/dev/null)
if valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "project-select: stale _SYG_CFG_PROJECT_SELECT=/x without a names list straight into the hook: no line"
else
  bad "project-select: stale record straight into the hook" "$OUT"
fi

# A record naming a knob the project did not actually change (its project value
# equals the user value it claims to replace) must not be named by the notice:
# only the value deltas are listed. A record straight into the hook (no
# loader run, the stale-record class) carries such a name beside a real one.
OUT=$(cd "$TMP/sec-repo" && jq -nc '{session_id: "probe", source: "startup"}' \
  | env -u SYG_ENABLE -u SYG_DISABLE -u SYG_PROFILE -u SYG_SECURITY_SWEEP -u SYG_SECURITY_SWEEP_REPOS \
    CLAUDE_PLUGIN_ROOT="$TMP/root" SYG_USER_RULES_DIR="$TMP/rules-linked" SYG_STATE_DIR="$TMP/state" \
    _SYG_CFG_PROJECT_SELECT="$TMP/stale.toml" _SYG_CFG_PROJECT_SELECT_NAMES="SYG_ENABLE SYG_PROFILE" \
    SYG_ENABLE=rules SYG_PROFILE=full \
    _SYG_CFG_USER_SYG_ENABLE=security _SYG_CFG_USER_SYG_PROFILE=full \
    bash "$HOOK" 2>/dev/null)
want_stale=$(printf 'seyag plugin unknown\nSecurity alerts: not checked: %s turns the security sweep off for this repo (sets %s).' "$TMP/stale.toml" "SYG_ENABLE")
if valid && [ "$(ctx)" = "$want_stale" ]; then
  ok "security-off notice names only the project-set knobs whose value differs from user scope"
else
  bad "security-off notice narrowed to the value deltas" "$OUT"
fi

# SYG_COUNCIL_MCP_SERVER via config.toml loader (user, project, env precedence).
runproj 'syg_council_mcp_server = "my-council"' ''
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$COUNCIL_LINE")" ]; then
  ok "config loader: user syg_council_mcp_server announces council line"
else
  bad "config loader: user syg_council_mcp_server" "$OUT"
fi
runproj 'syg_council_mcp_server = "my-council"' 'syg_council_mcp_server = "proj-council"'
want_proj_council='Council MCP server: use server key `proj-council` (tools `mcp__proj-council__*`) with the council skill.'
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$want_proj_council")" ]; then
  ok "config loader: project syg_council_mcp_server overrides user"
else
  bad "config loader: project syg_council_mcp_server override" "$OUT"
fi
runproj 'syg_council_mcp_server = "my-council"' 'syg_council_mcp_server = "proj-council"' SYG_COUNCIL_MCP_SERVER=env-council
want_env_council='Council MCP server: use server key `env-council` (tools `mcp__env-council__*`) with the council skill.'
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$want_env_council")" ]; then
  ok "config loader: env SYG_COUNCIL_MCP_SERVER overrides project"
else
  bad "config loader: env SYG_COUNCIL_MCP_SERVER override" "$OUT"
fi
runproj 'syg_council_mcp_server = "my-council"' 'syg_council_mcp_server = "proj-council"' SYG_COUNCIL_MCP_SERVER=""
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "config loader: empty env SYG_COUNCIL_MCP_SERVER overrides user/project (no line)"
else
  bad "config loader: empty env SYG_COUNCIL_MCP_SERVER override" "$OUT"
fi

# Canaries 10-12 run mutated copies from $TMP/ch, beside a copy of the resolver lib and
# registry, so each copy resolves components the way the real hook does (a copy with no
# lib falls back to the stub, which keeps opt-in security off and made canary 11 vacuous).
mkdir -p "$TMP/ch/lib"
cp "$(dirname "$HOOK")/lib/components.sh" "$TMP/ch/lib/components.sh"
cp "$(dirname "$HOOK")/components.tsv" "$TMP/ch/components.tsv"
# Canary 10: dropping `syg_enabled security` from a temp copy of session-start.sh fails the SYG_DISABLE=security check
sed 's/syg_enabled security/true/' "$HOOK" > "$TMP/ch/hook-no-sec-gate.sh"
if grep -q 'syg_enabled security' "$TMP/ch/hook-no-sec-gate.sh"; then
  bad "canary 10: mutation of syg_enabled security did not apply"
else
  SAVED_HOOK="$HOOK"
  HOOK="$TMP/ch/hook-no-sec-gate.sh"
  runsec startup SYG_ENABLE=security SYG_DISABLE=security
  HOOK="$SAVED_HOOK"
  if [ "$(ctx)" != "seyag plugin unknown" ] && grep -qxF "$WANT_SEC" <<<"$(ctx)"; then
    ok "canary 10: dropping syg_enabled security makes SYG_DISABLE=security row fail as expected"
  else
    bad "canary 10: dropping syg_enabled security did not fail SYG_DISABLE=security check" "$OUT"
  fi
fi

# Canary 11: removing the detached warm launch on exit 124 makes the second-start assertion fail
sed 's/elif \[ "\$SEC_RC" -eq 124 \]; then/elif false; then/' "$HOOK" > "$TMP/ch/hook-no-warm.sh"
if grep -q 'SEC_RC" -eq 124' "$TMP/ch/hook-no-warm.sh"; then
  bad "canary 11: mutation of SEC_RC -eq 124 did not apply"
else
  SAVED_HOOK="$HOOK"
  HOOK="$TMP/ch/hook-no-warm.sh"
  rm -f "$TMP/gh-release-c11" "$TMP/gh-release-c11-2"
  runsec startup SYG_ENABLE=security STUB_GH_HOLD="$TMP/gh-release-c11"
  : > "$TMP/gh-release-c11"
  sleep 3.5
  OUT=$(cd "$TMP/sec-repo" && jq -nc '{session_id: "probe", source: "startup"}' \
    | env -u SYG_MEM_GATE_CMD -u SYG_LONG_JOB_CMD -u SYG_CROSS_REVIEW_CMD -u SYG_POSTURE_CMD -u SYG_COUNCIL_MCP_SERVER \
      -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_SECURITY_SWEEP -u SYG_SECURITY_SWEEP_REPOS \
      CLAUDE_PLUGIN_ROOT="$TMP/root" SYG_USER_RULES_DIR="$TMP/rules-linked" SYG_STATE_DIR="$TMP/state" \
      XDG_STATE_HOME="$TMP/sec-state" SECURITY_SWEEP_GH="$TMP/sec-bin/gh" \
      SYG_ENABLE=security STUB_GH_HOLD="$TMP/gh-release-c11-2" bash "$HOOK" 2>/dev/null)
  : > "$TMP/gh-release-c11-2"
  HOOK="$SAVED_HOOK"
  if [ ! -s "$SEC_CACHE" ] && ! grep -qxF "$WANT_SEC" <<<"$(ctx)"; then
    ok "canary 11: removing warm launch makes second-start assertion fail as expected"
  else
    bad "canary 11: removing warm launch did not fail second-start assertion" "$OUT"
  fi
fi

# Canary 12: reverting "--repo=$_syg_r" to -R "$_syg_r" makes the leading-dash SYG_SECURITY_SWEEP_REPOS assertion fail
sed 's/"--repo=\$_syg_r"/-R "$_syg_r"/' "$HOOK" > "$TMP/ch/hook-dash-repo.sh"
if grep -q -- '--repo=\$_syg_r' "$TMP/ch/hook-dash-repo.sh"; then
  bad "canary 12: mutation of --repo=\$_syg_r did not apply"
else
  SAVED_HOOK="$HOOK"
  HOOK="$TMP/ch/hook-dash-repo.sh"
  runsec startup SYG_ENABLE=security SYG_SECURITY_SWEEP_REPOS="-bad/x example-org/widget"
  HOOK="$SAVED_HOOK"
  if [ "$RC" = 0 ] && [ "$(ctx)" = "seyag plugin unknown" ] && ! grep -qxF "$WANT_SEC" <<<"$(ctx)"; then
    ok "canary 12: reverting --repo=\$_syg_r to -R \"\$_syg_r\" makes leading-dash repo row fail as expected"
  else
    bad "canary 12: reverting --repo=\$_syg_r did not fail leading-dash repo assertion" "$OUT"
  fi
fi

# SYG_STABLE_PROMPT=1 (TASK-364): the sweep line carries live alert counts, so it is replaced by a
# fixed pointer line and the sweep never runs. The stub prints a different count on every call and
# records each call, so a run that invoked it would vary and leave a trace.
mkdir -p "$TMP/root-stub/bin" "$TMP/root-stub/rules"
cp "$TMP/root/rules/core.md" "$TMP/root-stub/rules/core.md"
cat > "$TMP/root-stub/bin/security-sweep" <<EOF
#!/bin/bash
echo "\$*" >> "$TMP/stub-sweep-calls"
n=\$(wc -l < "$TMP/stub-sweep-calls")
echo "security: example-org/widget: \$n code-scanning (\$n critical) — dispositions per skill seyag:security-sweep"
EOF
chmod +x "$TMP/root-stub/bin/security-sweep"
runstub() { # $1 source, rest = env assignments → sets OUT, RC
  local src=$1
  shift
  OUT=$(jq -nc --arg s "$src" '{session_id: "probe", source: $s}' \
    | env -u SYG_MEM_GATE_CMD -u SYG_LONG_JOB_CMD -u SYG_CROSS_REVIEW_CMD -u SYG_POSTURE_CMD -u SYG_CARRIED_LOWS_FILE -u SYG_COUNCIL_MCP_SERVER \
      -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_SECURITY_SWEEP -u SYG_SECURITY_SWEEP_REPOS \
      CLAUDE_PLUGIN_ROOT="$TMP/root-stub" SYG_USER_RULES_DIR="$TMP/rules-linked" SYG_STATE_DIR="$TMP/state" "$@" bash "$HOOK" 2>/dev/null)
  RC=$?
}
WANT_STABLE_SEC="Security alerts: not checked at session start (SYG_STABLE_PROMPT=1); run security-sweep --session-line for the current count."
rm -f "$TMP/stub-sweep-calls"
runstub startup SYG_ENABLE=security SYG_STABLE_PROMPT=1
OUT1=$OUT RC1=$RC
runstub startup SYG_ENABLE=security SYG_STABLE_PROMPT=1
if [ "$RC1" = 0 ] && [ "$RC" = 0 ] && [ "$OUT1" = "$OUT" ] && valid \
  && [ "$(ctx)" = "seyag plugin unknown
$WANT_STABLE_SEC" ] && [ ! -e "$TMP/stub-sweep-calls" ]; then
  ok "SYG_STABLE_PROMPT=1 startup: byte-identical output with the fixed Security line, sweep never invoked"
else
  bad "SYG_STABLE_PROMPT=1 startup with a varying sweep stub (calls: $(cat "$TMP/stub-sweep-calls" 2>/dev/null | wc -l))" "$OUT"
fi
runstub clear SYG_ENABLE=security SYG_SECURITY_SWEEP_REPOS="example-org/widget other-org/gadget" SYG_STABLE_PROMPT=1
WANT_SCOPED_SEC="Security alerts: not checked at session start (SYG_STABLE_PROMPT=1); run security-sweep --session-line --repo=example-org/widget --repo=other-org/gadget for the current count."
if [ "$RC" = 0 ] && [ "$(ctx | tail -1)" = "$WANT_SCOPED_SEC" ] && [ ! -e "$TMP/stub-sweep-calls" ]; then
  ok "SYG_STABLE_PROMPT=1 clear with SYG_SECURITY_SWEEP_REPOS: fixed Security line naming the same --repo scope, sweep never invoked"
else
  bad "SYG_STABLE_PROMPT=1 clear with SYG_SECURITY_SWEEP_REPOS" "$OUT"
fi
rm -f "$TMP/stub-sweep-calls"
runstub startup SYG_SECURITY_SWEEP=1 SYG_STABLE_PROMPT=1
OUT1=$OUT RC1=$RC
runstub startup SYG_SECURITY_SWEEP=1 SYG_STABLE_PROMPT=1
if [ "$RC1" = 0 ] && [ "$RC" = 0 ] && [ "$OUT1" = "$OUT" ] && valid \
  && [ "$(ctx)" = "seyag plugin unknown
$WANT_STABLE_SEC
$WANT_SEC_DEP" ] && [ ! -e "$TMP/stub-sweep-calls" ]; then
  ok "SYG_STABLE_PROMPT=1 with deprecated SYG_SECURITY_SWEEP=1: byte-identical output with fixed pointer + deprecation line, sweep never invoked"
else
  bad "SYG_STABLE_PROMPT=1 with deprecated SYG_SECURITY_SWEEP=1" "$OUT"
fi
# Not exactly 1, or the sweep not configured: nothing changes.
rm -f "$TMP/stub-sweep-calls"
runstub startup SYG_ENABLE=security SYG_STABLE_PROMPT=0
if [ "$RC" = 0 ] && [[ "$(ctx | tail -1)" == "security: example-org/widget: 1 code-scanning"* ]] && [ "$(wc -l < "$TMP/stub-sweep-calls")" = 1 ]; then
  ok "SYG_STABLE_PROMPT=0 startup: the sweep stub's own line appears (existing behaviour)"
else
  bad "SYG_STABLE_PROMPT=0 startup" "$OUT"
fi
rm -f "$TMP/stub-sweep-calls"
runstub startup SYG_ENABLE=security
if [ "$RC" = 0 ] && [[ "$(ctx | tail -1)" == "security: example-org/widget: 1 code-scanning"* ]] && [ "$(wc -l < "$TMP/stub-sweep-calls")" = 1 ]; then
  ok "switch unset startup: the sweep stub's own line appears (existing behaviour)"
else
  bad "switch unset startup" "$OUT"
fi
rm -f "$TMP/stub-sweep-calls"
runstub startup SYG_STABLE_PROMPT=1
if [ "$RC" = 0 ] && [ "$(ctx)" = "seyag plugin unknown" ] && [ ! -e "$TMP/stub-sweep-calls" ]; then
  ok "SYG_STABLE_PROMPT=1 with the sweep not configured: no security line at all"
else
  bad "SYG_STABLE_PROMPT=1 with the sweep not configured" "$OUT"
fi
runstub startup SYG_ENABLE=security SYG_STABLE_PROMPT=1 SYG_DISABLE=security
if [ "$RC" = 0 ] && [ "$(ctx)" = "seyag plugin unknown" ] && [ ! -e "$TMP/stub-sweep-calls" ]; then
  ok "SYG_STABLE_PROMPT=1 with the security component disabled: no security line"
else
  bad "SYG_STABLE_PROMPT=1 with the security component disabled" "$OUT"
fi

# driver-lines component (TASK-368): the memory-gate, long-job, cross-family review and pick-command
# lines are driver-only, so a headless-worker launcher sets SYG_DISABLE=driver-lines; every other line
# stays, and SYG_STABLE_PROMPT=1 (byte-stability only) and every profile keep all four.
for _pair in "SYG_MEM_GATE_CMD=mem-gate --ok|Memory gate:" "SYG_LONG_JOB_CMD=long-job-run|Long jobs" \
  "SYG_CROSS_REVIEW_CMD=xfam-route --for review|Cross-family review:" "SYG_PICK_CMD=pick-note|Pick command:"; do
  _assign=${_pair%%|*}
  _label=${_pair#*|}
  runenv startup "$TMP/rules-linked" "$_assign"
  if [ "$RC" = 0 ] && grep -qF "$_label" <<<"$(ctx)"; then
    ok "${_assign%%=*} by default: the '$_label' line is present"
  else
    bad "${_assign%%=*} by default: expected the '$_label' line" "$OUT"
  fi
  runenv startup "$TMP/rules-linked" "$_assign" SYG_DISABLE=driver-lines
  if [ "$RC" = 0 ] && [ "$(ctx)" = "seyag plugin unknown" ]; then
    ok "${_assign%%=*} with SYG_DISABLE=driver-lines: the '$_label' line is absent (version line only)"
  else
    bad "${_assign%%=*} with SYG_DISABLE=driver-lines: expected the version line only" "$OUT"
  fi
done
runenv compact "$TMP/rules-linked" SYG_DISABLE=driver-lines SYG_MEM_GATE_CMD="mem-gate --ok" SYG_LONG_JOB_CMD="long-job-run" \
  SYG_CROSS_REVIEW_CMD="xfam-route --for review" SYG_PICK_CMD="pick-note"
if [ "$RC" = 0 ] && grep -q 'POST-COMPACTION RECOVERY' <<<"$(ctx)" \
  && ! grep -qE 'Memory gate:|Long jobs|Cross-family review:|Pick command:' <<<"$(ctx)"; then
  ok "SYG_DISABLE=driver-lines compact: checklist kept, none of the four driver-only lines"
else
  bad "SYG_DISABLE=driver-lines compact with all four set" "$OUT"
fi
runenv startup "$TMP/rules-linked" SYG_DISABLE=driver-lines SYG_POSTURE_CMD="posture-cmd --show"
if [ "$RC" = 0 ] && grep -qF 'Model posture: run `posture-cmd --show`' <<<"$(ctx)"; then
  ok "SYG_DISABLE=driver-lines keeps the Model posture line (scope is exactly the four lines)"
else
  bad "SYG_DISABLE=driver-lines with SYG_POSTURE_CMD: expected the Model posture line" "$OUT"
fi
all_four() {
  grep -qF 'Memory gate:' <<<"$(ctx)" && grep -qF 'Long jobs' <<<"$(ctx)" \
    && grep -qF 'Cross-family review:' <<<"$(ctx)" && grep -qF 'Pick command:' <<<"$(ctx)"
}
for _knob in SYG_STABLE_PROMPT=1 SYG_PROFILE=guards SYG_PROFILE=none CLAUDE_CODE_ENTRYPOINT=sdk-cli; do
  runenv startup "$TMP/rules-linked" "$_knob" SYG_MEM_GATE_CMD="mem-gate --ok" SYG_LONG_JOB_CMD="long-job-run" \
    SYG_CROSS_REVIEW_CMD="xfam-route --for review" SYG_PICK_CMD="pick-note"
  case "$_knob" in
    SYG_STABLE_PROMPT=1) _row="SYG_STABLE_PROMPT=1 alone keeps all four driver lines (the knob is byte-stability only)" ;;
    CLAUDE_CODE_ENTRYPOINT=sdk-cli) _row="a headless run (CLAUDE_CODE_ENTRYPOINT=sdk-cli) keeps all four driver lines (its launcher disables them explicitly)" ;;
    *) _row="$_knob keeps all four driver lines" ;;
  esac
  if [ "$RC" = 0 ] && all_four; then
    ok "$_row"
  else
    bad "$_row" "$OUT"
  fi
done

# SYG_BROAD_WALK_MOUNT_DIR: a set value that watches nothing (relative after ~
# expansion, or normalizing to / or //) warns on startup, clear and compact
# when broad-walk-guard is enabled, without echoing the configured value.
# Unset, empty, valid ~/ or absolute values, SYG_DISABLE=broad-walk-guard and
# resume stay silent; unset and empty do not start python3.
MNT_REL_WARN='broad-walk-guard is watching no mount: SYG_BROAD_WALK_MOUNT_DIR is a relative path. Tell the owner; it is read from the environment only and needs an absolute directory below /.'
MNT_ROOT_WARN='broad-walk-guard is watching no mount: SYG_BROAD_WALK_MOUNT_DIR resolves to the filesystem root. Tell the owner; it is read from the environment only and needs an absolute directory below /.'

runenv startup "$TMP/rules-linked" SYG_BROAD_WALK_MOUNT_DIR="relative/example-share"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$MNT_REL_WARN")" ] \
  && ! grep -qF "example-share" <<<"$(ctx)"; then
  ok "SYG_BROAD_WALK_MOUNT_DIR relative value on startup: warns without echoing value"
else
  bad "SYG_BROAD_WALK_MOUNT_DIR relative value on startup: expected relative warning" "$OUT"
fi

runenv clear "$TMP/rules-linked" SYG_BROAD_WALK_MOUNT_DIR="relative/example-share"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$MNT_REL_WARN")" ]; then
  ok "SYG_BROAD_WALK_MOUNT_DIR relative value on clear: warns"
else
  bad "SYG_BROAD_WALK_MOUNT_DIR relative value on clear: expected relative warning" "$OUT"
fi

runenv compact "$TMP/rules-linked" SYG_BROAD_WALK_MOUNT_DIR="/"
if [ "$RC" = 0 ] && valid && grep -q '^POST-COMPACTION RECOVERY' <<<"$(ctx)" \
  && [ "$(ctx | tail -1)" = "$MNT_ROOT_WARN" ]; then
  ok "SYG_BROAD_WALK_MOUNT_DIR=/ on compact: checklist then root warning"
else
  bad "SYG_BROAD_WALK_MOUNT_DIR=/ on compact: expected checklist + root warning" "$OUT"
fi

runenv startup "$TMP/rules-linked" SYG_BROAD_WALK_MOUNT_DIR="//"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "$(printf 'seyag plugin unknown\n%s' "$MNT_ROOT_WARN")" ]; then
  ok "SYG_BROAD_WALK_MOUNT_DIR=// on startup: warns as filesystem root"
else
  bad "SYG_BROAD_WALK_MOUNT_DIR=// on startup: expected root warning" "$OUT"
fi

runenv startup "$TMP/rules-linked" HOME="$TMP/fakehome" SYG_BROAD_WALK_MOUNT_DIR="~/mnt"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_BROAD_WALK_MOUNT_DIR=~/mnt on startup: silent (version line only)"
else
  bad "SYG_BROAD_WALK_MOUNT_DIR=~/mnt on startup: expected version line only" "$OUT"
fi

runenv startup "$TMP/rules-linked" SYG_BROAD_WALK_MOUNT_DIR="/mnt/example-share"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_BROAD_WALK_MOUNT_DIR absolute path below / on startup: silent (version line only)"
else
  bad "SYG_BROAD_WALK_MOUNT_DIR absolute path below / on startup: expected version line only" "$OUT"
fi

# Unset and empty stay silent and do not start python3.
mkdir -p "$TMP/nopy"
cat >"$TMP/nopy/python3" <<EOF
#!/bin/bash
: >"$TMP/nopy-called"
exit 1
EOF
chmod +x "$TMP/nopy/python3"

rm -f "$TMP/nopy-called"
runenv startup "$TMP/rules-linked" PATH="$TMP/nopy:$PATH"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ] && [ ! -e "$TMP/nopy-called" ]; then
  ok "SYG_BROAD_WALK_MOUNT_DIR unset on startup: silent, python3 not started"
else
  bad "SYG_BROAD_WALK_MOUNT_DIR unset on startup: expected silent without starting python3" "$OUT"
fi

rm -f "$TMP/nopy-called"
runenv startup "$TMP/rules-linked" PATH="$TMP/nopy:$PATH" SYG_BROAD_WALK_MOUNT_DIR=""
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ] && [ ! -e "$TMP/nopy-called" ]; then
  ok "SYG_BROAD_WALK_MOUNT_DIR empty on startup: silent, python3 not started"
else
  bad "SYG_BROAD_WALK_MOUNT_DIR empty on startup: expected silent without starting python3" "$OUT"
fi

runenv startup "$TMP/rules-linked" SYG_DISABLE=broad-walk-guard SYG_BROAD_WALK_MOUNT_DIR="relative/example-share"
if [ "$RC" = 0 ] && valid && [ "$(ctx)" = "seyag plugin unknown" ]; then
  ok "SYG_BROAD_WALK_MOUNT_DIR relative with SYG_DISABLE=broad-walk-guard: silent"
else
  bad "SYG_BROAD_WALK_MOUNT_DIR with SYG_DISABLE=broad-walk-guard: expected version line only" "$OUT"
fi

runenv resume "$TMP/rules-linked" SYG_BROAD_WALK_MOUNT_DIR="relative/example-share"
if [ "$RC" = 0 ] && [ -z "$OUT" ]; then
  ok "SYG_BROAD_WALK_MOUNT_DIR relative on resume: silent (no output)"
else
  bad "SYG_BROAD_WALK_MOUNT_DIR relative on resume: expected empty output" "$OUT"
fi

# compact-streak: the last three compactions each followed by fewer than 10 calls → one line, once per
# session, telling the session to name /clear. streak_log OUT [-t TRIGGER] [-k K] [-x] N...: two calls at
# 200000, then for each N a compact_boundary and 1 + N calls (the rebuild at 150000, the last at 180000,
# the ones between rising evenly; N 0 is one call at 150000), then one more boundary unless -x. -t sets
# every boundary's trigger (default auto); -k K makes boundary K (1-based; the trailing one counts) manual.
SL_OUT="" SL_I=0 SL_C=0 SL_B=0
sl_stamp() { printf -v SL_TS '2026-09-24T%02d:%02d:00Z' $((SL_I / 60)) $((SL_I % 60)); }
sl_call() { # context
  SL_I=$((SL_I + 1)); SL_C=$((SL_C + 1)); sl_stamp
  printf '{"type":"assistant","timestamp":"%s","requestId":"r%d","message":{"id":"m%d","model":"claude-opus-5-6","usage":{"input_tokens":0,"output_tokens":10,"cache_read_input_tokens":%d,"cache_creation_input_tokens":0}}}\n' \
    "$SL_TS" "$SL_C" "$SL_C" "$1" >>"$SL_OUT"
}
sl_bound() { # trigger
  SL_I=$((SL_I + 1)); SL_B=$((SL_B + 1)); sl_stamp
  printf '{"type":"system","subtype":"compact_boundary","timestamp":"%s","uuid":"b%d","compactMetadata":{"trigger":"%s","postTokens":20000}}\n' \
    "$SL_TS" "$SL_B" "$1" >>"$SL_OUT"
}
streak_log() {
  local trig=auto kman=0 trail=1 b=0 n j
  SL_OUT=$1
  shift
  : >"$SL_OUT"
  SL_I=0 SL_C=0 SL_B=0
  while [ $# -gt 0 ]; do
    case $1 in
      -t) trig=$2; shift 2 ;;
      -k) kman=$2; shift 2 ;;
      -x) trail=0; shift ;;
      *) break ;;
    esac
  done
  sl_call 200000
  sl_call 200000
  for n in "$@"; do
    b=$((b + 1))
    sl_bound "$([ "$b" = "$kman" ] && echo manual || echo "$trig")"
    if [ "$n" = 0 ]; then
      sl_call 150000
    else
      for ((j = 0; j <= n; j++)); do sl_call $((150000 + 30000 * j / n)); done
    fi
  done
  if [ "$trail" = 1 ]; then
    b=$((b + 1))
    sl_bound "$([ "$b" = "$kman" ] && echo manual || echo "$trig")"
  fi
}
runlog() { # SESSION LOG [NAME=value env…] → sets OUT, RC; a compact start with rules off unless the env turns them on
  local sid=$1 log=$2
  shift 2
  OUT=$(jq -nc --arg s "$sid" --arg t "$log" '{session_id: $s, source: "compact", transcript_path: $t}' \
    | env -u SYG_MEM_GATE_CMD -u SYG_LONG_JOB_CMD -u SYG_CROSS_REVIEW_CMD -u SYG_POSTURE_CMD -u SYG_TASK_CLAIM_CMD -u SYG_TASK_NEW_CMD -u SYG_CARRIED_LOWS_FILE -u SYG_COUNCIL_MCP_SERVER -u SYG_PICK_CMD -u SYG_BROAD_WALK_MOUNT_DIR \
      CLAUDE_PLUGIN_ROOT="$TMP/root" SYG_USER_RULES_DIR="$TMP/rules-linked" SYG_STATE_DIR="$TMP/state" SYG_DISABLE=rules "$@" bash "$HOOK" 2>/dev/null)
  RC=$?
}
EXP_STREAK='Compaction streak: the last 3 compactions of this session were followed by only 5, 3 and 8 calls. The context is already about 150k tokens right after a compaction, with about 30k of room before the next one, so compacting again buys little. At the next clean boundary, write the handoff to disk and name /clear, not /compact.'
SL="$TMP/streak-538.jsonl"
streak_log "$SL" 5 3 8
runlog streak-a "$SL"
[ "$RC" = 0 ] && [ "$(ctx)" = "$EXP_STREAK" ] && [ -e "$TMP/state/compact-streak-streak-a" ] \
  && ok "compact-streak: 5 3 8 gives the line and leaves the once-per-session marker" \
  || bad "compact-streak 5 3 8: expected the line and a marker" "$OUT"
# Deep-line row: a transcript line nested too deep is skipped like a broken one, so the streak
# still prints. The good transcript and the same file with a deep line after its first line
# must both give the line; two session ids keep the once-per-session markers apart. The stack
# is pinned for the hook run only (in a subshell, status checked): how deep is too deep follows
# the stack size.
DEEP_LINE=$(printf '{"type":"x","usage":%s}' "$(deep_json)")
{ head -n 1 "$SL"; printf '%s\n' "$DEEP_LINE"; tail -n +2 "$SL"; } >"$TMP/streak-538-deep.jsonl"
for dv in "streak-deep-base:$SL" "streak-deep-deep:$TMP/streak-538-deep.jsonl"; do
  dsid=${dv%%:*} dlog=${dv#*:}
  dres=$( (ulimit -Ss 8192 || exit 99; runlog "$dsid" "$dlog"; printf '%s %s' "$RC" "$OUT") ); pin=$?
  RC=${dres%% *}; OUT=${dres#* }
  [ "$pin" = 0 ] && [ "$RC" = 0 ] && [ "$(ctx)" = "$EXP_STREAK" ] \
    && ok "compact-streak: 5 3 8 still gives the line when the transcript has a deep line (${dsid#streak-deep-})" \
    || bad "compact-streak 5 3 8 with a deep line (${dsid#streak-deep-}): expected the line (pin=$pin rc=$RC)" "$OUT"
done
runlog streak-a "$SL"
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "compact-streak: the same session again gives nothing" || bad "compact-streak repeat: expected empty output" "$OUT"
SL2="$TMP/streak-538-nolast.jsonl"
streak_log "$SL2" -x 5 3 8
runlog streak-b "$SL2"
[ "$RC" = 0 ] && [ "$(ctx)" = "$EXP_STREAK" ] && ok "compact-streak: without the last boundary, same line" || bad "compact-streak without last boundary: expected the line" "$OUT"
SL3="$TMP/streak-5-30-8.jsonl"
streak_log "$SL3" 5 30 8
runlog streak-c "$SL3"
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "compact-streak: 5 30 8 gives nothing" || bad "compact-streak 5 30 8: expected empty output" "$OUT"
SL4="$TMP/streak-53.jsonl"
streak_log "$SL4" 5 3
runlog streak-e "$SL4"
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "compact-streak: 5 3 (two runs) gives nothing" || bad "compact-streak 5 3: expected empty output" "$OUT"
SL5="$TMP/streak-30-538.jsonl"
streak_log "$SL5" 30 5 3 8
runlog streak-f "$SL5"
[ "$RC" = 0 ] && [ "$(ctx)" = "$EXP_STREAK" ] && ok "compact-streak: 30 5 3 8 gives the line for the last three" || bad "compact-streak 30 5 3 8: expected the line" "$OUT"
SL6="$TMP/streak-manual.jsonl"
streak_log "$SL6" -t manual 5 3 8
runlog streak-g "$SL6"
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "compact-streak: every compaction manual gives nothing" || bad "compact-streak manual: expected empty output" "$OUT"
SL7="$TMP/streak-k1.jsonl"
streak_log "$SL7" -k 1 5 3 8
runlog streak-k1 "$SL7"
[ "$RC" = 0 ] && [ "$(ctx)" = "$EXP_STREAK" ] && ok "compact-streak: only the first boundary manual still gives the line" || bad "compact-streak first boundary manual: expected the line" "$OUT"
SL8="$TMP/streak-k2.jsonl"
streak_log "$SL8" -k 2 5 3 8
runlog streak-k2 "$SL8"
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "compact-streak: only the second boundary manual gives nothing" || bad "compact-streak second boundary manual: expected empty output" "$OUT"
SL9="$TMP/streak-k4.jsonl"
streak_log "$SL9" -k 4 5 3 8
runlog streak-k4 "$SL9"
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "compact-streak: only the last, pending boundary manual gives nothing" || bad "compact-streak last boundary manual: expected empty output" "$OUT"
SL10="$TMP/streak-rebuilt.jsonl"
streak_log "$SL10" -x 30 5 3 0
runlog streak-s "$SL10"
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "compact-streak: 30 5 3 and a compaction that only has its rebuild call gives nothing" || bad "compact-streak 30 5 3 0: expected empty output" "$OUT"
SL11="$TMP/streak-538-rebuilt.jsonl"
streak_log "$SL11" -x 5 3 8 0
runlog streak-t "$SL11"
[ "$RC" = 0 ] && [ "$(ctx)" = "$EXP_STREAK" ] && ok "compact-streak: 5 3 8 and a compaction that only has its rebuild call gives the same line" || bad "compact-streak 5 3 8 0: expected the line" "$OUT"
SL12="$TMP/streak-long.jsonl"
{ printf '{"type":"filler","pad":"'; head -c 17000000 /dev/zero | tr '\0' x; printf '"}\n'; cat "$SL"; } >"$SL12"
runlog streak-u "$SL12"
[ "$RC" = 0 ] && [ "$(ctx)" = "$EXP_STREAK" ] && ok "compact-streak: a log longer than the tail still gives the line" || bad "compact-streak long log: expected the line" "$OUT"
{ cat "$SL"; printf '{"type":"filler","pad":"'; head -c 17000000 /dev/zero | tr '\0' x; printf '"}\n'; } >"$SL12"
runlog streak-v "$SL12"
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "compact-streak: a streak before the tail gives nothing" || bad "compact-streak before the tail: expected empty output" "$OUT"
rm -f "$SL12"
runlog streak-h "$SL" SYG_DISABLE=rules,compact-streak
[ "$RC" = 0 ] && [ -z "$OUT" ] && [ ! -e "$TMP/state/compact-streak-streak-h" ] \
  && ok "SYG_DISABLE=rules,compact-streak: no line and no marker file" || bad "compact-streak disabled: expected empty output and no marker" "$OUT"
runlog streak-i "$SL" SYG_DISABLE=rules,compact-notice
[ "$RC" = 0 ] && [ "$(ctx)" = "$EXP_STREAK" ] && ok "SYG_DISABLE=rules,compact-notice: the line still comes" || bad "compact-streak with compact-notice off: expected the line" "$OUT"
runlog streak-j "$SL" SYG_ROLE_HEADLESS=1
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "compact-streak: a headless run gives nothing" || bad "compact-streak headless: expected empty output" "$OUT"
mkdir -p "$TMP/state-real" && ln -s "$TMP/state-real" "$TMP/state-link"
runlog streak-q "$SL" SYG_STATE_DIR="$TMP/state-link"
[ "$RC" = 0 ] && [ -z "$OUT" ] && [ -z "$(ls -A "$TMP/state-real")" ] \
  && ok "compact-streak: a symlinked state dir gives nothing and writes no marker" || bad "compact-streak symlinked state dir: expected empty output and no marker" "$OUT"
mkdir -p "$TMP/state/compact-streak-streak-r"
runlog streak-r "$SL"
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "compact-streak: a marker path that is taken gives nothing" || bad "compact-streak taken marker: expected empty output" "$OUT"
ln -s "$TMP/state-dangling" "$TMP/state/compact-streak-streak-w"
runlog streak-w "$SL"
[ "$RC" = 0 ] && [ -z "$OUT" ] && [ ! -e "$TMP/state-dangling" ] \
  && ok "compact-streak: a symlink at the marker path gives nothing and is not followed" || bad "compact-streak symlinked marker: expected empty output and no target" "$OUT"
runlog streak-l "$TMP/no-such-transcript.jsonl"
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "compact-streak: a missing log path gives nothing and exits 0" || bad "compact-streak missing log: expected empty output, exit 0" "$OUT"
runlog streak-m "$SL" SYG_DISABLE=
[ "$RC" = 0 ] && grep -q '^POST-COMPACTION RECOVERY' <<<"$(ctx)" && [ "$(ctx | tail -n 1)" = "$EXP_STREAK" ] \
  && ok "compact-streak with rules on: the checklist first, the line last" || bad "compact-streak with rules on: expected checklist then the line" "$OUT"
SLT="$TMP/streak-cut.jsonl"
cp "$SL" "$SLT"
printf '%s' '{"type":"assistant","timestamp":"2026-09-24T09:00:00Z","requestId":"r99","message":{"id":"m99","model":"claude-opus-5-6","usage":{"input_tokens":0,"output_tokens":10,"cache_read_input_tokens":18' >>"$SLT"
runlog streak-n "$SLT"
[ "$RC" = 0 ] && [ "$(ctx)" = "$EXP_STREAK" ] && ok "compact-streak: a log whose last line is cut in half still gives the line" || bad "compact-streak cut last line: expected the line" "$OUT"
OUT=$(jq -nc --arg t "$SL" '{session_id: "streak-p", source: "startup", transcript_path: $t}' \
  | env -u SYG_MEM_GATE_CMD -u SYG_LONG_JOB_CMD -u SYG_CROSS_REVIEW_CMD -u SYG_POSTURE_CMD -u SYG_TASK_CLAIM_CMD -u SYG_TASK_NEW_CMD -u SYG_CARRIED_LOWS_FILE -u SYG_COUNCIL_MCP_SERVER -u SYG_PICK_CMD -u SYG_BROAD_WALK_MOUNT_DIR \
    CLAUDE_PLUGIN_ROOT="$TMP/root" SYG_USER_RULES_DIR="$TMP/rules-linked" SYG_STATE_DIR="$TMP/state" SYG_DISABLE=rules bash "$HOOK" 2>/dev/null)
[ "$?" = 0 ] && ! grep -q 'Compaction streak:' <<<"$OUT" && ok "compact-streak: a startup source gets no streak line" || bad "compact-streak on startup: expected no streak line" "$OUT"

exit $fail
