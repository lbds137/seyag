#!/bin/bash
# Fixture check for tests/replay-hook.sh — self-contained, uses a synthetic
# projects dir, never touches real session logs.
# Usage: tests/replay-hook.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1
# The knob changes what lossy-pipe-guard, the hook replayed here, prints.
unset SYG_LOSSY_PIPE_REWRITE

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
RH="$REPO/tests/replay-hook.sh"

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

mkdir -p "$T/proj-slug"
cat > "$T/proj-slug/session1.jsonl" <<'EOF'
this line is not JSON at all
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"gh pr view 1 --json title | head -5"}}]}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"ls -la"}}]}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git status --short"}}]}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"ls"}},{"type":"tool_use","name":"Read","input":{"file_path":"/tmp/x"}}]}}
EOF

mkdir -p "$T/proj-slug/sess-uuid/subagents"
cat > "$T/proj-slug/sess-uuid/subagents/agent-a1.jsonl" <<'EOF'
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"gh pr view 2 --json title | head -5"}}]}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]}}
EOF

mkdir -p "$T/proj-slug/mined-corpus/reports"
cat > "$T/proj-slug/mined-corpus/reports/r.jsonl" <<'EOF'
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"gh pr view 3 --json title | head -5"}}]}}
EOF

# Positive control: lossy-pipe-guard blocks this exact shape directly.
jq -n '{tool_name:"Bash",tool_input:{command:"gh pr view 1 --json title | head -5"}}' \
  | env -u CLAUDE_PROJECT_DIR bash "$REPO/plugins/seyag/hooks/lossy-pipe-guard.sh" >/dev/null 2>&1
[ $? -ne 0 ] && ok "positive control: lossy-pipe-guard blocks the fixture's gh|head command directly" \
  || bad "positive control: lossy-pipe-guard did not block the fixture command"

out=$("$RH" lossy-pipe-guard --since 1 --slug proj-slug --projects-dir "$T")
grep -qF "gh pr view 1 --json title | head -5" <<<"$out" \
  && ok "blocked command text appears in output" || bad "blocked command text missing"
# 3 original commands + the extra Bash block in the two-tool_use entry = 4,
# plus 2 commands in the subagent transcript = 6; the malformed line, the
# non-Bash (Read) block, and the mined-corpus report entry do not count.
# Of the 6, the top-level "gh pr view 1" and the subagent "gh pr view 2" are
# blocked = 2/6.
_pipe_out=$(tail -1 <<<"$out") && grep -qxF "replay-hook: lossy-pipe-guard: 2/6 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "summary line: 2/6 blocked across 2 files (subagent transcript replayed, mined-corpus report excluded)" \
  || bad "summary line: $(echo "$out" | tail -1)"
grep -qF "gh pr view 2 --json title | head -5" <<<"$out" \
  && ok "subagent blocked command text appears in output" || bad "subagent blocked command text missing"
_pipe_out=$(grep -A1 -xF "command: gh pr view 2 --json title | head -5" <<<"$out") && grep -qxF "slug: proj-slug (subagent)" <<<"$_pipe_out" \
  && ok "subagent block is labelled slug: proj-slug (subagent)" || bad "subagent (subagent) label missing"
_pipe_out=$(grep -A1 -xF "command: gh pr view 1 --json title | head -5" <<<"$out") && grep -qxF "slug: proj-slug" <<<"$_pipe_out" \
  && ok "top-level block still shows exact slug: proj-slug (no suffix)" || bad "top-level exact slug line missing"
grep -qF "gh pr view 3" <<<"$out" \
  && bad "mined-corpus command leaked into output" || ok "mined-corpus command (gh pr view 3) not replayed"

