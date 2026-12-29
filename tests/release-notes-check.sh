#!/bin/bash
# release-notes-check: a release's newest CHANGELOG section must cite every PR
# merged since the previous release. The range runs from the commit that set the
# previous release's version to the commit that set the newest one, or to HEAD on a
# --base run (so a release PR's commits after its version-bump commit are checked
# too). A commit whose every changed path is exempt needs no citation, and the
# previous release's PR is excluded (its follow-up commits land in this range). A
# release PR that carries code must cite itself; a release commit that only touches
# the changelog and plugin.json is exempt by path.
# Linear history assumed (the ruleset requires it): a merge commit's own changes are not examined.
#
# Usage: tests/release-notes-check.sh [--base REF] [--changelog FILE] [--plugin-json FILE]
#   Run from inside a git work tree. Defaults: --changelog <root>/CHANGELOG.md,
#   --plugin-json <root>/plugins/seyag/.claude-plugin/plugin.json.
#   --base REF    skip (exit 0) when the work-tree plugin.json version equals the
#                 version at REF (not a release). A non-skipping --base REF run
#                 checks commits reachable from either REF or HEAD since the
#                 previous release, matching CI's merge-ref.
#                 On a merge-ref checkout (a CI pull_request
#                 event: HEAD is a two-parent non-octopus merge commit with REF on
#                 HEAD^1's lineage — base.sha equals the base tip when fresh, is an
#                 ancestor of it when the pin is stale — and HEAD^2 not already an
#                 ancestor of HEAD^1) the skip compares the PR head (HEAD^2) against
#                 the merge base of both parents, so a release merged under an open
#                 PR (a stale pinned base sha) still skips. Any other merge commit
#                 (an octopus merge, an ancestor-merge where HEAD^2 is on HEAD^1's
#                 lineage, or a local merge of main into a branch when REF is the
#                 upstream tip) uses the legacy compare against REF. Note: when both
#                 parents diverge from REF == merge-base, the commit graph is
#                 isomorphic to a CI stale-base merge ref, so local mirrored merges
#                 pass the upstream tip as --base rather than the fork point.
#                 Inside the merge-ref branch, multiple merge bases (criss-cross
#                 history) or an unreadable plugin.json at HEAD^2 or the merge
#                 base fails closed (exit 2).
# Exempt paths, default (literal match): backlog/*, CHANGELOG.md, the plugin.json path.
# Knobs:
#   SYG_RELEASE_NOTES_EXEMPT_RE  ERE of exempt paths; when set it replaces the literal default.
#   SYG_RELEASE_NOTES_PR_CMD     command run as bash -c "$CMD \"\$1\"" _ <full sha>;
#                                prints PR numbers, one per line. Unset: gh api
#                                repos/{owner}/{repo}/commits/<sha>/pulls.
#   SYG_RELEASE_NOTES_RETRIES    retries of an empty PR lookup (default 2)
#   SYG_RELEASE_NOTES_RETRY_S    seconds before each retry (default 5)
# Citation: an item line (starts "- ") of the newest section whose closing
# parenthetical "( ... )" holds no parentheses cites every #<digits> in it.
# Exit codes: 0 pass or skip, 1 notes incomplete, 2 usage or data error.
# Known gap: the ruleset does not require up-to-date branches, so a PR merged
# after the release PR's last CI run escapes the PR run; the push-to-main run
# reports it after the fact. A commit the PR lookup still associates with no PR
# after the retries reports "no PR" (exit 1).

set -uo pipefail

ME=release-notes-check
die() { echo "$ME: $1" >&2; exit 2; }

BASE=""
CHANGELOG=""
PLUGIN_JSON=""
while [ $# -gt 0 ]; do
  case "$1" in
    --base) [ $# -ge 2 ] || die "--base needs a ref"; BASE=$2; shift 2 ;;
    --changelog) [ $# -ge 2 ] || die "--changelog needs a file"; CHANGELOG=$2; shift 2 ;;
    --plugin-json) [ $# -ge 2 ] || die "--plugin-json needs a file"; PLUGIN_JSON=$2; shift 2 ;;
    *) die "unknown argument: $1 (usage: tests/release-notes-check.sh [--base REF] [--changelog FILE] [--plugin-json FILE])" ;;
  esac
