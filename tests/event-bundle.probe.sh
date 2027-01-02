#!/bin/bash
# Probe: TASK-344 event bundle — python-backed PreToolUse hooks that opt in
# ("runner": "python" in events.json) run in ONE shared python process per
# event, with per-hook verdicts byte-identical to fork mode. Pins: the run.sh
# routing (one process serves two members), the migrated check modules and
# their fork/bundle equivalence, the SYG_EVENT_BUNDLE=0 opt-out, the per-member
# deadline (rc 124, buffered stdout, no synthetic stderr), and component
# disablement parity. Never run by tests/run-probes.sh's full form? It is —
# this file follows the normal probe contract (exit 0, ok:/FAIL: rows).
# Usage: tests/event-bundle.probe.sh   (from anywhere)

set -uo pipefail
# Keep bytecode out of the tree the probe copies.
export PYTHONDONTWRITEBYTECODE=1
export SYG_CONFIG=0
# Judge the knob-reading members under the knobs' defaults (their own probes
# unset the same set): a session's SYG_TRACKING_SURFACE / SYG_LONG_JOB_CMD /
# suite-mode knobs must not skew a row's verdict either way.
unset CLAUDE_CODE_REMOTE SYG_LOCAL_SUITE_RUNNERS SYG_LOCAL_SUITE_JOB_WRAPPERS \
  SYG_LOCAL_SUITE_SELECTION_FLAGS SYG_ALLOW_LOCAL_FULL_SUITE SYG_LONG_JOB_CMD \
  SYG_LOCAL_SUITE_MODE SYG_LOCAL_SUITE_MODE_CMD SYG_LOCAL_SUITE_MODE_CMD_TIMEOUT \
  SYG_BACKLOG_PRIORITY_STATUSES SYG_QUOTED_CMDSUB_CMDS SYG_LOSSY_PIPE_REWRITE \
  SYG_WORKTREE_BRANCH_REWRITE SYG_ROLE_SIZE_LIMIT
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOKS="$REPO/plugins/seyag/hooks"
COHORT=(cache-rm-redirect force-push-guard discard-guard cwd-drift-guard pr-parity-gate
  recursive-rm-guard broad-walk-guard push-tree-guard handback-live-task-gate
  session-url-gate worktree-branch-guard temporal-marker-guard ask-pretext-guard
  quoted-cmdsub-guard pr-merge-review-check local-suite-guard backlog-priority-guard
  grep-escaped-dollar-guard long-job-chain-guard live-checkout-guard
  python-heredoc-edit-guard upstream-submission-guard lossy-pipe-guard
  env-print-guard pr-body-ref-gate pipe-status-guard repo-declaration-guard
  subagent-alias-notice command-rules-guard push-bypass-guard role-file-size-guard
  memory-route-gate)
fail=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; fail=1; }

TMP=$(mktemp -d)
# SYG_PROBE_KEEP=1 keeps the scratch trees for debugging (off by default).
if [ "${SYG_PROBE_KEEP:-}" != 1 ]; then trap 'rm -rf "$TMP"' EXIT; fi
# run.sh's syntax-ok stamps and py cache go under the probe's own cache.
export XDG_CACHE_HOME="$TMP/xdg-cache"
PROJ="$TMP/proj"
mkdir -p "$PROJ"