# A guard that offers a rewrite (exit 2 plus updatedInput) is counted apart.
outrw=$(SYG_LOSSY_PIPE_REWRITE=1 PATH="$REPO/plugins/seyag/bin:$PATH" "$RH" lossy-pipe-guard --since 1 --slug proj-slug --projects-dir "$T")
_pipe_out=$(grep -A3 -xF -- "--- rewritten ---" <<<"$outrw") \
  && [ "$(grep -A3 -xF "command: gh pr view 1 --json title | head -5" <<<"$_pipe_out")" = "command: gh pr view 1 --json title | head -5
to: gh pr view 1 --json title | keep-tail --head 5
slug: proj-slug" ] \
  && ! grep -qF -- "--- blocked ---" <<<"$outrw" \
  && ok "rewritten section: header, command, new command, slug; no blocked section" \
  || bad "rewritten section: $outrw"
_pipe_out=$(tail -1 <<<"$outrw") && grep -qxF "replay-hook: lossy-pipe-guard: 0/6 commands blocked, 2 rewritten across 2 files" <<<"$_pipe_out" \
  && ok "summary line counts 2 rewritten apart from 0 blocked" || bad "rewritten summary line: $_pipe_out"
grep -qF "rewritten" <<<"$out" \
  && bad "a run with no rewrite mentions one" || ok "a run with no rewrite keeps the old summary and sections"

outall=$("$RH" lossy-pipe-guard --since 1 --projects-dir "$T")
_pipe_out=$(tail -1 <<<"$outall") && grep -qxF "replay-hook: lossy-pipe-guard: 2/6 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "all-slugs run: 2/6 blocked across 2 files (depth arithmetic holds without --slug)" \
  || bad "all-slugs summary line: $(echo "$outall" | tail -1)"

# Trailing slash on --projects-dir must not break the slug strip.
outslash=$("$RH" lossy-pipe-guard --since 1 --slug proj-slug --projects-dir "$T/")
_pipe_out=$(tail -1 <<<"$outslash") && grep -qxF "replay-hook: lossy-pipe-guard: 2/6 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "trailing-slash --projects-dir: 2/6 blocked across 2 files" \
  || bad "trailing-slash --projects-dir summary line: $(echo "$outslash" | tail -1)"
_pipe_out=$(grep -A1 -xF "command: gh pr view 2 --json title | head -5" <<<"$outslash") && grep -qxF "slug: proj-slug (subagent)" <<<"$_pipe_out" \
  && ok "trailing-slash --projects-dir: subagent block still labelled slug: proj-slug (subagent)" \
  || bad "trailing-slash --projects-dir: subagent (subagent) label missing"

# The --slug mode above inserts its own "/$SLUG" onto PROJECTS_DIR, so a
# trailing slash there happens to cancel out in the rel-strip regardless of
# normalization. All-slugs mode uses SEARCH_ROOT=$PROJECTS_DIR directly, so
# it is the case that actually exercises PROJECTS_DIR=${PROJECTS_DIR%/}.
outallslash=$("$RH" lossy-pipe-guard --since 1 --projects-dir "$T/")
_pipe_out=$(tail -1 <<<"$outallslash") && grep -qxF "replay-hook: lossy-pipe-guard: 2/6 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "all-slugs trailing-slash --projects-dir: 2/6 blocked across 2 files" \
  || bad "all-slugs trailing-slash --projects-dir summary line: $(echo "$outallslash" | tail -1)"
_pipe_out=$(grep -A1 -xF "command: gh pr view 1 --json title | head -5" <<<"$outallslash") && grep -qxF "slug: proj-slug" <<<"$_pipe_out" \
  && ok "all-slugs trailing-slash --projects-dir: top-level block still labelled slug: proj-slug" \
  || bad "all-slugs trailing-slash --projects-dir: top-level slug label missing/empty"

"$RH" no-such-hook >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && ok "unknown hook name exits 2" || bad "unknown hook name exit=$rc"

out0=$("$RH" lossy-pipe-guard --since 0 --slug proj-slug --projects-dir "$T")
_pipe_out=$(tail -1 <<<"$out0") && grep -qxF "replay-hook: lossy-pipe-guard: 0/0 commands blocked across 0 files" <<<"$_pipe_out" \
  && ok "--since 0 (impossible window) yields 0/0 across 0 files" || bad "--since 0: $(echo "$out0" | tail -1)"

"$RH" lossy-pipe-guard --slug nope --projects-dir "$T" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && ok "--slug nope (nonexistent dir) exits 2" || bad "--slug nope exit=$rc"

# REPLAY-ARMED-BY: a hook that is inert without a variable must say so. The
# fixture hook lives in a copy of the tree (the script derives its hooks dir
# from its own location), so the real plugins/ dir gains nothing.
ARM=$(mktemp -d)
mkdir -p "$ARM/tests" "$ARM/plugins/seyag/hooks"
cp "$RH" "$ARM/tests/replay-hook.sh"
cat > "$ARM/plugins/seyag/hooks/fixture-armed.sh" <<'EOF'
#!/bin/bash
# REPLAY-ARMED-BY: FIXTURE_ARM_VAR
[ -n "${FIXTURE_MARKER:-}" ] && : > "$FIXTURE_MARKER"
[ -n "${FIXTURE_ARM_VAR:-}" ] || exit 0
exit 2
EOF
ARM_RH="$ARM/tests/replay-hook.sh"

rm -f "$T/inert-ran"
out_unset=$(FIXTURE_MARKER="$T/inert-ran" env -u FIXTURE_ARM_VAR "$ARM_RH" fixture-armed --since 1 --slug proj-slug --projects-dir "$T" 2>&1); rc=$?
[ "$rc" -eq 2 ] \
  && grep -qxF "replay-hook: warning: fixture-armed is inert without FIXTURE_ARM_VAR (unset or empty here); export it for this run" <<<"$out_unset" \
  && grep -qxF "replay-hook: aborting inert replay (pass --allow-inert to run anyway)" <<<"$out_unset" \
  && ! grep -qF "commands blocked" <<<"$out_unset" \
  && [ ! -e "$T/inert-ran" ] \
  && ok "unarmed run (default): exits 2 with abort line and never invokes hook" \
  || bad "unarmed run (default): rc=$rc out=$out_unset marker=$([ -e "$T/inert-ran" ] && echo present || echo absent)"

rm -f "$T/inert-ran"
out_allow_inert=$(FIXTURE_MARKER="$T/inert-ran" env -u FIXTURE_ARM_VAR "$ARM_RH" fixture-armed --allow-inert --since 1 --slug proj-slug --projects-dir "$T" 2>&1); rc=$?
_pipe_out=$(head -1 <<<"$out_allow_inert") && grep -qxF "replay-hook: warning: fixture-armed is inert without FIXTURE_ARM_VAR (unset or empty here); export it for this run" <<<"$_pipe_out" \
  && ok "unarmed run (--allow-inert): warning printed before the replay" || bad "unarmed run (--allow-inert): first line is $(echo "$out_allow_inert" | head -1)"
_pipe_out=$(tail -1 <<<"$out_allow_inert")
[ "$rc" -eq 0 ] && [ -e "$T/inert-ran" ] \
  && grep -qxF "replay-hook: fixture-armed: 0/6 commands blocked across 2 files (INERT: FIXTURE_ARM_VAR unset or empty)" <<<"$_pipe_out" \
  && ok "unarmed run (--allow-inert): exits 0, invokes hook, summary carries (INERT: FIXTURE_ARM_VAR unset or empty)" \
  || bad "unarmed run (--allow-inert): rc=$rc marker=$([ -e "$T/inert-ran" ] && echo present || echo absent) summary=$(echo "$out_allow_inert" | tail -1)"

out_set_allow=$(FIXTURE_ARM_VAR=1 "$ARM_RH" fixture-armed --allow-inert --since 1 --slug proj-slug --projects-dir "$T" 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && ! grep -qF "replay-hook: warning:" <<<"$out_set_allow" \
  && ! grep -qF "(INERT:" <<<"$out_set_allow" \
  && _pipe_out=$(tail -1 <<<"$out_set_allow") \
  && grep -qxF "replay-hook: fixture-armed: 6/6 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "armed run (--allow-inert): no warning, no INERT suffix, 6/6 commands blocked" \
  || bad "armed run (--allow-inert): rc=$rc $(echo "$out_set_allow" | tail -1)"

out_set=$(FIXTURE_ARM_VAR=1 "$ARM_RH" fixture-armed --since 1 --slug proj-slug --projects-dir "$T" 2>&1)
grep -qF "replay-hook: warning:" <<<"$out_set" \
  && bad "armed run: warning printed although the variable is set" || ok "armed run: no warning"
grep -qF "(INERT:" <<<"$out_set" \
  && bad "armed run: summary marked INERT although the variable is set" || ok "armed run: summary not marked INERT"
_pipe_out=$(tail -1 <<<"$out_set") && grep -qxF "replay-hook: fixture-armed: 6/6 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "armed run: the fixture hook blocks every replayed command (6/6)" || bad "armed run: $(echo "$out_set" | tail -1)"
# Exit-0 permission decisions: an "ask" (or "deny") JSON counts as a hit, an
# "allow" does not.
for dec in ask allow; do
  cat > "$ARM/plugins/seyag/hooks/fixture-$dec.sh" <<EOF
#!/bin/bash
cat >/dev/null
printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"$dec","permissionDecisionReason":"r"}}'
exit 0
EOF
done
out_ask=$("$ARM_RH" fixture-ask --since 1 --slug proj-slug --projects-dir "$T" 2>&1)
_pipe_out=$(tail -1 <<<"$out_ask") && grep -qxF "replay-hook: fixture-ask: 6/6 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "exit-0 ask JSON counts as a hit (6/6)" || bad "exit-0 ask: $(echo "$out_ask" | tail -1)"
out_allow=$("$ARM_RH" fixture-allow --since 1 --slug proj-slug --projects-dir "$T" 2>&1)
_pipe_out=$(tail -1 <<<"$out_allow") && grep -qxF "replay-hook: fixture-allow: 0/6 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "exit-0 allow JSON is not a hit (0/6)" || bad "exit-0 allow: $(echo "$out_allow" | tail -1)"
# Two named variables, one set and one unset: only the unset one is named, and
# a token that is not a shell identifier is skipped.
mkdir -p "$ARM/plugins/seyag/hooks"
cat > "$ARM/plugins/seyag/hooks/fixture-two.sh" <<'EOF'
#!/bin/bash
# REPLAY-ARMED-BY: FIXTURE_SET_VAR FIXTURE_ARM_VAR 9-not-a-name
[ -n "${FIXTURE_ARM_VAR:-}" ] || exit 0
exit 2
EOF
out_two=$(FIXTURE_SET_VAR=1 env -u FIXTURE_ARM_VAR "$ARM_RH" fixture-two --since 1 --slug proj-slug --projects-dir "$T" 2>&1); rc=$?
[ "$rc" -eq 2 ] \
  && grep -qxF "replay-hook: warning: fixture-two is inert without FIXTURE_ARM_VAR (unset or empty here); export it for this run" <<<"$out_two" \
  && grep -qxF "replay-hook: aborting inert replay (pass --allow-inert to run anyway)" <<<"$out_two" \
  && ! grep -qF "FIXTURE_SET_VAR" <<<"$out_two" \
  && ! grep -qF "9-not-a-name" <<<"$out_two" \
  && ok "two-var field (default): exits 2 with abort line, names only FIXTURE_ARM_VAR" \
  || bad "two-var field (default): rc=$rc $out_two"

