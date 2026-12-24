#!/bin/bash
# Fixture check for bin/context-audit against a throwaway HOME.
# Usage: tests/context-audit.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/deep-line-row.sh
. "$REPO/tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }
CA="$REPO/plugins/seyag/bin/context-audit"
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
grep -q 'no session transcript with SessionStart output for this folder; SessionStart hook output not counted' <<<"$N" && ok "notes a missing transcript" || bad "no-transcript note" "$N"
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
# A stdout that cannot encode an output character (the arrow, under a non-UTF-8 locale) shows ? for
# it and the run finishes. The shebang's -I ignores PYTHONIOENCODING, so the row swaps stdout itself.
AR=$(env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts" python3 -I -B -c 'import io, runpy, sys
p = sys.argv[1]
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="ascii")
sys.argv = [p] + sys.argv[2:]
runpy.run_path(p, run_name="__main__")' "$CA" refs "$T/mem" 2>&1); arc=$?
[ "$arc" = 0 ] && grep -q 'index ? missing file: gone.md' <<<"$AR" \
  && ok "an output character stdout cannot encode prints as ? and the run finishes" \
  || bad "unencodable output character (rc=$arc)" "$AR"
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

# 20-25. SessionStart rows and the memory folder. Each case has its own projects folder under $T.
# The fixtures spell the project slug with sed; the code under test uses the shared slug rule.
X40=$(printf 'x%.0s' {1..40})   # a 40-byte hook content
slug_under() { local d; d="$1/$(cd "$2" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')"; mkdir -p "$d"; printf '%s' "$d"; }

# 20. The newest transcript's startup batch is all empty, so it must not hide the older one with output.
mkdir -p "$T/work/aaa"; A=$(slug_under "$T/pa" "$T/work/aaa")
cat > "$A/newest.jsonl" <<'EOF'
{"type":"attachment","attachment":{"type":"hook_success","hookEvent":"SessionStart","command":"empty-hook","content":""}}
{"type":"attachment","attachment":{"type":"hook_additional_context","hookEvent":"SessionStart","content":[]}}
EOF
cat > "$A/older.jsonl" <<EOF
{"type":"attachment","attachment":{"type":"hook_success","hookEvent":"SessionStart","command":"older-hook","content":"$X40"}}
EOF
touch -d '1 hour ago' "$A/newest.jsonl"; touch -d '2 hours ago' "$A/older.jsonl"
S=$(run_env CLAUDE_PROJECTS_DIR="$T/pa" -- weigh "$T/work/aaa")
grep -Eq '^ +40 B .*SessionStart hook ' <<<"$S" && grep -q 'SessionStart output measured from .*older.jsonl' <<<"$S" \
  && ok "an all-empty startup batch does not hide an older transcript with output (counts 40 B, names the older file)" \
  || bad "an all-empty startup batch does not hide an older transcript" "$S"

# 21. The newest transcript has no SessionStart record at all: the older one with output is counted.
mkdir -p "$T/work/bbb"; B_=$(slug_under "$T/pb" "$T/work/bbb")
printf '%s\n' '{"type":"user"}' > "$B_/newest.jsonl"
cat > "$B_/older.jsonl" <<EOF
{"type":"attachment","attachment":{"type":"hook_success","hookEvent":"SessionStart","command":"older-hook","content":"$X40"}}
EOF
touch -d '1 hour ago' "$B_/newest.jsonl"; touch -d '2 hours ago' "$B_/older.jsonl"
S=$(run_env CLAUDE_PROJECTS_DIR="$T/pb" -- weigh "$T/work/bbb")
grep -Eq '^ +40 B .*SessionStart hook ' <<<"$S" && grep -q 'SessionStart output measured from .*older.jsonl' <<<"$S" \
  && ok "a newest transcript with no SessionStart record does not hide an older one with output" \
  || bad "no SessionStart record in the newest transcript" "$S"

# 22. Repo root fallback: a subfolder of a git repo finds the transcripts under the root's slug.
mkdir -p "$T/work/repo/sub"; git -C "$T/work/repo" init -q
C=$(slug_under "$T/pc" "$T/work/repo")
cat > "$C/root.jsonl" <<EOF
{"type":"attachment","attachment":{"type":"hook_success","hookEvent":"SessionStart","command":"root-hook","content":"$X40"}}
EOF
S=$(run_env CLAUDE_PROJECTS_DIR="$T/pc" -- weigh "$T/work/repo/sub")
grep -Eq '^ +40 B .*SessionStart hook ' <<<"$S" \
  && ok "a subfolder of a git repo is counted from the repo root's transcripts" \
  || bad "repo root fallback" "$S"

