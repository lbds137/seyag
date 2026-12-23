#!/bin/bash
# Hermetic probe for plugins/seyag/bin/driver-retire, the spin-down twin of driver-clone: it plans
# (dry run, a plan id over the plan text), refuses on any unsaved work (dirty, untracked, stash,
# commits on no remote, reflog-only commits, open PRs, live processes, worktrees outside the clone),
# archives refs, state and the role file with checksums, releases the lane's In Progress claims
# through SYG_TASK_CLAIM_CMD, and moves the clone away only through SYG_DRIVER_RETIRE_TRASH_CMD. It
# never deletes anything itself. Every step is journaled, so a stop is resumable.
# One fixture (bare origin, base clone, lane clone, backlog on origin) is copied per case. The trash
# command, the claim command and gh are stubs. No network.
# This file holds blocks a, a2, b, c, d, e, f, g. The other blocks live in driver-retire-resume.probe.sh
# (h, i, t, extra, j), driver-retire-review.probe.sh (r) and driver-retire-remote.probe.sh (s, t306, l);
# the fixture and helpers live in tests/driver-retire-fixture.sh.
# Usage: tests/driver-retire.probe.sh   (from anywhere)

REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/driver-retire-fixture.sh
. "$REPO_TESTS/driver-retire-fixture.sh" || { echo "FAIL: cannot source tests/driver-retire-fixture.sh"; exit 1; }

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
# exec: the tool is then the only process inside the clone, and the R3 scan must not count it
mkcase b2; OUT=$(cd "$D" && exec "$DR" widget b --archive "$AR" 2>&1); RC=$?; refused "a caller running inside the clone (R2)" "the caller runs inside $D"
[ "$(grep -c '^refuse: ' <<<"$OUT")" = 1 ] && ok "that is the only refuse line: the tool does not count itself (R3)" || bad "b2 more refusals: $OUT"
mkcase b2b; OUT=$(CLAUDE_PROJECT_DIR="$D/sub" "$DR" widget b --archive "$AR" 2>&1); RC=$?; refused "CLAUDE_PROJECT_DIR inside the clone (R2)" "the caller runs inside $D"
mkcase b3
git -C "$D" worktree add -q -b worktree-agent-x "$D/.claude/worktrees/x" 2>/dev/null
( cd "$D/.claude/worktrees/x" && exec sleep 30 ) & spid=$!
wait_exec "$spid"
dry; kill "$spid" 2>/dev/null; wait "$spid" 2>/dev/null
refused "a live process with its cwd in a worktree (R3)" "pid $spid has its cwd in"
# R3 by what a process runs or names, not only its cwd; every process starts with its cwd at $T
mkcase b3a
mkdir -p "$D/__pycache__" && cp "$(type -P bash)" "$D/__pycache__/sh"
(cd "$T" && exec -a waiter "$D/__pycache__/sh" -c 'trap "kill \$!" TERM EXIT; sleep 300 & wait') & wpid=$!
wait_exec "$wpid"
dry; kill "$wpid" 2>/dev/null; wait "$wpid" 2>/dev/null
refused "a process running a program inside the clone (R3)" "pid $wpid runs a program inside $D"
[ "$(grep -c '^refuse: ' <<<"$OUT")" = 1 ] && ok "that is the only refuse line: the cache copy is ignored" || bad "b3a more refusals: $OUT"
mkcase b3b
(cd "$T" && exec bash -c 'trap "kill \$!" TERM EXIT; sleep 300 & wait' "$D/x") & wpid=$!
wait_exec "$wpid"
dry; kill "$wpid" 2>/dev/null; wait "$wpid" 2>/dev/null
refused "a process naming a path inside the clone in its arguments (R3)" "pid $wpid names a path inside $D in its arguments"
[ "$(grep -c '^refuse: ' <<<"$OUT")" = 1 ] && ok "that is the only refuse line" || bad "b3b more refusals: $OUT"
mkcase b3c
(cd "$T" && exec bash -c 'trap "kill \$!" TERM EXIT; sleep 300 & wait' "$D-2/x") & wpid=$!
wait_exec "$wpid"
dry; kill "$wpid" 2>/dev/null; wait "$wpid" 2>/dev/null
[ "$RC" = 0 ] && ok "a sibling name ($D-2/x) in an argument is not inside the clone" || bad "b3c sibling argument (rc $RC): $OUT"
mkcase b3d
bash -c '"$1" widget b --archive "$2" >/dev/null 2>&1; echo "$?" > "$3"' parent "$DR" "$AR" "$C/b3d.rc" "$D"
[ "$(cat "$C/b3d.rc" 2>/dev/null)" = 0 ] && ok "a tool started from a parent bash that has the clone as an argument exits 0" || bad "b3d parent argument (rc $(cat "$C/b3d.rc" 2>/dev/null))"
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

# Under tr_TR the ranges [a-z] and [A-Za-z] leave out i and I: a LANE and a REPO with an i must pass the name checks.
# The empty projects dir means the run stops at the later "no lane clone" refusal, not at the name checks.
# shellcheck source=tests/tr-locale.sh
. "$REPO_TESTS/tr-locale.sh"
if syg_tr_locale "$T/trloc"; then
  mkdir -p "$T/tr-empty"
  OUT=$(env "${SYG_TR_ENV[@]}" SYG_DRIVER_CLONE_PROJECTS="$T/tr-empty" "$DR" kit-hub bi --archive "$T/tr-arch" 2>&1); RC=$?
  if [ "$RC" != 0 ] && grep -qF 'no lane clone at' <<<"$OUT" \
    && ! grep -qE 'must be lowercase letters|must be a folder name' <<<"$OUT"; then
    ok "tr_TR: LANE bi and REPO kit-hub pass the name validation"
  else
    bad "tr_TR: name validation (rc $RC): $OUT"
  fi
elif syg_tr_required; then
  bad "tr_TR: no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the Turkish-locale rows"
else
  echo "skip: tr_TR: no tr_TR locale on this host"
fi

echo "driver-retire probe: $pass passed, $fail failed ($((SECONDS - start)) s)"
[ "$fail" = 0 ]
