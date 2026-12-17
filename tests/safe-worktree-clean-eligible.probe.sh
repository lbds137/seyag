#!/bin/bash
# pr-merged resolution (PM1-PM10, L7) and --apply-eligible checks (P48) for bin/safe-worktree-clean.
# One of four files split from tests/safe-worktree-clean-apply-hold.probe.sh for parallel runs (the others:
# tests/safe-worktree-clean-{apply-hold,hold-refs,blast-radius}.probe.sh). The fixture and shared helpers
# come from tests/safe-worktree-clean-fixture.sh.
# Usage: tests/safe-worktree-clean-eligible.probe.sh   (from anywhere)

REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/safe-worktree-clean-fixture.sh
. "$REPO_TESTS/safe-worktree-clean-fixture.sh" || { echo "FAIL: cannot source tests/safe-worktree-clean-fixture.sh"; exit 1; }

# --- pr-merged resolution and --apply-eligible (PM1-PM10, L7, P48). ---

phase_pm() {
local PMB PMREPO PMW PMW2 PMH PMJ out rc got n pm9c
# PM1-PM10 + L7: the pr-merged resolution. A stub `gh` on PATH answers the forge call: it logs its
# argv to $GH_STUB_LOG, exits $GH_STUB_RC when that is non-zero, else prints $GH_STUB_JSON.
PMB="$T/pmbin"
mkdir -p "$PMB"
cat > "$PMB/gh" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "${GH_STUB_LOG:-/dev/null}"
[ "${GH_STUB_RC:-0}" -eq 0 ] || exit "$GH_STUB_RC"
cat "$GH_STUB_JSON"
STUB
chmod +x "$PMB/gh" && [ -x "$PMB/gh" ] || bad "PM setup: stub gh"
pm_json() { # $1 file, $2 head sha, $3 base ref, $4 merged_at json literal
  printf '[{"number":7,"state":"closed","head":{"sha":"%s"},"base":{"ref":"%s"},"merged_at":%s}]\n' "$2" "$3" "$4" > "$1"
}
# A repo whose https-shaped origin lets the remote URL parse (nothing in swc fetches), with one
# tree holding one commit beyond origin/main. Sets PMREPO, PMW (the tree) and PMH (its HEAD).
pm_repo() { # $1 name, $2 tree name (default t), $3 start point (default origin/main)
  mk_repo "$1" && [ -d "$T/$1" ] || bad "PM setup: mk_repo $1"
  PMREPO="$T/$1"
  git -C "$PMREPO" remote set-url origin https://example.invalid/o/r.git
  add_tree "$1" "${2:-t}" "${3:-origin/main}" && PMW="$PMREPO/.claude/worktrees/${2:-t}" && [ -d "$PMW" ] || bad "PM setup: add_tree $1"
  echo "pm-$1" > "$PMW/n.txt" && git -C "$PMW" add n.txt && git -C "$PMW" commit -qm "pm work" || bad "PM setup: commit $1"
  PMH=$(git -C "$PMW" rev-parse HEAD)
}
pm_run() { # args to the tool; PATH has the stub unless PM_PATH is set; prints stdout
  PATH="${PM_PATH:-$PMB:$PATH}" GH_STUB_JSON="$PMJ" GH_STUB_LOG="${PM_LOG:-$T/pm.log}" "$TOOL" --repo "$PMREPO" "$@"
}
PMJ="$T/pm.json"

# PM1 match: one pr-merged reason, approvable, not commit-carrying; the call names the host,
# owner/repo and full sha; --apply-eligible with pr-merged eligible removes the tree and the
# backup bundles the branch.
pm_repo pm1 t
pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
rm -f "$T/pm.log"
out=$(pm_run --json); got=$(verdict "$out" t)
n=$(python3 -c 'import json,sys; print(len(json.loads(sys.argv[1]).get("hold_plan_commit_carrying") or []))' "$out")
if [ "$got" = "HOLD:pr-merged" ] && [ "$(approvable_of "$out" t)" = "True" ] && [ "$n" = 0 ] \
  && [ "$(reason_msg "$out" t)" = "HEAD ${PMH:0:12} is the head commit of PR #7, merged into main" ] \
  && [ "$(cat "$T/pm.log")" = "api --hostname example.invalid repos/o/r/commits/$PMH/pulls" ]; then
  ok "PM1: matching merged PR -> HOLD:pr-merged, approvable, not commit-carrying, one gh call with host/repo/sha"
else
  bad "PM1: got '$got', carrying=$n, msg='$(reason_msg "$out" t)', log='$(cat "$T/pm.log" 2>/dev/null)'"
fi
out=$(SYG_WORKTREE_ELIGIBLE_REASONS="pr-merged" SYG_WORKTREE_BACKUP_DIR="$T/bkpm1" pm_run --apply-eligible); rc=$?
shopt -s nullglob
PMBK=("$T/bkpm1"/*/pm1--t--[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f])
shopt -u nullglob
if [ "$rc" -eq 0 ] && [ ! -e "$PMW" ] && [ "${#PMBK[@]}" -eq 1 ] && [ -s "${PMBK[0]}/branch.bundle" ]; then
  ok "PM1: --apply-eligible with pr-merged eligible removes the tree and writes a backup with branch.bundle"
else
  bad "PM1: eligible removal (rc=$rc, tree=$([ -e "$PMW" ] && echo kept || echo gone), backups=${#PMBK[@]})"; printf '%s\n' "$out"
fi

# PM1 under tr_TR: the host class [A-Za-z0-9.-] must still match the i in example.invalid (TASK-374).
# shellcheck source=tests/tr-locale.sh
. "$REPO_TESTS/tr-locale.sh"
if syg_tr_locale "$T/pmtrloc"; then
  pm_repo pmtr t
  pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
  rm -f "$T/pm.log"
  out=$( export "${SYG_TR_ENV[@]}"; pm_run --json ); got=$(verdict "$out" t)
  if [ "$got" = "HOLD:pr-merged" ] && [ "$(cat "$T/pm.log" 2>/dev/null)" = "api --hostname example.invalid repos/o/r/commits/$PMH/pulls" ]; then
    ok "PM1 tr_TR: the remote URL parses (host with an i), HOLD:pr-merged"
  else
    bad "PM1 tr_TR: got '$got', log='$(cat "$T/pm.log" 2>/dev/null)'"
  fi
elif syg_tr_required; then
  bad "PM1 tr_TR: no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the Turkish-locale rows"
else
  echo "skip: PM1 tr_TR: no tr_TR locale on this host"
fi

# PM2 negatives: each leaves the tree HOLD:unmerged (a failure never changes a reason).
pm_repo pm2 t
pm_neg() { # $1 label, $2 want log lines ("any" or 0)
  rm -f "$T/pm.log"
  out=$(pm_run --json 2>"$T/pm.err"); got=$(verdict "$out" t)
  if [ "$got" = "HOLD:unmerged" ] && { [ "$2" = any ] || [ ! -s "$T/pm.log" ]; } && [ ! -s "$T/pm.err" ]; then
    ok "PM2$1: stays HOLD:unmerged with no stderr"
  else
    bad "PM2$1: got '$got' (log lines: $(wc -l < "$T/pm.log" 2>/dev/null), err='$(cat "$T/pm.err")')"
  fi
}
pm_json "$PMJ" "0000000000000000000000000000000000000000" main '"2026-11-20T00:00:00Z"'; pm_neg "(a) other head sha" any
pm_json "$PMJ" "$PMH" main null; pm_neg "(b) merged_at null" any
pm_json "$PMJ" "$PMH" develop '"2026-11-20T00:00:00Z"'; pm_neg "(c) other base.ref" any
pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
GH_STUB_RC=1 pm_neg "(d) gh exits 1" any
printf 'not json\n' > "$PMJ"; pm_neg "(e) non-JSON" any
# (f) no gh at all: a PATH of symlinks to every executable on the real PATH except gh, made by
# one batched `ln -s -t` (the first PATH directory wins per basename). The method is checked
# first: `command -v gh` must fail in that PATH.
mkdir -p "$T/pmnogh"
declare -A pm_seen=()
pm_targets=()
IFS=: read -ra pm_dirs <<< "$PATH"
for d in "${pm_dirs[@]}"; do
  [ -d "$d" ] || continue
  for f in "$d"/*; do
    [ -x "$f" ] && [ -f "$f" ] || continue
    [ "${f##*/}" = gh ] && continue
    [ -n "${pm_seen[${f##*/}]:-}" ] && continue
    pm_seen[${f##*/}]=1
    pm_targets+=("$f")
  done
done
[ ${#pm_targets[@]} -eq 0 ] || ln -s -t "$T/pmnogh" -- "${pm_targets[@]}" || bad "PM2(f) setup: batched ln failed"
pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
if PATH="$T/pmnogh" bash -c 'command -v gh' >/dev/null 2>&1; then bad "PM2(f) setup: gh still on the filtered PATH"; fi
PM_PATH="$T/pmnogh" pm_neg "(f) no gh on PATH" any
rm -f "$T/pm.log"
out=$(SYG_WORKTREE_PR_CHECK=0 pm_run --json 2>"$T/pm.err"); got=$(verdict "$out" t)
if [ "$got" = "HOLD:unmerged" ] && [ ! -e "$T/pm.log" ]; then
  ok "PM2(g): SYG_WORKTREE_PR_CHECK=0 stays HOLD:unmerged and the stub log shows no call"
else
  bad "PM2(g): got '$got', log=$([ -e "$T/pm.log" ] && echo present || echo absent)"
fi
# SYG_WORKTREE_PR_CHECK=1 reports a failure on stderr, in the documented shape.
printf 'not json\n' > "$PMJ"
out=$(SYG_WORKTREE_PR_CHECK=1 pm_run --json 2>"$T/pm.err"); got=$(verdict "$out" t)
if [ "$got" = "HOLD:unmerged" ] && [ "$(cat "$T/pm.err")" = "safe-worktree-clean: pr check: .claude/worktrees/t: gh api output is not a JSON array" ]; then
  ok "PM2(h): SYG_WORKTREE_PR_CHECK=1 prints the failure on stderr, reasons unchanged"
else
  bad "PM2(h): got '$got', err='$(cat "$T/pm.err")'"
fi

# PM3 unmerged + untracked-new -> pr-merged + untracked-new; with only pr-merged eligible it is
# demoted and kept.
pm_repo pm3 t
echo u > "$PMW/u.txt"
pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
out=$(pm_run --json); got=$(verdict "$out" t)
if [ "$got" = "HOLD:pr-merged,untracked-new" ] && [ "$(approvable_of "$out" t)" = "True" ]; then
  ok "PM3: unmerged + untracked-new -> pr-merged + untracked-new, approvable"
else
  bad "PM3: got '$got'"
fi
out=$(SYG_WORKTREE_ELIGIBLE_REASONS="pr-merged" SYG_WORKTREE_BACKUP_DIR="$T/bkpm3" pm_run --apply-eligible); rc=$?
if [ "$rc" -eq 0 ] && [ -f "$PMW/u.txt" ] && [ ! -e "$T/bkpm3" ] \
  && grep -qF '  not eligible: .claude/worktrees/t (untracked-new)' <<<"$out"; then
  ok "PM3: eligible=pr-merged only demotes the tree (untracked-new) and keeps it"
else
  bad "PM3: demotion (rc=$rc)"; printf '%s\n' "$out"
fi

# PM4 unmerged + dirty: not in the allowed set, so the forge is not asked.
pm_repo pm4 t
echo changed >> "$PMW/a.txt"
pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
rm -f "$T/pm.log"
out=$(pm_run --json); got=$(verdict "$out" t)
if [ "$got" = "HOLD:unmerged,dirty" ] && [ ! -e "$T/pm.log" ]; then
  ok "PM4: unmerged + dirty stays HOLD:unmerged,dirty and the stub is never called"
else
  bad "PM4: got '$got', log=$([ -e "$T/pm.log" ] && echo present || echo absent)"
fi

# PM5 a plan id taken with the stub matching does not survive the stub failing: the recomputed
# plan differs (unmerged again), so --apply-hold exits 2 and removes nothing.
pm_repo pm5 t
pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
out=$(pm_run --json); PLAN=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["hold_plan"] or "")' "$out")
[ -n "$PLAN" ] || bad "PM5 setup: plan id"
out=$(GH_STUB_RC=1 SYG_WORKTREE_BACKUP_DIR="$T/bkpm5" pm_run --apply-hold "$PLAN" 2>&1); rc=$?
if [ "$rc" -eq 2 ] && [ -d "$PMW" ] && [ ! -e "$T/bkpm5" ]; then
  ok "PM5: plan id taken with a matching stub, applied with the stub failing -> exit 2, nothing removed"
else
  bad "PM5: rc=$rc, tree=$([ -d "$PMW" ] && echo kept || echo gone)"; printf '%s\n' "$out"
fi

# PM6 refs: a refs/worktree tip that is an ancestor of the merged head drops worktree-refs; a
# tip on an orphan commit keeps it. The ancestor case needs a DETACHED tree: for a tree on a
# branch, an ancestor of its own HEAD is already reachable from the branch the tool's rev-list
# sees, so it never holds worktree-refs in the first place.
mk_repo pm6a && PMREPO="$T/pm6a" && PMW="$PMREPO/.claude/worktrees/t" || bad "PM6 setup: mk_repo"
git -C "$PMREPO" remote set-url origin https://example.invalid/o/r.git
git -C "$PMREPO" worktree add -q --detach "$PMW" origin/main && [ -d "$PMW" ] || bad "PM6 setup: detached tree"
echo first > "$PMW/n.txt" && git -C "$PMW" add n.txt && git -C "$PMW" commit -qm "pm first" || bad "PM6 setup: first commit"
echo second > "$PMW/n2.txt" && git -C "$PMW" add n2.txt && git -C "$PMW" commit -qm "pm second" || bad "PM6 setup: second commit"
PMH=$(git -C "$PMW" rev-parse HEAD)
git -C "$PMW" update-ref refs/worktree/x "$(git -C "$PMW" rev-parse HEAD~1)" || bad "PM6 setup: ref x"
pm_json "$PMJ" "$PMH" main null
out=$(pm_run --json); got=$(verdict "$out" t)
[ "$got" = "HOLD:detached-unreferenced,worktree-refs" ] || bad "PM6 setup: pre-check got '$got'"
pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
out=$(pm_run --json); got=$(verdict "$out" t)
if [ "$got" = "HOLD:pr-merged" ]; then
  ok "PM6: refs/worktree tip at an ancestor of the merged head drops worktree-refs"
else
  bad "PM6: ancestor ref got '$got'"
fi
pm_repo pm6b t
orphan=$(git -C "$PMW" commit-tree "$(git -C "$PMW" hash-object -t tree -w /dev/null)" -m orphan)
git -C "$PMW" update-ref refs/worktree/y "$orphan" || bad "PM6 setup: ref y"
pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
out=$(pm_run --json); got=$(verdict "$out" t)
if [ "$got" = "HOLD:pr-merged,worktree-refs" ]; then
  ok "PM6: refs/worktree tip at an orphan commit keeps worktree-refs beside pr-merged"
else
  bad "PM6: orphan ref got '$got'"
fi

# PM7 a local-path remote is no forge URL: gh is never called, the tree stays unmerged.
mk_repo pm7 && PMREPO="$T/pm7" && add_tree pm7 t && PMW="$PMREPO/.claude/worktrees/t" || bad "PM7 setup"
echo pm7 > "$PMW/n.txt" && git -C "$PMW" add n.txt && git -C "$PMW" commit -qm "pm7" || bad "PM7 setup: commit"
PMH=$(git -C "$PMW" rev-parse HEAD)
pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
rm -f "$T/pm.log"
out=$(pm_run --json); got=$(verdict "$out" t)
if [ "$got" = "HOLD:unmerged" ] && [ ! -e "$T/pm.log" ]; then
  ok "PM7: a local-path remote leaves gh uncalled and the tree HOLD:unmerged"
else
  bad "PM7: got '$got', log=$([ -e "$T/pm.log" ] && echo present || echo absent)"
fi

# PM8 --base origin/develop: the PR's base.ref must be develop.
mk_repo pm8 && PMREPO="$T/pm8" || bad "PM8 setup"
git -C "$PMREPO" remote set-url origin https://example.invalid/o/r.git
git -C "$PMREPO" update-ref refs/remotes/origin/develop refs/remotes/origin/main
add_tree pm8 t origin/develop && PMW="$PMREPO/.claude/worktrees/t" && [ -d "$PMW" ] || bad "PM8 setup: add_tree"
echo pm8 > "$PMW/n.txt" && git -C "$PMW" add n.txt && git -C "$PMW" commit -qm "pm8" || bad "PM8 setup: commit"
PMH=$(git -C "$PMW" rev-parse HEAD)
pm_json "$PMJ" "$PMH" develop '"2026-11-20T00:00:00Z"'
out=$(pm_run --base origin/develop --json); got=$(verdict "$out" t)
[ "$got" = "HOLD:pr-merged" ] && ok "PM8: --base origin/develop with base.ref=develop -> pr-merged" || bad "PM8: develop got '$got'"
pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
out=$(pm_run --base origin/develop --json); got=$(verdict "$out" t)
[ "$got" = "HOLD:unmerged" ] && ok "PM8: --base origin/develop with base.ref=main stays unmerged" || bad "PM8: main got '$got'"

# PM9 remote URL forms: scp-like and ssh:// (with a user) resolve to the same host and repo as
# https; ssh:// with no user, a port and a nested path fail closed (gh never called).
pm9_url() { # $1 fixture name, $2 remote URL; leaves PMREPO/PMW/PMH set, the stub log removed
  pm_repo "$1" t
  git -C "$PMREPO" remote set-url origin "$2" || bad "PM9 setup: set-url $2"
  pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
  rm -f "$T/pm.log"
}
for pm9c in "a git@example.invalid:o/r.git" "b ssh://git@example.invalid/o/r"; do
  pm9_url "pm9${pm9c%% *}" "${pm9c#* }"
  out=$(pm_run --json); got=$(verdict "$out" t)
  if [ "$got" = "HOLD:pr-merged" ] && [ "$(cat "$T/pm.log" 2>/dev/null)" = "api --hostname example.invalid repos/o/r/commits/$PMH/pulls" ]; then
    ok "PM9(${pm9c%% *}): remote ${pm9c#* } -> pr-merged, one gh call with host/repo/sha"
  else
    bad "PM9(${pm9c%% *}): ${pm9c#* } got '$got', log='$(cat "$T/pm.log" 2>/dev/null)'"
  fi
done
for pm9c in "c1 ssh://example.invalid/o/r.git" "c2 ssh://git@example.invalid:22/o/r.git" "c3 https://example.invalid/g/sub/r.git"; do
  pm9_url "pm9${pm9c%% *}" "${pm9c#* }"
  out=$(pm_run --json); got=$(verdict "$out" t)
  if [ "$got" = "HOLD:unmerged" ] && [ ! -e "$T/pm.log" ]; then
    ok "PM9(${pm9c%% *}): remote ${pm9c#* } fails closed, gh uncalled, HOLD:unmerged"
  else
    bad "PM9(${pm9c%% *}): ${pm9c#* } got '$got', log=$([ -e "$T/pm.log" ] && echo present || echo absent)"
  fi
done
err=$(SYG_WORKTREE_PR_CHECK=1 pm_run --json 2>&1 >/dev/null)
[ "$err" = "safe-worktree-clean: pr check: .claude/worktrees/t: remote origin URL is not an http(s)://, ssh://user@host/ or user@host:owner/repo form" ] \
  && ok "PM9(c): SYG_WORKTREE_PR_CHECK=1 names the URL-shape failure on stderr" \
  || bad "PM9(c): stderr was '$err'"

# PM10 a gh api timeout (stub exit 124): the first tree pays it, later trees in the run skip the
# call, both stay HOLD:unmerged, and SYG_WORKTREE_PR_CHECK=1 reports both outcomes.
pm_repo pm10 t1
add_tree pm10 t2 && PMW2="$PMREPO/.claude/worktrees/t2" && [ -d "$PMW2" ] || bad "PM10 setup: add_tree t2"
echo pm10b > "$PMW2/n.txt" && git -C "$PMW2" add n.txt && git -C "$PMW2" commit -qm "pm10b" || bad "PM10 setup: commit t2"
pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
rm -f "$T/pm.log"
err=$(GH_STUB_RC=124 SYG_WORKTREE_PR_CHECK=1 pm_run --json 2>&1 >"$T/pm10.out"); out=$(cat "$T/pm10.out")
if [ "$(verdict "$out" t1)" = "HOLD:unmerged" ] && [ "$(verdict "$out" t2)" = "HOLD:unmerged" ] \
  && [ "$(wc -l < "$T/pm.log")" -eq 1 ] && [ "$(wc -l <<<"$err")" -eq 2 ] \
  && [ "$(grep -c ': gh api timed out after 20 s$' <<<"$err")" -eq 1 ] \
  && [ "$(grep -c ': skipped: an earlier gh api call timed out$' <<<"$err")" -eq 1 ]; then
  ok "PM10: first gh timeout skips the forge for the other tree: one gh call, one timeout note, one skip note"
else
  bad "PM10: t1='$(verdict "$out" t1)' t2='$(verdict "$out" t2)' log=$(wc -l < "$T/pm.log" 2>/dev/null) lines, stderr='$err'"
fi
# PM10b only a timeout or forced kill latches: an ordinary gh failure (exit 1) still lets the other tree call.
rm -f "$T/pm.log"; GH_STUB_RC=1 pm_run --json >/dev/null 2>&1
[ "$(wc -l < "$T/pm.log" 2>/dev/null)" = 2 ] && ok "PM10b: a non-timeout gh failure does not skip later trees: two gh calls" \
  || bad "PM10b: log=$(wc -l < "$T/pm.log" 2>/dev/null) lines, want 2"
# PM10c a forced kill (timeout exits 137 after -k 5 KILLs a TERM-ignoring gh) latches exactly like
# a timeout. A stub `timeout` on PATH logs its argv and exits 137 without running gh, so nothing waits.
pmto_stub() { # $1 dir: a `timeout` stub that logs argv to $TIMEOUT_STUB_LOG and exits $TIMEOUT_STUB_RC
  mkdir -p "$1" && cat > "$1/timeout" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "${TIMEOUT_STUB_LOG:-/dev/null}"
exit "${TIMEOUT_STUB_RC:-0}"
STUB
  chmod +x "$1/timeout" && [ -x "$1/timeout" ] || bad "PM10c setup: stub timeout"
}
T_PMTO="$T/pmto"
mkdir -p "$T_PMTO" && ln -sf "$PMB/gh" "$T_PMTO/gh" && pmto_stub "$T_PMTO" || bad "PM10c setup: pmto dir"
pm_repo pm10c t1
add_tree pm10c t2 && PMW2="$PMREPO/.claude/worktrees/t2" && [ -d "$PMW2" ] || bad "PM10c setup: add_tree t2"
echo pm10c > "$PMW2/n.txt" && git -C "$PMW2" add n.txt && git -C "$PMW2" commit -qm "pm10c" || bad "PM10c setup: commit t2"
pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
rm -f "$T/pm.log" "$T/pmto.log"
err=$(TIMEOUT_STUB_RC=137 TIMEOUT_STUB_LOG="$T/pmto.log" PM_PATH="$T_PMTO:$PATH" SYG_WORKTREE_PR_CHECK=1 pm_run --json 2>&1 >"$T/pm10c.out"); out=$(cat "$T/pm10c.out")
if [ "$(verdict "$out" t1)" = "HOLD:unmerged" ] && [ "$(verdict "$out" t2)" = "HOLD:unmerged" ] \
  && [ "$(wc -l < "$T/pmto.log" 2>/dev/null)" -eq 1 ] \
  && [[ "$(head -n1 "$T/pmto.log")" == "-k 5 20 gh api "* ]] \
  && [ "$(wc -l <<<"$err")" -eq 2 ] \
  && [ "$(grep -c ': gh api did not exit after TERM and was killed$' <<<"$err")" -eq 1 ] \
  && [ "$(grep -c ': skipped: an earlier gh api call timed out$' <<<"$err")" -eq 1 ]; then
  ok "PM10c: a forced kill (exit 137) latches like a timeout: one call with -k 5 20, one killed note, one skip note"
else
  bad "PM10c: t1='$(verdict "$out" t1)' t2='$(verdict "$out" t2)' timeout-log=$(wc -l < "$T/pmto.log" 2>/dev/null) lines '$(head -n1 "$T/pmto.log" 2>/dev/null)', stderr='$err'"
fi
# PM10d no `timeout` on PATH: the call is never made unbounded; the note names timeout and gh is
# never called. PATH holds symlinks to every executable of the original PATH (first dir wins),
# minus `timeout`, with the stub gh in front.
T_PMNT="$T/pmnotimeout"
mkdir -p "$T_PMNT"
IFS=: read -ra pmnt_dirs <<<"$PATH"
for d in "${pmnt_dirs[@]}"; do
  [ -d "$d" ] || continue
  ln -s "$d"/* "$T_PMNT/" 2>/dev/null
done
rm -f "$T_PMNT/timeout" && ln -sf "$PMB/gh" "$T_PMNT/gh" || bad "PM10d setup: pmnotimeout gh/timeout"
if [ ! -e "$T_PMNT/timeout" ] && [ -z "$(PATH="$T_PMNT" bash -c 'command -v timeout')" ] && [ -n "$(PATH="$T_PMNT" bash -c 'command -v gh')" ]; then
  pm_repo pm10d t
  pm_json "$PMJ" "$PMH" main '"2026-11-20T00:00:00Z"'
  rm -f "$T/pm.log"
  err=$(SYG_WORKTREE_PR_CHECK=1 PM_PATH="$T_PMNT" pm_run --json 2>&1 >"$T/pm10d.out"); out=$(cat "$T/pm10d.out")
  if [ "$(verdict "$out" t)" = "HOLD:unmerged" ] && [ ! -s "$T/pm.log" ] \
    && [ "$err" = "safe-worktree-clean: pr check: .claude/worktrees/t: timeout not found in PATH; gh api call skipped" ]; then
    ok "PM10d: no timeout on PATH -> note names timeout, gh never called, HOLD:unmerged"
  else
    bad "PM10d: got '$(verdict "$out" t)', gh log=$([ -e "$T/pm.log" ] && wc -l < "$T/pm.log" || echo absent), stderr='$err'"
  fi
else
  bad "PM10d setup: positive control failed (timeout on pmnotimeout PATH, or gh missing)"
fi

# L7 --only takes the repo-relative path the refusal line prints (run from the repo root, where
# that relative path resolves). The tool runs directly here, with no stub gh on PATH, so the
# forge lookup is switched off: a runner with a real gh must not reach the network.
pm_repo l7 t
PLAN=$(SYG_WORKTREE_PR_CHECK=0 "$TOOL" --repo "$PMREPO" --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["hold_plan"] or "")')
err=$(SYG_WORKTREE_PR_CHECK=0 SYG_WORKTREE_BACKUP_DIR="$T/bkl7" "$TOOL" --repo "$PMREPO" --apply-hold "$PLAN" 2>&1 >/dev/null)
relp=$(sed -n 's/.*commit-carrying tree \([^ ]*\) (.*/\1/p' <<<"$err")
out=$(cd "$PMREPO" && SYG_WORKTREE_PR_CHECK=0 "$TOOL" --repo "$PMREPO" --only "$relp" --json); rc=$?
if [ "$relp" = ".claude/worktrees/t" ] && [ "$rc" -eq 0 ] && [ "$(verdict "$out" t)" = "HOLD:unmerged" ]; then
  ok "L7: --only accepts the repo-relative path printed in the refusal line (from the repo root)"
else
  bad "L7: relp='$relp' rc=$rc got '$(verdict "$out" t)'"
fi

}
phase_pm

phase_74() {
local SW48A SW48B SW48C SW48DU SW48DD SW48E SW48EB SW48F SW48GA SW48GB SW48H
local out_48a rc_48a bk48a_dirs out_48b rc_48b out_48c1 rc_48c1 out_48c2 rc_48c2
local out_48du rc_48du err_48du out_48dd rc_48dd err_48dd out_48do rc_48do err_48do
local out_48e err_48e rc_48e out_48em err_48em rc_48em out_48f rc_48f bk48f_dirs
local out_48g rc_48g bk48ga_dirs bk48gb_dirs out_48gw rc_48gw err_48gw out_48h rc_48h bk48h_dirs

# P48(a) Knob 'branch-name ignored', tree whose reasons are only branch-name: removed, backup dir exists, exit 0.
mk_repo elig48a && [ -d "$T/elig48a" ] || bad "P48(a) setup: mk_repo elig48a"
SW48A="$T/elig48a"
add_tree elig48a odd origin/main feat-odd && [ -d "$SW48A/.claude/worktrees/odd" ] || bad "P48(a) setup: add_tree odd"
out_48a=$(SYG_WORKTREE_ELIGIBLE_REASONS="branch-name ignored" SYG_WORKTREE_BACKUP_DIR="$T/bk48a" "$TOOL" --repo "$SW48A" --apply-eligible); rc_48a=$?
shopt -s nullglob
bk48a_dirs=("$T/bk48a"/*/elig48a--odd--[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f])
shopt -u nullglob
if [ "$rc_48a" -eq 0 ] && [ ! -e "$SW48A/.claude/worktrees/odd" ] \
  && ! git -C "$SW48A" rev-parse -q --verify refs/heads/feat-odd >/dev/null \
  && grep -q "^backups: $T/bk48a/" <<<"$out_48a" \
  && [ "${#bk48a_dirs[@]}" -eq 1 ] && [ -d "${bk48a_dirs[0]}" ] && [ -f "${bk48a_dirs[0]}/tree.tgz" ]; then
  ok "P48(a): --apply-eligible with knob 'branch-name ignored' removes branch-name-only tree, deletes branch, writes backup dir, exits 0"
else
  bad "P48(a): eligible branch-name removal (rc=$rc_48a, dirs=${#bk48a_dirs[@]})"; printf '%s\n' "$out_48a"
fi

# P48(b) Same knob, tree with branch-name plus untracked-new: kept, prints 'not eligible: … (untracked-new)', exit 0.
mk_repo elig48b && [ -d "$T/elig48b" ] || bad "P48(b) setup: mk_repo elig48b"
SW48B="$T/elig48b"
add_tree elig48b oddnew origin/main feat-oddnew && [ -d "$SW48B/.claude/worktrees/oddnew" ] || bad "P48(b) setup: add_tree oddnew"
echo u > "$SW48B/.claude/worktrees/oddnew/u.txt" && [ -f "$SW48B/.claude/worktrees/oddnew/u.txt" ] || bad "P48(b) setup: u.txt"
out_48b=$(SYG_WORKTREE_ELIGIBLE_REASONS="branch-name ignored" SYG_WORKTREE_BACKUP_DIR="$T/bk48b" "$TOOL" --repo "$SW48B" --apply-eligible); rc_48b=$?
if [ "$rc_48b" -eq 0 ] && [ -d "$SW48B/.claude/worktrees/oddnew" ] && [ -f "$SW48B/.claude/worktrees/oddnew/u.txt" ] \
  && git -C "$SW48B" rev-parse -q --verify refs/heads/feat-oddnew >/dev/null \
  && ! grep -q '^backups: ' <<<"$out_48b" && [ ! -e "$T/bk48b" ] \
  && grep -qx '  not eligible: \.claude/worktrees/oddnew (untracked-new)' <<<"$out_48b"; then
  ok "P48(b): --apply-eligible keeps tree with branch-name + untracked-new, prints 'not eligible: .claude/worktrees/oddnew (untracked-new)', exits 0"
else
  bad "P48(b): ineligible untracked-new (rc=$rc_48b)"; printf '%s\n' "$out_48b"
fi

# P48(c) Knob empty or unset, a tree with only branch-name: kept, nothing removed.
mk_repo elig48c && [ -d "$T/elig48c" ] || bad "P48(c) setup: mk_repo elig48c"
SW48C="$T/elig48c"
add_tree elig48c odd origin/main feat-odd && [ -d "$SW48C/.claude/worktrees/odd" ] || bad "P48(c) setup: add_tree odd"
out_48c1=$(SYG_WORKTREE_ELIGIBLE_REASONS="" SYG_WORKTREE_BACKUP_DIR="$T/bk48c" "$TOOL" --repo "$SW48C" --apply-eligible); rc_48c1=$?
out_48c2=$(env -u SYG_WORKTREE_ELIGIBLE_REASONS SYG_WORKTREE_BACKUP_DIR="$T/bk48c" "$TOOL" --repo "$SW48C" --apply-eligible); rc_48c2=$?
if [ "$rc_48c1" -eq 0 ] && [ "$rc_48c2" -eq 0 ] \
  && [ -d "$SW48C/.claude/worktrees/odd" ] \
  && git -C "$SW48C" rev-parse -q --verify refs/heads/feat-odd >/dev/null \
  && ! grep -q '^backups: ' <<<"$out_48c1" && ! grep -q '^backups: ' <<<"$out_48c2" \
  && [ ! -e "$T/bk48c" ] \
  && grep -qx '  not eligible: \.claude/worktrees/odd (branch-name)' <<<"$out_48c1" \
  && grep -qx '  not eligible: \.claude/worktrees/odd (branch-name)' <<<"$out_48c2"; then
  ok "P48(c): --apply-eligible with empty or unset knob keeps branch-name tree, removes nothing, exits 0"
else
  bad "P48(c): empty/unset knob (rc1=$rc_48c1, rc2=$rc_48c2)"; printf '%s\n---\n%s\n' "$out_48c1" "$out_48c2"
fi

# P48(d)(i) Knob 'branch-name unmerged', unmerged tree in its own repo: kept, exit 0, stderr warning, 'not eligible:' line printed.
mk_repo elig48du && [ -d "$T/elig48du" ] || bad "P48(d)(i) setup: mk_repo elig48du"
SW48DU="$T/elig48du"
add_tree elig48du um && [ -d "$SW48DU/.claude/worktrees/um" ] || bad "P48(d)(i) setup: add_tree um"
echo c48 > "$SW48DU/.claude/worktrees/um/c.txt" && git -C "$SW48DU/.claude/worktrees/um" add c.txt \
  && git -C "$SW48DU/.claude/worktrees/um" commit -qm "unmerged 48du" || bad "P48(d)(i) setup: um commit"
out_48du=$(SYG_WORKTREE_ELIGIBLE_REASONS="branch-name unmerged" SYG_WORKTREE_BACKUP_DIR="$T/bk48du" "$TOOL" --repo "$SW48DU" --apply-eligible 2>"$T/p48du.err"); rc_48du=$?
err_48du=$(cat "$T/p48du.err")
if [ "$rc_48du" -eq 0 ] \
  && [ -d "$SW48DU/.claude/worktrees/um" ] \
  && git -C "$SW48DU" rev-parse -q --verify refs/heads/worktree-agent-um >/dev/null \
  && ! grep -q '^backups: ' <<<"$out_48du" && [ ! -e "$T/bk48du" ] \
  && [ "$err_48du" = "safe-worktree-clean: SYG_WORKTREE_ELIGIBLE_REASONS: unmerged is never eligible; ignored" ] \
  && grep -qx '  not eligible: \.claude/worktrees/um (unmerged)' <<<"$out_48du"; then
  ok "P48(d)(i): never-eligible code 'unmerged' in its own repo warns on stderr, prints 'not eligible:', and keeps the tree (exit 0)"
else
  bad "P48(d)(i): unmerged in knob (rc=$rc_48du, err='$err_48du')"; printf '%s\n' "$out_48du"
fi

# P48(d)(ii) Knob 'branch-name dirty', dirty tree in its own repo: kept, exit 0, stderr warning, 'not eligible:' line printed.
mk_repo elig48dd && [ -d "$T/elig48dd" ] || bad "P48(d)(ii) setup: mk_repo elig48dd"
SW48DD="$T/elig48dd"
add_tree elig48dd dy && [ -d "$SW48DD/.claude/worktrees/dy" ] || bad "P48(d)(ii) setup: add_tree dy"
echo dirty48 > "$SW48DD/.claude/worktrees/dy/a.txt" || bad "P48(d)(ii) setup: dy edit"
out_48dd=$(SYG_WORKTREE_ELIGIBLE_REASONS="branch-name dirty" SYG_WORKTREE_BACKUP_DIR="$T/bk48dd" "$TOOL" --repo "$SW48DD" --apply-eligible 2>"$T/p48dd.err"); rc_48dd=$?
err_48dd=$(cat "$T/p48dd.err")
if [ "$rc_48dd" -eq 0 ] \
  && [ -d "$SW48DD/.claude/worktrees/dy" ] \
  && git -C "$SW48DD" rev-parse -q --verify refs/heads/worktree-agent-dy >/dev/null \
  && ! grep -q '^backups: ' <<<"$out_48dd" && [ ! -e "$T/bk48dd" ] \
  && [ "$err_48dd" = "safe-worktree-clean: SYG_WORKTREE_ELIGIBLE_REASONS: dirty is never eligible; ignored" ] \
  && grep -qx '  not eligible: \.claude/worktrees/dy (dirty)' <<<"$out_48dd"; then
  ok "P48(d)(ii): never-eligible code 'dirty' in its own repo warns on stderr, prints 'not eligible:', and keeps the tree (exit 0)"
else
  bad "P48(d)(ii): dirty in knob (rc=$rc_48dd, err='$err_48dd')"; printf '%s\n' "$out_48dd"
fi

# P48(d)(iii) --apply-eligible --only <unmerged tree> with knob 'branch-name': tree is kept, exit 0, no backup written.
out_48do=$(SYG_WORKTREE_ELIGIBLE_REASONS="branch-name" SYG_WORKTREE_BACKUP_DIR="$T/bk48do" "$TOOL" --repo "$SW48DU" --apply-eligible --only "$SW48DU/.claude/worktrees/um" 2>"$T/p48do.err"); rc_48do=$?
err_48do=$(cat "$T/p48do.err")
if [ "$rc_48do" -eq 0 ] && [ -z "$err_48do" ] \
  && [ -d "$SW48DU/.claude/worktrees/um" ] \
  && git -C "$SW48DU" rev-parse -q --verify refs/heads/worktree-agent-um >/dev/null \
  && ! grep -q '^backups: ' <<<"$out_48do" && [ ! -e "$T/bk48do" ] \
  && grep -qx '  not eligible: \.claude/worktrees/um (unmerged)' <<<"$out_48do"; then
  ok "P48(d)(iii): --apply-eligible --only <unmerged tree> with knob 'branch-name' keeps the tree, exits 0, and writes no backup"
else
  bad "P48(d)(iii): --apply-eligible --only unmerged (rc=$rc_48do, err='$err_48do')"; printf '%s\n' "$out_48do"
fi

# P48(e) Each of --apply-eligible --apply-hold X, --apply-eligible --all, --apply-eligible --base HEAD, --apply-eligible --base=HEAD, --apply-eligible --locks-apply: exit 2, nothing removed.
mk_repo elig48e && [ -d "$T/elig48e" ] || bad "P48(e) setup: mk_repo elig48e"
SW48E="$T/elig48e"
add_tree elig48e sf && [ -d "$SW48E/.claude/worktrees/sf" ] || bad "P48(e) setup: add_tree sf"
add_tree elig48e el origin/main feat-el && [ -d "$SW48E/.claude/worktrees/el" ] || bad "P48(e) setup: add_tree el"
for combo in "--apply-hold 000000000000" "--all" "--base HEAD" "--base=HEAD" "--locks-apply"; do
  # shellcheck disable=SC2086
  out_48e=$(SYG_WORKTREE_ELIGIBLE_REASONS="branch-name" SYG_WORKTREE_BACKUP_DIR="$T/bk48e" "$TOOL" --repo "$SW48E" --apply-eligible $combo 2>"$T/p48e.err"); rc_48e=$?
  err_48e=$(cat "$T/p48e.err")
  if [ "$rc_48e" -eq 2 ] && [ -z "$out_48e" ] && [ "$(grep -c . <<<"$err_48e")" -eq 1 ] \
    && [ -d "$SW48E/.claude/worktrees/sf" ] && [ -d "$SW48E/.claude/worktrees/el" ] \
    && git -C "$SW48E" rev-parse -q --verify refs/heads/worktree-agent-sf >/dev/null \
    && git -C "$SW48E" rev-parse -q --verify refs/heads/feat-el >/dev/null \
    && [ ! -e "$T/bk48e" ]; then
    ok "P48(e): --apply-eligible $combo exits 2 with one stderr line and removes nothing"
  else
    bad "P48(e): --apply-eligible $combo (rc=$rc_48e, out='$out_48e', err='$err_48e')"
  fi
done

# P48(e)(ii) --repo A --repo B --apply-eligible --all: exit 2, nothing removed in either repo.
mk_repo elig48eb && [ -d "$T/elig48eb" ] || bad "P48(e)(ii) setup: mk_repo elig48eb"
SW48EB="$T/elig48eb"
add_tree elig48eb sfb && [ -d "$SW48EB/.claude/worktrees/sfb" ] || bad "P48(e)(ii) setup: add_tree sfb"
add_tree elig48eb elb origin/main feat-elb && [ -d "$SW48EB/.claude/worktrees/elb" ] || bad "P48(e)(ii) setup: add_tree elb"
out_48em=$(SYG_WORKTREE_ELIGIBLE_REASONS="branch-name" SYG_WORKTREE_BACKUP_DIR="$T/bk48em" "$TOOL" --repo "$SW48E" --repo "$SW48EB" --apply-eligible --all 2>"$T/p48em.err"); rc_48em=$?
err_48em=$(cat "$T/p48em.err")
if [ "$rc_48em" -eq 2 ] && [ -z "$out_48em" ] && [ "$(grep -c . <<<"$err_48em")" -eq 1 ] \
  && [ -d "$SW48E/.claude/worktrees/sf" ] && [ -d "$SW48E/.claude/worktrees/el" ] \
  && [ -d "$SW48EB/.claude/worktrees/sfb" ] && [ -d "$SW48EB/.claude/worktrees/elb" ] \
  && git -C "$SW48E" rev-parse -q --verify refs/heads/worktree-agent-sf >/dev/null \
  && git -C "$SW48E" rev-parse -q --verify refs/heads/feat-el >/dev/null \
  && git -C "$SW48EB" rev-parse -q --verify refs/heads/worktree-agent-sfb >/dev/null \
  && git -C "$SW48EB" rev-parse -q --verify refs/heads/feat-elb >/dev/null \
  && [ ! -e "$T/bk48em" ]; then
  ok "P48(e)(ii): --repo A --repo B --apply-eligible --all exits 2 and removes nothing in either repo"
else
  bad "P48(e)(ii): multi-repo --apply-eligible --all (rc=$rc_48em, out='$out_48em', err='$err_48em')"
fi

# P48(f) A SAFE tree plus an eligible HOLD tree: both removed.
mk_repo elig48f && [ -d "$T/elig48f" ] || bad "P48(f) setup: mk_repo elig48f"
SW48F="$T/elig48f"
add_tree elig48f sf && [ -d "$SW48F/.claude/worktrees/sf" ] || bad "P48(f) setup: add_tree sf"
add_tree elig48f el origin/main feat-el && [ -d "$SW48F/.claude/worktrees/el" ] || bad "P48(f) setup: add_tree el"
echo log48f > "$SW48F/.claude/worktrees/el/run.log" && [ -f "$SW48F/.claude/worktrees/el/run.log" ] || bad "P48(f) setup: run.log"
out_48f=$(SYG_WORKTREE_ELIGIBLE_REASONS="branch-name ignored" SYG_WORKTREE_BACKUP_DIR="$T/bk48f" "$TOOL" --repo "$SW48F" --apply-eligible); rc_48f=$?
shopt -s nullglob
bk48f_dirs=("$T/bk48f"/*/elig48f--el--[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f])
shopt -u nullglob
if [ "$rc_48f" -eq 0 ] \
  && [ ! -e "$SW48F/.claude/worktrees/sf" ] && [ ! -e "$SW48F/.claude/worktrees/el" ] \
  && ! git -C "$SW48F" rev-parse -q --verify refs/heads/worktree-agent-sf >/dev/null \
  && ! git -C "$SW48F" rev-parse -q --verify refs/heads/feat-el >/dev/null \
  && grep -q "^backups: $T/bk48f/" <<<"$out_48f" \
  && [ "${#bk48f_dirs[@]}" -eq 1 ] && [ -d "${bk48f_dirs[0]}" ]; then
  ok "P48(f): --apply-eligible removes both SAFE tree and eligible HOLD tree (with backup), deletes branches, exits 0"
else
  bad "P48(f): SAFE + eligible HOLD (rc=$rc_48f, dirs=${#bk48f_dirs[@]})"; printf '%s\n' "$out_48f"
fi

# P48(g) Two repos via --repo A --repo B: each repo's eligible tree removed, an ineligible one kept.
mk_repo elig48ga && mk_repo elig48gb && [ -d "$T/elig48ga" ] && [ -d "$T/elig48gb" ] || bad "P48(g) setup: mk_repo elig48ga/b"
SW48GA="$T/elig48ga"
SW48GB="$T/elig48gb"
add_tree elig48ga ela origin/main feat-ela && [ -d "$SW48GA/.claude/worktrees/ela" ] || bad "P48(g) setup: ela"
add_tree elig48ga ina && echo u > "$SW48GA/.claude/worktrees/ina/u.txt" || bad "P48(g) setup: ina"
add_tree elig48gb elb && echo l > "$SW48GB/.claude/worktrees/elb/app.log" || bad "P48(g) setup: elb"
add_tree elig48gb inb && echo d > "$SW48GB/.claude/worktrees/inb/a.txt" || bad "P48(g) setup: inb"
out_48g=$(SYG_WORKTREE_ELIGIBLE_REASONS="branch-name ignored" SYG_WORKTREE_BACKUP_DIR="$T/bk48g" "$TOOL" --repo "$SW48GA" --repo "$SW48GB" --apply-eligible); rc_48g=$?
shopt -s nullglob
bk48ga_dirs=("$T/bk48g"/*/elig48ga--ela--[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f])
bk48gb_dirs=("$T/bk48g"/*/elig48gb--elb--[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f])
shopt -u nullglob
if [ "$rc_48g" -eq 0 ] \
  && [ ! -e "$SW48GA/.claude/worktrees/ela" ] && [ -d "$SW48GA/.claude/worktrees/ina" ] \
  && [ ! -e "$SW48GB/.claude/worktrees/elb" ] && [ -d "$SW48GB/.claude/worktrees/inb" ] \
  && ! git -C "$SW48GA" rev-parse -q --verify refs/heads/feat-ela >/dev/null \
  && git -C "$SW48GA" rev-parse -q --verify refs/heads/worktree-agent-ina >/dev/null \
  && ! git -C "$SW48GB" rev-parse -q --verify refs/heads/worktree-agent-elb >/dev/null \
  && git -C "$SW48GB" rev-parse -q --verify refs/heads/worktree-agent-inb >/dev/null \
  && grep -q "^backups: $T/bk48g/" <<<"$out_48g" && ! grep -q '^sweep plan:' <<<"$out_48g" \
  && [ "${#bk48ga_dirs[@]}" -eq 1 ] && [ "${#bk48gb_dirs[@]}" -eq 1 ] \
  && grep -qx '  not eligible: \.claude/worktrees/ina (untracked-new)' <<<"$out_48g" \
  && grep -qx '  not eligible: \.claude/worktrees/inb (dirty)' <<<"$out_48g"; then
  ok "P48(g): multi-repo --apply-eligible removes each repo's eligible tree with backup and keeps ineligible ones (exit 0)"
else
  bad "P48(g): multi-repo --apply-eligible (rc=$rc_48g, bk_a=${#bk48ga_dirs[@]}, bk_b=${#bk48gb_dirs[@]})"; printf '%s\n' "$out_48g"
fi

# P48(g)(ii) Two repos, knob 'branch-name dirty': the 'dirty is never eligible' warning appears exactly once on stderr.
out_48gw=$(SYG_WORKTREE_ELIGIBLE_REASONS="branch-name dirty" SYG_WORKTREE_BACKUP_DIR="$T/bk48gw" "$TOOL" --repo "$SW48GA" --repo "$SW48GB" --apply-eligible 2>"$T/p48gw.err"); rc_48gw=$?
err_48gw=$(cat "$T/p48gw.err")
if [ "$rc_48gw" -eq 0 ] \
  && [ "$err_48gw" = "safe-worktree-clean: SYG_WORKTREE_ELIGIBLE_REASONS: dirty is never eligible; ignored" ] \
  && [ "$(grep -cx 'safe-worktree-clean: SYG_WORKTREE_ELIGIBLE_REASONS: dirty is never eligible; ignored' <<<"$err_48gw")" -eq 1 ] \
  && [ -d "$SW48GA/.claude/worktrees/ina" ] && [ -d "$SW48GB/.claude/worktrees/inb" ] \
  && [ ! -e "$T/bk48gw" ]; then
  ok "P48(g)(ii): multi-repo --apply-eligible with knob 'branch-name dirty' prints the 'dirty is never eligible' warning exactly once on stderr"
else
  bad "P48(g)(ii): multi-repo warn once (rc=$rc_48gw, err='$err_48gw')"; printf '%s\n' "$out_48gw"
fi

# P48(h) --json: eligible_mode true, eligible_reasons sorted, per-tree eligible only on pre-demotion approvable trees (omitted on SAFE and non-approvable trees).
mk_repo elig48h && [ -d "$T/elig48h" ] || bad "P48(h) setup: mk_repo elig48h"
SW48H="$T/elig48h"
add_tree elig48h sfh && [ -d "$SW48H/.claude/worktrees/sfh" ] || bad "P48(h) setup: sfh"
add_tree elig48h elh origin/main feat-elh && [ -d "$SW48H/.claude/worktrees/elh" ] || bad "P48(h) setup: elh"
add_tree elig48h inh && echo u > "$SW48H/.claude/worktrees/inh/u.txt" || bad "P48(h) setup: inh"
add_tree elig48h lkh && git -C "$SW48H" worktree lock "$SW48H/.claude/worktrees/lkh" || bad "P48(h) setup: lkh"
out_48h=$(SYG_WORKTREE_ELIGIBLE_REASONS="untracked-differs branch-name ignored" SYG_WORKTREE_BACKUP_DIR="$T/bk48h" "$TOOL" --repo "$SW48H" --apply-eligible --json); rc_48h=$?
shopt -s nullglob
bk48h_dirs=("$T/bk48h"/*/elig48h--elh--[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f])
shopt -u nullglob
if [ "$rc_48h" -eq 0 ] \
  && [ ! -e "$SW48H/.claude/worktrees/sfh" ] && [ ! -e "$SW48H/.claude/worktrees/elh" ] \
  && [ -d "$SW48H/.claude/worktrees/inh" ] && [ -d "$SW48H/.claude/worktrees/lkh" ] \
  && ! git -C "$SW48H" rev-parse -q --verify refs/heads/worktree-agent-sfh >/dev/null \
  && ! git -C "$SW48H" rev-parse -q --verify refs/heads/feat-elh >/dev/null \
  && git -C "$SW48H" rev-parse -q --verify refs/heads/worktree-agent-inh >/dev/null \
  && git -C "$SW48H" rev-parse -q --verify refs/heads/worktree-agent-lkh >/dev/null \
  && [ "${#bk48h_dirs[@]}" -eq 1 ] && [ -d "${bk48h_dirs[0]}" ] \
  && python3 -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["eligible_mode"] is True, d.get("eligible_mode")
assert d["eligible_reasons"] == ["branch-name", "ignored", "untracked-differs"], d.get("eligible_reasons")
by_name = {t["path"].rsplit("/", 1)[-1]: t for t in d["worktrees"]}
assert by_name["sfh"]["verdict"] == "SAFE" and by_name["sfh"]["approvable"] is False and "eligible" not in by_name["sfh"]
assert by_name["sfh"]["action"] == "removed, branch worktree-agent-sfh deleted", by_name["sfh"]["action"]
assert by_name["elh"]["approvable"] is True and by_name["elh"]["eligible"] is True
assert by_name["elh"]["action"] and by_name["elh"]["action"].startswith("backed up to " + sys.argv[2] + "/")
assert by_name["inh"]["approvable"] is True and by_name["inh"]["eligible"] is False
assert by_name["lkh"]["approvable"] is False and "eligible" not in by_name["lkh"]
' "$out_48h" "$T/bk48h"; then
  ok "P48(h): --apply-eligible --json sets eligible_mode=true, sorted eligible_reasons, and eligible only on pre-demotion approvable trees (omitted on removed SAFE and non-approvable trees)"
else
  bad "P48(h): --apply-eligible --json (rc=$rc_48h, dirs=${#bk48h_dirs[@]})"; printf '%s\n' "$out_48h"
fi

exit $fail
}
phase_74