# make_tree DEST: a runnable copy of the hooks tree (dispatcher, manifest
# support files, every python lib, the cohort's wrappers and check modules) —
# pattern from tests/hook-wiring.probe.sh. The wrappers and modules matter:
# without them syg_hook_ready skips every real hook ("no such seyag hook") and
# the equivalence rows pass vacuously on both sides.
make_tree() {
  local dest=$1 h
  mkdir -p "$dest/hooks/lib/checks" "$dest/lib" "$dest/proj"
  cp "$HOOKS/run.sh" "$dest/hooks/"
  cp "$HOOKS/components.tsv" "$dest/hooks/" 2>/dev/null || : > "$dest/hooks/components.tsv"
  for f in "$HOOKS"/lib/*; do
    [ -f "$f" ] && cp "$f" "$dest/hooks/lib/"
  done
  for f in "$REPO"/plugins/seyag/lib/*.py; do
    [ -f "$f" ] && cp "$f" "$dest/lib/"
  done
  for h in "${COHORT[@]}"; do
    cp "$HOOKS/$h.sh" "$dest/hooks/"
  done
  for f in "$HOOKS"/lib/checks/*.py; do
    [ -f "$f" ] && cp "$f" "$dest/hooks/lib/checks/"
  done
}

# payload TOOL COMMAND [CWD]: a PreToolUse hook payload with invented ids only.
payload() {
  jq -nc --arg t "$1" --arg c "$2" --arg d "${3:-$PROJ}" --arg s "event-bundle-probe-fixture" \
    '{tool_name: $t, tool_input: {command: $c}, cwd: $d, session_id: $s}'
}

# ev_run TREE OUT ERR [-- env...] -- hook cmd cwd: one run.sh --event call in a
# temp tree; rc in $EV_RC. Extra env goes through argv (mode toggles etc.).
ev_run() {
  local tree=$1 out=$2 err=$3 hook=$4 cmd=$5 cwd=${6:-$PROJ}; shift 6
  EV_RC=0
  payload Bash "$cmd" "$cwd" | CLAUDE_PROJECT_DIR="$PROJ" \
    "$@" bash "$tree/hooks/run.sh" --event PreToolUse --only "$hook" \
    >"$out" 2>"$err" || EV_RC=$?
}

# stub_pair TREE NAME: a stub hook .sh (fork marker on stderr) + a check module
# (bundle marker: one "<name> <pid>" row per call, marker text on member stderr).
stub_pair() {
  local tree=$1 name=$2 marker="$1/markers.pids" fork="$1/markers.fork"
  cat > "$tree/hooks/$name.sh" <<EOF
#!/bin/bash
printf '%s\n' "fork-$name" >> "$fork"
exit 0
EOF
  cat > "$tree/hooks/lib/checks/$name.py" <<PYEOF
import os
def check(t):
    with open("$marker", "a") as f:
        f.write("$name %d\n" % os.getpid())
    return (0, "", "bundle-$name\n")
PYEOF
}

# manifest TREE ENTRY-JSON: a one-group PreToolUse manifest from a JSON array
# of hook entries (already carrying any runner fields).
manifest() {
  local tree=$1 entries=$2
  jq -n --argjson hs "$entries" '{description: "event-bundle probe", hooks: {PreToolUse: [{matcher: "Bash", hooks: $hs}]}}' \
    > "$tree/hooks/events.json"
}

stub_entries() { # NAME...
  local n out=""
  for n in "$@"; do
    out+="$(jq -n --arg n "$n" '{type: "command", command: ("bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" " + $n), runner: "python"}'),"
  done
  echo "[${out%,}]"
}

# --- bundle module rows: each migrated check module exists, imports, callable check ---
# The loader's contract (cli_runner/event_bundle put hooks/lib on sys.path
# around the load; TASK-438): the row provides the same path for its direct
# exec, so the modules' top-level `import json_fields` resolves.
for h in "${COHORT[@]}"; do
  if [ -f "$HOOKS/lib/checks/$h.py" ] \
    && python3 -c 'import importlib.util, sys
sys.path.insert(0, sys.argv[2])
spec = importlib.util.spec_from_file_location("syg_probe_check", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
sys.exit(0 if callable(getattr(m, "check", None)) else 1)' "$HOOKS/lib/checks/$h.py" "$HOOKS/lib" 2>/dev/null; then
    ok "bundle module $h"
  else
    bad "bundle module $h: lib/checks/$h.py missing or check() not importable/callable"
  fi
done

# --- routing row: two runner-tagged stub members served by ONE python process ---
RT="$TMP/route"; make_tree "$RT"
stub_pair "$RT" zroute-a
stub_pair "$RT" zroute-b
manifest "$RT" "$(stub_entries zroute-a zroute-b)"
payload Bash 'git status --short' | CLAUDE_PROJECT_DIR="$PROJ" bash "$RT/hooks/run.sh" --event PreToolUse >"$RT/out" 2>"$RT/err" || :
rows=$(grep -c . "$RT/markers.pids" 2>/dev/null)
rows=${rows:-0}
pids=$(cut -d' ' -f2 "$RT/markers.pids" 2>/dev/null | sort -u | wc -l)
if [ "$rows" = 2 ] && [ "$pids" = 1 ] \
  && grep -q 'bundle-zroute-a' "$RT/err" && grep -q 'bundle-zroute-b' "$RT/err"; then
  ok "routing run.sh event bundle"
else
  bad "routing run.sh event bundle: marker rows=$rows distinct pids=$pids"
fi

# --- equivalence rows: the migrated hooks, fixtures through run.sh in BOTH modes ---
# fixture repo builders (invented names only)
FIX="$TMP/fix"; mkdir -p "$FIX"
CD_REPO="$FIX/cd-repo"; git init -q "$CD_REPO" 2>/dev/null
git -C "$CD_REPO" -c user.email=fixture@example -c user.name=Fixture add -A 2>/dev/null
mkdir -p "$CD_REPO/sub"
printf 'root\n' > "$CD_REPO/rootfile.txt"; printf 'local\n' > "$CD_REPO/sub/local.txt"
git -C "$CD_REPO" -c user.email=fixture@example -c user.name=Fixture add -A
git -C "$CD_REPO" -c user.email=fixture@example -c user.name=Fixture commit -qm fixture
PP="$FIX/pp-repo"; git init -q "$PP" 2>/dev/null
mkdir -p "$PP/docs"; printf '# parity fixture\n' > "$PP/docs/harness-parity.md"
git -C "$PP" -c user.email=fixture@example -c user.name=Fixture add -A
git -C "$PP" -c user.email=fixture@example -c user.name=Fixture commit -qm fixture

# eq_hook HOOK -- env=VAR=VAL -- CWD1|CMD1 CWD2|CMD2 ...
# Runs each fixture in bundle mode then fork mode (SYG_EVENT_BUNDLE=0) through
# the temp tree, and requires identical rc, stdout and stderr — compared as
# three SEPARATE channels (a concatenated out+err comparison cannot see a
# member that swapped its stdout and stderr when one side is empty).
eq_hook() {
  local h=$1; shift
  local -a envs=() fxs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  fxs=("$@")
  local tree="$TMP/eq-$h"; make_tree "$tree"
  cp "$HOOKS/events.json" "$tree/hooks/events.json"
  local fx cwd cmd i rc_a rc_b mismatch=""
  i=0
  for fx in "${fxs[@]}"; do
    cwd=${fx%%|*}; cmd=${fx#*|}
    # Each mode gets its OWN state home: hooks that write state (push-tree's
    # judge, handback's refusal count) must start every fixture from the same
    # fresh state in both modes, or the second mode would inherit the first
    # mode's written state and diverge.
    ev_run "$tree" "$TMP/eq-a.out" "$TMP/eq-a.err" "$h" "$cmd" "$cwd" \
      env "${envs[@]}" XDG_STATE_HOME="$TMP/eq-state-a"
    rc_a=$EV_RC
    ev_run "$tree" "$TMP/eq-b.out" "$TMP/eq-b.err" "$h" "$cmd" "$cwd" \
      env SYG_EVENT_BUNDLE=0 "${envs[@]}" XDG_STATE_HOME="$TMP/eq-state-b"
    rc_b=$EV_RC
    local div=""
    [ "$rc_a" = "$rc_b" ] || div+="rc($rc_a/$rc_b) "
    cmp -s "$TMP/eq-a.out" "$TMP/eq-b.out" || div+="out "
    cmp -s "$TMP/eq-a.err" "$TMP/eq-b.err" || div+="err "
    [ -n "$div" ] && mismatch+="#$i($div) "
    i=$((i + 1))
  done
  if [ -z "$mismatch" ]; then
    ok "bundle equivalence $h"
  else
    bad "bundle equivalence $h: fixture(s) $mismatch diverge between bundle and fork"
  fi
}

eq_hook cache-rm-redirect -- \
  "$PROJ|git status --short" \
  "$PROJ|rm -rf node_modules" \
  "$PROJ|SYG_ALLOW_CACHE_RM=1 rm -rf __pycache__"

# --- absolute verdict row: the bundle path carries the real block verdict ---
# Fork parity alone cannot catch a both-sides-wrong conversion; the hook probe
# covers the wrapper, this row covers the BUNDLE path absolutely: the cache-rm
# block fixture through bundle mode must exit 2 with the merged banner. The
# fixture cwd is a GIT REPO — outside one the hook deliberately allows.
BV="$TMP/blockverdict"; make_tree "$BV"
cp "$HOOKS/events.json" "$BV/hooks/events.json"
cp "$HOOKS/cache-rm-redirect.sh" "$BV/hooks/"
git init -q "$BV/proj" 2>/dev/null && printf 'fixture\n' > "$BV/proj/f.txt" \
  && git -C "$BV/proj" add -A
payload Bash 'rm -rf node_modules' "$BV/proj" | CLAUDE_PROJECT_DIR="$BV/proj" \
  bash "$BV/hooks/run.sh" --event PreToolUse --only cache-rm-redirect \
  >"$BV/out" 2>"$BV/err"; bv_rc=$?
bv_hits=$(grep -c 'CACHE-RM REDIRECT' "$BV/err")
bv_hits=${bv_hits:-0}
if [ "$bv_rc" = 2 ] && [ "$bv_hits" -ge 1 ]; then
  ok "bundle block verdict cache-rm-redirect"
else
  bad "bundle block verdict cache-rm-redirect: rc=$bv_rc, banner hits=$bv_hits"
fi

eq_hook force-push-guard -- \
  "$PROJ|git status --short" \
  "$REPO|git push -f origin no-such-fixture-branch" \
  "$REPO|git push origin main:main --quiet"

# command-rules-guard: the knob names a rules file of the fixture's own (the
# probe's HOME is the machine's, so no default file is read). The ask output
# must not be empty in bundle mode either: an empty result on both sides would
# prove nothing.
CR_RULES="$TMP/cr-rules"
printf 'ask git stash pop*\ndeny git push --force*\n' >"$CR_RULES"
eq_hook command-rules-guard "SYG_COMMAND_RULES_FILE=$CR_RULES" -- \
  "$PROJ|git status --short" \
  "$PROJ|git stash pop" \
  "$PROJ|git push --force origin main"
cr_out=$(payload Bash 'git stash pop' "$PROJ" | env SYG_COMMAND_RULES_FILE="$CR_RULES" \
  CLAUDE_PROJECT_DIR="$PROJ" XDG_STATE_HOME="$TMP/eq-state-cr" \
  bash "$TMP/eq-command-rules-guard/hooks/run.sh" --event PreToolUse --only command-rules-guard 2>/dev/null)
if [ -n "$cr_out" ] && jq -e '.hookSpecificOutput.permissionDecision == "ask"' >/dev/null 2>&1 <<<"$cr_out"; then
  ok "bundle ask output command-rules-guard"
else
  bad "bundle ask output command-rules-guard: empty or not an ask ('$cr_out')"
fi

eq_hook discard-guard -- \
  "$PROJ|git status --short" \
  "$REPO|git reset --hard HEAD~1" \
  "$REPO|git clean -n"

eq_hook cwd-drift-guard -- \
  "$CD_REPO/sub|git add local.txt" \
  "$CD_REPO/sub|git add rootfile.txt" \
  "$CD_REPO/sub|git status --short"

eq_hook pr-parity-gate -- \
  "$PROJ|git status --short" \
  "$PP|gh pr create --body-file no-such-body.md" \
  "$PP|gh pr edit -R other/example --body-file no-such-body.md"

eq_hook recursive-rm-guard -- \
  "$PROJ|git status --short" \
  "$PROJ|rm -rf build-output" \
  "$PROJ|git worktree remove -f ../no-such-wt"

# --- nudge bytes row: the rc-10 nudge JSON is byte-identical to the old
# wrapper's jq -nc construction (fork mode's exact stdout; the equivalence row
# above already pins both modes' run.sh-merged channels).
NB="$TMP/nudge"; make_tree "$NB"
payload Bash 'git worktree remove -f ../no-such-wt' "$PROJ" \
  | python3 -I -B "$NB/hooks/lib/cli_runner.py" checks/recursive-rm-guard \
  >"$NB/out" 2>"$NB/err"; nb_rc=$?
nb_want=$(jq -nc --arg ctx "worktree removal is gated by safe-worktree-clean — run it first; it removes SAFE trees on --apply" \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $ctx}}')
if [ "$nb_rc" = 0 ] && [ ! -s "$NB/err" ] \
  && [ "$(cat "$NB/out")" = "$nb_want" ] && [ "$(wc -l < "$NB/out")" -eq 1 ]; then
  ok "recursive-rm nudge bytes match the jq construction"
else
  bad "recursive-rm nudge bytes match the jq construction: rc=$nb_rc, out=$(head -c 200 "$NB/out"), want=$nb_want"
fi

eq_hook broad-walk-guard -- \
  "$PROJ|git status --short" \
  "$PROJ|find / -name no-such-fixture" \
  "$PROJ|find / -name no-such-fixture # SYG_ALLOW_BROAD_WALK=1" \
  "$PROJ|SYG_ALLOW_BROAD_WALK=1 find / -name no-such-fixture" \
  "$PROJ|find . -maxdepth 2"

# push-tree fixtures: a repo and a linked worktree of it. The fixture's commit
# sets the session's commit tree in the judge's state; the fixture's push runs
# from the worktree, so the first run blocks, records the acknowledged pair,
# and the re-run (same command, fresh in each mode's state home) passes.
PT_REPO="$FIX/pt-repo"; git init -q "$PT_REPO" 2>/dev/null
printf 'pt\n' > "$PT_REPO/pt.txt"
git -C "$PT_REPO" -c user.email=fixture@example -c user.name=Fixture add -A
git -C "$PT_REPO" -c user.email=fixture@example -c user.name=Fixture commit -qm fixture
PT_WT="$FIX/pt-wt"
git -C "$PT_REPO" worktree add -q -b pt-fixture-wt "$PT_WT" >/dev/null 2>&1
PT_CMD="cd '$PT_REPO' && git commit --allow-empty -m pt-fixture && cd '$PT_WT' && git push"

eq_hook push-tree-guard -- \
  "$PROJ|git status --short" \
  "$PROJ|$PT_CMD" \
  "$PROJ|$PT_CMD"

# handback fixtures: agent transcripts under the payload's transcript_path
# dir, the record shape hooks/handback-live-task-gate.probe.sh builds (a
# background launch plus its owned task id; ids invented).
HB_PARENT="$FIX/hb/main.jsonl"
mkdir -p "$FIX/hb"
printf '%s\n' '{"type":"user","message":{"role":"user","content":"start"}}' >"$HB_PARENT"
hb_agent_t() { # SID AID LINE...: write one agent transcript for a fixture
  mkdir -p "$FIX/hb/$1/subagents"
  printf '%s\n' "${@:3}" >"$FIX/hb/$1/subagents/agent-$2.jsonl"
}
hb_payload() { # SID AID: a SubagentHandback payload
  jq -cn --arg s "$1" --arg a "$2" --arg t "$HB_PARENT" \
    '{tool_name: "SubagentHandback", transcript_path: $t, tool_input: {message: "done"}, tool_use_id: "tu-eq", session_id: $s, agent_id: $a}'
}
hb_agent_t hb-eq-clean hb-a \
  '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Report ready."}]}}'
hb_agent_t hb-eq-live hb-a \
  '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"tu-eq1","name":"Bash","input":{"command":"sleep 600; cat build.log","description":"Watch build log","run_in_background":true}}]}}' \
  '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu-eq1","content":"Command running in background with ID: bfeq0001"}]},"toolUseResult":{"backgroundTaskId":"bfeq0001"}}'

# Same three-channel comparison as eq_hook, on a SubagentHandback payload;
# each mode gets its own state home so the refusal count starts at 1 in both.
eq_handback() {
  local h=handback-live-task-gate sid rc_a rc_b mismatch="" div
  local tree="$TMP/eq-handback"; make_tree "$tree"
  cp "$HOOKS/events.json" "$tree/hooks/events.json"
  for sid in "$@"; do
    rc_a=0; rc_b=0
    hb_payload "$sid" hb-a | CLAUDE_PROJECT_DIR="$PROJ" env XDG_STATE_HOME="$TMP/eq-state-a" \
      bash "$tree/hooks/run.sh" --event PreToolUse --only "$h" \
      >"$TMP/eq-a.out" 2>"$TMP/eq-a.err" || rc_a=$?
    hb_payload "$sid" hb-a | CLAUDE_PROJECT_DIR="$PROJ" env SYG_EVENT_BUNDLE=0 XDG_STATE_HOME="$TMP/eq-state-b" \
      bash "$tree/hooks/run.sh" --event PreToolUse --only "$h" \
      >"$TMP/eq-b.out" 2>"$TMP/eq-b.err" || rc_b=$?
    div=""
    [ "$rc_a" = "$rc_b" ] || div+="rc($rc_a/$rc_b) "
    cmp -s "$TMP/eq-a.out" "$TMP/eq-b.out" || div+="out "
    cmp -s "$TMP/eq-a.err" "$TMP/eq-b.err" || div+="err "
    [ -n "$div" ] && mismatch+="$sid($div) "
  done
  if [ -z "$mismatch" ]; then
    ok "bundle equivalence handback-live-task-gate"
  else
    bad "bundle equivalence handback-live-task-gate: fixture(s) $mismatch diverge between bundle and fork"
  fi
}
eq_handback hb-eq-clean hb-eq-live

# subagent-alias-notice: a remapped fable alias on an Agent payload. Same
# three-channel comparison; each mode gets its own state home, and the output
# must not be empty (a silent pass on both sides would prove nothing).
SA_PAYLOAD=$(jq -cn --arg c "$PROJ" \
  '{tool_name: "Agent", tool_input: {model: "fable", prompt: "fixture"}, cwd: $c, session_id: "sa-eq-fixture"}')
sa_rc_a=0; sa_rc_b=0
sa_tree="$TMP/eq-subagent"; make_tree "$sa_tree"
cp "$HOOKS/events.json" "$sa_tree/hooks/events.json"
printf '%s\n' "$SA_PAYLOAD" | CLAUDE_PROJECT_DIR="$PROJ" env -u CLAUDE_CODE_SUBAGENT_MODEL_FORCE ANTHROPIC_DEFAULT_FABLE_MODEL=vendor-x/model-y \
  XDG_STATE_HOME="$TMP/eq-sa-state-a" \
  bash "$sa_tree/hooks/run.sh" --event PreToolUse --only subagent-alias-notice \
  >"$TMP/eq-sa-a.out" 2>"$TMP/eq-sa-a.err" || sa_rc_a=$?
printf '%s\n' "$SA_PAYLOAD" | CLAUDE_PROJECT_DIR="$PROJ" env -u CLAUDE_CODE_SUBAGENT_MODEL_FORCE ANTHROPIC_DEFAULT_FABLE_MODEL=vendor-x/model-y \
  SYG_EVENT_BUNDLE=0 XDG_STATE_HOME="$TMP/eq-sa-state-b" \
  bash "$sa_tree/hooks/run.sh" --event PreToolUse --only subagent-alias-notice \
  >"$TMP/eq-sa-b.out" 2>"$TMP/eq-sa-b.err" || sa_rc_b=$?
sa_div=""
[ "$sa_rc_a" = "$sa_rc_b" ] || sa_div+="rc($sa_rc_a/$sa_rc_b) "
cmp -s "$TMP/eq-sa-a.out" "$TMP/eq-sa-b.out" || sa_div+="out "
cmp -s "$TMP/eq-sa-a.err" "$TMP/eq-sa-b.err" || sa_div+="err "
[ -s "$TMP/eq-sa-a.out" ] || sa_div+="empty-output "
if [ -z "$sa_div" ]; then
  ok "bundle equivalence subagent-alias-notice"
else
  bad "bundle equivalence subagent-alias-notice: $sa_div"
fi

# --- TASK-438 cohort-2: session-url-gate, worktree-branch-guard,
# temporal-marker-guard, ask-pretext-guard ---
# Fixture repos (invented ids only): a link-free repo for the session-url
# commit fixture, a plain repo for the worktree fixtures, and a repo with a
# STAGED (never committed) code-comment line carrying a temporal marker for
# the temporal fixtures — commit_lines reads the staged diff, so a committed
# fixture file would read as no change.
SU_REPO="$FIX/su-repo"; git init -q "$SU_REPO" 2>/dev/null
printf 'su\n' > "$SU_REPO/su.txt"
git -C "$SU_REPO" -c user.email=fixture@example -c user.name=Fixture add -A
git -C "$SU_REPO" -c user.email=fixture@example -c user.name=Fixture commit -qm fixture
WB_REPO="$FIX/wb-repo"; git init -q "$WB_REPO" 2>/dev/null
printf 'wb\n' > "$WB_REPO/wb.txt"
git -C "$WB_REPO" -c user.email=fixture@example -c user.name=Fixture add -A
git -C "$WB_REPO" -c user.email=fixture@example -c user.name=Fixture commit -qm fixture
TP_REPO="$FIX/tp-repo"; git init -q "$TP_REPO" 2>/dev/null
printf 'base\n' > "$TP_REPO/base.txt"
git -C "$TP_REPO" -c user.email=fixture@example -c user.name=Fixture add -A
git -C "$TP_REPO" -c user.email=fixture@example -c user.name=Fixture commit -qm fixture
printf '# Surfaced 2026-01-02\nprint("fixture")\n' > "$TP_REPO/fixture.py"
git -C "$TP_REPO" -c user.email=fixture@example -c user.name=Fixture add -A

# The fixture link is built by concatenation (session-url-gate.probe.sh's
# pattern): a literal full URL in this file would match the very SECRET regex
# the gate scans staged content for, blocking its own commit.
SU_ID="fixture01"
SU_LINK="https://claude.ai/code/session_${SU_ID}"

eq_hook session-url-gate -- \
  "$PROJ|git status --short" \
  "$SU_REPO|git commit -m 'note $SU_LINK'" \
  "$PROJ|git status --short; echo gh word"

eq_hook worktree-branch-guard -- \
  "$PROJ|git status --short" \
  "$WB_REPO|git worktree add -b main .claude/worktrees/bv-fixture" \
  "$WB_REPO|git worktree add -d .claude/worktrees/bv-detach"

# Invalid SYG_WORKTREE_BRANCH_RE: both modes must allow with the identical
# non-blocking additionalContext JSON on stdout (the module renders it with
# json_fields.dumps, the old wrapper with jq -Rsc).
eq_hook worktree-branch-guard 'SYG_WORKTREE_BRANCH_RE=[' -- \
  "$WB_REPO|git worktree add -b main .claude/worktrees/bv-fixture"

eq_hook temporal-marker-guard -- \
  "$PROJ|git status --short" \
  "$TP_REPO|git commit -m x" \
  "$TP_REPO|SYG_ALLOW_TEMPORAL=1 git commit -m x"

# ask-pretext payloads: AskUserQuestion, rule (a) needs only tool_input (no
# transcript, no state), so the compare is rc + both channels; fresh state
# homes per mode as everywhere above.
ask_payload() { # QUESTION SID
  jq -cn --arg q "$1" --arg s "$2" \
    '{tool_name: "AskUserQuestion", tool_input: {questions: [{question: $q, options: [{label: "Yes", description: "go ahead"}]}]}, session_id: $s}'
}

eq_askpretext() { # QUESTION|SID ...
  local h=ask-pretext-guard fx q sid rc_a rc_b mismatch="" div
  local tree="$TMP/eq-askpretext"; make_tree "$tree"
  cp "$HOOKS/events.json" "$tree/hooks/events.json"
  for fx in "$@"; do
    q=${fx%%|*}; sid=${fx#*|}
    rc_a=0; rc_b=0
    ask_payload "$q" "$sid" | CLAUDE_PROJECT_DIR="$PROJ" env XDG_STATE_HOME="$TMP/eq-state-a" \
      bash "$tree/hooks/run.sh" --event PreToolUse --only "$h" \
      >"$TMP/eq-a.out" 2>"$TMP/eq-a.err" || rc_a=$?
    ask_payload "$q" "$sid" | CLAUDE_PROJECT_DIR="$PROJ" env SYG_EVENT_BUNDLE=0 XDG_STATE_HOME="$TMP/eq-state-b" \
      bash "$tree/hooks/run.sh" --event PreToolUse --only "$h" \
      >"$TMP/eq-b.out" 2>"$TMP/eq-b.err" || rc_b=$?
    div=""
    [ "$rc_a" = "$rc_b" ] || div+="rc($rc_a/$rc_b) "
    cmp -s "$TMP/eq-a.out" "$TMP/eq-b.out" || div+="out "
    cmp -s "$TMP/eq-a.err" "$TMP/eq-b.err" || div+="err "
    [ -n "$div" ] && mismatch+="$sid($div) "
  done
  if [ -z "$mismatch" ]; then
    ok "bundle equivalence ask-pretext-guard"
  else
    bad "bundle equivalence ask-pretext-guard: fixture(s) $mismatch diverge between bundle and fork"
  fi
}
eq_askpretext \
  'Should I proceed with the fixture?|ask-eq-clean' \
  'as I said above, should I proceed?|ask-eq-pointer'

# --- TASK-438 block-verdict rows: one per migrated hook, bundle mode only,
# asserting rc 2 + the real banner on merged stderr (fork parity alone cannot
# catch a both-sides-wrong conversion; the hook probes cover the wrappers,
# these rows cover the BUNDLE path absolutely).
bv_row() { # HOOK CWD CMD BANNER
  local h=$1 cwd=$2 cmd=$3 banner=$4 rc hits
  local tree="$TMP/bv-$h"; make_tree "$tree"
  cp "$HOOKS/events.json" "$tree/hooks/events.json"
  payload Bash "$cmd" "$cwd" | CLAUDE_PROJECT_DIR="$PROJ" \
    bash "$tree/hooks/run.sh" --event PreToolUse --only "$h" \
    >"$tree/out" 2>"$tree/err"; rc=$?
  hits=$(grep -cF "$banner" "$tree/err")
  hits=${hits:-0}
  if [ "$rc" = 2 ] && [ "$hits" -ge 1 ]; then
    ok "bundle block verdict $h"
  else
    bad "bundle block verdict $h: rc=$rc, banner hits=$hits"
  fi
}
bv_row session-url-gate "$SU_REPO" \
  "git commit -m 'note $SU_LINK'" \
  "blocked: a Claude session link"
# push-bypass-guard: a private repo with a github.com remote whose effective
# core.hooksPath is a dispatcher dir (its marker plus the plugin root), which a
# copied hooks tree recognizes too.
PB_DISP="$FIX/pb-dispatcher"; mkdir -p "$PB_DISP"
: > "$PB_DISP/.seyag-git-hooks"
printf '%s\n' "$REPO/plugins/seyag" > "$PB_DISP/plugin-root"
PB_REPO="$FIX/pb-repo"; git init -q "$PB_REPO" 2>/dev/null
git -C "$PB_REPO" remote add origin git@github.com:acme/widget.git
git -C "$PB_REPO" config core.hooksPath "$PB_DISP"
eq_hook push-bypass-guard -- \
  "$PB_REPO|git push origin main" \
  "$PB_REPO|git push --no-verify origin main" \
  "$PB_REPO|SYG_ALLOW_DIRECT_PUSH=1 git push --no-verify origin main"
bv_row push-bypass-guard "$PB_REPO" \
  "git push --no-verify origin main" \
  "would get a push past the seyag pre-push direct-push check"
bv_row worktree-branch-guard "$WB_REPO" \
  "git worktree add -b main .claude/worktrees/bv-fixture && git push origin main" \
  "WORKTREE-BRANCH GUARD — blocked"
# Absolute rewrite rows for worktree-branch-guard (default SYG_WORKTREE_BRANCH_REWRITE=1)
# in both bundle and fork modes: additionalContext + updatedInput preserving extra keys.
WBV="$TMP/wb-rewrite"; make_tree "$WBV"
cp "$HOOKS/events.json" "$WBV/hooks/events.json"
mkdir -p "$WBV/config"; cp "$REPO/plugins/seyag/config/knobs.tsv" "$WBV/config/"
WB_RW_CMD="git worktree add -b worktree-bv .claude/worktrees/bv HEAD"
for mode in 1 0; do
  jq -n --arg c "$WB_RW_CMD" --arg d "$WB_REPO" '{tool_name:"Bash",tool_input:{command:$c,description:"d",timeout:5},cwd:$d}' >"$WBV/payload"
  # The row pins the guard's DEFAULT rewrite rule (the env RE unset, so
  # worktree-bv matches ^worktree-agent-): clear the user-scope knobs the way
  # fc_leg clears SYG_FAIL_CLOSED_HOOKS, so a machine's SYG_WORKTREE_BRANCH_RE
  # cannot plain-allow the fixture branch and redden the row.
  env -u SYG_WORKTREE_BRANCH_RE -u SYG_WORKTREE_BRANCH_REWRITE -u SYG_WORKTREE_STEER \
    CLAUDE_PROJECT_DIR="$PROJ" SYG_EVENT_BUNDLE=$mode \
    bash "$WBV/hooks/run.sh" --event PreToolUse --only worktree-branch-guard \
    <"$WBV/payload" >"$WBV/out" 2>"$WBV/err"; wbv_rc=$?
  if [ "$wbv_rc" = 0 ] && [ ! -s "$WBV/err" ] \
    && jq -e '.hookSpecificOutput.hookEventName=="PreToolUse" and .hookSpecificOutput.updatedInput.command=="git worktree add -b worktree-agent-bv .claude/worktrees/bv HEAD" and .hookSpecificOutput.updatedInput.description=="d" and .hookSpecificOutput.updatedInput.timeout==5 and (.hookSpecificOutput.additionalContext | contains("worktree-agent-bv"))' "$WBV/out" >/dev/null 2>&1; then
    ok "worktree-branch-guard rewrite forwards additionalContext and updatedInput (SYG_EVENT_BUNDLE=$mode)"
  else
    bad "worktree-branch-guard rewrite (SYG_EVENT_BUNDLE=$mode): rc=$wbv_rc out=$(cat "$WBV/out") err=$(cat "$WBV/err")"
  fi
done
bv_row temporal-marker-guard "$TP_REPO" \
  "git commit -m x" \
  "TEMPORAL-MARKER GUARD:"

APV="$TMP/bv-askpretext"; make_tree "$APV"
cp "$HOOKS/events.json" "$APV/hooks/events.json"
ask_payload 'as I said above, should I proceed?' bv-ask-fixture \
  | CLAUDE_PROJECT_DIR="$PROJ" bash "$APV/hooks/run.sh" --event PreToolUse --only ask-pretext-guard \
  >"$APV/out" 2>"$APV/err"; ap_rc=$?
ap_hits=$(grep -cF 'ASK POINTS OUTSIDE ITSELF' "$APV/err")
ap_hits=${ap_hits:-0}
if [ "$ap_rc" = 2 ] && [ "$ap_hits" -ge 1 ]; then
  ok "bundle block verdict ask-pretext-guard"
else
  bad "bundle block verdict ask-pretext-guard: rc=$ap_rc, banner hits=$ap_hits"
fi

# --- TASK-438 cohort-2 batch 2: quoted-cmdsub-guard, local-suite-guard,
# backlog-priority-guard, pr-merge-review-check ---
# Fixtures (invented names only): an adopted suite dir (the marker file only —
# adoption is read, the suite never runs), and a backlog.md store dir (config
# only; default_status pins the judged status explicitly).
LS_ADOPT="$FIX/ls-adopted"; mkdir -p "$LS_ADOPT/.claude/cloud"
printf '# fixture adoption marker\n' > "$LS_ADOPT/.claude/cloud/suite.md"
BL_STORE="$FIX/bl-store"; mkdir -p "$BL_STORE/backlog"
printf 'default_status: To Do\n' > "$BL_STORE/backlog/config.yml"

# quoted-cmdsub: a plain subject allows, a double-quoted substitution blocks,
# the env bypass allows — the module honors it too (bundle mode never runs the
# wrapper's early exit). $(date) is the wrapper's SAFE-date class: the block
# fixture uses $(id), the hook probe's own pinned shape.
eq_hook quoted-cmdsub-guard -- \
  "$PROJ|git commit -m 'plain subject'" \
  "$PROJ|git commit -m \"fix \$(id)\"" \
  "$PROJ|SYG_ALLOW_QUOTED_CMDSUB=1 git commit -m \"fix \$(id)\""

# local-suite: a named probe and a --shard slice stay local; a full run in the
# adopted fixture blocks (the adoption marker, not a real suite, decides).
eq_hook local-suite-guard -- \
  "$LS_ADOPT|tests/run some-probe" \
  "$LS_ADOPT|bash tests/run" \
  "$LS_ADOPT|tests/run --shard 2/3"

# backlog-priority: only under the backlog-md surface; a create carrying
# --priority allows, one without blocks against the store fixture.
eq_hook backlog-priority-guard 'SYG_TRACKING_SURFACE=backlog-md' -- \
  "$BL_STORE|backlog task create x --priority high" \
  "$BL_STORE|backlog task create x" \
  "$BL_STORE|backlog task create x # SYG_ALLOW_NO_PRIORITY=1" \
  "$BL_STORE|SYG_ALLOW_NO_PRIORITY=1 backlog task create x"

# pr-merge: network-free shapes only. The compound and scope-moved refusals
# resolve from the extraction alone and exit 2 BEFORE any gh call (verified at
# base with a loud gh stub that never ran), and `git status --short` never
# passes the merge-substring prefilter.
eq_hook pr-merge-review-check -- \
  "$PROJ|git status --short" \
  "$PROJ|gh pr merge 1 && gh pr merge 2" \
  "$PROJ|cd /tmp && gh pr merge 5"

# --- TASK-438 batch-2 block verdicts: bundle mode must carry the real banner ---
bv_row quoted-cmdsub-guard "$PROJ" \
  'git commit -m "fix $(id)"' \
  'QUOTED-CMDSUB GUARD:'
bv_row local-suite-guard "$LS_ADOPT" \
  'bash tests/run' \
  'LOCAL SUITE GUARD'
bv_row pr-merge-review-check "$PROJ" \
  'gh pr merge 1 && gh pr merge 2' \
  'ONE MERGE PER COMMAND'

# backlog needs the activation env, which bv_row does not carry: an inline row
# on the ask-pretext pattern.
BPV="$TMP/bv-backlog"; make_tree "$BPV"
cp "$HOOKS/events.json" "$BPV/hooks/events.json"
payload Bash 'backlog task create x' "$BL_STORE" \
  | CLAUDE_PROJECT_DIR="$PROJ" env SYG_TRACKING_SURFACE=backlog-md \
  bash "$BPV/hooks/run.sh" --event PreToolUse --only backlog-priority-guard \
  >"$BPV/out" 2>"$BPV/err"; bp_rc=$?
bp_hits=$(grep -cF 'BACKLOG PRIORITY GUARD' "$BPV/err")
bp_hits=${bp_hits:-0}
if [ "$bp_rc" = 2 ] && [ "$bp_hits" -ge 1 ]; then
  ok "bundle block verdict backlog-priority-guard"
else
  bad "bundle block verdict backlog-priority-guard: rc=$bp_rc, banner hits=$bp_hits"
fi

# --- TASK-438 cohort 3 part A: grep-escaped-dollar-guard, long-job-chain-guard,
# live-checkout-guard, python-heredoc-edit-guard ---
# Fixtures: each wrapper's pinned shapes. The eaten-`$` and inline-python
# fixtures are single-quoted so the probe's own shell does not eat the
# backslash; the live-checkout fixture is a fixture repo whose top carries the
# marketplace.json marker the guard's auto-discovery reads (invented name).
LV_REPO="$FIX/live-repo"
git init -q -b main "$LV_REPO" 2>/dev/null
mkdir -p "$LV_REPO/.claude-plugin"
printf '{"name":"eq-live","plugins":[{"name":"eq-live","source":"./plugins/eq-live"}]}\n' \
  > "$LV_REPO/.claude-plugin/marketplace.json"
printf 'tracked\n' > "$LV_REPO/tracked.txt"
git -C "$LV_REPO" add .claude-plugin/marketplace.json tracked.txt 2>/dev/null
git -C "$LV_REPO" -c user.email=fixture@example -c user.name=Fixture commit -qm fixture 2>/dev/null

eq_hook grep-escaped-dollar-guard -- \
  "$PROJ|git status --short" \
  '$PROJ|grep -rn "\$extends" src' \
  '$PROJ|grep -rnF "\$extends" src'

eq_hook long-job-chain-guard -- \
  "$PROJ|long-job run N -- a && b" \
  "$PROJ|long-job run N -- bash -c 'a && b'" \
  "$PROJ|echo hello && pwd -P"

eq_hook live-checkout-guard -- \
  "$PROJ|git status --short" \
  "$LV_REPO|git commit -m wip" \
  "$LV_REPO|git stash list"

# role-file-size-guard: Bash equivalence + explicit rc-2 block verdicts for
# both Bash and Write/Edit under bundle mode.
RFS_ROLES="$FIX/rfs-roles"
mkdir -p "$RFS_ROLES"
RFS_FILE="$RFS_ROLES/fixture.md"
RFS_BIG=$(python3 -c 'print("x" * 10000)')
printf -- '---\nrole: Fixture\nsyg_role: true\n---\n\nShort\n' > "$RFS_FILE"
eq_hook role-file-size-guard "SYG_ROLE_DIR=$RFS_ROLES" -- \
  "$PROJ|git status --short" \
  "$PROJ|echo small >> '$RFS_FILE'" \
  "$PROJ|echo '$RFS_BIG' >> '$RFS_FILE'"
ev_run "$TMP/eq-role-file-size-guard" "$TMP/rfs-b.out" "$TMP/rfs-b.err" \
  role-file-size-guard "echo '$RFS_BIG' >> '$RFS_FILE'" "$PROJ" \
  env "SYG_ROLE_DIR=$RFS_ROLES" XDG_STATE_HOME="$TMP/eq-state-rfs-b"
if [ "$EV_RC" = 2 ] && grep -qF "role-file-size-guard" "$TMP/rfs-b.err"; then
  ok "bundle block verdict role-file-size-guard (Bash)"
else
  bad "bundle block verdict role-file-size-guard (Bash): rc=$EV_RC err=$(cat "$TMP/rfs-b.err")"
fi
RFS_W_RC=0
jq -nc --arg p "$RFS_FILE" --arg c $'---\nrole: Fixture\nsyg_role: true\n---\n\n'"$RFS_BIG"$'\n' --arg d "$PROJ" \
  '{tool_name: "Write", tool_input: {file_path: $p, content: $c}, cwd: $d}' \
  | CLAUDE_PROJECT_DIR="$PROJ" env "SYG_ROLE_DIR=$RFS_ROLES" XDG_STATE_HOME="$TMP/eq-state-rfs-w" \
    bash "$TMP/eq-role-file-size-guard/hooks/run.sh" --event PreToolUse --only role-file-size-guard \
    >"$TMP/rfs-w.out" 2>"$TMP/rfs-w.err" || RFS_W_RC=$?
if [ "$RFS_W_RC" = 2 ] && grep -qF "role-file-size-guard" "$TMP/rfs-w.err"; then
  ok "bundle block verdict role-file-size-guard (Write)"
else
  bad "bundle block verdict role-file-size-guard (Write): rc=$RFS_W_RC err=$(cat "$TMP/rfs-w.err")"
fi

# memory-route-gate: Bash equivalence + explicit rc-2 block verdicts for
# both Bash and Write under bundle mode (hermetic via CLAUDE_CONFIG_DIR).
MRG_CONF="$FIX/mrg-conf"
MRG_MEM="$MRG_CONF/projects/-eq-proj/memory"
mkdir -p "$MRG_MEM"
MRG_FILE="$MRG_MEM/new-note.md"
eq_hook memory-route-gate "CLAUDE_CONFIG_DIR=$MRG_CONF" -- \
  "$PROJ|git status --short" \
  "$PROJ|printf '---\nwhy-memory: a pointer to an external dashboard\n---\nbody\n' > '$MRG_FILE'" \
  "$PROJ|printf 'plain\n' > '$MRG_FILE'"
ev_run "$TMP/eq-memory-route-gate" "$TMP/mrg-b.out" "$TMP/mrg-b.err" \
  memory-route-gate "printf 'plain\n' > '$MRG_FILE'" "$PROJ" \
  env "CLAUDE_CONFIG_DIR=$MRG_CONF" XDG_STATE_HOME="$TMP/eq-state-mrg-b"
if [ "$EV_RC" = 2 ] && grep -qF "MEMORY ROUTE GATE" "$TMP/mrg-b.err"; then
  ok "bundle block verdict memory-route-gate (Bash)"
else
  bad "bundle block verdict memory-route-gate (Bash): rc=$EV_RC err=$(cat "$TMP/mrg-b.err")"
fi
MRG_W_RC=0
jq -nc --arg p "$MRG_FILE" --arg c $'# Note\n\nbody\n' --arg d "$PROJ" \
  '{tool_name: "Write", tool_input: {file_path: $p, content: $c}, cwd: $d}' \
  | CLAUDE_PROJECT_DIR="$PROJ" env "CLAUDE_CONFIG_DIR=$MRG_CONF" XDG_STATE_HOME="$TMP/eq-state-mrg-w" \
    bash "$TMP/eq-memory-route-gate/hooks/run.sh" --event PreToolUse --only memory-route-gate \
    >"$TMP/mrg-w.out" 2>"$TMP/mrg-w.err" || MRG_W_RC=$?
if [ "$MRG_W_RC" = 2 ] && grep -qF "MEMORY ROUTE GATE" "$TMP/mrg-w.err"; then
  ok "bundle block verdict memory-route-gate (Write)"
else
  bad "bundle block verdict memory-route-gate (Write): rc=$MRG_W_RC err=$(cat "$TMP/mrg-w.err")"
fi

# repo-declaration-guard (opt-in component: SYG_ENABLE names it; one declared
# repo, LV_REPO stands in as the undeclared one): a non-git word, a commit in
# the declared repo (allow) and in the undeclared one (block).
RD_REPO="$FIX/declared-repo"
git init -q -b main "$RD_REPO" 2>/dev/null
eq_hook repo-declaration-guard SYG_ENABLE=repo-declaration SYG_DECLARED_REPOS="$RD_REPO" -- \
  "$PROJ|git status --short" \
  "$RD_REPO|git commit -m wip" \
  "$LV_REPO|git commit -m wip"

eq_hook python-heredoc-edit-guard -- \
  "$PROJ|git status --short" \
  '$PROJ|python3 -c '"'"'open("eq-t438.txt","w").write(open("eq-t438.txt").read())'"'"'' \
  '$PROJ|cat > /tmp/eq-t438-half.py <<'"'"'EOF'"'"'
open("eq-t438.txt","w").write(open("eq-t438.txt").read())
EOF
python3 /tmp/eq-t438-half.py'

# --- #785 low 6: a stubbed-gh BUNDLE-mode pr-merge row. Fork parity alone
# cannot see what is specific to bundle mode: the module-level shell_quotes/
# outbound import and the claim_shapes_path resolution from __file__ inside one
# long-lived process. The fake gh serves the inject path end to end — review
# found on the first call, diff carrying a claim-shaped added comment, so the
# claim scan (the claim-shapes.sh source from the module's own directory)
# really runs. Fresh state home: the row must see the unacked first call.
STUB="$TMP/stub-gh"; make_tree "$STUB"
cp "$HOOKS/events.json" "$STUB/hooks/events.json"
mkdir -p "$STUB/bin" "$STUB/state"
cat > "$STUB/bin/gh" <<'SHIMEOF'
#!/bin/bash
case "$*" in
  "pr view "*"--json number"*) printf '777\n' ;;
  "pr view "*"--json baseRefName,headRefName") printf 'main\neq-head\n' ;;
  "pr view "*"--json author,files") printf 'eq-bot\nfalse\n' ;;
  "repo view "*"--json"*) printf 'acme-widgets/cli\nmain\n' ;;
  *"/issues/"*"/comments"*)
    # Raw single-page slurp shape: the hook pipes gh's pages to a real jq.
    printf '[[{"id":777,"user":{"login":"claude[bot]"},"created_at":"2026-08-08T12:00:00Z","updated_at":"2026-08-08T12:00:00Z","body":"LGTM. No actionable findings."}]]' ;;
  "pr diff "*) printf '+ // The suite always runs 42 tests.\n' ;;
  *) echo "gh stub: unexpected invocation: $*" >&2; exit 64 ;;
esac
SHIMEOF
chmod +x "$STUB/bin/gh"
STUB_RC=0
payload Bash 'gh pr merge 777' \
  | CLAUDE_PROJECT_DIR="$PROJ" env PATH="$STUB/bin:$PATH" XDG_STATE_HOME="$STUB/state" \
    bash "$STUB/hooks/run.sh" --event PreToolUse --only pr-merge-review-check \
  >"$STUB/out" 2>"$STUB/err" || STUB_RC=$?
if [ "$STUB_RC" = 2 ] \
  && grep -qF 'PR MERGE GATE — latest' "$STUB/err" \
  && grep -qF 'CLAIM-SHAPED ADDED COMMENTS' "$STUB/err"; then
  ok "bundle stubbed-gh pr-merge-review-check"
else
  bad "bundle stubbed-gh pr-merge-review-check: rc=$STUB_RC, gate banner $(grep -qF 'PR MERGE GATE — latest' "$STUB/err" && echo present || echo absent), claim banner $(grep -qF 'CLAIM-SHAPED ADDED COMMENTS' "$STUB/err" && echo present || echo absent)"
fi

# --- live-checkout's cheap exits precede discovery, an allow never falls off
# the end of check(), and a nonzero judge exit allows. The marker is
# a fake git on PATH that logs every invocation then execs the real one
# (printf pattern from hooks/run.probe.sh's jqshim): bundle mode calls check()
# directly, so a payload the prefilter rejects must fork git zero times.
# SYG_LIVE_CHECKOUTS hands discovery one candidate (the eq-live fixture, no
# auto-discovery): discovery forks git per candidate, so with no candidate the
# no-fork rows would pass vacuously.
R3="$TMP/review3"; make_tree "$R3"
cp "$HOOKS/events.json" "$R3/hooks/events.json"
mkdir -p "$R3/gitshim" "$R3/marks"
REAL_GIT=$(command -v git)
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> %q\nexec %q "$@"\n' \
  "$R3/marks/git.log" "$REAL_GIT" > "$R3/gitshim/git"
chmod +x "$R3/gitshim/git"
r3_run() { # $1 payload-json: one bundle-mode live-checkout dispatch through the shim PATH
  : > "$R3/marks/git.log"
  local rc=0
  printf '%s' "$1" \
    | CLAUDE_PROJECT_DIR="$R3/proj" env PATH="$R3/gitshim:$PATH" \
      SYG_LIVE_CHECKOUTS="$LV_REPO" SYG_LIVE_CHECKOUT_AUTO=0 \
      bash "$R3/hooks/run.sh" --event PreToolUse --only live-checkout-guard \
    >"$R3/out" 2>"$R3/err" || rc=$?
  printf '%s' "$rc"
}
R3_RC=$(r3_run "$(payload Bash 'ls -la' "$R3/proj")")
if [ "$R3_RC" = 0 ] && [ ! -s "$R3/marks/git.log" ]; then
  ok "bundle live-checkout non-git Bash pays no discovery forks"
else
  bad "bundle live-checkout non-git Bash pays no discovery forks: rc=$R3_RC, git invocations $(wc -l < "$R3/marks/git.log")"
fi
R3_RC=$(r3_run "$(jq -nc --arg d "$R3/proj" --arg s "event-bundle-probe-fixture" \
  '{tool_name: "Edit", tool_input: {file_path: ""}, cwd: $d, session_id: $s}')")
if [ "$R3_RC" = 0 ] && [ ! -s "$R3/marks/git.log" ]; then
  ok "bundle live-checkout empty-file_path edit pays no discovery forks"
else
  bad "bundle live-checkout empty-file_path edit pays no discovery forks: rc=$R3_RC, git invocations $(wc -l < "$R3/marks/git.log")"
fi
R3_RC=$(r3_run "$(payload Bash 'git status --short' "$R3/proj")")
if [ "$R3_RC" = 0 ] && [ -s "$R3/marks/git.log" ]; then
  ok "bundle live-checkout git-word Bash still discovers"
else
  bad "bundle live-checkout git-word Bash still discovers: rc=$R3_RC, git invocations $(wc -l < "$R3/marks/git.log")"
fi
R3_ERR=$(python3 -I -B - "$HOOKS/lib" <<'PYEOF' 2>&1
import importlib.util, sys
sys.path.insert(0, sys.argv[1])
spec = importlib.util.spec_from_file_location(
    "syg_probe_ged_allow", sys.argv[1] + "/checks/grep-escaped-dollar-guard.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
result = mod.check('{"tool_name":"Bash","tool_input":{"command":"git status --short"}}')
if list(result) != [0, "", ""]:
    sys.stderr.write("allow=%r\n" % (result,))
    sys.exit(1)
PYEOF
); R3D_RC=$?
if [ "$R3D_RC" = 0 ] && [ -z "$R3_ERR" ]; then
  ok "bundle grep-escaped-dollar-guard check returns the allow triple"
else
  bad "bundle grep-escaped-dollar-guard check returns the allow triple: rc=$R3D_RC${R3_ERR:+ detail: $R3_ERR}"
fi
R3E="$TMP/review3-exit"
mkdir -p "$R3E/fakejudge"
# The fake judge wins the live_checkout import (its dir ends up FIRST on
# sys.path, hooks/lib second, so json_fields still resolves) and prints a full
# three-line verdict before exiting nonzero: at the swallowed-SystemExit shape
# the captured verdict still blocked, where the old wrapper's `|| exit 0`
# allowed on any nonzero judge exit.
cat > "$R3E/fakejudge/live_checkout.py" <<'PYEOF'
import os, sys
open(3, "rb").read()
print("ROOT")
print("main")
print("some reason")
sys.exit(1)
PYEOF
R3E_ERR=$(env SYG_LIVE_CHECKOUT_AUTO=0 SYG_LIVE_CHECKOUTS="$FIX/live-repo" \
  python3 -I -B - "$R3E/fakejudge" "$HOOKS/lib" <<'PYEOF' 2>&1
import importlib.util, os, sys
sys.path.insert(0, sys.argv[2])
sys.path.insert(0, sys.argv[1])
spec = importlib.util.spec_from_file_location(
    "syg_probe_lc_exit", sys.argv[2] + "/checks/live-checkout-guard.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
rc = mod.check('{"tool_name":"Bash","tool_input":{"command":"git switch -c scratch"}}')[0]
if rc != 0:
    sys.stderr.write("rc=%r\n" % (rc,))
    sys.exit(1)
PYEOF
); R3E_RC=$?
if [ "$R3E_RC" = 0 ] && [ -z "$R3E_ERR" ]; then
  ok "bundle live-checkout judge SystemExit nonzero allows"
else
  bad "bundle live-checkout judge SystemExit nonzero allows: rc=$R3E_RC${R3E_ERR:+ detail: $R3E_ERR}"
fi

# --- the same judge-SystemExit shape, one row per remaining import-judge
# member (discard, force-push, push-tree, worktree-branch, handback): a fake
# judge module wins the import (its dir FIRST on sys.path, hooks/lib second,
# so json_fields still resolves), prints a FULL verdict, then exits nonzero.
# The module must return the allow triple (the old wrapper's `|| exit 0`),
# never parse the partial verdict into its block or nudge output — for these
# members "allow" is rc 0 with BOTH channels empty (discard/force-push emit
# their ask/nudge JSON on stdout at rc 0, so rc alone cannot see the leak).
# The verdict text is passed per member as a PYTHON string literal, in the
# shape that member's real parse expects: a verdict the UNFIXED module can
# mis-parse into its block/ask output is what makes the row red at base —
# for push-tree (`label<TAB>commit_top<TAB>push_top`) and worktree-branch
# (`kind<TAB>branch<TAB>wt_path`) a one-word stand-in parses to nothing and
# the unfixed module allows, hiding the bug.
se_row() { # NAME JUDGE CMD CWD VERDICT-PYTHON-LITERAL
  local name=$1 judge=$2 cmd=$3 cwd=$4 verdict=$5 rc detail
  local dir="$TMP/se-$name"
  mkdir -p "$dir/fakejudge"
  {
    printf 'import sys\n'
    printf 'print(%s)\n' "$verdict"
    printf 'sys.exit(1)\n'
  } > "$dir/fakejudge/$judge.py"
  detail=$(env XDG_STATE_HOME="$dir/state" python3 -I -B - "$dir/fakejudge" "$HOOKS/lib" \
    "$HOOKS/lib/checks/$name.py" "$cmd" "$cwd" <<'PYEOF' 2>&1
import importlib.util, json, sys
sys.path.insert(0, sys.argv[2])
sys.path.insert(0, sys.argv[1])
spec = importlib.util.spec_from_file_location("syg_probe_se_" + sys.argv[3].rsplit("/", 1)[1][:-3],
                                              sys.argv[3])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
payload = json.dumps({"tool_name": "Bash", "tool_input": {"command": sys.argv[4]},
                      "cwd": sys.argv[5], "session_id": "se-fixture"})
rc, out, err = mod.check(payload)
if (rc, out, err) != (0, "", ""):
    sys.stderr.write("triple=%r\n" % ((rc, out, err),))
    sys.exit(1)
PYEOF
); rc=$?
  if [ "$rc" = 0 ] && [ -z "$detail" ]; then
    ok "bundle $name judge SystemExit nonzero allows"
  else
    bad "bundle $name judge SystemExit nonzero allows: rc=$rc${detail:+ detail: $detail}"
  fi
}
se_row discard-guard discard 'git reset --hard HEAD~1' "$PROJ" '"SE-FIXTURE-FULL-VERDICT"'
se_row force-push-guard force_push 'git push -f origin no-such-fixture-branch' "$CD_REPO" \
  '"SE-FIXTURE-FULL-VERDICT"'
se_row push-tree-guard push_tree 'git push' "$PT_REPO" \
  '"SE-FIXTURE\t/se-commit-top\t/se-push-top"'
se_row worktree-branch-guard worktree_branch \
  'git worktree add -b main .claude/worktrees/se-fixture' "$WB_REPO" \
  '"implied\tse-fixture\t/worktrees/se-fixture"'

# handback's judge is the same import shape, but the payload is a
# SubagentHandback one with a readable agent transcript.
SEHB="$TMP/se-handback"
mkdir -p "$SEHB/fakejudge" "$SEHB/hb/se-fixture/subagents"
printf '%s\n' '{"type":"user","message":{"role":"user","content":"start"}}' > "$SEHB/hb/main.jsonl"
printf '%s\n' '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Working."}]}}' \
  > "$SEHB/hb/se-fixture/subagents/agent-hb-a.jsonl"
cat > "$SEHB/fakejudge/handback_tasks.py" <<'PYEOF'
import sys
print("se-live-task\tBuilding fixture")
sys.exit(1)
PYEOF
SEHB_ERR=$(env XDG_STATE_HOME="$SEHB/state" python3 -I -B - "$SEHB/fakejudge" "$HOOKS/lib" "$SEHB/hb/main.jsonl" <<'PYEOF' 2>&1
import importlib.util, json, sys
sys.path.insert(0, sys.argv[2])
sys.path.insert(0, sys.argv[1])
spec = importlib.util.spec_from_file_location(
    "syg_probe_se_handback", sys.argv[2] + "/checks/handback-live-task-gate.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
payload = json.dumps({"tool_name": "SubagentHandback", "tool_input": {"message": "done"},
                      "transcript_path": sys.argv[3], "session_id": "se-fixture",
                      "agent_id": "hb-a"})
rc, out, err = mod.check(payload)
if (rc, out, err) != (0, "", ""):
    sys.stderr.write("triple=%r\n" % ((rc, out, err),))
    sys.exit(1)
PYEOF
); SEHB_RC=$?
if [ "$SEHB_RC" = 0 ] && [ -z "$SEHB_ERR" ]; then
  ok "bundle handback-live-task-gate judge SystemExit nonzero allows"
else
  bad "bundle handback-live-task-gate judge SystemExit nonzero allows: rc=$SEHB_RC${SEHB_ERR:+ detail: $SEHB_ERR}"
fi

# --- the interpreter marker is searched PER LINE with ASCII \s/\w (the old
# grep's per-line, C-locale semantics): a `python3` at one line's end and a
# `-c` on the next line never pair, and a Unicode space (NBSP here) never
# joins the tokens into one. Both must allow; a same-line control still
# blocks, so the row cannot pass vacuously.
HEREDOC_ERR=$(python3 -I -B - "$HOOKS/lib" <<'PYEOF' 2>&1
import importlib.util, sys
sys.path.insert(0, sys.argv[1])
spec = importlib.util.spec_from_file_location(
    "syg_probe_heredoc", sys.argv[1] + "/checks/python-heredoc-edit-guard.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
rmw = 'open("se-heredoc.txt","w").write(open("se-heredoc.txt").read())'
multiline = "echo first\npython3\n-c '" + rmw + "'"
nbsp = "python3 -c '" + rmw + "'"
control = "python3 -c '" + rmw + "'"
def payload(cmd):
    import json
    return json.dumps({"tool_name": "Bash", "tool_input": {"command": cmd}})
if mod.check(payload(multiline))[0] != 0:
    sys.stderr.write("multiline paired across the newline: rc=2\n"); sys.exit(1)
if mod.check(payload(nbsp))[0] != 0:
    sys.stderr.write("NBSP joined the tokens: rc=2\n"); sys.exit(1)
if mod.check(payload(control))[0] != 2:
    sys.stderr.write("same-line control no longer blocks\n"); sys.exit(1)
PYEOF
); HEREDOC_RC=$?
if [ "$HEREDOC_RC" = 0 ] && [ -z "$HEREDOC_ERR" ]; then
  ok "bundle python-heredoc-edit-guard multi-line and non-ASCII-space input stays per-line"
else
  bad "bundle python-heredoc-edit-guard multi-line and non-ASCII-space input stays per-line: rc=$HEREDOC_RC${HEREDOC_ERR:+ detail: $HEREDOC_ERR}"
fi

# --- pr-monitor-reminder (PostToolUse standalone; never an events.json bundle
# member): the same three-channel fork/bundle comparison, but with its own
# event and its own per-mode state — the seen-file lives at
# SYG_PR_MONITOR_SEEN_FILE, which eq_hook's per-mode XDG_STATE_HOME does not
# reach, so each mode gets its own seen file or the second mode would inherit
# the first mode's dedup key and diverge. A gh shim on PATH keeps the module's
# `timeout … gh pr list` fork off the network in both modes; the verdict row
# below proves the bundle side is not merely silent-both-sides.
PMW="$TMP/eq-pr-monitor"
make_tree "$PMW/hooks-tree"
cp "$HOOKS/events.json" "$PMW/hooks-tree/hooks/events.json"
cp "$HOOKS/pr-monitor-reminder.sh" "$PMW/hooks-tree/hooks/"
mkdir -p "$PMW/bin"
printf '#!/bin/sh\nprintf "301\\n"\n' > "$PMW/bin/gh"
chmod +x "$PMW/bin/gh"
PM_REPO="$PMW/pm-repo"; git init -q "$PM_REPO" 2>/dev/null
printf 'pm\n' > "$PM_REPO/pm.txt"
git -C "$PM_REPO" add -A
git -C "$PM_REPO" -c user.email=fixture@example -c user.name=Fixture commit -qm fixture
git -C "$PM_REPO" branch feat-y
pm_run() { # OUT ERR SEEN CMD CWD: one PostToolUse --only run; rc in PM_RC
  PM_RC=0
  payload Bash "$4" "$5" | CLAUDE_PROJECT_DIR="$PROJ" \
    env PATH="$PMW/bin:$PATH" SYG_PR_MONITOR_SEEN_FILE="$3" \
    bash "$PMW/hooks-tree/hooks/run.sh" --event PostToolUse --only pr-monitor-reminder \
    >"$1" 2>"$2" || PM_RC=$?
}
pm_fx=(
  "$PM_REPO|git status --short"
  "$PM_REPO|git push origin feat-y"
)
pm_mismatch=""; pm_i=0
for pm_fx_row in "${pm_fx[@]}"; do
  pm_cwd=${pm_fx_row%%|*}; pm_cmd=${pm_fx_row#*|}
  pm_run "$PMW/out-a" "$PMW/err-a" "$PMW/seen-a" "$pm_cmd" "$pm_cwd"; pm_rc_a=$PM_RC
  pm_run "$PMW/out-b" "$PMW/err-b" "$PMW/seen-b" "$pm_cmd" "$pm_cwd"; pm_rc_b=$PM_RC
  cp "$PMW/out-a" "$PMW/out-a-$pm_i"; cp "$PMW/err-a" "$PMW/err-a-$pm_i"
  pm_div=""
  [ "$pm_rc_a" = "$pm_rc_b" ] || pm_div+="rc($pm_rc_a/$pm_rc_b) "
  cmp -s "$PMW/out-a" "$PMW/out-b" || pm_div+="out "
  cmp -s "$PMW/err-a" "$PMW/err-b" || pm_div+="err "
  [ -n "$pm_div" ] && pm_mismatch+="#$pm_i($pm_div) "
  pm_i=$((pm_i + 1))
done
if [ -z "$pm_mismatch" ]; then
  ok "bundle equivalence pr-monitor-reminder"
else
  bad "bundle equivalence pr-monitor-reminder: fixture(s) $pm_mismatch diverge between bundle and fork"
fi
# Bundle mode really fires: the push fixture's bundle stdout is the reminder
# JSON and its banner names the pushed source branch's rev.
if jq -e '.hookSpecificOutput.additionalContext' "$PMW/out-a-1" >/dev/null 2>&1 \
  && grep -qF "refs/heads/feat-y" "$PMW/out-a-1"; then
  ok "bundle reminder verdict pr-monitor-reminder"
else
  bad "bundle reminder verdict pr-monitor-reminder: bundle stdout lacks the feat-y reminder ($(head -c 120 "$PMW/out-a-1" 2>/dev/null))"
fi

# upstream-submission-guard joined the bundle (cohort 3). The SYG_OWN_OWNERS
# seam keeps the owner judgment off the machine's real gh hosts.yml; the
# fixture repos carry fake GitHub remote URLs (never contacted). Fixtures:
# the allow paths (a read, a create into the own owner's repo, a -R override
# naming the own owner) and the block path (a non-own origin).
US_OWN="$FIX/us-own"; git init -q "$US_OWN" 2>/dev/null
git -C "$US_OWN" remote add origin https://github.com/me-owner/x.git
US_OTHER="$FIX/us-other"; git init -q "$US_OTHER" 2>/dev/null
git -C "$US_OTHER" remote add origin https://github.com/other/x.git
eq_hook upstream-submission-guard 'SYG_OWN_OWNERS=me-owner' -- \
  "$PROJ|git status --short" \
  "$US_OWN|gh pr create --fill" \
  "$US_OTHER|gh pr view 3" \
  "$US_OTHER|gh pr create -R me-owner/x --fill" \
  "$US_OTHER|gh pr create --fill"

# Absolute verdict row: the block fixture through BUNDLE mode must exit 2
# with the guard banner on stderr (fork parity alone cannot catch a
# both-sides-wrong conversion).
USV="$TMP/us-verdict"; make_tree "$USV"
cp "$HOOKS/events.json" "$USV/hooks/events.json"
git init -q "$USV/repo" 2>/dev/null
git -C "$USV/repo" remote add origin https://github.com/other/x.git
payload Bash 'gh pr create --fill' "$USV/repo" | CLAUDE_PROJECT_DIR="$PROJ" \
  env SYG_OWN_OWNERS=me-owner \
  bash "$USV/hooks/run.sh" --event PreToolUse --only upstream-submission-guard \
  >"$USV/out" 2>"$USV/err"; usv_rc=$?
usv_hits=$(grep -c 'UPSTREAM SUBMISSION GUARD' "$USV/err")
usv_hits=${usv_hits:-0}
if [ "$usv_rc" = 2 ] && [ "$usv_hits" -ge 1 ]; then
  ok "bundle block verdict upstream-submission-guard"
else
  bad "bundle block verdict upstream-submission-guard: rc=$usv_rc, banner hits=$usv_hits"
fi

# lossy-pipe-guard joined the bundle (cohort 3): the scan is purely textual
# (no forks), so the plain PROJ dir carries every fixture. One allow, three
# block kinds across the rule families — plus, after the module picked up the
# wrapper's decoded-command short-circuit (bundle mode never runs the bash
# side), a no-target pipe that must still allow through the ported pre-filter's
# EXCLUSION path (byte-identical to the fork's bash-side exit 0), and a piped
# listed gate that must still block through its admit path (the GATES arm of
# mentions_target, which the `;`-chain fixture alone does not reach).
eq_hook lossy-pipe-guard -- \
  "$PROJ|git status --short" \
  "$PROJ|git commit -m wip | tail -1" \
  "$PROJ|gh pr checks 2000 | tail -30" \
  "$PROJ|mem-gate; run-probes -j 0" \
  "$PROJ|echo hi | tail -1" \
  "$PROJ|mem-gate | tail -1"
# The same guard with the rewrite on: a rewrite, a refusal and an allow, alike
# in both modes. The rewrite needs keep-tail on the hook's PATH.
RW_PATH="$REPO/plugins/seyag/bin:$PATH"
eq_hook lossy-pipe-guard SYG_LOSSY_PIPE_REWRITE=1 PATH="$RW_PATH" -- \
  "$PROJ|git push 2>&1 | tail -5" \
  "$PROJ|git push | tail -1 && echo go" \
  "$PROJ|git status --short"

# Absolute verdict row: the git rule's bundle-mode block must exit 2 with the
# LOSSY PIPE GUARD banner on stderr.
LPV="$TMP/lp-verdict"; make_tree "$LPV"
cp "$HOOKS/events.json" "$LPV/hooks/events.json"
payload Bash 'git commit -m wip | tail -1' | CLAUDE_PROJECT_DIR="$PROJ" \
  bash "$LPV/hooks/run.sh" --event PreToolUse --only lossy-pipe-guard \
  >"$LPV/out" 2>"$LPV/err"; lpv_rc=$?
lpv_hits=$(grep -c 'LOSSY PIPE GUARD' "$LPV/err")
lpv_hits=${lpv_hits:-0}
if [ "$lpv_rc" = 2 ] && [ "$lpv_hits" -ge 1 ]; then
  ok "bundle block verdict lossy-pipe-guard"
else
  bad "bundle block verdict lossy-pipe-guard: rc=$lpv_rc, banner hits=$lpv_hits"
fi

# Absolute rows for the rewrite, in both modes: the command comes back whole
# (quotes, a dollar, a newline, non-ASCII) with only the tail stage changed,
# and every other tool_input key with it. A status that is consumed still blocks.
# The registry beside the hooks, so run.sh has nothing to say on stderr.
mkdir -p "$LPV/config"; cp "$REPO/plugins/seyag/config/knobs.tsv" "$LPV/config/"
RW_CMD=$'git commit -m "it\'s \\"$x\\" é | tail -5" \\\n  2>&1 | tail -5'
for mode in 1 0; do
  jq -n --arg c "$RW_CMD" '{tool_name:"Bash",tool_input:{command:$c,description:"d é",timeout:5}}' >"$LPV/payload"
  CLAUDE_PROJECT_DIR="$PROJ" SYG_EVENT_BUNDLE=$mode SYG_LOSSY_PIPE_REWRITE=1 PATH="$RW_PATH" \
    bash "$LPV/hooks/run.sh" --event PreToolUse --only lossy-pipe-guard \
    <"$LPV/payload" >"$LPV/out" 2>"$LPV/err"; lpv_rc=$?
  if [ "$lpv_rc" = 0 ] && [ ! -s "$LPV/err" ] \
    && jq -e --arg w "${RW_CMD%tail -5}keep-tail 5" '. == {hookSpecificOutput:{hookEventName:"PreToolUse",
      updatedInput:{command:$w,description:"d é",timeout:5}}}' "$LPV/out" >/dev/null 2>&1; then
    ok "lossy-pipe-guard rewrite keeps the rest of the tool input (SYG_EVENT_BUNDLE=$mode)"
  else
    bad "lossy-pipe-guard rewrite (SYG_EVENT_BUNDLE=$mode): rc=$lpv_rc out=$(cat "$LPV/out") err=$(cat "$LPV/err")"
  fi
done
payload Bash 'git push | tail -1 && echo go' | CLAUDE_PROJECT_DIR="$PROJ" SYG_LOSSY_PIPE_REWRITE=1 PATH="$RW_PATH" \
  bash "$LPV/hooks/run.sh" --event PreToolUse --only lossy-pipe-guard \
  >"$LPV/out" 2>"$LPV/err"; lpv_rc=$?
if [ "$lpv_rc" = 2 ] && [ ! -s "$LPV/out" ] && grep -q 'LOSSY PIPE GUARD' "$LPV/err"; then
  ok "lossy-pipe-guard refusal still blocks with the rewrite on"
else
  bad "lossy-pipe-guard refusal with the rewrite on: rc=$lpv_rc out=$(cat "$LPV/out")"
fi

# pipe-status-guard: textual, so the plain PROJ dir carries every fixture. One
# allow through the prefilter, one through the scan, and a block.
eq_hook pipe-status-guard -- \
  "$PROJ|git status --short" \
  "$PROJ|set -o pipefail; build | tail -1; echo \$?" \
  "$PROJ|build | tail -1; echo \$?"

# Absolute verdict row: the block through BUNDLE mode must exit 2 with the
# PIPE STATUS GUARD banner on stderr.
PSV="$TMP/ps-verdict"; make_tree "$PSV"
cp "$HOOKS/events.json" "$PSV/hooks/events.json"
payload Bash 'build | tail -1; echo $?' | CLAUDE_PROJECT_DIR="$PROJ" \
  bash "$PSV/hooks/run.sh" --event PreToolUse --only pipe-status-guard \
  >"$PSV/out" 2>"$PSV/err"; psv_rc=$?
psv_hits=$(grep -c 'PIPE STATUS GUARD' "$PSV/err")
psv_hits=${psv_hits:-0}
if [ "$psv_rc" = 2 ] && [ "$psv_hits" -ge 1 ]; then
  ok "bundle block verdict pipe-status-guard"
else
  bad "bundle block verdict pipe-status-guard: rc=$psv_rc, banner hits=$psv_hits"
fi

# env-print-guard joined the bundle (cohort 3): the scan is textual, so the
# plain PROJ dir carries every fixture. One allow, a names-only-selector
# allow, and the bulk-dump deny (this hook never gated on tool_name, so no
# Bash-only row is needed).
eq_hook env-print-guard -- \
  "$PROJ|git status --short" \
  "$PROJ|env | cut -s -d= -f1" \
  "$PROJ|env | tail -1" \
  "$PROJ|cat .ENV" \
  "$PROJ|cat PROD.ENV" \
  "$PROJ|cat ~/.netrc" \
  "$PROJ|rg KEY .env"

# Absolute verdict row: the bulk-dump deny through BUNDLE mode must exit 2
# with the ENV-PRINT BLOCKED reason on stderr.
EPV="$TMP/ep-verdict"; make_tree "$EPV"
cp "$HOOKS/events.json" "$EPV/hooks/events.json"
payload Bash 'env | tail -1' | CLAUDE_PROJECT_DIR="$PROJ" \
  bash "$EPV/hooks/run.sh" --event PreToolUse --only env-print-guard \
  >"$EPV/out" 2>"$EPV/err"; epv_rc=$?
epv_hits=$(grep -c 'ENV-PRINT BLOCKED' "$EPV/err")
epv_hits=${epv_hits:-0}
if [ "$epv_rc" = 2 ] && [ "$epv_hits" -ge 1 ]; then
  ok "bundle block verdict env-print-guard"
else
  bad "bundle block verdict env-print-guard: rc=$epv_rc, banner hits=$epv_hits"
fi

# pr-body-ref-gate joined the bundle (cohort 3). Its judgment forks git and
# resolves tracker references against the payload cwd, so the fixtures get a
# real repo with a tracker (task-100/doc-11 present, TASK-99999 absent) and
# an origin/main ref; the ack state behind the claim-shape block is covered
# by eq_hook's per-mode XDG_STATE_HOME, which starts each mode's scan from a
# fresh state.
PRB="$FIX/prb-repo"
mkdir -p "$PRB/tracker/tasks" "$PRB/tracker/docs"
printf 'x\n' > "$PRB/tracker/tasks/task-100 - Real Task.md"
printf 'y\n' > "$PRB/tracker/docs/doc-11 - Theme Doc.md"
printf 'Closes TASK-100\n\n## Acceptance\n- done\n' > "$PRB/body-resolved.txt"
git -C "$PRB" init -q 2>/dev/null
git -C "$PRB" add -A
git -C "$PRB" -c user.email=fixture@example -c user.name=Fixture commit -qm fixture
git -C "$PRB" update-ref refs/remotes/origin/main HEAD
eq_hook pr-body-ref-gate -- \
  "$PROJ|git status --short" \
  "$PRB|gh pr create --base develop --title t --body \"Filed as TASK-100 for the follow-up.\"" \
  "$PRB|gh pr create --base develop --title t --body \"Filed as TASK-99999 for the follow-up.\"" \
  "$PRB|gh pr create --base develop --body-file $PRB/body-resolved.txt" \
  "$PRB|gh pr create -b \"Closes TASK-99999\""

# Absolute verdict row: the unresolved-reference block through BUNDLE mode
# must exit 2 with the PR BODY REF GATE banner on stderr.
PRBV="$TMP/prb-verdict"; make_tree "$PRBV"
cp "$HOOKS/events.json" "$PRBV/hooks/events.json"
payload Bash 'gh pr create --base develop --title t --body "Filed as TASK-99999 for the follow-up."' "$PRB" |
  CLAUDE_PROJECT_DIR="$PROJ" \
  bash "$PRBV/hooks/run.sh" --event PreToolUse --only pr-body-ref-gate \
  >"$PRBV/out" 2>"$PRBV/err"; prbv_rc=$?
prbv_hits=$(grep -c 'PR BODY REF GATE' "$PRBV/err")
prbv_hits=${prbv_hits:-0}
if [ "$prbv_rc" = 2 ] && [ "$prbv_hits" -ge 1 ]; then
  ok "bundle block verdict pr-body-ref-gate"
else
  bad "bundle block verdict pr-body-ref-gate: rc=$prbv_rc, banner hits=$prbv_hits"
fi

# --- fd-3 early-error row: a judge helper whose temp-file write fails (os.write
# patched to raise) must leave no fd behind and keep fd 3 usable — the
# pre-TASK-438 structure leaked the mkstemp fd and the saved fd-3 dup on this
# path. Pinned on ALL SIX judge helpers, each with its real signature. The two
# fail-open guards (broad-walk, worktree-branch) return their failure value
# (None: the caller allows); the four fail-closed ones (push-tree,
# recursive-rm, discard, force-push) let the error out after the cleanup, so
# the runner can block: a guard that could not read its command has not judged.
FD3="$TMP/fd3"; make_tree "$FD3"
python3 -I -B - "$FD3/hooks/lib" <<'PYEOF' 2>"$FD3/err"
import importlib.util, os, sys, tempfile
sys.path.insert(0, sys.argv[1])
checks = sys.argv[1] + "/checks"
def load(name):
    spec = importlib.util.spec_from_file_location(
        "syg_probe_fd3_" + name.replace("-", "_"), checks + "/" + name + ".py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod
# (module, helper, args, want): each helper's real signature; want is "raises"
# (the injected OSError comes out) or "none" (the failure value None, which
# the caller treats as allow).
TABLE = [
    ("push-tree-guard", "_run_judge", ("git push", "/", "/nonexistent-t438p3/state"), "raises"),
    ("broad-walk-guard", "_run_scan", ("find / -name no-such-fixture", "/"), "none"),
    ("recursive-rm-guard", "_run_body", ("rm -rf build-output", "/", "fd3-fixture"), "raises"),
    ("discard-guard", "_run_judge", ("git reset --hard HEAD~1", "/", "fd3-fixture"), "raises"),
    ("force-push-guard", "_run_judge", ("git push -f origin no-such-fixture", "/", "fd3-fixture"), "raises"),
    ("worktree-branch-guard", "_run_judge",
     ("git worktree add -b main .claude/worktrees/fd3-fixture", "/"), "none"),
]
mods = {name: load(name) for name, _f, _a, _w in TABLE}
# fd 3 open in the test process, like the caller the helper restores for
# (os.open hands back fd 3 itself when it is the lowest free one — then it
# already IS the fd 3 we want):
devnull = os.open(os.devnull, os.O_RDONLY)
if devnull != 3:
    os.dup2(devnull, 3)
    os.close(devnull)
# The temp dir is chosen (and cached) before the write is broken: choosing it
# writes a test file too, and the row is about the judge's own write.
tempfile.gettempdir()
before = len(os.listdir("/proc/self/fd"))
real_write = os.write
def _boom(_fd, _data):
    raise OSError("fixture: injected write failure")
os.write = _boom
got = {}
try:
    for name, fname, args, _want in TABLE:
        try:
            got[name] = getattr(mods[name], fname)(*args)
        except OSError as exc:
            got[name] = exc
finally:
    os.write = real_write
after = len(os.listdir("/proc/self/fd"))
os.read(3, 1)  # fd 3 still open and usable
def _wrong(value, want):
    if want == "none":
        return value is not None
    return not (isinstance(value, OSError) and "injected write failure" in str(value))
bad = [name for name, _f, _a, want in TABLE if _wrong(got[name], want)]
if after != before:
    bad.append("fd-count %d -> %d" % (before, after))
for name in bad:
    sys.stderr.write("fd3 %s: got %r\n" % (name, got.get(name)))
sys.exit(1 if bad else 0)
PYEOF
fd3_rc=$?
if [ "$fd3_rc" = 0 ] && [ ! -s "$FD3/err" ]; then
  ok "judge fd-3 early error closes every fd and restores fd 3"
else
  bad "judge fd-3 early error closes every fd and restores fd 3: rc=$fd3_rc, err=$(head -c 200 "$FD3/err")"
fi

# --- member-state leak row (#781 review medium): the bundle runs members in
# ONE process, and git_unanswered (arm/deadline/notes) plus commit_diff's
# toplevel cache survive between members — the per-member cleanup restores
# env/sys.path/cwd, not sys.modules. An arm() caller (session-url-gate,
# push-bypass-guard) owns its reset: here session-url-gate arms and its scan hits a git
# call that does not answer (a PATH-shim git sleeping on the %B log call —
# the only git form the outbound scan runs that no other member uses), and
# its check() must reset both libs on every exit path. The next
# commit_diff-based member (temporal-marker-guard, later in the manifest)
# must then see fresh state and give its fork verdict: the staged-marker
# block. Without the reset, commit_diff sees tripped() and reads an empty
# diff, temporal allows, and the banner is absent — the row reddens. The
# shim and the 1 s git timeout are scoped to THIS one invocation; every
# other git call in the bundle execs the real git (shim passthrough) and
# answers in milliseconds. Red with the fix reverted.
STF="$TMP/stateleak"; make_tree "$STF"
cp "$HOOKS/events.json" "$STF/hooks/events.json"
STF_SHIM="$STF/shim"; mkdir -p "$STF_SHIM"
STF_REAL_GIT=$(command -v git)
cat > "$STF_SHIM/git" <<EOF
#!/bin/sh
for a in "\$@"; do
  case \$a in *%B*) sleep 300 ;; esac
done
exec "$STF_REAL_GIT" "\$@"
EOF
chmod +x "$STF_SHIM/git"
# Fork leg first: temporal alone, fresh state, no shim and no git timeout —
# its real verdict is the staged-marker block. Same command as the bundle leg
# (the trailing push makes session-url-gate scan unpushed commit messages —
# pushed_messages is the scan that hits the shimmed git log).
ev_run "$STF" "$STF/f.out" "$STF/f.err" temporal-marker-guard \
  "cd '$TP_REPO' && git commit -m x && git push" "$TP_REPO"
STF_FORK_RC=$EV_RC
# Bundle leg: the full event in one process — session-url-gate (arms, trips
# on the shimmed log call, blocks on git did not answer) runs before
# temporal-marker-guard. push-bypass-guard sits between the two and resets the
# same libs, which would hide a missing reset here, so it is off for this leg.
# Fresh XDG_STATE_HOME: push-tree's judge writes state.
mkdir -p "$STF/state"
STF_RC=0
payload Bash "cd '$TP_REPO' && git commit -m x && git push" "$TP_REPO" \
  | CLAUDE_PROJECT_DIR="$PROJ" env PATH="$STF_SHIM:$PATH" SYG_HOOK_GIT_TIMEOUT_SECONDS=1 \
  XDG_STATE_HOME="$STF/state" SYG_DISABLE=push-bypass \
  bash "$STF/hooks/run.sh" --event PreToolUse >"$STF/b.out" 2>"$STF/b.err" || STF_RC=$?
if [ "$STF_FORK_RC" = 2 ] && grep -qF 'TEMPORAL-MARKER GUARD:' "$STF/f.err" \
  && [ "$STF_RC" = 2 ] \
  && grep -qF 'git did not answer' "$STF/b.err" \
  && grep -qF 'TEMPORAL-MARKER GUARD:' "$STF/b.err"; then
  ok "armed member's state does not leak into the next member's verdict"
else
  bad "armed member's state does not leak into the next member's verdict: fork rc=$STF_FORK_RC, bundle rc=$STF_RC, git-unanswered block $(grep -qF 'git did not answer' "$STF/b.err" && echo present || echo absent), temporal banner bundle=$(grep -qF 'TEMPORAL-MARKER GUARD:' "$STF/b.err" && echo present || echo absent) fork=$(grep -qF 'TEMPORAL-MARKER GUARD:' "$STF/f.err" && echo present || echo absent)"
  fail=1
fi
# The same leak with push-bypass-guard as the armed member that trips: its
# github.com-remote question (a `git config` read of `^remote\.…`, which no
# other member runs) is the call that does not answer. The outbound guards arm
# the same module, so they (guards-outbound, session-url-gate among them) are
# off for this leg.
STP="$STF/pb"; mkdir -p "$STP/shim" "$STP/state"
cat > "$STP/shim/git" <<EOF
#!/bin/sh
for a in "\$@"; do
  case \$a in '^remote'*) sleep 300 ;; esac
done
exec "$STF_REAL_GIT" "\$@"
EOF
chmod +x "$STP/shim/git"
STP_RC=0
payload Bash "cd '$TP_REPO' && git commit -m x && git push --no-verify" "$TP_REPO" \
  | CLAUDE_PROJECT_DIR="$PROJ" env PATH="$STP/shim:$PATH" SYG_HOOK_GIT_TIMEOUT_SECONDS=1 \
  XDG_STATE_HOME="$STP/state" SYG_DISABLE=guards-outbound \
  bash "$STF/hooks/run.sh" --event PreToolUse >"$STP/b.out" 2>"$STP/b.err" || STP_RC=$?
if [ "$STP_RC" = 2 ] && grep -qF 'push-bypass-guard: git did not answer' "$STP/b.err" \
  && grep -qF 'TEMPORAL-MARKER GUARD:' "$STP/b.err"; then
  ok "push-bypass-guard's armed state does not leak into the next member's verdict"
else
  bad "push-bypass-guard's armed state does not leak into the next member's verdict: bundle rc=$STP_RC, git-unanswered block $(grep -qF 'push-bypass-guard: git did not answer' "$STP/b.err" && echo present || echo absent), temporal banner $(grep -qF 'TEMPORAL-MARKER GUARD:' "$STP/b.err" && echo present || echo absent)"
fi

# --- stateful-reset row (#781 review low): each member must reset the
# stateful libs it touches at ENTRY, before use — commit_diff caches toplevel
# per directory INCLUDING failures (None), so a member that looked at a cwd
# before it became a repo must not keep answering from the stale None. Direct
# loader, one process: check() on a non-git dir (None cached at base), then
# git init + stage a temporal-marker line in that same dir, then check()
# again — the second call must block. At base the cached None makes the
# second call allow; red until temporal resets commit_diff at entry. The
# third call (after the .git dir is removed) must allow again: the reset must
# not stick stale data the other way.
SR="$TMP/stateful-reset"; make_tree "$SR"
SR_DIR="$SR/dir"; mkdir -p "$SR_DIR"
python3 -I -B - "$SR/hooks/lib/checks/temporal-marker-guard.py" "$SR/hooks/lib" "$SR_DIR" <<'PYEOF' 2>"$SR/err"
import importlib.util, json, subprocess, sys
sys.path.insert(0, sys.argv[2])
spec = importlib.util.spec_from_file_location("syg_probe_sr", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
sr_dir = sys.argv[3]
def payload():
    return json.dumps({"tool_name": "Bash", "tool_input": {"command": "git commit -m x"},
                       "cwd": sr_dir, "session_id": "stateful-reset-fixture"})
one = mod.check(payload())
subprocess.run(["git", "init", "-q", sr_dir], capture_output=True, check=True)
with open(sr_dir + "/fixture.py", "w") as f:
    f.write("# Surfaced 2026-01-02\nprint(\"fixture\")\n")
subprocess.run(["git", "-C", sr_dir, "add", "-A"], capture_output=True, check=True)
two = mod.check(payload())
subprocess.run(["rm", "-rf", sr_dir + "/.git"], check=True)
three = mod.check(payload())
ok = (list(one) == [0, "", ""]
      and two[0] == 2 and "TEMPORAL-MARKER GUARD:" in two[2]
      and list(three) == [0, "", ""])
if not ok:
    sys.stderr.write("one=%r two=%r three=%r\n" % (one, two, three))
sys.exit(0 if ok else 1)
PYEOF
sr_rc=$?
if [ "$sr_rc" = 0 ] && [ ! -s "$SR/err" ]; then
  ok "stateful member resets state before use"
else
  bad "stateful member resets state before use: rc=$sr_rc, err=$(head -c 200 "$SR/err")"
fi

# --- bundle off row: SYG_EVENT_BUNDLE=0 forks; the bundle marker stays absent ---
OF="$TMP/off"; make_tree "$OF"
stub_pair "$OF" zoff-a
manifest "$OF" "$(stub_entries zoff-a)"
payload Bash 'git status --short' | CLAUDE_PROJECT_DIR="$PROJ" env SYG_EVENT_BUNDLE=0 \
  bash "$OF/hooks/run.sh" --event PreToolUse >"$OF/out" 2>"$OF/err" || :
if [ ! -s "$OF/markers.pids" ] && [ -s "$OF/markers.fork" ]; then
  ok "bundle off falls back to fork"
else
  bad "bundle off falls back to fork: bundle marker $([ -s "$OF/markers.pids" ] && echo present || echo absent), fork verdict $([ -s "$OF/markers.fork" ] && echo present || echo absent)"
fi

# --- deadline row: rc 124, buffered stdout kept, no synthetic stderr, others merge ---
DL="$TMP/deadline"; make_tree "$DL"
cat > "$DL/hooks/lib/checks/zsleep.py" <<'PYEOF'
import sys, time
def check(t):
    sys.stdout.write("before-sleep\n")
    sys.stdout.flush()
    time.sleep(2)
    sys.stdout.write("after-sleep\n")
    return (0, "", "")
PYEOF
printf '#!/bin/bash\nexit 0\n' > "$DL/hooks/zsleep.sh"
stub_pair "$DL" zafter
jq -n --argjson hs "$(stub_entries zafter)" '{
  description: "event-bundle probe",
  hooks: {PreToolUse: [{matcher: "Bash", hooks: ($hs + [{type: "command",
    command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" zsleep", runner: "python"}])}]}
}' > "$DL/hooks/events.json"
# Per-member deadline, through the real bundle runner: rc 124, stdout written
# before the deadline kept, nothing after it, stderr empty (no synthetic text).
payload Bash 'git status --short' | python3 -I -B "$DL/hooks/lib/event_bundle.py" zsleep=1 zafter=45 \
  >"$DL/direct.json" 2>/dev/null || :
dl_ok=0
if [ -s "$DL/direct.json" ] && python3 -c 'import json, sys
d = {"members": [json.loads(ln) for ln in open(sys.argv[1]) if ln.strip()]}
m = {x["name"]: x for x in d["members"]}
s = m["zsleep"]; a = m["zafter"]
sys.exit(0 if (s["rc"] == 124 and "before-sleep" in s["out"] and "after-sleep" not in s["out"]
               and s["err"] == "" and a["rc"] == 0) else 1)' "$DL/direct.json"; then
  dl_ok=1
fi
# The event still merges the others: the timed-out (non-fail-closed) member is
# dropped, the surviving member's stderr passes through.
payload Bash 'git status --short' | CLAUDE_PROJECT_DIR="$PROJ" bash "$DL/hooks/run.sh" --event PreToolUse \
  >"$DL/out" 2>"$DL/err" || :
grep -q 'bundle-zafter' "$DL/err" || dl_ok=0
if [ "$dl_ok" = 1 ]; then
  ok "bundle deadline member reports 124"
else
  bad "bundle deadline member reports 124: see $DL"
fi

# --- component-disabled row: SYG_DISABLE skips the stub in bundle mode like fork mode ---
CP="$TMP/comp"; make_tree "$CP"
stub_pair "$CP" zcomp-a
# Register the stub under its own component inside the full profile of the COPY.
sed -i $'s/^@profile\tfull\t/&zcomp-comp /' "$CP/hooks/components.tsv"
printf $'zcomp-a\tzcomp-comp\n' >> "$CP/hooks/components.tsv"
manifest "$CP" "$(stub_entries zcomp-a)"
payload Bash 'git status --short' | CLAUDE_PROJECT_DIR="$PROJ" env SYG_DISABLE=zcomp-comp \
  bash "$CP/hooks/run.sh" --event PreToolUse >"$CP/out.b" 2>"$CP/err.b" || :
payload Bash 'git status --short' | CLAUDE_PROJECT_DIR="$PROJ" env SYG_DISABLE=zcomp-comp SYG_EVENT_BUNDLE=0 \
  bash "$CP/hooks/run.sh" --event PreToolUse >"$CP/out.f" 2>"$CP/err.f" || :
if [ ! -s "$CP/markers.pids" ] && [ ! -s "$CP/markers.fork" ]; then
  ok "component-disabled hook skipped in bundle"
else
  bad "component-disabled hook skipped in bundle: bundle marker $([ -s "$CP/markers.pids" ] && echo present || echo absent), fork marker $([ -s "$CP/markers.fork" ] && echo present || echo absent)"
fi

# --- member-failure row: a raising check module of a FAIL-OPEN hook fails
# open like fork mode. Fork mode: cli_runner catches everything from check()
# -> rc 0 -> allow. The bundle must match byte for byte (a broken fail-open
# check never blocks a Bash call). Run through the temp tree in BOTH modes
# and require identical allow. The fail-closed case is the next row.
RF="$TMP/raise"; make_tree "$RF"
cat > "$RF/hooks/lib/checks/zraise.py" <<'PYEOF'
def check(t):
    raise RuntimeError("fixture: injected check failure")
PYEOF
printf '#!/bin/bash\nexit 0\n' > "$RF/hooks/zraise.sh"
jq -n --argjson hs '[]' '{
  description: "event-bundle probe",
  hooks: {PreToolUse: [{matcher: "Bash", hooks: [{type: "command",
    command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" zraise",
    runner: "python"}]}]}
}' > "$RF/hooks/events.json"
rf_ok=1
payload Bash 'git status --short' | CLAUDE_PROJECT_DIR="$PROJ" \
  bash "$RF/hooks/run.sh" --event PreToolUse >"$RF/out.b" 2>"$RF/err.b" \
  && [ ! -s "$RF/out.b" ] || rf_ok=0
payload Bash 'git status --short' | CLAUDE_PROJECT_DIR="$PROJ" env SYG_EVENT_BUNDLE=0 \
  bash "$RF/hooks/run.sh" --event PreToolUse >"$RF/out.f" 2>"$RF/err.f" \
  && [ ! -s "$RF/out.f" ] || rf_ok=0
# Identical allow: same rc, and stderr identical (the temp tree's config note
# is on stderr in both modes; the modes must not differ).
cmp -s "$RF/err.b" "$RF/err.f" || rf_ok=0
# Direct byte-check too: cli_runner vs event_bundle on the same raising module.
printf '%s' 'irrelevant payload text' | python3 -I -B "$RF/hooks/lib/cli_runner.py" checks/zraise \
  >"$RF/cli.out" 2>"$RF/cli.err"; RF_CLI_RC=$?
printf '%s' 'irrelevant payload text' | python3 -I -B "$RF/hooks/lib/event_bundle.py" zraise=45 \
  >"$RF/eb.json" 2>"$RF/eb.err"; RF_EB_RC=$?
[ "$RF_CLI_RC" = 0 ] || rf_ok=0
[ ! -s "$RF/cli.out" ] && [ ! -s "$RF/cli.err" ] || rf_ok=0
[ "$RF_EB_RC" = 0 ] || rf_ok=0
[ ! -s "$RF/eb.err" ] || rf_ok=0
python3 -c 'import json, sys
d = {"members": [json.loads(ln) for ln in open(sys.argv[1]) if ln.strip()]}
m = d["members"][0]
sys.exit(0 if (len(d["members"]) == 1 and m["name"] == "zraise" and m["rc"] == 0
               and m["out"] == "" and m["err"] == "") else 1)' "$RF/eb.json" || rf_ok=0
if [ "$rf_ok" = 1 ]; then
  ok "bundle member failure matches fork fail-open"
else
  bad "bundle member failure matches fork fail-open: bundle rc/out/err ($(head -c 120 "$RF/out.b"))/($(head -c 120 "$RF/err.b")), fork ($(head -c 120 "$RF/out.f"))/($(head -c 120 "$RF/err.f")), cli rc $RF_CLI_RC, bundle rc $RF_EB_RC, json $(head -c 120 "$RF/eb.json")"
fi

# --- fail-closed crash and load-failure rows: a check() that raises, a check
# module that fails to import at the top level, and a hook with no check
# module are all failed guards, not verdicts. For a hook marked onFailure:
# block (or named in SYG_FAIL_CLOSED_HOOKS) both modes block, naming the check
# and the cause; SYG_FAIL_CLOSED_HOOKS=none turns that off. This replaces the
# earlier rules that a raising or unloadable fail-closed member allows: a
# guard that cannot judge must not wave the call through. Kept fail-open: a
# SyntaxError (at load time like run.sh's own skip of a hook file with a
# syntax error, or inside check()) and a runner called outside run.sh. run.sh
# tells the runners which hooks fail closed in SYG_HOOK_FAIL_CLOSED and never
# passes an inherited value on.
FC="$TMP/raisefc"; make_tree "$FC"
cp "$RF/hooks/lib/checks/zraise.py" "$FC/hooks/lib/checks/zraise.py"
cat > "$FC/hooks/lib/checks/zsyntax.py" <<'PYEOF'
def check(t):
    compile("def broken(:", "half-saved.py", "exec")
PYEOF
# Load-failure stubs: a module whose TOP LEVEL raises ImportError, a file that
# is itself a load-time SyntaxError (zsyntax's compile() inside check() is a
# different property), and znomodule — a wrapper with no check module at all.
cat > "$FC/hooks/lib/checks/zloaderr.py" <<'PYEOF'
import syg_probe_missing_module_xyz


def check(t):
    return (0, "", "")
PYEOF
printf 'def broken(:\n' > "$FC/hooks/lib/checks/zsynerr.py"
for h in zraise zsyntax zloaderr zsynerr znomodule; do
  printf '#!/bin/bash\nDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"\nexec python3 -I -B "$DIR/lib/cli_runner.py" checks/%s\n' "$h" > "$FC/hooks/$h.sh"
done
fc_manifest() { # NAME [onFailure]
  jq -n --arg n "$1" --arg f "${2:-}" '{description: "event-bundle probe",
    hooks: {PreToolUse: [{matcher: "Bash", hooks: [({type: "command",
      command: ("bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" " + $n), runner: "python"}
      + (if $f == "" then {} else {onFailure: $f} end))]}]}}' > "$FC/hooks/events.json"
}
fc_leg() { # TAG [NAME=value...] [-- run.sh args]: one dispatch; rc in FC_RC, files $FC/out.TAG and err.TAG
  local tag=$1; shift
  local -a envs=() args=(--event PreToolUse)
  while [ $# -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done
  [ $# -eq 0 ] || { shift; args=("$@"); }
  FC_RC=0
  payload Bash 'git status --short' | env -u SYG_FAIL_CLOSED_HOOKS -u SYG_HOOK_FAIL_CLOSED CLAUDE_PROJECT_DIR="$PROJ" \
    "${envs[@]+"${envs[@]}"}" bash "$FC/hooks/run.sh" "${args[@]}" >"$FC/out.$tag" 2>"$FC/err.$tag" || FC_RC=$?
}
fc_row() { # LABEL WANT_RC TAG [needle...]: FC_RC and the needles in err.TAG ("!x" = absent)
  local label=$1 want=$2 tag=$3 s good=1
  shift 3
  [ "$FC_RC" = "$want" ] || good=0
  for s in "$@"; do
    case "$s" in
      '!'*) ! grep -qF -- "${s#!}" "$FC/err.$tag" || good=0 ;;
      *) grep -qF -- "$s" "$FC/err.$tag" || good=0 ;;
    esac
  done
  if [ "$good" = 1 ]; then ok "$label"; else bad "$label: rc $FC_RC want $want, stderr $(head -c 300 "$FC/err.$tag")"; fi
}
FC_HDR="run.sh: fail-closed hook 'zraise' failed (exit 1); blocked"
FC_WHY="run.sh: check 'zraise' raised: RuntimeError: fixture: injected check failure"
fc_manifest zraise block
fc_leg b
fc_row "fail-closed check that raises blocks (bundle), naming the check and the exception" 2 b "$FC_HDR" "$FC_WHY"
fc_leg f SYG_EVENT_BUNDLE=0
fc_row "fail-closed check that raises blocks (fork), naming the check and the exception" 2 f "$FC_HDR" "$FC_WHY"
if cmp -s "$FC/err.b" "$FC/err.f" && [ ! -s "$FC/out.b" ] && [ ! -s "$FC/out.f" ]; then
  ok "fail-closed crash block is identical in bundle and fork mode"
else
  bad "fail-closed crash block differs: bundle ($(head -c 200 "$FC/err.b")) fork ($(head -c 200 "$FC/err.f"))"
fi
fc_leg n SYG_FAIL_CLOSED_HOOKS=none
fc_row "fail-closed crash: SYG_FAIL_CLOSED_HOOKS=none allows (bundle)" 0 n "!blocked" "!raised"
fc_leg nf SYG_FAIL_CLOSED_HOOKS=none SYG_EVENT_BUNDLE=0
fc_row "fail-closed crash: SYG_FAIL_CLOSED_HOOKS=none allows (fork)" 0 nf "!blocked" "!raised"
fc_leg s -- zraise
fc_row "fail-closed crash, single-hook mode: blocked like event mode, naming the check and the exception" 2 s "$FC_HDR" "$FC_WHY"
fc_leg s2 SYG_FAIL_CLOSED_HOOKS=zraise -- zraise
fc_row "fail-closed crash, single-hook mode with SYG_FAIL_CLOSED_HOOKS: blocked" 2 s2 "$FC_HDR" "$FC_WHY"
fc_manifest zraise
fc_leg o SYG_HOOK_FAIL_CLOSED=zraise
fc_row "fail-open check that raises still allows, and an inherited SYG_HOOK_FAIL_CLOSED is not passed on (bundle)" 0 o "!blocked" "!raised"
fc_leg of SYG_HOOK_FAIL_CLOSED=zraise SYG_EVENT_BUNDLE=0
fc_row "fail-open check that raises still allows, and an inherited SYG_HOOK_FAIL_CLOSED is not passed on (fork)" 0 of "!blocked" "!raised"
fc_leg p SYG_FAIL_CLOSED_HOOKS=zraise
fc_row "SYG_FAIL_CLOSED_HOOKS promotes an unmarked hook: its crash blocks" 2 p "$FC_HDR" "$FC_WHY"
fc_manifest zsyntax block
fc_leg y
fc_row "fail-closed check that hits a SyntaxError stays fail-open (bundle)" 0 y "!blocked" "!raised"
fc_leg yf SYG_EVENT_BUNDLE=0
fc_row "fail-closed check that hits a SyntaxError stays fail-open (fork)" 0 yf "!blocked" "!raised"
# The load path consults the same rule. FC_LI_* pin the top-level ImportError,
# FC_NM_* the name with no check module (its wrapper exists, checks/<n>.py does
# not, so run.sh's bundle gate skips it and both rows run the fork wrapper).
FC_LI_HDR="run.sh: fail-closed hook 'zloaderr' failed (exit 1); blocked"
FC_LI_WHY="run.sh: check 'zloaderr' raised: ModuleNotFoundError: No module named 'syg_probe_missing_module_xyz'"
FC_NM_HDR="run.sh: fail-closed hook 'znomodule' failed (exit 1); blocked"
FC_NM_WHY="run.sh: check 'znomodule' raised: ImportError: no check module for 'znomodule'"
fc_manifest zloaderr block
fc_leg li
fc_row "fail-closed check that fails to import blocks (bundle), naming the check and the cause" 2 li "$FC_LI_HDR" "$FC_LI_WHY"
fc_leg lif SYG_EVENT_BUNDLE=0
fc_row "fail-closed check that fails to import blocks (fork), naming the check and the cause" 2 lif "$FC_LI_HDR" "$FC_LI_WHY"
fc_manifest zsynerr block
fc_leg ly
fc_row "fail-closed check that hits a load-time SyntaxError stays fail-open (bundle)" 0 ly "!blocked" "!SyntaxError"
fc_leg lyf SYG_EVENT_BUNDLE=0
fc_row "fail-closed check that hits a load-time SyntaxError stays fail-open (fork)" 0 lyf "!blocked" "!SyntaxError"
fc_manifest zloaderr block
fc_leg ln SYG_FAIL_CLOSED_HOOKS=none
fc_row "SYG_FAIL_CLOSED_HOOKS=none over a load failure allows (bundle)" 0 ln "!blocked" "!syg_probe_missing_module_xyz"
fc_leg lnf SYG_FAIL_CLOSED_HOOKS=none SYG_EVENT_BUNDLE=0
fc_row "SYG_FAIL_CLOSED_HOOKS=none over a load failure allows (fork)" 0 lnf "!blocked" "!syg_probe_missing_module_xyz"
fc_manifest znomodule block
fc_leg nm
fc_row "fail-closed hook with no check module blocks (bundle), naming the missing module" 2 nm "$FC_NM_HDR" "$FC_NM_WHY"
fc_leg nmf SYG_EVENT_BUNDLE=0
fc_row "fail-closed hook with no check module blocks (fork), naming the missing module" 2 nmf "$FC_NM_HDR" "$FC_NM_WHY"
fc_manifest znomodule
fc_leg nu
fc_row "an unnamed hook with no check module allows (bundle)" 0 nu "!blocked" "!no check module"
fc_leg nuf SYG_EVENT_BUNDLE=0
fc_row "an unnamed hook with no check module allows (fork)" 0 nuf "!blocked" "!no check module"
# The runners themselves: the variable names the hooks whose crash reports rc 1.
printf '%s' 'irrelevant payload text' | SYG_HOOK_FAIL_CLOSED="other zraise" python3 -I -B "$FC/hooks/lib/cli_runner.py" checks/zraise \
  >"$FC/cli.out" 2>"$FC/cli.err"; FC_CLI_RC=$?
printf '%s' 'irrelevant payload text' | SYG_HOOK_FAIL_CLOSED="other zraise" python3 -I -B "$FC/hooks/lib/event_bundle.py" zraise=45 \
  >"$FC/eb.json" 2>"$FC/eb.err"; FC_EB_RC=$?
if [ "$FC_CLI_RC" = 1 ] && [ ! -s "$FC/cli.out" ] && [ "$(cat "$FC/cli.err")" = "$FC_WHY" ] \
  && [ "$FC_EB_RC" = 0 ] && [ ! -s "$FC/eb.err" ] \
  && python3 -c 'import json, sys
m = [json.loads(ln) for ln in open(sys.argv[1]) if ln.strip()]
sys.exit(0 if (len(m) == 1 and m[0]["name"] == "zraise" and m[0]["rc"] == 1
               and m[0]["out"] == "" and m[0]["err"] == sys.argv[2] + "\n") else 1)' "$FC/eb.json" "$FC_WHY"; then
  ok "runners report a listed hook's crash as rc 1 with the cause on stderr"
else
  bad "runners report a listed hook's crash: cli rc $FC_CLI_RC err ($(head -c 200 "$FC/cli.err")), bundle rc $FC_EB_RC json $(head -c 200 "$FC/eb.json")"
fi
# The runners themselves, load-path half: a named hook's load failure reports
# rc 1 with the cause; a load-time SyntaxError and an unnamed hook stay open
# (rc 0, nothing written).
eb_member() { # FILE NAME WANT_RC WANT_ERR: the single member's triple in a direct bundle JSONL
  python3 -c 'import json, sys
m = [json.loads(ln) for ln in open(sys.argv[1]) if ln.strip()]
sys.exit(0 if (len(m) == 1 and m[0]["name"] == sys.argv[2] and m[0]["rc"] == int(sys.argv[3])
               and m[0]["out"] == "" and m[0]["err"] == sys.argv[4]) else 1)' "$@"
}
printf '%s' 'irrelevant payload text' | SYG_HOOK_FAIL_CLOSED="zloaderr" python3 -I -B "$FC/hooks/lib/cli_runner.py" checks/zloaderr \
  >"$FC/cli3.out" 2>"$FC/cli3.err"; FC_CLI3_RC=$?
printf '%s' 'irrelevant payload text' | SYG_HOOK_FAIL_CLOSED="zloaderr" python3 -I -B "$FC/hooks/lib/event_bundle.py" zloaderr=45 \
  >"$FC/eb3.json" 2>"$FC/eb3.err"; FC_EB3_RC=$?
if [ "$FC_CLI3_RC" = 1 ] && [ "$(cat "$FC/cli3.err")" = "$FC_LI_WHY" ] \
  && [ "$FC_EB3_RC" = 0 ] \
  && eb_member "$FC/eb3.json" zloaderr 1 "$FC_LI_WHY
"; then
  ok "runners report a named hook's load ImportError as rc 1 with the cause"
else
  bad "runners report a named hook's load ImportError: cli rc $FC_CLI3_RC err ($(head -c 200 "$FC/cli3.err")), bundle rc $FC_EB3_RC json $(head -c 200 "$FC/eb3.json")"
fi
printf '%s' 'irrelevant payload text' | SYG_HOOK_FAIL_CLOSED="znomodule" python3 -I -B "$FC/hooks/lib/cli_runner.py" checks/znomodule \
  >"$FC/cli4.out" 2>"$FC/cli4.err"; FC_CLI4_RC=$?
printf '%s' 'irrelevant payload text' | SYG_HOOK_FAIL_CLOSED="znomodule" python3 -I -B "$FC/hooks/lib/event_bundle.py" znomodule=45 \
  >"$FC/eb4.json" 2>"$FC/eb4.err"; FC_EB4_RC=$?
if [ "$FC_CLI4_RC" = 1 ] && [ "$(cat "$FC/cli4.err")" = "$FC_NM_WHY" ] \
  && [ "$FC_EB4_RC" = 0 ] \
  && eb_member "$FC/eb4.json" znomodule 1 "$FC_NM_WHY
"; then
  ok "runners report a named hook's missing module as rc 1 with the cause"
else
  bad "runners report a named hook's missing module: cli rc $FC_CLI4_RC err ($(head -c 200 "$FC/cli4.err")), bundle rc $FC_EB4_RC json $(head -c 200 "$FC/eb4.json")"
fi
printf '%s' 'irrelevant payload text' | SYG_HOOK_FAIL_CLOSED="zsynerr" python3 -I -B "$FC/hooks/lib/cli_runner.py" checks/zsynerr \
  >"$FC/cli5.out" 2>"$FC/cli5.err"; FC_CLI5_RC=$?
printf '%s' 'irrelevant payload text' | SYG_HOOK_FAIL_CLOSED="zsynerr" python3 -I -B "$FC/hooks/lib/event_bundle.py" zsynerr=45 \
  >"$FC/eb5.json" 2>"$FC/eb5.err"; FC_EB5_RC=$?
printf '%s' 'irrelevant payload text' | env -u SYG_HOOK_FAIL_CLOSED python3 -I -B "$FC/hooks/lib/cli_runner.py" checks/zloaderr \
  >"$FC/cli6.out" 2>"$FC/cli6.err"; FC_CLI6_RC=$?
printf '%s' 'irrelevant payload text' | env -u SYG_HOOK_FAIL_CLOSED python3 -I -B "$FC/hooks/lib/event_bundle.py" zloaderr=45 \
  >"$FC/eb6.json" 2>"$FC/eb6.err"; FC_EB6_RC=$?
if [ "$FC_CLI5_RC" = 0 ] && [ ! -s "$FC/cli5.out" ] && [ ! -s "$FC/cli5.err" ] \
  && [ "$FC_EB5_RC" = 0 ] && eb_member "$FC/eb5.json" zsynerr 0 "" \
  && [ "$FC_CLI6_RC" = 0 ] && [ ! -s "$FC/cli6.out" ] && [ ! -s "$FC/cli6.err" ] \
  && [ "$FC_EB6_RC" = 0 ] && eb_member "$FC/eb6.json" zloaderr 0 ""; then
  ok "runners keep a named hook's load-time SyntaxError fail-open"
else
  bad "runners keep a named hook's load-time SyntaxError fail-open: named cli rc $FC_CLI5_RC err ($(head -c 200 "$FC/cli5.err")), bundle rc $FC_EB5_RC json $(head -c 200 "$FC/eb5.json"), unnamed cli rc $FC_CLI6_RC err ($(head -c 200 "$FC/cli6.err")), bundle rc $FC_EB6_RC json $(head -c 200 "$FC/eb6.json")"
fi

# --- slot-mapping row: two members with distinct verdicts each land in their own slot ---
# The split must attribute rc/out/err per NAME, not positionally bleed one
# member's channels into another's. One member allows, one blocks (rc 2): the
# direct bundle JSON carries each member's own triple, and through run.sh the
# blocked member is dropped from the merge while the allow member's channels
# stay its own.
SM="$TMP/slots"; make_tree "$SM"
cat > "$SM/hooks/lib/checks/zslot-a.py" <<'PYEOF'
def check(t):
    return (0, "slot-a-stdout\n", "slot-a-stderr\n")
PYEOF
cat > "$SM/hooks/lib/checks/zslot-b.py" <<'PYEOF'
def check(t):
    return (2, "slot-b-stdout\n", "slot-b-stderr\n")
PYEOF
printf '#!/bin/bash\nexit 0\n' > "$SM/hooks/zslot-a.sh"
printf '#!/bin/bash\nexit 0\n' > "$SM/hooks/zslot-b.sh"
manifest "$SM" "$(stub_entries zslot-a zslot-b)"
sm_ok=1
payload Bash 'git status --short' | python3 -I -B "$SM/hooks/lib/event_bundle.py" zslot-a=45 zslot-b=45 \
  >"$SM/direct.json" 2>"$SM/direct.err" || sm_ok=0
[ -s "$SM/direct.err" ] && sm_ok=0
python3 -c 'import json, sys
d = {"members": [json.loads(ln) for ln in open(sys.argv[1]) if ln.strip()]}
m = {x["name"]: x for x in d["members"]}
a, b = m["zslot-a"], m["zslot-b"]
sys.exit(0 if (a["rc"] == 0 and a["out"] == "slot-a-stdout\n" and a["err"] == "slot-a-stderr\n"
               and b["rc"] == 2 and b["out"] == "slot-b-stdout\n" and b["err"] == "slot-b-stderr\n") else 1)' \
  "$SM/direct.json" || sm_ok=0
payload Bash 'git status --short' | CLAUDE_PROJECT_DIR="$PROJ" bash "$SM/hooks/run.sh" --event PreToolUse \
  >"$SM/out" 2>"$SM/err"; SM_RC=$?
# Merge shapes: the block message is member b's own ERR slot (its stdout is
# dropped), member a's two channels ride along as notes on stderr, and no
# marker lands on stdout or crosses to the other member's text.
[ "$SM_RC" = 2 ] || sm_ok=0
[ -s "$SM/out" ] && sm_ok=0
grep -q 'slot-b-stderr' "$SM/err" || sm_ok=0
grep -q 'slot-b-stdout' "$SM/err" && sm_ok=0
grep -q 'slot-a-stderr' "$SM/err" || sm_ok=0
grep -q 'slot-a-stdout' "$SM/err" || sm_ok=0
if [ "$sm_ok" = 1 ]; then
  ok "bundle multi-member results map to their slots"
else
  bad "bundle multi-member results map to their slots: see $SM"
fi

# --- mixed row: a plain fork hook and a runner:python hook merge in manifest order ---
# One member runs as its own fork, the other inside the bundle; both allow, so
# the merged channels must carry each member's own marker in its own channel,
# fork member first (manifest order), with no cross-channel bleed.
MX="$TMP/mixed"; make_tree "$MX"
MX_FORK="$MX/markers.fork"; MX_PY="$MX/markers.pids"
cat > "$MX/hooks/zfkit.sh" <<EOF
#!/bin/bash
echo "fork-stdout-zfkit"
echo "fork-stderr-zfkit" 1>&2
printf '%s\n' "fork-zfkit \$\$" >> "$MX_FORK"
exit 0
EOF
cat > "$MX/hooks/lib/checks/zpyit.py" <<PYEOF
import os
def check(t):
    with open("$MX_PY", "a") as f:
        f.write("py-zpyit %d\n" % os.getpid())
    return (0, "py-stdout-zpyit\n", "py-stderr-zpyit\n")
PYEOF
printf '#!/bin/bash\nexit 0\n' > "$MX/hooks/zpyit.sh"
jq -n '{
  description: "event-bundle probe",
  hooks: {PreToolUse: [{matcher: "Bash", hooks: [
    {type: "command", command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" zfkit"},
    {type: "command", command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" zpyit", runner: "python"}
  ]}]}}' > "$MX/hooks/events.json"
mx_ok=1
payload Bash 'git status --short' | CLAUDE_PROJECT_DIR="$PROJ" bash "$MX/hooks/run.sh" --event PreToolUse \
  >"$MX/out" 2>"$MX/err"; MX_RC=$?
[ "$MX_RC" = 0 ] || mx_ok=0
# Each side actually ran in its own mode: one fork process, one bundle process.
[ "$(grep -c . "$MX_FORK" 2>/dev/null || true)" = 1 ] || mx_ok=0
mx_py_rows=$(grep -c . "$MX_PY" 2>/dev/null); mx_py_rows=${mx_py_rows:-0}
[ "$mx_py_rows" = 1 ] || mx_ok=0
python3 -c 'import sys
e = open(sys.argv[1]).read()
# Plain-text members merge as notes on stderr only, in manifest order: the
# fork member first, err channel before out channel within each member.
pos = [e.find(m) for m in ("fork-stderr-zfkit", "fork-stdout-zfkit",
                           "py-stderr-zpyit", "py-stdout-zpyit")]
sys.exit(0 if (all(p >= 0 for p in pos) and pos == sorted(pos)) else 1)' \
  "$MX/err" || mx_ok=0
[ -s "$MX/out" ] && mx_ok=0
if [ "$mx_ok" = 1 ]; then
  ok "mixed fork and bundle merge"
else
  bad "mixed fork and bundle merge: rc=$MX_RC, see $MX"
fi

# --- infra-failure rows: an unusable bundle result is infra failure, not a verdict ---
# Two shapes: the bundle process dies before the member's record (a member
# calls os._exit(3)), and the bundle exits 0 with that record corrupt (a member
# writes junk straight to fd 1, past the captured sys.stdout, and returns
# normally). Either
# way a fail-closed member blocks and a fail-open member allows, exactly like a
# crashed fork hook. One run.sh call per shape and failure mode, so a blocking
# fail-closed run cannot hide the fail-open result; each fixture writes a marker
# first, so an allow row cannot pass on a member that never ran.
# infra_row TAG SHAPE FC: SHAPE is die|junk, FC is 1 (onFailure block) or 0.
infra_row() {
  local tag=$1 shape=$2 fc=$3 tree="$TMP/infra-$1" body entry rc hits
  make_tree "$tree"
  case "$shape" in
    die) body='os._exit(3)' ;;
    junk) body='os.write(1, b"junk")'$'\n''    return (0, "", "")' ;;
  esac
  cat > "$tree/hooks/lib/checks/zinfra.py" <<PYEOF
import os
def check(t):
    with open("$tree/markers.ran", "a") as f:
        f.write("zinfra %d\n" % os.getpid())
    $body
PYEOF
  printf '#!/bin/bash\nexit 0\n' > "$tree/hooks/zinfra.sh"
  entry=$(jq -n --arg fc "$fc" '{type: "command",
    command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" zinfra", runner: "python"}
    + (if $fc == "1" then {onFailure: "block"} else {} end)')
  manifest "$tree" "[$entry]"
  payload Bash 'git status --short' | CLAUDE_PROJECT_DIR="$PROJ" \
    bash "$tree/hooks/run.sh" --event PreToolUse >"$tree/out" 2>"$tree/err"; rc=$?
  hits=$(grep -c "fail-closed hook 'zinfra' failed" "$tree/err"); hits=${hits:-0}
  if [ ! -s "$tree/markers.ran" ]; then
    bad "bundle infra failure $tag: member never ran (no marker), see $tree"
  elif [ "$fc" = 1 ] && [ "$rc" = 2 ] && [ "$hits" -ge 1 ]; then
    ok "bundle infra failure $tag blocks"
  elif [ "$fc" = 0 ] && [ "$rc" = 0 ] && [ "$hits" = 0 ]; then
    ok "bundle infra failure $tag allows"
  else
    bad "bundle infra failure $tag: rc=$rc, fail-closed banner hits=$hits, err=$(head -c 200 "$tree/err")"
  fi
}
infra_row die-fail-closed die 1
infra_row die-fail-open die 0
infra_row junk-fail-closed junk 1
infra_row junk-fail-open junk 0

# --- earlier-block-survives rows: a later member's infra failure costs only itself ---
# The bundle streams one record per finished member, so an earlier member's
# block (here a FAIL-OPEN member returning rc 2) must stand when a later
# member kills the bundle (os._exit), corrupts its own record line (junk on fd
# 1 without a newline), or hangs past the bundle budget with SIGALRM blocked
# (the outer timeout kills the bundle). The later member degrades as infra
# failure: a fail-closed one blocks with the run.sh banner, a fail-open one
# adds nothing. Every run is wrapped in its own timeout so a regression cannot
# hang the probe.
# survive_row TAG SHAPE FC: SHAPE is die|junk|hang; FC applies to the later member.
survive_row() {
  local tag=$1 shape=$2 fc=$3 tree="$TMP/survive-$1" body entries rc banner
  local -a wrap=()
  command -v timeout >/dev/null 2>&1 && wrap=(timeout 60)
  make_tree "$tree"
  cat > "$tree/hooks/lib/checks/zfirst.py" <<'PYEOF'
def check(t):
    return (2, "", "zfirst-block-text\n")
PYEOF
  case "$shape" in
    die) body='os._exit(3)' ;;
    junk) body='os.write(1, b"junk")'$'\n''    return (0, "", "")' ;;
    hang) body='signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGALRM})'$'\n''    time.sleep(13)'$'\n''    return (0, "", "")' ;;
  esac
  cat > "$tree/hooks/lib/checks/zlate.py" <<PYEOF
import os, signal, time
def check(t):
    with open("$tree/markers.ran", "a") as f:
        f.write("zlate %d\n" % os.getpid())
    $body
PYEOF
  printf '#!/bin/bash\nexit 0\n' > "$tree/hooks/zfirst.sh"
  printf '#!/bin/bash\nexit 0\n' > "$tree/hooks/zlate.sh"
  entries=$(jq -n --arg fc "$fc" '[{type: "command",
    command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" zfirst", runner: "python"},
    ({type: "command", command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" zlate", runner: "python"}
     + (if $fc == "1" then {onFailure: "block"} else {} end))]')
  manifest "$tree" "$entries"
  # Per-hook limits of 2 s put the bundle budget on its 10 s floor.
  payload Bash 'git status --short' | CLAUDE_PROJECT_DIR="$PROJ" SYG_EVENT_HOOK_TIMEOUT=2 \
    "${wrap[@]}" bash "$tree/hooks/run.sh" --event PreToolUse >"$tree/out" 2>"$tree/err"; rc=$?
  case "$shape" in
    hang) banner="fail-closed hook 'zlate' timed out (exit 124); blocked" ;;
    *) banner="fail-closed hook 'zlate' failed" ;;
  esac
  if [ ! -s "$tree/markers.ran" ]; then
    bad "bundle earlier block survives $tag: later member never ran (no marker), see $tree"
  elif [ "$rc" != 2 ] || ! grep -q 'zfirst-block-text' "$tree/err"; then
    bad "bundle earlier block survives $tag: rc=$rc, err=$(head -c 200 "$tree/err")"
  elif [ "$fc" = 1 ] && ! grep -qF "$banner" "$tree/err"; then
    bad "bundle earlier block survives $tag: fail-closed later member lacks \"$banner\", err=$(head -c 200 "$tree/err")"
  elif [ "$fc" = 0 ] && grep -q "hook 'zlate'" "$tree/err"; then
    bad "bundle earlier block survives $tag: fail-open later member blocked, err=$(head -c 200 "$tree/err")"
  else
    ok "bundle earlier block survives $tag"
  fi
}
survive_row die-fail-open die 0
survive_row junk-fail-closed junk 1
survive_row junk-fail-open junk 0
if command -v timeout >/dev/null 2>&1; then
  survive_row hang-fail-closed hang 1
else
  echo "skip: bundle earlier block survives hang-fail-closed (no timeout binary, so no outer bundle timeout)"
fi

# --- cli_wrapper TREE NAME: a wrapper delegating to cli_runner, the way the
# real cohort wrappers do, so fork-mode fixtures reach the same check() module
# the bundle runs in-process.
cli_wrapper() {
  cat > "$1/hooks/$2.sh" <<EOF
#!/bin/bash
DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I -B "\$DIR/lib/cli_runner.py" checks/$2
EOF
}

# --- no-timeout-env scrub rows: an inherited SYG_HOOK_TIMEOUT_SECONDS must not
# reach any child when no timeout binary exists. The var's documented semantics
# are "set only when a timeout binary runs the hooks", and
# lib/event_bundle.py:183 keys timeout_env on the var's mere presence, so a
# leaked value hands every member a limit nothing enforces (and arms every
# member deadline). One row per mode: the bundle member and the fork hook (the
# same check module). Red at base in both modes (bundle: the member saw the
# armed deadline; fork: the seed leaked straight through). The stripped PATH
# carries every ambient PATH entry except `timeout`, so run.sh takes its
# HAVE_TIMEOUT=0 branch — asserted via its stderr note as a positive control.
scrub_row() { # TAG MODE(bundle|fork)
  local tag=$1 mode=$2 tree="$TMP/scrub-$1" nobin d f b dirs
  make_tree "$tree"
  cat > "$tree/hooks/lib/checks/zscrub.py" <<'PYEOF'
import os
def check(t):
    return (0, "leak=" + os.environ.get("SYG_HOOK_TIMEOUT_SECONDS", "ABSENT"), "")
PYEOF
  cli_wrapper "$tree" zscrub
  manifest "$tree" "$(stub_entries zscrub)"
  nobin="$tree/nobin"
  mkdir -p "$nobin"
  IFS=: read -ra dirs <<< "$PATH"
  for d in "${dirs[@]}"; do
    [ -d "$d" ] || continue
    for f in "$d"/*; do
      [ -e "$f" ] || continue
      b=${f##*/}
      [ "$b" = timeout ] && continue
      [ -e "$nobin/$b" ] || ln -s "$f" "$nobin/$b" 2>/dev/null
    done
  done
  if [ "$mode" = fork ]; then
    ev_run "$tree" "$tree/out" "$tree/err" zscrub 'git status --short' "$PROJ" \
      env SYG_HOOK_TIMEOUT_SECONDS=9999 SYG_EVENT_BUNDLE=0 PATH="$nobin"
  else
    ev_run "$tree" "$tree/out" "$tree/err" zscrub 'git status --short' "$PROJ" \
      env SYG_HOOK_TIMEOUT_SECONDS=9999 PATH="$nobin"
  fi
  if grep -q 'no timeout binary on PATH' "$tree/err" \
    && grep -q 'leak=ABSENT' "$tree/err" \
    && ! grep -q '9999' "$tree/err" \
    && ! grep -q 'leak=45' "$tree/err"; then
    ok "no-timeout-env scrub ($mode)"
  else
    bad "no-timeout-env scrub ($mode): member saw $(grep -o 'leak=[A-Za-z0-9]*' "$tree/err" | head -1), timeout-note $(grep -c 'no timeout binary' "$tree/err")"
  fi
}
scrub_row bundle bundle
scrub_row fork fork

