#!/bin/bash
# Fixture check for bin/checkout-hold and the reference-transaction hook it writes:
# while a main checkout is held, a pull or merge that would move its files is
# refused with our own line and leaves the files, the index and HEAD as they
# were; fetch, worktree add and the linked-worktree work still go through.
# Usage: tests/checkout-hold.probe.sh   (from anywhere)

set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
CH="$ROOT/plugins/seyag/bin/checkout-hold"
SGH="$ROOT/plugins/seyag/bin/seyag-git-hooks"

T=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'rm -rf "$T"' EXIT
# Hermetic: own HOME and XDG dirs, a fixture global git config with a name and
# email, no system config, and no inherited live-checkout bypass.
mkdir -p "$T/home" "$T/xdg-config" "$T/xdg-data"
export HOME="$T/home" XDG_CONFIG_HOME="$T/xdg-config" XDG_DATA_HOME="$T/xdg-data"
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$T"
unset CLAUDE_PROJECT_DIR SYG_ALLOW_LIVE_CHECKOUT SYG_CONFIG SYG_PRIVATE_TERMS_FILE
printf '[user]\n\tname = Probe Fixture\n\temail = probe@example.invalid\n' >"$GIT_CONFIG_GLOBAL"

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }
content() { cat "$1/tracked.txt" 2>/dev/null; }

# Fixture: an origin with v1, clones taken at v1, then origin moves to v2 so
# every clone is one fast-forward behind. live-wt is a linked worktree of live.
ORIGIN="$T/origin.git"
SEED="$T/seed"
LIVE="$T/live"
WT="$T/live-wt"
git init -q --bare -b main "$ORIGIN"
git init -q -b main "$SEED"
printf 'v1\n' >"$SEED/tracked.txt"
git -C "$SEED" add tracked.txt
git -C "$SEED" commit -q -m v1
git -C "$SEED" push -q "$ORIGIN" main
for n in live live-c live-l live-b live-r live-h live-m live-d live-w; do
  git clone -q "$ORIGIN" "$T/$n" 2>/dev/null
done
git -C "$LIVE" worktree add -q -b feat "$WT" main
git -C "$T/live-w" worktree add -q -b feat-w "$T/live-w-wt" main
printf 'v2\n' >"$SEED/tracked.txt"
git -C "$SEED" commit -q -a -m v2
git -C "$SEED" push -q "$ORIGIN" main
if [ "$(content "$LIVE")" != v1 ] || [ "$(content "$T/live-c")" != v1 ] || [ ! -d "$WT" ] || [ ! -d "$T/live-w-wt" ]; then
  echo "FAIL [setup]: fixture repos did not build"
  exit 1
fi

# untouched LABEL RC DIR HEAD ERR: a refusal left the file at v1, the tree and
# index clean, HEAD where it was, and printed our own line (not git's wording).
untouched() {
  local label=$1 rc=$2 dir=$3 head=$4 err=$5 c st now
  c=$(content "$dir")
  st=$(git -C "$dir" status --porcelain)
  now=$(git -C "$dir" rev-parse HEAD)
  if [ "$rc" != 0 ] && [ "$c" = v1 ] && [ -z "$st" ] && [ "$now" = "$head" ] \
    && grep -qF 'checkout-hold: refused: this checkout is held' "$err"; then
    ok "$label"
  else
    bad "$label: rc=$rc content=[$c] status=[$st] head=$now (was $head) stderr=[$(cat "$err")]"
  fi
}

# --- control: no hold, the pull goes through ---------------------------------
git -C "$T/live-c" pull --ff-only >/dev/null 2>"$T/err"; rc=$?
if [ "$rc" = 0 ] && [ "$(content "$T/live-c")" = v2 ]; then
  ok "control: with no hold, pull --ff-only updates the file"
else
  bad "control: with no hold, pull --ff-only: rc=$rc content=[$(content "$T/live-c")] stderr=[$(cat "$T/err")]"
fi

