#!/usr/bin/env bash
# Hermetic probe for the pr-monitoring skill's fast-forward fallback block
# (the bullet that starts "This branch can't be rebased" in "## Merge
# mechanics"). Extracts the one ```bash fence whose body contains refs/pull/,
# dedents it by two spaces, swaps its first line for real values, and runs it
# against fixture repos (a bare origin plus a clone). Pins:
#   - rows 1-6: a linear head is pushed to the base with its own SHA; a head
#     holding a merge commit, a base that moved past the head, a head that is
#     not the reviewed commit, a refused push, and a PR with no head ref each
#     stop with the right token (or a non-zero exit) and leave the base alone;
#   - row 7: the block never forces (no --force, -f, --no-verify or a '+'
#     refspec on its push line), and the skill text keeps the bullet's
#     guardrails.
# Usage: tests/pr-fast-forward.probe.sh   (from anywhere)
set -uo pipefail
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILL="$REPO/plugins/seyag/skills/pr-monitoring/SKILL.md"

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# --- extraction ----------------------------------------------------------------
if [ ! -f "$SKILL" ]; then
  bad "SKILL.md missing: $SKILL"
  exit 1
fi

awk -v raw="$TMP/block.raw" -v cnt="$TMP/count" '
  /^ *```bash$/ { inb = 1; body = ""; next }
  inb && /^ *```$/ {
    inb = 0
    if (index(body, "refs/pull/")) { n++; found = body }
    next
  }
  inb { l = $0; sub(/^  /, "", l); body = body l "\n" }
  END { printf "%s", found > raw; print n + 0 > cnt }
' "$SKILL"

n=$(cat "$TMP/count")
[ "$n" = 1 ] \
  || { bad "extraction: expected exactly one bash fence with refs/pull/, found $n"; exit 1; }

IFS= read -r first < "$TMP/block.raw"
[ "$first" = 'PR=<N>; BASE=<base branch>; SHA=<full sha that CI and the review passed on>' ] \
  || { bad "extraction: first line of the block is not the expected placeholder line"; exit 1; }

# positive control: the extracted block is the fast-forward block, not a stranger
if grep -qF 'git push origin "$SHA:refs/heads/$BASE"' "$TMP/block.raw" \
   && grep -qF 'git merge-base --is-ancestor' "$TMP/block.raw"; then
  ok "positive controls: extracted block holds the push and the ancestor check"
else
  bad "positive controls: extracted block lacks the push or the ancestor check"
  exit 1
fi

# --- fixture helpers -----------------------------------------------------------
# new_fixture NAME: a fresh bare origin and a clone of it (the clone is the
# working repo the block runs in). Sets BARE and CLONE.
new_fixture() {
  local d="$TMP/$1"
  mkdir -p "$d"
  BARE="$d/origin.git"
  CLONE="$d/clone"
  git init -q --bare -b main "$BARE"
  git clone -q "$BARE" "$CLONE" 2>/dev/null
  git -C "$CLONE" config user.name "Test Author"
  git -C "$CLONE" config user.email "test@example.invalid"
  git -C "$CLONE" config commit.gpgsign false
}

# commit_file NAME: one commit that adds NAME.txt in the clone
commit_file() {
  printf '%s\n' "$1" > "$CLONE/$1.txt"
  git -C "$CLONE" add "$1.txt"
  git -C "$CLONE" commit -qm "$1"
}

# make_script SHA: the block with its placeholder line replaced by real values
make_script() {
  { printf 'PR=7; BASE=main; SHA=%s\n' "$1"; tail -n +2 "$TMP/block.raw"; } > "$TMP/ff.sh"
}

# run_block OUT: runs the block in the clone; sets RC
run_block() {
  (cd "$CLONE" && bash "$TMP/ff.sh") > "$1" 2>&1
  RC=$?
}

base_sha() { git -C "$BARE" rev-parse refs/heads/main; }

# --- rows ----------------------------------------------------------------------
# row 1: a linear head on top of the base is pushed
new_fixture r1
commit_file a; git -C "$CLONE" push -q origin main
commit_file b1; commit_file b2
HEAD_SHA=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin "$HEAD_SHA:refs/pull/7/head"
make_script "$HEAD_SHA"
run_block "$TMP/r1.out"
if [ "$RC" = 0 ] && [ "$(base_sha)" = "$HEAD_SHA" ]; then
  ok "ff: a linear head on top of the base is pushed"
else
  bad "ff: a linear head on top of the base is pushed (rc=$RC, base=$(base_sha), want $HEAD_SHA)"
  cat "$TMP/r1.out"
fi