# --- raised-check row: a raised check() drops the buffered output, matching
# lib/cli_runner.py, which writes nothing itself when check() raises. The
# equivalence the two modes share is the RESULT: rc 0 and both returned
# channels empty (bundle JSON). The raw-stream boundary differs by design and
# is pinned too: fork mode's capture sits OUTSIDE cli_runner, so a member's
# direct stdout writes still reach run.sh's notes there, while the bundle's
# capture drops them — the same asymmetry cli_runner has always had (the
# shipped modules never print). Red at base: the bundle record kept whatever
# the member printed before raising, and run.sh's bundle leg carried it.
RA="$TMP/raisedchk"; make_tree "$RA"
cat > "$RA/hooks/lib/checks/zraise2.py" <<'PYEOF'
import sys
def check(t):
    sys.stdout.write("bad-stdout-line\n")
    sys.stderr.write("bad-stderr-line\n")
    raise RuntimeError("fixture: injected check failure")
PYEOF
cli_wrapper "$RA" zraise2
manifest "$RA" "$(stub_entries zraise2)"
ra_ok=1
ev_run "$RA" "$RA/out.b" "$RA/err.b" zraise2 'git status --short' "$PROJ" env
ev_run "$RA" "$RA/out.f" "$RA/err.f" zraise2 'git status --short' "$PROJ" env SYG_EVENT_BUNDLE=0
[ ! -s "$RA/out.b" ] || ra_ok=0
[ ! -s "$RA/out.f" ] || ra_ok=0
grep -q 'bad-stdout-line\|bad-stderr-line' "$RA/err.b" && ra_ok=0
grep -q 'bad-stdout-line' "$RA/err.f" || ra_ok=0
printf '%s' 'irrelevant payload text' | python3 -I -B "$RA/hooks/lib/cli_runner.py" checks/zraise2 \
  >"$RA/cli.out" 2>"$RA/cli.err"; RA_CLI_RC=$?
