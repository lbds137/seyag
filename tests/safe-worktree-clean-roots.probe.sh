#!/bin/bash
# SYG_WORKTREE_ROOTS and in_agent_root checks for bin/safe-worktree-clean: relative, sibling
# {repo}, absolute, ~/-relative, single-segment * globs, symlinked prefixes, strict root/?*
# boundaries, prunable volatile roots, shared multi-repo roots and sweep text, unsafe-entry
# warnings, unset byte-identity, project-refusal vs user-config honoring, and --print-roots
# (exact + re lines, exit 0 before judging, other flags refused).
# Fixture and shared helpers: tests/safe-worktree-clean-fixture.sh.
# Usage: tests/safe-worktree-clean-roots.probe.sh   (from anywhere)

REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/safe-worktree-clean-fixture.sh
. "$REPO_TESTS/safe-worktree-clean-fixture.sh" || { echo "FAIL: cannot source tests/safe-worktree-clean-fixture.sh"; exit 1; }

has_tree() { # $1 json, $2 tree name -> 0 iff present
  _swc_load_json "$1" || return 1
  local suf="/$2" p
  for p in "${_SWC_PATHS[@]}"; do
    [[ "$p" == *"$suf" ]] && return 0
  done
  return 1
}

reason_detail_of() { # $1 json, $2 tree name, $3 code -> detail string
  jq -r --arg suf "/$2" --arg code "$3" '
    [ .worktrees[] | select(.path | endswith($suf)) | .reasons[]? | select(.code == $code) | (.detail // "") ]
    | if length > 0 then .[0] else empty end
  ' <<<"$1"
}

tree_count_of() { # $1 json -> count of worktrees
  _swc_load_json "$1" || return 1
  printf '%s\n' "${#_SWC_PATHS[@]}"
}

phase_r1() {
# R1: relative root .worktrees removes SAFE tree and holds dirty tree as approvable.
mk_repo r1 && [ -d "$T/r1" ] || { bad "R1 setup: mk_repo r1"; return; }
local R1="$T/r1"
git -C "$R1" worktree add -q -b worktree-agent-s1 "$R1/.worktrees/s1" origin/main 2>/dev/null || bad "R1 setup: s1"
git -C "$R1" worktree add -q -b worktree-agent-d1 "$R1/.worktrees/d1" origin/main 2>/dev/null || bad "R1 setup: d1"
echo dirty > "$R1/.worktrees/d1/a.txt"

local J1 PLAN1 OUT1A rc1a OUT1H rc1h
J1=$(SYG_WORKTREE_ROOTS=".worktrees" "$TOOL" --repo "$R1" --json)
PLAN1=$(hold_plan_of "$J1")
OUT1A=$(SYG_WORKTREE_ROOTS=".worktrees" "$TOOL" --repo "$R1" --apply); rc1a=$?
if [ "$(verdict "$J1" s1)" = "SAFE" ] \
  && [ "$(verdict "$J1" d1)" = "HOLD:dirty" ] \
  && [ "$(approvable_of "$J1" d1)" = "True" ] \
  && [ -n "$PLAN1" ] \
  && [ "$rc1a" -eq 0 ] \
  && [ ! -e "$R1/.worktrees/s1" ] \
  && ! git -C "$R1" show-ref --verify --quiet refs/heads/worktree-agent-s1 \
  && [ -d "$R1/.worktrees/d1" ]; then
  OUT1H=$(SYG_WORKTREE_ROOTS=".worktrees" SYG_WORKTREE_BACKUP_DIR="$T/bk-r1" "$TOOL" --repo "$R1" --apply-hold "$PLAN1"); rc1h=$?
  if [ "$rc1h" -eq 0 ] && [ ! -e "$R1/.worktrees/d1" ]; then
    ok "R1: relative root .worktrees removes SAFE tree and holds dirty tree as approvable"
  else
    bad "R1 apply-hold failed (rc=$rc1h, d1=$([ -e "$R1/.worktrees/d1" ] && echo present || echo gone))"; printf '%s\n' "$OUT1H"
  fi
else
  bad "R1 failed (s1=$(verdict "$J1" s1), d1=$(verdict "$J1" d1), app=$(approvable_of "$J1" d1), rc1a=$rc1a)"
  printf '%s\n' "$OUT1A"
fi
}

phase_r2() {
# R2: sibling {repo} root ../{repo}-wt removes SAFE/detached trees and applies hold backup.
mk_repo r2 && [ -d "$T/r2" ] || { bad "R2 setup: mk_repo r2"; return; }
local R2="$T/r2" R2W="$T/r2-wt"
git -C "$R2" worktree add -q -b worktree-agent-s2 "$R2W/s2" origin/main 2>/dev/null || bad "R2 setup: s2"
git -C "$R2" worktree add -q --detach "$R2W/det2" origin/main 2>/dev/null || bad "R2 setup: det2"
git -C "$R2" worktree add -q -b worktree-agent-d2 "$R2W/d2" origin/main 2>/dev/null || bad "R2 setup: d2"
echo dirty > "$R2W/d2/a.txt"

local J2 PLAN2 OUT2A rc2a OUT2H rc2h
J2=$(SYG_WORKTREE_ROOTS="../{repo}-wt" "$TOOL" --repo "$R2" --json)
PLAN2=$(hold_plan_of "$J2")
OUT2A=$(SYG_WORKTREE_ROOTS="../{repo}-wt" "$TOOL" --repo "$R2" --apply); rc2a=$?
if [ "$(verdict "$J2" s2)" = "SAFE" ] \
  && [ "$(verdict "$J2" det2)" = "SAFE" ] \
  && [ "$(verdict "$J2" d2)" = "HOLD:dirty" ] \
  && [ "$(approvable_of "$J2" d2)" = "True" ] \
  && [ -n "$PLAN2" ] \
  && [ "$rc2a" -eq 0 ] \
  && [ ! -e "$R2W/s2" ] && [ ! -e "$R2W/det2" ] && [ -d "$R2W/d2" ]; then
  OUT2H=$(SYG_WORKTREE_ROOTS="../{repo}-wt" SYG_WORKTREE_BACKUP_DIR="$T/bk-r2" "$TOOL" --repo "$R2" --apply-hold "$PLAN2"); rc2h=$?
  shopt -s nullglob
  local bk_files=("$T/bk-r2"/*/*/README.txt)
  shopt -u nullglob
  if [ "$rc2h" -eq 0 ] && [ ! -e "$R2W/d2" ] && [ ${#bk_files[@]} -eq 1 ]; then
    ok "R2: sibling {repo} root removes SAFE/detached trees and applies hold backup"
  else
    bad "R2 apply-hold failed (rc=$rc2h, bk=${#bk_files[@]})"; printf '%s\n' "$OUT2H"
  fi
else
  bad "R2 failed (s2=$(verdict "$J2" s2), det2=$(verdict "$J2" det2), d2=$(verdict "$J2" d2), rc2a=$rc2a)"
  printf '%s\n' "$OUT2A"
fi
}

phase_r3() {
# R3: absolute and ~/ {repo} roots expand {repo} and judge trees.
mk_repo r3 && [ -d "$T/r3" ] || { bad "R3 setup: mk_repo r3"; return; }
local R3="$T/r3"
git -C "$R3" worktree add -q -b worktree-agent-c3 "$HOME/.cache/r3-wt/c3" origin/main 2>/dev/null || bad "R3 setup: c3"
git -C "$R3" worktree add -q -b worktree-agent-u3 "$T/abs-cache/r3-wt/u3" origin/main 2>/dev/null || bad "R3 setup: u3"
echo untracked > "$T/abs-cache/r3-wt/u3/new.txt"

local ROOTS3="$T/abs-cache/{repo}-wt:~/.cache/{repo}-wt"
local J3 OUT3A rc3a
J3=$(SYG_WORKTREE_ROOTS="$ROOTS3" "$TOOL" --repo "$R3" --json)
OUT3A=$(SYG_WORKTREE_ROOTS="$ROOTS3" "$TOOL" --repo "$R3" --apply); rc3a=$?
if [ "$(verdict "$J3" c3)" = "SAFE" ] \
  && [ "$(verdict "$J3" u3)" = "HOLD:untracked-new" ] \
  && [ "$(approvable_of "$J3" u3)" = "True" ] \
  && [ "$rc3a" -eq 0 ] \
  && [ ! -e "$HOME/.cache/r3-wt/c3" ] \
  && [ -d "$T/abs-cache/r3-wt/u3" ]; then
  ok "R3: absolute and ~/ {repo} roots expand {repo} and judge trees"
else
  bad "R3 failed (c3=$(verdict "$J3" c3), u3=$(verdict "$J3" u3), app=$(approvable_of "$J3" u3), rc3a=$rc3a)"
  printf '%s\n' "$OUT3A"
fi
}

phase_r4() {
# R4: single-segment glob root matches 1-segment + symlinked prefix and rejects 2-segment.
mk_repo r4 && [ -d "$T/r4" ] || { bad "R4 setup: mk_repo r4"; return; }
local R4="$T/r4"
mkdir -p "$T/vol/s/sess1/scratchpad" "$T/vol/s/sess2/scratchpad" "$T/vol/s/a/b/scratchpad"
ln -s "$T/vol" "$T/vol-link"
git -C "$R4" worktree add -q -b worktree-agent-gsafe "$T/vol/s/sess1/scratchpad/g-safe" origin/main 2>/dev/null || bad "R4 setup: g-safe"
git -C "$R4" worktree add -q -b worktree-agent-ghold "$T/vol/s/sess2/scratchpad/g-hold" origin/main 2>/dev/null || bad "R4 setup: g-hold"
echo dirty > "$T/vol/s/sess2/scratchpad/g-hold/a.txt"
git -C "$R4" worktree add -q --detach "$T/vol/s/a/b/scratchpad/g-deep" origin/main 2>/dev/null || bad "R4 setup: g-deep"
git -C "$R4" worktree add -q -b worktree-agent-gsym "$T/vol/s/sess1/scratchpad/g-sym" origin/main 2>/dev/null || bad "R4 setup: g-sym"

local J4 J4_ALL J4_SYM OUT4A rc4a
J4=$(SYG_WORKTREE_ROOTS="$T/vol/s/*/scratchpad" "$TOOL" --repo "$R4" --json)
J4_ALL=$(SYG_WORKTREE_ROOTS="$T/vol/s/*/scratchpad" "$TOOL" --repo "$R4" --all --json)
J4_SYM=$(SYG_WORKTREE_ROOTS="$T/vol-link/s/*/scratchpad" "$TOOL" --repo "$R4" --json)
OUT4A=$(SYG_WORKTREE_ROOTS="$T/vol-link/s/*/scratchpad" "$TOOL" --repo "$R4" --apply); rc4a=$?
if [ "$(verdict "$J4" g-safe)" = "SAFE" ] \
  && [ "$(verdict "$J4" g-hold)" = "HOLD:dirty" ] \
  && [ "$(approvable_of "$J4" g-hold)" = "True" ] \
  && ! has_tree "$J4" g-deep \
  && [ "$(verdict "$J4_ALL" g-deep)" = "HOLD:detached-outside" ] \
  && [ "$(approvable_of "$J4_ALL" g-deep)" = "False" ] \
  && [ "$(verdict "$J4_SYM" g-sym)" = "SAFE" ] \
  && ! has_tree "$J4_SYM" g-deep \
  && [ "$rc4a" -eq 0 ] \
  && [ ! -e "$T/vol/s/sess1/scratchpad/g-safe" ] \
  && [ ! -e "$T/vol/s/sess1/scratchpad/g-sym" ] \
  && [ -d "$T/vol/s/sess2/scratchpad/g-hold" ] \
  && [ -d "$T/vol/s/a/b/scratchpad/g-deep" ]; then
  ok "R4: single-segment glob root matches 1-segment + symlinked prefix and rejects 2-segment"
else
  bad "R4 failed (gsafe=$(verdict "$J4" g-safe), ghold=$(verdict "$J4" g-hold), gdeep_all=$(verdict "$J4_ALL" g-deep), gsym=$(verdict "$J4_SYM" g-sym), rc4a=$rc4a)"
  printf '%s\n' "$OUT4A"
fi
}

phase_r5() {
# R5: prefix boundary rejects x-wt-2 and scratch-2.
mk_repo r5 && [ -d "$T/r5" ] || { bad "R5 setup: mk_repo r5"; return; }
local R5="$T/r5"
git -C "$R5" worktree add -q -b worktree-agent-r5in "$T/r5-wt/in" origin/main 2>/dev/null || bad "R5 setup: r5-wt/in"
git -C "$R5" worktree add -q --detach "$T/r5-wt-2/out" origin/main 2>/dev/null || bad "R5 setup: r5-wt-2/out"
git -C "$R5" worktree add -q -b worktree-agent-g5in "$T/g5/s/abc/scratch/gin" origin/main 2>/dev/null || bad "R5 setup: gin"
git -C "$R5" worktree add -q --detach "$T/g5/s/abc/scratch-2/gout" origin/main 2>/dev/null || bad "R5 setup: gout"

local ROOTS5="../{repo}-wt:$T/g5/s/*/scratch"
local J5 J5_ALL
J5=$(SYG_WORKTREE_ROOTS="$ROOTS5" "$TOOL" --repo "$R5" --json)
J5_ALL=$(SYG_WORKTREE_ROOTS="$ROOTS5" "$TOOL" --repo "$R5" --all --json)
if [ "$(verdict "$J5" in)" = "SAFE" ] \
  && [ "$(verdict "$J5" gin)" = "SAFE" ] \
  && ! has_tree "$J5" out \
  && ! has_tree "$J5" gout \
  && [ "$(verdict "$J5_ALL" out)" = "HOLD:detached-outside" ] \
  && [ "$(approvable_of "$J5_ALL" out)" = "False" ] \
  && [ "$(verdict "$J5_ALL" gout)" = "HOLD:detached-outside" ] \
  && [ "$(approvable_of "$J5_ALL" gout)" = "False" ]; then
  ok "R5: prefix boundary rejects x-wt-2 and scratch-2"
else
  bad "R5 failed (in=$(verdict "$J5" in), gin=$(verdict "$J5" gin), out_all=$(verdict "$J5_ALL" out), gout_all=$(verdict "$J5_ALL" gout))"
fi
}

phase_r6() {
# R6: outside tree stays detached-outside and non-approvable with SYG_WORKTREE_ROOTS set.
mk_repo r6 && [ -d "$T/r6" ] || { bad "R6 setup: mk_repo r6"; return; }
local R6="$T/r6"
git -C "$R6" worktree add -q -b worktree-agent-in6 "$R6/.worktrees/in6" origin/main 2>/dev/null || bad "R6 setup: in6"
git -C "$R6" worktree add -q --detach "$T/elsewhere/stray" origin/main 2>/dev/null || bad "R6 setup: stray"

local J6 J6_ALL det6 err6 rc6
J6=$(SYG_WORKTREE_ROOTS=".worktrees" "$TOOL" --repo "$R6" --json)
J6_ALL=$(SYG_WORKTREE_ROOTS=".worktrees" "$TOOL" --repo "$R6" --all --json)
det6=$(reason_detail_of "$J6_ALL" stray detached-outside)
err6=$(SYG_WORKTREE_ROOTS=".worktrees" "$TOOL" --repo "$R6" --only "$T/elsewhere/stray" 2>&1 >/dev/null); rc6=$?
if [ "$(verdict "$J6" in6)" = "SAFE" ] \
  && ! has_tree "$J6" stray \
  && [ "$(verdict "$J6_ALL" stray)" = "HOLD:detached-outside" ] \
  && [ "$(approvable_of "$J6_ALL" stray)" = "False" ] \
  && grep -q 'SYG_WORKTREE_ROOTS' <<<"$det6" \
  && [ "$rc6" -eq 2 ] \
  && grep -qF "(agent trees under .claude/worktrees/ or SYG_WORKTREE_ROOTS; --all widens)" <<<"$err6"; then
  ok "R6: outside tree stays detached-outside and non-approvable with SYG_WORKTREE_ROOTS set"
else
  bad "R6 failed (stray_all=$(verdict "$J6_ALL" stray), det6='$det6', rc6=$rc6, err6='$err6')"
fi
}

phase_r7() {
# R7: prunable volatile-root tree is selected without --all and held as prunable.
mk_repo r7 && [ -d "$T/r7" ] || { bad "R7 setup: mk_repo r7"; return; }
local R7="$T/r7"
mkdir -p "$T/vol7/s/ephemeral/scratchpad"
git -C "$R7" worktree add -q -b worktree-agent-gone "$T/vol7/s/ephemeral/scratchpad/gone" origin/main 2>/dev/null || bad "R7 setup: gone"
rm -rf "$T/vol7/s/ephemeral"

local J7
J7=$(SYG_WORKTREE_ROOTS="$T/vol7/s/*/scratchpad" "$TOOL" --repo "$R7" --json)
if has_tree "$J7" gone \
  && [ "$(verdict "$J7" gone)" = "HOLD:prunable" ] \
  && [ "$(approvable_of "$J7" gone)" = "False" ]; then
  ok "R7: prunable volatile-root tree is selected without --all and held as prunable"
else
  bad "R7 failed (gone=$(verdict "$J7" gone), app=$(approvable_of "$J7" gone))"
fi
}

phase_r8() {
# R8: shared root scopes trees per repo and sweep text keeps absolute paths clean.
mk_repo repoA && [ -d "$T/repoA" ] || { bad "R8 setup: mk_repo repoA"; return; }
mk_repo repoB && [ -d "$T/repoB" ] || { bad "R8 setup: mk_repo repoB"; return; }
local RA="$T/repoA" RB="$T/repoB" S8="$T/shared-scratch"
git -C "$RA" worktree add -q -b worktree-agent-tree-a "$S8/tree-a" origin/main 2>/dev/null || bad "R8 setup: tree-a"
git -C "$RB" worktree add -q -b worktree-agent-tree-b "$S8/tree-b" origin/main 2>/dev/null || bad "R8 setup: tree-b"

local JA JB OUT8A rc8a OUT8_SWEEP sweep_line
JA=$(SYG_WORKTREE_ROOTS="$S8" "$TOOL" --repo "$RA" --json)
JB=$(SYG_WORKTREE_ROOTS="$S8" "$TOOL" --repo "$RB" --json)
OUT8A=$(SYG_WORKTREE_ROOTS="$S8" "$TOOL" --repo "$RA" --apply); rc8a=$?

git -C "$RA" worktree add -q -b worktree-agent-hold-a "$S8/hold-a" origin/main 2>/dev/null || bad "R8 setup: hold-a"
echo dirty > "$S8/hold-a/a.txt"
echo dirty > "$S8/tree-b/a.txt"
OUT8_SWEEP=$(SYG_WORKTREE_ROOTS="$S8" "$TOOL" --repo "$RA" --repo "$RB")
sweep_line=$(grep -E '^sweep plan [0-9a-f]{12} would remove ' <<<"$OUT8_SWEEP" || true)
local S8_REAL
S8_REAL=$(realpath -m -- "$S8")

if [ "$(tree_count_of "$JA")" -eq 1 ] && has_tree "$JA" tree-a && ! has_tree "$JA" tree-b \
  && [ "$(tree_count_of "$JB")" -eq 1 ] && has_tree "$JB" tree-b && ! has_tree "$JB" tree-a \
  && [ "$rc8a" -eq 0 ] && [ ! -e "$S8/tree-a" ] && [ -d "$S8/tree-b" ] \
  && grep -qF "would remove 2 tree(s): $S8_REAL/hold-a, $S8_REAL/tree-b" <<<"$sweep_line" \
  && ! grep -q '//' <<<"$sweep_line"; then
  ok "R8: shared root scopes trees per repo and sweep text keeps absolute paths clean"
else
  bad "R8 failed (cntA=$(tree_count_of "$JA"), cntB=$(tree_count_of "$JB"), rc8a=$rc8a, sweep='$sweep_line')"
  printf '%s\n' "$OUT8A"
  printf '%s\n' "$OUT8_SWEEP"
fi
}

phase_r9() {
# R9: unsafe SYG_WORKTREE_ROOTS entries warn and are ignored while valid entries apply.
mk_repo r9 && [ -d "$T/r9" ] || { bad "R9 setup: mk_repo r9"; return; }
local R9="$T/r9"
git -C "$R9" worktree add -q -b worktree-agent-ok9 "$R9/.worktrees/ok9" origin/main 2>/dev/null || bad "R9 setup: ok9"
git -C "$R9" worktree add -q --detach "$T/ext9/stray" origin/main 2>/dev/null || bad "R9 setup: stray"

local r9_ok=true e_val err_e j_e j_e_all
for e_val in ":../{repo}-wt" "../{repo}-wt:" "../{repo}-wt::.worktrees"; do
  err_e=$(SYG_WORKTREE_ROOTS="$e_val" "$TOOL" --repo "$R9" 2>&1 >/dev/null)
  if ! grep -qF "safe-worktree-clean: SYG_WORKTREE_ROOTS: ignoring empty entry" <<<"$err_e"; then
    bad "R9 empty entry '$e_val' did not warn: $err_e"
    r9_ok=false
  fi
done
j_e=$(SYG_WORKTREE_ROOTS="../{repo}-wt::.worktrees" "$TOOL" --repo "$R9" --json 2>/dev/null)
if [ "$(verdict "$j_e" ok9)" != "SAFE" ] || has_tree "$j_e" stray; then
  bad "R9 empty entry broke valid .worktrees entry"
  r9_ok=false
fi

local u_val v_e_all a_e_all
# shellcheck disable=SC2088 # intentional literal ~/ entry tested for unsafe rejection
for u_val in "/" "$HOME" "~" "~/" "$R9" "." ".." "/*" "${HOME%/*}/*"; do
  err_e=$(SYG_WORKTREE_ROOTS="$u_val" "$TOOL" --repo "$R9" --json 2>"$T/r9-err.txt")
  if ! grep -qF "safe-worktree-clean: SYG_WORKTREE_ROOTS: ignoring unsafe entry" "$T/r9-err.txt" \
    || has_tree "$err_e" stray; then
    bad "R9 unsafe entry '$u_val' not rejected (err=$(cat "$T/r9-err.txt"))"
    r9_ok=false
  fi
  j_e_all=$(SYG_WORKTREE_ROOTS="$u_val" "$TOOL" --repo "$R9" --all --json 2>/dev/null)
  _swc_verdict_into v_e_all "$j_e_all" stray || v_e_all=""
  _swc_approvable_into a_e_all "$j_e_all" stray || a_e_all=""
  if [ "$v_e_all" != "HOLD:detached-outside" ] \
    || [ "$a_e_all" != "False" ]; then
    bad "R9 unsafe entry '$u_val' allowed stray under --all (verdict=$v_e_all, approvable=$a_e_all)"
    r9_ok=false
  fi
done

local MIXED=":/:$HOME:~:~/:$R9:.:..:/*:${HOME%/*}/*:.worktrees"
j_e=$(SYG_WORKTREE_ROOTS="$MIXED" "$TOOL" --repo "$R9" --json 2>"$T/r9-mixed-err.txt")
j_e_all=$(SYG_WORKTREE_ROOTS="$MIXED" "$TOOL" --repo "$R9" --all --json 2>/dev/null)
local out9a rc9a v_m_all a_m_all
out9a=$(SYG_WORKTREE_ROOTS="$MIXED" "$TOOL" --repo "$R9" --apply 2>"$T/r9-apply-err.txt"); rc9a=$?
_swc_verdict_into v_m_all "$j_e_all" stray || v_m_all=""
_swc_approvable_into a_m_all "$j_e_all" stray || a_m_all=""
if $r9_ok \
  && grep -qF "safe-worktree-clean: SYG_WORKTREE_ROOTS:" "$T/r9-mixed-err.txt" \
  && [ "$(verdict "$j_e" ok9)" = "SAFE" ] \
  && ! has_tree "$j_e" stray \
  && [ "$v_m_all" = "HOLD:detached-outside" ] \
  && [ "$a_m_all" = "False" ] \
  && [ "$rc9a" -eq 0 ] \
  && [ ! -e "$R9/.worktrees/ok9" ] \
  && [ -d "$T/ext9/stray" ]; then
  ok "R9: unsafe SYG_WORKTREE_ROOTS entries warn and are ignored while valid entries apply"
else
  bad "R9 failed (rc9a=$rc9a)"; printf '%s\n' "$out9a"
fi
}

phase_r10() {
# R10: unset SYG_WORKTREE_ROOTS stays byte-identical; project config refused, user config honored.
mk_repo r10 && [ -d "$T/r10" ] || { bad "R10 setup: mk_repo r10"; return; }
local R10="$T/r10"
add_tree r10 in10 || bad "R10 setup: in10"
add_tree r10 hold10 || bad "R10 setup: hold10"
echo dirty > "$R10/.claude/worktrees/hold10/a.txt"
git -C "$R10" worktree add -q --detach "$T/ext10-wt/ext10" origin/main 2>/dev/null || bad "R10 setup: ext10"

local OUT10_DRY OUT10_ALL J10 ERR10_ONLY rc10_only
OUT10_DRY=$("$TOOL" --repo "$R10")
OUT10_ALL=$("$TOOL" --repo "$R10" --all)
J10=$("$TOOL" --repo "$R10" --json)
ERR10_ONLY=$("$TOOL" --repo "$R10" --only "$T/ext10-wt/ext10" 2>&1 >/dev/null); rc10_only=$?

local WANT_ONLY="safe-worktree-clean: --only $T/ext10-wt/ext10: not a worktree this run judges in $R10 (agent trees under .claude/worktrees/; --all widens)"
local WANT_DET="detached HEAD outside $R10/.claude/worktrees: only agent trees under .claude/worktrees/ are removable while detached"

mkdir -p "$T/proj10/.claude" "$XDG_CONFIG_HOME/seyag"
printf 'syg_worktree_roots = "%s"\n' "$T/ext10-wt" > "$T/proj10/.claude/seyag.toml"
local J10_PROJ ERR10_PROJ
J10_PROJ=$(CLAUDE_PROJECT_DIR="$T/proj10" "$TOOL" --repo "$R10" --json 2>"$T/r10-proj-err.txt")
ERR10_PROJ=$(cat "$T/r10-proj-err.txt")
rm -f "$T/proj10/.claude/seyag.toml"

printf 'syg_worktree_roots = "%s"\n' "$T/ext10-wt" > "$XDG_CONFIG_HOME/seyag/config.toml"
local J10_USER
J10_USER=$(CLAUDE_PROJECT_DIR="$T/proj10" "$TOOL" --repo "$R10" --json 2>"$T/r10-user-err.txt")
rm -f "$XDG_CONFIG_HOME/seyag/config.toml"

if ! grep -q 'SYG_WORKTREE_ROOTS' <<<"$OUT10_DRY" \
  && grep -qF "$WANT_DET" <<<"$OUT10_ALL" \
  && [ "$rc10_only" -eq 2 ] \
  && [ "$ERR10_ONLY" = "$WANT_ONLY" ] \
  && [ "$(verdict "$J10" in10)" = "SAFE" ] \
  && [ "$(verdict "$J10" hold10)" = "HOLD:dirty" ] \
  && [ "$(approvable_of "$J10" hold10)" = "True" ] \
  && ! has_tree "$J10" ext10 \
  && grep -qF "cannot be set from project scope (security-material knob)" <<<"$ERR10_PROJ" \
  && grep -qF "SYG_WORKTREE_ROOTS" <<<"$ERR10_PROJ" \
  && ! has_tree "$J10_PROJ" ext10 \
  && [ "$(verdict "$J10_USER" ext10)" = "SAFE" ] \
  && [ ! -s "$T/r10-user-err.txt" ]; then
  ok "R10: unset SYG_WORKTREE_ROOTS stays byte-identical; project config refused, user config honored"
else
  bad "R10 failed (rc10_only=$rc10_only, err_only='$ERR10_ONLY', err_proj='$ERR10_PROJ', user_ext10=$(verdict "$J10_USER" ext10))"
  printf 'user_err:\n%s\n' "$(cat "$T/r10-user-err.txt")"
fi
}

phase_r11() {
# R11: fixture invariants: _swc_load_json rejects missing .worktrees, avoids wait-$!, and caches _swc_approvable_into.
local r11_bad="" missing_wt_rc=0 sweep_rc=0 has_wait=0 fn_body=""
if _swc_load_json '{"repo":"/x","hold_plan":null}' 2>/dev/null; then
  missing_wt_rc=0
  r11_bad+=" missing-worktrees-accepted"
else
  missing_wt_rc=$?
fi
_swc_load_json '{"repos":[],"sweep_plan":"abc"}' 2>/dev/null || sweep_rc=$?
[ "$sweep_rc" -eq 0 ] || r11_bad+=" sweep-rejected($sweep_rc)"

fn_body=$(declare -f _swc_load_json)
if grep -Eq 'wait[[:space:]]+"?\$' <<<"$fn_body"; then
  has_wait=1
  r11_bad+=" wait-pid-present"
fi

local j11='{"worktrees":[{"path":"/tmp/s","verdict":"HOLD","approvable":false,"reasons":[{"code":"detached-outside","detail":"x"}]}]}'
local v11="" a11=""
if declare -F _swc_approvable_into >/dev/null; then
  _swc_verdict_into v11 "$j11" s || v11="<err>"
  _swc_approvable_into a11 "$j11" s || a11="<err>"
  [ "$v11" = "HOLD:detached-outside" ] || r11_bad+=" v11=$v11"
  [ "$a11" = "False" ] || r11_bad+=" a11=$a11"
  [ "$_SWC_CACHED_JSON_SET" -eq 1 ] && [ "$_SWC_CACHED_JSON" = "$j11" ] || r11_bad+=" cache-mismatch($_SWC_CACHED_JSON_SET)"
else
  r11_bad+=" missing-_swc_approvable_into"
fi

if [ -z "$r11_bad" ]; then
  ok "R11: _swc_load_json rejects missing worktrees, avoids wait-\$!, and caches _swc_approvable_into"
else
  bad "R11 failed ($r11_bad, missing_wt_rc=$missing_wt_rc, has_wait=$has_wait)"
fi
}

phase_r12() {
# R12: --print-roots prints the agent roots (exact + re lines) and exits 0 before any judging.
mk_repo r12 && [ -d "$T/r12" ] || { bad "R12 setup: mk_repo r12"; return; }
local R12="$T/r12" M12 TREAL E12 out12 rc12 exp12 err12 re_part help12
M12=$(cd "$R12" && pwd -P)
TREAL=$(realpath -m -- "$T")
git -C "$R12" worktree add -q -b worktree-agent-p12 "$R12/.claude/worktrees/p12" origin/main 2>/dev/null || bad "R12 setup: p12"

# unset: only the default root.
out12=$(env -u SYG_WORKTREE_ROOTS "$TOOL" --print-roots --repo "$R12"); rc12=$?
exp12=$(printf 'exact\t%s\n' "$M12/.claude/worktrees")
if [ "$rc12" -eq 0 ] && [ "$out12" = "$exp12" ]; then
  ok "R12: --print-roots with SYG_WORKTREE_ROOTS unset prints only the default root"
else
  bad "R12 unset: want only '$exp12' with rc 0, got rc=$rc12 out='$out12'"
fi

# set: exact lines for literal entries (default root first), one re line for the glob.
re_part=$(printf '%s' "$TREAL/abs12" | sed 's/[.]/\\./g')
exp12=$(printf 'exact\t%s\nexact\t%s\nexact\t%s\nre\t^%s/[^/]*-wt/.+$\n' \
  "$M12/.claude/worktrees" "$M12/.worktrees" "$TREAL/r12-wt" "$re_part")
out12=$(SYG_WORKTREE_ROOTS=".worktrees:../{repo}-wt:$T/abs12/*-wt" "$TOOL" --print-roots --repo "$R12"); rc12=$?
if [ "$rc12" -eq 0 ] && [ "$out12" = "$exp12" ]; then
  ok "R12: --print-roots prints exact lines for literal roots and a re line for a glob root"
else
  bad "R12 set: rc=$rc12; want:"; printf '%s\n' "$exp12"; echo "got:"; printf '%s\n' "$out12"
fi

# The re line is an ERE that Python re reads the same as the bash matcher: under matches, boundary does not.
if printf '%s\n' "$out12" | python3 -I -B -c '
import re, sys
lines = [l.rstrip("\n").split("\t", 1) for l in sys.stdin]
res = [v for k, v in lines if k == "re"]
base = sys.argv[1]
ok = len(res) == 1 and re.search(res[0], base + "/one-wt/x") and not re.search(res[0], base + "/one-wt-2/x") and not re.search(res[0], base + "/one-wt")
sys.exit(0 if ok else 1)
' "$TREAL/abs12"; then
  ok "R12: the re line read by Python matches strictly under the glob root and not a sibling prefix or the root itself"
else
  bad "R12 re line is not read by Python re as strictly-under (out='$out12')"
fi

# No judging: only exact/re lines, no verdict or repo header, and the tree is untouched.
if ! grep -qvE '^(exact|re)[[:space:]]' <<<"$out12" && [ -d "$R12/.claude/worktrees/p12" ] \
  && ! grep -qE 'SAFE|HOLD|repo:' <<<"$out12"; then
  ok "R12: --print-roots prints only root lines (no SAFE/HOLD verdicts) and leaves the trees alone"
else
  bad "R12 --print-roots judged or printed extra lines: $out12"
fi

# Mode flags are refused (exit 2, nothing printed on stdout).
local flags_bad=""
for E12 in "--apply" "--json" "--all" "--locks" "--only $R12/.claude/worktrees/p12" "--base origin/main" "--repo $T/r1"; do
  # shellcheck disable=SC2086 # E12 holds word-split flags
  out12=$("$TOOL" --print-roots --repo "$R12" $E12 2>/dev/null); rc12=$?
  if [ "$rc12" -ne 2 ] || [ -n "$out12" ]; then
    flags_bad+=" [$E12: rc=$rc12 out='$out12']"
  fi
done
err12=$("$TOOL" --print-roots --apply --repo "$R12" 2>&1 >/dev/null); rc12=$?
if [ -z "$flags_bad" ] && [ "$rc12" -eq 2 ] && grep -qF -- '--print-roots takes only one optional --repo DIR' <<<"$err12" \
  && [ -d "$R12/.claude/worktrees/p12" ]; then
  ok "R12: --print-roots combined with another mode flag or a second repo exits 2 and removes nothing"
else
  bad "R12 --print-roots with another flag: rc=$rc12 err='$err12' flags_bad=$flags_bad"
fi

# The usage header documents it.
help12=$("$TOOL" --help)
if grep -qF -- '--print-roots' <<<"$help12"; then
  ok "R12: the usage header documents --print-roots"
else
  bad "R12 usage header does not mention --print-roots"
fi
}

phase_r1
phase_r2
phase_r3
phase_r4
phase_r5
phase_r6
phase_r7
phase_r8
phase_r9
phase_r10
phase_r11
phase_r12
exit $fail
