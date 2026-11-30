#!/bin/bash
# Hermetic probe for plugins/seyag/bin/driver-retire, the spin-down twin of driver-clone: it plans
# (dry run, a plan id over the plan text), refuses on any unsaved work (dirty, untracked, stash,
# commits on no remote, reflog-only commits, open PRs, live processes, worktrees outside the clone),
# archives refs, state and the role file with checksums, releases the lane's In Progress claims
# through SYG_TASK_CLAIM_CMD, and moves the clone away only through SYG_DRIVER_RETIRE_TRASH_CMD. It
# never deletes anything itself. Every step is journaled, so a stop is resumable.
# One fixture (bare origin, base clone, lane clone, backlog on origin) is copied per case. The trash
# command, the claim command and gh are stubs. No network.
# Usage: tests/driver-retire.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DR=${DRIVER_RETIRE_BIN:-$REPO/plugins/seyag/bin/driver-retire}   # the env override lets a mutated copy be probed
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "PASS  $1"; }
bad() { fail=$((fail + 1)); echo "FAIL  $1"; }
[ -x "$DR" ] || { echo "FAIL  $DR is not an executable file (chmod +x it)"; exit 1; }
start=$SECONDS

unset CLAUDE_PID CLAUDE_PROJECT_DIR SYG_PROJECT_NAMES_FILE SYG_TASK_CLAIM_CMD SYG_DRIVER_RETIRE_TRASH_CMD \
  SYG_DRIVER_RETIRE_STATE_DIR SYG_DRIVER_RETIRE_REGENERABLE SYG_DRIVER_RETIRE_ARCHIVE_EXTRA_CMD \
  SYG_DRIVER_RETIRE_GH XDG_DATA_HOME XDG_STATE_HOME GH_JSON GH_RC CLAIM_RC TRASH_RC TRASH_KEEP
export SYG_CONFIG=0

T=$(mktemp -d "${TMPDIR:-/tmp}/driver-retire-probe.XXXXXX"); trap 'rm -rf "$T"' EXIT
cd "$T" || exit 1
printf '[user]\n\tname = p\n\temail = p@example.invalid\n[init]\n\tdefaultBranch = main\n' > "$T/gitconfig"
export GIT_CONFIG_GLOBAL=$T/gitconfig GIT_CONFIG_NOSYSTEM=1