[ "$RA_CLI_RC" = 0 ] || ra_ok=0
printf '%s' 'irrelevant payload text' | python3 -I -B "$RA/hooks/lib/event_bundle.py" zraise2=45 \
  >"$RA/eb.json" 2>"$RA/eb.err" || ra_ok=0
[ ! -s "$RA/eb.err" ] || ra_ok=0
python3 -c 'import json, sys
d = {"members": [json.loads(ln) for ln in open(sys.argv[1]) if ln.strip()]}
m = d["members"][0]
sys.exit(0 if (len(d["members"]) == 1 and m["name"] == "zraise2" and m["rc"] == 0
               and m["out"] == "" and m["err"] == "") else 1)' "$RA/eb.json" || ra_ok=0
if [ "$ra_ok" = 1 ]; then
  ok "raised-check drops buffered output"
else
  bad "raised-check drops buffered output: bundle json $(head -c 120 "$RA/eb.json"), bundle err $(head -c 120 "$RA/err.b"), fork err $(head -c 120 "$RA/err.f")"
fi

# --- member isolation row: the bundle restores os.environ, sys.path and cwd
# between members (fork mode never shares a process, so it must pass there
# trivially). Member A records its entry cwd, sets an env var, appends to
# sys.path and chdirs away; member B reports what it sees. Red at base in
# bundle mode: A's mutations leaked into B.
MI="$TMP/memberswap"; make_tree "$MI"
mkdir -p "$MI/mutdir"
cat > "$MI/hooks/lib/checks/zmut.py" <<PYEOF
import os, sys
def check(t):
    with open("$MI/entry-cwd", "w") as f:
        f.write(os.getcwd())
    os.environ["SYG_TEST_LEAK"] = "1"
    sys.path.append("/nonexistent-t438p1")
    os.chdir("$MI/mutdir")
    return (0, "", "")