# 23. The cap: 20 newest transcripts without startup records hide the 21st, oldest one with output;
# with one of the 20 gone (19 + the oldest) it is counted. The mtimes are set explicitly.
mk_cap() {  # mk_cap FOLDER N: N newer transcripts with no startup record, then the oldest one with output
  local now; now=$(date +%s); local i
  for i in $(seq 1 "$2"); do
    printf '%s\n' '{"type":"user"}' > "$1/n$i.jsonl"; touch -d "@$((now - 3600 - i * 60))" "$1/n$i.jsonl"
  done
  cat > "$1/old.jsonl" <<EOF
{"type":"attachment","attachment":{"type":"hook_success","hookEvent":"SessionStart","command":"old-hook","content":"$X40"}}
EOF
  touch -d "@$((now - 86400))" "$1/old.jsonl"
}
mkdir -p "$T/work/ccc"
mk_cap "$(slug_under "$T/pd1" "$T/work/ccc")" 20
S=$(run_env CLAUDE_PROJECTS_DIR="$T/pd1" -- weigh "$T/work/ccc")
! grep -Eq '^ +[0-9]+ B .*SessionStart hook ' <<<"$S" && grep -q 'no session transcript with SessionStart output for this folder; SessionStart hook output not counted' <<<"$S" \
  && ok "the 21st, oldest transcript is not counted past the cap of 20, and the not-counted note prints" \
  || bad "cap of 20 transcripts" "$S"
mk_cap "$(slug_under "$T/pd2" "$T/work/ccc")" 19
S=$(run_env CLAUDE_PROJECTS_DIR="$T/pd2" -- weigh "$T/work/ccc")
grep -Eq '^ +40 B .*SessionStart hook ' <<<"$S" \
  && ok "with 19 newer transcripts the oldest one is within the cap and is counted" \
  || bad "20 transcripts in all" "$S"

# 24. The memory folder: a project name with an underscore and a dot, no autoMemoryDirectory, and the
# index under CLAUDE_PROJECTS_DIR.
ME="$T/work/my_app.v2"; mkdir -p "$ME" "$T/cfg-bare"
MEM="$(slug_under "$T/pe" "$ME")/memory"; mkdir -p "$MEM"
printf '%s\n' '- [Fixture note](fixture-note.md): invented' > "$MEM/MEMORY.md"
E=$(run_env CLAUDE_PROJECTS_DIR="$T/pe" CLAUDE_CONFIG_DIR="$T/cfg-bare" -- weigh "$ME")
grep -q 'memory index .*memory/MEMORY.md' <<<"$E" \
  && ok "the memory folder uses the full slug rule and CLAUDE_PROJECTS_DIR" \
  || bad "memory index under CLAUDE_PROJECTS_DIR" "$E"

# 25. A projects folder listed as fuse.rclone in its own mounts table is not read.
MF="$T/work/fmt"; mkdir -p "$MF" "$T/rmnt"
FM="$(slug_under "$T/rmnt" "$MF")"
cat > "$FM/s.jsonl" <<EOF
{"type":"attachment","attachment":{"type":"hook_success","hookEvent":"SessionStart","command":"mount-hook","content":"$X40"}}
EOF
printf 'remote: %s fuse.rclone rw 0 0\n' "$T/rmnt" > "$T/mounts-f"
F=$(run_env CONTEXT_AUDIT_MOUNTS="$T/mounts-f" CLAUDE_PROJECTS_DIR="$T/rmnt" -- weigh "$MF")
! grep -Eq '^ +[0-9]+ B .*SessionStart hook ' <<<"$F" && grep -q 'no session transcript with SessionStart output for this folder; SessionStart hook output not counted' <<<"$F" \
  && ok "a projects folder under a mount is not read: not counted, and the not-counted note prints" \
  || bad "a projects folder under a mount is not read" "$F"

# 26-31. Mount-safe reads in weigh and refs. Each folder here is READABLE and listed as fuse.rclone in
# its own mounts table (not chmod 000, which would hide the difference).
mount_table() { printf 'remote: %s fuse.rclone rw 0 0\n' "$1" > "$2"; }

# 26. weigh: a memory folder under a mount is not read; the not-counted note says why.
MA="$T/mount-a"; mkdir -p "$MA/memory" "$T/cfg-a"; mount_table "$MA" "$T/mounts-a"
printf -- '- [Fixture note](fixture-note.md): invented\n' > "$MA/memory/MEMORY.md"
printf '{"autoMemoryDirectory": "%s"}\n' "$MA/memory" > "$T/cfg-a/settings.json"
W=$(run_env CONTEXT_AUDIT_MOUNTS="$T/mounts-a" CLAUDE_CONFIG_DIR="$T/cfg-a" -- weigh "$T/work/proj")
! grep -Eq '^ +[0-9]+ B .*memory index ' <<<"$W" && grep -q "note: memory index not counted: $MA/memory is under a mount, which is never read" <<<"$W" \
  && ok "weigh does not read a memory index under a mount, and says so" || bad "weigh memory index under a mount" "$W"