# ---- stubs ---------------------------------------------------------------------------------------
mkdir "$T/stubs"
cat > "$T/stubs/trash" <<'EOF'
#!/bin/bash
echo "$*" >> "$TRASH_LOG"
[ "${TRASH_RC:-0}" = 0 ] || exit "$TRASH_RC"
[ "${TRASH_KEEP:-0}" = 1 ] && exit 0
mkdir -p "$TRASH_BIN" && mv -- "$1" "$TRASH_BIN/"
EOF
cat > "$T/stubs/claim" <<'EOF'
#!/bin/bash
(IFS='|'; echo "$*") >> "$CLAIM_LOG"
exit "${CLAIM_RC:-0}"
EOF
cat > "$T/stubs/gh" <<'EOF'
#!/bin/bash
if [ -n "${GH_RC:-}" ]; then echo "gh: boom" >&2; echo "second line" >&2; exit "$GH_RC"; fi
echo "${GH_JSON:-[]}"
EOF
cat > "$T/stubs/extra" <<'EOF'
#!/bin/bash
echo "$*" >> "$EXTRA_LOG"
echo "extra-data" > "$3/note.txt"
[ "${EXTRA_STALE:-0}" != 1 ] || echo stale > "$3/stale.txt"
exit "${EXTRA_RC:-0}"
EOF
chmod +x "$T"/stubs/*

# ---- the one fixture -------------------------------------------------------------------------------
F=$T/fixture; mkdir -p "$F/projects" "$F/roles"
task() {  # task ID STATUS ASSIGNEE
  printf -- '---\nid: TASK-%s\ntitle: Task %s\nstatus: %s\nassignee:\n  - %s\n---\n\nbody\n' "$1" "$1" "$2" "$3"
}
git init -q --bare -b main "$F/origin.git"
git clone -q "$F/origin.git" "$F/seed" 2>/dev/null
(
  cd "$F/seed" || exit 1
  printf '.claude/dispatch/\n.claude/worktrees/\n__pycache__/\n/node_modules/\n' > .gitignore
  echo readme > README
  mkdir -p backlog/tasks
  task 7 "In Progress" "Widget B" > "backlog/tasks/task-7 - seven.md"
  task 8 "In Progress" "Widget C" > "backlog/tasks/task-8 - eight.md"
  task 9 "To Do" "Widget B" > "backlog/tasks/task-9 - nine.md"
  git add -A && git commit -q -m init && git push -q origin main
  git checkout -q -b develop
  task 7 "Done" "Widget B" > "backlog/tasks/task-7 - seven.md"
  task 12 "In Progress" "Widget B" > "backlog/tasks/task-12 - twelve.md"
  git add -A && git commit -q -m develop && git push -q origin develop
)
git clone -q "$F/origin.git" "$F/projects/widget" 2>/dev/null
git clone -q "$F/origin.git" "$F/projects/widget-b" 2>/dev/null
printf -- '---\nname: ""\nmetadata:\n  role: "Widget B"\n---\n\n## Charter\nlane\n' > "$F/roles/widget-b.md"

# mkcase NAME: a private copy of the fixture with its own origin, logs, state dir and archive path.
mkcase() {
  C=$T/case-$1
  cp -a "$F" "$C"
  git -C "$C/projects/widget" remote set-url origin "$C/origin.git"
  git -C "$C/projects/widget-b" remote set-url origin "$C/origin.git"
  P=$C/projects D=$C/projects/widget-b AR=$C/archive/widget-b J=$C/state/widget-b.journal
  export SYG_DRIVER_CLONE_PROJECTS=$P SYG_ROLE_DIR=$C/roles SYG_DRIVER_RETIRE_STATE_DIR=$C/state
  export SYG_DRIVER_RETIRE_TRASH_CMD=$T/stubs/trash SYG_TASK_CLAIM_CMD=$T/stubs/claim SYG_DRIVER_RETIRE_GH=$T/stubs/gh
  export TRASH_LOG=$C/trash.log TRASH_BIN=$C/trashbin CLAIM_LOG=$C/claim.log
  unset SYG_PROJECT_NAMES_FILE SYG_DRIVER_RETIRE_ARCHIVE_EXTRA_CMD GH_JSON GH_RC CLAIM_RC TRASH_RC TRASH_KEEP
  mkdir -p "$C/archive"
}
# run ARGS...: the tool's output and exit code land in OUT and RC (from the probe's own cwd)
run() { OUT=$("$DR" "$@" 2>&1); RC=$?; }
dry()  { run widget b --archive "$AR" "$@"; }
plan_id() { sed -n 's/^plan id: //p' <<<"$OUT" | tail -1; }
yes_run() { run widget b --archive "$AR" --yes "$1"; }
jkinds() { local j=$J; [ -f "$j" ] || j=$(ls "$J".done-* 2>/dev/null | head -n 1); awk '{print $1}' "$j" | tr '\n' ' '; }   # the journal's step kinds (a finished run's journal is moved to .done-*)
nlines() { if [ -e "$1" ]; then wc -l < "$1"; else echo 0; fi; }
untouched() { [ ! -e "$J" ] && [ ! -e "$AR" ] && [ ! -e "$TRASH_LOG" ] && [ ! -e "$CLAIM_LOG" ]; }
refused() {  # refused WHY WANT: the last dry run exited 1 with this refuse: text
  [ "$RC" = 1 ] && grep -qF -- "refuse: $2" <<<"$OUT" && ok "refuses $1" || bad "$1 (rc $RC, want 'refuse: $2'): $OUT"
}

# ---- a: dry run ---------------------------------------------------------------------------------
mkcase a
dry
last=$(tail -1 <<<"$OUT")
[ "$RC" = 0 ] && [[ $last == "plan id: "* ]] && grep -qx 'release: 7' <<<"$OUT" && ! grep -q 'release: [89]' <<<"$OUT" && untouched \
  && ok "dry run: exit 0, plan id last, release: 7 only, nothing written" || bad "dry run (rc $RC): $OUT"
grep -qx "clone: $D" <<<"$OUT" && grep -qx "archive: $AR" <<<"$OUT" && grep -qx "role file: $C/roles/widget-b.md" <<<"$OUT" \
  && grep -qx "trash: $D" <<<"$OUT" && grep -qx 'claims ref: refs/remotes/origin/HEAD' <<<"$OUT" \
  && ok "plan names the clone, archive, role file, trash and claims ref" || bad "plan lines: $OUT"
id1=$(plan_id); dry; [ "$(plan_id)" = "$id1" ] && [ "${#id1}" = 12 ] && ok "plan id is 12 hex and deterministic" || bad "plan id: '$id1' vs '$(plan_id)'"
grep -qx 'listed: main (pushed, no open PR)' <<<"$OUT" && ok "a pushed branch with no PR is listed" || bad "pushed listing: $OUT"
mkdir -p "$AR"; dry; [ "$RC" = 0 ] && ok "an empty archive dir is accepted" || bad "empty archive dir (rc $RC): $OUT"
echo x > "$AR/f"; dry; refused "an archive dir that is not empty" "archive $AR exists and is not an empty directory"
# a name from the names table wins over the role file's role:
mkcase an
printf -- '---\nmetadata:\n  role: "Zed"\n---\n' > "$C/roles/widget-b.md"
printf '# h\nwidget-b\tWidget B\n' > "$C/names.tsv"; export SYG_PROJECT_NAMES_FILE=$C/names.tsv
dry; [ "$RC" = 0 ] && grep -qx 'release: 7' <<<"$OUT" && ok "short name from the names table" || bad "names table (rc $RC): $OUT"
unset SYG_PROJECT_NAMES_FILE
dry; ! grep -q '^release: ' <<<"$OUT" && ok "without the names row the role field Zed owns no tasks" || bad "role field name (rc $RC): $OUT"

# ---- a2: --ref ----------------------------------------------------------------------------------
mkcase a2
dry --ref origin/develop
grep -qx 'release: 12' <<<"$OUT" && ! grep -qx 'release: 7' <<<"$OUT" && grep -qx 'claims ref: origin/develop' <<<"$OUT" \
  && ok "--ref origin/develop lists release: 12 and not 7" || bad "--ref develop (rc $RC): $OUT"
dry --ref origin/nope; refused "--ref that does not resolve" "--ref origin/nope does not resolve in base"
# a3
run widget b --archive "$(printf '%s/a\nb' "$C")"; [ "$RC" = 2 ] && ok "a newline in --archive exits 2" || bad "newline archive (rc $RC): $OUT"
run widget b --archive "$(printf '%s/a\tb' "$C")"; [ "$RC" = 2 ] && ok "a tab in --archive exits 2" || bad "tab archive (rc $RC): $OUT"
run widget b --archive relative/dir; [ "$RC" = 2 ] && ok "a relative --archive exits 2" || bad "relative archive (rc $RC): $OUT"
run widget b; [ "$RC" = 2 ] && ok "no --archive exits 2" || bad "no archive (rc $RC): $OUT"
run widget b --archive "$AR" --yes abc --cancel; [ "$RC" = 2 ] && ok "--yes with --cancel exits 2" || bad "yes+cancel (rc $RC): $OUT"
run widget B --archive "$AR"; [ "$RC" = 2 ] && ok "an uppercase lane exits 2" || bad "uppercase lane (rc $RC): $OUT"
run nosuch b --archive "$AR"; [ "$RC" = 1 ] && grep -q 'no lane clone at' <<<"$OUT" && ok "a missing clone dies naming it" || bad "missing clone (rc $RC): $OUT"
dry --archive "$D/inside"; refused "an archive inside the clone" "archive $D/inside is inside the clone"

# ---- b: refusals, one case each ---------------------------------------------------------------------
mkcase b1; dry --release-owner widget-b; refused "the release owner as the target (R1)" "widget-b is the base or the release owner"
mkcase b2; OUT=$(cd "$D" && "$DR" widget b --archive "$AR" 2>&1); RC=$?; refused "a caller running inside the clone (R2)" "the caller runs inside $D"
mkcase b2b; OUT=$(CLAUDE_PROJECT_DIR="$D/sub" "$DR" widget b --archive "$AR" 2>&1); RC=$?; refused "CLAUDE_PROJECT_DIR inside the clone (R2)" "the caller runs inside $D"
mkcase b3
git -C "$D" worktree add -q -b worktree-agent-x "$D/.claude/worktrees/x" 2>/dev/null
( cd "$D/.claude/worktrees/x" && exec sleep 30 ) & spid=$!
sleep 0.3
dry; kill "$spid" 2>/dev/null; wait "$spid" 2>/dev/null
refused "a live process with its cwd in a worktree (R3)" "pid $spid has its cwd in"
mkcase b4
git -C "$D" worktree add -q -b outside "$C/outside-wt" 2>/dev/null
dry; refused "a worktree outside the clone (R4)" "worktree $C/outside-wt lies outside the clone: move or remove it first"
mkcase b4b
git -C "$D" worktree add -q -b gone "$D/.claude/worktrees/gone" 2>/dev/null
mv "$D/.claude/worktrees/gone" "$C/moved-away"
dry; refused "a missing worktree directory (R4)" "worktree $D/.claude/worktrees/gone is missing (git worktree prune it first)"
mkcase b5; echo more >> "$D/README"; dry; refused "tracked changes (R5)" "$D has uncommitted changes"
mkcase b5b
git -C "$D" worktree add -q -b worktree-agent-y "$D/.claude/worktrees/y" 2>/dev/null
echo more >> "$D/.claude/worktrees/y/README"; dry
refused "tracked changes in a worktree (R5)" "$D/.claude/worktrees/y has uncommitted changes"
mkcase b6; echo n > "$D/new.txt"; dry; refused "an untracked file (R6)" "$D has untracked new.txt"
mkcase b6b; for i in 1 2 3 4 5 6 7; do echo n > "$D/new$i.txt"; done; dry
[ "$RC" = 1 ] && [ "$(grep -c 'has untracked new' <<<"$OUT")" = 5 ] && grep -qF 'and 2 more' <<<"$OUT" \
  && ok "untracked paths: 5 listed, then 'and N more'" || bad "untracked cap (rc $RC): $OUT"
mkcase b7; echo s >> "$D/README"; git -C "$D" stash -q; dry; refused "stashes (R7)" "$D has 1 stashes"
mkcase b8; git -C "$D" commit -q --allow-empty -m wip; dry; refused "an unpushed commit (R8)" "branch main has 1 commits on no remote"
mkcase b8b; git -C "$D" tag v1; git -C "$D" commit -q --allow-empty -m wip; git -C "$D" tag v2; git -C "$D" reset -q --hard HEAD~1; dry
refused "a tag on no remote (R8)" "tags on no remote: v2"
mkcase b8c; git -C "$D" update-ref -d refs/remotes/origin/HEAD; dry; refused "no origin/HEAD (R8)" "no origin/HEAD in dest (git remote set-head origin -a)"
mkcase b9; git -C "$D" commit -q --allow-empty -m lost; git -C "$D" reset -q --hard HEAD~1; dry
[ "$RC" = 1 ] && grep -qE 'refuse: 1 reflog-only commits \(e\.g\. [0-9a-f]{7,}\)' <<<"$OUT" && ok "refuses a reflog-only commit (R9)" || bad "reflog-only (rc $RC): $OUT"
mkcase b10; GH_JSON='[{"headRefName":"main"}]' dry; refused "an open PR from a local branch (R10)" "open PR from branch main"
mkcase b10b; GH_RC=4 dry; refused "a gh failure (R10), first stderr line only" "gh failed: gh: boom"
! grep -q 'second line' <<<"$OUT" && ok "gh failure shows only the first stderr line" || bad "gh stderr: $OUT"
mkcase b10c; GH_JSON='not json' dry; refused "unparseable gh output (R10)" "gh failed:"
mkcase b11; unset SYG_DRIVER_RETIRE_TRASH_CMD; dry; refused "an unset trash command (R11)" "SYG_DRIVER_RETIRE_TRASH_CMD is unset (driver-retire never deletes)"
mkcase b12; unset SYG_TASK_CLAIM_CMD; dry; refused "claims with no claim command" "In Progress tasks under Widget B and no SYG_TASK_CLAIM_CMD"
mkcase b13; git -C "$D" commit -q --allow-empty -m wip; echo z >> "$D/README"; echo n > "$D/new.txt"; dry
[ "$RC" = 1 ] && grep -q 'uncommitted' <<<"$OUT" && grep -q 'untracked' <<<"$OUT" && grep -q 'no remote' <<<"$OUT" && ok "every refusal is printed, not just the first" || bad "all refusals (rc $RC): $OUT"
mkcase b14; git -C "$C/projects/widget" remote set-url origin "$C/nowhere.git"; dry; refused "a failed fetch in base" "fetch failed in base"
mkcase b15; rm -f "$C/roles/widget-b.md"; dry
[ "$RC" = 1 ] && grep -qx 'role file: none' <<<"$OUT" && grep -q 'refuse: no short name' <<<"$OUT" && ok "no role file and no names row: role file none, refused for want of a short name" || bad "no role file (rc $RC): $OUT"

# ---- c: gone-upstream branch whose patch is on origin/HEAD, and a pushed branch ----------------------
mkcase c
git -C "$D" checkout -q -b feature; echo f > "$D/feat.txt"; git -C "$D" add feat.txt; git -C "$D" commit -q -m feat
git -C "$D" checkout -q main
git -C "$C/projects/widget" fetch -q "$D" feature && GIT_COMMITTER_DATE=2001-01-01T00:00:00Z git -C "$C/projects/widget" cherry-pick FETCH_HEAD >/dev/null   # a new sha: same patch
git -C "$C/projects/widget" push -q origin HEAD:main
git -C "$D" fetch -q origin
git -C "$D" checkout -q -b pushed; git -C "$D" push -q -u origin pushed 2>/dev/null
git -C "$D" checkout -q main
dry
[ "$RC" = 0 ] && grep -qx 'listed: feature (gone upstream, patches on origin/main)' <<<"$OUT" && grep -qx 'listed: pushed (pushed, no open PR)' <<<"$OUT" \
  && ok "gone-upstream (patch on origin/HEAD) and pushed branches are listed, not refused" || bad "listed branches (rc $RC): $OUT"
GH_JSON='[{"headRefName":"pushed"}]' dry
refused "an open PR from a pushed branch" "open PR from branch pushed"

# ---- d: regenerable, ignored state -------------------------------------------------------------------
mkcase d
mkdir -p "$D/backlog/node_modules" "$D/backlog/tasks/__pycache__" "$D/.claude/dispatch"   # backlog/ is tracked, so git lists the ignored dirs themselves
printf 'node_modules/\n*.pyc\n' >> "$D/.git/info/exclude"
echo x > "$D/backlog/node_modules/x"; echo y > "$D/backlog/tasks/__pycache__/a.pyc"; echo s > "$D/.claude/dispatch/s.md"; echo t > "$D/zz.pyc"
dry
[ "$RC" = 0 ] && grep -qx 'state: .claude/dispatch/' <<<"$OUT" && ! grep -q 'node_modules\|__pycache__\|\.pyc' <<<"$OUT" \
  && ok "ignored regenerable paths: no refusal, not in the state set; ignored .claude/dispatch/ is" || bad "regenerable (rc $RC): $OUT"
SYG_DRIVER_RETIRE_REGENERABLE=other dry
[ "$RC" = 0 ] && grep -qx 'state: backlog/node_modules/' <<<"$OUT" && ok "node_modules joins the state set once it is no longer regenerable" || bad "node_modules state (rc $RC): $OUT"
mkcase d2   # .claude/ wholly ignored: the worktrees under it are trees of their own, not state
echo '.claude/' >> "$D/.git/info/exclude"
git -C "$D" worktree add -q -b worktree-agent-z "$D/.claude/worktrees/z" 2>/dev/null
mkdir -p "$D/.claude/dispatch" "$D/.claude/worktrees/z/.claude/dispatch"; echo s > "$D/.claude/dispatch/s.md"; echo t > "$D/.claude/worktrees/z/.claude/dispatch/t.md"
dry
[ "$RC" = 0 ] && grep -qx 'state: .claude/dispatch/' <<<"$OUT" && ! grep -qx 'state: .claude/' <<<"$OUT" && ! grep -qE '^state: .claude/worktrees/?$' <<<"$OUT" \
  && ok "a wholly ignored .claude/ is expanded around the worktrees dir" || bad "ignored .claude/ (rc $RC): $OUT"

# ---- e: happy path -----------------------------------------------------------------------------------
mkcase e
mkdir -p "$D/.claude/dispatch"; echo s > "$D/.claude/dispatch/s.md"
dry; id=$(plan_id)
yes_run "$id"
[ "$RC" = 0 ] && grep -qF "driver-retire: done. Archive $AR." <<<"$OUT" && ok "--yes with the dry run's id exits 0 and prints done" || bad "--yes (rc $RC): $OUT"
[ "$(cat "$CLAIM_LOG" 2>&1)" = "release|7|--lane|Widget B|--note|driver-retire: archive $AR; branches: none" ] \
  && ok "claim release called once with the exact argv" || bad "claim log: $(cat "$CLAIM_LOG" 2>&1)"
[ "$(cat "$TRASH_LOG" 2>&1)" = "$D" ] && [ ! -e "$D" ] && [ -d "$TRASH_BIN/widget-b" ] && ok "trash command named the clone and the clone is gone" || bad "trash: $(cat "$TRASH_LOG" 2>&1)"
miss=""; for f in refs.bundle refs.txt state.tar.gz role.md SHA256SUMS; do [ -s "$AR/$f" ] || miss="$miss $f"; done
[ -z "$miss" ] && ok "archive holds refs.bundle, refs.txt, state.tar.gz, role.md, SHA256SUMS" || bad "archive missing:$miss"
(cd "$AR" && sha256sum -c --quiet SHA256SUMS) && ok "the archive's SHA256SUMS verify" || bad "sha256sum -c failed"
sout=$(tar -xzOf "$AR/state.tar.gz" .claude/dispatch/s.md 2>/dev/null) && grep -qx s <<<"$sout" && ok "state.tar.gz carries the ignored .claude/dispatch/s.md" || bad "state tar: $(tar -tzf "$AR/state.tar.gz" 2>&1)"
git -C "$C/projects/widget" bundle verify -q "$AR/refs.bundle" 2>/dev/null; [ $? = 0 ] && ok "refs.bundle verifies" || bad "bundle verify"
steps=$(jkinds)
[ "$steps" = "planid archive clone archived verified released release-done trashed " ] && ok "journal has the step kinds in order" || bad "journal: $steps"
# M3: a finished run's journal is moved aside, so the folder name is free for the next lane
[ ! -e "$J" ] && ls "$J".done-* >/dev/null 2>&1 && grep -qx trashed "$J".done-* && ok "a finished run moves its journal to <journal>.done-<stamp>" || bad "journal after done: $(ls "$C/state" 2>&1)"
run widget b --archive "$AR" --yes "$id"; k_rc=$RC k_out=$OUT
# k: re-run after done: the clone is gone and the journal is aside, so nothing runs
[ "$k_rc" = 1 ] && grep -qF "no lane clone at $D" <<<"$k_out" && [ "$(nlines "$CLAIM_LOG")" = 1 ] && [ "$(nlines "$TRASH_LOG")" = 1 ] \
  && ok "a re-run after done stops at 'no lane clone' and calls no stub" || bad "re-run after done (rc $k_rc): $k_out"

# ---- f: id mismatch and a changed plan -----------------------------------------------------------------
mkcase f
dry; id=$(plan_id)
yes_run 000000000000; [ "$RC" = 1 ] && grep -qF 'plan changed since the dry run: run it again' <<<"$OUT" && untouched && ok "--yes with a wrong id: plan changed, nothing written" || bad "wrong id (rc $RC): $OUT"
echo n > "$D/new.txt"
yes_run "$id"; [ "$RC" = 1 ] && grep -qF 'plan changed since the dry run' <<<"$OUT" && untouched && ok "a plan changed after the dry run is not executed" || bad "changed plan (rc $RC): $OUT"
dry; id2=$(plan_id); yes_run "$id2"; [ "$RC" = 1 ] && grep -qF 'refuse: ' <<<"$OUT" && untouched && ok "a plan carrying a refusal is not executed even with its own id" || bad "refused plan (rc $RC): $OUT"

# ---- g: corrupt archive --------------------------------------------------------------------------------
mkcase g
dry; id=$(plan_id)
CLAIM_RC=21 yes_run "$id"
steps=$(jkinds)
[ "$RC" = 1 ] && [ "$steps" = "planid archive clone archived verified " ] && grep -qF 'claim release for 7 failed (exit 21): rerun --yes to resume' <<<"$OUT" \
  && ok "a failed claim release stops after 'verified', resumable" || bad "claim stop (rc $RC, journal '$steps'): $OUT"
printf 'X' | dd of="$AR/refs.bundle" bs=1 seek=20 conv=notrunc 2>/dev/null
before=$(nlines "$CLAIM_LOG")
yes_run "$id"
[ "$RC" = 1 ] && grep -qF 'archive verification failed' <<<"$OUT" && [ "$(nlines "$CLAIM_LOG")" = "$before" ] && [ -d "$D" ] \
  && ok "a corrupted archive stops a resume before any claim call" || bad "corrupt resume (rc $RC): $OUT"

# ---- h: resume -----------------------------------------------------------------------------------------
mkcase h
dry; id=$(plan_id)
CLAIM_RC=21 yes_run "$id"
[ "$RC" = 1 ] && [ -d "$D" ] && [ ! -e "$TRASH_LOG" ] && ok "failed claim: exit 1, clone still present, trash not called" || bad "h first run (rc $RC): $OUT"
yes_run "$id"
[ "$RC" = 0 ] && [ "$(nlines "$CLAIM_LOG")" = 2 ] && [ "$(tail -1 "$CLAIM_LOG" | cut -d'|' -f1-2)" = "release|7" ] && [ ! -e "$D" ] \
  && ok "resume: claim called once more for 7, then done" || bad "h resume (rc $RC): $OUT / $(cat "$CLAIM_LOG")"
mkcase h2   # a resume needs the journal's plan id
dry; id=$(plan_id); CLAIM_RC=21 yes_run "$id"
yes_run 111111111111; [ "$RC" = 1 ] && grep -qF "$id" <<<"$OUT" && ok "resume with another id is refused, naming the journal's" || bad "h2 (rc $RC): $OUT"
dry; [ "$RC" = 0 ] && grep -qF "journal: $J (steps: planid archived verified)" <<<"$OUT" && grep -qF -- "--yes $id" <<<"$OUT" \
  && ok "dry run with a journal prints the steps and the resume command" || bad "h2 dry (rc $RC): $OUT"
(cd "$D" && "$DR" widget b --archive "$AR" --yes "$id") >/dev/null 2>&1; [ $? = 1 ] && ok "a resume still refuses when the caller runs inside the clone" || bad "resume from inside the clone"
# several claims: a stop between two releases resumes at the second only
mkcase h3
git clone -q "$C/origin.git" "$C/seed2" 2>/dev/null
( cd "$C/seed2" && task 3 "In Progress" "Widget B" > "backlog/tasks/task-3 - three.md" && git add -A && git commit -q -m t3 && git push -q origin main )
dry; id=$(plan_id)
[ "$(grep -c '^release: ' <<<"$OUT")" = 2 ] && [ "$(grep '^release: ' <<<"$OUT" | tr '\n' ' ')" = "release: 3 release: 7 " ] && ok "release lines are sorted numerically" || bad "two releases: $OUT"
cat > "$T/stubs/claim2" <<'EOF'
#!/bin/bash
(IFS='|'; echo "$*") >> "$CLAIM_LOG"
[ "$2" = 7 ] && [ ! -e "$CLAIM_LOG.ok7" ] && { touch "$CLAIM_LOG.ok7"; exit 21; }
exit 0
EOF
chmod +x "$T/stubs/claim2"; export SYG_TASK_CLAIM_CMD=$T/stubs/claim2
yes_run "$id"
[ "$RC" = 1 ] && grep -q '^released 3$' "$J" && ! grep -q '^released 7$' "$J" && ok "a stop between two releases journals the first" || bad "h3 first (rc $RC): $OUT / $(cat "$J")"
yes_run "$id"
[ "$RC" = 0 ] && [ "$(grep -c '^release|3|' "$CLAIM_LOG")" = 1 ] && [ "$(grep -c '^release|7|' "$CLAIM_LOG")" = 2 ] \
  && ok "the resume releases 7 only, never 3 again" || bad "h3 resume (rc $RC): $OUT / $(cat "$CLAIM_LOG")"

# ---- i: trash failures ---------------------------------------------------------------------------------
mkcase i
dry; id=$(plan_id)
TRASH_RC=1 yes_run "$id"
steps=$(jkinds)
[ "$RC" = 1 ] && [ "$steps" = "planid archive clone archived verified released release-done " ] && [ -d "$D" ] && grep -qF 'trash command failed (exit 1)' <<<"$OUT" \
  && ok "a failing trash command stops resumable: release-done journaled, not trashed" || bad "i first (rc $RC, '$steps'): $OUT"
TRASH_KEEP=1 yes_run "$id"
[ "$RC" = 1 ] && grep -qF "trash command exited 0 but $D still exists" <<<"$OUT" && ! grep -q '^trashed' "$J" && ok "a trash command that leaves the clone is a stop" || bad "i keep (rc $RC): $OUT"
yes_run "$id"; [ "$RC" = 0 ] && [ ! -e "$D" ] && grep -qx trashed "$J".done-* && [ "$(nlines "$CLAIM_LOG")" = 1 ] && ok "a good trash command finishes the run; no second claim call" || bad "i good (rc $RC): $OUT"
mkcase i2   # refs moved after the archive: the trash step refuses
dry; id=$(plan_id)
TRASH_RC=1 yes_run "$id"
git -C "$D" commit -q --allow-empty -m late
yes_run "$id"; [ "$RC" = 1 ] && grep -qF 'refs moved since the archive: re-archive needed' <<<"$OUT" && [ -d "$D" ] && [ "$(nlines "$TRASH_LOG")" = 1 ] \
  && ok "refs that moved since the archive stop the trash step" || bad "i2 (rc $RC): $OUT"

# ---- t: work that appears after the archive stops the trash step ------------------------------------------
late() {  # late NAME SETUP-COMMAND CLEANUP-COMMAND WANT (@D@ = the clone): after a claim stop, SETUP makes new work; the rerun stops; CLEANUP lets it finish
  mkcase "$1"
  mkdir -p "$D/.claude/dispatch"; echo s > "$D/.claude/dispatch/s.md"
  dry; local id; id=$(plan_id); CLAIM_RC=21 yes_run "$id"
  eval "$2"
  yes_run "$id"
  [ "$RC" = 1 ] && grep -qF "unsaved work appeared since the archive: ${4//@D@/$D}" <<<"$OUT" && grep -qF 'commit/push or move it, then rerun --yes (or re-archive)' <<<"$OUT" \
    && [ ! -e "$TRASH_LOG" ] && [ -d "$D" ] && ok "late work ($1): the trash step stops, resumable, nothing trashed" || bad "late work $1 (rc $RC): $OUT"
  eval "$3"
  yes_run "$id"; [ "$RC" = 0 ] && [ ! -e "$D" ] && [ "$(nlines "$CLAIM_LOG")" = 2 ] && ok "late work ($1): once it is gone the rerun finishes" || bad "late work $1 rerun (rc $RC): $OUT"
}
late t1 'echo n > "$D/late.txt"' 'mv "$D/late.txt" "$C/late.txt"' "@D@ has untracked late.txt"
late t2 'echo n > "$D/.claude/dispatch/new.md"' 'mv "$D/.claude/dispatch/new.md" "$C/new.md"' "the ignored state changed"
late t3 'mkdir "$D/.claude/dispatch2"; echo n > "$D/.claude/dispatch2/n.md"; echo ".claude/dispatch2/" >> "$D/.git/info/exclude"' 'mv "$D/.claude/dispatch2" "$C/dispatch2"' "the ignored state set differs"
late t4 'echo q >> "$D/README"' 'git -C "$D" checkout -q -- README' "@D@ has uncommitted changes"
late t5 'echo q >> "$D/README"; git -C "$D" stash -q' 'git -C "$D" stash drop -q' "@D@ has 1 stashes"
# a git work tree git cannot read is refused, never read as empty
mkcase u1
git -C "$D" worktree add -q -b worktree-agent-u "$D/.claude/worktrees/u" 2>/dev/null
echo "gitdir: $C/nowhere" > "$D/.claude/worktrees/u/.git"
dry; refused "a worktree whose gitdir is gone (unreadable work tree)" "$D/.claude/worktrees/u is not a readable git work tree"

# ---- extra seam ---------------------------------------------------------------------------------------
mkcase x
export SYG_DRIVER_RETIRE_ARCHIVE_EXTRA_CMD=$T/stubs/extra EXTRA_LOG=$C/extra.log
dry; id=$(plan_id); EXTRA_STALE=1 EXTRA_RC=5 yes_run "$id"
[ "$RC" = 1 ] && grep -qF 'extra command failed (exit 5)' <<<"$OUT" && [ -d "$D" ] && ! grep -q '^archived' "$J" && ok "a failing archive extra command stops before 'archived'" || bad "extra fail (rc $RC): $OUT"
yes_run "$id"
[ "$RC" = 0 ] && [ "$(sed -n 1p "$EXTRA_LOG" | awk '{print $1}')" = widget-b ] && grep -q '/extra$' "$EXTRA_LOG" && grep -q 'extra/note.txt' "$AR/SHA256SUMS" \
  && ok "the extra command ran as <folder> <clone> <archive>/extra and its output is checksummed" || bad "extra resume (rc $RC): $OUT / $(cat "$EXTRA_LOG")"
# E: a partial extra/ left by the failed attempt is moved aside, so SHA256SUMS never covers it
[ ! -e "$AR/extra/stale.txt" ] && ! grep -q 'stale.txt' "$AR/SHA256SUMS" && [ -f "$(ls -d "$J".extra-stale-*/stale.txt 2>/dev/null | head -n 1)" ] \
  && grep -qF 'moved a partial extra/ from an earlier attempt to' <<<"$OUT" \
  && ok "a partial extra/ from an earlier attempt is moved aside, not archived" || bad "stale extra (ls: $(ls "$C/state" "$AR/extra" 2>&1)): $OUT"