PYEOF
cat > "$MI/hooks/lib/checks/zprobe2.py" <<PYEOF
import os, sys
def check(t):
    with open("$MI/entry-cwd") as f:
        entry = f.read()
    line = "isoleak=%s isopath=%s isocwd=%s" % (
        os.environ.get("SYG_TEST_LEAK", "ABSENT"),
        "/nonexistent-t438p1" in sys.path,
        os.getcwd() == entry)
    return (0, line, "")
PYEOF
cli_wrapper "$MI" zmut
cli_wrapper "$MI" zprobe2
manifest "$MI" "$(stub_entries zmut zprobe2)"
mi_ok=1
# Bundle: both members in ONE process, sequential. Fork: two separate
# dispatches — one run.sh call per hook, sequential, because fork mode runs the
# hooks of one event in PARALLEL and member B would race member A's entry-cwd
# write (a race the row must not depend on).
ev_run "$MI" "$MI/out.b" "$MI/err.b" zmut,zprobe2 'git status --short' "$PROJ" env
grep -q 'isoleak=ABSENT isopath=False isocwd=True' "$MI/err.b" || mi_ok=0
ev_run "$MI" "$MI/out.f1" "$MI/err.f1" zmut 'git status --short' "$PROJ" env SYG_EVENT_BUNDLE=0
ev_run "$MI" "$MI/out.f" "$MI/err.f" zprobe2 'git status --short' "$PROJ" env SYG_EVENT_BUNDLE=0
grep -q 'isoleak=ABSENT isopath=False isocwd=True' "$MI/err.f" || mi_ok=0
if [ "$mi_ok" = 1 ]; then
  ok "member env/sys.path/cwd restored"