# 27. refs on that folder: refused with the mount message.
R=$(run_env CONTEXT_AUDIT_MOUNTS="$T/mounts-a" CLAUDE_CONFIG_DIR="$T/cfg-a" -- refs "$MA/memory"); rc=$?
[ $rc != 0 ] && grep -q "context-audit: $MA/memory is under a mount, which is never read" <<<"$R" \
  && ok "refs refuses a memory folder under a mount" || bad "refs on a memory folder under a mount (rc $rc)" "$R"

# 28. weigh: an import that leads under a mount is not read; the import beside it is still counted.
MC="$T/mount-c"; mkdir -p "$MC" "$T/work/imp"; mount_table "$MC" "$T/mounts-c"
printf 'mounted import\n' > "$MC/inside.md"; printf 'outside import\n' > "$T/work/imp/outside.md"
printf 'see @%s and @outside.md\n' "$MC/inside.md" > "$T/work/imp/CLAUDE.md"
C=$(run_env CONTEXT_AUDIT_MOUNTS="$T/mounts-c" -- weigh "$T/work/imp")
! grep -q 'mount-c/inside.md' <<<"$C" && grep -Eq '@import +.*outside\.md' <<<"$C" \
  && ok "weigh skips an import that leads under a mount and counts the one beside it" || bad "import under a mount" "$C"

# 29. weigh on a folder inside a mount: refused with the mount message before anything is read.
MD="$T/mount-d"; mkdir -p "$MD/sub"; mount_table "$MD" "$T/mounts-d"
D=$(run_env CONTEXT_AUDIT_MOUNTS="$T/mounts-d" -- weigh "$MD/sub"); rc=$?
[ $rc != 0 ] && grep -q "context-audit: $MD/sub is under a mount, which is never read" <<<"$D" \
  && ok "weigh refuses a folder under a mount" || bad "weigh on a folder under a mount (rc $rc)" "$D"

# 30. refs with a relative folder argument outside any mount still runs (from the parent folder).
E=$(cd "$T" && run refs mem)
grep -q 'dangling link .*\[\[no-such-memory\]\]' <<<"$E" && grep -q 'memory files,' <<<"$E" \
  && ok "refs with a relative folder outside a mount still runs" || bad "refs with a relative folder" "$E"

# 31. refs: an index target that leads under a mount to a file missing there is not reported.
MF2="$T/mount-f"; mkdir -p "$MF2" "$T/memf"; mount_table "$MF2" "$T/mounts-f2"
printf -- '- [Gone](../mount-f/nothing.md)\n' > "$T/memf/MEMORY.md"
FR=$(run_env CONTEXT_AUDIT_MOUNTS="$T/mounts-f2" -- refs "$T/memf")
! grep -q 'index → missing file' <<<"$FR" && grep -q '0 memory files, 0 finding' <<<"$FR" \
  && ok "refs does not report an index target under a mount" || bad "index target under a mount" "$FR"

# 32. A mount nested inside a rules folder is never listed: weigh runs in-process with an audit hook
# that records every folder it lists. The rule beside the mount is still counted.
MG="$T/work/nest/.claude/rules/mounted"; mkdir -p "$MG"; mount_table "$MG" "$T/mounts-g"
printf 'beside\n' > "$T/work/nest/.claude/rules/beside.md"; printf 'inside\n' > "$MG/inside.md"
G=$(env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts-g" python3 -I -B - "$CA" "$T/work/nest" 2>&1 <<'PY'
import importlib.machinery
import importlib.util
import sys
from pathlib import Path

loader = importlib.machinery.SourceFileLoader("context_audit", sys.argv[1])
mod = importlib.util.module_from_spec(importlib.util.spec_from_loader("context_audit", loader))
loader.exec_module(mod)
listed = []
sys.addaudithook(lambda ev, a: listed.append(str(a[0])) if ev in ("os.scandir", "os.listdir") else None)
mod.weigh(Path(sys.argv[2]))
for d in listed:
    print("LISTED", d)
PY
)
grep -q "^LISTED .*/nest/.claude/rules$" <<<"$G" && grep -q 'project rule .*beside.md' <<<"$G" \
  && ! grep -q '^LISTED .*/rules/mounted' <<<"$G" && ! grep -q 'inside.md' <<<"$G" \
  && ok "weigh does not list a mount nested inside a rules folder, and counts the rule beside it" \
  || bad "mount nested inside a rules folder" "$G"