unset SYG_DRIVER_RETIRE_ARCHIVE_EXTRA_CMD

# ---- j: --cancel --------------------------------------------------------------------------------------
mkcase j
dry; id=$(plan_id); CLAIM_RC=21 yes_run "$id"
run widget b --archive "$AR" --cancel
[ "$RC" = 0 ] && [ ! -e "$J" ] && ls "$J".cancelled-* >/dev/null 2>&1 && [ -d "$AR" ] && [ -d "$D" ] && grep -qF "$AR" <<<"$OUT" \
  && ok "--cancel before release moves the journal aside and leaves the archive" || bad "cancel (rc $RC): $OUT"
dry; refused "a leftover archive dir after a cancel, until the caller moves it" "archive $AR exists and is not an empty directory"
mkcase j2
dry; id=$(plan_id); TRASH_RC=1 yes_run "$id"
run widget b --archive "$AR" --cancel
[ "$RC" = 1 ] && grep -qF 'past the claim release: finish with --yes' <<<"$OUT" && [ -e "$J" ] && ok "--cancel after a release is refused" || bad "cancel after release (rc $RC): $OUT"
mkcase j3; run widget b --archive "$AR" --cancel; [ "$RC" = 1 ] && ok "--cancel with no journal exits 1" || bad "cancel, no journal (rc $RC): $OUT"