else
  bad "member env/sys.path/cwd restored: bundle saw $(grep -o 'isoleak=[^ ]* isopath=[^ ]* isocwd=[^ ]*' "$MI/err.b" | head -1), fork saw $(grep -o 'isoleak=[^ ]* isopath=[^ ]* isocwd=[^ ]*' "$MI/err.f" | head -1)"
fi

# --- non-utf8 row: member stdout carrying bytes that are not valid UTF-8
# (here: UTF-16-ish bytes surrogate-escaped by check()) and a NUL byte, through
# the full merge, in BOTH modes. The run shows the merge mangles the two paths
# IDENTICALLY, so the row pins that equality and the mangled shape: surrogate-
# escaped bytes arrive as U+FFFD replacement characters and the NUL arrives as
# the two-character text `\0` (the merge's jq string handling replaces both,
# the same way for fork and bundle). Green at base: it documents current
# behavior, it fixes nothing.
NU="$TMP/nonutf8"; make_tree "$NU"
cat > "$NU/hooks/lib/checks/zutf.py" <<'PYEOF'
def check(t):
    return (0, "good-start\udcff\udcfe\x00mid\udcffend", "")
PYEOF
cli_wrapper "$NU" zutf
manifest "$NU" "$(stub_entries zutf)"
nu_ok=1
ev_run "$NU" "$NU/out.b" "$NU/err.b" zutf 'git status --short' "$PROJ" env
ev_run "$NU" "$NU/out.f" "$NU/err.f" zutf 'git status --short' "$PROJ" env SYG_EVENT_BUNDLE=0
cmp -s "$NU/err.b" "$NU/err.f" || nu_ok=0
cmp -s "$NU/out.b" "$NU/out.f" || nu_ok=0
nu_fffd=$(tr -dc '\357\277\275' <"$NU/err.b" 2>/dev/null | wc -c)
nu_fffd=${nu_fffd:-0}
[ "$nu_fffd" -ge 6 ] || nu_ok=0
grep -qF '\0' "$NU/err.b" || nu_ok=0
if [ "$nu_ok" = 1 ]; then
  ok "non-utf8 divergence pinned (merge mangles both modes identically: U+FFFD, NUL as \\0 text)"
