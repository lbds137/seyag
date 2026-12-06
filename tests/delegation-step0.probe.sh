#!/usr/bin/env bash
# Hermetic probe for the delegation skill's step-0 worktree-guard block.
# Extracts the FIRST ```bash fence of SKILL.md's "## Worktree contract" section
# and pins:
#   - structure: the block carries a WT= line and a CONDITIONAL guard
#     (if [ -n "$WT" ]). A FILLED WT must be absolute (a relative path is
#     refused) and its exact-tree check stops on any tree but the unit's own
#     (wrong sibling, missing tree, the driver's tree, a cwd inside a
#     subdirectory of WT). An EMPTY WT swaps in a linked-worktree check
#     (git-dir != git-common-dir): a main checkout stops - including a
#     lost-isolation resume sitting at base. Neither branch ever creates a
#     worktree;
#   - behavior: a stale base heals in both modes (filled and empty WT); an
#     at-base tree passes clean or dirty; a worker commit, a stale dirty
#     tree, a wrong branch, an unreachable SHA, and a failing git log or
#     git status during heal all stop with rc != 0, the worker's tree
#     untouched;
#   - a FILLED WT at a non-repo directory and an EMPTY WT outside any repo both stop with their proper STOP token and no git fatal or cd noise on the output, and the block stays set-e-safe (a set -euo pipefail wrapper still prints both STOPs);
#   - prose: the extracted section says a worker never creates the worktree
#     and names this probe, and the file carries no copy of the OLD
#     "pwd | grep -q" guard.
# Usage: tests/delegation-step0.probe.sh   (from anywhere)
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILL="$REPO/plugins/seyag/skills/delegation/SKILL.md"

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

init_repo() {
  local d=$1
  mkdir -p "$d"
  git -C "$d" init -q -b main
  git -C "$d" config user.name "Test Author"
  git -C "$d" config user.email "test@example.invalid"
  git -C "$d" config commit.gpgsign false
}

# --- extraction ----------------------------------------------------------------
if [ ! -f "$SKILL" ]; then
  bad "SKILL.md missing: $SKILL"
  exit 1
fi

section=$(awk '/^## Worktree contract$/{f=1; next} /^## /{f=0} f' "$SKILL")
[ -n "$section" ] \
  || { bad "extraction: no '## Worktree contract' section in SKILL.md"; exit 1; }

block=$(printf '%s\n' "$section" | awk '/^```bash$/{f=1; next} /^```$/{if (f) exit} f')
[ -n "$block" ] \
  || { bad "extraction: no bash fence in section '## Worktree contract'"; exit 1; }

printf '%s\n' "$block" > "$TMP/block.sh"

# positive controls: the extraction caught the real self-heal block, not a
# stranger (else the scenarios below would be vacuous)
if grep -q 'git reset --hard' <<<"$block" \
   && grep -q '^REQ=' <<<"$block"; then
  ok "positive controls: extracted block holds the self-heal block (git reset --hard + REQ=)"
else
  bad "positive controls: extraction broke - block lacks 'git reset --hard' or 'REQ='"
  exit 1
fi

# --- structure pins on the block ------------------------------------------------
grep -q '^WT=' <<<"$block" \
  && ok "structure: block carries a WT= line" \
  || bad "structure: block has no WT= line"

grep -qF 'if [ -n "$WT" ]; then' <<<"$block" \
  && ok "structure: block's guard is conditional on WT" \
  || bad "structure: block lacks the conditional 'if [ -n \"\$WT\" ]; then'"

grep -q 'not in the unit worktree' <<<"$block" \
  && ok "structure: block pins 'not in the unit worktree'" \
  || bad "structure: block lacks 'not in the unit worktree'"

grep -q 'never git worktree add' <<<"$block" \
  && ok "structure: block pins 'never git worktree add'" \
  || bad "structure: block lacks 'never git worktree add'"