# ---- r: review round 1 -------------------------------------------------------------------------------
# H1: an untracked file is never dropped as "regenerable"; only an ignored path whose own last component matches is
mkcase r1; mkdir "$D/build"; echo n > "$D/build/notes.txt"; dry
refused "an untracked build/notes.txt: regenerable names only excuse ignored paths" "$D has untracked build/notes.txt"
mkcase r2; printf '*.db\n' >> "$D/.git/info/exclude"; mkdir -p "$D/backlog/build"; echo x > "$D/backlog/build/important.db"; dry
[ "$RC" = 0 ] && grep -qx 'state: backlog/build/important.db' <<<"$OUT" && ok "an ignored file listed under a build/ dir is archived, not dropped" || bad "ignored file under build/ (rc $RC): $OUT"
# H2: a dir under .claude/worktrees that is not a registered worktree is unsaved work
mkcase r3; mkdir -p "$D/.claude/worktrees/orphan"; echo w > "$D/.claude/worktrees/orphan/work.txt"; dry
refused "an unregistered dir under .claude/worktrees" "$D/.claude/worktrees/orphan under .claude/worktrees is not a registered worktree"
# M1: HEAD of every tree is snapshotted; the reflog check runs again before the trash
mkcase r4
git -C "$D" worktree add -q --detach "$D/.claude/worktrees/w" 2>/dev/null
echo '[core]' > "$D/.git/worktrees/w/config"
dry; id=$(plan_id); CLAIM_RC=21 yes_run "$id"
git -C "$D/.claude/worktrees/w" commit -q --allow-empty -m late
yes_run "$id"
[ "$RC" = 1 ] && grep -qF 'unsaved work appeared since the archive' <<<"$OUT" && [ ! -e "$TRASH_LOG" ] && [ -d "$D" ] \
  && ok "a commit on a worktree's detached HEAD after the archive stops the trash step" || bad "detached HEAD commit (rc $RC): $OUT"