out_two_allow=$(FIXTURE_SET_VAR=1 env -u FIXTURE_ARM_VAR "$ARM_RH" fixture-two --allow-inert --since 1 --slug proj-slug --projects-dir "$T" 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && grep -qxF "replay-hook: warning: fixture-two is inert without FIXTURE_ARM_VAR (unset or empty here); export it for this run" <<<"$out_two_allow" \
  && ! grep -qF "FIXTURE_SET_VAR" <<<"$out_two_allow" \
  && ! grep -qF "9-not-a-name" <<<"$out_two_allow" \
  && _pipe_out=$(tail -1 <<<"$out_two_allow") \
  && grep -qxF "replay-hook: fixture-two: 0/6 commands blocked across 2 files (INERT: FIXTURE_ARM_VAR unset or empty)" <<<"$_pipe_out" \
  && ok "two-var field (--allow-inert): exits 0, names only FIXTURE_ARM_VAR, summary carries one INERT suffix" \
  || bad "two-var field (--allow-inert): rc=$rc $(echo "$out_two_allow" | tail -1)"
# An empty REPLAY-ARMED-BY line names nothing: no crash under set -u, no warning.
cat > "$ARM/plugins/seyag/hooks/fixture-empty.sh" <<'EOF'
#!/bin/bash
# REPLAY-ARMED-BY:
exit 0
EOF
out_empty=$("$ARM_RH" fixture-empty --since 1 --slug proj-slug --projects-dir "$T" 2>&1); rc=$?
[ "$rc" -eq 0 ] && _pipe_out=$(tail -1 <<<"$out_empty") && grep -qxF "replay-hook: fixture-empty: 0/6 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "empty REPLAY-ARMED-BY line: runs clean, no warning" || bad "empty REPLAY-ARMED-BY line: rc=$rc $(echo "$out_empty" | tail -1)"
rm -rf "$ARM"

# The real hook carries the field, and the real replay names the unset switch and aborts.
/usr/bin/grep -qxF '# REPLAY-ARMED-BY: SYG_PRIVATE_TERMS_FILE' "$REPO/plugins/seyag/hooks/private-term-guard.sh" \
  && ok "private-term-guard.sh carries the REPLAY-ARMED-BY field" || bad "private-term-guard.sh lacks the REPLAY-ARMED-BY field"
out_ptg=$(env -u SYG_PRIVATE_TERMS_FILE "$RH" private-term-guard --since 1 --slug proj-slug --projects-dir "$T" 2>&1); rc=$?
[ "$rc" -eq 2 ] \
  && grep -qxF "replay-hook: warning: private-term-guard is inert without SYG_PRIVATE_TERMS_FILE (unset or empty here); export it for this run" <<<"$out_ptg" \
  && grep -qxF "replay-hook: aborting inert replay (pass --allow-inert to run anyway)" <<<"$out_ptg" \
  && ok "real private-term-guard replay with the switch unset: exits 2 with warning and abort line" \
  || bad "real private-term-guard replay: rc=$rc $out_ptg"

# Replay state isolation: a hook that keeps state under XDG_STATE_HOME or
# XDG_RUNTIME_DIR must never touch the caller's own state, and each file
# starts with empty state that its commands share (a file's second command
# sees its first); the next file starts empty.
ST=$(mktemp -d)
mkdir -p "$ST/tests" "$ST/plugins/seyag/hooks"
cp "$RH" "$ST/tests/replay-hook.sh"
ST_RH="$ST/tests/replay-hook.sh"
cat > "$ST/plugins/seyag/hooks/fixture-state.sh" <<'EOF'
#!/bin/bash
# Keeps a hit file under XDG_STATE_HOME; blocks from the second call on.
d="${XDG_STATE_HOME:-$HOME/.local/state}/seyag/fixture-state"
mkdir -p "$d"
had=0
[ -s "$d/hits" ] && had=1
echo hit >>"$d/hits"
if [ "$had" -eq 1 ]; then
  echo "XDG_STATE_HOME=${XDG_STATE_HOME:-}"
  exit 2
fi
exit 0
EOF
cat > "$ST/plugins/seyag/hooks/fixture-runtime.sh" <<'EOF'
#!/bin/bash
# Writes a marker under XDG_RUNTIME_DIR; always passes.
if [ -n "${XDG_RUNTIME_DIR:-}" ]; then
  mkdir -p "$XDG_RUNTIME_DIR" && echo x >"$XDG_RUNTIME_DIR/x"
fi
exit 0
EOF
out_st1=$(XDG_STATE_HOME="$T/caller-state" "$ST_RH" fixture-state --since 1 --slug proj-slug --projects-dir "$T" 2>&1)
[ -z "$(ls -A "$T/caller-state" 2>/dev/null)" ] \
  && ok "state fixture: the caller's XDG_STATE_HOME is untouched" \
  || bad "state fixture wrote the caller's XDG_STATE_HOME: $(ls -A "$T/caller-state")"
_pipe_out=$(tail -1 <<<"$out_st1") && grep -qxF "replay-hook: fixture-state: 4/6 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "state fixture: state persists within a file (each file's first command passes, the other commands block)" \
  || bad "state fixture within-file count: $(echo "$out_st1" | tail -1)"
out_st2=$(XDG_STATE_HOME="$T/caller-state" "$ST_RH" fixture-state --since 1 --slug proj-slug --projects-dir "$T" 2>&1)
[ "$(echo "$out_st1" | tail -1)" = "$(echo "$out_st2" | tail -1)" ] \
  && ok "state fixture: a second replay gives the same summary (each run starts empty)" \
  || bad "state fixture: second replay differs: $(echo "$out_st2" | tail -1)"
XDG_RUNTIME_DIR="$T/caller-run" "$ST_RH" fixture-runtime --since 1 --slug proj-slug --projects-dir "$T" >/dev/null 2>&1
[ -z "$(ls -A "$T/caller-run" 2>/dev/null)" ] \
  && ok "runtime fixture: the caller's XDG_RUNTIME_DIR is untouched" \
  || bad "runtime fixture wrote the caller's XDG_RUNTIME_DIR: $(ls -A "$T/caller-run")"
rm -rf "$ST"

# Ack-shaped masking fixture: a hook that blocks once and then acks itself in
# state (the pr-body-ack shape). Two JSONL sessions in ONE run replay the same
# command: with state fresh per file both block; a run that let session 1's
# ack mask session 2 would block only the first (1/2).
AK=$(mktemp -d)
mkdir -p "$AK/tests" "$AK/plugins/seyag/hooks"
cp "$RH" "$AK/tests/replay-hook.sh"
AK_RH="$AK/tests/replay-hook.sh"
cat > "$AK/plugins/seyag/hooks/fixture-ack.sh" <<'EOF'
#!/bin/bash
# pr-body-ack shape: the first call blocks and writes the ack line; a later
# call that finds the line passes.
d="${XDG_STATE_HOME:-$HOME/.local/state}/seyag/fixture-ack"
mkdir -p "$d"
if [ -s "$d/hits" ]; then
  exit 0
fi
echo hit >>"$d/hits"
exit 2
EOF
mkdir -p "$AK/proj-slug"
printf '%s\n' '{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"echo same"}}]}}' \
  > "$AK/proj-slug/sess-a.jsonl"
cp "$AK/proj-slug/sess-a.jsonl" "$AK/proj-slug/sess-b.jsonl"
out_ak=$(XDG_STATE_HOME="$T/caller-state" "$AK_RH" fixture-ack --since 1 --slug proj-slug --projects-dir "$AK" 2>&1)
_pipe_out=$(tail -1 <<<"$out_ak") && grep -qxF "replay-hook: fixture-ack: 2/2 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "ack fixture: both sessions block (session 2 does not see session 1's ack)" \
  || bad "ack fixture masking summary: $(echo "$out_ak" | tail -1)"
[ -z "$(ls -A "$T/caller-state" 2>/dev/null)" ] \
  && ok "ack fixture: the caller's XDG_STATE_HOME is untouched" \
  || bad "ack fixture wrote the caller's XDG_STATE_HOME: $(ls -A "$T/caller-state")"
rm -rf "$AK"

# Review round 1: the caller's own overrides must not reach a hook. Each one the
# hooks honour points into $T; the fixture writes through it, or through its
# fallback when unset. XDG_STATE_HOME is set too, so no fallback reaches HOME.
ST2=$(mktemp -d)
mkdir -p "$ST2/tests" "$ST2/plugins/seyag/hooks"
cp "$RH" "$ST2/tests/replay-hook.sh"
ST2_RH="$ST2/tests/replay-hook.sh"
cat > "$ST2/plugins/seyag/hooks/fixture-files.sh" <<'EOF'
#!/bin/bash
# Writes one marker through each override a hook honours, else its fallback.
fb="${XDG_STATE_HOME:-$HOME/.local/state}/fallback"
mkdir -p "$fb"
echo x >>"${SYG_PR_MONITOR_SEEN_FILE:-$fb/seen}"
echo x >>"${SYG_PR_BODY_ACK_FILE:-$fb/ack}"
d="${SYG_STATE_DIR:-$fb}"
mkdir -p "$d"
echo x >>"$d/marker"
# Persist-path overrides (review round 2): a ledger file, a dispatch ack file
# and a launch-record dir, each written through when set, else to its fallback.
echo x >>"${SYG_CREDIT_LEDGER:-$fb/credit}"
echo x >>"${SYG_CLASSIFIER_LEDGER:-$fb/classifier}"
echo x >>"${SYG_DISPATCH_ACK_FILE:-$fb/dispatch-ack}"
rd="${SYG_LAUNCH_RECORD_DIR:-$fb/launch}"
mkdir -p "$rd"
echo x >>"$rd/record"
exit 0
EOF
SYG_PR_MONITOR_SEEN_FILE="$T/caller-seen" SYG_PR_BODY_ACK_FILE="$T/caller-ack" SYG_STATE_DIR="$T/caller-syg" \
  SYG_LAUNCH_RECORD_DIR="$T/caller-launch" SYG_CREDIT_LEDGER="$T/caller-credit" \
  SYG_CLASSIFIER_LEDGER="$T/caller-classifier" SYG_DISPATCH_ACK_FILE="$T/caller-dispatch-ack" \
  XDG_STATE_HOME="$T/caller-state2" "$ST2_RH" fixture-files --since 1 --slug proj-slug --projects-dir "$T" >/dev/null 2>&1
[ ! -e "$T/caller-seen" ] && [ ! -e "$T/caller-ack" ] && [ ! -e "$T/caller-syg" ] \
  && ok "caller overrides (SEEN, ACK, SYG_STATE_DIR) never reach a replayed hook" \
  || bad "a caller override reached the hook: $(ls -A "$T" | tr '\n' ' ')"
[ ! -e "$T/caller-launch" ] && [ ! -e "$T/caller-credit" ] && [ ! -e "$T/caller-classifier" ] && [ ! -e "$T/caller-dispatch-ack" ] \
  && ok "caller persist-path overrides (LAUNCH_RECORD_DIR, CREDIT_LEDGER, CLASSIFIER_LEDGER, DISPATCH_ACK_FILE) never reach a replayed hook" \
  || bad "caller persist-path overrides (LAUNCH_RECORD_DIR, CREDIT_LEDGER, CLASSIFIER_LEDGER, DISPATCH_ACK_FILE) never reach a replayed hook: $(ls -A "$T" | tr '\n' ' ')"
rm -rf "$ST2"

# Session-gated hook in replay (TASK-25): cwd-drift-guard warns once per session
# and linked worktree, so its first bare `git commit` from a linked worktree
# blocks and the repeat in the same session passes. The gate keys on the
# payload's session_id (cwd-drift-guard.sh:236-247, 447-452, 559, 586): without
# one it fails open and blocks nothing, so this case is red until the replay
# payload carries the id. Each file is one session, so each file blocks once
# (2/4 across 2 files) and the repeat in each file passes.
mkdir -p "$T/wt-main"
git -C "$T/wt-main" init -q -b main
git -C "$T/wt-main" -c user.email=fixture@example.invalid -c user.name=fixture commit -q --allow-empty -m init
git -C "$T/wt-main" worktree add -q -b fixture-wt "$T/wt-linked" 2>/dev/null
mkdir -p "$T/wt-slug"
for n in 1 2; do
  printf '%s\n' \
    "{\"type\":\"assistant\",\"cwd\":\"$T/wt-linked\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Bash\",\"input\":{\"command\":\"git commit -m one\"}}]}}" \
    "{\"type\":\"assistant\",\"cwd\":\"$T/wt-linked\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Bash\",\"input\":{\"command\":\"git commit -m two\"}}]}}" \
    > "$T/wt-slug/replay-fixture-$n.jsonl"
done
out_wt=$("$RH" cwd-drift-guard --since 1 --slug wt-slug --projects-dir "$T" 2>&1)
_pipe_out=$(tail -1 <<<"$out_wt") && grep -qxF "replay-hook: cwd-drift-guard: 2/4 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "linked-worktree session gate: each file blocks its first git commit and passes the repeat (2/4 across 2 files)" \
  || bad "linked-worktree session gate: $(echo "$out_wt" | tail -1)"
grep -qxF "command: git commit -m one" <<<"$out_wt" \
  && ! grep -qxF "command: git commit -m two" <<<"$out_wt" \
  && ok "linked-worktree session gate: the blocked command is the first git commit, and the repeat is not blocked" \
  || bad "linked-worktree session gate: blocked command text missing, or the repeat was blocked"

# Subagent transcript under the same gate (TASK-25 review round 1). Its payload
# carries no agent_id, so the gate key is the parent session's id: the first
# bare git commit blocks and the repeat passes. An empty or dropped id reads
# as ungated (0/2).
mkdir -p "$T/wt-sub/replay-fixture-parent/subagents"
printf '%s\n' \
  "{\"type\":\"assistant\",\"cwd\":\"$T/wt-linked\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Bash\",\"input\":{\"command\":\"git commit -m one\"}}]}}" \
  "{\"type\":\"assistant\",\"cwd\":\"$T/wt-linked\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Bash\",\"input\":{\"command\":\"git commit -m two\"}}]}}" \
  > "$T/wt-sub/replay-fixture-parent/subagents/replay-fixture-agent-1.jsonl"
out_sub=$("$RH" cwd-drift-guard --since 1 --slug wt-sub --projects-dir "$T" 2>&1)
_pipe_out=$(tail -1 <<<"$out_sub") && grep -qxF "replay-hook: cwd-drift-guard: 1/2 commands blocked across 1 files" <<<"$_pipe_out" \
  && grep -qxF "command: git commit -m one" <<<"$out_sub" \
  && ok "subagent session gate: the subagent's first git commit blocks and its repeat passes (1/2 across 1 file)" \
  || bad "subagent session gate: $(echo "$out_sub" | tail -1)"

# Derived session_id, pinned by value (TASK-25 review round 1). A fixture hook
# blocks every call and echoes the session_id it was handed, so these lines pin
# the derivation: a top-level transcript passes its filename stem, a subagent
# transcript passes its parent session's directory name.
SIDT=$(mktemp -d)
mkdir -p "$SIDT/tests" "$SIDT/plugins/seyag/hooks" "$SIDT/sid-slug/replay-fixture-parent/subagents"
cp "$RH" "$SIDT/tests/replay-hook.sh"
SIDT_RH="$SIDT/tests/replay-hook.sh"
cat > "$SIDT/plugins/seyag/hooks/fixture-sid.sh" <<'EOF'
#!/bin/bash
# Blocks every call and echoes the session_id it was handed.
echo "sid=$(jq -r '.session_id // ""')"
exit 2
EOF
printf '%s\n' '{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]}}' \
  > "$SIDT/sid-slug/replay-fixture-1.jsonl"
printf '%s\n' '{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]}}' \
  > "$SIDT/sid-slug/replay-fixture-parent/subagents/replay-fixture-agent-1.jsonl"
out_sid=$("$SIDT_RH" fixture-sid --since 1 --slug sid-slug --projects-dir "$SIDT" 2>&1)
grep -qxF "sid=replay-fixture-1" <<<"$out_sid" \
  && ok "derived session_id: a top-level transcript passes its filename stem (replay-fixture-1)" \
  || bad "derived session_id: top-level stem not received: $(echo "$out_sid" | head -3 | tr '\n' ' ')"
grep -qxF "sid=replay-fixture-parent" <<<"$out_sid" \
  && ok "derived session_id: a subagent transcript passes its parent directory name (replay-fixture-parent)" \
  || bad "derived session_id: subagent parent id not received: $(echo "$out_sid" | head -3 | tr '\n' ' ')"
_pipe_out=$(tail -1 <<<"$out_sid") && grep -qxF "replay-hook: fixture-sid: 2/2 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "derived session_id: both fixture transcripts replayed (2/2 across 2 files)" \
  || bad "derived session_id: summary $(echo "$out_sid" | tail -1)"
rm -rf "$SIDT"

# AskUserQuestion replay support (TASK-65):
# - PreToolUse prefix is cut BEFORE the first line whose record carries the
#   ask's message.id, so same-message pre-ask text (line 2, msg-ask-1) is not
#   in the prefix handed to ask-pretext-guard (ask 1 passes; ask 2 blocks on its
#   pointer phrase -> 1/2 asks blocked).
# - PostToolUse prefix is cut UP TO AND INCLUDING the line holding the ask's
#   tool_use (line 3, msg-ask-1), so same-message pre-ask text (line 2) IS in
#   the prefix handed to ask-pretext-reminder (ask 1 fires on stdout -> 1/2
#   asks blocked; ask 2 has no pre-ask text and stays silent).
mkdir -p "$T/ask-slug"
cat > "$T/ask-slug/ask-session.jsonl" <<'EOF'
{"type":"user","uuid":"u-ask-1","isMeta":null,"message":{"content":"start turn 1"}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"id":"msg-ask-1","content":[{"type":"text","text":"Same-message pre-ask command: ! echo same-msg-only"}]}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"id":"msg-ask-1","content":[{"type":"tool_use","id":"tu-ask-1","name":"AskUserQuestion","input":{"questions":[{"question":"Proceed with turn 1?","options":[]}]}}]}}
{"type":"user","uuid":"u-ask-2","isMeta":null,"message":{"content":"start turn 2"}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"id":"msg-ask-2","content":[{"type":"tool_use","id":"tu-ask-2","name":"AskUserQuestion","input":{"questions":[{"question":"Run the step in my message above?","options":[]}]}}]}}
EOF