grep -q 'STOP: not in a linked worktree' <<<"$block" \
  && ok "structure: empty-WT branch pins the linked-worktree STOP" \
  || bad "structure: block lacks 'STOP: not in a linked worktree'"

grep -q 'WT must be an absolute path' <<<"$block" \
  && ok "structure: filled-WT branch refuses a relative path" \
  || bad "structure: block lacks 'WT must be an absolute path'"

# --- fixture --------------------------------------------------------------------
# repo1: c0 then c1 on main; REQ = c1. Worktrees under .claude/worktrees/
# (the main tree ignores them, as the skill requires):
#   unit        at c0, agent branch   (stale base - the filled-WT heal case)
#   sibling     at c0, agent branch   (the filed defect's wrong cwd)
#   committed   at c0, agent branch + a worker commit on top
#   dirty       at c0, agent branch + an uncommitted tracked-file edit
#   wrongbranch at c0 on a NON-agent branch
#   atbase      at c1, agent branch   (== REQ - the commonest real path, clean)
#   atbasedirty at c1, agent branch + an uncommitted tracked-file edit (heal SKIPs)
#   isotree     at c0, agent branch   (stale base, empty-WT isolation heal case)
#   logfail     at c0, agent branch   (stale base, git log fails with rc 128 during heal)
#   stfail      at c0, agent branch   (stale base, git status fails with rc 128 during heal)
# repo2: a second repo with no worktrees - its checkout is a MAIN checkout
# whose HEAD sha is unreachable from repo1 (empty-WT and relative-WT cwd).
repo="$TMP/repo1"
init_repo "$repo"
printf 'one\n' > "$repo/track.txt"
git -C "$repo" add -A && git -C "$repo" commit -q -m "c0 first commit"
c0=$(git -C "$repo" rev-parse HEAD)
printf 'two\n' >> "$repo/track.txt"
git -C "$repo" add -A && git -C "$repo" commit -q -m "c1 second commit"
req=$(git -C "$repo" rev-parse HEAD)

repo2="$TMP/repo2"
init_repo "$repo2"
printf 'x\n' > "$repo2/other.txt"
git -C "$repo2" add -A && git -C "$repo2" commit -q -m "other fixture head"
req_unreach=$(git -C "$repo2" rev-parse HEAD)

printf '.claude/worktrees/\n' >> "$repo/.git/info/exclude"
mkdir -p "$repo/.claude/worktrees"
git -C "$repo" worktree add -q -b worktree-agent-unit "$repo/.claude/worktrees/unit" "$c0"
git -C "$repo" worktree add -q -b worktree-agent-sibling "$repo/.claude/worktrees/sibling" "$c0"
git -C "$repo" worktree add -q -b worktree-agent-committed "$repo/.claude/worktrees/committed" "$c0"
printf 'worker edit\n' >> "$repo/.claude/worktrees/committed/track.txt"
git -C "$repo/.claude/worktrees/committed" add -A \
  && git -C "$repo/.claude/worktrees/committed" commit -q -m "c2 worker commit on top"
git -C "$repo" worktree add -q -b worktree-agent-dirty "$repo/.claude/worktrees/dirty" "$c0"
printf 'local edit\n' >> "$repo/.claude/worktrees/dirty/track.txt"
git -C "$repo" worktree add -q -b plainbranch "$repo/.claude/worktrees/wrongbranch" "$c0"
git -C "$repo" worktree add -q -b worktree-agent-atbase "$repo/.claude/worktrees/atbase" "$req"
git -C "$repo" worktree add -q -b worktree-agent-atbasedirty "$repo/.claude/worktrees/atbasedirty" "$req"
printf 'base dirt\n' >> "$repo/.claude/worktrees/atbasedirty/track.txt"
git -C "$repo" worktree add -q -b worktree-agent-isotree "$repo/.claude/worktrees/isotree" "$c0"
git -C "$repo" worktree add -q -b worktree-agent-logfail "$repo/.claude/worktrees/logfail" "$c0"
git -C "$repo" worktree add -q -b worktree-agent-stfail "$repo/.claude/worktrees/stfail" "$c0"