gm=$(tar -tzf "$AR/git-meta.tar.gz" 2>&1); grep -qx 'worktrees/w/config' <<<"$gm" && ok "git-meta.tar.gz carries a linked worktree's admin config" || bad "git-meta worktree config: $gm"
mkcase r4b   # a detached HEAD moved to another commit already on a remote: nothing unsaved, but HEAD is not the archived one
git -C "$D" worktree add -q --detach "$D/.claude/worktrees/w" 2>/dev/null
dry; id=$(plan_id); CLAIM_RC=21 yes_run "$id"
git -C "$D/.claude/worktrees/w" checkout -q --detach origin/develop
yes_run "$id"
[ "$RC" = 1 ] && grep -qF 'HEAD moved since the archive' <<<"$OUT" && [ ! -e "$TRASH_LOG" ] && [ -d "$D" ] \
  && ok "a worktree HEAD moved to another remote commit after the archive stops the trash step" || bad "detached HEAD moved (rc $RC): $OUT"
mkcase r5
dry; id=$(plan_id); CLAIM_RC=21 yes_run "$id"
git -C "$D" commit -q --allow-empty -m lost; git -C "$D" reset -q --hard HEAD~1
yes_run "$id"
[ "$RC" = 1 ] && grep -qF 'unsaved work appeared since the archive: 1 reflog-only commits' <<<"$OUT" && [ ! -e "$TRASH_LOG" ] && [ -d "$D" ] \
  && ok "a reflog-only commit after the archive stops the trash step" || bad "late reflog-only (rc $RC): $OUT"
# M2: a trash command that moved the clone but exited 1: the rerun verifies the archive and finishes
cat > "$T/stubs/trashfail" <<'EOF2'
#!/bin/bash
echo "$*" >> "$TRASH_LOG"
mkdir -p "$TRASH_BIN" && mv -- "$1" "$TRASH_BIN/"
exit 1
EOF2
chmod +x "$T/stubs/trashfail"
mkcase r6
dry; id=$(plan_id); SYG_DRIVER_RETIRE_TRASH_CMD=$T/stubs/trashfail yes_run "$id"
[ "$RC" = 1 ] && [ ! -e "$D" ] && grep -qF 'trash command failed (exit 1)' <<<"$OUT" && ! grep -qx trashed "$J" || bad "r6 first run (rc $RC): $OUT"
yes_run "$id"
[ "$RC" = 0 ] && grep -qF 'driver-retire: done.' <<<"$OUT" && [ "$(nlines "$TRASH_LOG")" = 1 ] && [ "$(nlines "$CLAIM_LOG")" = 1 ] && [ ! -e "$J" ] && grep -qx trashed "$J".done-* \
  && ok "a clone already moved by a failing trash command: the rerun verifies, journals trashed and finishes" || bad "r6 rerun (rc $RC): $OUT"
# M3: a finished (or stale) journal never blocks the next lane cloned at the same path
mkcase r7
dry; id=$(plan_id); yes_run "$id"
git clone -q "$C/origin.git" "$D" 2>/dev/null
AR=$C/archive/widget-b2   # the new lane archives elsewhere: the first archive dir is not empty
dry; id2=$(plan_id)
[ "$RC" = 0 ] && [ "${#id2}" = 12 ] && ! grep -q '^journal:' <<<"$OUT" && ok "a lane cloned again at the same path dry-runs a fresh plan" || bad "re-cloned lane (rc $RC): $OUT"
cp -- "$J".done-* "$J"   # a stale journal that still says trashed
dry; [ "$RC" = 0 ] && [ -n "$(plan_id)" ] && ! grep -q '^journal:' <<<"$OUT" && [ -e "$J" ] && ok "a dry run beside a stale trashed journal plans afresh and writes nothing" || bad "stale journal dry (rc $RC): $OUT"
TRASH_BIN=$C/trashbin2 yes_run "$id2"
[ "$RC" = 0 ] && [ ! -e "$J" ] && [ "$(ls "$J".done-* | wc -l)" = 3 ] && ok "--yes moves the stale journal aside, runs the new lane and moves its journal aside too" || bad "stale journal run (rc $RC): $OUT / $(ls "$C/state")"
# M4: a resume names its archive; another --archive is refused
mkcase r8
dry; id=$(plan_id); CLAIM_RC=21 yes_run "$id"
[ "$(sed -n 2p "$J")" = "archive $AR" ] && ok "the journal's second line names the archive" || bad "journal line 2: $(cat "$J")"
run widget b --archive "$C/archive/other" --yes "$id"; refused "a resume whose --archive differs" "the journal's archive is $AR"
run widget b --archive "$C/archive/other"; refused "a dry run beside a journal with another --archive" "the journal's archive is $AR"
# M5: a scan or backlog read that cannot run is a refusal, never an empty result
mkdir -p "$T/stubs/pybad" "$T/stubs/pyempty"
printf '#!/bin/bash\nexit 1\n' > "$T/stubs/pybad/python3"; printf '#!/bin/bash\nexit 0\n' > "$T/stubs/pyempty/python3"
chmod +x "$T/stubs/pybad/python3" "$T/stubs/pyempty/python3"
mkcase r9; PATH=$T/stubs/pybad:$PATH dry
refused "a /proc scan whose python fails" "cannot scan /proc (exit 1)"
grep -qF "refuse: can't read the backlog at refs/remotes/origin/HEAD" <<<"$OUT" && ok "a backlog read whose python fails is refused" || bad "backlog python failure: $OUT"
mkcase r9b; PATH=$T/stubs/pyempty:$PATH dry; refused "a backlog read that prints nothing" "can't read the backlog at refs/remotes/origin/HEAD"
mkcase r9c
git clone -q "$C/origin.git" "$C/seed3" 2>/dev/null
( cd "$C/seed3" && git checkout -q --orphan nobl && git rm -rq -f . && echo x > f && git add f && git commit -q -m nobl && git push -q origin nobl )
dry --ref origin/nobl
[ "$RC" = 0 ] && grep -qx 'release: none (no backlog/tasks)' <<<"$OUT" && ok "a ref with no backlog/tasks stays 'none', not a refusal" || bad "no backlog dir (rc $RC): $OUT"
# M6: same size, same second, different content: the content sums catch it
late t6 'f=$D/.claude/dispatch/s.md; m=$(stat -c %Y "$f"); echo t > "$f"; touch -d "@$m" "$f"' 'echo s > "$f"; touch -d "@$m" "$f"' "the ignored state changed"
# L1, L4, L5: the usage text and the archive's git metadata
help=$("$DR" --help 2>&1)
grep -qi 'idempotent' <<<"$help" && ok "usage says the claim release must be idempotent" || bad "usage lacks idempotent"
grep -qF 'split on whitespace' <<<"$help" && grep -qF 'LFS' <<<"$help" && ok "usage says commands split on whitespace and that LFS/submodules are out of scope" || bad "usage lacks whitespace/LFS"
for k in SYG_DRIVER_RETIRE_TRASH_CMD SYG_DRIVER_RETIRE_ARCHIVE_EXTRA_CMD SYG_TASK_CLAIM_CMD; do
  krow=$(grep "^$k"$'\t' "$REPO/plugins/seyag/config/knobs.tsv") && grep -q 'whitespace' <<<"$krow" && ok "knob $k says it is split on whitespace" || bad "knob $k lacks the whitespace note"
