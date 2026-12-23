#!/bin/bash
# Hermetic probe for plugins/seyag/bin/driver-retire: the review round 1 cases. This file holds block r;
# the fixture and helpers (late() included) live in tests/driver-retire-fixture.sh. The other blocks live
# in driver-retire.probe.sh, driver-retire-resume.probe.sh and driver-retire-remote.probe.sh.
# Usage: tests/driver-retire-review.probe.sh   (from anywhere)

REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/driver-retire-fixture.sh
. "$REPO_TESTS/driver-retire-fixture.sh" || { echo "FAIL: cannot source tests/driver-retire-fixture.sh"; exit 1; }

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
[ "$(sed -n 2p "$J")" = "archive $AR" ] && ok "the journal's second line names the archive" || bad "journal line 2 (rc $RC): $OUT / $(cat "$J" 2>&1)"
run widget b --archive "$C/archive/other" --yes "$id"; refused "a resume whose --archive differs" "the journal's archive is $AR"
run widget b --archive "$C/archive/other"; refused "a dry run beside a journal with another --archive" "the journal's archive is $AR"
# M5: a scan or backlog read that cannot run is a refusal, never an empty result
mkdir -p "$T/stubs/pybad" "$T/stubs/pyempty"
printf '#!/bin/bash\nexit 1\n' > "$T/stubs/pybad/python3"; printf '#!/bin/bash\nexit 0\n' > "$T/stubs/pyempty/python3"
chmod +x "$T/stubs/pybad/python3" "$T/stubs/pyempty/python3"
# the stubbed python3 also feeds the backlog read, so this case shows two refusals
mkcase r9; PATH=$T/stubs/pybad:$PATH dry
refused "a /proc scan whose python fails" "cannot scan /proc (exit 1)"
grep -qF "refuse: can't read the backlog at refs/remotes/origin/HEAD" <<<"$OUT" && ok "a backlog read whose python fails is refused" || bad "backlog python failure: $OUT"
mkcase r9b; PATH=$T/stubs/pyempty:$PATH dry; refused "a backlog read that prints nothing" "can't read the backlog at refs/remotes/origin/HEAD"
mkcase r9c
git clone -q "$C/origin.git" "$C/seed3" 2>/dev/null
( cd "$C/seed3" && git checkout -q --orphan nobl && git rm -rq -f . && echo x > f && git add f && git commit -q -m nobl && git push -q origin nobl )
dry --ref origin/nobl
[ "$RC" = 0 ] && grep -qx 'release: none (no backlog/tasks)' <<<"$OUT" && ok "a ref with no backlog/tasks stays 'none', not a refusal" || bad "no backlog dir (rc $RC): $OUT"
# M5b: a lost or misaligned sentinel is distinguishable from a real python exit status
mkdir -p "$T/stubs/pymisaligned" "$T/stubs/pyexit7"
cat > "$T/stubs/pymisaligned/python3" <<'EOF2'
#!/bin/bash
printf 'orphan\0'
exit 0
EOF2
printf '#!/bin/bash\nexit 7\n' > "$T/stubs/pyexit7/python3"
chmod +x "$T/stubs/pymisaligned/python3" "$T/stubs/pyexit7/python3"
mkcase r9d; PATH=$T/stubs/pymisaligned:$PATH dry
refused "a /proc scan with misaligned output (no end marker)" "cannot scan /proc (no end marker)"
mkcase r9e; PATH=$T/stubs/pyexit7:$PATH dry
refused "a /proc scan whose python exits 7" "cannot scan /proc (exit 7)"
mkcase r9f; mkdir -p "$C/plug"; cp -a "$REPO/plugins/seyag/bin" "$REPO/plugins/seyag/hooks" "$C/plug/"
DR=$C/plug/bin/driver-retire dry
refused "a driver-retire copy with no lib/ (no scan helper)" "cannot scan /proc (no scan helper)"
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
mkcase r10; dry; id=$(plan_id); grep -qx 'git meta: config hooks info' <<<"$OUT" && ok "the plan names the git metadata it archives" || bad "no git meta plan line (rc $RC): $OUT"
yes_run "$id"
gm=$(tar -tzf "$AR/git-meta.tar.gz" 2>&1)
[ "$RC" = 0 ] && grep -qx config <<<"$gm" && grep -q '^hooks/' <<<"$gm" && grep -q ' git-meta.tar.gz$' "$AR/SHA256SUMS" \
  && ok "git-meta.tar.gz holds .git/config and hooks/ and is checksummed" || bad "git-meta (rc $RC): $OUT / $gm"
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
  && ok "state.list is deduped and pruned: data/ alone, each member archived once" || bad "state.list (rc $RC): $OUT / $(tr '\0' '|' < "$AR/state.list" 2>&1) / $(tar -tzf "$AR/state.tar.gz" 2>&1)"
# TASK-356: an ignored file literally named '0' is never stripped by nul_list's \00\0 exit sentinel
mkcase r13b; printf '0\n' >> "$D/.git/info/exclude"; echo z > "$D/0"
dry; id=$(plan_id)
[ "$RC" = 0 ] && grep -qx 'state: 0' <<<"$OUT" \
  && ok "an ignored file named 0 is listed in the plan (not stripped by nul_list sentinel)" || bad "file named 0 dry (rc $RC): $OUT"
yes_run "$id"
st=$(tar -tzf "$AR/state.tar.gz" 2>&1)
[ "$RC" = 0 ] && [ "$(tr '\0' '\n' < "$AR/state.list" 2>&1)" = "0" ] && grep -qx '0' <<<"$st" \
  && ok "an ignored file named 0 is archived in state.list and state.tar.gz" || bad "file named 0 archive (rc $RC): $OUT / $(tr '\0' '|' < "$AR/state.list" 2>&1) / $st"
# TASK-356: a failing find on .claude/worktrees propagates its exit code via nul_list
mkdir -p "$T/stubs/wtfindfail"
printf '#!/bin/bash\ncase "${1:-}" in */.claude/worktrees) exit 3 ;; esac\nexec /usr/bin/find "$@"\n' > "$T/stubs/wtfindfail/find"
chmod +x "$T/stubs/wtfindfail/find"
mkcase r13c; mkdir -p "$D/.claude/worktrees"
PATH=$T/stubs/wtfindfail:$PATH dry
refused "a failing find on .claude/worktrees" "can't list $D/.claude/worktrees (exit 3)"
# L10: a second --yes or --cancel while another run holds the journal lock is refused
mkcase r14; mkdir -p "$C/state"; dry; id=$(plan_id)
( exec 9>>"$J.lock"; flock -n 9 && exec sleep 30 ) & lpid=$!
wait_exec "$lpid"
yes_run "$id"; refused "--yes while another run holds the lock" "another driver-retire run holds $J.lock"
untouched && ok "the refused --yes wrote nothing" || bad "--yes under lock wrote: $(ls "$C" "$C/state")"
run widget b --archive "$AR" --cancel; refused "--cancel while another run holds the lock" "another driver-retire run holds $J.lock"
kill "$lpid" 2>/dev/null; wait "$lpid" 2>/dev/null
yes_run "$id"; [ "$RC" = 0 ] && ok "once the lock is free --yes runs" || bad "after the lock (rc $RC): $OUT"

echo "driver-retire-review probe: $pass passed, $fail failed ($((SECONDS - start)) s)"
[ "$fail" = 0 ]