unit="$repo/.claude/worktrees/unit"
sibling="$repo/.claude/worktrees/sibling"
committed="$repo/.claude/worktrees/committed"
dirty="$repo/.claude/worktrees/dirty"
wrongbranch="$repo/.claude/worktrees/wrongbranch"
absent="$repo/.claude/worktrees/absent"
atbase="$repo/.claude/worktrees/atbase"
atbasedirty="$repo/.claude/worktrees/atbasedirty"
isotree="$repo/.claude/worktrees/isotree"
logfail="$repo/.claude/worktrees/logfail"
stfail="$repo/.claude/worktrees/stfail"
committed_head=$(git -C "$committed" rev-parse HEAD)
wtcount=$(git -C "$repo" worktree list | wc -l)

# run_scenario WT CWD REQ: substitute the block's REQ=/WT= lines, run the
# script from CWD, leave the exit code in RC and the combined output in OUT.
RC=1
OUT=""
run_scenario() {
  local wt=$1 cwd=$2 r=$3
  sed -e "s|^REQ=.*|REQ=$r|" -e "s|^WT=.*|WT='$wt'|" "$TMP/block.sh" > "$TMP/step0.sh"
  OUT=$(cd "$cwd" && bash "$TMP/step0.sh" 2>&1)
  RC=$?
}

# clean_tree TREE LABEL: nothing was written outside the sanctioned reset.
clean_tree() {
  local dirty_state
  dirty_state=$(git -C "$1" status --porcelain)
  [ -z "$dirty_state" ] \
    && ok "$2: tree clean afterward (no writes outside the sanctioned reset)" \
    || bad "$2: tree dirty afterward: $dirty_state"
}

# --- 1. stale-base heal, filled WT, the PASS case ---------------------------------
run_scenario "$unit" "$unit" "$req"
[ "$RC" = 0 ] \
  && ok "case 1a: stale-base heal exits 0" \
  || bad "case 1a: heal failed (rc=$RC, out=$OUT)"
[ "$(git -C "$unit" rev-parse HEAD)" = "$req" ] \
  && ok "case 1b: unit HEAD == REQ after the heal" \
  || bad "case 1b: unit HEAD $(git -C "$unit" rev-parse HEAD) != REQ"
grep -q "c1 second commit" <<<"$OUT" \
  && ok "case 1c: output carries the git log -1 line" \
  || bad "case 1c: no log line in output: $OUT"
clean_tree "$unit" "case 1d"

# --- 2. wrong sibling, the filed defect -------------------------------------------
run_scenario "$unit" "$sibling" "$req"
[ "$RC" != 0 ] \
  && ok "case 2a: wrong sibling stops (rc=$RC)" \
  || bad "case 2a: wrong sibling PASSED the guard (rc=0, out=$OUT)"
grep -q 'not in the unit worktree' <<<"$OUT" \
  && ok "case 2b: STOP message carries the pinned token" \
  || bad "case 2b: message lacks 'not in the unit worktree': $OUT"
grep -Fq "$unit" <<<"$OUT" \
  && ok "case 2c: STOP names the unit path" \
  || bad "case 2c: message does not name the unit path: $OUT"
[ "$(git -C "$sibling" rev-parse HEAD)" = "$c0" ] \
  && ok "case 2d: sibling HEAD still c0" \
  || bad "case 2d: sibling HEAD $(git -C "$sibling" rev-parse HEAD) != c0"
clean_tree "$sibling" "case 2e"

# --- 3. missing unit tree ----------------------------------------------------------
run_scenario "$absent" "$sibling" "$req"
[ "$RC" != 0 ] \
  && ok "case 3a: missing unit tree stops (rc=$RC)" \
  || bad "case 3a: missing unit tree PASSED the guard (rc=0, out=$OUT)"
grep -Fq "$absent" <<<"$OUT" \
  && ok "case 3b: STOP names the absent path" \
  || bad "case 3b: message does not name the absent path: $OUT"