out_ask_pre=$("$RH" ask-pretext-guard --tool AskUserQuestion --event PreToolUse --since 1 --slug ask-slug --projects-dir "$T" 2>&1)
_pipe_out=$(tail -1 <<<"$out_ask_pre") && grep -qxF "replay-hook: ask-pretext-guard: 1/2 asks blocked across 1 files" <<<"$_pipe_out" \
  && ok "AskUserQuestion PreToolUse replay: prefix excludes same-message text (1/2 asks blocked)" \
  || bad "AskUserQuestion PreToolUse replay summary: $(echo "$out_ask_pre" | tail -1)"
grep -qxF "ask: Run the step in my message above?" <<<"$out_ask_pre" \
  && ! grep -qxF "ask: Proceed with turn 1?" <<<"$out_ask_pre" \
  && ok "AskUserQuestion PreToolUse replay: pointer ask blocked, same-message command ask passed" \
  || bad "AskUserQuestion PreToolUse replay blocked set wrong: $out_ask_pre"

out_ask_post=$("$RH" ask-pretext-reminder --tool AskUserQuestion --event PostToolUse --since 1 --slug ask-slug --projects-dir "$T" 2>&1)
_pipe_out=$(tail -1 <<<"$out_ask_post") && grep -qxF "replay-hook: ask-pretext-reminder: 1/2 asks blocked across 1 files" <<<"$_pipe_out" \
  && ok "AskUserQuestion PostToolUse replay: prefix includes same-message text and non-empty stdout counts as hit (1/2 asks blocked)" \
  || bad "AskUserQuestion PostToolUse replay summary: $(echo "$out_ask_post" | tail -1)"
