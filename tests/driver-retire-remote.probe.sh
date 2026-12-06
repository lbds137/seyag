#!/bin/bash
# Hermetic probe for plugins/seyag/bin/driver-retire: the review round 2 cases, "on a remote" judged against
# the branch tips a remote holds now (TASK-306) with the #502 and #505 lows, and the never-deletes check.
# This file holds blocks s, t306, l; the fixture and helpers live in tests/driver-retire-fixture.sh. The
# other blocks live in driver-retire.probe.sh, driver-retire-resume.probe.sh and driver-retire-review.probe.sh.
# Usage: tests/driver-retire-remote.probe.sh   (from anywhere)

REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/driver-retire-fixture.sh
. "$REPO_TESTS/driver-retire-fixture.sh" || { echo "FAIL: cannot source tests/driver-retire-fixture.sh"; exit 1; }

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
# the pyempty stub (block r writes it too, in driver-retire-review.probe.sh): a python3 that exits 0 and prints nothing
mkdir -p "$T/stubs/pyempty"; printf '#!/bin/bash\nexit 0\n' > "$T/stubs/pyempty/python3"; chmod +x "$T/stubs/pyempty/python3"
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
dry; refused "a failed fetch in the clone" "fetch failed in the clone (remote origin): "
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
dry; [ "$RC" = 0 ] && grep -qx 'listed: gone1 (its upstream origin/gone1 is not on the remote: gone or never pushed)' <<<"$OUT" && ! grep -q 'gone1 (pushed' <<<"$OUT" \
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

# ---- t505: the #505 lows: the git floor, ls-remote and per-tag walk failures, fetch stderr ----------------
# gitw: a git that fails or fakes one call (GITW_MODE) and hands every other call to the real git, by the
# absolute path resolved here, before any PATH change. Only a dry run sees it (PATH=... dry), never the setup.
REAL_GIT=$(command -v git); export REAL_GIT
mkdir -p "$T/stubs/gitw"
cat > "$T/stubs/gitw/git" <<'EOF2'
#!/bin/bash
case "${GITW_MODE:-}: $* " in
  "version: version ") echo "git version ${GITW_VERSION:-2.41.0}"; exit 0 ;;
  lsfail:*" ls-remote "*) echo "fatal: ls-remote boom" >&2; exit 128 ;;
  lsextra:*" ls-remote "*) "$REAL_GIT" "$@"; rc=$?; printf '%s\trefs/heads/ghost\n' 1111111111111111111111111111111111111111; exit $rc ;;
  tagfail:*" rev-list -n 1 refs/tags/"*) exit 1 ;;
  fetchfail:*"followRemoteHEAD=never"*" fetch "*) printf "fatal: first line\nfatal: unable to access 'https://u:tok3n@x@example.invalid/r/?k=tok3n': the last line\nhint: and the repository exists.\n\n" >&2; exit 128 ;;
  basefetchfail:*" fetch -q --no-auto-maintenance origin "*) printf "fatal: unable to access 'https://u:tok3n@x@example.invalid/r/?k=tok3n': base fetch boom\nhint: trailing hint\n\n" >&2; exit 128 ;;
  statusfail:*" status --porcelain=v1 -z --untracked-files=no "*) echo "fatal: status boom" >&2; exit 128 ;;
esac
exec "$REAL_GIT" "$@"
EOF2
chmod +x "$T/stubs/gitw/git"
# G1: ls-remote failing after a fetch that worked
mkcase t505a; GITW_MODE=lsfail PATH=$T/stubs/gitw:$PATH dry
refused "an ls-remote that fails after a good fetch (#505)" "can't list the branches of remote origin"
# G2: ls-remote lists a tip the clone lacks (the remote moved, or remote.origin.fetch does not cover refs/heads/*)
mkcase t505b; GITW_MODE=lsextra PATH=$T/stubs/gitw:$PATH dry
refused "an ls-remote tip the clone lacks: moved, or a narrowed fetch refspec (#505)" "remote origin moved during the check, or its fetch refspec does not cover refs/heads/*: rerun, or widen remote.origin.fetch"
# G3: the --tags walk lists a tag commit, then that tag's own walk fails
mkcase t505c; git -C "$D" commit -q --allow-empty -m wip; git -C "$D" tag v2; git -C "$D" reset -q --hard HEAD~1
GITW_MODE=tagfail PATH=$T/stubs/gitw:$PATH dry
refused "a per-tag walk that fails (#505)" "can't list commits of tag v2"
# G4: git older than 2.42 (rev-list --stdin takes --not from 2.42), and a version string that does not parse
mkcase t505d; GITW_MODE=version PATH=$T/stubs/gitw:$PATH dry
[ "$RC" = 1 ] && grep -qF 'needs git >= 2.42 (found 2.41.0)' <<<"$OUT" && ! grep -q '^refuse: ' <<<"$OUT" && untouched \
  && ok "git 2.41 dies with 'needs git >= 2.42 (found 2.41.0)'" || bad "git floor (rc $RC): $OUT"