# --- set from a linked worktree holds the main tree --------------------------
"$CH" set --repo "$T/live-w-wt" "linked reason" >/dev/null 2>"$T/err"; rc=$?
if [ "$rc" = 0 ] && [ -f "$T/live-w/.git/seyag-checkout-hold" ] \
  && [ ! -e "$T/live-w/.git/worktrees/feat-w/seyag-checkout-hold" ]; then
  ok "set from a linked worktree holds the main tree"
else
  bad "set from a linked worktree: rc=$rc stderr=[$(cat "$T/err")]"
fi

# --- held: the main checkout of live ------------------------------------------
"$CH" set --repo "$LIVE" "freeze for release review" >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] || bad "held setup: set --repo LIVE rc=$rc stderr=[$(cat "$T/err")]"
head=$(git -C "$LIVE" rev-parse HEAD)

git -C "$LIVE" pull --ff-only >/dev/null 2>"$T/err"; rc=$?
untouched "held: pull --ff-only is refused, files untouched" "$rc" "$LIVE" "$head" "$T/err"

git -C "$LIVE" pull --ff-only -n >/dev/null 2>"$T/err"; rc=$?
untouched "held: pull --ff-only -n is refused, files untouched" "$rc" "$LIVE" "$head" "$T/err"

git -C "$LIVE" merge --ff-only origin/main >/dev/null 2>"$T/err"; rc=$?
untouched "held: merge --ff-only is refused, files untouched" "$rc" "$LIVE" "$head" "$T/err"

git -C "$LIVE" pull --ff-only >/dev/null 2>"$T/err"
if grep -qF 'checkout-hold: refused: this checkout is held: freeze for release review' "$T/err"; then
  ok "held: the refusal names the reason"
else
  bad "held: the refusal names the reason: stderr=[$(cat "$T/err")]"
fi

git -C "$LIVE" fetch -q origin >/dev/null 2>"$T/err"; rc=$?
if [ "$rc" = 0 ]; then ok "held: git fetch still works"; else bad "held: git fetch rc=$rc stderr=[$(cat "$T/err")]"; fi

git -C "$LIVE" worktree add -q -b feat-held "$T/live-held-wt" origin/main >/dev/null 2>"$T/err"; rc=$?
if [ "$rc" = 0 ] && [ "$(content "$T/live-held-wt")" = v2 ] && [ "$(content "$LIVE")" = v1 ]; then
  ok "held: git worktree add still works"
else
  bad "held: git worktree add: rc=$rc stderr=[$(cat "$T/err")]"
fi

git -C "$WT" merge --ff-only origin/main >/dev/null 2>"$T/err"; rc=$?
if [ "$rc" = 0 ] && [ "$(content "$WT")" = v2 ] && [ "$(content "$LIVE")" = v1 ]; then
  ok "held: a merge inside a linked worktree still works"
else
  bad "held: a merge inside a linked worktree: rc=$rc wt=[$(content "$WT")] live=[$(content "$LIVE")] stderr=[$(cat "$T/err")]"
fi

git -C "$WT" reset -q --hard HEAD~1 >/dev/null 2>"$T/err"; rc=$?
if [ "$rc" = 0 ] && [ "$(content "$WT")" = v1 ] && [ "$(content "$LIVE")" = v1 ]; then
  ok "held: a hard reset inside a linked worktree still works"
else
  bad "held: a hard reset inside a linked worktree: rc=$rc wt=[$(content "$WT")] stderr=[$(cat "$T/err")]"
fi

# --- SYG_ALLOW_LIVE_CHECKOUT=1 is the owner's bypass (live-b, its own hold) ---
"$CH" set --repo "$T/live-b" "bypass reason" >/dev/null 2>"$T/err"
SYG_ALLOW_LIVE_CHECKOUT=1 git -C "$T/live-b" pull --ff-only >/dev/null 2>"$T/err"; rc=$?
if [ "$rc" = 0 ] && [ "$(content "$T/live-b")" = v2 ]; then
  ok "held: SYG_ALLOW_LIVE_CHECKOUT=1 lets the pull through"