done
# the happy-path archive of case e still sits in $AR of that case: re-run a fresh one
mkcase r10; dry; id=$(plan_id); grep -qx 'git meta: config hooks info' <<<"$OUT" && ok "the plan names the git metadata it archives" || bad "no git meta plan line: $OUT"
yes_run "$id"
gm=$(tar -tzf "$AR/git-meta.tar.gz" 2>&1)
grep -qx config <<<"$gm" && grep -q '^hooks/' <<<"$gm" && grep -q ' git-meta.tar.gz$' "$AR/SHA256SUMS" \
  && ok "git-meta.tar.gz holds .git/config and hooks/ and is checksummed" || bad "git-meta: $gm"
# L3: gh's page limit is reached: the absence of a PR cannot be proved
mkcase r11; big=""; for i in $(seq 1 500); do big="$big{\"headRefName\":\"zz$i\"},"; done
GH_JSON="[${big%,}]" dry; refused "500 open PRs (gh's limit)" "more than 500 open PRs: can't prove none is from this clone"
big=""; for i in $(seq 1 499); do big="$big{\"headRefName\":\"zz$i\"},"; done
GH_JSON="[${big%,}]" dry; [ "$RC" = 0 ] && ok "499 open PRs from other branches are fine" || bad "499 PRs (rc $RC): $OUT"
# L6: a glob character in an ignored name is never expanded
mkcase r12; mkdir -p "$C/glob/node_modules"; printf 'backlog/\\*\n' >> "$D/.git/info/exclude"; echo x > "$D/backlog/*"
OUT=$(cd "$C/glob" && "$DR" widget b --archive "$AR" 2>&1); RC=$?
[ "$RC" = 0 ] && grep -qx 'state: backlog/\*' <<<"$OUT" && ok "an ignored file named * is archived, its name never glob-expanded" || bad "glob name (rc $RC): $OUT"
# L7: the archived state list holds no entry twice and none nested under another
mkcase r13; printf '*.db\n' >> "$D/.git/info/exclude"; mkdir -p "$D/data/build"; echo x > "$D/data/build/important.db"
dry; id=$(plan_id); yes_run "$id"
[ "$RC" = 0 ] && [ "$(tr '\0' '\n' < "$AR/state.list")" = "data/" ] && [ -z "$(tar -tzf "$AR/state.tar.gz" | sort | uniq -d)" ] \
  && ok "state.list is deduped and pruned: data/ alone, each member archived once" || bad "state.list: $(tr '\0' '|' < "$AR/state.list") / $(tar -tzf "$AR/state.tar.gz" 2>&1)"
# L10: a second --yes or --cancel while another run holds the journal lock is refused
mkcase r14; mkdir -p "$C/state"; dry; id=$(plan_id)
( exec 9>>"$J.lock"; flock -n 9 && exec sleep 30 ) & lpid=$!
sleep 0.5
yes_run "$id"; refused "--yes while another run holds the lock" "another driver-retire run holds $J.lock"
untouched && ok "the refused --yes wrote nothing" || bad "--yes under lock wrote: $(ls "$C" "$C/state")"
run widget b --archive "$AR" --cancel; refused "--cancel while another run holds the lock" "another driver-retire run holds $J.lock"
kill "$lpid" 2>/dev/null; wait "$lpid" 2>/dev/null
yes_run "$id"; [ "$RC" = 0 ] && ok "once the lock is free --yes runs" || bad "after the lock (rc $RC): $OUT"

# ---- s: review round 2 -------------------------------------------------------------------------------
# 1: --cancel on a stale 'trashed' journal (the lane was cloned anew) just moves it aside
mkcase s1
dry; id=$(plan_id); yes_run "$id"
git clone -q "$C/origin.git" "$D" 2>/dev/null
cp -- "$J".done-* "$J"
run widget b --archive "$AR" --cancel
[ "$RC" = 0 ] && [ ! -e "$J" ] && ls "$J".cancelled-* >/dev/null 2>&1 && ! grep -qF 'past the claim release' <<<"$OUT" \
  && ok "--cancel on a stale trashed journal moves it aside as cancelled" || bad "cancel stale (rc $RC): $OUT"
# 2: archived, the clone gone, no release-done: --yes finishes the releases and closes the run
mkcase s2
dry; id=$(plan_id); CLAIM_RC=21 yes_run "$id"
mkdir -p "$C/away"; mv "$D" "$C/away/"
yes_run "$id"
[ "$RC" = 0 ] && grep -qF 'driver-retire: done.' <<<"$OUT" && [ "$(nlines "$CLAIM_LOG")" = 2 ] && [ ! -e "$TRASH_LOG" ] && [ ! -e "$J" ] && grep -qx trashed "$J".done-* \
  && ok "an archived run whose clone is gone finishes its releases, journals trashed and moves the journal aside" || bad "archived, clone gone (rc $RC): $OUT"
# 3: the journal knows which clone it started on
mkcase s3
dry; id=$(plan_id); CLAIM_RC=21 yes_run "$id"
[ "$(sed -n 3p "$J")" = "clone $(stat -c %d:%i "$D/.git")" ] && ok "the journal's third line is the clone's device:inode" || bad "journal line 3: $(cat "$J")"
dry; grep -qF "(steps: planid archived verified)" <<<"$OUT" && ok "jsteps hides the clone line" || bad "steps with the clone line: $OUT"
mv "$D" "$C/oldclone"; git clone -q "$C/origin.git" "$D" 2>/dev/null
WANT="$D is not the clone the journal started on (a new clone at the same path): --cancel before the first release, or past it move the journal aside by hand: $J"
yes_run "$id"; refused "a resume on a new clone at the same path" "$WANT"
[ -d "$D" ] && [ ! -e "$TRASH_LOG" ] && [ "$(nlines "$CLAIM_LOG")" = 1 ] && ok "the new clone was neither released against nor trashed" || bad "s3 side effects: $(cat "$CLAIM_LOG" 2>&1)"
dry; refused "a dry run on a new clone at the same path" "$WANT"
run widget b --archive "$AR" --cancel; [ "$RC" = 0 ] && ls "$J".cancelled-* >/dev/null 2>&1 && ok "--cancel still works before the release" || bad "cancel before release (rc $RC): $OUT"
mkcase s3b
dry; id=$(plan_id); TRASH_RC=1 yes_run "$id"
mv "$D" "$C/oldclone"; git clone -q "$C/origin.git" "$D" 2>/dev/null
yes_run "$id"; refused "a new clone after the release" "$D is not the clone the journal started on"
run widget b --archive "$AR" --cancel; [ "$RC" = 1 ] && grep -qF 'past the claim release' <<<"$OUT" && ok "--cancel past the release stays refused" || bad "cancel past release (rc $RC): $OUT"
# 4: children never inherit the lock fd (a stub that backgrounds a sleep must not keep the lock)
mkcase s4
for s in trash claim gh extra; do
  printf '#!/bin/bash\ncd /\nsleep 30 >/dev/null 2>&1 </dev/null &\necho $! >> "$BGPIDS"\nexec %s "$@"\n' "$T/stubs/$s" > "$T/stubs/bg-$s"; chmod +x "$T/stubs/bg-$s"