# The mode-000 rows (33, 38, 40) need a file that cannot be read. A reader that reads mode-000 files
# (root, or CAP_DAC_OVERRIDE) would fail them, so they are skipped where a mode-000 file reads.
M0="$T/mode000-probe"; echo x > "$M0"; chmod 000 "$M0"
if cat "$M0" >/dev/null 2>&1; then mode000_ok=0; else mode000_ok=1; fi
chmod 644 "$M0"

# 33. A skills folder that cannot be listed is skipped, not an error.
if [ "$mode000_ok" = 1 ]; then
mkdir -p "$T/work/noskill/.claude/skills"; chmod 000 "$T/work/noskill/.claude/skills"
K=$(run weigh "$T/work/noskill"); rc=$?
[ $rc = 0 ] && grep -q 'TOTAL' <<<"$K" \
  && ok "a skills folder that cannot be listed is skipped" || bad "unlistable skills folder (rc $rc)" "$K"
else
  echo "skip: a skills folder that cannot be listed is skipped: this reader reads mode-000 files (root or CAP_DAC_OVERRIDE)"
fi

# 34. No entry of a rules folder is followed into a mount: a symlinked .md file and a symlinked folder
# that point into a listed mount are never stat-ed. The wrapper records every is_dir/is_file/stat that
# follows a symlink. The judged part ends at MARKER; after it, a direct is_dir() on the symlinked
# folder's entry proves the wrapper works.
SY="$T/work/sym"; SYR="$SY/.claude/rules"; MS="$T/mount-sym"; mkdir -p "$SYR" "$MS/dir"
mount_table "$MS" "$T/mounts-sym"
printf 'beside\n' > "$SYR/beside2.md"; printf 'inside\n' > "$MS/inside.md"; printf 'deep\n' > "$MS/dir/deep.md"
ln -s "$MS/inside.md" "$SYR/into.md"; ln -s "$MS/dir" "$SYR/intodir"
J=$(env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts-sym" python3 -I -B - "$CA" "$SY" "$SYR" 2>&1 <<'PY'
import importlib.machinery
import importlib.util
import os
import sys
from pathlib import Path

real_scandir = os.scandir


class Proxy:
    def __init__(self, e):
        self._e = e

    def __getattr__(self, name):
        return getattr(self._e, name)

    def _note(self, kw):
        if self._e.is_symlink() and kw.get("follow_symlinks", True) is not False:
            print("FOLLOWED", self._e.path)

    def is_dir(self, **kw):
        self._note(kw)
        return self._e.is_dir(**kw)

    def is_file(self, **kw):
        self._note(kw)
        return self._e.is_file(**kw)

    def stat(self, **kw):
        self._note(kw)
        return self._e.stat(**kw)


class Wrapped:
    def __init__(self, it):
        self._it = it

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self._it.close()
        return False

    def __iter__(self):
        return self

    def __next__(self):
        return Proxy(next(self._it))

    def close(self):
        self._it.close()


def scandir(path="."):
    return Wrapped(real_scandir(path))


os.scandir = scandir
loader = importlib.machinery.SourceFileLoader("context_audit", sys.argv[1])
mod = importlib.util.module_from_spec(importlib.util.spec_from_loader("context_audit", loader))
loader.exec_module(mod)
mod.weigh(Path(sys.argv[2]))
print("MARKER")
with scandir(sys.argv[3]) as it:
    for e in it:
        if e.name == "intodir":
            e.is_dir()
PY
)
judged=$(sed '/^MARKER$/,$d' <<<"$J"); control=$(sed -n '/^MARKER$/,$p' <<<"$J")
! grep -q 'FOLLOWED' <<<"$judged" && grep -q 'project rule .*beside2.md' <<<"$judged" \
  && grep -q 'FOLLOWED .*intodir' <<<"$control" \
  && ok "weigh never follows a rules-folder symlink into a mount" || bad "a rules-folder symlink into a mount was followed" "$J"

# 35. weigh with CLAUDE_CONFIG_DIR under a mount: its CLAUDE.md, skills and settings are not read, so the
# memory folder that its settings name (outside the mount) is not read through them either.
MB="$T/mount-b"; mkdir -p "$MB/cfg/skills/x"; mount_table "$MB" "$T/mounts-b"
printf 'user claude\n' > "$MB/cfg/CLAUDE.md"
printf -- '---\nname: x\ndescription: x\n---\nx\n' > "$MB/cfg/skills/x/SKILL.md"
MOUT="$T/memout"; mkdir -p "$MOUT"; printf -- '- [O](o.md)\n' > "$MOUT/MEMORY.md"
printf '{"autoMemoryDirectory": "%s"}\n' "$MOUT" > "$MB/cfg/settings.json"
B=$(run_env CONTEXT_AUDIT_MOUNTS="$T/mounts-b" CLAUDE_CONFIG_DIR="$MB/cfg" -- weigh "$T/work/proj")
! grep -Eq '^ +[0-9]+ B .*(user CLAUDE|skill descriptions|memory index)' <<<"$B" && ! grep -q 'memout' <<<"$B" \
  && ok "weigh reads nothing from a config folder under a mount" || bad "config folder under a mount" "$B"