[ "$(git -C "$sibling" rev-parse HEAD)" = "$c0" ] \
  && ok "case 3c: sibling HEAD still c0" \
  || bad "case 3c: sibling HEAD $(git -C "$sibling" rev-parse HEAD) != c0"
clean_tree "$sibling" "case 3d"
[ ! -e "$absent" ] \
  && ok "case 3e: the missing worktree was never created" \
  || bad "case 3e: the block CREATED the missing worktree at $absent"

# --- 4. worker committed ------------------------------------------------------------
run_scenario "$committed" "$committed" "$req"
[ "$RC" != 0 ] \
  && ok "case 4a: worker commit stops (rc=$RC)" \
  || bad "case 4a: worker commit passed (rc=0, out=$OUT)"
grep -q 'base differs and a self-heal condition fails' <<<"$OUT" \
  && ok "case 4b: STOP carries the self-heal message" \
  || bad "case 4b: message lacks the self-heal STOP: $OUT"
[ "$(git -C "$committed" rev-parse HEAD)" = "$committed_head" ] \
  && ok "case 4c: committed HEAD unchanged" \
  || bad "case 4c: committed HEAD moved to $(git -C "$committed" rev-parse HEAD)"
clean_tree "$committed" "case 4d"

# --- 5. dirty tree -------------------------------------------------------------------
run_scenario "$dirty" "$dirty" "$req"
[ "$RC" != 0 ] \
  && ok "case 5a: dirty tree stops (rc=$RC)" \
  || bad "case 5a: dirty tree passed (rc=0, out=$OUT)"
grep -q 'base differs' <<<"$OUT" \
  && ok "case 5b: STOP carries the base-differs message" \
  || bad "case 5b: message lacks 'base differs': $OUT"
[ "$(git -C "$dirty" rev-parse HEAD)" = "$c0" ] \
  && ok "case 5c: dirty HEAD unchanged" \
  || bad "case 5c: dirty HEAD $(git -C "$dirty" rev-parse HEAD) != c0"
grep -q 'local edit' "$dirty/track.txt" \
  && ok "case 5d: the local modification is still present (tree left dirty as found)" \
  || bad "case 5d: the local modification was lost"

# --- 6. wrong branch ------------------------------------------------------------------
run_scenario "$wrongbranch" "$wrongbranch" "$req"
[ "$RC" != 0 ] \
  && ok "case 6a: wrong branch stops (rc=$RC)" \
  || bad "case 6a: wrong branch passed (rc=0, out=$OUT)"
grep -q 'base differs' <<<"$OUT" \
  && ok "case 6b: STOP carries the base-differs message" \
  || bad "case 6b: message lacks 'base differs': $OUT"
[ "$(git -C "$wrongbranch" rev-parse HEAD)" = "$c0" ] \
  && ok "case 6c: wrongbranch HEAD unchanged" \
  || bad "case 6c: wrongbranch HEAD $(git -C "$wrongbranch" rev-parse HEAD) != c0"
clean_tree "$wrongbranch" "case 6d"

# --- 7. unreachable SHA ----------------------------------------------------------------
run_scenario "$sibling" "$sibling" "$req_unreach"
[ "$RC" != 0 ] \
  && ok "case 7a: unreachable SHA stops (rc=$RC)" \
  || bad "case 7a: unreachable SHA passed (rc=0, out=$OUT)"
grep -q 'base differs' <<<"$OUT" \
  && ok "case 7b: STOP carries the base-differs message" \
  || bad "case 7b: message lacks 'base differs': $OUT"
[ "$(git -C "$sibling" rev-parse HEAD)" = "$c0" ] \
  && ok "case 7c: sibling HEAD still c0" \
  || bad "case 7c: sibling HEAD $(git -C "$sibling" rev-parse HEAD) != c0"
clean_tree "$sibling" "case 7d"