done
export BGPIDS=$C/bgpids EXTRA_LOG=$C/extra.log SYG_DRIVER_RETIRE_TRASH_CMD=$T/stubs/bg-trash SYG_TASK_CLAIM_CMD=$T/stubs/bg-claim \
  SYG_DRIVER_RETIRE_GH=$T/stubs/bg-gh SYG_DRIVER_RETIRE_ARCHIVE_EXTRA_CMD=$T/stubs/bg-extra
dry; id=$(plan_id); : > "$BGPIDS"
yes_run "$id"
held=""; for p in $(cat "$BGPIDS"); do for l in /proc/"$p"/fd/*; do [ "$(readlink "$l" 2>/dev/null)" = "$J.lock" ] && held="$held $p"; done; done
[ "$RC" = 0 ] && [ "$(wc -l < "$BGPIDS")" -ge 4 ] && ok "the run with four backgrounding stubs finished (the stubs did run)" || bad "s4 run (rc $RC, pids $(wc -l < "$BGPIDS")): $OUT"
[ -z "$held" ] && flock -n "$J.lock" true && ok "no child holds the journal lock once the run is over" || bad "lock held by:$held"
xargs -r kill < "$BGPIDS" 2>/dev/null; unset BGPIDS SYG_DRIVER_RETIRE_ARCHIVE_EXTRA_CMD
# 5: a parser or scan that exits 0 and prints nothing proves nothing
mkcase s5; GH_JSON='[{"headRefName":"main"}]' PATH=$T/stubs/pyempty:$PATH dry
refused "gh output no parser could read heads from" "gh failed: unparseable output"
refused "a /proc scan without its end marker" "cannot scan /proc (no end marker)"
# 6: dotted ids stay strings, an id: that is missing falls back to the file name
mkcase s6
git clone -q "$C/origin.git" "$C/seed4" 2>/dev/null
( cd "$C/seed4" && task 12.1 "In Progress" "Widget B" > "backlog/tasks/task-12.1 - sub.md" \
  && printf -- '---\ntitle: No id\nstatus: In Progress\nassignee:\n  - Widget B\n---\n' > "backlog/tasks/task-15 - fifteen.md" \
  && git add -A && git commit -q -m t && git push -q origin main )
git -C "$D" branch t-12.1; git -C "$D" branch t-12x1; git -C "$D" branch t-15-a
dry; id=$(plan_id)
[ "$(grep '^release: ' <<<"$OUT" | tr '\n' ' ')" = "release: 7 release: 12.1 release: 15 " ] && ok "releases 12.1 (dotted) and 15 (id from the file name) are listed, version-sorted" || bad "dotted ids: $OUT"
yes_run "$id"
grep -qF 'release|12.1|--lane|Widget B|--note|driver-retire: archive '"$AR"'; branches: t-12.1' "$CLAIM_LOG" \
  && grep -qF 'release|15|--lane|Widget B|--note|driver-retire: archive '"$AR"'; branches: t-15-a' "$CLAIM_LOG" \
  && ok "the release note's branch match escapes the dot (t-12x1 is not 12.1's)" || bad "dotted release: $(cat "$CLAIM_LOG" 2>&1)"
# 7: a missing plan.txt is a stop, not an empty release list
mkcase s7
dry; id=$(plan_id); CLAIM_RC=21 yes_run "$id"
mv "$AR/plan.txt" "$C/plan.bak"; grep -v '  plan.txt$' "$AR/SHA256SUMS" > "$C/sums.new"; cp -- "$C/sums.new" "$AR/SHA256SUMS"
yes_run "$id"
[ "$RC" = 1 ] && grep -qF "no plan.txt in $AR" <<<"$OUT" && [ -d "$D" ] && [ "$(nlines "$CLAIM_LOG")" = 1 ] && [ ! -e "$TRASH_LOG" ] \
  && ok "a missing plan.txt stops the releases; nothing is trashed" || bad "missing plan.txt (rc $RC): $OUT"
# 8: state changing while the tar runs
mkdir -p "$T/stubs/tarmut"
cat > "$T/stubs/tarmut/tar" <<'EOF2'
#!/bin/bash
"$REAL_TAR" "$@"; rc=$?
case " $* " in *state.tar.gz*) if [ -n "${TAR_MUT:-}" ] && [ ! -e "$TAR_MUT_DONE" ]; then echo changed > "$TAR_MUT"; : > "$TAR_MUT_DONE"; fi ;; esac
exit $rc
EOF2
chmod +x "$T/stubs/tarmut/tar"; export REAL_TAR=/usr/bin/tar
mkcase s8
mkdir -p "$D/.claude/dispatch"; echo s > "$D/.claude/dispatch/s.md"
dry; id=$(plan_id)
TAR_MUT=$D/.claude/dispatch/s.md TAR_MUT_DONE=$C/tarmut.done PATH=$T/stubs/tarmut:$PATH yes_run "$id"
[ "$RC" = 1 ] && grep -qF 'the ignored state changed while archiving: rerun --yes' <<<"$OUT" && ! grep -qx archived "$J" && [ -d "$D" ] && [ ! -e "$CLAIM_LOG" ] \
  && ok "a file changed while the state tar ran stops the archive before 'archived'" || bad "state changed while archiving (rc $RC): $OUT"
yes_run "$id"; [ "$RC" = 0 ] && ok "the rerun archives the new state and finishes" || bad "s8 rerun (rc $RC): $OUT"
# 9: the same state with another directory order is the same state
mkcase s9
mkdir -p "$D/.claude/dispatch"; for f in a b c d; do echo "$f" > "$D/.claude/dispatch/$f.md"; done
dry; id=$(plan_id); CLAIM_RC=21 yes_run "$id"
f=$D/.claude/dispatch/a.md; cp -p -- "$f" "$C/a.tmp"; mv -f -- "$C/a.tmp" "$f"   # same bytes, same mtime: only the directory order may move
yes_run "$id"
[ "$RC" = 0 ] && [ ! -e "$D" ] && ok "a directory whose entry order changed since the archive still compares equal" || bad "directory order (rc $RC): $OUT"
# 10: a find that fails while expanding a wholly ignored .claude/ is a refusal, not a short state set
mkdir -p "$T/stubs/findfail"
printf '#!/bin/bash\ncase "${1:-}" in */.claude) exit 1 ;; esac\nexec /usr/bin/find "$@"\n' > "$T/stubs/findfail/find"; chmod +x "$T/stubs/findfail/find"
mkcase s10; echo '.claude/' >> "$D/.git/info/exclude"; mkdir -p "$D/.claude/dispatch"; echo s > "$D/.claude/dispatch/s.md"
PATH=$T/stubs/findfail:$PATH dry; refused "a failing find while expanding an ignored .claude/" "can't list $D/.claude"
# 11: the main tree's config.worktree is archived with the git metadata
mkcase s11; printf '[core]\n\tbare = false\n' > "$D/.git/config.worktree"
dry; id=$(plan_id); yes_run "$id"; gm=$(tar -tzf "$AR/git-meta.tar.gz" 2>&1)
grep -qx config.worktree <<<"$gm" && ok "git-meta.tar.gz carries the main tree's config.worktree" || bad "config.worktree: $gm"
# 13: a 'trashed' journal and no clone: the dry run reports it, --yes moves the journal aside (the archive named is the journal's)
mkcase s12
dry; id=$(plan_id); yes_run "$id"; cp -- "$J".done-* "$J"
run widget b --archive "$C/archive/other"
[ "$RC" = 0 ] && grep -qF "journal: $J (steps: planid archived verified released 7 release-done trashed)" <<<"$OUT" && grep -qF "done. Archive $AR." <<<"$OUT" && [ -e "$J" ] \
  && ok "a trashed journal with the clone gone: the dry run reports done and leaves the journal" || bad "trashed journal dry run (rc $RC): $OUT"
run widget b --archive "$C/archive/other" --yes "$id"
[ "$RC" = 0 ] && grep -qF "done. Archive $AR." <<<"$OUT" && [ ! -e "$J" ] && [ "$(ls "$J".done-* | wc -l)" = 2 ] \
  && ok "--yes on it moves the journal aside and prints done" || bad "trashed journal --yes (rc $RC): $OUT"

