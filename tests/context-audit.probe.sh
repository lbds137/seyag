#!/bin/bash
# Fixture check for bin/context-audit against a throwaway HOME.
# Usage: tests/context-audit.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/deep-line-row.sh
. "$REPO/tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }
CA="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/plugins/seyag/bin/context-audit"
T=$(mktemp -d); trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; [ -n "${2:-}" ] && printf '      got: %s\n' "$2"; fail=1; }
run() { env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts" "$CA" "$@" 2>&1; }
pad() { printf "%0${2}d" 0 > "$1"; }

# Layout: user CLAUDE.md + a nested user rule, a parent CLAUDE.md above the project, the project's
# CLAUDE.md, .claude/CLAUDE.md, CLAUDE.local.md, an always rule, a paths: rule, and an @import.
mkdir -p "$T/.claude/rules/sub" "$T/mem" "$T/work/proj/.claude/rules" "$T/exists" "$T/fakemount" "$T/gdrive/inner"
echo '{"autoMemoryDirectory": "~/mem"}' > "$T/.claude/settings.json"
pad "$T/.claude/CLAUDE.md" 400
pad "$T/.claude/rules/core.md" 800
pad "$T/.claude/rules/sub/nested.md" 50
pad "$T/work/CLAUDE.md" 70
printf 'see @imported.md\n' > "$T/work/proj/CLAUDE.md"
pad "$T/work/proj/imported.md" 90
pad "$T/work/proj/.claude/CLAUDE.md" 60
pad "$T/work/proj/CLAUDE.local.md" 40
pad "$T/work/proj/.claude/rules/a.md" 200
printf -- '---\npaths:\n  - "src/**"\n---\nonly for src\n' > "$T/work/proj/.claude/rules/scoped.md"
printf 'none /x fusectl rw 0 0\nremote: %s fuse.rclone rw 0 0\n' "$T/fakemount" > "$T/mounts"
ln -s "$T/gdrive" "$T/linked"
echo x > "$T/gdrive/inner/file"; chmod 000 "$T/gdrive" "$T/fakemount"   # any stat inside raises

mem() { printf -- '---\nname: %s\n---\n%s\n' "$2" "$3" > "$T/mem/$1.md"; }
mem good-one good-one 'links [[other-thing]] and [[stale_file]], ok path ~/exists'
mem other_thing other-thing "regex [[^\]] is no link; missing ~/nope/file.txt; dangling [[no-such-memory]]; mounts: ~/gdrive/inner/file $T/gdrive ~/work/../gdrive/inner ~/linked/inner/file $T/fakemount/f"
mem stale_file 'Not A Slug' 'near miss [[not-a-slug-x]] and [[good_one]] and [[stale-file]]'
mem under_score under_score 'fine'
mem orphan orphan-memory 'not listed in the index'
printf -- '- [G](good-one.md)\n- [O](other_thing.md)\n- [S](stale_file.md)\n- [U](under_score.md)\n- [Gone](gone.md)\nindex names ~/index-missing/x\n' > "$T/mem/MEMORY.md"
for i in $(seq 1 205); do echo "- line $i" >> "$T/mem/MEMORY.md"; done

W=$(run weigh "$T/work/proj")
# shellcheck disable=SC2088 # the tilde is literal text in the output under test
grep -q 'user CLAUDE.md' <<<"$W" && [ "$(grep -c '~/.claude/CLAUDE.md' <<<"$W")" = 1 ] && ok "user CLAUDE.md counted once" || bad "user CLAUDE.md" "$W"
grep -q 'project CLAUDE.md .*~/work/CLAUDE.md' <<<"$W" && ok "walks up to a parent CLAUDE.md" || bad "parent walk" "$W"
# shellcheck disable=SC2088 # the tilde is literal text in the output under test
grep -q '~/work/proj/.claude/CLAUDE.md' <<<"$W" && ok "counts .claude/CLAUDE.md" || bad ".claude/CLAUDE.md" "$W"
grep -q 'CLAUDE.local.md' <<<"$W" && ok "counts CLAUDE.local.md" || bad "CLAUDE.local.md" "$W"
grep -q 'user rule .*sub/nested.md' <<<"$W" && ok "finds nested user rules (recursive)" || bad "nested rule" "$W"
grep -q '@import .*imported.md' <<<"$W" && ok "follows an @import" || bad "@import" "$W"
grep -q 'on demand (paths: rule).*scoped.md' <<<"$W" && ! grep -q 'project rule .*scoped.md' <<<"$W" && ok "a paths: rule is on demand, not up front" || bad "paths: rule" "$W"
grep -q 'memory index .*~/mem/MEMORY.md' <<<"$W" && grep -q 'note: MEMORY.md is .* lines' <<<"$W" && ok "memory index found, load cap flagged" || bad "memory cap" "$W"
sizes=$(grep -E '^ +[0-9]+ B ' <<<"$W" | grep -v TOTAL | awk '{print $1}')
[ "$sizes" = "$(sort -rn <<<"$sizes")" ] && [ "$(wc -l <<<"$sizes")" -ge 5 ] && ok "sorts largest first" || bad "sort order" "$W"

# SessionStart hook output from the newest transcript, and the budget gate.
run_env() {  # run_env [VAR=V ...] -- args
  local ev=(); while [ "$1" != -- ]; do ev+=("$1"); shift; done; shift
  env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts" "${ev[@]}" "$CA" "$@" 2>&1
}
SLUG=$(cd "$T/work/proj" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')
PD="$T/.claude/projects/$SLUG"; mkdir -p "$PD" "$T/emptyprojects"
python3 -I - "$PD" <<'PY'
import json, sys
d = sys.argv[1]
def rec(kind, **kw):
    return {"type": "attachment", "attachment": {"type": kind, "hookEvent": "SessionStart", **kw}}
def line(o):
    return json.dumps(o) + "\n"
open(d + "/old.jsonl", "w").write(line(rec("hook_success", command="old-hook", content="o" * 5000)))
with open(d + "/new.jsonl", "w") as f:
    f.write(line(rec("hook_success", command="/home/x/hooks/start.sh", content="SECRET-TOKEN-XYZ" + "s" * 284)))
    f.write(line(rec("hook_success", command="json-hook", content="", stdout='{"hookSpecificOutput":{}}')))
    f.write(line(rec("hook_additional_context", content=["abc", "defg"])))
    f.write(line({"type": "user"}))
    f.write(line(rec("hook_success", command="late-hook", content="l" * 9999)))
PY
touch -d '2 hours ago' "$PD/old.jsonl"; touch -d '1 hour ago' "$PD/new.jsonl"
S=$(run_env CLAUDE_PROJECTS_DIR="$T/.claude/projects" -- weigh "$T/work/proj")
grep -Eq '^ +300 B .*SessionStart hook ' <<<"$S" && grep -Eq '^ +8 B .*SessionStart additionalContext ' <<<"$S" \
  && ok "weigh counts SessionStart hook and additionalContext rows" || bad "SessionStart rows" "$S"
grep -Eq '^ +(9999|5000) B ' <<<"$S" && bad "counted a post-turn or older-transcript record" "$S" || ok "ignores post-turn records and older transcripts"
grep -q "SessionStart output measured from .*$SLUG/new.jsonl" <<<"$S" && ok "names the transcript it measured" || bad "transcript note" "$S"
grep -q 'SECRET-TOKEN-XYZ' <<<"$S" && bad "printed hook content" "$S" || ok "never prints hook content"
total_of() { grep -E '^ +[0-9]+ B .*TOTAL' <<<"$1" | awk '{print $1}'; }
N=$(run_env CLAUDE_PROJECTS_DIR="$T/emptyprojects" -- weigh "$T/work/proj")
grep -q 'no session transcript found for this folder; SessionStart hook output not counted' <<<"$N" && ok "notes a missing transcript" || bad "no-transcript note" "$N"
TOT=$(total_of "$S"); BASE=$(total_of "$N")
[ -n "$TOT" ] && [ -n "$BASE" ] && [ $((TOT - BASE)) = 308 ] && ok "TOTAL includes the SessionStart rows (+308 B)" || bad "TOTAL delta (got $TOT vs $BASE)" "$S"
B=$(run_env CLAUDE_PROJECTS_DIR="$T/.claude/projects" -- weigh "$T/work/proj" --budget "$TOT"); rc=$?
[ $rc = 0 ] && grep -q "budget: TOTAL $TOT B <= $TOT B (gap 0 B)" <<<"$B" && ok "--budget at TOTAL passes" || bad "budget at TOTAL (rc $rc)" "$B"
B=$(run_env CLAUDE_PROJECTS_DIR="$T/.claude/projects" -- weigh --budget $((TOT - 1)) "$T/work/proj"); rc=$?
[ $rc = 1 ] && grep -q "OVER BUDGET: TOTAL $TOT B > $((TOT - 1)) B by 1 B" <<<"$B" && ok "--budget below TOTAL exits 1 (flag before DIR)" || bad "budget below TOTAL (rc $rc)" "$B"
B=$(run_env CLAUDE_PROJECTS_DIR="$T/.claude/projects" CONTEXT_AUDIT_BUDGET=$((TOT - 1)) -- weigh "$T/work/proj"); rc=$?
[ $rc = 1 ] && grep -q 'OVER BUDGET' <<<"$B" && ok "CONTEXT_AUDIT_BUDGET applies without the flag" || bad "env budget (rc $rc)" "$B"
B=$(run_env -- weigh "$T/work/proj" --budget abc); rc=$?
[ $rc != 0 ] && grep -q 'needs a positive integer' <<<"$B" && ok "--budget abc is refused" || bad "bad budget (rc $rc)" "$B"
B=$(run_env CONTEXT_AUDIT_BUDGET=999999 -- weigh "$T/work/proj" --budget=); rc=$?
[ $rc != 0 ] && grep -q 'needs a positive integer' <<<"$B" && ok "--budget= (empty) is refused even with a valid env budget" || bad "empty --budget= (rc $rc)" "$B"
B=$(run_env CONTEXT_AUDIT_BUDGET=999999 -- weigh "$T/work/proj" --budget ""); rc=$?
[ $rc != 0 ] && grep -q 'needs a positive integer' <<<"$B" && ok "--budget '' (empty) is refused even with a valid env budget" || bad "empty --budget '' (rc $rc)" "$B"
B=$(run_env -- weigh "$T/work/proj" --bogus); rc=$?
[ $rc != 0 ] && grep -q 'unknown option' <<<"$B" && ok "an unknown weigh option is refused" || bad "unknown option (rc $rc)" "$B"
B=$(run_env -- weigh "$T/work/proj" "$T/work"); rc=$?
[ $rc != 0 ] && grep -q 'one DIR at most' <<<"$B" && ok "a second DIR is refused" || bad "second DIR (rc $rc)" "$B"

# SessionStart warn (the hook's `context-budget` component): when CONTEXT_AUDIT_BUDGET is a
# positive integer below the folder's TOTAL, session-start.sh surfaces weigh's OVER BUDGET
# line prefixed `seyag context budget: `. Unset / under budget / disabled / byte-stable: no line.
SS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/plugins/seyag/hooks/session-start.sh"
ss() {  # ss [VAR=V ...] -- : run session-start.sh (startup INPUT) from the fixture project
  local ev=()
  while [ "${1:-}" != -- ]; do ev+=("$1"); shift; done; shift
  (cd "$T/work/proj" && env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts" \
    SYG_STATE_DIR="$T/state" "${ev[@]}" "$SS" <<< '{"source":"startup"}' 2>&1)
}
H=$(ss CONTEXT_AUDIT_BUDGET=$((TOT - 1)) --)
grep -q 'seyag context budget: ' <<<"$H" && grep -q 'OVER BUDGET' <<<"$H" \
  && ok "session-start warns over CONTEXT_AUDIT_BUDGET" || bad "session-start warns over CONTEXT_AUDIT_BUDGET" "$H"
H=$(ss --)
grep -q 'context budget' <<<"$H" && bad "session-start prints no budget line when unset" "$H" \
  || ok "session-start prints no budget line when unset"
H=$(ss CONTEXT_AUDIT_BUDGET=999999 --)
grep -q 'context budget' <<<"$H" && bad "session-start prints no budget line under budget" "$H" \
  || ok "session-start prints no budget line under budget"
H=$(ss CONTEXT_AUDIT_BUDGET=$((TOT - 1)) SYG_DISABLE=context-budget --)
grep -q 'context budget' <<<"$H" && bad "SYG_DISABLE=context-budget silences the warn" "$H" \
  || ok "SYG_DISABLE=context-budget silences the warn"
H=$(ss CONTEXT_AUDIT_BUDGET=$((TOT - 1)) SYG_STABLE_PROMPT=1 --)
grep -q 'context budget' <<<"$H" && bad "SYG_STABLE_PROMPT=1 silences the warn" "$H" \
  || ok "SYG_STABLE_PROMPT=1 silences the warn"
mkdir -p "$T/ctlprojects/$SLUG"
python3 -I - "$T/ctlprojects/$SLUG" <<'PY'
import json, sys
rec = {"type": "attachment", "attachment": {"type": "hook_success", "hookEvent": "SessionStart",
       "command": "/bin/hook\u001b[31m-red", "content": "x" * 10}}
open(sys.argv[1] + "/c.jsonl", "w").write(json.dumps(rec) + "\n")
PY
C=$(run_env CLAUDE_PROJECTS_DIR="$T/ctlprojects" -- weigh "$T/work/proj")
grep -q 'SessionStart hook ' <<<"$C" && [ "$(grep -c $'\x1b' <<<"$C")" = 0 ] \
  && ok "a control character in a hook command is not printed" || bad "ESC byte in output" "$(cat -v <<<"$C")"

R=$(run refs)
# shellcheck disable=SC2088 # the tilde is literal text in the output under test
grep -q 'missing path .*other_thing.md: ~/nope/file.txt' <<<"$R" && ok "reports a missing path" || bad "missing path" "$R"
grep -q 'missing path .*MEMORY.md: ~/index-missing/x' <<<"$R" && ok "scans MEMORY.md itself for paths" || bad "MEMORY.md paths" "$R"
# shellcheck disable=SC2088 # the tilde is literal text in the output under test
grep -q '~/exists' <<<"$R" && bad "reported an existing path" "$R" || ok "passes an existing path"
_pipe_out=$(grep -v 'memory files,' <<<"$R") && grep -q 'gdrive\|linked\|fakemount' <<<"$_pipe_out" && bad "looked into a mount (a stat there would fail and be reported)" "$R" \
  || ok "never stats into ~/gdrive, a mount-table rclone mount, or a symlink into one"
grep -q 'dangling link .*\[\[no-such-memory\]\]' <<<"$R" && ok "reports a dangling link" || bad "dangling link" "$R"
grep -q '\[\[\^' <<<"$R" && bad "treated a regex as a link" "$R" || ok "ignores regex text in brackets"
grep -q 'other-thing\]\]\|: \[\[stale_file\]\]' <<<"$R" && bad "flagged a link by name or file stem" "$R" || ok "passes links by name and by file stem"
grep -q '\[\[good_one\]\]  (did you mean \[\[good-one\]\]?)' <<<"$R" && ok "hints a slug near match" || bad "near-match hint" "$R"
grep -q 'stale-file\]\].*did you mean' <<<"$R" && bad "hinted a non-slug name" "$R" || ok "never hints a non-slug name"
grep -q "name not a slug .*stale_file.md: name: 'Not A Slug'" <<<"$R" && ok "reports a spaced name" || bad "spaced name" "$R"
grep -q "name not a slug .*under_score.md" <<<"$R" && ok "reports an underscore name" || bad "underscore name" "$R"
grep -q 'index → missing file: gone.md' <<<"$R" && ok "reports an index line with no file" || bad "index missing" "$R"
grep -q 'not in index .*orphan.md' <<<"$R" && ok "reports a memory missing from the index" || bad "orphan" "$R"
run refs "$T/nowhere" >/dev/null; [ $? != 0 ] && ok "refs on a missing dir exits non-zero" || bad "missing dir exit"

# 19. A SessionStart record nested too deep (RecursionError, not ValueError) is skipped like a broken line;
# the records either side are counted. The stack is pinned: how deep is too deep follows the stack size.
mkdir -p "$T/work/deep"
SLUGD=$(cd "$T/work/deep" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')
PDD="$T/.claude/projects/$SLUGD"; mkdir -p "$PDD"
deep=$(deep_json)
{ echo '{"type":"attachment","attachment":{"type":"hook_success","hookEvent":"SessionStart","command":"first-hook","content":"f"}}'
  printf '{"type":"attachment","attachment":{"type":"hook_success","hookEvent":"SessionStart","command":"deep-hook","content":"dddddddddddddddddddd"},"x":%s}\n' "$deep"
  echo '{"type":"attachment","attachment":{"type":"hook_additional_context","hookEvent":"SessionStart","content":["abc","defg"]}}'
  echo '{"type":"user"}'; } > "$PDD/s.jsonl"
touch -d '1 hour ago' "$PDD/s.jsonl"
S=$( (ulimit -Ss 8192; run_env CLAUDE_PROJECTS_DIR="$T/.claude/projects" -- weigh "$T/work/deep") ); rc=$?
[ $rc = 0 ] && grep -Eq '^ +1 B .*SessionStart hook ' <<<"$S" && grep -Eq '^ +8 B .*SessionStart additionalContext ' <<<"$S" \
  && ! grep -Eq '^ +(20|21) B ' <<<"$S" && ! grep -q Traceback <<<"$S" \
  && ok "a SessionStart record nested too deep is skipped; the records either side are still counted" \
  || bad "deep SessionStart record (rc $rc)" "$S"
exit $fail