else
  bad "non-utf8 divergence pinned: modes diverge or shape moved (fffd bytes=$nu_fffd, see $NU)"
fi

# --- alarm rows: _run_member always returns, timer disarmed, handler restored ---
# Called directly with a sentinel SIGALRM handler installed. zexcept sleeps
# past its deadline inside its own except handler (rc 124). zgetvalue makes
# the collector's buffer read itself outlast the deadline, then raises: the
# read must happen after the alarm is disarmed (fork mode's fail-open rc 0),
# not inside a handler the alarm can interrupt. Each row prints the tuple's rc.
AL="$TMP/alarm"; make_tree "$AL"
cat > "$AL/hooks/lib/checks/zexcept.py" <<'PYEOF'
import time
def check(t):
    try:
        raise ValueError("fixture")
    except ValueError:
        time.sleep(2)
    return (0, "", "")
PYEOF
cat > "$AL/hooks/lib/checks/zgetvalue.py" <<'PYEOF'
import sys, time
def check(t):
    buf = sys.stdout
    def slow_getvalue():
        time.sleep(1)
        return ""
    buf.getvalue = slow_getvalue
    raise RuntimeError("fixture: raise after a slow buffer")
PYEOF
alarm_row() { # NAME WANT_RC
  local name=$1 want=$2 got
  local -a wrap=()
  command -v timeout >/dev/null 2>&1 && wrap=(timeout 30)
  got=$("${wrap[@]}" python3 -I -B -c 'import importlib.util, signal, sys
spec = importlib.util.spec_from_file_location("syg_probe_eb", sys.argv[1])
eb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(eb)
def sentinel(_s, _f):
    pass
signal.signal(signal.SIGALRM, sentinel)
res = eb._run_member(sys.argv[2], 0.2, "payload")
ok = (isinstance(res, tuple) and len(res) == 3
      and signal.getitimer(signal.ITIMER_REAL) == (0.0, 0.0)
      and signal.getsignal(signal.SIGALRM) is sentinel)
print(res[0] if ok else "bad")' "$AL/hooks/lib/event_bundle.py" "$name" 2>"$AL/$name.err")
  if [ "$got" = "$want" ]; then
    ok "bundle alarm $name returns rc $want, timer disarmed, handler restored"
  else
    bad "bundle alarm $name: got '$got' (want $want), stderr=$(head -c 200 "$AL/$name.err")"
  fi
}
alarm_row zexcept 124
alarm_row zgetvalue 0

exit $fail