# ---- t306: "on a remote" means a branch tip the remote has NOW; the #502 lows ------------------------------
# lanex_make: a branch lanex holding one unique commit, pushed (with tracking) to origin, then HEAD back on main
lanex_make() {
  git -C "$D" checkout -q -b lanex; echo lx > "$D/lanex.txt"; git -C "$D" add lanex.txt; git -C "$D" commit -q -m lanex
  git -C "$D" push -q -u origin lanex 2>/dev/null; git -C "$D" checkout -q main
}
tracking() { git -C "$D" rev-parse -q --verify "refs/remotes/$1" >/dev/null; }
# A1: a branch pushed and then deleted on the remote is on no remote, whatever the clone's tracking ref says
mkcase t306a; lanex_make; git -C "$D" config fetch.prune true   # a user's prune default must not reach the dry run
git -C "$C/origin.git" update-ref -d refs/heads/lanex
tracking origin/lanex && ok "A1 setup: the clone still has its tracking ref of the deleted branch" || bad "A1 setup: no refs/remotes/origin/lanex"
dry; refused "a branch pushed and deleted on the remote (TASK-306)" "branch lanex has 1 commits on no remote"
tracking origin/lanex && ok "the dry run never prunes the clone's tracking refs" || bad "tracking ref pruned by the dry run: $OUT"
# A2: the clone's own fetch failing is its own refusal
mkcase t306b; git -C "$D" remote set-url origin "$C/nope.git"
dry; refused "a failed fetch in the clone" "fetch failed in the clone (remote origin)"
! grep -qF 'fetch failed in base' <<<"$OUT" && ok "the clone's fetch failure is not reported as the base's" || bad "A2 base text: $OUT"
# A3: a second remote counts, and its deleted branches too
mkcase t306c; git init -q --bare -b main "$C/mirror.git"; git -C "$D" remote add mirror "$C/mirror.git"
git -C "$D" checkout -q -b mx; echo mx > "$D/mx.txt"; git -C "$D" add mx.txt; git -C "$D" commit -q -m mx
git -C "$D" push -q -u mirror mx 2>/dev/null; git -C "$D" checkout -q main
git -C "$C/mirror.git" update-ref -d refs/heads/mx
dry; refused "a branch pushed to a second remote and deleted there" "branch mx has 1 commits on no remote"
mkcase t306c2; git init -q --bare -b main "$C/mirror.git"; git -C "$D" remote add mirror "$C/mirror.git"
git -C "$D" checkout -q -b mx; echo mx > "$D/mx.txt"; git -C "$D" add mx.txt; git -C "$D" commit -q -m mx
git -C "$D" push -q -u mirror mx 2>/dev/null; git -C "$D" push -q mirror main 2>/dev/null; git -C "$D" checkout -q main
dry; [ "$RC" = 0 ] && ! grep -q 'mx has' <<<"$OUT" && grep -qx 'listed: mx (pushed, no open PR)' <<<"$OUT" \
  && ok "a branch live on a second remote is listed as pushed, not refused" || bad "second remote live (rc $RC): $OUT"
# A4: an upstream that is gone from the remote is listed as such, not as pushed
mkcase t306d; git -C "$D" branch gone1; git -C "$D" push -q -u origin gone1 2>/dev/null
git -C "$C/origin.git" update-ref -d refs/heads/gone1
dry; [ "$RC" = 0 ] && grep -qx 'listed: gone1 (its upstream origin/gone1 is gone from the remote)' <<<"$OUT" && ! grep -q 'gone1 (pushed' <<<"$OUT" \
  && ok "a branch whose upstream the remote dropped is listed as gone, not as pushed" || bad "gone upstream listing (rc $RC): $OUT"
# A5: a tag whose commit only a deleted branch held
mkcase t306e; lanex_make; git -C "$D" tag t1 lanex; git -C "$D" branch -D -q lanex
git -C "$C/origin.git" update-ref -d refs/heads/lanex
dry; refused "a tag on a commit only a deleted remote branch held" "tags on no remote: t1"
# B: the state sums taken after the tar fail: a stop that names the checksum, not a changed state
cat > "$T/stubs/sums2" <<'EOF2'
#!/bin/bash
case " $* " in *dispatch/s.md*) [ ! -e "$SUMS_SEEN" ] || exit 1; : > "$SUMS_SEEN" ;; esac
exec /usr/bin/sha256sum "$@"
EOF2
mkdir -p "$T/stubs/sums2d"; mv "$T/stubs/sums2" "$T/stubs/sums2d/sha256sum"; chmod +x "$T/stubs/sums2d/sha256sum"
mkcase t306f; mkdir -p "$D/.claude/dispatch"; echo s > "$D/.claude/dispatch/s.md"
dry; id=$(plan_id)
SUMS_SEEN=$C/sums.seen PATH=$T/stubs/sums2d:$PATH yes_run "$id"
[ "$RC" = 1 ] && grep -qF "can't checksum the state set after the tar" <<<"$OUT" && ! grep -qx archived "$J" && [ -d "$D" ] \
  && ok "a state checksum that fails after the tar is its own stop, before 'archived'" || bad "state_sums after the tar (rc $RC): $OUT"
# C: a linked worktree inside the clone but outside .claude/worktrees is refused by name
mkcase t306g; git -C "$D" worktree add -q -b inwt "$D/wt" 2>/dev/null
dry; refused "a linked worktree inside the clone outside .claude/worktrees" "worktree $D/wt lies inside the clone outside .claude/worktrees: git worktree move it there, or remove it first"
mkcase t306g2; git -C "$D" worktree add -q -b inwt "$D/wt" 2>/dev/null; echo '/wt/' >> "$D/.git/info/exclude"
dry; refused "the same worktree with its dir ignored" "worktree $D/wt lies inside the clone outside .claude/worktrees: git worktree move it there, or remove it first"
# D1: a file name holding the old delimiter byte is one state entry
mkcase t306h; echo '/ctl*' >> "$D/.git/info/exclude"; echo s > "$D/ctl"$'\x01'x
dry; [ "$RC" = 0 ] && grep -qxF "state: ctl"$'\x01'"x" <<<"$OUT" && [ "$(grep -c '^state: ' <<<"$OUT")" = 1 ] \
  && ok "an ignored name holding \\x01 is one state entry, not split" || bad "x01 name (rc $RC): $OUT"
# D2: a newline in an ignored path would corrupt the line-based plan: refused
mkcase t306i; echo '/nl*' >> "$D/.git/info/exclude"; echo s > "$D/nl"$'\n'x
dry; refused "an ignored path with a newline in its name" "$D has an ignored path with a newline in its name (rename it: the plan is line-based)"
# D3: a task file whose name holds a newline: the backlog read stops with exit 8
mkcase t306j
git clone -q "$C/origin.git" "$C/seed5" 2>/dev/null
( cd "$C/seed5" && task 5 "To Do" "Widget B" > "backlog/tasks/task-5"$'\n'" - nl.md" && git add -A && git commit -q -m nl && git push -q origin main )
dry; refused "a task file name with a newline" "can't read the backlog at refs/remotes/origin/HEAD (exit 8)"
# usage text
help=$("$DR" --help 2>&1)
grep -qF "never prunes" <<<"$help" && grep -qF "Linked worktrees must live under the clone's .claude/worktrees." <<<"$help" && ! grep -qF 'It writes nothing.' <<<"$help" \
  && ok "usage says what the dry run writes and where linked worktrees must live" || bad "usage (t306): $help"

# ---- l: the bin never deletes ---------------------------------------------------------------------------
# Forbidden: rm, rmdir, git worktree remove, branch -d/-D, unlink, shred, find -delete, git clean, git reset.
FORBID='(^|[^[:alnum:]_./-])(rm|rmdir|unlink|shred)([[:space:]]|$)|git[[:space:]]+worktree[[:space:]]+remove|branch[[:space:]]+-[dD]|find[[:space:]].*-delete|git[[:space:]]+(clean|reset)'
hits=$(grep -nE "$FORBID" "$DR" || true)
[ -z "$hits" ] && ok "driver-retire holds no delete command" || bad "forbidden text in the bin: $hits"
grep -qE "$FORBID" "$REPO/tests/driver-clone.probe.sh" && grep -qE "$FORBID" "$REPO/plugins/seyag/bin/driver-clone" \
  && ok "positive control: the same pattern matches rm -rf in driver-clone and its probe" || bad "positive control: the forbidden-pattern grep misses driver-clone's rm -rf"
! grep -q 'mktemp' "$DR" && ok "the bin makes no temp files" || bad "mktemp in the bin"

echo "driver-retire probe: $pass passed, $fail failed ($((SECONDS - start)) s)"
[ "$fail" = 0 ]