# row 2: a head that merged the base in is stopped, though the base is its ancestor
new_fixture r2
commit_file a; git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -b feature
commit_file x
git -C "$CLONE" checkout -q main
commit_file b; git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q feature
git -C "$CLONE" merge -q --no-edit main
commit_file y
HEAD_SHA=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin "$HEAD_SHA:refs/pull/7/head"
BASE_BEFORE=$(base_sha)
if ! git -C "$CLONE" merge-base --is-ancestor refs/heads/main "$HEAD_SHA"; then
  bad "ff: a head that merged the base in is stopped, though the base is its ancestor (positive control: base is not an ancestor)"
else
  make_script "$HEAD_SHA"
  run_block "$TMP/r2.out"
  if [ "$RC" != 0 ] && grep -qF 'STOP: merge commit' "$TMP/r2.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
    ok "ff: a head that merged the base in is stopped, though the base is its ancestor"
  else
    bad "ff: a head that merged the base in is stopped, though the base is its ancestor (rc=$RC, base unmoved=$([ "$(base_sha)" = "$BASE_BEFORE" ] && echo yes || echo no))"
    cat "$TMP/r2.out"
  fi
fi

# row 3: a base that moved past the head is stopped
new_fixture r3
commit_file a; git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -b feature
commit_file h1; commit_file h2
HEAD_SHA=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin "$HEAD_SHA:refs/pull/7/head"
git -C "$CLONE" checkout -q main
commit_file b; git -C "$CLONE" push -q origin main
BASE_BEFORE=$(base_sha)
make_script "$HEAD_SHA"
run_block "$TMP/r3.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: base moved' "$TMP/r3.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: a base that moved past the head is stopped"
else
  bad "ff: a base that moved past the head is stopped (rc=$RC)"
  cat "$TMP/r3.out"
fi

# row 4: a head that is not the reviewed commit is stopped
new_fixture r4
commit_file a; git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -b feature
commit_file h1
REVIEWED_SHA=$(git -C "$CLONE" rev-parse HEAD)
commit_file h2
NEWER_SHA=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin "$NEWER_SHA:refs/pull/7/head"
BASE_BEFORE=$(base_sha)
make_script "$REVIEWED_SHA"
run_block "$TMP/r4.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: head moved' "$TMP/r4.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: a head that is not the reviewed commit is stopped"
else
  bad "ff: a head that is not the reviewed commit is stopped (rc=$RC)"
  cat "$TMP/r4.out"
fi

# row 5: a refused push fails and leaves the base alone
new_fixture r5
commit_file a; git -C "$CLONE" push -q origin main
commit_file b1; commit_file b2
HEAD_SHA=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin "$HEAD_SHA:refs/pull/7/head"
printf '#!/bin/sh\nexit 1\n' > "$BARE/hooks/pre-receive"
chmod +x "$BARE/hooks/pre-receive"
BASE_BEFORE=$(base_sha)
make_script "$HEAD_SHA"
run_block "$TMP/r5.out"
if [ "$RC" != 0 ] && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: a refused push fails and leaves the base alone"
else
  bad "ff: a refused push fails and leaves the base alone (rc=$RC)"
  cat "$TMP/r5.out"
fi

# row 6: a PR that does not exist is stopped
new_fixture r6
commit_file a; git -C "$CLONE" push -q origin main
commit_file b1
HEAD_SHA=$(git -C "$CLONE" rev-parse HEAD)
BASE_BEFORE=$(base_sha)
make_script "$HEAD_SHA"
run_block "$TMP/r6.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: fetch failed' "$TMP/r6.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: a PR that does not exist is stopped"
else
  bad "ff: a PR that does not exist is stopped (rc=$RC)"
  cat "$TMP/r6.out"
fi

# row 7: the block never forces, and the bullet keeps its guardrails
pushline=$(grep -E '^ *git push' "$TMP/block.raw")
forced=""
case "$pushline" in
  *--force*|*" -f"*|*--no-verify*|*+*) forced=yes ;;
esac
folded=$(tr '\n' ' ' < "$SKILL" | tr -s ' ')
missing=""
for phrase in \
  'Try the rebase merge first' \
  'its failed merge step is that attempt' \
  'never with force' \
  'the ancestor check alone lets it through' \
  'is final: ask the owner' \
  'must read `MERGED`'; do
  case "$folded" in
    *"$phrase"*) ;;
    *) missing="$missing [$phrase]" ;;
  esac
done
if [ -z "$forced" ] && [ -z "$missing" ] && [ -n "$pushline" ]; then
  ok "ff: the block never forces, and the bullet keeps its guardrails"
else
  bad "ff: the block never forces, and the bullet keeps its guardrails (forced=$forced missing=$missing push-line-found=$([ -n "$pushline" ] && echo yes || echo no))"
fi

exit $fail