grep -qxF "ask: Proceed with turn 1?" <<<"$out_ask_post" \
  && grep -qF "ask-pretext-reminder: you wrote" <<<"$out_ask_post" \
  && ! grep -qxF "ask: Run the step in my message above?" <<<"$out_ask_post" \
  && ok "AskUserQuestion PostToolUse replay: same-message command ask triggered reminder, pointer-only ask stayed silent" \
  || bad "AskUserQuestion PostToolUse replay hit set wrong: $out_ask_post"

# Ask replay streams the log (TASK-69 item 5): each prefix is the log cut at the
# ask's line (PreToolUse: before its message's first line), grown from one pass;
# the hook never inherits the log's descriptor 4; the non-Bash branch never
# slurps the log with [inputs.
GT="$T/grow"
mkdir -p "$GT/tests" "$GT/plugins/seyag/hooks" "$GT/ask-grow"
cp "$RH" "$GT/tests/replay-hook.sh"
GT_RH="$GT/tests/replay-hook.sh"
cat > "$GT/plugins/seyag/hooks/fixture-grow.sh" <<'EOF'
#!/bin/bash
# Reports the line count, cksum and fd-4 presence of the transcript prefix it is handed; always blocks.
tp=$(jq -r '.transcript_path')
fd4=N
[ -e /proc/self/fd/4 ] && fd4=Y
echo "stub: lines=$(wc -l < "$tp") sum=$(cksum < "$tp") fd4=$fd4" >&2
exit 2
EOF
GL="$GT/ask-grow/grow-session.jsonl"
cat > "$GL" <<'EOF'
{"type":"user","uuid":"u-grow-1","isMeta":null,"message":{"content":"start"}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"id":"m1","content":[{"type":"text","text":"FIRST"}]}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"id":"m1","content":[{"type":"tool_use","id":"tu-grow-1","name":"AskUserQuestion","input":{"questions":[{"question":"Ask one?","options":[]}]}}]}}
this line is not JSON at all
{"type":"user","uuid":"u-grow-2","isMeta":null,"message":{"content":"next"}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"id":"m2","content":[{"type":"text","text":"SECOND"}]}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"id":"m2","content":[{"type":"tool_use","id":"tu-grow-2","name":"AskUserQuestion","input":{"questions":[{"question":"Ask two?","options":[]}]}}]}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"id":"m1","content":[{"type":"tool_use","id":"tu-grow-3","name":"AskUserQuestion","input":{"questions":[{"question":"Ask three?","options":[]}]}}]}}
EOF
# Reference for the stub's line: the same count and cksum as head -n N of the log.
grow_ref() { printf 'stub: lines=%s sum=%s\n' "$(head -n "$1" "$GL" | wc -l)" "$(head -n "$1" "$GL" | cksum)"; }
grow_ref_pre=$({ grow_ref 1; grow_ref 5; grow_ref 1; })
grow_ref_post=$({ grow_ref 3; grow_ref 7; grow_ref 8; })