GITW_MODE=version GITW_VERSION=banana PATH=$T/stubs/gitw:$PATH dry
[ "$RC" = 1 ] && grep -qF 'needs git >= 2.42' <<<"$OUT" && grep -qF 'banana' <<<"$OUT" \
  && ok "an unparseable git version dies naming it" || bad "unparseable git version (rc $RC): $OUT"
grep -qF 'needs git >= 2.42' <<<"$help" && ok "usage says it needs git >= 2.42" || bad "usage lacks the git floor: $help"
# G5: a failed clone fetch keeps git's last fatal:/error: stderr line, not a trailing hint
mkcase t505e; GITW_MODE=fetchfail PATH=$T/stubs/gitw:$PATH dry
refused "a failed clone fetch, with git's last stderr line (#505)" "fetch failed in the clone (remote origin): fatal: unable to access 'https://example.invalid/r/': the last line"
! grep -qF 'tok3n' <<<"$OUT" && ok "a URL's userinfo and query token in fetch stderr never reach the plan" || bad "userinfo leaked: $OUT"
# G5b (#507 low): a failed base fetch keeps git's fatal: stderr line and redacts userinfo/query
mkcase t505e2; GITW_MODE=basefetchfail PATH=$T/stubs/gitw:$PATH dry
refused "a failed base fetch, with git's last stderr line (#507)" "fetch failed in base: fatal: unable to access 'https://example.invalid/r/': base fetch boom"
! grep -qF 'tok3n' <<<"$OUT" && ok "a URL's userinfo and query token in base fetch stderr never reach the plan" || bad "base fetch userinfo leaked: $OUT"
# G6 (#507 low): git 2.41.0 does not block --cancel on an existing journal
mkcase t505f; dry; id=$(plan_id); CLAIM_RC=21 yes_run "$id"
GITW_MODE=version PATH=$T/stubs/gitw:$PATH run widget b --archive "$AR" --cancel
[ "$RC" = 0 ] && [ ! -e "$J" ] && ls "$J".cancelled-* >/dev/null 2>&1 \
  && ok "git 2.41 does not block --cancel on an existing journal (#507)" || bad "cancel with git 2.41 (rc $RC): $OUT"
# G7 (TASK-356): a failing git status propagates its non-zero exit through nul_list
mkcase t505g; GITW_MODE=statusfail PATH=$T/stubs/gitw:$PATH dry
refused "a failing git status propagated through nul_list" "$D is not a readable git work tree"

# ---- l: the bin never deletes ---------------------------------------------------------------------------
# Forbidden: rm, rmdir, git worktree remove, branch -d/-D, unlink, shred, find -delete, git clean, git reset.
FORBID='(^|[^[:alnum:]_./-])(rm|rmdir|unlink|shred)([[:space:]]|$)|git[[:space:]]+worktree[[:space:]]+remove|branch[[:space:]]+-[dD]|find[[:space:]].*-delete|git[[:space:]]+(clean|reset)'
hits=$(grep -nE "$FORBID" "$DR" || true)
[ -z "$hits" ] && ok "driver-retire holds no delete command" || bad "forbidden text in the bin: $hits"
grep -qE "$FORBID" "$REPO/tests/driver-clone.probe.sh" && grep -qE "$FORBID" "$REPO/plugins/seyag/bin/driver-clone" \
  && ok "positive control: the same pattern matches rm -rf in driver-clone and its probe" || bad "positive control: the forbidden-pattern grep misses driver-clone's rm -rf"
! grep -q 'mktemp' "$DR" && ok "the bin makes no temp files" || bad "mktemp in the bin"
! grep -qE '(^|[^[:alnum:]_])wait[[:space:]]+\$!' "$DR" && ok "driver-retire uses no racy wait \$! after process substitution" || bad "wait \$! in the bin"

echo "driver-retire-remote probe: $pass passed, $fail failed ($((SECONDS - start)) s)"
[ "$fail" = 0 ]