# 36. installed_plugins.json names two installPaths: the one under a mount is skipped, the other counted.
MP="$T/mount-pc"; mkdir -p "$MP/plug/skills/s1" "$T/pl-out/skills/s2" "$T/cfg-c/plugins"; mount_table "$MP" "$T/mounts-pc"
printf -- '---\nname: s1\ndescription: one\n---\n' > "$MP/plug/skills/s1/SKILL.md"
printf -- '---\nname: s2\ndescription: two\n---\n' > "$T/pl-out/skills/s2/SKILL.md"
printf '{"plugins":{"p1@m":[{"installPath":"%s"}],"p2@m":[{"installPath":"%s"}]}}\n' "$MP/plug" "$T/pl-out" > "$T/cfg-c/plugins/installed_plugins.json"
C=$(run_env CONTEXT_AUDIT_MOUNTS="$T/mounts-pc" CLAUDE_CONFIG_DIR="$T/cfg-c" -- weigh "$T/work/proj")
grep -q 'skill descriptions (1)' <<<"$C" && ! grep -q 'skill descriptions (2)' <<<"$C" \
  && ok "an installPath under a mount is skipped, the one outside is counted" || bad "installPath under a mount" "$C"

# 37. The claude-role hook prints a role file: under a mount it is not read; outside one it is.
MRD="$T/mount-d2"; mkdir -p "$MRD" "$T/stub-d"; mount_table "$MRD" "$T/mounts-d2"
printf 'role\n' > "$MRD/role.md"; printf 'role out\n' > "$T/role-out.md"
printf '%s\n' '#!/bin/sh' 'echo "$ROLE_PATH"' > "$T/stub-d/claude-role"; chmod +x "$T/stub-d/claude-role"
D1=$(run_env PATH="$T/stub-d:/usr/bin:/bin" ROLE_PATH="$MRD/role.md" CONTEXT_AUDIT_MOUNTS="$T/mounts-d2" -- weigh "$T/work/proj")
D2=$(run_env PATH="$T/stub-d:/usr/bin:/bin" ROLE_PATH="$T/role-out.md" CONTEXT_AUDIT_MOUNTS="$T/mounts-d2" -- weigh "$T/work/proj")
! grep -q 'role file' <<<"$D1" && grep -q 'role file (claude-role hook)' <<<"$D2" \
  && ok "a role file under a mount is not read, one outside is" || bad "role file under a mount" "$D1"

# 38. An unreadable (chmod 000) SKILL.md beside a readable one, and an unreadable CLAUDE.md: both skipped.
if [ "$mode000_ok" = 1 ]; then
EU="$T/work/unr"; mkdir -p "$EU/.claude/skills/good" "$EU/.claude/skills/bad"
printf -- '---\nname: good\ndescription: good\n---\n' > "$EU/.claude/skills/good/SKILL.md"
printf -- '---\nname: bad\ndescription: bad\n---\n' > "$EU/.claude/skills/bad/SKILL.md"; chmod 000 "$EU/.claude/skills/bad/SKILL.md"
U=$(run weigh "$EU"); rc=$?
EC="$T/work/unc"; mkdir -p "$EC"; printf 'unreadable\n' > "$EC/CLAUDE.md"; chmod 000 "$EC/CLAUDE.md"
UC=$(run weigh "$EC"); rc2=$?
[ $rc = 0 ] && [ $rc2 = 0 ] && grep -q 'skill descriptions (1)' <<<"$U" && ! grep -q 'unc/CLAUDE.md' <<<"$UC" \
  && ok "an unreadable SKILL.md or CLAUDE.md is skipped, not an error" \
  || bad "unreadable SKILL.md or CLAUDE.md (rc $rc, $rc2)" "$U$UC"
else
  echo "skip: an unreadable SKILL.md or CLAUDE.md is skipped, not an error: this reader reads mode-000 files (root or CAP_DAC_OVERRIDE)"
fi

# 39. refs: a path that steps up out of a plain file is not the folder it names, so it is reported missing.
FX="$T/memf2"; mkdir -p "$FX"; printf 'x\n' > "$T/exists-file"
printf -- '---\nname: step\n---\nsee ~/exists-file/../exists\n' > "$FX/step.md"
F2=$(run refs "$FX")
grep -q 'missing path .*step.md: ~/exists-file/../exists' <<<"$F2" \
  && ok "refs reports a path that steps up out of a plain file as missing" || bad "a path that steps up out of a file" "$F2"

