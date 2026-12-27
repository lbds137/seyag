#!/bin/bash
# Fixture check for plugins/seyag/bin/card-fate — run after ANY edit to it.
# A scratch git repo with a backlog.md store on main; each case is its own
# branch carrying one PR shape, judged with a real title and body file. A
# refusal row asserts the reason text as well as the exit code. All names are
# invented.
#
# Usage: tests/card-fate.probe.sh   (from anywhere)

set -uo pipefail
export SYG_CONFIG=0
unset SYG_CARD_FATE

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BIN="$SCRIPT_DIR/../plugins/seyag/bin/card-fate"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

R="$T/repo"
mkdir -p "$R/backlog/tasks" "$T/home"
git -C "$R" init -q -b main
git -C "$R" config user.email t@t
git -C "$R" config user.name t
printf 'project_name: "example-app"\ndefault_status: "To Do"\n' > "$R/backlog/config.yml"

# card N STATUS ASSIGNEE BOXES [EXTRA-LINE] — write task-N's file. ASSIGNEE is
# the literal frontmatter value (or "block" for the block-list form); BOXES is
# a string of x (ticked) and o (open), or "-" for a card with no boxes.
card() {
  local n=$1 status=$2 who=$3 boxes=$4 extra=${5:-} i mark
  {
    printf -- '---\nid: TASK-%s\ntitle: example card %s\nstatus: %s\n' "$n" "$n" "$status"
    if [ "$who" = block ]; then
      printf 'assignee:\n  - lane-a\n'
    else
      printf 'assignee: %s\n' "$who"
    fi
    printf 'priority: medium\n---\n\n## Description\n\nWork.\n'
    [ -n "$extra" ] && printf '%s\n' "$extra"
    if [ "$boxes" != - ]; then
      printf '\n## Acceptance Criteria\n<!-- AC:BEGIN -->\n'
      for ((i = 0; i < ${#boxes}; i++)); do
        mark=' '
        [ "${boxes:i:1}" = x ] && mark=x
        printf -- '- [%s] #%s item\n' "$mark" "$((i + 1))"
      done
      printf '<!-- AC:END -->\n'
    fi
  } > "$R/backlog/tasks/task-$n - example.md"
}

card 1 'In Progress' '[lane-a]' ooooo
card 2 'In Progress' '[lane-a]' ooo
card 3 'In Progress' '[lane-a]' -
card 4 'Done' '[]' oo
card 5 'To Do' '[]' o
git -C "$R" add -A
git -C "$R" commit -qm base

# branch NAME — a fresh branch from main; commit NAME — commit what the case
# wrote (empty allowed: the untouched cases).
branch() { git -C "$R" checkout -q -B "$1" main; }
commit() {
  # A code change beside the cards: a store-only PR is never judged.
  [ "${STORE_ONLY:-0}" = 1 ] || printf '%s\n' "$1" >> "$R/code.txt"
  git -C "$R" add -A
  git -C "$R" commit -q --allow-empty -m "$1"
}

# run TITLE BODY [ARGS...] — judge HEAD against main; `out` is stderr, `sout`
# stdout, `rc` the exit code.
RUN_ENV=()
run() {
  local title=$1
  printf '%s\n' "$2" > "$T/body.md"
  shift 2
  out=$(env HOME="$T/home" "${RUN_ENV[@]+"${RUN_ENV[@]}"}" \
    "$BIN" --root "$R" --base main --title "$title" --body-file "$T/body.md" "$@" \
    2>&1 >"$T/stdout")
  rc=$?
  sout=$(cat "$T/stdout")
}
passes() {
  [ "$rc" -eq 0 ] && [ -z "$out" ] && [ -z "$sout" ] \
    && ok "$1" || bad "$1: rc=$rc out=$out stdout=$sout"
}
# refuses LABEL ID REASON — rc 1 and one line naming the id, path and reason.
refuses() {
  local line
  line=$(grep -F "card-fate: $2 (backlog/tasks/task-${2#TASK-} - example.md): " <<<"$out")
  [ "$rc" -eq 1 ] && [[ "$line" == *"$3"* ]] && [[ "$line" == *"Stays open: "* ]] \
    && ok "$1" || bad "$1: rc=$rc out=$out"
}

# --- the card's red-first cases ----------------------------------------------
branch untouched
commit untouched
run 'TASK-1: do the thing' 'Body.'
refuses "refuse: a claimed card untouched (0 of N ticked)" TASK-1 'not changed by this PR'

branch released
card 1 'To Do' '[]' xxxoo
commit released
run 'TASK-1: do the thing' 'Body.'
refuses "refuse: partially ticked (3 of 5) with the claim released" TASK-1 'status is "To Do"'

branch stays-released
card 1 'To Do' '[]' xoooo 'Stays open: the second half, waiting on review'
commit stays-released
run 'TASK-1: do the thing' 'Body.'
refuses "refuse: a stays-open line whose claim has released" TASK-1 'status is "To Do"'

branch done-card
card 1 'Done' '[]' xxxxx
commit done-card
run 'TASK-1: do the thing' 'Body.'
passes "pass: the card Done"

branch stays-live
card 1 'In Progress' '[lane-a]' xxooo 'Stays open: the second half, waiting on review'
commit stays-live
run 'TASK-1: do the thing' 'Body.'
passes "pass: a stays-open line with the claim live"

branch split
card 1 'Done' '[]' xx
card 6 'To Do' '[]' ooo 'Split from TASK-1.'
commit split
run 'TASK-1: first half' 'Body.'
passes "pass: a card that was split"

branch no-task
echo x > "$R/f.txt"
commit no-task
run 'tidy the docs' 'No tracker reference here.'
passes "pass: a PR naming no task"

branch storeonly
card 1 'To Do' '[]' ooooo
STORE_ONLY=1 commit storeonly
run 'backlog: re-word TASK-1' 'Body.'
passes "pass: a change to the store alone claims nothing"

branch reference
card 1 'Done' '[]' xxxxx
commit reference
run 'TASK-1: do the thing' 'Related to TASK-2; see TASK-3 for context.'
passes "pass: a PR only mentioning another card as a reference"

branch no-boxes
card 3 'Done' '[]' -
commit no-boxes
run 'TASK-3: do the thing' 'Body.'
passes "pass: a card with no boxes at all (file changed)"

# --- the other refusal reasons -------------------------------------------------
branch no-boxes-open
card 3 'In Progress' '[lane-a]' - 'A note.'
commit no-boxes-open
run 'TASK-3: do the thing' 'Body.'
refuses "refuse: a changed card with no boxes and no stays-open line" TASK-3 'no "Stays open: " line'

branch empty-stays
card 3 'In Progress' '[lane-a]' - 'Stays open: '
commit empty-stays
run 'TASK-3: do the thing' 'Body.'
refuses "refuse: a stays-open line with no text" TASK-3 'no "Stays open: " line'

branch unassigned
card 3 'In Progress' '[]' - 'Stays open: the rest'
commit unassigned
run 'TASK-3: do the thing' 'Body.'
refuses "refuse: In Progress with a stays-open line and no assignee" TASK-3 'no assignee'

branch block-list
card 3 'In Progress' block - 'Stays open: the rest'
commit block-list
run 'TASK-3: do the thing' 'Body.'
passes "pass: a block-list assignee is a live claim"

branch done-open-box
card 1 'Done' '[]' xxxxo
commit done-open-box
run 'TASK-1: do the thing' 'Body.'
refuses "refuse: Done with an unchecked box" TASK-1 'Done with 1 unchecked'

# --- what claims a card ------------------------------------------------------
branch claims
commit claims
for body in 'Closes TASK-2.' 'close: task-2' 'Fixed TASK-2' 'RESOLVES TASK-2' \
  'implemented TASK-2' 'ships TASK-2' 'Completes: TASK-2' 'finish TASK-2' \
  'delivered TASK-2'; do
  run 'tidy' "$body"
  refuses "claim: body \"$body\"" TASK-2 'not changed by this PR'
done
run 'tidy' 'Closes TASK-1, TASK-2 and TASK-3.'
[ "$rc" -eq 1 ] && [ "$(grep -c '^card-fate: TASK-' <<<"$out")" -eq 3 ] \
  && ok "claim: a list joined by , and \"and\" claims all three, one line each" \
  || bad "claim: list: rc=$rc out=$out"
run 'tidy' 'This closes the gap noted in TASK-2. Prefix TASK-3, suffixes TASK-1.'
passes "reference: an id not directly after a closing verb is ignored"
run 'tidy' 'Fixes TASK-2-spec.md handling.'
passes "reference: an id inside a longer token is ignored"
run 'tidy (task-2)' 'Body.'
refuses "claim: a lower-case id in the title" TASK-2 'not changed by this PR'
run 'TASK-99: no such card' 'Closes TASK-98.'
passes "pass: an id with no card at head is skipped"

# an id wrapped in markdown still claims
for body in 'Closes `TASK-2`.' 'Closes **TASK-2**.' 'Closes _TASK-2_.' \
  'Closes (TASK-2).' 'Closes [TASK-2](docs/task-1.md).' \
  'Closes **[TASK-2](https://example.com/x)**.'; do
  run 'tidy' "$body"
  if [ "$rc" -eq 1 ] && [ "$(grep -o '^card-fate: TASK-[0-9]*' <<<"$out")" = 'card-fate: TASK-2' ]; then
    ok "claim: wrapped body \"$body\""
  else
    bad "claim: wrapped body \"$body\": rc=$rc out=$out"
  fi
done
for body in 'Closes `TASK-1`, **TASK-2** and _TASK-3_.' \
  'Closes [TASK-1](a.md), [TASK-2](b.md), and [TASK-3](c.md).'; do
  run 'tidy' "$body"
  if [ "$rc" -eq 1 ] && [ "$(grep -c '^card-fate: TASK-' <<<"$out")" -eq 3 ]; then
    ok "claim: wrapped list \"$body\""
  else
    bad "claim: wrapped list \"$body\": rc=$rc out=$out"
  fi
done
run 'tidy' 'Fixes _TASK-2_spec handling.'
passes "reference: an id glued to more word by an underscore is ignored"

# --- base state, moves, and where cards are read from ------------------------
run 'TASK-4: already done' 'Body.'
passes "pass: a card already Done at the merge base"

branch moved
mkdir -p "$R/backlog/completed"
card 1 'Done' '[]' xxxxx
git -C "$R" mv -f "backlog/tasks/task-1 - example.md" "backlog/completed/task-1 - example.md" 2>/dev/null \
  || mv "$R/backlog/tasks/task-1 - example.md" "$R/backlog/completed/task-1 - example.md"
commit moved
run 'TASK-1: do the thing' 'Body.'
passes "pass: a card moved to completed/ as Done"

branch dirty
commit dirty
card 1 'Done' '[]' xxxxx
run 'TASK-1: do the thing' 'Body.'
refuses "refuse: an uncommitted Done in the working tree does not count" TASK-1 'not changed by this PR'
git -C "$R" checkout -q -- .

# main moves the card after the branch is cut: judged against the merge base.
branch behind
commit behind
git -C "$R" checkout -q -b main-moved main
card 1 'Done' '[]' xxxxx
commit main-moved
git -C "$R" checkout -q behind
run 'TASK-1: do the thing' 'Body.' --base main-moved
refuses "refuse: a change that only the base tip carries does not count" TASK-1 'not changed by this PR'

# --- toggle, no store, usage -------------------------------------------------
git -C "$R" checkout -q untouched
RUN_ENV=(SYG_CARD_FATE=off)
run 'TASK-1: do the thing' 'Body.'
RUN_ENV=()
passes "pass: SYG_CARD_FATE=off"

# the judged root decides the project config, not an inherited CLAUDE_PROJECT_DIR
mkdir -p "$T/other/.claude" "$R/.claude"
printf 'syg_card_fate = "off"\n' > "$T/other/.claude/seyag.toml"
RUN_ENV=(SYG_CONFIG=1 "CLAUDE_PROJECT_DIR=$T/other")
run 'TASK-1: do the thing' 'Body.'
refuses "refuse: an inherited CLAUDE_PROJECT_DIR cannot turn the check off" TASK-1 'not changed by this PR'
cp "$T/other/.claude/seyag.toml" "$R/.claude/seyag.toml"
run 'TASK-1: do the thing' 'Body.'
passes "pass: the judged root's own seyag.toml turns it off"
rm "$R/.claude/seyag.toml"
rmdir "$R/.claude"
RUN_ENV=()

branch no-store
git -C "$R" rm -q backlog/config.yml
commit no-store
run 'TASK-1: do the thing' 'Body.'
passes "pass: no backlog/config.yml at head"

git -C "$R" checkout -q untouched
run 'TASK-1: do the thing' 'Body.' --base no-such-ref
[ "$rc" -eq 2 ] && [[ "$out" == *"no-such-ref"* ]] \
  && ok "usage: a bad base ref exits 2 and names it" || bad "usage: bad base: rc=$rc out=$out"
run 'TASK-1: do the thing' 'Body.' --root "$T/home"
[ "$rc" -eq 2 ] && [ -n "$out" ] \
  && ok "usage: not a repo exits 2" || bad "usage: not a repo: rc=$rc out=$out"
out=$("$BIN" --root "$R" 2>&1)
rc=$?
[ "$rc" -eq 2 ] && ok "usage: missing --title/--body-file exits 2" || bad "usage: missing args: rc=$rc"

echo "---"
if [ "$fail" -eq 0 ]; then
  echo "all ok"
else
  echo "failing cases above"
fi
exit "$fail"