done

ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a git work tree"
# -c core.quotePath=false on every git call: path listings must come back unquoted,
# or a non-ASCII path (git quotes it by default, prefixing the line with `"`) escapes
# the literal exemption match and the commit is misreported as code.
G() { git -C "$ROOT" -c core.quotePath=false "$@"; }

[ -n "$CHANGELOG" ] || CHANGELOG="$ROOT/CHANGELOG.md"
if [ -n "$PLUGIN_JSON" ]; then
  PLUGIN_REL=$(realpath -m --relative-to="$ROOT" -- "$PLUGIN_JSON")
  case "$PLUGIN_REL" in ../* | /*) die "--plugin-json must be inside the repo: $PLUGIN_JSON" ;; esac
else
  PLUGIN_REL=plugins/seyag/.claude-plugin/plugin.json
fi
PLUGIN_FILE="$ROOT/$PLUGIN_REL"
[ -f "$CHANGELOG" ] || die "no changelog at $CHANGELOG"
BASE_SHA=""
if [ -n "$BASE" ]; then
  BASE_SHA=$(G rev-parse --verify -q "$BASE^{commit}") || die "--base is not a commit: $BASE"
fi
if [ -n "${SYG_RELEASE_NOTES_EXEMPT_RE:-}" ]; then
  grep -Eq -- "$SYG_RELEASE_NOTES_EXEMPT_RE" <<< "" ; [ $? -eq 2 ] && die "invalid SYG_RELEASE_NOTES_EXEMPT_RE: $SYG_RELEASE_NOTES_EXEMPT_RE"
fi
RETRIES=${SYG_RELEASE_NOTES_RETRIES:-2}
[[ $RETRIES =~ ^[0-9]{1,3}$ ]] || die "invalid SYG_RELEASE_NOTES_RETRIES: $RETRIES"
RETRY_S=${SYG_RELEASE_NOTES_RETRY_S:-5}
[[ $RETRY_S =~ ^[0-9]{1,3}$ ]] || die "invalid SYG_RELEASE_NOTES_RETRY_S: $RETRY_S"

# version_of LINE: the x.y.z in a "## x.y.z ..." heading, or nothing.
version_of() {
  [[ $1 =~ ^'## '([0-9]+\.[0-9]+\.[0-9]+)([[:space:]]|$) ]] && printf '%s' "${BASH_REMATCH[1]}"
}

# Step 1: V (newest) and P (previous) from the first two "## " headings.
HEADS=$(awk '/^## /{print; if (++n == 2) exit}' "$CHANGELOG")
V_LINE=$(sed -n 1p <<< "$HEADS")
P_LINE=$(sed -n 2p <<< "$HEADS")
V=$(version_of "$V_LINE")
P=$(version_of "$P_LINE")
[ -n "$V" ] && [ -n "$P" ] || die "$CHANGELOG needs two '## <x.y.z>' sections (newest and previous release)"

# Step 2: a --base run whose plugin.json version is unchanged since BASE is not a
# release and skips; otherwise the newest section must match plugin.json. The
# merge-ref branch handles a two-parent non-octopus merge-ref checkout ($BASE on
# HEAD^1's lineage and HEAD^2 not already an ancestor of HEAD^1); octopus merges,
# ancestor merges, and mirrored merges passed the upstream tip fall through to the
# legacy compare.
head_v=$(jq -er '.version | strings' "$PLUGIN_FILE" 2>/dev/null) || die "cannot read version from $PLUGIN_FILE"
if [ -n "$BASE" ]; then
  pr_head=$(G rev-parse -q --verify 'HEAD^2' 2>/dev/null)
  # merge-ref checkout: two-parent non-octopus HEAD, $BASE (already validated at
  # line 75) on HEAD^1's lineage, and HEAD^2 not already an ancestor of HEAD^1.
  if [ -n "$pr_head" ] \
     && ! G rev-parse -q --verify 'HEAD^3' >/dev/null 2>&1 \
     && G merge-base --is-ancestor "$BASE" 'HEAD^1' >/dev/null 2>&1 \
     && ! G merge-base --is-ancestor "$pr_head" 'HEAD^1' >/dev/null 2>&1; then
    # on criss-cross histories merge-base --all returns >1 candidate; fail closed naming it
    mb_all=$(G merge-base --all 'HEAD^1' 'HEAD^2') || die "cannot resolve the merge base of the PR head and base tip"
    [ "$(wc -l <<< "$mb_all")" -eq 1 ] || die "multiple merge bases between HEAD^1 and HEAD^2; cannot resolve PR fork point"
    mb=$mb_all
    # on a true merge-ref checkout, an unreadable $PLUGIN_REL at HEAD^2 or the merge base dies with the sha named (legacy fallback would compare the wrong tree)
    head_v_pr=$(G show "$pr_head:$PLUGIN_REL" 2>/dev/null | jq -er '.version | strings' 2>/dev/null) || die "cannot read version from PR head $pr_head"
    base_v=$(G show "$mb:$PLUGIN_REL" 2>/dev/null | jq -er '.version | strings' 2>/dev/null) || die "cannot read version from merge base $mb"
    if [ "$base_v" = "$head_v_pr" ]; then
      echo "$ME: not a release (version $head_v_pr unchanged from merge base $(G rev-parse --short "$mb") to PR head $(G rev-parse --short "$pr_head")); skipping"
      exit 0
    fi
  else
    base_v=$(G show "$BASE:$PLUGIN_REL" 2>/dev/null | jq -er '.version | strings' 2>/dev/null) || die "cannot read version from $BASE:$PLUGIN_REL"
    if [ "$base_v" = "$head_v" ]; then
      echo "$ME: not a release (version $head_v unchanged since $BASE); skipping"
      exit 0
    fi
  fi
fi
[ "$V" = "$head_v" ] || die "newest CHANGELOG section $V does not match plugin.json version $head_v"

# setter VERSION: the newest commit whose plugin.json says VERSION and whose
# first parent's does not. `git log -1 -S` alone names the NEXT release.
# Prints the sha. Returns 0 found, 1 not found, 2 git failure.
setter() {
  local v=$1 log_out sha tv parent pv
  log_out=$(G log --full-history --format=%H "-S\"$v\"" -- "$PLUGIN_REL") || return 2
  while read -r sha; do
    [ -n "$sha" ] || continue
    tv=$(G show "$sha:$PLUGIN_REL" 2>/dev/null | jq -r '.version // empty' 2>/dev/null)
    [ "$tv" = "$v" ] || continue
    pv=""
    if parent=$(G rev-parse -q --verify "$sha^1"); then
      pv=$(G show "$parent:$PLUGIN_REL" 2>/dev/null | jq -r '.version // empty' 2>/dev/null)
    fi
    [ "$pv" = "$v" ] && continue
    printf '%s\n' "$sha"
    return 0
  done <<< "$log_out"
  return 1
}

P_SHA=$(setter "$P"); rc=$?
[ "$rc" -ne 2 ] || die "cannot list commits that touched $PLUGIN_REL"
[ "$rc" -eq 0 ] || die "no commit in $PLUGIN_REL sets previous version $P"
# A --base run checks through HEAD and does not look up the newest version's setter.
if [ -n "$BASE" ]; then
  END=$(G rev-parse --verify HEAD) || die "cannot resolve HEAD"
else
  V_SHA=$(setter "$V"); rc=$?
  [ "$rc" -ne 2 ] || die "cannot list commits that touched $PLUGIN_REL"
  # setter's git log (line 104) names no revision, so it walks from HEAD.
  if [ "$rc" -eq 0 ]; then
    END=$V_SHA
  else
    echo "$ME: note: no commit in $PLUGIN_REL sets $V; using HEAD as the range end" >&2
    END=$(G rev-parse --verify HEAD) || die "cannot resolve HEAD"
  fi
fi
G merge-base --is-ancestor "$P_SHA" "$END" \
  || die "previous release $(G rev-parse --short "$P_SHA") is not an ancestor of $(G rev-parse --short "$END")"

# lookup_prs SHA: sets PRS to the PR numbers for SHA. A failing lookup is exit 2.
# An empty lookup is retried up to RETRIES times, RETRY_S seconds apart; a commit
# whose PR is still missing after that is reported by the caller.
lookup_prs() {
  local sha=$1 out rc n tries=0
  while :; do
    if [ -n "${SYG_RELEASE_NOTES_PR_CMD:-}" ]; then
      out=$(bash -c "$SYG_RELEASE_NOTES_PR_CMD \"\$1\"" _ "$sha")
      rc=$?
    else
      out=$(gh api "repos/{owner}/{repo}/commits/$sha/pulls" --jq '.[].number')
      rc=$?
    fi
    [ "$rc" -eq 0 ] || die "PR lookup failed for $sha (rc=$rc)"
    PRS=()
    while IFS= read -r n; do
      [ -n "$n" ] || continue
      [[ $n =~ ^[0-9]+$ ]] || die "PR lookup for $sha printed a non-number: $n"
      PRS+=("$n")
    done <<< "$out"
    [ "${#PRS[@]}" -eq 0 ] || break
    [ "$tries" -lt "$RETRIES" ] || break
    tries=$((tries + 1))
    sleep "$RETRY_S"
  done
  return 0
}

# Excluded PRs: only those of the previous release commit.
lookup_prs "$P_SHA"
EXCL=("${PRS[@]}")
is_excluded() {
  local e
  for e in "${EXCL[@]}"; do
    [ "$e" = "$1" ] && return 0
  done
  return 1
}

# is_exempt_path PATH: default is a literal match; SYG_RELEASE_NOTES_EXEMPT_RE replaces it whole.
is_exempt_path() {
  local p=$1
  if [ -n "${SYG_RELEASE_NOTES_EXEMPT_RE:-}" ]; then
    grep -Eq -- "$SYG_RELEASE_NOTES_EXEMPT_RE" <<< "$p"
    return $?
  fi
  case $p in
    backlog/*|CHANGELOG.md|"$PLUGIN_REL") return 0 ;;
  esac
  return 1
}

# is_exempt SHA: every changed path of SHA is exempt. A git failure is exit 2.
is_exempt() {
  local sha=$1 out p
  out=$(G diff-tree --no-commit-id --name-only -r --root "$sha") || die "cannot list changed paths of $sha"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    is_exempt_path "$p" || return 1
  done <<< "$out"
  return 0
}

if [ -n "$BASE_SHA" ]; then
  range_out=$(G rev-list "$BASE_SHA" "$END" "^$P_SHA") || die "cannot list commits in $(G rev-parse --short "$P_SHA")..($(G rev-parse --short "$BASE_SHA"), $(G rev-parse --short "$END"))"
else
  range_out=$(G rev-list "$P_SHA..$END") || die "cannot list commits in $(G rev-parse --short "$P_SHA")..$(G rev-parse --short "$END")"
fi
CODE=()
while read -r sha; do
  [ -n "$sha" ] || continue
  is_exempt "$sha" || CODE+=("$sha")
done <<< "$range_out"

# Citations: #N in the closing parenthetical of each "- " item of the newest section.
declare -A CITED=()
PAREN_RE='\(([^()]*)\)[[:space:]]*$'
PR_RE='#([0-9]+)(.*)'
while IFS= read -r line; do
  [[ $line =~ $PAREN_RE ]] || continue
  inner=${BASH_REMATCH[1]}
  while [[ $inner =~ $PR_RE ]]; do
    CITED[${BASH_REMATCH[1]}]=1
    inner=${BASH_REMATCH[2]}
  done
done < <(awk '/^## /{n++; if (n == 2) exit; next} n == 1 && /^- / {print}' "$CHANGELOG")

# Step 3: each code commit's PRs must include a cited one (after exclusion).
FAILS=()
declare -A MISSED=()
declare -A COUNTED=()
for sha in "${CODE[@]}"; do
  short=$(G log -1 --format=%h "$sha")
  subject=$(G log -1 --format=%s "$sha")
  lookup_prs "$sha"
  if [ "${#PRS[@]}" -eq 0 ]; then
    FAILS+=("$ME: $V range has $short with no PR ($subject)")
    continue
  fi
  remaining=()
  for n in "${PRS[@]}"; do
    is_excluded "$n" || remaining+=("$n")
  done
  [ "${#remaining[@]}" -gt 0 ] || continue
  for n in "${remaining[@]}"; do COUNTED[$n]=1; done
  satisfied=0
  for n in "${remaining[@]}"; do
    [ -z "${CITED[$n]:-}" ] || satisfied=1
  done
  [ "$satisfied" -eq 0 ] || continue
  for n in "${remaining[@]}"; do
    if [ -z "${MISSED[$n]:-}" ]; then
      MISSED[$n]=1
      FAILS+=("$ME: $V notes miss #$n ($short $subject)")
    fi
  done
done

if [ "${#FAILS[@]}" -gt 0 ]; then
  printf '%s\n' "${FAILS[@]}"
  exit 1
fi
echo "$ME: $V notes cite every PR merged since $P (${#CODE[@]} code commits, ${#COUNTED[@]} PRs)"
exit 0