# --- 8. driver's tree, filled WT ---------------------------------------------------------
run_scenario "$unit" "$repo" "$req"
[ "$RC" != 0 ] \
  && ok "case 8a: the driver's own tree stops (rc=$RC)" \
  || bad "case 8a: driver's tree PASSED the guard (rc=0, out=$OUT)"
grep -Fq "$unit" <<<"$OUT" \
  && ok "case 8b: STOP names the unit path" \
  || bad "case 8b: message does not name the unit path: $OUT"
clean_tree "$repo" "case 8c"

# --- 9. at-base clean, filled WT (the commonest real path) --------------------------------
run_scenario "$atbase" "$atbase" "$req"
[ "$RC" = 0 ] \
  && ok "case 9a: at-base clean tree exits 0 (guard passes, heal skips)" \
  || bad "case 9a: at-base clean tree failed (rc=$RC, out=$OUT)"
grep -q "c1 second commit" <<<"$OUT" \
  && ok "case 9b: output carries the git log -1 line" \
  || bad "case 9b: no log line in output: $OUT"
clean_tree "$atbase" "case 9c"

# --- 10. at-base dirty, filled WT (the heal branch must SKIP, not stop) --------------------
run_scenario "$atbasedirty" "$atbasedirty" "$req"
[ "$RC" = 0 ] \
  && ok "case 10a: at-base dirty tree exits 0 (a dirty-at-base tree is not a stop)" \
  || bad "case 10a: at-base dirty tree failed (rc=$RC, out=$OUT)"
[ "$(git -C "$atbasedirty" rev-parse HEAD)" = "$req" ] \
  && ok "case 10b: atbasedirty HEAD still c1 (no reset)" \
  || bad "case 10b: atbasedirty HEAD $(git -C "$atbasedirty" rev-parse HEAD) != c1"
grep -q 'base dirt' "$atbasedirty/track.txt" \
  && ok "case 10c: the uncommitted modification is still present" \
  || bad "case 10c: the uncommitted modification was lost"

# --- 11. cwd inside a SUBDIRECTORY of WT ---------------------------------------------------
mkdir -p "$atbase/subdir"
run_scenario "$atbase" "$atbase/subdir" "$req"
[ "$RC" != 0 ] \
  && ok "case 11a: a cwd inside a WT subdirectory stops (rc=$RC)" \
  || bad "case 11a: WT-subdirectory cwd PASSED the guard (rc=0, out=$OUT)"
grep -Fq "$atbase" <<<"$OUT" \
  && ok "case 11b: STOP names the worktree path" \
  || bad "case 11b: message does not name the worktree path: $OUT"
rmdir "$atbase/subdir"
clean_tree "$atbase" "case 11c"

# --- 12. empty WT in a MAIN checkout: the linked-worktree stop fires first -------------------
run_scenario "" "$repo2" "$req"
[ "$RC" != 0 ] \
  && ok "case 12a: empty WT in a main checkout stops (rc=$RC)" \
  || bad "case 12a: empty WT in a main checkout PASSED (rc=0, out=$OUT)"
grep -q 'not in a linked worktree' <<<"$OUT" \
  && ok "case 12b: STOP carries the linked-worktree token" \
  || bad "case 12b: message lacks 'not in a linked worktree': $OUT"
if grep -q 'not in the unit worktree' <<<"$OUT"; then
  bad "case 12c: the exact-tree guard fired despite empty WT: $OUT"
else
  ok "case 12c: empty WT skips the exact-tree guard"
fi
clean_tree "$repo2" "case 12d"

# --- 13. the lost-isolation red shape: empty WT, main checkout, sitting AT base --------------
run_scenario "" "$repo" "$req"
[ "$RC" != 0 ] \
  && ok "case 13a: empty WT at base in the main checkout stops (rc=$RC)" \
  || bad "case 13a: lost-isolation resume at base PASSED silently (rc=0, out=$OUT)"
grep -q 'not in a linked worktree' <<<"$OUT" \
  && ok "case 13b: STOP carries the linked-worktree token" \
  || bad "case 13b: message lacks 'not in a linked worktree': $OUT"