else
  bad "held: SYG_ALLOW_LIVE_CHECKOUT=1: rc=$rc content=[$(content "$T/live-b")] stderr=[$(cat "$T/err")]"
fi

# --- lifted: the hold goes, the hook goes with it -----------------------------
"$CH" set --repo "$T/live-l" "temporary" >/dev/null 2>"$T/err"
"$CH" lift --repo "$T/live-l" >/dev/null 2>"$T/err"; rc=$?
git -C "$T/live-l" pull --ff-only >/dev/null 2>"$T/err"; prc=$?
if [ "$rc" = 0 ] && [ ! -e "$T/live-l/.git/seyag-checkout-hold" ] \
  && [ ! -e "$T/live-l/.git/hooks/reference-transaction" ] \
  && [ "$prc" = 0 ] && [ "$(content "$T/live-l")" = v2 ]; then
  ok "lifted: pull --ff-only updates the file and the hook is gone"
else
  bad "lifted: lift rc=$rc pull rc=$prc content=[$(content "$T/live-l")] stderr=[$(cat "$T/err")]"
fi

# --- a repo's own reference-transaction hook is never touched -----------------
mkdir -p "$T/live-r/.git/hooks"
printf '#!/bin/sh\nexit 0\n' >"$T/live-r/.git/hooks/reference-transaction"
chmod 755 "$T/live-r/.git/hooks/reference-transaction"
cp "$T/live-r/.git/hooks/reference-transaction" "$T/own-hook.saved"
"$CH" set --repo "$T/live-r" "own hook reason" >/dev/null 2>"$T/err"; rc=$?
own_status=$("$CH" status --repo "$T/live-r")
if [ "$rc" = 0 ] && cmp -s "$T/own-hook.saved" "$T/live-r/.git/hooks/reference-transaction" \
  && grep -qF "is the repo's own hook; a pull from a plain terminal is NOT refused (live-checkout-guard still refuses it in an agent session, if this is one of its live checkouts)" "$T/err" \
  && grep -qx 'held: own hook reason' <<<"$own_status"; then
  ok "a repo's own hook is kept, with a warning"
else
  bad "a repo's own hook: rc=$rc stderr=[$(cat "$T/err")]"
fi
"$CH" lift --repo "$T/live-r" >/dev/null 2>&1; rc=$?
if [ "$rc" = 0 ] && cmp -s "$T/own-hook.saved" "$T/live-r/.git/hooks/reference-transaction" \
  && [ ! -e "$T/live-r/.git/seyag-checkout-hold" ]; then
  ok "lift leaves a repo's own hook alone"
else
  bad "lift leaves a repo's own hook alone: rc=$rc"
fi

# --- another repo-local core.hooksPath gets a warning -------------------------
mkdir -p "$T/custom-hooks"
git -C "$T/live-h" config core.hooksPath "$T/custom-hooks"
"$CH" set --repo "$T/live-h" "custom reason" >/dev/null 2>"$T/err"; rc=$?
if [ "$rc" = 0 ] && [ -f "$T/live-h/.git/seyag-checkout-hold" ] && grep -qF 'warning:' "$T/err"; then
  ok "another repo-local hooksPath gets a warning"
else
  bad "another repo-local hooksPath: rc=$rc stderr=[$(cat "$T/err")]"
fi

# --- a repo's own hook that is a dangling symlink is its own hook too ---------
ln -sfn "$T/gone-hook" "$T/live-r/.git/hooks/reference-transaction"
"$CH" set --repo "$T/live-r" "symlink reason" >/dev/null 2>"$T/err"; rc=$?
if [ "$rc" = 0 ] && [ "$(readlink "$T/live-r/.git/hooks/reference-transaction")" = "$T/gone-hook" ] \
  && grep -qF "is the repo's own hook" "$T/err"; then
  ok "a dangling symlink hook is kept, with a warning"
else
  bad "a dangling symlink hook: rc=$rc stderr=[$(cat "$T/err")]"
fi