# 40. An unreadable memory index or memory file: weigh leaves the index out, refs names each one.
if [ "$mode000_ok" = 1 ]; then
LK="$T/memlock"; mkdir -p "$LK" "$T/cfg-lock"; printf '{"autoMemoryDirectory": "%s"}\n' "$LK" > "$T/cfg-lock/settings.json"
printf -- '- [Open](open.md)\n' > "$LK/MEMORY.md"; printf 'locked\n' > "$LK/locked.md"
printf -- '---\nname: open\n---\nopen\n' > "$LK/open.md"; chmod 000 "$LK/MEMORY.md" "$LK/locked.md"
LW=$(run_env CLAUDE_CONFIG_DIR="$T/cfg-lock" -- weigh "$T/work/proj"); rc=$?
LR=$(run refs "$LK"); rc2=$?
[ $rc = 0 ] && [ $rc2 = 0 ] && grep -q 'TOTAL' <<<"$LW" && ! grep -Eq '^ +[0-9]+ B .*memory index ' <<<"$LW" \
  && grep -q '^cannot read  *MEMORY.md$' <<<"$LR" && grep -q '^cannot read  *locked.md$' <<<"$LR" \
  && grep -q '^1 memory files, 3 finding' <<<"$LR" \
  && ok "an unreadable memory index or file is left out by weigh and named by refs" \
  || bad "unreadable memory index or file (rc $rc, $rc2)" "$LW$LR"
else
  echo "skip: an unreadable memory index or file is left out by weigh and named by refs: this reader reads mode-000 files (root or CAP_DAC_OVERRIDE)"
fi

# 41. refs on a memory folder that holds a folder named x.md and one good memory listed in the index:
# the folder is not a memory file, so the count is 1 and nothing is a finding.
M41="$T/m41"; mkdir -p "$M41/x.md"
printf -- '---\nname: good41\n---\ngood\n' > "$M41/good41.md"; printf -- '- [Good](good41.md)\n' > "$M41/MEMORY.md"
E41=$(run refs "$M41"); rc41=$?
[ $rc41 = 0 ] && grep -q '1 memory files, 0 finding' <<<"$E41" \
  && ok "refs skips a folder named like a memory file" || bad "refs with a folder named x.md (rc $rc41)" "$E41"

# 42. refs where MEMORY.md is a symlink to /proc/self/mem: it opens, and the read fails with EIO (for
# root too), so the index is named as unreadable beside the good memory file, and refs does not crash.
# Needs /proc/self/mem; where it is absent the row is skipped.
if [ -e /proc/self/mem ]; then
M42="$T/m42"; mkdir -p "$M42"; ln -s /proc/self/mem "$M42/MEMORY.md"
printf -- '---\nname: good42\n---\ngood\n' > "$M42/good42.md"
E42=$(run refs "$M42"); rc42=$?
[ $rc42 = 0 ] && grep -q 'cannot read  *MEMORY.md' <<<"$E42" \
  && ok "a memory index whose read fails is left out, not an error" || bad "refs with an unreadable index (rc $rc42)" "$E42"
else
  echo "skip: a memory index whose read fails is left out, not an error: this host has no /proc/self/mem"
fi

# 43. weigh with a config folder whose settings name the memory folder of row 42: the index that cannot be
# read is left out (no memory index row), and weigh still prints its TOTAL. Needs /proc/self/mem as row 42.
if [ -e /proc/self/mem ]; then
mkdir -p "$T/cfg43"; printf '{"autoMemoryDirectory": "%s"}\n' "$M42" > "$T/cfg43/settings.json"
W43=$(run_env CLAUDE_CONFIG_DIR="$T/cfg43" -- weigh "$T/work/proj"); rc43=$?
[ $rc43 = 0 ] && grep -q 'TOTAL' <<<"$W43" && ! grep -q 'memory index' <<<"$W43" \
  && ok "weigh leaves out a memory index whose read fails" || bad "weigh with an unreadable index (rc $rc43)" "$W43"
else
  echo "skip: weigh leaves out a memory index whose read fails: this host has no /proc/self/mem"
fi