clean_tree "$repo" "case 13c"

# --- 14. relative WT refused ------------------------------------------------------------------
run_scenario "." "$repo2" "$req_unreach"
[ "$RC" != 0 ] \
  && ok "case 14a: a relative WT stops (rc=$RC)" \
  || bad "case 14a: relative WT PASSED the guard (rc=0, out=$OUT)"
grep -q 'WT must be an absolute path' <<<"$OUT" \
  && ok "case 14b: STOP carries the absolute-path token" \
  || bad "case 14b: message lacks 'WT must be an absolute path': $OUT"

# --- 15. the isolation happy path: empty WT in a LINKED worktree heals ------------------------
run_scenario "" "$isotree" "$req"
[ "$RC" = 0 ] \
  && ok "case 15a: empty WT in a linked worktree exits 0 (linked check passes, heal runs)" \
  || bad "case 15a: isolation heal failed (rc=$RC, out=$OUT)"
[ "$(git -C "$isotree" rev-parse HEAD)" = "$req" ] \
  && ok "case 15b: isotree HEAD healed to REQ" \
  || bad "case 15b: isotree HEAD $(git -C "$isotree" rev-parse HEAD) != REQ"
grep -q "c1 second commit" <<<"$OUT" \
  && ok "case 15c: output carries the git log -1 line" \
  || bad "case 15c: no log line in output: $OUT"
clean_tree "$isotree" "case 15d"

# --- 16. filled WT at a NON-REPO directory: proper STOP, no git noise (TASK-329 R3) ----------
plain="$TMP/plain"
mkdir -p "$plain"
run_scenario "$plain" "$plain" "$req"
[ "$RC" != 0 ] \
  && ok "case 16a: filled WT at a non-repo directory stops (rc=$RC)" \
  || bad "case 16a: non-repo WT PASSED the guard (rc=0, out=$OUT)"
grep -q 'STOP: git rev-parse HEAD failed' <<<"$OUT" \
  && ok "case 16b: STOP carries the rev-parse-failure token" \
  || bad "case 16b: message lacks 'STOP: git rev-parse HEAD failed': $OUT"
if grep -qE 'fatal:|cd:' <<<"$OUT"; then
  bad "case 16c: git noise reached the output: $OUT"
else
  ok "case 16c: no git fatal or cd noise on a non-repo WT"
fi
[ ! -e "$plain/.git" ] \
  && ok "case 16d: the non-repo dir was never turned into a repo" \
  || bad "case 16d: something created $plain/.git"

# --- 17. empty WT outside ANY repo: linked-worktree STOP, zero noise (TASK-329 R4) ----------
run_scenario "" "$plain" "$req"
[ "$RC" != 0 ] \
  && ok "case 17a: empty WT outside any repo stops (rc=$RC)" \
  || bad "case 17a: empty WT outside any repo PASSED (rc=0, out=$OUT)"
grep -q 'not in a linked worktree' <<<"$OUT" \
  && ok "case 17b: STOP carries the linked-worktree token" \
  || bad "case 17b: message lacks 'not in a linked worktree': $OUT"
if grep -qE 'fatal:|cd:' <<<"$OUT"; then
  bad "case 17c: git noise reached the output: $OUT"
else
  ok "case 17c: no git fatal or cd noise outside any repo"
fi

# --- 18. set -euo pipefail wrapper, empty WT outside a repo: the captures stay set-e-safe (TASK-329 R1 review S2) ----------
sed -e "s|^REQ=.*|REQ=$req|" -e "s|^WT=.*|WT=''|" "$TMP/block.sh" > "$TMP/step0-se.sh"
OUT=$(cd "$plain" && bash -euo pipefail "$TMP/step0-se.sh" 2>&1)
RC=$?
[ "$RC" != 0 ] \
  && ok "case 18a: set-e wrapper, empty WT non-repo stops (rc=$RC)" \
  || bad "case 18a: set-e wrapper PASSED the guard (rc=0, out=$OUT)"
