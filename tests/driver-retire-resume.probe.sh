#!/bin/bash
# Hermetic probe for plugins/seyag/bin/driver-retire: resume, trash failures, late work after the archive,
# the archive-extra seam and --cancel. This file holds blocks h, i, t, extra, j; the fixture and helpers
# (late() included) live in tests/driver-retire-fixture.sh. The other blocks live in
# driver-retire.probe.sh, driver-retire-review.probe.sh and driver-retire-remote.probe.sh.
# Usage: tests/driver-retire-resume.probe.sh   (from anywhere)

REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/driver-retire-fixture.sh
. "$REPO_TESTS/driver-retire-fixture.sh" || { echo "FAIL: cannot source tests/driver-retire-fixture.sh"; exit 1; }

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

echo "driver-retire-resume probe: $pass passed, $fail failed ($((SECONDS - start)) s)"
[ "$fail" = 0 ]