out_grow_pre=$("$GT_RH" fixture-grow --tool AskUserQuestion --event PreToolUse --since 1 --slug ask-grow --projects-dir "$GT" 2>&1)
[ "$(grep '^stub: ' <<<"$out_grow_pre" | sed 's/ fd4=.*//')" = "$grow_ref_pre" ] \
  && ok "ask replay: each prefix is the log cut before the ask's message" \
  || bad "ask replay PreToolUse prefixes differ from head -n CUT: $(grep '^stub: ' <<<"$out_grow_pre" | tr '\n' '|')"

out_grow_post=$("$GT_RH" fixture-grow --tool AskUserQuestion --event PostToolUse --since 1 --slug ask-grow --projects-dir "$GT" 2>&1)
[ "$(grep '^stub: ' <<<"$out_grow_post" | sed 's/ fd4=.*//')" = "$grow_ref_post" ] \
  && ok "ask replay: PostToolUse prefix runs to the ask's own line" \
  || bad "ask replay PostToolUse prefixes differ from head -n CUT: $(grep '^stub: ' <<<"$out_grow_post" | tr '\n' '|')"

if [ -d /proc/self/fd ]; then
  [ "$(grep -c '^stub: .* fd4=N$' <<<"$out_grow_pre")" -eq 3 ] \
    && ok "ask replay: the hook does not inherit the log's descriptor" \
    || bad "ask replay: the hook inherited descriptor 4: $(grep '^stub: ' <<<"$out_grow_pre" | tr '\n' '|')"
else
  ok "ask replay: the hook does not inherit the log's descriptor (no /proc)"
fi

_grow_body=$(sed -n '/PREFIX_FILE=/,$p' "$RH")
[ -n "$_grow_body" ] && ! grep -qF '[inputs' <<<"$_grow_body" \
  && ok "ask replay streams the log: the non-Bash branch holds no [inputs" \
  || bad "ask replay streams the log: the non-Bash branch still holds [inputs (or its range was empty)"

# Large-payload early-exit regression (TASK-38): a hook that exits 0 without
# reading stdin must never be counted as blocked via SIGPIPE (rc 141) under
# set -uo pipefail across all four Bash/AskUserQuestion x PreToolUse/PostToolUse
# dispatch paths, even when the payload exceeds the 64 KB pipe buffer (>128 KB).
SIGT="$T/sigt"
mkdir -p "$SIGT/tests" "$SIGT/plugins/seyag/hooks" "$SIGT/big-slug"
cp "$RH" "$SIGT/tests/replay-hook.sh"
SIGT_RH="$SIGT/tests/replay-hook.sh"
cat > "$SIGT/plugins/seyag/hooks/fixture-early.sh" <<'EOF'
#!/bin/bash
exit 0
EOF
cat > "$SIGT/plugins/seyag/hooks/fixture-readlen.sh" <<'EOF'
#!/bin/bash
echo "len=$(jq -r '(.tool_input.command // .tool_input.questions[0].question // "") | length')"
exit 2
EOF
{
  jq -cn '{type:"assistant",cwd:"/tmp/fixture-project",message:{id:"msg-big-1",content:[{type:"tool_use",id:"tu-big-1",name:"Bash",input:{command:("echo " + ("a" * 131072))}}]}}'
  jq -cn '{type:"assistant",cwd:"/tmp/fixture-project",message:{id:"msg-big-2",content:[{type:"tool_use",id:"tu-big-2",name:"AskUserQuestion",input:{questions:[{question:("Q " + ("b" * 131072)),options:[]}]}}]}}'
} > "$SIGT/big-slug/big-session.jsonl"