grep -q 'not in a linked worktree' <<<"$OUT" \
  && ok "case 18b: set-e wrapper still prints the linked-worktree STOP" \
  || bad "case 18b: set-e wrapper exited with no STOP (silent set -e death): $OUT"

# --- 19. set -euo pipefail wrapper, filled WT at a MISSING path: WT_REAL capture set-e-safe (TASK-329 R1 review S2 sweep) ----------
sed -e "s|^REQ=.*|REQ=$req|" -e "s|^WT=.*|WT='$plain/nope'|" "$TMP/block.sh" > "$TMP/step0-se2.sh"
OUT=$(cd "$plain" && bash -euo pipefail "$TMP/step0-se2.sh" 2>&1)
RC=$?
[ "$RC" != 0 ] \
  && ok "case 19a: set-e wrapper, missing WT path stops (rc=$RC)" \
  || bad "case 19a: set-e missing-WT PASSED the guard (rc=0, out=$OUT)"
grep -q 'not in the unit worktree' <<<"$OUT" \
  && ok "case 19b: set-e wrapper still prints the exact-tree STOP" \
  || bad "case 19b: set-e wrapper exited with no STOP (silent set -e death): $OUT"

# --- 20. failing git log during heal must NOT pass vacuously (default bash + set -euo pipefail) ---
REAL_GIT=$(type -P git)
mkdir -p "$TMP/shim-log" "$TMP/shim-st"
cat > "$TMP/shim-log/git" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "log" ] && [ "${2:-}" != "-1" ]; then
  exit 128
fi
exec "$REAL_GIT" "$@"
EOF
chmod +x "$TMP/shim-log/git"

sed -e "s|^REQ=.*|REQ=$req|" -e "s|^WT=.*|WT='$logfail'|" "$TMP/block.sh" > "$TMP/step0-logfail.sh"
OUT=$(cd "$logfail" && REAL_GIT="$REAL_GIT" PATH="$TMP/shim-log:$PATH" bash "$TMP/step0-logfail.sh" 2>&1)
RC=$?
[ "$RC" != 0 ] \
  && ok "case 20a: failing git log stops under default bash (rc=$RC)" \
  || bad "case 20a: failing git log PASSED vacuously under default bash (rc=0, out=$OUT)"
grep -q 'base differs' <<<"$OUT" \
  && ok "case 20b: failing git log prints base-differs STOP under default bash" \
  || bad "case 20b: failing git log lacks 'base differs' under default bash: $OUT"
[ "$(git -C "$logfail" rev-parse HEAD)" = "$c0" ] \
  && ok "case 20c: logfail HEAD stays c0 under default bash" \
  || bad "case 20c: logfail HEAD moved to $(git -C "$logfail" rev-parse HEAD) under default bash"

if [ "$(git -C "$logfail" rev-parse HEAD)" != "$c0" ]; then
  git -C "$logfail" reset -q --hard "$c0"
fi
OUT=$(cd "$logfail" && REAL_GIT="$REAL_GIT" PATH="$TMP/shim-log:$PATH" bash -euo pipefail "$TMP/step0-logfail.sh" 2>&1)
RC=$?
[ "$RC" != 0 ] \
  && ok "case 20d: failing git log stops under set -euo pipefail (rc=$RC)" \
  || bad "case 20d: failing git log PASSED vacuously under set -euo pipefail (rc=0, out=$OUT)"
grep -q 'base differs' <<<"$OUT" \
  && ok "case 20e: failing git log prints base-differs STOP under set -euo pipefail" \
  || bad "case 20e: failing git log lacks 'base differs' under set -euo pipefail: $OUT"
[ "$(git -C "$logfail" rev-parse HEAD)" = "$c0" ] \
  && ok "case 20f: logfail HEAD stays c0 under set -euo pipefail" \
  || bad "case 20f: logfail HEAD moved to $(git -C "$logfail" rev-parse HEAD) under set -euo pipefail"