# --- reason storage: one line, collapsed, cut to 500 characters ---------------
"$CH" set --repo "$T/live-m" "$(printf 'first line\n\tsecond   line')" >/dev/null 2>"$T/err"; rc=$?
m=$(cat "$T/live-m/.git/seyag-checkout-hold" 2>/dev/null)
n=$(wc -l <"$T/live-m/.git/seyag-checkout-hold" 2>/dev/null)
if [ "$rc" = 0 ] && [ "$m" = "first line second line" ] && [ "$n" = 1 ]; then
  ok "a multi-line reason is stored as one line"
else
  bad "a multi-line reason: rc=$rc marker=[$m] lines=$n"
fi
long=$(printf 'x%.0s' $(seq 1 600))
"$CH" set --repo "$T/live-m" "$long" >/dev/null 2>"$T/err"
m=$(cat "$T/live-m/.git/seyag-checkout-hold" 2>/dev/null)
if [ "${#m}" = 500 ]; then ok "a reason over 500 characters is cut to 500"; else bad "a reason over 500 characters: length ${#m}"; fi

# --- status: held and not held ------------------------------------------------
st_held=$("$CH" status --repo "$T/live-m" 2>/dev/null); rc1=$?
"$CH" lift --repo "$T/live-m" >/dev/null 2>&1
st_free=$("$CH" status --repo "$T/live-m" 2>/dev/null); rc2=$?
if [ "$rc1" = 0 ] && [ "$rc2" = 0 ] && [ "${st_held:0:6}" = "held: " ] && [ "$st_free" = "not held" ]; then
  ok "status reports held and not held"
else
  bad "status: held=[$st_held] rc=$rc1 free=[$st_free] rc=$rc2"
fi

# --- usage errors exit 2, a non-repo exits 1 ----------------------------------
u_fail=""
"$CH" set --repo "$T/live-m" >/dev/null 2>&1; [ $? = 2 ] || u_fail="$u_fail no-reason"
"$CH" set --repo "$T/live-m" "   " >/dev/null 2>&1; [ $? = 2 ] || u_fail="$u_fail blank"
"$CH" set --repo "$T/live-m" --bogus x >/dev/null 2>&1; [ $? = 2 ] || u_fail="$u_fail unknown-option"
"$CH" set --repo "$T/live-m" one two >/dev/null 2>&1; [ $? = 2 ] || u_fail="$u_fail extra-arg"
"$CH" lift --repo "$T/live-m" extra >/dev/null 2>&1; [ $? = 2 ] || u_fail="$u_fail lift-extra"
"$CH" status --repo >/dev/null 2>&1; [ $? = 2 ] || u_fail="$u_fail missing-dir"
mkdir -p "$T/plain"
"$CH" set --repo "$T/plain" "reason" >/dev/null 2>&1; nr1=$?
"$CH" status --repo "$T/plain" >/dev/null 2>&1; nr2=$?
if [ -z "$u_fail" ] && [ "$nr1" = 1 ] && [ "$nr2" = 1 ]; then
  ok "usage errors exit 2, not a repo exits 1"
else
  bad "usage errors: failed rows=[$u_fail] not-a-repo rc=$nr1/$nr2"
fi

# --- the dispatcher forwards the hook to the held repo (last: it sets the global hooksPath)
"$SGH" install --global >/dev/null 2>"$T/err"; rc=$?
if [ "$rc" != 0 ]; then
  bad "dispatcher setup: seyag-git-hooks install --global rc=$rc stderr=[$(cat "$T/err")]"
else
  "$CH" set --repo "$T/live-d" "dispatcher reason" >/dev/null 2>"$T/set.err"; srs=$?
  head=$(git -C "$T/live-d" rev-parse HEAD)
  git -C "$T/live-d" pull --ff-only >/dev/null 2>"$T/err"; rc=$?
  if [ "$srs" = 0 ] && ! grep -qF 'warning' "$T/set.err"; then
    untouched "the hold runs through the seyag dispatcher" "$rc" "$T/live-d" "$head" "$T/err"
  else
    bad "the hold runs through the seyag dispatcher: set rc=$srs stderr=[$(cat "$T/set.err")]"
  fi
fi

[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