# 44. A project whose .claude/rules holds a real rule, a symlink to a folder outside the project (one rule
# and a subfolder with another), a second symlink to that folder, and a symlink back to .claude/rules.
# weigh counts each of the three rules once, and the loop ends.
P44="$T/work/linked"; mkdir -p "$P44/.claude/rules" "$T/outside44/sub"
printf 'real44\n' > "$P44/.claude/rules/real.md"
printf 'outrule44\n' > "$T/outside44/out.md"; printf 'subrule44\n' > "$T/outside44/sub/deep.md"
ln -s "$T/outside44" "$P44/.claude/rules/ext1"; ln -s "$T/outside44" "$P44/.claude/rules/ext2"
ln -s "$P44/.claude/rules" "$P44/.claude/rules/back"
W44=$(timeout 20 env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts" "$CA" weigh "$P44" 2>&1); rc44=$?
[ $rc44 = 0 ] && [ "$(grep -c 'project rule ' <<<"$W44")" = 3 ] \
  && [ "$(grep -c 'real.md' <<<"$W44")" = 1 ] && [ "$(grep -c 'out.md' <<<"$W44")" = 1 ] \
  && [ "$(grep -c 'deep.md' <<<"$W44")" = 1 ] \
  && ok "a symlinked rules folder is walked once, and each rule is counted once" \
  || bad "symlinked rules folder (rc $rc44)" "$W44"

# 45. A project whose .claude/rules holds real45.md and a link up to the project root, which also holds
# docs/stray45.md. The link leads back to the project walked: it is not followed, and it is named.
P45="$T/p45"; mkdir -p "$P45/.claude/rules" "$P45/docs"
printf 'real45\n' > "$P45/.claude/rules/real45.md"; printf 'stray45\n' > "$P45/docs/stray45.md"
ln -s "$P45" "$P45/.claude/rules/up"
W45=$(timeout 20 env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts" "$CA" weigh "$P45" 2>&1); rc45=$?
[ $rc45 = 0 ] && [ "$(grep -c 'real45.md' <<<"$W45")" = 1 ] && ! grep -q 'stray45.md' <<<"$W45" \
  && [ "$(grep -c 'rules link not followed' <<<"$W45")" = 1 ] && grep -q 'rules link not followed: .*rules/up holds' <<<"$W45" \
  && ok "a rules link to the project root is not walked, and is named" \
  || bad "a rules link to the project root (rc $rc45)" "$W45"

# 46. A project whose .claude/rules is itself a link to a folder outside it; that folder holds real46.md and
# a link proj to the project, which holds docs/stray46.md. The link leads back to the project: not followed.
P46="$T/p46"; O46="$T/outside46/rules46"; mkdir -p "$P46/.claude" "$P46/docs" "$O46"
printf 'real46\n' > "$O46/real46.md"; printf 'stray46\n' > "$P46/docs/stray46.md"
ln -s "$P46" "$O46/proj"; ln -s "$O46" "$P46/.claude/rules"
W46=$(timeout 20 env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts" "$CA" weigh "$P46" 2>&1); rc46=$?
[ $rc46 = 0 ] && [ "$(grep -c 'real46.md' <<<"$W46")" = 1 ] && ! grep -q 'stray46.md' <<<"$W46" \
  && [ "$(grep -c 'rules link not followed' <<<"$W46")" = 1 ] && grep -q 'rules link not followed: .*rules/proj holds' <<<"$W46" \
  && ok "a linked rules folder that links back to the project does not walk the project" \
  || bad "a linked rules folder that links back to the project (rc $rc46)" "$W46"

# 47. A project whose .claude/rules/ext links to $T/outside47/rules, which holds real47.md and a link parent to
# $T/outside47, which also holds stray47.md. The parent holds the folder ext leads to: not followed.
P47="$T/p47"; mkdir -p "$P47/.claude/rules" "$T/outside47/rules"
printf 'real47\n' > "$T/outside47/rules/real47.md"; printf 'stray47\n' > "$T/outside47/stray47.md"
ln -s "$T/outside47/rules" "$P47/.claude/rules/ext"; ln -s "$T/outside47" "$T/outside47/rules/parent"
W47=$(timeout 20 env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts" "$CA" weigh "$P47" 2>&1); rc47=$?
[ $rc47 = 0 ] && [ "$(grep -c 'real47.md' <<<"$W47")" = 1 ] && ! grep -q 'stray47.md' <<<"$W47" \
  && [ "$(grep -c 'rules link not followed' <<<"$W47")" = 1 ] && grep -q 'rules link not followed: .*rules/ext/parent holds' <<<"$W47" \
  && ok "a link to the parent of the linked folder it is in is not walked" \
  || bad "a link to the parent of the linked folder (rc $rc47)" "$W47"

# 48. A project whose .claude/rules/side links to a sibling folder outside it holding side48.md: counted,
# and no not-followed note.
P48="$T/p48"; mkdir -p "$P48/.claude/rules" "$T/sibling48"
printf 'side48\n' > "$T/sibling48/side48.md"; ln -s "$T/sibling48" "$P48/.claude/rules/side"
W48=$(timeout 20 env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts" "$CA" weigh "$P48" 2>&1); rc48=$?
[ $rc48 = 0 ] && [ "$(grep -c 'side48.md' <<<"$W48")" = 1 ] && ! grep -q 'rules link not followed' <<<"$W48" \
  && ok "a rules link to an unrelated folder is still walked" \
  || bad "a rules link to an unrelated folder (rc $rc48)" "$W48"

# 49. A project whose .claude/rules is itself a link to '..' (the project), which also holds docs/stray49.md.
# The rules folder leads back to the project: it is not walked, and it is named.
P49="$T/p49"; mkdir -p "$P49/.claude" "$P49/docs"
printf 'stray49\n' > "$P49/docs/stray49.md"; ln -s .. "$P49/.claude/rules"
W49=$(timeout 20 env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts" "$CA" weigh "$P49" 2>&1); rc49=$?
[ $rc49 = 0 ] && ! grep -q 'stray49.md' <<<"$W49" \
  && [ "$(grep -c 'rules link not followed: ' <<<"$W49")" = 1 ] && grep -q 'rules link not followed: .*\.claude/rules' <<<"$W49" \
  && ok "a rules folder that is itself a link to the project is not walked, and is named" \
  || bad "a rules folder that is itself a link to the project (rc $rc49)" "$W49"

# 50. A rules file, a memory file and a rules link, each named with a newline or a raw \xff byte: weigh and
# refs exit 0 with no traceback, each name is on one line with ? for the bad character, and the link note is one line.
P50="$T/p50"; M50="$T/mem50"; mkdir -p "$P50/.claude/rules" "$M50"
printf 'nl50\n' > "$P50/.claude/rules/"$'nl\nrule50.md'
printf 'bad50\n' > "$P50/.claude/rules/"$'bad\xffrule50.md'
ln -s .. "$P50/.claude/rules/"$'lk\nlink50'
printf -- '---\nname: m50\n---\nnl\n' > "$M50/"$'nl\nmem50.md'
printf -- '---\nname: m50\n---\nbad\n' > "$M50/"$'bad\xffmem50.md'
W50=$(timeout 20 env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts" "$CA" weigh "$P50" 2>&1); rc50=$?
R50=$(timeout 20 env -i HOME="$T" PATH=/usr/bin:/bin CONTEXT_AUDIT_MOUNTS="$T/mounts" "$CA" refs "$M50" 2>&1); rrc50=$?
if [ $rc50 = 0 ] && [ $rrc50 = 0 ] && ! grep -q Traceback <<<"$W50$R50" \
  && grep -qF 'nl?rule50.md' <<<"$W50" && grep -qF 'bad?rule50.md' <<<"$W50" \
  && [ "$(grep -c 'rules link not followed' <<<"$W50")" = 1 ] && grep -q 'rules link not followed: .*lk?link50' <<<"$W50" \
  && grep -qF 'nl?mem50.md' <<<"$R50" && grep -qF 'bad?mem50.md' <<<"$R50"; then
  ok "weigh and refs print a file name with a newline or a bad byte on one line"
else
  bad "weigh and refs print a file name with a newline or a bad byte on one line (weigh rc $rc50, refs rc $rrc50)" "$W50$R50"
fi

# 51. The same folders under a Turkish UTF-8 locale, where the base crashed: the same exit codes, no traceback, the same names.
# shellcheck source=tests/tr-locale.sh
. "$REPO/tests/tr-locale.sh"
if ! syg_tr_locale "$T/tr-loc"; then
  if syg_tr_required; then
    bad "name bytes under a Turkish locale: no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the row"
  else
    echo "skip: name bytes under a Turkish locale: no tr_TR locale on this host"
  fi
else
  W51=$(run_env "${SYG_TR_ENV[@]}" -- weigh "$P50"); rc51=$?
  R51=$(run_env "${SYG_TR_ENV[@]}" -- refs "$M50"); rrc51=$?
  if [ $rc51 = 0 ] && [ $rrc51 = 0 ] && ! grep -q Traceback <<<"$W51$R51" \
    && grep -qF 'nl?rule50.md' <<<"$W51" && grep -qF 'bad?rule50.md' <<<"$W51" \
    && grep -qF 'nl?mem50.md' <<<"$R51" && grep -qF 'bad?mem50.md' <<<"$R51"; then
    ok "weigh and refs print odd file names under a Turkish UTF-8 locale"
  else
    bad "weigh and refs print odd file names under a Turkish UTF-8 locale (weigh rc $rc51, refs rc $rrc51)" "$W51$R51"
  fi
fi
exit $fail