clean_tree "$logfail" "case 20g"

# --- 21. failing git status during heal must NOT pass vacuously (default bash + set -euo pipefail) ---
cat > "$TMP/shim-st/git" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "status" ]; then
  exit 128
fi
exec "$REAL_GIT" "$@"
EOF
chmod +x "$TMP/shim-st/git"

sed -e "s|^REQ=.*|REQ=$req|" -e "s|^WT=.*|WT='$stfail'|" "$TMP/block.sh" > "$TMP/step0-stfail.sh"
OUT=$(cd "$stfail" && REAL_GIT="$REAL_GIT" PATH="$TMP/shim-st:$PATH" bash "$TMP/step0-stfail.sh" 2>&1)
RC=$?
[ "$RC" != 0 ] \
  && ok "case 21a: failing git status stops under default bash (rc=$RC)" \
  || bad "case 21a: failing git status PASSED vacuously under default bash (rc=0, out=$OUT)"
grep -q 'base differs' <<<"$OUT" \
  && ok "case 21b: failing git status prints base-differs STOP under default bash" \
  || bad "case 21b: failing git status lacks 'base differs' under default bash: $OUT"
[ "$(git -C "$stfail" rev-parse HEAD)" = "$c0" ] \
  && ok "case 21c: stfail HEAD stays c0 under default bash" \
  || bad "case 21c: stfail HEAD moved to $(git -C "$stfail" rev-parse HEAD) under default bash"

if [ "$(git -C "$stfail" rev-parse HEAD)" != "$c0" ]; then
  git -C "$stfail" reset -q --hard "$c0"
fi
OUT=$(cd "$stfail" && REAL_GIT="$REAL_GIT" PATH="$TMP/shim-st:$PATH" bash -euo pipefail "$TMP/step0-stfail.sh" 2>&1)
RC=$?
[ "$RC" != 0 ] \
  && ok "case 21d: failing git status stops under set -euo pipefail (rc=$RC)" \
  || bad "case 21d: failing git status PASSED vacuously under set -euo pipefail (rc=0, out=$OUT)"
grep -q 'base differs' <<<"$OUT" \
  && ok "case 21e: failing git status prints base-differs STOP under set -euo pipefail" \
  || bad "case 21e: failing git status lacks 'base differs' under set -euo pipefail: $OUT"
[ "$(git -C "$stfail" rev-parse HEAD)" = "$c0" ] \
  && ok "case 21f: stfail HEAD stays c0 under set -euo pipefail" \
  || bad "case 21f: stfail HEAD moved to $(git -C "$stfail" rev-parse HEAD) under set -euo pipefail"
clean_tree "$stfail" "case 21g"

# --- never-create, asserted directly --------------------------------------------------------
nowcount=$(git -C "$repo" worktree list | wc -l)
[ "$nowcount" = "$wtcount" ] \
  && ok "never-create: worktree count unchanged after every scenario ($wtcount)" \
  || bad "never-create: worktree count moved $wtcount -> $nowcount"

# --- prose pins on the extracted section (relocation-proof) ----------------------------------
grep -q 'a worker never creates the worktree' <<<"$section" \
  && ok "prose: section carries 'a worker never creates the worktree'" \
  || bad "prose: section has no 'a worker never creates the worktree' sentence"
grep -q 'tests/delegation-step0.probe.sh' <<<"$section" \
  && ok "prose: section names tests/delegation-step0.probe.sh" \
  || bad "prose: section does not name tests/delegation-step0.probe.sh"
if grep -Fq "pwd | grep -q" "$SKILL"; then
  bad "prose: OLD guard token 'pwd | grep -q' still present (file-wide)"
else
  ok "prose: OLD guard token 'pwd | grep -q' gone (file-wide)"
fi

echo ""
if [ "$fail" -eq 0 ]; then
  echo "delegation-step0.probe: ALL PASSED"
  exit 0
else
  echo "delegation-step0.probe: FAILED"
  exit 1
fi