out_sig_bpre=$("$SIGT_RH" fixture-early --tool Bash --event PreToolUse --since 1 --slug big-slug --projects-dir "$SIGT" 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && _pipe_out=$(tail -1 <<<"$out_sig_bpre") \
  && grep -qxF "replay-hook: fixture-early: 0/1 commands blocked across 1 files" <<<"$_pipe_out" \
  && ! grep -qF -- "--- blocked ---" <<<"$out_sig_bpre" \
  && ok "early-exit Bash PreToolUse: >128 KB payload not counted as blocked (0/1)" \
  || bad "early-exit Bash PreToolUse: rc=$rc summary=$(tail -1 <<<"$out_sig_bpre")"

out_sig_bpost=$("$SIGT_RH" fixture-early --tool Bash --event PostToolUse --since 1 --slug big-slug --projects-dir "$SIGT" 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && _pipe_out=$(tail -1 <<<"$out_sig_bpost") \
  && grep -qxF "replay-hook: fixture-early: 0/1 commands blocked across 1 files" <<<"$_pipe_out" \
  && ! grep -qF -- "--- blocked ---" <<<"$out_sig_bpost" \
  && ok "early-exit Bash PostToolUse: >128 KB payload not counted as blocked (0/1)" \
  || bad "early-exit Bash PostToolUse: rc=$rc summary=$(tail -1 <<<"$out_sig_bpost")"

out_sig_apre=$("$SIGT_RH" fixture-early --tool AskUserQuestion --event PreToolUse --since 1 --slug big-slug --projects-dir "$SIGT" 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && _pipe_out=$(tail -1 <<<"$out_sig_apre") \
  && grep -qxF "replay-hook: fixture-early: 0/1 asks blocked across 1 files" <<<"$_pipe_out" \
  && ! grep -qF -- "--- blocked ---" <<<"$out_sig_apre" \
  && ok "early-exit AskUserQuestion PreToolUse: >128 KB payload not counted as blocked (0/1)" \
  || bad "early-exit AskUserQuestion PreToolUse: rc=$rc summary=$(tail -1 <<<"$out_sig_apre")"

out_sig_apost=$("$SIGT_RH" fixture-early --tool AskUserQuestion --event PostToolUse --since 1 --slug big-slug --projects-dir "$SIGT" 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && _pipe_out=$(tail -1 <<<"$out_sig_apost") \
  && grep -qxF "replay-hook: fixture-early: 0/1 asks blocked across 1 files" <<<"$_pipe_out" \
  && ! grep -qF -- "--- blocked ---" <<<"$out_sig_apost" \
  && ok "early-exit AskUserQuestion PostToolUse: >128 KB payload not counted as blocked (0/1)" \
  || bad "early-exit AskUserQuestion PostToolUse: rc=$rc summary=$(tail -1 <<<"$out_sig_apost")"

out_rd_bash=$("$SIGT_RH" fixture-readlen --tool Bash --event PreToolUse --since 1 --slug big-slug --projects-dir "$SIGT" 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && grep -qxF "len=131077" <<<"$out_rd_bash" \
  && _pipe_out=$(tail -1 <<<"$out_rd_bash") \
  && grep -qxF "replay-hook: fixture-readlen: 1/1 commands blocked across 1 files" <<<"$_pipe_out" \
  && ok "large-payload positive control Bash PreToolUse: full 131077-byte command received intact (1/1)" \
  || bad "large-payload positive control Bash PreToolUse: rc=$rc $(echo "$out_rd_bash" | tail -3 | tr '\n' ' ')"

out_rd_ask=$("$SIGT_RH" fixture-readlen --tool AskUserQuestion --event PreToolUse --since 1 --slug big-slug --projects-dir "$SIGT" 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && grep -qxF "len=131074" <<<"$out_rd_ask" \
  && _pipe_out=$(tail -1 <<<"$out_rd_ask") \
  && grep -qxF "replay-hook: fixture-readlen: 1/1 asks blocked across 1 files" <<<"$_pipe_out" \
  && ok "large-payload positive control AskUserQuestion PreToolUse: full 131074-byte question received intact (1/1)" \
  || bad "large-payload positive control AskUserQuestion PreToolUse: rc=$rc $(echo "$out_rd_ask" | tail -3 | tr '\n' ' ')"

# PR #603 carried low (1): PostToolUse full-payload positive controls for both Bash and AskUserQuestion.
out_rd_bash_post=$("$SIGT_RH" fixture-readlen --tool Bash --event PostToolUse --since 1 --slug big-slug --projects-dir "$SIGT" 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && grep -qxF "len=131077" <<<"$out_rd_bash_post" \
  && _pipe_out=$(tail -1 <<<"$out_rd_bash_post") \
  && grep -qxF "replay-hook: fixture-readlen: 1/1 commands blocked across 1 files" <<<"$_pipe_out" \
  && ok "large-payload positive control Bash PostToolUse: full 131077-byte command received intact (1/1)" \
  || bad "large-payload positive control Bash PostToolUse: rc=$rc $(echo "$out_rd_bash_post" | tail -3 | tr '\n' ' ')"

out_rd_ask_post=$("$SIGT_RH" fixture-readlen --tool AskUserQuestion --event PostToolUse --since 1 --slug big-slug --projects-dir "$SIGT" 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && grep -qxF "len=131074" <<<"$out_rd_ask_post" \
  && _pipe_out=$(tail -1 <<<"$out_rd_ask_post") \
  && grep -qxF "replay-hook: fixture-readlen: 1/1 asks blocked across 1 files" <<<"$_pipe_out" \
  && ok "large-payload positive control AskUserQuestion PostToolUse: full 131074-byte question received intact (1/1)" \
  || bad "large-payload positive control AskUserQuestion PostToolUse: rc=$rc $(echo "$out_rd_ask_post" | tail -3 | tr '\n' ' ')"

# --max-calls argument validation, newest-first ordering, Bash & AskUserQuestion caps (TASK-317).
"$RH" lossy-pipe-guard --max-calls -1 --slug proj-slug --projects-dir "$T" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && ok "--max-calls -1 exits 2" || bad "--max-calls -1 exit=$rc"
"$RH" lossy-pipe-guard --max-calls abc --slug proj-slug --projects-dir "$T" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && ok "--max-calls abc exits 2" || bad "--max-calls abc exit=$rc"
"$RH" lossy-pipe-guard --max-calls >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && ok "--max-calls missing value exits 2" || bad "--max-calls missing value exit=$rc"

touch -d "2 minutes ago" "$T/proj-slug/session1.jsonl"
touch -d "1 minute ago" "$T/proj-slug/sess-uuid/subagents/agent-a1.jsonl"
out_cap_proj=$("$RH" lossy-pipe-guard --since 1 --slug proj-slug --projects-dir "$T" --max-calls 3 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && _pipe_out=$(tail -1 <<<"$out_cap_proj") \
  && grep -qxF \
    "replay-hook: lossy-pipe-guard: 2/3 commands blocked across 2 files (capped at --max-calls 3)" \
    <<<"$_pipe_out" \
  && ok "--max-calls 3 on proj-slug: exits 0 with /3 capped summary" \
  || bad "--max-calls 3 on proj-slug: rc=$rc $(tail -1 <<<"$out_cap_proj")"

mkdir -p "$T/cap-slug"
cat > "$T/cap-slug/older.jsonl" <<'EOF'
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"gh pr view 10 --json title | head -5"}}]}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]}}
EOF
cat > "$T/cap-slug/newer.jsonl" <<'EOF'
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"gh pr view 20 --json title | head -5"}}]}}
{"type":"assistant","cwd":"/tmp/fixture-project","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]}}
EOF
touch -d "2 hours ago" "$T/cap-slug/older.jsonl"
touch -d "1 minute ago" "$T/cap-slug/newer.jsonl"

out_cap2=$("$RH" lossy-pipe-guard --since 1 --slug cap-slug --projects-dir "$T" --max-calls 2 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && grep -qF "gh pr view 20" <<<"$out_cap2" \
  && ! grep -qF "gh pr view 10" <<<"$out_cap2" \
  && _pipe_out=$(tail -1 <<<"$out_cap2") \
  && grep -qxF "replay-hook: lossy-pipe-guard: 1/2 commands blocked across 1 files (capped at --max-calls 2)" <<<"$_pipe_out" \
  && ok "--max-calls 2 (newest-first): visits only newer.jsonl, prints gh pr view 20, capped summary" \
  || bad "--max-calls 2 (newest-first): rc=$rc $(tail -1 <<<"$out_cap2")"

out_cap3=$("$RH" lossy-pipe-guard --since 1 --slug cap-slug --projects-dir "$T" --max-calls 3 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && grep -qF "gh pr view 20" <<<"$out_cap3" \
  && grep -qF "gh pr view 10" <<<"$out_cap3" \
  && _pipe_out=$(tail -1 <<<"$out_cap3") \
  && grep -qxF "replay-hook: lossy-pipe-guard: 2/3 commands blocked across 2 files (capped at --max-calls 3)" <<<"$_pipe_out" \
  && ok "--max-calls 3 (newest-first): visits newer.jsonl + first command of older.jsonl (2/3 across 2 files)" \
  || bad "--max-calls 3 (newest-first): rc=$rc $(tail -1 <<<"$out_cap3")"

# n=5 pins the exact-boundary no-capped-suffix behavior (cap-slug has 5 total commands).
for n in 5 10 0; do
  out_cap_all=$("$RH" lossy-pipe-guard --since 1 --slug cap-slug --projects-dir "$T" --max-calls "$n" 2>&1); rc=$?
  [ "$rc" -eq 0 ] \
    && ! grep -qF "(capped at --max-calls" <<<"$out_cap_all" \
    && _pipe_out=$(tail -1 <<<"$out_cap_all") \
    && grep -qxF "replay-hook: lossy-pipe-guard: 2/5 commands blocked across 2 files" <<<"$_pipe_out" \
    && ok "--max-calls $n (uncapped): runs all 5 commands across 2 files with no capped suffix" \
    || bad "--max-calls $n (uncapped): rc=$rc $(tail -1 <<<"$out_cap_all")"
done

out_cap_ask=$("$RH" ask-pretext-guard --tool AskUserQuestion --event PreToolUse --since 1 --slug ask-slug --projects-dir "$T" --max-calls 1 2>&1); rc=$?
[ "$rc" -eq 0 ] \
  && _pipe_out=$(tail -1 <<<"$out_cap_ask") \
  && grep -qxF "replay-hook: ask-pretext-guard: 0/1 asks blocked across 1 files (capped at --max-calls 1)" <<<"$_pipe_out" \
  && ok "--max-calls 1 (AskUserQuestion): stops after 1 ask with capped summary" \
  || bad "--max-calls 1 (AskUserQuestion): rc=$rc $(tail -1 <<<"$out_cap_ask")"

# --progress argument validation, stderr-only output, N/MAX format, 0 silence, AskUserQuestion (TASK-317).
"$RH" lossy-pipe-guard --progress -1 --slug proj-slug --projects-dir "$T" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && ok "--progress -1 exits 2" || bad "--progress -1 exit=$rc"
"$RH" lossy-pipe-guard --progress abc --slug proj-slug --projects-dir "$T" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && ok "--progress abc exits 2" || bad "--progress abc exit=$rc"
"$RH" lossy-pipe-guard --progress >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && ok "--progress missing value exits 2" || bad "--progress missing value exit=$rc"

"$RH" lossy-pipe-guard --since 1 --slug proj-slug --projects-dir "$T" --progress 2 >"$T/prog.out" 2>"$T/prog.err"; rc=$?
prog_lines=$(wc -l < "$T/prog.err")
[ "$rc" -eq 0 ] \
  && ! grep -qF "replay-hook: progress:" "$T/prog.out" \
  && _pipe_out=$(tail -1 "$T/prog.out") \
  && grep -qxF "replay-hook: lossy-pipe-guard: 2/6 commands blocked across 2 files" <<<"$_pipe_out" \
  && [ "$prog_lines" -eq 3 ] \
  && grep -qE '^replay-hook: progress: 2 commands \([0-9]+ blocked, [0-9]+/2 files, [0-9]+s\)$' "$T/prog.err" \
  && grep -qE '^replay-hook: progress: 4 commands \([0-9]+ blocked, [0-9]+/2 files, [0-9]+s\)$' "$T/prog.err" \
  && grep -qE '^replay-hook: progress: 6 commands \([0-9]+ blocked, [0-9]+/2 files, [0-9]+s\)$' "$T/prog.err" \
  && ok "--progress 2: emits 3 progress lines to stderr and none to stdout" \
  || bad "--progress 2: rc=$rc lines=$prog_lines err=$(tr '\n' '|' < "$T/prog.err")"

"$RH" lossy-pipe-guard --since 1 --slug cap-slug --projects-dir "$T" --progress 2 --max-calls 4 >"$T/prog-cap.out" 2>"$T/prog-cap.err"; rc=$?
[ "$rc" -eq 0 ] \
  && grep -qF "replay-hook: progress: 2/4 commands" "$T/prog-cap.err" \
  && grep -qF "replay-hook: progress: 4/4 commands" "$T/prog-cap.err" \
  && ok "--progress 2 --max-calls 4: stderr includes N/MAX progress format" \
  || bad "--progress 2 --max-calls 4: rc=$rc err=$(tr '\n' '|' < "$T/prog-cap.err")"

"$RH" lossy-pipe-guard --since 1 --slug proj-slug --projects-dir "$T" --progress 0 >"$T/prog0.out" 2>"$T/prog0.err"; rc=$?
[ "$rc" -eq 0 ] \
  && [ ! -s "$T/prog0.err" ] \
  && ok "--progress 0: stderr is empty (progress disabled)" \
  || bad "--progress 0: rc=$rc err=$(cat "$T/prog0.err")"

"$RH" ask-pretext-guard --tool AskUserQuestion --event PreToolUse --since 1 --slug ask-slug --projects-dir "$T" --progress 1 >"$T/prog-ask.out" 2>"$T/prog-ask.err"; rc=$?
[ "$rc" -eq 0 ] \
  && grep -qF "replay-hook: progress: 1 asks" "$T/prog-ask.err" \
  && grep -qF "replay-hook: progress: 2 asks" "$T/prog-ask.err" \
  && ok "--progress 1 (AskUserQuestion): stderr emits asks progress lines" \
  || bad "--progress 1 (AskUserQuestion): rc=$rc err=$(tr '\n' '|' < "$T/prog-ask.err")"

# Strict decimal validation: leading zeros and >9-digit ints rejected; 9-digit max accepted (#724 low 1).
for v in 00 08 010 9999999999 99999999999999999999 -1 abc; do
  "$RH" lossy-pipe-guard --since "$v" --slug proj-slug --projects-dir "$T" >/dev/null 2>"$T/val.err"; rc=$?
  [ "$rc" -eq 2 ] && grep -qF "replay-hook: --since needs a whole number of days" "$T/val.err" \
    && ok "--since $v rejected (exit 2)" \
    || bad "--since $v: rc=$rc err=$(cat "$T/val.err")"
done

for v in 00 08 010 9999999999 99999999999999999999; do
  "$RH" lossy-pipe-guard --max-calls "$v" --slug proj-slug --projects-dir "$T" >/dev/null 2>"$T/val.err"; rc=$?
  [ "$rc" -eq 2 ] && grep -qF "replay-hook: --max-calls needs a non-negative integer" "$T/val.err" \
    && ok "--max-calls $v rejected (exit 2)" \
    || bad "--max-calls $v: rc=$rc err=$(cat "$T/val.err")"
done

for v in 00 08 010 9999999999 99999999999999999999; do
  "$RH" lossy-pipe-guard --progress "$v" --slug proj-slug --projects-dir "$T" >/dev/null 2>"$T/val.err"; rc=$?
  [ "$rc" -eq 2 ] && grep -qF "replay-hook: --progress needs a non-negative integer" "$T/val.err" \
    && ok "--progress $v rejected (exit 2)" \
    || bad "--progress $v: rc=$rc err=$(cat "$T/val.err")"
done

"$RH" lossy-pipe-guard --since 999999999 --max-calls 999999999 --progress 999999999 \
  --slug proj-slug --projects-dir "$T" >"$T/maxint.out" 2>"$T/maxint.err"; rc=$?
[ "$rc" -eq 0 ] \
  && [ ! -s "$T/maxint.err" ] \
  && _pipe_out=$(tail -1 "$T/maxint.out") \
  && grep -qxF "replay-hook: lossy-pipe-guard: 2/6 commands blocked across 2 files" <<<"$_pipe_out" \
  && ok "9-digit upper bound (999999999) accepted for --since, --max-calls, and --progress" \
  || bad "9-digit upper bound: rc=$rc err=$(cat "$T/maxint.err") out=$(tail -1 "$T/maxint.out")"

exit $fail
